import AppKit

/// 機能が重なる、元の単体アプリ。同時に起動していないかを調べ、終了を頼む
struct OtherApp {
    let bundleIDs: [String]

    var running: [NSRunningApplication] {
        bundleIDs.flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
    }

    /// 普通の終了を頼み、5秒まで待つ。強制終了はしない
    func quit() -> Bool {
        running.forEach { $0.terminate() }
        let limit = Date().addingTimeInterval(5)
        while !running.isEmpty, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        return running.isEmpty
    }
}

/// アプリが後から起動したことを知らせる。
/// 起動の通知（didLaunchApplicationNotification）は、utusi のようなメニューバーのアプリでは届かないので使わない
final class LaunchWatcher {
    private var observation: NSKeyValueObservation?

    /// `onLaunch` はメインスレッドで呼ぶ
    init(_ app: OtherApp, onLaunch: @escaping () -> Void) {
        observation = NSWorkspace.shared.observe(\.runningApplications, options: .new) { _, change in
            guard change.kind == .insertion,
                  change.newValue?.contains(where: { app.bundleIDs.contains($0.bundleIdentifier ?? "") }) == true else { return }
            DispatchQueue.main.async(execute: onLaunch)
        }
    }
}

/// 同じ機能を持つ元のアプリと同時に使っている時のお知らせ
final class OverlapWarning {
    enum Answer { case quitOther, turnOff, keepBoth }

    private let isOn: () -> Bool
    private let turnOff: () -> Void
    private let isOtherRunning: () -> Bool
    private let quitOther: () -> Void
    private let ask: () -> Answer
    private var watcher: LaunchWatcher?
    private var isAsking = false

    init(isOn: @escaping () -> Bool, turnOff: @escaping () -> Void, isOtherRunning: @escaping () -> Bool,
         quitOther: @escaping () -> Void, ask: @escaping () -> Answer) {
        self.isOn = isOn
        self.turnOff = turnOff
        self.isOtherRunning = isOtherRunning
        self.quitOther = quitOther
        self.ask = ask
    }

    /// ログイン時など、`app` が後から起動した時も知らせる
    convenience init(_ app: OtherApp, isOn: @escaping () -> Bool, turnOff: @escaping () -> Void, ask: @escaping () -> Answer) {
        self.init(isOn: isOn, turnOff: turnOff, isOtherRunning: { !app.running.isEmpty }, quitOther: { _ = app.quit() }, ask: ask)
        watcher = LaunchWatcher(app) { [weak self] in self?.check() }
    }

    func check() {
        // 知らせている間に相手が起動し直しても、重ねて出さない
        guard isOn(), isOtherRunning(), !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        switch ask() {
        case .quitOther: quitOther()
        case .turnOff: turnOff()
        case .keepBoth: break
        }
    }

    static func ask(_ focus: AppFocus, name: String, problem: String, feature: String) -> Answer {
        let alert = NSAlert()
        alert.messageText = "\(name) も起動しています"
        alert.informativeText = "\(problem)どちらか一方だけを使ってください。"
        alert.addButton(withTitle: "\(name) を終了")
        alert.addButton(withTitle: "hassha の\(feature)をオフにする")
        alert.addButton(withTitle: "このまま使う")
        switch focus.run(alert) {
        case .alertFirstButtonReturn: return .quitOther
        case .alertSecondButtonReturn: return .turnOff
        default: return .keepBoth
        }
    }
}
