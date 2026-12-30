import AppKit
import HasshaCore
import SwiftUI
import UtusiCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    /// 配布版。開発版は保存先とショートカットを分け、配布版や utusi と混ざらないようにする
    private static let isRelease = Bundle.main.bundleIdentifier == "local.hassha.app"

    private let hotKeys = HotKeyCenter()
    private let hotKey: HotKey = isRelease ? .initial : .development
    private let settings = Settings()
    private let focus = AppFocus()
    private var snippets: Store!
    private var protection: Protection!
    private var monitor: ClipboardMonitor!
    private var panel: PanelController!
    private var statusItem: NSStatusItem!
    private var unlockWindow: NSWindow?
    /// 解除した後に進む画面と、最初にパネルを開いた時の呼び出し元
    private var afterUnlock: (item: HomeItem, caller: NSRunningApplication?)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.mainMenu()
        let directory = URL.applicationSupportDirectory
            .appendingPathComponent(Self.isRelease ? "hassha" : "hassha-dev", isDirectory: true)
        let guide = UtusiGuide(importer: UtusiImport(destination: directory), settings: settings, focus: focus)
        // 1件でも記録すると取り込めなくなるので、データを開く前に案内する
        guard guide.offerImport() else { return NSApp.terminate(nil) }

        let store: LauncherStore
        do {
            store = try LauncherStore(directory: directory)
            snippets = try Store(directory: directory, databaseName: UtusiImport.snippetsDatabase)
        } catch {
            return failToOpen(error)
        }
        protection = Protection(store: snippets)
        monitor = ClipboardMonitor(store: snippets, isPaused: { [settings] in settings.isPaused },
                                   excludedApps: { [settings] in settings.excludedApps })
        panel = PanelController(store: store, snippets: snippets, monitor: monitor, launcher: Launcher())
        panel.onLocked = { [weak self] in self?.showUnlock(then: ($0, $1)) }
        setUpStatusItem()
        if !hotKeys.register(hotKey, id: 1, onPress: { [weak self] in self?.panel.toggle() }) { warnHotKey() }
        if !isLocked { monitor.start() }

        guide.warnIfRunning()
        if !settings.didExplainAccessibility, !Paster.isAllowed { explainAccessibility() }
        settings.didExplainAccessibility = true
        if isLocked { showUnlock(then: nil) }
    }

    // MARK: ロック

    private var isLocked: Bool { protection.state == .locked }

    /// 解除したら `next` の画面に進む
    private func showUnlock(then next: (item: HomeItem, caller: NSRunningApplication?)?) {
        afterUnlock = next
        if unlockWindow == nil {
            let view = UnlockView(protection: protection, onUnlock: { [weak self] in self?.didUnlock() },
                                  onLater: { [weak self] in self?.unlockWindow?.close() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "hassha"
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
        guard notification.object as? NSWindow === unlockWindow else { return }
        unlockWindow = nil
        afterUnlock = nil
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
        statusItem.button?.image = NSImage(systemSymbolName: "paperplane", accessibilityDescription: "hassha")
        statusItem.button?.appearsDisabled = settings.isPaused || isLocked
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector) { menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self }
        add("パネルを開く（\(hotKey.label)）", #selector(openPanel(_:)))
        if isLocked { add("スニペットと履歴のロックを解除…", #selector(unlock(_:))) }
        else { add(settings.isPaused ? "クリップボードの記録を再開" : "クリップボードの記録を一時停止", #selector(togglePause(_:))) }
        if !Paster.isAllowed { add("自動ペーストを許可…", #selector(allowPaste(_:))) }
        menu.addItem(.separator())
        menu.addItem(withTitle: "hassha を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func unlock(_ sender: Any?) { showUnlock(then: nil) }
    @objc private func allowPaste(_ sender: Any?) { explainAccessibility() }
    @objc private func togglePause(_ sender: Any?) {
        settings.isPaused.toggle()
        updateStatusIcon()
    }

    @objc private func openPanel(_ sender: Any?) { panel.open() }

    /// 入力欄で、編集のショートカットを使えるようにする
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let edit = NSMenu(title: "編集")
        edit.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for menu in [NSMenu(title: "hassha"), edit] {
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
            hassha は、選んだ内容を作業中のアプリへペーストするために ⌘V を送ります。\
            これには「アクセシビリティ」の許可が必要です。この許可は、hassha から実行するコマンドにも及ぶことがあります。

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
        alert.messageText = "\(hotKey.label) を登録できませんでした"
        alert.informativeText = "パネルは、メニューバーのアイコンから開けます。"
        _ = focus.run(alert)
    }

    private func failToOpen(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "データを開けませんでした"
        if case StoreError.newerSchema = error {
            alert.informativeText = "新しいバージョンの hassha で作られたデータです。最新の hassha をお使いください。"
        } else {
            alert.informativeText = "保存されているデータは変更していません。hassha を終了します。"
        }
        _ = focus.run(alert)
        NSApp.terminate(nil)
    }
}
