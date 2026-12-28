import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut through Carbon's hot key API, which needs no Accessibility permission.
@MainActor
final class HotKey {
    private static var registry: [UInt32: HotKey] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerInstalled = false

    private let id: UInt32
    private let handler: @MainActor () -> Void
    private var ref: EventHotKeyRef?

    /// ⌥Space
    static let optionSpace = (keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey))
    /// ⌥⇧Space
    static let optionShiftSpace = (keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | shiftKey))

    /// Returns nil when the combination is already taken by another app.
    init?(keyCode: UInt32, modifiers: UInt32, handler: @escaping @MainActor () -> Void) {
        self.id = Self.nextID
        self.handler = handler
        Self.nextID += 1
        Self.installHandler()
        let hotKeyID = EventHotKeyID(signature: OSType(0x4953_4C44), id: id)   // 'ISLD'
        var ref: EventHotKeyRef?
        guard RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr else {
            return nil
        }
        self.ref = ref
        Self.registry[id] = self
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.registry[id] = nil
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let id = hotKeyID.id
            MainActor.assumeIsolated { HotKey.registry[id]?.handler() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
