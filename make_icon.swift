// 生成 App 图标 AppIcon.icns（只在要改图标时运行：swift make_icon.swift）
import AppKit

func draw(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s, y: s)

    // 底板：macOS 图标标准尺寸 824，四周留 100
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)
    ctx.saveGState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    NSColor.black.setFill()
    path.fill()
    ctx.restoreGState()

    path.addClip()
    let bg = NSGradient(colors: [NSColor(red: 0.16, green: 0.18, blue: 0.42, alpha: 1),
                                 NSColor(red: 0.36, green: 0.20, blue: 0.55, alpha: 1),
                                 NSColor(red: 0.62, green: 0.28, blue: 0.52, alpha: 1)])!
    bg.draw(in: body, angle: -60)
    // 上半部分一层淡淡的高光
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.16), NSColor.white.withAlphaComponent(0)])!
        .draw(in: CGRect(x: 100, y: 512, width: 824, height: 412), angle: -90)

    // 3×3 彩色小方块
    let colors: [(NSColor, NSColor)] = [
        (.init(red: 1.00, green: 0.42, blue: 0.42, alpha: 1), .init(red: 0.93, green: 0.23, blue: 0.36, alpha: 1)),
        (.init(red: 1.00, green: 0.70, blue: 0.28, alpha: 1), .init(red: 1.00, green: 0.50, blue: 0.20, alpha: 1)),
        (.init(red: 1.00, green: 0.88, blue: 0.35, alpha: 1), .init(red: 0.98, green: 0.72, blue: 0.18, alpha: 1)),
        (.init(red: 0.45, green: 0.90, blue: 0.50, alpha: 1), .init(red: 0.20, green: 0.72, blue: 0.40, alpha: 1)),
        (.init(red: 0.98, green: 0.98, blue: 1.00, alpha: 1), .init(red: 0.82, green: 0.86, blue: 0.95, alpha: 1)),
        (.init(red: 0.35, green: 0.85, blue: 0.95, alpha: 1), .init(red: 0.15, green: 0.62, blue: 0.90, alpha: 1)),
        (.init(red: 0.45, green: 0.62, blue: 1.00, alpha: 1), .init(red: 0.30, green: 0.40, blue: 0.95, alpha: 1)),
        (.init(red: 0.72, green: 0.52, blue: 1.00, alpha: 1), .init(red: 0.55, green: 0.32, blue: 0.95, alpha: 1)),
        (.init(red: 1.00, green: 0.55, blue: 0.85, alpha: 1), .init(red: 0.90, green: 0.32, blue: 0.70, alpha: 1)),
    ]
    let tile: CGFloat = 176, gap: CGFloat = 56
    let start = 512 - (tile * 3 + gap * 2) / 2
    for r in 0..<3 {
        for c in 0..<3 {
            let i = r * 3 + c
            let rect = CGRect(x: start + CGFloat(c) * (tile + gap), y: start + CGFloat(2 - r) * (tile + gap), width: tile, height: tile)
            let p = NSBezierPath(roundedRect: rect, xRadius: 44, yRadius: 44)
            ctx.saveGState()
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(0.28)
            sh.shadowBlurRadius = 14
            sh.shadowOffset = NSSize(width: 0, height: -6)
            sh.set()
            colors[i].1.setFill()
            p.fill()
            ctx.restoreGState()
            NSGradient(colors: [colors[i].0, colors[i].1])!.draw(in: p, angle: -90)
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let data = draw(px).representation(using: .png, properties: [:])!
    try! data.write(to: dir.appendingPathComponent("icon_\(name).png"))
}
print("ok")
