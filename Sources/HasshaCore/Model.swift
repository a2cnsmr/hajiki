import Foundation

/// 登録する前のコマンド。登録と読み込みの両方で、同じ条件を通す
public struct CommandEntry: Hashable, Sendable {
    public let title: String
    public let commandLine: String

    /// タイトルの前後の空白は除く。どちらかが空なら nil。
    /// NUL はシェルに渡す時に途切れ、表示と違うものが実行されるので受け付けない
    public init?(title: String, commandLine: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !commandLine.allSatisfy(\.isWhitespace), !commandLine.utf8.contains(0) else { return nil }
        self.title = title
        self.commandLine = commandLine
    }
}

/// 登録済みのコマンド
public struct Command: Hashable, Identifiable, Sendable {
    public let id: Int64
    public let entry: CommandEntry

    public var title: String { entry.title }
    public var commandLine: String { entry.commandLine }
}

/// 最初の画面の項目。使ったことがない時は、この順に並べる（SPEC 4.1）
public enum HomeItem: String, CaseIterable, Sendable {
    case searchSnippets = "search-snippets"
    case clipboardHistory = "clipboard-history"
    case searchApps = "search-apps"
    case createSnippet = "create-snippet"
    case createCommand = "create-command"

    public var title: String {
        switch self {
        case .searchSnippets: "Search Snippets"
        case .clipboardHistory: "Clipboard History"
        case .searchApps: "Search Apps"
        case .createSnippet: "Create Snippet"
        case .createCommand: "Create Command"
        }
    }
}

/// パネルから呼べるウィンドウ配置の操作（SPEC 4.6）。
/// 取り消せない保存と、マウスを占有する「今すぐ戻す」は、誤って Enter を押さないようここには入れない
public enum WindowAction: String, CaseIterable, Sendable {
    case restore, tile, undo

    public var title: String {
        switch self {
        case .restore: "Restore Windows"
        case .tile: "Tile Windows"
        case .undo: "Undo Window Layout"
        }
    }
}

/// インストールされているアプリ
public struct InstalledApp: Hashable, Sendable {
    public let url: URL
    /// 画面に出す名前。日本語名があれば日本語
    public let name: String

    public init(url: URL, name: String) {
        self.url = url
        self.name = name
    }

    /// `.app` を除いたファイル名
    public var fileName: String { url.deletingPathExtension().lastPathComponent }
}

/// パネルの一覧の1行
public enum LaunchItem: Hashable, Identifiable, Sendable {
    case home(HomeItem)
    case window(WindowAction)
    case app(InstalledApp)
    case command(Command)

    /// 使った順の記録にも使う。アプリはパスで区別し、同じアプリが2つあっても別に扱う
    public var id: String {
        switch self {
        case .home(let item): "home:\(item.rawValue)"
        case .window(let action): "window:\(action.rawValue)"
        case .app(let app): "app:\(app.url.path)"
        case .command(let command): "command:\(command.id)"
        }
    }

    public var title: String {
        switch self {
        case .home(let item): item.title
        case .window(let action): action.title
        case .app(let app): app.name
        case .command(let command): command.title
        }
    }
}
