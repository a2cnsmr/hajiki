// UtusiCore を取り込んで使えるかと、utusi のデータを取り込む方法を確かめる（SPEC 8.1）。
// 一時フォルダに作ったデータだけを使い、実際の utusi のデータには触れない
import Foundation
import SQLite3
import UtusiCore

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("hassha-spike-\(UUID().uuidString)", isDirectory: true)
defer { try? fm.removeItem(at: root) }
let password = "correct horse battery"
var failures = 0

func check(_ label: String, _ ok: Bool) {
    print(ok ? "OK  " : "NG  ", label)
    if !ok { failures += 1 }
}

/// 元のデータベースを読むだけで、書き込み中でも矛盾のない複製を作る（SQLite の backup API）
func backup(from source: URL, to destination: URL) -> Bool {
    var a: OpaquePointer?, b: OpaquePointer?
    defer { sqlite3_close(a); sqlite3_close(b) }
    guard sqlite3_open_v2(source.path, &a, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
          sqlite3_open(destination.path, &b) == SQLITE_OK,
          let job = sqlite3_backup_init(b, "main", a, "main") else { return false }
    let result = sqlite3_backup_step(job, -1)
    return sqlite3_backup_finish(job) == SQLITE_OK && result == SQLITE_DONE
}

func migrate(from old: URL, to new: URL) throws -> Bool {
    try fm.createDirectory(at: new, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard backup(from: old.appendingPathComponent("utusi.sqlite3"), to: new.appendingPathComponent("snippets.sqlite3")) else { return false }
    try fm.copyItem(at: old.appendingPathComponent("clipboard"), to: new.appendingPathComponent("clipboard"))
    return true
}

for protected in [false, true] {
    let name = protected ? "保護あり" : "保護なし"
    let old = root.appendingPathComponent("utusi-\(protected)"), new = root.appendingPathComponent("hassha-\(protected)")
    let source = try Store(directory: old)
    try source.addSnippet(name: "b", body: "2")
    try source.markSnippetUsed(id: source.addSnippet(name: "住所", body: "東京都"))
    _ = try source.addText(TextClip(plain: "コピーした文字"))
    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    _ = try source.addImage(png)
    if protected { try source.protect(password: password) }
    let before = try Data(contentsOf: old.appendingPathComponent("utusi.sqlite3"))

    // source は開いたまま。utusi の起動中に取り込む場合に当たる
    check("\(name): 複製できる", try migrate(from: old, to: new))
    let store = try Store(directory: new, databaseName: "snippets.sqlite3")
    if protected {
        check("\(name): 複製もロックされている", store.protection == .locked)
        check("\(name): 違うパスワードでは開かない", try !store.unlock(password: "wrong password 123"))
        check("\(name): 同じパスワードで開く", try store.unlock(password: password))
    }
    check("\(name): スニペットと直近順が同じ", try store.snippets() == source.snippets())
    let history = try store.history()
    check("\(name): 履歴が同じ", try history == source.history() && history.count == 2)
    check("\(name): 履歴の中身を読める", try history.allSatisfy { try store.content(ofHistory: $0.id) == source.content(ofHistory: $0.id) })
    try store.addSnippet(name: "hassha だけ", body: "x")
    check("\(name): 追加しても元は変わらない", try source.snippets().count == 2
        && Data(contentsOf: old.appendingPathComponent("utusi.sqlite3")) == before)
}
print(failures == 0 ? "すべて成功" : "失敗 \(failures) 件")
if failures > 0 { try? fm.removeItem(at: root); exit(1) }
