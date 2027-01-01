import AppKit
import HajikiCore
import UtusiCore

/// アプリとコマンドを起動する。失敗した時と、ペーストできなかった時だけ知らせる（SPEC 4.3）
final class Launcher {
    private let runner = CommandRunner()
    private let toast: Toast

    init(toast: Toast) { self.toast = toast }

    /// 起動中なら前面に出す
    func open(_ app: InstalledApp) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration()) { [toast] _, error in
            guard error != nil else { return }
            DispatchQueue.main.async { toast.show("「\(app.name)」を起動できませんでした") }
        }
    }

    func run(_ command: Command) {
        runner.run(command.entry) { [toast] failure in
            guard let failure else { return }
            DispatchQueue.main.async { toast.show(Self.message(command.title, failure)) }
        }
    }

    func report(_ outcome: Paster.Outcome) {
        switch outcome {
        case .pasted: break
        case .notAllowed: toast.show("コピーしました（自動でペーストするには、アクセシビリティの許可が必要です）")
        case .clipboardChanged: toast.show("クリップボードが書き換えられたため、ペーストしませんでした")
        case .callerUnavailable: toast.show("コピーしました")
        }
    }

    static func message(_ title: String, _ failure: CommandRunner.Failure) -> String {
        let reason = switch failure {
        case .couldNotStart: "シェルを起動できませんでした"
        case .exitCode(127): "コマンドが見つかりません（終了コード 127）"
        case .exitCode(let code): "終了コード \(code)"
        case .signal(let signal): "途中で止められました（シグナル \(signal)）"
        }
        return "「\(title.prefix(30))」が失敗しました: \(reason)"
    }
}

/// 画面の上に数秒だけ出すお知らせ。作業中のアプリからフォーカスを奪わない。
/// 別のスレッドに渡してよいが、使うのはメインスレッドだけ
final class Toast: @unchecked Sendable {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let label = NSTextField(wrappingLabelWithString: "")
    private var hiding: DispatchWorkItem?

    init() {
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        panel.contentView = background
        label.font = .systemFont(ofSize: 13)
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: background.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 18),
            label.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -18),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
        ])
    }

    var contentView: NSView { panel.contentView! }
    func prepare(_ text: String) {
        label.stringValue = text
        label.preferredMaxLayoutWidth = 420
        panel.setContentSize(panel.contentView!.fittingSize)
    }

    func show(_ text: String) {
        prepare(text)
        let mouse = NSEvent.mouseLocation
        guard let f = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.maxY - panel.frame.height - 12))
        panel.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        hiding?.cancel()
        let work = DispatchWorkItem { [panel] in panel.orderOut(nil) }
        hiding = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }
}
