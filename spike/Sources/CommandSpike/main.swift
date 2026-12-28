// コマンドの起動を、Finder から開いたアプリと同じ環境で調べる（SPEC 8.1）。spike/run.sh から使う
import AppKit
import Carbon.HIToolbox

let args = CommandLine.arguments

// 同じショートカットを2つのプロセスで登録できるか
if args.contains("hotkey") {
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(UInt32(kVK_F19), UInt32(controlKey | optionKey | shiftKey),
                                     EventHotKeyID(signature: 0x4853_5041, id: 1), GetApplicationEventTarget(), 0, &ref)
    print("登録の結果: \(status)（0 は成功）")
    fflush(stdout)
    Thread.sleep(forTimeInterval: 3)
    exit(0)
}
// 子プロセスとして、アクセシビリティの許可の有無だけを返す（許可を求める画面は出さない）
if args.contains("trusted") {
    print(AXIsProcessTrusted())
    exit(0)
}

let out = URL(fileURLWithPath: args[1])
var lines: [String] = []
func log(_ s: String) { lines.append(s) }
func save() { try? (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8) }

struct Result { var code: Int32; var text: String; var seconds: Double; var timedOut: Bool }

func run(_ shell: String, _ options: [String], _ command: String, timeout: Double = 15) -> Result {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: shell)
    p.arguments = options + [command]
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    let done = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in done.signal() }
    let start = Date()
    do { try p.run() } catch { return Result(code: -1, text: "\(error)", seconds: 0, timedOut: false) }
    let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
    if timedOut { p.terminate(); p.waitUntilExit() }
    let seconds = Date().timeIntervalSince(start)
    let data = pipe.fileHandleForReading.availableData
    return Result(code: p.terminationStatus, text: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                  seconds: seconds, timedOut: timedOut)
}

let env = ProcessInfo.processInfo.environment
log("アプリの PATH: \(env["PATH"] ?? "なし")")
log("アプリの作業フォルダ: \(fm().currentDirectoryPath)")
log("LANG: \(env["LANG"] ?? "なし")、SHELL: \(env["SHELL"] ?? "なし")")
func fm() -> FileManager { .default }

log("\n[シェルの起動方法]")
let probe = #"case ":$PATH:" in *:/opt/homebrew/bin:*) b=yes;; *) b=no;; esac; echo "homebrew=$b 別名の数=${#aliases}""#
for options in [["-c"], ["-l", "-c"], ["-i", "-c"], ["-l", "-i", "-c"]] {
    let results = (0..<3).map { _ in run("/bin/zsh", options, probe) }
    let times = results.map { String(format: "%.2f", $0.seconds) }.joined(separator: ", ")
    log("zsh \(options.joined(separator: " ")): \(results[0].text) 終了コード \(results[0].code) 秒 \(times)")
}

log("\n[終了コード]")
for c in ["true", "exit 3", "no-such-command-xyz", "open /no/such/file.pdf", "kill -TERM $$"] {
    let r = run("/bin/zsh", ["-l", "-c"], c)
    log("\(c): \(r.code)")
}

log("\n[入力待ち] 標準入力は空にする")
let cat = run("/bin/zsh", ["-l", "-c"], "cat; echo end", timeout: 5)
log("cat: 時間切れ=\(cat.timedOut) 出力=\(cat.text)")

log("\n[プロセスグループ]")
let group = run("/bin/zsh", ["-c"], "ps -o pgid= -p $$ | tr -d ' '; echo $$").text.split(separator: "\n")
log("シェルが自分のグループの先頭: \(group.count == 2 && group[0] == group[1])")

log("\n[途中で止める] 子に sleep を持つシェルに terminate() を送る")
func alive(_ marker: String) -> Int { Int(run("/bin/zsh", ["-c"], "pgrep -fx 'sleep \(marker)' | wc -l").text) ?? -1 }
func start(_ command: String) -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-c", command]
    p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try? p.run()
    Thread.sleep(forTimeInterval: 0.5)
    return p
}
let a = start("sleep 61.117; true")
log("止める前の sleep: \(alive("61.117"))")
a.terminate(); a.waitUntilExit()
log("terminate() の後に残った sleep: \(alive("61.117"))")
let b = start("sleep 62.117; true")
log("止める前の sleep: \(alive("62.117"))")
if getpgid(b.processIdentifier) == b.processIdentifier {
    kill(-b.processIdentifier, SIGTERM); b.waitUntilExit()
    log("グループ全体に SIGTERM を送った後に残った sleep: \(alive("62.117"))")
} else {
    log("グループが分かれていないので、まとめて止められない"); b.terminate()
}

// 端末から切り離して動くコマンドは、シェルが終わっても残る
let d = start("sleep 64.117 & disown; true")
d.waitUntilExit()
log("シェルの終了後に残ったバックグラウンドの sleep: \(alive("64.117"))")
kill(-d.processIdentifier, SIGTERM)
Thread.sleep(forTimeInterval: 0.3)
log("そのグループに SIGTERM を送った後: \(alive("64.117"))")

log("\n[許可]")
log("アプリ自身のアクセシビリティ: \(AXIsProcessTrusted())")
log("シェル経由の子プロセス: \(run("/bin/zsh", ["-c"], "'\(Bundle.main.executablePath!)' trusted").text)")
typealias Responsible = @convention(c) (pid_t) -> pid_t
if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") {
    // 調査だけに使う非公開 API。許可の判定でどのプロセスの扱いになるかを見る
    let responsible = unsafeBitCast(symbol, to: Responsible.self)
    let c = start("sleep 3.117")
    log("コマンドの責任プロセスがアプリ自身: \(responsible(c.processIdentifier) == getpid())")
    c.waitUntilExit()
} else { log("責任プロセスは調べられない") }

log("\n[起動中のアプリの検出]")
for id in ["local.utusi.app"] {
    log("\(id): \(!NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty)")
}

// アプリを終了した後も動き続けるか。run.sh が確かめる
_ = start("sleep 63.117; true")
save()
exit(0)
