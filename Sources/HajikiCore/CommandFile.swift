import Foundation

/// コマンドの読み込み・書き出しに使う JSON（SPEC 4.3）。title と command を持つ項目の配列
public enum CommandFile {
    public struct Contents: Equatable, Sendable {
        /// 登録できる項目。ファイルの中での重複は除いてある。登録する前に、中身をすべて画面に出す
        public var entries: [CommandEntry] = []
        /// タイトルかコマンドラインがなく、読み込めない項目の数
        public var invalidCount = 0
    }

    public enum ReadError: Error { case invalidFormat }

    public static func read(_ data: Data) throws -> Contents {
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw ReadError.invalidFormat }
        var result = Contents()
        var seen = Set<CommandEntry>()
        for item in items {
            guard let entry = CommandEntry(title: item["title"] as? String ?? "", commandLine: item["command"] as? String ?? "") else {
                result.invalidCount += 1
                continue
            }
            if seen.insert(entry).inserted { result.entries.append(entry) }
        }
        return result
    }

    /// 読み込む前の確認に出す文字列。表示されない文字や、並びを逆に見せる文字を <U+202E> のように表す。
    /// そのまま出すと、見えているものと違うコマンドを登録させられる
    public static func visible(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            let isHidden = switch scalar.properties.generalCategory {
            case .control: scalar != "\n" && scalar != "\t"
            // U+200D は絵文字をつなぐのに使う
            case .format: scalar.value != 0x200D
            case .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: true
            default: false
            }
            if isHidden { result += "<U+" + String(format: "%04X", scalar.value) + ">" } else { result.unicodeScalars.append(scalar) }
        }
        return result
    }

    public static func write(_ commands: [Command]) throws -> Data {
        struct Item: Encodable {
            let title: String
            let command: String
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(commands.map { Item(title: $0.title, command: $0.commandLine) })
    }
}
