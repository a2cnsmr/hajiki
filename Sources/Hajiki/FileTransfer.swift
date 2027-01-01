import AppKit
import HajikiCore
import SwiftUI
import UniformTypeIdentifiers
import UtusiCore

/// スニペットとコマンドの、読み込みと書き出し（SPEC 4.3、utusi の SPEC 4.8）。
/// 結果の文を返し、途中でやめた時は nil を返す
enum FileTransfer {
    /// 登録する前に、画面で確認するコマンド
    struct CommandPreview: Identifiable {
        let id = UUID()
        let new: [CommandEntry]
        let notes: [String]
    }

    enum CommandReading {
        case preview(CommandPreview)
        case nothing(String)
    }

    // MARK: コマンド

    static func chooseCommands(for store: LauncherStore) -> CommandReading? {
        chooseFile("コマンドのファイル（JSON）を選んでください").map { readCommands($0, for: store) }
    }

    /// 登録はしない
    static func readCommands(_ url: URL, for store: LauncherStore) -> CommandReading {
        do {
            let contents = try CommandFile.read(Data(contentsOf: url))
            let new = try store.unregistered(contents.entries)
            guard !new.isEmpty else {
                return .nothing(contents.entries.isEmpty ? "読み込めるコマンドがありませんでした" : "すべて登録済みのため、追加するコマンドはありませんでした")
            }
            var notes: [String] = []
            let registered = contents.entries.count - new.count
            if registered > 0 { notes.append("登録済みの\(registered)件は飛ばします") }
            if contents.invalidCount > 0 { notes.append("登録できない\(contents.invalidCount)件は読み込みません（タイトルかコマンドラインがないなど）") }
            return .preview(CommandPreview(new: new, notes: notes))
        } catch is CommandFile.ReadError {
            return .nothing("読み込めませんでした。hajiki から書き出した JSON ファイルを選んでください")
        } catch {
            return .nothing("ファイルを読み込めませんでした")
        }
    }

    static func register(_ preview: CommandPreview, in store: LauncherStore) -> String {
        do {
            return "\(try store.importCommands(preview.new))件のコマンドを登録しました"
        } catch {
            return "登録できませんでした。コマンドは追加されていません"
        }
    }

    static func exportCommands(from store: LauncherStore) -> String? {
        do {
            let commands = try store.commands()
            guard !commands.isEmpty else { return "書き出すコマンドがありません" }
            let data = try CommandFile.write(commands)
            let isSaved = try save(data, name: "hajiki-commands",
                                   message: "ファイルは暗号化されません。コマンドに書いたパスワードなども、そのまま残ります")
            return isSaved ? "\(commands.count)件のコマンドを書き出しました" : nil
        } catch {
            return "書き出せませんでした"
        }
    }

    // MARK: スニペット

    static func importSnippets(into store: Store) -> String? {
        guard let url = chooseFile("スニペットのファイル（JSON）を選んでください") else { return nil }
        let contents: SnippetFile.Contents
        let new: [SnippetFile.Entry]
        do {
            contents = try SnippetFile.read(Data(contentsOf: url))
            new = try store.unregistered(contents.entries)
        } catch is SnippetFile.ReadError {
            return "読み込めませんでした。対応する形式の JSON ファイルを選んでください"
        } catch {
            return "ファイルを読み込めませんでした"
        }
        guard !new.isEmpty else {
            return contents.entries.isEmpty ? "読み込めるスニペットがありませんでした" : "すべて登録済みのため、追加するスニペットはありませんでした"
        }

        let alert = NSAlert()
        alert.messageText = "\(new.count)件のスニペットを登録しますか？"
        alert.informativeText = notes(contents, new: new).map { "・" + $0 }.joined(separator: "\n")
        alert.addButton(withTitle: "登録")
        alert.addButton(withTitle: "キャンセル")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        do {
            return "\(try store.importSnippets(new))件のスニペットを登録しました"
        } catch {
            return "登録できませんでした。スニペットは追加されていません"
        }
    }

    private static func notes(_ contents: SnippetFile.Contents, new: [SnippetFile.Entry]) -> [String] {
        let registered = contents.entries.count - new.count
        let placeholders = new.filter { SnippetFile.hasPlaceholder($0.body) }.count
        var notes: [String] = []
        if registered > 0 { notes.append("登録済みの\(registered)件は飛ばします") }
        if contents.invalidCount > 0 { notes.append("名前か本文がない\(contents.invalidCount)件は読み込みません") }
        if placeholders > 0 { notes.append("\(placeholders)件に含まれる {date} などの変数は、ただの文字として登録します") }
        if contents.keywordCount > 0 { notes.append("キーワードは読み込みません") }
        return notes
    }

    static func exportSnippets(from store: Store) -> String? {
        do {
            let snippets = try store.snippets(order: .name)
            guard !snippets.isEmpty else { return "書き出すスニペットがありません" }
            let isSaved = try save(SnippetFile.write(snippets), name: "hajiki-snippets",
                                   message: "ファイルは暗号化されません。保管場所に注意してください")
            return isSaved ? "\(snippets.count)件のスニペットを書き出しました" : nil
        } catch {
            return "書き出せませんでした"
        }
    }

    // MARK: ファイルの選択

    private static func chooseFile(_ message: String) -> URL? {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.json]
        open.message = message
        open.prompt = "読み込む"
        return open.runModal() == .OK ? open.url : nil
    }

    /// やめた時は false
    private static func save(_ data: Data, name: String, message: String) throws -> Bool {
        let save = NSSavePanel()
        save.allowedContentTypes = [.json]
        save.nameFieldStringValue = "\(name)-\(Date().formatted(.iso8601.year().month().day())).json"
        save.message = message
        save.prompt = "書き出す"
        guard save.runModal() == .OK, let url = save.url else { return false }
        try data.write(to: url, options: .atomic)
        return true
    }
}

/// 読み込むコマンドの中身を、登録する前にすべて見せる（SPEC 4.3）
struct CommandPreviewSheet: View {
    let preview: FileTransfer.CommandPreview
    let onRegister: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(preview.new.count)件のコマンドを登録しますか？").font(.headline)
            Text("登録するだけで、実行はしません。中身を確かめてから登録してください。").font(.callout)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(preview.new.enumerated()), id: \.offset) { index, entry in
                        if index > 0 { Divider() }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: CommandFile.visible(entry.title)).fontWeight(.semibold)
                            Text(verbatim: CommandFile.visible(entry.commandLine))
                                .font(.system(.callout, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(6)
                                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
                        }
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                    }
                }
            }
            .frame(height: 260)
            .border(.separator)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(preview.notes + [
                    "hajiki に許可した権限（アクセシビリティなど）は、コマンドにも及びます",
                    "時間の制限はなく、hajiki を終了しても、権限を持ったまま動き続けます",
                ], id: \.self) { Text("・" + $0).fixedSize(horizontal: false, vertical: true) }
            }
            .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("キャンセル", action: onCancel).keyboardShortcut(.cancelAction)
                // 中身を見ずに Enter で登録しないよう、既定のボタンにはしない
                Button("登録", action: onRegister)
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}
