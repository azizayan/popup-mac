import XCTest
@testable import ClaudePopup

final class ClaudeCLIClientTests: XCTestCase {
    // MARK: - buildMessage

    func testBuildMessageFirstAskWrapsSelectionInSelectionTags() {
        let message = ClaudeCLIClient.buildMessage(
            prompt: "Explain this",
            selection: "let x = 42",
            isFollowUp: false
        )

        XCTAssertEqual(
            message,
            "Explain this\n\n<selection>\nlet x = 42\n</selection>"
        )
    }

    func testBuildMessageWithEmptySelectionReturnsPromptOnly() {
        XCTAssertEqual(
            ClaudeCLIClient.buildMessage(prompt: "Hello", selection: "", isFollowUp: false),
            "Hello"
        )
        XCTAssertEqual(
            ClaudeCLIClient.buildMessage(prompt: "Hello", selection: "   \n\t  ", isFollowUp: false),
            "Hello"
        )
    }

    func testBuildMessageFollowUpReturnsPromptOnly() {
        let message = ClaudeCLIClient.buildMessage(
            prompt: "Can you shorten that?",
            selection: "let x = 42",
            isFollowUp: true
        )

        XCTAssertEqual(message, "Can you shorten that?")
    }

    // MARK: - buildArguments

    func testBuildArgumentsWithoutResumeSessionID() {
        let args = ClaudeCLIClient.buildArguments(message: "Explain this", resumeSessionId: nil)

        assertFlagPair("-p", "Explain this", in: args)
        assertFlagPair("--output-format", "stream-json", in: args)
        XCTAssertTrue(args.contains("--include-partial-messages"))
        assertFlagPair("--tools", "", in: args)
        XCTAssertTrue(args.contains("--strict-mcp-config"))
        assertFlagPair("--system-prompt", ClaudeCLIClient.systemPrompt, in: args)
        XCTAssertFalse(args.contains("--resume"))
    }

    func testBuildArgumentsWithEmptyResumeSessionIDOmitsResume() {
        let args = ClaudeCLIClient.buildArguments(message: "Explain this", resumeSessionId: "")

        XCTAssertFalse(args.contains("--resume"))
    }

    func testBuildArgumentsWithResumeSessionIDIncludesResume() {
        let args = ClaudeCLIClient.buildArguments(
            message: "Follow-up",
            resumeSessionId: "sess-xyz-789"
        )

        assertFlagPair("-p", "Follow-up", in: args)
        assertFlagPair("--output-format", "stream-json", in: args)
        XCTAssertTrue(args.contains("--include-partial-messages"))
        assertFlagPair("--tools", "", in: args)
        XCTAssertTrue(args.contains("--strict-mcp-config"))
        assertFlagPair("--system-prompt", ClaudeCLIClient.systemPrompt, in: args)
        assertFlagPair("--resume", "sess-xyz-789", in: args)
    }

    // MARK: - buildPATH

    func testBuildPATHKeepsBinaryDirFirstAndDeduplicatesEntries() {
        let path = ClaudeCLIClient.buildPATH(
            binaryPath: "/Users/test/.local/bin/claude",
            loginShellPATH: "/opt/homebrew/bin:/Users/test/.nvm/bin:/Users/test/.local/bin",
            existingPATH: "/usr/bin:/Users/test/.nvm/bin:/custom/bin:/bin"
        )

        let entries = path.split(separator: ":").map(String.init)

        XCTAssertEqual(entries.first, "/Users/test/.local/bin")
        XCTAssertEqual(entries.count, Set(entries).count, "PATH entries should be deduplicated")
        XCTAssertEqual(
            entries,
            [
                "/Users/test/.local/bin",
                "/opt/homebrew/bin",
                "/usr/local/bin",
                "/usr/bin",
                "/bin",
                "/Users/test/.nvm/bin",
                "/custom/bin"
            ]
        )
    }

    func testBuildPATHHandlesNilAndRepeatedBinaryDir() {
        let path = ClaudeCLIClient.buildPATH(
            binaryPath: "/opt/homebrew/bin/claude",
            loginShellPATH: nil,
            existingPATH: "/opt/homebrew/bin:/usr/bin"
        )

        let entries = path.split(separator: ":").map(String.init)

        XCTAssertEqual(entries.first, "/opt/homebrew/bin")
        XCTAssertEqual(entries.filter { $0 == "/opt/homebrew/bin" }.count, 1)
        XCTAssertEqual(entries, ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"])
    }

    // MARK: - Helpers

    private func assertFlagPair(
        _ flag: String,
        _ expectedValue: String,
        in args: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let index = args.firstIndex(of: flag) else {
            XCTFail("Expected argument \(flag) in \(args)", file: file, line: line)
            return
        }
        let valueIndex = args.index(after: index)
        guard valueIndex < args.endIndex else {
            XCTFail("Expected value after \(flag) in \(args)", file: file, line: line)
            return
        }
        XCTAssertEqual(args[valueIndex], expectedValue, file: file, line: line)
    }
}
