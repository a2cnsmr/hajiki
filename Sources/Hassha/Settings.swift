import Foundation
import MadoriEngine

/// UserDefaults に保存する設定
final class Settings: ObservableObject, LayoutSettings {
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
    /// ウィンドウ配置を使う
    @Published var managesWindows: Bool {
        didSet { defaults.set(managesWindows, forKey: "managesWindows") }
    }
    /// 自動復元のきっかけ
    @Published var autoOnDisplayChange: Bool {
        didSet { defaults.set(autoOnDisplayChange, forKey: "autoOnDisplayChange") }
    }
    @Published var autoOnWake: Bool {
        didSet { defaults.set(autoOnWake, forKey: "autoOnWake") }
    }
    @Published var autoOnAppLaunch: Bool {
        didSet { defaults.set(autoOnAppLaunch, forKey: "autoOnAppLaunch") }
    }
    /// 表示していない Space のウィンドウも、Space を切り替えて戻す
    @Published var autoSwitchSpaces: Bool {
        didSet { defaults.set(autoSwitchSpaces, forKey: "autoSwitchSpaces") }
    }
    /// 保存も復元もタイル表示もしないアプリの Bundle ID
    @Published var windowExcludedApps: [String] {
        didSet { defaults.set(windowExcludedApps, forKey: "windowExcludedApps") }
    }
    @Published var windowHotKeys: [WindowShortcut: HotKey] {
        didSet { defaults.set(try? JSONEncoder().encode(windowHotKeys), forKey: "windowHotKeys") }
    }
    /// madori から取り込むか、もう尋ねた
    var didOfferMadoriImport: Bool {
        get { defaults.bool(forKey: "didOfferMadoriImport") }
        set { defaults.set(newValue, forKey: "didOfferMadoriImport") }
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
        managesWindows = defaults.bool(forKey: "managesWindows")
        // 自動復元の初期値は madori と同じ
        autoOnDisplayChange = defaults.object(forKey: "autoOnDisplayChange") as? Bool ?? true
        autoOnWake = defaults.object(forKey: "autoOnWake") as? Bool ?? true
        autoOnAppLaunch = defaults.object(forKey: "autoOnAppLaunch") as? Bool ?? true
        autoSwitchSpaces = defaults.bool(forKey: "autoSwitchSpaces")
        windowExcludedApps = defaults.stringArray(forKey: "windowExcludedApps") ?? []
        windowHotKeys = defaults.data(forKey: "windowHotKeys")
            .flatMap { try? JSONDecoder().decode([WindowShortcut: HotKey].self, from: $0) } ?? [:]
    }

    func isExcluded(_ bundleID: String) -> Bool { windowExcludedApps.contains(bundleID) }
}
