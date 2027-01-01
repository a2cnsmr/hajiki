import AppKit

/// 確認やパスワードの入力を出す時に hajiki を前面にし、閉じたら直前のアプリに戻す
final class AppFocus {
    private var previous: NSRunningApplication?

    func take() {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front != .current { previous = front }
        // 他のアプリを前面にしたままパネルを開くので、引数のない activate() では macOS に断られる
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 他のアプリに切り替えた後なら、何もしない
    func giveBack() {
        guard NSApp.isActive, let previous, !previous.isTerminated else { return }
        previous.activate()
    }

    /// 前面に出して確認を出し、閉じたら戻す。設定画面などを使っている時は、そのまま続けられるよう戻さない
    func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let isInUse = NSApp.isActive && NSApp.keyWindow != nil
        take()
        defer { if !isInUse { giveBack() } }
        return alert.runModal()
    }
}
