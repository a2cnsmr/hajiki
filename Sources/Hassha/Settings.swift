import Foundation

/// UserDefaults に保存する設定
final class Settings: ObservableObject {
    private let defaults: UserDefaults

    /// 呼び出しショートカット
    @Published var hotKey: HotKey {
        didSet { defaults.set(try? JSONEncoder().encode(hotKey), forKey: "hotKey") }
    }
    /// クリップボードを記録しないアプリの Bundle ID
    @Published var excludedApps: [String] {
        didSet { defaults.set(excludedApps, forKey: "excludedApps") }
    }
    @Published var isPaused: Bool {
        didSet { defaults.set(isPaused, forKey: "isPaused") }
    }
    /// 他のアプリのウィンドウをリサイズしている間、サイズを表示する
    @Published var showsSize: Bool {
        didSet { defaults.set(showsSize, forKey: "showsSize") }
    }
    var didExplainAccessibility: Bool {
        get { defaults.bool(forKey: "didExplainAccessibility") }
        set { defaults.set(newValue, forKey: "didExplainAccessibility") }
    }

    init(defaults: UserDefaults = .standard, initialHotKey: HotKey) {
        self.defaults = defaults
        hotKey = defaults.data(forKey: "hotKey").flatMap { try? JSONDecoder().decode(HotKey.self, from: $0) } ?? initialHotKey
        excludedApps = defaults.stringArray(forKey: "excludedApps") ?? []
        isPaused = defaults.bool(forKey: "isPaused")
        showsSize = defaults.bool(forKey: "showsSize")
    }
}
