import AppKit
import Combine
import HajikiCore
import MadoriEngine
import SwiftUI
import UtusiCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    /// 配布版。開発版は保存先とショートカットを分け、配布版や utusi と混ざらないようにする
    private static let isRelease = Bundle.main.bundleIdentifier == "local.hajiki.app"

    private let hotKeys = HotKeyCenter()
    private let settings = Settings(initialHotKey: isRelease ? .initial : .development)
    private let focus = AppFocus()
    private var store: LauncherStore!
    private var snippets: Store!
    private var protection: Protection!
    private var monitor: ClipboardMonitor!
    private var panel: PanelController!
    private var statusItem: NSStatusItem!
    private lazy var statusIcon = StatusIcon { [weak self] in self?.statusItem.button?.image = $0 }
    private var layoutChanges: AnyCancellable?
    private var utusiWatcher: LaunchWatcher?
    private var sizeDisplay: SizeDisplay?
    private var windowLayout: WindowLayout?
    private var windowMenu: WindowLayoutMenu?
    /// 起動が終わる前に届いた URL
    private var waitingURLs: [URL] = []
    private let toast = Toast()
    private lazy var updates = UpdateGuide(focus: focus)
    private var isWarningUtusi = false
    private var unlockWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var layoutsWindow: NSWindow?
    /// 設定画面から解除を始めた。終わったら設定画面に戻る
    private var unlocksForSettings = false
    /// 解除した後に進む画面と、最初にパネルを開いた時の呼び出し元
    private var afterUnlock: (item: HomeItem, caller: NSRunningApplication?)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.mainMenu()
        let directory = URL.applicationSupportDirectory
            .appendingPathComponent(Self.isRelease ? "hajiki" : "hajiki-dev", isDirectory: true)
        let guide = UtusiGuide(importer: UtusiImport(destination: directory), settings: settings, focus: focus)
        // 1件でも記録すると取り込めなくなるので、データを開く前に案内する
        guard guide.offerImport() else { return NSApp.terminate(nil) }

        do {
            store = try LauncherStore(directory: directory)
            snippets = try Store(directory: directory, databaseName: UtusiImport.snippetsDatabase)
        } catch {
            return failToOpen(error)
        }
        protection = Protection(store: snippets)
        monitor = ClipboardMonitor(store: snippets, isPaused: { [settings] in settings.isPaused },
                                   excludedApps: { [settings] in settings.excludedApps })
        panel = PanelController(store: store, snippets: snippets, monitor: monitor, launcher: Launcher(toast: toast))
        panel.isBusy = { [protection] in protection!.isBusy }
        panel.onOpenSettings = { [weak self] in self?.openSettings(nil) }
        panel.onLocked = { [weak self] in self?.showUnlock(then: ($0, $1)) }
        panel.isSwitchingSpaces = { [weak self] in self?.windowLayout?.isSwitchingSpaces == true }
        panel.onRefuseToOpen = { [toast] in toast.show("ウィンドウを戻しています。終わってから、もう一度お試しください") }
        panel.windowActions = { [weak self] in self?.windowLayout?.panelActions ?? [] }
        panel.onWindowAction = { [weak self] in self?.windowLayout?.perform($0) }
        setUpStatusItem()
        let hasHotKey = register(settings.hotKey)
        if !isLocked { monitor.start() }

        let warn = { [weak self] in
            // 知らせている間に utusi が起動し直しても、重ねて出さない
            guard let self, !isWarningUtusi else { return }
            isWarningUtusi = true
            guide.warnIfRunning()
            isWarningUtusi = false
        }
        warn()
        // ログイン時など、utusi が後から起動した時も知らせる
        utusiWatcher = LaunchWatcher(UtusiGuide.utusi, onLaunch: warn)
        setUpSizeDisplay()
        setUpWindowLayout(directory)
        if !settings.didExplainAccessibility, !Paster.isAllowed { explainAccessibility() }
        settings.didExplainAccessibility = true
        if !hasHotKey { warnHotKey() }
        if isLocked { showUnlock(then: nil) }
    }

    private func setUpSizeDisplay() {
        let overlap = OverlapWarning(SizeDisplay.sunpo, isOn: { [settings] in settings.showsSize }, turnOff: { [settings] in settings.showsSize = false }) { [focus] in
            OverlapWarning.ask(focus, name: "Sunpo", problem: "ウィンドウをリサイズしている間、サイズが二重に表示されます。", feature: "サイズ表示")
        }
        sizeDisplay = SizeDisplay(settings: settings, overlap: overlap)
    }

    private func setUpWindowLayout(_ directory: URL) {
        let overlap = OverlapWarning(WindowLayout.madori, isOn: { [settings] in settings.managesWindows },
                                     turnOff: { [settings] in settings.managesWindows = false }) { [focus] in
            OverlapWarning.ask(focus, name: "Madori", problem: "両方が自動で復元すると、ウィンドウを取り合います。同じショートカットも、両方で動きます。", feature: "ウィンドウ配置")
        }
        let file = directory.appendingPathComponent("layouts.json")
        let layout = WindowLayout(
            settings: settings, hotKeys: hotKeys, file: file,
            log: URL.libraryDirectory.appendingPathComponent("Logs/\(directory.lastPathComponent)/windows.log"),
            importer: MadoriImport(destination: file), overlap: overlap,
            outside: .init(asksToImport: { [focus] in WindowLayout.askToImport($0, focus: focus) },
                           asksToSave: { [focus] in focus.run(URLSave.makeAlert($0)) == .alertFirstButtonReturn },
                           promptPermission: Permissions.prompt, toast: { [toast] in toast.show($0) }))
        layout.onReplaceStore = { [weak self] in self?.layoutsWindow?.close() }
        windowLayout = layout
        layoutChanges = layout.objectWillChange.sink { [weak self, weak layout] in
            if let layout { self?.statusIcon.update(layout.iconState) }
        }
        windowMenu = WindowLayoutMenu(layout: layout, focus: focus, editLayouts: { [weak self] in self?.openLayouts() })
        // 始まるのを待ってから操作する
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let urls = waitingURLs
            waitingURLs = []
            urls.forEach(open)
        }
    }

    // MARK: URL

    func application(_ application: NSApplication, open urls: [URL]) {
        if windowLayout == nil { waitingURLs += urls } else { urls.forEach(open) }
    }

    /// 開発版は `hajiki-dev://`
    private func open(_ url: URL) {
        defer { if windowLayout?.isAskingToSave != true { focus.giveBackAfterURL() } }
        guard let request = WindowURL(url, scheme: Self.isRelease ? "hajiki" : "hajiki-dev") else { return }
        windowLayout?.perform(request)
    }

    // MARK: ロック

    private var isLocked: Bool { protection.state == .locked }

    /// 解除したら `next` の画面に進む
    private func showUnlock(then next: (item: HomeItem, caller: NSRunningApplication?)?) {
        afterUnlock = next
        unlocksForSettings = NSApp.isActive && settingsWindow?.isVisible == true
        if unlockWindow == nil {
            let view = UnlockView(protection: protection, onUnlock: { [weak self] in self?.didUnlock() },
                                  onLater: { [weak self] in self?.unlockWindow?.close() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "hajiki"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            unlockWindow = window
        }
        focus.take()
        unlockWindow?.makeKeyAndOrderFront(nil)
    }

    private func didUnlock() {
        let next = afterUnlock
        monitor.start()
        updateStatusIcon()
        unlockWindow?.close()
        guard let next else { return }
        // 直前のアプリが前面に戻ってから開く。解除の間に別のアプリへ移っていても、ペースト先は最初の呼び出し元のまま変えない
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.panel.open(next.item, caller: next.caller) }
    }

    /// 次に開いた時に、入力の途中のパスワードを残さない
    func windowWillClose(_ notification: Notification) {
        let window = notification.object as? NSWindow
        if window === unlockWindow {
            unlockWindow = nil
            afterUnlock = nil
            if unlocksForSettings, let settingsWindow { return settingsWindow.makeKeyAndOrderFront(nil) }
        } else if window === settingsWindow {
            // キーの入力待ちのまま閉じても、ショートカットを元に戻す
            settingsWindow?.makeFirstResponder(nil)
            settingsWindow = nil
            if let next = unlockWindow ?? layoutsWindow { return next.makeKeyAndOrderFront(nil) }
        } else if window === layoutsWindow {
            layoutsWindow = nil
            if let next = unlockWindow ?? settingsWindow { return next.makeKeyAndOrderFront(nil) }
        } else {
            return
        }
        focus.giveBack()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard panel?.isEditing == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "編集中の内容があります"
        alert.informativeText = "終了すると、保存していない変更は失われます。"
        alert.addButton(withTitle: "編集に戻る")
        alert.addButton(withTitle: "破棄して終了")
        return focus.run(alert) == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    /// 入力ソースを元に戻す
    func applicationWillTerminate(_ notification: Notification) { panel?.close() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel?.open()
        return false
    }

    // MARK: 設定

    @objc private func openSettings(_ sender: Any?) {
        guard let windowLayout else { return }
        windowLayout.refresh()
        if settingsWindow == nil {
            let view = SettingsView(
                settings: settings, protection: protection, windowLayout: windowLayout, store: store, snippets: snippets,
                changeHotKey: { [weak self] in self?.changeHotKey($0) ?? false },
                suspendHotKey: { [weak self] in self?.suspendHotKey($0) },
                deleteAllHistory: { [weak self] in try self?.monitor.deleteAllHistory() },
                unlock: { [weak self] in self?.showUnlock(then: nil) })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "hajiki の設定"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        focus.take()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func openLayouts() {
        guard let engine = windowLayout?.engine else { return }
        if layoutsWindow == nil {
            let view = LayoutsView(store: engine.store, currentKey: { engine.configurationKey })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "保存済みの間取り"
            window.styleMask = [.titled, .closable, .resizable]
            window.setContentSize(NSSize(width: 760, height: 560))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            layoutsWindow = window
        }
        focus.take()
        layoutsWindow?.makeKeyAndOrderFront(nil)
    }

    private func register(_ key: HotKey) -> Bool {
        hotKeys.register(key, id: 1) { [weak self] in self?.panel.toggle() }
    }

    /// 登録できなければ、前のショートカットに戻す
    private func changeHotKey(_ key: HotKey) -> Bool {
        guard register(key) else {
            _ = register(settings.hotKey)
            return false
        }
        settings.hotKey = key
        return true
    }

    private func suspendHotKey(_ suspend: Bool) {
        if suspend { hotKeys.unregister(id: 1) } else { _ = register(settings.hotKey) }
        windowLayout?.suspendHotKeys(suspend)
    }

    // MARK: メニュー

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon()
    }

    /// 記録していない時は、薄く表示する
    private func updateStatusIcon() {
        statusIcon.update(windowLayout?.iconState ?? .normal)
        statusItem.button?.appearsDisabled = settings.isPaused || isLocked
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, key: String = "") {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        add("パネルを開く（\(settings.hotKey.label)）", #selector(openPanel(_:)))
        if isLocked { add("スニペットと履歴のロックを解除…", #selector(unlock(_:))) }
        else { add(settings.isPaused ? "クリップボードの記録を再開" : "クリップボードの記録を一時停止", #selector(togglePause(_:))) }
        add("ウィンドウサイズを表示", #selector(toggleSize(_:)))
        menu.items.last?.state = settings.showsSize ? .on : .off
        if let item = windowMenu?.makeItem() { menu.addItem(item) }
        if !Paster.isAllowed { add("自動ペーストを許可…", #selector(allowPaste(_:))) }
        menu.addItem(.separator())
        add("設定…", #selector(openSettings(_:)), key: ",")
        add("アップデートを確認…", #selector(checkForUpdates(_:)))
        menu.addItem(withTitle: "hajiki を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func unlock(_ sender: Any?) { showUnlock(then: nil) }
    @objc private func allowPaste(_ sender: Any?) { explainAccessibility() }
    @objc private func toggleSize(_ sender: Any?) { settings.showsSize.toggle() }
    @objc private func togglePause(_ sender: Any?) {
        settings.isPaused.toggle()
        updateStatusIcon()
    }

    @objc private func checkForUpdates(_ sender: Any?) { updates.check() }
    @objc private func openPanel(_ sender: Any?) { panel.open() }

    /// 入力欄で、編集のショートカットを使えるようにする
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let edit = NSMenu(title: "編集")
        edit.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "ウインドウ")
        window.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for menu in [NSMenu(title: "hajiki"), edit, window] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }

    // MARK: お知らせ

    private func explainAccessibility() {
        let alert = NSAlert()
        alert.messageText = "自動でペーストするには、許可が必要です"
        alert.informativeText = """
            hajiki は、選んだ内容を作業中のアプリへペーストするために ⌘V を送ります。\
            これには「アクセシビリティ」の許可が必要です。この許可は、hajiki から実行するコマンドにも及びます。

            許可しない場合も、内容はコピーされるので、自分で ⌘V を押してペーストできます。
            """
        alert.addButton(withTitle: "許可に進む")
        alert.addButton(withTitle: "あとで")
        guard focus.run(alert) == .alertFirstButtonReturn else { return }
        Paster.requestPermission()
        Paster.openSystemSettings()
    }

    private func warnHotKey() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(settings.hotKey.label) を登録できませんでした"
        alert.informativeText = "パネルは、メニューバーのアイコンから開けます。設定で別のショートカットを選べます。"
        alert.addButton(withTitle: "設定を開く")
        alert.addButton(withTitle: "あとで")
        if focus.run(alert) == .alertFirstButtonReturn { openSettings(nil) }
    }

    private func failToOpen(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "データを開けませんでした"
        if case StoreError.newerSchema = error {
            alert.informativeText = "新しいバージョンの hajiki で作られたデータです。最新の hajiki をお使いください。"
        } else {
            alert.informativeText = "保存されているデータは変更していません。hajiki を終了します。"
        }
        _ = focus.run(alert)
        NSApp.terminate(nil)
    }
}
