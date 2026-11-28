import Carbon
import EkibenCore
import Foundation

/// A registered system hotkey, without a keyboard event tap or accessibility permission.
@MainActor
final class Hotkey {
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: (@MainActor () -> Void)?

    func configure(_ settings: HotkeySettings, action: @escaping @MainActor () -> Void) throws {
        stop()
        guard settings.enabled else { return }
        self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard status == noErr, identifier.signature == 0x454b424e else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in owner.action?() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { stop(); throw RegistrationError(status: status) }
        let registered = RegisterEventHotKey(settings.keyCode, settings.modifiers,
            EventHotKeyID(signature: 0x454b424e, id: 1), GetApplicationEventTarget(), 0, &hotkey)
        guard registered == noErr else { stop(); throw RegistrationError(status: registered) }
    }

    func stop() {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let handler { RemoveEventHandler(handler) }
        hotkey = nil; handler = nil; action = nil
    }

    isolated deinit { stop() }

    struct RegistrationError: Error, LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Could not register the shortcut (macOS error \(status)). It may already be in use." }
    }
}
