import AppKit
import Carbon.HIToolbox

/// グローバルショートカットのキー
struct HotKey: Equatable {
    var keyCode: UInt32
    /// Carbon の修飾キー
    var modifiers: UInt32
    var label: String

    static let initial = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(shiftKey | optionKey), label: "⌥⇧Space")
    /// 開発版。utusi や配布版と同時に試せるよう、⌃ を足す
    static let development = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | shiftKey | optionKey), label: "⌃⌥⇧Space")
}

/// グローバルショートカットの登録。押されたキーは ID で区別する。キー入力の監視はしない
final class HotKeyCenter {
    private static let signature: OSType = 0x4853_5348 // HSSH
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == HotKeyCenter.signature else { return OSStatus(eventNotHandledErr) }
            Unmanaged<HotKeyCenter>.fromOpaque(user!).takeUnretainedValue().actions[id.id]?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func register(_ key: HotKey, id: UInt32, onPress: @escaping () -> Void) -> Bool {
        unregister(id: id)
        var ref: EventHotKeyRef?
        guard RegisterEventHotKey(key.keyCode, key.modifiers, EventHotKeyID(signature: Self.signature, id: id),
                                  GetApplicationEventTarget(), 0, &ref) == noErr, let ref else { return false }
        refs[id] = ref
        actions[id] = onPress
        return true
    }

    func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        actions[id] = nil
    }
}

/// 最初の画面の間だけ英数入力にする
final class InputSourceSwitcher {
    private var saved: TISInputSource?

    func useASCII() {
        guard saved == nil, let ascii = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() else { return }
        saved = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        TISSelectInputSource(ascii)
    }

    func restore() {
        if let saved { TISSelectInputSource(saved) }
        saved = nil
    }
}
