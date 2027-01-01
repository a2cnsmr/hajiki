import AppKit
import HasshaCore
import MadoriEngine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import UtusiCore

/// 設定画面（SPEC 4.8）。ロック中は、スニペット、履歴、保護の設定だけを使えなくする
struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var protection: Protection
    @ObservedObject var windowLayout: WindowLayout
    let store: LauncherStore
    let snippets: Store
    /// 登録できたら true
    let changeHotKey: (HotKey) -> Bool
    /// 入力の受付中は、今のショートカットを止める
    let suspendHotKey: (Bool) -> Void
    let deleteAllHistory: () throws -> Void
    let unlock: () -> Void

    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var hotKeyMessage: String?
    @State private var windowHotKeyMessage: String?
    @State private var loginMessage: String?
    @State private var commandMessage: String?
    @State private var protectionMessage: String?
    @State private var snippetMessage: String?
    @State private var historyMessage: String?
    @State private var commandPreview: FileTransfer.CommandPreview?
    @State private var passwordPurpose: PasswordSheet.Purpose?
    @State private var asksToDelete = false

    var body: some View {
        Form {
            general
            sizeDisplay
            windows
            Section("クリップボードを記録しないアプリ") { appList($settings.excludedApps) }
            commands
            if protection.state == .locked { locked } else { snippetsAndHistory }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 680)
        .sheet(item: $commandPreview) { preview in
            CommandPreviewSheet(preview: preview, onRegister: {
                commandMessage = FileTransfer.register(preview, in: store)
                commandPreview = nil
            }, onCancel: { commandPreview = nil })
        }
        .sheet(item: $passwordPurpose) { purpose in
            PasswordSheet(purpose: purpose, protection: protection, onDone: { finish(purpose) }, onCancel: { passwordPurpose = nil })
        }
        .confirmationDialog("クリップボード履歴をすべて削除しますか？", isPresented: $asksToDelete) {
            Button("すべて削除", role: .destructive) {
                do {
                    try deleteAllHistory()
                    historyMessage = "削除しました"
                } catch {
                    historyMessage = "削除できませんでした"
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("取り消せません。スニペットは削除されません。")
        }
    }

    // MARK: 区分

    private var general: some View {
        Section {
            LabeledContent("呼び出しショートカット") {
                HotKeyRecorder(hotKey: settings.hotKey, onStart: { suspendHotKey(true) },
                               onEnd: { suspendHotKey(false) }, onRecord: { hotKeyMessage = problem($0, changeHotKey) })
                    .frame(width: 190, height: 24)
            }
            if let hotKeyMessage { note(hotKeyMessage) }
            Toggle("ログイン時に起動", isOn: Binding(get: { opensAtLogin }, set: setLogin))
            if let loginMessage { note(loginMessage) }
        }
    }

    private var sizeDisplay: some View {
        Section("ウィンドウサイズ表示") {
            Toggle("リサイズ中にサイズを表示", isOn: $settings.showsSize)
            note("他のアプリのウィンドウをマウスでリサイズしている間、枠とサイズを表示します。オフの間は、マウスの操作を監視しません")
        }
    }

    @ViewBuilder private var windows: some View {
        Section("ウィンドウ配置") {
            Toggle("ウィンドウの間取りを保存して復元", isOn: $settings.managesWindows)
            note("保存と復元は、メニューバーの「ウィンドウ配置」から行います。間取りにはウィンドウのタイトルも残り、暗号化されません")
            if settings.managesWindows {
                if let message = windowLayout.engine?.permission.message {
                    note("⚠️ " + message)
                    Button("システム設定を開く…") {
                        Permissions.prompt()
                        Permissions.openSettings()
                    }
                }
                if windowLayout.canImport { Button("madori から取り込む…", action: windowLayout.importLater) }
                ForEach(WindowShortcut.allCases, id: \.self, content: hotKeyRow)
                if let windowHotKeyMessage { note(windowHotKeyMessage) }
            }
        }
        if settings.managesWindows {
            Section("自動で復元する時") {
                Toggle("モニターの接続、切断、解像度や配置の変更", isOn: $settings.autoOnDisplayChange)
                Toggle("スリープからの復帰", isOn: $settings.autoOnWake)
                Toggle("アプリの起動（現れたウィンドウを戻す）", isOn: $settings.autoOnAppLaunch)
                Toggle("Space を自動で切り替えて戻す", isOn: $settings.autoSwitchSpaces)
                note("Space の切り替えをオンにすると、表示していない Space のウィンドウも戻します。その間は画面が切り替わり、パネルを開けず、ペーストはコピーだけになります")
            }
            Section("配置を変えないアプリ") { appList($settings.windowExcludedApps) }
        }
    }

    private func hotKeyRow(_ shortcut: WindowShortcut) -> some View {
        LabeledContent(shortcut.title) {
            HStack {
                if settings.windowHotKeys[shortcut] != nil {
                    Button("消去") { _ = windowLayout.changeHotKey(shortcut, to: nil) }
                }
                HotKeyRecorder(hotKey: settings.windowHotKeys[shortcut], onStart: { suspendHotKey(true) }, onEnd: { suspendHotKey(false) },
                               onRecord: { windowHotKeyMessage = problem($0) { windowLayout.changeHotKey(shortcut, to: $0) } })
                    .frame(width: 190, height: 24)
            }
        }
    }

    @ViewBuilder private func appList(_ apps: Binding<[String]>) -> some View {
        ForEach(apps.wrappedValue, id: \.self) { id in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            HStack {
                Image(nsImage: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application))
                    .resizable().frame(width: 20, height: 20)
                Text(url.map { AppCatalog.name(of: $0) } ?? id)
                Spacer()
                Button("外す") { apps.wrappedValue.removeAll { $0 == id } }
            }
        }
        Button("アプリを追加…") { addApps(to: apps) }
    }

    private var commands: some View {
        Section("コマンド") {
            HStack {
                Button("読み込む…") {
                    switch FileTransfer.chooseCommands(for: store) {
                    case .preview(let preview):
                        commandMessage = nil
                        // ファイルを選ぶ画面が閉じてから出す
                        DispatchQueue.main.async { commandPreview = preview }
                    case .nothing(let reason): commandMessage = reason
                    case nil: break
                    }
                }
                Button("書き出す…") { if let result = FileTransfer.exportCommands(from: store) { commandMessage = result } }
            }
            note(commandMessage ?? "書き出したファイルには、コマンドに書いたパスワードなども残ります。読み込む時は、登録する前に中身を確認できます")
        }
    }

    private var locked: some View {
        Section("スニペットと履歴") {
            Button("ロックを解除…", action: unlock)
            note("ロック中です。解除すると、保護、読み込み、書き出し、履歴の削除を使えます。コマンドは暗号化されず、ロック中も実行できます")
        }
    }

    @ViewBuilder private var snippetsAndHistory: some View {
        Section("保護") {
            Toggle("パスワードで保護", isOn: Binding(
                get: { protection.state != .off },
                set: { passwordPurpose = $0 ? .turnOn : .turnOff }))
            if protection.state != .off { Button("パスワードを変更…") { passwordPurpose = .change } }
            if let protectionMessage { note(protectionMessage) }
            note("スニペット、履歴、画像を暗号化し、起動した時にパスワードを求めます。コマンドは暗号化されず、ロック中も実行できます")
        }
        Section("スニペット") {
            HStack {
                Button("読み込む…") { if let result = FileTransfer.importSnippets(into: snippets) { snippetMessage = result } }
                Button("書き出す…") {
                    // 席を外した間に、他の人が書き出すのを防ぐ
                    if protection.state == .off { exportSnippets() } else { passwordPurpose = .export }
                }
            }
            note(snippetMessage ?? "name と text を持つ JSON 形式に対応しています")
        }
        Section("クリップボード履歴") {
            Button("履歴をすべて削除…", role: .destructive) { asksToDelete = true }
            if let historyMessage { note(historyMessage) }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }

    // MARK: 操作

    private func exportSnippets() {
        if let result = FileTransfer.exportSnippets(from: snippets) { snippetMessage = result }
    }

    private func finish(_ purpose: PasswordSheet.Purpose) {
        passwordPurpose = nil
        switch purpose {
        case .turnOn: protectionMessage = "保護をオンにしました"
        case .change: protectionMessage = "パスワードを変更しました"
        case .turnOff: protectionMessage = "保護をオフにしました"
        // 入力画面が閉じてから、保存先を選ぶ画面を出す
        case .export: DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: exportSnippets)
        }
    }

    /// ショートカットを変える。変えられなければ、その理由を返す
    private func problem(_ key: HotKey, _ change: (HotKey) -> Bool) -> String? {
        if key.isUsedBySystem { return "\(key.label) は macOS のショートカットで使われています。別のキーを選んでください" }
        return change(key) ? nil : "\(key.label) は登録できませんでした。別のキーを選んでください"
    }

    private func setLogin(_ on: Bool) {
        do {
            try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            loginMessage = nil
        } catch {
            loginMessage = "変更できませんでした。システム設定の「ログイン項目」を確認してください"
        }
        let status = SMAppService.mainApp.status
        opensAtLogin = status == .enabled
        if status == .requiresApproval { loginMessage = "システム設定の「ログイン項目」で許可してください" }
    }

    private func addApps(to apps: Binding<[String]>) {
        let open = NSOpenPanel()
        open.directoryURL = URL(fileURLWithPath: "/Applications")
        open.allowedContentTypes = [.application]
        open.allowsMultipleSelection = true
        open.prompt = "追加"
        guard open.runModal() == .OK else { return }
        for id in open.urls.compactMap({ Bundle(url: $0)?.bundleIdentifier }) where !apps.wrappedValue.contains(id) {
            apps.wrappedValue.append(id)
        }
    }
}

/// 押したキーをそのまま受け取るボタン
struct HotKeyRecorder: NSViewRepresentable {
    /// 割り当てがなければ nil
    let hotKey: HotKey?
    let onStart: () -> Void
    let onEnd: () -> Void
    let onRecord: (HotKey) -> Void

    func makeNSView(context: Context) -> RecorderButton { RecorderButton() }

    func updateNSView(_ view: RecorderButton, context: Context) {
        view.hotKey = hotKey
        view.onStart = onStart
        view.onEnd = onEnd
        view.onRecord = onRecord
        view.refresh()
    }
}

final class RecorderButton: NSButton {
    var hotKey: HotKey?
    var onStart: () -> Void = {}
    var onEnd: () -> Void = {}
    var onRecord: (HotKey) -> Void = { _ in }
    private(set) var isRecording = false

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(start)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    func refresh() { title = isRecording ? "キーを押す（esc でやめる）" : hotKey?.label ?? "未設定" }

    @objc func start() {
        guard !isRecording, window?.makeFirstResponder(self) == true else { return }
        isRecording = true
        onStart()
        refresh()
    }

    @objc private func stop() {
        guard isRecording else { return }
        isRecording = false
        onEnd()
        refresh()
    }

    override func resignFirstResponder() -> Bool {
        stop()
        return super.resignFirstResponder()
    }

    /// 入力待ちのまま他のアプリに移っても、ショートカットが止まったままにならないようにする
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(stop), name: NSWindow.didResignKeyNotification, object: newWindow)
        } else {
            stop()
        }
    }

    override func keyDown(with event: NSEvent) {
        if !handle(event) { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handle(event) || super.performKeyEquivalent(with: event)
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard isRecording, event.type == .keyDown else { return false }
        if let key = HotKey(event: event) {
            stop()
            onRecord(key)
        } else if event.keyCode == 53 { // esc
            stop()
        } else {
            NSSound.beep()
        }
        return true
    }
}
