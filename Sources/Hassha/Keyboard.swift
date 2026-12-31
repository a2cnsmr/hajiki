import AppKit
import Carbon.HIToolbox
import UtusiCore

/// グローバルショートカットのキー
struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    /// Carbon の修飾キー
    var modifiers: UInt32

    static let initial = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(shiftKey | optionKey))
    /// 開発版。utusi や配布版と同時に試せるよう、⌃ を足す
    static let development = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | shiftKey | optionKey))

    private static let symbols: [(flag: NSEvent.ModifierFlags, carbon: Int, label: String)] = [
        (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘"),
    ]
    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// 文字入力の邪魔にならないよう、⌘ ⌃ ⌥ のどれかを含む組み合わせだけを受け付ける
    init?(event: NSEvent) {
        guard !event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        let pressed = Self.symbols.filter { event.modifierFlags.contains($0.flag) }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(pressed.reduce(0) { $0 | $1.carbon }))
    }

    var label: String {
        let key = Self.names[Int(keyCode)] ?? KeyLayout.character(for: UInt16(keyCode))?.uppercased() ?? "Key \(keyCode)"
        return Self.symbols.filter { Int(modifiers) & $0.carbon != 0 }.map(\.label).joined() + key
    }

    /// macOS のショートカット（入力ソースの切り替えや Spotlight など）で使われているか
    var isUsedBySystem: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true
                && $0[kHISymbolicHotKeyCode] as? Int == Int(keyCode)
                && $0[kHISymbolicHotKeyModifiers] as? Int == Int(modifiers)
        }
    }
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
