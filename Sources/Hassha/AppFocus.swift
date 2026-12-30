import AppKit

/// 確認やパスワードの入力を出す時に hassha を前面にし、閉じたら直前のアプリに戻す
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

    /// 前面に出して確認を出し、閉じたら戻す
    func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        take()
        defer { giveBack() }
        return alert.runModal()
    }
}
