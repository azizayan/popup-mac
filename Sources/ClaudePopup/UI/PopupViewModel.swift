import AppKit
import Foundation

struct PopupMessage: Identifiable, Equatable {
    let id: UUID
    let role: ChatTurn.Role
    var text: String

    init(id: UUID = UUID(), role: ChatTurn.Role, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }
}

@MainActor
final class PopupViewModel: ObservableObject {
    static let quickActions: [String] = [
        "Explain",
        "Summarize",
        "Fix grammar",
        "Translate to English"
    ]

    @Published private(set) var selectionText: String = ""
    @Published private(set) var messages: [PopupMessage] = []
    @Published var promptText: String = ""
    @Published private(set) var isStreaming: Bool = false
    @Published private(set) var isWaitingForFirstToken: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var didCopyAnswer: Bool = false
    @Published private(set) var sessionID: UUID = UUID()
    @Published private(set) var focusTrigger: Int = 0
    @Published private(set) var scrollTrigger: Int = 0

    private let client: ClaudeStreaming
    private let replacer: SelectionReplacing
    private var context: SelectionContext?
    private var completedHistory: [ChatTurn] = []
    private var streamTask: Task<Void, Never>?
    private var copyFeedbackTask: Task<Void, Never>?

    var onRequestClose: (() -> Void)?
    var onRequestFocus: (() -> Void)?

    init(client: ClaudeStreaming, replacer: SelectionReplacing) {
        self.client = client
        self.replacer = replacer
    }

    var hasSelection: Bool {
        !selectionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var showQuickActions: Bool {
        messages.isEmpty && !isStreaming
    }

    var latestAssistantAnswer: String? {
        guard let last = messages.last(where: { $0.role == .assistant }),
              !last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return last.text
    }

    var showFooterActions: Bool {
        !isStreaming && latestAssistantAnswer != nil
    }

    var canReplaceSelection: Bool {
        latestAssistantAnswer != nil && (hasSelection || context?.sourceApp != nil)
    }

    var promptPlaceholder: String {
        if !messages.isEmpty {
            return "Ask a follow-up…"
        }
        let name = Backend.current.displayName
        return hasSelection ? "Ask \(name) about selection…" : "Ask \(name)…"
    }

    func reset(with context: SelectionContext) {
        cancelStreamTaskOnly()
        copyFeedbackTask?.cancel()
        copyFeedbackTask = nil

        client.cancel()
        client.reset()

        self.context = context
        self.selectionText = context.text
        self.messages = []
        self.completedHistory = []
        self.promptText = ""
        self.isStreaming = false
        self.isWaitingForFirstToken = false
        self.errorMessage = nil
        self.didCopyAnswer = false
        self.sessionID = UUID()
        self.focusTrigger &+= 1
    }

    func handleClose() {
        cancelStreamTaskOnly()
        copyFeedbackTask?.cancel()
        copyFeedbackTask = nil

        client.cancel()
        client.reset()

        isStreaming = false
        isWaitingForFirstToken = false
    }

    func submitCurrentPrompt() {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        promptText = ""
        submit(prompt: trimmed)
    }

    func submit(prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming else { return }

        errorMessage = nil
        didCopyAnswer = false
        copyFeedbackTask?.cancel()

        let historyForRequest = completedHistory
        let selectionForRequest = selectionText

        messages.append(PopupMessage(role: .user, text: trimmed))
        let assistantId = UUID()
        messages.append(PopupMessage(id: assistantId, role: .assistant, text: ""))

        isStreaming = true
        isWaitingForFirstToken = true
        scrollTrigger &+= 1

        let stream = client.stream(
            prompt: trimmed,
            selection: selectionForRequest,
            history: historyForRequest
        )

        streamTask?.cancel()
        streamTask = Task { [weak self] in
            guard let self else { return }
            var receivedText = ""
            do {
                for try await event in stream {
                    if Task.isCancelled { break }
                    switch event {
                    case .textDelta(let delta):
                        if !delta.isEmpty {
                            self.isWaitingForFirstToken = false
                            receivedText.append(delta)
                            self.updateAssistantMessage(id: assistantId, text: receivedText)
                            self.scrollTrigger &+= 1
                        }
                    case .finished:
                        break
                    }
                }

                if Task.isCancelled {
                    self.cleanupEmptyAssistantMessage(id: assistantId)
                    self.isStreaming = false
                    self.isWaitingForFirstToken = false
                    return
                }

                if receivedText.isEmpty {
                    self.cleanupEmptyAssistantMessage(id: assistantId)
                } else {
                    self.completedHistory.append(ChatTurn(role: .user, text: trimmed))
                    self.completedHistory.append(ChatTurn(role: .assistant, text: receivedText))
                }

                self.isStreaming = false
                self.isWaitingForFirstToken = false
                self.scrollTrigger &+= 1
                self.requestPromptFocus()
            } catch {
                if Task.isCancelled || error is CancellationError {
                    self.cleanupEmptyAssistantMessage(id: assistantId)
                    self.isStreaming = false
                    self.isWaitingForFirstToken = false
                    return
                }

                if receivedText.isEmpty {
                    self.cleanupEmptyAssistantMessage(id: assistantId)
                } else {
                    self.completedHistory.append(ChatTurn(role: .user, text: trimmed))
                    self.completedHistory.append(ChatTurn(role: .assistant, text: receivedText))
                }

                self.isStreaming = false
                self.isWaitingForFirstToken = false
                let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                self.errorMessage = message.isEmpty ? String(describing: error) : message
                self.scrollTrigger &+= 1
                self.requestPromptFocus()
            }
        }
    }

    func stopStreaming() {
        guard isStreaming else { return }
        cancelStreamTaskOnly()
        client.cancel()

        if let last = messages.last, last.role == .assistant {
            if last.text.isEmpty {
                messages.removeLast()
            } else if messages.count >= 2 {
                let userMessage = messages[messages.count - 2]
                if userMessage.role == .user {
                    completedHistory.append(ChatTurn(role: .user, text: userMessage.text))
                    completedHistory.append(ChatTurn(role: .assistant, text: last.text))
                }
            }
        }

        isStreaming = false
        isWaitingForFirstToken = false
        requestPromptFocus()
    }

    func copyLatestAnswer() {
        guard let answer = latestAssistantAnswer else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(answer, forType: .string)

        didCopyAnswer = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.didCopyAnswer = false
        }
    }

    func replaceSelectionWithLatestAnswer() {
        guard let answer = latestAssistantAnswer else { return }
        let targetApp = context?.sourceApp
        onRequestClose?()
        replacer.replaceSelection(with: answer, in: targetApp)
    }

    func requestClose() {
        onRequestClose?()
    }

    private func updateAssistantMessage(id: UUID, text: String) {
        if let index = messages.lastIndex(where: { $0.id == id }) {
            messages[index].text = text
        }
    }

    private func cleanupEmptyAssistantMessage(id: UUID) {
        if let index = messages.lastIndex(where: { $0.id == id }),
           messages[index].text.isEmpty {
            messages.remove(at: index)
        }
    }

    private func cancelStreamTaskOnly() {
        streamTask?.cancel()
        streamTask = nil
    }

    private func requestPromptFocus() {
        focusTrigger &+= 1
        onRequestFocus?()
    }
}
