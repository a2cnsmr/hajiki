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
