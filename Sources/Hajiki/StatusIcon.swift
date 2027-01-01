import AppKit

/// メニューバーのアイコンの切り替えと、復元中の動き（SPEC 4.9）
@MainActor
final class StatusIcon {
    enum State { case normal, attention, restoring }

    /// 1コマの長さ（秒）
    private static let frameInterval: TimeInterval = 0.2
    private let show: (NSImage) -> Void
    private let reducesMotion: () -> Bool
    private var timer: Timer?
    private var step = 0

    init(reducesMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }, show: @escaping (NSImage) -> Void) {
        self.reducesMotion = reducesMotion
        self.show = show
    }

    /// 状態が変わっていなくても呼んでよい。動いている途中なら、最初のコマに戻さず続ける
    func update(_ state: State) {
        if state == .restoring {
            guard timer == nil else { return }
            step = 0
            showFrame()
            let timer = Timer(timeInterval: Self.frameInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.step += 1
                    self?.showFrame()
                }
            }
            // メニューを開いている間も動かす
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            return
        }
        timer?.invalidate()
        timer = nil
        show(StatusImage.make(attention: state == .attention))
    }

    /// 「視差効果を減らす」がオンなら動かさず、跡のない弾だけにする
    private func showFrame() { show(StatusImage.restoring(step: reducesMotion() ? nil : step)) }
}

/// アプリのアイコンの白黒版。テンプレート画像にして、ライト／ダークモードの色合わせは macOS に任せる
enum StatusImage {
    /// 復元中の、3本の跡の長さ。1コマずつ変えて、後ろへ流れて見せる
    private static let frames: [[CGFloat]] = [[0.15, 1, 0.15], [1, 0.45, 1], [0.5, 0.15, 0.5]]

    static func make(attention: Bool) -> NSImage {
        image(attention ? "hajiki（確認が必要な項目があります）" : "hajiki") { draw(trails: [1, 1, 1], attention: attention) }
    }

    /// - Parameter step: 何コマ目か。nil なら跡を描かない
    static func restoring(step: Int?) -> NSImage {
        image("hajiki（ウィンドウを復元中）") { draw(trails: step.map { frames[$0 % frames.count] } ?? [], attention: false) }
    }

    private static func image(_ description: String, _ draw: @escaping () -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            draw()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    private static func draw(trails: [CGFloat], attention: Bool) {
        NSColor.black.set()
        NSGraphicsContext.saveGraphicsState()
        // 弾の先を右上に向ける。以降は、弾の中心が原点で、右が先
        let turn = NSAffineTransform()
        turn.translateX(by: 9, yBy: 9)
        turn.rotate(byDegrees: -45)
        turn.concat()

        // 薬莢と弾の先。後ろへふくらむ弧で区切り、間を空ける
        func arc(_ path: NSBezierPath, x: CGFloat, to y: CGFloat) {
            path.curve(to: NSPoint(x: x, y: y), controlPoint1: NSPoint(x: x - 1.5, y: -y * 0.56), controlPoint2: NSPoint(x: x - 1.5, y: y * 0.56))
        }
        let half: CGFloat = 3.5
        let shell = NSBezierPath()
        shell.move(to: NSPoint(x: -3.4, y: -half))
        arc(shell, x: -3.4, to: half)
        shell.line(to: NSPoint(x: 3.4, y: half))
        arc(shell, x: 3.4, to: -half)
        shell.close()
        shell.fill()
        let tip = NSBezierPath()
        tip.move(to: NSPoint(x: 5, y: -half))
        tip.curve(to: NSPoint(x: 9.9, y: -1.35), controlPoint1: NSPoint(x: 6.7, y: -3.4), controlPoint2: NSPoint(x: 8.8, y: -2.5))
        tip.curve(to: NSPoint(x: 9.9, y: 1.35), controlPoint1: NSPoint(x: 10.9, y: -0.4), controlPoint2: NSPoint(x: 10.9, y: 0.4))
        tip.curve(to: NSPoint(x: 5, y: half), controlPoint1: NSPoint(x: 8.8, y: 2.5), controlPoint2: NSPoint(x: 6.7, y: 3.4))
        arc(tip, x: 5, to: -half)
        tip.close()
        tip.fill()

        // 飛んだ跡
        for (i, length) in trails.enumerated() {
            let start = NSPoint(x: i == 1 ? -6.7 : -5.9, y: CGFloat(i - 1) * 2.5)
            let line = NSBezierPath()
            line.move(to: start)
            line.line(to: NSPoint(x: start.x - (i == 1 ? 3.8 : 2.4) * length, y: start.y))
            line.lineWidth = 1.3
            line.lineCapStyle = .round
            line.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()

        // 右上は弾の先と重なるので、右下に丸印を付ける（周りを抜いて見分けやすくする）
        guard attention else { return }
        func dot(_ radius: CGFloat) { NSBezierPath(ovalIn: NSRect(x: 14.8 - radius, y: 14.8 - radius, width: radius * 2, height: radius * 2)).fill() }
        NSGraphicsContext.current?.compositingOperation = .clear
        dot(3.2)
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        dot(2.2)
    }
}
