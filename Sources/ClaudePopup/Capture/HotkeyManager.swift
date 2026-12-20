import Carbon
import Foundation

final class HotkeyManager: HotkeyRegistering {
    var onTrigger: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyID: EventHotKeyID?

    private static let signature: OSType = 0x434C5050 // 'CLPP'
    private static let idLock = NSLock()
    private static var nextID: UInt32 = 1

    init() {}

    deinit {
        unregister()
    }

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        unregister()

        let id = EventHotKeyID(signature: Self.signature, id: Self.allocateID())
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        var handlerRef: EventHandlerRef?
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.hotKeyCallback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        guard installStatus == noErr, let handlerRef else {
            return false
        }

        var registeredRef: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &registeredRef
        )
        guard registerStatus == noErr, let registeredRef else {
            RemoveEventHandler(handlerRef)
            return false
        }

        self.eventHandlerRef = handlerRef
        self.hotKeyRef = registeredRef
        self.hotKeyID = id
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        hotKeyID = nil
    }

    private func handleHotKeyEvent(_ event: EventRef) -> OSStatus {
        guard let expectedID = hotKeyID else {
            return OSStatus(eventNotHandledErr)
        }

        var pressedID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &pressedID
        )
        guard status == noErr,
              pressedID.signature == expectedID.signature,
              pressedID.id == expectedID.id else {
            return OSStatus(eventNotHandledErr)
        }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.hotKeyRef != nil else { return }
            self.onTrigger?()
        }
        return noErr
    }

    private static let hotKeyCallback: EventHandlerUPP = { _, event, userData -> OSStatus in
        guard let userData, let event else {
            return OSStatus(eventNotHandledErr)
        }
        let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
        return manager.handleHotKeyEvent(event)
    }

    private static func allocateID() -> UInt32 {
        idLock.lock()
        defer { idLock.unlock() }
        let id = nextID
        nextID &+= 1
        if nextID == 0 {
            nextID = 1
        }
        return id
    }
}
