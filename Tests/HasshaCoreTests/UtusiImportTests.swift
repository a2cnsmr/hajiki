import AppKit
import Testing
import UtusiCore
@testable import HasshaCore

private let password = "correct horse battery"

/// 設定ファイルを作らずに、utusi の設定を読む部分を確かめる
private final class FakeSettings: UserDefaults {
    override func stringArray(forKey key: String) -> [String]? { key == "excludedApps" ? ["com.example.secret"] : nil }
}

/// 一時フォルダに作った utusi のデータ。実際の utusi のデータには触れない
private final class Fixture {
    let folder: TemporaryFolder
    var isRunning = false
    var source: URL { folder.url.appendingPathComponent("utusi") }
    var destination: URL { folder.url.appendingPathComponent("hassha") }
    var sourceFile: URL { source.appendingPathComponent("utusi.sqlite3") }

    init(protected: Bool = false) throws {
        folder = try TemporaryFolder()
        let store = try Store(directory: source)
        try store.addSnippet(name: "a", body: "1")
        try store.markSnippetUsed(id: store.addSnippet(name: "住所", body: "東京都"))
        _ = try store.addText(TextClip(plain: "コピー", rtf: Data("rtf".utf8)))
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        _ = try store.addImage(image.representation(using: .png, properties: [:])!)
        if protected { try store.protect(password: password) }
    }

    var importer: UtusiImport {
        UtusiImport(source: source, destination: destination, settings: FakeSettings()) { [unowned self] in isRunning }
    }

    func open() throws -> Store { try Store(directory: destination, databaseName: UtusiImport.snippetsDatabase) }

    func files(_ root: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
            if let data = try? Data(contentsOf: root.appendingPathComponent(path)) { result[path] = data }
        }
        return result
    }
}

@Test(arguments: [false, true]) func everythingIsImported(protected: Bool) throws {
    let f = try Fixture(protected: protected)
    let before = try f.files(f.source)
    #expect(f.importer.shouldOffer)
    #expect(try f.importer.run() == .init(isProtected: protected, excludedApps: ["com.example.secret"], unreadableHistoryCount: protected ? nil : 0))
    #expect(try f.files(f.source) == before)

    let store = try f.open(), original = try Store(directory: f.source)
    if protected {
        #expect(store.protection == .locked)
        #expect(try !store.unlock(password: "wrong password 123"))
        #expect(try store.unlock(password: password))
        #expect(try original.unlock(password: password))
    }
    #expect(try store.snippets().map(\.name) == ["住所", "a"])
    #expect(try store.snippets() == original.snippets())
    let history = try store.history()
    #expect(history.count == 2)
    #expect(try history == original.history())
    for item in history { #expect(try store.content(ofHistory: item.id) == original.content(ofHistory: item.id)) }
    #expect(Set(try FileManager.default.contentsOfDirectory(atPath: f.destination.path)) == ["snippets.sqlite3", "clipboard"])
    #expect(!f.importer.shouldOffer)
    #expect(try f.importer.status() == .destinationHasData)
}

@Test func waitsUntilUtusiQuits() throws {
    let f = try Fixture()
    f.isRunning = true
    #expect(try f.importer.status() == .utusiIsRunning)
    #expect(throws: UtusiImport.ImportError.notReady(.utusiIsRunning)) { try f.importer.run() }
    #expect(f.importer.shouldOffer)
    f.isRunning = false
    _ = try f.importer.run()
    #expect(try f.open().snippets().count == 2)
}

@Test func utusiStartingDuringTheCopyIsNoticed() throws {
    let f = try Fixture()
    var calls = 0
    let importer = UtusiImport(source: f.source, destination: f.destination, settings: nil) { calls += 1; return calls > 1 }
    #expect(throws: UtusiImport.ImportError.sourceChanged) { try importer.run() }
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.destination.path).isEmpty)
}

@Test func existingDataIsNeverReplaced() throws {
    let f = try Fixture()
    // 取り込まずに始めても、空のうちは取り込める
    var store: Store? = try f.open()
    #expect(!f.importer.shouldOffer)
    #expect(try f.importer.status() == .ready)
    _ = try store?.addText(TextClip(plain: "hassha での最初のコピー"))
    store = nil
    #expect(throws: UtusiImport.ImportError.notReady(.destinationHasData)) { try f.importer.run() }
    #expect(try f.open().history().count == 1)
}

@Test func emptyDestinationCanBeReplaced() throws {
    let f = try Fixture()
    _ = try f.open()
    _ = try LauncherStore(directory: f.destination).addCommand(entry("残す"))
    _ = try f.importer.run()
    #expect(try f.open().snippets().count == 2)
    #expect(try LauncherStore(directory: f.destination).commands().map(\.title) == ["残す"])
}

@Test func failureChangesNothingAndCanBeRetried() throws {
    let f = try Fixture()
    let good = try Data(contentsOf: f.sourceFile)
    let broken = Data("これはデータベースではない".utf8)
    try broken.write(to: f.sourceFile)
    #expect(throws: StoreError.self) { try f.importer.run() }
    #expect(try Data(contentsOf: f.sourceFile) == broken)
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.destination.path).isEmpty)
    #expect(f.importer.shouldOffer)

    try good.write(to: f.sourceFile)
    _ = try f.importer.run()
    #expect(try f.open().snippets().count == 2)
}

/// 画像を移した後に失敗しても、取り込み先を元に戻す
@Test(arguments: [false, true]) func failureAtTheLastStepIsUndone(hasEmptyStore: Bool) throws {
    struct Stop: Error {}
    let f = try Fixture()
    try LauncherStore(directory: f.destination).addCommand(entry("残す"))
    if hasEmptyStore { _ = try f.open() }
    func paths() throws -> Set<String> { Set(try FileManager.default.subpathsOfDirectory(atPath: f.destination.path)) }
    let before = try f.files(f.destination), pathsBefore = try paths(), source = try f.files(f.source)

    var importer = f.importer
    var movedImages = false
    importer.willCommit = {
        movedImages = try !FileManager.default.contentsOfDirectory(atPath: f.destination.appendingPathComponent("clipboard/images").path).isEmpty
        throw Stop()
    }
    #expect(throws: Stop.self) { try importer.run() }
    #expect(movedImages)
    #expect(try f.files(f.destination) == before)
    #expect(try paths() == pathsBefore)
    #expect(try f.files(f.source) == source)

    _ = try f.importer.run()
    let store = try f.open()
    #expect(try store.history().allSatisfy { (try? store.content(ofHistory: $0.id)) != nil })
}

/// 元の画像が欠けていても、ほかのデータは取り込み、開けない数を返す
@Test func missingImageIsCountedButDoesNotStopTheImport() throws {
    let f = try Fixture()
    try FileManager.default.removeItem(at: f.source.appendingPathComponent("clipboard/images"))
    #expect(try f.importer.run().unreadableHistoryCount == 1)
    #expect(try f.open().snippets().count == 2)
    #expect(try f.open().history().count == 2)
}

@Test func nothingToImport() throws {
    let f = try Fixture()
    try FileManager.default.removeItem(at: f.source)
    #expect(!f.importer.shouldOffer)
    #expect(try f.importer.status() == .notFound)
}

/// utusi が書き込みの途中で強制終了した時の、元に戻すための記録が残ったデータ
@Test func interruptedWriteIsRolledBackInTheCopy() throws {
    let f = try Fixture()
    let snapshot = f.folder.url.appendingPathComponent("snapshot")
    do {
        let db = try Database(path: f.sourceFile.path)
        try db.run("PRAGMA cache_size = 1")
        try db.run("BEGIN IMMEDIATE")
        try db.run("DELETE FROM snippets")
        for i in 0..<50 {
            try db.run("INSERT INTO snippets (name, body, created_at, updated_at) VALUES ('途中', ?, 0, 0)", [.text(String(repeating: "\(i)", count: 3000))])
        }
        try FileManager.default.copyItem(at: f.source, to: snapshot)
        try db.run("ROLLBACK")
    }
    let journal = try Data(contentsOf: snapshot.appendingPathComponent("utusi.sqlite3-journal"))
    #expect(journal.count > 512)
    _ = try UtusiImport(source: snapshot, destination: f.destination, settings: nil) { false }.run()
    #expect(try f.open().snippets().map(\.name) == ["住所", "a"])
    // 元の側の記録には触れない
    #expect(try Data(contentsOf: snapshot.appendingPathComponent("utusi.sqlite3-journal")) == journal)
}
