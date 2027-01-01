import Foundation

/// `hajiki://window/restore` の形の URL（SPEC 4.6）。
/// 他のアプリや Web ページからも呼べるので、ここに書いたウィンドウ配置の操作だけを受け付ける
public struct WindowURL: Equatable, Sendable {
    /// madori の URL と同じ名前
    public enum Action: String, CaseIterable, Sendable {
        case store, restore, tile, undo
        case forcePending = "force-pending"
        case cancelPending = "cancel-pending"
    }

    public let action: Action
    /// `store` の対象。`app` か `window`。なければすべて
    public let scope: String?

    public init?(_ url: URL, scheme: String) {
        guard url.scheme?.lowercased() == scheme, url.host()?.lowercased() == "window",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let action = Action(rawValue: String(parts.path.dropFirst())), parts.fragment == nil else { return nil }
        self.action = action
        guard let items = parts.queryItems else {
            scope = nil
            return
        }
        // 書き間違いを「指定なし」とみなすと、すべてのウィンドウを上書き保存してしまう。上書きは取り消せない
        guard action == .store, items.count == 1, items[0].name == "scope",
              let value = items[0].value, ["all", "app", "window"].contains(value) else { return nil }
        scope = value
    }
}
