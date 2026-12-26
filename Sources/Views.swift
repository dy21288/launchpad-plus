// 界面：背景、图标网格、搜索框、页码点、文件夹、拖动中的图标
import AppKit
import SwiftUI

struct LauncherView: View {
    @ObservedObject var s: LauncherState

    var body: some View {
        let g = s.geo
        let folderOpen = s.openFolderID != nil
        // 最近拷贝露出来多少：开着时往下拉跟着手指收起来（背后图标的变糊变暗在 PagerView 里跟着走）
        let clipP = s.clipOpen ? 1 - Double(s.clipFold) : 0
        ZStack(alignment: .topLeading) {
            // 图标网格（GridLayer）和页码点（DotsLayer）在下面另外两层；这一层是搜索框、搜索列表、最近拷贝、打开的文件夹这些深色玻璃，
            // 整个启动台淡入淡出时这层的透明度要再乘一遍（main.swift 的 overlay、rootFader）
            if s.searching {
                AppearLayer(a: s.appear, anchor: g.zoomAnchor) { SpotlightLayer(s: s) }
                    .opacity(s.handoff ? 0 : 1)
                    .transition(.scale(scale: 0.98, anchor: .top).combined(with: .opacity))
            } else if s.clipOpen {
                // 开着时往下拉：跟着手指淡出、缩小、往下沉，拉够了松手收起，没拉够松手弹回去
                let p = clipP
                AppearLayer(a: s.appear, anchor: g.zoomAnchor) { ClipboardLayer(s: s, clips: s.clips) }
                    .opacity(s.handoff ? 0 : 0.15 + 0.85 * p)
                    .scaleEffect(CGFloat(0.92 + 0.08 * p), anchor: UnitPoint(x: (g.searchRect.midX + s.listDX) / max(1, g.W), y: g.searchRect.maxY / max(1, g.H)))
                    .offset(y: CGFloat(24 * (1 - p)))
                    .transition(.scale(scale: 0.98, anchor: .top).combined(with: .opacity))
            }
            // 整个界面只有这一个搜索框，放在网格和搜索列表上面
            AppearLayer(a: s.appear, anchor: g.zoomAnchor) {
                SearchBox(s: s)
                    .frame(width: g.searchRect.width, height: g.searchRect.height)
                    .position(x: g.searchRect.midX, y: g.searchRect.midY)
                    .blur(radius: folderOpen ? 16 : 0)
                    .opacity(folderOpen ? 0.45 : 1)
            }
            if folderOpen {
                AppearLayer(a: s.appear, anchor: g.zoomAnchor) { FolderLayer(s: s) }
                    .transition(SystemLook.reduceMotion ? .opacity : .scale(scale: 0.14, anchor: s.folderAnchor).combined(with: .opacity))
            }
            if let r = s.marquee { MarqueeBox(rect: r) }
            DragLayer(drag: s.drag, s: s)
        }
        .frame(width: g.W, height: g.H, alignment: .topLeading)
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.16), value: s.searching)
        .animation(.smooth(duration: 0.18), value: s.searchActive)
        .animation(.smooth(duration: 0.22), value: s.handoff)   // 和交给 Siri AI 时图标、背景玻璃一样快（main.swift 的 hide）
    }
}

/// Siri AI 自己用的系统玻璃（苹果的配方原样拿来，SiriGlass.c 里调出来，不自己调色）：
/// 和 Siri AI 的面板、输入条在同一张壁纸上逐像素对过，差 1 级以内。系统里找不到这套配方时（macOS 26 就没有）用普通系统玻璃
enum SiriGlass {
    /// Siri AI「应用程序」那块面板：启动台背景、打开的文件夹、搜索结果列表、最近拷贝
    static let panel = make("searchResults")
    /// Siri AI 的输入条（「Search or Ask」那条）：搜索框
    static let field = make("spotlightField")
    /// 系统里有没有 Siri AI 的玻璃（macOS 26 没有，上面两块就是普通系统玻璃）
    static let real: Bool = {
        let p = UnsafeMutablePointer<Glass>.allocate(capacity: 1)
        defer { p.deallocate() }
        guard lp_make_glass(p, "siri", "searchResults") else { return false }
        p.deinitialize(count: 1)
        return true
    }()
    private static func make(_ sub: String) -> Glass {
        let p = UnsafeMutablePointer<Glass>.allocate(capacity: 1)
        defer { p.deallocate() }
        guard lp_make_glass(p, "siri", sub) else {
            Store.log("系统里没找到 Siri AI 的玻璃（\(sub)），启动台改用普通系统玻璃")
            return .regular
        }
        return p.move()
    }
}

/// 预览窗口（系统的「快速查看」）换成和左边列表一样的 Siri AI 面板玻璃（2026-12-12 我定的：两边一个样子）。
/// 系统的预览窗口是：不透明的窗口底 + 它自己一层系统玻璃（NSGlassView）+ 窗口影子，文字预览另外垫一块不透明的深灰底。
/// 这里把窗口改成透明、去掉影子，藏掉它自己那层玻璃，在最下面垫一块 SiriGlass.panel（圆角 20，和列表同一个形状）；
/// 文字预览的底也去掉，字直接写在玻璃上（和列表一样），带格式的黑字在深色下换成亮的。图片、PDF 这些是系统另一个进程画的，周围本来就透明。
/// 系统换文件、改大小时会重新搭里面的视图，所以预览开着时每一轮都要再看一眼（main.swift 的 stylePreview），这里只改和要的不一样的
enum PreviewGlass {
    /// 全透明的蒙版：预览窗口最外面那层是 NSVisualEffectView，窗口一透明它就会画一层模糊底；蒙掉它自己的底，里面的内容不受影响
    private static let noMaterial = NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true }

    static func apply(_ w: NSWindow) {
        if w.isOpaque { w.isOpaque = false }
        if w.backgroundColor != .clear { w.backgroundColor = .clear }
        if w.hasShadow { w.hasShadow = false }   // 列表那块玻璃没有影子
        guard let root = w.contentView else { return }
        if let ve = root as? NSVisualEffectView, ve.maskImage !== noMaterial { ve.maskImage = noMaterial }
        if !root.subviews.contains(where: { $0 is PreviewGlassHost }) {
            let h = PreviewGlassHost()
            h.frame = root.bounds
            h.autoresizingMask = [.width, .height]
            root.addSubview(h, positioned: .below, relativeTo: nil)
        }
        clean(root)
    }

    private static func clean(_ v: NSView) {
        for s in v.subviews where !(s is PreviewGlassHost) {
            if String(describing: type(of: s)) == "NSGlassView" {   // 预览窗口自己那层玻璃
                if !s.isHidden { s.isHidden = true }
                continue
            }
            if let sv = s as? NSScrollView {
                if sv.drawsBackground { sv.drawsBackground = false }
                // 用系统的悬浮滚动条（触控板 Mac 默认那种）：没有那条深色轨道，滚的时候才出来一根细条。
                // 接着鼠标（或系统设置里「显示滚动条」选了「始终」）时，预览里原来是一条从上到下的深色轨道，和玻璃不搭（2026-12-12 我定的）
                if sv.scrollerStyle != .overlay { sv.scrollerStyle = .overlay }
            }
            if let tv = s as? NSTextView {
                if tv.drawsBackground { tv.drawsBackground = false }
                if !tv.usesAdaptiveColorMappingForDarkAppearance { tv.usesAdaptiveColorMappingForDarkAppearance = true }   // 网页、文稿里拷的黑字：深色下换成亮的
            }
            if s is NSVisualEffectView, String(describing: type(of: v)) == "_NSScrollViewContentBackgroundView", !s.isHidden { s.isHidden = true }   // 文字预览垫的那块底
            clean(s)
        }
    }
}

/// 垫在预览窗口最下面的那块 SiriGlass.panel。不接鼠标：点、拖照样落到预览窗口自己身上
final class PreviewGlassHost: NSHostingView<AnyView> {
    init() {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        super.init(rootView: AnyView(shape.fill(Color.clear).glassEffect(SiriGlass.panel, in: shape).ignoresSafeArea()))
        sizingOptions = []   // 不按里面的内容给窗口加大小限制
    }
    @MainActor required init(rootView: AnyView) { super.init(rootView: rootView) }
    @MainActor required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 启动台的背景：整屏铺 Siri AI「应用程序」面板那块系统玻璃（SiriGlass.panel，2026-12-11 我定的：别瞎调色，用系统玻璃效果），
/// 单独一层放在图标下面
/// - 玻璃：苹果的配方原样用，不加任何颜色；整屏铺开和 Siri AI 面板的透明、模糊一样（只差面板边上那圈高光）
/// - 上面盖黑色渐变（Shade）：菜单栏和 Siri AI 输入框一样黑，往下一根平滑曲线一直渐变到屏幕底边，整屏都盖着
/// 系统深色、浅色模式都是这一个样子（启动台固定深色）
final class LauncherGlass: NSView {
    private let glass: NSView = {
        let h = NSHostingView(rootView: Color.clear.glassEffect(SiriGlass.panel, in: Rectangle()).ignoresSafeArea())
        h.sizingOptions = []
        return h
    }()
    private let shade = Shade()
    override init(frame: NSRect) {
        super.init(frame: frame)
        for v in [glass, shade] as [NSView] {
            v.frame = bounds
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 整屏铺这块玻璃时省显卡，看到的样子不变（同一张桌面上逐像素比过）。只动系统那两层「背景层」怎么算，配方一点不改：
    /// - 背后的画面按一半分辨率取：系统默认按屏幕原分辨率取两遍，M1 上开关、翻页每隔几帧就掉一帧；
    ///   系统自己的普通玻璃（同样 5 点的模糊）本来就是按一半取的
    /// - 「前景」那一遍在整屏铺开时参数全是 0，等于把整屏白算一遍：藏掉。参数不是 0（系统换了配方）就不碰
    /// 系统换了画法、找不到这些层就什么都不做。界面重搭后图层会换，所以每次打开启动台都叫一遍。
    /// 返回 false = 系统的背景层还没搭出来（刚启动第一次打开），过一会儿再叫
    @discardableResult func tune() -> Bool {
        guard let root = glass.layer, let cls = NSClassFromString("CABackdropLayer") else { return true }
        var found = false
        let setScale = NSSelectorFromString("setScale:"), getScale = NSSelectorFromString("scale")
        let idle = ["inputRefractionAmount", "inputRefractionHeight", "inputRefractionOffset", "inputAberrationAmount",
                    "inputAberrationHeight", "inputAberrationOffset", "inputEdgeStart", "inputEdgeEnd"]
        func walk(_ l: CALayer) {
            if l.isKind(of: cls) {
                found = true
                if l.responds(to: setScale), l.responds(to: getScale), let s = l.value(forKey: "scale") as? Double, s > 0.5 {
                    l.setValue(0.5, forKey: "scale")
                }
                if !l.isHidden, let fs = l.filters, fs.count == 1, let f = fs[0] as? NSObject,
                   f.value(forKey: "name") as? String == "glassForeground",
                   idle.allSatisfy({ (f.value(forKey: $0) as? NSNumber)?.doubleValue == 0 }) {
                    l.isHidden = true
                }
            }
            for c in l.sublayers ?? [] { walk(c) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        walk(root)
        CATransaction.commit()
        return found
    }

    /// 盖在玻璃上的黑色渐变，从菜单栏一直渐变到屏幕底边（括号里是背后白窗口时的亮度）：
    /// - 0–22 点（菜单栏）94%（9，Siri AI 输入框顶上 8）
    /// - 往下一根直线匀匀地变浅，一直到底边压 24%：搜索框下沿 14，第一排图标 21，第二排 37，屏幕一半 58，往下 86，底边 132，
    ///   每往下一段，眼睛看到的亮度变化都差不多（不会上半截变得快、下半截一大片平的，看着像断成两截）
    /// - 菜单栏下面那一小段（屏幕高的 6%）斜度从 0 慢慢加上去，和菜单栏平着接上，看不出从哪开始
    /// 每一行像素都按公式单独算，存成浮点数的图（比 10 位色深细得多），不用几十个点连成折线，没有一节一节的
    private final class Shade: NSView {
        private var rows = 0
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.contentsGravity = .resize
            layer?.contentsFormat = .RGBA16Float
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            redraw()
        }
        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            redraw()
        }
        /// 屏幕从上往下 y（0 顶上、1 底边）处压多少黑：94% → 24%
        static func black(_ y: Double) -> Double {
            let top = 0.0244, k = 0.06   // 菜单栏下沿；斜度用多长慢慢加满
            /// 走了多远：前 k 一段斜度从 0 平滑加到 1（斜度和弯度两头都接得上，没有拐角），之后是直线
            func ramp(_ x: Double) -> Double {
                guard x < k else { return 0.5 * k + (x - k) }
                let u = x / k
                return k * u * u * u * u * (u * (u - 3) + 2.5)
            }
            let x = min(max((y - top) / (1 - top), 0), 1)
            return 0.94 - 0.70 * ramp(x) / ramp(1)
        }
        /// 一像素宽、和屏幕一样多行的图，横着拉满
        private func redraw() {
            let n = max(2, Int((bounds.height * (window?.backingScaleFactor ?? 2)).rounded()))
            guard n != rows else { return }
            var px = [Float](repeating: 0, count: n * 4)
            for i in 0..<n { px[i * 4 + 3] = Float(Self.black((Double(i) + 0.5) / Double(n))) }   // 黑色：颜色全 0，只有透明度
            let data = px.withUnsafeBytes { Data($0) }
            guard let provider = CGDataProvider(data: data as CFData),
                  let img = CGImage(width: 1, height: n, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: 16,
                                    space: CGColorSpace(name: CGColorSpace.extendedSRGB)!,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                                                             | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
            rows = n
            layer?.contents = img
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// 框选的选框：和访达一样的半透明框，浅色 / 深色模式都看得清
struct MarqueeBox: View {
    let rect: CGRect
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        shape.fill(Color.primary.opacity(0.1))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.35), lineWidth: 1))
            .frame(width: max(1, rect.width), height: max(1, rect.height))
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

/// 打开 / 关闭时的缩放和淡入淡出都由图标层（AppKit 的图层动画）做，这里不跟着进度重算：
/// 以前用 SwiftUI 的缩放，动画每一帧都要把整屏图标重排一遍，开关启动台会掉帧
struct AppearLayer<Content: View>: View {
    let content: Content
    init(a: Appear, anchor: UnitPoint = .center, @ViewBuilder content: () -> Content) {
        self.content = content()
    }
    var body: some View { content }
}

/// 所有页的图标排成一长条（第 n 页在 n 个屏幕宽的地方）。不在这里挪：左右翻页、文件夹 / 搜索时变糊变暗，
/// 都由外面的图层（PagerView）用系统图层动画做，翻页时这里一帧都不用重算
struct GridLayer: View {
    @ObservedObject var s: LauncherState

    var body: some View {
        let g = s.geo
        let editing = s.editing, live = s.jigglePages, cur = s.currentPage
        ZStack(alignment: .topLeading) {
            ForEach(s.tiles) { t in
                TileView(item: t.item, name: s.name(of: t.item), selected: t.selected, merge: t.merge, picked: t.picked,
                         pressed: s.pressedID == t.id, badge: s.badge(for: t.item), fresh: s.isFresh(t.item),
                         editing: editing, still: t.page != cur && !live.contains(t.page), deletable: s.isDeletable(t.item), exclude: s.lifted,
                         icons: s.icons, iconSize: g.iconSize, labelWidth: g.labelWidth, labelFont: g.labelFont, labelGap: g.labelGap, ink: s.labelInk)
                    .opacity(t.hidden ? 0 : 1)
                    .position(x: t.center.x, y: t.center.y + g.labelBlock / 2)
                    .transition(TileView.transition(quiet: s.quietInsert))
            }
        }
        .frame(width: g.W, height: g.H, alignment: .topLeading)
    }
}

struct TileView: View {
    let item: Item
    let name: String
    var selected = false
    var merge = false
    var picked = false
    var pressed = false
    var badge: String? = nil
    var fresh = false
    var editing = false
    var still = false   // 编辑时这页看不见：不抖
    var deletable = false
    var exclude: Set<String> = []
    @ObservedObject var icons: IconStore
    let iconSize: CGFloat
    let labelWidth: CGFloat
    var labelFont: CGFloat = 13
    var labelGap: CGFloat = 6   // 图标和名字的间隔
    var ink: Ink? = nil   // 名字的样子：背景玻璃上照系统（深色模式白字）；文件夹面板里（另一块玻璃上）用系统文字颜色
    var labelOpacity: Double = 1   // 拖着走时名字淡出

    /// 图标出现 / 消失：新合成的文件夹从小一点弹出来；一起拖的图标被拿起时马上让给飞走的替身
    static func transition(quiet: Bool) -> AnyTransition {
        quiet ? .identity : .asymmetric(insertion: .scale(scale: 0.8).combined(with: .opacity),
                                        removal: .opacity.animation(.smooth(duration: 0.06)))
    }

    var body: some View {
        let isFolder = item.folder != nil
        VStack(spacing: labelGap) {
            ZStack {
                if selected && !picked {   // 方向键选中：图标后面浮起一块系统玻璃（稍微着点色）；往上收一点，不压下面的名字
                    let shape = RoundedRectangle(cornerRadius: iconSize * 0.26, style: .continuous)
                    shape.fill(Color.clear)
                        .glassEffect(.regular.tint(Color.primary.opacity(0.18)), in: shape)
                        .frame(width: iconSize + 16, height: iconSize + 14)
                        .offset(y: -2)
                }
                if picked {   // 框选 / ⌘ 点选选中：和访达一样，图标后面一块淡淡的选中色圆角块（多个一起不用玻璃，免得拖慢）
                    let shape = RoundedRectangle(cornerRadius: iconSize * 0.26, style: .continuous)
                    shape.fill(Color.accentColor.opacity(0.2))
                        .overlay(shape.strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1.5))
                        .frame(width: iconSize + 16, height: iconSize + 14)
                        .offset(y: -2)
                        .transition(.scale(scale: 0.88).combined(with: .opacity))
                }
                if merge && !isFolder {
                    // 要合成文件夹：目标图标后面长出一块液态玻璃底板（和文件夹的一样），图标缩进去，像文件夹张开等着收
                    let shape = RoundedRectangle(cornerRadius: iconSize * 0.23, style: .continuous)
                    shape.fill(Color.clear)
                        .glassEffect(.regular, in: shape)
                        .frame(width: iconSize * 1.02, height: iconSize * 1.02)
                        .transition(.scale(scale: 0.62).combined(with: .opacity))
                }
                icon
                    .colorMultiply(pressed ? Color(white: 0.55) : .white)   // 按下时变暗
                    .scaleEffect(merge ? (isFolder ? 1.16 : 0.74) : 1)     // 文件夹张大一点等着收；App 缩进玻璃底板里
            }
            .frame(width: iconSize, height: iconSize)
            .overlay(alignment: .topTrailing) {
                if let badge, !editing {
                    // 红点不跟着大图标一起变大（5K 屏上图标很大，红点按比例会大得扎眼）；圆心压在图标可见部分的右上角
                    let b = BadgeView.size(for: iconSize)
                    BadgeView(text: badge, size: b)
                        .offset(x: b / 2 - iconSize * 0.12, y: iconSize * 0.12 - b / 2)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .overlay(alignment: .topLeading) {
                if editing && deletable && !merge {
                    DeleteBadge()
                        .offset(x: iconSize * 0.14 - 11, y: iconSize * 0.14 - 11)
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
            }
            HStack(spacing: 4) {
                if fresh {   // 新装或刚更新的 App，名字前一个蓝点
                    let d = (labelFont * 0.54).rounded()
                    Circle().fill(picked ? Color.white : Color(red: 0.04, green: 0.52, blue: 1)).frame(width: d, height: d)
                }
                Text(name)
                    .font(.system(size: labelFont, weight: .regular))
                    .foregroundStyle(picked ? AnyShapeStyle(Color.white) : ink.map { AnyShapeStyle($0.color.opacity($0.opacity)) } ?? AnyShapeStyle(.primary))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, picked ? 6 : 0)
            .padding(.vertical, picked ? 1 : 0)
            .background {   // 选中的名字：和访达一样放在选中色的胶囊里，白字
                if picked { Capsule().fill(Color.accentColor).transition(.opacity) }
            }
            .frame(maxWidth: max(20, labelWidth))
            .frame(width: max(20, labelWidth), height: ceil(labelFont * 1.22))
            .opacity(labelOpacity)
        }
        .modifier(Jiggle(on: editing && !merge && !still, seed: item.id))   // 等着合成的那个不抖，玻璃底板稳稳地张开
        .animation(SystemLook.reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.68), value: merge)
        .animation(.smooth(duration: 0.12), value: selected)
        .animation(.smooth(duration: 0.14), value: picked)
        .animation(.smooth(duration: pressed ? 0.06 : 0.2), value: pressed)
    }

    @ViewBuilder private var icon: some View {
        switch item {
        case .app(let id):
            AppIcon(icons: icons, id: id, size: iconSize)
        case .folder(let f):
            FolderIcon(apps: f.apps.filter { !exclude.contains($0) }, icons: icons, size: iconSize, flat: editing && !merge)
        }
    }
}

struct Jiggle: ViewModifier {
    let on: Bool
    let seed: String
    func body(content: Content) -> some View {
        let h = seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
        let phase = Double(h % 628) / 100
        let speed = 24.0   // 所有图标（包括文件夹）同一个节奏，只错开起步，和系统一样
        TimelineView(.animation(minimumInterval: nil, paused: !on)) { ctx in   // 不限帧：跟着显示器最高刷新率抖
            let t = ctx.date.timeIntervalSinceReferenceDate
            content
                .rotationEffect(.degrees(on ? sin(t * speed + phase) * 1.9 : 0))
                .offset(x: on ? cos(t * speed * 0.8 + phase) * 0.4 : 0, y: on ? sin(t * speed * 1.1 + phase) * 0.6 : 0)
        }
    }
}

struct AppIcon: View {
    @ObservedObject var icons: IconStore
    let id: String
    let size: CGFloat
    var body: some View {
        if let img = icons.images[id] {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                .fill(Color.primary.opacity(0.12))
                .frame(width: size * 0.8, height: size * 0.8)
                .frame(width: size, height: size)
        }
    }
}

struct FolderIcon: View {
    let apps: [String]
    @ObservedObject var icons: IconStore
    let size: CGFloat
    var flat = false   // 抖动时：液态玻璃转起来每一帧都要重新取背后的画面，会忽大忽小地闪，换成普通的半透明底板
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let bg = size * 0.8
        let pad = bg * 0.11, gap = bg * 0.05
        let mini = (bg - pad * 2 - gap * 2) / 3
        let shape = RoundedRectangle(cornerRadius: bg * 0.23, style: .continuous)
        ZStack {
            if flat {
                if scheme == .dark {
                    shape.fill(Color.white.opacity(0.26)).overlay(shape.stroke(Color.white.opacity(0.35), lineWidth: 0.5))
                } else {   // 浅色玻璃上用浅灰底板，白的会看不见
                    shape.fill(Color.black.opacity(0.1)).overlay(shape.stroke(Color.black.opacity(0.14), lineWidth: 0.5))
                }
            } else {
                shape.fill(Color.clear).glassEffect(.regular, in: shape)   // 文件夹底板：一小块液态玻璃
            }
            VStack(spacing: gap) {
                ForEach(0..<3, id: \.self) { r in
                    HStack(spacing: gap) {
                        ForEach(0..<3, id: \.self) { c in
                            let i = r * 3 + c
                            if i < apps.count {
                                AppIcon(icons: icons, id: apps[i], size: mini * 1.22).frame(width: mini, height: mini)
                            } else {
                                Color.clear.frame(width: mini, height: mini)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: bg, height: bg)
        .frame(width: size, height: size)
    }
}

struct BadgeView: View {
    let text: String
    let size: CGFloat
    /// 红点多大：小图标时约图标的 3 成，图标再大也只慢慢变大（和程序坞上的差不多）
    static func size(for icon: CGFloat) -> CGFloat { max(16, min(icon * 0.3, 18 + icon * 0.07)) }
    var body: some View {
        Text(text)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, size * 0.25)
            .frame(minWidth: size, minHeight: size, maxHeight: size)
            .background(Capsule().fill(Color(red: 1, green: 0.23, blue: 0.19)))
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
    }
}

struct DeleteBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.32).opacity(0.95))
            Circle().stroke(Color.white.opacity(0.55), lineWidth: 1)
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
        }
        .frame(width: 22, height: 22)
        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
    }
}

/// 页码点单独一层，垫在搜索框那层下面（main.swift）：它和图标一样直接画在背景上，整个启动台淡入淡出时跟图标一个透明度，
/// 不跟着深色玻璃那层再乘一遍。显示规则、动画和原来放在 LauncherView 里时一样
struct DotsLayer: View {
    @ObservedObject var s: LauncherState
    var body: some View {
        let g = s.geo
        let clipP = s.clipOpen ? 1 - Double(s.clipFold) : 0
        let dimP = s.openFolderID != nil || s.searching ? 1 : clipP
        ZStack(alignment: .topLeading) {
            if s.pageCount > 1 {
                PageDots(count: s.pageCount, current: s.currentPage, centers: g.dotCenters(s.pageCount), ink: s.labelInk)
                    .opacity(s.handoff || s.openedForClips ? 0 : 1 - dimP)   // 交给 Siri AI 时只留搜索框；快捷键开的最近拷贝没有图标，也不要页码点
                    .animation(.smooth(duration: 0.18), value: dimP == 1)
            }
        }
        .frame(width: g.W, height: g.H, alignment: .topLeading)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.smooth(duration: 0.16), value: s.searching)
        .animation(.smooth(duration: 0.18), value: s.searchActive)
        .animation(.smooth(duration: 0.22), value: s.handoff)
    }
}

struct PageDots: View {
    let count: Int
    let current: Int
    let centers: [CGPoint]
    var ink: Ink? = nil
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill((ink?.color ?? Color.primary).opacity(i == current ? (ink == nil ? 0.8 : 0.95) : (ink == nil ? 0.25 : 0.35)))
                    .frame(width: 8, height: 8)
                    .position(centers[i])
            }
        }
    }
}

struct SearchBox: View {
    @ObservedObject var s: LauncherState
    var body: some View {
        let empty = s.query.isEmpty && !s.composing
        let k = s.geo.barScale   // 小屏幕上搜索框等比缩小：字和留白跟着缩
        // 胶囊（两头半圆）：Siri AI 输入条那块系统玻璃（SiriGlass.field：顶上深、往下慢慢透出后面，苹果的配方原样用），
        // 双指下拉切到 Siri AI 输入条不跳色；大小不动（2026-12-11 我定的）
        // 字都是系统画的，不自己调色：打的字、提示字、光标由系统文字框画（和 Siri AI「Search or Ask」一样：
        // 系统占位文字颜色 + 通透效果、系统 Apple 智能光标）；右边的小字也用系统占位文字颜色 + 通透效果。
        // 和 Siri AI 输入条一样左边没有放大镜（2026-12-11 我定的）
        ZStack(alignment: .leading) {
            SearchFieldRep(s: s, size: 22 * k)
                .opacity(s.handoffText ? 0 : 1)
                .padding(.leading, 40 * k - 2)   // 字离左边 40 点（系统文字框自己再往里 2 点），和 Siri AI 输入条里的字对齐
                .padding(.trailing, 16 * k)
            // 没打字时右边靠边放一行更小的「双指下拉 → Siri」（Siri AI 和普通 Siri 都写 Siri）
            HStack(spacing: 8) {
                Spacer(minLength: 12)
                if empty {
                    SearchDecor(text: L("双指下拉 → Siri", "Two-finger swipe down → Siri", "Desliza dos dedos abajo → Siri", "اسحب بإصبعين للأسفل ← \u{2066}Siri\u{2069}"), size: 15 * k)
                        .fixedSize()
                }
            }
            .padding(.trailing, 32 * k)   // 两头是半圆：往里一点，不贴着弧边
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(s.handoffText ? 0 : 1)
            .allowsHitTesting(false)
            .animation(.smooth(duration: 0.18), value: empty)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(SiriGlass.field, in: Capsule(style: .continuous))
    }
}

/// 搜索框右边的小字：系统字，用系统占位文字颜色画，带通透效果（和系统文字框里的提示字一个样子）
struct SearchDecor: NSViewRepresentable {
    let text: String
    let size: CGFloat
    final class Label: NSTextField { override var allowsVibrancy: Bool { true } }
    func makeNSView(context: Context) -> NSTextField {
        let l = Label(labelWithString: text)
        l.font = .systemFont(ofSize: size, weight: .medium)
        l.textColor = .placeholderTextColor
        l.lineBreakMode = .byTruncatingTail
        return l
    }
    func updateNSView(_ l: NSTextField, context: Context) {
        if l.stringValue != text { l.stringValue = text }
        if l.font?.pointSize != size { l.font = .systemFont(ofSize: size, weight: .medium) }   // 换到大小不一样的屏幕上
    }
}

final class SearchTextField: NSTextField {
    /// 键盘从启动台一打开就接在搜索框上，但只有真的进了搜索（打字、回车、点搜索框）才显示光标，
    /// 不然手势慢慢打开启动台时光标在搜索框里闪，看着像已经进了搜索
    var showsCaret: () -> Bool = { true }
    /// 光标用系统的 Apple 智能光标（白色竖线、上下带彩色光晕、一闪一闪，和 Siri AI 输入框同一个，系统自己画）；
    /// 没进搜索时把它关掉、光标透明（光是设透明藏不住这种光标）
    func updateCaret() {
        guard let ed = currentEditor() as? NSTextView else { return }
        let on = showsCaret()
        ed.insertionPointColor = on ? .labelColor : .clear
        let set = NSSelectorFromString("setShowIntelligenceMode:")
        guard ed.responds(to: set), ed.responds(to: NSSelectorFromString("showIntelligenceMode")),
              (ed.value(forKey: "showIntelligenceMode") as? Bool) != on,
              let m = class_getInstanceMethod(type(of: ed), set) else { return }
        typealias SetMode = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(m), to: SetMode.self)(ed, set, on)
    }
    /// 字、提示字带系统的通透效果（和 Siri AI、聚焦的搜索框一样）
    override var allowsVibrancy: Bool { true }
    /// 光标光晕能画到哪：整个启动台（聚焦的搜索框也是这样放大的），不然光晕被文字框左边裁掉一半
    @objc(_indicatorOverlayMaskRectForView:) func indicatorOverlayMaskRect(for view: NSView) -> NSRect {
        let c = window?.contentView ?? self
        return c.convert(c.bounds, to: view)
    }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        updateCaret()
        return ok
    }
}

struct SearchFieldRep: NSViewRepresentable {
    @ObservedObject var s: LauncherState
    var size: CGFloat = 22   // 字号：和 Siri AI 输入条里的字一样大；小屏幕上跟着搜索框缩小

    func makeCoordinator() -> Coordinator { Coordinator(s) }

    func makeNSView(context: Context) -> NSTextField {
        let f = SearchTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: size)
        f.textColor = .labelColor
        // 提示字照 Siri AI 输入条的「Search or Ask」：英文、西班牙语、阿拉伯语用苹果自己的译法（系统 SpotlightUIInternal 里的 SIRI_SEARCH_PLACEHOLDER），
        // 简体中文苹果写「搜索或提问」，改短成「搜或问」（2026-12-11 我定的）。字由系统文字框自己画，系统占位文字颜色
        f.placeholderString = L("搜或问", "Search or Ask", "Busca o pregunta", "ابحث أو اسأل")
        let st = s
        f.showsCaret = { [weak st] in st?.searchActive ?? false }
        f.cell?.usesSingleLineMode = true
        f.cell?.lineBreakMode = .byTruncatingTail
        f.delegate = context.coordinator
        s.searchField = f
        return f
    }
    func updateNSView(_ f: NSTextField, context: Context) {
        if f.stringValue != s.query, (f.currentEditor() as? NSTextView)?.hasMarkedText() != true { f.stringValue = s.query }
        if f.font?.pointSize != size {   // 换到大小不一样的屏幕上：正在编辑的那一格也跟着换
            f.font = .systemFont(ofSize: size)
            (f.currentEditor() as? NSTextView)?.font = f.font
        }
        (f as? SearchTextField)?.updateCaret()
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let s: LauncherState
        init(_ s: LauncherState) { self.s = s }
        func controlTextDidChange(_ n: Notification) {
            guard let f = n.object as? NSTextField else { return }
            s.query = f.stringValue
            (f as? SearchTextField)?.updateCaret()
        }
    }
}

struct TitleFieldRep: NSViewRepresentable {
    let s: LauncherState
    let initial: String
    var size: CGFloat = 28

    func makeCoordinator() -> Coordinator { Coordinator(s) }

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField(string: initial)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.alignment = .center
        f.font = .systemFont(ofSize: size, weight: .semibold)
        f.textColor = .labelColor
        f.cell?.usesSingleLineMode = true
        f.delegate = context.coordinator
        f.target = context.coordinator
        f.action = #selector(Coordinator.commit(_:))
        s.titleField = f
        DispatchQueue.main.async {
            f.window?.makeFirstResponder(f)
            f.currentEditor()?.selectAll(nil)
        }
        return f
    }
    func updateNSView(_ f: NSTextField, context: Context) {}

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let s: LauncherState
        init(_ s: LauncherState) { self.s = s }
        @objc func commit(_ sender: NSTextField) { s.finishRename() }
    }
}

struct FolderLayer: View {
    @ObservedObject var s: LauncherState

    var body: some View {
        let g = s.geo
        if let f = s.openFolder {
            let fg = s.folderGeo
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(s.folderTiles) { t in
                        TileView(item: t.item, name: s.name(of: t.item), selected: t.selected, picked: t.picked,
                                 pressed: s.pressedID == t.id, badge: s.badge(for: t.item), fresh: s.isFresh(t.item),
                                 editing: s.editing, deletable: s.isDeletable(t.item),
                                 icons: s.icons, iconSize: fg.iconSize, labelWidth: fg.cell.width - 8, labelFont: g.labelFont, labelGap: g.labelGap)
                            .opacity(t.hidden ? 0 : 1)
                            .position(x: t.center.x, y: t.center.y + g.labelBlock / 2)
                            .transition(TileView.transition(quiet: s.quietInsert))
                    }
                }
                .frame(width: fg.panel.width, height: fg.panel.height, alignment: .topLeading)
                .offset(x: -CGFloat(s.folderPage) * fg.panel.width + s.folderDrag)
                .frame(width: fg.panel.width, height: fg.panel.height, alignment: .topLeading)
                .clipShape(shape)
                .background {   // Siri AI「应用程序」面板那块系统玻璃，和启动台背景一个调子（2026-12-11 我定的）
                    shape.fill(Color.clear).glassEffect(SiriGlass.panel, in: shape)
                }
                .position(x: fg.panel.midX, y: fg.panel.midY)

                if fg.pages > 1 {
                    PageDots(count: fg.pages, current: s.folderPage,
                             centers: g.dotCenters(fg.pages, y: fg.panel.maxY - 16, midX: fg.panel.midX))
                }

                // 文件夹名画在面板玻璃上面一层：玻璃边会把附近 30 多点内的东西折进那道亮边，名字在玻璃下面时亮边里有一串白色碎影
                Group {
                    if s.renaming {
                        TitleFieldRep(s: s, initial: f.name, size: 28 * g.barScale)
                            .frame(width: fg.title.width, height: 40 * g.barScale)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08)))
                    } else {
                        let ink = s.labelInk   // 文件夹名直接在背景玻璃上：和图标名字同一套
                        Text(f.name)
                            .font(.system(size: 28 * g.barScale, weight: .semibold))   // 小屏幕上跟着图标等比缩小
                            .foregroundStyle(ink.map { AnyShapeStyle($0.color.opacity($0.opacity)) } ?? AnyShapeStyle(.primary))
                            .lineLimit(1)
                            .frame(width: fg.title.width)
                    }
                }
                .position(x: fg.title.midX, y: fg.title.midY)
            }
            .frame(width: g.W, height: g.H, alignment: .topLeading)
        }
    }
}

struct DragLayer: View {
    @ObservedObject var drag: DragModel
    let s: LauncherState
    var body: some View {
        if let item = drag.item {
            let S = drag.iconSize
            let lb = s.geo.labelBlock
            let anchor = UnitPoint(x: 0.5, y: (S / 2) / (S + lb))   // 以图标中心缩放（名字在下面）
            ZStack(alignment: .topLeading) {
                // 一起拖的：从原位飞过来叠在按住的这个下面（最多露 3 个），松手时散开、飞到各自落下的地方
                ForEach(Array(zip(drag.extras.prefix(12), drag.poses.prefix(12)).enumerated()), id: \.element.0.id) { k, pair in
                    let (off, angle) = DragModel.stack(k, S)
                    GhostIcon(item: pair.0, icons: s.icons, size: S)
                        .modifier(Gather(progress: drag.gather, pose: pair.1, angle: angle,
                                         end: CGPoint(x: drag.location.x + off.x * drag.scale, y: drag.location.y + off.y * drag.scale),
                                         endScale: drag.scale, endOpacity: k < 3 ? drag.opacity : 0))
                        .zIndex(Double(-k))
                }
                TileView(item: item, name: s.name(of: item), icons: s.icons,
                         iconSize: S, labelWidth: drag.labelWidth, labelFont: s.geo.labelFont, labelGap: s.geo.labelGap, ink: s.labelInk, labelOpacity: drag.labelOpacity)
                    .scaleEffect(drag.scale, anchor: anchor)
                    .opacity(drag.opacity)
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                    .position(x: drag.location.x, y: drag.location.y + lb / 2)
                    .zIndex(1)
                if !drag.extras.isEmpty {   // 一共拖着几个：右上角一个选中色的数字，和访达一样
                    CountBadge(n: drag.extras.count + 1, size: max(20, S * 0.3))
                        .scaleEffect(drag.gather)
                        .opacity(Double(drag.gather) * drag.opacity)
                        .position(x: drag.location.x + S * 0.4 * drag.scale, y: drag.location.y - S * 0.4 * drag.scale)
                        .zIndex(2)
                }
            }
            .frame(width: s.geo.W, height: s.geo.H, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}

/// 一起拖的图标：只有图标、不带名字（文件夹用普通底板，歪着时液态玻璃会闪）
struct GhostIcon: View {
    let item: Item
    @ObservedObject var icons: IconStore
    let size: CGFloat
    var body: some View {
        switch item {
        case .app(let id): AppIcon(icons: icons, id: id, size: size)
        case .folder(let f): FolderIcon(apps: f.apps, icons: icons, size: size, flat: true)
        }
    }
}

/// 聚拢进度 0 = 在 pose（原位 / 落下的位置），1 = 叠在鼠标下面那一摞里。
/// 位置、大小、不透明度跟着进度一起走；摞的位置跟着鼠标，松手时也跟着按住的那个一起动画过去
struct Gather: ViewModifier, Animatable {
    var progress: CGFloat
    let pose: GhostPose
    let angle: Double
    var end: CGPoint
    var endScale: CGFloat
    var endOpacity: Double
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<Double, AnimatablePair<CGFloat, CGFloat>>> {
        get { AnimatablePair(AnimatablePair(progress, endScale), AnimatablePair(endOpacity, AnimatablePair(end.x, end.y))) }
        set {
            progress = newValue.first.first; endScale = newValue.first.second
            endOpacity = newValue.second.first; end = CGPoint(x: newValue.second.second.first, y: newValue.second.second.second)
        }
    }
    func body(content: Content) -> some View {
        let p = max(0, min(1, progress))
        content
            .scaleEffect(pose.scale + (endScale - pose.scale) * p)
            .rotationEffect(.degrees(angle * Double(p)))
            .opacity(pose.opacity + (endOpacity - pose.opacity) * Double(p))
            .shadow(color: .black.opacity(0.22 * Double(p)), radius: 6, y: 3)
            .position(x: pose.start.x + (end.x - pose.start.x) * progress, y: pose.start.y + (end.y - pose.start.y) * progress)
    }
}

struct CountBadge: View {
    let n: Int
    let size: CGFloat
    var body: some View {
        Text("\(n)")
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, size * 0.26)
            .frame(minWidth: size, minHeight: size, maxHeight: size)
            .background(Capsule().fill(Color.accentColor))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
}

// MARK: - ⌘空格 搜索结果列表

extension View {
    /// 放进 r 这一格：里面的东西照 13.3 寸屏上的大小排好，再整块缩小 k 倍（小屏幕上列表跟着搜索框等比缩小，见 Geo.barScale；k = 1 就是原样）
    func fitted(_ r: CGRect, _ k: CGFloat) -> some View {
        frame(width: r.width / k, height: r.height / k)
            .scaleEffect(k)
            .frame(width: r.width, height: r.height)
            .position(x: r.midX, y: r.midY)
    }
}

struct SpotlightLayer: View {
    @ObservedObject var s: LauncherState
    var body: some View {
        let lay = s.spotLayout
        let k = s.geo.barScale
        let shape = RoundedRectangle(cornerRadius: 20 * k, style: .continuous)
        ZStack(alignment: .topLeading) {
            if !lay.rows.isEmpty {
                shape.fill(Color.clear).glassEffect(SiriGlass.panel, in: shape)   // 和 Siri AI 的搜索结果面板同一块系统玻璃
                .frame(width: lay.panel.width, height: lay.panel.height)
                .position(x: lay.panel.midX, y: lay.panel.midY)
            }

            ForEach(Array(lay.headers.enumerated()), id: \.offset) { _, h in
                Text(h.0)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .fitted(h.1, k)
            }
            ForEach(Array(lay.rows.enumerated()), id: \.element.0.id) { i, r in
                SpotRowView(row: r.0, selected: i == s.spotSelected, keyed: s.spotKeyed || s.spotPointed, dimmed: s.askPick != nil, icons: s.icons)
                    .fitted(r.1, k)
            }
            // 选到「问 AI」：右边列出本机能用的 AI，默认的打勾
            if let ask = s.askLayout {
                let side = RoundedRectangle(cornerRadius: 20 * k, style: .continuous)
                side.fill(Color.clear).glassEffect(SiriGlass.panel, in: side)
                    .frame(width: ask.panel.width, height: ask.panel.height)
                    .position(x: ask.panel.midX, y: ask.panel.midY)
                ForEach(Array(s.askChoices.enumerated()), id: \.element.id) { i, c in
                    if ask.rows.indices.contains(i) {
                        AskChoiceView(choice: c, selected: i == s.askPick, isDefault: c.id == s.askDefaultID)
                            .fitted(ask.rows[i], k)
                    }
                }
            }
        }
        .frame(width: s.geo.W, height: s.geo.H, alignment: .topLeading)
    }
}

/// 「问 AI」右边列表里的一行：图标、名字，默认的那个打勾；选中时提示 ⌘↩ 能设为默认
struct AskChoiceView: View {
    let choice: AskChoice
    let selected: Bool
    let isDefault: Bool
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: choice.url.path)).resizable().interpolation(.high)
            .frame(width: 26, height: 26)
            Text(choice.name).font(.system(size: 15)).foregroundStyle(selected ? Color.white : Color.primary).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            if isDefault {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(selected ? Color.white.opacity(0.9) : Color.secondary)
            } else if selected {
                Text(SpotRowView.makeDefault).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75)).fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Color.accentColor.opacity(0.85) : Color.clear))
        .animation(.smooth(duration: 0.1), value: selected)
    }
}

struct SpotRowView: View {
    let row: SpotRow
    let selected: Bool
    var keyed = false   // 用 ↑↓ 选到、鼠标指到的：文件按空格就能预览
    var dimmed = false  // 正在右边的 AI 列表里选：这一行的高亮淡一点（焦点在右边）
    @ObservedObject var icons: IconStore
    var body: some View {
        HStack(spacing: 12) {
            Group {
                switch row {
                case .app(let a): AppIcon(icons: icons, id: a.id, size: 34)
                case .file(let f): Image(nsImage: f.icon).resizable().interpolation(.high).frame(width: 36, height: 36)
                case .setting(let h): Image(nsImage: SettingsIndex.shared.icon(h)).resizable().interpolation(.high).frame(width: 36, height: 36)
                case .calc, .convert, .fx: Image(nsImage: Self.calcIcon).resizable().interpolation(.high).frame(width: 36, height: 36)
                case .site: Image(systemName: "link").font(.system(size: 22)).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                case .command(let c): Image(systemName: c.symbol).font(.system(size: 22)).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                case .define: Image(nsImage: Self.dictIcon).resizable().interpolation(.high).frame(width: 36, height: 36)
                case .web: Image(systemName: "globe").font(.system(size: 23)).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                case .ask: Image(systemName: "sparkles").font(.system(size: 23)).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                case .paste(let p): Image(nsImage: p.icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: 36, height: 36)
                case .content(let h):
                    if let img = h.image {   // 联系人头像：圆的
                        Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill).frame(width: 34, height: 34).clipShape(Circle())
                    } else {
                        Image(nsImage: h.square ?? h.kind.appIcon).resizable().interpolation(.high).frame(width: 36, height: 36)
                    }
                }
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16.5)).foregroundStyle(selected ? Color.white : Color.primary).lineLimit(1).truncationMode(.middle)
                if let sub {
                    Text(sub).font(.system(size: 12.5)).foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(1).truncationMode(subTruncation)
                }
            }
            Spacer(minLength: 8)
            if selected && !dimmed {
                Text(hint).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? (dimmed ? Color.white.opacity(0.16) : Color.accentColor.opacity(0.85)) : Color.clear)
        )
        .animation(.smooth(duration: 0.1), value: selected)
    }
    static let calcIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/Calculator.app")
    static var makeDefault: String { L("⌘↩ 设为默认", "⌘↩ Make Default", "⌘↩ Predeterminar", "\u{2066}⌘↩\u{2069} تعيين كافتراضي") }
    /// 「在网上搜索」「问 AI」两行都有、选中的这行又不在上面时，提示 ⌘↩ 能把它设为默认
    private var canMakeDefault: Bool {
        let d = AppSettings.shared.data
        guard d.askOn, SpotKind.web.isOn else { return false }
        switch row {
        case .web: return d.askFirst
        case .ask: return !d.askFirst
        default: return false
        }
    }
    static let dictIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/Dictionary.app")

    private var title: String {
        switch row {
        case .calc(let c): return "= " + c.display
        case .convert(let c): return "= " + c.display
        case .fx(let h): return "= " + h.display
        case .site(_, let typed): return typed
        case .command(let c): return c.title
        case .app(let a): return a.name
        case .setting(let h): return h.title
        case .define(let d): return d.word
        case .file(let f): return f.name
        case .web(let q): return L("在网上搜索「\(q)」", "Search the web for “\(q)”", "Buscar “\(q)” en la web", "البحث في الويب عن «\(q)»")
        case .ask(let q): return L("问 AI「\(q)」", "Ask AI “\(q)”", "Preguntar a la IA “\(q)”", "اسأل الذكاء الاصطناعي «\(q)»")
        case .paste(let p): return p.title
        case .content(let h): return h.title
        }
    }
    private var sub: String? {
        switch row {
        case .calc(let c): return c.expr
        case .convert(let c): return c.input
        case .fx(let h): return h.note
        case .site:
            let b = WebSearch.current.browserName
            return b.isEmpty ? L("打开这个网站", "Open this website", "Abrir este sitio web", "فتح هذا الموقع")
                             : L("用 \(b) 打开", "Open in \(b)", "Abrir en \(b)", "فتح في \(b)")
        case .command(let c):
            return c.asks ? L("系统命令 · 会先问一下", "System command · asks first", "Comando del sistema · pregunta antes", "أمر النظام · يطلب التأكيد أولًا")
                          : L("系统命令", "System command", "Comando del sistema", "أمر النظام")
        case .app(let a): return (a.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        case .setting(let h): return h.pane.isEmpty ? L("系统设置", "System Settings", "Ajustes del Sistema", "إعدادات النظام") : L("系统设置 › ", "System Settings › ", "Ajustes del Sistema › ", "إعدادات النظام › ") + h.pane
        case .define(let d): return d.text
        case .file(let f): return f.folder
        case .web:
            let e = WebSearch.current
            return L("用 \(e.browserName) 在 \(e.name) 中搜索", "Search \(e.name) in \(e.browserName)", "Buscar en \(e.name) con \(e.browserName)", "البحث في \(e.name) باستخدام \(e.browserName)")
        case .ask:
            if let a = AskApp.effective { return L("在 \(a.name) 里问", "Ask in \(a.name)", "Preguntar en \(a.name)", "اسأل في \(a.name)") }
            return L("没找到 AI App，回车去设置里挑一个", "No AI app found. Press Return to choose one in Settings", "No hay apps de IA. Pulsa Retorno para elegir una en Ajustes", "لا يوجد تطبيق ذكاء. اضغط الرجوع لاختيار واحد في الإعدادات")
        case .paste: return L("打开 AI，自动贴进对话框", "Opens an AI and pastes it into the chat", "Abre una IA y lo pega en el chat", "يفتح ذكاءً ويلصقه في المحادثة")
        case .content(let h): return h.sub
        }
    }
    /// 路径从中间省略（两头都看得到）；解释、算式从后面省略
    private var subTruncation: Text.TruncationMode {
        switch row {
        case .define, .calc, .convert, .fx, .content: return .tail
        default: return .middle
        }
    }
    private var hint: String {
        switch row {
        case .calc: return L("↩ 拷贝结果", "↩ Copy Result", "↩ Copiar resultado", "↩ نسخ النتيجة")
        case .convert, .fx: return L("↩ 拷贝数字   ⌘↩ 连单位拷贝", "↩ Copy Number   ⌘↩ Copy with Unit", "↩ Copiar número   ⌘↩ Copiar con unidad", "↩ نسخ الرقم   \u{2066}⌘↩\u{2069} نسخ مع الوحدة")
        case .site: return L("↩ 打开   ⌘↩ 拷贝网址", "↩ Open   ⌘↩ Copy Address", "↩ Abrir   ⌘↩ Copiar dirección", "↩ فتح   \u{2066}⌘↩\u{2069} نسخ العنوان")
        case .command: return L("↩ 执行", "↩ Run", "↩ Ejecutar", "↩ تنفيذ")
        case .app: return L("↩ 打开   ⌘↩ 在访达中显示", "↩ Open   ⌘↩ Show in Finder", "↩ Abrir   ⌘↩ Mostrar en Finder", "↩ فتح   \u{2066}⌘↩\u{2069} إظهار في Finder")
        case .file(let f):
            // 文件：回车拷贝；文件夹：回车在访达里打开它
            let first = f.isFolder ? L("↩ 打开", "↩ Open", "↩ Abrir", "↩ فتح") : L("↩ 拷贝", "↩ Copy", "↩ Copiar", "↩ نسخ")
            let preview = keyed ? L("空格 预览", "Space Preview", "Espacio Previsualizar", "مسافة معاينة")
                                : L("⌘Y 预览", "⌘Y Preview", "⌘Y Previsualizar", "\u{2066}⌘Y\u{2069} معاينة")
            return first + "   " + L("⌘↩ 在访达中显示", "⌘↩ Show in Finder", "⌘↩ Mostrar en Finder", "\u{2066}⌘↩\u{2069} إظهار في Finder") + "   " + preview
        case .setting: return L("↩ 打开", "↩ Open", "↩ Abrir", "↩ فتح")
        case .define: return L("↩ 在词典中查看", "↩ Open in Dictionary", "↩ Abrir en Diccionario", "↩ فتح في القاموس")
        case .web: return L("↩ 搜索", "↩ Search", "↩ Buscar", "↩ بحث") + (canMakeDefault ? "   " + Self.makeDefault : "")
        case .paste: return L("↩ 打开", "↩ Open", "↩ Abrir", "↩ فتح")
        case .ask: return L("↩ 问", "↩ Ask", "↩ Preguntar", "↩ اسأل") + (canMakeDefault ? "   " + Self.makeDefault : "")
        case .content(let h):
            let open = L("↩ 打开", "↩ Open", "↩ Abrir", "↩ فتح")
            switch h.kind {
            case .shortcuts: return L("↩ 运行   ⌘↩ 编辑", "↩ Run   ⌘↩ Edit", "↩ Ejecutar   ⌘↩ Editar", "↩ تشغيل   \u{2066}⌘↩\u{2069} تحرير")
            case .contacts where h.copy != nil:
                let isPhone = h.copy?.contains("@") == false
                return open + "   " + (isPhone ? L("⌘↩ 拷贝号码", "⌘↩ Copy Number", "⌘↩ Copiar número", "\u{2066}⌘↩\u{2069} نسخ الرقم")
                                               : L("⌘↩ 拷贝邮箱", "⌘↩ Copy Email", "⌘↩ Copiar correo", "\u{2066}⌘↩\u{2069} نسخ البريد"))
            case .safari, .browsers: return open + "   " + L("⌘↩ 拷贝链接", "⌘↩ Copy Link", "⌘↩ Copiar enlace", "\u{2066}⌘↩\u{2069} نسخ الرابط")
            case .notes where h.copy != nil, .messages where h.copy != nil, .mail where h.copy != nil: return open + "   " + L("⌘↩ 拷贝内容", "⌘↩ Copy Text", "⌘↩ Copiar texto", "\u{2066}⌘↩\u{2069} نسخ النص")
            default: return open
            }
        }
    }
}
