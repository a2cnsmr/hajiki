import AppKit
import HasshaCore
import UtusiCore

/// アップデートの確認（SPEC 6.4）。メニューから選んだ時だけ調べ、ダウンロードと置き換えは利用者に任せる
@MainActor
final class UpdateGuide {
    struct Message {
        var title: String
        var text: String
        var isProblem = false
        /// 新しい版のページ
        var page: URL?
    }

    private let focus: AppFocus
    private(set) var isChecking = false

    init(focus: AppFocus) { self.focus = focus }

    func check() {
        guard !isChecking else { return }
        isChecking = true
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        Task {
            defer { isChecking = false }
            let message: Message
            do {
                message = Self.message(for: .success(try await HasshaUpdate.check(current: current)), current: current)
            } catch {
                message = Self.message(for: .failure(error), current: current)
            }
            show(message)
        }
    }

    static func message(for result: Result<UpdateCheckResult, Error>, current: String?) -> Message {
        let current = "今のバージョンは \(current ?? "?") です。"
        switch result {
        case .success(.newer(let latest)):
            return Message(title: "新しいバージョン \(latest.version) があります", text: """
                \(current)

                リリースのページから zip をダウンロードし、hassha を終了してから、「アプリケーション」の hassha を置き換えてください。
                """, page: latest.pageURL)
        case .success(.upToDate(let latest)):
            return Message(title: "最新のバージョンです", text: "\(current)公開中の最新の正式版は \(latest.version) です。")
        case .success(.noRelease):
            return Message(title: "公開中の正式版はまだありません", text: current)
        case .failure(UpdateCheckError.unknownCurrentVersion):
            return Message(title: "アップデートを確認できませんでした", text: "このアプリのバージョンが分かりません。", isProblem: true)
        case .failure(UpdateCheckError.badResponse(let status)):
            return Message(title: "アップデートを確認できませんでした",
                           text: "GitHub から情報を取得できませんでした（\(status)）。時間をおいて、もう一度お試しください。", isProblem: true)
        case .failure:
            return Message(title: "アップデートを確認できませんでした",
                           text: "GitHub に接続できませんでした。ネットワークの接続を確かめて、もう一度お試しください。", isProblem: true)
        }
    }

    private func show(_ message: Message) {
        let alert = NSAlert()
        alert.messageText = message.title
        alert.informativeText = message.text
        if message.isProblem { alert.alertStyle = .warning }
        if message.page != nil { alert.addButton(withTitle: "リリースのページを開く") }
        alert.addButton(withTitle: message.page == nil ? "OK" : "閉じる")
        let answer = focus.run(alert)
        // 確認を閉じて直前のアプリに戻した後に、ブラウザを前面に出す
        if let page = message.page, answer == .alertFirstButtonReturn { NSWorkspace.shared.open(page) }
    }
}
