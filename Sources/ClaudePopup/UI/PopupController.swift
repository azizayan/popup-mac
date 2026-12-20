import AppKit
import SwiftUI

final class PopupController: PopupPresenting {
    private let client: ClaudeStreaming
    private let replacer: SelectionReplacing

    @MainActor private var viewModel: PopupViewModel?
    @MainActor private var panel: PopupPanel?
    @MainActor private var hostingView: NSHostingView<PopupView>?
    @MainActor private var escapeMonitor: Any?
    @MainActor private var currentHeight: CGFloat = 180
    @MainActor private var currentScreenVisibleFrame: NSRect = NSScreen.main?.visibleFrame
        ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

    init(client: ClaudeStreaming, replacer: SelectionReplacing) {
        self.client = client
        self.replacer = replacer
    }

    func show(_ context: SelectionContext) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                showOnMain(context)
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.showOnMain(context)
            }
        }
    }

    func close() {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                closeOnMain()
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.closeOnMain()
            }
        }
    }

    // MARK: - Main Actor Presentation

    @MainActor
    private func showOnMain(_ context: SelectionContext) {
        let screen = Self.screen(for: context.anchor)
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        currentScreenVisibleFrame = visibleFrame

        let maxPanelHeight = min(
            PopupLayout.maxHeight,
            max(160, visibleFrame.height - 2 * PopupLayout.screenMargin)
        )

        let vm = ensureViewModel()
        vm.reset(with: context)

        let estimatedInitialHeight: CGFloat = vm.hasSelection ? 186 : 136
        currentHeight = min(estimatedInitialHeight, maxPanelHeight)

        let panel = ensurePanel(viewModel: vm, maxHeight: maxPanelHeight)
        let frame = Self.initialFrame(
            near: context.anchor,
            size: NSSize(width: PopupLayout.width, height: currentHeight),
            in: visibleFrame
        )
        panel.setFrame(frame, display: true, animate: false)
        panel.invalidateShadow()

        installEscapeMonitorIfNeeded()

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        DispatchQueue.main.async { [weak self] in
            self?.focusPromptTextField()
        }
    }

    @MainActor
    private func closeOnMain() {
        removeEscapeMonitor()
        viewModel?.handleClose()
        panel?.orderOut(nil)
    }

    @MainActor
    private func ensureViewModel() -> PopupViewModel {
        if let existing = viewModel {
            return existing
        }
        let created = PopupViewModel(client: client, replacer: replacer)
        created.onRequestClose = { [weak self] in
            self?.closeOnMain()
        }
        created.onRequestFocus = { [weak self] in
            DispatchQueue.main.async {
                self?.focusPromptTextField()
            }
        }
        viewModel = created
        return created
    }

    @MainActor
    private func ensurePanel(viewModel: PopupViewModel, maxHeight: CGFloat) -> PopupPanel {
        let rootView = PopupView(
            viewModel: viewModel,
            maxHeight: maxHeight,
            onPreferredHeightChange: { [weak self] preferredHeight in
                self?.updatePanelHeight(preferredHeight)
            }
        )

        if let existing = panel {
            hostingView?.rootView = rootView
            return existing
        }

        let initialRect = NSRect(
            x: 0,
            y: 0,
            width: PopupLayout.width,
            height: currentHeight
        )
        let createdPanel = PopupPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        createdPanel.isFloatingPanel = true
        createdPanel.level = .floating
        createdPanel.becomesKeyOnlyIfNeeded = false
        createdPanel.hidesOnDeactivate = false
        createdPanel.isReleasedWhenClosed = false
        createdPanel.isOpaque = false
        createdPanel.backgroundColor = .clear
        createdPanel.hasShadow = true
        createdPanel.isMovableByWindowBackground = false
        createdPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        createdPanel.onEscape = { [weak self] in
            self?.closeOnMain()
        }

        let visualEffect = NSVisualEffectView(frame: initialRect)
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.autoresizingMask = [.width, .height]
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = PopupLayout.cornerRadius
        visualEffect.layer?.cornerCurve = .continuous
        visualEffect.layer?.masksToBounds = true

        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.frame = visualEffect.bounds
        hosting.autoresizingMask = [.width, .height]

        visualEffect.addSubview(hosting)
        createdPanel.contentView = visualEffect

        self.hostingView = hosting
        self.panel = createdPanel
        return createdPanel
    }

    @MainActor
    private func updatePanelHeight(_ newHeight: CGFloat) {
        guard let panel else { return }

        let visibleFrame = panel.screen?.visibleFrame ?? currentScreenVisibleFrame
        let updatedFrame = Self.resizedFrame(
            from: panel.frame,
            newHeight: newHeight,
            in: visibleFrame
        )
        guard abs(updatedFrame.height - panel.frame.height) >= 0.5
            || abs(updatedFrame.origin.y - panel.frame.origin.y) >= 0.5 else {
            return
        }

        currentHeight = updatedFrame.height
        panel.setFrame(updatedFrame, display: true, animate: false)
        panel.invalidateShadow()
    }

    @MainActor
    private func focusPromptTextField() {
        guard let panel, panel.isVisible, let contentView = panel.contentView else { return }
        if let textField = Self.findEditableTextField(in: contentView) {
            panel.makeFirstResponder(textField)
        }
    }

    @MainActor
    private func installEscapeMonitorIfNeeded() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.keyCode == 53,
                  let panel = self.panel,
                  panel.isVisible else {
                return event
            }
            self.closeOnMain()
            return nil
        }
    }

    @MainActor
    private func removeEscapeMonitor() {
        if let monitor = escapeMonitor {
            NSEvent.removeMonitor(monitor)
            escapeMonitor = nil
        }
    }

    // MARK: - Positioning & Helpers

    private static func screen(for anchor: NSPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(anchor) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private static func initialFrame(
        near anchor: NSPoint,
        size: NSSize,
        in visibleFrame: NSRect
    ) -> NSRect {
        let margin = PopupLayout.screenMargin
        let maxWidth = max(200, visibleFrame.width - 2 * margin)
        let maxHeight = min(PopupLayout.maxHeight, max(140, visibleFrame.height - 2 * margin))

        let width = min(size.width, maxWidth)
        let height = min(size.height, maxHeight)

        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - width - margin)
        let clampedX = min(max(anchor.x - width / 2, minX), maxX)

        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - height - margin)

        let belowY = anchor.y - PopupLayout.cursorOffset - height
        let preferredY: CGFloat
        if belowY >= minY {
            preferredY = belowY
        } else {
            preferredY = anchor.y + PopupLayout.cursorOffset
        }
        let clampedY = min(max(preferredY, minY), maxY)

        return NSRect(x: clampedX, y: clampedY, width: width, height: height)
    }

    private static func resizedFrame(
        from currentFrame: NSRect,
        newHeight: CGFloat,
        in visibleFrame: NSRect
    ) -> NSRect {
        let margin = PopupLayout.screenMargin
        let maxHeight = min(PopupLayout.maxHeight, max(140, visibleFrame.height - 2 * margin))
        let clampedHeight = min(max(110, newHeight), maxHeight)

        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - currentFrame.width - margin)
        let clampedX = min(max(currentFrame.origin.x, minX), maxX)

        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - clampedHeight - margin)
        let desiredY = currentFrame.maxY - clampedHeight
        let clampedY = min(max(desiredY, minY), maxY)

        return NSRect(x: clampedX, y: clampedY, width: currentFrame.width, height: clampedHeight)
    }

    private static func findEditableTextField(in view: NSView) -> NSTextField? {
        if let textField = view as? NSTextField, textField.isEditable, textField.isEnabled {
            return textField
        }
        for subview in view.subviews {
            if let found = findEditableTextField(in: subview) {
                return found
            }
        }
        return nil
    }
}

// MARK: - Floating Key Panel

private final class PopupPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            onEscape?()
            return true
        }
        if super.performKeyEquivalent(with: event) {
            return true
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let key = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }

        if flags == .command {
            switch key {
            case "a":
                return NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: self)
            case "c":
                return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
            case "v":
                return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
            case "x":
                return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
            case "z":
                return NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
            default:
                break
            }
        } else if flags == [.command, .shift], key == "z" {
            return NSApp.sendAction(Selector(("redo:")), to: nil, from: self)
        }

        return false
    }
}
