import AppKit

final class ServiceProvider: NSObject {
    typealias Handler = (_ text: String, _ sourceApp: NSRunningApplication?, _ anchor: NSPoint) -> Void

    private let onAskClaude: Handler

    init(onAskClaude: @escaping Handler) {
        self.onAskClaude = onAskClaude
        super.init()
    }

    @objc func askClaude(
        _ pboard: NSPasteboard,
        userData: String,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        let text = Self.extractString(from: pboard) ?? ""
        let frontmost = NSWorkspace.shared.frontmostApplication
        let sourceApp = (frontmost == .current) ? nil : frontmost
        let anchor = NSEvent.mouseLocation

        DispatchQueue.main.async { [weak self] in
            self?.onAskClaude(text, sourceApp, anchor)
        }
    }

    private static func extractString(from pboard: NSPasteboard) -> String? {
        if let string = pboard.string(forType: .string) {
            return string
        }
        if let string = pboard.string(forType: NSPasteboard.PasteboardType("public.utf8-plain-text")) {
            return string
        }
        if let string = pboard.string(forType: NSPasteboard.PasteboardType("NSStringPboardType")) {
            return string
        }
        if let objects = pboard.readObjects(forClasses: [NSString.self], options: nil),
           let first = objects.first as? String {
            return first
        }
        return nil
    }
}
