// 自分にどの許可があるかを調べ、1行で出す。許可を求める画面は出さず、キー入力の送信も他のアプリの操作もしない。
// 責任プロセスの確認と切り離しには、調査だけに非公開 API を使う
import AppKit

typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t
typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
func symbol<T>(_ name: String, as type: T.Type) -> T? {
    dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
}

let label = CommandLine.arguments.dropFirst().first ?? ""
if CommandLine.arguments.contains("--disclaim") {
    // 自分自身を、親の許可を引き継がない形で起動し直す（比較用）
    guard let disclaim = symbol("responsibility_spawnattrs_setdisclaim", as: Disclaim.self) else {
        print("\(label): 切り離しを試せない"); exit(1)
    }
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    guard disclaim(&attributes, 1) == 0 else { print("\(label): 切り離しに失敗"); exit(1) }
    var arguments: [UnsafeMutablePointer<CChar>?] = [strdup(CommandLine.arguments[0]), strdup(label), nil]
    var pid: pid_t = 0, status: Int32 = 0
    guard posix_spawn(&pid, Bundle.main.executablePath!, nil, &attributes, &arguments, environ) == 0 else {
        print("\(label): 起動に失敗"); exit(1)
    }
    waitpid(pid, &status, 0)
    exit(status == 0 ? 0 : 1)
}

let owner = symbol("responsibility_get_pid_responsible_for_pid", as: ResponsiblePID.self).map { $0(getpid()) }
var path = [CChar](repeating: 0, count: 4096)
let name = owner.map { $0 == getpid() ? "自分自身" : proc_pidpath($0, &path, 4096) > 0 ? URL(fileURLWithPath: String(cString: path)).lastPathComponent : "なし（終了済み）" }
let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "local.hassha.dev").isEmpty
func mark(_ ok: Bool) -> String { ok ? "あり" : "なし" }
print("\(label): アクセシビリティ=\(mark(AXIsProcessTrusted())) キー送信=\(mark(CGPreflightPostEventAccess())) "
    + "入力監視=\(mark(CGPreflightListenEventAccess())) 画面収録=\(mark(CGPreflightScreenCaptureAccess())) "
    + "責任プロセス=\(name ?? "不明") hassha起動中=\(isRunning)")
