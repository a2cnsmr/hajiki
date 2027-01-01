#if DEBUG
import AppKit
@testable import HajikiCore
import MadoriCore
import MadoriEngine
import SwiftUI
import UtusiCore

/// 開発用: `Hajiki --snapshot <フォルダ>` で、見本のデータを入れた各画面を PNG にし、キー操作の流れを確かめる。
/// 実際の保存先には触らず、アプリとコマンドの起動もペーストもしない
@MainActor
enum DebugSnapshot {
    private static let sampleLayout: MadoriCore.Layout = {
        func window(_ app: String, _ title: String?, _ space: Int?, _ x: Double) -> StoredWindow {
            StoredWindow(bundleID: "com.example.\(app)", appName: app, title: title, orderInApp: 0, display: 0,
                         space: space.map { StoredSpace(index: $0, uuid: "space-\($0)") }, frame: Rect(x: x, y: 40, width: 720, height: 800), windowNumber: nil)
        }
        let size = Size(width: 1512, height: 982)
        let screen = StoredDisplay(index: 0, kind: .builtin, size: size, spaceCount: 2, reference: DisplayReference(name: "Built-in", uuid: "1", pixelSize: size, scale: 2))
        return MadoriCore.Layout(name: "自宅", configurationKey: "sample", displays: [screen],
                                 windows: [window("メール", "受信", 1, 0), window("メモ", nil, 2, 720)], storedAt: Date(timeIntervalSince1970: 1_800_000_000))
    }()

    static func run(to directory: URL) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("hajiki-snapshot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try LauncherStore(directory: temp)
        let apps = AppCatalog().apps()
        var opened: [String] = [], ran: [String] = []
        let snippets = try Store(directory: temp, databaseName: UtusiImport.snippetsDatabase)
        let monitor = ClipboardMonitor(store: snippets, isPaused: { true }, excludedApps: { [] })
        func makeController(_ snippets: Store) -> PanelController {
            PanelController(store: store, snippets: snippets, monitor: monitor, catalog: AppCatalog(folders: []),
                            openApp: { opened.append($0.fileName) }, runCommand: { ran.append($0.title) }, onPaste: { _ in })
        }
        let controller = makeController(snippets)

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
        /// `DispatchQueue.main.async` で先に頼まれた処理が、すべて終わるまで待つ。
        /// 決まった時間だけ待つと、遅い環境では始まる前に進んでしまう
        func finishQueued() {
            var isDone = false
            DispatchQueue.main.async { isDone = true }
            let limit = Date().addingTimeInterval(10)
            while !isDone, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            check(isDone, "頼んだ処理が終わる")
        }
        // 空の一覧で調べ終わるのを待ってから、見本を入れる。先に入れると、後から空の一覧で置き換わる
        controller.scanning.sync {}
        finishQueued()
        controller.show(apps: apps + [InstalledApp(url: URL(fileURLWithPath: "/Applications/Utilities/Safari.app"), name: "Safari")])
        var titles: [String] { controller.rows.map {
            switch $0 {
            case .launch(let item): item.title
            case .snippet(let snippet): snippet.name
            case .history(let item): if case .text(let preview) = item.kind { preview } else { "画像" }
            }
        } }

        controller.show(.home)
        try save(content, "home")
        check(titles.count == 5 && titles.first == "Search Snippets", "開いた直後は5項目だけを出す")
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
        // 読み直しだけが失敗した時。別の接続から表の名前を変えて、失敗させる
        let database = try Database(path: temp.appendingPathComponent("launcher.sqlite3").path)
        try database.run("ALTER TABLE commands RENAME TO hidden")
        controller.show(.searchApps)
        check(titles.count == apps.count + 1 && controller.message == "データを読み込めませんでした", "コマンドを読み込めなければ、前の候補を残さず、アプリだけを出す")
        type("renamed")
        enter()
        check(ran.count == 1, "読み込めなかったコマンドは実行しない")
        try database.run("ALTER TABLE hidden RENAME TO commands")
        controller.show(.searchApps)
        key(14, "e", .command)
        try database.run("ALTER TABLE usage RENAME TO hidden")
        commandEnter()
        check(controller.message == "「Renamed」を保存しましたが、一覧を読み込めませんでした" && titles.first == "Renamed", "保存した後に一覧を読み込めなければ、両方を知らせる")
        try database.run("ALTER TABLE hidden RENAME TO usage")
        controller.show(.searchApps)
        check(titles.first == "Renamed" && controller.message == nil, "読み込めるようになれば、元に戻る")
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
        check(controller.screen == .snippets || controller.screen == .history || controller.screen == .searchApps, "↓ で項目を選ぶ")

        // スニペット
        controller.show(.home)
        type("create sn")
        enter()
        check(controller.screen == .editor, "スニペットの登録画面を開く")
        commandEnter()
        check(controller.message == "名前を入力してください", "スニペットの名前は必須")
        type("挨拶")
        enter()
        type("こんにちは。")
        enter()
        type("\"引用符\" -- そのまま")
        try save(content, "snippet-editor")
        commandEnter()
        check(try snippets.snippets().map(\.body) == ["こんにちは。\n\"引用符\" -- そのまま"], "スニペットを保存する")
        check(titles.first == "Create Snippet", "登録も、使った順に数える")
        let used = try snippets.addSnippet(name: "んん 最近使ったもの", body: "git commit --amend --no-edit")
        try snippets.markSnippetUsed(id: used)
        type("search sn")
        enter()
        check(controller.screen == .snippets && titles == ["んん 最近使ったもの", "挨拶"], "スニペットを最近使った順に並べる")
        try save(content, "snippets")
        type("引用符")
        check(titles == ["挨拶"], "本文でも検索できる")
        key(14, "e", .command)
        type("挨拶2")
        commandEnter()
        check(try controller.screen == .snippets && snippets.snippets(matching: "挨拶2").count == 1, "⌘E でスニペットを編集する")
        commandDelete()
        check(try controller.confirmation != nil && snippets.snippets().count == 2, "スニペットの削除も確認する")
        enter()
        check(try snippets.snippets().map(\.name) == ["挨拶2"], "確認の Enter でスニペットを削除する")

        // 履歴
        let image = NSImage(size: NSSize(width: 320, height: 120), flipped: false) { r in
            NSGradient(starting: .systemTeal, ending: .systemPink)!.draw(in: r, angle: 20)
            return true
        }
        controller.show(.history)
        try save(content, "history-empty")
        check(titles.isEmpty, "履歴がない時")
        _ = try snippets.addText(TextClip(plain: "1行目\n  2行目"))
        _ = try snippets.addImage(image.tiffRepresentation!)
        _ = try snippets.addText(TextClip(plain: "https://example.com/"))
        controller.show(.history)
        try save(content, "history")
        check(titles == ["https://example.com/", "画像", "1行目\n  2行目"], "履歴を新しい順に並べる")
        down()
        key(1, "s", .command)
        check(controller.screen == .history && controller.message != nil, "画像はスニペットに登録できない")
        type("行目")
        key(1, "s", .command)
        check(controller.screen == .editor, "⌘S で履歴からスニペットの登録に進む")
        esc()
        check(controller.screen == .history, "変更がなければ、確認なしで履歴に戻る")
        commandDelete()
        check(try snippets.history().count == 2, "⌘⌫ で履歴を1件削除する")
        for _ in 1...3 { key(51, "\u{7f}", .command, isRepeat: true) }
        check(try snippets.history().count == 2, "⌘⌫ を押し続けても、続けて削除しない")
        controller.close()

        // 操作していない間に、選んでいた項目が消える
        for i in 1...50 { _ = try snippets.addText(TextClip(plain: "item \(i)")) }
        controller.open(.clipboardHistory, caller: nil)
        for _ in 1..<50 { down() }
        check(controller.selectedRow?.id == controller.rows.last?.id && titles.last == "item 1", "一番古い履歴を選ぶ")
        _ = try snippets.addText(TextClip(plain: "item 51"))
        monitor.onChange()
        try save(content, "selection-lost")
        check(titles.first == "item 51" && controller.selectedRow == nil, "選んでいた履歴が押し出されたら、別の履歴を選ばない")
        monitor.onChange()
        enter()
        check(controller.selectedRow == nil && controller.panel.isVisible, "選び直すまで Enter を無視する")
        down()
        check(controller.selectedRow?.id == controller.rows.first?.id, "↓ で選び直せる")
        _ = try snippets.addText(TextClip(plain: "item 52"))
        monitor.onChange()
        check(controller.selectedRow?.id == controller.rows[1].id, "新しいコピーが入っても、選んでいた履歴を選び続ける")
        controller.close()

        let zed = InstalledApp(url: URL(fileURLWithPath: "/Applications/Zed.app"), name: "Zed")
        let zedCommand = try store.addCommand(CommandEntry(title: "Zed", commandLine: "true")!)
        // この Mac に入っているアプリに左右されないよう、固定の一覧を使う
        for screen in [PanelController.Screen.home, .searchApps] {
            controller.show(apps: [zed])
            controller.show(screen)
            type("zed")
            if case .launch(.command)? = controller.selectedRow { down() }
            check(controller.selectedRow?.id == LaunchItem.app(zed).id, "同じ名前のコマンドがあるアプリを選ぶ")
            controller.show(apps: [])
            enter()
            check(titles == ["Zed"] && controller.selectedRow == nil && ran.count == 1, "選んでいたアプリが消えても、同じ名前のコマンドを実行しない")
        }
        try store.deleteCommand(zedCommand)
        controller.show(apps: apps)
        controller.close()

        // ロック中
        try snippets.protect(password: "correct horse battery")
        let locked = try Store(directory: temp, databaseName: UtusiImport.snippetsDatabase)
        let lockedController = makeController(locked)
        var asked: [HomeItem] = []
        // 最前面のアプリとは違うものを呼び出し元にして、引き継がれるかを見る
        let caller = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first ?? .current
        var handedOver: [NSRunningApplication?] = []
        lockedController.onLocked = { asked.append($0); handedOver.append($1) }
        for (screen, item) in [("search sn", HomeItem.searchSnippets), ("clip", .clipboardHistory), ("create sn", .createSnippet)] {
            lockedController.begin(caller: caller)
            (lockedController.panel.firstResponder as! NSTextView).insertText(screen, replacementRange: NSRange(location: NSNotFound, length: 0))
            lockedController.panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                              windowNumber: lockedController.panel.windowNumber, context: nil, characters: "\r",
                                                              charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
            check(asked.last == item && lockedController.screen == .home, "ロック中に \(item.title) を選ぶと、パスワードを求める")
        }
        check(handedOver.count == 3 && handedOver.allSatisfy { $0 == caller }, "ロックの解除に、最初の呼び出し元を引き継ぐ")
        controller.begin(caller: handedOver[0])
        check(controller.caller == caller, "解除後のペースト先は、最初の呼び出し元のまま")
        controller.close()
        lockedController.show(.searchApps)
        check(lockedController.rows.count == 1, "ロック中もコマンドを使える")
        lockedController.close()
        let host = NSHostingView(rootView: UnlockView(protection: Protection(store: locked), onUnlock: {}, onLater: {}))
        let unlockWindow = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        unlockWindow.contentView = host
        try save(host, "unlock")

        // 設定
        let defaults = MemoryDefaults()
        let settings = Settings(defaults: defaults, initialHotKey: .development)
        settings.excludedApps = ["com.apple.calculator", "com.example.missing"]
        // ウィンドウ配置。実際のウィンドウは動かさない
        let madori = temp.appendingPathComponent("madori.json"), layouts = temp.appendingPathComponent("layouts.json")
        let original = try LayoutFile(layouts: [Self.sampleLayout]).encode()
        try original.write(to: madori)
        var madoriRuns = false, importAsked = 0, imports = false, overlapAsked = 0, prompted = 0, toasts: [String] = [], saveAsked: [URLSave.Target] = []
        let hotKeys = HotKeyCenter()
        let layout = WindowLayout(
            settings: settings, hotKeys: hotKeys, file: layouts, log: nil,
            importer: MadoriImport(source: madori, destination: layouts, settings: nil),
            overlap: OverlapWarning(isOn: { settings.managesWindows }, turnOff: { settings.managesWindows = false }, isOtherRunning: { madoriRuns },
                                    quitOther: { madoriRuns = false }, ask: { overlapAsked += 1; return .quitOther }),
            outside: .init(asksToImport: { _ in importAsked += 1; return imports }, asksToSave: { saveAsked.append($0); return false }, promptPermission: { prompted += 1 }, toast: { toasts.append($0) }))
        func switchWindows(_ isOn: Bool) {
            settings.managesWindows = isOn
            finishQueued()
        }
        func settingsWindow(_ snippets: Store, _ protection: Protection) -> NSWindow {
            let view = SettingsView(settings: settings, protection: protection, windowLayout: layout, store: store, snippets: snippets, changeHotKey: { _ in true },
                                    suspendHotKey: { _ in }, deleteAllHistory: {}, unlock: {}).frame(height: 1000)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 1000), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            return window
        }
        let protection = Protection(store: snippets)
        try save(settingsWindow(snippets, protection).contentView!, "settings")
        try save(settingsWindow(locked, Protection(store: locked)).contentView!, "settings-locked")
        for purpose in [PasswordSheet.Purpose.turnOn, .change, .turnOff, .export] {
            let sheet = NSHostingView(rootView: PasswordSheet(purpose: purpose, protection: protection, onDone: {}, onCancel: {}))
            sheet.frame.size = sheet.fittingSize
            try save(sheet, "password-\(purpose.rawValue)")
        }

        check(!settings.managesWindows && layout.engine == nil && layout.panelActions.isEmpty, "ウィンドウ配置の初期値はオフで、何も見張らない")
        layout.perform(.restore)
        check(toasts.count == 1 && layout.engine == nil, "オフの間に呼ばれたら、オフだと知らせるだけ")
        switchWindows(true)
        check(layout.isRunning, "オンにすると始める")
        check(importAsked == 1, "初めてオンにした時に、取り込むか尋ねる（\(importAsked)回）")
        check(!FileManager.default.fileExists(atPath: layouts.path), "取り込まなければ、間取りを作らない")
        check(layout.canImport, "取り込まなかった時は、後から取り込める")
        check(prompted == (Paster.isAllowed ? 0 : 1), "許可がなければ、macOS の案内を出す")
        switchWindows(false)
        check(!layout.isRunning && layout.panelActions.isEmpty, "オフにすると止める")
        madoriRuns = true
        switchWindows(true)
        check(importAsked == 1 && overlapAsked == 1 && !madoriRuns && layout.isRunning, "2回目からは取り込みを尋ねず、madori が起動中なら知らせる")
        toasts = []
        layout.perform(.restore)
        layout.perform(.undo)
        check(toasts.count == 2, "復元や取り消しができない時は、理由を知らせる")
        // madori には保存のキーがない。取り込んだ後に、前のキーが残らないことを見る
        let saveKey = HotKey(keyCode: 109, modifiers: HotKey.development.modifiers)
        func isFree(_ key: HotKey) -> Bool {
            defer { hotKeys.unregister(id: 99) }
            return hotKeys.register(key, id: 99) {}
        }
        check(layout.changeHotKey(.save, to: saveKey), "ショートカットを登録する（登録できない環境では、ここで止まる）")
        check(!isFree(saveKey), "登録したキーは、ほかの操作に使えない")
        var replaced = 0
        layout.onReplaceStore = { replaced += 1 }
        layout.importLater()
        check(settings.windowHotKeys[.save] == saveKey && !isFree(saveKey) && layout.isRunning && replaced == 0, "取り込みをやめたら、前のショートカットのまま続ける")
        imports = true
        layout.importLater()
        check(settings.windowHotKeys.isEmpty && isFree(saveKey), "取り込んで割り当てがなくなったショートカットは、動かない")
        check(replaced == 1, "取り込んだら、前の間取りを見ている画面を閉じる")
        check(try layout.isRunning && !layout.canImport && layout.engine?.store.layouts == [Self.sampleLayout] && Data(contentsOf: madori) == original,
              "後から取り込める。madori のデータは変えない")
        let tileKey = HotKey(keyCode: 111, modifiers: HotKey.development.modifiers)
        check(layout.changeHotKey(.tile, to: tileKey), "ショートカットを割り当てる")
        check(!layout.changeHotKey(.save, to: tileKey) && settings.windowHotKeys == [.tile: tileKey],
              "ほかの操作と同じショートカットは登録しない")
        settings.windowExcludedApps = ["com.apple.finder"]
        try save(settingsWindow(snippets, protection).contentView!, "settings-windows")
        let layoutsView = NSHostingView(rootView: LayoutsView(store: layout.engine!.store, currentKey: { "" }))
        let layoutsWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        layoutsWindow.isReleasedWhenClosed = false
        layoutsWindow.contentView = layoutsView
        try save(layoutsView, "layouts")
        let layoutMenu = WindowLayoutMenu(layout: layout, focus: AppFocus(), editLayouts: {})
        check(layoutMenu.makeItem()?.submenu?.items.contains { $0.title == "すべてのウィンドウを保存" } == true, "オンの間は、メニューに操作を出す")
        check(layout.iconState == (layout.engine!.permission == .granted ? .normal : .attention), "許可がなければ、アイコンに丸印を付ける")

        // URL からの操作。許可があれば尋ね、なければ尋ねずに理由を知らせる
        let isPermitted = layout.engine!.permission == .granted
        toasts = []
        layout.perform(WindowURL(URL(string: "hajiki://window/store")!, scheme: "hajiki")!)
        finishQueued()
        check(isPermitted ? saveAsked == [.all] && toasts.isEmpty : saveAsked.isEmpty && toasts == ["権限がないため保存できません"],
              "URL からは、確認せずに保存しない")

        // パネルからの操作
        var windowActions: [WindowAction] = []
        controller.windowActions = { layout.panelActions }
        controller.onWindowAction = { windowActions.append($0) }
        controller.show(.home)
        check(titles.count == 5, "ウィンドウ配置の操作は、入力するまで出さない")
        type("window")
        check(titles.starts(with: ["Restore Windows", "Tile Windows", "Undo Window Layout"]), "入力すると、ウィンドウ配置の操作も出す")
        try save(content, "home-windows")
        enter()
        check(windowActions == [.restore] && !controller.panel.isVisible, "パネルを閉じてから、ウィンドウを復元する")
        var refused = 0, switching = true
        controller.isSwitchingSpaces = { switching }
        controller.onRefuseToOpen = { refused += 1 }
        controller.toggle()
        check(refused == 1 && !controller.panel.isVisible, "Space を切り替えて戻している間は、パネルを開かない")
        switching = false
        controller.open(.createCommand, caller: nil)
        switching = true
        controller.open(nil, caller: nil)
        check(controller.panel.isVisible && controller.screen == .editor && refused == 1, "すでに開いているパネルは閉じない")
        controller.close()
        controller.isSwitchingSpaces = { false }
        switchWindows(false)
        check(layoutMenu.makeItem() == nil, "オフの間は、メニューに出さない")
        check(layout.iconState == .normal, "オフの間は、アイコンに丸印を付けない")

        // URL からの保存
        var targets: [URLSave.Target] = [], saved: [StoreScope] = [], allows = false, front: URLSave.App? = (42, "メモ")
        let urlSave = URLSave(front: { front }, asks: {
            targets.append($0)
            front = nil // 確認を出すと、hajiki が前面になる
            return allows
        })
        func requestSave(_ scope: String?) -> Bool { urlSave.request(scope: scope) { saved.append($0) } }
        check(requestSave(nil) && requestSave("app"), "URL からの保存を受け付ける")
        check(saved.isEmpty && urlSave.isAsking, "尋ねる前には保存しない")
        finishQueued()
        check(!urlSave.isAsking && targets == [.all] && saved.isEmpty, "一度に何件届いても1回だけ尋ね、断られたら保存しない")
        allows = true
        front = (42, "メモ")
        check(requestSave("app"), "断った後も、次の保存を受け付ける")
        finishQueued()
        front = (43, "メール")
        check(requestSave("window"), "ウィンドウ1枚の保存も受け付ける")
        finishQueued()
        let isRightTarget = if saved.count == 2, case .app(pid: 42) = saved[0], case .window(pid: 43) = saved[1] { true } else { false }
        check(isRightTarget && targets.suffix(2) == [.app(name: "メモ"), .window(appName: "メール")], "許可したら、尋ねる前に作業中だったアプリを保存する")
        front = nil
        check(!requestSave("app") && targets.count == 3, "作業中のアプリが分からなければ、尋ねずに断る")
        check(URLSave.makeAlert(.all).buttons.map(\.keyEquivalent) == ["", "\u{1b}"], "確認の Enter では保存しない")

        // メニューバーのアイコン
        var shown: [Data] = [], reducesMotion = false
        let icon = StatusIcon(reducesMotion: { reducesMotion }) { shown.append($0.tiffRepresentation!) }
        /// 指定した枚数になるまで待つ
        func waitForFrames(_ count: Int) {
            let limit = Date().addingTimeInterval(10)
            while shown.count < count, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        icon.update(.normal)
        icon.update(.attention)
        check(shown.count == 2 && shown[0] != shown[1], "確認が必要なら、アイコンに丸印を付ける")
        shown = []
        icon.update(.restoring)
        waitForFrames(2)
        icon.update(.restoring)
        waitForFrames(4)
        check(Set(shown.prefix(3)).count == 3 && shown.count >= 4 && shown[0] == shown[3], "復元中は、途中でまた知らせを受けても、続きから動かす")
        icon.update(.normal)
        shown = []
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        check(shown.isEmpty, "復元が終わったら、動きを止める")
        reducesMotion = true
        icon.update(.restoring)
        waitForFrames(3)
        check(shown.count >= 3 && Set(shown).count == 1, "「視差効果を減らす」がオンなら、動かさない")
        icon.update(.normal)
        let iconSheet = NSStackView(views: ([StatusImage.make(attention: false), StatusImage.make(attention: true), StatusImage.restoring(step: nil)]
            + (0..<3).map { StatusImage.restoring(step: $0) }).map { image in
                let view = NSImageView(image: image)
                view.imageScaling = .scaleProportionallyUpOrDown
                view.widthAnchor.constraint(equalToConstant: 72).isActive = true
                view.heightAnchor.constraint(equalToConstant: 72).isActive = true
                return view
            })
        iconSheet.frame = NSRect(x: 0, y: 0, width: 480, height: 90)
        try save(iconSheet, "status-icon")
        controller.windowActions = { [] }

        let shortcut = HotKey(keyCode: 49, modifiers: HotKey.initial.modifiers)
        check(settings.hotKey.label == "⌃⌥⇧Space" && shortcut.label == "⌥⇧Space", "ショートカットを記号で表す")
        settings.hotKey = shortcut
        settings.isPaused = true
        check(!settings.showsSize, "サイズ表示の初期値はオフ")
        settings.showsSize = true
        let reopened = Settings(defaults: defaults, initialHotKey: .development)
        check(reopened.hotKey == shortcut && reopened.isPaused && reopened.showsSize && reopened.autoOnWake && !reopened.autoSwitchSpaces
            && reopened.windowHotKeys == [.tile: tileKey] && reopened.excludedApps == settings.excludedApps, "設定を保存し、次の起動で読み込む")

        let recorder = RecorderButton()
        let recorderWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
        recorderWindow.isReleasedWhenClosed = false
        recorderWindow.contentView!.addSubview(recorder)
        var suspended = false, recorded: [HotKey] = []
        recorder.onStart = { suspended = true }
        recorder.onEnd = { suspended = false }
        recorder.onRecord = { recorded.append($0) }
        func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            recorder.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: recorderWindow.windowNumber,
                                                    context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code)!)
        }
        recorder.start()
        check(suspended, "キーの入力待ちの間は、今のショートカットを止める")
        press(53)
        check(!suspended && recorded.isEmpty, "Esc で変えずにやめる")
        recorder.start()
        press(49, .shift)
        check(suspended && recorded.isEmpty, "⇧ だけの組み合わせは受け付けない")
        press(49, [.option, .shift])
        check(!suspended && recorded == [shortcut], "押したキーを受け取る")
        recorder.start()
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: recorderWindow)
        check(!suspended, "入力待ちのまま離れても、ショートカットを元に戻す")

        // ウィンドウサイズ表示
        settings.showsSize = false
        var sunpoRuns = false, askedCount = 0, answer = OverlapWarning.Answer.keepBoth
        let display = SizeDisplay(settings: settings, overlap: OverlapWarning(
            isOn: { settings.showsSize }, turnOff: { settings.showsSize = false }, isOtherRunning: { sunpoRuns },
            quitOther: { sunpoRuns = false }, ask: { askedCount += 1; return answer }))
        func turnOn() {
            settings.showsSize = true
            finishQueued()
        }
        check(!display.isRunning, "オフの間は、マウスを監視しない")
        turnOn()
        check(display.isRunning && askedCount == 0, "オンにすると監視を始める")
        settings.showsSize = false
        check(!display.isRunning, "オフに戻すと監視を止める")
        sunpoRuns = true
        turnOn()
        check(askedCount == 1 && display.isRunning && settings.showsSize && sunpoRuns, "sunpo が起動中なら知らせ、そのまま使うこともできる")
        settings.showsSize = false
        answer = .turnOff
        turnOn()
        check(askedCount == 2 && !display.isRunning && !settings.showsSize && sunpoRuns, "hajiki の側をオフにできる")
        answer = .quitOther
        turnOn()
        check(askedCount == 3 && display.isRunning && !sunpoRuns, "sunpo を終了して、hajiki の側を使える")
        settings.showsSize = false

        // コマンドの読み込み
        let file = temp.appendingPathComponent("commands.json")
        try Data(#"[{"title":"Safari","command":"open -a Safari https://example.com/"},{"title":"片付け","command":"cd ~/Downloads\nls -la | head \u202Etxt.exe"},{"title":""}]"#.utf8).write(to: file)
        let count = try store.commands().count
        guard case .preview(let preview) = FileTransfer.readCommands(file, for: store) else { return check(false, "コマンドのファイルを読む") }
        check(try preview.new.map(\.title) == ["片付け"] && preview.notes.count == 2 && store.commands().count == count, "読んだだけでは登録しない")
        let previewSheet = NSHostingView(rootView: CommandPreviewSheet(preview: preview, onRegister: {}, onCancel: {}))
        previewSheet.frame.size = previewSheet.fittingSize
        try save(previewSheet, "command-preview")
        check(try FileTransfer.register(preview, in: store) == "1件のコマンドを登録しました" && store.commands().count == count + 1 && ran.count == 1,
              "確認した後に登録し、実行はしない")
        guard case .nothing = FileTransfer.readCommands(file, for: store) else { return check(false, "同じファイルは2回登録しない") }
        try Data("{}".utf8).write(to: file)
        guard case .nothing = FileTransfer.readCommands(file, for: store) else { return check(false, "形式の違うファイルは登録しない") }
        check(try store.commands().count == count + 1, "登録済みのものや、形式の違うファイルは登録しない")

        // 設定を開く
        var settingsOpened = 0
        controller.onOpenSettings = { settingsOpened += 1 }
        controller.open(nil, caller: nil)
        key(43, ",", .command)
        check(settingsOpened == 1 && !controller.panel.isVisible, "⌘, でパネルを閉じて設定を開く")
        controller.open(.createCommand, caller: nil)
        type("途中")
        key(43, ",", .command)
        check(settingsOpened == 1 && controller.confirmation != nil, "編集中の変更があれば、設定を開く前に確認する")
        esc()
        check(controller.screen == .editor && controller.panel.isVisible && settingsOpened == 1, "確認をやめると編集に戻り、設定は開かない")
        key(43, ",", .command)
        enter()
        check(settingsOpened == 2 && !controller.panel.isVisible, "破棄すると設定を開く")

        // 処理中
        controller.isBusy = { true }
        controller.begin(caller: nil)
        type("clip")
        enter()
        check(controller.screen == .home && controller.message != nil, "暗号化の処理中は、スニペットと履歴を開かない")
        controller.begin(caller: nil)
        type("create com")
        enter()
        check(controller.screen == .editor, "処理中もコマンドは使える")
        controller.close()

        let failures: [(CommandRunner.Failure, String)] = [
            (.couldNotStart, "シェルを起動できませんでした"), (.exitCode(127), "コマンドが見つかりません"), (.exitCode(3), "終了コード 3"), (.signal(9), "シグナル 9"),
        ]
        check(failures.allSatisfy { Launcher.message("Open report", $0).contains("Open report") && Launcher.message("Open report", $0).contains($1) },
              "失敗したコマンドの名前と理由を知らせる")

        let latest = UtusiCore.LatestRelease.parse(Data(#"{"tag_name":"v0.2.0","html_url":"https://example.com/"}"#.utf8))!
        func update(_ result: Result<UtusiCore.UpdateCheckResult, Error>) -> UpdateGuide.Message { UpdateGuide.message(for: result, current: "0.1.0") }
        check(update(.success(.newer(latest))).page == latest.pageURL && update(.success(.newer(latest))).title.contains("0.2.0"), "新しい版があれば、リリースのページを案内する")
        check(update(.success(.upToDate(latest))).page == nil && update(.success(.noRelease)).page == nil
            && update(.failure(UtusiCore.UpdateCheckError.badResponse(status: 500))).isProblem, "新しい版がない時と、確認できない時は、ページを案内しない")

        let toast = Toast()
        toast.prepare(Launcher.message("Open report", .exitCode(127)))
        try save(toast.contentView, "toast")
    }
}

/// ファイルに保存しない設定
private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}
#endif
