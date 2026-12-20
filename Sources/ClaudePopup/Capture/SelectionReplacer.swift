import AppKit

final class SelectionReplacer: SelectionReplacing {
    private static let pasteKeyCode: CGKeyCode = 9
    private static let activationPollInterval: TimeInterval = 0.015
    private static let maxActivationWait: TimeInterval = 0.15
    private static let postActivationSettleDelay: TimeInterval = 0.03
    private static let restoreDelay: TimeInterval = 0.3

    init() {}

    func replaceSelection(with text: String, in app: NSRunningApplication?) {
        if Thread.isMainThread {
            performReplace(with: text, in: app)
        } else {
            DispatchQueue.main.async {
                Self.performReplaceStatic(with: text, in: app)
            }
        }
    }

    private func performReplace(with text: String, in app: NSRunningApplication?) {
        Self.performReplaceStatic(with: text, in: app)
    }

    private static func performReplaceStatic(with text: String, in app: NSRunningApplication?) {
        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let expectedChangeCount = pasteboard.changeCount

        let targetApp: NSRunningApplication? = (app?.isTerminated == false) ? app : nil
        if let targetApp {
            activateApplication(targetApp)
        }

        let deadline = ProcessInfo.processInfo.systemUptime + maxActivationWait
        waitForActivationAndPaste(
            targetApp: targetApp,
            deadline: deadline,
            pasteboard: pasteboard,
            snapshot: snapshot,
            expectedChangeCount: expectedChangeCount
        )
    }

    private static func activateApplication(_ app: NSRunningApplication) {
        if #available(macOS 14.0, *) {
            NSApp?.yieldActivation(to: app)
            app.activate()
        } else {
            app.activate(options: [.activateIgnoringOtherApps])
        }
    }

    private static func waitForActivationAndPaste(
        targetApp: NSRunningApplication?,
        deadline: TimeInterval,
        pasteboard: NSPasteboard,
        snapshot: PasteboardSnapshot,
        expectedChangeCount: Int
    ) {
        let isReady: Bool
        if let targetApp {
            isReady = targetApp.isActive || ProcessInfo.processInfo.systemUptime >= deadline
        } else {
            isReady = true
        }

        if isReady {
            DispatchQueue.main.asyncAfter(deadline: .now() + postActivationSettleDelay) {
                KeyboardEventPoster.postCommandKey(pasteKeyCode)
                DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
                    if pasteboard.changeCount == expectedChangeCount {
                        snapshot.restore(to: pasteboard)
                    }
                }
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + activationPollInterval) {
                waitForActivationAndPaste(
                    targetApp: targetApp,
                    deadline: deadline,
                    pasteboard: pasteboard,
                    snapshot: snapshot,
                    expectedChangeCount: expectedChangeCount
                )
            }
        }
    }
}
