// ウィンドウ配置の間、メインスレッドが何秒止まるかを測る（SPEC 8.4）。
// 見本のウィンドウを出す別のプロセスを起動し、それだけを動かす。ほかのアプリのウィンドウは除外する
import AppKit
import MadoriCore
import MadoriEngine

let app = NSApplication.shared

if CommandLine.arguments.contains("windows") {
    app.setActivationPolicy(.regular)
    var windows: [NSWindow] = []
    for i in 0..<6 {
        let w = NSWindow(contentRect: NSRect(x: 200 + i * 40, y: 200 + i * 30, width: 420, height: 320),
                         styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.title = "見本 \(i + 1)"
        w.isReleasedWhenClosed = false
        // 後ろの3枚は、これより小さくできない
        if i >= 3 { w.contentMinSize = NSSize(width: 420, height: 320) }
        w.orderFrontRegardless()
        windows.append(w)
    }
    // 測る側が異常終了しても残らない
    DispatchQueue.main.asyncAfter(deadline: .now() + 40) { exit(0) }
    app.run()
}

final class OnlySamples: LayoutSettings {
    var autoOnDisplayChange = true, autoOnWake = true, autoOnAppLaunch = false, autoSwitchSpaces = false
    func isExcluded(_ bundleID: String) -> Bool { !bundleID.isEmpty }
}

func say(_ text: String) { print(text); fflush(stdout) }
func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
@discardableResult
func time(_ what: String, _ body: () -> Void) -> Double {
    let start = Date()
    body()
    let ms = Date().timeIntervalSince(start) * 1000
    say(String(format: "%6.0f ms  %@", ms, what))
    return ms
}

MainActor.assumeIsolated {
    app.setActivationPolicy(.accessory)
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("hassha-layout-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    let file = temp.appendingPathComponent("layouts.json")

    let samples = Process()
    samples.executableURL = Bundle.main.executableURL
    samples.arguments = ["windows"]
    try! samples.run()
    defer { samples.terminate() }
    wait(2)

    let settings = OnlySamples()
    let engine = LayoutEngine(settings: settings, file: file)
    time("監視の開始（権限の確認と、最初の読み取り）") { engine.start() }
    guard engine.permission == .granted else { return say("アクセシビリティの許可がない: \(engine.permission)") }

    time("保存（開いているウィンドウをすべて調べる）") { engine.save(.all) }
    guard var saved = engine.currentLayout, saved.windows.count == 6 else {
        return say("見本の6枚を保存できなかった: \(engine.currentLayout?.windows.count ?? 0) 枚")
    }
    @MainActor func restore(_ what: String, from windows: [StoredWindow]) {
        saved.windows = windows
        try! LayoutFile(layouts: [saved]).encode().write(to: file)
        let e = LayoutEngine(settings: settings, file: file)
        e.start()
        time(what) { e.restore() }
        say("           \(e.restorer.lastSummary ?? "-")")
        e.stop()
    }
    let all = saved.windows.sorted { ($0.title ?? "") < ($1.title ?? "") }
    func moved(_ w: StoredWindow, _ change: (inout Rect) -> Void) -> StoredWindow { var w = w; change(&w.frame); return w }
    restore("復元: 6枚とも元の位置", from: all)
    restore("復元: 3枚を動かす", from: all.prefix(3).map { moved($0) { $0.x += 120; $0.y += 60 } })
    restore("復元: 3枚が大きさの変更を受け付けない", from: all.suffix(3).map { moved($0) { $0.width = 200; $0.height = 150 } })
    time("タイル: 6枚") { engine.tile() }
    say("           \(engine.lastNotice?.text ?? "-")")
    time("取り消し") { engine.undo() }

    // 自動復元を止められるか。スリープから復帰した時と同じ通知を、このプロセスの中だけに送る
    func wake() { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil); wait(0.2) }
    wake()
    let before = engine.isRestoring
    engine.stop()
    let stopped = engine.isRestoring
    wake()
    let ignored = engine.isRestoring
    engine.start()
    let restarted = engine.isRestoring
    wake()
    let again = engine.isRestoring
    engine.stop()
    let ok = before && !stopped && !ignored && !restarted && again
    say("\(ok ? "ok  " : "FAIL") 監視の停止と再開: 復帰で待つ=\(before) 止める=\(stopped) 止めた後の復帰=\(ignored) 再開=\(restarted) 再開後の復帰=\(again)")
}
exit(0)
