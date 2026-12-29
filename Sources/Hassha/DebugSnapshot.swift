#if DEBUG
import AppKit
import HasshaCore

/// 開発用: `Hassha --snapshot <フォルダ>` で、見本のデータを入れた各画面を PNG にし、キー操作の流れを確かめる。
/// 実際の保存先には触らず、アプリとコマンドも起動しない
enum DebugSnapshot {
    static func run(to directory: URL) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("hassha-snapshot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try LauncherStore(directory: temp)
        let apps = AppCatalog().apps()
        var opened: [String] = [], ran: [String] = []
        let controller = PanelController(store: store, catalog: AppCatalog(folders: []),
                                         openApp: { opened.append($0.fileName) }, runCommand: { ran.append($0.title) })
        // 空の一覧で調べ終わるのを待ってから、見本を入れる
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        controller.show(apps: apps + [InstalledApp(url: URL(fileURLWithPath: "/Applications/Utilities/Safari.app"), name: "Safari")])

        func save(_ view: NSView, _ name: String) throws {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name + ".png"))
        }
        let window = controller.panel, content = window.contentView!
        func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: chars,
                                     charactersIgnoringModifiers: chars, isARepeat: isRepeat, keyCode: code)!
            if !(flags.contains(.command) && window.performKeyEquivalent(with: e)) { window.sendEvent(e) }
        }
        func type(_ text: String) {
            (window.firstResponder as! NSTextView).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        let enter = { key(36, "\r") }, esc = { key(53, "\u{1b}") }, commandEnter = { key(36, "\r", .command) }
        let commandDelete = { key(51, "\u{7f}", .command) }, down = { key(125, "\u{F701}", [.function, .numericPad]) }
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "ok   \(what)" : "FAIL \(what)")
            if !ok { exit(1) }
        }
        var titles: [String] { controller.items.map(\.title) }

        controller.show(.home)
        try save(content, "home")
        check(titles.count == 5 && titles.first == "Search Snippets", "開いた直後は5項目だけを出す")
        enter()
        check(controller.screen == .home && controller.message != nil, "まだない機能は、開発中と知らせる")

        type("create com")
        enter()
        check(controller.screen == .editor, "絞り込んで Enter で登録画面を開く")
        commandEnter()
        check(controller.screen == .editor && controller.message == "タイトルを入力してください", "空のままでは保存しない")
        type("Open report")
        enter()
        commandEnter()
        check(controller.message == "コマンドラインを入力してください", "コマンドラインも必須")
        type("open ~/report.pdf")
        enter()
        type("echo done")
        check(controller.message == nil, "入力を始めると、案内を消す")
        try save(content, "editor")
        esc()
        check(controller.confirmation != nil, "変更がある時の Esc は確認を出す")
        esc()
        check(controller.screen == .editor && controller.confirmation == nil, "確認をやめると編集に戻る")
        commandEnter()
        check(try controller.screen == .home && store.commands().map(\.commandLine) == ["open ~/report.pdf\necho done"], "⌘Enter で改行を含めて保存する")
        check(titles.first == "Create Command", "使った機能が一番上に来る")

        try store.addCommand(CommandEntry(title: "Safari", commandLine: "open -a Safari https://example.com/")!)
        controller.show(.home)
        type("safari")
        try save(content, "home-typing")
        check(titles.filter { $0 == "Safari" }.count == 3, "入力すると、アプリとコマンドも出す")
        controller.show(.home)
        type("calculator")
        enter()
        check(opened == ["Calculator"], "最初の画面から、英語名でアプリを起動する")
        controller.show(.home)
        check(titles.first == "Create Command" && titles.count == 5, "直接起動しても、Search Apps は上がらない")

        type("search apps")
        enter()
        key(36, "\r", isRepeat: true)
        check(controller.screen == .searchApps && opened.count == 1, "Enter を押し続けても、先頭のアプリを起動しない")
        check(titles.count == apps.count + 3 && titles.first == apps.first { $0.fileName == "Calculator" }?.name, "使ったアプリが一番上に来る")
        type("open report")
        enter()
        check(ran == ["Open report"], "コマンドを実行する")
        controller.show(.searchApps)
        check(titles.first == "Open report", "実行したコマンドが一番上に来る")
        try save(content, "search-apps")

        key(14, "e", .command)
        check(controller.screen == .editor, "⌘E で編集する")
        type("Renamed")
        commandEnter()
        check(controller.screen == .searchApps && titles.first == "Renamed", "名前を変えても、使った順は変わらない")
        commandDelete()
        try save(content, "delete")
        check(try controller.confirmation != nil && store.commands().count == 2, "⌘⌫ は確認するまで削除しない")
        controller.show(apps: apps)
        check(controller.confirmation != nil, "確認の間にアプリの一覧が変わっても、確認を続ける")
        enter()
        check(try store.commands().map(\.title) == ["Safari"], "確認の Enter で削除する")
        commandDelete()
        check(controller.confirmation == nil && controller.message != nil, "アプリは削除できない")
        type("見つからない名前")
        try save(content, "empty")
        enter()
        check(opened.count == 1 && ran.count == 1, "候補がなければ何もしない")
        esc()
        check(controller.screen == .home, "Esc で最初の画面に戻る")
        down()
        down()
        enter()
        check(controller.message != nil, "↓ で項目を選ぶ")
        controller.close()

        let toast = Toast()
        toast.prepare(Launcher.message("Open report", .exitCode(127)))
        try save(toast.contentView, "toast")
    }
}
#endif
