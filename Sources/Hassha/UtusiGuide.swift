import AppKit
import HasshaCore

/// utusi からの取り込みの案内と、同時に起動している時のお知らせ（SPEC 6.3）
struct UtusiGuide {
    let importer: UtusiImport
    let settings: Settings
    let focus: AppFocus

    /// 記録を始める前に呼ぶ。false なら、何も始めずに hassha を終了する
    func offerImport() -> Bool {
        var problem: String?
        while importer.shouldOffer {
            let isRunning = !Self.running.isEmpty
            let alert = NSAlert()
            alert.messageText = "utusi のデータを取り込みますか？"
            alert.informativeText = (problem.map { "⚠️ \($0)\n\n" } ?? "") + """
                スニペット、クリップボード履歴、「記録しないアプリ」の設定を引き継ぎます。utusi のデータは変わりません。

                取り込めるのは、hassha にスニペットと履歴がない今だけです。取り込まずに始めると、後から取り込めなくなります。
                """ + (isRunning ? "\n\nutusi が起動中です。取り込むには、utusi を終了する必要があります。" : "")
            alert.addButton(withTitle: isRunning ? "utusi を終了して取り込む" : "取り込む")
            alert.addButton(withTitle: "取り込まずに始める")
            alert.addButton(withTitle: "hassha を終了")
            switch focus.run(alert) {
            case .alertFirstButtonReturn:
                guard Self.quitUtusi() else {
                    problem = "utusi を終了できませんでした。編集中の内容がないか確かめてください。"
                    continue
                }
                do {
                    let result = try importer.run()
                    settings.excludedApps = result.excludedApps
                    if let count = result.unreadableHistoryCount, count > 0 { tellUnreadable(count) }
                    return true
                } catch {
                    problem = "取り込めませんでした。どちらのデータも変わっていません。もう一度お試しください。"
                }
            case .alertSecondButtonReturn: return true
            default: return false
            }
        }
        return true
    }

    private func tellUnreadable(_ count: Int) {
        let alert = NSAlert()
        alert.messageText = "取り込みました。ただし、履歴の\(count)件は中身を開けません"
        alert.informativeText = "utusi に保存されていたファイルがないか、壊れているためです。utusi でも開けません。ほかのデータはすべて取り込みました。"
        _ = focus.run(alert)
    }

    func warnIfRunning() {
        guard !Self.running.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "utusi も起動しています"
        alert.informativeText = "同じコピーが両方の履歴に記録され、呼び出しのショートカットも重なることがあります。どちらか一方だけを使ってください。"
        alert.addButton(withTitle: "utusi を終了")
        alert.addButton(withTitle: "このまま使う")
        if focus.run(alert) == .alertFirstButtonReturn { _ = Self.quitUtusi() }
    }

    private static var running: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: UtusiImport.bundleID)
    }

    /// 普通の終了を頼み、5秒まで待つ。強制終了はしない
    private static func quitUtusi() -> Bool {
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
    init(bundleID: String, onLaunch: @escaping () -> Void) {
        observation = NSWorkspace.shared.observe(\.runningApplications, options: .new) { _, change in
            guard change.kind == .insertion, change.newValue?.contains(where: { $0.bundleIdentifier == bundleID }) == true else { return }
            DispatchQueue.main.async(execute: onLaunch)
        }
    }
}
