import AppKit
import ApplicationServices

final class FloatingButtonController: FloatingTriggering {
    private static let dragThresholdPoints: CGFloat = 6.0
    private static let selectionCheckDelay: TimeInterval = 0.12
    private static let idleHideDelay: TimeInterval = 4.0

    var onActivate: ((NSPoint) -> Void)?

    private var _isEnabled = false
    var isEnabled: Bool {
        get {
            if Thread.isMainThread {
                return _isEnabled
            }
            return DispatchQueue.main.sync { _isEnabled }
        }
        set {
            if Thread.isMainThread {
                setEnabledOnMain(newValue)
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.setEnabledOnMain(newValue)
                }
            }
        }
    }

    private var panel: FloatingButtonPanel?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?

    private var pendingShowWorkItem: DispatchWorkItem?
    private var idleHideWorkItem: DispatchWorkItem?

    private var mouseDownLocation: NSPoint?
    private var mouseDownClickCount: Int = 0
    private var mouseDownIsShiftClick: Bool = false
    private var didDragDuringPress: Bool = false

    init() {}

    deinit {
        pendingShowWorkItem?.cancel()
        idleHideWorkItem?.cancel()

        let global = globalMonitor
        let local = localMonitor
        let observer = workspaceObserver
        let panelToClose = panel

        let cleanup = {
            if let global {
                NSEvent.removeMonitor(global)
            }
            if let local {
                NSEvent.removeMonitor(local)
            }
            if let observer {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
            panelToClose?.hideImmediately()
        }

        if Thread.isMainThread {
            cleanup()
        } else {
            DispatchQueue.main.async(execute: cleanup)
        }
    }

    // MARK: - Enable / Disable

    private func setEnabledOnMain(_ enabled: Bool) {
        guard enabled != _isEnabled else {
            if !enabled {
                removeMonitorsAndReset()
            }
            return
        }

        _isEnabled = enabled
        if enabled {
            startMonitoring()
            DebugLog.log("floatingButton: enabled")
        } else {
            removeMonitorsAndReset()
            DebugLog.log("floatingButton: disabled")
        }
    }

    private func startMonitoring() {
        removeMonitorsAndReset()

        let globalMask: NSEvent.EventTypeMask = [
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp,
            .rightMouseDown,
            .keyDown,
            .scrollWheel
        ]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: globalMask) { [weak self] event in
            self?.handleGlobalEvent(event)
        }

        let localMask: NSEvent.EventTypeMask = [
            .leftMouseDown,
            .rightMouseDown,
            .keyDown,
            .scrollWheel
        ]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: localMask) { [weak self] event in
            self?.handleLocalEvent(event) ?? event
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.dismissAndReset()
        }
    }

    private func removeMonitorsAndReset() {
        cancelPendingShow()
        cancelIdleHide()
        resetGestureState()
        hideButton()

        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
    }

    // MARK: - Event Handling

    private func handleGlobalEvent(_ event: NSEvent) {
        guard _isEnabled else { return }

        switch event.type {
        case .leftMouseDown:
            cancelPendingShow()
            hideButton()
            mouseDownLocation = NSEvent.mouseLocation
            mouseDownClickCount = event.clickCount
            mouseDownIsShiftClick = Self.isShiftClick(event.modifierFlags)
            didDragDuringPress = false

        case .leftMouseDragged:
            if mouseDownLocation != nil {
                didDragDuringPress = true
            }

        case .leftMouseUp:
            let upLocation = NSEvent.mouseLocation
            let downLocation = mouseDownLocation
            let downClickCount = mouseDownClickCount
            let downIsShiftClick = mouseDownIsShiftClick
            let hadDrag = didDragDuringPress
            resetGestureState()

            let isDragSelection: Bool
            if hadDrag, let downLocation {
                let distance = hypot(upLocation.x - downLocation.x, upLocation.y - downLocation.y)
                isDragSelection = distance >= Self.dragThresholdPoints
            } else {
                isDragSelection = false
            }

            let isMultiClickSelection = max(event.clickCount, downClickCount) >= 2
            let isShiftClickSelection = downIsShiftClick || Self.isShiftClick(event.modifierFlags)

            if isDragSelection || isMultiClickSelection || isShiftClickSelection {
                scheduleSelectionCheck(at: upLocation)
            }

        case .rightMouseDown, .keyDown, .scrollWheel:
            dismissAndReset()

        default:
            break
        }
    }

    private func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        guard _isEnabled else { return event }

        switch event.type {
        case .leftMouseDown:
            if let panel, panel.isVisible, event.window === panel {
                return event
            }
            dismissAndReset()

        case .rightMouseDown, .keyDown, .scrollWheel:
            dismissAndReset()

        default:
            break
        }

        return event
    }

    private func dismissAndReset() {
        cancelPendingShow()
        resetGestureState()
        hideButton()
    }

    private func resetGestureState() {
        mouseDownLocation = nil
        mouseDownClickCount = 0
        mouseDownIsShiftClick = false
        didDragDuringPress = false
    }

    private static func isShiftClick(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.shift, .command, .control, .option]) == .shift
    }

    // MARK: - Selection Check & Presentation

    private func scheduleSelectionCheck(at mouseUpPoint: NSPoint) {
        cancelPendingShow()

        let workItem = DispatchWorkItem { [weak self] in
            self?.pendingShowWorkItem = nil
            self?.evaluateAndShowIfAppropriate(at: mouseUpPoint)
        }
        pendingShowWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.selectionCheckDelay, execute: workItem)
    }

    private func cancelPendingShow() {
        pendingShowWorkItem?.cancel()
        pendingShowWorkItem = nil
    }

    private func evaluateAndShowIfAppropriate(at mouseUpPoint: NSPoint) {
        guard _isEnabled, AXIsProcessTrusted() else { return }
        guard let frontmostApp = NSWorkspace.shared.frontmostApplication else { return }
        guard !SelectionPresenceChecker.shouldIgnore(application: frontmostApp) else { return }

        let presence = SelectionPresenceChecker.checkSelection(in: frontmostApp)
        // Browsers (e.g. Google Docs canvas) often report "" even with a real selection.
        if presence == .empty && !SelectionPresenceChecker.isBrowser(frontmostApp) {
            return
        }

        showButton(near: mouseUpPoint)
    }

    private func ensurePanel() -> FloatingButtonPanel {
        if let existing = panel {
            return existing
        }

        let created = FloatingButtonPanel()
        created.onClick = { [weak self] in
            self?.handleButtonClick()
        }
        created.onHoverChange = { [weak self] hovering in
            self?.handleHoverChange(hovering)
        }
        panel = created
        return created
    }

    private func showButton(near mouseUpPoint: NSPoint) {
        let buttonPanel = ensurePanel()
        buttonPanel.show(near: mouseUpPoint)
        scheduleIdleHide()
    }

    private func hideButton() {
        cancelIdleHide()
        guard let panel, panel.isVisible else { return }
        panel.hideImmediately()
    }

    private func scheduleIdleHide() {
        cancelIdleHide()

        let workItem = DispatchWorkItem { [weak self] in
            self?.idleHideWorkItem = nil
            self?.hideButton()
        }
        idleHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleHideDelay, execute: workItem)
    }

    private func cancelIdleHide() {
        idleHideWorkItem?.cancel()
        idleHideWorkItem = nil
    }

    private func handleHoverChange(_ hovering: Bool) {
        guard let panel, panel.isVisible else { return }
        if hovering {
            cancelIdleHide()
        } else {
            scheduleIdleHide()
        }
    }

    private func handleButtonClick() {
        guard let panel else { return }
        let center = panel.centerInScreenCoordinates
        cancelPendingShow()
        resetGestureState()
        hideButton()
        DebugLog.log("floatingButton: activated at (\(Int(center.x)), \(Int(center.y)))")
        onActivate?(center)
    }
}
