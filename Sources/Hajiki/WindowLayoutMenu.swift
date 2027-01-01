import AppKit
import MadoriCore
import MadoriEngine

/// メニューバーの「ウィンドウ配置」の中身（SPEC 4.6）
@MainActor
final class WindowLayoutMenu: NSObject {
    private let layout: WindowLayout
    private let focus: AppFocus
    private let editLayouts: () -> Void

    init(layout: WindowLayout, focus: AppFocus, editLayouts: @escaping () -> Void) {
        self.layout = layout
        self.focus = focus
        self.editLayouts = editLayouts
    }

    /// オフの時は nil
    func makeItem() -> NSMenuItem? {
        guard let engine = layout.engine, engine.isRunning else { return nil }
        engine.recheckPermission()
        let count = engine.restorer.pending.count
        let mark = engine.permission != .granted ? "（許可が必要です）" : count > 0 ? "（未復元 \(count)件）" : ""
        let item = NSMenuItem(title: "ウィンドウ配置" + mark, action: nil, keyEquivalent: "")
        item.submenu = submenu(engine)
        return item
    }

    private func submenu(_ engine: LayoutEngine) -> NSMenu {
        let menu = Self.menu()
        let isPermitted = engine.permission == .granted, saved = engine.currentLayout
        func add(_ title: String, _ action: Selector, enabled: Bool = true, value: Any? = nil) {
            menu.addItem(item(title, action, value: value))
            menu.items.last?.isEnabled = enabled
        }

        // 何もしなかった時に、理由が分かるようにする
        if let message = engine.permission.message {
            menu.addItem(info("⚠️ " + message))
            add("システム設定を開く…", #selector(openPermission))
            add("許可の記録をリセットして付け直す…", #selector(resetPermission))
        } else if let saved {
            menu.addItem(info("間取り: \(saved.displayName)"))
        } else {
            menu.addItem(info("この構成の間取りはまだありません（\(ConfigurationKey.describe(engine.configurationKey))）"))
        }
        if let message = SpaceService.status.message { menu.addItem(info("⚠️ " + message)) }
        if let notice = engine.lastNotice {
            menu.addItem(info("直近の操作（\(notice.time.formatted(date: .omitted, time: .shortened))）: \(notice.text)"))
        }
        if let summary = engine.restorer.lastSummary { menu.addItem(info("直近の復元: " + summary)) }
        if let pending = pendingItem(engine) { menu.addItem(pending) }
        if let results = resultsItem(engine) { menu.addItem(results) }
        menu.addItem(.separator())

        add("ウィンドウを復元", #selector(restore), enabled: isPermitted && saved != nil)
        add("ウィンドウをタイル状に並べる", #selector(tile), enabled: isPermitted && !engine.restorer.busy)
        add("直前の配置変更を取り消す", #selector(undo), enabled: isPermitted && engine.restorer.undoAvailable)
        menu.addItem(.separator())

        let front = NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
        add("すべてのウィンドウを保存", #selector(saveAll), enabled: isPermitted)
        add("\(front?.localizedName ?? "アクティブなアプリ") のウィンドウを保存", #selector(saveApp(_:)), enabled: isPermitted && front != nil, value: front)
        add("アクティブなウィンドウを保存", #selector(saveWindow(_:)), enabled: isPermitted && front != nil, value: front)
        menu.addItem(.separator())
        add("保存済みの間取りを編集…", #selector(edit))
        return menu
    }

    private func pendingItem(_ engine: LayoutEngine) -> NSMenuItem? {
        let pending = engine.restorer.pending
        guard !pending.isEmpty else { return nil }
        let menu = Self.menu()
        menu.addItem(item("すべて今すぐ戻す（Space を切り替えて）", #selector(forceAll)))
        menu.addItem(item("すべて戻すのをやめる", #selector(cancelAll)))
        menu.addItem(.separator())
        for entry in pending {
            let row = info("\(entry.label) — \(entry.reason.text)"), actions = Self.menu()
            actions.addItem(item("今すぐ戻す（Space を切り替えて）", #selector(forceOne(_:)), value: entry.id))
            actions.addItem(item("戻すのをやめる", #selector(cancelOne(_:)), value: entry.id))
            row.submenu = actions
            row.isEnabled = true
            menu.addItem(row)
        }
        let result = NSMenuItem(title: "未復元 \(pending.count)件（Space の切り替え待ち）", action: nil, keyEquivalent: "")
        result.submenu = menu
        return result
    }

    private func resultsItem(_ engine: LayoutEngine) -> NSMenuItem? {
        let results = engine.restorer.lastResults
        guard !results.isEmpty else { return nil }
        let menu = Self.menu()
        for entry in results.prefix(60) {
            let mark = if entry.outcome.isSuccess { "✓" } else if case .pending = entry.outcome { "…" } else { "✗" }
            menu.addItem(info("\(mark) \(entry.label) — \(entry.outcome.text)"))
        }
        if Log.url != nil {
            menu.addItem(.separator())
            menu.addItem(item("ログを表示", #selector(showLog)))
        }
        let result = NSMenuItem(title: "直近の復元結果", action: nil, keyEquivalent: "")
        result.submenu = menu
        return result
    }

    // MARK: 部品

    private static func menu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        return menu
    }

    private func item(_ title: String, _ action: Selector, value: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        return item
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // MARK: 操作

    @objc private func restore() { layout.perform(.restore) }
    @objc private func tile() { layout.perform(.tile) }
    @objc private func undo() { layout.perform(.undo) }
    @objc private func saveAll() { layout.perform { $0.save(.all) } }
    @objc private func saveApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        layout.perform { $0.save(.app(pid: app.processIdentifier)) }
    }
    @objc private func saveWindow(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        layout.perform { $0.save(.window(pid: app.processIdentifier)) }
    }
    @objc private func forceAll() { layout.perform { $0.forcePending() } }
    @objc private func cancelAll() { layout.perform { $0.cancelPending() } }
    @objc private func forceOne(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { layout.perform { $0.forcePending([id]) } }
    }
    @objc private func cancelOne(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { layout.perform { $0.cancelPending([id]) } }
    }
    @objc private func showLog() { if let url = Log.url { NSWorkspace.shared.open(url) } }
    @objc private func edit() { editLayouts() }
    @objc private func openPermission() {
        Permissions.prompt()
        Permissions.openSettings()
    }

    @objc private func resetPermission() {
        let alert = NSAlert()
        alert.messageText = "許可の記録をリセットしますか？"
        alert.informativeText = """
            hajiki のアクセシビリティの許可を消してから、システム設定を開きます。一覧で hajiki をオンにし直してください。

            許可し直すまでは、自動ペーストも使えません。
            """
        alert.addButton(withTitle: "リセットして開く")
        alert.addButton(withTitle: "キャンセル")
        guard focus.run(alert) == .alertFirstButtonReturn else { return }
        Permissions.resetRecord()
        openPermission()
    }
}
