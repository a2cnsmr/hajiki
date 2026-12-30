import Foundation

/// UserDefaults に保存する設定
final class Settings {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// クリップボードを記録しないアプリの Bundle ID
    var excludedApps: [String] {
        get { defaults.stringArray(forKey: "excludedApps") ?? [] }
        set { defaults.set(newValue, forKey: "excludedApps") }
    }
    var isPaused: Bool {
        get { defaults.bool(forKey: "isPaused") }
        set { defaults.set(newValue, forKey: "isPaused") }
    }
    var didExplainAccessibility: Bool {
        get { defaults.bool(forKey: "didExplainAccessibility") }
        set { defaults.set(newValue, forKey: "didExplainAccessibility") }
    }
}
