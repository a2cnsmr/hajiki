import SwiftUI
import UtusiCore

/// 「パスワードで保護」がオンの時の、パスワードの入力（SPEC 4.5）
struct UnlockView: View {
    @ObservedObject var protection: Protection
    let onUnlock: () -> Void
    let onLater: () -> Void

    @State private var password = ""
    @State private var message: String?
    @State private var asksToErase = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("スニペットと履歴はロックされています", systemImage: "lock.fill").font(.headline)
            Text("パスワードを入力するまで、スニペットと履歴は使えず、コピーした内容も記録しません。アプリとコマンドは使えます。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("パスワード", text: $password)
                .focused($isFocused)
                .onSubmit(unlock)
                .disabled(protection.isBusy)
            Text(message ?? " ").font(.callout).foregroundStyle(.red)
            HStack {
                Button("パスワードを忘れた場合…") { asksToErase = true }.buttonStyle(.link)
                Spacer()
                if protection.isBusy { ProgressView().controlSize(.small) }
                Button("あとで", action: onLater).keyboardShortcut(.cancelAction)
                Button("ロックを解除", action: unlock).keyboardShortcut(.defaultAction).disabled(password.isEmpty)
            }
            .disabled(protection.isBusy)
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { isFocused = true }
        .confirmationDialog("スニペットと履歴を消して、新しく始めますか？", isPresented: $asksToErase) {
            Button("すべて消して始める", role: .destructive, action: erase)
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("パスワードを忘れると、保存したデータは復元できません。スニペットと履歴をすべて削除し、保護をオフにします。取り消せません。コマンドは残ります。")
        }
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        let entered = password
        protection.run({ try $0.unlock(password: entered) }) { result in
            password = ""
            switch result {
            case .success(true):
                message = nil
                onUnlock()
            case .success(false): message = "パスワードが違います"
            case .failure: message = "データを開けませんでした。データは変更していません"
            }
            isFocused = true
        }
    }

    private func erase() {
        password = ""
        protection.run({ try $0.eraseEverything() }) { result in
            if case .success = result { onUnlock() } else { message = "削除できませんでした" }
        }
    }
}
