import AppKit
import HasshaCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import UtusiCore

/// 設定画面（SPEC 4.8）。ロック中は、スニペット、履歴、保護の設定だけを使えなくする
struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var protection: Protection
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
            excludedApps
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
                               onEnd: { suspendHotKey(false) }, onRecord: record)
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

    private var excludedApps: some View {
        Section("クリップボードを記録しないアプリ") {
            ForEach(settings.excludedApps, id: \.self) { id in
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                HStack {
                    Image(nsImage: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application))
                        .resizable().frame(width: 20, height: 20)
                    Text(url.map { AppCatalog.name(of: $0) } ?? id)
                    Spacer()
                    Button("外す") { settings.excludedApps.removeAll { $0 == id } }
                }
            }
            Button("アプリを追加…", action: addApps)
        }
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

    private func record(_ key: HotKey) {
        if key.isUsedBySystem {
            hotKeyMessage = "\(key.label) は macOS のショートカットで使われています。別のキーを選んでください"
        } else if changeHotKey(key) {
            hotKeyMessage = nil
        } else {
            hotKeyMessage = "\(key.label) は登録できませんでした。別のキーを選んでください"
        }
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

    private func addApps() {
        let open = NSOpenPanel()
        open.directoryURL = URL(fileURLWithPath: "/Applications")
        open.allowedContentTypes = [.application]
        open.allowsMultipleSelection = true
        open.prompt = "追加"
        guard open.runModal() == .OK else { return }
        for id in open.urls.compactMap({ Bundle(url: $0)?.bundleIdentifier }) where !settings.excludedApps.contains(id) {
            settings.excludedApps.append(id)
        }
    }
}

/// 押したキーをそのまま受け取るボタン
struct HotKeyRecorder: NSViewRepresentable {
    let hotKey: HotKey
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
    var hotKey = HotKey.initial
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

    func refresh() { title = isRecording ? "キーを押す（esc でやめる）" : hotKey.label }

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
