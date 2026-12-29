import AppKit
import HasshaCore
import UtusiCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// 配布版。開発版は保存先とショートカットを分け、配布版や utusi と混ざらないようにする
    private static let isRelease = Bundle.main.bundleIdentifier == "local.hassha.app"

    private let hotKeys = HotKeyCenter()
    private let hotKey: HotKey = isRelease ? .initial : .development
    private var panel: PanelController!
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store: LauncherStore
        do {
            store = try LauncherStore(directory: URL.applicationSupportDirectory
                .appendingPathComponent(Self.isRelease ? "hassha" : "hassha-dev", isDirectory: true))
        } catch {
            return failToOpen(error)
        }
        panel = PanelController(store: store, catalog: AppCatalog(), launcher: Launcher())
        NSApp.mainMenu = Self.mainMenu()
        setUpStatusItem()
        if !hotKeys.register(hotKey, id: 1, onPress: { [weak self] in self?.panel.toggle() }) { warnHotKey() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard panel?.isEditing == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "編集中のコマンドがあります"
        alert.informativeText = "終了すると、保存していない変更は失われます。"
        alert.addButton(withTitle: "編集に戻る")
        alert.addButton(withTitle: "破棄して終了")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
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
        statusItem.button?.image = NSImage(systemSymbolName: "paperplane", accessibilityDescription: "hassha")
        let menu = NSMenu()
        menu.addItem(withTitle: "パネルを開く（\(hotKey.label)）", action: #selector(openPanel(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "hassha を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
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

    private func warnHotKey() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(hotKey.label) を登録できませんでした"
        alert.informativeText = "パネルは、メニューバーのアイコンから開けます。"
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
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
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        NSApp.terminate(nil)
    }
}
