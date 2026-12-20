import Foundation

enum ClaudeCLIError: Error, LocalizedError, Equatable {
    case binaryNotFound
    case agyBinaryNotFound
    case launchFailed(String)
    case cliError(String)
    case processFailed(exitCode: Int32, stderr: String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "Claude Code CLI not found. Install it (npm install -g @anthropic-ai/claude-code) and sign in, or set CLAUDE_BIN to its path."
        case .agyBinaryNotFound:
            return "Antigravity CLI (agy) not found. Install the Antigravity app and sign in, or set AGY_BIN to its path."
        case .launchFailed(let message):
            return "Failed to launch the CLI: \(message)"
        case .cliError(let message):
            if message.range(of: "Not logged in", options: .caseInsensitive) != nil
                || message.range(of: "/login", options: .caseInsensitive) != nil
            {
                return "Claude Code is not signed in. Open Terminal, run claude, and sign in, then try again."
            }
            if message.range(of: "Authentication required", options: .caseInsensitive) != nil {
                return "Antigravity is not signed in. Open the Antigravity app and sign in, then try again."
            }
            return message
        case .processFailed(let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.range(of: "Authentication required", options: .caseInsensitive) != nil {
                return "Antigravity is not signed in. Open the Antigravity app and sign in, then try again."
            }
            if trimmed.isEmpty { return "The CLI exited with status \(exitCode)." }
            return trimmed
        }
    }
}

final class ClaudeCLIClient: ClaudeStreaming {
    static let systemPrompt =
        "You are a concise assistant in a macOS popup. Answer the user's request about their selected text (provided inside <selection> tags, if any). Reply directly in Markdown with no preamble."

    private static let cachedLoginShellPATH: String? = fetchLoginShellPATH()

    private let lock = NSLock()
    private var sessionId: String?
    private var sessionBackend: Backend?
    private var activeProcess: Process?
    private var activeContinuation: AsyncThrowingStream<ClaudeEvent, Error>.Continuation?
    private var activeRequestId: UUID?

    private let workQueue = DispatchQueue(
        label: "com.local.claude-popup.claude-cli",
        qos: .userInitiated,
        attributes: .concurrent
    )

    init() {}

    func stream(
        prompt: String,
        selection: String,
        history: [ChatTurn]
    ) -> AsyncThrowingStream<ClaudeEvent, Error> {
        let requestId = UUID()
        let backend = Backend.current
        let resumeSessionId: String?
        let previousProcess: Process?
        let previousContinuation: AsyncThrowingStream<ClaudeEvent, Error>.Continuation?

        lock.lock()
        previousProcess = activeProcess
        previousContinuation = activeContinuation
        activeProcess = nil
        activeContinuation = nil
        activeRequestId = requestId

        if sessionBackend != backend {
            sessionId = nil
            sessionBackend = backend
        }

        if !history.isEmpty, let existingSessionId = sessionId {
            resumeSessionId = existingSessionId
        } else {
            resumeSessionId = nil
            if history.isEmpty {
                sessionId = nil
            }
        }
        lock.unlock()

        terminateProcess(previousProcess)
        previousContinuation?.finish()

        let isFollowUp = resumeSessionId != nil
        let message = Self.buildMessage(prompt: prompt, selection: selection, isFollowUp: isFollowUp)
        let arguments: [String]
        switch backend {
        case .claude:
            arguments = Self.buildArguments(message: message, resumeSessionId: resumeSessionId)
        case .antigravity:
            let agyMessage = isFollowUp ? message : "\(Self.systemPrompt)\n\n\(message)"
            arguments = Self.buildAgyArguments(message: agyMessage, conversationId: resumeSessionId)
        }

        return AsyncThrowingStream { continuation in
            let registered: Bool = {
                self.lock.lock()
                defer { self.lock.unlock() }
                guard self.activeRequestId == requestId else { return false }
                self.activeContinuation = continuation
                return true
            }()

            guard registered else {
                continuation.finish()
                return
            }

            continuation.onTermination = { [weak self] termination in
                guard case .cancelled = termination, let self else { return }
                let processToStop: Process? = {
                    self.lock.lock()
                    defer { self.lock.unlock() }
                    guard self.activeRequestId == requestId else { return nil }
                    let proc = self.activeProcess
                    self.activeProcess = nil
                    self.activeContinuation = nil
                    self.activeRequestId = nil
                    return proc
                }()
                self.terminateProcess(processToStop)
            }

            self.workQueue.async { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                self.runRequest(
                    requestId: requestId,
                    backend: backend,
                    arguments: arguments,
                    continuation: continuation
                )
            }
        }
    }

    func cancel() {
        let processToStop: Process?
        let continuationToFinish: AsyncThrowingStream<ClaudeEvent, Error>.Continuation?

        lock.lock()
        processToStop = activeProcess
        continuationToFinish = activeContinuation
        activeProcess = nil
        activeContinuation = nil
        activeRequestId = nil
        lock.unlock()

        terminateProcess(processToStop)
        continuationToFinish?.finish()
    }

    func reset() {
        let processToStop: Process?
        let continuationToFinish: AsyncThrowingStream<ClaudeEvent, Error>.Continuation?

        lock.lock()
        sessionId = nil
        processToStop = activeProcess
        continuationToFinish = activeContinuation
        activeProcess = nil
        activeContinuation = nil
        activeRequestId = nil
        lock.unlock()

        terminateProcess(processToStop)
        continuationToFinish?.finish()
    }

    // MARK: - Execution

    private func runRequest(
        requestId: UUID,
        backend: Backend,
        arguments: [String],
        continuation: AsyncThrowingStream<ClaudeEvent, Error>.Continuation
    ) {
        guard isRequestActive(requestId) else {
            continuation.finish()
            return
        }

        let loginShellPATH = Self.cachedLoginShellPATH
        let resolvedPath: String?
        switch backend {
        case .claude: resolvedPath = Self.resolveBinaryPath(loginShellPATH: loginShellPATH)
        case .antigravity: resolvedPath = Self.resolveAgyBinaryPath(loginShellPATH: loginShellPATH)
        }
        guard let binaryPath = resolvedPath else {
            DebugLog.log("\(backend.rawValue): CLI binary not found")
            finishRequest(
                requestId: requestId,
                continuation: continuation,
                error: backend == .claude ? ClaudeCLIError.binaryNotFound : ClaudeCLIError.agyBinaryNotFound
            )
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binaryPath)
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.arguments = arguments
        process.environment = Self.buildEnvironment(
            base: ProcessInfo.processInfo.environment,
            binaryPath: binaryPath,
            loginShellPATH: loginShellPATH
        )

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let installed: Bool = {
            lock.lock()
            defer { lock.unlock() }
            guard activeRequestId == requestId else { return false }
            activeProcess = process
            return true
        }()

        guard installed else {
            continuation.finish()
            return
        }

        do {
            try process.run()
        } catch {
            finishRequest(
                requestId: requestId,
                continuation: continuation,
                error: ClaudeCLIError.launchFailed(error.localizedDescription)
            )
            return
        }

        // Drain stderr concurrently to avoid pipe buffer deadlocks.
        var stderrData = Data()
        let stderrGroup = DispatchGroup()
        stderrGroup.enter()
        workQueue.async {
            defer { stderrGroup.leave() }
            let handle = stderrPipe.fileHandleForReading
            while let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty {
                stderrData.append(chunk)
            }
            try? handle.close()
        }

        // Stream stdout line by line.
        let stdoutHandle = stdoutPipe.fileHandleForReading
        var lineBuffer = Data()
        var sawResult = false
        var terminalError: Error?
        var continuationFinished = false

        func processLineData(_ data: Data) {
            guard isRequestActive(requestId),
                  let line = String(data: data, encoding: .utf8),
                  let event = (backend == .claude ? StreamParser.parse(line: line) : AgyStreamParser.parse(line: line))
            else {
                return
            }

            switch event {
            case .sessionInit(let sid):
                rememberSessionId(sid, for: requestId)

            case .textDelta(let text):
                continuation.yield(.textDelta(text))

            case .result(let sid, let isError, let text):
                sawResult = true
                if let sid, !sid.isEmpty {
                    rememberSessionId(sid, for: requestId)
                }
                if isError {
                    let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let message = trimmed.isEmpty ? "\(backend.displayName) returned an error." : trimmed
                    let error = ClaudeCLIError.cliError(message)
                    terminalError = error
                    if !continuationFinished {
                        continuationFinished = true
                        finishRequest(requestId: requestId, continuation: continuation, error: error)
                    }
                } else {
                    continuation.yield(.finished)
                }
            }
        }

        while let chunk = try? stdoutHandle.read(upToCount: 4096), !chunk.isEmpty {
            lineBuffer.append(chunk)
            while let newlineIndex = lineBuffer.firstIndex(of: 0x0A) {
                let lineData = lineBuffer[..<newlineIndex]
                lineBuffer = Data(lineBuffer[lineBuffer.index(after: newlineIndex)...])
                processLineData(Data(lineData))
            }
        }
        if !lineBuffer.isEmpty {
            processLineData(lineBuffer)
        }
        try? stdoutHandle.close()

        process.waitUntilExit()
        stderrGroup.wait()

        guard isRequestActive(requestId) else {
            if !continuationFinished {
                continuation.finish()
            }
            return
        }

        if continuationFinished {
            clearActiveState(for: requestId)
            return
        }

        if let terminalError {
            finishRequest(requestId: requestId, continuation: continuation, error: terminalError)
            return
        }

        if sawResult {
            finishRequest(requestId: requestId, continuation: continuation, error: nil)
            return
        }

        if process.terminationStatus != 0 {
            let stderrText = String(data: stderrData, encoding: .utf8) ?? ""
            finishRequest(
                requestId: requestId,
                continuation: continuation,
                error: ClaudeCLIError.processFailed(
                    exitCode: process.terminationStatus,
                    stderr: stderrText
                )
            )
            return
        }

        continuation.yield(.finished)
        finishRequest(requestId: requestId, continuation: continuation, error: nil)
    }

    private func isRequestActive(_ requestId: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeRequestId == requestId
    }

    private func rememberSessionId(_ sid: String, for requestId: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard activeRequestId == requestId else { return }
        sessionId = sid
    }

    private func clearActiveState(for requestId: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard activeRequestId == requestId else { return }
        activeProcess = nil
        activeContinuation = nil
        activeRequestId = nil
    }

    private func finishRequest(
        requestId: UUID,
        continuation: AsyncThrowingStream<ClaudeEvent, Error>.Continuation,
        error: Error?
    ) {
        clearActiveState(for: requestId)
        if let error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
    }

    private func terminateProcess(_ process: Process?) {
        guard let process, process.isRunning else { return }
        process.terminate()
    }

    // MARK: - Helpers

    static func buildMessage(prompt: String, selection: String, isFollowUp: Bool) -> String {
        if isFollowUp {
            return prompt
        }
        let trimmedSelection = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSelection.isEmpty {
            return prompt
        }
        return "\(prompt)\n\n<selection>\n\(selection)\n</selection>"
    }

    static func buildArguments(message: String, resumeSessionId: String?) -> [String] {
        var arguments = [
            "-p", message,
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--tools", "",
            "--strict-mcp-config",
            "--disable-slash-commands",
            "--setting-sources", "",
            "--system-prompt", systemPrompt,
        ]
        if let resumeSessionId, !resumeSessionId.isEmpty {
            arguments.append(contentsOf: ["--resume", resumeSessionId])
        }
        return arguments
    }

    /// Antigravity CLI arguments. `--mode plan` keeps it read-only (no file edits or
    /// commands) and `--sandbox` restricts its terminal; `--conversation` continues a chat.
    static func buildAgyArguments(message: String, conversationId: String?) -> [String] {
        var arguments = [
            "-p", message,
            "--output-format", "stream-json",
            "--mode", "plan",
            "--sandbox",
        ]
        if let conversationId, !conversationId.isEmpty {
            arguments.append(contentsOf: ["--conversation", conversationId])
        }
        return arguments
    }

    static func resolveAgyBinaryPath(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        loginShellPATH: String? = nil
    ) -> String? {
        let home = fileManager.homeDirectoryForCurrentUser.path
        var candidates: [String] = []
        if let envBin = environment["AGY_BIN"]?.trimmingCharacters(in: .whitespacesAndNewlines), !envBin.isEmpty {
            candidates.append((envBin as NSString).expandingTildeInPath)
        }
        candidates.append(contentsOf: [
            "\(home)/.gemini/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ])
        for pathString in [loginShellPATH, environment["PATH"]].compactMap({ $0 }) {
            for dir in pathString.split(separator: ":") where !dir.isEmpty {
                candidates.append("\(dir)/agy")
            }
        }
        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate).inserted {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate, isDirectory: &isDirectory),
               !isDirectory.boolValue,
               fileManager.isExecutableFile(atPath: candidate)
            {
                return candidate
            }
        }
        return nil
    }

    static func resolveBinaryPath(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        loginShellPATH: String? = nil
    ) -> String? {
        let home = fileManager.homeDirectoryForCurrentUser.path
        var candidates: [String] = []

        if let envBin = environment["CLAUDE_BIN"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envBin.isEmpty
        {
            candidates.append((envBin as NSString).expandingTildeInPath)
        }

        candidates.append(contentsOf: [
            "\(home)/.npm-global/bin/claude",
            "\(home)/.local/bin/claude",
            "\(home)/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ])

        for pathString in [loginShellPATH, environment["PATH"]].compactMap({ $0 }) {
            for dir in pathString.split(separator: ":") where !dir.isEmpty {
                candidates.append("\(dir)/claude")
            }
        }

        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate).inserted {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate, isDirectory: &isDirectory),
               !isDirectory.boolValue,
               fileManager.isExecutableFile(atPath: candidate)
            {
                return candidate
            }
        }
        return nil
    }

    static func buildEnvironment(
        base: [String: String],
        binaryPath: String,
        loginShellPATH: String?
    ) -> [String: String] {
        var env = base
        env.removeValue(forKey: "CLAUDECODE")
        env["PATH"] = buildPATH(
            binaryPath: binaryPath,
            loginShellPATH: loginShellPATH,
            existingPATH: base["PATH"]
        )
        return env
    }

    static func buildPATH(
        binaryPath: String,
        loginShellPATH: String?,
        existingPATH: String?
    ) -> String {
        let binaryDir = URL(fileURLWithPath: binaryPath).deletingLastPathComponent().path
        var entries: [String] = [
            binaryDir,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        if let loginShellPATH, !loginShellPATH.isEmpty {
            entries.append(contentsOf: loginShellPATH.split(separator: ":").map(String.init))
        }
        if let existingPATH, !existingPATH.isEmpty {
            entries.append(contentsOf: existingPATH.split(separator: ":").map(String.init))
        }

        var seen = Set<String>()
        var result: [String] = []
        for entry in entries where !entry.isEmpty {
            if seen.insert(entry).inserted {
                result.append(entry)
            }
        }
        return result.joined(separator: ":")
    }

    private static func fetchLoginShellPATH() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "echo $PATH"]
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice

        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            semaphore.signal()
        }

        do {
            try process.run()
        } catch {
            return nil
        }

        var outputData = Data()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { readGroup.leave() }
            let handle = stdoutPipe.fileHandleForReading
            while let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty {
                outputData.append(chunk)
            }
            try? handle.close()
        }

        if semaphore.wait(timeout: .now() + .seconds(3)) == .timedOut {
            if process.isRunning {
                process.terminate()
            }
            _ = semaphore.wait(timeout: .now() + .seconds(1))
            return nil
        }

        _ = readGroup.wait(timeout: .now() + .seconds(1))
        guard process.terminationStatus == 0,
              let text = String(data: outputData, encoding: .utf8)
        else {
            return nil
        }

        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.last
    }
}
