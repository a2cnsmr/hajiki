import AppKit
import Carbon.HIToolbox
import HasshaCore

/// ショートカットで開くパネル（SPEC 4.1〜4.4）。操作は utusi に合わせる
final class PanelController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    enum Screen { case home, searchApps, editor }

    /// 編集中のコマンド
    private struct Draft {
        var id: Int64?
        var title: String
        var commandLine: String
        var returnTo: Screen
    }

    let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 420),
                         styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
    private let store: LauncherStore
    private let catalog: AppCatalog
    private let openApp: (InstalledApp) -> Void
    private let runCommand: (Command) -> Void
    private let inputSource = InputSourceSwitcher()
    /// アプリの一覧を調べる間も、画面を止めない
    private let scanning = DispatchQueue(label: "hassha.apps", qos: .userInitiated)

    private let field = NSTextField()
    private let table = NSTableView()
    private let list = NSView()
    private let empty = NSTextField(labelWithString: "見つかりません")
    private let footer = NSTextField(labelWithString: "")
    private let editor = CommandEditor()

    private(set) var screen = Screen.home
    private var contents = LaunchList(apps: [], commands: [], usage: [:])
    private(set) var items: [LaunchItem] = []
    private var draft: Draft?
    /// 下端に出している確認。Enter で実行、Esc でやめる
    private(set) var confirmation: (() -> Void)?
    private(set) var message: String?

    convenience init(store: LauncherStore, catalog: AppCatalog, launcher: Launcher) {
        self.init(store: store, catalog: catalog, openApp: launcher.open, runCommand: launcher.run)
    }

    init(store: LauncherStore, catalog: AppCatalog, openApp: @escaping (InstalledApp) -> Void, runCommand: @escaping (Command) -> Void) {
        self.store = store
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
        if panel.isVisible { return panel.makeKeyAndOrderFront(nil) }
        show(.home)
        scanApps()
        place()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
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
        if screen != .editor, confirmation == nil { reload(keepSelection: true) }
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
        field.placeholderString = next == .home ? "Search features, apps and commands" : "Search apps and commands"
        loadContents()
        reload()
        panel.makeFirstResponder(field)
    }

    private func loadContents() {
        do {
            contents.commands = try store.commands()
            contents.usage = try store.usage()
        } catch {
            message = "データを読み込めませんでした"
        }
    }

    private func reload(keepSelection: Bool = false) {
        let selected = keepSelection ? selectedItem?.id : nil
        let query = field.stringValue
        items = screen == .home ? contents.home(matching: query) : contents.search(matching: query)
        table.reloadData()
        if !items.isEmpty { select(items.firstIndex { $0.id == selected } ?? 0) }
        empty.isHidden = !items.isEmpty
        updateFooter()
    }

    private func select(_ row: Int) {
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private var selectedItem: LaunchItem? { items.indices.contains(table.selectedRow) ? items[table.selectedRow] : nil }
    private var selectedCommand: Command? {
        if case .command(let command)? = selectedItem { command } else { nil }
    }

    private func updateFooter() {
        footer.textColor = confirmation == nil ? .secondaryLabelColor : .systemRed
        if let message { footer.stringValue = message; return }
        let back = screen == .home ? "esc 閉じる" : "esc 戻る"
        footer.stringValue = switch (screen, selectedItem) {
        case (.editor, _): "⌘↩ 保存　esc 取り消し"
        case (_, .command): "↩ 実行　⌘E 編集　⌘⌫ 削除　\(back)"
        case (_, .app): "↩ 起動　\(back)"
        default: "↑↓ 選択　↩ 決定　\(back)"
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

    private func choose(_ item: LaunchItem) {
        switch item {
        case .home(.searchApps):
            markUsed(item)
            show(.searchApps)
        case .home(.createCommand):
            markUsed(item)
            edit(Draft(id: nil, title: "", commandLine: "", returnTo: .home))
        case .home: say("この機能はまだ使えません（開発中）")
        case .app(let app):
            markUsed(item)
            close()
            openApp(app)
        case .command(let command):
            markUsed(item)
            close()
            runCommand(command)
        }
    }

    /// 並び順のためだけの記録なので、失敗しても先に進む
    private func markUsed(_ item: LaunchItem) { try? store.markUsed(item) }

    // MARK: コマンドの編集と削除

    private func edit(_ new: Draft) {
        show(.editor)
        draft = new
        editor.fill(title: new.title, commandLine: new.commandLine)
        panel.makeFirstResponder(editor.title)
    }

    private func editSelected() {
        guard let command = selectedCommand else { return say("編集できるのはコマンドだけです") }
        edit(Draft(id: command.id, title: command.title, commandLine: command.commandLine, returnTo: screen))
    }

    private func deleteSelected() {
        guard let command = selectedCommand else { return say("削除できるのはコマンドだけです") }
        confirm("「\(command.title.prefix(20))」を削除しますか？　↩ 削除　esc やめる") { [weak self] in self?.delete(command) }
    }

    private func delete(_ command: Command) {
        let index = table.selectedRow
        do {
            try store.deleteCommand(command)
            loadContents()
            reload()
            if !items.isEmpty { select(min(index, items.count - 1)) }
        } catch {
            say("削除できませんでした")
        }
    }

    private var isDirty: Bool {
        guard let draft else { return false }
        return editor.title.stringValue != draft.title || editor.commandLine.string != draft.commandLine
    }

    private func save() {
        guard let draft else { return }
        let title = editor.title.stringValue, commandLine = editor.commandLine.string
        guard !title.allSatisfy(\.isWhitespace) else {
            panel.makeFirstResponder(editor.title)
            return say("タイトルを入力してください")
        }
        guard let entry = CommandEntry(title: title, commandLine: commandLine) else {
            panel.makeFirstResponder(editor.commandLine)
            return say(commandLine.allSatisfy(\.isWhitespace) ? "コマンドラインを入力してください" : "コマンドラインに使えない文字があります")
        }
        do {
            if let id = draft.id { try store.updateCommand(id: id, to: entry) } else { try store.addCommand(entry) }
            show(draft.returnTo)
            say("「\(entry.title.prefix(20))」を保存しました")
        } catch {
            say("保存できませんでした")
        }
    }

    private func cancelEditing() {
        let back = draft?.returnTo ?? .home
        guard isDirty else { return show(back) }
        confirm("変更を破棄しますか？　↩ 破棄　esc 編集に戻る") { [weak self] in self?.show(back) }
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
        switch (screen, Int(event.keyCode), event.charactersIgnoringModifiers?.lowercased()) {
        case (.editor, kVK_Return, _), (.editor, kVK_ANSI_KeypadEnter, _): save()
        case (.home, kVK_Delete, _), (.searchApps, kVK_Delete, _): deleteSelected()
        case (.home, _, "e"), (.searchApps, _, "e"): editSelected()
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
        case #selector(NSResponder.insertNewline(_:)): if let selectedItem { choose(selectedItem) }
        case #selector(NSResponder.cancelOperation(_:)): screen == .home ? close() : show(.home)
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
        default: return false
        }
        return true
    }

    private func move(_ step: Int) {
        if !items.isEmpty { select(min(max(table.selectedRow + step, 0), items.count - 1)) }
    }

    @objc private func doubleClicked() {
        dismissConfirmation()
        if items.indices.contains(table.clickedRow) { choose(items[table.clickedRow]) }
    }

    // MARK: 一覧

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? RowView ?? RowView()
        view.identifier = id
        view.show(self.row(items[row]))
        return view
    }

    /// アプリとコマンドは、アイコンと右側の文字で見分けられるようにする
    private func row(_ item: LaunchItem) -> PanelRow {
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
        case .app(let app):
            // 同じ名前のアプリが複数ある時は、場所も出す
            let isUnique = contents.apps.filter { $0.name == app.name }.count == 1
            let folder = (app.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            return PanelRow(icon: .app(app.url), title: app.name, detail: isUnique ? "アプリ" : "アプリ: \(folder)")
        case .command(let command):
            let line = command.commandLine.prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return PanelRow(icon: .symbol("apple.terminal"), title: command.title, detail: "コマンド: \(line)")
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SelectionRowView() }

    func tableViewSelectionDidChange(_ notification: Notification) {
        dismissConfirmation()
        updateFooter()
    }

    // MARK: 組み立て

    private func setUpPanel() {
        panel.title = "hassha"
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
