import AppKit
import UtusiCore

/// utusi のデータの取り込み（SPEC 6.3）。元のデータには書き込まない。
/// 取り込み先の `Store` を開く前、クリップボードの記録を始める前に使う
public struct UtusiImport {
    /// hajiki での、スニペットと履歴のデータベースのファイル名
    public static let snippetsDatabase = "snippets.sqlite3"
    public static let bundleID = "local.utusi.app"

    public enum Status: Equatable, Sendable {
        /// utusi のデータがない
        case notFound
        /// hajiki にスニペットか履歴がある。保護されていて中身が分からない時も含む
        case destinationHasData
        case utusiIsRunning
        case ready
    }

    public enum ImportError: Error, Equatable {
        case notReady(Status)
        /// 複製している間に、元のデータが変わった
        case sourceChanged
    }

    public struct Result: Equatable, Sendable {
        /// 引き継いだデータが「パスワードで保護」されている。utusi と同じパスワードで開く
        public let isProtected: Bool
        /// utusi の「記録しないアプリ」の Bundle ID
        public let excludedApps: [String]
        /// 画像のファイルがないなど、中身を開けない履歴の数。utusi でも開けないので、取り込みは続ける。
        /// 保護されている時は調べられないので nil
        public let unreadableHistoryCount: Int?
    }

    private static let sourceDatabase = "utusi.sqlite3"

    private let source: URL
    private let destination: URL
    private let settings: UserDefaults?
    private let isUtusiRunning: () -> Bool
    /// テスト用: 画像を移した後、データベースを移す直前に呼ぶ
    var willCommit: () throws -> Void = {}

    /// - Parameter destination: hajiki のデータのフォルダ
    public init(destination: URL) {
        self.init(source: URL.applicationSupportDirectory.appendingPathComponent("utusi", isDirectory: true),
                  destination: destination, settings: UserDefaults(suiteName: Self.bundleID)) {
            !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
        }
    }

    init(source: URL, destination: URL, settings: UserDefaults?, isUtusiRunning: @escaping () -> Bool) {
        self.source = source
        self.destination = destination
        self.settings = settings
        self.isUtusiRunning = isUtusiRunning
    }

    private var sourceFile: URL { source.appendingPathComponent(Self.sourceDatabase) }
    private var destinationFile: URL { destination.appendingPathComponent(Self.snippetsDatabase) }

    /// 起動した時に案内を出すか。取り込まずに始めると取り込み先ができるので、次からは出ない
    public var shouldOffer: Bool {
        FileManager.default.fileExists(atPath: sourceFile.path) && !FileManager.default.fileExists(atPath: destinationFile.path)
    }

    public func status() throws -> Status {
        guard FileManager.default.fileExists(atPath: sourceFile.path) else { return .notFound }
        guard try destinationIsEmpty() else { return .destinationHasData }
        return isUtusiRunning() ? .utusiIsRunning : .ready
    }

    private func destinationIsEmpty() throws -> Bool {
        guard FileManager.default.fileExists(atPath: destinationFile.path) else { return true }
        let store = try Store(directory: destination, databaseName: Self.snippetsDatabase)
        guard store.protection == .off else { return false }
        return try store.snippets().isEmpty && store.history().isEmpty
    }

    /// 失敗した時は、元のデータも取り込み先のデータも変わらず、もう一度試せる
    public func run() throws -> Result {
        let status = try status()
        guard status == .ready else { throw ImportError.notReady(status) }

        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // 最後に名前の変更だけで移せるよう、同じフォルダの中で作る
        let work = destination.appendingPathComponent(".utusi-import", isDirectory: true)
        try? fm.removeItem(at: work)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }

        let before = try modified()
        // -journal は、utusi が書き込みの途中で強制終了した時に残る。一緒に写せば、複製を開いた時に元に戻る
        for name in [Self.sourceDatabase, Self.sourceDatabase + "-journal", "clipboard"] {
            let url = source.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) { try fm.copyItem(at: url, to: work.appendingPathComponent(name)) }
        }
        guard try !isUtusiRunning() && modified() == before else { throw ImportError.sourceChanged }

        let (isProtected, unreadable) = try check(work)

        // 画像を先に移し、データベースを最後に移す。途中で強制終了しても、取り込み先に履歴はないままで、やり直せる
        let clipboard = destination.appendingPathComponent("clipboard", isDirectory: true)
        let previous = work.appendingPathComponent("previous-clipboard", isDirectory: true)
        let hadClipboard = fm.fileExists(atPath: clipboard.path)
        if hadClipboard { try fm.moveItem(at: clipboard, to: previous) }
        do {
            try fm.moveItem(at: work.appendingPathComponent("clipboard"), to: clipboard)
            try willCommit()
            try? fm.removeItem(atPath: destinationFile.path + "-journal")
            guard rename(work.appendingPathComponent(Self.sourceDatabase).path, destinationFile.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? fm.removeItem(at: clipboard)
            if hadClipboard { try? fm.moveItem(at: previous, to: clipboard) }
            throw error
        }
        return Result(isProtected: isProtected, excludedApps: settings?.stringArray(forKey: "excludedApps") ?? [],
                      unreadableHistoryCount: unreadable)
    }

    /// 複製を開けるか確かめる。保護されている時、中身はパスワードを入力するまで読めない
    private func check(_ folder: URL) throws -> (isProtected: Bool, unreadable: Int?) {
        let store = try Store(directory: folder, databaseName: Self.sourceDatabase)
        guard store.protection == .off else { return (true, nil) }
        _ = try store.snippets()
        return (false, try store.history().filter { (try? store.content(ofHistory: $0.id)) == nil }.count)
    }

    private func modified() throws -> Date? {
        try FileManager.default.attributesOfItem(atPath: sourceFile.path)[.modificationDate] as? Date
    }
}
