#if os(macOS)
import AppKit
import Carbon.HIToolbox

/// A system-wide hotkey through the Carbon event API. It needs no accessibility permission and works in the sandbox.
final class HotKey {
    nonisolated(unsafe) private static var action: (() -> Void)?
    nonisolated(unsafe) private static var installed = false
    private var ref: EventHotKeyRef?
    private(set) var status: OSStatus = noErr

    /// Control + Option + Space by default.
    init(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(controlKey | optionKey), action: @escaping () -> Void) {
        HotKey.action = action
        if !HotKey.installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let s = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.action?() }
                return noErr
            }, 1, &spec, nil, nil)
            if s != noErr { status = s; return }
            HotKey.installed = true
        }
        let id = EventHotKeyID(signature: OSType(0x44554531), id: 1)      // 'DUE1'
        status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    deinit { if let ref { UnregisterEventHotKey(ref) } }
}
#endif
