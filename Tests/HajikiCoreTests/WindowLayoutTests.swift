import Foundation
import MadoriCore
import Testing
@testable import HajikiCore

private struct Folder: ~Copyable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajiki-test-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    var source: URL { url.appendingPathComponent("madori.json") }
    var destination: URL { url.appendingPathComponent("layouts.json") }
    func importer(_ settings: UserDefaults? = nil) -> MadoriImport { MadoriImport(source: source, destination: destination, settings: settings) }
}

private let layout = MadoriCore.Layout(configurationKey: "key", displays: [], windows: [], storedAt: Date(timeIntervalSince1970: 1_800_000_000))

@Test func layoutsAndSettingsAreImportedOnce() throws {
    let folder = try Folder()
    #expect(!folder.importer().shouldOffer)
    try LayoutFile().encode().write(to: folder.source)
    #expect(!folder.importer().shouldOffer)

    let original = try LayoutFile(layouts: [layout]).encode()
    try original.write(to: folder.source)
    // 空のファイルができていても、間取りがなければ取り込める
    try LayoutFile().encode().write(to: folder.destination)
    let name = "hajiki-test-\(UUID().uuidString)"
    let settings = try #require(UserDefaults(suiteName: name))
    defer { settings.removePersistentDomain(forName: name) }
    settings.set(false, forKey: "autoOnWake")
    settings.set(["com.example.app"], forKey: "excludedBundleIDs")
    settings.set(Data("{}".utf8), forKey: "tileHotKey")
    #expect(folder.importer(settings).shouldOffer)

    let result = try folder.importer(settings).run()
    #expect(result.autoOnWake == false && result.autoOnDisplayChange == nil && result.excludedApps == ["com.example.app"])
    #expect(result.tileHotKey == Data("{}".utf8) && result.saveHotKey == nil)
    #expect(try LayoutFile.decode(Data(contentsOf: folder.destination)).layouts == [layout])
    #expect(try Data(contentsOf: folder.source) == original)

    #expect(!folder.importer().shouldOffer)
    #expect(throws: MadoriImport.ImportError.destinationHasLayouts) { try folder.importer().run() }
}

@Test func unreadableLayoutsAreNotOverwritten() throws {
    let folder = try Folder()
    try Data("broken".utf8).write(to: folder.source)
    #expect(folder.importer().shouldOffer)
    #expect(throws: (any Error).self) { try folder.importer().run() }
    #expect(!FileManager.default.fileExists(atPath: folder.destination.path))

    try LayoutFile(version: LayoutFile.currentVersion + 1, layouts: [layout]).encode().write(to: folder.source)
    #expect(throws: MadoriImport.ImportError.newerFormat(LayoutFile.currentVersion + 1)) { try folder.importer().run() }

    try LayoutFile(layouts: [layout]).encode().write(to: folder.source)
    try Data("broken".utf8).write(to: folder.destination)
    #expect(!folder.importer().shouldOffer)
    #expect(throws: MadoriImport.ImportError.destinationHasLayouts) { try folder.importer().run() }
}

@Test func windowActionsAppearOnlyWhileTyping() {
    var list = LaunchList(apps: [InstalledApp(url: URL(fileURLWithPath: "/Applications/Windows.app"), name: "Windows")], commands: [], usage: [:])
    #expect(list.home(matching: "windows").map(\.title) == ["Windows"])
    list.windowActions = WindowAction.allCases
    #expect(list.home().count == HomeItem.allCases.count)
    #expect(list.home(matching: "windows").map(\.title) == ["Restore Windows", "Tile Windows", "Windows"])
    #expect(list.search(matching: "windows").map(\.title) == ["Windows"])
    list.usage = [LaunchItem.window(.tile).id: 1]
    #expect(list.home(matching: "window").first?.title == "Tile Windows")
}

@Test(arguments: [
    ("hajiki://window/restore", WindowURL.Action.restore, nil),
    ("HAJIKI://window/force-pending", .forcePending, nil),
    ("hajiki://window/store", .store, nil),
    ("hajiki://window/store?scope=all", .store, "all"),
    ("hajiki://window/store?scope=app", .store, "app"),
    ("hajiki://window/store?scope=window", .store, "window"),
])
func windowURLsAreRead(text: String, action: WindowURL.Action, scope: String?) throws {
    let url = try #require(WindowURL(URL(string: text)!, scheme: "hajiki"))
    #expect(url.action == action && url.scope == scope)
}

@Test(arguments: [
    "hajiki://restore", "hajiki://window", "hajiki://window/", "hajiki://window/restore/x", "hajiki://command/restore", "hajiki://snippet/1",
    "hajiki://window/run", "hajiki://window/store?scope=apps", "madori://window/restore", "hajiki-dev://window/restore",
    // 範囲の書き間違い。すべてを保存する指定とみなさない
    "hajiki://window/store?", "hajiki://window/store?scope", "hajiki://window/store?scope=", "hajiki://window/store?scop=app",
    "hajiki://window/store?Scope=app", "hajiki://window/store?scope=app&scope=window", "hajiki://window/store?scope=all&scope=app",
    "hajiki://window/store?scope=app&x=1", "hajiki://window/store#app", "hajiki://window/restore?scope=app",
])
func otherURLsAreIgnored(text: String) { #expect(WindowURL(URL(string: text)!, scheme: "hajiki") == nil) }
