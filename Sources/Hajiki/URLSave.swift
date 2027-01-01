import AppKit
import MadoriEngine

/// URL から頼まれた間取りの保存（SPEC 4.6）。
/// URL は Web ページからも呼べ、保存済みの間取りの上書きは取り消せないので、確認してから保存する
@MainActor
final class URLSave {
    enum Target: Equatable {
        case all, app(name: String), window(appName: String)

        var label: String {
            switch self {
            case .all: "すべてのウィンドウ"
            case .app(let name): "「\(name)」のすべてのウィンドウ"
            case .window(let name): "「\(name)」で使っているウィンドウ"
            }
        }
    }

    typealias App = (pid: pid_t, name: String)

    private let front: () -> App?
    private let asks: (Target) -> Bool
    /// 尋ねている間と、その直前だけ入っている
    private var ask: (() -> Void)?
    var isAsking: Bool { ask != nil }

    /// - Parameter front: 作業中のアプリ。分からなければ nil
    init(front: @escaping () -> App? = URLSave.workingApp, asks: @escaping (Target) -> Bool) {
        self.front = front
        self.asks = asks
    }

    /// 確認している間に届いたものは無視する。続けて呼ばれても、確認を何度も出さない
    /// - Returns: 保存する対象のアプリが分からなければ false
    func request(scope: String?, save: @escaping (StoreScope) -> Void) -> Bool {
        guard !isAsking else { return true }
        // 確認を出すと hajiki が前面になるので、先に覚えておく
        let target: Target, storeScope: StoreScope
        switch scope {
        case "app", "window":
            guard let app = front() else { return false }
            (target, storeScope) = scope == "app" ? (.app(name: app.name), .app(pid: app.pid)) : (.window(appName: app.name), .window(pid: app.pid))
        default: (target, storeScope) = (.all, .all)
        }
        ask = { [asks] in if asks(target) { save(storeScope) } }
        // 一度に届いた残りの URL を無視してから尋ねる。
        // DispatchQueue.main.async で尋ねると、答えるまで、ほかのメインスレッドの処理が止まる
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                self?.ask?()
                self?.ask = nil
            }
        }
        return true
    }

    nonisolated static func workingApp() -> App? {
        guard let app = AppFocus.workingApp else { return nil }
        return (app.processIdentifier, app.localizedName ?? "名前のないアプリ")
    }

    /// Enter では保存しない。ほかの操作をしている時に突然出るので、そのまま押してしまうことがある
    static func makeAlert(_ target: Target) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "今のウィンドウ配置を保存しますか？"
        alert.informativeText = """
            ほかのアプリか Web ページが、URL を使って保存しようとしています。心当たりがなければ、保存しないでください。

            対象: \(target.label)
            保存済みの間取りがあれば上書きし、元に戻せません。
            """
        alert.addButton(withTitle: "保存").keyEquivalent = ""
        alert.addButton(withTitle: "保存しない").keyEquivalent = "\u{1b}"
        return alert
    }
}
