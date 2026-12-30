import Foundation
import Testing
import UtusiCore
@testable import HasshaCore

final class TemporaryFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("hassha-test-\(UUID().uuidString)", isDirectory: true)
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
}

func entry(_ title: String, _ commandLine: String = "true") -> CommandEntry { CommandEntry(title: title, commandLine: commandLine)! }

@Test func commandsCanBeAddedEditedAndDeleted() throws {
    let folder = try TemporaryFolder()
    var store = try LauncherStore(directory: folder.url)
    let a = try store.addCommand(entry("  資料を開く\n", "open '/tmp/資 料.pdf'\necho \"done\""))
    let b = try store.addCommand(entry("b"))
    #expect(a.title == "資料を開く")

    try store.updateCommand(id: b.id, to: entry("b2", "echo 2"))
    store = try LauncherStore(directory: folder.url)
    #expect(try store.commands().map(\.entry) == [entry("資料を開く", "open '/tmp/資 料.pdf'\necho \"done\""), entry("b2", "echo 2")])

    try store.deleteCommand(a)
    #expect(try store.commands().map(\.title) == ["b2"])
    #expect(throws: StoreError.notFound) { try store.updateCommand(id: a.id, to: entry("x")) }
}

@Test func titleAndCommandLineAreRequired() {
    #expect(CommandEntry(title: " \n", commandLine: "true") == nil)
    #expect(CommandEntry(title: "a", commandLine: " \n") == nil)
    #expect(CommandEntry(title: "a", commandLine: "echo a\0; echo b") == nil)
}

@Test func deletedCommandLeavesNothingBehind() throws {
    let folder = try TemporaryFolder()
    let store = try LauncherStore(directory: folder.url)
    let secret = "SECRET-\(UUID().uuidString)"
    let command = try store.addCommand(entry("a", secret))
    try store.markUsed(.command(command))
    let file = folder.url.appendingPathComponent("launcher.sqlite3")
    #expect(try Data(contentsOf: file).range(of: Data(secret.utf8)) != nil)

    try store.deleteCommand(command)
    #expect(try store.usage().isEmpty)
    #expect(try Data(contentsOf: file).range(of: Data(secret.utf8)) == nil)
    // 番号を使い回すと、消したコマンドの記録が新しいコマンドに付いてしまう
    #expect(try store.addCommand(entry("b")).id != command.id)
}

@Test func onlyTheOwnerCanReadTheData() throws {
    let folder = try TemporaryFolder()
    _ = try LauncherStore(directory: folder.url)
    func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
    #expect(try mode(folder.url) == 0o700)
    #expect(try mode(folder.url.appendingPathComponent("launcher.sqlite3")) == 0o600)
}

@Test func newerDataIsNotOpened() throws {
    let folder = try TemporaryFolder()
    _ = try LauncherStore(directory: folder.url)
    try Database(path: folder.url.appendingPathComponent("launcher.sqlite3").path).run("PRAGMA user_version = 99")
    #expect(throws: StoreError.newerSchema(99)) { try LauncherStore(directory: folder.url) }
}

/// UtusiCore のデータベースと同じフォルダに置け、ロック中も使える
@Test func worksNextToLockedSnippets() throws {
    let folder = try TemporaryFolder()
    let snippets = try Store(directory: folder.url, databaseName: "snippets.sqlite3")
    try snippets.protect(password: "correct horse battery")
    let locked = try Store(directory: folder.url, databaseName: "snippets.sqlite3")
    #expect(locked.protection == .locked)
    let store = try LauncherStore(directory: folder.url)
    try store.addCommand(entry("a"))
    #expect(try store.commands().count == 1)
}

// MARK: - 読み込みと書き出し

@Test func commandsSurviveExportAndImport() throws {
    let a = try TemporaryFolder(), b = try TemporaryFolder()
    let source = try LauncherStore(directory: a.url), target = try LauncherStore(directory: b.url)
    try source.addCommand(entry("資料", "open \"/tmp/a b.pdf\"\necho 終わり"))
    try source.addCommand(entry("同じ", "true"))
    try target.addCommand(entry("同じ", "true"))

    let contents = try CommandFile.read(CommandFile.write(source.commands()))
    #expect(contents.invalidCount == 0)
    #expect(try target.unregistered(contents.entries).map(\.title) == ["資料"])
    #expect(try target.importCommands(contents.entries) == 1)
    #expect(try Set(target.commands().map(\.entry)) == Set(source.commands().map(\.entry)))
}

@Test func invalidItemsAreCountedAndDuplicatesRemoved() throws {
    let json = #"[{"title":"a","command":"x"},{"title":" a ","command":"x"},{"title":"","command":"x"},{"title":"b"},{"title":1,"command":"x"}]"#
    let contents = try CommandFile.read(Data(json.utf8))
    #expect(contents.entries == [entry("a", "x")])
    #expect(contents.invalidCount == 3)
    for bad in ["", "{}", "[1]", "text"] {
        #expect(throws: CommandFile.ReadError.invalidFormat) { try CommandFile.read(Data(bad.utf8)) }
    }
}

@Test func hiddenCharactersAreShownBeforeImport() {
    #expect(CommandFile.visible("echo 'こんにちは 👨‍👩‍👧' \\\n\t| cat") == "echo 'こんにちは 👨‍👩‍👧' \\\n\t| cat")
    #expect(CommandFile.visible("a\u{202E}b\u{200B}c\rd\u{1B}[2K\u{2028}") == "a<U+202E>b<U+200B>c<U+000D>d<U+001B>[2K<U+2028>")
}
