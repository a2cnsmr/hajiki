import Foundation
import SQLite3
import UtusiCore

enum SQLValue {
    case int(Int64)
    case text(String)
}

/// SQLite の薄いラッパー。排他は呼び出し側（LauncherStore）が行う。
/// UtusiCore にも同じ役割のものがあるが、公開されていない
final class Database {
    private var handle: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        let code = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard code == SQLITE_OK else {
            sqlite3_close_v2(handle)
            throw StoreError.sqlite(code: code)
        }
        sqlite3_busy_timeout(handle, 2000)
    }

    deinit { sqlite3_close_v2(handle) }

    func run(_ sql: String, _ values: [SQLValue] = []) throws {
        try query(sql, values) { _ in }
    }

    func query(_ sql: String, _ values: [SQLValue] = [], each: (Row) throws -> Void) throws {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &statement, nil))
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            let position = Int32(i + 1)
            switch value {
            case .int(let n): try check(sqlite3_bind_int64(statement, position, n))
            case .text(let s): try check(sqlite3_bind_text(statement, position, s, Int32(s.utf8.count), Self.transient))
            }
        }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(code: code) }
            try each(Row(statement: statement!))
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK else { throw StoreError.sqlite(code: code) }
    }

    struct Row {
        let statement: OpaquePointer

        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func text(_ i: Int32) -> String {
            guard let p = sqlite3_column_blob(statement, i) else { return "" }
            return String(decoding: UnsafeRawBufferPointer(start: p, count: Int(sqlite3_column_bytes(statement, i))), as: UTF8.self)
        }
    }
}
