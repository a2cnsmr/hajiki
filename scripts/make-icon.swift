// アプリのアイコンを描く: swift scripts/make-icon.swift
// Resources/AppIcon.icns と、README 用の Resources/icon.png を作る
import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
let ground = color(0x1F2B36), brass = color(0xD4AD69), light = color(0xF0D494), copper = color(0xC87D52)
let cyan = color(0x63E2EA), trail = color(0x729FAA)

// 弾に沿った座標。u は弾の向き（右上）、v はそれに直交する向き（右下）。描く座標は左上が原点
func at(_ u: CGFloat, _ v: CGFloat) -> NSPoint { NSPoint(x: (u + v) / 2.squareRoot(), y: (v - u) / 2.squareRoot()) }
let left: CGFloat = 594, right: CGFloat = 862, middle: CGFloat = 728

/// 後ろへふくらむ弧で区切った、薬莢の一部
func band(_ from: CGFloat, _ to: CGFloat, _ left: CGFloat = left, _ right: CGFloat = right) -> NSBezierPath {
    let path = NSBezierPath(), inset = (right - left) * 0.22, depth: CGFloat = 58
    path.move(to: at(from, left))
    path.curve(to: at(from, right), controlPoint1: at(from - depth, left + inset), controlPoint2: at(from - depth, right - inset))
    path.line(to: at(to, right))
    path.curve(to: at(to, left), controlPoint1: at(to - depth, right - inset), controlPoint2: at(to - depth, left + inset))
    path.close()
    return path
}

/// 弾の先
func tip(_ base: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: at(base, left))
    path.curve(to: at(378, middle - 52), controlPoint1: at(base + 67, middle - 130), controlPoint2: at(base + 157, middle - 96))
    path.curve(to: at(378, middle + 52), controlPoint1: at(420, middle - 15), controlPoint2: at(420, middle + 15))
    path.curve(to: at(base, right), controlPoint1: at(base + 157, middle + 96), controlPoint2: at(base + 67, middle + 130))
    path.curve(to: at(base, left), controlPoint1: at(base - 58, right - 59), controlPoint2: at(base - 58, left + 59))
    path.close()
    return path
}

func fill(_ shape: NSBezierPath, _ base: NSColor, shine: NSBezierPath, _ shineColor: NSColor) {
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    base.setFill()
    shape.fill()
    shineColor.setFill()
    shine.fill()
    NSGraphicsContext.restoreGraphicsState()
}

func draw(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    let g = context.cgContext
    g.translateBy(x: 0, y: CGFloat(size))
    g.scaleBy(x: CGFloat(size) / 1024, y: -CGFloat(size) / 1024)

    ground.setFill()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()

    // 絵は幅 873 の地に合わせて描いてあるので、縮める
    g.translateBy(x: 512, y: 512)
    g.scaleBy(x: 824 / 873, y: 824 / 873)
    g.translateBy(x: -505, y: -505)

    // 薬莢と、つやの帯
    let shine = NSBezierPath()
    shine.move(to: at(-300, 630))
    shine.line(to: at(200, 630))
    shine.line(to: at(200, 675))
    shine.line(to: at(-300, 675))
    shine.close()
    fill(band(-141, -104), brass, shine: shine, light)
    fill(band(-43, 152), brass, shine: shine, light)
    cyan.setFill()
    band(-97, -79, 614, 841).fill()

    // 弾の先。つやは先へ行くほど細くし、途中に溝を入れる
    let tipShine = NSBezierPath()
    tipShine.move(to: at(120, 630))
    tipShine.curve(to: at(388, 716), controlPoint1: at(230, 630), controlPoint2: at(330, 650))
    tipShine.curve(to: at(120, 675), controlPoint1: at(320, 690), controlPoint2: at(230, 675))
    tipShine.close()
    let bullet = tip(178)
    fill(bullet, copper, shine: tipShine, brass)
    NSGraphicsContext.saveGraphicsState()
    bullet.addClip()
    let groove = NSBezierPath()
    groove.move(to: at(302, 564))
    groove.curve(to: at(302, 892), controlPoint1: at(212, 639), controlPoint2: at(212, 817))
    groove.lineWidth = 19
    ground.setStroke()
    groove.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // 飛んだ跡
    trail.setStroke()
    for (x, y, length) in [(286, 612, 66), (344, 683, 102), (416, 741, 67)] as [(CGFloat, CGFloat, CGFloat)] {
        let line = NSBezierPath()
        line.move(to: NSPoint(x: x, y: y))
        line.line(to: NSPoint(x: x - length, y: y + length))
        line.lineWidth = 35
        line.lineCapStyle = .round
        line.stroke()
    }
    context.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let set = fm.temporaryDirectory.appendingPathComponent("hajiki-\(UUID().uuidString).iconset")
try fm.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: set) }
for points in [16, 32, 128, 256, 512] {
    try draw(points).write(to: set.appendingPathComponent("icon_\(points)x\(points).png"))
    try draw(points * 2).write(to: set.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try p.run()
p.waitUntilExit()
guard p.terminationStatus == 0 else { fatalError("iconutil が失敗しました") }
try draw(256).write(to: URL(fileURLWithPath: "Resources/icon.png"))
