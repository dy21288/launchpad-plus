// 启动台的状态：页面、文件夹、搜索、拖动排列，以及位置计算
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 位置计算（坐标：窗口左上角为原点，向下为正）

struct Geo: Equatable {
    var size = CGSize(width: 1440, height: 900)
    var top: CGFloat = 25, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
    var cols = 7, rows = 5                // 标准和系统原版一样 7 列 × 5 行；设置里选「更多」是 8 列 × 5 行
    var scale: CGFloat = 1
    var labelFont: CGFloat = 13           // 图标名字的字号（按图标大小自动算）

    /// 名字那一行的高度、图标和名字的间隔（6 点，小屏幕上跟着等比缩小）、图标下面一共占多少（间隔 + 名字一行）
    var labelLine: CGFloat { ceil(labelFont * 1.22) }
    var labelGap: CGFloat { max(3, (6 * barScale).rounded()) }
    var labelBlock: CGFloat { labelGap + labelLine }
    /// 一列宽 = 1.7 个图标；一行高 = 1.28 个图标 + 名字（名字下面到下一排空 0.28 个图标）
    static let pitch: CGFloat = 1.7
    static let rowPitch: CGFloat = 1.28

    /// 定每页几列几行（标准 7×5，和系统原版一样；更多 8×5）。
    /// 图标、间距按 13.3 寸 MacBook Air 上的比例跟着屏幕等比放大（Air 上图标 97 点，27 寸 5K 171 点，32 寸 6K 206 点）；
    /// 名字在 Air 上 13 点（和原版启动台一样），大屏上跟着图标放大一半的比例：名字 = 13 × √(图标 ÷ 97)，取到 0.5 点，最大 15.5 点。
    /// 苹果自己的规矩：Mac 上的字不跟着屏幕放大，访达图标再大、名字最多也只能调到 16 点。名字跟图标一样放大（5K 24 点）、
    /// 放大一半（5K 18 点）都有 5K 用户说「太安卓」，固定 13.5 在 5K 上又小得不成比例；所以大屏上适度放大、16 点封顶
    /// （Air 13、14 寸 13.5、16 寸和 4K 14.5～15、5K 和 6K 15.5），字用常规粗细加淡阴影。名字大了多占一点高度，图标跟着收一点，所以算两遍。
    /// 8×5 列多了图标小一点，名字也跟着小一点；列距、行距和图标的比例和 7×5 一样（行不会被拉开，整块上下居中）。
    /// 比 Air 小的屏幕（barScale < 1）：整页当成缩小了的 Air，名字、名字和图标的间隔跟图标一起等比缩小
    /// （iPad mini 当扩展屏：图标 57 点、名字 8 点；不缩的话名字 12 点，比图标大出一截，长名字也放不下）
    mutating func autoFit(cols c: Int, rows r: Int) {
        cols = max(7, c)
        rows = max(5, r)
        labelFont = Geo.labelBase
        for _ in 0..<2 { labelFont = Geo.label(for: iconSize, shrink: barScale) }
    }
    static let labelBase: CGFloat = 13   // Air 上图标 97 点时名字的字号
    /// k 是屏幕比 Air 小了多少（barScale）：先按放回 Air 那么大时的图标算字号，再缩回来
    static func label(for icon: CGFloat, shrink k: CGFloat = 1) -> CGFloat {
        let v = labelBase * (max(icon, 1) / k / 97).squareRoot()
        return (min(15.5, max(12, v)) * k * 2).rounded() / 2   // 封顶也跟着基准小半号（16 → 15.5）
    }

    var W: CGFloat { size.width }
    var H: CGFloat { size.height }
    var perPage: Int { max(1, cols * rows) }

    // 启动台区域 = 屏幕去掉菜单栏和程序坞；搜索框和图标区都在这块区域里居中（不是整块屏幕居中）
    var areaTop: CGFloat { max(top, 24) }
    var areaMidX: CGFloat { (left + (W - right)) / 2 }
    var areaWidth: CGFloat { W - left - right }
    /// 全能搜索框：和 Siri AI 的输入条一样 520×86（27.3 实测，系统定死的，两头全圆，不跟屏幕变：2026-12-11 切到 1680×1050 再量还是 520×86），左右居中；
    /// 上下也和 Siri AI 的输入条一样高：紧贴菜单栏下面（2026-12-02 我要的，截图量的；以前空 14 点，切到 Siri AI 时输入条比搜索框高一截），
    /// 自己占一条，图标网格从它下面 8 点开始排。
    /// 下面的搜索结果、最近拷贝也是这么宽，每行和 Siri AI 的候选一样高（62 点）
    static let siriWidth: CGFloat = 520
    static let siriHeight: CGFloat = 86
    static let rowHeight: CGFloat = 62
    static let clipRowHeight: CGFloat = 64.5   // 最近拷贝每条高一点点（2026-12-11 我定的：最多还是 9 条，面板适当高一些；72、66 看着空，定 64.5）
    var searchRect: CGRect {
        let k = barScale
        let w = min(Geo.siriWidth * k, max(300 * k, areaWidth - 40)), h = Geo.siriHeight * k
        return CGRect(x: areaMidX - w / 2, y: areaTop, width: w, height: h)
    }
    /// 比 13.3 寸 MacBook Air（1440×900，苹果最小的 Mac 屏幕）小的屏幕（iPad 当扩展屏、小投影、分辨率调小了）：
    /// 搜索框和它下面的列表（搜索结果、最近拷贝、「问 AI」的列表）照屏幕小了多少等比缩小，宽、高里按缩得多的那个算，最多缩到六成；
    /// 一样大、更大的屏幕不变。这时 Siri AI 的输入条不跟着缩，切过去会比搜索框大一圈（2026-12-23 我定的）
    var barScale: CGFloat {
        guard W > 0, H > 0 else { return 1 }
        return max(0.6, min(1, W / 1440, H / 900))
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
        var y0 = searchRect.maxY + 8, y1 = dotsY - 26   // 从搜索框下面开始，不和搜索框挤在一起
        // 图标被宽度限住时（8 列、屏幕不够宽）：行距跟着图标收，和 7×5 一样的比例，整块上下居中
        let maxH = CGFloat(rows) * (baseIcon * Geo.rowPitch + labelBlock)
        if y1 - y0 > maxH { let mid = (y0 + y1) / 2; y0 = mid - maxH / 2; y1 = mid + maxH / 2 }
        return CGRect(x: x0, y: y0, width: max(200, x1 - x0), height: max(200, y1 - y0))
    }
    var cell: CGSize { CGSize(width: gridRect.width / CGFloat(cols), height: gridRect.height / CGFloat(rows)) }
    /// 图标大小按「没有程序坞」的整块屏幕算：程序坞在下面、左边、右边，图标都一样大（只是摆的位置让开程序坞）；
    /// 实际格子放不下时才缩
    private var fullW: CGFloat { W * (1 - 2 * 0.061) }
    private var fullH: CGFloat { max(200, H - 36 - 26 - areaTop - 80 * barScale) }   // 搜索框缩小了，省下的高度给图标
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
        let k = barScale   // 小屏幕上面板的留边、文件夹名跟着图标等比缩小
        let pad: CGFloat = 22 * k
        let dotsH: CGFloat = pages > 1 ? 24 : 0
        let pw = CGFloat(fc) * cs.width + pad * 2
        let ph = CGFloat(fr) * cs.height + pad * 2 + dotsH
        let titleH: CGFloat = 60 * k
        let cy = gridRect.midY + titleH / 2 - 10 * k
        var panel = CGRect(x: areaMidX - pw / 2, y: cy - ph / 2, width: pw, height: ph)
        if panel.minY - titleH < areaTop + 8 { panel.origin.y = areaTop + 8 + titleH }
        let title = CGRect(x: areaMidX - 220 * k, y: panel.minY - titleH + 6 * k, width: 440 * k, height: 44 * k)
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

// MARK: - 跟随系统：辅助功能里的「减弱动态效果」「减少透明度」（玻璃、搜索框里的字由系统自己跟着设置走）

enum SystemLook {
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
}

/// 直接放在背景玻璃上的字（图标名字、页码点、文件夹名）：启动台固定深色，和系统「应用程序」窗口深色模式一样纯白
struct Ink: Equatable {
    var opacity = 1.0
    var color: Color { .white }
}


// MARK: - 搜索（⌘空格）：App、文件（含 iCloud 云盘）、网页

struct FileHit: Identifiable, Equatable {
    let id: String        // 完整路径
    let name: String
    let folder: String
    let icon: NSImage
    let isFolder: Bool    // 是文件夹（App 这类包不算）。整理结果时在后台就问好：到主线程上再去问硬盘，文件在断了线的网络盘上时会一直等
    static func == (a: FileHit, b: FileHit) -> Bool { a.id == b.id }
}

/// 搜到的文件：回车 = 拷贝（和最近拷贝一样，回原来的 App 自己 ⌘V 粘贴），⌘↩ = 在访达中显示，空格 = 预览。
/// 回车不直接打开：默认 App 常常不是想要的那个（2026-12-13 我定的）。文件夹照旧：回车在访达里打开它
enum FileOpen {
    static func isFolder(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue && !NSWorkspace.shared.isFilePackage(atPath: path)
    }
}

enum SpotRow: Identifiable {
    case calc(CalcHit)
    case convert(ConvertHit)   // 单位换算
    case fx(FxHit)             // 货币换算
    case site(URL, String)     // 打的是网址：直接打开（网址、打的原样）
    case app(AppInfo)
    case command(SysCommand)   // 系统命令：锁屏、睡眠……
    case setting(SettingHit)
    case define(DefineHit)
    case file(FileHit)
    case content(ContentHit)   // 苹果自带 App 里的内容（备忘录、信息、联系人……）
    case web(String)
    case ask(String)           // 问 AI（设置里开了「问 AI」才有）：打的字直接问
    case paste(PastedFiles)    // 在启动台里 ⌘V 的文件、图片：挑一个 AI 打开
    var id: String {
        switch self {
        case .calc: return "c:"
        case .convert(let c): return "v:" + c.id
        case .fx(let h): return "m:" + h.id
        case .site(let u, _): return "u:" + u.absoluteString
        case .app(let a): return "a:" + a.id
        case .command(let c): return "k:" + c.id
        case .setting(let h): return "s:" + h.id
        case .define(let d): return "d:" + d.word
        case .file(let f): return "f:" + f.id
        case .content(let h): return "x:" + h.id
        case .web(let q): return "w:" + q
        case .ask(let q): return "q:" + q
        case .paste: return "p:"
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

/// 在启动台里 ⌘V 时剪贴板里的文件、图片。只看有几个、叫什么，不读内容：多大、什么格式、收不收由 AI 自己定（2026-12-16 我定的）
struct PastedFiles {
    let stamp: Int      // 那一刻剪贴板的编号：之后又拷了别的就不替人贴进 AI
    let title: String
    let icon: NSImage

    /// 从剪贴板读出来的东西
    struct Raw {
        let stamp: Int
        var files: PastedFiles?   // 文件、图片（名字、图标在后台就取好了）
        var text: String?
        var smart = false         // 拷的是整个词：贴进去时系统会自己补空格
    }
    private static let smartType = NSPasteboard.PasteboardType("NeXT smart paste pasteboard type")

    /// 读剪贴板，只在后台线程叫：远程控制同步过来的内容，对方迟迟不给，会把读的人卡住两分钟。
    /// 文件的名字、图标也在这里取：文件在断了线的网络盘上时，问一句就要等很久。
    /// files = 认不认文件、图片（问 AI 关着、本机没有 AI App 时不认，一律当文字）
    static func fetch(files: Bool) -> Raw {
        let pb = NSPasteboard.general
        var raw = Raw(stamp: pb.changeCount)
        if files {
            let urls = (pb.pasteboardItems ?? []).compactMap { $0.string(forType: .fileURL).flatMap { URL(string: $0) } }
                .map { ($0 as NSURL).filePathURL ?? $0 }   // 访达拷的是「file:///.file/id=…」这种引用：换成真正的路径，才有文件名
            if let first = urls.first {
                let n = urls.count, name = FileManager.default.displayName(atPath: first.path), ws = NSWorkspace.shared
                let icon = n == 1 ? ws.icon(forFile: first.path) : ws.icon(forFiles: urls.map(\.path)) ?? ws.icon(forFile: first.path)
                raw.files = PastedFiles(stamp: raw.stamp, title: n == 1 ? name : L("\(name) 等 \(n) 个文件", "\(name) and \(n - 1) more", "\(name) y \(n - 1) más", "\(name) و\(n - 1) أخرى"),
                                        icon: IconStore.small(icon, side: 64))
                return raw
            }
            // 图片本身（截图、网页里拷的图）。Word、表格里拷的字也会带一张图：有字就当文字
            if pb.availableType(from: [.string]) == nil, NSImage.canInit(with: pb), let img = NSImage(pasteboard: pb) {
                _ = img.representations   // 图在这里就读完，回到主线程不再碰剪贴板
                raw.files = PastedFiles(stamp: raw.stamp, title: L("拷贝的图片", "Copied image", "Imagen copiada", "الصورة المنسوخة"), icon: img)
                return raw
            }
        }
        raw.text = pb.string(forType: .string)
        raw.smart = pb.types?.contains(smartType) ?? false
        return raw
    }

    /// 把后台读好的字贴进字框：放到一块自己的剪贴板上，让系统照平常的粘贴贴进去（换行、撤销都归系统管）
    static func paste(_ raw: Raw, into tv: NSTextView) {
        guard let text = raw.text, !text.isEmpty else { return }
        let pb = NSPasteboard.withUniqueName()
        pb.declareTypes(raw.smart ? [.string, smartType] : [.string], owner: nil)
        pb.setString(text, forType: .string)
        if raw.smart { pb.setData(Data(), forType: smartType) }
        _ = tv.readSelection(from: pb, type: .string)
        pb.releaseGlobally()
    }
}

/// 「问 AI」右边列表里的一项：本机一个 AI App
struct AskChoice: Identifiable, Equatable { let id: String; let name: String; let url: URL }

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
    var page = 0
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
    case clipFile(Int)   // 拆开后右边的一个文件
    case askRow(Int)           // 「问 AI」右边 AI 列表里的一项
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

    private var points: CGFloat = 128   // 现在这批图标问系统要的是哪一档（128 点 = 256 像素，256 点 = 512 像素）

    /// need：图标在屏幕上最大要多少像素（图标大小 × 屏幕倍数，留一点放大的余量）。大屏幕上不够了就换大一档重取
    func load(_ apps: [AppInfo], need: CGFloat = 256) {
        let want: CGFloat = need > 256 ? 256 : 128
        if want > points { points = want; mtimes = [:] }
        let pts = points
        let todo = apps.filter { mtimes[$0.id] != $0.mtime }
        guard !todo.isEmpty else { return }
        for a in todo { mtimes[a.id] = a.mtime }
        queue.async {
            var batch: [String: NSImage] = [:]
            for (i, a) in todo.enumerated() {
                batch[a.id] = Self.render(a.url.path, points: pts)
                if batch.count >= 30 || i == todo.count - 1 {
                    let b = batch
                    batch = [:]
                    DispatchQueue.main.async { self.images.merge(b) { $1 } }
                }
            }
        }
    }

    /// 系统自己出的图标位图：按要的大小选好的那一张（16 位、广色域，和程序坞、访达里是同一张），原样拿来用，不自己重画。
    /// 在后台先取好：系统给的图标要到第一次画时才真去出图，放主线程上会顿
    static func system(_ src: NSImage, points: CGFloat) -> CGImage? {
        var r = NSRect(x: 0, y: 0, width: points, height: points)
        guard let cg = src.cgImage(forProposedRect: &r, context: nil, hints: nil) else { return nil }
        return cg.width <= Int(points) * 4 ? cg : nil   // 不是系统图标（一张很大的图）：不整张留着
    }

    static func render(_ path: String, points: CGFloat = 128) -> NSImage {
        let src = NSWorkspace.shared.icon(forFile: (path as NSString).resolvingSymlinksInPath)   // 替身按真身取图标，不带替身的小箭头
        if let cg = system(src, points: points) { return NSImage(cgImage: cg, size: NSSize(width: 128, height: 128)) }
        return small(src, side: 128)
    }

    /// 搜索列表里的小图标（文件、系统设置、App 内容）：先在后台画成图片。系统给的图标要到第一次画出来时才去问系统要，
    /// 放在主线程上画，每个都要等系统回话，打字时一卡一卡的
    static func small(_ src: NSImage, side: CGFloat = 32) -> NSImage {
        if let cg = system(src, points: side) { return NSImage(cgImage: cg, size: NSSize(width: side, height: side)) }
        // 系统没有现成合适的（不是图标的大图）：缩成小图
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
    @Published var labelInk: Ink? = Ink()   // 图标名字、页码点、文件夹名：启动台固定深色，白字
    @Published var currentPage = 0 { didSet { if currentPage != oldValue { host?.pageChanged() } } }
    /// 手指拖着翻页时偏了多少（点）。不经过 SwiftUI：图标层自己用系统图层动画挪（翻页时整屏图标不用每一帧重算）
    var pageDrag: CGFloat = 0
    @Published var query = "" { didSet { if query != oldValue { updateResults(); host?.syncDim(); if openedForClips && !searching && !clipOpen { openClips() } } } }
    @Published private(set) var results: [AppInfo] = []
    @Published var selected: Int?
    @Published var editing = false { didSet { if editing && !oldValue { jigglePages = currentPage...currentPage } } }
    @Published var jigglePages: ClosedRange<Int> = 0...0   // 编辑时只有看得见的这几页抖（当前页永远抖），翻页、拖动时连着经过的页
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
    @Published var handoff = false              // 正在交给 Siri AI：别的都淡掉，只留搜索框原地等它的输入条盖上来
    @Published var handoffText = false          // Siri AI 的输入条已经盖上来：搜索框里的字、光标马上藏掉，玻璃再垫一会儿
    /// 在启动台里 ⌘V 的文件、图片（和搜索结果共用一套列表）；打字、Esc、关启动台就没了
    @Published var pasted: PastedFiles? { didSet { if (pasted == nil) != (oldValue == nil) { if pasted == nil { askPick = nil }; host?.syncDim(); if openedForClips && !searching && !clipOpen { openClips() } } } }
    @Published var searchActive = false         // 搜索框打开了（直接打字、按回车进来）；默认方向键在图标里选
    @Published var clipFold: CGFloat = 0 { didSet { if clipFold != oldValue { host?.syncDim(animated: clipFold == 0) } } }   // 最近拷贝开着时双指往下拉还没拉够：收起了多少（0～1）
    var openedForSearch = false                 // 用 ⌘空格 打开的：Esc 直接关掉
    @Published var clipOpen = false {   // 搜索框下面的「最近拷贝」
        didSet {
            guard clipOpen != oldValue else { return }
            host?.syncDim()
            guard !clipOpen else { return }
            if clipSub != nil { clipSub = nil; clipSubCovered = false; listDX = 0 }   // 收起时拆开的也收，列表摆回原处
            host?.clipsClosed()   // 预览开着一起收
        }
    }
    /// 列表旁边开着预览时，搜索结果、最近拷贝的列表往左挪多少（0 = 在搜索框正下面）。搜索框不动
    @Published var listDX: CGFloat = 0
    // 用「最近拷贝」快捷键打开的：不显示图标和页码点（Siri 玻璃背景、搜索框、程序坞、菜单栏照常），中间不夹一层启动台；
    // 点完一条、Esc、点面板外面、往下拉收起、再按一次快捷键 都直接关掉，回到原来的 App（2026-12-11 我定的）。
    // 在这里打字照常搜索，删光了字又回到最近拷贝
    @Published var openedForClips = false
    @Published var clipSelected = 0
    /// 最近拷贝里拆开的那条（一次拷的好几个文件，按 → 拆开）：里面的文件一个一行列在右边原来放预览的地方；nil = 没拆开（2026-12-12 我定的）
    @Published var clipSub: UUID?
    @Published var clipSubSelected = 0   // 右边选中的是第几个文件
    @Published var clipSubTop = 0        // 文件多于一屏时，右边最上面那行是第几个文件（↑↓ 跟着滚）
    @Published var clipSubCovered = false   // 右边的文件正在预览：预览盖在文件列表上，列表先不画（预览的玻璃是透的，底下的字会透上来）
    let clips = ClipboardHistory.shared
    @Published var fileHits: [FileHit] = []
    /// 文件、App 内容这两样是晚一点才到的：现在列着的是搜哪几个字搜到的
    private var fileHitsFor = "", contentHitsFor = ""
    @Published var calcHit: CalcHit?
    @Published var convertHits: [ConvertHit] = []
    @Published var fxHits: [FxHit] = []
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
    // 「问 AI」那一行右边的 AI 列表（本机装了、启动台+ 认得的 AI App）：选到「问 AI」就出来，默认的那个打勾
    @Published var askChoices: [AskChoice] = []
    @Published var askPick: Int?                // 正在右边列表里选第几个；nil = 还在左边的结果列表里
    private var askFrom: Int?                   // 进右边列表之前左边选着第几条（回来时放回去）
    @Published var spotKeyed = false            // 打字后自己选过（↑↓，或预览开着时单击）：这时选着文件按空格 = 预览
    @Published var spotPointed = false          // 打字后挪过鼠标指到某一条：指着文件按空格也是预览（指着别的照常打空格，免得打着字误开 App）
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
    var grabOffset = CGPoint.zero
    var dragSource = (page: 0, index: 0)
    var editingByDrag = false
    var landing = false
    private var dwellTimer: Timer?
    private var pendingTarget: DragTarget?
    private var dwellPoint: CGPoint?           // 这次「停一下」从哪儿开始算的（挪空位要停稳才算）
    private var edgeTimer: Timer?
    private var edgeDir = 0

    init(settings: AppSettings) { self.settings = settings }

    var searching: Bool { pasted != nil || !query.trimmingCharacters(in: .whitespaces).isEmpty }
    var pageCount: Int { max(1, pages.count) }

    // MARK: 启动

    func bootstrap() {
        Fx.warm()
        FxRates.shared.onUpdate = { [weak self] in self?.fxArrived() }
        let list = AppScanner.scan()
        let old = LayoutStore.load()
        if old == nil, FileManager.default.fileExists(atPath: Store.layoutURL.path) {
            // 文件在、但读不出来（坏了）：先挪到一边留着，别被下面的默认布局盖掉
            let bad = Store.layoutURL.deletingLastPathComponent().appendingPathComponent(".layout.unreadable.json")
            try? FileManager.default.removeItem(at: bad)
            try? FileManager.default.moveItem(at: Store.layoutURL, to: bad)
            Store.log("排列文件读不出来，原件留在 \(bad.path)，这次按新装排成默认布局")
        }
        if let saved = old {
            pages = saved.pages
            ghosts = saved.ghosts
            fresh = saved.fresh
            mtimes = saved.mtimes
        } else {
            pages = defaultPages(list)   // 新装一律默认布局；自适应布局由用户自己在设置里点
        }
        applyScan(list, forceSave: true)
        if old == nil { settings.data.defaultLayoutDone = true } else { moveToDefaultOnce(list) }
    }

    /// 老用户更新后第一次打开（只做一次）：以前新装时会自动按使用情况排，很多 App 被收进「其他」。
    /// 先把现在的排列和设置备份到「下载」文件夹，再换成默认布局；不满意可以在设置 →「从备份恢复…」选那份文件换回来。
    /// 备份写不出去就不换（原来的排列不动），下次打开再试
    private func moveToDefaultOnce(_ list: [AppInfo]) {
        guard !settings.data.defaultLayoutDone, let data = backupData() else { return }
        let name = L("启动台+ 更新前备份 ", "Launchpad+ Backup Before Update ", "Copia de Launchpad+ antes de actualizar ", "نسخة \u{2066}Launchpad+\u{2069} قبل التحديث ")
        // 写文件放后台：第一次往「下载」里写，系统可能先问一次权限，等人点的时候启动台+ 不能卡着
        DispatchQueue.global(qos: .userInitiated).async {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HHmmss"
            let file = name + f.string(from: Date()) + ".json"
            var saved: URL?
            // 「下载」不让写（没给权限）：退一步存到启动台+ 自己的数据文件夹
            for dir in [FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first, Store.dir].compactMap({ $0 }) {
                let url = dir.appendingPathComponent(file)
                do {
                    try data.write(to: url, options: .atomic)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                    saved = url
                    break
                } catch { Store.log("更新前备份排列写不进 \(dir.path)：\(error.localizedDescription)") }
            }
            DispatchQueue.main.async {
                guard let saved, !self.settings.data.defaultLayoutDone else { return }
                self.settings.data.defaultLayoutDone = true
                self.apply(self.defaultPages(list), list)
                Store.log("更新后换成默认布局，原来的排列和设置备份在 \(saved.path)")
            }
        }
    }

    private var lastScan: Int?   // 上一次扫描结果的指纹（每个 App 的路径、名字、改动时间……全算在内）
    func rescan() {
        DispatchQueue.global(qos: .userInitiated).async {
            let list = AppScanner.scan()
            let sig = list.hashValue
            DispatchQueue.main.async {
                // 和上次一样（没装、没卸、没更新）：排列不用整个再算一遍、图标也不用跟着重画。
                // 每次打开启动台都扫一次，结果正好在打开的半路上回来，App 多的电脑上要占主线程几十毫秒，会顿一下
                if sig == self.lastScan, self.draggingID == nil, !self.landing {
                    self.dropOpenedMarks()
                    self.loadIcons(list)
                    return
                }
                self.lastScan = sig
                self.applyScan(list)
            }
        }
    }

    /// 蓝点：正开着的（已经在别处打开过了）去掉
    private func dropOpenedMarks() {
        guard !fresh.isEmpty else { return }
        let open = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
        let kept = fresh.filter { !open.contains($0) && !open.contains(($0 as NSString).resolvingSymlinksInPath) }
        if kept != fresh { fresh = kept; save() }
    }

    /// 图标按现在最大的屏幕取（换了更大的屏幕才重取，没变什么都不做）
    private func loadIcons(_ list: [AppInfo]) {
        icons.load(list, need: geo.iconSize * 1.15 * (NSScreen.screens.map(\.backingScaleFactor).max() ?? 2))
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
                        ghosts[a] = Ghost(page: p, index: i, folderID: f.id, folderIndex: j, bundleID: apps[a]?.bundleID ?? ghosts[a]?.bundleID,
                                          folderName: f.apps.count == 2 ? f.name : nil, mate: f.apps.count == 2 ? f.apps[1 - j] : nil)
                    }
                }
            }
        }
        apps = map
        // 新装、更新过的 App 记下来，名字前加蓝点。系统自带的不算（系统升级会全变）：/System 下面的，
        // 和「应用程序」里指向系统的替身（Safari、反馈助理）
        let firstTime = mtimes.isEmpty
        var marksChanged = false
        func system(_ id: String) -> Bool { id.hasPrefix("/System/") || (id as NSString).resolvingSymlinksInPath.hasPrefix("/System/") }
        for a in list where !system(a.id) {
            let t = a.mtime.timeIntervalSince1970
            if let old = mtimes[a.id] {
                if t > old + 1 { fresh.insert(a.id); marksChanged = true }
            } else if !firstTime {
                fresh.insert(a.id)
                marksChanged = true
            }
            if mtimes[a.id] != t { mtimes[a.id] = t; marksChanged = true }
        }
        // 不留蓝点的：卸掉了的、系统自带的、正开着的（已经在别处打开过了：程序坞、⌘Tab、搜索）
        let open = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
        let keptFresh = fresh.filter { map[$0] != nil && !system($0) && !open.contains($0) && !open.contains(($0 as NSString).resolvingSymlinksInPath) }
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
            } else if let g, let fid = g.folderID, let name = g.folderName, let m = g.mate, let loc = locate(Item.app(m).id, in: ps) {
                // 原来的两人文件夹在它不在时拆掉了（App 更新时会短暂消失）：另一个还单独摆着，就合回原来的文件夹
                ps[loc.page][loc.index] = .folder(Folder(id: fid, name: name, apps: g.folderIndex == 0 ? [a.id, m] : [m, a.id]))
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
        // 开着的文件夹被拆掉了（里面的 App 删到只剩 1 个）：收起，不然背景一直又暗又糊像卡住
        if let fid = openFolderID {
            if findFolder(fid) == nil { closeFolder() }
            else if folderPage >= folderGeo.pages { folderPage = max(0, folderGeo.pages - 1) }   // 里面少了、页数变少：退到最后一页，不然面板是空的
        }
        loadIcons(list)
        if searching { updateResults() }
    }

    func save() {
        LayoutStore.save(pages: pages, ghosts: ghosts, fresh: fresh, mtimes: mtimes)
    }

    /// 这个 App 在别处打开了（程序坞、⌘Tab、搜索）：也算打开过，蓝点去掉
    func opened(_ path: String) {
        let hit = fresh.filter { $0 == path || ($0 as NSString).resolvingSymlinksInPath == path }
        guard !hit.isEmpty else { return }
        fresh.subtract(hit)
        save()
    }

    // MARK: 备份：排列 + 设置（快捷键、搜索开关、搜索时不显示的 App、登录时打开、菜单栏……）
    // 只有手动备份：用户自己点「备份排列和设置…」存到想放的地方；恢复时按 App 的身份认，还没装的装好后回原位

    /// 写一份备份：每个 App 记路径、身份（Bundle ID）和名字，换电脑、App 挪了位置也认得出来；设置一起写进去
    func backupData() -> Data? {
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
        return try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    func exportLayout(to url: URL) throws {
        guard let data = backupData() else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)   // 只有自己能读
    }

    /// 从备份恢复排列和设置（现在的不自动留底，确认框里提醒先点备份）；还没装的 App 记成「回来后放回原位」；老备份（只有排列）设置不动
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
        // 先恢复设置：每页放几个跟着设置走，后面整理分页要按备份里的算（不然 8 列的一页会被按 7 列拆成两页）
        if let s = obj["settings"] as? [String: Any] { Self.restoreSettings(s) }
        pages = ps
        ghosts = newGhosts
        currentPage = 0
        applyScan(list, forceSave: true)
        return true
    }

    /// 只是程序自己记的状态（问过没有、接管过没有），不跟着备份走
    private static let internalKeys: Set<String> = ["didTakeOver", "askedPermissions", "askedLogin", "guideDismissed", "defaultLayoutDone"]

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
        for (k, v) in s where !internalKeys.contains(k) && k != "openAtLogin" && k != "askai" { cur[k] = v }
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
        let all = apps
        Self.badgeQueue.async { [weak self] in
            var byBundle: [String: [String]] = [:]
            for a in all.values { if let b = a.bundleID { byBundle[b, default: []].append(a.id) } }
            var out: [String: String] = [:]
            Badges.reloadNotificationPrefs()
            for ra in NSWorkspace.shared.runningApplications where ra.activationPolicy == .regular {
                guard let label = Badges.label(for: ra) else { continue }
                if let p = ra.bundleURL?.path, all[p] != nil { out[p] = label }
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

    /// 默认布局的「其他工具」文件夹除了系统「实用工具」，还收这些不常用的系统 App（按身份认，换语言也对），按顺序补到放满一页；越靠后越先被挤到外面
    static let otherFolderExtras = [
        "com.apple.apps.launcher", "com.apple.exposelauncher", "com.apple.backup.launcher", "com.apple.FontBook", "com.apple.Image_Capture",
        "com.apple.Dictionary", "com.apple.Stickies", "com.apple.calculator", "com.apple.Automator",
        "com.apple.QuickTimePlayerX", "com.apple.Preview", "com.apple.PhotoBooth", "com.apple.Chess",
        "com.apple.stocks", "com.apple.weather", "com.apple.helpviewer", "com.apple.Passwords",
        "com.apple.findmy", "com.apple.freeform", "com.apple.AddressBook",
        "com.apple.games", "com.apple.GenerativePlaygroundApp", "com.apple.journal", "com.apple.news",
        "com.apple.Home", "com.apple.ScreenContinuity", "com.apple.clock", "com.apple.podcasts",
        "com.apple.TV", "com.apple.iBooksX", "com.apple.VoiceMemos", "com.apple.mobilephone",
    ]

    /// 默认布局（给新电脑、新用户：不看使用记录）：只建一个「其他工具」文件夹，放搜索里屏蔽的 App、实用工具和不常用的系统 App，放满一页（放不下的留外面）；
    /// 终端、快捷指令、常用的系统 App 和所有第三方 App 都摆在外面：系统自带的在前，各自按名称
    func defaultPages(_ list: [AppInfo]) -> [[Item]] {
        let sorted = list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // 搜索里屏蔽的 App（设置 → 搜索 →「搜索时不显示这些 App」）= 不喜欢的：一定放进文件夹，先占位置，剩下的位置再按顺序给实用工具和不常用的系统 App
        let hidden = sorted.filter { HiddenApps.isHidden($0) }
        let util = sorted.filter { ($0.id.hasPrefix("/System/Applications/Utilities/") || $0.id.hasPrefix("/Applications/Utilities/")) && $0.bundleID != "com.apple.Terminal" }
        let extras = Self.otherFolderExtras.compactMap { b in sorted.first { $0.bundleID == b } }
        // 一个 App 只算一次（屏蔽的里面也有实用工具、小工具），补到放满一页为止
        var inFolder = Set(hidden.map { $0.id })
        for a in util + extras where inFolder.count < geo.perPage { inFolder.insert(a.id) }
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

    /// 设置里的「默认布局」：排回新电脑的样子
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

    /// 换上新的排列
    func apply(_ newPages: [[Item]], _ list: [AppInfo]) {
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
                t.page = p
                if case .merge(let mp, let mi, _, _) = target, mp == p, mi == i { t.merge = true }
                if draggingID == nil, openFolderID == nil, p == currentPage, selected == i { t.selected = true }
                if draggingID == nil, openFolderID == nil, picked.contains(item.id) { t.picked = true }
                out.append(t)
            }
            if let g = gap, let d = draggingID, g < per {
                var c = geo.center(g); c.x += CGFloat(p) * W
                out.append(Tile(id: d, item: dragItem ?? .app(d), center: c, page: p, hidden: true))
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
        spotKeyed = false
        spotPointed = false
        askPick = nil
        askFrom = nil
        if !q.isEmpty && askChoices.isEmpty { refreshAskChoices() }
        if !q.isEmpty && clipOpen { clipOpen = false }
        if !q.isEmpty && pasted != nil { pasted = nil }   // 接着打字：照常搜索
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
        NSWorkspace.shared.openApplication(at: a.url, configuration: cfg) { [weak self] app, err in
            // 回话在后台线程上
            if let err {
                Store.log("打开失败 \(a.name)：\(err.localizedDescription)")
                DispatchQueue.main.async { self?.host?.launchFailed() }
            } else if let app {
                DispatchQueue.main.async { LaunchFollow.notNew(app) }
            }
        }
        host?.hide(.launch, deactivate: false)
    }

    func setEditing(_ on: Bool) {
        if !on { editingByDrag = false }
        guard editing != on else { return }
        withAnimation(.smooth(duration: 0.15)) { editing = on }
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
        withAnimation(dropSpring) { pages = normalized(ps) }   // 拆开的图标弹簧散开、后面的补上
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
        withAnimation(.smooth(duration: 0.14)) { drag.labelOpacity = 0 }
        // 一起拖的从网格里拿掉，剩下的弹簧补位；它们的替身同时从原位飞到鼠标下面叠成一摞。
        // 「拖的是哪个」「拿掉哪些」「空位在哪」放在同一个弹簧里一起变：分开变的话第一帧后面的图标会先瞬移一格再补位
        let spring = dropSpring
        withAnimation(others.isEmpty ? nil : spring) {
            draggingID = item.id
            lifted = ids
            target = folderID == nil ? .gap(page: page, index: at) : .folderGap(at)
        }
        if !others.isEmpty { withAnimation(spring) { drag.gather = 1 } }
        if !editing { editingByDrag = true; withAnimation(.smooth(duration: 0.15)) { editing = true } }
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

    private var pickAnim: Animation { .smooth(duration: 0.14) }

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
        withAnimation(.smooth(duration: 0.18)) { marquee = nil }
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
            // 文件夹本来就是往里放东西的：认的范围比 App 大一圈，好放
            var half = geo.iconSize * (list[s].folder != nil ? 0.75 : 0.62)
            // 已经认了要放进这个图标（它变大了）：手稍微带出去一点也还算，松手那一下不会又取消掉
            if case .merge(_, _, let tid, _) = target, tid == list[s].id { half = geo.iconSize * 0.85 }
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
        propose(.gap(page: page, index: want), delay: 0.2, rest: p)
    }

    /// rest：要真的停下来才算（挪空位用）。还在走（离开始计时的地方超过 6 点）就重新计时：
    /// 不然拖着图标慢慢靠近一个文件夹时，还没到它正中间，它就先被让到旁边去了，怎么都放不进去
    private func propose(_ t: DragTarget, delay: TimeInterval, rest p: CGPoint? = nil) {
        if pendingTarget == t, dwellTimer != nil {
            guard let p, let from = dwellPoint, hypot(p.x - from.x, p.y - from.y) > 6 else { return }
        }
        dwellTimer?.invalidate()
        pendingTarget = t
        dwellPoint = p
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
        dwellPoint = nil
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
        let pending = pendingTarget
        cancelDwell()
        stopEdgeFlip()
        guard draggingID != nil, !landing else { return }
        // 松手时正在一个文件夹上、还没等到它变大：也算放进去（和访达一样，拖到文件夹上松手就进去）。
        // 拖到 App 上还是要等它变大才合成新文件夹，免得挪位置时路过松手误合
        if let pending, case .merge(_, _, let tid, _) = pending, tid.hasPrefix("folder:") { withAnimation(dropSpring) { target = pending } }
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
        if landing { finishLanding() }   // 已经松手、正在落位（这时关启动台）：照松手的位置落好，不丢这次挪动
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
        currentPage = max(0, min(currentPage, pages.count - 1))   // 拖到最后一页右边临时翻出的空页去掉了：别停在不存在的那一页上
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

    /// keepClips：接着就要打开最近拷贝（⌥V）。收到一半又按时面板还在屏幕上，先关再开会闪没一下，留着不动
    func prepareForShow(keepClips: Bool = false) {
        openedForClips = false   // 放最前面：下面清空搜索字时不再自动打开最近拷贝
        refreshAskChoices()   // 后来装的、卸的 AI App，设置里另挑的：跟上
        SettingsIndex.shared.load()
        ContentSearch.shared.warm()
        WebSearch.refresh()   // 浏览器里换了搜索引擎跟着变
        cancelDrag()
        picked = []
        marquee = nil
        searchActive = false
        openedForSearch = false
        if !keepClips { clipOpen = false }
        query = ""
        pasted = nil
        searchField?.stringValue = ""
        selected = nil
        openFolderID = nil
        renaming = false
        editing = false
        editingByDrag = false
        pageDrag = 0
        folderDrag = 0
        currentPage = max(0, min(currentPage, pages.count - 1))
        host?.pageJump()
    }
    func afterHide() {
        openedForClips = false
        cancelDrag()
        picked = []
        marquee = nil
        searchActive = false
        clipOpen = false
        stopFileSearch()
        fileHits = []
        calcHit = nil
        convertHits = []
        fxHits = []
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
        pasted = nil
        searchField?.stringValue = ""
        pageDrag = 0
        host?.pageJump()
    }

    // MARK: ⌘空格 搜索

    /// 下拉列表的位置：最佳匹配、计算器、换算、网站、应用程序、货币换算、系统命令、快捷指令、系统设置、联系人、词典、备忘录、信息、日历、提醒事项、Safari、网页、文件与文件夹；
    /// 「在网上搜索」放在文件上面（文件多又杂，放最底下要翻过一长串才到）；「问 AI」紧挨着它，谁在上面看设置 → 搜索 里「排在前面」；
    /// 最佳匹配是这几个字以前常选的那一条（App、系统设置、系统命令），放最上面，回车就是它；它原来那组里不再重复出现；
    /// 屏幕放不下时先把 App 内容每类减到 2 条、应用程序减到 5 个，再减到 1 条、3 个，最后从下往上去掉几类；剩下的地方都给文件
    var spotLayout: SpotLayout {
        var lay = SpotLayout()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty || pasted != nil else { return lay }
        let sr = geo.searchRect.offsetBy(dx: listDX, dy: 0)   // 旁边开着预览时整个列表往左挪
        let k = geo.barScale   // 小屏幕上整个列表跟着搜索框等比缩小
        let rowH = Geo.rowHeight * k, headH = 28 * k, pad = 8 * k
        let top = sr.maxY + 8 * k
        if let pasted {   // 粘贴的文件、图片：只有这一行，右边是 AI 列表
            lay.headers = [(L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي"), CGRect(x: sr.minX + 18 * k, y: top + pad, width: sr.width - 36 * k, height: headH))]
            lay.rows = [(.paste(pasted), CGRect(x: sr.minX + pad, y: top + pad + headH, width: sr.width - pad * 2, height: rowH))]
            lay.panel = CGRect(x: sr.minX, y: top, width: sr.width, height: pad * 2 + headH + rowH)
            return lay
        }
        let maxH = geo.H - geo.bottom - top - 36
        let topID = topRow?.id
        let best = topRow.map { [$0] } ?? []
        let calc = calcHit.map { [SpotRow.calc($0)] } ?? []
        let conv = convertHits.map { SpotRow.convert($0) }
        let fx = fxHits.map { SpotRow.fx($0) }
        let site = siteHit.map { [SpotRow.site($0, q)] } ?? []
        var apps = Array(results.lazy.filter { "a:" + $0.id != topID }.prefix(8)).map { SpotRow.app($0) }
        let cmds = commandHits.map { SpotRow.command($0) }.filter { $0.id != topID }
        let sets = settingHits.map { SpotRow.setting($0) }.filter { $0.id != topID }
        let def = defineHit.map { [SpotRow.define($0)] } ?? []
        let web = SpotKind.web.isOn ? [SpotRow.web(q)] : []
        let ask = AppSettings.shared.data.askOn ? [SpotRow.ask(q)] : []
        func rows(_ k: SpotKind) -> [SpotRow] { (contentHits[k] ?? []).prefix(3).map { SpotRow.content($0) } }
        // 「在网上搜索」和「问 AI」谁在上面：看设置
        let webGroup = (title: L("网页", "Web", "Web", "الويب"), rows: web, content: false)
        let askGroup = (title: L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي"), rows: ask, content: false)
        let pair = AppSettings.shared.data.askFirst ? (askGroup, webGroup) : (webGroup, askGroup)
        // 每一组：标题、内容；App 内容的组可以缩
        let appsTitle = L("应用程序", "Applications", "Aplicaciones", "التطبيقات")
        var groups: [(title: String, rows: [SpotRow], content: Bool)] = [
            (L("最佳匹配", "Top Hit", "Mejor resultado", "أفضل نتيجة"), best, false),
            (L("计算器", "Calculator", "Calculadora", "الآلة الحاسبة"), calc, false),
            (L("换算", "Conversion", "Conversión", "التحويل"), conv, false),
            (L("网站", "Website", "Sitio web", "موقع ويب"), site, false),
            (appsTitle, apps, false),
            (L("货币换算", "Currency", "Divisas", "العملات"), fx, false),   // 排在 App 后面：打 12306 这类数字开 App 不受影响
            (SpotKind.commands.title, cmds, false),
            (SpotKind.shortcuts.title, rows(.shortcuts), true),
            (L("系统设置", "System Settings", "Ajustes del Sistema", "إعدادات النظام"), sets, false),
            (SpotKind.contacts.title, rows(.contacts), true),
            (L("词典", "Dictionary", "Diccionario", "القاموس"), def, false),
            (SpotKind.notes.title, rows(.notes), true),
            (SpotKind.messages.title, rows(.messages), true),
            (SpotKind.mail.title, rows(.mail), true),
            (SpotKind.events.title, rows(.events), true),
            (SpotKind.reminders.title, rows(.reminders), true),
            (L("Safari", "Safari"), rows(.safari), true),
            (SpotKind.browsers.title, rows(.browsers), true),
            pair.0,
            pair.1,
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
            lay.headers.append((g.title, CGRect(x: sr.minX + 18 * k, y: y, width: sr.width - 36 * k, height: headH)))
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

    struct ClipLayout {
        var panel = CGRect.zero; var rows: [CGRect] = []; var empty = CGRect.zero
        var sub = CGRect.zero; var subRows: [CGRect] = []   // 拆开后右边的文件列表
        var subCovers = false                               // 屏幕太窄，右边放不下：文件列表盖在左边列表的位置上
    }

    var clipLayout: ClipLayout {
        var lay = ClipLayout()
        let sr = geo.searchRect.offsetBy(dx: listDX, dy: 0)   // 旁边开着预览时整个列表往左挪
        let k = geo.barScale   // 小屏幕上整个列表跟着搜索框等比缩小
        let pad = 8 * k
        let top = sr.maxY + 8 * k
        var y = top + pad   // 不要「最近拷贝」那行小标题（2026-12-11 我定的：用的人都知道，不占地方），第一条直接从上面开始
        // 每条 64.5 点；屏幕矮放不下 9 条时每条往 62 点缩，再放不下才少放几条（多出来的还记着，屏幕大了又显示）
        let avail = geo.H - geo.bottom - 24 - y - pad
        let rowH = max(Geo.rowHeight * k, min(Geo.clipRowHeight * k, (avail / CGFloat(ClipboardHistory.shown)).rounded(.down)))
        let room = Int(avail / rowH)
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
        if let files = clipSubFiles {
            // 拆开了：里面的文件一个一行摆在右边原来放预览的地方，最多 9 行（多的 ↑↓ 滚）；屏幕太窄放不下就盖在左边列表的位置上
            let c = splitColumns()
            let x = c?.paneX ?? sr.minX, w = c?.paneW ?? sr.width
            let m = max(1, min(ClipboardHistory.shown, room, files.count))
            var sy = top + pad
            for _ in 0..<m {
                lay.subRows.append(CGRect(x: x + pad, y: sy, width: w - pad * 2, height: rowH))
                sy += rowH
            }
            lay.sub = CGRect(x: x, y: top, width: w, height: sy - top + pad)
            lay.subCovers = c == nil
        }
        return lay
    }

    /// 左右分开时：左边列表、右边那块的横向位置（窗口坐标）；屏幕太窄放不下是 nil
    private func splitColumns() -> (listX: CGFloat, paneX: CGFloat, paneW: CGFloat)? {
        let g = geo, f = g.searchRect
        let gap: CGFloat = 20, margin: CGFloat = 24
        let listX = max(g.left + margin, g.areaMidX - gap / 2 - f.width)
        let paneX = listX + f.width + gap
        let paneW = min(f.width, g.W - g.right - margin - paneX)
        return paneW >= 320 * g.barScale ? (listX, paneX, paneW) : nil
    }

    /// 列表里按空格预览（2026-12-12 我定的）：列表挪到左边，预览放右边，以屏幕中线左右分开；搜索框不动，留在两块正上方。
    /// 预览和列表一样宽、顶上对齐，至少有 9 条最近拷贝那么高（列表短时也看得清）。
    /// 返回列表要挪多少、预览那块在哪（窗口坐标，左上角起）；屏幕太窄放不下就是 nil，预览照系统自己的摆法
    func previewSplit() -> (dx: CGFloat, pane: CGRect)? {
        guard let c = splitColumns() else { return nil }
        let g = geo, f = g.searchRect, k = g.barScale, pad = 8 * k
        let top = f.maxY + 8 * k
        let avail = g.H - g.bottom - 24 - top
        let rowH = max(Geo.rowHeight * k, min(Geo.clipRowHeight * k, ((avail - pad * 2) / CGFloat(ClipboardHistory.shown)).rounded(.down)))
        let full = pad * 2 + rowH * CGFloat(ClipboardHistory.shown)
        let list = searching ? spotLayout.panel.height : clipLayout.panel.height
        return (c.listX - f.minX, CGRect(x: c.paneX, y: top, width: c.paneW, height: min(avail, max(list, full))))
    }

    func openClips(animated: Bool = true) {
        clipSelected = 0
        clipSub = nil
        clipFold = 0
        if animated { withAnimation(.smooth(duration: 0.16)) { clipOpen = true } } else { clipOpen = true }
    }
    func closeClips() {
        withAnimation(.smooth(duration: 0.14)) { clipOpen = false }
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
        clipSelected = idx   // 按数字拷的：关掉的那一下看得到拷的是哪条
        clips.copy(item)
        host?.hide(.dismiss)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.clips.moveToFront(item) }
    }

    // MARK: 最近拷贝里拆开一次拷的好几个文件（→ 拆开、← 收起，2026-12-12 我定的）

    /// 拆开的那条里的文件（没拆开、那条已经不在了是 nil）
    var clipSubFiles: [URL]? {
        guard let id = clipSub, let c = clips.items.first(where: { $0.id == id }), c.files.count > 1 else { return nil }
        return c.files
    }
    /// 拆开的是左边第几条
    var clipSubParent: Int? { clipSub.flatMap { id in clips.items.firstIndex { $0.id == id } } }
    /// 选中的这条能拆开：一次拷的好几个文件
    var clipCanSplit: Bool {
        clipSub == nil && clipSelected < clipLayout.rows.count && clips.items.indices.contains(clipSelected) && clips.items[clipSelected].files.count > 1
    }
    /// 拆开选中的那条，停在第 file 个文件上
    func clipSplit(at file: Int = 0) {
        guard clipCanSplit else { return }
        let c = clips.items[clipSelected]
        clipSubSelected = max(0, min(c.files.count - 1, file))
        clipSubTop = 0
        clipSub = c.id
        clipSubScroll()
    }
    func clipSubMove(_ d: Int) {
        guard let files = clipSubFiles else { return }
        clipSubSelected = max(0, min(files.count - 1, clipSubSelected + d))
        clipSubScroll()
    }
    /// 选中的那个文件要露在右边那几行里
    private func clipSubScroll() {
        guard let files = clipSubFiles else { return }
        let vis = max(1, clipLayout.subRows.count)
        if clipSubSelected < clipSubTop { clipSubTop = clipSubSelected }
        else if clipSubSelected >= clipSubTop + vis { clipSubTop = clipSubSelected - vis + 1 }
        clipSubTop = max(0, min(clipSubTop, files.count - vis))
    }
    /// 右边点到的是第几个文件
    func clipSubHit(_ p: CGPoint) -> Int? {
        guard let files = clipSubFiles, let r = clipLayout.subRows.firstIndex(where: { $0.contains(p) }) else { return nil }
        let i = clipSubTop + r
        return i < files.count ? i : nil
    }
    /// 右边第 n 行（从 1 数，按数字键）是第几个文件
    func clipSubIndex(number n: Int) -> Int? {
        guard let files = clipSubFiles, n >= 1, n <= clipLayout.subRows.count else { return nil }
        let i = clipSubTop + n - 1
        return i < files.count ? i : nil
    }
    /// 只拷右边的这一个文件（默认是选中的那个），马上回到原来的 App 自己 ⌘V 粘贴；拷的这个等启动台关了排到最前面，原来那条留着
    func clipSubActivate(_ i: Int? = nil) {
        guard let files = clipSubFiles else { return }
        let idx = i ?? clipSubSelected
        guard files.indices.contains(idx) else { return }
        clipSubSelected = idx
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([files[idx] as NSURL])
        host?.hide(.dismiss)
    }
    /// 点在选中那条右边的「→ 拆开」上；拆开时点左边拆开的那条哪里都算（收起）
    func clipToggleHit(_ p: CGPoint) -> Bool {
        let lay = clipLayout
        if let i = clipSubParent { return lay.rows.indices.contains(i) && lay.rows[i].contains(p) }
        guard lay.rows.indices.contains(clipSelected), clips.items.indices.contains(clipSelected),
              clips.items[clipSelected].files.count > 1, lay.rows[clipSelected].contains(p) else { return false }
        let r = lay.rows[clipSelected]
        let w = (ClipRowView.splitHint as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
        // 「→ 拆开」单独一段，紧挨在最右边的数字前面（左边多留几点好点中）；启动台任何语言都从左往右排，阿拉伯语也在这儿
        return p.x >= r.maxX - (12 + 14 + 8 + w + 6) * geo.barScale
    }

    func spotHit(_ p: CGPoint) -> Int? {
        spotLayout.rows.firstIndex { $0.1.contains(p) }
    }

    func spotMove(_ d: Int) {
        let n = spotLayout.rows.count
        guard n > 0 else { return }
        askPick = nil
        spotSelected = max(0, min(n - 1, spotSelected + d))
        spotKeyed = true
    }

    // MARK: 「问 AI」右边的 AI 列表

    /// 晚到的搜索结果（词典、App 内容、文件）插进列表时：自己用 ↑↓ 选过、鼠标指过的还选着原来那条，不让回车打开了别的
    private func keepingSpotRow(_ change: () -> Void) {
        let rows = spotLayout.rows
        guard spotKeyed || spotPointed, askPick == nil, rows.indices.contains(spotSelected) else { change(); return }
        let id = rows[spotSelected].0.id
        change()
        let now = spotLayout.rows
        if let i = now.firstIndex(where: { $0.0.id == id }) { if i != spotSelected { spotSelected = i } }
        else if spotSelected >= now.count { spotSelected = max(0, now.count - 1) }
    }

    /// 本机能用来问的：装了的常见 AI App，设置里自己挑的那个也算。扫「应用程序」要几十毫秒，放后台
    func refreshAskChoices() {
        let id = AppSettings.shared.data.askApp   // 设置里挑的那个：找它在哪、叫什么要问系统、读文件，放后台（每次打开启动台都走这里）
        DispatchQueue.global(qos: .userInitiated).async {
            let cur = AskApp.find(id)
            let found = AskApp.installed()
            var apps = found
            if let cur, !apps.contains(where: { $0.id == cur.id }) { apps.append(cur) }
            let list = apps.map { AskChoice(id: $0.id, name: $0.name, url: $0.url) }
            DispatchQueue.main.async {
                AskApp.remember(found)
                if self.askChoices != list { self.askChoices = list; self.askPick = nil; self.pastePick() }
            }
        }
    }

    /// 启动台里 ⌘V 认不认文件、图片：问 AI 开着、本机有 AI App 才认，不然一律当文字贴进搜索框
    var pasteWantsFiles: Bool { settings.data.askOn && !askChoices.isEmpty }
    /// 启动台里 ⌘V 的是文件、图片：列出来挑 AI，默认那个先选好，回车就打开它（2026-12-16 我定的）
    func pasteForAI(_ p: PastedFiles) {
        selected = nil
        if !picked.isEmpty { picked = [] }
        if openFolderID != nil { finishRename(); openFolderID = nil }
        editing = false
        pasted = p          // 先记上再清字：中间不闪一下图标
        query = ""
        searchField?.stringValue = ""
        if clipOpen { clipOpen = false }
        spotSelected = 0
        spotKeyed = true    // 只有一个 AI、右边没有列表时，空格也能打开
        pastePick()
    }
    /// 粘贴文件时一直停在右边的 AI 列表里：先选好默认的那个
    func pastePick() {
        guard pasted != nil else { return }
        let i = askCanPick ? askDefaultIndex : nil
        if askPick != i { askPick = i }
    }

    /// 结果列表里「问 AI」是第几条（只有一个 AI App 时不出右边的列表，当没有）
    private var askRowIndex: Int? {
        guard searching, askChoices.count > 1, listDX == 0 else { return nil }
        if pasted != nil { return 0 }
        return spotLayout.rows.firstIndex { if case .ask = $0.0 { return true }; return false }
    }
    var askCanPick: Bool { askRowIndex != nil }
    /// 现在默认用哪个问（设置里挑的；没挑过就是自动用的那个）
    var askDefaultIndex: Int {
        let id = askDefaultID
        return askChoices.firstIndex { $0.id == id } ?? 0
    }
    var askDefaultID: String { AskApp.effective?.id ?? "" }
    /// 屏幕窄，右边列表摆到了左边（← → 跟着反过来）
    var askOnLeft: Bool { askLayout.map { $0.panel.midX < spotLayout.panel.midX } ?? false }

    /// 右边列表摆哪：贴着结果列表右边、和「问 AI」那一行对齐；右边放不下就放左边。选着「问 AI」或者正在里面选时才有
    var askLayout: (panel: CGRect, rows: [CGRect])? {
        guard let i = askRowIndex, askPick != nil || spotSelected == i else { return nil }
        let lay = spotLayout
        let row = lay.rows[i].1
        let k = geo.barScale
        let rowH = 44 * k, pad = 8 * k, w = 264 * k, gap = 8 * k
        let h = pad * 2 + CGFloat(askChoices.count) * rowH
        var x = lay.panel.maxX + gap
        if x + w > geo.W - 8 { x = lay.panel.minX - gap - w }
        let y = max(lay.panel.minY, min(row.minY - pad, geo.H - geo.bottom - h - 8))
        let rows = askChoices.indices.map { CGRect(x: x + pad, y: y + pad + CGFloat($0) * rowH, width: w - pad * 2, height: rowH) }
        return (CGRect(x: x, y: y, width: w, height: h), rows)
    }
    func askHit(_ p: CGPoint) -> Int? { askLayout?.rows.firstIndex { $0.contains(p) } }

    /// 进右边列表（→）：不管左边选着哪条都行，先停在默认的那个上
    @discardableResult
    func askEnter() -> Bool {
        guard askPick == nil, let i = askRowIndex else { return false }
        askFrom = spotSelected
        spotSelected = i
        spotKeyed = true
        askPick = askDefaultIndex
        return true
    }
    /// 回左边的结果列表：回到进来之前选着的那条
    func askLeave() {
        guard askPick != nil, pasted == nil else { return }   // 粘贴的文件左边只有一行，没什么可选的，一直停在右边
        askPick = nil
        if let f = askFrom, spotLayout.rows.indices.contains(f) { spotSelected = f }
        askFrom = nil
    }
    func askMove(_ d: Int) {
        guard let p = askPick, !askChoices.isEmpty else { return }
        askPick = max(0, min(askChoices.count - 1, p + d))
    }
    /// 用右边列表里这个问；makeDefault（⌘↩、⌥↩、⌘点）：顺便设成默认，以后回车、截图里问都用它
    func askActivate(_ i: Int? = nil, makeDefault: Bool = false) {
        guard let idx = i ?? askPick, askChoices.indices.contains(idx) else { return }
        let c = askChoices[idx]
        if makeDefault { settings.data.askApp = c.id }
        if let pasted { openPasted(pasted, c.id); return }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, AppSettings.shared.data.askOn else { return }
        host?.hide(.launch, deactivate: false)
        AskAI.shared.ask(q, via: c.id)
    }

    /// 粘贴的文件、图片：打开挑的 AI，输入框好了替人贴一次，不发送
    private func openPasted(_ p: PastedFiles, _ id: String) {
        host?.hide(.launch, deactivate: false)
        AskAI.shared.ask(copied: p.stamp, via: id)
    }

    /// ⌘C 能拷的：文件、App（拷文件本身，和访达一样）、算式和换算的结果、网址
    var spotCopyable: Bool {
        let rows = spotLayout.rows
        guard rows.indices.contains(spotSelected) else { return false }
        switch rows[spotSelected].0 {
        case .file, .app, .calc, .convert, .fx, .site: return true
        default: return false
        }
    }

    /// ⌘C：把选中的那条拷到剪贴板，马上回到原来的 App，自己按 ⌘V 粘贴（2026-12-12 我定的）
    func spotCopy() {
        let rows = spotLayout.rows
        guard rows.indices.contains(spotSelected) else { return }
        let row = rows[spotSelected].0
        let pb = NSPasteboard.general
        switch row {
        case .file(let f): pb.clearContents(); pb.writeObjects([URL(fileURLWithPath: f.id) as NSURL])
        case .app(let a): pb.clearContents(); pb.writeObjects([a.url as NSURL])
        case .calc(let c): pb.clearContents(); pb.setString(c.plain, forType: .string)
        case .convert(let c): pb.clearContents(); pb.setString(c.plain, forType: .string)
        case .fx(let h): pb.clearContents(); pb.setString(h.plain, forType: .string)
        case .site(let u, _): pb.clearContents(); pb.setString(u.absoluteString, forType: .string)
        default: return
        }
        if row.learnable {   // 和回车一样记住这几个字选了哪个，下次排前面
            SearchMemory.shared.record(searchFold(query.trimmingCharacters(in: .whitespaces).lowercased()), row.id)
        }
        host?.hide(.dismiss)
    }

    /// 打开选中的那条；reveal = 在访达中显示（⌘↩）
    /// 预览（⌘Y，↑↓ 选过后也可以按空格）：选中的是文件就是它
    var selectedFileURL: URL? {
        let rows = spotLayout.rows
        guard rows.indices.contains(spotSelected), case .file(let f) = rows[spotSelected].0 else { return nil }
        return URL(fileURLWithPath: f.id)
    }

    /// makeDefault（⌘↩、⌘点，⌥↩、⌥点也行）：选着「在网上搜索」「问 AI」时，用它并设为默认，以后排在另一行上面（像老 Mac 开机选启动磁盘）；别的行和 ↩ 一样
    func spotActivate(_ i: Int? = nil, reveal: Bool = false, makeDefault: Bool = false) {
        let rows = spotLayout.rows
        let idx = i ?? spotSelected
        guard rows.indices.contains(idx) else { return }
        // 打完字马上回车，列着的文件、快捷指令这些可能还是上一轮搜到的（新的要等零点一二秒）：
        // 名字里有现在打的字才算数，没有就不执行（免得打开、运行了不相干的）
        let typed = query.trimmingCharacters(in: .whitespaces)
        switch rows[idx].0 {
        case .content(let h) where contentHitsFor != typed && !h.title.localizedCaseInsensitiveContains(typed): return
        case .file(let f) where fileHitsFor != typed.lowercased() && !f.name.localizedCaseInsensitiveContains(typed): return
        default: break
        }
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
        case .fx(let h):
            // 和单位换算一样：↩ 只拷数字，⌘↩ 连货币代号一起拷
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(reveal ? h.withUnit : h.plain, forType: .string)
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
            if reveal {                               // ⌘↩：在访达中显示
                NSWorkspace.shared.activateFileViewerSelecting([url])
                host?.hide(.launch, deactivate: false)
            } else if f.isFolder {                    // 文件夹：回车在访达里打开它
                NSWorkspace.shared.open(url)
                host?.hide(.launch, deactivate: false)
            } else {                                  // 文件：回车 = 拷贝，回原来的 App 自己 ⌘V 粘贴（和 ⌘C、最近拷贝一样）
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
                host?.hide(.dismiss)
            }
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
            if makeDefault || reveal { settings.data.askFirst = false }
            WebSearch.open(q)   // 默认浏览器自己设的搜索引擎
            host?.hide(.launch, deactivate: false)
        case .ask(let q):
            if makeDefault || reveal { settings.data.askFirst = true }
            askAI(q)
        case .paste(let p):
            if askChoices.indices.contains(askDefaultIndex) { openPasted(p, askChoices[askDefaultIndex].id) }
        case .content(let h):
            contentActivate(h, alt: reveal)
        }
    }

    /// 打的字直接问 AI：启动台收起，交给本机的 AI App
    func askAI(_ text: String? = nil) {
        let q = (text ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, AppSettings.shared.data.askOn else { return }
        host?.hide(.launch, deactivate: false)
        AskAI.shared.ask(q)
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
        case .browser(let u, let id):
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.open([u], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            } else {
                NSWorkspace.shared.open(u)
            }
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
        fxHits = fxNow(raw)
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
                    self.keepingSpotRow { self.defineHit = d }
                }
            }
        }
        defineWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }

    /// 货币换算：是算式（带了 + -）、是单位换算的时候不出
    private func fxNow(_ raw: String) -> [FxHit] {
        !raw.isEmpty && SpotKind.calc.isOn && calcHit == nil && convertHits.isEmpty ? Fx.evaluate(raw) : []
    }

    /// 汇率刚取到（第一次用、隔了几小时）：列着的换算跟着出来、重算
    func fxArrived() {
        let hits = fxNow(query.trimmingCharacters(in: .whitespaces))
        if hits != fxHits { keepingSpotRow { fxHits = hits } }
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
                guard let self, self.query.trimmingCharacters(in: .whitespaces) == raw else { return }
                self.contentHitsFor = raw
                if self.contentHits != hits { self.keepingSpotRow { self.contentHits = hits } }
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
                self.fileHitsFor = q
                if out != self.fileHits { self.keepingSpotRow { self.fileHits = out } }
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
            let hit = FileHit(id: path, name: name, folder: folder, icon: icon, isFolder: FileOpen.isFolder(path))
            // 文件名开头就对上的排最前，其次是某个词的开头对上、夹在中间的，最后是只有内容里有的；同一档按最近用过的先后
            let score = name.localizedCaseInsensitiveContains(mdText) ? FileFilter.nameScore(name, mdText) : 3
            hits.append((score, i, hit))
        }
        hits.sort { $0.score != $1.score ? $0.score < $1.score : $0.order < $1.order }
        return Array(hits.prefix(30).map { $0.hit })
    }
}
