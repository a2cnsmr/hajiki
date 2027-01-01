import Foundation

/// `hassha://window/restore` の形の URL（SPEC 4.6）。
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
              let action = Action(rawValue: String(parts.path.dropFirst())) else { return nil }
        let scope = parts.queryItems?.first { $0.name == "scope" }?.value
        // 書き間違えた時に、すべてのウィンドウを上書き保存しない
        guard [nil, "all", "app", "window"].contains(scope) else { return nil }
        self.action = action
        self.scope = scope
    }
}
