import Foundation
import MadoriCore

/// madori の間取りと設定の取り込み（SPEC 4.6）。元のデータには書き込まない
public struct MadoriImport {
    public enum ImportError: Error, Equatable {
        /// 新しい版の madori で作られた形式
        case newerFormat(Int)
        /// hassha に間取りがある
        case destinationHasLayouts
    }

    /// 保存されていない設定は nil
    public struct Settings: Equatable, Sendable {
        public var autoOnDisplayChange: Bool?
        public var autoOnWake: Bool?
        public var autoOnAppLaunch: Bool?
        public var autoSwitchSpaces: Bool?
        public var excludedApps: [String] = []
        /// ショートカットの JSON。キーのコードと修飾キーを持つ
        public var saveHotKey: Data?
        public var restoreHotKey: Data?
        public var tileHotKey: Data?
    }

    private let source: URL
    private let destination: URL
    private let settings: UserDefaults?

    /// - Parameter destination: hassha の間取りのファイル
    public init(destination: URL) {
        self.init(source: URL.applicationSupportDirectory.appendingPathComponent("Madori/layouts.json"), destination: destination,
                  settings: UserDefaults(suiteName: "dev.madori.app"))
    }

    init(source: URL, destination: URL, settings: UserDefaults?) {
        self.source = source
        self.destination = destination
        self.settings = settings
    }

    /// madori に間取りがあり、hassha にまだない時だけ案内する。
    /// madori のファイルを読めない時も案内し、取り込みに失敗した理由を伝える
    public var shouldOffer: Bool {
        guard FileManager.default.fileExists(atPath: source.path), !destinationHasLayouts else { return false }
        return (try? read(source).layouts.isEmpty) != true
    }

    /// 読めないファイルがある時も、上書きしない
    private var destinationHasLayouts: Bool {
        FileManager.default.fileExists(atPath: destination.path) && (try? read(destination).layouts.isEmpty) != true
    }

    private func read(_ url: URL) throws -> LayoutFile { try LayoutFile.decode(Data(contentsOf: url)) }

    public func run() throws -> Settings {
        guard !destinationHasLayouts else { throw ImportError.destinationHasLayouts }
        let file = try read(source)
        guard file.version <= LayoutFile.currentVersion else { throw ImportError.newerFormat(file.version) }
        try file.encode().write(to: destination, options: .atomic)
        func bool(_ key: String) -> Bool? { settings?.object(forKey: key) as? Bool }
        return Settings(autoOnDisplayChange: bool("autoOnDisplayChange"), autoOnWake: bool("autoOnWake"),
                        autoOnAppLaunch: bool("autoOnAppLaunch"), autoSwitchSpaces: bool("autoSwitchSpaces"),
                        excludedApps: settings?.stringArray(forKey: "excludedBundleIDs") ?? [],
                        saveHotKey: settings?.data(forKey: "storeHotKey"), restoreHotKey: settings?.data(forKey: "restoreHotKey"),
                        tileHotKey: settings?.data(forKey: "tileHotKey"))
    }
}
