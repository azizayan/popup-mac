import AppKit
import ApplicationServices
import Carbon
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let hotkeyKeyCode: UInt32 = 8 // 'C' (kVK_ANSI_C)
    private static let hotkeyModifiers: UInt32 = UInt32(controlKey | optionKey)
    private static let floatingButtonEnabledKey = "floatingButtonEnabled"
    private static let didShowOnboardingKey = "didShowOnboarding"
    private static let accessibilityPollInterval: TimeInterval = 1.0
    private static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )

    private var statusItem: NSStatusItem?
    private var askClaudeMenuItem: NSMenuItem?
    private var floatingButtonMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var accessibilityMenuItem: NSMenuItem?
    private var accessibilityWatcherTimer: Timer?
    private var isHotkeyRegistered = true
    private var isCapturingSelection = false
    private var hasShownAccessibilityAlert = false

    private let captureQueue = DispatchQueue(
        label: "com.local.claude-popup.selection-capture",
        qos: .userInitiated
    )
    private let hotkeyManager: HotkeyRegistering
    private let selectionReader: SelectionReading
    private let selectionReplacer: SelectionReplacing
    private let claudeClient: ClaudeStreaming
    private let popupController: PopupPresenting
    private let floatingButtonController: FloatingTriggering
    private var serviceProvider: ServiceProvider?

    override init() {
        UserDefaults.standard.register(defaults: [Self.floatingButtonEnabledKey: true])
        let replacer = SelectionReplacer()
        let client = ClaudeCLIClient()
        self.hotkeyManager = HotkeyManager()
        self.selectionReader = SelectionReader()
        self.selectionReplacer = replacer
        self.claudeClient = client
        self.popupController = PopupController(client: client, replacer: replacer)
        self.floatingButtonController = FloatingButtonController()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        checkAccessibilityOnLaunch()
        setupHotkey()
        setupFloatingButton()
        setupServices()

        DispatchQueue.main.async { [weak self] in
            self?.showOnboardingIfNeeded()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopAccessibilityWatcher()
        floatingButtonController.isEnabled = false
        hotkeyManager.unregister()
        popupController.close()
    }

    // MARK: - Status Item & Menu

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Claude Popup")
            image?.isTemplate = true
            button.image = image
        }

        let menu = NSMenu()
        menu.delegate = self

        let askItem = NSMenuItem(
            title: askClaudeMenuTitle(),
            action: #selector(handleAskClaudeMenuItem),
            keyEquivalent: ""
        )
        askItem.target = self
        menu.addItem(askItem)
        self.askClaudeMenuItem = askItem

        let backendItem = NSMenuItem(title: "Answer With", action: nil, keyEquivalent: "")
        let backendMenu = NSMenu(title: "Answer With")
        for backend in Backend.allCases {
            let option = NSMenuItem(
                title: backend.menuTitle,
                action: #selector(handleSelectBackendMenuItem(_:)),
                keyEquivalent: ""
            )
            option.target = self
            option.representedObject = backend.rawValue
            backendMenu.addItem(option)
        }
        backendItem.submenu = backendMenu
        menu.addItem(backendItem)
        self.backendMenu = backendMenu
        syncBackendMenu()

        menu.addItem(.separator())

        let floatingButtonItem = NSMenuItem(
            title: "Show Floating Button",
            action: #selector(handleToggleFloatingButtonMenuItem),
            keyEquivalent: ""
        )
        floatingButtonItem.target = self
        floatingButtonItem.state = isFloatingButtonPreferenceEnabled ? .on : .off
        menu.addItem(floatingButtonItem)
        self.floatingButtonMenuItem = floatingButtonItem

        let launchAtLoginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(handleToggleLaunchAtLoginMenuItem),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)
        self.launchAtLoginMenuItem = launchAtLoginItem
        syncLaunchAtLoginMenuItem()

        let accessibilityItem = NSMenuItem(
            title: accessibilityMenuTitle(),
            action: #selector(handleAccessibilityMenuItem),
            keyEquivalent: ""
        )
        accessibilityItem.target = self
        menu.addItem(accessibilityItem)
        self.accessibilityMenuItem = accessibilityItem

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit",
            action: #selector(handleQuitMenuItem),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    private var backendMenu: NSMenu?

    private func syncBackendMenu() {
        let current = Backend.current
        for item in backendMenu?.items ?? [] {
            item.state = (item.representedObject as? String) == current.rawValue ? .on : .off
        }
    }

    @objc private func handleSelectBackendMenuItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let backend = Backend(rawValue: raw) else { return }
        Backend.current = backend
        DebugLog.log("backend: \(backend.rawValue)")
        syncBackendMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        syncBackendMenu()
        refreshMenuTitles()
        syncFloatingButtonState()
        if !AXIsProcessTrusted() {
            startAccessibilityWatcherIfNeeded()
        }
    }

    private func refreshMenuTitles() {
        askClaudeMenuItem?.title = askClaudeMenuTitle()
        accessibilityMenuItem?.title = accessibilityMenuTitle()
        syncLaunchAtLoginMenuItem()
    }

    private func askClaudeMenuTitle() -> String {
        isHotkeyRegistered
            ? "Ask Claude (⌃⌥C)"
            : "Ask Claude (⌃⌥C unavailable — in use by another app)"
    }

    private func accessibilityMenuTitle() -> String {
        let status = isAccessibilityTrusted(prompt: false) ? "Granted" : "Not granted"
        return "Accessibility permission… (\(status))"
    }

    private func syncLaunchAtLoginMenuItem() {
        launchAtLoginMenuItem?.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }

    // MARK: - Hotkey & Services Wiring

    private func setupHotkey() {
        hotkeyManager.onTrigger = { [weak self] in
            self?.triggerPopupFromCurrentSelection(fromHotkey: true)
        }
        let registered = hotkeyManager.register(keyCode: Self.hotkeyKeyCode, modifiers: Self.hotkeyModifiers)
        isHotkeyRegistered = registered
        if !registered {
            DebugLog.log("hotkey: registration failed for keyCode=\(Self.hotkeyKeyCode) modifiers=\(Self.hotkeyModifiers)")
        }
        refreshMenuTitles()
    }

    private func setupFloatingButton() {
        floatingButtonController.onActivate = { [weak self] anchor in
            self?.triggerPopupFromCurrentSelection(fromHotkey: false, anchor: anchor)
        }
        syncFloatingButtonState()
    }

    private var isFloatingButtonPreferenceEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.floatingButtonEnabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Self.floatingButtonEnabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.floatingButtonEnabledKey)
        }
    }

    private func syncFloatingButtonState() {
        let preferenceEnabled = isFloatingButtonPreferenceEnabled
        floatingButtonMenuItem?.state = preferenceEnabled ? .on : .off
        floatingButtonController.isEnabled = preferenceEnabled && AXIsProcessTrusted()
    }

    private func setupServices() {
        let provider = ServiceProvider { [weak self] text, sourceApp, anchor in
            self?.presentPopup(text: text, sourceApp: sourceApp, anchor: anchor)
        }
        self.serviceProvider = provider
        NSApp.servicesProvider = provider
        NSUpdateDynamicServices()
    }

    // MARK: - Accessibility & Onboarding

    private func checkAccessibilityOnLaunch() {
        if !isAccessibilityTrusted(prompt: false) {
            _ = isAccessibilityTrusted(prompt: true)
            startAccessibilityWatcherIfNeeded()
        }
    }

    private func isAccessibilityTrusted(prompt: Bool) -> Bool {
        AccessibilityPermission.isTrusted(prompt: prompt)
    }

    private func startAccessibilityWatcherIfNeeded() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.startAccessibilityWatcherIfNeeded()
            }
            return
        }

        guard !AXIsProcessTrusted() else {
            stopAccessibilityWatcher()
            return
        }

        guard accessibilityWatcherTimer == nil else { return }

        let timer = Timer(timeInterval: Self.accessibilityPollInterval, repeats: true) { [weak self] _ in
            self?.pollAccessibilityTrust()
        }
        RunLoop.main.add(timer, forMode: .common)
        accessibilityWatcherTimer = timer
        DebugLog.log("accessibility: started trust watcher")
    }

    private func stopAccessibilityWatcher() {
        accessibilityWatcherTimer?.invalidate()
        accessibilityWatcherTimer = nil
    }

    private func pollAccessibilityTrust() {
        guard AXIsProcessTrusted() else { return }

        stopAccessibilityWatcher()
        DebugLog.log("accessibility: permission granted; stopping watcher, syncing floating button and menu")
        syncFloatingButtonState()
        refreshMenuTitles()
    }

    private func showOnboardingIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.didShowOnboardingKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.didShowOnboardingKey)
        DebugLog.log("onboarding: showing first-run alert")

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Welcome to Claude Popup"
        alert.informativeText = "Select text anywhere, then press ⌃⌥C, click the ✦ floating button, or right-click → Services → Ask Claude.\n\nAccessibility permission is needed for the hotkey and floating button."
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Later")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn, let url = Self.accessibilitySettingsURL {
            DebugLog.log("onboarding: opening Accessibility Settings")
            NSWorkspace.shared.open(url)
        }
    }

    private func showAccessibilityPermissionAlertIfNeeded() {
        guard !hasShownAccessibilityAlert else { return }
        hasShownAccessibilityAlert = true

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Accessibility Permission Required"
        alert.informativeText = "Selected text could not be read because Accessibility permission is missing or stale. After a rebuild, macOS requires removing and re-adding Claude Popup in System Settings > Privacy & Security > Accessibility."
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Dismiss")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn, let url = Self.accessibilitySettingsURL {
            NSWorkspace.shared.open(url)
        }
    }

    private func showLaunchAtLoginErrorAlert(_ error: Error, enabling: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = enabling
            ? "Could Not Enable Launch at Login"
            : "Could Not Disable Launch at Login"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - Actions

    @objc private func handleAskClaudeMenuItem() {
        triggerPopupFromCurrentSelection(fromHotkey: false)
    }

    @objc private func handleToggleFloatingButtonMenuItem() {
        isFloatingButtonPreferenceEnabled.toggle()
        syncFloatingButtonState()
    }

    @objc private func handleToggleLaunchAtLoginMenuItem() {
        let service = SMAppService.mainApp
        let shouldEnable = service.status != .enabled
        do {
            if shouldEnable {
                try service.register()
                DebugLog.log("launchAtLogin: registered (status=\(service.status.rawValue))")
            } else {
                try service.unregister()
                DebugLog.log("launchAtLogin: unregistered (status=\(service.status.rawValue))")
            }
        } catch {
            DebugLog.log("launchAtLogin: failed to \(shouldEnable ? "enable" : "disable"): \(error.localizedDescription)")
            showLaunchAtLoginErrorAlert(error, enabling: shouldEnable)
        }
        syncLaunchAtLoginMenuItem()
    }

    @objc private func handleAccessibilityMenuItem() {
        if !isAccessibilityTrusted(prompt: true) {
            startAccessibilityWatcherIfNeeded()
            if let url = Self.accessibilitySettingsURL {
                NSWorkspace.shared.open(url)
            }
        } else {
            stopAccessibilityWatcher()
        }
        refreshMenuTitles()
        syncFloatingButtonState()
    }

    @objc private func handleQuitMenuItem() {
        NSApp.terminate(nil)
    }

    private func triggerPopupFromCurrentSelection(fromHotkey: Bool, anchor: NSPoint? = nil) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.triggerPopupFromCurrentSelection(fromHotkey: fromHotkey, anchor: anchor)
            }
            return
        }

        guard !isCapturingSelection else {
            DebugLog.log("trigger: ignored re-entrant trigger while selection capture is running")
            return
        }

        isCapturingSelection = true
        let frontmost = NSWorkspace.shared.frontmostApplication
        let sourceApp = (frontmost == .current) ? nil : frontmost
        let resolvedAnchor = anchor ?? NSEvent.mouseLocation
        let reader = selectionReader

        captureQueue.async { [weak self] in
            let rawSelection = reader.readSelection()
            let selectedText = rawSelection ?? ""

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isCapturingSelection = false
                self.presentPopup(text: selectedText, sourceApp: sourceApp, anchor: resolvedAnchor)

                if fromHotkey && selectedText.isEmpty && !AXIsProcessTrusted() {
                    self.startAccessibilityWatcherIfNeeded()
                    self.showAccessibilityPermissionAlertIfNeeded()
                }
            }
        }
    }

    private func presentPopup(text: String, sourceApp: NSRunningApplication?, anchor: NSPoint) {
        let context = SelectionContext(text: text, sourceApp: sourceApp, anchor: anchor)
        popupController.show(context)
    }
}
