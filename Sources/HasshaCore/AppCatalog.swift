import Foundation

/// インストールされているアプリの一覧（SPEC 4.2）。
/// 名前を読むのに時間がかかるので、一度読んだら覚えておく。どのスレッドから呼んでもよい
public final class AppCatalog: @unchecked Sendable {
    public static let defaultFolders = [
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
    ]

    private struct Cached {
        let modified: Date?
        let app: InstalledApp
    }

    private let folders: [URL]
    private let languages: [String]
    private var cache: [String: Cached] = [:]
    private let lock = NSLock()

    public init(folders: [URL] = AppCatalog.defaultFolders, languages: [String] = Locale.preferredLanguages) {
        self.folders = folders
        self.languages = languages
    }

    /// フォルダを調べ直して返す。追加、削除、移動、更新が反映される
    public func apps() -> [InstalledApp] {
        lock.lock()
        defer { lock.unlock() }
        var next: [String: Cached] = [:]
        var result: [InstalledApp] = []
        for url in folders.flatMap(Self.findApps) where next[url.path] == nil {
            // アプリの更新では Info.plist が置き換わる
            let info = url.appendingPathComponent("Contents/Info.plist")
            let modified = (try? FileManager.default.attributesOfItem(atPath: info.path))?[.modificationDate] as? Date
            let entry: Cached
            if let old = cache[url.path], old.modified == modified {
                entry = old
            } else {
                entry = Cached(modified: modified, app: InstalledApp(url: url, name: Self.name(of: url, languages: languages)))
            }
            next[url.path] = entry
            result.append(entry.app)
        }
        cache = next
        return result
    }

    /// サブフォルダも探す。`.app` の内側、`.` で始まるもの、リンクされたフォルダの先は探さない
    private static func findApps(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return children.flatMap { url -> [URL] in
            if url.lastPathComponent.hasPrefix(".") { return [] }
            if url.pathExtension.lowercased() == "app" { return [url] }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true, values.isSymbolicLink != true else { return [] }
            return findApps(in: url)
        }
    }

    /// 画面に出す名前。使用中の言語での名前がなければ、`.app` を除いたファイル名
    public static func name(of app: URL, languages: [String] = Locale.preferredLanguages) -> String {
        localizedName(of: app, languages: languages) ?? app.deletingPathExtension().lastPathComponent
    }

    /// アプリに入っている、使用中の言語での名前。
    /// FileManager.displayName は、呼び出す側のアプリによって日本語名を返さないことがあるので使わない
    private static func localizedName(of app: URL, languages: [String]) -> String? {
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        func dictionary(_ path: String) -> [String: Any]? {
            NSDictionary(contentsOf: resources.appendingPathComponent(path)) as? [String: Any]
        }
        func name(_ strings: [String: Any]?) -> String? {
            let name = (strings?["CFBundleDisplayName"] ?? strings?["CFBundleName"]) as? String
            return name?.isEmpty == false ? name : nil
        }
        // 標準アプリは、すべての言語を1つのファイルに持つ
        if let table = dictionary("InfoPlist.loctable")?.compactMapValues({ $0 as? [String: Any] }) {
            for language in Bundle.preferredLocalizations(from: Array(table.keys), forPreferences: languages) {
                if let found = name(table[language]) { return found }
            }
        }
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: resources.path)) ?? []
        let available = folders.filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(".lproj".count)) }
        for language in Bundle.preferredLocalizations(from: available, forPreferences: languages) {
            if let found = name(dictionary("\(language).lproj/InfoPlist.strings")) { return found }
        }
        return nil
    }
}
