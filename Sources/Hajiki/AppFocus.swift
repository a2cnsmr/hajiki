import AppKit

/// 確認やパスワードの入力を出す時に hajiki を前面にし、閉じたら直前のアプリに戻す
final class AppFocus {
    private var previous: NSRunningApplication?

    /// 作業中のアプリ。URL を開くと、届く前に macOS が hajiki を前面にする。
    /// hajiki はメニューバーを持たないので、その時はメニューバーに残っているアプリを使う
    static var workingApp: NSRunningApplication? {
        let workspace = NSWorkspace.shared
        let app = workspace.frontmostApplication == .current ? workspace.menuBarOwningApplication : workspace.frontmostApplication
        return app == .current ? nil : app
    }

    func take() {
        if let app = Self.workingApp { previous = app }
        // 他のアプリを前面にしたままパネルを開くので、引数のない activate() では macOS に断られる
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 他のアプリに切り替えた後なら、何もしない
    func giveBack() {
        guard NSApp.isActive, let previous, !previous.isTerminated else { return }
        previous.activate()
    }

    /// URL を開いたことで前面に出ただけなら、元のアプリに戻す。戻さないと、キー入力がどこにも届かない
    func giveBackAfterURL() {
        guard NSApp.isActive, NSApp.keyWindow == nil else { return }
        Self.workingApp?.activate()
    }

    /// 前面に出して確認を出し、閉じたら戻す。設定画面などを使っている時は、そのまま続けられるよう戻さない
    func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let isInUse = NSApp.isActive && NSApp.keyWindow != nil
        take()
        defer { if !isInUse { giveBack() } }
        return alert.runModal()
    }
}
