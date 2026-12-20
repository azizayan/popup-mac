import AppKit
import ApplicationServices

final class SelectionReader: SelectionReading {
    private static let copyKeyCode: CGKeyCode = 8
    private static let modifierReleaseTimeout: TimeInterval = 0.60
    private static let clipboardRetryDelay: TimeInterval = 0.40
    private static let clipboardTimeout: TimeInterval = 1.00
    private static let pollInterval: TimeInterval = 0.01
    private static let maxParentTraversalDepth = 5
    private static let relevantModifiers: CGEventFlags = [
        .maskControl,
        .maskAlternate,
        .maskShift,
        .maskCommand
    ]

    init() {}

    func readSelection() -> String? {
        DebugLog.log("readSelection: trusted=\(AXIsProcessTrusted()) frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")")
        if let axText = readSelectionViaAccessibility(), !axText.isEmpty {
            DebugLog.log("AX: got \(axText.count) chars")
            return axText
        }
        DebugLog.log("AX: nothing; trying clipboard")
        let result = readSelectionViaClipboard()
        DebugLog.log("clipboard: \(result.map { "got \($0.count) chars" } ?? "nil")")
        return result
    }

    private func readSelectionViaAccessibility() -> String? {
        var focusedElement: AXUIElement?

        if let frontmostApp = NSWorkspace.shared.frontmostApplication {
            let appElement = AXUIElementCreateApplication(frontmostApp.processIdentifier)
            _ = AXUIElementSetAttributeValue(
                appElement,
                "AXManualAccessibility" as CFString,
                kCFBooleanTrue
            )
            focusedElement = copyAXElementAttribute(kAXFocusedUIElementAttribute, from: appElement)
        }

        if focusedElement == nil {
            let systemWide = AXUIElementCreateSystemWide()
            focusedElement = copyAXElementAttribute(kAXFocusedUIElementAttribute, from: systemWide)
        }

        guard let focusedElement else {
            return nil
        }

        if let text = copySelectedText(from: focusedElement) {
            return text
        }

        if let text = copySelectedTextViaRange(from: focusedElement) {
            return text
        }

        var current = focusedElement
        for _ in 0..<Self.maxParentTraversalDepth {
            guard let parent = copyAXElementAttribute(kAXParentAttribute, from: current) else {
                break
            }
            if let text = copySelectedText(from: parent) {
                return text
            }
            current = parent
        }

        return nil
    }

    private func copyAXElementAttribute(_ attribute: String, from element: AXUIElement) -> AXUIElement? {
        var ref: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &ref)
        guard status == .success,
              let ref,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        return (ref as! AXUIElement)
    }

    private func copySelectedText(from element: AXUIElement) -> String? {
        var selectedTextRef: CFTypeRef?
        let textStatus = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &selectedTextRef
        )
        guard textStatus == .success, let text = selectedTextRef as? String, !text.isEmpty else {
            return nil
        }
        return text
    }

    private func copySelectedTextViaRange(from element: AXUIElement) -> String? {
        var rangeRef: CFTypeRef?
        let rangeStatus = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        )
        guard rangeStatus == .success, let rangeRef else {
            return nil
        }

        var rangedTextRef: CFTypeRef?
        let rangedTextStatus = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            rangeRef,
            &rangedTextRef
        )
        guard rangedTextStatus == .success, let text = rangedTextRef as? String, !text.isEmpty else {
            return nil
        }
        return text
    }

    private func waitForModifiersReleased() {
        let deadline = ProcessInfo.processInfo.systemUptime + Self.modifierReleaseTimeout
        while !CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: Self.relevantModifiers)
            && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: Self.pollInterval)
        }
    }

    private func readSelectionViaClipboard() -> String? {
        waitForModifiersReleased()
        DebugLog.log("clipboard: modifiers after wait=\(CGEventSource.flagsState(.combinedSessionState).rawValue)")

        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)
        let initialChangeCount = pasteboard.changeCount

        defer {
            if pasteboard.changeCount != initialChangeCount {
                snapshot.restore(to: pasteboard)
            }
        }

        let startTime = ProcessInfo.processInfo.systemUptime
        let retryDeadline = startTime + Self.clipboardRetryDelay
        let overallDeadline = startTime + Self.clipboardTimeout

        guard KeyboardEventPoster.postCommandKey(Self.copyKeyCode) else {
            DebugLog.log("clipboard: failed to post Cmd+C (attempt 1)")
            return nil
        }

        var attempts = 1
        DebugLog.log("clipboard: posted Cmd+C (attempt \(attempts))")

        while pasteboard.changeCount == initialChangeCount && ProcessInfo.processInfo.systemUptime < overallDeadline {
            if attempts == 1 && ProcessInfo.processInfo.systemUptime >= retryDeadline {
                attempts = 2
                if KeyboardEventPoster.postCommandKey(Self.copyKeyCode) {
                    DebugLog.log("clipboard: unchanged after 400ms; posted Cmd+C retry (attempt \(attempts))")
                } else {
                    DebugLog.log("clipboard: unchanged after 400ms; failed to post Cmd+C retry (attempt \(attempts))")
                }
            }
            if pasteboard.changeCount != initialChangeCount {
                break
            }
            let remaining = overallDeadline - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 {
                break
            }
            Thread.sleep(forTimeInterval: min(Self.pollInterval, remaining))
        }

        guard pasteboard.changeCount != initialChangeCount else {
            DebugLog.log("clipboard: changeCount never changed after \(attempts) Cmd+C attempt(s) (\(initialChangeCount))")
            return nil
        }

        let text = pasteboard.string(forType: .string)
        DebugLog.log("clipboard: changed after \(attempts) attempt(s); types=\(pasteboard.types?.map(\.rawValue) ?? [])")

        guard let text, !text.isEmpty else {
            return nil
        }
        return text
    }
}
