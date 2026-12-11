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
        let dimP = folderOpen || s.searching ? 1 : clipP
        ZStack(alignment: .topLeading) {
            // 图标网格在下面另一层（GridLayer，由系统图层动画左右滑、变糊变暗）；这里只放页码点
            if s.pageCount > 1 {
                PageDots(count: s.pageCount, current: s.currentPage, centers: g.dotCenters(s.pageCount), ink: s.labelInk)
                    .opacity(s.handoff ? 0 : 1 - dimP)   // 交给 Siri AI 时只留搜索框
                    .animation(.smooth(duration: 0.18), value: dimP == 1)
            }
            if s.searching {
                AppearLayer(a: s.appear, anchor: g.zoomAnchor) { SpotlightLayer(s: s) }
                    .opacity(s.handoff ? 0 : 1)
                    .transition(.scale(scale: 0.98, anchor: .top).combined(with: .opacity))
            } else if s.clipOpen {
                // 开着时往下拉：跟着手指淡出、缩小、往下沉，拉够了松手收起，没拉够松手弹回去
                let p = clipP
                AppearLayer(a: s.appear, anchor: g.zoomAnchor) { ClipboardLayer(s: s, clips: s.clips) }
                    .opacity(s.handoff ? 0 : 0.15 + 0.85 * p)
                    .scaleEffect(CGFloat(0.92 + 0.08 * p), anchor: UnitPoint(x: g.searchRect.midX / max(1, g.W), y: g.searchRect.maxY / max(1, g.H)))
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
        .animation(.smooth(duration: 0.3), value: s.handoff)
    }
}

/// 启动台的背景：系统液态玻璃（和系统「应用程序」窗口同一种），固定深色，铺满整屏，单独一层放在图标下面。
/// 系统是浅色模式时背后的窗口大多是白的，深色玻璃透出来发灰：这时照系统自带的「着色」玻璃（系统设置「外观 → 液态玻璃 → 着色」）压深，
/// 和深色模式一样深。系统的「着色」开关只能整个程序一起开（⌘Tab、搜索框就和程序坞对不上了），所以用玻璃自己的着色色（系统接口），
/// 只给这一块：深灰 25%、70%，本机实测和系统「着色」玻璃平均只差 2.5 级亮度（同样的白窗口在背后：清透 143、系统着色 84、这样 82）
final class LauncherGlass: NSView {
    private let glass = NSGlassEffectView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(tinted: Bool) {
        let c: NSColor? = tinted ? NSColor(white: 0.25, alpha: 0.7) : nil
        if glass.tintColor != c { glass.tintColor = c }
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
                         icons: s.icons, iconSize: g.iconSize, labelWidth: g.labelWidth, labelFont: g.labelFont, ink: s.labelInk)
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
    var ink: Ink? = nil   // 名字的样子：背景玻璃上照系统（深色模式白字）；文件夹面板里（另一块玻璃上）用系统文字颜色
    var labelOpacity: Double = 1   // 拖着走时名字淡出

    /// 图标出现 / 消失：新合成的文件夹从小一点弹出来；一起拖的图标被拿起时马上让给飞走的替身
    static func transition(quiet: Bool) -> AnyTransition {
        quiet ? .identity : .asymmetric(insertion: .scale(scale: 0.8).combined(with: .opacity),
                                        removal: .opacity.animation(.smooth(duration: 0.06)))
    }

    var body: some View {
        let isFolder = item.folder != nil
        VStack(spacing: 6) {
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
        let h = s.geo.searchRect.height
        let strong = SystemLook.increaseContrast      // 系统「增强对比度」开着：提示字和放大镜也用实心
        let hint: AnyShapeStyle = strong ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
        ZStack(alignment: .leading) {
            // 胶囊（两头半圆，和 Siri AI 的输入条一样）；玻璃和程序坞同一种（DockGlass），跟着启动台固定深色、白字，
            // 双指下拉切到只有深色的 Siri AI 输入条不跳色；大小不动（2026-12-11 我定的）
            DockGlass(corner: h / 2)
                .frame(height: h)
            SearchFieldRep(s: s)
                .padding(.leading, 68)   // 打的字和提示字「搜索」左边对齐：26（左边距）+ 28（放大镜那一格）+ 8 + 6
                .padding(.trailing, 16)
            // 放大镜在左边；没打字时光标后面是灰色提示字「搜索」，右边靠边再放一行更小更淡的「双指下拉 → Siri」（Siri AI 和普通 Siri 都写 Siri），
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(hint)
                    .frame(width: 28)
                if empty {
                    Text(L("搜索", "Search", "Buscar", "بحث"))
                        .font(.system(size: 22))
                        .foregroundStyle(hint)
                        .padding(.leading, 6)
                }
                Spacer(minLength: 12)
                if empty {
                    Text(L("双指下拉 → Siri", "Two-finger swipe down → Siri", "Desliza dos dedos abajo → Siri", "اسحب بإصبعين للأسفل ← \u{2066}Siri\u{2069}"))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(hint)
                        .opacity(strong ? 1 : 0.75)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 26)   // 两头是半圆：放大镜、右边提示字往里一点，不贴着弧边
            .padding(.trailing, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)
            .animation(.smooth(duration: 0.18), value: empty)
        }
    }
}

/// 程序坞、系统 ⌘Tab 那种系统玻璃（SwitcherGlass）放进 SwiftUI：搜索框用它，和程序坞一个样子
struct DockGlass: NSViewRepresentable {
    let corner: CGFloat
    func makeNSView(context: Context) -> SwitcherGlass {
        let g = SwitcherGlass(frame: .zero)
        g.cornerRadius = corner
        return g
    }
    func updateNSView(_ g: SwitcherGlass, context: Context) {
        if g.cornerRadius != corner { g.cornerRadius = corner }
    }
}

final class SearchTextField: NSTextField {
    var caretColor: NSColor = .labelColor
    /// 键盘从启动台一打开就接在搜索框上，但只有真的进了搜索（打字、回车、点搜索框）才显示光标，
    /// 不然手势慢慢打开启动台时光标在搜索框里闪，看着像已经进了搜索
    var showsCaret: () -> Bool = { true }
    /// 光标和字一个颜色（系统主文字色），一眼能看出搜索框是激活的；没进搜索时透明
    func updateCaret() {
        (currentEditor() as? NSTextView)?.insertionPointColor = showsCaret() ? caretColor : .clear
    }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        updateCaret()
        return ok
    }
}

struct SearchFieldRep: NSViewRepresentable {
    @ObservedObject var s: LauncherState

    func makeCoordinator() -> Coordinator { Coordinator(s) }

    func makeNSView(context: Context) -> NSTextField {
        let f = SearchTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 22)   // 和提示字「搜索」、Siri AI 输入条里的字一样大（2026-12-01 晚上：搜索框改成和 Siri AI 一样 520×86，字从 16 加到 22）
        f.textColor = .labelColor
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

    func makeCoordinator() -> Coordinator { Coordinator(s) }

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField(string: initial)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.alignment = .center
        f.font = .systemFont(ofSize: 28, weight: .semibold)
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
                Group {
                    if s.renaming {
                        TitleFieldRep(s: s, initial: f.name)
                            .frame(width: fg.title.width, height: 40)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08)))
                    } else {
                        let ink = s.labelInk   // 文件夹名直接在背景玻璃上：和图标名字同一套
                        Text(f.name)
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(ink.map { AnyShapeStyle($0.color.opacity($0.opacity)) } ?? AnyShapeStyle(.primary))
                            .lineLimit(1)
                            .frame(width: fg.title.width)
                    }
                }
                .position(x: fg.title.midX, y: fg.title.midY)

                ZStack(alignment: .topLeading) {
                    ForEach(s.folderTiles) { t in
                        TileView(item: t.item, name: s.name(of: t.item), selected: t.selected, picked: t.picked,
                                 pressed: s.pressedID == t.id, badge: s.badge(for: t.item), fresh: s.isFresh(t.item),
                                 editing: s.editing, deletable: s.isDeletable(t.item),
                                 icons: s.icons, iconSize: fg.iconSize, labelWidth: fg.cell.width - 8, labelFont: g.labelFont)
                            .opacity(t.hidden ? 0 : 1)
                            .position(x: t.center.x, y: t.center.y + g.labelBlock / 2)
                            .transition(TileView.transition(quiet: s.quietInsert))
                    }
                }
                .frame(width: fg.panel.width, height: fg.panel.height, alignment: .topLeading)
                .offset(x: -CGFloat(s.folderPage) * fg.panel.width + s.folderDrag)
                .frame(width: fg.panel.width, height: fg.panel.height, alignment: .topLeading)
                .clipShape(shape)
                .background {   // 系统液态玻璃
                    shape.fill(Color.clear).glassEffect(.regular, in: shape)
                }
                .position(x: fg.panel.midX, y: fg.panel.midY)

                if fg.pages > 1 {
                    PageDots(count: fg.pages, current: s.folderPage,
                             centers: g.dotCenters(fg.pages, y: fg.panel.maxY - 16, midX: fg.panel.midX))
                }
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
                         iconSize: S, labelWidth: drag.labelWidth, labelFont: s.geo.labelFont, ink: s.labelInk, labelOpacity: drag.labelOpacity)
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

struct SpotlightLayer: View {
    @ObservedObject var s: LauncherState
    var body: some View {
        let lay = s.spotLayout
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        ZStack(alignment: .topLeading) {
            if !lay.rows.isEmpty {
                shape.fill(Color.clear).glassEffect(.regular, in: shape)   // 系统液态玻璃
                .frame(width: lay.panel.width, height: lay.panel.height)
                .position(x: lay.panel.midX, y: lay.panel.midY)
            }

            ForEach(Array(lay.headers.enumerated()), id: \.offset) { _, h in
                Text(h.0)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: h.1.width, height: h.1.height, alignment: .bottomLeading)
                    .position(x: h.1.midX, y: h.1.midY)
            }
            ForEach(Array(lay.rows.enumerated()), id: \.element.0.id) { i, r in
                SpotRowView(row: r.0, selected: i == s.spotSelected, keyed: s.spotKeyed, icons: s.icons)
                    .frame(width: r.1.width, height: r.1.height)
                    .position(x: r.1.midX, y: r.1.midY)
            }
        }
        .frame(width: s.geo.W, height: s.geo.H, alignment: .topLeading)
    }
}

struct SpotRowView: View {
    let row: SpotRow
    let selected: Bool
    var keyed = false   // 用 ↑↓ 选到的：文件按空格就能预览
    @ObservedObject var icons: IconStore
    var body: some View {
        HStack(spacing: 12) {
            Group {
                switch row {
                case .app(let a): AppIcon(icons: icons, id: a.id, size: 34)
                case .file(let f): Image(nsImage: f.icon).resizable().interpolation(.high).frame(width: 36, height: 36)
                case .setting(let h): Image(nsImage: SettingsIndex.shared.icon(h)).resizable().interpolation(.high).frame(width: 36, height: 36)
                case .calc, .convert: Image(nsImage: Self.calcIcon).resizable().interpolation(.high).frame(width: 36, height: 36)
                case .site: Image(systemName: "link").font(.system(size: 22)).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                case .command(let c): Image(systemName: c.symbol).font(.system(size: 22)).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                case .define: Image(nsImage: Self.dictIcon).resizable().interpolation(.high).frame(width: 36, height: 36)
                case .web: Image(systemName: "globe").font(.system(size: 23)).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                case .ask: Image(systemName: "sparkles").font(.system(size: 23)).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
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
            if selected {
                Text(hint).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.85) : Color.clear)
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
        case .site(_, let typed): return typed
        case .command(let c): return c.title
        case .app(let a): return a.name
        case .setting(let h): return h.title
        case .define(let d): return d.word
        case .file(let f): return f.name
        case .web(let q): return L("在网上搜索「\(q)」", "Search the web for “\(q)”", "Buscar “\(q)” en la web", "البحث في الويب عن «\(q)»")
        case .ask(let q): return L("问 AI「\(q)」", "Ask AI “\(q)”", "Preguntar a la IA “\(q)”", "اسأل الذكاء الاصطناعي «\(q)»")
        case .content(let h): return h.title
        }
    }
    private var sub: String? {
        switch row {
        case .calc(let c): return c.expr
        case .convert(let c): return c.input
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
            let c = AskStore.shared.config
            guard c.ready else { return L("还没填 AI 接口，回车去设置", "No AI service set up yet. Press Return to set one up", "Aún no hay servicio de IA. Pulsa Retorno para configurarlo", "لم تُضبط خدمة الذكاء الاصطناعي بعد. اضغط الرجوع لضبطها") }
            return L("用 \(c.useModel) 回答", "Answered by \(c.useModel)", "Responde \(c.useModel)", "يجيب \(c.useModel)")
        case .content(let h): return h.sub
        }
    }
    /// 路径从中间省略（两头都看得到）；解释、算式从后面省略
    private var subTruncation: Text.TruncationMode {
        switch row {
        case .define, .calc, .convert, .content: return .tail
        default: return .middle
        }
    }
    private var hint: String {
        switch row {
        case .calc: return L("↩ 拷贝结果", "↩ Copy Result", "↩ Copiar resultado", "↩ نسخ النتيجة")
        case .convert: return L("↩ 拷贝数字   ⌘↩ 连单位拷贝", "↩ Copy Number   ⌘↩ Copy with Unit", "↩ Copiar número   ⌘↩ Copiar con unidad", "↩ نسخ الرقم   \u{2066}⌘↩\u{2069} نسخ مع الوحدة")
        case .site: return L("↩ 打开   ⌘↩ 拷贝网址", "↩ Open   ⌘↩ Copy Address", "↩ Abrir   ⌘↩ Copiar dirección", "↩ فتح   \u{2066}⌘↩\u{2069} نسخ العنوان")
        case .command: return L("↩ 执行", "↩ Run", "↩ Ejecutar", "↩ تنفيذ")
        case .app: return L("↩ 打开   ⌘↩ 在访达中显示", "↩ Open   ⌘↩ Show in Finder", "↩ Abrir   ⌘↩ Mostrar en Finder", "↩ فتح   \u{2066}⌘↩\u{2069} إظهار في Finder")
        case .file:
            if keyed { return L("↩ 打开   ⌘↩ 在访达中显示   空格 预览", "↩ Open   ⌘↩ Show in Finder   Space Preview", "↩ Abrir   ⌘↩ Mostrar en Finder   Espacio Previsualizar", "↩ فتح   \u{2066}⌘↩\u{2069} إظهار في Finder   مسافة معاينة") }
            return L("↩ 打开   ⌘↩ 在访达中显示   ⌘Y 预览", "↩ Open   ⌘↩ Show in Finder   ⌘Y Preview", "↩ Abrir   ⌘↩ Mostrar en Finder   ⌘Y Previsualizar", "↩ فتح   \u{2066}⌘↩\u{2069} إظهار في Finder   \u{2066}⌘Y\u{2069} معاينة")
        case .setting: return L("↩ 打开", "↩ Open", "↩ Abrir", "↩ فتح")
        case .define: return L("↩ 在词典中查看", "↩ Open in Dictionary", "↩ Abrir en Diccionario", "↩ فتح في القاموس")
        case .web: return L("↩ 搜索", "↩ Search", "↩ Buscar", "↩ بحث") + (canMakeDefault ? "   " + Self.makeDefault : "")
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
