import AppKit
import Combine
import SunpoHUD

/// ウィンドウサイズ表示の切り替えと、sunpo と同時に使っている時のお知らせ（SPEC 4.7）
final class SizeDisplay {
    enum Answer { case quitSunpo, turnOff, keepBoth }

    /// 開発版の Sunpo_dev も、同じように二重に表示される
    static let sunpo = OtherApp(bundleIDs: ["local.sunpo.app", "local.sunpo.app.dev"])

    private let settings: Settings
    private let isSunpoRunning: () -> Bool
    private let quitSunpo: () -> Void
    private let ask: () -> Answer
    private let tracker = ResizeTracker()
    private var subscription: AnyCancellable?
    private var watcher: LaunchWatcher?
    private var isAsking = false

    var isRunning: Bool { tracker.isRunning }

    convenience init(settings: Settings, focus: AppFocus) {
        self.init(settings: settings, isSunpoRunning: { !Self.sunpo.running.isEmpty }, quitSunpo: { _ = Self.sunpo.quit() },
                  ask: { Self.ask(focus) })
        // ログイン時など、sunpo が後から起動した時も知らせる
        watcher = LaunchWatcher(Self.sunpo) { [weak self] in self?.warnIfDoubled() }
    }

    init(settings: Settings, isSunpoRunning: @escaping () -> Bool, quitSunpo: @escaping () -> Void, ask: @escaping () -> Answer) {
        self.settings = settings
        self.isSunpoRunning = isSunpoRunning
        self.quitSunpo = quitSunpo
        self.ask = ask
        // 今の設定でも一度呼ばれるので、起動した時にもここで始まる
        subscription = settings.$showsSize.removeDuplicates().sink { [weak self] isOn in
            guard let self else { return }
            guard isOn else { return tracker.stop() }
            tracker.start()
            // メニューや設定画面の操作が終わってから知らせる
            DispatchQueue.main.async { [weak self] in self?.warnIfDoubled() }
        }
    }

    private func warnIfDoubled() {
        // 知らせている間に sunpo が起動し直しても、重ねて出さない
        guard settings.showsSize, isSunpoRunning(), !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        switch ask() {
        case .quitSunpo: quitSunpo()
        case .turnOff: settings.showsSize = false
        case .keepBoth: break
        }
    }

    private static func ask(_ focus: AppFocus) -> Answer {
        let alert = NSAlert()
        alert.messageText = "Sunpo も起動しています"
        alert.informativeText = "ウィンドウをリサイズしている間、サイズが二重に表示されます。どちらか一方だけを使ってください。"
        alert.addButton(withTitle: "Sunpo を終了")
        alert.addButton(withTitle: "hassha のサイズ表示をオフにする")
        alert.addButton(withTitle: "このまま使う")
        switch focus.run(alert) {
        case .alertFirstButtonReturn: return .quitSunpo
        case .alertSecondButtonReturn: return .turnOff
        default: return .keepBoth
        }
    }
}
