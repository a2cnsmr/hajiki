import Foundation
import UtusiCore

/// パネルに出す一覧の中身と並び順（SPEC 4.1、4.4）
public struct LaunchList: Sendable {
    public var apps: [InstalledApp]
    public var commands: [Command]
    /// ウィンドウ配置がオフの時は空にする
    public var windowActions: [WindowAction] = []
    /// `LauncherStore.usage()` の値
    public var usage: [LaunchItem.ID: Int64]

    public init(apps: [InstalledApp], commands: [Command], usage: [LaunchItem.ID: Int64]) {
        self.apps = apps
        self.commands = commands
        self.usage = usage
    }

    /// 最初の画面。文字を入力するまでは、ウィンドウ配置の操作、アプリ、コマンドを出さない
    public func home(matching query: String = "") -> [LaunchItem] {
        let items = HomeItem.allCases.filter { matches(query, in: $0.title) }.map(LaunchItem.home)
        if query.isEmpty { return sorted(items) }
        return sorted(items + windowActions.filter { matches(query, in: $0.title) }.map(LaunchItem.window) + launchable(matching: query))
    }

    /// Search Apps の画面。アプリとコマンドを混ぜて出す
    public func search(matching query: String = "") -> [LaunchItem] {
        sorted(launchable(matching: query))
    }

    private func launchable(matching query: String) -> [LaunchItem] {
        apps.filter { matches(query, in: $0.name) || matches(query, in: $0.fileName) }.map(LaunchItem.app)
            + commands.filter { matches(query, in: $0.title) }.map(LaunchItem.command)
    }

    /// 最近使った順。使ったことがないものは、その下に、最初の画面の項目、ウィンドウ配置の操作、アプリとコマンド（名前順）の順
    private func sorted(_ items: [LaunchItem]) -> [LaunchItem] {
        items.sorted { a, b in
            let x = usage[a.id] ?? 0, y = usage[b.id] ?? 0
            if x != y { return x > y }
            switch (a, b) {
            case (.home(let a), .home(let b)):
                return HomeItem.allCases.firstIndex(of: a)! < HomeItem.allCases.firstIndex(of: b)!
            case (.home, _): return true
            case (_, .home): return false
            case (.window(let a), .window(let b)):
                return WindowAction.allCases.firstIndex(of: a)! < WindowAction.allCases.firstIndex(of: b)!
            case (.window, _): return true
            case (_, .window): return false
            default:
                let order = a.title.localizedStandardCompare(b.title)
                return order == .orderedSame ? a.id < b.id : order == .orderedAscending
            }
        }
    }
}
