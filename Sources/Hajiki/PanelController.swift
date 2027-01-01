import AppKit
import Carbon.HIToolbox
import HajikiCore
import UtusiCore

/// ショートカットで開くパネル（SPEC 4.1〜4.5）。操作は utusi に合わせる
final class PanelController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    enum Screen { case home, searchApps, snippets, history, editor }

    /// 一覧の1行
    enum Row {
        case launch(LaunchItem)
        case snippet(Snippet)
        case history(HistoryItem)

        var id: String {
            switch self {
            case .launch(let item): item.id
            case .snippet(let snippet): "snippet:\(snippet.id)"
            case .history(let item): "history:\(item.id)"
            }
        }
    }

    /// 編集中のコマンドかスニペット
    private struct Draft {
        var kind: ItemEditor.Kind
        var id: Int64?
        var title: String
        var body: String
        var returnTo: Screen
    }

    let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 420),
                         styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
    /// スニペットや履歴がロック中に選ばれた時。パネルは先に閉じる。解除したら、
    /// 渡した呼び出し元で `open(_:caller:)` を呼ぶと続きに進む
    var onLocked: (HomeItem, _ caller: NSRunningApplication?) -> Void = { _, _ in }
    /// ⌘, が押された時。パネルは先に閉じる
    var onOpenSettings: () -> Void = {}
    /// 暗号化などの処理中か。その間にスニペットと履歴を読むと、終わるまで画面が止まる
    var isBusy: () -> Bool = { false }
    /// Space を切り替えて、ウィンドウを戻しているか。その間は新しく開かず、ペーストはコピーだけにする。
    /// 切り替わった先の、別のアプリに貼り付けないため
    var isSwitchingSpaces: () -> Bool = { false }
    /// 上の理由で開かなかった時
    var onRefuseToOpen: () -> Void = {}
    /// 今使えるウィンドウ配置の操作
    var windowActions: () -> [WindowAction] = { [] }
    /// パネルを閉じてから呼ぶ
    var onWindowAction: (WindowAction) -> Void = { _ in }
    private let store: LauncherStore
    private let snippets: Store
    private let monitor: ClipboardMonitor
    private let catalog: AppCatalog
    private let openApp: (InstalledApp) -> Void
    private let runCommand: (Command) -> Void
    private let onPaste: (Paster.Outcome) -> Void
    private let inputSource = InputSourceSwitcher()
    /// アプリの一覧を調べる間も、画面を止めない
    private let scanning = DispatchQueue(label: "hajiki.apps", qos: .userInitiated)

    private let field = NSTextField()
    private let table = NSTableView()
    private let list = NSView()
    private let empty = NSTextField(labelWithString: "")
    private let footer = NSTextField(labelWithString: "")
    private let editor = ItemEditor()

    private(set) var screen = Screen.home
    private var contents = LaunchList(apps: [], commands: [], usage: [:])
    private(set) var rows: [Row] = []
    private var draft: Draft?
    /// 下端に出している確認。Enter で実行、Esc でやめる
    private(set) var confirmation: (() -> Void)?
    private(set) var message: String?
    /// パネルを開いた時に最前面だったアプリ。ここへペーストする
    private(set) var caller: NSRunningApplication?

    convenience init(store: LauncherStore, snippets: Store, monitor: ClipboardMonitor, launcher: Launcher) {
        self.init(store: store, snippets: snippets, monitor: monitor, catalog: AppCatalog(),
                  openApp: launcher.open, runCommand: launcher.run, onPaste: launcher.report)
    }

    init(store: LauncherStore, snippets: Store, monitor: ClipboardMonitor, catalog: AppCatalog,
         openApp: @escaping (InstalledApp) -> Void, runCommand: @escaping (Command) -> Void, onPaste: @escaping (Paster.Outcome) -> Void) {
        self.store = store
        self.snippets = snippets
        self.monitor = monitor
        self.onPaste = onPaste
        self.catalog = catalog
        self.openApp = openApp
        self.runCommand = runCommand
        super.init()
        setUpPanel()
        setUpViews()
        editor.onCancel = { [weak self] in self?.cancelEditing() }
        editor.onChange = { [weak self] in
            guard let self, confirmation == nil, message != nil else { return }
            message = nil
            updateFooter()
        }
        monitor.onChange = { [weak self] in
            guard let self, panel.isVisible, screen == .history, confirmation == nil else { return }
            reload(keepSelection: true)
        }
        scanApps()
    }

    // MARK: 開閉

    var isEditing: Bool { panel.isVisible && screen == .editor && isDirty }

    /// ショートカットが押された時
    func toggle() {
        if !panel.isVisible { open() }
        else if screen == .editor { panel.isKeyWindow ? cancelEditing() : panel.makeKeyAndOrderFront(nil) }
        else { close() }
    }

    func open() {
        let front = NSWorkspace.shared.frontmostApplication
        open(nil, caller: front == .current ? nil : front)
    }

    /// `item` を渡すと、最初の画面でそれを選んだところから始める。
    /// ペーストする時に `caller` が最前面でなければ、コピーだけになる
    func open(_ item: HomeItem?, caller: NSRunningApplication?) {
        if panel.isVisible { return panel.makeKeyAndOrderFront(nil) }
        if isSwitchingSpaces() { return onRefuseToOpen() }
        begin(caller: caller)
        scanApps()
        place()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        if let item { enter(item) }
    }

    func begin(caller: NSRunningApplication?) {
        self.caller = caller
        show(.home)
    }

    func close() {
        inputSource.restore()
        confirmation = nil
        draft = nil
        panel.orderOut(nil)
    }

    /// 外をクリックしたら閉じる。編集中は入力内容を失わないよう残す
    func windowDidResignKey(_ notification: Notification) {
        if panel.isVisible, screen != .editor { close() }
    }

    /// マウスのある画面の、中央より少し上に出す
    private func place() {
        let mouse = NSEvent.mouseLocation
        guard let f = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.minY + (f.height - size.height) * 0.62))
    }

    /// 前回の一覧をすぐ使い、調べ終わったら入れ替える
    private func scanApps() {
        scanning.async { [weak self, catalog] in
            let apps = catalog.apps()
            DispatchQueue.main.async { self?.show(apps: apps) }
        }
    }

    func show(apps: [InstalledApp]) {
        guard contents.apps != apps else { return }
        contents.apps = apps
        // 確認を出している間に、選択中の行を変えない
        if screen == .home || screen == .searchApps, confirmation == nil { reload(keepSelection: true) }
    }

    // MARK: 画面

    func show(_ next: Screen) {
        screen = next
        confirmation = nil
        message = nil
        next == .home ? inputSource.useASCII() : inputSource.restore()
        field.isHidden = next == .editor
        list.isHidden = next == .editor
        editor.isHidden = next != .editor
        guard next != .editor else { return updateFooter() }
        draft = nil
        field.stringValue = ""
        field.placeholderString = switch next {
        case .home: "Search features, apps and commands"
        case .searchApps: "Search apps and commands"
        case .snippets: "Search snippets"
        case .history, .editor: "Search clipboard history"
        }
        loadContents()
        reload()
        panel.makeFirstResponder(field)
    }

    private static let loadFailure = "データを読み込めませんでした"

    private func loadContents() {
        contents.windowActions = windowActions()
        do {
            contents.commands = try store.commands()
        } catch {
            // 前の内容を残すと、変更する前や削除したはずのコマンドを実行できてしまう
            contents.commands = []
            message = Self.loadFailure
        }
        // 並び順だけの情報なので、失敗したら前のものを使う
        do { contents.usage = try store.usage() } catch { message = Self.loadFailure }
    }

    /// `keepSelection` は、操作していない間に一覧が変わった時に使う。選んでいた項目が消えたら、選択を外す。
    /// 別の項目に移すと、続けて押した Enter で、選んでいないコマンドの実行やペーストをしてしまう
    private func reload(keepSelection: Bool = false) {
        let keepsSelection = keepSelection && !rows.isEmpty
        let selected = selectedRow?.id
        let query = field.stringValue
        do {
            rows = switch screen {
            case .home: contents.home(matching: query).map(Row.launch)
            case .searchApps: contents.search(matching: query).map(Row.launch)
            case .snippets: try snippets.snippets(matching: query).map(Row.snippet)
            case .history: try snippets.history(matching: query).map(Row.history)
            case .editor: rows
            }
        } catch {
            rows = []
            message = Self.loadFailure
        }
        table.reloadData()
        if let index = keepsSelection ? rows.firstIndex(where: { $0.id == selected }) : rows.indices.first {
            select(index)
        } else {
            table.deselectAll(nil)
        }
        empty.isHidden = !rows.isEmpty
        empty.stringValue = switch screen {
        case .snippets where query.isEmpty: "スニペットはまだありません"
        case .history where query.isEmpty: "履歴はまだありません"
        default: "見つかりません"
        }
        updateFooter()
    }

    private func select(_ row: Int) {
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    var selectedRow: Row? { rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil }

    private func updateFooter() {
        footer.textColor = confirmation == nil ? .secondaryLabelColor : .systemRed
        if let message { footer.stringValue = message; return }
        let back = screen == .home ? "esc 閉じる" : "esc 戻る"
        footer.stringValue = switch (screen, selectedRow) {
        case (.editor, _): "⌘↩ 保存　esc 取り消し"
        case (_, nil) where !rows.isEmpty: "選んでいた項目がなくなりました。↑↓ で選び直してください　\(back)"
        case (.snippets, _): "↩ ペースト　⌘E 編集　⌘⌫ 削除　\(back)"
        case (.history, _): monitor.notice ?? "↩ ペースト　⌘S スニペットに登録　⌘⌫ 削除　\(back)"
        case (_, .launch(.command)): "↩ 実行　⌘E 編集　⌘⌫ 削除　\(back)"
        case (_, .launch(.window)): "↩ 実行　\(back)"
        case (_, .launch(.app)): "↩ 起動　\(back)"
        default: "↑↓ 選択　↩ 決定　⌘, 設定　\(back)"
        }
    }

    private func say(_ text: String) {
        message = text
        updateFooter()
    }

    private func confirm(_ text: String, _ action: @escaping () -> Void) {
        confirmation = action
        say(text)
    }

    private func dismissConfirmation() {
        guard confirmation != nil else { return }
        confirmation = nil
        message = nil
        updateFooter()
    }

    // MARK: 決定

    private func choose(_ row: Row) {
        switch row {
        case .launch(let item):
            markUsed(item)
            switch item {
            case .home(let home): enter(home)
            case .window(let action):
                close()
                onWindowAction(action)
            case .app(let app):
                close()
                openApp(app)
            case .command(let command):
                close()
                runCommand(command)
            }
        case .snippet(let snippet):
            paste(.text(TextClip(plain: snippet.body))) { [snippets] in
                // 並び順のためだけの記録なので、失敗してもペーストは続ける
                try? snippets.markSnippetUsed(id: snippet.id)
            }
        case .history(let item):
            do {
                let content = try snippets.content(ofHistory: item.id)
                try snippets.moveToTop(historyID: item.id)
                paste(content)
            } catch {
                reload(keepSelection: true)
                say("この履歴は利用できません")
            }
        }
    }

    private static let busyMessage = "スニペットと履歴を処理しています。終わってから、もう一度お試しください"

    /// 最初の画面の項目に進む
    private func enter(_ item: HomeItem) {
        let needsSnippets = [.searchSnippets, .createSnippet, .clipboardHistory].contains(item)
        if needsSnippets, isBusy() { return say(Self.busyMessage) }
        if needsSnippets, snippets.protection == .locked {
            close()
            return onLocked(item, caller)
        }
        switch item {
        case .searchSnippets: show(.snippets)
        case .clipboardHistory: show(.history)
        case .searchApps: show(.searchApps)
        case .createSnippet: edit(Draft(kind: .snippet, id: nil, title: "", body: "", returnTo: .home))
        case .createCommand: edit(Draft(kind: .command, id: nil, title: "", body: "", returnTo: .home))
        }
    }

    private func paste(_ content: ClipContent, onWritten: () -> Void = {}) {
        let written = monitor.write(content)
        guard written.isComplete else { return say("クリップボードに書き込めませんでした。もう一度お試しください") }
        onWritten()
        let target = isSwitchingSpaces() ? nil : caller
        close()
        Paster.paste(into: target, change: written.changeCount, done: onPaste)
    }

    /// 並び順のためだけの記録なので、失敗しても先に進む
    private func markUsed(_ item: LaunchItem) { try? store.markUsed(item) }

    // MARK: 編集と削除

    private func edit(_ new: Draft) {
        show(.editor)
        draft = new
        editor.fill(new.kind, title: new.title, body: new.body)
        panel.makeFirstResponder(editor.title)
    }

    private func editSelected() {
        switch selectedRow {
        case .launch(.command(let command)):
            edit(Draft(kind: .command, id: command.id, title: command.title, body: command.commandLine, returnTo: screen))
        case .snippet(let snippet):
            edit(Draft(kind: .snippet, id: snippet.id, title: snippet.name, body: snippet.body, returnTo: screen))
        case .launch: say("編集できるのはコマンドだけです")
        case .history, nil: break
        }
    }

    private func createFromSelectedHistory() {
        guard case .history(let item)? = selectedRow else { return }
        guard case .text(let clip)? = try? snippets.content(ofHistory: item.id) else { return say("スニペットに登録できるのはテキストだけです") }
        edit(Draft(kind: .snippet, id: nil, title: "", body: clip.plain, returnTo: .history))
    }

    private func deleteSelected() {
        func ask(_ title: String, _ body: @escaping () throws -> Void) {
            confirm("「\(title.prefix(20))」を削除しますか？　↩ 削除　esc やめる") { [weak self] in self?.delete(body) }
        }
        switch selectedRow {
        case .launch(.command(let command)): ask(command.title) { [store] in try store.deleteCommand(command) }
        case .snippet(let snippet): ask(snippet.name) { [snippets] in try snippets.deleteSnippet(id: snippet.id) }
        case .history(let item): delete { try snippets.deleteHistory(id: item.id) }
        case .launch: say("削除できるのはコマンドだけです")
        case nil: break
        }
    }

    private func delete(_ body: () throws -> Void) {
        let index = table.selectedRow
        do {
            try body()
            message = nil
            loadContents()
            reload()
            if !rows.isEmpty { select(min(index, rows.count - 1)) }
        } catch {
            say("削除できませんでした")
        }
    }

    private var isDirty: Bool {
        guard let draft else { return false }
        return editor.title.stringValue != draft.title || editor.body.string != draft.body
    }

    private func save() {
        guard let draft else { return }
        let title = editor.title.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), body = editor.body.string
        guard !title.isEmpty else {
            panel.makeFirstResponder(editor.title)
            return say(draft.kind == .command ? "タイトルを入力してください" : "名前を入力してください")
        }
        guard !body.allSatisfy(\.isWhitespace) else {
            panel.makeFirstResponder(editor.body)
            return say(draft.kind == .command ? "コマンドラインを入力してください" : "本文を入力してください")
        }
        if draft.kind == .snippet, isBusy() { return say(Self.busyMessage) }
        do {
            switch draft.kind {
            case .command:
                guard let entry = CommandEntry(title: title, commandLine: body) else { return say("コマンドラインに使えない文字があります") }
                if let id = draft.id { try store.updateCommand(id: id, to: entry) } else { try store.addCommand(entry) }
            case .snippet:
                if let id = draft.id { try snippets.updateSnippet(Snippet(id: id, name: title, body: body)) }
                else { try snippets.addSnippet(name: title, body: body) }
            }
            show(draft.returnTo)
            // 一覧を読み直せなかったことを、保存の知らせで隠さない
            say("「\(title.prefix(20))」を保存しました" + (message == nil ? "" : "が、一覧を読み込めませんでした"))
        } catch {
            say("保存できませんでした")
        }
    }

    private func cancelEditing() {
        let back = draft?.returnTo ?? .home
        discardChanges { [weak self] in self?.show(back) }
    }

    private func openSettings() {
        discardChanges { [weak self] in
            self?.close()
            self?.onOpenSettings()
        }
    }

    /// 保存していない変更があれば、確認してから進む
    private func discardChanges(then action: @escaping () -> Void) {
        guard screen == .editor, isDirty else { return action() }
        confirm("変更を破棄しますか？　↩ 破棄　esc 編集に戻る", action)
    }

    // MARK: キー操作

    /// 確認を出している間は、Enter と Esc だけを受け付ける
    private func handleKey(_ event: NSEvent) -> Bool {
        let isReturn = [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode))
        guard let action = confirmation else {
            // Enter を押し続けた時に、次の画面の先頭のアプリまで起動しない
            return isReturn && event.isARepeat && screen != .editor
        }
        if isReturn, !event.isARepeat {
            dismissConfirmation()
            action()
        } else if Int(event.keyCode) == kVK_Escape {
            dismissConfirmation()
        }
        return true
    }

    private func handleCommandKey(_ event: NSEvent) -> Bool {
        if confirmation != nil { return true }
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else { return false }
        // 日本語変換中は、入力メソッドに任せる
        if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        // 押し続けた時に、確認のない履歴が続けて消えないようにする
        if event.isARepeat, screen != .editor, Int(event.keyCode) == kVK_Delete { return true }
        switch (screen, Int(event.keyCode), event.charactersIgnoringModifiers?.lowercased()) {
        case (_, _, ","): openSettings()
        case (.editor, kVK_Return, _), (.editor, kVK_ANSI_KeypadEnter, _): save()
        case (.home, kVK_Delete, _), (.searchApps, kVK_Delete, _), (.snippets, kVK_Delete, _), (.history, kVK_Delete, _): deleteSelected()
        case (.home, _, "e"), (.searchApps, _, "e"), (.snippets, _, "e"): editSelected()
        case (.history, _, "s"): createFromSelectedHistory()
        default: return false
        }
        return true
    }

    func controlTextDidChange(_ obj: Notification) {
        message = nil
        reload()
    }

    // 変換中の Enter / Esc は入力メソッドが処理するので、ここには来ない
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.insertNewline(_:)): if let selectedRow { choose(selectedRow) }
        case #selector(NSResponder.cancelOperation(_:)): screen == .home ? close() : show(.home)
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
        default: return false
        }
        return true
    }

    private func move(_ step: Int) {
        if !rows.isEmpty { select(min(max(table.selectedRow + step, 0), rows.count - 1)) }
    }

    @objc private func doubleClicked() {
        dismissConfirmation()
        if rows.indices.contains(table.clickedRow) { choose(rows[table.clickedRow]) }
    }

    // MARK: 一覧

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? RowView ?? RowView()
        view.identifier = id
        view.show(display(rows[row]))
        return view
    }

    /// アプリとコマンドは、アイコンと右側の文字で見分けられるようにする
    private func display(_ row: Row) -> PanelRow {
        switch row {
        case .launch(let item): return display(item)
        case .snippet(let snippet):
            return PanelRow(icon: .symbol("text.quote"), title: snippet.name, detail: Self.oneLine(snippet.body))
        case .history(let item):
            let date = item.date.formatted(.relative(presentation: .named))
            switch item.kind {
            case .text(let preview): return PanelRow(icon: .symbol("doc.plaintext"), title: Self.oneLine(preview), detail: date)
            case .image(let width, let height):
                return PanelRow(icon: .image { [snippets] in try? snippets.thumbnail(ofHistory: item.id) },
                                title: "画像 \(width) × \(height)", detail: date)
            }
        }
    }

    private static func oneLine(_ text: String) -> String {
        text.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func display(_ item: LaunchItem) -> PanelRow {
        switch item {
        case .home(let home):
            let (symbol, detail) = switch home {
            case .searchSnippets: ("text.magnifyingglass", "スニペットを検索")
            case .clipboardHistory: ("clock.arrow.circlepath", "クリップボードの履歴")
            case .searchApps: ("square.grid.2x2", "アプリとコマンドを検索")
            case .createSnippet: ("square.and.pencil", "スニペットを登録")
            case .createCommand: ("terminal", "コマンドを登録")
            }
            return PanelRow(icon: .symbol(symbol), title: home.title, detail: detail)
        case .window(let action):
            let (symbol, detail) = switch action {
            case .restore: ("macwindow.on.rectangle", "ウィンドウを間取りどおりに戻す")
            case .tile: ("rectangle.split.2x2", "ウィンドウをタイル状に並べる")
            case .undo: ("arrow.uturn.backward", "直前の配置変更を取り消す")
            }
            return PanelRow(icon: .symbol(symbol), title: action.title, detail: detail)
        case .app(let app):
            // 同じ名前のアプリが複数ある時は、場所も出す
            let isUnique = contents.apps.filter { $0.name == app.name }.count == 1
            let folder = (app.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            return PanelRow(icon: .app(app.url), title: app.name, detail: isUnique ? "アプリ" : "アプリ: \(folder)")
        case .command(let command):
            return PanelRow(icon: .symbol("apple.terminal"), title: command.title, detail: "コマンド: \(Self.oneLine(command.commandLine))")
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SelectionRowView() }

    func tableViewSelectionDidChange(_ notification: Notification) {
        dismissConfirmation()
        updateFooter()
    }

    // MARK: 組み立て

    private func setUpPanel() {
        panel.title = "hajiki"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onKeyDown = { [weak self] in self?.handleKey($0) ?? false }
        panel.onCommandKey = { [weak self] in self?.handleCommandKey($0) ?? false }
    }

    private func setUpViews() {
        field.font = .systemFont(ofSize: 22)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self

        table.addTableColumn(NSTableColumn(identifier: .init("main")))
        table.headerView = nil
        table.rowHeight = 40
        table.style = .fullWidth
        table.backgroundColor = .clear
        table.refusesFirstResponder = true
        table.allowsEmptySelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        empty.textColor = .secondaryLabelColor
        footer.font = .systemFont(ofSize: 12)
        footer.lineBreakMode = .byTruncatingTail
        footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        panel.contentView = background
        let line = NSBox(), bottomLine = NSBox()
        line.boxType = .separator
        bottomLine.boxType = .separator
        func add(_ views: [NSView], to parent: NSView) {
            for v in views {
                v.translatesAutoresizingMaskIntoConstraints = false
                parent.addSubview(v)
            }
        }
        add([line, scroll, empty], to: list)
        add([field, list, editor, bottomLine, footer], to: background)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: background.topAnchor, constant: 18),
            field.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 20),
            field.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -20),
            list.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 14),
            list.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: bottomLine.topAnchor),
            line.topAnchor.constraint(equalTo: list.topAnchor),
            line.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: list.centerYAnchor),
            editor.topAnchor.constraint(equalTo: background.topAnchor, constant: 16),
            editor.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            editor.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            editor.bottomAnchor.constraint(equalTo: bottomLine.topAnchor),
            bottomLine.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            bottomLine.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            footer.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -20),
            footer.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -10),
        ])
    }
}
