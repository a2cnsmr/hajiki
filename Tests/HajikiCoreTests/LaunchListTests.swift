import Foundation
import Testing
@testable import HajikiCore

private func app(_ fileName: String, _ name: String? = nil) -> InstalledApp {
    InstalledApp(url: URL(fileURLWithPath: "/Applications/\(fileName).app"), name: name ?? fileName)
}

// MARK: - 並び順

@Test func homeShowsOnlyFeaturesUntilTyping() throws {
    let folder = try TemporaryFolder()
    let store = try LauncherStore(directory: folder.url)
    var list = LaunchList(apps: [app("Snapper")], commands: [], usage: [:])
    #expect(list.home().map(\.title) == ["Search Snippets", "Clipboard History", "Search Apps", "Create Snippet", "Create Command"])

    try store.markUsed(.home(.clipboardHistory))
    try store.markUsed(.app(app("Snapper")))
    try store.markUsed(.home(.createCommand))
    list.usage = try LauncherStore(directory: folder.url).usage()
    #expect(list.home().map(\.title) == ["Create Command", "Clipboard History", "Search Snippets", "Search Apps", "Create Snippet"])
}

@Test func typingMixesFeaturesAppsAndCommands() throws {
    let folder = try TemporaryFolder()
    let store = try LauncherStore(directory: folder.url)
    let command = try store.addCommand(entry("Snap all"))
    var list = LaunchList(apps: [app("Snipper"), app("Snake"), app("Mail")], commands: [command], usage: [:])
    #expect(list.home(matching: "sn").map(\.title) == ["Search Snippets", "Create Snippet", "Snake", "Snap all", "Snipper"])

    try store.markUsed(.app(app("Snipper")))
    try store.markUsed(.command(command))
    list.usage = try store.usage()
    #expect(list.home(matching: "sn").map(\.title) == ["Snap all", "Snipper", "Search Snippets", "Create Snippet", "Snake"])
    // もう一度使うと一番上に戻る
    try store.markUsed(.app(app("Snipper")))
    list.usage = try store.usage()
    #expect(list.search().map(\.title) == ["Snipper", "Snap all", "Mail", "Snake"])
}

@Test func appsAreFoundByBothNames() {
    let list = LaunchList(apps: [app("Calculator", "計算機"), app("Mail", "メール")], commands: [], usage: [:])
    for query in ["計算", "calc", "ＣＡＬＣ"] { #expect(list.search(matching: query).map(\.title) == ["計算機"]) }
    #expect(list.search(matching: "ﾒｰﾙ").map(\.title) == ["メール"])
    #expect(list.search(matching: "ない").isEmpty)
}

@Test func sameNamesStayDistinct() throws {
    let folder = try TemporaryFolder()
    let store = try LauncherStore(directory: folder.url)
    let command = try store.addCommand(entry("Mail"))
    let list = LaunchList(apps: [app("Mail"), app("Sub/Mail")], commands: [command], usage: [:])
    #expect(Set(list.search().map(\.id)).count == 3)
}

// MARK: - アプリの一覧

private func makeApp(_ path: String, in root: URL, strings: [String: String] = [:], table: [String: String] = [:]) throws {
    let contents = root.appendingPathComponent("\(path).app/Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
    try (["CFBundleName": "x"] as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"))
    for (language, name) in strings {
        let folder = contents.appendingPathComponent("Resources/\(language).lproj")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try (["CFBundleDisplayName": name] as NSDictionary).write(to: folder.appendingPathComponent("InfoPlist.strings"))
    }
    if !table.isEmpty {
        let values = table.mapValues { ["CFBundleName": $0] }
        try (values as NSDictionary).write(to: contents.appendingPathComponent("Resources/InfoPlist.loctable"))
    }
}

@Test func findsAppsInSubfoldersWithLocalizedNames() throws {
    let folder = try TemporaryFolder()
    let root = folder.url
    try makeApp("Plain", in: root)
    try makeApp("Tools/Deep/Calculator", in: root, table: ["ja": "計算機", "en": "Calculator"])
    try makeApp("Mail", in: root, strings: ["ja": "メール", "en": "Mail"])
    try makeApp("English", in: root, strings: ["en": "English Name"])
    try makeApp(".Hidden", in: root)
    try makeApp(".hidden/Inside", in: root)
    try makeApp("Plain.app/Contents/Helper", in: root)
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Loop"), withDestinationURL: root)

    let missing = root.appendingPathComponent("ない")
    let apps = AppCatalog(folders: [root, missing, root], languages: ["ja-JP"]).apps()
    #expect(Set(apps.map(\.name)) == ["Plain", "計算機", "メール", "English Name"])
    #expect(apps.count == 4)
    #expect(Set(AppCatalog(folders: [root], languages: ["en-US"]).apps().map(\.name)) == ["Plain", "Calculator", "Mail", "English Name"])
}

@Test func changesAppearOnTheNextScan() throws {
    let folder = try TemporaryFolder()
    let root = folder.url
    try makeApp("A", in: root, strings: ["ja": "前"])
    try makeApp("B", in: root)
    let catalog = AppCatalog(folders: [root], languages: ["ja"])
    #expect(Set(catalog.apps().map(\.name)) == ["前", "B"])

    try FileManager.default.removeItem(at: root.appendingPathComponent("B.app"))
    try makeApp("C", in: root)
    try makeApp("A", in: root, strings: ["ja": "後"])
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)],
                                          ofItemAtPath: root.appendingPathComponent("A.app/Contents/Info.plist").path)
    #expect(Set(catalog.apps().map(\.name)) == ["後", "C"])
}

/// 実際の標準アプリでも、両方の名前で見つかる
@Test func findsStandardApps() {
    let list = LaunchList(apps: AppCatalog(languages: ["ja-JP"]).apps(), commands: [], usage: [:])
    #expect(list.search(matching: "計算機").contains { $0.id == "app:/System/Applications/Calculator.app" })
    #expect(list.home(matching: "calculator").contains { $0.id == "app:/System/Applications/Calculator.app" })
    #expect(list.search(matching: "safari").contains { $0.id == "app:/Applications/Safari.app" })
}
