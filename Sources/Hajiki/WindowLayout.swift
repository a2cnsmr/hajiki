import AppKit
import Combine
import HajikiCore
import MadoriEngine

/// ウィンドウ配置の操作に割り当てるショートカット。初期値はどれもなし
enum WindowShortcut: String, Codable, CaseIterable {
    case save, restore, tile

    var title: String {
        switch self {
        case .save: "すべてのウィンドウを保存"
        case .restore: "ウィンドウを復元"
        case .tile: "タイル状に並べる"
        }
    }

    /// `HotKeyCenter` に渡す番号。1 はパネルを開くショートカット
    fileprivate var id: UInt32 {
        switch self {
        case .save: 2
        case .restore: 3
        case .tile: 4
        }
    }
}

/// ウィンドウ配置の切り替え、madori からの取り込み、ショートカット、結果のお知らせ（SPEC 4.6）
@MainActor
final class WindowLayout: ObservableObject {
    /// 開発版の Madori_dev も、同じように自動復元する
    static let madori = OtherApp(bundleIDs: ["dev.madori.app", "dev.madori.app.dev"])

    /// 外とのやりとり。画面の確認では差し替える
    struct Outside {
        /// madori から取り込むか尋ねる。引数は、前の回に失敗した理由
        var asksToImport: (_ problem: String?) -> Bool
        /// URL から頼まれた保存をしてよいか尋ねる
        var asksToSave: (URLSave.Target) -> Bool
        var promptPermission: () -> Void
        var toast: (String) -> Void
    }

    /// 初めてオンにするまでは作らない。オフにしても、戻している途中のものを元に戻し終えるまで要るので残す
    private(set) var engine: LayoutEngine?
    /// madori に間取りがあり、hajiki にまだない
    @Published private(set) var canImport = false
    /// 後から取り込んで、間取りの保存先を作り直した時。前の保存先を見ている画面は閉じる
    var onReplaceStore: () -> Void = {}
    private let settings: Settings
    private let hotKeys: HotKeyCenter
    private let file: URL
    private let log: URL?
    private let importer: MadoriImport
    private let outside: Outside
    private let overlap: OverlapWarning
    private let urlSave: URLSave
    private var subscription: AnyCancellable?
    private var isStarting = false
    private var didToast = false

    /// - Parameter log: ログのファイル。nil なら書かない
    init(settings: Settings, hotKeys: HotKeyCenter, file: URL, log: URL?, importer: MadoriImport, overlap: OverlapWarning, outside: Outside) {
        self.settings = settings
        self.hotKeys = hotKeys
        self.file = file
        self.log = log
        self.importer = importer
        self.overlap = overlap
        self.outside = outside
        urlSave = URLSave(asks: outside.asksToSave)
        // 今の設定でも一度呼ばれるので、起動した時にもここで始まる
        subscription = settings.$managesWindows.removeDuplicates().sink { [weak self] isOn in
            guard let self else { return }
            guard isOn else { return stop() }
            // メニューや設定画面の操作が終わってから、尋ねたり始めたりする
            DispatchQueue.main.async { [weak self] in self?.start() }
        }
    }

    /// URL からの保存を尋ねている。閉じた時に元のアプリへ戻る
    var isAskingToSave: Bool { urlSave.isAsking }
    var isRunning: Bool { engine?.isRunning == true }
    /// Space を切り替えて戻している。その間はパネルを新しく開かず、ペーストはコピーだけにする
    var isSwitchingSpaces: Bool { engine?.restorer.busy == true }
    /// メニューバーのアイコン。動かす時と丸印を出す時は madori と同じ（SPEC 4.9）
    var iconState: StatusIcon.State {
        guard let engine else { return .normal }
        // オフにした後も、切り替えた Space を元に戻し終えるまでは動かす
        if engine.isRestoring { return .restoring }
        return engine.isRunning && (!engine.restorer.pending.isEmpty || engine.permission != .granted) ? .attention : .normal
    }
    /// パネルに出す操作
    var panelActions: [WindowAction] { isRunning ? WindowAction.allCases : [] }

    // MARK: 切り替え

    private func start() {
        // 取り込むか尋ねている間に切り替えても、重ねて始めない
        guard settings.managesWindows, !isRunning, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let isFirst = !settings.didOfferMadoriImport
        if isFirst, importer.shouldOffer { offerImport() }
        settings.didOfferMadoriImport = true
        guard settings.managesWindows else { return }
        let engine = engine ?? makeEngine()
        self.engine = engine
        engine.start()
        registerHotKeys()
        refresh()
        if isFirst, engine.permission == .notGranted { outside.promptPermission() }
        overlap.check()
    }

    private func stop() {
        engine?.stop()
        suspendHotKeys(true)
        objectWillChange.send()
    }

    private func makeEngine() -> LayoutEngine {
        // ウィンドウのタイトルには、文書や相手の名前が入ることがあるので書かない
        if let log, Log.url == nil {
            Log.configure(file: log, subsystem: Bundle.main.bundleIdentifier ?? "hajiki", includesTitles: false)
        }
        let engine = LayoutEngine(settings: settings, file: file)
        engine.onToast = { [weak self] text, hasPending in
            self?.didToast = true
            self?.outside.toast(hasPending ? text + "\n残りは、メニューバーの「ウィンドウ配置」から戻せます" : text)
        }
        engine.onChange = { [weak self] in self?.objectWillChange.send() }
        return engine
    }

    // MARK: 取り込み

    func refresh() { canImport = importer.shouldOffer }

    /// 初めてオンにした時に取り込まなかった場合に、設定画面から呼ぶ
    func importLater() {
        let wasRunning = isRunning
        engine?.stop()
        // 取り込むと割り当てが変わるので、先にすべて外す。残すと、設定にないキーが動き続ける
        suspendHotKeys(true)
        if offerImport() {
            engine = nil
            onReplaceStore()
        }
        refresh()
        guard wasRunning, settings.managesWindows else { return }
        if engine == nil { engine = makeEngine() }
        engine?.start()
        registerHotKeys()
    }

    @discardableResult
    private func offerImport() -> Bool {
        var problem: String?
        while outside.asksToImport(problem) {
            do {
                apply(try importer.run())
                return true
            } catch MadoriImport.ImportError.newerFormat {
                problem = "新しい版の madori で保存した間取りなので、取り込めません。"
            } catch MadoriImport.ImportError.destinationHasLayouts {
                problem = "hajiki に保存した間取りがあるので、取り込めません。"
            } catch {
                problem = "取り込めませんでした。madori のデータは変わっていません。"
            }
        }
        return false
    }

    private func apply(_ imported: MadoriImport.Settings) {
        if let value = imported.autoOnDisplayChange { settings.autoOnDisplayChange = value }
        if let value = imported.autoOnWake { settings.autoOnWake = value }
        if let value = imported.autoOnAppLaunch { settings.autoOnAppLaunch = value }
        if let value = imported.autoSwitchSpaces { settings.autoSwitchSpaces = value }
        settings.windowExcludedApps = imported.excludedApps
        func key(_ data: Data?) -> HotKey? { data.flatMap { try? JSONDecoder().decode(HotKey.self, from: $0) } }
        settings.windowHotKeys[.save] = key(imported.saveHotKey)
        settings.windowHotKeys[.restore] = key(imported.restoreHotKey)
        settings.windowHotKeys[.tile] = key(imported.tileHotKey)
    }

    // MARK: ショートカット

    private func register(_ shortcut: WindowShortcut, _ key: HotKey) -> Bool {
        hotKeys.register(key, id: shortcut.id) { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                switch shortcut {
                case .save: self.perform { $0.save(.all) }
                case .restore: self.perform(.restore)
                case .tile: self.perform(.tile)
                }
            }
        }
    }

    private func registerHotKeys() {
        let failed = WindowShortcut.allCases.compactMap { shortcut in
            settings.windowHotKeys[shortcut].flatMap { register(shortcut, $0) ? nil : $0.label }
        }
        if !failed.isEmpty {
            outside.toast("ウィンドウ配置のショートカット \(failed.joined(separator: "、")) を登録できませんでした。設定で別のキーを選べます")
        }
    }

    /// 登録できなければ、前のショートカットに戻す。nil なら割り当てをなくす
    func changeHotKey(_ shortcut: WindowShortcut, to key: HotKey?) -> Bool {
        if let key, isRunning, !register(shortcut, key) {
            if let old = settings.windowHotKeys[shortcut] { _ = register(shortcut, old) }
            return false
        }
        if key == nil { hotKeys.unregister(id: shortcut.id) }
        settings.windowHotKeys[shortcut] = key
        return true
    }

    func suspendHotKeys(_ suspend: Bool) {
        for shortcut in WindowShortcut.allCases {
            if suspend { hotKeys.unregister(id: shortcut.id) }
            else if isRunning, let key = settings.windowHotKeys[shortcut] { _ = register(shortcut, key) }
        }
    }

    // MARK: 操作

    func perform(_ action: WindowAction) {
        perform { [outside] engine in
            switch action {
            case .restore: engine.restore()
            case .tile: engine.tile()
            case .undo:
                guard engine.restorer.undoAvailable else { return outside.toast("取り消せる配置の変更はありません") }
                engine.undo()
            }
        }
    }

    func perform(_ url: WindowURL) {
        if let action = WindowAction(rawValue: url.action.rawValue) { return perform(action) }
        // 権限がない時は保存されないので、尋ねずに、その理由を知らせる
        guard url.action == .store, isRunning, engine?.permission == .granted else {
            return perform { _ = $0.perform(url.action.rawValue, scope: url.scope) }
        }
        let isAccepted = urlSave.request(scope: url.scope) { [weak self] scope in self?.perform { $0.save(scope) } }
        if !isAccepted { outside.toast("作業中のアプリが分からないため、保存できませんでした") }
    }

    /// madori では、間取りがない時などの理由をメニューにだけ出す。
    /// パネルやショートカットから呼んで何も起きないと分からないので、hajiki では知らせる
    func perform(_ operation: (LayoutEngine) -> Void) {
        guard let engine, engine.isRunning else { return outside.toast("ウィンドウ配置はオフです。設定でオンにできます") }
        let before = engine.lastNotice?.time
        didToast = false
        operation(engine)
        if !didToast, let notice = engine.lastNotice, notice.time != before { outside.toast(notice.text) }
    }
}

extension WindowLayout {
    static func askToImport(_ problem: String?, focus: AppFocus) -> Bool {
        let alert = NSAlert()
        alert.messageText = "madori の間取りを取り込みますか？"
        alert.informativeText = (problem.map { "⚠️ \($0)\n\n" } ?? "") + """
            保存した間取り、自動復元の設定、除外するアプリ、ショートカットを引き継ぎます。madori のデータは変わりません。

            取り込まなくても、hajiki で間取りを保存するまでは、後から設定画面で取り込めます。
            """
        alert.addButton(withTitle: problem == nil ? "取り込む" : "もう一度試す")
        alert.addButton(withTitle: "取り込まない")
        return focus.run(alert) == .alertFirstButtonReturn
    }
}
