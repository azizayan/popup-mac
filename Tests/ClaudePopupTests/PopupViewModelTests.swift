import AppKit
import XCTest
@testable import ClaudePopup

private enum FakeStreamError: LocalizedError {
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .failed(let message):
            return message
        }
    }
}

private final class FakeSelectionReplacer: SelectionReplacing {
    var replacedTexts: [String] = []

    func replaceSelection(with text: String, in app: NSRunningApplication?) {
        replacedTexts.append(text)
    }
}

private final class FakeClaudeClient: ClaudeStreaming {
    struct RecordedCall: Equatable {
        let prompt: String
        let selection: String
        let history: [ChatTurn]
    }

    enum Step {
        case events([ClaudeEvent])
        case error(Error)
    }

    var steps: [Step]
    private(set) var calls: [RecordedCall] = []
    private(set) var cancelCount = 0
    private(set) var resetCount = 0

    init(steps: [Step]) {
        self.steps = steps
    }

    func stream(
        prompt: String,
        selection: String,
        history: [ChatTurn]
    ) -> AsyncThrowingStream<ClaudeEvent, Error> {
        calls.append(RecordedCall(prompt: prompt, selection: selection, history: history))
        let step = steps.isEmpty ? .events([.finished]) : steps.removeFirst()

        return AsyncThrowingStream { continuation in
            switch step {
            case .events(let events):
                for event in events {
                    continuation.yield(event)
                }
                continuation.finish()
            case .error(let error):
                continuation.finish(throwing: error)
            }
        }
    }

    func cancel() {
        cancelCount += 1
    }

    func reset() {
        resetCount += 1
    }
}

@MainActor
final class PopupViewModelTests: XCTestCase {
    func testSubmitStreamsDeltasIntoAssistantMessageAndPassesHistoryOnSecondSubmit() async throws {
        let client = FakeClaudeClient(steps: [
            .events([.textDelta("Hel"), .textDelta("lo"), .finished]),
            .events([.textDelta("World"), .finished])
        ])
        let replacer = FakeSelectionReplacer()
        let viewModel = PopupViewModel(client: client, replacer: replacer)
        viewModel.reset(with: SelectionContext(text: "selected snippet", sourceApp: nil, anchor: .zero))

        viewModel.submit(prompt: "First prompt")
        try await waitUntil(timeoutSeconds: 2.0) { !viewModel.isStreaming }

        XCTAssertFalse(viewModel.isStreaming)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(viewModel.messages.count, 2)
        XCTAssertEqual(viewModel.messages.first?.role, .user)
        XCTAssertEqual(viewModel.messages.first?.text, "First prompt")
        XCTAssertEqual(viewModel.messages.last?.role, .assistant)
        XCTAssertEqual(viewModel.messages.last?.text, "Hello")
        XCTAssertEqual(client.calls.count, 1)
        XCTAssertEqual(client.calls[0].history, [])
        XCTAssertEqual(client.calls[0].selection, "selected snippet")

        viewModel.submit(prompt: "Second prompt")
        try await waitUntil(timeoutSeconds: 2.0) { !viewModel.isStreaming }

        XCTAssertFalse(viewModel.isStreaming)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(client.calls.count, 2)
        XCTAssertEqual(
            client.calls[1].history,
            [
                ChatTurn(role: .user, text: "First prompt"),
                ChatTurn(role: .assistant, text: "Hello")
            ]
        )
        XCTAssertEqual(viewModel.messages.last?.role, .assistant)
        XCTAssertEqual(viewModel.messages.last?.text, "World")
    }

    func testSubmitWhenStreamThrowsSetsErrorMessageAndRemovesEmptyAssistantMessage() async throws {
        let client = FakeClaudeClient(steps: [
            .error(FakeStreamError.failed("CLI request failed"))
        ])
        let replacer = FakeSelectionReplacer()
        let viewModel = PopupViewModel(client: client, replacer: replacer)
        viewModel.reset(with: SelectionContext(text: "some text", sourceApp: nil, anchor: .zero))

        viewModel.submit(prompt: "Trigger error")
        try await waitUntil(timeoutSeconds: 2.0) { !viewModel.isStreaming }

        XCTAssertFalse(viewModel.isStreaming)
        XCTAssertEqual(viewModel.errorMessage, "CLI request failed")
        XCTAssertEqual(viewModel.messages.count, 1)
        XCTAssertEqual(viewModel.messages.first?.role, .user)
        XCTAssertEqual(viewModel.messages.first?.text, "Trigger error")
        XCTAssertFalse(
            viewModel.messages.contains(where: { $0.role == .assistant && $0.text.isEmpty }),
            "No empty assistant message should remain after an error"
        )
    }

    private func waitUntil(
        timeoutSeconds: TimeInterval,
        condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !condition() && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), "Condition was not satisfied within \(timeoutSeconds)s")
    }
}
