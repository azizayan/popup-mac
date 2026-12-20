// Shared contracts between the App, Capture, UI and Claude parts.
// Owned by the integrator: workers must NOT edit this file.
import AppKit

/// One turn of a popup conversation.
struct ChatTurn: Equatable {
    enum Role: Equatable { case user, assistant }
    let role: Role
    let text: String
}

/// What the user had selected when the popup was triggered.
struct SelectionContext {
    let text: String
    /// App that owned the selection (used to paste a replacement back).
    let sourceApp: NSRunningApplication?
    /// Screen point (bottom-left origin, AppKit coords) to place the popup near.
    let anchor: NSPoint
}

// MARK: Capture (Sources/ClaudePopup/Capture)

/// Reads the currently selected text in the frontmost app.
protocol SelectionReading {
    /// Returns nil when nothing is selected or it cannot be read.
    func readSelection() -> String?
}

/// Writes text back over the selection in the given app.
protocol SelectionReplacing {
    func replaceSelection(with text: String, in app: NSRunningApplication?)
}

/// Global keyboard shortcut. Calls `onTrigger` on the main thread.
protocol HotkeyRegistering: AnyObject {
    var onTrigger: (() -> Void)? { get set }
    /// keyCode: Carbon virtual key code; modifiers: Carbon modifier mask (cmdKey, optionKey, ...).
    @discardableResult func register(keyCode: UInt32, modifiers: UInt32) -> Bool
    func unregister()
}

// MARK: Claude (Sources/ClaudePopup/Claude)

enum ClaudeEvent: Equatable {
    case textDelta(String)
    case finished
}

protocol ClaudeStreaming: AnyObject {
    /// Ask Claude about `selection` with the user's `prompt`.
    /// `history` holds earlier turns of this same popup conversation (empty for the first ask).
    func stream(prompt: String, selection: String, history: [ChatTurn]) -> AsyncThrowingStream<ClaudeEvent, Error>
    /// Cancel the request in flight, if any.
    func cancel()
    /// Forget any conversation state (called when a popup closes).
    func reset()
}

// MARK: UI (Sources/ClaudePopup/UI)

protocol PopupPresenting: AnyObject {
    func show(_ context: SelectionContext)
    func close()
}

// MARK: Floating button (Sources/ClaudePopup/Floating)

/// Small ✦ button that appears next to a fresh mouse text selection.
protocol FloatingTriggering: AnyObject {
    /// Called on the main thread when the user clicks the button.
    /// The point is the button's center in AppKit screen coordinates (popup anchor).
    var onActivate: ((NSPoint) -> Void)? { get set }
    /// Start/stop watching mouse selections. Off hides the button.
    var isEnabled: Bool { get set }
}
