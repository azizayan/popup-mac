import AppKit
import ApplicationServices

/// Lightweight Accessibility probe used by the floating button to suppress
/// obvious non-selections without ever posting Cmd+C or touching NSPasteboard.
enum SelectionPresenceResult {
    /// Accessibility explicitly reported non-empty selected text.
    case hasText
    /// Accessibility explicitly reported an empty selection string.
    case empty
    /// Accessibility could not answer (unsupported, error, or non-string value).
    case unknown
}

enum SelectionPresenceChecker {
    static let excludedBundleIdentifiers: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.systempreferences"
    ]

    static let browserBundleIdentifiers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.apple.Safari",
        "company.thebrowser.Browser", "com.brave.Browser", "com.microsoft.edgemac",
        "org.mozilla.firefox", "org.chromium.Chromium", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera"
    ]

    static func isBrowser(_ application: NSRunningApplication) -> Bool {
        guard let id = application.bundleIdentifier else { return false }
        return browserBundleIdentifiers.contains(id)
    }

    static func shouldIgnore(application: NSRunningApplication) -> Bool {
        if application == .current || application.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return true
        }
        if let bundleIdentifier = application.bundleIdentifier,
           excludedBundleIdentifiers.contains(bundleIdentifier) {
            return true
        }
        return false
    }

    static func checkSelection(in frontmostApp: NSRunningApplication) -> SelectionPresenceResult {
        let appElement = AXUIElementCreateApplication(frontmostApp.processIdentifier)
        var focusedElement = copyAXElementAttribute(kAXFocusedUIElementAttribute, from: appElement)

        if focusedElement == nil {
            let systemWide = AXUIElementCreateSystemWide()
            focusedElement = copyAXElementAttribute(kAXFocusedUIElementAttribute, from: systemWide)
        }

        guard let focusedElement else {
            return .unknown
        }

        var selectedTextRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &selectedTextRef
        )

        guard status == .success, let text = selectedTextRef as? String else {
            return .unknown
        }

        return text.isEmpty ? .empty : .hasText
    }

    private static func copyAXElementAttribute(_ attribute: String, from element: AXUIElement) -> AXUIElement? {
        var ref: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &ref)
        guard status == .success,
              let ref,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        return (ref as! AXUIElement)
    }
}
