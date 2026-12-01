// 启动台的状态：页面、文件夹、搜索、拖动排列，以及位置计算
import AppKit
import SwiftUI

// MARK: - 位置计算（坐标：窗口左上角为原点，向下为正）

struct Geo: Equatable {
    var size = CGSize(width: 1440, height: 900)
    var top: CGFloat = 25, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
    var cols = 7, rows = 5                // 默认和系统原版一样 7 列 × 5 行；设置里可以加（带鱼屏可以多几列）
    var scale: CGFloat = 1
    var labelFont: CGFloat = 13           // 图标名字的字号（按图标大小自动算，设置里也可以自己定）

    /// 名字那一行的高度、图标下面一共占多少（间隔 6 + 名字一行）
    var labelLine: CGFloat { ceil(labelFont * 1.22) }
    var labelBlock: CGFloat { 6 + labelLine }
    /// 一列宽 = 1.7 个图标；一行高 = 1.28 个图标 + 名字（名字下面到下一排空 0.28 个图标）
    static let pitch: CGFloat = 1.7
    static let rowPitch: CGFloat = 1.28

    /// 定每页几列几行（默认和系统原版一样 7×5，设置里可以加，最少 7×5）；名字大小跟着图标自动算，不给调。
    /// 图标、名字、间距都按 13.3 寸 MacBook Air 上的比例跟着屏幕等比放大：
    /// Air 上图标 97 点、名字 13.5 点（名字 = 图标的 13.9%）；5K 图标 172、名字 24；6K 图标 206、名字 28.5。列、行加多了图标跟着变小
    mutating func autoFit(cols c: Int, rows r: Int) {
        cols = max(7, c)
        rows = max(5, r)
        labelFont = 13.5
        for _ in 0..<3 { labelFont = Geo.autoLabel(baseIcon) }   // 名字大小又影响图标能多大：算几遍就稳了
    }
    static func autoLabel(_ icon: CGFloat) -> CGFloat { max(12, (icon * 0.139 * 2).rounded() / 2) }
    static let searchCorner: CGFloat = 15.5   // 搜索框圆角：和程序坞同样比例（程序坞宽约 71 点、圆角约 22 点）

    var W: CGFloat { size.width }
    var H: CGFloat { size.height }
    var perPage: Int { max(1, cols * rows) }

    // 启动台区域 = 屏幕去掉菜单栏和程序坞；搜索框和图标区都在这块区域里居中（不是整块屏幕居中）
    var areaTop: CGFloat { max(top, 24) }
    var areaMidX: CGFloat { (left + (W - right)) / 2 }
    var areaWidth: CGFloat { W - left - right }
    /// 全能搜索框：和中间三列图标一样宽（两边对齐图标外沿），左右居中；上下在「菜单栏下沿」和「第一排图标顶」正中间
    var searchRect: CGRect {
        let w = min(640, max(360, cell.width * 2 + iconSize)), h: CGFloat = 50
        let firstIconTop = center(0).y - iconSize * 0.4
        let midY = (areaTop + firstIconTop) / 2
        return CGRect(x: areaMidX - w / 2, y: midY - h / 2, width: w, height: h)
    }
    var dotsY: CGFloat { H - bottom - 36 }
    /// 打开 / 关闭时缩放的中心：图标区域的正中（程序坞在一边时不是屏幕正中）
    var zoomAnchor: UnitPoint { UnitPoint(x: areaMidX / max(W, 1), y: gridRect.midY / max(H, 1)) }
    var gridRect: CGRect {
        let mx = W * 0.061
        var x0 = left + mx, x1 = W - right - mx
        // 每列 pitch 个图标宽（不按屏幕宽度平分，左右不会空得太开；带鱼屏两边留空），整块图标区在启动台区域里居中
        let maxW = CGFloat(cols) * baseIcon * Geo.pitch
        if x1 - x0 > maxW { let mid = (x0 + x1) / 2; x0 = mid - maxW / 2; x1 = mid + maxW / 2 }
        let y0 = areaTop + 80, y1 = dotsY - 26
        return CGRect(x: x0, y: y0, width: max(200, x1 - x0), height: max(200, y1 - y0))
    }
    var cell: CGSize { CGSize(width: gridRect.width / CGFloat(cols), height: gridRect.height / CGFloat(rows)) }
    /// 图标大小按「没有程序坞」的整块屏幕算：程序坞在下面、左边、右边，图标都一样大（只是摆的位置让开程序坞）；
    /// 实际格子放不下时才缩
    private var fullW: CGFloat { W * (1 - 2 * 0.061) }
    private var fullH: CGFloat { max(200, H - 36 - 26 - areaTop - 80) }
    private var baseIcon: CGFloat {
        min(fullW / CGFloat(cols) / Geo.pitch, (fullH / CGFloat(rows) - labelBlock) / Geo.rowPitch) * scale
    }
    var iconSize: CGFloat {
        let c = cell
        return max(28, min(baseIcon, c.height - labelBlock - 4, c.width - 8))
    }
    var labelWidth: CGFloat { cell.width - 8 }

    /// 第 i 格图标中心（单页内）
    func center(_ i: Int) -> CGPoint {
        let r = i / cols, c = i % cols
        let g = gridRect, cs = cell
        let block = iconSize + labelBlock
        return CGPoint(x: g.minX + (CGFloat(c) + 0.5) * cs.width,
                       y: g.minY + CGFloat(r) * cs.height + (cs.height - block) / 2 + iconSize / 2)
    }
    func hitRect(_ c: CGPoint, icon: CGFloat? = nil) -> CGRect {
        let s = icon ?? iconSize
        return CGRect(x: c.x - s / 2 - 8, y: c.y - s / 2 - 8, width: s + 16, height: s + 16 + labelBlock)
    }
    func cellIndex(_ p: CGPoint) -> Int {
        let g = gridRect, cs = cell
        let c = min(cols - 1, max(0, Int(floor((p.x - g.minX) / cs.width))))
        let r = min(rows - 1, max(0, Int(floor((p.y - g.minY) / cs.height))))
        return r * cols + c
    }
    func dotCenters(_ n: Int, y: CGFloat? = nil, midX: CGFloat? = nil) -> [CGPoint] {
        let sp: CGFloat = 18, mx = midX ?? areaMidX
        return (0..<n).map { CGPoint(x: mx + (CGFloat($0) - CGFloat(n - 1) / 2) * sp, y: y ?? dotsY) }
    }

    func folder(count: Int) -> FolderGeo {
        let n = max(count, 1)
        // 列数：大致排成方块；但一页放得下（不超过 列×行）时宁可多加列，也不翻页
        let fc = min(cols, max(3, Int(ceil(Double(n).squareRoot())), Int(ceil(Double(n) / Double(rows)))))
        let fr = min(rows, max(1, Int(ceil(Double(n) / Double(fc)))))
        let pages = max(1, Int(ceil(Double(n) / Double(fc * fr))))
        let cs = CGSize(width: cell.width * 0.94, height: cell.height * 0.9)
        let icon = max(28, min(iconSize, cs.height - labelBlock - 4))
        let pad: CGFloat = 22
        let dotsH: CGFloat = pages > 1 ? 24 : 0
        let pw = CGFloat(fc) * cs.width + pad * 2
        let ph = CGFloat(fr) * cs.height + pad * 2 + dotsH
        let titleH: CGFloat = 60
        let cy = gridRect.midY + titleH / 2 - 10
        var panel = CGRect(x: areaMidX - pw / 2, y: cy - ph / 2, width: pw, height: ph)
        if panel.minY - titleH < areaTop + 8 { panel.origin.y = areaTop + 8 + titleH }
        let title = CGRect(x: areaMidX - 220, y: panel.minY - titleH + 6, width: 440, height: 44)
        return FolderGeo(cols: fc, rows: fr, cell: cs, iconSize: icon, panel: panel, title: title, pages: pages, pad: pad, labelBlock: labelBlock)
    }
}

struct FolderGeo {
    var cols: Int, rows: Int
    var cell: CGSize
    var iconSize: CGFloat
    var panel: CGRect
    var title: CGRect
    var pages: Int
    var pad: CGFloat
    var labelBlock: CGFloat
    var perPage: Int { max(1, cols * rows) }

    /// 第 i 个图标中心（以面板左上角为原点，后面的页往右排）
    func center(_ i: Int) -> CGPoint {
        let pg = i / perPage, j = i % perPage, r = j / cols, c = j % cols
        let block = iconSize + labelBlock
        return CGPoint(x: CGFloat(pg) * panel.width + pad + (CGFloat(c) + 0.5) * cell.width,
                       y: pad + CGFloat(r) * cell.height + (cell.height - block) / 2 + iconSize / 2)
    }
    func cellIndex(local p: CGPoint) -> Int {
        let c = min(cols - 1, max(0, Int(floor((p.x - pad) / cell.width))))
        let r = min(rows - 1, max(0, Int(floor((p.y - pad) / cell.height))))
        return r * cols + c
    }
}

// MARK: - 跟随系统：辅助功能里的「减弱动态效果」「增强对比度」（透明度、玻璃由系统液态玻璃自己跟着设置走）

enum SystemLook {
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }   // 辅助功能「增强对比度」
    /// 系统现在是深色还是浅色模式（磨砂玻璃跟着它）
    static var dark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    /// 启动台用的是不是深色玻璃（设置里开了「深色玻璃」，或者系统本来就是深色）
    static var launcherDark: Bool { AppSettings.shared.data.darkGlass || dark }
    /// 深色玻璃上再压的一层暗色：像 Siri AI 那样的深色透明，背后越亮压得越多
    static func darkVeil(_ glare: Double) -> Double { AppSettings.shared.data.darkGlass ? 0.22 + 0.2 * glare : (dark ? 0.16 : 0.09) * glare }
    /// 系统设置「外观 → 液态玻璃」滑块：0 = 清透，1 = 着色。每次打开启动台时重新读
    static var glassTint: Double {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        var v = (CFPreferencesCopyAppValue("NSGlassTintAmount" as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.doubleValue ?? 0
        if v > 1.5 { v /= 100 }   // 万一存的是百分比
        return max(0, min(1, v))
    }
}

// MARK: - 图标名字的样子：每次打开时看一眼启动台背后（磨砂玻璃后面的窗口和壁纸），按平均亮暗选白字还是深色字、配多浓的阴影

enum Backdrop {
    typealias CaptureFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    /// 截屏（CGWindowListCreateImage）：开发包里标成不能用了，系统里还在，按名字找
    private static let capture: CaptureFn? = {
        guard let h = dlopen(nil, RTLD_NOW), let s = dlsym(h, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(s, to: CaptureFn.self)
    }()
    /// 看得到别的 App 的窗口要「屏幕录制」权限：已经允许了才用，绝不为它弹窗；没允许就用系统的文字颜色
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// 启动台窗口下面的整块屏幕（不含启动台自己、程序坞、菜单栏），缩成颜色格子
    static func sample(screen f: CGRect, below window: CGWindowID) -> LumaMap? {
        guard allowed, let capture else { return nil }
        let primaryH = NSScreen.screens.first?.frame.height ?? f.height
        let r = CGRect(x: f.minX, y: primaryH - f.maxY, width: f.width, height: f.height)
        // 4 = 这个窗口下面的；1 | 16 = 不带边框、按点数（不按像素，快）
        guard let img = capture(r, 4, window, 1 | 16)?.takeRetainedValue(), img.width > 16 else { return nil }
        return LumaMap(img)
    }

    /// 系统磨砂液态玻璃把背后的亮度变成多少（2026-11-30 在本机实测：7 档灰 × 液态玻璃滑块 5 档，浅色 / 深色各一张表）。
    /// 浅色模式玻璃往白里拉（黑底透过来也有 0.48），深色模式往黑里压（白底透过来只有 0.64）；滑块往「着色」拉，两边都更明显
    private static let levels: [Double] = [0, 0.15, 0.3, 0.5, 0.7, 0.85, 1]
    private static let tints: [Double] = [0, 0.25, 0.5, 0.75, 1]
    private static let light: [[Double]] = [
        [0.483, 0.578, 0.671, 0.784, 0.886, 0.947, 0.997],
        [0.544, 0.629, 0.710, 0.811, 0.899, 0.953, 0.997],
        [0.603, 0.678, 0.747, 0.834, 0.912, 0.959, 0.997],
        [0.692, 0.747, 0.804, 0.870, 0.928, 0.966, 0.997],
        [0.774, 0.814, 0.854, 0.902, 0.947, 0.975, 0.997],
    ]
    private static let dark: [[Double]] = [
        [0.171, 0.310, 0.436, 0.552, 0.619, 0.640, 0.639],
        [0.171, 0.310, 0.432, 0.541, 0.596, 0.607, 0.592],
        [0.171, 0.307, 0.427, 0.529, 0.574, 0.574, 0.549],
        [0.162, 0.261, 0.354, 0.432, 0.472, 0.476, 0.464],
        [0.171, 0.246, 0.312, 0.371, 0.404, 0.412, 0.412],
    ]
    private static func lerp(_ xs: [Double], _ ys: [Double], _ x: Double) -> Double {
        let x = min(max(x, xs.first!), xs.last!)
        var i = 0
        while i < xs.count - 2 && x > xs[i + 1] { i += 1 }
        let t = (x - xs[i]) / (xs[i + 1] - xs[i])
        return ys[i] + (ys[i + 1] - ys[i]) * t
    }
    /// 背后某个颜色分量（0~1）透过玻璃后是多少
    static func throughGlass(_ v: Double, dark isDark: Bool, tint: Double) -> Double {
        let table = isDark ? dark : light
        let rows = table.map { lerp(levels, $0, v) }
        return lerp(tints, rows, tint)
    }
    static func throughGlass(_ c: (Double, Double, Double), dark: Bool, tint: Double) -> (Double, Double, Double) {
        (throughGlass(c.0, dark: dark, tint: tint), throughGlass(c.1, dark: dark, tint: tint), throughGlass(c.2, dark: dark, tint: tint))
    }

    // MARK: 背后有多亮（白色壁纸、白色窗口多的时候，玻璃和上面的字要多一点对比）

    /// 背后平均多亮（WCAG 相对亮度 0～1）。有「屏幕录制」权限时看真的画面；没有时按窗口摆在哪（不用权限）+ 壁纸估：
    /// 窗口盖住的地方浅色模式算白（大多数窗口是白底）、深色模式算黑，露出来的地方看壁纸
    static func brightness(screen f: CGRect, region: CGRect? = nil, below window: CGWindowID, dark: Bool, wallpaper: URL?) -> Double {
        let primaryH = NSScreen.screens.first?.frame.height ?? f.height
        let area = region ?? f   // 要看的那一块（屏幕坐标，左下角为原点）
        if allowed, let capture {
            let r = CGRect(x: area.minX, y: primaryH - area.maxY, width: area.width, height: area.height)
            let opt: UInt32 = window == kCGNullWindowID ? 1 : 4   // 1 = 屏幕上看得到的；4 = 这个窗口下面的
            if let img = capture(r, opt, window, 1 | 16)?.takeRetainedValue(), img.width > 8, let map = LumaMap(img) {
                return map.meanLum
            }
        }
        // 估：窗口只要位置（不用权限）
        let opts: CGWindowListOption = window == kCGNullWindowID ? [.optionOnScreenOnly, .excludeDesktopElements] : [.optionOnScreenBelowWindow, .excludeDesktopElements]
        let me = ProcessInfo.processInfo.processIdentifier
        let wins = (CGWindowListCopyWindowInfo(opts, window) as? [[String: Any]] ?? []).compactMap { w -> CGRect? in
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? pid_t) != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bd) else { return nil }
            return r
        }
        let wall = wallpaperGrid(wallpaper)
        let top = CGRect(x: area.minX, y: primaryH - area.maxY, width: area.width, height: area.height)   // 换成左上角为原点
        let full = CGRect(x: f.minX, y: primaryH - f.maxY, width: f.width, height: f.height)
        var sum = 0.0, n = 0.0
        for j in 0..<10 {
            for i in 0..<16 {
                let p = CGPoint(x: top.minX + (CGFloat(i) + 0.5) / 16 * top.width, y: top.minY + (CGFloat(j) + 0.5) / 10 * top.height)
                if wins.contains(where: { $0.contains(p) }) {
                    sum += dark ? 0.03 : 0.85
                } else if let wall {
                    let gx = min(15, max(0, Int((p.x - full.minX) / max(1, full.width) * 16)))
                    let gy = min(9, max(0, Int((p.y - full.minY) / max(1, full.height) * 10)))
                    sum += wall[gy * 16 + gx]
                } else {
                    sum += 0.25
                }
                n += 1
            }
        }
        return n > 0 ? sum / n : 0.25
    }

    /// 壁纸缩成 16×10 格的亮度，按文件和修改时间记住（第一次读大图要几十毫秒，在后台做）
    private static var wallCache: (key: String, grid: [Double])?
    private static let wallLock = NSLock()
    static func wallpaperGrid(_ url: URL?) -> [Double]? {
        guard let url else { return nil }
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let key = url.path + "|\(mtime)"
        wallLock.lock(); let hit = wallCache?.key == key ? wallCache?.grid : nil; wallLock.unlock()
        if let hit { return hit }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                     kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 16, height: 10, bitsPerComponent: 8, bytesPerRow: 64, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 16, height: 10))
        guard let px = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let grid = (0..<160).map { i in Ink.relLum((Double(px[i * 4]) / 255, Double(px[i * 4 + 1]) / 255, Double(px[i * 4 + 2]) / 255)) }
        wallLock.lock(); wallCache = (key, grid); wallLock.unlock()
        return grid
    }

    /// 亮到什么程度要帮一把：0 = 不用（一般的壁纸、深色窗口），1 = 几乎全白
    static func glare(_ lum: Double) -> Double {
        let t = min(1, max(0, (lum - 0.45) / 0.4))
        return t * t * (3 - 2 * t)
    }
}

struct LumaMap: Equatable {
    static let w = 96, h = 60
    var rgb: [Float] = []
    init() {}
    init?(_ cg: CGImage) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Self.w, height: Self.h, bitsPerComponent: 8, bytesPerRow: Self.w * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: Self.w, height: Self.h))
        guard let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var out = [Float](repeating: 0, count: Self.w * Self.h * 3)   // 内存里第 0 行是图的最上面一行
        for i in 0..<(Self.w * Self.h) { for k in 0..<3 { out[i * 3 + k] = Float(p[i * 4 + k]) / 255 } }
        rgb = out
    }
    /// 整张图的平均亮度（WCAG 相对亮度）
    var meanLum: Double {
        let n = rgb.count / 3
        guard n > 0 else { return 0 }
        var s = 0.0
        for i in 0..<n { s += Ink.relLum((Double(rgb[i * 3]), Double(rgb[i * 3 + 1]), Double(rgb[i * 3 + 2]))) }
        return s / Double(n)
    }
    /// 屏幕上一块地方（左上角为原点）里的每一格颜色
    func cells(in r: CGRect, size: CGSize) -> [(Double, Double, Double)] {
        guard rgb.count == Self.w * Self.h * 3, size.width > 0, size.height > 0 else { return [] }
        func cx(_ v: CGFloat) -> Int { max(0, min(Self.w - 1, Int(v / size.width * CGFloat(Self.w)))) }
        func cy(_ v: CGFloat) -> Int { max(0, min(Self.h - 1, Int(v / size.height * CGFloat(Self.h)))) }
        var out: [(Double, Double, Double)] = []
        for y in cy(r.minY)...max(cy(r.minY), cy(r.maxY)) {
            for x in cx(r.minX)...max(cx(r.minX), cx(r.maxX)) {
                let i = (y * Self.w + x) * 3
                out.append((Double(rgb[i]), Double(rgb[i + 1]), Double(rgb[i + 2])))
            }
        }
        return out
    }
}

/// 字的样子：颜色、不透明度、阴影。白字配深色阴影，深色字配一圈淡白光
struct Ink: Equatable {
    var r = 1.0, g = 1.0, b = 1.0
    var dark = false
    var opacity = 1.0           // 字本身的不透明度
    var glow = 0.45             // 阴影 / 光晕的浓淡
    var blur: CGFloat = 1.5     // 阴影 / 光晕的宽度
    static let white = Ink()
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    var shadow: Color { dark ? Color.white.opacity(glow) : Color.black.opacity(glow) }

    static func lum(_ c: (Double, Double, Double)) -> Double { 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2 }
    /// 人眼看到的亮度（WCAG 的相对亮度：先把 sRGB 换成线性光）
    static func relLum(_ c: (Double, Double, Double)) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }
    /// 两个亮度之间的对比度（WCAG：1 看不见 ~ 21 黑白）
    static func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    /// 图标名字统一用的样子：按图标那一片（背后的画面透过磨砂玻璃之后）的整体亮度和对比度算一次，所有名字共用；每次打开重新算。
    /// 1. 白字还是深色字：比两种字和平均背景的对比度，白字有阴影帮忙、也是启动台原来的样子，给白字 1.25 倍的优势
    /// 2. 字的不透明度：对平均背景保持 7:1 对比度（无障碍最高一级）的前提下尽量透一点，最少 85%
    /// 3. 阴影：看字对最难看清的那 15% 地方（白字看最亮的、深色字看最暗的）还剩多少对比度，越不够阴影越浓越宽
    static func forBackdrop(_ cells: [(Double, Double, Double)]) -> Ink {
        guard !cells.isEmpty else { return .white }
        let ls = cells.map { relLum($0) }.sorted()
        let mean = ls.reduce(0, +) / Double(ls.count)
        let p15 = ls[Int(Double(ls.count - 1) * 0.15)], p85 = ls[Int(Double(ls.count - 1) * 0.85)]
        let useDark = contrast(relLum((0.12, 0.12, 0.12)), mean) > contrast(1, mean) * 1.25
        var ink = Ink.white
        if useDark {
            // 深色字：背后的平均颜色，去掉大半饱和度，再压到很暗（带一点背后的色调，不是死黑）
            let n = Double(cells.count)
            let avg = cells.reduce((0.0, 0.0, 0.0)) { ($0.0 + $1.0 / n, $0.1 + $1.1 / n, $0.2 + $1.2 / n) }
            let y = lum(avg), k = 0.13 / max(y, 0.01)
            func dk(_ v: Double) -> Double { min(1, max(0, (y + (v - y) * 0.35) * k)) }
            ink = Ink(r: dk(avg.0), g: dk(avg.1), b: dk(avg.2), dark: true)
        }
        let lt = relLum((ink.r, ink.g, ink.b))
        func seen(_ a: Double, _ bg: Double) -> Double { a * lt + (1 - a) * bg }   // 透一点后字的实际亮度
        var a = 0.85
        while a < 1, contrast(seen(a, mean), mean) < 7 { a += 0.01 }
        ink.opacity = min(1, a)
        let worst = useDark ? p15 : p85
        let cw = contrast(seen(ink.opacity, worst), worst)
        let need = min(1, max(0, (log(7) - log(max(cw, 1.01))) / (log(7) - log(2))))   // 对比度 7 以上阴影最淡，2 以下最浓
        ink.glow = useDark ? 0.2 + 0.35 * need : 0.25 + 0.4 * need
        ink.blur = CGFloat(1 + 1.5 * need)
        return ink
    }
}


// MARK: - 搜索（⌘空格）：App、文件（含 iCloud 云盘）、网页

struct FileHit: Identifiable, Equatable {
    let id: String        // 完整路径
    let name: String
    let folder: String
    let icon: NSImage
    static func == (a: FileHit, b: FileHit) -> Bool { a.id == b.id }
}

enum SpotRow: Identifiable {
    case calc(CalcHit)
    case convert(ConvertHit)   // 单位换算
    case site(URL, String)     // 打的是网址：直接打开（网址、打的原样）
    case app(AppInfo)
    case command(SysCommand)   // 系统命令：锁屏、睡眠……
    case setting(SettingHit)
    case define(DefineHit)
    case file(FileHit)
    case content(ContentHit)   // 苹果自带 App 里的内容（备忘录、信息、联系人……）
    case web(String)
    case siri(String)          // 问 Siri AI：把打的字交给系统的 Siri AI
    var id: String {
        switch self {
        case .calc: return "c:"
        case .convert(let c): return "v:" + c.id
        case .site(let u, _): return "u:" + u.absoluteString
        case .app(let a): return "a:" + a.id
        case .command(let c): return "k:" + c.id
        case .setting(let h): return "s:" + h.id
        case .define(let d): return "d:" + d.word
        case .file(let f): return "f:" + f.id
        case .content(let h): return "x:" + h.id
        case .web(let q): return "w:" + q
        case .siri(let q): return "i:" + q
        }
    }
    /// 选了会被记住、下次排前面的（结果是跟着打字马上出来的，不会等一下再冒出来把位置挤掉）
    var learnable: Bool {
        switch self {
        case .app, .setting, .command: return true
        default: return false
        }
    }
}

struct SpotLayout {
    var panel: CGRect = .zero
    var headers: [(String, CGRect)] = []
    var rows: [(SpotRow, CGRect)] = []
}

// MARK: - 小类型

struct Tile: Identifiable {
    let id: String
    let item: Item
    var center: CGPoint
    var hidden = false
    var merge = false
    var selected = false
    var picked = false   // 框选 / ⌘ 点选选中的
}

/// 多选的三种方式：重新选（直接框）、加上（按住 ⇧）、反选（按住 ⌘）
enum PickMode { case replace, add, toggle }

enum DragTarget: Equatable {
    case none
    case gap(page: Int, index: Int)
    case merge(page: Int, index: Int, id: String, gap: Int?)
    case folderGap(Int)
}

enum Hit {
    case item(page: Int, index: Int, item: Item)
    case folderItem(folderID: String, index: Int, appID: String)
    case badge(String)
    case spotRow(Int)
    case clipRow(Int)
    case empty
    case folderEmpty
    case outside
}

struct Press {
    let point: CGPoint
    var hit: Hit
    var longPressed = false
    var swiping = false
    var marquee = false          // 在空白处拖：拉出选框
    var toggled = false          // ⌘ / ⇧ 点的图标：只是选上 / 取消，松手不打开
    var mode = PickMode.replace
    var touch = false            // 手指在触控屏上按的（不是鼠标、触控板）
    var pulling = false          // 触控屏上手指上下划：拽搜索框
    var base: CGFloat = 0        // 开始翻页时页面已经偏了多少（上一下还没滑停又接着拖）
    var vel = VelocityTracker()
    var lastX: CGFloat
    var velY = VelocityTracker()   // 触控屏上下划的速度（轻快一甩也能打开 Siri AI）
    var lastY: CGFloat
    init(point: CGPoint, hit: Hit) {
        self.point = point; self.hit = hit; lastX = point.x; lastY = point.y
    }
}

/// 手指最后一小段（0.1 秒内）的平均速度（点 / 秒）：松手时翻页的弹簧接着这个速度走
struct VelocityTracker {
    private var samples: [(t: TimeInterval, d: CGFloat)] = []
    mutating func reset() { samples = [] }
    mutating func add(_ d: CGFloat, at t: TimeInterval) {
        samples.append((t, d))
        samples.removeAll { t - $0.t > 0.1 }
    }
    /// 手指停了一会儿才松开：速度算 0
    func velocity(at now: TimeInterval) -> CGFloat {
        let recent = samples.filter { now - $0.t <= 0.1 }
        guard recent.count >= 2, let first = recent.first else { return 0 }
        let dt = max(1.0 / 120, now - first.t)
        return recent.dropFirst().reduce(0) { $0 + $1.d } / CGFloat(dt)
    }
}

/// 一起拖的图标在「聚拢进度 0」时的样子：位置、大小、不透明度。进度 1 = 叠在鼠标下面那一摞里
struct GhostPose: Equatable {
    var start: CGPoint
    var scale: CGFloat = 1
    var opacity: Double = 1
}

final class DragModel: ObservableObject {
    @Published var item: Item?
    @Published var location: CGPoint = .zero
    @Published var scale: CGFloat = 1
    @Published var opacity: Double = 1
    @Published var labelOpacity: Double = 1   // 拖着的图标下面的名字：拿起时淡出（免得路过别的图标时两个名字叠在一起），落位时淡回来
    /// 一起拖的其他图标（框选、⌘ 点选的）：从各自原来的位置聚到鼠标下面叠成一摞，松手时再飞到落下的位置
    @Published var extras: [Item] = []
    @Published var poses: [GhostPose] = []
    @Published var gather: CGFloat = 0
    var iconSize: CGFloat = 80
    var labelWidth: CGFloat = 120

    /// 叠在一摞里第 k 个（按住的那个下面）：偏一点、歪一点，最多露 3 个
    static func stack(_ k: Int, _ s: CGFloat) -> (CGPoint, Double) {
        switch k {
        case 0: return (CGPoint(x: -0.09 * s, y: -0.05 * s), -7)
        case 1: return (CGPoint(x: 0.1 * s, y: -0.08 * s), 8)
        default: return (CGPoint(x: -0.01 * s, y: -0.12 * s), -2)
        }
    }

    /// 文件夹图标里第 k 个小图标：中心相对图标中心偏多少、小图标是整个图标的几分之几（和 FolderIcon 的排法一样）
    static func miniSlot(_ k: Int, size s: CGFloat) -> (CGPoint, CGFloat) {
        let bg = s * 0.8, pad = bg * 0.11, gap = bg * 0.05
        let mini = (bg - pad * 2 - gap * 2) / 3
        guard k < 9 else { return (.zero, 0.15) }
        let r = k / 3, c = k % 3
        return (CGPoint(x: -bg / 2 + pad + CGFloat(c) * (mini + gap) + mini / 2,
                        y: -bg / 2 + pad + CGFloat(r) * (mini + gap) + mini / 2), mini * 1.22 / s)
    }
}

/// 显示进度：0 看不见，1 完全显示。手势拖动时一帧帧地改，单独放一个对象，免得整个界面跟着重算
final class Appear: ObservableObject {
    @Published var progress: CGFloat = 0
    @Published var exitScale: CGFloat = 1.1   // 看不见时图标放大到多少（打开 App 时放得更大）
}

/// 程序坞上的红色角标（运行中的 App 设的），不需要任何权限
enum Badges {
    private typealias ASNFromPid = @convention(c) (CFAllocator?, pid_t) -> Unmanaged<CFTypeRef>?
    private typealias CopyItem = @convention(c) (Int32, CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private static let h = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW)
    private static let asn: ASNFromPid? = h.flatMap { dlsym($0, "_LSASNCreateWithPid") }.map { unsafeBitCast($0, to: ASNFromPid.self) }
    private static let item: CopyItem? = h.flatMap { dlsym($0, "_LSCopyApplicationInformationItem") }.map { unsafeBitCast($0, to: CopyItem.self) }

    /// 和系统「通知」设置一致：关了「标记 App 图标」或整个通知都关了的 App，不显示角标
    private static var blocked: Set<String> = []
    private static let lock = NSLock()   // 启动台在后台刷新角标，⌘Tab 在主线程读
    static func reloadNotificationPrefs() {
        CFPreferencesAppSynchronize("com.apple.ncprefs" as CFString)
        let apps = CFPreferencesCopyAppValue("apps" as CFString, "com.apple.ncprefs" as CFString) as? [[String: Any]] ?? []
        var out = Set<String>()
        for a in apps {
            guard let b = a["bundle-id"] as? String, let f = (a["flags"] as? NSNumber)?.int64Value else { continue }
            let badgeOn = f & (1 << 1) != 0, allowed = f & (1 << 25) != 0
            if !badgeOn || !allowed { out.insert(b) }
        }
        lock.lock(); blocked = out; lock.unlock()
    }

    static func label(for app: NSRunningApplication) -> String? {
        lock.lock(); let off = app.bundleIdentifier.map { blocked.contains($0) } ?? false; lock.unlock()
        if off { return nil }
        return label(pid: app.processIdentifier)
    }

    private static func label(pid: pid_t) -> String? {
        guard let asn, let item, let a = asn(nil, pid)?.takeRetainedValue(),
              let v = item(-2, a, "StatusLabel" as CFString)?.takeRetainedValue() as? [String: Any],
              let l = v["label"] as? String, !l.isEmpty else { return nil }
        return l
    }
}

// MARK: - 图标缓存

final class IconStore: ObservableObject {
    @Published private(set) var images: [String: NSImage] = [:]
    private var mtimes: [String: Date] = [:]
    private let queue = DispatchQueue(label: "qdt.icons", qos: .userInitiated)

    func load(_ apps: [AppInfo]) {
        let need = apps.filter { mtimes[$0.id] != $0.mtime }
        guard !need.isEmpty else { return }
        for a in need { mtimes[a.id] = a.mtime }
        queue.async {
            var batch: [String: NSImage] = [:]
            for (i, a) in need.enumerated() {
                batch[a.id] = Self.render(a.url.path)
                if batch.count >= 30 || i == need.count - 1 {
                    let b = batch
                    batch = [:]
                    DispatchQueue.main.async { self.images.merge(b) { $1 } }
                }
            }
        }
    }

    static func render(_ path: String) -> NSImage {
        let src = NSWorkspace.shared.icon(forFile: (path as NSString).resolvingSymlinksInPath)   // 替身按真身取图标，不带替身的小箭头
        let px = 256
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return src }
        rep.size = NSSize(width: 128, height: 128)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        src.draw(in: NSRect(x: 0, y: 0, width: 128, height: 128), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: NSSize(width: 128, height: 128))
        img.addRepresentation(rep)
        return img
    }

    /// 搜索列表里的小图标（文件、系统设置、App 内容）：先在后台画成图片。系统给的图标要到第一次画出来时才去问系统要，
    /// 放在主线程上画，每个都要等系统回话，打字时一卡一卡的
    static func small(_ src: NSImage, side: CGFloat = 32) -> NSImage {
        let px = Int(side * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return src }
        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        src.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: NSSize(width: side, height: side))
        img.addRepresentation(rep)
        return img
    }
}

// MARK: - App 用得多少：自适应布局按这个排（都只在本机读）

struct AppUse {
    var days = 0          // 最近 30 天里有几天用过
    var minutes = 0.0     // 最近 30 天在前台的总分钟（屏幕使用时间记的，要完全磁盘访问权限）
    var last: Date?       // 最后一次用
    var running = false   // 现在开着（程序坞里有它）
    /// 分数：用的天数最重要，其次是在前台的时间；开着的、最近用过的加一点
    var score: Double {
        var s = Double(days) * 10 + log2(1 + minutes) * 10
        if running { s += 15 }
        if let last {
            let d = -last.timeIntervalSinceNow / 86400
            if d < 1 { s += 10 } else if d < 7 { s += 5 }
        }
        return s
    }
    /// 算常用、摆在外面：一个月里用过两天以上、在前台十分钟以上、或者现在开着；只用过一次的不算
    var often: Bool { days >= 2 || minutes >= 10 || running }
}

enum AppUsage {
    static let window = 30.0 * 86400

    /// 每个 App（按路径）用得多少：聚焦记的每天用过没有 + 屏幕使用时间 + 现在开着没有
    /// running：开着、程序坞里有图标的；agents：开着但只在菜单栏的（AdGuard 这类开机自己开、平时不点开的）
    static func collect(_ list: [AppInfo], running: Set<String>, agents: Set<String>) -> [String: AppUse] {
        let since = Date().addingTimeInterval(-window)
        let screen = screenTime(since: since)
        var out: [String: AppUse] = [:]
        for a in list {
            var u = AppUse()
            let st = a.bundleID.flatMap { screen[$0] }
            // 聚焦：每天第一次打开会记一笔日期（不用权限）。但开机自动打开的也会记，所以只在菜单栏的小工具不看这个
            //（Info.plist 写着只在菜单栏的，或者现在开着却没有程序坞图标的），只看它真正到前台的时间
            if let item = NSMetadataItem(url: a.url.resolvingSymlinksInPath()) {
                let dates = ((item.value(forAttribute: "kMDItemUsedDates") as? [Date]) ?? []).filter { $0 >= since }
                if !(menuBarOnly(a) || a.bundleID.map { agents.contains($0) } ?? false) {
                    u.days = Set(dates.map { Calendar.current.startOfDay(for: $0) }).count
                    u.last = item.value(forAttribute: "kMDItemLastUsedDate") as? Date
                }
            }
            if let st {
                u.minutes = st.minutes
                u.days = max(u.days, st.days)
                if st.last > (u.last ?? .distantPast) { u.last = st.last }
            }
            if let b = a.bundleID { u.running = running.contains(b) }
            out[a.id] = u
        }
        return out
    }

    /// 只在菜单栏、没有程序坞图标的小工具（Info.plist 里写着 LSUIElement / LSBackgroundOnly）
    private static func menuBarOnly(_ a: AppInfo) -> Bool {
        guard let info = Bundle(url: a.url.resolvingSymlinksInPath())?.infoDictionary else { return false }
        func on(_ k: String) -> Bool { (info[k] as? Bool) ?? ((info[k] as? String).map { $0 == "1" || $0.lowercased() == "yes" } ?? false) }
        return on("LSUIElement") || on("LSBackgroundOnly")
    }

    /// 屏幕使用时间：系统记的每个 App 在前台的时间和天数（只算这台电脑的，不算别的设备同步过来的）；没有完全磁盘访问权限就读不到，跳过
    static func screenTime(since: Date) -> [String: (minutes: Double, days: Int, last: Date)] {
        guard ContentPermission.fullDiskOK,
              let db = SQLiteRO(NSHomeDirectory() + "/Library/Application Support/Knowledge/knowledgeC.db") else { return [:] }
        let cond = "o.ZSTREAMNAME = '/app/usage' AND s.ZDEVICEID IS NULL AND o.ZSTARTDATE > \(since.timeIntervalSinceReferenceDate)"
        var out: [String: (minutes: Double, days: Int, last: Date)] = [:]
        db.query("""
            SELECT b, SUM(t), SUM(CASE WHEN t >= 1 THEN 1 ELSE 0 END), MAX(e) FROM (
              SELECT o.ZVALUESTRING b, date(o.ZSTARTDATE + 978307200, 'unixepoch', 'localtime') d,
                     SUM(o.ZENDDATE - o.ZSTARTDATE) t, MAX(o.ZENDDATE) e
              FROM ZOBJECT o LEFT JOIN ZSOURCE s ON o.ZSOURCE = s.Z_PK WHERE \(cond) GROUP BY b, d)
            GROUP BY b
            """) { r in
            if let b = r.text(0) { out[b] = (r.double(1) / 60, Int(r.int(2)), Date(timeIntervalSinceReferenceDate: r.double(3))) }
            return true
        }
        return out
    }
}

// MARK: - 主状态

final class LauncherState: ObservableObject {
    let settings: AppSettings
    let icons = IconStore()
    let drag = DragModel()
    weak var host: Controller?
    weak var searchField: NSTextField?
    weak var titleField: NSTextField?

    @Published var apps: [String: AppInfo] = [:]
    @Published var pages: [[Item]] = [[]]
    var ghosts: [String: Ghost] = [:]

    @Published var geo = Geo()
    @Published var labelInk: Ink?   // 图标名字、页码点、文件夹名的样子：每次打开看一眼背后算出来；nil = 用系统文字颜色
    @Published var currentPage = 0 { didSet { if currentPage != oldValue { host?.pageChanged() } } }
    /// 手指拖着翻页时偏了多少（点）。不经过 SwiftUI：图标层自己用系统图层动画挪（翻页时整屏图标不用每一帧重算）
    var pageDrag: CGFloat = 0
    @Published var query = "" { didSet { if query != oldValue { updateResults(); host?.syncDim() } } }
    @Published private(set) var results: [AppInfo] = []
    @Published var selected: Int?
    @Published var editing = false
    @Published var openFolderID: String? { didSet { if openFolderID != oldValue { host?.syncDim() } } }
    @Published var folderPage = 0
    @Published var folderDrag: CGFloat = 0
    @Published var renaming = false
    let appear = Appear()
    @Published var badges: [String: String] = [:]   // App 路径 → 角标文字
    @Published var fresh: Set<String> = []          // 新装或刚更新、还没打开过的 App（名字前有蓝点）
    var mtimes: [String: Double] = [:]
    @Published var pressedID: String?             // 正按着的图标，变暗
    @Published var folderAnchor = UnitPoint.center // 文件夹从哪里展开

    @Published var composing = false            // 输入法正在拼字
    @Published var searchActive = false         // 搜索框打开了（直接打字、按回车进来）；默认方向键在图标里选
    @Published var clipFold: CGFloat = 0 { didSet { if clipFold != oldValue { host?.syncDim(animated: clipFold == 0) } } }   // 最近拷贝开着时双指上下滑还没滑够：收起了多少（0～1）
    var openedForSearch = false                 // 用 ⌘空格 打开的：Esc 直接关掉
    @Published var clipOpen = false { didSet { if clipOpen != oldValue { host?.syncDim() } } }   // 搜索框下面的「最近拷贝」
    var openedForClips = false                  // 用「最近拷贝」快捷键打开的：Esc、再按一次快捷键 直接关掉
    @Published var clipSelected = 0
    let clips = ClipboardHistory.shared
    @Published var fileHits: [FileHit] = []
    @Published var calcHit: CalcHit?
    @Published var convertHits: [ConvertHit] = []
    @Published var siteHit: URL?
    @Published var commandHits: [SysCommand] = []
    @Published var topRow: SpotRow?             // 最佳匹配：这几个字以前常选的那一条，放最上面
    private var memo: [String: Double] = [:]    // 这次打的字，每一行以前被选过的分量
    @Published var settingHits: [SettingHit] = []
    @Published var defineHit: DefineHit?
    private var defineWork: DispatchWorkItem?
    @Published var contentHits: [SpotKind: [ContentHit]] = [:]
    private var contentWork: DispatchWorkItem?
    @Published var spotSelected = 0
    private var mdQuery: NSMetadataQuery?
    private var mdObservers: [NSObjectProtocol] = []
    private var mdWork: DispatchWorkItem?
    private var mdText = ""

    @Published var draggingID: String?
    @Published var dragFolderID: String?
    @Published var target: DragTarget = .none {
        didSet {   // 停在别的图标上要合成文件夹：拖着的图标变得半透明，看得到底下长出来的玻璃底板
            guard drag.item != nil, !landing else { return }
            let want: Double = { if case .merge = target { return 0.78 } else { return 1 } }()
            if drag.opacity != want { drag.opacity = want }
        }
    }
    var dragItem: Item?
    // 多选：框选（在空白处拖出选框）、⌘ 点选、⌘A；选中的一起拖、一起放进文件夹
    @Published var picked: Set<String> = []
    @Published var marquee: CGRect?            // 正在拉的选框
    private var marqueeBase: Set<String> = []  // 开始拉选框时已经选中的（按住 ⇧ / ⌘ 时在它上面加减）
    @Published var lifted: Set<String> = []    // 正拖着的（包括一起拖的）：网格里先拿掉
    /// 空位占几格：拖着时 1 格；一组松手时撑开成一摞的个数（后面的图标和落下的图标同一个弹簧一起让开）；合进文件夹时 0（空位同时合上）
    @Published var gapSpan = 1
    var dragGroup: [Item] = []                 // 一起拖的，按落下的顺序（按住的那个在最前面）
    var quietInsert = false                    // 落下时图标已经飞到位了：重新出现在网格里时不再弹一下
    @Published var glare: Double = 0           // 启动台背后有多亮（0～1）：白色壁纸、白色窗口多时加一点点暗、玻璃加边
    var grabOffset = CGPoint.zero
    var dragSource = (page: 0, index: 0)
    var editingByDrag = false
    var landing = false
    private var dwellTimer: Timer?
    private var pendingTarget: DragTarget?
    private var edgeTimer: Timer?
    private var edgeDir = 0

    init(settings: AppSettings) { self.settings = settings }

    var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    var pageCount: Int { max(1, pages.count) }

    // MARK: 启动

    func bootstrap() {
        let list = AppScanner.scan()
        if let saved = LayoutStore.load() {
            pages = saved.pages
            ghosts = saved.ghosts
            fresh = saved.fresh
            mtimes = saved.mtimes
        } else {
            pages = firstPages(list)
        }
        applyScan(list, forceSave: true)
    }

    func rescan() {
        DispatchQueue.global(qos: .userInitiated).async {
            let list = AppScanner.scan()
            DispatchQueue.main.async { self.applyScan(list) }
        }
    }

    /// 用最新扫描结果更新排列：不见的记下位置，新装的放回原位或放到最后
    func applyScan(_ list: [AppInfo], forceSave: Bool = false) {
        if draggingID != nil || landing {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.applyScan(list, forceSave: forceSave) }
            return
        }
        var map: [String: AppInfo] = [:]
        for a in list where map[a.id] == nil { map[a.id] = a }
        var ps = pages
        for (p, page) in ps.enumerated() {
            for (i, it) in page.enumerated() {
                switch it {
                case .app(let a):
                    if map[a] == nil { ghosts[a] = Ghost(page: p, index: i, folderID: nil, folderIndex: 0, bundleID: apps[a]?.bundleID ?? ghosts[a]?.bundleID) }
                case .folder(let f):
                    for (j, a) in f.apps.enumerated() where map[a] == nil {
                        ghosts[a] = Ghost(page: p, index: i, folderID: f.id, folderIndex: j, bundleID: apps[a]?.bundleID ?? ghosts[a]?.bundleID)
                    }
                }
            }
        }
        apps = map
        // 新装、更新过的 App 记下来，名字前加蓝点（系统自带的不算，系统升级会全变）
        let firstTime = mtimes.isEmpty
        var marksChanged = false
        for a in list where !a.id.hasPrefix("/System/") {
            let t = a.mtime.timeIntervalSince1970
            if let old = mtimes[a.id] {
                if t > old + 1 { fresh.insert(a.id); marksChanged = true }
            } else if !firstTime {
                fresh.insert(a.id)
                marksChanged = true
            }
            if mtimes[a.id] != t { mtimes[a.id] = t; marksChanged = true }
        }
        let keptFresh = fresh.filter { map[$0] != nil }
        if keptFresh != fresh { fresh = keptFresh; marksChanged = true }
        var present = Set<String>()
        for page in ps { for it in page { if let a = it.appID { present.insert(a) } else if let f = it.folder { present.formUnion(f.apps) } } }
        let newcomers = list.filter { !present.contains($0.id) && map[$0.id] != nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        ps = normalized(ps)
        var added = Set<String>()
        for a in newcomers where !added.contains(a.id) {
            added.insert(a.id)
            var g = ghosts.removeValue(forKey: a.id)
            if g == nil, let b = a.bundleID, let k = ghosts.first(where: { $0.value.bundleID == b })?.key {
                g = ghosts.removeValue(forKey: k)
            }
            if let g, let fid = g.folderID, let loc = locate("folder:" + fid, in: ps), case .folder(var f) = ps[loc.page][loc.index] {
                f.apps.insert(a.id, at: min(g.folderIndex, f.apps.count))
                ps[loc.page][loc.index] = .folder(f)
            } else if let g, g.page < ps.count {
                ps[g.page].insert(.app(a.id), at: min(g.index, ps[g.page].count))
            } else {
                if (ps.last?.count ?? 0) >= geo.perPage { ps.append([]) }
                if ps.isEmpty { ps = [[]] }
                ps[ps.count - 1].append(.app(a.id))
            }
        }
        if ghosts.count > 500 { for k in ghosts.keys.prefix(ghosts.count - 500) { ghosts[k] = nil } }
        ps = normalized(ps)
        if ps != pages || forceSave || marksChanged {
            pages = ps
            save()
        }
        currentPage = min(currentPage, pages.count - 1)
        icons.load(list)
        if searching { updateResults() }
    }

    func save() {
        LayoutStore.save(pages: pages, ghosts: ghosts, fresh: fresh, mtimes: mtimes)
        autoBackup()
    }

    // MARK: 备份：排列 + 设置（代替系统的开关、快捷键、搜索开关、搜索时不显示的 App、登录时打开、菜单栏……）
    // 自动每天一份（留最近 10 天），排列或设置一变就更新当天这份；也能手动备份到任何地方；恢复时按 App 的身份认，还没装的装好后回原位

    static var backupDir: URL { Store.dir.appendingPathComponent(".layout_backups") }
    private static let dayFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()

    /// 当天的自动备份：排列或设置一变就更新当天这份；旧的只留最近 10 天
    func autoBackup() {
        let fm = FileManager.default, dir = Self.backupDir
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? exportLayout(to: dir.appendingPathComponent("auto-\(Self.dayFormat.string(from: Date())).json"))
        let autos = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("auto-") && $0.hasSuffix(".json") }.sorted()
        for name in autos.dropLast(10) { try? fm.removeItem(at: dir.appendingPathComponent(name)) }
    }

    /// 写一份备份：每个 App 记路径、身份（Bundle ID）和名字，换电脑、App 挪了位置也认得出来；设置一起写进去
    func exportLayout(to url: URL) throws {
        func app(_ id: String) -> [String: Any] {
            var d: [String: Any] = ["path": (id as NSString).abbreviatingWithTildeInPath]
            if let a = apps[id] {
                d["name"] = a.name
                if let b = a.bundleID { d["bundle"] = b }
            } else if let b = ghosts[id]?.bundleID {
                d["bundle"] = b
            }
            return d
        }
        let raw: [[[String: Any]]] = pages.map { page in
            page.map { item -> [String: Any] in
                switch item {
                case .app(let a): return ["app": app(a)]
                case .folder(let f): return ["folder": f.name, "apps": f.apps.map(app)]
                }
            }
        }
        let obj: [String: Any] = ["format": "launchpad-plus-layout", "version": 2,
                                  "created": ISO8601DateFormatter().string(from: Date()), "pages": raw, "settings": Self.backupSettings()]
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }

    /// 从备份恢复排列和设置。先把现在的存进备份文件夹；还没装的 App 记成「回来后放回原位」；老备份（只有排列）设置不动
    func importLayout(from url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["format"] as? String == "launchpad-plus-layout",
              let raw = obj["pages"] as? [[[String: Any]]] else { return false }
        let list = AppScanner.scan()
        var byPath = Set<String>(), byBundle: [String: String] = [:]
        for a in list {
            byPath.insert(a.id)
            if let b = a.bundleID, byBundle[b] == nil { byBundle[b] = a.id }
        }
        func path(_ a: [String: Any]) -> String? { (a["path"] as? String).map { ($0 as NSString).expandingTildeInPath } }
        func resolve(_ a: [String: Any]) -> String? {
            if let p = path(a), byPath.contains(p) { return p }
            if let b = a["bundle"] as? String, let id = byBundle[b] { return id }
            return nil
        }
        var used = Set<String>()
        var newGhosts: [String: Ghost] = [:]
        var ps: [[Item]] = []
        for (p, page) in raw.enumerated() {
            var items: [Item] = []
            for d in page {
                if let a = d["app"] as? [String: Any] {
                    if let id = resolve(a), !used.contains(id) { used.insert(id); items.append(.app(id)) }
                    else if let key = path(a) {
                        newGhosts[key] = Ghost(page: p, index: items.count, folderID: nil, folderIndex: 0, bundleID: a["bundle"] as? String)
                    }
                } else if let name = d["folder"] as? String, let arr = d["apps"] as? [[String: Any]] {
                    let fid = UUID().uuidString
                    var ids: [String] = []
                    for (j, a) in arr.enumerated() {
                        if let id = resolve(a), !used.contains(id) { used.insert(id); ids.append(id) }
                        else if let key = path(a) {
                            newGhosts[key] = Ghost(page: p, index: items.count, folderID: fid, folderIndex: j, bundleID: a["bundle"] as? String)
                        }
                    }
                    if !ids.isEmpty { items.append(.folder(Folder(id: fid, name: name, apps: ids))) }
                }
            }
            ps.append(items)
        }
        keepPrevious()
        pages = ps
        ghosts = newGhosts
        currentPage = 0
        applyScan(list, forceSave: true)
        if let s = obj["settings"] as? [String: Any] { Self.restoreSettings(s) }
        return true
    }

    /// 只是程序自己记的状态（问过没有、接管过没有），不跟着备份走
    private static let internalKeys: Set<String> = ["didTakeOver", "askedPermissions", "askedLogin", "guideDismissed"]

    /// 设置里所有由人决定的项；新加的设置自动跟着备份。没有身份的 App 路径写成 ~ 开头，换电脑也对得上
    static func backupSettings() -> [String: Any] {
        guard let d = try? JSONEncoder().encode(AppSettings.shared.data),
              var obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        for k in internalKeys { obj[k] = nil }
        obj["searchHiddenApps"] = AppSettings.shared.data.searchHiddenApps.map { $0.hasPrefix("/") ? ($0 as NSString).abbreviatingWithTildeInPath : $0 }
        obj["openAtLogin"] = LoginItem.isOn   // 登录时打开记在系统里，单独存
        return obj
    }

    /// 备份里有的项换成备份的，没有的（老备份、以后新加的）保持现在的；改完马上生效
    static func restoreSettings(_ s: [String: Any]) {
        guard let d = try? JSONEncoder().encode(AppSettings.shared.data),
              var cur = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        for (k, v) in s where !internalKeys.contains(k) && k != "openAtLogin" { cur[k] = v }
        if let hidden = cur["searchHiddenApps"] as? [String] {
            cur["searchHiddenApps"] = hidden.map { $0.hasPrefix("~") ? ($0 as NSString).expandingTildeInPath : $0 }
        }
        guard let nd = try? JSONSerialization.data(withJSONObject: cur),
              let v = try? JSONDecoder().decode(SettingsData.self, from: nd) else { return }
        AppSettings.shared.data = v
        if let login = s["openAtLogin"] as? Bool, login != LoginItem.isOn { LoginItem.set(login) }
    }

    /// 角标：问每个开着的 App 要等系统回话，在后台问，问完回主线程换上（打开启动台、开着时每 2 秒一次）
    private static let badgeQueue = DispatchQueue(label: "qdt.badges", qos: .userInitiated)
    private var badgeBusy = false
    func refreshBadges() {
        guard !badgeBusy else { return }
        badgeBusy = true
        var byBundle: [String: [String]] = [:]
        for a in apps.values { if let b = a.bundleID { byBundle[b, default: []].append(a.id) } }
        let ids = Set(apps.keys)
        Self.badgeQueue.async { [weak self] in
            var out: [String: String] = [:]
            Badges.reloadNotificationPrefs()
            for ra in NSWorkspace.shared.runningApplications where ra.activationPolicy == .regular {
                guard let label = Badges.label(for: ra) else { continue }
                if let p = ra.bundleURL?.path, ids.contains(p) { out[p] = label }
                else if let b = ra.bundleIdentifier { for id in byBundle[b] ?? [] { out[id] = label } }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.badgeBusy = false
                if out != self.badges { self.badges = out }
            }
        }
    }

    /// 图标右上角的红色数字；文件夹显示里面的合计
    func badge(for item: Item) -> String? {
        switch item {
        case .app(let a): return badges[a]
        case .folder(let f):
            let sum = f.apps.compactMap { badges[$0].flatMap { Int($0) } }.reduce(0, +)
            return sum > 0 ? "\(sum)" : nil
        }
    }
    func isFresh(_ item: Item) -> Bool {
        if case .app(let a) = item { return fresh.contains(a) }
        return false
    }

    /// 整理：去掉不存在的、重复的；文件夹只剩 1 个就拆掉；每页放不下就往后挤；去掉空页
    func normalized(_ input: [[Item]]) -> [[Item]] {
        var seen = Set<String>()
        var ps: [[Item]] = input.map { page in
            page.compactMap { item -> Item? in
                switch item {
                case .app(let a):
                    guard apps[a] != nil, !seen.contains(a) else { return nil }
                    seen.insert(a)
                    return item
                case .folder(var f):
                    f.apps = f.apps.filter { a in
                        guard apps[a] != nil, !seen.contains(a) else { return false }
                        seen.insert(a)
                        return true
                    }
                    if f.apps.isEmpty { return nil }
                    if f.apps.count == 1 { return .app(f.apps[0]) }
                    return .folder(f)
                }
            }
        }
        let per = geo.perPage
        var i = 0
        while i < ps.count {
            if ps[i].count > per {
                let extra = Array(ps[i][per...])
                ps[i].removeSubrange(per...)
                if i + 1 < ps.count { ps[i + 1].insert(contentsOf: extra, at: 0) } else { ps.append(extra) }
            }
            i += 1
        }
        ps.removeAll { $0.isEmpty }
        if ps.isEmpty { ps = [[]] }
        return ps
    }

    /// 默认布局的「其他工具」文件夹除了系统「实用工具」，还收这些小工具类的系统 App（按身份认，换语言也对）；越靠后越先被挤到外面
    static let otherFolderExtras = [
        "com.apple.exposelauncher", "com.apple.backup.launcher", "com.apple.FontBook", "com.apple.Image_Capture",
        "com.apple.Dictionary", "com.apple.Stickies", "com.apple.calculator", "com.apple.Automator",
        "com.apple.QuickTimePlayerX", "com.apple.Preview", "com.apple.PhotoBooth", "com.apple.Chess",
        "com.apple.stocks", "com.apple.weather", "com.apple.helpviewer", "com.apple.Passwords",
        "com.apple.findmy", "com.apple.freeform", "com.apple.AddressBook",
    ]

    /// 默认布局（给新电脑、新用户：不看使用记录）：只建一个「其他工具」文件夹，放搜索里屏蔽的 App、实用工具和小工具，最多一页（放不下的小工具留外面）；
    /// 终端、快捷指令、常用的系统 App 和所有第三方 App 都摆在外面：系统自带的在前，各自按名称
    func defaultPages(_ list: [AppInfo]) -> [[Item]] {
        let sorted = list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // 搜索里屏蔽的 App（设置 → 搜索 →「搜索时不显示这些 App」）= 不喜欢的：一定放进文件夹，先占位置，剩下的位置再给实用工具和小工具
        let hidden = sorted.filter { HiddenApps.isHidden($0) }
        let util = sorted.filter { $0.id.hasPrefix("/System/Applications/Utilities/") && $0.bundleID != "com.apple.Terminal" }
        let extras = Self.otherFolderExtras.compactMap { b in sorted.first { $0.bundleID == b } }
        let inFolder = Set(hidden.map { $0.id } + (util + extras).prefix(max(0, geo.perPage - hidden.count)).map { $0.id })
        let rest = sorted.filter { !inFolder.contains($0.id) }
        func apple(_ a: AppInfo) -> Bool { a.id.hasPrefix("/System/") || (a.bundleID?.hasPrefix("com.apple.") ?? false) }
        var items: [Item] = []
        if !inFolder.isEmpty {
            items.append(.folder(Folder(id: UUID().uuidString, name: L("其他工具", "Other Tools", "Otras herramientas", "أدوات أخرى"), apps: sorted.filter { inFolder.contains($0.id) }.map { $0.id })))
        }
        items += (rest.filter(apple) + rest.filter { !apple($0) }).map { .app($0.id) }
        return [items]
    }

    /// 「其他」「其他工具」文件夹的各种叫法：自适应布局时拆开重建，别的文件夹原样保留
    static let otherFolderNames: Set<String> = ["其他", "其他工具", "Other", "Other Tools", "Otros", "Otras herramientas", "أخرى", "أدوات أخرى"]

    /// 常用的不到这么多个，就算使用记录太少（新电脑、刚装的系统），不按使用情况排
    static let minUsedApps = 3

    /// 第一次打开（没有排列文件）：电脑用了一阵、读得到使用记录就用自适应布局，新电脑用默认布局
    func firstPages(_ list: [AppInfo]) -> [[Item]] {
        let r = usagePages(list)
        return r.shown >= Self.minUsedApps ? r.pages : defaultPages(list)
    }

    /// 自适应布局（给用了一阵的电脑、老用户）：第一个是「其他」文件夹（不怎么用的），后面按用得多少排（最常用的在最前面），最多两页；
    /// 两页放不下的、最近一个月几乎没用过的、搜索里屏蔽的（不喜欢的）都进「其他」。
    /// 自己建的文件夹原样保留（里面搜索里屏蔽的拿出来放进「其他」），按里面最常用的那个排位置
    func usagePages(_ list: [AppInfo]) -> (pages: [[Item]], shown: Int, folded: Int) {
        let live = NSWorkspace.shared.runningApplications
        let use = AppUsage.collect(list, running: Set(live.filter { $0.activationPolicy == .regular }.compactMap { $0.bundleIdentifier }),
                                   agents: Set(live.filter { $0.activationPolicy != .regular }.compactMap { $0.bundleIdentifier }))
        let names = Dictionary(list.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        func score(_ id: String) -> Double { use[id]?.score ?? 0 }
        func byScore(_ a: String, _ b: String) -> Bool {
            let sa = score(a), sb = score(b)
            if sa != sb { return sa > sb }
            return (names[a] ?? a).localizedStandardCompare(names[b] ?? b) == .orderedAscending
        }
        // 搜索里屏蔽的 App = 不喜欢的：不管用得多少都进「其他」
        let hidden = Set(list.filter { HiddenApps.isHidden($0) }.map { $0.id })
        // 自己建的文件夹（不是「其他」）留着
        var keep: [Folder] = []
        for page in pages {
            for item in page {
                guard var f = item.folder, !Self.otherFolderNames.contains(f.name) else { continue }
                f.apps.removeAll { hidden.contains($0) }
                if !f.apps.isEmpty { keep.append(f) }
            }
        }
        let inKept = Set(keep.flatMap { $0.apps })
        let loose = list.map { $0.id }.filter { !inKept.contains($0) }
        func outside(_ id: String) -> Bool { !hidden.contains(id) && (use[id]?.often == true || fresh.contains(id)) }
        var shown = loose.filter(outside).sorted(by: byScore)
        var folded = loose.filter { !outside($0) }
        // 最多两页：第一格给「其他」，自己的文件夹也各占一格
        let slots = max(0, 2 * geo.perPage - 1 - keep.count)
        if shown.count > slots {
            folded += shown[slots...]
            shown = Array(shown.prefix(slots))
        }
        folded.sort { a, b in hidden.contains(a) != hidden.contains(b) ? !hidden.contains(a) : byScore(a, b) }   // 屏蔽的放在「其他」最后
        // 自己的文件夹按里面最常用的那个，插进常用 App 里
        var units: [(Double, Item)] = shown.map { (score($0), .app($0)) }
        for f in keep { units.append((f.apps.map(score).max() ?? 0, .folder(f))) }
        units.sort { $0.0 > $1.0 }   // 稳定排序：分数一样时保持上面按名字排好的顺序
        var items: [Item] = []
        if !folded.isEmpty {
            items.append(.folder(Folder(id: UUID().uuidString, name: L("其他", "Other", "Otros", "أخرى"), apps: folded)))
        }
        items += units.map { $0.1 }
        let per = geo.perPage
        let ps = stride(from: 0, to: items.count, by: per).map { Array(items[$0..<min($0 + per, items.count)]) }
        return (ps.isEmpty ? [[]] : ps, shown.count, folded.count)
    }

    /// 换默认布局、从备份恢复之前，把现在的排列存进备份文件夹（留最近 5 份），在「从备份恢复」里就能找回
    private func keepPrevious() {
        save()
        let fm = FileManager.default, dir = Self.backupDir
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"
        try? exportLayout(to: dir.appendingPathComponent("before-\(f.string(from: Date())).json"))
        let olds = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("before-") && $0.hasSuffix(".json") }.sorted()
        for name in olds.dropLast(5) { try? fm.removeItem(at: dir.appendingPathComponent(name)) }
        try? fm.removeItem(at: Store.dir.appendingPathComponent(".layout_prev.json"))   // 旧版留下的，不再用
    }

    /// 设置里的「默认布局」：排回新电脑的样子（排之前先存一份备份）
    func resetToDefault() {
        let list = AppScanner.scan()
        apply(defaultPages(list), list)
    }

    /// 设置里的「自适应布局」：先算好（确认框里要说排完外面几个、「其他」里几个），点了确认再用 apply 换上
    func usagePlan() -> (list: [AppInfo], pages: [[Item]], shown: Int, folded: Int) {
        let list = AppScanner.scan()
        let r = usagePages(list)
        return (list, r.pages, r.shown, r.folded)
    }

    /// 换上新的排列：先把现在的存一份备份
    func apply(_ newPages: [[Item]], _ list: [AppInfo]) {
        keepPrevious()
        pages = newPages
        ghosts = [:]
        currentPage = 0
        applyScan(list, forceSave: true)
    }

    func relayout() {
        let ps = normalized(pages)
        if ps != pages { pages = ps; save() }
        currentPage = min(currentPage, pages.count - 1)
    }

    // MARK: 查找

    struct Loc { let page: Int; let index: Int }

    func locate(_ id: String, in ps: [[Item]]) -> Loc? {
        for (p, page) in ps.enumerated() {
            if let i = page.firstIndex(where: { $0.id == id }) { return Loc(page: p, index: i) }
        }
        return nil
    }
    /// 某个 App 或文件夹在哪一页（App 在文件夹里也算）
    func pageOf(_ id: String) -> Int? {
        for (p, page) in pages.enumerated() {
            for it in page { if it.id == id || (it.folder?.apps.contains(id) ?? false) { return p } }
        }
        return nil
    }
    func findFolder(_ fid: String) -> Folder? {
        for page in pages { for it in page { if let f = it.folder, f.id == fid { return f } } }
        return nil
    }
    var openFolder: Folder? { openFolderID.flatMap { findFolder($0) } }
    var folderGeo: FolderGeo { geo.folder(count: openFolder?.apps.count ?? 1) }

    func name(of item: Item) -> String {
        switch item {
        case .app(let a): return apps[a]?.name ?? ((a as NSString).lastPathComponent as NSString).deletingPathExtension
        case .folder(let f): return f.name
        }
    }
    func isDeletable(_ item: Item) -> Bool {
        if case .app(let a) = item { return apps[a]?.deletable ?? false }
        return false
    }

    // MARK: 显示用的图标位置

    var tiles: [Tile] {
        let per = geo.perPage, W = geo.W
        var out: [Tile] = []
        for p in pages.indices {
            let list = pages[p].filter { !lifted.contains($0.id) && $0.id != draggingID }
            let gap = gapIndex(page: p, count: list.count)
            for (i, item) in list.enumerated() {
                let slot = (gap != nil && i >= gap!) ? i + gapSpan : i
                var t: Tile
                if slot < per {
                    var c = geo.center(slot); c.x += CGFloat(p) * W
                    t = Tile(id: item.id, item: item, center: c)
                } else {
                    var c = geo.center(slot - per); c.x += CGFloat(p + 1) * W
                    t = Tile(id: item.id, item: item, center: c, hidden: true)
                }
                if case .merge(let mp, let mi, _, _) = target, mp == p, mi == i { t.merge = true }
                if draggingID == nil, openFolderID == nil, p == currentPage, selected == i { t.selected = true }
                if draggingID == nil, openFolderID == nil, picked.contains(item.id) { t.picked = true }
                out.append(t)
            }
            if let g = gap, let d = draggingID, g < per {
                var c = geo.center(g); c.x += CGFloat(p) * W
                out.append(Tile(id: d, item: dragItem ?? .app(d), center: c, hidden: true))
            }
        }
        return out
    }

    private func gapIndex(page p: Int, count: Int) -> Int? {
        switch target {
        case .gap(let gp, let gi) where gp == p: return min(gi, count)
        case .merge(let mp, _, _, let g) where mp == p: return g.map { min($0, count) }
        default: return nil
        }
    }

    var folderTiles: [Tile] {
        guard let f = openFolder else { return [] }
        let fg = folderGeo
        let list = f.apps.filter { !lifted.contains($0) && $0 != draggingID }
        var gap: Int?
        if case .folderGap(let gi) = target, dragFolderID == f.id { gap = min(gi, list.count) }
        var out: [Tile] = []
        for (i, a) in list.enumerated() {
            let slot = (gap != nil && i >= gap!) ? i + gapSpan : i
            var t = Tile(id: a, item: .app(a), center: fg.center(slot))
            if draggingID == nil, selected == i { t.selected = true }
            if draggingID == nil, picked.contains(a) { t.picked = true }
            out.append(t)
        }
        if let g = gap, let d = draggingID { out.append(Tile(id: d, item: .app(d), center: fg.center(g), hidden: true)) }
        return out
    }

    // MARK: 点到了什么

    func itemHit(_ p: CGPoint) -> Hit? {
        let per = geo.perPage
        guard pages.indices.contains(currentPage) else { return nil }
        for (i, item) in pages[currentPage].enumerated() where i < per {
            if geo.hitRect(geo.center(i)).contains(p) { return .item(page: currentPage, index: i, item: item) }
        }
        return nil
    }

    func badgeHit(_ p: CGPoint) -> String? {
        guard editing, openFolderID == nil, pages.indices.contains(currentPage) else { return nil }
        let s = geo.iconSize
        for (i, item) in pages[currentPage].enumerated() where i < geo.perPage {
            guard case .app(let a) = item, apps[a]?.deletable == true else { continue }
            let c = geo.center(i)
            if hypot(p.x - (c.x - s * 0.36), p.y - (c.y - s * 0.36)) < 14 { return a }
        }
        return nil
    }

    private func folderLocal(_ p: CGPoint) -> CGPoint {
        let fg = folderGeo
        return CGPoint(x: p.x - fg.panel.minX + CGFloat(folderPage) * fg.panel.width, y: p.y - fg.panel.minY)
    }

    func folderHit(_ p: CGPoint) -> Hit? {
        guard let f = openFolder else { return nil }
        let fg = folderGeo, lp = folderLocal(p)
        let start = folderPage * fg.perPage
        guard start < f.apps.count else { return nil }
        for i in start..<min(f.apps.count, start + fg.perPage) {
            if geo.hitRect(fg.center(i), icon: fg.iconSize).contains(lp) {
                return .folderItem(folderID: f.id, index: i, appID: f.apps[i])
            }
        }
        return nil
    }

    func folderBadgeHit(_ p: CGPoint) -> String? {
        guard editing, let f = openFolder else { return nil }
        let fg = folderGeo, lp = folderLocal(p), s = fg.iconSize
        let start = folderPage * fg.perPage
        guard start < f.apps.count else { return nil }
        for i in start..<min(f.apps.count, start + fg.perPage) where apps[f.apps[i]]?.deletable == true {
            let c = fg.center(i)
            if hypot(lp.x - (c.x - s * 0.36), lp.y - (c.y - s * 0.36)) < 14 { return f.apps[i] }
        }
        return nil
    }

    func dotHit(_ p: CGPoint) -> Int? {
        let n = pageCount
        guard n > 1 else { return nil }
        return geo.dotCenters(n).firstIndex { abs($0.x - p.x) < 9 && abs($0.y - p.y) < 12 }
    }
    func folderDotHit(_ p: CGPoint) -> Int? {
        let fg = folderGeo
        guard fg.pages > 1 else { return nil }
        return geo.dotCenters(fg.pages, y: fg.panel.maxY - 16, midX: fg.panel.midX).firstIndex { abs($0.x - p.x) < 9 && abs($0.y - p.y) < 12 }
    }

    // MARK: 翻页

    /// 文件夹里翻页、拖着图标碰边翻页时 SwiftUI 用的弹簧（启动台本身翻页由图标层的系统动画做）
    private var pageSpring: Animation {
        SystemLook.reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.38, dampingFraction: 0.84)
    }

    /// 翻到第 n 页：图标层用弹簧滑过去，带上手指松开时的速度（点 / 秒）
    func goToPage(_ n: Int, velocity: CGFloat = 0) {
        let p = max(0, min(pageCount - 1, n))
        pageDrag = 0
        if p != currentPage { currentPage = p }   // 换页：currentPage 那边会通知图标层滑过去
        host?.pageSettle(velocity: velocity)
    }
    /// 手指拖着：页面跟着走；第一页往右、最后一页往左拖时像橡皮筋，越拉越沉
    func setPageDrag(_ x: CGFloat) {
        let p = currentPage, last = pageCount - 1
        pageDrag = ((p == 0 && x > 0) || (p >= last && x < 0)) ? Self.rubber(x, geo.W) : x
        host?.pageFollow()
    }
    /// 拉过头时的橡皮筋（和系统的一样：拉得越远越拉不动）
    static func rubber(_ x: CGFloat, _ dim: CGFloat) -> CGFloat {
        let d = max(dim, 1)
        return (1 - 1 / (abs(x) * 0.55 / d + 1)) * d * (x < 0 ? -1 : 1)
    }
    func snapPage(velocity v: CGFloat) {
        var p = currentPage
        let thr = geo.W * 0.07
        if pageDrag < -thr || v < -350 { p += 1 } else if pageDrag > thr || v > 350 { p -= 1 }
        goToPage(p, velocity: v)
    }
    func goToFolderPage(_ n: Int) {
        let p = max(0, min(folderGeo.pages - 1, n))
        withAnimation(pageSpring) { folderPage = p; folderDrag = 0 }
    }
    func setFolderDrag(_ x: CGFloat) {
        let last = folderGeo.pages - 1
        folderDrag = ((folderPage == 0 && x > 0) || (folderPage >= last && x < 0)) ? Self.rubber(x, folderGeo.panel.width) : x
    }
    func snapFolderPage(velocity v: CGFloat) {
        var p = folderPage
        let thr = folderGeo.panel.width * 0.12
        if folderDrag < -thr || v < -600 { p += 1 } else if folderDrag > thr || v > 600 { p -= 1 }
        goToFolderPage(p)
    }

    // MARK: 搜索、选择、打开

    func updateResults() {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        spotSelected = 0
        if !q.isEmpty && clipOpen { clipOpen = false }
        let f = searchFold(q)   // App 名字、用途词不分大小写和重音（文件、网页、词典还是用原样打的字）
        memo = q.isEmpty ? [:] : SearchMemory.shared.weights(f)
        scheduleFileSearch(q)
        updateExtras(q)
        scheduleContentSearch()
        if q.isEmpty {
            results = []
            topRow = nil
            return
        }
        var scored: [(Int, AppInfo)] = []
        let hidden = Set(AppSettings.shared.data.searchHiddenApps)
        let guess = Fuzzy.worth(f)
        for a in apps.values where !HiddenApps.isHidden(a, in: hidden) {   // 设置里屏蔽的 App 不出现
            var s: Int?
            if a.lname.hasPrefix(f) { s = 0 }
            else if a.fileName.hasPrefix(f) { s = 1 }
            else if a.lname.contains(f) || a.fileName.contains(f) { s = 2 }
            else if a.initials.hasPrefix(f) { s = 3 }
            else if a.pinyin.hasPrefix(f) { s = 4 }
            else if a.pinyin.contains(f) || a.initials.contains(f) { s = 5 }
            // 按用途：搜「浏览器」「远程」「聊天」……
            else if a.tags.contains(where: { $0.hasPrefix(f) }) || a.tagPinyin.contains(where: { $0.hasPrefix(f) }) { s = 6 }
            else if f.count >= 2, a.tags.contains(where: { t in   // 中文用途词：包含就算（英文词只认开头，免得乱配）
                t.count >= 2 && t.unicodeScalars.contains { $0.value > 0x7f } && (t.contains(f) || f.contains(t))
            }) { s = 7 }
            // 打错字：chorme → Chrome，排在所有对得上的后面
            else if guess && Fuzzy.near(f, a) { s = 8 }
            if let s { scored.append((s, a)) }
        }
        // 以前这几个字常选的排最前（分量大的在前），其余照对得上的程度、名字排
        let w = memo
        scored.sort {
            let wa = w["a:" + $0.1.id] ?? 0, wb = w["a:" + $1.1.id] ?? 0
            if wa != wb { return wa > wb }
            return $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.name.localizedStandardCompare($1.1.name) == .orderedAscending
        }
        results = scored.map { $0.1 }
        // 最佳匹配：App、系统设置、系统命令里以前选得最多的那一条
        var best: (Double, SpotRow)?
        let cands = (results.first.map { [SpotRow.app($0)] } ?? []) + (settingHits.first.map { [SpotRow.setting($0)] } ?? [])
            + commandHits.map { SpotRow.command($0) }
        for r in cands { if let v = w[r.id], v > (best?.0 ?? 0) { best = (v, r) } }
        topRow = best?.1
        selected = nil
        if !picked.isEmpty { picked = [] }
        if openFolderID != nil { finishRename(); openFolderID = nil }
        editing = false
    }

    func moveSelection(_ dx: Int, _ dy: Int) {
        if openFolderID != nil {
            let fg = folderGeo
            let total = openFolder?.apps.count ?? 0
            guard total > 0 else { return }
            guard let sel = selected else { selected = min(total - 1, folderPage * fg.perPage); return }
            let n = sel + dx + dy * fg.cols
            guard n >= 0, n < total else { return }
            selected = n
            let pg = n / fg.perPage
            if pg != folderPage { goToFolderPage(pg) }
            return
        }
        guard pages.indices.contains(currentPage) else { return }
        let count = pages[currentPage].count
        guard let sel = selected else { if count > 0 { selected = 0 }; return }
        let n = sel + dx + dy * geo.cols
        if n < 0 {
            if dx != 0, currentPage > 0 { goToPage(currentPage - 1); selected = max(0, pages[currentPage].count - 1) }
            return
        }
        if n >= count {
            if dx != 0, currentPage < pages.count - 1 { goToPage(currentPage + 1); selected = 0 }
            return
        }
        selected = n
    }

    /// 方向键选中的 App（启动台或文件夹里）；选中的是文件夹、或没选中就是 nil
    var selectedAppURL: URL? {
        guard let i = selected else { return nil }
        if let f = openFolder { return f.apps.indices.contains(i) ? apps[f.apps[i]]?.url : nil }
        guard pages.indices.contains(currentPage), pages[currentPage].indices.contains(i),
              case .app(let id) = pages[currentPage][i] else { return nil }
        return apps[id]?.url
    }

    func activateSelected() {
        if searching { spotActivate(); return }
        if let f = openFolder {
            if let i = selected, f.apps.indices.contains(i) { launch(f.apps[i]) }
            return
        }
        if let i = selected, pages.indices.contains(currentPage), pages[currentPage].indices.contains(i) {
            activate(pages[currentPage][i])
        }
    }

    func activate(_ item: Item) {
        switch item {
        case .app(let a): launch(a)
        case .folder(let f): openFolder(f.id)
        }
    }

    func launch(_ id: String) {
        guard let a = apps[id] else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if fresh.remove(id) != nil { save() }
        NSWorkspace.shared.openApplication(at: a.url, configuration: cfg) { _, err in
            if let err { Store.log("打开失败 \(a.name)：\(err.localizedDescription)") }
        }
        host?.hide(.launch, deactivate: false)
    }

    func setEditing(_ on: Bool) {
        if !on { editingByDrag = false }
        guard editing != on else { return }
        withAnimation(.easeInOut(duration: 0.15)) { editing = on }
    }

    // MARK: 文件夹

    func openFolder(_ fid: String) {
        if let loc = locate("folder:" + fid, in: pages), loc.page == currentPage {
            let c = geo.center(loc.index)
            folderAnchor = UnitPoint(x: c.x / geo.W, y: c.y / geo.H)
        } else {
            folderAnchor = .center
        }
        selected = nil
        picked = []   // 选中的只在同一层里算：进出文件夹就清掉
        folderPage = 0
        folderDrag = 0
        // 展开：从文件夹图标的位置弹出来，带一点点回弹（关的时候不弹，干脆收回去）
        withAnimation(SystemLook.reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.76)) { openFolderID = fid }
    }
    func closeFolder() {
        finishRename()
        selected = nil
        picked = []
        withAnimation(SystemLook.reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.28, dampingFraction: 0.9)) { openFolderID = nil; folderDrag = 0 }
    }
    func startRename() { if openFolderID != nil { renaming = true } }
    func finishRename() {
        guard renaming else { return }
        if let t = titleField?.stringValue { renameOpenFolder(t) }
        renaming = false
        refocusSearch()
    }
    func cancelRename() { renaming = false; refocusSearch() }
    func renameOpenFolder(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let fid = openFolderID, let loc = locate("folder:" + fid, in: pages),
              case .folder(var f) = pages[loc.page][loc.index], f.name != t else { return }
        f.name = t
        pages[loc.page][loc.index] = .folder(f)
        save()
    }
    func refocusSearch() {
        DispatchQueue.main.async {
            if let f = self.searchField, let w = f.window { w.makeFirstResponder(f) }
        }
    }
    func dissolve(_ fid: String) {
        guard let loc = locate("folder:" + fid, in: pages), case .folder(let f) = pages[loc.page][loc.index] else { return }
        var ps = pages
        ps[loc.page].replaceSubrange(loc.index...loc.index, with: f.apps.map { Item.app($0) })
        withAnimation(.easeInOut(duration: 0.2)) { pages = normalized(ps) }
        save()
    }

    // MARK: 拖动排列

    /// 开始拖：others = 一起拖的（框选、⌘ 点选的其他图标），从各自的位置飞过来叠在按住的这个下面
    func beginDrag(item: Item, folderID: String?, page: Int, index: Int, at p: CGPoint, with others: [Item] = []) {
        var c: CGPoint
        if folderID != nil {
            let fg = folderGeo, lc = fg.center(index)
            c = CGPoint(x: fg.panel.minX + lc.x - CGFloat(folderPage) * fg.panel.width, y: fg.panel.minY + lc.y)
            drag.iconSize = fg.iconSize
            drag.labelWidth = fg.cell.width - 8
        } else {
            c = geo.center(index)
            drag.iconSize = geo.iconSize
            drag.labelWidth = geo.labelWidth
        }
        let ids = Set([item.id] + others.map(\.id))
        // 空位放在按住的这个原来的位置；一起拖的都拿掉以后，它前面还剩几个
        var at = index
        if let fid = folderID, let f = findFolder(fid) {
            at = f.apps.prefix(index).filter { !ids.contains($0) }.count
        } else if pages.indices.contains(page) {
            at = pages[page].prefix(index).filter { !ids.contains($0.id) }.count
        }
        grabOffset = CGPoint(x: c.x - p.x, y: c.y - p.y)
        pressedID = nil
        dragSource = (page, index)
        dragItem = item
        dragGroup = [item] + others
        dragFolderID = folderID
        selected = nil
        drag.extras = others
        drag.poses = others.map { GhostPose(start: iconCenter($0.id) ?? c) }
        drag.gather = 0
        drag.item = item
        drag.location = c
        drag.scale = 1
        drag.opacity = 1
        drag.labelOpacity = 1
        // 拿起来：像 iPhone 那样带一点弹性地浮起放大，名字淡出
        withAnimation(SystemLook.reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 0.72)) { drag.scale = 1.12 }
        withAnimation(.easeOut(duration: 0.14)) { drag.labelOpacity = 0 }
        // 一起拖的从网格里拿掉，剩下的弹簧补位；它们的替身同时从原位飞到鼠标下面叠成一摞。
        // 「拖的是哪个」「拿掉哪些」「空位在哪」放在同一个弹簧里一起变：分开变的话第一帧后面的图标会先瞬移一格再补位
        let spring = dropSpring
        withAnimation(others.isEmpty ? nil : spring) {
            draggingID = item.id
            lifted = ids
            target = folderID == nil ? .gap(page: page, index: at) : .folderGap(at)
        }
        if !others.isEmpty { withAnimation(spring) { drag.gather = 1 } }
        if !editing { editingByDrag = true; withAnimation(.easeInOut(duration: 0.15)) { editing = true } }
    }

    /// 某个图标现在在屏幕上的中心（窗口坐标）；不在这一页、这一层就是 nil
    func iconCenter(_ id: String) -> CGPoint? {
        if let f = openFolder {
            let fg = folderGeo
            guard let i = f.apps.firstIndex(of: id), i / fg.perPage == folderPage else { return nil }
            let lc = fg.center(i)
            return CGPoint(x: fg.panel.minX + lc.x - CGFloat(folderPage) * fg.panel.width, y: fg.panel.minY + lc.y)
        }
        guard pages.indices.contains(currentPage), let i = pages[currentPage].firstIndex(where: { $0.id == id }), i < geo.perPage else { return nil }
        return geo.center(i)
    }

    // MARK: 多选

    /// 这一层（打开的文件夹的这一页 / 启动台这一页）每个图标占的地方：图标加名字
    private func visibleIcons() -> [(id: String, rect: CGRect)] {
        func rect(_ c: CGPoint, _ s: CGFloat) -> CGRect { CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s + geo.labelBlock) }
        if let f = openFolder {
            let fg = folderGeo
            return f.apps.indices.compactMap { i in iconCenter(f.apps[i]).map { (f.apps[i], rect($0, fg.iconSize)) } }
        }
        guard pages.indices.contains(currentPage) else { return [] }
        return pages[currentPage].prefix(geo.perPage).enumerated().map { ($1.id, rect(geo.center($0), geo.iconSize)) }
    }

    private var pickAnim: Animation { .easeOut(duration: 0.14) }

    func beginMarquee(_ mode: PickMode) {
        marqueeBase = mode == .replace ? [] : picked
        selected = nil
    }
    /// 拉选框：碰到的图标（图标或名字）都算选中，跟着鼠标实时变
    func updateMarquee(from a: CGPoint, to b: CGPoint, mode: PickMode) {
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        marquee = r
        let hit = Set(visibleIcons().filter { $0.rect.intersects(r) }.map(\.id))
        let next = mode == .toggle ? marqueeBase.symmetricDifference(hit) : marqueeBase.union(hit)
        if next != picked { withAnimation(pickAnim) { picked = next } }
    }
    func endMarquee() {
        withAnimation(.easeOut(duration: 0.18)) { marquee = nil }
    }
    func togglePick(_ id: String) {
        selected = nil
        withAnimation(pickAnim) { if picked.contains(id) { picked.remove(id) } else { picked.insert(id) } }
    }
    func addPick(_ id: String) {
        selected = nil
        if !picked.contains(id) { withAnimation(pickAnim) { _ = picked.insert(id) } }
    }
    /// ⌘A：打开的文件夹里全选；否则选这一页的
    func pickAll() {
        selected = nil
        let all: [String]
        if let f = openFolder { all = f.apps }
        else { all = pages.indices.contains(currentPage) ? pages[currentPage].map(\.id) : [] }
        withAnimation(pickAnim) { picked = Set(all) }
    }
    func clearPicks() {
        guard !picked.isEmpty else { return }
        withAnimation(pickAnim) { picked = [] }
    }
    /// 选中的，按排列里的先后
    func pickedItems() -> [Item] {
        if let f = openFolder { return f.apps.filter { picked.contains($0) }.map { .app($0) } }
        return pages.flatMap { $0 }.filter { picked.contains($0.id) }
    }

    /// 用选中的 App 新建一个文件夹（右键「用所选的 N 个 App 新建文件夹」）：放在第一个选中的位置，建好打开、名字可以直接改
    func folderFromPicks() {
        guard openFolderID == nil else { return }
        let items = pickedItems()
        let ids = items.compactMap(\.appID)
        guard ids.count >= 2, let first = items.first(where: { $0.appID != nil }), let loc = locate(first.id, in: pages) else { return }
        var ps = pages
        let at = ps[loc.page].prefix(loc.index).filter { !ids.contains($0.id) }.count
        for id in ids { _ = removing(id, from: &ps) }
        let f = Folder(id: UUID().uuidString, name: suggestName(ids[0], ids[1]), apps: ids)
        ps[loc.page].insert(.folder(f), at: min(at, ps[loc.page].count))
        picked = []
        withAnimation(dropSpring) { pages = normalized(ps) }
        currentPage = pageOf("folder:" + f.id) ?? currentPage
        save()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.openFolder(f.id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { self?.startRename() }
        }
    }

    /// 打开的文件夹里选中的移出来（右键「把所选的移出文件夹」）：放在文件夹后面，文件夹关上让你看到它们落下
    func picksOutOfFolder() {
        guard let f = openFolder, let loc = locate("folder:" + f.id, in: pages) else { return }
        let ids = f.apps.filter { picked.contains($0) }
        guard !ids.isEmpty else { return }
        var ps = pages
        for id in ids { _ = removing(id, from: &ps) }
        ps[loc.page].insert(contentsOf: ids.map { Item.app($0) }, at: min(loc.index + 1, ps[loc.page].count))
        closeFolder()
        withAnimation(dropSpring) { pages = normalized(ps) }
        if let p = pageOf(ids[0]) { currentPage = p }
        save()
    }

    private var dropSpring: Animation {
        SystemLook.reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.34, dampingFraction: 0.86)
    }

    func dragMoved(to p: CGPoint) {
        drag.location = CGPoint(x: p.x + grabOffset.x, y: p.y + grabOffset.y)
        guard let d = draggingID, !landing else { return }

        // 在打开的文件夹里拖
        if let fid = openFolderID, fid == dragFolderID {
            let fg = folderGeo
            if fg.panel.insetBy(dx: -24, dy: -24).contains(p) {
                let local = CGPoint(x: p.x - fg.panel.minX, y: p.y - fg.panel.minY)
                let idx = fg.cellIndex(local: local) + folderPage * fg.perPage
                let count = openFolder?.apps.filter { !lifted.contains($0) }.count ?? 0
                propose(.folderGap(min(idx, count)), delay: 0.12)
                return
            }
            cancelDwell()
            finishRename()
            withAnimation(dropSpring) {
                openFolderID = nil
                target = .gap(page: currentPage, index: pages.indices.contains(currentPage) ? pages[currentPage].count : 0)
            }
            return
        }

        // 靠左右边缘停一下就翻页。程序坞在旁边时，翻页区在程序坞前面那一条（还没碰到程序坞就翻），真进了程序坞才是放进程序坞
        let edge: CGFloat = 70
        if p.x < geo.left + edge || p.x > geo.W - geo.right - edge {
            cancelDwell()
            startEdgeFlip(p.x < geo.left + edge ? -1 : 1)
            return
        }
        stopEdgeFlip()

        let page = currentPage
        guard pages.indices.contains(page) else { return }
        let list = pages[page].filter { !lifted.contains($0.id) && $0.id != d }
        let gap = gapIndex(page: page, count: list.count)
        let cellIdx = geo.cellIndex(p)
        var shown: Int?
        if let g = gap { shown = cellIdx < g ? cellIdx : (cellIdx > g ? cellIdx - 1 : nil) } else { shown = cellIdx }
        if let s = shown, s >= list.count { shown = nil }

        // 停在别的图标上：位置一律不动（不然图标被让开、又让回来，来回跳）。
        // 拖的是 App：停一下就合成文件夹 / 放进那个文件夹；拖的是文件夹（不能套文件夹）：挪到图标之间的空隙才换位置
        if let s = shown {
            let c = geo.center(cellIdx)
            let half = geo.iconSize * 0.62
            if abs(p.x - c.x) < half && p.y > c.y - half && p.y < c.y + half + geo.labelBlock * 0.5 {
                if dragGroup.allSatisfy({ $0.appID != nil }) {
                    if case .merge(_, _, let tid, _) = target, tid == list[s].id { cancelDwell(); return }
                    propose(.merge(page: page, index: s, id: list[s].id, gap: gap), delay: 0.35)
                } else {
                    cancelDwell()
                }
                return
            }
        }
        // 在图标之间的空隙里：取消合成，空位挪到这里（稍停一下才挪，免得一路划过去图标乱动）
        if case .merge(let mp, _, _, let g) = target {
            withAnimation(dropSpring) { target = g.map { .gap(page: mp, index: $0) } ?? .none }
        }
        let want = min(cellIdx, list.count)
        if target == .gap(page: page, index: want) { cancelDwell(); return }
        propose(.gap(page: page, index: want), delay: 0.2)
    }

    private func propose(_ t: DragTarget, delay: TimeInterval) {
        if pendingTarget == t, dwellTimer != nil { return }
        dwellTimer?.invalidate()
        pendingTarget = t
        dwellTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, self.draggingID != nil, !self.landing else { return }
            self.dwellTimer = nil
            self.pendingTarget = nil
            withAnimation(self.dropSpring) { self.target = t }   // 让位用弹簧：连着换几次空位时接着当前速度走，不顿
        }
    }
    private func cancelDwell() {
        dwellTimer?.invalidate()
        dwellTimer = nil
        pendingTarget = nil
    }
    private func startEdgeFlip(_ dir: Int) {
        if edgeDir == dir, edgeTimer != nil { return }
        stopEdgeFlip()
        edgeDir = dir
        // 第一次快一点（0.35 秒），一直停着再接着每 0.6 秒翻一页
        edgeTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            guard let self, self.edgeDir == dir else { return }
            self.edgeFlip()
            self.edgeTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.edgeFlip() }
        }
    }
    private func stopEdgeFlip() {
        edgeTimer?.invalidate()
        edgeTimer = nil
        edgeDir = 0
    }
    private func edgeFlip() {
        guard let d = draggingID, !landing else { return }
        let np = currentPage + edgeDir
        guard np >= 0 else { return }
        if np >= pages.count {
            // 最后一页再往右拖：新开一页
            guard pages.indices.contains(currentPage), pages[currentPage].contains(where: { !lifted.contains($0.id) && $0.id != d }) else { return }
            pages.append([])
        }
        let count = pages[np].filter { !lifted.contains($0.id) && $0.id != d }.count
        withAnimation(pageSpring) {
            currentPage = np
            target = .gap(page: np, index: count)
        }
    }

    func endDrag() {
        cancelDwell()
        stopEdgeFlip()
        guard draggingID != nil, !landing else { return }
        var dest: CGPoint?
        var endScale: CGFloat = 1
        var vanish = false                        // 飞进文件夹：边缩小边淡掉
        var ghostEnd: [GhostPose]? = nil          // 一起拖的落到哪里（nil = 回到原来的位置）
        let s = drag.iconSize, n = drag.extras.count
        var span = 1                              // 落位时空位撑开 / 合上成几格
        /// 落进文件夹图标：第 first 个小格开始，一个个飞进去、缩成小图标
        func intoFolder(_ c: CGPoint, first: Int, grow: CGFloat) {
            let (o, sc) = DragModel.miniSlot(first, size: s)
            dest = CGPoint(x: c.x + o.x * grow, y: c.y + o.y * grow)
            endScale = sc * grow
            vanish = true
            ghostEnd = (0..<n).map { k in
                let (ok, sk) = DragModel.miniSlot(first + 1 + k, size: s)
                return GhostPose(start: CGPoint(x: c.x + ok.x * grow, y: c.y + ok.y * grow), scale: sk * grow, opacity: 0)
            }
        }
        switch target {
        case .gap(let p, let g) where p == currentPage && g < geo.perPage:
            dest = geo.center(g)
            span = 1 + n
            ghostEnd = (0..<n).map { k in
                let slot = g + 1 + k
                return slot < geo.perPage ? GhostPose(start: geo.center(slot)) : GhostPose(start: geo.center(g), scale: 0.6, opacity: 0)
            }
        case .merge(let p, let i, let tid, _) where p == currentPage:
            let slot = i   // 合进去的同时空位合上：文件夹（或要合成的那个）落在合上以后的位置
            span = 0
            if tid.hasPrefix("folder:"), let f = findFolder(String(tid.dropFirst(7))) {
                intoFolder(geo.center(slot), first: f.apps.filter { !lifted.contains($0) }.count, grow: 1.16)   // 文件夹这时放大着
            } else {
                intoFolder(geo.center(slot), first: 1, grow: 1)   // 两个 App 合成新文件夹：原来那个是第一个小格
            }
        case .folderGap(let g):
            let fg = folderGeo
            func at(_ i: Int) -> CGPoint {
                let c = fg.center(i)
                return CGPoint(x: fg.panel.minX + c.x - CGFloat(folderPage) * fg.panel.width, y: fg.panel.minY + c.y)
            }
            dest = at(g)
            span = 1 + n
            let visible = (folderPage * fg.perPage)..<((folderPage + 1) * fg.perPage)
            ghostEnd = (0..<n).map { k in visible.contains(g + 1 + k) ? GhostPose(start: at(g + 1 + k)) : GhostPose(start: at(g), scale: 0.6, opacity: 0) }
        case .none where dragFolderID == nil && dragSource.page == currentPage:
            dest = geo.center(dragSource.index)
        default:
            dest = nil
        }
        landing = true
        quietInsert = true
        let group = n > 0
        // 落位、飞进文件夹都用弹簧（苹果原生图标的手感）；飞进文件夹不回弹，缩进去就停
        let anim: Animation = SystemLook.reduceMotion ? .easeOut(duration: 0.15)
            : vanish ? .spring(response: 0.3, dampingFraction: 1) : dropSpring
        let work = DispatchWorkItem { [weak self] in self?.completeLanding() }
        landingWork = work
        withAnimation(anim, completionCriteria: .logicallyComplete) {
            if let dest { drag.location = dest }
            gapSpan = span   // 后面的图标和落下的图标一起让开 / 补上
            drag.scale = vanish ? endScale : 1
            if vanish || dest == nil { drag.opacity = 0 } else { drag.labelOpacity = 1 }   // 落回网格：名字跟着淡回来
            if group {   // 一起拖的从那一摞里散开，飞到各自落下的位置
                if let ghostEnd { drag.poses = ghostEnd }
                drag.gather = 0
            }
        } completion: {
            // 弹簧落稳了才交给网格，不按固定时间硬切（那样弹簧还没停就换，会跳一下）
            if !work.isCancelled { work.perform() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)   // 保险：动画回调没来也按时落好
    }

    private var landingWork: DispatchWorkItem?
    private func completeLanding(instant: Bool = false) {
        landingWork?.cancel()
        landingWork = nil
        guard landing else { return }
        commitDrop(animated: !instant)
        drag.item = nil
        drag.extras = []
        drag.poses = []
        drag.gather = 0
        draggingID = nil
        dragFolderID = nil
        dragItem = nil
        dragGroup = []
        lifted = []
        target = .none
        gapSpan = 1
        landing = false
        // 落下的图标重新回到网格里：这一次界面更新时还不弹（替身已经飞到位了），之后照常
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in if self?.landing == false { self?.quietInsert = false } }
        if editingByDrag { editingByDrag = false; setEditing(false) }
    }

    /// 图标还在落位的动画里就有新操作：不等动画，马上落好
    func finishLanding() {
        guard landing else { return }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { completeLanding(instant: true) }
    }

    func cancelDrag() {
        cancelDwell()
        stopEdgeFlip()
        guard draggingID != nil else { return }
        drag.item = nil
        drag.extras = []
        drag.poses = []
        drag.gather = 0
        draggingID = nil
        dragFolderID = nil
        dragItem = nil
        dragGroup = []
        lifted = []
        target = .none
        gapSpan = 1
        landing = false
        quietInsert = false
        pages = normalized(pages)
        editingByDrag = false
        editing = false
    }

    /// 从原来的地方拿掉（顶层或文件夹里）
    private func removing(_ id: String, from ps: inout [[Item]]) -> Item? {
        for p in ps.indices {
            if let i = ps[p].firstIndex(where: { $0.id == id }) { return ps[p].remove(at: i) }
            for (i, it) in ps[p].enumerated() {
                if case .folder(var f) = it, let j = f.apps.firstIndex(of: id) {
                    f.apps.remove(at: j)
                    ps[p][i] = .folder(f)
                    return .app(id)
                }
            }
        }
        return nil
    }

    private func commitDrop(animated: Bool) {
        guard let d = draggingID else { return }
        let ids = (dragGroup.isEmpty ? [dragItem ?? .app(d)] : dragGroup).map(\.id)
        var ps = pages
        var merged = false
        switch target {
        case .gap(let p, let g):
            let items = ids.compactMap { removing($0, from: &ps) }
            guard !items.isEmpty else { break }
            while ps.count <= p { ps.append([]) }
            ps[p].insert(contentsOf: items, at: min(g, ps[p].count))
        case .merge(_, _, let tid, _):
            let add = ids.compactMap { removing($0, from: &ps)?.appID }
            guard !add.isEmpty, let loc = locate(tid, in: ps) else { break }
            switch ps[loc.page][loc.index] {
            case .folder(var f):
                f.apps.append(contentsOf: add)
                ps[loc.page][loc.index] = .folder(f)
            case .app(let t):
                ps[loc.page][loc.index] = .folder(Folder(id: UUID().uuidString, name: suggestName(t, add[0]), apps: [t] + add))
            }
            merged = true
        case .folderGap(let g):
            guard let fid = dragFolderID, let loc = locate("folder:" + fid, in: ps),
                  case .folder(var f) = ps[loc.page][loc.index] else { break }
            let moving = ids.filter { f.apps.contains($0) }
            f.apps.removeAll { moving.contains($0) }
            f.apps.insert(contentsOf: moving, at: min(g, f.apps.count))
            ps[loc.page][loc.index] = .folder(f)
        case .none:
            if dragFolderID != nil, openFolderID == nil {
                let items = ids.compactMap { removing($0, from: &ps) }
                while ps.count <= currentPage { ps.append([]) }
                ps[currentPage].append(contentsOf: items)
            }
        }
        // 放进文件夹后选中的都不在外面了，清掉；挪位置的还选着，可以接着拖
        if merged { picked = [] }
        quietInsert = !merged   // 新合成的文件夹弹一下出来；挪位置的替身已经飞到位，直接接上
        let next = normalized(ps)
        if animated && !SystemLook.reduceMotion {
            withAnimation(dropSpring) { pages = next }   // 合成文件夹空出来的位置：后面的图标弹簧补上
        } else {
            pages = next
        }
        if let p = pageOf(d) { currentPage = p }
        currentPage = min(currentPage, pages.count - 1)
        save()
    }

    private func suggestName(_ a: String, _ b: String) -> String {
        for id in [a, b] { if let c = apps[id]?.category, let n = categoryTitle(c) { return n } }
        return L("文件夹", "Folder", "Carpeta", "مجلد")
    }

    // MARK: 显示前后

    func prepareForShow() {
        SettingsIndex.shared.load()
        ContentSearch.shared.warm()
        WebSearch.refresh()   // 浏览器里换了搜索引擎跟着变
        cancelDrag()
        picked = []
        marquee = nil
        searchActive = false
        openedForSearch = false
        clipOpen = false
        query = ""
        searchField?.stringValue = ""
        selected = nil
        openFolderID = nil
        renaming = false
        editing = false
        editingByDrag = false
        pageDrag = 0
        folderDrag = 0
        currentPage = max(0, min(currentPage, pages.count - 1))
        openedForClips = false
        host?.pageJump()
    }
    func afterHide() {
        cancelDrag()
        picked = []
        marquee = nil
        searchActive = false
        clipOpen = false
        stopFileSearch()
        fileHits = []
        calcHit = nil
        convertHits = []
        siteHit = nil
        commandHits = []
        topRow = nil
        settingHits = []
        defineWork?.cancel()
        defineHit = nil
        contentWork?.cancel()
        ContentSearch.shared.cancel()
        contentHits = [:]
        renaming = false
        openFolderID = nil
        editing = false
        query = ""
        searchField?.stringValue = ""
        pageDrag = 0
        openedForClips = false
        host?.pageJump()
    }

    // MARK: ⌘空格 搜索

    /// 下拉列表的位置：最佳匹配、计算器、换算、网站、应用程序、系统命令、快捷指令、系统设置、联系人、词典、备忘录、信息、日历、提醒事项、Safari、网页、文件与文件夹；
    /// 「在网上搜索」放在文件上面（文件多又杂，放最底下要翻过一长串才到）；
    /// 最佳匹配是这几个字以前常选的那一条（App、系统设置、系统命令），放最上面，回车就是它；它原来那组里不再重复出现；
    /// 屏幕放不下时先把 App 内容每类减到 2 条、应用程序减到 5 个，再减到 1 条、3 个，最后从下往上去掉几类；剩下的地方都给文件
    var spotLayout: SpotLayout {
        var lay = SpotLayout()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return lay }
        let sr = geo.searchRect
        let rowH: CGFloat = 48, headH: CGFloat = 28, pad: CGFloat = 8
        let top = sr.maxY + 8
        let maxH = geo.H - geo.bottom - top - 36
        let topID = topRow?.id
        let best = topRow.map { [$0] } ?? []
        let calc = calcHit.map { [SpotRow.calc($0)] } ?? []
        let conv = convertHits.map { SpotRow.convert($0) }
        let site = siteHit.map { [SpotRow.site($0, q)] } ?? []
        var apps = Array(results.lazy.filter { "a:" + $0.id != topID }.prefix(8)).map { SpotRow.app($0) }
        let cmds = commandHits.map { SpotRow.command($0) }.filter { $0.id != topID }
        let sets = settingHits.map { SpotRow.setting($0) }.filter { $0.id != topID }
        let def = defineHit.map { [SpotRow.define($0)] } ?? []
        let web = SpotKind.web.isOn ? [SpotRow.web(q)] : []
        let siri = SiriAI.enabled && SpotKind.siri.isOn ? [SpotRow.siri(q)] : []
        func rows(_ k: SpotKind) -> [SpotRow] { (contentHits[k] ?? []).prefix(3).map { SpotRow.content($0) } }
        // 每一组：标题、内容；App 内容的组可以缩
        let appsTitle = L("应用程序", "Applications", "Aplicaciones", "التطبيقات")
        var groups: [(title: String, rows: [SpotRow], content: Bool)] = [
            (L("最佳匹配", "Top Hit", "Mejor resultado", "أفضل نتيجة"), best, false),
            (L("计算器", "Calculator", "Calculadora", "الآلة الحاسبة"), calc, false),
            (L("换算", "Conversion", "Conversión", "التحويل"), conv, false),
            (L("网站", "Website", "Sitio web", "موقع ويب"), site, false),
            (appsTitle, apps, false),
            (SpotKind.commands.title, cmds, false),
            (SpotKind.shortcuts.title, rows(.shortcuts), true),
            (L("系统设置", "System Settings", "Ajustes del Sistema", "إعدادات النظام"), sets, false),
            (SpotKind.contacts.title, rows(.contacts), true),
            (L("词典", "Dictionary", "Diccionario", "القاموس"), def, false),
            (SpotKind.notes.title, rows(.notes), true),
            (SpotKind.messages.title, rows(.messages), true),
            (SpotKind.events.title, rows(.events), true),
            (SpotKind.reminders.title, rows(.reminders), true),
            (L("Safari", "Safari"), rows(.safari), true),
            ("Siri AI", siri, false),
            (L("网页", "Web", "Web", "الويب"), web, false),
            (L("文件与文件夹", "Files & Folders", "Archivos y carpetas", "الملفات والمجلدات"), Array(fileHits.prefix(3)).map { SpotRow.file($0) }, true),
        ]
        func height() -> CGFloat {
            pad * 2 + groups.reduce(0) { $0 + ($1.rows.isEmpty ? 0 : headH + CGFloat($1.rows.count) * rowH) }
        }
        let appIndex = groups.firstIndex { $0.title == appsTitle } ?? 0
        func trim(content n: Int, apps a: Int) {
            for i in groups.indices where groups[i].content && groups[i].rows.count > n && height() > maxH {
                groups[i].rows = Array(groups[i].rows.prefix(n))
            }
            if height() > maxH && apps.count > a { apps = Array(apps.prefix(a)); groups[appIndex].rows = apps }
        }
        trim(content: 2, apps: 5)
        trim(content: 1, apps: 3)
        // 还放不下：从下往上去掉 App 内容，文件最后才去掉
        let fileIndex = groups.count - 1
        for i in groups.indices.reversed() where groups[i].content && i != fileIndex && height() > maxH { groups[i].rows = [] }
        if height() > maxH { groups[fileIndex].rows = [] }
        // 剩下的地方给文件（最多 20 条）
        if !groups[fileIndex].rows.isEmpty || !fileHits.isEmpty {
            let used = height() - (groups[fileIndex].rows.isEmpty ? 0 : headH + CGFloat(groups[fileIndex].rows.count) * rowH)
            let room = Int((maxH - used - headH) / rowH)
            let n = max(groups[fileIndex].rows.count, min(20, room))
            groups[fileIndex].rows = Array(fileHits.prefix(max(0, n))).map { SpotRow.file($0) }
        }
        var y = top + pad
        for g in groups where !g.rows.isEmpty {
            lay.headers.append((g.title, CGRect(x: sr.minX + 18, y: y, width: sr.width - 36, height: headH)))
            y += headH
            for it in g.rows {
                lay.rows.append((it, CGRect(x: sr.minX + pad, y: y, width: sr.width - pad * 2, height: rowH)))
                y += rowH
            }
        }
        if !lay.rows.isEmpty { lay.panel = CGRect(x: sr.minX, y: top, width: sr.width, height: y - top + pad) }
        return lay
    }

    // MARK: 最近拷贝

    struct ClipLayout { var panel = CGRect.zero; var header = CGRect.zero; var rows: [CGRect] = []; var empty = CGRect.zero }

    var clipLayout: ClipLayout {
        var lay = ClipLayout()
        let sr = geo.searchRect
        let rowH: CGFloat = 52, headH: CGFloat = 28, pad: CGFloat = 8
        let top = sr.maxY + 8
        lay.header = CGRect(x: sr.minX + 18, y: top + pad, width: sr.width - 36, height: headH)
        var y = top + pad + headH
        let room = Int((geo.H - geo.bottom - 24 - y - pad) / rowH)   // 小屏幕放不下 8 条就少放几条
        let n = clips.items.isEmpty ? 0 : max(1, min(ClipboardHistory.shown, room, clips.items.count))
        for _ in 0..<n {
            lay.rows.append(CGRect(x: sr.minX + pad, y: y, width: sr.width - pad * 2, height: rowH))
            y += rowH
        }
        if lay.rows.isEmpty {
            lay.empty = CGRect(x: sr.minX + pad, y: y, width: sr.width - pad * 2, height: rowH)
            y += rowH
        }
        lay.panel = CGRect(x: sr.minX, y: top, width: sr.width, height: y - top + pad)
        return lay
    }

    func openClips() {
        clipSelected = 0
        clipFold = 0
        withAnimation(.easeOut(duration: 0.16)) { clipOpen = true }
    }
    func closeClips() {
        withAnimation(.easeOut(duration: 0.14)) { clipOpen = false }
    }
    func clipMove(_ d: Int) {
        let n = clipLayout.rows.count
        guard n > 0 else { return }
        clipSelected = max(0, min(n - 1, clipSelected + d))
    }
    func clipHit(_ p: CGPoint) -> Int? { clipLayout.rows.firstIndex { $0.contains(p) } }

    /// 拷回剪贴板，马上关掉启动台回到原来的 App，自己按 ⌘V 粘贴；拷的那条等启动台关了再排到最前面
    func clipActivate(_ i: Int? = nil) {
        let idx = i ?? clipSelected
        guard idx < clipLayout.rows.count, idx < clips.items.count else { return }
        let item = clips.items[idx]
        clips.copy(item)
        host?.hide(.dismiss)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.clips.moveToFront(item) }
    }

    func spotHit(_ p: CGPoint) -> Int? {
        spotLayout.rows.firstIndex { $0.1.contains(p) }
    }

    func spotMove(_ d: Int) {
        let n = spotLayout.rows.count
        guard n > 0 else { return }
        spotSelected = max(0, min(n - 1, spotSelected + d))
    }

    /// 打开选中的那条；reveal = 在访达中显示（⌘↩）
    /// ⌘Y 预览：选中的是文件就是它
    var selectedFileURL: URL? {
        let rows = spotLayout.rows
        guard rows.indices.contains(spotSelected), case .file(let f) = rows[spotSelected].0 else { return nil }
        return URL(fileURLWithPath: f.id)
    }

    func spotActivate(_ i: Int? = nil, reveal: Bool = false) {
        let rows = spotLayout.rows
        let idx = i ?? spotSelected
        guard rows.indices.contains(idx) else { return }
        // 记住这几个字选了哪个：下次排前面
        if rows[idx].0.learnable && !reveal {
            SearchMemory.shared.record(searchFold(query.trimmingCharacters(in: .whitespaces).lowercased()), rows[idx].0.id)
        }
        switch rows[idx].0 {
        case .convert(let c):
            // ↩ 只拷数字，⌘↩ 连单位一起拷
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(reveal ? c.withUnit : c.plain, forType: .string)
            host?.hide(.dismiss)
        case .site(let u, _):
            if reveal {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(u.absoluteString, forType: .string)
                host?.hide(.dismiss)
            } else {
                WebSearch.openPage(u)
                host?.hide(.launch, deactivate: false)
            }
        case .command(let c):
            host?.runCommand(c)
        case .app(let a):
            if reveal {
                NSWorkspace.shared.activateFileViewerSelecting([a.url])
                host?.hide(.launch, deactivate: false)
            } else {
                launch(a.id)
            }
        case .file(let f):
            let url = URL(fileURLWithPath: f.id)
            if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(url) }
            host?.hide(.launch, deactivate: false)
        case .calc(let c):
            // 结果拷到剪贴板，回到原来的 App 直接粘贴就行
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(c.plain, forType: .string)
            host?.hide(.dismiss)
        case .setting(let h):
            if let u = h.url { NSWorkspace.shared.open(u) }
            host?.hide(.launch, deactivate: false)
        case .define(let d):
            if let w = d.word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let u = URL(string: "dict://" + w) {
                NSWorkspace.shared.open(u)
            }
            host?.hide(.launch, deactivate: false)
        case .web(let q):
            WebSearch.open(q)   // 默认浏览器自己设的搜索引擎
            host?.hide(.launch, deactivate: false)
        case .siri(let q):
            host?.askSiri(q)
        case .content(let h):
            contentActivate(h, alt: reveal)
        }
    }

    /// App 内容：↩ 打开到那一条（快捷指令是运行）；⌘↩ 拷贝（快捷指令是打开编辑）
    private func contentActivate(_ h: ContentHit, alt: Bool) {
        switch h.open {
        case .shortcut(let id, let name):
            if alt {
                var c = URLComponents(string: "shortcuts://open-shortcut")!
                c.queryItems = [URLQueryItem(name: "name", value: name)]
                if let u = c.url { NSWorkspace.shared.open(u) }
                host?.hide(.launch, deactivate: false)
            } else {
                // 回到原来的 App 再运行：快捷指令里用到「当前 App」「选中的文字」时对得上
                host?.hide(.dismiss)
                ContentSearch.run(shortcut: id, name: name)
            }
            return
        default: break
        }
        if alt, let text = h.copy {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            host?.hide(.dismiss)
            return
        }
        switch h.open {
        case .url(let u):
            NSWorkspace.shared.open(u)
        case .safari(let u):
            if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
                NSWorkspace.shared.open([u], withApplicationAt: safari, configuration: NSWorkspace.OpenConfiguration())
            } else {
                NSWorkspace.shared.open(u)
            }
        case .shortcut: break
        }
        host?.hide(.launch, deactivate: false)
    }

    /// 计算器、系统设置马上算；词典稍等一下在后台查（打字很快时不白查）
    private func updateExtras(_ q: String) {
        let raw = query.trimmingCharacters(in: .whitespaces)
        calcHit = !q.isEmpty && SpotKind.calc.isOn ? Calc.evaluate(raw) : nil
        convertHits = !q.isEmpty && SpotKind.calc.isOn && calcHit == nil ? Convert.evaluate(raw) : []
        siteHit = !q.isEmpty && SpotKind.web.isOn ? SiteLink.detect(raw) : nil
        // 系统设置、系统命令：以前常选的排前面
        let mw = memo
        func learned<T>(_ list: [T], _ key: (T) -> String) -> [T] {
            guard !mw.isEmpty else { return list }
            let on = list.enumerated().sorted { a, b in
                let wa = mw[key(a.element)] ?? 0, wb = mw[key(b.element)] ?? 0
                return wa != wb ? wa > wb : a.offset < b.offset
            }
            return on.map { $0.element }
        }
        settingHits = !q.isEmpty && SpotKind.settings.isOn
            ? Array(learned(SettingsIndex.shared.search(q, limit: 30)) { "s:" + $0.id }.prefix(4)) : []
        commandHits = !q.isEmpty && SpotKind.commands.isOn ? learned(SysCommands.search(raw)) { "k:" + $0.id } : []
        defineWork?.cancel()
        if defineHit?.word.lowercased() != q { defineHit = nil }
        guard !q.isEmpty, SpotKind.dict.isOn, calcHit == nil else { defineHit = nil; return }
        let w = DispatchWorkItem { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                let d = Define.lookup(raw)
                DispatchQueue.main.async {
                    guard let self, self.query.trimmingCharacters(in: .whitespaces) == raw, self.defineHit != d else { return }
                    self.defineHit = d
                }
            }
        }
        defineWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }

    /// App 内容：停一下再搜（打字很快时不白查），搜完一次交回来
    private func scheduleContentSearch() {
        contentWork?.cancel()
        let raw = query.trimmingCharacters(in: .whitespaces)
        guard ContentSearch.worth(raw) else {
            ContentSearch.shared.cancel()
            if !contentHits.isEmpty { contentHits = [:] }
            return
        }
        let w = DispatchWorkItem { [weak self] in
            ContentSearch.shared.search(raw) { hits in
                guard let self, self.query.trimmingCharacters(in: .whitespaces) == raw, self.contentHits != hits else { return }
                self.contentHits = hits
            }
        }
        contentWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: w)
    }

    private func scheduleFileSearch(_ q: String) {
        mdWork?.cancel()
        guard !q.isEmpty, SpotKind.anyFileOn else { stopFileSearch(); fileHits = []; return }
        let w = DispatchWorkItem { [weak self] in self?.startFileSearch(q) }
        mdWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }

    /// 文件搜索在自己的后台队列上跑：系统把结果送到这里，整理、画图标都在这里做，做完才交回主线程
    private static let mdOps: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInitiated
        return q
    }()
    private var mdGen = 0

    func stopFileSearch() {
        mdWork?.cancel()
        mdGen += 1
        if let m = mdQuery {
            let obs = mdObservers
            Self.mdOps.addOperation {
                m.stop()
                for o in obs { NotificationCenter.default.removeObserver(o) }
            }
        }
        mdQuery = nil
        mdObservers = []
    }

    /// 用系统的聚焦索引找文件：文件名包含关键词、或者内容里有这个词；包括 iCloud 云盘
    private func startFileSearch(_ q: String) {
        stopFileSearch()
        let esc = q.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "\\*")
        // 文件名包含关键词的都要；只是内容里有的，必须是自己打开过的文件（排除日志、缓存这些自动生成的）
        let mdq = "(kMDItemDisplayName == \"*\(esc)*\"cd || (kMDItemTextContent == \"\(esc)*\"cdw && kMDItemLastUsedDate == *)) && kMDItemContentType != \"com.apple.application-bundle\""
        guard let pred = NSPredicate(fromMetadataQueryString: mdq) else { return }
        let m = NSMetadataQuery()
        m.predicate = pred
        m.searchScopes = [NSMetadataQueryUserHomeScope]
        m.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        m.notificationBatchingInterval = 0.1
        m.operationQueue = Self.mdOps
        mdGen += 1
        let gen = mdGen
        let on = Set(SpotKind.fileKinds.filter { $0.isOn })
        let hiddenExts = Set(AppSettings.shared.data.searchHiddenExts)
        let collect: (Notification) -> Void = { [weak self, weak m] _ in
            guard let m else { return }
            let out = Self.collect(m, text: q, on: on, hiddenExts: hiddenExts)
            DispatchQueue.main.async {
                guard let self, self.mdGen == gen else { return }
                if out != self.fileHits { self.fileHits = out }
            }
        }
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryGatheringProgress, .NSMetadataQueryDidUpdate] {
            mdObservers.append(NotificationCenter.default.addObserver(forName: name, object: m, queue: Self.mdOps, using: collect))
        }
        mdQuery = m
        mdText = q
        Self.mdOps.addOperation { m.start() }
    }

    /// 文件图标画好的记住（只在文件搜索的后台队列上用）
    private static var fileIcons: [String: NSImage] = [:]

    /// 在后台队列上：整理系统找到的文件，画好图标
    private static func collect(_ m: NSMetadataQuery, text mdText: String, on: Set<SpotKind>, hiddenExts: Set<String>) -> [FileHit] {
        m.disableUpdates()
        defer { m.enableUpdates() }
        var hits: [(score: Int, order: Int, hit: FileHit)] = []
        let cloud = "~/Library/Mobile Documents/com~apple~CloudDocs"
        if fileIcons.count > 600 { fileIcons.removeAll() }
        for i in 0..<min(m.resultCount, 400) {
            guard hits.count < 60, let item = m.result(at: i) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            // 不要系统资料库、隐藏文件、App 包里面的、浏览器配置和缓存这些自动生成的（iCloud 云盘除外）
            if FileFilter.isJunk(path) { continue }
            // 设置里关掉的（本机 / iCloud 云盘）、屏蔽的后缀（.py 这类）不要
            guard on.contains(FileFilter.kind(path)), !HiddenExts.isHidden(path, in: hiddenExts) else { continue }
            let name = (item.value(forAttribute: NSMetadataItemDisplayNameKey) as? String) ?? (path as NSString).lastPathComponent
            var folder = ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
            if folder.hasPrefix(cloud) { folder = L("iCloud 云盘", "iCloud Drive") + folder.dropFirst(cloud.count) }
            let icon = fileIcons[path] ?? IconStore.small(NSWorkspace.shared.icon(forFile: path))
            fileIcons[path] = icon
            let hit = FileHit(id: path, name: name, folder: folder, icon: icon)
            // 文件名开头就对上的排最前，其次是某个词的开头对上、夹在中间的，最后是只有内容里有的；同一档按最近用过的先后
            let score = name.localizedCaseInsensitiveContains(mdText) ? FileFilter.nameScore(name, mdText) : 3
            hits.append((score, i, hit))
        }
        hits.sort { $0.score != $1.score ? $0.score < $1.score : $0.order < $1.order }
        return Array(hits.prefix(30).map { $0.hit })
    }

    /// 打开时看一眼启动台背后，重算图标名字的样子（在后台算，几十毫秒，图标淡入前就好了）。
    /// 没有「屏幕录制」权限、开了「降低透明度」（玻璃不透明了）：用系统文字颜色
    /// 同时看背后有多亮（glare）：白色壁纸、白色窗口多时，背景玻璃压暗一点点、玻璃面板加一圈细边和影子，字和图标更清楚。
    /// 没有「屏幕录制」权限时按窗口位置和壁纸估；开了「降低透明度」（玻璃不透明了）就不用帮
    func refreshLabelInk(screen: CGRect, below window: CGWindowID, on nsScreen: NSScreen?) {
        let opaque = SystemLook.reduceTransparency
        let canSee = !opaque && Backdrop.allowed
        if !canSee { labelInk = nil }
        let dark = SystemLook.launcherDark, tint = SystemLook.glassTint
        let veil = AppSettings.shared.data.darkGlass ? 1 - SystemLook.darkVeil(0.5) : 1   // 深色玻璃多压的那层暗色（按中等亮度估）
        let grid = geo.gridRect, size = geo.size
        let wall = nsScreen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let map = canSee ? Backdrop.sample(screen: screen, below: window) : nil
            let ink = map.map { map in
                Ink.forBackdrop(map.cells(in: grid, size: size).map {
                    let c = Backdrop.throughGlass($0, dark: dark, tint: tint)
                    return (c.0 * veil, c.1 * veil, c.2 * veil)
                })
            }
            let lum = map?.meanLum ?? Backdrop.brightness(screen: screen, below: window, dark: dark, wallpaper: wall)
            let glare = opaque ? 0 : Backdrop.glare(lum)
            DispatchQueue.main.async {
                guard let self else { return }
                if canSee, self.labelInk != ink { self.labelInk = ink }
                if abs(self.glare - glare) > 0.02 { withAnimation(.easeOut(duration: 0.2)) { self.glare = glare } }
            }
        }
    }
}
