import Combine
import Foundation
import SunpoHUD

/// ウィンドウサイズ表示の切り替えと、sunpo と同時に使っている時のお知らせ（SPEC 4.7）
final class SizeDisplay {
    /// 開発版の Sunpo_dev も、同じように二重に表示される
    static let sunpo = OtherApp(bundleIDs: ["local.sunpo.app", "local.sunpo.app.dev"])

    private let tracker = ResizeTracker()
    private var subscription: AnyCancellable?

    var isRunning: Bool { tracker.isRunning }

    init(settings: Settings, overlap: OverlapWarning) {
        // 今の設定でも一度呼ばれるので、起動した時にもここで始まる
        subscription = settings.$showsSize.removeDuplicates().sink { [tracker] isOn in
            guard isOn else { return tracker.stop() }
            tracker.start()
            // メニューや設定画面の操作が終わってから知らせる
            DispatchQueue.main.async { overlap.check() }
        }
    }
}
