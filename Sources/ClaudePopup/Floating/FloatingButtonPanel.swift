import AppKit
import QuartzCore

/// Non-activating circular floating button panel shown near a mouse text selection.
final class FloatingButtonPanel: NSPanel {
    static let buttonSize: CGFloat = 28
    static let cursorOffsetX: CGFloat = 10
    static let cursorOffsetY: CGFloat = 10
    static let screenMargin: CGFloat = 4
    static let fadeInDuration: TimeInterval = 0.12

    var onClick: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?

    private let visualEffectView: NSVisualEffectView
    private let actionButton: FloatingCircleButton

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        let rect = NSRect(x: 0, y: 0, width: Self.buttonSize, height: Self.buttonSize)
        self.visualEffectView = NSVisualEffectView(frame: rect)
        self.actionButton = FloatingCircleButton(frame: rect)

        super.init(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .popUpMenu
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        configureContentView()
    }

    private func configureContentView() {
        let radius = Self.buttonSize / 2

        visualEffectView.material = .hudWindow
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.autoresizingMask = [.width, .height]
        visualEffectView.wantsLayer = true
        visualEffectView.layer?.cornerRadius = radius
        visualEffectView.layer?.masksToBounds = true
        visualEffectView.layer?.borderWidth = 0.5
        visualEffectView.layer?.borderColor = NSColor.gray.withAlphaComponent(0.32).cgColor

        actionButton.autoresizingMask = [.width, .height]
        actionButton.target = self
        actionButton.action = #selector(handleButtonAction)
        actionButton.toolTip = "Ask Claude (⌃⌥C)"
        actionButton.onHoverChange = { [weak self] hovering in
            self?.onHoverChange?(hovering)
        }

        visualEffectView.addSubview(actionButton)
        contentView = visualEffectView
    }

    @objc private func handleButtonAction() {
        onClick?()
    }

    var centerInScreenCoordinates: NSPoint {
        NSPoint(x: frame.midX, y: frame.midY)
    }

    func show(near mouseUpPoint: NSPoint) {
        let targetFrame = Self.frame(near: mouseUpPoint)
        actionButton.resetVisualState()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().alphaValue = 0
        }

        setFrame(targetFrame, display: true)
        invalidateShadow()
        orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeInDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    func hideImmediately() {
        actionButton.resetVisualState()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().alphaValue = 0
        }
        orderOut(nil)
    }

    static func frame(near mouseUpPoint: NSPoint) -> NSRect {
        let screen = Self.screen(for: mouseUpPoint)
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return frame(near: mouseUpPoint, in: visibleFrame)
    }

    static func frame(near mouseUpPoint: NSPoint, in visibleFrame: NSRect) -> NSRect {
        let size = Self.buttonSize
        let margin = Self.screenMargin

        let desiredX = mouseUpPoint.x + Self.cursorOffsetX
        let desiredY = mouseUpPoint.y + Self.cursorOffsetY

        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - size - margin)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - size - margin)

        let clampedX = min(max(desiredX, minX), maxX)
        let clampedY = min(max(desiredY, minY), maxY)

        return NSRect(x: clampedX, y: clampedY, width: size, height: size)
    }

    private static func screen(for point: NSPoint) -> NSScreen? {
        if let exact = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            return exact
        }
        if let boundary = NSScreen.screens.first(where: {
            point.x >= $0.frame.minX && point.x <= $0.frame.maxX &&
            point.y >= $0.frame.minY && point.y <= $0.frame.maxY
        }) {
            return boundary
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}

private final class FloatingCircleButton: NSButton {
    var onHoverChange: ((Bool) -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    override var acceptsFirstResponder: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        imagePosition = .imageOnly
        setButtonType(.momentaryPushIn)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = frameRect.width / 2
        layer?.masksToBounds = true

        if let symbol = NSImage(
            systemSymbolName: "sparkles",
            accessibilityDescription: "Ask Claude"
        ) {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let configured = symbol.withSymbolConfiguration(config) ?? symbol
            configured.isTemplate = true
            image = configured
        }
        contentTintColor = .labelColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard !isHovered else { return }
        isHovered = true
        updateAppearance()
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard isHovered else { return }
        isHovered = false
        updateAppearance()
        onHoverChange?(false)
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        updateAppearance()
    }

    func resetVisualState() {
        isHovered = false
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isHighlighted {
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.18).cgColor
            } else if isHovered {
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }
}
