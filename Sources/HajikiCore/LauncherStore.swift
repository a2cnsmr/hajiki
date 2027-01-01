import Foundation
import UtusiCore

/// コマンドと、使った順の保存先。「パスワードで保護」がオンでも暗号化しない（SPEC 6.3）。
/// どのスレッドから呼んでもよい
public final class LauncherStore: @unchecked Sendable {
    private static let version = 1

    private let db: Database
    private let lock = NSRecursiveLock()

    public init(directory: URL, databaseName: String = "launcher.sqlite3") throws {
        let fm = FileManager.default
        let onlyOwner: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: onlyOwner)
        try fm.setAttributes(onlyOwner, ofItemAtPath: directory.path)
        let url = directory.appendingPathComponent(databaseName)
        db = try Database(path: url.path)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        // 削除したコマンドをファイルに残さない
        try db.run("PRAGMA secure_delete = ON")

        var found = 0
        try db.query("PRAGMA user_version") { found = Int($0.int(0)) }
        guard found <= Self.version else { throw StoreError.newerSchema(found) }
        if found == 0 { try createTables() }
    }

    private func createTables() throws {
        try db.transaction {
            // 使った順の記録が別のコマンドに付かないよう、消した番号は使い回さない
            try db.run("CREATE TABLE commands (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, command_line TEXT NOT NULL)")
            // seq が大きいほど新しい。時計が戻っても順序が崩れないよう、日時では並べない
            try db.run("CREATE TABLE usage (item TEXT PRIMARY KEY, seq INTEGER NOT NULL)")
            try db.run("PRAGMA user_version = \(Self.version)")
        }
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    // MARK: コマンド

    /// 登録した順
    public func commands() throws -> [Command] {
        try locked {
            var result: [Command] = []
            try db.query("SELECT id, title, command_line FROM commands ORDER BY id") {
                guard let entry = CommandEntry(title: $0.text(1), commandLine: $0.text(2)) else { return }
                result.append(Command(id: $0.int(0), entry: entry))
            }
            return result
        }
    }

    @discardableResult
    public func addCommand(_ entry: CommandEntry) throws -> Command {
        try locked {
            var id: Int64 = 0
            try db.query("INSERT INTO commands (title, command_line) VALUES (?, ?) RETURNING id",
                         [.text(entry.title), .text(entry.commandLine)]) { id = $0.int(0) }
            return Command(id: id, entry: entry)
        }
    }

    public func updateCommand(id: Int64, to entry: CommandEntry) throws {
        try locked {
            var found = false
            try db.query("UPDATE commands SET title = ?, command_line = ? WHERE id = ? RETURNING id",
                         [.text(entry.title), .text(entry.commandLine), .int(id)]) { _ in found = true }
            guard found else { throw StoreError.notFound }
        }
    }

    public func deleteCommand(_ command: Command) throws {
        try locked {
            try db.transaction {
                try db.run("DELETE FROM commands WHERE id = ?", [.int(command.id)])
                try db.run("DELETE FROM usage WHERE item = ?", [.text(LaunchItem.command(command).id)])
            }
        }
    }

    /// タイトルとコマンドラインが両方同じものがまだない項目だけを返す
    public func unregistered(_ entries: [CommandEntry]) throws -> [CommandEntry] {
        var seen = Set(try commands().map(\.entry))
        return entries.filter { seen.insert($0).inserted }
    }

    /// まだないものだけを登録し、登録した数を返す。途中で失敗したら、1件も登録しない
    @discardableResult
    public func importCommands(_ entries: [CommandEntry]) throws -> Int {
        try locked {
            try db.transaction {
                let new = try unregistered(entries)
                for entry in new { try addCommand(entry) }
                return new.count
            }
        }
    }

    // MARK: 使った順

    /// 項目を選んだ時、アプリやコマンドを起動した時に呼ぶ
    public func markUsed(_ item: LaunchItem) throws {
        try locked {
            try db.run("INSERT OR REPLACE INTO usage (item, seq) VALUES (?, (SELECT COALESCE(MAX(seq), 0) + 1 FROM usage))",
                       [.text(item.id)])
        }
    }

    /// 項目の ID ごとの番号。大きいほど最近使った
    public func usage() throws -> [LaunchItem.ID: Int64] {
        try locked {
            var result: [String: Int64] = [:]
            try db.query("SELECT item, seq FROM usage") { result[$0.text(0)] = $0.int(1) }
            return result
        }
    }
}
