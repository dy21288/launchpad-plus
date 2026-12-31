// 程序入口：窗口、显示/隐藏、鼠标键盘触控板、快捷键、拖到程序坞、菜单
import AppKit
import SwiftUI
import Carbon
import ServiceManagement
import Quartz
import Combine

/// 启动台背景玻璃单独的窗口：按「当前窗口」的样子画玻璃（和系统「应用程序」窗口一样清亮；不这样系统按没激活的窗口画，发灰发雾）
final class GlassWindow: NSWindow {
    @objc func hasKeyAppearance() -> Bool { true }
}

/// 用「不激活的面板」这种窗口：别的 App 全屏时，普通 App 的普通窗口上不了它那块全屏画面（实测只有这种能上），启动台就出不来
final class LauncherWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    /// 系统只给「看起来是当前窗口」的窗口画清透的液态玻璃：手势打开到一半、App 还没到前台时，玻璃也一直按当前窗口的样子画，不会中途变一下
    @objc func hasKeyAppearance() -> Bool { true }
    /// 按键都由启动台自己处理；万一有漏网的，也别「哒」地响一声
    override func noResponder(for eventSelector: Selector) {}
    override func cancelOperation(_ sender: Any?) {}
    /// 输入法正在拼字（还没上屏）时通知一声：这时要把「搜索」占位字收起来
    var onComposing: ((Bool) -> Void)?
    private lazy var editor: ComposeTextView = {
        let t = ComposeTextView(frame: .zero)
        t.isFieldEditor = true
        t.onComposing = { [weak self] m in self?.onComposing?(m) }
        t.accepts = { [weak self] in self?.inputAllowed?() ?? true }
        return t
    }()
    /// 搜索框现在收不收字（进了搜索才收）
    var inputAllowed: (() -> Bool)?
    /// 启动台自己用掉了一个键：接下来一小会儿输入法补送来的字不收
    func dropInput() { editor.dropUntil = ProcessInfo.processInfo.systemUptime + 0.08 }
    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        if object is SearchTextField { return editor }
        return super.fieldEditor(createFlag, for: object)
    }

    /// 预览（系统的「快速查看」）从这里拿要看哪几个：搜索结果里的文件、方向键选中的 App、最近拷贝里选中的那条
    var previewURLs: [URL] = []
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
}

extension LauncherWindow: QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURLs.indices.contains(index) ? previewURLs[index] as NSURL : nil
    }
}

/// 手指直接点在屏幕上（iPad 当扩展屏、触控屏）。系统只替「自己接鼠标的普通视图」把手指转成鼠标点按，SwiftUI 画的界面它当成
/// 「自己会接手指」、不转；启动台的界面是 SwiftUI 画的，点按却是在鼠标事件里认的，所以手指点图标、最近拷贝、搜索结果都没反应（实测 macOS 27.3）。
/// 这里直接接手指，交给 Controller 当成鼠标的按下、拖动、松开。只旁听：不挡别的手势（搜索框自己的点按照常），也不被别的手势挡掉
final class FingerRecognizer: NSGestureRecognizer {
    init() {
        super.init(target: nil, action: nil)
        allowedTouchTypes = [.direct]
    }
    required init?(coder: NSCoder) { fatalError() }
    private func pass(_ e: NSEvent) { (NSApp.delegate as? Controller)?.finger(e, in: view) }
    override func touchesBegan(with event: NSEvent) { pass(event) }
    override func touchesMoved(with event: NSEvent) { pass(event) }
    override func touchesEnded(with event: NSEvent) { pass(event) }
    override func touchesCancelled(with event: NSEvent) { pass(event) }
    override func canPrevent(_ preventedGestureRecognizer: NSGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: NSGestureRecognizer) -> Bool { false }
}

/// 「在所有桌面显示」的窗口会掉出后来的桌面，而且自己补不回来（实测：图标窗口只剩第一桌面，背景玻璃两个桌面都在，
/// 在第二桌面打开就只看得到一层模糊、没有图标）。摆出来之前看一眼：哪块屏幕现在的桌面上没有它，就补上
extension NSWindow {
    private typealias SpaceConnFn = @convention(c) () -> Int32
    private typealias DisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias WindowSpacesFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias AddToSpacesFn = @convention(c) (Int32, CFArray, CFArray) -> Void
    private static let spaceSky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static let spaceConn: SpaceConnFn? = spaceSky.flatMap { dlsym($0, "SLSMainConnectionID") }.map { unsafeBitCast($0, to: SpaceConnFn.self) }
    private static let displaySpaces: DisplaySpacesFn? = spaceSky.flatMap { dlsym($0, "SLSCopyManagedDisplaySpaces") }.map { unsafeBitCast($0, to: DisplaySpacesFn.self) }
    private static let windowSpaces: WindowSpacesFn? = spaceSky.flatMap { dlsym($0, "SLSCopySpacesForWindows") }.map { unsafeBitCast($0, to: WindowSpacesFn.self) }
    private static let addToSpaces: AddToSpacesFn? = spaceSky.flatMap { dlsym($0, "SLSAddWindowsToSpaces") }.map { unsafeBitCast($0, to: AddToSpacesFn.self) }

    /// 返回这次补了几个桌面（没缺的是 0）
    @discardableResult
    func joinCurrentSpaces() -> Int {
        guard windowNumber > 0, let conn = Self.spaceConn, let displaySpaces = Self.displaySpaces,
              let windowSpaces = Self.windowSpaces, let add = Self.addToSpaces else { return 0 }
        let c = conn()
        let ids = [windowNumber] as CFArray
        // 还没摆出来过的窗口哪个桌面都不在：第一次摆出来时系统自己放好
        guard let mine = windowSpaces(c, 7, ids)?.takeRetainedValue() as? [Int], !mine.isEmpty,
              let displays = displaySpaces(c)?.takeRetainedValue() as? [[String: Any]] else { return 0 }
        let current = displays.compactMap { ($0["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int }
        let missing = current.filter { !mine.contains($0) }
        if !missing.isEmpty { add(c, ids, missing as CFArray) }
        return missing.count
    }
}

final class ComposeTextView: NSTextView {
    var onComposing: ((Bool) -> Void)?
    /// 打的字带系统的通透效果，和搜索框（SearchTextField）一样
    override var allowsVibrancy: Bool { true }
    /// 键盘从启动台一打开就接在这里，但被启动台自己用掉的键（选图标时的空格、回车）输入法还是会把字补送过来
    /// （实测：选中图标按空格预览，搜索框里多出一个空格）。所以没进搜索时、刚用掉一个键的一小会儿里，送来的字和命令一律不收
    var accepts: () -> Bool = { true }
    var dropUntil: TimeInterval = 0
    private var open: Bool { accepts() && ProcessInfo.processInfo.systemUptime >= dropUntil }
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard open else { return }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onComposing?(hasMarkedText())
    }
    override func unmarkText() {
        super.unmarkText()
        onComposing?(hasMarkedText())
    }
    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard open else { return }
        super.insertText(string, replacementRange: replacementRange)
        onComposing?(hasMarkedText())
    }
    override func doCommand(by selector: Selector) {
        guard open else { return }
        super.doCommand(by: selector)
    }
    /// 现在框里的字，连输入法还没上屏的那段一起算（和系统聚焦一样边拼边搜）；拼音之间输入法加的空格、撇号去掉
    var liveText: String {
        let r = markedRange()
        guard hasMarkedText(), r.location != NSNotFound, let m = Range(r, in: string) else { return string }
        return string.replacingCharacters(in: m, with: string[m].filter { $0 != " " && $0 != "'" })
    }
}

/// 菜单一点开就叫一声（菜单栏的菜单用它去看感谢榜有没有变）
final class MenuOpened: NSObject, NSMenuDelegate {
    var run: () -> Void = {}
    func menuWillOpen(_ menu: NSMenu) { run() }
}

final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

/// 显示器最高刷新率：60 Hz 的屏 60，ProMotion 120，电竞屏 144 / 165……启动台+ 自己控制的动画都按它跑满
enum Refresh {
    static func fps(_ screen: NSScreen?) -> Int { max(60, (screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 60) }
    static func range(_ screen: NSScreen?) -> CAFrameRateRange {
        let m = Float(fps(screen))
        return CAFrameRateRange(minimum: 60, maximum: m, preferred: m)
    }
    /// 系统的「平滑」弹簧（不回弹，和 SwiftUI 的 .smooth、CASpringAnimation 的 bounce 0 同一条）：d 是看起来的时长。
    /// 给逐帧淡入淡出用：返回跑到停稳（差不到千分之一）要多久，和那段时间里的曲线（0 → 1）
    static func smooth(_ d: Double) -> (duration: Double, curve: (Double) -> Double) {
        let w = 2 * Double.pi / max(d, 0.01), end = 9.23 / w
        func x(_ t: Double) -> Double { 1 - (1 + w * t) * exp(-w * t) }
        let full = x(end)
        return (end, { u in x(u * end) / full })
    }
}

/// 启动台整屏淡入淡出：交给系统图层动画，在系统的渲染进程里按屏幕最高刷新率跑，主线程忙一下也不掉帧。
/// 启动台窗口没有窗口阴影，淡它的根图层和淡整个窗口看起来一样；
/// 以前淡窗口透明度要主线程一帧一帧推，每帧还要和窗口服务器同步一次，打开那一下主线程一忙就跳帧
final class LayerFader {
    private let views: [NSView]   // 一起淡的几层，永远同一个动画（第一层是基准：shown、current 读它）。套在别的层里面的那层看到的是乘起来的透明度
    private var gen = 0
    init(_ v: NSView...) { views = v }
    private var layers: [CALayer] { views.compactMap(\.layer) }

    /// 另外带的一层（搜索框那块深色玻璃，套在最后一层里面）：透明度不是同一个数，而是 late(基准透明度)，比别的晚出来、早走。
    /// 深色玻璃压在半透明的背景上，亮壁纸上淡到一半是好大一块黑的（2026-12-13 我录屏说的）；字不在这层里，照旧跟着图标走。
    /// 每次现找（界面重搭后图层会换）；找不到就不管，玻璃跟着外面那层走
    var lateLayer: (() -> CALayer?)?
    static func late(_ a: CGFloat) -> CGFloat { let x = min(1, max(0, a)); return x * x * x * x * x * x }

    /// 现在屏幕上看到的透明度（动画半路上也准）
    var shown: CGFloat {
        guard let l = layers.first else { return 0 }
        return CGFloat((l.presentation() ?? l).opacity)
    }

    /// 停下以后（stop、set 之后）的透明度：停的时候已经按看到的样子写进去了，是准数，不用等这一轮画到屏幕上。
    /// 动画还在跑时这是终点，别用
    var current: CGFloat { CGFloat(layers.first?.opacity ?? 0) }

    /// 马上到 value（手指拖着、收起后）
    func set(_ value: CGFloat, keepLate: Bool = false) {
        stop()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in layers { l.opacity = Float(value) }
        if !keepLate { lateLayer?()?.opacity = Float(Self.late(value)) }
        CATransaction.commit()
    }

    /// 停在现在看到的样子（手势接手、反过来走），原来的收尾不再做
    func stop() {
        gen += 1
        let running = (layers + [lateLayer?()].compactMap { $0 }).filter { $0.animation(forKey: "fade") != nil }
        guard !running.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in running {
            let v = (l.presentation() ?? l).opacity
            l.removeAnimation(forKey: "fade")
            l.opacity = v
        }
        CATransaction.commit()
    }

    /// 系统「平滑」弹簧（不回弹）淡到 value，d = 看起来的时长。except：这一层这次不跟着淡（停在原来的透明度）
    func fade(to value: CGFloat, spring d: Double, except: NSView? = nil, completion: (() -> Void)? = nil) {
        let a = CASpringAnimation(perceptualDuration: d, bounce: 0)
        a.duration = a.settlingDuration
        run(a, to: value, except: except, completion)
    }

    /// 按给定的快慢曲线淡到 value（关启动台时先慢后快地离开）
    func fade(to value: CGFloat, duration d: Double, timing: CAMediaTimingFunction, completion: (() -> Void)? = nil) {
        let a = CABasicAnimation()
        a.duration = d
        a.timingFunction = timing
        run(a, to: value, except: nil, completion)
    }

    private func run(_ a: CABasicAnimation, to value: CGFloat, except: NSView?, _ completion: (() -> Void)?) {
        stop()
        let skip = except?.layer
        let ls = layers.filter { $0 !== skip }
        let target = Float(value)
        // 晚出来的那层套在最后一层里面：那一层这次不跟着淡，它也不动
        let late = skip != nil && skip === layers.last ? nil : lateLayer?()
        let base = CGFloat(layers.first?.opacity ?? 0)
        guard a.duration > 0, ls.contains(where: { abs($0.opacity - target) > 0.001 }) else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for l in ls { l.opacity = target }
            late?.opacity = Float(Self.late(value))
            CATransaction.commit()
            completion?()
            return
        }
        let g = gen
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.gen == g else { return }   // 半路被停下、换了新动画：原来的收尾不做
            completion?()
        }
        a.keyPath = "opacity"
        a.toValue = target
        a.preferredFrameRateRange = Refresh.range(views.first?.window?.screen)
        for l in ls {
            let from = l.opacity   // 每层从自己现在的透明度走（stop 以后就是看到的样子；平时几层一样，上一次有一层没跟着淡时不一样）
            l.opacity = target
            guard abs(from - target) > 0.001 else { continue }
            a.fromValue = from
            l.add(a, forKey: "fade")   // 加进去的是一份拷贝；同一次提交，同时开始
        }
        if let late {
            // 同样的时长、同样的快慢，只是每一刻的透明度换成 late(那一刻的基准透明度)：照着这条动画的曲线取 48 个点。
            // 开始时它不在该在的数上（上一次没跟着淡）：差的那一截顺着同一条曲线补回去，不跳
            let from = CGFloat(late.opacity), off = from - Self.late(base), n = 48
            let ease = Self.easing(a)
            let k = CAKeyframeAnimation(keyPath: "opacity")
            k.duration = a.duration
            k.calculationMode = .linear
            k.preferredFrameRateRange = a.preferredFrameRateRange
            k.values = (0...n).map { i -> Float in
                let e = i == n ? 1 : ease(Double(i) / Double(n) * a.duration)
                return Float(min(1, max(0, Self.late(base + (value - base) * e) + off * (1 - e))))
            }
            late.opacity = Float(Self.late(value))
            if abs(from - Self.late(value)) > 0.001 || abs(base - value) > 0.001 { late.add(k, forKey: "fade") }
        }
        CATransaction.commit()
    }

    /// 这条动画过了 t 秒走到几成（0～1）：不回弹的弹簧按公式算，别的按它的快慢曲线（三次贝塞尔）算
    private static func easing(_ a: CABasicAnimation) -> (Double) -> CGFloat {
        if let s = a as? CASpringAnimation {
            let w = sqrt(s.stiffness / max(0.0001, s.mass))   // 不回弹 = 临界阻尼
            return { t in CGFloat(1 - (1 + w * t) * exp(-w * t)) }
        }
        var c1 = [Float](repeating: 0, count: 2), c2 = [Float](repeating: 0, count: 2)
        let f = a.timingFunction ?? CAMediaTimingFunction(name: .default)
        f.getControlPoint(at: 1, values: &c1)
        f.getControlPoint(at: 2, values: &c2)
        let x1 = Double(c1[0]), y1 = Double(c1[1]), x2 = Double(c2[0]), y2 = Double(c2[1]), d = max(0.0001, a.duration)
        func bez(_ u: Double, _ p1: Double, _ p2: Double) -> Double { 3 * (1 - u) * (1 - u) * u * p1 + 3 * (1 - u) * u * u * p2 + u * u * u }
        return { t in
            let x = min(1, max(0, t / d))
            var lo = 0.0, hi = 1.0
            for _ in 0..<20 { let m = (lo + hi) / 2; if bez(m, x1, x2) < x { lo = m } else { hi = m } }
            return CGFloat(bez((lo + hi) / 2, y1, y2))
        }
    }
}

/// 整个窗口淡入淡出（⌘Tab 面板用：它有系统画的窗口阴影，要连阴影一起淡）：按这块显示器的最高刷新率一帧一帧改窗口透明度
/// （系统自带的窗口渐变不保证跟上 120 / 144 Hz）；半路可以停，停在当时看到的样子
final class WindowFader: NSObject {
    private weak var window: NSWindow?
    private var link: CADisplayLink?
    private var from: CGFloat = 0, to: CGFloat = 0, start: CFTimeInterval = 0, duration: CFTimeInterval = 0
    private var curve: (Double) -> Double = { $0 }
    private var done: (() -> Void)?
    init(_ w: NSWindow) { window = w }

    func fade(to value: CGFloat, duration d: Double, curve c: @escaping (Double) -> Double, completion: (() -> Void)? = nil) {
        stop()
        guard let w = window else { return }
        from = w.alphaValue
        to = value
        guard d > 0, abs(from - to) > 0.001, let screen = w.screen ?? NSScreen.main else {
            w.alphaValue = value
            completion?()
            return
        }
        duration = d
        curve = c
        done = completion
        start = CACurrentMediaTime()
        let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = Refresh.range(screen)
        l.add(to: .main, forMode: .common)
        link = l
    }

    /// 用系统「平滑」弹簧淡到 value（d = 看起来的时长）
    func fade(to value: CGFloat, spring d: Double, completion: (() -> Void)? = nil) {
        let s = Refresh.smooth(d)
        fade(to: value, duration: s.duration, curve: s.curve, completion: completion)
    }

    /// 停下（手势接手、反过来走）：透明度停在现在的样子，原来的收尾不再做
    func stop() {
        link?.invalidate()
        link = nil
        done = nil
    }

    @objc private func tick(_ l: CADisplayLink) {
        guard let w = window else { stop(); return }
        let t = min(1, max(0, (l.targetTimestamp - start) / duration))   // 按这一帧真正上屏的时间算，帧率多高都一样顺
        w.alphaValue = from + (to - from) * CGFloat(curve(t))
        if t >= 1 {
            let d = done
            stop()
            d?()
        }
    }
}

/// 手指跟随按显示器刷新率出帧：触控板一秒报 125 次（M1 Air 实测，每 8 毫秒一次），和屏幕刷新不同步，144 Hz 屏上有的帧拿不到新位置、120 Hz 也会忽快忽慢一点。
/// 高刷屏上每一帧都把画面往手指最新的位置贴过去（大约晚 10 毫秒），每一帧都有新位置；60 Hz 屏不用，直接跟手（和以前一样）
final class FramePacer: NSObject {
    private let apply: (CGFloat) -> Void
    private var link: CADisplayLink?
    private var target: CGFloat = 0, shown: CGFloat = 0, last: CFTimeInterval = 0, still = 0
    init(_ apply: @escaping (CGFloat) -> Void) { self.apply = apply }

    /// 手指的新位置
    func push(_ v: CGFloat, screen: NSScreen?) {
        target = v
        guard let sc = screen ?? NSScreen.main, Refresh.fps(sc) > 60 else {
            stop()
            shown = v
            apply(v)
            return
        }
        still = 0
        guard link == nil else { return }
        shown = v   // 刚开始：先直接到手指那里
        apply(v)
        last = CACurrentMediaTime()
        let l = sc.displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = Refresh.range(sc)
        l.add(to: .main, forMode: .common)
        link = l
    }

    /// 停下：画面停在现在的样子（接下来交给松手后的动画）
    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.targetTimestamp
        let dt = max(0, now - last)
        last = now
        shown += (target - shown) * CGFloat(1 - exp(-dt / 0.010))
        if abs(target - shown) < 0.0005 { shown = target; still += 1 } else { still = 0 }
        apply(shown)
        if still > 30 { stop() }   // 手指停住一会儿：先歇着，再动时重新开始
    }
}

/// 图标网格那一层：左右翻页、文件夹 / 搜索时变糊变暗，都交给系统的图层动画。
/// 动画在系统的渲染进程里按屏幕刷新率跑（5K 外接屏、120 Hz 屏都一样顺），主线程忙一下也不掉帧；里面的 SwiftUI 网格只在图标真变了才重画
final class PagerView: NSView {
    private var offset: CGFloat = 0     // 往左挪了多少点（第 n 页 = n 个屏幕宽）
    private var dim: CGFloat = 0        // 0 = 清楚；1 = 开着文件夹 / 搜索时那样糊、暗
    private var blur: NSObject?         // 系统的高斯模糊：要糊的时候才挂上，平时不挂，翻页不多花力气
    private var dimGen = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true     // 只画屏幕这一块：别的页在屏幕外面，糊的时候也只算这一块
    }
    required init?(coder: NSCoder) { fatalError() }

    private var rate: CAFrameRateRange { Refresh.range(window?.screen) }   // 按所在显示器的最高刷新率跑

    /// 现在屏幕上看到的位置（动画半路上也准）
    var shownOffset: CGFloat {
        guard let l = layer else { return offset }
        return -((l.presentation() ?? l).sublayerTransform.m41)
    }

    private func put(_ x: CGFloat) {
        offset = x
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.sublayerTransform = CATransform3DMakeTranslation(-x, 0, 0)
        CATransaction.commit()
    }

    /// 马上挪到 x（手指拖着、打开前摆好）
    func set(_ x: CGFloat) {
        layer?.removeAnimation(forKey: "page")
        put(x)
    }

    /// 弹簧滑到 x：从现在看到的位置出发，接上手指松开时的速度（点 / 秒，往右为正），慢慢减速停稳，带一点点回弹
    func slide(to x: CGFloat, velocity: CGFloat, settled: (() -> Void)? = nil) {
        guard let l = layer else { settled?(); return }
        let from = shownOffset
        l.removeAnimation(forKey: "page")
        put(x)
        guard abs(from - x) > 0.5 else { settled?(); return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { settled?() }
        defer { CATransaction.commit() }
        let a: CABasicAnimation
        if SystemLook.reduceMotion {
            a = CABasicAnimation()
            a.duration = 0.2
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        } else {
            let sp = CASpringAnimation(perceptualDuration: 0.5, bounce: 0.1)
            // 速度换算成「每秒走完全程的几倍」：页面往左走时位移在变小
            sp.initialVelocity = max(-20, min(20, velocity / (from - x)))
            sp.duration = sp.settlingDuration
            a = sp
        }
        a.keyPath = "sublayerTransform.translation.x"
        a.fromValue = -from
        a.toValue = -x
        a.preferredFrameRateRange = rate
        l.add(a, forKey: "page")
    }

    /// 变糊变暗：p = 1 时糊 16 点、暗到 45%（和以前一样）。animated = false 时马上到（跟着手指走的时候）
    func setDim(_ p: CGFloat, animated: Bool) {
        guard let l = layer else { return }
        let p = max(0, min(1, p))
        guard p != dim else { return }
        let fromOpacity = (l.presentation() ?? l).opacity
        let fromRadius = (l.presentation()?.value(forKeyPath: "filters.blur.inputRadius") as? CGFloat) ?? 16 * dim
        dim = p
        dimGen += 1
        if p > 0 || animated { attachBlur() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.opacity = Float(1 - 0.55 * p)
        if blur != nil { l.setValue(16 * p, forKeyPath: "filters.blur.inputRadius") }
        CATransaction.commit()
        guard animated else { settleDim(); return }
        let gen = dimGen
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.dimGen == gen else { return }
            self.settleDim()
        }
        func anim(_ key: String, _ from: Any, _ to: Any) {
            let a = CASpringAnimation(perceptualDuration: 0.32, bounce: 0)
            a.duration = a.settlingDuration
            a.keyPath = key
            a.fromValue = from
            a.toValue = to
            a.preferredFrameRateRange = rate
            l.add(a, forKey: key)
        }
        anim("opacity", fromOpacity, Float(1 - 0.55 * p))
        if blur != nil { anim("filters.blur.inputRadius", fromRadius, 16 * p) }
        CATransaction.commit()
    }

    /// 糊到位以后：清楚了就把模糊摘掉，翻页时不白算
    private func settleDim() {
        if dim == 0 { detachBlur() }
    }

    private func attachBlur() {
        guard blur == nil, let l = layer, let f = Self.makeBlur() else { return }
        blur = f
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.filters = [f]
        CATransaction.commit()
    }
    private func detachBlur() {
        guard blur != nil, let l = layer else { return }
        blur = nil
        l.removeAnimation(forKey: "filters.blur.inputRadius")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.filters = nil
        CATransaction.commit()
    }

    /// 系统图层自带的高斯模糊（和 SwiftUI 的 .blur 是同一个，但这里由系统动画直接改半径，不用每帧重画）
    private static func makeBlur() -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") else { return nil }
        let sel = NSSelectorFromString("filterWithType:")
        guard (cls as AnyObject).responds(to: sel),
              let f = (cls as AnyObject).perform(sel, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else { return nil }
        f.setValue("blur", forKey: "name")
        f.setValue(0, forKey: "inputRadius")   // 不开「边缘补齐」：图标层大部分是透明的，开了透明处会被放大成灰块、马赛克
        return f
    }
}

/// Siri AI：27.2 起系统的聚焦换成了它（系统 App「Siri AI」，平时按 ⌘空格 叫出来）。
/// ⌘空格 归启动台+ 时，由这里替你按一下系统的 ⌘空格 把它叫出来；要问的话先放进去再回车。
/// macOS 26 没有它（available 是 false）：双指下拉叫普通 Siri
enum SiriAI {
    static let path = "/System/Applications/Siri AI.app"
    static let available = FileManager.default.fileExists(atPath: path)
    static let icon: NSImage = NSWorkspace.shared.icon(forFile: path)

    /// Siri AI 开着（装了，而且「Apple 智能与 Siri」里没关掉）；没开就用普通 Siri
    static var enabled: Bool {
        guard available else { return false }
        let domain = "com.apple.siri.generativeassistantsettings" as CFString
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue("isEnabled" as CFString, domain) as? Bool) ?? true
    }
    /// Siri AI 真能用：开着，系统也没记它「用不了」。系统语言是 Siri AI 还不支持的（比如简体中文）时它照样算开着，
    /// 可按 ⌘空格 出来的是老的「聚焦搜索」。系统把原因记在 com.apple.gms.availability 的 com.apple.gms.enhancedSiri.unifiedReasons（一段 JSON），
    /// 能用时是 []，用不了时是 [{"unavailable":{"_0":{"selectedSiriLanguageIneligible":{}}}}]，暂时受限（比如资源还在下载）时是 [{"restricted":…}]。
    /// 和系统自己的判断一样（Siri AI 里 GenerativeModels 的 shouldShowEnhancedSiri）：用不了 = 不出 Siri AI；暂时受限时以前能用过才出。
    /// 读不到、看不懂就当能用（和以前一样）。哪个线程都能调
    static var ready: Bool {
        guard enabled else { return false }
        let domain = "com.apple.gms.availability" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let data = CFPreferencesCopyAppValue("com.apple.gms.enhancedSiri.unifiedReasons" as CFString, domain) as? Data,
              let reasons = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return true }
        if reasons.contains(where: { $0["unavailable"] != nil }) { return false }
        return reasons.isEmpty || (CFPreferencesCopyAppValue("com.apple.gms.enhancedSiri.wasEverAvailable" as CFString, domain) as? Bool) == true
    }
    /// 叫出普通 Siri：和点菜单栏的 Siri 一样，打开系统的 Siri App
    static func wakeSiri() {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Siri.app"), configuration: NSWorkspace.OpenConfiguration())
    }
    /// 桌面上浮着 Siri AI 的输入框，或者普通 Siri 正在最前面
    static var isUp: Bool { shown || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Siri" }
    /// Siri 自己的 App：关掉启动台后不把焦点还给它们
    static let bundleIDs: Set<String> = ["com.apple.campo", "com.apple.Siri"]

    /// 发一下按键：从键盘钩子后面发出去，启动台+ 自己的钩子收不到，直接到系统
    private static func key(_ code: CGKeyCode, _ flags: CGEventFlags) {
        let src = CGEventSource(stateID: .privateState)
        guard let d = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true),
              let u = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false) else { return }
        d.flags = flags
        u.flags = flags
        d.post(tap: .cgSessionEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { u.post(tap: .cgSessionEventTap) }
    }

    /// 按一下系统「聚焦搜索」的快捷键（开 / 关 Siri AI）：一般是 ⌘空格；在系统设置里改成了别的键的，按改成的那个
    static func pressCmdSpace() {
        let k = spotlightKey
        key(k.code, k.flags)
    }
    /// 系统「聚焦搜索」现在设的键（系统快捷键第 64 项，记的是 [字符, 键码, 修饰键]）；读不到就当 ⌘空格。
    /// 第一次读要几毫秒（启动时先在后台读一遍），之后每次几微秒
    static var spotlightKey: (code: CGKeyCode, flags: CGEventFlags) {
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let all = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any],
              let p = ((all["64"] as? [String: Any])?["value"] as? [String: Any])?["parameters"] as? [Int],
              p.count >= 3, (0..<128).contains(p[1]) else { return (49, .maskCommand) }
        return (CGKeyCode(p[1]), CGEventFlags(rawValue: UInt64(p[2])).intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl, .maskSecondaryFn]))
    }

    /// 收起 Siri AI 的输入条：只给它自己连发 3 下 Esc。Esc 只会关、不会开，它已经关了（窗口还残留在系统列表里）再发也没事，多出来的几下没人接。
    /// 一下不够（2026-12-11 实测）：搜索框里有字时第一下只清字，拼音打到一半时第一下只收拼音，要再按才关；
    /// 连着发，带字也是 0.2 秒左右就没了，和空着时一样快（那 0.2 秒是它自己的收起动画）。在后台发，不等主线程
    /// 以前用系统的 ⌘空格 收：那是个开关，它刚关掉的一瞬间再按一下反而把它又叫出来，盖在启动台上（2026-12-02 截图）
    private static let escQueue = DispatchQueue(label: "siri.esc", qos: .userInteractive)
    static func dismissBar() {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.campo").first?.processIdentifier else { return }
        escQueue.async {
            let src = CGEventSource(stateID: .privateState)
            for _ in 0..<3 {
                guard let d = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: true),
                      let u = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: false) else { return }
                d.postToPid(pid)
                usleep(4000)
                u.postToPid(pid)
                usleep(4000)
            }
        }
    }

    /// Siri AI 的输入框出来了没有（它的窗口在普通窗口上面）。只认 Siri AI 自己（com.apple.campo）：
    /// 开了 Siri AI 以后系统的 Siri（com.apple.Siri）在屏幕右边常驻一个看不见的窗口，不能算
    static var shown: Bool { shownLevel != nil }
    /// 浮着的 Siri AI 窗口在哪一层（27.3 实测 23：程序坞上面、菜单栏下面）；没浮着是 nil
    static var shownLevel: Int? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list {
            let level = w[kCGWindowLayer as String] as? Int ?? 0
            guard level > 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t else { continue }
            if NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.campo" { return level }
        }
        return nil
    }

    /// Siri AI 浮着的是对话页面（问过以后那一大块，不是只有搜索框）：和系统一样一直浮着，点别处也不收。
    /// 看它窗口里有没有对话那一块（辅助功能里叫 innerChatSessionView；只有搜索框时是 SpotlightSearchField）。
    /// 带搜索框的那个窗口不算：搜索框下面的候选里会列出以前的对话，不能当成对话页面浮着（2026-12-01 截图：这样启动台就没把它收起来）
    static var chatting: Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.campo").first else { return false }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.3)
        func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
            var v: AnyObject?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
        }
        func has(_ e: AXUIElement, _ id: String, _ depth: Int) -> Bool {
            if (attr(e, "AXIdentifier") as? String) == id { return true }
            guard depth < 3 else { return false }
            return (attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).contains { has($0, id, depth + 1) }
        }
        return (attr(ax, kAXWindowsAttribute) as? [AXUIElement] ?? []).contains {
            has($0, "innerChatSessionView", 0) && !has($0, "SpotlightSearchField", 0)
        }
    }
    /// 问 Siri AI 一句话（它有几个窗口），把在后台歇着的它叫醒，接下来按 ⌘空格 出来得快
    static func poke() {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.campo").first else { return }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.3)
        var v: AnyObject?
        _ = AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v)
    }
    /// Siri AI 输入条里打字的那一格现在在屏幕上哪里（辅助功能读的，左上角为原点）和 Siri AI 的进程号；没浮着输入条是 nil。
    /// 它的窗口是整块屏幕、输入条画在里面，所以窗口位置没用，要看里面这一格：这一格动了就是输入条被拖走了
    static var fieldSpot: (pid: pid_t, at: CGPoint)? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.campo").first else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.3)
        func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
            var v: AnyObject?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
        }
        func find(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
            if (attr(e, "AXIdentifier") as? String) == "SpotlightSearchField" { return e }
            guard depth < 4 else { return nil }
            for c in attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { if let f = find(c, depth + 1) { return f } }
            return nil
        }
        for w in attr(ax, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
            guard let f = find(w, 0), let p = attr(f, kAXPositionAttribute) else { continue }
            var pt = CGPoint.zero
            guard AXValueGetValue(p as! AXValue, .cgPoint, &pt) else { continue }
            return (app.processIdentifier, pt)
        }
        return nil
    }
    /// 把键盘交给浮着的 Siri AI 对话页面（和点它一下一样）
    static func focusChat() {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.campo").first?.activate(options: [])
    }

    /// 等输入框出来（最多 1.5 秒），把 text 粘进去回车提问。借一下剪贴板（标成临时的，最近拷贝不记），用完放回原来的。
    /// submit = false 只粘进去不回车：出来的是老的聚焦搜索（Siri AI 用不了）时，回车会直接打开第一个结果。
    /// 原来的内容放后台读：别的程序「要用时才给」的内容（远程控制同步过来的），对方迟迟不给会把读的人卡住两分钟，在主线程读就是整个卡死。
    /// 里面有读不起的东西（视频、压缩包、文件承诺）、读了 1 秒还没读完、这期间又拷了别的：不借剪贴板，字不替人贴，剪贴板原样不动
    private static let pasteQueue = DispatchQueue(label: "siri.paste", qos: .userInitiated)   // 一个一个来：上一次还卡在读上，后面的不再各占一个线程
    static func ask(_ text: String, submit: Bool = true, tries: Int = 30) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if !shown {
                if tries > 0 { ask(text, submit: submit, tries: tries - 1) } else { Store.log("问 Siri AI：等了 1.5 秒输入框没出来") }
                return
            }
            let pb = NSPasteboard.general
            let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
            let before = pb.changeCount, began = Date()
            pasteQueue.async {
                var saved: [NSPasteboardItem] = []
                var readable = Date().timeIntervalSince(began) < 1   // 排在上一次后面等了 1 秒以上：不读了
                if readable {
                    for old in pb.pasteboardItems ?? [] {
                        guard !old.types.contains(where: ClipboardHistory.heavy) else { readable = false; break }
                        let n = NSPasteboardItem()
                        for t in old.types { if let d = old.data(forType: t) { n.setData(d, forType: t) } }
                        n.setData(Data(), forType: transient)
                        saved.append(n)
                    }
                }
                DispatchQueue.main.async {
                    guard readable, Date().timeIntervalSince(began) < 1, pb.changeCount == before else {
                        Store.log("问 Siri AI：剪贴板里的东西读不起、读得太慢或刚换过，没有借它替人把字贴过去（剪贴板原样没动）")
                        return
                    }
                    pb.clearContents()
                    let item = NSPasteboardItem()
                    item.setString(text, forType: .string)
                    item.setData(Data(), forType: transient)
                    pb.writeObjects([item])
                    let mine = pb.changeCount
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        key(9, .maskCommand)   // ⌘V
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            if submit { key(36, []) }   // 回车：提问
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                guard pb.changeCount == mine else { return }   // 这零点几秒里人又拷了别的：不拿旧的盖掉
                                pb.clearContents()
                                if !saved.isEmpty { pb.writeObjects(saved) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// 双指下拉叫出 Siri AI / Siri 以后，这一下剩下的滑动（手指还没抬时接着滑、松手后的惯性）全吞掉，
/// 不让启动台让开后露出来的窗口跟着滚（一次下拉就是一次功能，要滚内容得先抬手）。
/// 手指抬起来重新放上去（新的一下）、或者转普通鼠标滚轮，就照常滚；万一一直没等到，停 2 秒没动静也放开。
/// 手指刚往下动时先备好（prepare），拉够那一下只是打开开关，不拖慢叫出 Siri AI
enum ScrollEater {
    private static var tap: CFMachPort?
    private static let lock = NSLock()
    private static var on = false
    private static var last: CFTimeInterval = 0

    static func prepare() {
        lock.lock(); defer { lock.unlock() }
        guard tap == nil, AXIsProcessTrusted() else { return }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(1 << CGEventType.scrollWheel.rawValue),
                                        callback: { _, type, e, _ in ScrollEater.handle(type, e) }, userInfo: nil) else { return }
        CGEvent.tapEnable(tap: t, enable: false)   // 平时关着，不经手任何滑动
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        let th = Thread {   // 单独一个线程：启动台淡出动画那会儿主线程忙，滑动别被卡住
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CFRunLoopRun()
        }
        th.name = "启动台+ 吞滑动"
        th.qualityOfService = .userInteractive
        th.start()
        tap = t
    }

    static func start() {
        prepare()
        lock.lock(); defer { lock.unlock() }
        guard let tap else { return }
        on = true
        last = CACurrentMediaTime()
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private static func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(e)
        lock.lock(); defer { lock.unlock() }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if on, let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        guard type == .scrollWheel, on else { return pass }
        let phase = e.getIntegerValueField(.scrollWheelEventScrollPhase)        // 1 开始、128 手指刚放上
        let momentum = e.getIntegerValueField(.scrollWheelEventMomentumPhase)   // 松手后的惯性
        let now = CACurrentMediaTime()
        if phase == 1 || phase == 128 || (phase == 0 && momentum == 0) || now - last > 2 {
            on = false
            if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
            return pass
        }
        last = now
        return nil
    }
}

final class Controller: NSObject, NSApplicationDelegate {
    let settings = AppSettings.shared
    lazy var state = LauncherState(settings: settings)

    var win: LauncherWindow!
    private var content: NSView!   // 图标、页码点、搜索框这一层（背景玻璃在下面另一个窗口里）：开关启动台时的放大缩小做在它上面，透明度归 rootFader
    private var pager: PagerView?  // 图标网格（content 里最下面那层）
    private var gridBox: NSView!   // 包着图标网格的一层：交给 Siri AI 时单独淡掉它（PagerView 自己的透明度留给变糊变暗用）
    private var overlay: NSView!   // 搜索框、搜索列表、最近拷贝、打开的文件夹这一层（深色玻璃，在图标上面）：整屏淡入淡出时透明度再乘一遍，见 rootFader
    private var backdrop: NSView!  // 整屏背景玻璃（LauncherGlass）
    private var glassWin: NSWindow!   // 背景玻璃单独一个窗口，垫在图标窗口正下方
    private var handoffBar = false // 这次关启动台是交给 ⌘空格 叫出来的输入条
    private var barIsSiri = true   // 出来的是 Siri AI 的输入条：搜索框留在原地等它盖上来；false = 老的聚焦搜索（Siri AI 用不了），搜索框跟着启动台一起走
    private var handoffGen = 0
    // 整屏淡入淡出：图标窗口和玻璃窗口一起（系统图层动画，按显示器最高刷新率跑）。
    // 深色玻璃那层（overlay，在图标窗口里面）也走同一个动画，看到的透明度就是平方：深色的搜索框压在半透明的背景上，
    // 同一个透明度时比图标显眼一截（淡到一半像一条黑条先出来、最后才走）；平方以后和图标看着一起走
    // （2026-12-12 在同一张壁纸上量的：透明度 45% 时图标走到 0.56，搜索框同一个透明度 0.65、平方 0.54；20% 时图标 0.27，搜索框 0.33 → 0.23）
    // 搜索框那块玻璃自己再晚一点出来（LayerFader 的 lateLayer）：字还是平方，玻璃到最后一截才压实，亮壁纸上淡到一半不再是一大块黑的
    private lazy var rootFader: LayerFader = {
        let f = LayerFader(win.contentView!, glassWin.contentView!, overlay)
        f.lateLayer = { [weak self] in self?.searchGlassLayer() }
        return f
    }()
    /// 搜索框的玻璃是哪一层：SwiftUI 把玻璃画在一个「SDFLayer」里，字在它的第一个子层，玻璃（带系统背景层的那个）是旁边另一个子层。
    /// 按搜索框的大小认；系统换了画法、找不到就是 nil（玻璃跟着整层走，和以前一样）
    private weak var glassLayerCache: CALayer?
    private func searchGlassLayer() -> CALayer? {
        if let l = glassLayerCache, l.superlayer != nil { return l }
        let size = state.geo.searchRect.size
        func hasBackdrop(_ l: CALayer) -> Bool { String(describing: type(of: l)) == "CABackdropLayer" || (l.sublayers ?? []).contains(where: hasBackdrop) }
        func find(_ l: CALayer, _ depth: Int) -> CALayer? {
            if String(describing: type(of: l)) == "SDFLayer", abs(l.bounds.width - size.width) < 1, abs(l.bounds.height - size.height) < 1 {
                return (l.sublayers ?? []).first { !($0.delegate is NSView) && hasBackdrop($0) }
            }
            guard depth < 6 else { return nil }
            for s in l.sublayers ?? [] { if let g = find(s, depth + 1) { return g } }
            return nil
        }
        glassLayerCache = overlay.layer.flatMap { find($0, 0) }
        return glassLayerCache
    }
    // 手指跟随在高刷屏上按屏幕刷新率出帧：捏合开关启动台、双指翻页
    private lazy var progressPacer = FramePacer { [weak self] p in self?.applyProgress(p) }
    private lazy var pagePacer = FramePacer { [weak self] x in self?.pager?.set(x) }
    private var pullArmed = false         // 最近拷贝开着时这一下已经拉过门槛：松手就收起它（不震触控板）
    private var siriRepressed = false     // 这一轮替你按的 ⌘空格 被自己接住、已经补按过一次
    var settingsWindow: NSWindow?
    private(set) var visible = false
    private var shownAt = Date.distantPast
    private var hiddenAt = Date.distantPast

    private var press: Press?
    private var longPressTimer: Timer?
    private var scrollAccum: CGFloat = 0
    private var swipeVel = VelocityTracker()
    /// 这一下双指滑动是什么：还没看出来 / 翻页 / 上下滑（往下拉够了就打开 Siri AI）/ 最近拷贝开着时上下滑（往下拉收起）/
    /// 滑完了（剩下的不管）/ 启动台正在打开那会儿开始的（先不管，接着滑出一段才算数）
    private enum SwipeKind { case undecided, page, pull, fold, done, held }
    private var swipeKind = SwipeKind.undecided
    private var swipeBeganAt: TimeInterval = 0
    /// 启动台正在打开 / 关闭：手势还没走完、捏合的手指还留在触控板上没抬起来过，或者刚打开不到 0.35 秒。
    /// 这时开始的双指滑（下拉开 Siri AI，左右翻页）先不管，免得手指抬起时顺带滑一下就误触发；
    /// 接着滑了 0.1 秒以上、24 点以上，是故意滑的，从那里开始照常算
    private var settling: Bool {
        interactive != nil || PinchGesture.heldSincePinch || Date().timeIntervalSince(shownAt) < 0.35
    }
    private var swipeSum = CGPoint.zero   // 这一下手指走了多远（手指方向，往右、往下为正）
    /// 最近拷贝没滑够就松手：列表弹回去，冲过头再弹一两下才停；开了「减弱动态效果」就不弹
    private static var pullSpring: Animation {
        SystemLook.reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.44, dampingFraction: 0.48)
    }
    /// 下拉松手时算不算数（切到 Siri AI：没拉到门槛就松手时问；收起最近拷贝：松手时问）。
    /// 和捏合开关启动台同一套判断（2026-12-01 我说：按启动台进出那样，范围小一些）：进度 = 拉了多少 / 满程，速度 = 进度每秒；
    /// 往下甩得够快（每秒 2 个进度）、或者拉过三分之一且没在快速往回推（每秒 -0.8 个进度）就算；至少拉 8 点。只认往下（y 为正）
    private static func pullCommits(_ y: CGFloat, _ v: CGFloat, range: CGFloat = pullRange) -> Bool {
        let p = y / range, vel = v / range
        return y > 8 && (vel > 2 || (p > 0.33 && vel > -0.8))
    }
    /// 下拉的「满程」：60 点（捏合开关启动台是整个手势的满程，这里是搜索框一小块，范围小一些）；松手时过三分之一（20 点）算拉够
    static let pullRange: CGFloat = 60
    private var lastWheel = Date.distantPast
    private var editByOption = false
    private var dockDragApps: [AppInfo] = []   // 正在拖进程序坞的 App（一起拖的可以有好几个）
    private let launchedAt = Date()
    private var quickRelaunch = false       // 系统设置开了权限后让我们「退出并重新打开」：退出时不把程序坞、手势还回去，马上回来
    private var updateRelaunch = false      // 刚自动更新完：同样马上回来（回来的是新版本）
    private var guideWindow: NSWindow?
    private var welcomeWindow: NSWindow?

    // MARK: 启动

    private var activity: NSObjectProtocol?
    private var previousApp: NSRunningApplication?
    private var lastOtherApp: NSRunningApplication?   // 最近一个在用的别的 App（关掉启动台后把焦点还给它）
    private var dockReserve = false         // 程序坞原本自动隐藏、这次会浮出来：先给它留好位置
    private var badgeTimer: Timer?
    private enum Interactive { case showing, hiding }
    private var interactive: Interactive?

    func applicationDidFinishLaunching(_ n: Notification) {
        // 只留一个在运行。上一个正在退出（还在把手势、程序坞还给系统）时等它退完，别自己先走了
        let me = NSRunningApplication.current
        func others() -> [NSRunningApplication] {
            // 系统有时还挂着已经退出的那个（它退出前拉起的小工具还没结束）：进程真的还在才算
            NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "-")
                .filter { $0 != me && !$0.isTerminated && kill($0.processIdentifier, 0) == 0 }
        }
        var waited = 0.0
        while !others().isEmpty && waited < 6 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            waited += 0.2
        }
        if let other = others().first {
            other.activate(options: [])
            exit(0)
        }
        // 一块显示器都没有（没接屏幕的 Mac mini、合着盖外接屏还没亮）：等有了再接着启动，不然后面排版没有屏幕可量
        if NSScreen.screens.isEmpty {
            Store.log("启动时没有显示器，等接上再继续")
            while NSScreen.screens.isEmpty { RunLoop.current.run(until: Date().addingTimeInterval(1)) }
        }
        // 常驻待命：不让系统把它判成闲置程序而降速（App Nap），手势和快捷键随时秒响应
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                                                         reason: "随时响应手势和快捷键")
        // 问别的 App 窗口的事（辅助功能）每一句最多等 0.3 秒。系统默认等 1.5 秒（macOS 27 实测）：对方卡住或很忙时，一连问几句就是好几秒，
        // 在主线程上问整个启动台+ 就跟着卡。这里定的是全局的；各处给 App 本身另定的（0.1～0.3 秒）照旧，这一条管的是从 App 身上拿到的窗口、按钮这些
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)
        DockControl.cleanupOldReveal()
        SwipeGuard.restoreIfNeeded()
        NSApp.setActivationPolicy(.regular)
        MenuBarControl.apply()   // 平时菜单栏跟系统设置一样藏不藏
        // 每次到前台都对一遍（系统设置里中途改了自动隐藏，下次就跟上）
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MenuBarControl.apply()
        }
        buildMenu()
        applyMenuIcon()
        state.host = self
        updateGeo(for: AnyScreen.get)
        state.bootstrap()
        makeWindows()
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown,
                                                    .scrollWheel, .keyDown, .flagsChanged, .mouseMoved]) { [weak self] e in
            let r = self?.handle(e)
            if self?.eatKey == true { self?.eatKey = false; return nil }
            return r ?? e
        }
        settings.onChange = { [weak self] in self?.settingsChanged() }
        PinchGesture.onUpdate = { [weak self] v in self?.gestureUpdate(v) }
        PinchGesture.onEnd = { [weak self] v, vel in self?.gestureEnd(v, vel) }
        PinchGesture.onSwipe = { [weak self] dir, fingers in self?.coolGlass(); self?.systemSwipe(dir, fingers) }
        PinchGesture.onReady = { [weak self] on in if on { self?.warmGlass() } else { self?.coolGlass() } }
        // 浮出来的程序坞实际占的地方和原来留的不一样：启动台开着就马上按量到的重新摆（挪一下，带动画），下次打开直接摆对
        DockControl.onMeasured = { [weak self] in
            guard let self, self.visible, let s = self.win.screen else { return }
            withAnimation(.smooth(duration: 0.25)) { self.updateGeo(for: s) }
        }
        applyGesture()
        applySwitcher()
        applySpotlight()
        applyClipKey()
        applyShotKey()
        AskAI.shared.openSettings = { [weak self] in
            SettingsNav.shared.pane = .search
            self?.openSettings()
        }
        applyKeyMap()
        applySmoothScroll()
        appliedData = settings.data
        ClipboardHistory.shared.start()
        // 每次启动都接管（退出时会还给系统）
        if settings.data.didTakeOver { engage() }
        startGuard()
        startHeartbeat()
        // 被结束进程（不是正常退出）也要先把系统的还回去再退；卡住了退不掉就 6 秒后直接结束，由守护进程还给系统
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        term.setEventHandler {
            DispatchQueue.main.async { Controller.quit() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
                Store.log("启动台+ 收到退出请求 6 秒还没退完（卡住了），直接结束，由守护进程把系统的还回去")
                ClipboardHistory.dumpSnapshot()
                _exit(0)
            }
        }
        term.resume()
        termSource = term
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            self?.poweringOff = true   // 关机 / 注销时只改设置，不重启程序坞
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            PinchGesture.restart()
            PinchBlock.ensure()   // 唤醒后系统可能按设置文件把捏合又打开了
            KeyRemap.reassert()
        }
        // 别的改键软件（比如 Hyperkey）退出时会把键位清掉：改键开着的话过一下再设一次
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { KeyRemap.reassert() }
        }
        // 程序坞重启过：之前让它浮出来的状态作废，菜单栏图标再放一次
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let path = app?.bundleURL?.path { self?.state.opened(path) }   // 在别处打开的 App：启动台里它的蓝点去掉
            guard app?.bundleIdentifier == "com.apple.dock" else { return }
            DockControl.dockRestarted()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refreshMenuIcon() }
        }
        // 从设置里点「在系统设置中管理…」过去之后，每次离开系统设置都把菜单栏图标重放一次，系统设置退出为止：
        // 在别处打开过带图标的一份的电脑上，在「菜单栏」里拨启动台+ 的开关不会马上生效，重放时系统才按开关来（重放会闪一下，所以平时不做）
        for name in [NSWorkspace.didDeactivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                guard let self, self.menuIconRecheck,
                      (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.systempreferences" else { return }
                if name == NSWorkspace.didTerminateApplicationNotification { self.menuIconRecheck = false }
                self.refreshMenuIcon()
            }
        }
        lastOtherApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  a != NSRunningApplication.current, !SiriAI.bundleIDs.contains(a.bundleIdentifier ?? "") else { return }   // Siri 的浮窗不算
            self?.lastOtherApp = a
        }
        // 第一次装好打开：出欢迎页（介绍 + 权限），看完介绍才接管；以后打开一律不弹页面
        if !settings.data.didTakeOver && inApplications {
            showWelcome(replay: false)
        } else {
            askLoginIfNeeded()
            askPermissionsIfNeeded()
            showWhatsNewIfUpdated()
        }
#if PERSONAL
        // 自己电脑上测试用（发布的版本里没有）：从终端发个通知，让启动台打开 / 关掉 / 打开第一个文件夹 / 把 ⌘Tab 面板摆出来两秒，不用手按
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.py.qidongtai.test"), object: nil, queue: .main) { [weak self] n in
            guard let self else { return }
            switch n.object as? String {
            case "show": self.show()
            case let t? where t.hasPrefix("showon:"):   // showon:1 = 在第几块屏幕上打开启动台（从 0 数，0 是主屏幕），不用挪鼠标
                let arg = String(t.dropFirst(7)), all = NSScreen.screens
                if let i = Int(arg), all.indices.contains(i) { self.show(on: all[i]) }
            case let t? where t.hasPrefix("launchon:"):   // launchon:1:/路径/某.app = 像在第几块屏幕的启动台里点开这个 App（窗口要跟到那块屏幕）
                let parts = t.dropFirst(9).split(separator: ":", maxSplits: 1).map(String.init)
                if parts.count == 2, let i = Int(parts[0]), NSScreen.screens.indices.contains(i) {
                    LaunchFollow.arm(NSScreen.screens[i])
                    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: parts[1]), configuration: NSWorkspace.OpenConfiguration())
                }
            case let t? where t.hasPrefix("restore:"):   // restore:/路径/备份.json = 和设置里「从备份恢复…」选这份文件一样（不弹确认框）
                Store.log("测试：从备份恢复 " + (self.state.importLayout(from: URL(fileURLWithPath: String(t.dropFirst(8)))) ? "成功" : "失败"))
            case "layoutdump":   // 现在的排列（每页几格、文件夹里几个）和新装会排成什么样：写进临时文件夹的 qdt-layout.txt
                func brief(_ ps: [[Item]]) -> String {
                    ps.enumerated().map { i, page in "第\(i + 1)页 \(page.count)格：" + page.map { item in item.folder.map { "[\($0.name) \($0.apps.count)]" } ?? "·" }.joined() }.joined(separator: "\n")
                }
                let fresh = self.state.defaultPages(AppScanner.scan())
                try? "defaultLayoutDone=\(self.settings.data.defaultLayoutDone)\n现在：\n\(brief(self.state.pages))\n新装会排成：\n\(brief(fresh))".write(toFile: NSTemporaryDirectory() + "qdt-layout.txt", atomically: true, encoding: .utf8)
            case "geo":   // 现在有哪几块屏幕、启动台开在哪块、图标多大：写进临时文件夹的 qdt-geo.txt
                let g = self.state.geo
                var rows = NSScreen.screens.enumerated().map { "屏幕\($0.offset) \($0.element.localizedName) \($0.element.frame) 可用 \($0.element.visibleFrame) 倍数 \($0.element.backingScaleFactor)" }
                rows.append("单独空间 \(NSScreen.screensHaveSeparateSpaces) 鼠标 \(NSEvent.mouseLocation)")
                rows.append("启动台 visible=\(self.visible) 窗口 \(self.win.frame) 在 \(self.win.screen?.localizedName ?? "无") 玻璃 \(self.glassWin.frame)")
                rows.append("geo size=\(g.size) top=\(g.top) left=\(g.left) right=\(g.right) bottom=\(g.bottom) \(g.cols)x\(g.rows) 图标=\(g.iconSize) 名字=\(g.labelFont) 网格=\(g.gridRect) 搜索框=\(g.searchRect) 页数=\(self.state.pages.count) 现在第\(self.state.currentPage)页")
                try? rows.joined(separator: "\n").write(toFile: NSTemporaryDirectory() + "qdt-geo.txt", atomically: true, encoding: .utf8)
            case "hide": self.hide()
            case "fingerlog": self.fingerLog = true   // 之后手指（iPad 扩展屏、触控屏）每次按下、抬起都记进日志（重开启动台+ 就不记了）
            case let t? where t.hasPrefix("stall:"):   // stall:3 = 让主线程原地卡 3 秒（试守护进程：把按键手势还给系统、往日志里记「卡了几秒」「卡在哪」）
                Thread.sleep(forTimeInterval: Double(t.dropFirst(6)) ?? 3)
            case "search": self.show(search: true)
            case "folder":
                self.show()
                if let f = self.state.pages.joined().compactMap({ $0.folder }).first { self.state.openFolder(f.id) }
            case "switcher": Switcher.shared.peek()
            case "switchlist":   // 现在 ⌘Tab 会列出哪些 App：写进临时文件夹的 qdt-switcher.txt
                try? Switcher.shared.listText().write(toFile: NSTemporaryDirectory() + "qdt-switcher.txt", atomically: true, encoding: .utf8)
            case let t? where t.hasPrefix("switchpick:"):   // switchpick:文本编辑 = 像在 ⌘Tab 里选中它再松手那样切过去
                Switcher.shared.pick(String(t.dropFirst(11)))
            case let t? where t.hasPrefix("forcequit:"):   // forcequit:App 的 bundle id = 和在 ⌘Tab 里选中它按 Q 一样
                if let a = NSRunningApplication.runningApplications(withBundleIdentifier: String(t.dropFirst(10))).first(where: { $0.activationPolicy == .regular }) { Switcher.forceQuit(a) }
            case "clips": self.showClipboard()   // 和按「最近拷贝」快捷键一样
            case let t? where t.hasPrefix("qlfiles:"):   // qlfiles:/路径/a.txt|/路径/b.png = 打开最近拷贝，像按空格那样预览这几个文件（不动剪贴板）
                self.testPreview(t.dropFirst(8).split(separator: "|").map { URL(fileURLWithPath: String($0)) })
            case "clipstate":   // 最近拷贝现在记着什么：写进临时文件夹的 qdt-clips.txt
                let c = ClipboardHistory.shared
                let rows = c.items.map { "\($0.key.hasPrefix("t:") ? "文字 " + String($0.key.dropFirst(2).prefix(20)) : String($0.key.prefix(14)))" }
                try? "holding=\(c.holding) held=\(c.heldCount) read=\(ClipboardHistory.readAllowed) cc=\(NSPasteboard.general.changeCount)\n\(rows.joined(separator: "\n"))".write(toFile: NSTemporaryDirectory() + "qdt-clips.txt", atomically: true, encoding: .utf8)
            case let t? where t.hasPrefix("clipfake:"):   // clipfake:/路径/a|/路径/b = 在最近拷贝最前面放一条「一次拷的好几个文件」（不动剪贴板；退出时会跟着存下来，测完要拿掉）；clipfake: 空着 = 拿掉
                ClipboardHistory.shared.testFiles(t.dropFirst(9).split(separator: "|").map { URL(fileURLWithPath: String($0)) })
            case "clipsfirst": if self.state.clipOpen { self.state.clipActivate(0) }   // 和点最近拷贝第一条一样
            case let t? where t.hasPrefix("clipsub:"):   // clipsub:第几条:第几个文件（从 0 数，文件写 -1 = 不拆开只选中）= 不开窗口，算一遍拆开后摆在哪，写进临时文件夹的 qdt-clipsub.txt，算完摆回去
                MainActor.assumeIsolated { self.layoutClipSub(String(t.dropFirst(8))) }
            case let t? where t.hasPrefix("askapp:"):   // askapp:打的字 = 和在搜索框里问一样；askapp: 后面空着 = 把剪贴板里的图当截图问
                let q = String(t.dropFirst(7))
                if q.isEmpty { if let d = NSPasteboard.general.data(forType: .png) { AskAI.shared.ask(png: d) } } else { AskAI.shared.ask(q) }
            case let t? where t.hasPrefix("asksend:"):   // asksend:App身份|/路径/图.png 或 asksend:App身份|text:要发的字 = 交给那个 App，每一步用了多久写进临时文件夹的 qdt-asksend.txt
                let parts = String(t.dropFirst(8)).split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2, let app = AskApp.find(parts[0]) else { break }
                let out = FileManager.default.temporaryDirectory.appendingPathComponent("qdt-asksend.txt")
                try? "".write(to: out, atomically: true, encoding: .utf8)
                AskApp.trace = { line in
                    if let h = try? FileHandle(forWritingTo: out) { h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); try? h.close() }
                }
                NSApp.activate(ignoringOtherApps: true)   // 像人刚在启动台+ 里点了「问 AI」：前台在启动台+ 手里，才能交给 AI App
                AskApp.dryRun = parts[1].hasPrefix("dry:")   // asksend:App身份|dry:/路径/图.png = 走到要贴就停
                let arg = AskApp.dryRun ? String(parts[1].dropFirst(4)) : parts[1]
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if arg == "copied" { AskApp.send(app, copied: NSPasteboard.general.changeCount) }   // asksend:App身份|copied = 像在启动台里粘贴了文件（贴剪贴板里现有的）
                    else if arg.hasPrefix("text:") { AskApp.send(app, png: nil, text: String(arg.dropFirst(5))) }
                    else if let d = try? Data(contentsOf: URL(fileURLWithPath: arg)) { AskApp.send(app, png: d, text: nil) }
                }
            case let t? where t.hasPrefix("key:"):   // key:49 = 在启动台+ 里按一下这个键（只排进启动台+ 自己的事件队列，不动真的键盘）
                let code = UInt16(t.dropFirst(4)) ?? 0
                let ch = [49: " ", 36: "\r", 53: "\u{1b}"][Int(code)] ?? ""
                Self.testKey(code, ch, to: NSApp.keyWindow ?? self.win)
            case let t? where t.hasPrefix("pbfiles:"):   // pbfiles:/路径/a|/路径/b = 像在访达里拷这几个文件（会换掉剪贴板，测完放回去；标了「临时」，不进最近拷贝）
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(t.dropFirst(8).split(separator: "|").map { p in
                    let i = NSPasteboardItem(), u = URL(fileURLWithPath: String(p))
                    i.setString(u.absoluteString, forType: .fileURL)
                    i.setString(u.lastPathComponent, forType: .string)
                    i.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
                    return i
                })
            case let t? where t.hasPrefix("cmdkey:"):   // cmdkey:9 = 在启动台+ 里按 ⌘V（只排进启动台+ 自己的事件队列）
                let w = NSApp.keyWindow ?? self.win
                if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w?.windowNumber ?? 0,
                                            context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: UInt16(t.dropFirst(7)) ?? 9) { NSApp.postEvent(e, atStart: false) }
            case let t? where t.hasPrefix("fxdump:"):   // fxdump:100|100usd|cny 100 = 这几样各认成什么货币、换出来多少（不开窗口），写进临时文件夹的 qdt-fx.txt；没有汇率会去取，等两秒再发一次
                try? Fx.dump(t.dropFirst(7).split(separator: "|").map(String.init)).write(toFile: NSTemporaryDirectory() + "qdt-fx.txt", atomically: true, encoding: .utf8)
            case let t? where t.hasPrefix("query:"):   // query:要搜的字 = 打开启动台的搜索，把这几个字放进搜索框
                self.show(search: true)
                let q = String(t.dropFirst(6))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.state.query = q }
            case let t? where t.hasPrefix("shotzoom:"): Shot.shared.testZoom(CGFloat(Double(t.dropFirst(9)) ?? 1))   // 正在编辑的截图放大到几倍
            case "shotedit": Shot.shared.testEdit()   // 不框选，直接截主屏幕中间一块进编辑界面
            case let t? where t.hasPrefix("shotclick:"): Shot.shared.testClick(Int(t.dropFirst(10)) ?? 1)   // shotclick:2 = 在正在编辑的截图中间点两下（不动真的鼠标、不真拷贝不存）
            case let t? where t.hasPrefix("shotedit:"):   // shotedit:1200,700 = 截主屏幕中间这么大一块
                let n = t.dropFirst(9).split(separator: ",").compactMap { Double($0) }
                if n.count == 2 { Shot.shared.testEdit(n[0], n[1]) }
            case let t? where t.hasPrefix("shottype:"): Shot.shared.testType(String(t.dropFirst(9)))   // shottype:文字 = 一个字一个字打进去（中文也行）
            case let t? where t.hasPrefix("shotlook:"): Shot.shared.testLook(String(t.dropFirst(9)))   // shotlook:浅 / 深 / 抬 = 之后打的字一律垫这种玻璃（量玻璃用），shotlook:auto 恢复自动
            case "shotwin": Shot.shared.testEditWindow()   // 像点一下截窗口那样截启动台+ 自己最前面的窗口（设置、向导）
            case let t? where t.hasPrefix("shotwin:"): Shot.shared.testEditWindow(String(t.dropFirst(8)))   // shotwin:Finder = 截那个程序最前面的窗口（菜单栏是 Window Server）
            case let t? where t.hasPrefix("shotdump:"): Shot.shared.testDump(String(t.dropFirst(9)))   // shotdump:/路径/a.png = 把正在编辑的那张截图原样存下来
            case let t? where t.hasPrefix("shotout:"): Shot.shared.testOut(String(t.dropFirst(8)))   // shotout:/路径/a.png = 正在编辑的截图连同画的、写的存下来（和点完成时一样）
            case "shotink": Shot.shared.testInk()   // 正在编辑的截图自动挑了什么颜色（记进日志）
            case let t? where t.hasPrefix("shotkeys:"): Shot.shared.testKeys(String(t.dropFirst(9)))   // shotkeys:nihao ↩ = 在编辑界面里一个一个按键（走输入法）；↩ 回车、⇧ 带 Shift、⎋ Esc、⌫ 删除
            case let t? where t.hasPrefix("fadeat:"):   // fadeat:0.5 = 打开启动台，停在淡到一半的样子（看搜索框、图标淡到半路各是什么样）；发 hide 收起
                self.show()
                let v = CGFloat(Double(t.dropFirst(7)) ?? 0.5)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.rootFader.set(v) }
            case let t? where t.hasPrefix("shotdeep:"): AreaPicker.testDeep(String(t.dropFirst(9)))   // shotdeep:/路径/a.png = 不开界面，10 位、8 位各截一张存下来比
            case "shotlog": Shot.slowMs = 0   // 之后每次截图都把各段用时记进日志（重开启动台+ 恢复成慢了才记）
            case "perms":   // 每项权限给了没有：写进临时文件夹的 qdt-perms.txt
                try? Permissions.items.map { "\($0.ok().map { $0 ? "✅" : "❌" } ?? "用不到") \($0.name)" }.joined(separator: "\n").write(toFile: NSTemporaryDirectory() + "qdt-perms.txt", atomically: true, encoding: .utf8)
            case "askstate":   // 「问 AI」右边的列表现在什么样：写进临时文件夹的 qdt-ask.txt
                let st = self.state
                let names = st.askChoices.enumerated().map { "\($0.element.id == st.askDefaultID ? "✓" : " ") \($0.element.name)" }.joined(separator: "\n")
                try? "visible=\(self.visible) pick=\(st.askPick.map(String.init) ?? "nil") selected=\(st.spotSelected) shown=\(st.askLayout != nil) pasted=\(st.pasted?.title ?? "nil") query=\(st.query) default=\(self.settings.data.askApp)\n\(names)".write(toFile: NSTemporaryDirectory() + "qdt-ask.txt", atomically: true, encoding: .utf8)
            case let t? where t.hasPrefix("pane:"):   // pane:donate = 打开设置的这一页
                SettingsNav.shared.pane = SettingsPane(rawValue: String(t.dropFirst(5))) ?? .general
                self.openSettings()
            case let t? where t.hasPrefix("alerttest:"):   // alerttest:1 = 弹一个一个按钮的提示框，0.8 秒后按 Esc，结果写进临时文件
                let a = NSAlert()
                a.messageText = "测试"
                if t.contains("2") { a.addButton(withTitle: "做"); a.addButton(withTitle: "取消") }
                let started = Date()
                if !t.contains("k") { RunLoop.main.add(Timer(timeInterval: 0.8, repeats: false) { _ in Self.testKey(53, "\u{1b}", to: a.window) }, forMode: .common) }
                RunLoop.main.add(Timer(timeInterval: 4, repeats: false) { _ in if a.window.isVisible { a.buttons.first?.performClick(nil) } }, forMode: .common)
                NSApp.activate(ignoringOtherApps: true)
                let r = a.runModalEsc()
                try? "result=\(r.rawValue) buttons=\(a.buttons.map { "\($0.title):\($0.tag):\($0.keyEquivalent == "\u{1b}" ? "esc" : $0.keyEquivalent == "\r" ? "ret" : "-")" }) after=\(String(format: "%.2f", Date().timeIntervalSince(started)))".write(toFile: NSTemporaryDirectory() + "qdt-alert.txt", atomically: true, encoding: .utf8)
                self.returnFocus()
            case "select": Shot.shared.start()   // 和按截图快捷键一样出框选的十字线
            case let t? where t.hasPrefix("sponsorlist:"):   // sponsorlist:{"list":[{"name":"小鱼","total":300}]} = 感谢榜换成给的名单看排版（不存，重开就没了）
                Sponsors.shared.fake(String(t.dropFirst(12)))
            case let t? where t.hasPrefix("sponsorpng:"):   // sponsorpng:1:dark = 把赞助方式画成图片（展开第 2 行法币，0 是数字币），存进临时文件夹的 qdt-sponsor.png
                let parts = t.dropFirst(11).split(separator: ":")
                MainActor.assumeIsolated { self.renderSponsor(open: Int(parts.first ?? "") ?? 1, dark: parts.contains("dark")) }
            case let t? where t.hasPrefix("welcomepng:"):   // welcomepng:3:dark = 把介绍页第 4 页画成图片（不开窗口、不动屏幕），存进临时文件夹的 qdt-welcome-3.png
                let parts = t.dropFirst(11).split(separator: ":")
                MainActor.assumeIsolated { self.renderWelcome(page: Int(parts.first ?? "") ?? 0, dark: parts.contains("dark"), updated: parts.contains("news") ? Self.version : nil) }
            case let t? where t.hasPrefix("welcome"):   // welcome:2 = 再看一次介绍，直接翻到第 3 页（页数从 0 数）
                self.showWelcome(replay: true, startPage: Int(t.dropFirst(8)) ?? 0)
            case let t? where t.hasPrefix("whatsnew:"):   // whatsnew:2.6.5:1 = 看更新后的向导（当作刚从 2.6.5 更新上来），翻到第 2 页
                let parts = t.dropFirst(9).split(separator: ":")
                self.showWhatsNew(since: parts.first.map(String.init) ?? "", startPage: parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
            case let t? where t.hasPrefix("updatenotes"):   // updatenotes:2.6.5 = 看「有新版本」提示长什么样（当作现在用的是 2.6.5，8 秒后自己关）
                let v = t.dropFirst(11).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
                Updater.preview(as: v.isEmpty ? Controller.version : v)
            case let t? where t.hasPrefix("remote"):   // remote = 现在算不算正在操作远程 / 虚拟机，写进日志；remote:进程号:x,y:1 = 假设鼠标在 (x,y)、点进去过（1），在不在这个进程的窗口里
                Store.log("测试：" + KeyTap.shared.remoteTest(String(t.dropFirst(6))))
            // 量掉帧用：翻页、抖动、关文件夹、模拟捏合打开（和触控板一样每 8 毫秒报一次手指位置）
            case let t? where t.hasPrefix("dragtest:"):   // dragtest:1,2,3:0 = 这一页选中第 1、2、3 个，按住第一个拖到第 0 格的图标上停一下再松手，过程写进临时文件夹的 qdt-drag.txt
                self.testDrag(String(t.dropFirst(9)))
            case "next": self.state.goToPage(self.state.currentPage + 1)
            case "prev": self.state.goToPage(self.state.currentPage - 1)
            case "edit": self.state.setEditing(true)
            case "editoff": self.state.setEditing(false)
            case "folderclose": self.state.closeFolder()
            case "keytap":   // 按键钩子接没接上：写进临时文件夹的 qdt-keytap.txt
                try? KeyTap.shared.stateText.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("qdt-keytap.txt"), atomically: true, encoding: .utf8)
            case "keytap:drop": KeyTap.shared.testDrop()   // 当成「辅助功能」权限被收回了：钩子拆掉，再自己接上（权限其实还在）
            case let t? where t.hasPrefix("settingsdecode:"):   // settingsdecode:/路径/设置.json = 拿这份文件试读一遍（不动真的设置），读出来什么样写进临时文件夹的 qdt-settings.txt
                var s = "整份读不懂"
                if let d = try? Data(contentsOf: URL(fileURLWithPath: String(t.dropFirst(15)))), let v = try? JSONDecoder().decode(SettingsData.self, from: d) {
                    s = "⌘空格 \(v.hotKeyCode)/\(v.hotKeyMods)，最近拷贝 \(v.clipHotCode)/\(v.clipHotMods)，截图 \(v.shotHotCode)/\(v.shotHotMods)，平滑 \(v.smoothScroll)，反向 \(v.mouseReverse)，"
                        + "预览 \(v.switcherPreview)，改键 \(v.keyMaps.count) 条，搜索关掉 \(v.searchOff.count) 类，不显示的 App \(v.searchHiddenApps.count) 个，问谁「\(v.askApp)」，"
                        + "默认布局做过 \(v.defaultLayoutDone)，看过的版本 \(v.seenVersion)，接管过 \(v.didTakeOver)"
                }
                try? s.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("qdt-settings.txt"), atomically: true, encoding: .utf8)
            case "scrollstate":   // 鼠标滚轮（平滑、反向）接没接上、吞了几格、发了几帧、反了几格：写进临时文件夹的 qdt-scroll.txt
                SmoothScroll.shared.stateText { try? $0.write(toFile: NSTemporaryDirectory() + "qdt-scroll.txt", atomically: true, encoding: .utf8) }
            case let t? where t.hasPrefix("scrollfake:"):   // scrollfake:-1 = 在指针所在的地方滚一格，当成真鼠标滚的（负的 = 内容往上走）；scrollfake:-1:soft = 当成别的程序发来的（不该反向）
                let parts = t.dropFirst(11).split(separator: ":")
                SmoothScroll.fake(Int32(parts.first ?? "") ?? -1, real: !parts.contains("soft"))
            case let t? where t.hasPrefix("scrollmode:"):   // scrollmode:10 = 临时当成「平滑开、反向关」（两位 0 / 1，不改设置）；scrollmode: 空着 = 回到设置里的
                let m = Array(t.dropFirst(11))
                if m.count == 2 { SmoothScroll.shared.apply(smooth: m[0] == "1", reverse: m[1] == "1") } else { self.applySmoothScroll() }
            case let t? where t.hasPrefix("reverse:"):   // reverse:1 / reverse:0 = 和在设置里开、关「鼠标滚轮反向」一样（会改设置，测完改回去）
                self.settings.data.mouseReverse = t.hasSuffix("1")
            case "siri": self.askSiri(nil)   // 和启动台里双指下拉一样交给 Siri AI
            case let t? where t.hasPrefix("siri:"): self.askSiri(String(t.dropFirst(5)))   // siri:1+1 = 搜索框里打了这几个字再双指下拉（会真的拿去问 Siri AI，剪贴板借用一下再放回）
            case "siriclose": SiriAI.dismissBar()
            case "front": try? "front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-") active=\(NSApp.isActive) key=\(self.win.isKeyWindow) fr=\(String(describing: self.win.firstResponder)) vis=\(self.visible) ql=\(self.previewOpen) wiz=\(self.welcomeWindow?.isVisible == true) settings=\(self.settingsWindow?.isVisible == true) pane=\(SettingsNav.shared.pane?.rawValue ?? "-")".write(toFile: NSTemporaryDirectory() + "qdt-front.txt", atomically: true, encoding: .utf8)
            case "pinch":
                guard !self.visible else { break }
                self.interactive = .showing
                self.beginShow()
                for i in 1...45 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.008 * Double(i)) { [weak self] in
                        guard let self, self.interactive == .showing else { return }
                        let u = Double(i) / 45
                        self.setProgress(CGFloat(0.75 * (1 - (1 - u) * (1 - u))), paced: true)
                        if i == 45 { self.commitShow() }
                    }
                }
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)   // 只让启动台+ 自己当成深色 / 浅色，不动系统设置
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "auto": NSApp.appearance = nil
            case "settings": self.openSettings()
            default: break
            }
        }
#endif
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.spaceChanged()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.visible else { return }
            self.layout(on: self.win.screen ?? AnyScreen.get)
        }
        park()   // 打开 App 只在后台待命，不弹出启动台；之后用手势、⌘空格、程序坞图标打开
        watchSiriBar()
        // 启动好以后（等程序坞稳下来）先按主屏幕算一次搜索框在哪，看 Siri AI 的输入条要不要归位；之后每次打开启动台再看
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !self.laidOut, !self.visible, let sc = NSScreen.main ?? NSScreen.screens.first else { return }
            self.dockReserve = DockControl.willReveal(on: sc)
            self.updateGeo(for: sc)
            self.dockReserve = false
            self.laidOut = true
            self.alignSiriBar()
        }
        // 刚启动时程序坞可能在重启（接管时会重启它），菜单栏图标偶尔被冲掉：等它稳下来再放一次
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.refreshMenuIcon()
            self?.showGuideIfNeeded()
        }
        // 刚自动更新过：删掉换下来的旧版本，告诉用户结果
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Updater.finishPending() }
        #if UPDATE_TEST
        UpdateTest.start()
        #endif
        // 检查更新：开机后 1 分钟查一次，之后每 6 小时看一眼（一天最多真的去问一次 GitHub）
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.checkUpdates() }
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.checkUpdates() }
        // 感谢榜：每小时看一次名单，菜单一打开就是新的（打开菜单、赞助页时也会看）
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in Sponsors.shared.refresh() }
        // 记下已经允许的权限，换新版时好认出失效的（在后台问，不占主线程）
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            let clipboard = Permissions.clipboardOK   // 剪贴板那项只能在主线程问
            DispatchQueue.global(qos: .utility).async { Permissions.remember(clipboard: clipboard) }
        }
        // 「辅助功能」一打开马上接管 ⌘Tab、⌘空格（不用重启，也不用等）；被关掉了马上把钩子拆掉（见 KeyTap.checkLost），
        // 系统不一定每次都通知（从名单里删掉时就不一定），所以另外每 10 秒看一眼
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
            for wait in [0.3, 1.5] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { KeyTap.shared.checkLost(); KeyTap.shared.ensure() } }
        }
        let lostWatch = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in KeyTap.shared.checkLost() }
        lostWatch.tolerance = 2
    }

    /// 缺重要权限（辅助功能）、或换了新版后有权限不算数被清掉时，弹一次权限引导；这个版本里点过「以后再说」就不弹
    private func showGuideIfNeeded(force: Bool = false) {
        // 换了新版、旧的「允许」不算数了：先清掉（在后台做，做完回来），下面的引导让用户重新允许一次
        Permissions.clearStale { [weak self] cleared in
            guard let self else { return }
            let lost = cleared && Permissions.guideItems.contains { $0.ok() == false }
            guard self.inApplications, Permissions.missingImportant || lost, force || self.settings.data.guideDismissed != Self.version,
                  self.welcomeWindow?.isVisible != true, !self.whatsNewPending else { return }   // 欢迎页、更新后的向导开着（或马上要开）：权限在它的第 2 页
            if self.guideWindow == nil {
                let host = NSHostingView(rootView: PermissionGuideView { [weak self] later in
                    guard let self else { return }
                    if later { self.settings.data.guideDismissed = Self.version }
                    self.guideWindow?.close()
                })
                let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.titled, .closable], backing: .buffered, defer: false)
                w.title = L("启动台+ 权限", "Launchpad+ Permissions", "Permisos de Launchpad+", "أذونات \u{2066}Launchpad+\u{2069}")
                w.isReleasedWhenClosed = false
                w.contentView = host
                w.center()
                // 窗口关了就不用再每秒查权限（窗口留着下次用，里面的页面收不到「不显示了」）
                NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                    SettingsStatus.shared.watch("guide", false)
                }
                self.guideWindow = w
            }
            NSApp.activate(ignoringOtherApps: true)
            self.guideWindow?.makeKeyAndOrderFront(nil)
            SettingsStatus.shared.watch("guide", true)
        }
    }

    /// 从启动台点的 App 没打开（还在安装、更新到一半、坏了）：响一声，把键盘还给原来的 App（不然前台停在没有窗口的启动台+ 上，打字没处去）
    func launchFailed() {
        NSSound.beep()
        if !visible, settingsWindow?.isVisible != true { returnFocus() }
    }

    /// 退出时把接管的都还给系统：程序坞图标、捏合 / 张开手势、⌘Tab、⌘空格
    /// 谁让我们退出：系统设置开了权限后点的「退出并重新打开」，守护进程马上把它重新打开
    @objc func quitAction() {
        // ⌘Q 只有设置窗口在最前面时才退（2026-12-14 我定的）：从启动台+ 打开的 App 一退，系统会把前台还给没有窗口的启动台+，
        // 手快多按一下就把它带走了；向导、提示框、启动台开着时也不退。从菜单里点「退出启动台+」照常退
        if NSApp.currentEvent?.type == .keyDown {
            guard !visible, let key = NSApp.keyWindow, let settingsWindow,
                  key === settingsWindow || key.sheetParent === settingsWindow else { return }
        }
        Controller.quit()
    }

    /// 自动更新已经把新版本换到原位：退出，马上打开新的。
    /// 守护进程在就交给它（和开权限后的重新打开一样：程序坞图标、手势先不还，免得屏幕闪）；
    /// 不在就照常退出、全部还给系统，退完由一行小命令打开新的
    func relaunchForUpdate(app: String) {
        if guardProcess?.isRunning == true {
            updateRelaunch = true
        } else {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$0\"", app]
            try? p.run()
        }
        Controller.quit()
    }

    /// 退出：提示窗口（「有新版本」这类）、设置里的页面、选 App 的窗口开着时系统会拦着不让退（装新版时旧的就一直不走），先关掉、等关好了再退
    private static var modalTries = 0
    static func quit() {
        if NSApp.modalWindow != nil, modalTries < 40 {
            modalTries += 1
            NSApp.abortModal()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { quit() }
            return
        }
        let sheets = NSApp.windows.compactMap { w in w.attachedSheet.map { (w, $0) } }
        guard !sheets.isEmpty else { NSApp.terminate(nil); return }
        for (w, sheet) in sheets { w.endSheet(sheet) }
        var tries = 0
        func attempt() {
            tries += 1
            if NSApp.windows.contains(where: { $0.attachedSheet != nil }) && tries < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt() }
                return
            }
            NSApp.terminate(nil)
        }
        DispatchQueue.main.async { attempt() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let ev = NSAppleEventManager.shared().currentAppleEvent,
           let pid = ev.attributeDescriptor(forKeyword: AEKeyword(0x7370_6964 /* 'spid' */))?.int32Value, pid > 0 {
            let bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
            var buf = [CChar](repeating: 0, count: 4096)
            let path = proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
            let name = (path as NSString).lastPathComponent
            let settingsFront = Self.settingsIDs.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")
            // 系统设置的每一页是单独的小程序：「隐私与安全性」那页叫 SecurityPrivacyExtension，「退出并重新打开」可能是它发的，不是系统设置本身
            // （只认系统设置本身就认不出来：每次都把程序坞还回去、程序坞重启两次，要 2.7 秒才回来）
            let settings = Self.settingsIDs.contains(bid) || bid.hasPrefix("com.apple.settings.") || name == "tccd"
                || path.contains("/System Settings.app/")
                || (path.hasPrefix("/System/Library/ExtensionKit/Extensions/") && ["Privacy", "Security", "Settings"].contains { path.contains($0) })
            // 兜底：正在用系统设置时，系统自己的程序（不是注销关机的 loginwindow、访达、程序坞）让退出，也当成权限重开
            quickRelaunch = settings || (settingsFront && path.hasPrefix("/System/") && !["loginwindow", "Finder", "Dock"].contains(name))
            if settingsFront && !quickRelaunch && !poweringOff { Store.log("系统设置开着时 \(name) 让启动台+ 退出，没当成权限重开（\(path)）") }
        }
        if updateRelaunch { quickRelaunch = true }
        return .terminateNow
    }
    private static let settingsIDs: Set<String> = ["com.apple.systempreferences", "com.apple.Settings"]

    func applicationWillTerminate(_ n: Notification) {
        quitting = true
        tellGuard("x")   // 正在退出：这一会儿没心跳不算卡住
        // 先还最要紧、最快的：⌘Tab、⌘空格、四指滑动
        Switcher.shared.stop()
        Switcher.symbolic(64, true)
        ShotKey.giveBack()                       // ⇧⌘4 还给系统截屏
        SwipeGuard.restoreNow()
        DockControl.restore()
        ClipboardHistory.shared.saveToDisk()     // 最近拷贝临时存到硬盘，下次打开读回来就删
        // 只是为了权限重开一下：程序坞图标先不还，免得程序坞连着重启两次、屏幕闪半天；
        // 守护进程马上还捏合手势，再盯 15 秒：新的启动台+ 没起来，就由它把程序坞图标、改键全部还给系统
        if quickRelaunch {
            GuardDog.expectRelaunch()
            return
        }
        KeyRemap.restore()
        if settings.data.didTakeOver { disengage(restartDock: !poweringOff) }
        tellGuard("q")   // 都还好了：守护进程再核对一遍就走，不当成意外退出
    }

    /// 已经在运行时再打开：点程序坞图标 = 打开 / 关闭启动台（和系统的启动台图标一样）；
    /// 在「应用程序」文件夹、聚焦搜索等地方再次打开 = 进入设置（菜单栏图标隐藏后靠它进设置）
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if Date().timeIntervalSince(launchedAt) < 2 { return false }   // 启动过程中顺带来的，不弹任何页面
        // 为了权限刚被守护进程重新打开：系统设置随后补的那次「重新打开」不弹设置
        if CommandLine.arguments.contains("--relaunched"), Date().timeIntervalSince(launchedAt) < 10 { return false }
        if Self.reopenedFromDock() {
            if visible && interactive == nil {
                if Date().timeIntervalSince(shownAt) > 0.4 { hide() }
            } else {
                show()
            }
        } else {
            openSettings()
        }
        return false
    }

    /// 这次「再打开」是不是程序坞发来的
    private static func reopenedFromDock() -> Bool {
        guard let ev = NSAppleEventManager.shared().currentAppleEvent,
              let pid = ev.attributeDescriptor(forKeyword: AEKeyword(0x7370_6964 /* 'spid' 发送方进程号 */))?.int32Value,
              pid > 0 else { return false }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock"
    }

    func applicationDidBecomeActive(_ n: Notification) {
        // 启动台没开、也没开设置这类窗口，却被系统切到了前台（比如从全屏的 UU 退回桌面时）：
        // 等桌面切换动画走完，把前台让给当前桌面最上面的 App。启动台+ 不算「上一个 App」
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, NSApp.isActive, !self.visible, NSApp.modalWindow == nil,
                  !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
            self.returnFocus(preferPrevious: false)
        }
    }

    func applicationDidResignActive(_ n: Notification) {
        // 点了程序坞里的别的 App 等：跟原版一样淡出；正在等 Siri AI 时是它拿走了焦点，照交给 Siri AI 那样原地淡掉
        if visible && interactive == nil { hide(.dismiss, deactivate: false) }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let m = NSMenu()
        add(m, L("设置…", "Settings…", "Ajustes…", "الإعدادات…")) { [weak self] in self?.openSettings() }
        return m
    }

    // MARK: 窗口

    private func makeWindows() {
        let frame = (AnyScreen.get).frame
        win = LauncherWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        win.hidesOnDeactivate = false
        win.isFloatingPanel = false
        win.becomesKeyOnlyIfNeeded = false
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.level = Self.baseLevel   // 在程序坞下面一层
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        win.isReleasedWhenClosed = false
        win.animationBehavior = .none
        win.acceptsMouseMovedEvents = true
        // 启动台固定深色（2026-12-11 我定的：只用深色这一种，系统是浅色模式也一样）：深色玻璃、白字，搜索框、文件夹、搜索列表、最近拷贝也一样
        win.appearance = NSAppearance(named: .darkAqua)
        // 背景（系统液态玻璃）单独放一个窗口，垫在图标窗口正下方，两个窗口一起出来、一起淡：
        // 放在同一个窗口里时，图标一动（翻页、抖动、搜索）系统就把整屏玻璃重算一遍，集成显卡吃不消；
        // 分开后玻璃是同一块官方液态玻璃，样子不变，M1 上翻页少用约 1/6 显卡、抖动少用约 1/3
        let glassBase = NSView(frame: NSRect(origin: .zero, size: frame.size))
        glassBase.autoresizingMask = [.width, .height]
        glassBase.wantsLayer = true
        glassBase.layer?.opacity = 0
        let lg = LauncherGlass(frame: glassBase.bounds)
        lg.autoresizingMask = [.width, .height]
        backdrop = lg
        backdrop.wantsLayer = true
        glassBase.addSubview(backdrop)
        let gw = GlassWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        gw.isOpaque = false
        gw.backgroundColor = .clear
        gw.hasShadow = false
        gw.ignoresMouseEvents = true   // 点击都落在上面的图标窗口
        gw.level = Self.baseLevel
        gw.collectionBehavior = win.collectionBehavior
        gw.isReleasedWhenClosed = false
        gw.animationBehavior = .none
        gw.isExcludedFromWindowsMenu = true
        gw.appearance = win.appearance
        gw.contentView = glassBase
        glassWin = gw
        // 图标窗口：背景玻璃在下面另一个窗口里，整屏淡入淡出时两个窗口的根图层一起淡（rootFader）
        let base = NSView(frame: NSRect(origin: .zero, size: frame.size))
        base.autoresizingMask = [.width, .height]
        base.wantsLayer = true   // 整屏淡入淡出淡的是它的图层
        base.layer?.opacity = 0
        // 图标层：下面是图标网格（PagerView 用系统动画左右滑、变糊变暗），上面是搜索框、页码点、文件夹、拖着的图标
        content = NSView(frame: base.bounds)
        content.autoresizingMask = [.width, .height]
        content.wantsLayer = true
        let pg = PagerView(frame: content.bounds)
        pg.autoresizingMask = [.width, .height]
        pg.addSubview(Self.host(pg.bounds, GridLayer(s: state)))
        gridBox = NSView(frame: content.bounds)
        gridBox.autoresizingMask = [.width, .height]
        gridBox.wantsLayer = true
        gridBox.addSubview(pg)
        content.addSubview(gridBox)
        pager = pg
        content.addSubview(Self.host(content.bounds, DotsLayer(s: state)))
        let ov = Self.host(content.bounds, LauncherView(s: state))
        ov.wantsLayer = true   // 整屏淡入淡出时 rootFader 也淡它的图层（透明度再乘一遍）
        content.addSubview(ov)
        overlay = ov
        base.addSubview(content)
        base.addGestureRecognizer(FingerRecognizer())   // 手指落在哪一层都接得到
        win.contentView = base
        win.inputAllowed = { [weak self] in self?.state.searchActive ?? true }
        win.onComposing = { [weak self] m in
            guard let self else { return }
            // 输入法还在拼字时就拿拼到一半的字去搜（和系统聚焦一样），不用等选好字上屏
            if let t = (self.state.searchField?.currentEditor() as? ComposeTextView)?.liveText, self.state.query != t { self.state.query = t }
            guard self.state.composing != m else { return }
            self.state.composing = m
            (self.state.searchField as? SearchTextField)?.updateCaret()
        }
    }

    /// 一层 SwiftUI 界面，铺满父视图。图标布局不管什么语言都从左往右排（阿拉伯语只是文字从右往左）
    private static func host<V: View>(_ frame: NSRect, _ root: V) -> NSView {
        let base = NSView(frame: NSRect(origin: .zero, size: frame.size))
        base.autoresizingMask = [.width, .height]
        base.userInterfaceLayoutDirection = .leftToRight
        let host = NSHostingView(rootView: root.environment(\.layoutDirection, .leftToRight))
        host.userInterfaceLayoutDirection = .leftToRight
        host.sizingOptions = []
        host.frame = base.bounds
        host.autoresizingMask = [.width, .height]
        host.addGestureRecognizer(FingerRecognizer())   // 手指点在这层界面上：直接接（见 FingerRecognizer）
        base.addSubview(host)
        return base
    }

    /// 收起来：不在屏幕上留任何窗口（否则切换全屏 App 时系统会把启动台+ 当成当前 App）
    private func park() {
        progressPacer.stop()
        pagePacer.stop()
        rootFader.set(0)
        content.layer?.removeAllAnimations()
        content.alphaValue = 1   // 图标层自己不淡：整个启动台只用 rootFader 这一个透明度
        win.ignoresMouseEvents = true
        win.orderOut(nil)
        glassWin.orderOut(nil)
        glassWarming = false
    }

    // MARK: 手势打开前先让背景玻璃热起来

    /// 隔了一阵没开过，系统头一回算整屏玻璃要多花两三帧（不用玻璃就没有这回事，普通系统玻璃也一样）：
    /// 四指捏合时启动台刚露头就顿一下。所以大拇指和几根手指一放到触控板上（还没开始捏），就先把背景玻璃摆上屏幕，
    /// 透明度低到看不出来，让系统先算着；接着捏就直接用它（beginShow），没捏、抬手、改成张开或滑动、过了半秒就收走。
    /// 只摆背景玻璃那一个窗口，不切前台、不接鼠标；不在屏幕上久留（留着的话切全屏 App 时系统会把启动台+ 当成当前 App）
    private var glassWarming = false
    private var warmGen = 0
    private static let warmAlpha: Float = 0.004
    private func warmGlass() {
        guard laidOut, !visible, interactive == nil, !gestureUsed, !glassWarming, !glassWin.isVisible, !win.isVisible,
              NSApp.modalWindow == nil, !Shot.shared.isBusy else { return }
        if let t = desktopShownAt, Date().timeIntervalSince(t) < 120 { return }   // 刚显示过桌面：这时捏合是把窗口收回来，不开启动台
        guard glassWin.frame == screenUnderMouse().frame, !KeyTap.shared.inRemote else { return }   // 要开在另一块屏幕：窗口得重排，照旧等捏了再说
        glassWarming = true
        warmGen += 1
        let gen = warmGen
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassWin.contentView?.layer?.opacity = Self.warmAlpha
        CATransaction.commit()
        glassWin.orderFrontRegardless()
        tuneGlass()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if let self, self.warmGen == gen { self.coolGlass() }
        }
    }
    /// 预热没用上：收走。启动台已经接手（visible）或者正在自己淡出的不动
    private func coolGlass() {
        guard glassWarming else { return }
        glassWarming = false
        guard !visible, !win.isVisible else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassWin.contentView?.layer?.opacity = 0
        CATransaction.commit()
        glassWin.orderOut(nil)
    }

    /// 玻璃窗口跟着图标窗口：一样大、紧贴在它下面一层
    private func orderGlass() {
        if glassWin.frame != win.frame { glassWin.setFrame(win.frame, display: false) }
        if glassWin.level != win.level { glassWin.level = win.level }
        glassWin.order(.below, relativeTo: win.windowNumber)
        tuneGlass()
    }

    /// 背景玻璃按省显卡的办法算（LauncherGlass.tune，样子不变）。刚启动第一次打开时系统的背景层还没搭出来：隔一会儿再试，最多半秒
    private func tuneGlass(tries: Int = 16) {
        guard let g = backdrop as? LauncherGlass, !g.tune(), tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.tuneGlass(tries: tries - 1) }
    }

    /// 弹确认框时启动台先降到普通窗口那一层（不然会挡住确认框），完了再放回去；玻璃窗口跟着
    private func setLevel(_ l: NSWindow.Level) {
        win.level = l
        if win.isVisible { orderGlass() } else { glassWin.level = l }
    }

    private func updateGeo(for screen: NSScreen) {
        let f = screen.frame, v = screen.visibleFrame
        var g = state.geo
        g.size = f.size
        // 上边留多少：要显示菜单栏就留出系统报的菜单栏高度（手势打开时它晚一点才滑出来，先留好）；
        // 不显示就由系统把菜单栏藏起来，整块屏幕都给启动台，只让开刘海
        let hasMenuBar = screen == NSScreen.screens.first || NSScreen.screensHaveSeparateSpaces
        let menuBar = settings.data.showMenuBar && hasMenuBar ? max(f.maxY - v.maxY, NSApp.mainMenu?.menuBarHeight ?? 0) : 0
        g.top = max(menuBar, screen.safeAreaInsets.top)
        var l = v.minX - f.minX, r = f.maxX - v.maxX, b = v.minY - f.minY
        // 程序坞一直显示（没设自动隐藏）：记下它实际占了多少，自动隐藏的浮出来时按这个留位置
        if screen == NSScreen.screens.first, !DockControl.autoHide {
            switch DockControl.orientation {
            case "left": DockControl.remember(l)
            case "right": DockControl.remember(r)
            default: DockControl.remember(b)
            }
        }
        if dockReserve {
            // 程序坞浮在上面、不占可用区域：按它的厚度预留好，图标不被挡住。
            // 外接屏也一样：程序坞能在这块屏幕上浮出来（dockReserve 是按这块屏幕问的）就要留，以前只给主屏幕留，外接屏上图标被程序坞盖住
            let t = DockControl.thickness(on: f.size)
            switch DockControl.orientation {
            case "left": l = max(l, t)
            case "right": r = max(r, t)
            default: b = max(b, t)
            }
        }
        g.left = l
        g.right = r
        g.bottom = b
        g.autoFit(cols: settings.data.pageCols, rows: SettingsData.pageRows)
        if g != state.geo {
            let perChanged = g.perPage != state.geo.perPage
            state.geo = g
            if perChanged { state.relayout() }
        }
    }

    private var laidOut = false   // 启动台打开过、布局按真实屏幕算过了（之前是默认值，不能拿来算位置）
    private func layout(on screen: NSScreen) {
        updateGeo(for: screen)
        laidOut = true
        let f = screen.frame
        if win.frame != f { win.setFrame(f, display: false) }
        if glassWin.frame != f { glassWin.setFrame(f, display: false) }
        pageJump()   // 屏幕宽度变了：第几页对应的位置也跟着变
    }

    // MARK: 翻页、变糊变暗（图标网格那层的系统动画）

    /// 换页了（翻页、拖着图标碰边、整理后跳到某页）：弹簧滑过去
    func pageChanged() {
        pagePacer.stop()
        slidePages(velocity: 0)
        previewFollow()   // 翻页后选中的换了一个：预览跟着换
    }
    /// 手指拖着：马上跟到手指的位置
    func pageFollow() {
        slideGen += 1
        let p = state.currentPage
        liveJiggle(max(0, p - 1)...min(state.pageCount - 1, p + 1))   // 两边的页随时会被拖进来：先抖起来
        pagePacer.push(CGFloat(p) * state.geo.W - state.pageDrag, screen: win?.screen)
    }
    /// 松手：弹簧回到这一页（或翻到的那页），接上手指的速度
    func pageSettle(velocity: CGFloat) {
        pagePacer.stop()
        slidePages(velocity: velocity)
    }
    /// 不要动画，直接摆好（打开前、关掉后、换屏幕）
    func pageJump() {
        pagePacer.stop()
        slideGen += 1
        pager?.set(CGFloat(state.currentPage) * state.geo.W - state.pageDrag)
        liveJiggle(state.currentPage...state.currentPage)
    }
    /// 滑到当前页：滑的路上经过的几页都抖，停稳后只剩这一页抖
    private func slidePages(velocity: CGFloat) {
        let W = max(state.geo.W, 1), to = CGFloat(state.currentPage) * W - state.pageDrag
        let from = pager?.shownOffset ?? to
        let lo = Int((min(from, to) / W).rounded(.down)), hi = Int((max(from, to) / W).rounded(.up))
        liveJiggle(max(0, lo)...max(0, min(state.pageCount - 1, hi)))
        slideGen += 1
        let gen = slideGen
        pager?.slide(to: to, velocity: velocity) { [weak self] in
            guard let self, self.slideGen == gen, self.state.pageDrag == 0 else { return }   // 半路又翻、又拖：等那次停稳
            self.liveJiggle(self.state.currentPage...self.state.currentPage)
        }
    }
    private var slideGen = 0
    /// 编辑时哪几页在抖（看不见的页不抖：每个抖着的图标每帧都要主线程算一遍）
    private func liveJiggle(_ r: ClosedRange<Int>) {
        guard state.editing, state.jigglePages != r else { return }
        state.jigglePages = r
    }
    /// 还在滑的半路上手指又放上来：停在现在看到的位置，返回它相对这一页偏了多少（接着拖就从这里开始）
    private func pageGrab() -> CGFloat {
        guard let pager else { return 0 }
        pagePacer.stop()
        let shown = pager.shownOffset
        pager.set(shown)
        return CGFloat(state.currentPage) * state.geo.W - shown
    }
    /// 开着文件夹、在搜索、最近拷贝开着：背后的图标变糊变暗
    func syncDim(animated: Bool = true) {
        let s = state
        let p: CGFloat = s.openFolderID != nil || s.searching ? 1 : (s.clipOpen ? 1 - s.clipFold : 0)
        pager?.setDim(p, animated: animated && visible && rootFader.shown > 0.02)   // 启动台还看不见（刚要打开）：直接到位，跟着一起淡入
    }

    private func screenUnderMouse() -> NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? AnyScreen.get
    }

    // MARK: 显示 / 隐藏

    /// ⌘空格：按一下打开启动台，再按一下关掉（和其他打开方式一样，先是方向键选 App）。和别的打开方式一样开在鼠标所在的屏幕
    func showSpotlight() {
        // 刚替你按的系统 ⌘空格（交给 Siri AI）被自己的备用快捷键接住了（系统那边的开关还没生效）：
        // 不当成开关启动台（不然启动台自己关了、Siri AI 也没出来），过一会儿再替你按一次（只补一次）
        if Date().timeIntervalSince(siriCalledAt) < 0.3 {
            if !siriRepressed {
                siriRepressed = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in self?.pressSystemCmdSpace() }
            }
            return
        }
        // 桌面上浮着 Siri AI / Siri（启动台里双指下拉叫出来的）：这一下 ⌘空格 是把它收起来，不开启动台。这样一路循环：
        // ⌘空格 开启动台 → 双指下拉切到 Siri AI → ⌘空格 收起 Siri AI → ⌘空格 再开启动台
        if !visible, SiriAI.isUp { closeSiri(); return }
        if visible && interactive == nil { hide(); return }
        show()
    }

    /// 收起浮着的 Siri AI / Siri：Siri AI 和系统一样用 ⌘空格 开关；普通 Siri 把焦点还给原来的 App 它就收起来。
    /// 浮着的是不是对话页面要问 Siri AI 自己（它不回话时每句要等 0.3 秒），放后台问，问完回主线程做
    private func closeSiri() {
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let shown = SiriAI.shown, chat = shown && SiriAI.chatting
            DispatchQueue.main.async {
                guard let self, !self.visible else { return }
                if shown {
                    // 只有输入条：发 Esc 收（只会关、不会开）；对话页面浮着：和系统一样用 ⌘空格 关
                    if chat { self.pressSystemCmdSpace() } else { SiriAI.dismissBar() }
                } else if let a = self.lastOtherApp, !a.isTerminated, a.activate(options: []) {
                } else {
                    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate(options: [])
                }
            }
        }
    }

    /// 替你按一下系统的 ⌘空格（开 / 关 Siri AI）：发在启动台+ 的键盘钩子后面，钩子收不到；备用快捷键会截它，先撤掉。
    /// 27.2 起 Siri AI 只认系统「聚焦搜索」这个快捷键开关（平时被启动台+ 关着）：按的这一下临时打开，0.6 秒后关回去、备用快捷键装回
    private func pressSystemCmdSpace() {
        HotKeys.unregister(130)
        Switcher.lend(64)
        SiriAI.pressCmdSpace()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.applySpotlight() }
    }

    /// 「最近拷贝」快捷键：按一下直接出最近拷贝（开在焦点显示器上），再按一下关掉。
    /// 启动台没开着时：Siri 玻璃背景、搜索框照常，图标、页码点不显示，最近拷贝直接浮在玻璃上（2026-12-11 我定的：中间不夹一层启动台）
    func showClipboard() {
        if editByOption { editByOption = false; state.setEditing(false) }   // 快捷键带 ⌥ 时，按下 ⌥ 那一下图标已进了删除状态：撤掉
        if visible && interactive == nil && state.clipOpen { hide(); return }
        let fresh = !visible
        let icons = !gridBox.isHidden   // 收到一半时图标还看得见（上次也是快捷键开的就没有图标）
        show(search: true, clips: true) { [self] in
            if fresh {
                // 收到一半又按：屏幕上还看得见图标、页码点，淡掉，和面板淡入对着走，不一下子没了；别的时候还没淡入，直接藏，图标一帧也不会露出来
                if resumedShow { withAnimation(.smooth(duration: 0.16)) { state.openedForClips = true } } else { state.openedForClips = true }
                if resumedShow && icons { fadeLayer(gridBox, to: 0, spring: 0.16) } else { gridBox.isHidden = true }
            }
            state.query = ""
            state.pasted = nil
            state.searchField?.stringValue = ""
            state.openClips(animated: !fresh || resumedShow)   // 刚打开：跟启动台一起淡入，不再自己另外动一遍；收到一半接着出来的，面板自己淡入
        }
    }

    /// 下拉算数：交给 Siri AI
    private func pullDone() {
        ScrollEater.start()   // 叫出来这一下就结束了：手指没抬时接着滑、松手后的惯性都不让别的窗口滚
        askSiri(state.query.isEmpty ? nil : state.query)   // 搜索框里有字：直接拿去问 Siri AI
    }

    /// 下拉的半路：手指往下走了 y（往上滑不算）。触控板双指、妙控鼠标、触控屏手指同一套。
    /// 手指一往下动就先预热（warmSiri）；拉过门槛马上叫 Siri AI，不等松手（2026-12-02 我定的：等松手再叫要多等它出场的 0.16 秒），
    /// 这时返回 true，这一下剩下的滑动不用再管。启动台、搜索框半路都不动，触控板不震。
    /// 门槛：触控板、妙控鼠标 14 点（两指往下滑本来就比左右翻页、四五指捏合的幅度小，2026-12-02 我说的；以前 20 点）；触控屏手指 20 点（点按时手指会带一点位移）
    /// 往下甩得快（每秒 300 点以上）时拉过 8 点就叫，不用等到门槛
    private func pullFollow(_ y: CGFloat, _ v: CGFloat, trigger: CGFloat = 14) -> Bool {
        guard y > 0 else { return false }
        ScrollEater.prepare()
        warmSiri()
        guard y > trigger || (y > 8 && v > 300) else { return false }
        pullDone()
        return true
    }
    /// 拉过门槛 / 退回门槛里面（收起最近拷贝用）。触控板不震（2026-12-01 我说：震得烦，影响操作）
    private func pullArm(_ on: Bool) {
        guard on != pullArmed else { return }
        pullArmed = on
    }
    /// 没拉到门槛就松手了：轻快一甩（pullCommits）也算，照样切过去；不算（或者手势被系统取消）就把预热的收回，别的什么都不做
    private func pullEnd(_ y: CGFloat, _ v: CGFloat, cancelled: Bool = false) {
        if !cancelled, Self.pullCommits(y, v) { pullDone() } else { coolSiri() }
    }

    /// 手指刚开始往下拉就先备好（像浏览器提前加载）：系统的 ⌘空格 先开好、备用快捷键先撤掉，顺手问 Siri AI 一句把它叫醒，
    /// 它是不是正浮着对话页面也先查好。松手那一下只剩按键这一件事。看不见、不叫出 Siri AI；没切过去由 coolSiri 收回
    private var siriWarm = false
    private var warmChat: Bool?   // 预热时查到的：Siri AI 的对话页面是不是浮着（没查完是 nil）
    private func warmSiri() {
        guard !siriWarm, SiriAI.enabled else { return }
        siriWarm = true
        warmChat = nil
        HotKeys.unregister(130)
        Switcher.lend(64)
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let chat = SiriAI.shown && SiriAI.chatting
            SiriAI.poke()
            DispatchQueue.main.async { if self?.siriWarm == true { self?.warmChat = chat } }
        }
    }
    /// 预热了没用上（退回去了、启动台用别的方式关了）：⌘空格 照原样接回来
    private func coolSiri() {
        guard siriWarm else { return }
        siriWarm = false
        warmChat = nil
        applySpotlight()
    }

    /// 交给系统的 Siri AI：启动台用系统平滑曲线一次淡掉（不挪不缩、不先变淡再等），同时替你按一下系统的 ⌘空格，
    /// Siri AI 用它自己的出场动画（淡入、往下落一点、稍微缩回，约 0.1 秒，它自己的，改不了）在启动台还没淡完时出来，两边自然叠着过渡；
    /// text 不空就把它放进 Siri AI 并提问。下拉、空格都走这里
    func askSiri(_ text: String?) {
        guard SiriAI.enabled else {
            // 没开 Siri AI：叫普通 Siri（它是个 App，要等焦点还给原来的 App 再叫，最多等 0.3 秒）
            let wasActive = NSApp.isActive
            hide(.siri)
            if wasActive { afterResignActive(timeout: 0.3) { SiriAI.wakeSiri() } } else { SiriAI.wakeSiri() }
            return
        }
        // Siri AI 的对话页面还浮着（打开启动台时没收它）：再按 ⌘空格 会把它关掉，所以不按，启动台让开、键盘交还给它；有字就接着问
        let chat = warmChat ?? (SiriAI.shown && SiriAI.chatting)
        let wasWarm = siriWarm
        siriWarm = false   // 预热的这就用掉：下面按 ⌘空格 时自己会接回去
        warmChat = nil
        if chat {
            if wasWarm { applySpotlight() }   // 这回不按键：预热时开的 ⌘空格 现在接回来
            hide(.siri, deactivate: false)
            SiriAI.focusChat()
            if let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { SiriAI.ask(t) }
            return
        }
        // Siri AI 一换前台 App 就自己收起来，所以开着时焦点先留在启动台+，马上替你按 ⌘空格，等它关了再还给原来的 App。
        // 以前是先还焦点再叫：慢的 App（实测 Telegram）要 0.2～0.26 秒才接手，这期间启动台的淡出也卡住不动，看着就是慢（2026-12-01 改）
        siriCalledAt = Date()
        siriRepressed = false
        handoffBar = true
        pressSystemCmdSpace()   // 先按键再收启动台：收启动台要十几毫秒，不让它耽误 Siri AI 出来
        // 按完键再看出来的是哪个（打开启动台时已在后台读过一遍，这里几微秒）：Siri AI 用不了（比如系统是中文）时出来的是老的聚焦搜索，
        // 样子、位置都和搜索框接不上，搜索框不等它、跟着启动台一起走；打了字的只放进去、不回车（回车会直接打开第一个结果）（2026-12-12）
        let siri = SiriAI.ready
        barIsSiri = siri
        if siri { watchSiriDrag() } else { stopSiriDragWatch() }
        hide(.siri, deactivate: false)
        if let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { SiriAI.ask(t, submit: siri) }
        returnFocusAfterSiri()
    }

    /// 叫出 Siri AI 以后看着它（每 0.15 秒看一眼）：关掉了（Esc、⌘空格、问完），启动台+ 还在前台就把焦点还给原来的 App；
    /// 1.5 秒还没出来也还。点了别的 App（它自己就到前台了）、又打开了启动台，就不管。
    /// 人已经去别的 App 了（对话页面可以一直浮着几个小时）：没有焦点要还，只等它关了收个尾，改成 1 秒看一眼，不白费电
    private var siriWatch = 0
    private func returnFocusAfterSiri() {
        siriWatch += 1
        let gen = siriWatch, start = Date()
        var seen = false
        func check(_ wait: Double = 0.15) {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + wait) { [weak self] in
                let up = SiriAI.shown
                DispatchQueue.main.async {
                    guard let self, gen == self.siriWatch, !self.visible else { return }
                    if up { seen = true; check(NSApp.isActive ? 0.15 : 1); return }
                    if !seen && Date().timeIntervalSince(start) < 1.5 { check(); return }
                    if !seen { Store.log("双指下拉叫 Siri AI：1.5 秒都没出来（多半是系统的 Siri AI 卡住了，在终端运行 killall \"Siri AI\" 重启它）") }
                    self.stopSiriDragWatch()
                    if seen { self.alignSiriBar() }   // 收起了：刚才被拖走过就现在归位
                    if NSApp.isActive, self.settingsWindow?.isVisible != true { self.returnFocus() }
                }
            }
        }
        check()
    }

    /// 打开启动台时 Siri AI 只有搜索框还浮着（切到 Siri AI 后又捏合、点程序坞图标、按 ⌥V 打开）：把它收起来，
    /// 两个搜索框叠在一起不好看、功能也冲突（2026-12-01 我要的）。已经在对话（对话页面浮着）就不收：和系统一样让它浮着，
    /// 焦点切到启动台（2026-12-01 我改的）。看它在不在要问窗口服务器（几毫秒），放后台问，不耽误打开；
    /// 刚叫了 Siri AI 还没出来（0.6 秒内）就又打开启动台：等它出来再看一次
    private static let baseLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
    private var siriCalledAt = Date.distantPast
    private var cameFromSiriChat = false          // 打开启动台前键盘在 Siri AI 上（对话页面浮着、正在用）：退出启动台时还给它
    private var siriDismissGen = 0
    private func dismissSiriForShow() {
        // 规矩（2026-12-11 我又说了一遍）：去启动台时 Siri AI 的搜索框一律马上退掉（里面打了字也一样），只有悬浮的对话页面可以留着。
        // 查到它浮着就在后台直接连发 Esc（SiriAI.dismissBar），不绕回主线程：主线程这时正忙着摆启动台。
        // 不把 Siri AI 切到前台去关：它一到前台，启动台自己就退了。
        // 它关掉以后窗口还会在系统的窗口列表里留 0.7 秒左右，这期间看着像还在，所以隔 1 秒才再看一次：真还在就再发（最多补 2 次）
        siriDismissGen += 1
        let gen = siriDismissGen
        func check(_ more: Int) {
            DispatchQueue.global(qos: .userInteractive).async {
                guard SiriAI.shown, !SiriAI.chatting else { return }
                SiriAI.dismissBar()
                guard more > 0 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self, self.visible, gen == self.siriDismissGen else { return }
                    check(more - 1)
                }
            }
        }
        check(2)
        if Date().timeIntervalSince(siriCalledAt) < 0.6 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.visible, gen == self.siriDismissGen else { return }
                check(1)
            }
        }
    }

    /// 让 Siri AI 的输入条和启动台的搜索框落在同一处（2026-12-02 我要的：从启动台按空格、下拉切过去时两个框要叠上）。
    /// 输入条的位置是 Siri AI 自己记的（它的设置里 lastWindowPosition，拖过就记住；记的那块的中线、顶边就是输入条的中线、顶边）。
    /// 不在搜索框那里就改回来，再让 Siri AI 重开一次去读（它自己会再起来）。两个时候看：它的设置一变（watchSiriBar，拖完就归位）、每次打开启动台（程序坞、屏幕变了）。
    /// 它正浮着（输入条、对话窗口）时先不动，每 2 秒再看一次，最多等 1 分钟；对话窗口是另记的，从来不改；没拖过（没记位置）也不动
    private var siriFixedAt = Date.distantPast
    // 输入条有没有被拖走：不定时查，只在它浮着时等「鼠标松开」（拖动一定要松一下鼠标），松开时看一眼打字那一格在哪。
    // 「原位」是 Siri AI 每次重开后第一次出来（出场动画走完）时那一格的位置；不在原位了就是被拖走了，等它收起马上归位。
    // 拖走的位置它只留在自己内存里、不马上记进设置，所以光看设置看不出来（2026-12-02 实测）；归位靠让它重开、重新读设置
    private var siriHome: (pid: pid_t, at: CGPoint)?
    private var siriDragged = false
    private var siriMouseWatch: Any?
    private func watchSiriDrag() {
        stopSiriDragWatch()
        func look(home: Bool) {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let spot = SiriAI.fieldSpot else { return }
                DispatchQueue.main.async {
                    guard let self, self.siriMouseWatch != nil else { return }
                    if self.siriHome?.pid != spot.pid {
                        if home { self.siriHome = spot; self.siriDragged = false }
                    } else if let h = self.siriHome {
                        self.siriDragged = abs(spot.at.x - h.at.x) > 2 || abs(spot.at.y - h.at.y) > 2
                    }
                }
            }
        }
        siriMouseWatch = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in look(home: false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in if self?.siriMouseWatch != nil { look(home: true) } }
    }
    private func stopSiriDragWatch() {
        if let m = siriMouseWatch { NSEvent.removeMonitor(m) }
        siriMouseWatch = nil
    }
    private func alignSiriBar(tries: Int = 30) {
        guard laidOut, SiriAI.available, let sc = win.screen ?? NSScreen.main else { return }   // 启动台还没打开过：搜索框在哪还不知道，先不动
        let r = state.geo.searchRect
        let midX = sc.frame.minX + r.midX, top = sc.frame.maxY - r.minY
        let dragged = siriDragged
        DispatchQueue.global(qos: .utility).async {
            guard SiriAI.ready else { return }   // Siri AI 用不了时 ⌘空格 出来的是老的聚焦搜索：不用对齐，别挪它、别为对齐重启它
            let domain = "com.apple.campo" as CFString
            CFPreferencesAppSynchronize(domain)
            guard let saved = CFPreferencesCopyAppValue("lastWindowPosition" as CFString, domain) as? String else { return }
            let old = NSRectFromString(saved)
            guard old.width > 0, old.height > 0 else { return }
            let want = Self.siriWant(old, midX: midX, top: top)
            guard dragged || abs(old.minX - want.minX) > 1 || abs(old.minY - want.minY) > 1 else { return }
            let up = SiriAI.shown
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if up {
                    if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.alignSiriBar(tries: tries - 1) } }
                    return
                }
                guard Date().timeIntervalSince(self.siriFixedAt) > 5 else { return }   // 刚改过：不连着改，免得和它来回抢
                self.siriFixedAt = Date()
                self.siriDragged = false
                self.siriHome = nil
                CFPreferencesSetAppValue("lastWindowPosition" as CFString, NSStringFromRect(want) as CFString, domain)
                CFPreferencesSetAppValue("userHasMovedWindow" as CFString, kCFBooleanTrue, domain)
                CFPreferencesAppSynchronize(domain)
                NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.campo").first?.forceTerminate()
            }
        }
    }

    /// Siri AI 该记的位置：它记的那块的中线、顶边对着搜索框的中线、顶边
    private static func siriWant(_ old: NSRect, midX: CGFloat, top: CGFloat) -> NSRect {
        NSRect(x: (midX - old.width / 2).rounded(), y: (top - old.height).rounded(), width: old.width, height: old.height)
    }

    /// 盯着 Siri AI 的设置文件：一有变化（比如它的输入条被拖走了）就看一眼要不要归位。系统换文件时（删掉重写）重新盯上
    private var siriPrefWatch: DispatchSourceFileSystemObject?
    private func watchSiriBar() {
        guard SiriAI.available else { return }
        let fd = open(NSHomeDirectory() + "/Library/Preferences/com.apple.campo.plist", O_EVTONLY)
        guard fd >= 0 else {   // 文件还没有：过一分钟再来
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.watchSiriBar() }
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src else { return }
            let replaced = !src.data.intersection([.delete, .rename]).isEmpty
            self.alignSiriBar()
            if replaced {
                src.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.watchSiriBar() }
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        siriPrefWatch = src
    }

    /// 启动台+ 一交出前台（焦点还给原来的 App）就做；超时还没交出也做
    private func afterResignActive(timeout: Double, _ work: @escaping () -> Void) {
        var token: NSObjectProtocol?
        var done = false
        let fire = {
            guard !done else { return }
            done = true
            if let t = token { NotificationCenter.default.removeObserver(t) }
            work()
        }
        token = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in fire() }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { fire() }
    }

    /// search = true：一打开就在搜索框里（⌘空格）；否则方向键在图标里选。screen：开在哪块屏幕，不给就是鼠标所在的那块
    /// clips：接着就打开最近拷贝（⌥V）
    func show(search: Bool = false, on screen: NSScreen? = nil, clips: Bool = false, before: (() -> Void)? = nil) {
        if !visible {
            beginShow(on: screen, clips: clips)
            // 刚打开：搜索框的样子、最近拷贝这些直接摆到位，跟着整个启动台一起淡入，
            // 不再自己另外动一遍（不然快捷键开最近拷贝时面板晚出来、页码点先闪一下）
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                state.openedForSearch = search
                state.searchActive = search
                if !resumedShow { before?() }
            }
            if resumedShow { before?() }   // 收到一半接着出来：屏幕上本来就看得见，照常带动画
        } else {
            if search { enterSearch() }
            before?()   // 已经开着：照常带动画
        }
        commitShow()
    }

    /// 启动台一出来键盘就接在搜索框上（和系统聚焦一样，输入法这时就备好了，打第一个字不用现等）；
    /// 还没进搜索时光标不显示，方向键、空格、回车照旧先由启动台自己处理
    private func focusForMode() {
        if !win.isKeyWindow { win.makeKey() }
        focusSearchField()
        (state.searchField as? SearchTextField)?.updateCaret()
    }

    /// 直接打字、按回车：搜索框出来，光标进去
    private func enterSearch() {
        state.searchActive = true
        focusSearchField()
        (state.searchField as? SearchTextField)?.updateCaret()
    }

    /// 确保光标真的在搜索框里（点过图标、开关过文件夹后可能跑掉了，打的字会没地方去）
    private func focusSearchField() {
        guard let f = state.searchField, !state.renaming else { return }
        if !win.isKeyWindow { win.makeKey() }
        if win.firstResponder !== f.currentEditor() { win.makeFirstResponder(f) }
    }

    private func typeIntoSearch(_ e: NSEvent) -> NSEvent? {
        focusSearchField()
        if e.window is QLPreviewPanel { win.sendEvent(e); return nil }   // 点进预览后打的字：送回搜索框
        return e
    }

    /// 退出搜索框，回到图标里选
    private func exitSearch() {
        state.query = ""
        state.pasted = nil
        state.searchField?.stringValue = ""
        state.clipOpen = false
        state.searchActive = false
        (state.searchField as? SearchTextField)?.updateCaret()   // 键盘还接在搜索框上，只是光标收起来
    }

    private var resumedShow = false   // 这次打开是收到一半、从看到的样子接着出来的（beginShow 里定）
    /// 准备好、摆到最前面，但还是透明的（进度 0）。手势会接着一点点把它拉出来。
    /// 开在哪块屏幕：一律鼠标所在的那块（2026-12-15 我定的：鼠标在哪边就在哪边出来；以前 ⌘空格 开在焦点显示器，多屏时看着像随机）
    private func beginShow(on target: NSScreen? = nil, clips: Bool = false) {
        visible = true
        glassWarming = false   // 预热着的背景玻璃从这里起归启动台管
        fingerID = nil   // 上次收起时还按着的手指不算了
        state.listDX = 0   // 上次带着预览收起来的：列表摆回搜索框正下面
        previewFrame = nil
        ClipboardHistory.shared.holding = true   // 开着时新拷的先不进最近拷贝的列表，关了再排上去
        // 交给 Siri AI 的半路上又打开：图标、背景玻璃、页码点已经淡了一截，搜索框没淡（整屏透明度那时还是 1）；下面看从哪接着出来
        let midHandoff = state.handoff
        handoffGen += 1   // 等 Siri AI 输入条的那段不再往下走
        stopSiriDragWatch()
        dismissSiriForShow()
        DispatchQueue.main.async { [weak self] in self?.alignSiriBar() }   // 等这块屏幕的布局算好再看
        if SiriAI.available { DispatchQueue.global(qos: .utility).async { _ = SiriAI.ready; SiriAI.poke() } }   // 顺手先读一遍 Siri AI 能不能用、把歇着的它叫醒：接下来按空格、下拉时都快
        SwipeGuard.engage()   // 开着时系统的四指上下滑先关掉，张开手势关的时候不会误开调度中心（左右滑不关，三指不碰）
        shownAt = Date()
        swipeKind = .done   // 打开前就开始的双指滑（在别的 App 里滑到一半）不算启动台的，等下一次重新放手指
        startScrollWatch()
        desktopShownAt = nil
        // 从程序坞点开时系统已经先把启动台+ 切到前台了，所以用「最近一个别的 App」。
        // 键盘在 Siri AI 上（正在跟它对话）时打开的：记一笔，退出启动台时它的对话页面还浮着就还给它，不然回到它之前那个 App
        cameFromSiriChat = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.campo"
        if let front = NSWorkspace.shared.frontmostApplication, front != NSRunningApplication.current, !SiriAI.bundleIDs.contains(front.bundleIdentifier ?? "") {
            previousApp = front
        } else {
            previousApp = lastOtherApp
        }
        state.prepareForShow(keepClips: clips)
        let screen = target ?? screenUnderMouse()
        dockReserve = DockControl.willReveal(on: screen)   // 手势打开时等图标清楚了再显示程序坞，跟着一起进退
        if !settings.data.showMenuBar { MenuBarControl.set(shown: false) }   // 不显示菜单栏：一打开就让系统把它藏起来
        let fadingOn = win.isVisible ? win.screen?.frame : nil   // 还在收的那块屏幕
        layout(on: screen)
        state.rescan()
        state.refreshBadges()
        state.appear.exitScale = SystemLook.reduceMotion ? 1 : 1.05   // 从稍大一点收进来，幅度小、不晃眼
        // 还在收起的半路上又在同一块屏幕打开：从现在看到的样子接着出来，不先闪没再出来（换了屏幕就从头淡入）
        resumedShow = win.isVisible && rootFader.shown > 0.02 && fadingOn == screen.frame
        if resumedShow {
            freezeAlpha()
            // 垫在 Siri AI 输入条下面那一下只淡了两个窗口，搜索框那层没跟着再乘（hide 里的 except）：换回同一个透明度，搜索框看到的不变
            if let o = overlay.layer?.opacity, abs(CGFloat(o) - rootFader.current) > 0.001 {
                rootFader.set(sqrt(rootFader.current * CGFloat(o)), keepLate: true)   // 玻璃那层那一下也没动：留着，看到的不变
            }
            endHandoff(animated: midHandoff)
        } else {
            endHandoff()
            setProgress(0)
        }
        gridBox.isHidden = false   // 上一次是快捷键开的最近拷贝（不显示图标）：放回来
        win.ignoresMouseEvents = false
        // 直接告诉窗口第一个接键盘的是搜索框：不然窗口一摆到前面，系统要在整个界面里挨个找能打字的地方，白费十几毫秒
        if let f = state.searchField, win.initialFirstResponder !== f { win.initialFirstResponder = f }
        if win.joinCurrentSpaces() + glassWin.joinCurrentSpaces() > 0 { Store.log("启动台窗口不在当前桌面上（打开后只有模糊背景、没有图标），已补上") }
        win.orderFrontRegardless()
        orderGlass()
        // 一开始就到前台：液态玻璃在 App 不在前台时是另一种暗边的样子，手势打开要是等松手才到前台，搜索框、文件夹的玻璃会在那一刻亮一下
        NSApp.activate(ignoringOtherApps: true)
        focusForMode()   // 到前台的同时把光标放对地方：没进搜索就不在搜索框里
        ensureFront(tries: 6)
    }

    /// 自动隐藏的程序坞跟启动台一起滑出来 / 一起收回：和鼠标碰到边上时一样，不改系统设置、不改可用区域，别的窗口一点不动。
    /// 菜单栏交给系统：设置里开了「显示菜单栏」就让系统显示它，没开的在打开启动台时就已经让系统藏起来了
    private func revealBars() {
        if dockReserve { DockControl.reveal(on: win.screen) }
        if settings.data.showMenuBar { MenuBarControl.set(shown: true) }
    }
    /// 收回：启动台关掉了（或者手势退回去了）。手势退到一半时，不显示菜单栏的照样藏着
    private func restoreBars() {
        DockControl.restore()
        if !visible || settings.data.showMenuBar { MenuBarControl.set(shown: nil) }
    }

    /// 打开进度（0 收起 ～ 1 完全打开）。paced：手指在拖（高刷屏上按屏幕刷新率出帧）
    private func setProgress(_ p: CGFloat, paced: Bool = false) {
        state.appear.progress = p
        if paced {
            progressPacer.push(p, screen: win.screen ?? screenUnderMouse())
        } else {
            progressPacer.stop()
            applyProgress(p)
        }
    }
    private func applyProgress(_ p: CGFloat) {
        content.layer?.removeAllAnimations()   // 手势接手：停掉还在跑的缩放，跟着手指走
        // 背景、图标、页码点同一个透明度；搜索框、搜索列表、最近拷贝、打开的文件夹这层深色玻璃套在里面、故意再乘一遍（看到的是平方），
        // 深色玻璃压在半透明的背景上才和图标看着一起走（2026-12-12 我说搜索框没和启动台一起淡；量过，别当成多乘了一遍改掉）
        rootFader.set(p)
        setScale(scaleTransform(p))
    }

    // 打开 / 关闭时图标层从稍大一点收进来（以图标区中间为中心）：交给系统的图层动画做，
    // 动画过程中界面不用每一帧重算一遍（以前每帧都要把整屏图标重排，开关启动台会掉帧）

    /// 显示进度 p 时图标层的缩放
    private func scaleTransform(_ p: CGFloat) -> CATransform3D {
        let s = 1 + (state.appear.exitScale - 1) * (1 - p)
        guard p < 1, abs(s - 1) > 0.0001, let layer = content.layer else { return CATransform3DIdentity }
        let b = layer.bounds, a = state.geo.zoomAnchor   // 缩放中心：左上角为原点
        let ax = a.x * b.width, ay = layer.isGeometryFlipped ? a.y * b.height : b.height - a.y * b.height
        // 子图层的变换以图层的锚点为原点
        let dx = ax - layer.anchorPoint.x * b.width, dy = ay - layer.anchorPoint.y * b.height
        var t = CATransform3DMakeTranslation(dx, dy, 0)
        t = CATransform3DScale(t, s, s, 1)
        return CATransform3DTranslate(t, -dx, -dy, 0)
    }

    private func setScale(_ t: CATransform3D) {
        guard let layer = content.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = t
        CATransaction.commit()
    }

    /// 从现在看到的缩放动画到 to
    private func animateScale(to: CATransform3D, _ anim: CABasicAnimation) {
        guard let layer = content.layer else { return }
        // 动画还在跑才读看到的样子；没在跑时用设好的大小（这一轮刚改的还没画到屏幕上，看到的样子是上一次关掉时的）
        let running = layer.animation(forKey: "appearScale") != nil
        let from = running ? (layer.presentation()?.sublayerTransform ?? layer.sublayerTransform) : layer.sublayerTransform
        layer.removeAnimation(forKey: "appearScale")
        setScale(to)
        guard !CATransform3DEqualToTransform(from, to) else { return }
        anim.keyPath = "sublayerTransform"
        anim.fromValue = NSValue(caTransform3D: from)
        anim.toValue = NSValue(caTransform3D: to)
        anim.preferredFrameRateRange = Refresh.range(win.screen)   // 按显示器最高刷新率跑
        layer.add(anim, forKey: "appearScale")
    }

    /// 单独淡一层（交给 Siri AI 时的图标网格、背景玻璃），用系统「平滑」弹簧，按显示器最高刷新率跑
    private func fadeLayer(_ v: NSView, to value: Float, spring d: Double) {
        guard let layer = v.layer else { return }
        let a = CASpringAnimation(perceptualDuration: d, bounce: 0)
        a.duration = a.settlingDuration
        a.keyPath = "opacity"
        a.fromValue = (layer.presentation() ?? layer).opacity
        a.toValue = value
        a.preferredFrameRateRange = Refresh.range(win.screen)
        layer.opacity = value
        layer.add(a, forKey: "handoff")
    }
    /// 交给 Siri AI 的过渡结束（或者半路又打开了启动台）：淡掉的几层马上恢复原样。
    /// animated：半路又在同一块屏幕打开，图标、背景玻璃、页码点从淡到的地方接着出来（0.22 秒，和淡出去一样快）；
    /// 搜索框的玻璃没跟着淡，不动（以前整屏透明度乘上图标剩的那点，搜索框一下子闪没再出来）；
    /// 里面的字已经藏掉的，跟着图标一起渐渐出来：一下子出来会和还没收完的 Siri AI 输入条那行字叠着
    private func endHandoff(animated: Bool = false) {
        handoffGen += 1
        for v in [gridBox, backdrop] {
            guard let v else { continue }
            if animated {
                fadeLayer(v, to: 1, spring: 0.22)
            } else {
                v.layer?.removeAnimation(forKey: "handoff")
                v.layer?.opacity = 1
            }
        }
        if state.handoff || state.handoffText {
            if animated {
                withAnimation(.smooth(duration: 0.22)) { state.handoff = false; state.handoffText = false }
            } else {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { state.handoff = false; state.handoffText = false }
            }
        }
        state.searchField?.alphaValue = 1   // 这一层马上放开：字露多少只看 handoffText 那一层（Views.swift 的 SearchBox）
    }

    /// 停在现在看到的样子上（动画进行到一半被打断时用），接下来的动画从这里接着走
    private func freezeAlpha() {
        progressPacer.stop()   // 手指跟随停在现在的样子，接下来交给动画
        if let layer = content.layer {
            // 缩放动画还在跑：停在看到的大小。没在跑就留着设好的大小：打开时这一轮刚设的起点（1.05）还没画到屏幕上，
            // 读看到的样子会拿到上一次关掉时的（开 App 关掉的是 1.12、交给 Siri AI 的是 1），打开时放大的幅度就忽大忽小
            if layer.animation(forKey: "appearScale") != nil {
                let scale = (layer.presentation() ?? layer).sublayerTransform
                layer.removeAllAnimations()
                setScale(scale)
            } else {
                layer.removeAllAnimations()
            }
        }
        rootFader.stop()   // 整屏透明度停在现在的样子
    }

    /// 完成显示：从当前进度顺滑地走到完全显示
    private func commitShow() {
        interactive = nil
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }   // 手势打开时一开始就切到前台了：不再问系统一遍（一次几毫秒，正赶在松手接动画那一下）
        win.makeKeyAndOrderFront(nil)
        orderGlass()
        revealBars()   // 键盘、点图标打开：和启动台一起出来；手势打开：松手确定打开时还没出来的这时出来
        focusForMode()
        // 手势、开机这类不是直接点到它的情况，系统可能不让它切到前台：没切过去就强制切，
        // 保证按键都到启动台这里（否则 Esc、方向键会落到别的 App 上「哒」一声）
        ensureFront(tries: 6)
        freezeAlpha()
        let remain = 1 - rootFader.current   // 按现在看到的样子算还差多少（关到一半又打开时也准）
        rootFader.fade(to: 1, spring: 0.08 + 0.1 * Double(remain))   // 整个启动台一条曲线一起淡入，短一点，少透出后面的桌面
        state.appear.progress = 1
        let spring = CASpringAnimation(perceptualDuration: 0.22 + 0.1 * Double(remain), bounce: 0.14)
        spring.duration = spring.settlingDuration
        animateScale(to: CATransform3DIdentity, spring)
        badgeTimer?.invalidate()
        badgeTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.state.refreshBadges() }
    }

    private func ensureFront(tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self, self.visible else { return }
            if NSApp.isActive && self.win.isKeyWindow { return }
            if !NSApp.isActive {
                NSApp.activate(ignoringOtherApps: true)
                Switcher.forceFront(ProcessInfo.processInfo.processIdentifier)
            }
            self.win.makeKeyAndOrderFront(nil)
            self.orderGlass()
            self.focusForMode()
            if tries > 1 { self.ensureFront(tries: tries - 1) }
        }
    }

    /// siri：切到 Siri AI（启动台原地淡掉，Siri AI 用它自己的动画出来）
    enum HideStyle: Equatable { case dismiss, launch, instant, siri }

    func hide(animated: Bool = true, deactivate: Bool = true) {
        hide(animated ? .dismiss : .instant, deactivate: deactivate)
    }

    func hide(_ style: HideStyle, deactivate: Bool = true) {
        guard visible else { return }
        if style == .launch { LaunchFollow.arm(win.screen) }   // 接下来新打开的 App：窗口跟到启动台这块屏幕上
        closePreview(refocus: false)
        visible = false
        // 开着时新拷的，等收起来以后再排到最前面（和点了一条拷走时一样晚 0.5 秒，免得收的那一下看到列表跳）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if self?.visible == false { ClipboardHistory.shared.holding = false }
        }
        interactive = nil
        stopScrollWatch()
        pullArmed = false
        coolSiri()
        hiddenAt = Date()
        longPressTimer?.invalidate()
        badgeTimer?.invalidate()
        press = nil
        editByOption = false
        state.pressedID = nil
        state.finishRename()
        state.cancelDrag()
        // 键盘从搜索框上拿下来：输入法拼到一半的字、候选窗跟着收掉。
        // 交给 Siri AI 的输入条时先不拿：一拿下来「Search or Ask」那几个字马上从灰变白、光标没了，Siri AI 出来前闪一下（2026-12-11 录屏）；
        // 留着就和 Siri AI 的输入条一个样子（灰字、同一个位置的光标），等它盖上来、启动台收好再拿。
        // 出来的是老的聚焦搜索（Siri AI 用不了）时也留着：搜索框跟着启动台淡掉，淡的时候字不变色
        let toBar = style == .siri && handoffBar
        let seamless = toBar && barIsSiri && !SystemLook.reduceTransparency   // Siri AI 的输入条原地盖上来接替搜索框
        let keepField = seamless || (toBar && !barIsSiri)
        let finish = { [weak self] in
            guard let self, !self.visible else { return }
            if keepField { self.win.makeFirstResponder(nil) }
            self.park()
            self.state.afterHide()
            self.dockReserve = false
        }
        if keepField {
            (state.searchField?.currentEditor() as? NSTextView)?.inputContext?.discardMarkedText()
        } else {
            win.makeFirstResponder(nil)
        }
        // 普通的关（按键、点空白、张开手势、点开 App）：先让退场动画开始，再收程序坞、还焦点。
        // 动画交给系统的渲染进程跑，主线程忙也不停；还焦点要等系统回话、有时要几十毫秒，以前动画排在它后面，松手的地方会停两三帧。
        // 拿下键盘排在动画前面：搜索框的字变色和开始淡出要在同一帧
        let plain = style == .dismiss || style == .launch
        if plain {
            handoffBar = false
            fadeAway(launch: style == .launch, finish)
            CATransaction.flush()
        }
        restoreBars()   // 程序坞、菜单栏和启动台一起退
        // 手指都抬起来以后再还原系统的滑动手势（张开手势关的时候手指还在动）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.releaseSwipeGuardIfIdle() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.visible == false { SwipeGuard.release() }   // 保底：手指一直没抬的信号也还原
        }
        // 键盘焦点马上还给原来的 App，不用等动画
        if deactivate, settingsWindow?.isVisible != true { returnFocus() }
        if plain { return }
        if style == .instant { finish(); return }
        if seamless {
            // 交给 Siri AI 的输入条：图标、背景玻璃、页码点先淡掉，搜索框留在原地不动（它和 Siri AI 的输入条一样大、位置一样）；
            // Siri AI 的输入条用它自己的动画盖上来的那一刻，搜索框才在它下面淡掉，看着像搜索框变成了 Siri AI，中间没有空档。
            // 以前整个启动台 0.2 秒就淡完，Siri AI 要 0.3～0.4 秒才出来，中间空一下（2026-12-01 录屏）
            handoffBar = false
            state.appear.progress = 0
            freezeAlpha()
            win.ignoresMouseEvents = true
            // 退得干脆一点（2026-12-02 我说激活要迅速）：图标、背景玻璃、页码点一条曲线 0.22 秒一起淡
            // （2026-12-12 统一，以前图标 0.18、背景玻璃 0.26、页码点 0.3 秒各走各的；页码点的时长在 Views.swift 的 DotsLayer 最后）
            withAnimation(.smooth(duration: 0.22)) { state.handoff = true }
            fadeLayer(gridBox, to: 0, spring: 0.22)
            fadeLayer(backdrop, to: 0, spring: 0.22)
            handoffGen += 1
            let gen = handoffGen, start = Date()
            var giveUp = false   // Siri AI 迟迟没来，搜索框已经在慢慢淡了
            // 只淡两个窗口，搜索框那层不再乘一遍：看到的是整屏透明度，不是平方
            func fadeOut(_ d: Double) {
                rootFader.fade(to: 0, spring: d, except: overlay) { [weak self] in
                    guard let self, gen == self.handoffGen, !self.visible else { return }
                    finish()
                    self.endHandoff()
                }
            }
            func wait() {
                DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.004) { [weak self] in
                    let up = SiriAI.shown
                    DispatchQueue.main.async {
                        guard let self, gen == self.handoffGen, !self.visible else { return }
                        if !up {
                            // Siri AI 一般 0.2 秒左右就出来（量过 0.17～0.2 秒）。过了 0.3 秒还没来，多半是叫不起来了（系统的 Siri AI 卡住）：
                            // 搜索框不原地干等，跟在图标后面顺着系统平滑曲线慢慢淡掉。
                            // 淡的半路它来了，照下面一样接上；一直没来，淡完就收好
                            let waited = Date().timeIntervalSince(start)
                            if !giveUp && waited >= 0.3 {
                                giveUp = true
                                fadeOut(0.35)
                            }
                            if waited < 0.9 { wait() }
                            return
                        }
                        // Siri AI 的输入条出场时比搜索框大一圈、往下落一点再缩回，玻璃也是慢慢变实（它自己的动画）：
                        // 它一出来，搜索框里的字和光标马上藏掉（不然两行字错开叠着），玻璃再淡 0.14 秒垫在它下面（不然它半透明那几帧发亮）
                        var t = Transaction()
                        t.disablesAnimations = true
                        withTransaction(t) { self.state.handoffText = true }
                        self.state.searchField?.alphaValue = 0   // 字和光标这一帧就藏，不等 SwiftUI 下一轮
                        CATransaction.flush()
                        fadeOut(0.14)   // 正在慢慢淡的：从现在看到的样子接着淡完
                    }
                }
            }
            wait()
            return
        }
        handoffBar = false
        if style == .siri {
            state.appear.progress = 0
            freezeAlpha()
            if toBar && !barIsSiri {
                // Siri AI 用不了（比如系统是中文），⌘空格 出来的是老的聚焦搜索：样子、位置都和搜索框接不上，搜索框不等它，
                // 和图标一起走（2026-12-12 我说搜索框比启动台走得晚）。不挪不缩，整个启动台 0.22 秒一起淡掉（和交给 Siri AI 时一样快）
                win.ignoresMouseEvents = true
                rootFader.fade(to: 0, spring: 0.22, completion: finish)
                return
            }
            // 切到 Siri AI：启动台不挪不缩，用系统平滑曲线整个一起淡掉（0.4 秒），按显示器最高刷新率跑。
            // Siri AI 一般按下 0.25～0.35 秒出来（它 23 层，在启动台 19 层上面），正好在淡到一半时盖上来，两边叠着过渡
            rootFader.fade(to: 0, spring: 0.4, completion: finish)
        }
    }

    /// 普通的退场：整个启动台一起淡掉、图标往外放大一点。launch = 点开了 App（放得大一点、慢一点）
    private func fadeAway(launch: Bool, _ finish: @escaping () -> Void) {
        freezeAlpha()   // 正在出来的半路上就关：从现在的样子接着退，不先跳满
        let p = Double(max(0.2, rootFader.current))   // 还剩多少就退多久（刚打开一半就关的，退得也快）
        let dur = (launch ? 0.22 : 0.16) * p
        // 手势接手过、图标已经放得比这还大的：从现在的大小接着往外（最多停在那儿），不往回缩
        let zoomed = content.layer?.sublayerTransform.m11 ?? 1
        state.appear.exitScale = SystemLook.reduceMotion ? 1 : max(launch ? 1.12 : 1.05, zoomed)
        state.appear.progress = 0
        let out = CABasicAnimation()
        out.duration = dur
        out.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.9, 0.6)
        animateScale(to: scaleTransform(0), out)
        rootFader.fade(to: 0, duration: dur, timing: CAMediaTimingFunction(name: .easeIn), completion: finish)   // 整个启动台一起退
    }

    /// 启动台已经关了、手指也都离开触控板：还原系统的三指 / 四指滑动（手指还在就过一会儿再看）
    private func releaseSwipeGuardIfIdle() {
        guard !visible, SwipeGuard.isOn(.open) else { return }
        if PinchGesture.fingersDown {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.releaseSwipeGuardIfIdle() }
        } else {
            SwipeGuard.release()
        }
    }

    /// 关掉启动台后把键盘焦点还回去：原来的 App 不在当前这个桌面（比如在全屏的 UU 那边）就交给当前桌面最上面的 App，不把人拽走
    private func returnFocus(preferPrevious: Bool = true) {
        guard NSApp.isActive else { return }
        // 是从 Siri AI 对话页面切过来的：它还浮着就把键盘还给它（问它是不是对话页面要几毫秒，放后台）；已经关了就回到它之前那个 App
        if preferPrevious && cameFromSiriChat {
            cameFromSiriChat = false
            DispatchQueue.global(qos: .userInteractive).async { [weak self] in
                let chat = SiriAI.shown && SiriAI.chatting
                DispatchQueue.main.async {
                    guard let self, !self.visible, NSApp.isActive else { return }
                    if chat { SiriAI.focusChat() } else { self.returnFocus() }
                }
            }
            return
        }
        let me = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let onScreen = list.compactMap { w -> pid_t? in
            guard (w[kCGWindowLayer as String] as? Int) == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat], (b["Width"] ?? 0) >= 100, (b["Height"] ?? 0) >= 50 else { return nil }
            return pid
        }
        if preferPrevious, let p = previousApp, !p.isTerminated, onScreen.contains(p.processIdentifier), p.activate(options: []) { return }
        if let pid = onScreen.first, let app = NSRunningApplication(processIdentifier: pid), app.activate(options: []) { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate(options: [])
    }

    // MARK: 触控板手势（整段跟手：手指不抬起来就能随意进退，松手才决定）

    private var gestureUsed = false      // 这一下手势已经用掉了（显示桌面这种一下子的动作）
    private var desktopShownAt: Date?    // 用张开手势显示了桌面；再捏合就把窗口收回来
    private var siriUpThisGesture: Bool? // 这一下张开开始时 Siri AI 是不是浮着（只查一次）
    private var gestureBars: Bool?       // 这一下手势里程序坞 / 菜单栏已经叫出来（true）还是叫回去（false）了；刚开始是 nil
    private var gestureBase: CGFloat = 0 // 这一下手势开始时启动台已经露出来多少（开关的动画走到半路被手指接手），从这里接着走，不跳

    /// 手势接手：从启动台现在露出来的样子起步（开关的动画走到半路被手指接手时，透明度、图标缩放都接着走、不跳）。
    /// 先 freezeAlpha（或 beginShow 里停好）再叫
    private func takeOver() {
        gestureBase = rootFader.current
        guard !SystemLook.reduceMotion, gestureBase > 0.02, gestureBase < 0.98, let layer = content.layer else { return }
        // 缩放也接上：让 scaleTransform(gestureBase) 正好是停住时的大小，往开的方向收到 1，往关的方向放到 exitScale
        let s0 = layer.sublayerTransform.m11
        state.appear.exitScale = min(1.12, max(1, 1 + (s0 - 1) / (1 - gestureBase)))
    }

    /// 手指走了 v（捏合为正、张开为负）时启动台该露出多少：从 gestureBase 起步，往开的方向到 1，往关的方向到 0，中途反悔两头都能走
    private func gestureProgress(_ v: CGFloat) -> CGFloat {
        v >= 0 ? gestureBase + (1 - gestureBase) * min(1, v) : gestureBase * max(0, 1 + v)
    }

    private func gestureUpdate(_ v: CGFloat) {
        // 正在截图（框选、编辑）：这一下手势整段不管，不开启动台（截图是前台的事，还没做完）
        if interactive == nil && Shot.shared.isBusy {
            gestureUsed = true   // 抬手后才重新判断
            return
        }
        // 鼠标在远程 / 虚拟机全屏的画面里（前台是它）：这一下手势整段不管，这边不开启动台、不放程序坞。
        // 鼠标移到别的屏幕、滑到别的桌面就照常开（鼠标在哪就归哪）；窗口模式下手势一直照常
        if interactive == nil && !visible && !gestureUsed && KeyTap.shared.inRemote {
            gestureUsed = true   // 抬手后才重新判断
            return
        }
        if interactive == nil {
            if gestureUsed { return }
            if !visible {
                if v < 0 { coolGlass() }   // 是张开不是捏合：预热着的背景玻璃收走
                // Siri AI / Siri 浮在桌面上时张开：和关启动台一样把它收起来，不去显示桌面（每一下手势只看一次它在不在）
                if v < -0.08 {
                    if siriUpThisGesture == nil { siriUpThisGesture = SiriAI.isUp }
                    if siriUpThisGesture == true {
                        gestureUsed = true
                        SwipeGuard.engage(.pinch)
                        closeSiri()
                        return
                    }
                }
                if v > 0.04 {
                    SwipeGuard.engage(.pinch)   // 这一下归启动台：抬手前系统的四指左右滑、上下滑都先关掉，不会中途切屏幕
                    if let t = desktopShownAt, Date().timeIntervalSince(t) < 120 {
                        // 刚显示过桌面：和系统一样，捏合是把窗口收回来
                        gestureUsed = true
                        desktopShownAt = nil
                        Switcher.dock("com.apple.showdesktop.awake")
                        return
                    }
                    interactive = .showing
                    gestureBars = nil
                    beginShow()
                    takeOver()   // 正在关的半路上又捏：beginShow 停在了现在的样子，从这里接着出来
                } else if v < -0.15 {
                    // 没打开时张开：显示桌面（和系统一样）
                    gestureUsed = true
                    SwipeGuard.engage(.pinch)
                    desktopShownAt = Date()
                    Switcher.dock("com.apple.showdesktop.awake")
                    return
                } else {
                    return
                }
            } else if v < -0.04 && state.draggingID == nil {
                SwipeGuard.engage(.pinch)
                interactive = .hiding
                gestureBars = nil
                state.appear.exitScale = SystemLook.reduceMotion ? 1 : 1.05
                freezeAlpha()   // 还在淡入的半路上就张开：停在现在的样子，从这里接着退
                takeOver()
            } else {
                return
            }
        }
        switch interactive {
        case .showing, .hiding: setProgress(gestureProgress(v), paced: true)
        case nil: return
        }
        // 程序坞、菜单栏的滑出动画系统自己控制，没法跟着手指一点点走：等图标基本看清了（拉到 85%）再出来，
        // 退到 55% 以下再收回去（留一段余量，免得在中间来回跳）
        if dockReserve || settings.data.showMenuBar {
            // 只在跨过门槛的那一下去叫：以前手指每动一下（一秒 125 次）都叫一遍，每一遍都要问一次系统设置，白占主线程
            let p = state.appear.progress
            let want: Bool? = p > 0.85 ? true : (p < 0.55 ? false : nil)
            if let want, want != gestureBars {
                gestureBars = want
                if want { revealBars() } else { restoreBars() }
            }
        }
    }

    private func gestureEnd(_ v: CGFloat, _ vel: CGFloat) {
        gestureUsed = false
        siriUpThisGesture = nil
        releasePinchGuardWhenLifted()
        // 过时的松手（主线程卡住时手指抬起来了，PinchGesture 发的是 (0, 0)）：当作没捏够，回到这一下手势之前的样子。
        // 接手开关动画时起点不在两头，光看 (0, 0) 算出来的进度会定错
        let stale = v == 0 && vel == 0
        switch interactive {
        case .showing:
            let p = gestureProgress(v)   // 按看到的样子定（接手正在关的动画时起点不是 0）
            if !stale && (vel > 1.2 || (p > 0.33 && vel > -0.8)) { commitShow() } else { cancelShow() }
        case .hiding:
            let p = 1 - gestureProgress(v)   // 退了多少（接手正在开的动画时起点不是 1）
            interactive = nil
            if !stale && (vel < -1.2 || (p > 0.3 && vel < 0.8)) { hide(.dismiss) } else { commitShow() }
        case nil:
            break
        }
    }

    /// 捏合 / 张开这一下结束：手指全部离开触控板后，系统的四指 / 五指滑动才还原（下一次滑动照常切屏幕）
    private func releasePinchGuardWhenLifted(_ tries: Int = 0) {
        guard SwipeGuard.isOn(.pinch) else { return }
        if PinchGesture.fingersDown && tries < 70 {   // 手指一直不抬最多等 10 秒
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.releasePinchGuardWhenLifted(tries + 1) }
        } else {
            SwipeGuard.release(.pinch)
        }
    }

    // MARK: 四指及以上的滑动归系统的窗口管理（启动台+ 只管两指翻页，三指完全交给系统）

    private var swipeAwayAt: Date?   // 启动台开着时左右滑走了，等系统切过去

    /// 启动台开着时四指（及以上）整体滑：左右是系统在切桌面、切全屏 App（系统的左右滑一直开着），启动台收起让开；
    /// 上下滑系统的这时临时关着（防张开手指误开），照用户的系统设置替它打开调度中心 / App 窗口
    private func systemSwipe(_ dir: PinchGesture.SwipeDir, _ fingers: Int) {
        guard visible, interactive == nil, state.draggingID == nil, fingers >= 4 else { return }
        let dock = { (k: String, def: Bool) in (CFPreferencesCopyAppValue(k as CFString, "com.apple.dock" as CFString) as? Bool) ?? def }
        switch dir {
        case .left, .right:
            guard SwipeGuard.value("TrackpadFourFingerHorizSwipeGesture") == 2 else { return }
            let t = Date()
            swipeAwayAt = t
            hide(.dismiss, deactivate: false)   // 焦点等切过去以后给那边的 App，现在还回原来的会把桌面拽回去
            // 已经是最左 / 最右，没切走：焦点还给原来的 App
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.swipeAwayAt == t, !self.visible else { return }
                self.swipeAwayAt = nil
                self.returnFocus()
            }
        case .up, .down:
            guard SwipeGuard.value("TrackpadFourFingerVertSwipeGesture") != 0 else { return }
            if dir == .up {
                guard dock("showMissionControlGestureEnabled", true) else { return }
                hide(.instant)
                Switcher.dock("com.apple.expose.awake")          // 调度中心
            } else {
                guard dock("showAppExposeGestureEnabled", false) else { return }
                hide(.instant)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {   // 等原来的 App 回到前台，看的是它的窗口
                    Switcher.dock("com.apple.expose.front.awake")   // App 窗口（App Exposé）
                }
            }
        }
    }

    /// 切了桌面 / 全屏 App：启动台开着就收起（它在每个桌面都显示，不收会盖在新桌面上），焦点给新桌面上的 App
    private func spaceChanged() {
        let away = swipeAwayAt != nil
        swipeAwayAt = nil
        if visible {
            // 用手势滑过去的，或者开着有一会儿了（键盘切桌面这类）；刚打开那一下系统顺带切的不算
            guard away || PinchGesture.recentMultiFinger || Date().timeIntervalSince(shownAt) > 1 else { return }
            hide(.instant, deactivate: false)
        } else if !away {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.returnFocus(preferPrevious: false) }
    }

    /// 捏了一点又松开：缩回去，不打开
    private func cancelShow() {
        interactive = nil
        hide(.dismiss)   // 捏的时候已经到前台了：不打开就把焦点还给原来的 App
    }

    // MARK: 事件

    private func point(_ e: NSEvent) -> CGPoint {
        CGPoint(x: e.locationInWindow.x, y: win.frame.height - e.locationInWindow.y)
    }

    /// 上面的监听里，handle 返回 nil 时事件其实还会接着传下去（现在的手感都是照这样调的，不改）；
    /// 个别真的不能再传的键（粘贴文件的 ⌘V：传下去文件名会贴进搜索框）设一下这个
    private var eatKey = false
    private var keyCount = 0      // 启动台开着时一共按了几下键
    private var pasteReading = 0  // 后台正在读剪贴板的有几次
    /// 启动台里 ⌘V。剪贴板放后台读：远程控制同步过来的内容，对方迟迟不给，会把读的人卡住两分钟，在主线程读就是整个卡死。
    /// 读好时启动台关了、又按了别的键、又拷了别的、等了 5 秒以上：不贴了
    private func pasteKey() {
        guard pasteReading < 4 else { return }
        pasteReading += 1
        let files = state.pasteWantsFiles, opened = shownAt, keys = keyCount, began = Date()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let raw = PastedFiles.fetch(files: files)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pasteReading -= 1
                guard self.visible, self.shownAt == opened, self.keyCount == keys, self.state.draggingID == nil, !self.state.renaming,
                      Date().timeIntervalSince(began) < 5, NSPasteboard.general.changeCount == raw.stamp else { return }
                if let p = raw.files {   // 文件、图片：列出来挑一个 AI 打开
                    self.state.pasteForAI(p)
                    self.closePreview(refocus: false)
                    self.enterSearch()
                } else if raw.text?.isEmpty == false {   // 文字：贴进搜索框
                    self.enterSearch()
                    if let tv = self.state.searchField?.currentEditor() as? NSTextView { PastedFiles.paste(raw, into: tv) }
                }
            }
        }
    }
    private func handle(_ e: NSEvent) -> NSEvent? {
        guard visible else { return e }
        let mine = e.window === win
        switch e.type {
        case .keyDown:
            // 窗口还没完全拿到焦点时，按键可能不带窗口：也算启动台的，免得落空响提示音。
            // 落到预览窗口上的也算启动台的（回车打开、空格 / Esc 关预览、方向键换）
            guard e.window === win || e.window is QLPreviewPanel || (e.window == nil && settingsWindow?.isKeyWindow != true) else { return e }
            keyCount += 1
            let r = keyDown(e)
            if r == nil, [49, 36, 76].contains(e.keyCode) { win.dropInput() }   // 空格、回车被启动台用掉了：别让输入法再补进搜索框
            return r
        case .flagsChanged:
            if mine || NSApp.keyWindow === win { flagsChanged(e) }
            return e
        case .scrollWheel:
            guard mine else { return e }
            scroll(e)
            return nil
        case .leftMouseDown:
            // 点进了预览里：让它留着键盘，好选字、拷贝。键盘平时在启动台上，预览没拿着键盘时第一下只会把它叫到前面、拖了也选不中字；
            // 这一下先把键盘交给预览，同一下拖动就能选（和访达一样：访达的预览一打开就拿着键盘）
            if let p = e.window as? QLPreviewPanel {
                previewTouched = true
                if !p.isKeyWindow { p.makeKey() }
            }
            guard mine else { return e }
            previewTouched = false
            press = nil
            let r = mouseDown(e)
            // 触控屏上的手指（系统把手指点按当成鼠标送来，带着「触摸」的标记）。触控板按下去的点按也带这个标记：
            // 按下时触控板上有手指就是触控板，照访达的规矩（按下拖 = 拉选框），不当触控屏。iPad 扩展屏上的手指是 finger 那边直接送来的
            press?.touch = fingerFeeding || (e.subtype == .touch && !PinchGesture.fingersDown)
            return r
        case .leftMouseDragged:
            if e.window is QLPreviewPanel { return e }   // 在预览里拖着选字：一律交给预览
            guard state.draggingID != nil || press != nil else { return e }
            if e.window === win { mouseDragged(point(e), e) }
            return nil
        case .leftMouseUp:
            if e.window is QLPreviewPanel { return e }
            guard state.draggingID != nil || press != nil else { return e }
            mouseUp(e.window === win ? point(e) : .zero)
            return nil
        case .rightMouseDown:
            guard e.window === win else { return e }
            rightClick(point(e), e)
            return nil
        case .mouseMoved:
            // 搜索列表、最近拷贝：鼠标移到哪条就选哪条。预览开着时不跟（和访达一样只认 ↑↓；不然鼠标在预览上动，底下的列表跟着换）
            if e.window === win, state.searching, !previewOpen, let i = state.askHit(point(e)) {
                if i != state.askPick { state.askPick = i }   // 鼠标在右边的 AI 列表上：移到哪个选哪个
            } else if e.window === win, state.searching, !previewOpen, let i = state.spotHit(point(e)) {
                if state.pasted != nil { state.pastePick(); return e }   // 粘贴的文件：指着左边那一行就是用默认的
                if i != state.spotSelected || state.askPick != nil {
                    state.askPick = nil
                    state.spotSelected = i
                }
                if !state.spotPointed { state.spotPointed = true }   // 鼠标指过：指着文件按空格 = 预览它
            } else if e.window === win, state.clipOpen, !state.searching, !previewOpen, state.clipSub != nil {
                if let i = state.clipSubHit(point(e)), i != state.clipSubSelected { state.clipSubSelected = i }   // 拆开了：右边的文件移到哪个选哪个，左边的不跟
            } else if e.window === win, state.clipOpen, !state.searching, !previewOpen, let i = state.clipHit(point(e)), i != state.clipSelected {
                state.clipSelected = i
            }
            return e
        default:
            return e
        }
    }

    private func mouseDown(_ e: NSEvent) -> NSEvent? {
        let p = point(e), s = state
        s.finishLanding()   // 图标还在落位的动画里：马上落好，这一下照常处理
        if s.renaming {
            if s.folderGeo.title.contains(p) { return e }
            s.finishRename()
            return nil
        }
        if s.openFolderID != nil {
            let fg = s.folderGeo
            if fg.title.contains(p) { s.startRename(); return nil }
            if fg.panel.contains(p) {
                if let d = s.folderDotHit(p) { s.goToFolderPage(d); return nil }
                if let id = s.folderBadgeHit(p) { press = Press(point: p, hit: .badge(id)); return nil }
                if let h = s.folderHit(p) {
                    if pickClick(h, p, e) { return nil }
                    press = Press(point: p, hit: h); setPressed(h); armLongPress(); return nil
                }
                var pr = Press(point: p, hit: .folderEmpty)
                pr.mode = pickMode(e)
                press = pr
                return nil
            }
            press = Press(point: p, hit: .outside)
            return nil
        }
        if s.geo.searchRect.contains(p) {
            if !s.searchActive { enterSearch() }
            return e
        }
        if s.clipOpen && !s.searching {
            // 双击「→ 拆开」「← 收起」：第二下不算（列表已经挪开了，第二下会点到挪过来的东西上）
            if e.clickCount < 2 { clipToggleClick = false } else if clipToggleClick { return nil }
            let lay = s.clipLayout
            // 拆开了：点右边的文件只拷这一个（松手时）；预览开着时单击只换预览，双击才拷贝
            if s.clipSub != nil, lay.sub.contains(p) {
                if !s.clipSubCovered, let i = s.clipSubHit(p) {   // 被预览盖着（列表没画出来）时不认，免得点到看不见的文件
                    s.clipSubSelected = i
                    if previewOpen && e.clickCount < 2 { previewFollow() } else { press = Press(point: p, hit: .clipFile(i)) }
                }
                return nil
            }
            // 最近拷贝打开时：点某一条就拷贝它，点外面就收起；预览开着时单击只换预览（和访达一样），双击才拷贝
            if lay.panel.contains(p) && !lay.subCovers {
                if e.clickCount < 2, s.clipToggleHit(p) {   // 选中那条右边的「→ 拆开」；拆开时点左边拆开的那条 = 收起。只认单击：双击的第二下照常拷贝
                    clipToggleClick = true
                    if s.clipSub != nil { clipUnsplit() } else { clipSplit() }
                    return nil
                }
                if let i = s.clipHit(p) {
                    if s.clipSub != nil && previewOpen && e.clickCount < 2 {
                        // 拆开着、预览开着时单击左边别的条目：收起右边的文件列表，预览换成这一条（和没拆开时单击换预览一样）；列表留在左边给预览让地方
                        withAnimation(.smooth(duration: 0.22)) { s.clipSub = nil }
                        s.clipSubCovered = false
                        s.clipSelected = i
                        previewFollow()
                    } else {
                        // 拆开着单击左边别的条目也是拷它：按下时先不收起（松手时还要照按下时的位置认是哪条），拷完启动台本来就关了
                        s.clipSelected = i
                        if previewOpen && e.clickCount < 2 { previewFollow() } else { press = Press(point: p, hit: .clipRow(i)) }
                    }
                }
            } else if s.openedForClips {
                press = Press(point: p, hit: .outside)   // 快捷键开的：整个关掉（松手时）
            } else {
                s.closeClips()
            }
            return nil
        }
        if s.searching {
            // 搜索列表打开时：点某一条就打开它，点列表外面就清掉搜索
            if let ask = s.askLayout, ask.panel.contains(p) {   // 右边的 AI 列表：点哪个用哪个问（松手时）
                if let i = s.askHit(p) { s.askPick = i; press = Press(point: p, hit: .askRow(i)) }
                return nil
            }
            if s.spotLayout.panel.contains(p) {
                if let i = s.spotHit(p) {
                    if s.pasted == nil { s.askPick = nil }
                    s.spotSelected = i
                    if previewOpen && e.clickCount < 2 { s.spotKeyed = true; previewFollow() }   // 预览开着：单击只换预览（和访达一样），双击才打开
                    else { press = Press(point: p, hit: .spotRow(i)) }
                }
            } else {
                closePreview()
                s.query = ""
                s.pasted = nil
            }
            return nil
        }
        if s.openedForClips { press = Press(point: p, hit: .outside); return nil }   // 快捷键开的最近拷贝没有图标：点空白处整个关掉，不去点看不见的图标
        if let d = s.dotHit(p) { s.goToPage(d); return nil }
        if let id = s.badgeHit(p) { press = Press(point: p, hit: .badge(id)); return nil }
        if let h = s.itemHit(p) {
            if pickClick(h, p, e) { return nil }
            press = Press(point: p, hit: h); setPressed(h); armLongPress(); return nil
        }
        var pr = Press(point: p, hit: .empty)
        pr.mode = pickMode(e)
        press = pr
        return nil
    }

    /// 按着 ⌘ 点 = 反选（选上 / 取消），按着 ⇧ 点 = 加选，直接点 = 平常的点
    private func pickMode(_ e: NSEvent) -> PickMode {
        let f = e.modifierFlags
        return f.contains(.command) ? .toggle : f.contains(.shift) ? .add : .replace
    }

    /// ⌘ / ⇧ 点图标：只选上或取消，松手不打开；接着拖就是选中的一起拖
    private func pickClick(_ h: Hit, _ p: CGPoint, _ e: NSEvent) -> Bool {
        let m = pickMode(e)
        guard m != .replace else { return false }
        let id: String
        switch h {
        case .item(_, _, let it): id = it.id
        case .folderItem(_, _, let a): id = a
        default: return false
        }
        if m == .toggle { state.togglePick(id) } else { state.addPick(id) }
        var pr = Press(point: p, hit: h)
        pr.toggled = true
        press = pr
        return true
    }

    /// 拖的是选中的之一：选中的一起拖（返回其他几个）；拖的没选中：只拖它，原来选中的取消（和访达一样）
    private func dragGroup(for id: String, toggled: Bool) -> [Item] {
        let s = state
        if s.picked.contains(id) { return s.picked.count > 1 ? s.pickedItems().filter { $0.id != id } : [] }
        if !toggled { s.clearPicks() }
        return []
    }

    private func setPressed(_ h: Hit) {
        switch h {
        case .item(_, _, let item): state.pressedID = item.id
        case .folderItem(_, _, let id): state.pressedID = id
        default: state.pressedID = nil
        }
    }

    // MARK: 手指（iPad 扩展屏、触控屏）

    private var fingerID: NSObjectProtocol?      // 正按着的那根手指（只认第一根）
    private var fingerAt = NSPoint.zero          // 它上一次在窗口里的位置
    private var fingerTap: (at: TimeInterval, p: NSPoint, n: Int) = (0, .zero, 0)   // 上一下点在哪、连着第几下（认双击）
    private var fingerFeeding = false            // 正在把手指当成鼠标交给 handle
    private var fingerLog = false                // 测试用：手指的按下、抬起记进日志

    /// FingerRecognizer 送来的手指消息。同一条消息会从好几处送来（窗口底下那层、每层 SwiftUI 界面各接了一个），按手指的状态只认一次
    fileprivate func finger(_ e: NSEvent, in view: NSView?) {
        guard let base = win.contentView else { return }
        var ts = view.map { e.touches(matching: .any, in: $0) } ?? []
        if ts.isEmpty { ts = e.touches(matching: .any, in: nil) }
        let direct = ts.filter { $0.type == .direct }
        func pos(_ t: NSTouch) -> NSPoint { base.convert(t.location(in: base), to: nil) }
        if let id = fingerID {
            guard let t = direct.first(where: { $0.identity.isEqual(id) }) else { return }
            let p = pos(t)
            switch t.phase {
            case .moved:
                guard p != fingerAt else { return }
                fingerAt = p
                feedFinger(.leftMouseDragged, p, e.timestamp)
            case .ended:
                fingerID = nil
                fingerTap.at = e.timestamp
                if fingerLog { Store.log("手指：抬起 (\(Int(p.x)),\(Int(p.y)))") }
                feedFinger(.leftMouseUp, p, e.timestamp)
            case .cancelled:
                fingerID = nil
                if fingerLog { Store.log("手指：系统取消了这一下") }
                DispatchQueue.main.async { [weak self] in self?.fingerCancel() }
            default:
                break
            }
        } else if visible, let t = direct.first(where: { $0.phase == .began }) {
            let p = pos(t)
            let again = e.timestamp - fingerTap.at < NSEvent.doubleClickInterval && hypot(p.x - fingerTap.p.x, p.y - fingerTap.p.y) < 24
            fingerTap = (e.timestamp, p, again ? fingerTap.n + 1 : 1)
            fingerID = t.identity
            fingerAt = p
            if fingerLog { Store.log("手指：按下 (\(Int(p.x)),\(Int(p.y)))，第 \(fingerTap.n) 下，从 \(view.map { String(describing: type(of: $0)).prefix(24) } ?? "-") 送来") }
            feedFinger(.leftMouseDown, p, e.timestamp)
        }
    }

    /// 当成鼠标事件交给 handle。放到这条手指消息处理完以后再做（先后顺序不变）：点下去可能弹提示框、关掉启动台，不夹在系统派发手指的半路上做
    private func feedFinger(_ type: NSEvent.EventType, _ p: NSPoint, _ stamp: TimeInterval) {
        let n = fingerTap.n, flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        DispatchQueue.main.async { [weak self] in
            guard let self, let ev = NSEvent.mouseEvent(with: type, location: p, modifierFlags: flags, timestamp: stamp, windowNumber: self.win.windowNumber,
                                                        context: nil, eventNumber: 0, clickCount: n, pressure: type == .leftMouseUp ? 0 : 1) else { return }
            self.fingerFeeding = true
            _ = self.handle(ev)
            self.fingerFeeding = false
        }
    }

    /// 这一下不算了（系统取消的）：按着的、拖着的、翻到一半的都放回去，不打开东西
    private func fingerCancel() {
        longPressTimer?.invalidate()
        if state.draggingID != nil { state.cancelDrag() }
        if let pr = press {
            press = nil
            if pr.pulling { pullEnd(0, 0, cancelled: true) }
            else if pr.marquee { state.endMarquee() }
            else if pr.swiping { if case .folderEmpty = pr.hit { state.snapFolderPage(velocity: 0) } else { state.snapPage(velocity: 0) } }
        }
        if state.pressedID != nil { state.pressedID = nil }
    }

    private func mouseDragged(_ p: CGPoint, _ e: NSEvent) {
        if state.draggingID != nil {
            // 手指拖着的不交给程序坞：系统的拖放跟的是鼠标，手指拖过去它接不住
            if overDock(p), !fingerFeeding, dragToDock(e) { return }
            state.dragMoved(to: p)
            return
        }
        guard var pr = press else { return }
        let dx = p.x - pr.point.x, dy = p.y - pr.point.y
        let dist = hypot(dx, dy)
        // 触控屏：手指划过去就是翻页（按在图标上、空白处都一样），往下划 = 打开 Siri AI；
        // 长按图标进了排列（图标抖起来）以后再拖，才是挪图标。拉选框是鼠标的事，手指不拉
        if pr.touch, !pr.longPressed, !state.editing, !pr.swiping, !pr.pulling {
            switch pr.hit {
            case .item, .folderItem, .empty, .folderEmpty:
                guard dist > 8 else { return }
                longPressTimer?.invalidate()
                state.pressedID = nil
                let inFolder = state.openFolderID != nil
                if abs(dy) > abs(dx) * 1.3 && !inFolder && !state.searchActive {
                    pr.pulling = true
                } else {
                    pr.hit = inFolder ? .folderEmpty : .empty
                    pr.mode = .replace
                }
                press = pr
            default:
                break
            }
        }
        if pr.pulling {
            // 和触控板双指下拉同一套：一拉够马上切到 Siri AI，不等手指离开屏幕
            pr.velY.add(p.y - pr.lastY, at: e.timestamp)
            pr.lastY = p.y
            press = pr
            if pullFollow(dy, pr.velY.velocity(at: e.timestamp), trigger: 20) { press = nil }
            return
        }
        switch pr.hit {
        case .item(let page, let index, let item):
            if dist > 5 {
                longPressTimer?.invalidate()
                press = nil
                state.beginDrag(item: item, folderID: nil, page: page, index: index, at: p,
                                with: dragGroup(for: item.id, toggled: pr.toggled))
                state.dragMoved(to: p)
            }
        case .folderItem(let fid, let index, let appID):
            if dist > 5 {
                longPressTimer?.invalidate()
                press = nil
                state.beginDrag(item: .app(appID), folderID: fid, page: state.currentPage, index: index, at: p,
                                with: dragGroup(for: appID, toggled: pr.toggled))
                state.dragMoved(to: p)
            }
        case .empty, .folderEmpty:
            if pr.marquee {
                state.updateMarquee(from: pr.point, to: p, mode: pr.mode)
                return
            }
            // 在空白处按住拖（触控板、鼠标）：往哪个方向都是拉选框，和访达一样；按着 ⌘ 反选、⇧ 加选。
            // 翻页用双指滑、滚轮、点小圆点；触控屏上手指划还是翻页
            if !pr.swiping, !pr.touch, dist > 6 {
                longPressTimer?.invalidate()
                state.pressedID = nil
                pr.marquee = true
                press = pr
                state.beginMarquee(pr.mode)
                state.updateMarquee(from: pr.point, to: p, mode: pr.mode)
                return
            }
            if pr.swiping || abs(dx) > 6 {
                longPressTimer?.invalidate()
                state.pressedID = nil
                if !pr.swiping, case .empty = pr.hit { pr.base = pageGrab() }   // 上一下还没滑停：从现在看到的位置接着拖
                pr.swiping = true
                pr.vel.add(p.x - pr.lastX, at: e.timestamp)
                pr.lastX = p.x
                press = pr
                if case .folderEmpty = pr.hit { state.setFolderDrag(dx) } else { state.setPageDrag(pr.base + dx) }
            }
        default:
            break
        }
    }

    private func mouseUp(_ p: CGPoint) {
        longPressTimer?.invalidate()
        defer { if state.pressedID != nil { state.pressedID = nil } }
        if state.draggingID != nil { state.endDrag(); press = nil; return }
        guard let pr = press else { return }
        press = nil
        let s = state
        let v = pr.vel.velocity(at: ProcessInfo.processInfo.systemUptime)
        if pr.pulling {   // 触控屏往下划、没拉到门槛就松手
            pullEnd(p.y - pr.point.y, pr.velY.velocity(at: ProcessInfo.processInfo.systemUptime), cancelled: p == .zero)
            return
        }
        switch pr.hit {
        case .item(_, _, let item):
            if !pr.longPressed && !pr.toggled { s.clearPicks(); s.activate(item) }
        case .folderItem(_, _, let appID):
            if !pr.longPressed && !pr.toggled { s.clearPicks(); s.launch(appID) }
        case .badge(let id):
            if s.badgeHit(p) == id || s.folderBadgeHit(p) == id { confirmTrash(id) }
        case .empty:
            if pr.marquee { s.endMarquee() }
            else if pr.swiping { s.snapPage(velocity: v) }
            else if pr.mode != .replace { }   // 按着 ⌘ / ⇧ 点空白处（选图标时手滑）：什么都不做，不取消选择、不关启动台
            else if !s.picked.isEmpty { s.clearPicks() }   // 有选中的：点空白处先取消选择，不关启动台
            else if s.editing { s.setEditing(false) }
            else { hide() }
        case .folderEmpty:
            if pr.marquee { s.endMarquee() }
            else if pr.swiping { s.snapFolderPage(velocity: v) }
            else if pr.mode != .replace { }
            else if !s.picked.isEmpty { s.clearPicks() }
            else if s.editing { s.setEditing(false) }
        case .outside:
            if s.openFolderID != nil { s.closeFolder() } else { hide() }
        case .spotRow(let i):
            if s.spotHit(p) == i { s.spotActivate(i, reveal: NSEvent.modifierFlags.contains(.command), makeDefault: NSEvent.modifierFlags.contains(.option)) }
        case .clipRow(let i):
            if s.clipHit(p) == i { s.clipActivate(i) }
            else if s.clipSub != nil { clipUnsplit() }   // 拆开着按了左边别的条目、挪开才松手：不拷，收起右边的文件列表
        case .clipFile(let i):
            if s.clipSubHit(p) == i { s.clipSubActivate(i) }
        case .askRow(let i):   // ⌘点、⌥点 = 用它问并设为默认
            if s.askHit(p) == i { s.askActivate(i, makeDefault: !NSEvent.modifierFlags.isDisjoint(with: [.command, .option])) }
        }
    }

    // MARK: 拖到程序坞

    /// 这个位置是不是该交给程序坞了。
    /// 程序坞一直显示：进了程序坞一截才算（边上那一条留给翻页）；自动隐藏：拖到屏幕最边上才算，程序坞会自己滑出来接
    private func overDock(_ p: CGPoint) -> Bool {
        let g = state.geo, inside: CGFloat = 14, edge: CGFloat = 2
        switch DockControl.orientation {
        case "left": return g.left > 0 ? p.x < g.left - inside : p.x <= edge
        case "right": return g.right > 0 ? p.x > g.W - g.right + inside : p.x >= g.W - edge
        default: return g.bottom > 0 ? p.y > g.H - g.bottom + inside : p.y >= g.H - edge
        }
    }

    /// 拖着的 App 进了程序坞：换成系统的拖放，由程序坞自己腾位置、放进去（和从访达拖进去一样）
    private func dragToDock(_ e: NSEvent) -> Bool {
        // 一起拖的也一起放进程序坞（文件夹放不进去，跳过）
        let ids = (state.dragGroup.isEmpty ? [state.dragItem].compactMap { $0 } : state.dragGroup).compactMap(\.appID)
        let list = ids.compactMap { state.apps[$0] }
        guard state.dragItem?.appID != nil, !list.isEmpty, let view = win.contentView else { return false }
        let size = state.drag.iconSize * state.drag.scale
        let c = state.drag.location
        state.cancelDrag()   // 启动台里的图标回到原位
        let items = list.enumerated().map { k, a -> NSDraggingItem in
            let icon = state.icons.images[a.id] ?? NSWorkspace.shared.icon(forFile: a.url.resolvingSymlinksInPath().path)
            let item = NSDraggingItem(pasteboardWriter: a.url as NSURL)
            let o = CGFloat(min(k, 3)) * 6
            item.setDraggingFrame(NSRect(x: c.x - size / 2 + o, y: view.bounds.height - c.y - size / 2 - o, width: size, height: size), contents: icon)
            return item
        }
        let session = view.beginDraggingSession(with: items, event: e, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        dockDragApps = list
        return true
    }

    /// 拖进程序坞的 App：程序坞自己没收下（松手时还在程序坞上），就替它固定到松手的位置
    fileprivate func dockDragEnded(at screenPoint: NSPoint, accepted: Bool) {
        let list = dockDragApps
        dockDragApps = []
        guard !list.isEmpty else { return }
        guard !accepted, visible, let screen = win.screen else { return }
        let primaryH = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let global = CGPoint(x: screenPoint.x, y: primaryH - screenPoint.y)
        // 松手的地方在程序坞上（看程序坞实际的位置，自动隐藏滑出来的也算）
        guard let dockRect = DockTile.listFrame(), dockRect.insetBy(dx: -6, dy: -6).contains(global) else { return }
        let index = DockTile.insertIndex(at: global, vertical: DockControl.orientation != "bottom")
        var changed = false, at = index
        for a in list where DockTile.add(path: a.url.path, label: a.name, bundleID: a.bundleID, at: at) {
            changed = true
            at = at.map { $0 + 1 }
        }
        if changed { DockTile.restartDock() }
    }

    private func armLongPress() {
        longPressTimer?.invalidate()
        longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            guard let self, var pr = self.press, !pr.swiping else { return }
            switch pr.hit {
            case .item, .folderItem:
                pr.longPressed = true
                self.press = pr
                self.state.pressedID = nil
                self.state.setEditing(true)
            default:
                break
            }
        }
    }

    // MARK: 发给了程序坞、菜单栏的双指滑
    // 程序坞有一个铺满全屏的窗口盖在启动台上面（鼠标停在程序坞上时滑动发给它），从调度中心点开启动台后调度中心的全屏挡板也可能盖在上面，菜单栏也在上面，
    // 启动台收不到：启动台开着时顺带看一眼发给别的程序的滑动，是发给这两处的照常算启动台的。
    // 发给了别的窗口、左右滑了一大段没翻成页的，记一条日志

    private var scrollWatch: Any?
    private var foreignMine = false   // 这一下发给了程序坞 / 菜单栏：算启动台的
    private var foreignSum: CGFloat = 0
    private var foreignWho = ""
    private var foreignLoggedAt = Date.distantPast

    private func startScrollWatch() {
        guard scrollWatch == nil else { return }
        scrollWatch = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] e in self?.foreignScroll(e) }
    }
    private func stopScrollWatch() {
        if let w = scrollWatch { NSEvent.removeMonitor(w) }
        scrollWatch = nil
        foreignMine = false
    }

    private func foreignScroll(_ e: NSEvent) {
        guard visible, e.hasPreciseScrollingDeltas, e.momentumPhase.isEmpty, !e.phase.isEmpty else { return }
        if e.phase.contains(.mayBegin) || e.phase.contains(.began) {
            (foreignMine, foreignWho) = sentToBars(e)
            foreignSum = 0
        }
        if foreignMine { scroll(e); return }
        foreignSum += e.scrollingDeltaX
        if e.phase.contains(.ended), abs(foreignSum) > 60, Date().timeIntervalSince(foreignLoggedAt) > 30 {
            foreignLoggedAt = Date()
            Store.log("启动台开着时双指左右滑没翻页：这一下发给了别的窗口（\(foreignWho)）")
        }
    }

    /// 这一下滑动是不是发给了程序坞那个铺满全屏的窗口，或者鼠标在菜单栏上；顺带返回收到它的是谁（写日志用）
    private func sentToBars(_ e: NSEvent) -> (Bool, String) {
        guard let screen = win.screen else { return (false, "") }
        let m = NSEvent.mouseLocation
        guard NSMouseInRect(m, screen.frame, false) else { return (false, "") }
        var who = "不知道是谁"
        if e.windowNumber > 0,
           let w = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(e.windowNumber)) as? [[String: Any]])?.first,
           let pid = w[kCGWindowOwnerPID as String] as? pid_t {
            let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
            let bw = b["Width"] ?? 0, bh = b["Height"] ?? 0
            let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
            // 只认铺满全屏的那个：程序坞里弹出来的文件夹列表这些小窗口，滑动是给它们自己用的
            if ["com.apple.dock", "com.apple.WindowManager"].contains(id), bw >= screen.frame.width * 0.9, bh >= screen.frame.height * 0.9 {
                // 调度中心留下的全屏透明挡板和启动台在同一层、盖在了上面（从调度中心点开启动台后会这样）：把启动台放回它上面
                if id == "com.apple.WindowManager" { win.orderFrontRegardless(); orderGlass() }
                return (true, "")
            }
            who = "\(w[kCGWindowOwnerName as String] as? String ?? id) 第 \(w[kCGWindowLayer as String] as? Int ?? 0) 层 \(Int(bw))×\(Int(bh))"
        }
        let bar = max(24, screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
        if m.y > screen.frame.maxY - bar { return (true, "") }
        return (false, "\(who)，鼠标在 \(Int(m.x - screen.frame.minX)),\(Int(screen.frame.maxY - m.y))")
    }

    private func scroll(_ e: NSEvent) {
        let s = state
        s.finishLanding()
        guard s.draggingID == nil else { return }
        // 搜索框里有字时：不翻页（滚轮、左右滑都不管），只认双指下拉 = 把这些字直接问 Siri AI（2026-12-01 我要的：搜到一半搜不出来时顺手交给它）
        if s.searching && !e.hasPreciseScrollingDeltas { return }
        if s.openedForClips && !e.hasPreciseScrollingDeltas { return }   // 快捷键开的最近拷贝没有图标：滚轮不翻页
        let inFolder = s.openFolderID != nil
        if inFolder && s.folderGeo.pages < 2 { return }
        if e.hasPreciseScrollingDeltas {
            if !e.momentumPhase.isEmpty { return }
            let flip: CGFloat = naturalDeltas(e) ? 1 : -1   // 换算成手指方向（页面跟着手指走）
            let d = (abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY) * flip
            if e.phase.isEmpty { if !s.searching && !s.openedForClips { wheel(d, inFolder) }; return }
            if e.phase.contains(.began) {
                scrollAccum = 0
                swipeKind = settling ? .held : .undecided
                swipeBeganAt = e.timestamp
                swipeSum = .zero
                swipeVel.reset()
            }
            if e.phase.contains(.began) || e.phase.contains(.changed) {
                swipeSum.x += e.scrollingDeltaX * flip
                swipeSum.y += e.scrollingDeltaY * flip
                if swipeKind == .held, interactive == nil, e.timestamp - swipeBeganAt > 0.1, abs(swipeSum.x) + abs(swipeSum.y) > 24 {
                    swipeKind = .undecided
                    swipeSum = .zero
                }
                // 先看清楚往哪边滑：明显是上下（不在文件夹里、没在排列图标）= 往下拉打开 Siri AI（最近拷贝开着时 = 收起它），往上滑什么都不做；左右照旧翻页
                if swipeKind == .undecided, abs(swipeSum.x) + abs(swipeSum.y) > 6 {
                    let vertical = abs(swipeSum.y) > abs(swipeSum.x) * 1.3 && !inFolder && !s.editing
                    if s.searching {
                        swipeKind = vertical ? .pull : .done
                    } else if s.openedForClips {
                        swipeKind = vertical && s.clipOpen ? .fold : .done   // 快捷键开的最近拷贝：往下拉收起，左右滑不翻页
                    } else if !vertical {
                        swipeKind = .page
                        // 前面看方向时攒下的距离一起算上；上一下还没滑停又接着拖：从现在看到的位置接着走，不跳
                        let moved = (abs(swipeSum.x) >= abs(swipeSum.y) ? swipeSum.x : swipeSum.y) - d
                        scrollAccum = (inFolder ? 0 : pageGrab()) + moved
                    } else {
                        swipeKind = s.clipOpen ? .fold : .pull
                    }
                }
                switch swipeKind {
                case .undecided, .done, .held:
                    break
                case .pull:
                    // 下拉 = 切到 Siri AI：一拉够马上切（不等松手），这一下剩下的滑动不管；没拉够启动台不动。往上滑什么都不做
                    swipeVel.add(e.scrollingDeltaY * flip, at: e.timestamp)
                    if pullFollow(swipeSum.y, swipeVel.velocity(at: e.timestamp)) { swipeKind = .done }
                case .fold:
                    // 最近拷贝开着时往下拉：列表跟着手指淡出、缩小、往下沉，背后图标跟着变清楚（搜索框不动）；往上滑什么都不做；
                    // 拉过 46 点就算，手指不抬可以退回来，松手才决定：够了弹簧一收、列表收起，不够就弹回去（不震触控板）
                    swipeVel.add(e.scrollingDeltaY * flip, at: e.timestamp)
                    let y = max(0, swipeSum.y)
                    s.clipFold = y <= 46 ? y / 46 * 0.8 : 0.8 + 0.15 * (1 - 46 / y)   // 过了门槛越拉越沉
                    pullArm(y > 46)
                case .page:
                    scrollAccum += d
                    swipeVel.add(d, at: e.timestamp)
                    inFolder ? s.setFolderDrag(scrollAccum) : s.setPageDrag(scrollAccum)
                }
            }
            if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
                if swipeKind == .pull { pullEnd(swipeSum.y, swipeVel.velocity(at: e.timestamp), cancelled: !e.phase.contains(.ended)) }
                if swipeKind == .fold {
                    let v = swipeVel.velocity(at: e.timestamp)
                    if e.phase.contains(.ended), Self.pullCommits(swipeSum.y, v, range: 138), s.openedForClips {
                        hide()   // 快捷键开的：收起就是整个关掉
                    } else if e.phase.contains(.ended), Self.pullCommits(swipeSum.y, v, range: 138) {
                        withAnimation(Self.pullSpring) {
                            s.clipFold = 0
                            s.clipOpen = false
                        }
                    } else {   // 没滑够就松手：列表果冻一样弹回原来的样子
                        withAnimation(Self.pullSpring) { s.clipFold = 0 }
                    }
                    pullArmed = false
                }
                if swipeKind == .page {
                    let v = swipeVel.velocity(at: e.timestamp)
                    inFolder ? s.snapFolderPage(velocity: v) : s.snapPage(velocity: v)
                }
                scrollAccum = 0
                swipeKind = .undecided
            }
        } else {
            var d = e.scrollingDeltaY != 0 ? e.scrollingDeltaY : e.scrollingDeltaX
            if naturalDeltas(e) { d = -d }   // 换算成滚轮的实际转向
            wheel(d, inFolder)
        }
    }

    /// 这次滚动的数值是不是已经按「自然滚动」转好了。
    /// 本机触控板、鼠标看系统给的标记；远程控制软件（UU远程等）转发来的不带标记，但数值已经按控制端的习惯转好了。
    /// 系统开着自然滚动（默认）时一律当转好了；关着时，只有别的程序发来的才当转好了
    private func naturalDeltas(_ e: NSEvent) -> Bool {
        if e.isDirectionInvertedFromDevice { return true }
        if (e.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0) != 0 { return true }
        return UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
    }

    private func wheel(_ d: CGFloat, _ inFolder: Bool) {
        guard abs(d) > 0.1, Date().timeIntervalSince(lastWheel) > 0.25 else { return }
        lastWheel = Date()
        let step = d < 0 ? 1 : -1
        inFolder ? state.goToFolderPage(state.folderPage + step) : state.goToPage(state.currentPage + step)
    }

    private func keyDown(_ e: NSEvent) -> NSEvent? {
        if let tv = win.firstResponder as? NSTextView, tv.hasMarkedText() { return e }   // 正在用输入法打字
        let s = state
        if s.renaming {
            if e.keyCode == 53 { s.cancelRename(); return nil }
            return e
        }
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if f.contains(.command) {
            switch e.keyCode {
            case 36 where s.searching && s.askPick != nil, 76 where s.searching && s.askPick != nil:
                s.askActivate(makeDefault: true); return nil   // 右边 AI 列表里 ⌘↩：用它问并设为默认
            case 36 where s.searching, 76 where s.searching: s.spotActivate(reveal: true); return nil   // ⌘↩ 在访达中显示；选着「在网上搜索」「问 AI」时是设为默认
            case 16 where s.searching: togglePreview(); return nil   // ⌘Y 预览选中的文件
            case 36 where s.clipOpen, 76 where s.clipOpen: clipCopySelected(); return nil    // 最近拷贝里 ⌘↩ 也是拷贝
            case 16 where s.clipOpen: togglePreview(); return nil   // 最近拷贝里 ⌘Y 也是预览
            case 123 where s.searching, 124 where s.searching: return e
            case 123 where s.openedForClips, 124 where s.openedForClips: return e   // 快捷键开的最近拷贝没有图标，不翻页
            case 123: s.goToPage(s.currentPage - 1); return nil
            case 124: s.goToPage(s.currentPage + 1); return nil
            case 12 where !f.contains(.shift) && !f.contains(.option) && !f.contains(.control),
                 13 where !f.contains(.shift) && !f.contains(.option) && !f.contains(.control):
                return nil   // ⌘Q、⌘W：启动台开着时不管用（这时启动台+ 在最前面，顺手一按就把它退了或关了）；关启动台用 Esc，退出从菜单里点
            case 8 where f.isDisjoint(with: [.shift, .option, .control]) && !(e.window is QLPreviewPanel):
                // ⌘C：拷贝选中的那条，回到原来的 App 自己 ⌘V 粘贴（2026-12-12 我定的：习惯 ⌘C 的人直觉就这么按）。
                // 最近拷贝里和回车一样；搜索结果里拷文件、App（和访达一样）、算式和换算的结果、网址。
                // 搜索框里选着字时照常拷字；点进预览里选的字照常拷预览里的（那时按键落在预览窗口上，不走这里）
                if s.clipOpen && !s.searching { clipCopySelected(); return nil }   // 和回车一样
                if s.searching, s.spotCopyable, ((win.firstResponder as? NSTextView)?.selectedRange().length ?? 0) == 0 {
                    closePreview(refocus: false); s.spotCopy(); return nil
                }
                return e
            case 9 where f.isDisjoint(with: [.shift, .option, .control]) && s.draggingID == nil:
                pasteKey(); eatKey = true; return nil   // ⌘V：拷的文件、图片列出来挑一个 AI 打开，文字贴进搜索框
            case 9 where !s.searchActive: enterSearch(); return e
            case 0 where !s.searchActive && s.draggingID == nil && !f.contains(.shift) && !f.contains(.option) && !(e.window is QLPreviewPanel):
                s.pickAll(); return nil   // ⌘A：全选这一页（打开的文件夹里就是文件夹里的全部），接着拖就是一起拖；点进预览里时是全选预览里的字
            default: return e
            }
        }
        s.finishLanding()
        if s.draggingID != nil { return nil }
        // 搜索框里
        if s.searchActive {
            if s.searching {
                // 「问 AI」右边的 AI 列表：→ 只往右进列表、← 只往左回来，多按几下也不来回跳（2026-12-16 我定的；列表摆在左边时反过来），↑↓ 在里面选，回车 / 空格用它问，⌥↩（⌘↩ 也是）设为默认
                let into: UInt16 = s.askOnLeft ? 123 : 124, back: UInt16 = s.askOnLeft ? 124 : 123
                if s.pasted != nil, e.keyCode == 53 || e.keyCode == 51 { s.pasted = nil; eatKey = true; return nil }   // 粘贴的文件：Esc、⌫ 不要了
                if s.askPick != nil {
                    switch e.keyCode {
                    case into: return nil
                    case back, 53: s.askLeave(); return nil
                    case 125: s.askMove(1); return nil
                    case 126: s.askMove(-1); return nil
                    case 36, 76: s.askActivate(makeDefault: f.contains(.option)); return nil
                    case 49: s.askActivate(); return nil
                    default: s.askLeave()   // 接着打字：回左边，字照常进搜索框
                    }
                } else if f.isDisjoint(with: [.shift, .option, .control]), !previewOpen, s.askCanPick {
                    // 用 ↑↓ 选过之后 → 进右边、← 不动；还没选过时 ← → 是在搜索框里挪光标，只有选着「问 AI」、光标又在最后面时 → 才进
                    let tv = win.firstResponder as? NSTextView
                    let atEnd = tv.map { $0.selectedRange().length == 0 && $0.selectedRange().location == ($0.string as NSString).length } ?? true
                    let enter = e.keyCode == into && (s.spotKeyed || atEnd && s.askLayout != nil)
                    if enter, s.askEnter() { return nil }
                    if e.keyCode == back, s.spotKeyed { return nil }
                }
                switch e.keyCode {
                case 125: s.spotMove(1); previewFollow(); return nil
                case 126: s.spotMove(-1); previewFollow(); return nil
                case 36 where f.contains(.option), 76 where f.contains(.option):
                    closePreview(); s.spotActivate(makeDefault: true); return nil   // ⌥↩（⌘↩ 也是）：选着「在网上搜索」「问 AI」时，用它并设为默认（以后排前面）
                case 36, 76: if previewOpen { closePreview(refocus: false) }; s.spotActivate(); return nil   // 回车：文件是拷贝，预览开着先收掉
                case 53 where previewOpen: closePreview(); return nil   // 预览开着：Esc 先关预览
                case 49 where previewOpen || ((s.spotKeyed || s.spotPointed) && s.selectedFileURL != nil):
                    togglePreview(); return nil   // 空格：预览开着就关；用 ↑↓ 选到、鼠标指到了文件就预览（和访达一样）。都没有就照常打空格
                case 49 where s.spotKeyed: s.spotActivate(); return nil   // 用 ↑↓ 选到的不是文件（App、网页搜索、问 AI 等）：空格和回车一样
                case 53: escape(); return nil
                default: closePreview(); return typeIntoSearch(e)   // 打字、← → 移动光标
                }
            }
            // 最近拷贝开着：按 1～9 直接拷第几条（拆开了是右边第几个文件；小键盘也算；没有那一条就不管，也不当成搜索）
            if s.clipOpen, f.isDisjoint(with: [.control, .option]), let c = e.characters, c.count == 1,
               let n = c.first?.wholeNumberValue, (1...9).contains(n) {
                win.dropInput()
                if s.clipSub != nil {
                    if let i = s.clipSubIndex(number: n) { closePreview(refocus: false); s.clipSubActivate(i) }
                } else {
                    closePreview(refocus: false)
                    s.clipActivate(n - 1)
                }
                return nil
            }
            // 还没打字：↑↓ 是最近拷贝（预览开着时跟着换）；空格预览、回车拷贝（2026-12-12 我定的，和别处的预览一样）
            switch e.keyCode {
            case 125:   // ↓（拆开了是在右边的文件里选）
                if s.clipSub != nil { s.clipSubMove(1); previewFollow() } else if s.clipOpen { s.clipMove(1); previewFollow() } else { s.openClips() }
                return nil
            case 126:
                if s.clipSub != nil { s.clipSubMove(-1); previewFollow() } else if s.clipOpen { s.clipMove(-1); previewFollow() } else { s.openClips() }
                return nil
            case 36, 76:   // 回车：拷贝选中这条（拆开了是右边选中的那一个文件），回原来的地方自己 ⌘V 粘贴
                if s.clipOpen { clipCopySelected() }
                return nil
            case 49:   // 空格：预览选中这条（拆开了是右边选中的文件，预览开在同一个位置、盖在文件列表上；再按一下关）
                if s.clipOpen { togglePreview() }
                return nil
            case 124 where s.clipOpen:   // →：选中的是一次拷的好几个文件就拆开，摆在右边（2026-12-12 我定的）；别的条目不管
                clipSplit(); return nil
            case 123 where s.clipOpen:   // ←：拆开了就收起，回到左边的列表
                clipUnsplit(); return nil
            case 53 where previewOpen: closePreview(); return nil   // 预览开着：Esc 先关预览
            case 53 where s.clipSub != nil: clipUnsplit(); return nil   // 拆开了：再按收起右边的文件列表
            case 53:   // Esc：收起最近拷贝，回到上下左右选 App；用快捷键直接开的最近拷贝就整个关掉
                if s.openedForClips { hide() } else if s.clipOpen || !s.openedForSearch { exitSearch() } else { hide() }
                return nil
            default:
                // 打字：收起最近拷贝、字进搜索框。快捷键开的最近拷贝按 ← → ⌫ 这类键不收（收了就只剩空玻璃）
                closePreview()
                if s.clipOpen && !(s.openedForClips && e.specialKey != nil) { s.closeClips() }
                return typeIntoSearch(e)
            }
        }
        // 快捷键开的最近拷贝没有图标：不在看不见的图标里选，Esc 整个关掉
        if s.openedForClips { if e.keyCode == 53 { hide() }; return nil }
        // 默认：方向键在图标里选
        switch e.keyCode {
        case 53 where previewOpen || s.selected != nil:   // Esc：有选中的先关预览、取消选中，回到刚打开的样子；再按才关文件夹 / 启动台
            closePreview(); s.selected = nil; return nil
        case 53: escape(); return nil
        case 36, 76:   // 回车：选中了 App 就打开；没选中就进搜索框
            if s.selected == nil && s.openFolderID == nil { enterSearch() } else { s.activateSelected() }
            return nil
        case 123: s.moveSelection(-1, 0); previewFollow(); return nil
        case 124: s.moveSelection(1, 0); previewFollow(); return nil
        case 125: s.moveSelection(0, 1); previewFollow(); return nil
        case 126: s.moveSelection(0, -1); previewFollow(); return nil
        case 48: return nil
        case 49:
            // 空格：方向键选中了 App = 预览它（和访达一样，再按一下关）；选中的是文件夹、打开的文件夹里、排列图标时没选中 = 不管；
            // 都没有 = 和双指下拉一样切到 Siri AI（启动台原地淡掉，输入条从上面出来）
            if previewOpen || s.selectedAppURL != nil { togglePreview() }
            else if s.selected != nil || s.openFolderID != nil || s.editing {}
            else { askSiri(nil) }
            return nil
        default:
            // 直接打字：搜索框出来，这个字也打进去
            if e.specialKey == nil, let c = e.characters, !c.isEmpty, !f.contains(.control) {
                closePreview()
                enterSearch()
                return e
            }
            return e
        }
    }

    private func escape() {
        let s = state
        if s.marquee != nil || !s.picked.isEmpty { press = nil; s.endMarquee(); s.clearPicks() }   // 有选中的：先取消选择
        else if s.openFolderID != nil { s.closeFolder() }
        else if s.editing { s.setEditing(false) }
        else if s.clipOpen { if s.openedForClips { hide() } else { exitSearch() } }
        else if s.pasted != nil { s.pasted = nil }
        else if !s.query.isEmpty { s.query = "" }
        else if s.searchActive && !s.openedForSearch { exitSearch() }   // 回到图标里
        else { hide() }
    }

    private func flagsChanged(_ e: NSEvent) {
        let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let s = state
        if f == .option, !s.editing, s.draggingID == nil, !s.searching, !s.renaming {
            editByOption = true
            s.setEditing(true)
        } else if !f.contains(.option), editByOption {
            editByOption = false
            if s.draggingID == nil { s.setEditing(false) }
        }
    }

    // MARK: 右键菜单

    private func add(_ m: NSMenu, _ title: String, _ run: @escaping () -> Void) {
        let a = MenuAction(run)
        let it = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        it.target = a
        it.representedObject = a
        m.addItem(it)
    }

    private func rightClick(_ p: CGPoint, _ e: NSEvent) {
        let s = state
        guard s.draggingID == nil, !s.renaming else { return }
        // 搜索结果里的文件：打开、在访达中显示、搜索时不显示这种后缀的文件
        if s.searching, let i = s.spotHit(p), case .file(let f) = s.spotLayout.rows[i].0 {
            s.spotSelected = i
            let m = NSMenu()
            m.autoenablesItems = false
            let url = URL(fileURLWithPath: f.id)
            add(m, L("打开", "Open", "Abrir", "فتح")) { [weak self] in
                NSWorkspace.shared.open(url)
                self?.hide(.launch, deactivate: false)
            }
            add(m, L("在访达中显示", "Show in Finder", "Mostrar en Finder", "إظهار في Finder")) { [weak self] in
                NSWorkspace.shared.activateFileViewerSelecting([url])
                self?.hide(animated: true, deactivate: false)
            }
            let ext = url.pathExtension.lowercased()
            if !ext.isEmpty {
                m.addItem(.separator())
                add(m, L("搜索时不显示 .\(ext) 文件", "Hide .\(ext) Files from Search", "Ocultar archivos .\(ext) en la búsqueda", "إخفاء ملفات ‎.\(ext) من البحث")) {
                    HiddenExts.add([ext])
                    s.fileHits.removeAll { HiddenExts.isHidden($0.id, in: [ext]) }
                }
            }
            NSMenu.popUpContextMenu(m, with: e, for: win.contentView!)
            return
        }
        // 搜索结果里的 App：打开、在访达中显示、搜索时不显示
        if s.searching {
            guard let i = s.spotHit(p), case .app(let a) = s.spotLayout.rows[i].0 else { return }
            s.spotSelected = i
            let m = NSMenu()
            m.autoenablesItems = false
            add(m, L("打开", "Open", "Abrir", "فتح")) { s.launch(a.id) }
            add(m, L("在访达中显示", "Show in Finder", "Mostrar en Finder", "إظهار في Finder")) { [weak self] in
                NSWorkspace.shared.activateFileViewerSelecting([a.url])
                self?.hide(animated: true, deactivate: false)
            }
            m.addItem(.separator())
            add(m, L("搜索时不显示「\(a.name)」", "Hide “\(a.name)” from Search", "Ocultar “\(a.name)” en la búsqueda", "إخفاء «\(a.name)» من البحث")) {
                HiddenApps.set(HiddenApps.key(a), hidden: true)
                s.updateResults()
            }
            NSMenu.popUpContextMenu(m, with: e, for: win.contentView!)
            return
        }
        if s.openedForClips { return }   // 快捷键开的最近拷贝：没有图标，空白处右键不出菜单
        var hit: Hit?
        if s.openFolderID != nil {
            if s.folderGeo.panel.contains(p) { hit = s.folderHit(p) }
        } else if !s.geo.searchRect.contains(p) {
            hit = s.itemHit(p)
        }
        let m = NSMenu()
        m.autoenablesItems = false
        // 在选中的其中一个上点右键（选了好几个）：对选中的一起操作
        let hitID: String? = {
            switch hit {
            case .item(_, _, let it)?: return it.id
            case .folderItem(_, _, let a)?: return a
            default: return nil
            }
        }()
        if let id = hitID, s.picked.contains(id), s.picked.count > 1 {
            let picks = s.pickedItems()
            let apps = picks.compactMap(\.appID)
            if s.openFolderID != nil {
                add(m, L("把所选的 \(picks.count) 个移出文件夹", "Move \(picks.count) Selected Out of Folder", "Sacar \(picks.count) seleccionados de la carpeta", "نقل \(picks.count) من العناصر المحددة خارج المجلد")) { s.picksOutOfFolder() }
            } else if apps.count >= 2 {
                add(m, L("用所选的 \(apps.count) 个 App 新建文件夹", "New Folder with \(apps.count) Selected Apps", "Nueva carpeta con \(apps.count) apps seleccionadas", "مجلد جديد يضم \(apps.count) من التطبيقات المحددة")) { s.folderFromPicks() }
            }
            if m.numberOfItems > 0 { m.addItem(.separator()) }
            add(m, L("取消选择", "Deselect All", "Anular selección", "إلغاء التحديد")) { s.clearPicks() }
            NSMenu.popUpContextMenu(m, with: e, for: win.contentView!)
            return
        }
        if let id = hitID, !s.picked.contains(id) { s.clearPicks() }   // 在没选中的图标上点右键：只管它，选中的取消（和访达一样）
        var appID: String?
        switch hit {
        case .item(_, _, .app(let id))?: appID = id
        case .folderItem(_, _, let id)?: appID = id
        case .item(_, _, .folder(let f))?:
            add(m, L("打开", "Open", "Abrir", "فتح")) { s.openFolder(f.id) }
            add(m, L("重命名", "Rename", "Renombrar", "إعادة التسمية")) { s.openFolder(f.id); DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { s.startRename() } }
            m.addItem(.separator())
            add(m, L("解散文件夹", "Dissolve Folder", "Deshacer carpeta", "تفكيك المجلد")) { s.dissolve(f.id) }
        default:
            if s.openFolderID == nil {
                add(m, s.editing ? L("完成编辑", "Done Editing", "Terminar edición", "إنهاء التحرير") : L("编辑排列", "Edit Layout", "Editar disposición", "تحرير الترتيب")) { s.setEditing(!s.editing) }
                m.addItem(.separator())
            }
            add(m, L("设置…", "Settings…", "Ajustes…", "الإعدادات…")) { [weak self] in self?.openSettings() }
            add(m, L("退出启动台+", "Quit Launchpad+", "Salir de Launchpad+", "إنهاء \u{2066}Launchpad+\u{2069}")) { Controller.quit() }
        }
        if let id = appID, let a = s.apps[id] {
            add(m, L("打开", "Open", "Abrir", "فتح")) { s.launch(id) }
            add(m, L("在访达中显示", "Show in Finder", "Mostrar en Finder", "إظهار في Finder")) { [weak self] in
                NSWorkspace.shared.activateFileViewerSelecting([a.url])
                self?.hide(animated: true, deactivate: false)
            }
            let hidden = HiddenApps.isHidden(a)
            add(m, hidden ? L("恢复在搜索里显示", "Show in Search Again", "Volver a mostrar en la búsqueda", "الإظهار في البحث مجددًا") : L("搜索时不显示", "Hide from Search", "Ocultar en la búsqueda", "إخفاء من البحث")) {
                HiddenApps.set(HiddenApps.key(a), hidden: !hidden)
            }
            if a.deletable {
                m.addItem(.separator())
                add(m, L("移到废纸篓…", "Move to Trash…", "Trasladar a la Papelera…", "نقل إلى سلة المهملات…")) { [weak self] in self?.confirmTrash(id) }
            }
        }
        NSMenu.popUpContextMenu(m, with: e, for: win.contentView!)
    }

    // MARK: 删除 App

    private func confirmTrash(_ id: String) {
        guard let a = state.apps[id] else { return }
        let alert = NSAlert()
        alert.messageText = L("把“\(a.name)”移到废纸篓？", "Move “\(a.name)” to the Trash?", "¿Trasladar “\(a.name)” a la Papelera?", "هل تريد نقل «\(a.name)» إلى سلة المهملات؟")
        alert.informativeText = L("需要时可以从废纸篓里拿回来。", "You can get it back from the Trash if you need it.", "Puedes recuperarla de la Papelera si la necesitas.", "يمكنك استعادته من سلة المهملات عند الحاجة.")
        alert.addButton(withTitle: L("移到废纸篓", "Move to Trash", "Trasladar a la Papelera", "نقل إلى سلة المهملات"))
        alert.addButton(withTitle: L("取消", "Cancel", "Cancelar", "إلغاء"))
        alert.icon = state.icons.images[id] ?? NSWorkspace.shared.icon(forFile: a.url.resolvingSymlinksInPath().path)
        let level = win.level
        setLevel(.normal)
        let r = alert.runModalEsc()
        setLevel(level)
        guard r == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.recycle([a.url]) { [weak self] _, err in
            DispatchQueue.main.async {
                if err != nil { self?.finderTrash(a) }
                self?.state.rescan()
            }
        }
    }

    private func finderTrash(_ a: AppInfo) {
        let path = a.url.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        // 在后台请访达删（第一次系统会问「允许控制访达」，在主线程上等的话没点之前整个启动台+ 都不动）
        SysCommands.run("/usr/bin/osascript", ["-e", "tell application \"Finder\" to delete (POSIX file \"\(path)\")"]) { [weak self] code, msg in
            guard let self, code != 0 else { return }
            Store.log("删除失败 \(a.name)：\(msg)")
            let al = NSAlert()
            al.messageText = L("没能删除“\(a.name)”", "Couldn’t delete “\(a.name)”", "No se pudo eliminar “\(a.name)”", "تعذّر حذف «\(a.name)»")
            al.informativeText = L("可以在访达里手动把它拖到废纸篓。", "You can drag it to the Trash in Finder.", "Puedes arrastrarla a la Papelera en Finder.", "يمكنك سحبه إلى سلة المهملات في Finder.")
            self.setLevel(.normal)
            _ = al.runModalEsc()
            self.setLevel(Self.baseLevel)
        }
    }

    // MARK: 搜索里的系统命令

    func runCommand(_ c: SysCommand) {
        if c.id == "trash" { confirmEmptyTrash(); return }
        hide(.dismiss)
        // 等启动台退完再做：锁屏、睡眠时屏幕上不留着启动台
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { SysCommands.perform(c.id) }
    }

    /// 清空废纸篓：先问（说清楚删了找不回来），再让访达去清
    private func confirmEmptyTrash() {
        let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
        // 有「完全磁盘访问权限」才数得出有几个；数不出来就不写个数
        let n = trash.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path).filter { $0 != ".DS_Store" }.count }
        let alert = NSAlert()
        alert.icon = NSImage(named: n == 0 ? NSImage.trashEmptyName : NSImage.trashFullName)
        if n == 0 {
            alert.messageText = L("废纸篓是空的", "The Trash is empty", "La Papelera está vacía", "سلة المهملات فارغة")
            alert.addButton(withTitle: L("好", "OK", "OK", "حسنًا"))
        } else {
            alert.messageText = n.map { L("要永久删除废纸篓里的 \($0) 个项目吗？", "Permanently erase the \($0) items in the Trash?", "¿Borrar permanentemente los \($0) ítems de la Papelera?", "هل تريد مسح العناصر الـ \($0) في سلة المهملات نهائيًا؟") }
                ?? L("要永久删除废纸篓里的所有项目吗？", "Permanently erase all items in the Trash?", "¿Borrar permanentemente todos los ítems de la Papelera?", "هل تريد مسح كل العناصر في سلة المهملات نهائيًا؟")
            alert.informativeText = L("删了就找不回来了。", "You can’t undo this action.", "Esta acción no se puede deshacer.", "لا يمكن التراجع عن هذا الإجراء.")
            alert.addButton(withTitle: L("清空废纸篓", "Empty Trash", "Vaciar Papelera", "إفراغ سلة المهملات"))
            alert.addButton(withTitle: L("取消", "Cancel", "Cancelar", "إلغاء"))
        }
        let level = win.level
        setLevel(.normal)
        let r = alert.runModalEsc()
        setLevel(level)
        hide(.dismiss)
        guard n != 0, r == .alertFirstButtonReturn else { return }
        SysCommands.run("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"]) { [weak self] code, msg in
            guard code != 0 else { return }
            let al = NSAlert()
            al.messageText = L("没能清空废纸篓", "Couldn’t empty the Trash", "No se pudo vaciar la Papelera", "تعذّر إفراغ سلة المهملات")
            al.informativeText = msg.contains("-1743")
                ? L("要在「系统设置 → 隐私与安全性 → 自动化」里允许启动台+ 控制「访达」。", "Allow Launchpad+ to control Finder in System Settings → Privacy & Security → Automation.", "Permite que Launchpad+ controle Finder en Ajustes del Sistema → Privacidad y seguridad → Automatización.", "اسمح لـ \u{2066}Launchpad+\u{2069} بالتحكم في Finder من إعدادات النظام ← الخصوصية والأمن ← التحكم التلقائي.")
                : L("可以在程序坞里右键点废纸篓，选「清空废纸篓」。", "You can right-click the Trash in the Dock and choose Empty Trash.", "Puedes hacer clic derecho en la Papelera del Dock y elegir Vaciar Papelera.", "يمكنك النقر بزر الماوس الأيمن على سلة المهملات في Dock واختيار إفراغ سلة المهملات.")
            NSApp.activate()
            _ = al.runModalEsc()
            self?.returnFocus()
        }
    }

    // MARK: 预览（系统的「快速查看」）：搜索结果里的文件按 ⌘Y（↑↓ 选过后也可以按空格），图标里方向键选中的 App 按空格，
    // 最近拷贝里选中的那条按空格

    private var previewVisible: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }
    /// 预览开着（正在收的不算：键盘照「已经关了」处理）
    private var previewOpen: Bool { previewVisible && !previewClosing }
    /// 最近拷贝里拷贝（回车、⌘C、⌘↩ 都走这里）：拆开了拷右边选中的那一个文件；没拆开拷整条（一次拷的好几个文件一起拷，2026-12-12 我定的）
    private func clipCopySelected() {
        closePreview(refocus: false)
        if state.clipSub != nil { state.clipSubActivate() } else { state.clipActivate() }
    }

    /// →（或点「→ 拆开」）：拆开选中的那条（一次拷的好几个文件）。左边列表往左挪，里面的文件一个一行摆在右边原来放预览的地方（2026-12-12 我定的）；
    /// 正在预览这一条：预览收起，右边换成文件列表，停在刚才看着的那个文件上
    private func clipSplit() {
        let s = state
        guard s.clipCanSplit else { return }
        var at = 0
        if previewOpen {
            at = QLPreviewPanel.shared().currentPreviewItemIndex
            closePreview()
        }
        withAnimation(.smooth(duration: 0.22)) {
            s.clipSplit(at: at)
            if let sp = s.previewSplit() { s.listDX = sp.dx }
        }
    }

    /// 最近拷贝收起了（点外面、下拉、打字或粘贴进搜索框……不管从哪儿收的）：预览开着就一起收，不留在屏幕上
    func clipsClosed() { closePreview() }

    /// 刚点了「→ 拆开」「← 收起」：同一下双击的第二下不算
    private var clipToggleClick = false

    /// 拆开着、预览盖在右边的文件列表上时，列表先不画（预览的玻璃是透的，底下的字会透上来）；
    /// 预览没摆在那儿（屏幕太窄由系统摆、被拖开了）就照常显示
    private func syncCovered() {
        let s = state
        var covered = false
        if s.clipSub != nil, let f = previewFrame {
            let r = s.clipLayout.sub, wf = win.frame
            covered = f.intersects(NSRect(x: wf.minX + r.minX, y: wf.maxY - r.maxY, width: r.width, height: r.height))
        }
        if s.clipSubCovered != covered { s.clipSubCovered = covered }
    }

    /// ← / Esc（或点左边拆开的那条）：收起右边的文件列表，预览开着一起收，列表挪回搜索框正下面
    private func clipUnsplit() {
        let s = state
        guard s.clipSub != nil else { return }
        closePreview()
        withAnimation(.smooth(duration: 0.22)) {
            s.clipSub = nil
            s.listDX = 0
        }
    }

    /// 要预览的：最近拷贝开着时是选中的那条（拆开了是右边选中的那个文件；文字、图片先写成临时文件），搜索时是选中的文件，图标里是方向键选中的 App
    private var previewTargets: [URL] {
        if state.clipOpen && !state.searching {
            if let files = state.clipSubFiles {
                return files.indices.contains(state.clipSubSelected) ? [files[state.clipSubSelected]] : []
            }
            let items = ClipboardHistory.shared.items
            return items.indices.contains(state.clipSelected) ? ClipPreview.urls(items[state.clipSelected]) : []
        }
        return (state.searching ? state.selectedFileURL : state.selectedAppURL).map { [$0] } ?? []
    }

    #if PERSONAL
    /// 测试通知 clipsub：不开窗口，算一遍最近拷贝拆开后左右两块摆在哪，算完摆回原样
    @MainActor func layoutClipSub(_ arg: String) {
        let s = state
        let parts = arg.split(separator: ":").compactMap { Int($0) }
        let row = parts.first ?? 0, file = parts.count > 1 ? parts[1] : 0
        let keepSel = s.clipSelected, keepDX = s.listDX, keepSub = s.clipSub
        s.clipSelected = row
        if file >= 0, s.clipCanSplit {
            s.clipSplit(at: file)
            if let sp = s.previewSplit() { s.listDX = sp.dx }
        }
        let lay = s.clipLayout
        var txt = "sub=\(s.clipSub != nil) files=\(s.clipSubFiles?.count ?? 0) sel=\(s.clipSubSelected) top=\(s.clipSubTop) covers=\(lay.subCovers) canSplit=\(s.clipCanSplit)\n"
        txt += "panel=\(lay.panel)\nsub=\(lay.sub)\nrows=\(lay.rows.count) subRows=\(lay.subRows.count) items=\(s.clips.items.count) listDX=\(s.listDX)\n"
        if lay.rows.indices.contains(row) {
            let r = lay.rows[row]
            let w = (ClipRowView.splitHint as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
            let from: CGFloat = r.maxX - (40 + w) * s.geo.barScale
            txt += "parentRow=\(r) hintW=\(w) toggleFrom=\(from)\n"
        }
        if let p = s.previewSplit() { txt += "pane=\(p.pane)\n" }
        try? txt.write(toFile: NSTemporaryDirectory() + "qdt-clipsub.txt", atomically: true, encoding: .utf8)
        s.clipSub = keepSub
        s.listDX = keepDX
        s.clipSelected = keepSel
    }

    /// 测试通知 qlfiles:文件1|文件2 指定的预览文件（不动剪贴板）；下一次打开预览时用掉
    private var previewTest: [URL]?
    func testPreview(_ files: [URL]) {
        guard !files.isEmpty else { return }
        if previewOpen { closePreview() }
        previewTest = files
        if !(visible && state.clipOpen) { showClipboard() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.togglePreview() }
    }
    #endif

    private func togglePreview() {
        if previewOpen { closePreview(); return }
        var us = previewTargets
        #if PERSONAL
        if let t = previewTest { us = t; previewTest = nil }   // 测试通知指定的文件：只用这一次
        #endif
        guard !us.isEmpty, let p = QLPreviewPanel.shared() else { return }
        previewTouched = false
        previewClosing = false
        previewGen += 1
        win.previewURLs = us
        // 列表里的预览（搜索结果、最近拷贝）：列表挪到左边，预览摆在右边、和列表一样大（2026-12-12 我定的）；图标里预览 App 照系统的摆法
        if state.clipOpen || state.searching, let sp = state.previewSplit() {
            withAnimation(.smooth(duration: 0.22)) { state.listDX = sp.dx }
            let wf = win.frame
            previewFrame = NSRect(x: wf.minX + sp.pane.minX, y: wf.maxY - sp.pane.maxY, width: sp.pane.width, height: sp.pane.height)
        } else {
            previewFrame = nil
        }
        syncCovered()   // 拆开了：预览开在右边文件列表的位置上，盖住它
        watchPreviewWindow()
        p.appearance = NSAppearance(named: .darkAqua)   // 启动台固定深色，预览窗口跟着用深色（系统是浅色模式时它本来是浅灰底、白底，不合群）
        stylePreview(p)   // 换成和列表一样的玻璃：先换好再显示，不闪系统原来的样子
        if let f = previewFrame { p.setFrame(f, display: false) }
        p.orderFront(nil)   // 不抢键盘：↑↓ 换文件、接着打字都还在搜索框
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)   // 启动台在很高的一层，预览要在它和菜单栏上面
        p.reloadData()
        placePreview()
        // 预览窗口内容出来后会自己抢走键盘，抢走了它不认回车就「滴」一声：每次它抢到都马上还给启动台
        if previewKeyWatch == nil {
            previewKeyWatch = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] n in
                guard let self, n.object is QLPreviewPanel, self.visible, !self.previewTouched else { return }
                self.win.makeKey()
            }
        }
        if !win.isKeyWindow { win.makeKey() }
    }
    private var previewKeyWatch: NSObjectProtocol?

    /// 预览窗口换成和列表一样的玻璃（Views.swift 的 PreviewGlass）。系统换文件、改大小时会重新搭里面的视图：
    /// 预览开着时，每一轮事件处理完、画到屏幕之前都再看一眼（排在系统画屏幕之前），不会先闪一下系统原来的样子
    private var previewStyler: CFRunLoopObserver?
    private func stylePreview(_ p: QLPreviewPanel) {
        if previewStyler == nil {
            let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
                guard QLPreviewPanel.sharedPreviewPanelExists(), let p = QLPreviewPanel.shared(), p.isVisible else { return }
                PreviewGlass.apply(p)
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
            previewStyler = o
        }
        PreviewGlass.apply(p)
    }
    /// 点进了预览里（选字、滚动、拷贝）：这时它拿着键盘不抢回来；↑↓ 换文件、空格 / Esc 关、打字回搜索框照样管用
    private var previewTouched = false

    /// 选中的换了：是文件 / App / 最近拷贝的一条就跟着换，不是就关掉预览
    private func previewFollow() {
        guard previewOpen else { return }
        let us = previewTargets
        if us.isEmpty { closePreview(); return }
        guard us != win.previewURLs else { return }
        win.previewURLs = us
        QLPreviewPanel.shared().reloadData()
        placePreview()
    }

    /// 预览摆在列表右边时它该在哪（屏幕坐标）；nil = 不管，系统自己摆（图标里预览 App、屏幕太窄）
    private var previewFrame: NSRect?
    private var previewWindowWatch: [NSObjectProtocol] = []
    private var placingPreview = false

    /// 系统换一个文件会按内容自己改预览的大小、位置：改回列表右边那块。用户自己拖着挪、拉大小的，就记住用户摆的
    private func placePreview() {
        guard previewFrame != nil, !placingPreview, previewVisible, let p = QLPreviewPanel.shared(),
              !p.styleMask.contains(.fullScreen) else { return }
        if previewTouched && NSEvent.pressedMouseButtons & 1 != 0 { previewFrame = p.frame; syncCovered(); return }
        guard let f = previewFrame, p.frame != f else { return }
        placingPreview = true
        p.setFrame(f, display: true, animate: false)
        placingPreview = false
    }

    private func watchPreviewWindow() {
        guard previewWindowWatch.isEmpty else { return }
        let nc = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            previewWindowWatch.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                if n.object is QLPreviewPanel { self?.placePreview() }
            })
        }
        // 点了预览自己的 ✕：收好了再看（系统收要一小会儿）
        for name in [NSWindow.willCloseNotification, NSWindow.didChangeOcclusionStateNotification] {
            previewWindowWatch.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                guard n.object is QLPreviewPanel else { return }
                for t in [0.05, 0.4] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { self?.previewGone() } }
            })
        }
    }

    /// 预览不是这边关的（点了它自己的 ✕）：列表挪回去，键盘还给启动台
    private func previewGone() {
        guard visible, !previewClosing, !previewVisible, previewFrame != nil || state.listDX != 0 || previewTouched else { return }
        previewFrame = nil
        previewTouched = false
        state.clipSubCovered = false
        unsplitList()
        if state.searchActive { focusSearchField() } else if !win.isKeyWindow { win.makeKey() }
    }

    /// 预览关了：列表挪回搜索框正下面。启动台这时正在收（回车拷贝、打开了文件）就不挪，免得一边淡出一边滑，下次打开直接摆好
    private func unsplitList() {
        guard visible, !previewOpen, state.clipSub == nil, state.listDX != 0 else { return }   // 拆开着：右边的文件列表还在，列表不挪回去
        withAnimation(.smooth(duration: 0.22)) { state.listDX = 0 }
    }

    private func closePreview(refocus: Bool = true) {
        guard previewOpen else { return }   // 没开着，或者正在收：不再叫它收（收到一半再叫一次，系统会反过来把它重新打开，2026-12-12 查到的）
        previewClosing = true
        previewGen += 1
        let gen = previewGen
        state.clipSubCovered = false   // 右边拆开的文件列表露回来
        QLPreviewPanel.shared().orderOut(nil)
        previewTouched = false
        previewFrame = nil
        DispatchQueue.main.async { [weak self] in self?.unsplitList() }   // 等这一下按键做完：接着就收起启动台的不挪
        if refocus && visible { win.makeKey() }
        // 系统收起要 0.25 秒左右：收好了再清要预览的文件；1 秒还开着（被系统又打开了）而启动台已经关了，就再关一次
        var waited = 0.0, again = 0
        func check() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, gen == self.previewGen else { return }   // 这期间又开了新的预览：交给它
                waited += 0.1
                if self.previewVisible && waited < 1 { check(); return }
                self.previewClosing = false
                if self.previewVisible {
                    if !self.visible && again < 2 {
                        again += 1; waited = 0
                        self.previewClosing = true
                        QLPreviewPanel.shared().orderOut(nil)
                        check()
                    }
                    return
                }
                self.win.previewURLs = []
                ClipPreview.clear()   // 最近拷贝的文字、图片预览时写的临时文件
            }
        }
        check()
    }
    private var previewClosing = false   // 叫系统收了，它还在收
    private var previewGen = 0           // 开一次、收一次各加 1：旧的收尾不管新开的预览

    // MARK: 快捷键、接管系统、登录时打开

    func applyGesture() {
        PinchGesture.start()
    }

    func applySpotlight() {
        let d = settings.data
        KeyTap.shared.hotCode = Int64(d.hotKeyCode)
        KeyTap.shared.hotFlags = HotKeyText.cgFlags(d.hotKeyMods)
        KeyTap.shared.onCmdSpace = { [weak self] in self?.showSpotlight() }
        syncMenuKeys()
        KeyTap.shared.ensure()
        // 用的是 ⌘空格 才关掉系统聚焦的 ⌘空格；换成别的键就把 ⌘空格 还给聚焦
        Switcher.symbolic(64, !HotKeyText.isDefault(d.hotKeyCode, d.hotKeyMods))
        if !registerSpaceKey() {
            Switcher.symbolic(64, true)
            Store.log("⌘空格 注册失败，已还给系统聚焦")
        }
        // 点进远程 / 虚拟机后 ⌘空格 交给那边：备用快捷键先撤掉（不然照样被这边截走），出来再装回
        KeyTap.shared.onRemoteChange["spotlight"] = { [weak self] inRemote in
            guard let self else { return }
            if inRemote { HotKeys.unregister(130) } else { self.registerSpaceKey() }
        }
        if KeyTap.shared.remoteEngaged { HotKeys.unregister(130) }
        DispatchQueue.global(qos: .utility).async { _ = SiriAI.spotlightKey }   // 系统「聚焦搜索」设的键先读一遍：替人按的那一下就不用等
    }

    /// 备用的 ⌘空格 快捷键：底层接不到时（没开辅助功能、正在输密码）靠它
    @discardableResult
    private func registerSpaceKey() -> Bool {
        HotKeys.register(130, code: UInt32(settings.data.hotKeyCode), mods: UInt32(settings.data.hotKeyMods), { [weak self] in self?.showSpotlight() })
    }

    // 几个快捷键设成同一个时：搜索 > 最近拷贝 > 截图，排后面的不管；关着的功能不占键

    /// 「最近拷贝」快捷键（默认 ⌥V）：和打开搜索的快捷键一样，底层钩子接，备用快捷键兜底；和打开搜索的设成同一个时不管
    func applyClipKey() {
        let d = settings.data
        let on = d.clipKeyLive
        KeyTap.shared.clipCode = Int64(d.clipHotCode)
        KeyTap.shared.clipFlags = HotKeyText.cgFlags(d.clipHotMods)
        KeyTap.shared.onClip = on ? { [weak self] in self?.showClipboard() } : nil
        if on {
            KeyTap.shared.ensure()
            registerClipKey()
            // 点进远程 / 虚拟机后交给那边：备用快捷键先撤掉，出来再装回
            KeyTap.shared.onRemoteChange["clip"] = { [weak self] inRemote in
                guard let self, self.settings.data.clipHotOn else { return }
                if inRemote { HotKeys.unregister(131) } else { self.registerClipKey() }
            }
            if KeyTap.shared.remoteEngaged { HotKeys.unregister(131) }
        } else {
            KeyTap.shared.onRemoteChange["clip"] = nil
            HotKeys.unregister(131)
        }
    }

    @discardableResult
    private func registerClipKey() -> Bool {
        HotKeys.register(131, code: UInt32(settings.data.clipHotCode), mods: UInt32(settings.data.clipHotMods), { [weak self] in self?.showClipboard() })
    }

    /// 「截图」快捷键（默认 ⇧⌘4）：底层钩子接，备用快捷键兜底；和另外几个快捷键设成同一个时不管。
    /// 和系统截屏的快捷键（⇧⌘3、⇧⌘4、⇧⌘5 这些）撞上时，把系统那个关掉；换成别的键就还回去
    func applyShotKey() {
        let d = settings.data
        let on = d.shotKeyLive
        let sys = on ? ShotKey.systemID(code: d.shotHotCode, mods: d.shotHotMods) : nil
        for id in ShotKey.systemIDs where id != sys && Switcher.held.contains(id) { Switcher.symbolic(id, true) }
        if let sys { Switcher.symbolic(sys, false) }
        KeyTap.shared.shotCode = Int64(d.shotHotCode)
        KeyTap.shared.shotFlags = HotKeyText.cgFlags(d.shotHotMods)
        KeyTap.shared.shotSystem = sys
        KeyTap.shared.onShot = on ? { Shot.shared.start() } : nil
        syncMenuKeys()
        if on {
            KeyTap.shared.ensure()
            AreaPicker.prepare()
            Shot.Shutter.prepare()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Shot.shared.prewarm() }   // 编辑界面的窗口、按钮先备好：第一次截图松手不顿
            Shot.watchMenus()
            registerShotKey()
            // 点进远程 / 虚拟机后交给那边：备用快捷键先撤掉，出来再装回
            KeyTap.shared.onRemoteChange["shot"] = { [weak self] inRemote in
                guard let self else { return }
                if inRemote { HotKeys.unregister(133) } else { self.registerShotKey() }
            }
            if KeyTap.shared.remoteEngaged { HotKeys.unregister(133) }
        } else {
            KeyTap.shared.onRemoteChange["shot"] = nil
            HotKeys.unregister(133)
        }
    }

    @discardableResult
    private func registerShotKey() -> Bool {
        HotKeys.register(133, code: UInt32(settings.data.shotHotCode), mods: UInt32(settings.data.shotHotMods), { Shot.shared.start() })
    }

    func applySwitcher() {
        Switcher.shared.start()   // 一直开着，没有开关；退出启动台+ 时还给系统
    }

    func applyKeyMap() {
        KeyRemap.apply(settings.data.keyMapOn, settings.data.keyMaps)
    }

    func applySmoothScroll() {
        SmoothScroll.shared.apply(smooth: settings.data.smoothScroll, reverse: settings.data.mouseReverse)
        // 启动台那个窗口靠滚轮一格翻一页，要原样的（认滚轮实际往哪转，反向也不管它）；设置、向导、预览这些窗口照样平滑、反向
        SmoothScroll.shared.keepRaw([win, glassWin].compactMap { $0?.windowNumber })
    }

    private var termSource: DispatchSourceSignal?
    private var poweringOff = false
    private var inApplications: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    /// 接管：程序坞里换成启动台+、系统的捏合 / 张开手势交给启动台+（程序坞的设置有变化才重启一次程序坞；触控板的捏合在输入服务里关，不用重启）
    private func engage() {
        guard inApplications else { return }
        let tile = DockTile.install()
        let dock = PinchGesture.dockGestureOn
        if dock { PinchGesture.setDockGesture(false) }
        PinchBlock.hold()
        if tile || dock { DockTile.restartDock(); recheckDockTile(tries: 3) }
    }

    /// 程序坞刚重启时偶尔会把自己的旧设置写回去，把换上的图标冲掉（比如退出后马上又打开）：过一会儿检查，没在就再换一次
    private func recheckDockTile(tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, tries > 0, !self.quitting, self.inApplications else { return }   // 正在退出（图标刚还回去）：别又换上
            if DockTile.install() { DockTile.restartDock(); self.recheckDockTile(tries: tries - 1) }
        }
    }

    /// 带上「恢复默认」：被强制退出、崩溃、卡住时由它把系统的还回去。
    /// 主程序每 0.2 秒给它发一次心跳（一根管子，写不进去也不等）；它自己意外没了就再开一个
    private var guardProcess: Process?
    private var guardPipe: Pipe?
    private var guardStarts: [Date] = []
    private var heartbeat: Timer?
    private var quitting = false
    private func startGuard() {
        // 跟着系统语言起名：恢复默认 / Restore Defaults / Restablecer / استعادة الضبط（同一个文件的几个名字）
        let dir = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS")
        let mine = ["zh": "恢复默认", "es": "Restablecer", "ar": "استعادة الضبط"][Lang.code] ?? "Restore Defaults"
        let names = [mine, "Restore Defaults", "恢复默认"]
        guard let exe = names.map({ dir.appendingPathComponent($0) }).first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            Store.log("找不到守护进程「恢复默认」，意外退出时没人把系统的还回去")
            return
        }
        let now = Date()
        guardStarts = guardStarts.filter { now.timeIntervalSince($0) < 600 }
        guard guardStarts.count < 5 else {
            Store.log("守护进程 10 分钟内没了 5 次，不再重开")
            return
        }
        guardStarts.append(now)
        let pipe = Pipe()
        let p = Process()
        p.executableURL = exe
        p.arguments = ["--guard", "\(getpid())"]
        p.standardInput = pipe
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.guardEnded(p) } }
        do {
            try p.run()
            let fd = pipe.fileHandleForWriting.fileDescriptor
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)   // 它没在读也不等
            _ = fcntl(fd, F_SETNOSIGPIPE, 1)                           // 它没了也不连累主程序
            guardProcess = p
            guardPipe = pipe
        } catch {
            Store.log("守护进程没能启动：\(error.localizedDescription)")
        }
    }

    /// 心跳：每 0.2 秒告诉守护进程「还活着」；卡住那会儿守护进程先把 ⌘Tab、⌘空格、手势还给了系统，缓过来马上接回去
    private func startHeartbeat() {
        guard heartbeat == nil else { return }
        var n = 0
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            let recovered = Stall.tick()
            self?.tellGuard(".")
            n += 1
            if recovered { PinchBlock.ensure() }
            if recovered || n % 5 == 0 { Switcher.reassert(); SwipeGuard.reassert(); KeyTap.shared.refreshRemote() }
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        heartbeat = t
    }

    /// 给守护进程发一个字：. 心跳，x 正在退出，q 都还好了
    private func tellGuard(_ s: String) {
        guard let fd = guardPipe?.fileHandleForWriting.fileDescriptor else { return }
        var b = s.utf8.first ?? 0x2E
        _ = write(fd, &b, 1)
    }

    /// 守护进程自己没了（被结束、崩溃）：主程序还开着就再开一个
    private func guardEnded(_ p: Process) {
        guard !quitting, p === guardProcess else { return }
        guardProcess = nil
        guardPipe = nil
        Store.log("守护进程意外退出了（\(p.terminationStatus)），重新打开")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !self.quitting, self.guardProcess == nil else { return }
            self.startGuard()
        }
    }

    private func disengage(restartDock: Bool) {
        guard inApplications else { return }
        let tile = DockTile.uninstall()
        PinchBlock.release()   // 触控板捏合按设置文件里用户自己选的改回去
        let dock = !PinchGesture.dockGestureOn
        if dock { PinchGesture.setDockGesture(true) }
        if (tile || dock) && restartDock { DockTile.restartDock() }
    }

    /// 欢迎页：第一次装好打开时出来；replay = 设置 → 关于 里点「再看一次介绍」；
    /// updated = 换了新版后打开（第一页是本次更新 news）。最后一页都是赞助
    func showWelcome(replay: Bool, updated: String? = nil, news: [(title: String, items: [String])] = [], newsImage: NSImage? = nil, startPage: Int = 0) {
        hide(animated: false, deactivate: false)
        welcomeWindow?.close()
        if !replay { settings.data.seenVersion = Self.version }   // 新装看过欢迎页：下次打开不当成「刚更新」
        Support.prepareQR()   // 最后一页的收款码先在后台画好
        let vis = (AnyScreen.get).visibleFrame.size
        let size = NSSize(width: 700, height: min(806, vis.height - 40))
        let hc = NSHostingController(rootView: WelcomeView(settings: settings, controller: self, firstRun: !replay,
                                                           updated: updated, news: news, newsImage: newsImage, startPage: startPage))
        hc.sizingOptions = []
        // 第一次打开没有关闭按钮，点「继续」一页页走完；再看一次可以直接关
        let w = WizardWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: replay ? [.titled, .closable, .fullSizeContentView] : [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        w.contentViewController = hc
        w.setContentSize(size)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true   // 背景是系统默认的窗口底色，和设置窗口一样
        w.title = L("欢迎使用启动台+", "Welcome to Launchpad+", "Te damos la bienvenida a Launchpad+", "مرحبًا بك في \u{2066}Launchpad+\u{2069}")
        w.isReleasedWhenClosed = false
        w.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            NotificationCenter.default.post(name: .settingsPaneLeft, object: nil)   // 正在录的快捷键 / 改键停下来
            SettingsStatus.shared.watch("welcome", false)   // 停在权限页直接关窗口：不用再每秒查权限
        }
        welcomeWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

#if PERSONAL
    /// 测试用：照真实的鼠标多选拖一遍（只排进启动台+ 自己的事件队列，不动真的鼠标）。
    /// arg = 选中的几个下标（逗号分开，按住的是第一个）:拖到第几格:停多少秒（默认 0.8）:路上走多少秒（默认 0.4）:落点比那一格的图标中心往右偏多少点（默认 0）
    func testDrag(_ arg: String) {
        let parts = arg.split(separator: ":")
        let picks = parts.first?.split(separator: ",").compactMap { Int($0) } ?? []
        let to = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let hold = parts.count > 2 ? Double(parts[2]) ?? 0.8 : 0.8
        let walk = parts.count > 3 ? Double(parts[3]) ?? 0.4 : 0.4
        let dx = parts.count > 4 ? CGFloat(Double(parts[4]) ?? 0) : 0
        let s = state
        guard visible, let first = picks.first, s.pages.indices.contains(s.currentPage) else { return }
        let page = s.pages[s.currentPage]
        var log = "picks=\(picks) to=\(to) page=\(s.currentPage) count=\(page.count)\n"
        func note(_ t: String) { log += t + " target=\(s.target) dragging=\(s.draggingID.map { ($0 as NSString).lastPathComponent } ?? "nil") lifted=\(s.lifted.count) landing=\(s.landing) picked=\(s.picked.count)\n" }
        func ev(_ type: NSEvent.EventType, _ p: CGPoint) {
            if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: win.frame.height - p.y), modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil,
                                          eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
        }
        if picks.count > 1 { s.picked = Set(picks.compactMap { page.indices.contains($0) ? page[$0].id : nil }) }
        let a = s.geo.center(first), b = CGPoint(x: s.geo.center(to).x + dx, y: s.geo.center(to).y)
        ev(.leftMouseDown, a)
        let steps = max(20, Int(walk * 60))
        let dt = walk / Double(steps)
        for k in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 + Double(k) * dt) {
                let f = CGFloat(k) / CGFloat(steps)
                ev(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
                if k == 1 || k == steps || k % 60 == 0 { DispatchQueue.main.async { note("drag \(k)") } }
            }
        }
        let t0 = 0.05 + walk
        // 停着的时候手也会微微动
        for k in 0..<Int(hold / 0.05) where k > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + t0 + Double(k) * 0.05) {
                ev(.leftMouseDragged, CGPoint(x: b.x + CGFloat(k % 2), y: b.y))
                if k % 4 == 0 { DispatchQueue.main.async { note("hold \(k)") } }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t0 + hold + 0.1) {
            note("before up")
            ev(.leftMouseUp, b)
            DispatchQueue.main.async { note("after up") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t0 + hold + 1.4) {
            note("done")
            for (i, it) in (s.pages.indices.contains(s.currentPage) ? s.pages[s.currentPage] : []).enumerated() {
                log += "\(i) \(s.name(of: it))\(it.folder.map { "  [文件夹 \($0.apps.count) 个]" } ?? "")\n"
            }
            try? log.write(toFile: NSTemporaryDirectory() + "qdt-drag.txt", atomically: true, encoding: .utf8)
        }
    }

    /// 测试用：往启动台+ 自己的事件队列里排一下按键（不动真的键盘）
    static func testKey(_ code: UInt16, _ ch: String, to w: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: w.windowNumber, context: nil, characters: ch, charactersIgnoringModifiers: ch,
                                        isARepeat: false, keyCode: code) {
                NSApp.postEvent(e, atStart: false)
            }
        }
    }
#endif

    /// 欢迎页看完功能介绍（第一次打开、翻到权限页时）：这时才接管系统启动台
    func welcomeChose(login: Bool) {
        var d = settings.data
        d.askedLogin = true
        d.didTakeOver = true
        settings.data = d
        engage()
        if login != LoginItem.isOn { LoginItem.set(login) }
        askPermissionsIfNeeded()   // 系统自己要确认的（读取剪贴板）这时弹，第 2 页的列表跟着打勾
    }

    /// 向导最后一页点「开始使用」「下次一定」：重要权限还没开的，这个版本里不再自动弹权限引导（向导里刚看过）
    func welcomeFinished() {
        if Permissions.missingImportant { settings.data.guideDismissed = Self.version }
        settings.data.seenVersion = Self.version
        welcomeWindow?.close()
    }

    /// 换了新版后第一次打开（自动更新、手动装都算）：弹一次向导，本次更新 → 权限 → 赞助
    private func showWhatsNewIfUpdated() {
        #if !UPDATE_TEST   // 测自动更新时新版本反复打开，不弹
        let seen = settings.data.seenVersion, now = Self.version
        guard inApplications, seen != now, seen.isEmpty || Updater.newer(now, than: seen) else { return }
        settings.data.seenVersion = now   // 只弹这一次
        showWhatsNew(since: seen)
        #endif
    }

    /// 向导第一页的本次更新：拿这一版发布页上的说明，列出比 since 新的几版；since 不知道（以前的版本没记）就只列这一版
    private var whatsNewPending = false   // 正在拿说明：先不弹单独的权限引导，向导里有权限那一页
    private func showWhatsNew(since: String, startPage: Int = 0) {
        whatsNewPending = true
        Updater.notes(for: Self.version) { [weak self] body in
            guard let self else { return }
            let news = Updater.whatsNew(body, after: since, zh: Lang.zh)
            Updater.newsImage(body) { [weak self] image in   // 说明里带的图一起拿下来，放在本次更新上面
                guard let self else { return }
                self.whatsNewPending = false
                self.showWelcome(replay: true, updated: Self.version, news: since.isEmpty ? Array(news.prefix(1)) : news, newsImage: image, startPage: startPage)
            }
        }
    }

    /// 还没问过要不要登录时自动打开（比如以前的版本装过）：问一次；已经开着就不问
    private func askLoginIfNeeded() {
        guard inApplications, !settings.data.askedLogin else { return }
        settings.data.askedLogin = true
        guard !LoginItem.isOn else { return }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("登录 Mac 时自动打开启动台+？", "Open Launchpad+ when you log in?", "¿Abrir Launchpad+ al iniciar sesión?", "هل تريد فتح \u{2066}Launchpad+\u{2069} عند تسجيل الدخول؟")
        a.informativeText = L("打开后会在后台待命，开机后手势、快捷键、⌘Tab 马上就能用。以后可以在设置里更改。",
                              "It waits in the background, so gestures, shortcuts and ⌘Tab work right after you log in. You can change this in Settings.", "Espera en segundo plano, así los gestos, los atajos y ⌘Tab funcionan nada más iniciar sesión. Puedes cambiarlo en Ajustes.", "يعمل في الخلفية لتعمل الإيماءات والاختصارات و\u{2066}⌘Tab\u{2069} فور تسجيل الدخول. يمكنك تغيير ذلك من الإعدادات.")
        a.addButton(withTitle: L("自动打开", "Open at Login", "Abrir al iniciar sesión", "الفتح عند تسجيل الدخول"))
        a.addButton(withTitle: L("不用", "Don’t Open", "No abrir", "عدم الفتح"))
        if a.runModalEsc() == .alertFirstButtonReturn { LoginItem.set(true) }
    }

    /// 需要的权限装好后第一次打开时静默请求一次（要确认的由系统自己弹窗）
    private func askPermissionsIfNeeded() {
        let path = Bundle.main.bundlePath
        guard !settings.data.askedPermissions,
              path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/") else { return }
        Permissions.requestAll()
        settings.data.askedPermissions = true
    }

    /// 改了设置：只重做和改动有关的（以前不管改哪项，快捷键、系统设置、备份全部重做一遍，开关会顿一下）
    private var appliedData: SettingsData?
    private func settingsChanged() {
        let d = settings.data, old = appliedData
        appliedData = d
        applyMenuIcon()
        applyGesture()
        applySwitcher()
        if old == nil || old!.hotKeyCode != d.hotKeyCode || old!.hotKeyMods != d.hotKeyMods { applySpotlight() }
        // 几个快捷键设成同一个时谁让谁，要看另外几个功能开没开：开关变了也重算
        let gates = old == nil || old!.clipHotOn != d.clipHotOn
        if gates || old!.clipHotCode != d.clipHotCode || old!.clipHotMods != d.clipHotMods
            || old!.hotKeyCode != d.hotKeyCode || old!.hotKeyMods != d.hotKeyMods { applyClipKey() }
        if gates || old!.shotHotCode != d.shotHotCode || old!.shotHotMods != d.shotHotMods
            || old!.hotKeyCode != d.hotKeyCode || old!.hotKeyMods != d.hotKeyMods
            || old!.clipHotCode != d.clipHotCode || old!.clipHotMods != d.clipHotMods { applyShotKey() }
        applyKeyMap()
        applySmoothScroll()
        if old == nil || old!.showMenuBar != d.showMenuBar || old!.moreIcons != d.moreIcons {
            updateGeo(for: win?.screen ?? AnyScreen.get)   // 列数行数变了：启动台开着的话马上跟着变
        }
    }

    // MARK: 设置窗口

    @objc func openSettings() {
        hide(animated: false, deactivate: false)
        Sponsors.shared.refresh()   // 上次就停在「赞助」页的，再打开不算换页，要在这里看名单
        if settingsWindow == nil {
            // 和系统设置一样：左边分类、右边内容，窗口大小固定（屏幕小就矮一点），内容多了右边上下滚动
            let hc = NSHostingController(rootView: SettingsView(settings: settings, controller: self))
            hc.sizingOptions = [.minSize]
            let vis = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
            let size = NSSize(width: 715, height: min(620, vis.height - 60))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.contentViewController = hc
            w.setContentSize(size)
            w.toolbarStyle = .unified
            w.title = L("启动台+ 设置", "Launchpad+ Settings", "Ajustes de Launchpad+", "إعدادات \u{2066}Launchpad+\u{2069}")
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
            // 看得见时才去问系统权限、登录项（关了、缩进程序坞、被完全挡住就停，不在后台白白刷新）
            let nc = NotificationCenter.default
            nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { _ in
                SettingsStatus.shared.watch("settings", w.isVisible && w.occlusionState.contains(.visible))
            }
            nc.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                SettingsStatus.shared.watch("settings", false)
                nc.post(name: .settingsPaneLeft, object: nil)
            }
        }
        Support.prepareQR()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        SettingsStatus.shared.watch("settings", true)
    }

    private func checkUpdates() {
        Updater.autoCheck { [weak self] r in self?.offerUpdateWhenIdle(r) }
    }
    /// 启动台开着时先不弹，关了再提醒
    private func offerUpdateWhenIdle(_ r: Updater.Release) {
        if visible {
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.offerUpdateWhenIdle(r) }
            return
        }
        Updater.offer(r)
    }

    private func ask(_ title: String, _ info: String, _ ok: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        a.addButton(withTitle: ok)
        a.addButton(withTitle: L("取消", "Cancel", "Cancelar", "إلغاء"))
        return a.runModalEsc() == .alertFirstButtonReturn
    }

    private var savedNote: String {
        L("想留着现在的排列，先点「备份排列和设置…」。", "To keep your current layout, use Back Up Layout & Settings… first.", "Para conservar la disposición actual, usa antes Copia de seguridad de disposición y ajustes….", "للاحتفاظ بترتيبك الحالي، استخدم «نسخ الترتيب والإعدادات احتياطيًا…» أولًا.")
    }

    /// 把现在的排列和设置存成一个备份文件（默认放桌面）
    func backupLayout() -> String {
        let p = NSSavePanel()
        p.title = L("备份排列和设置", "Back Up Layout & Settings", "Copia de seguridad de disposición y ajustes", "نسخ الترتيب والإعدادات احتياطيًا")
        p.nameFieldStringValue = L("启动台+ 备份 ", "Launchpad+ Backup ", "Copia de Launchpad+ ", "نسخة \u{2066}Launchpad+\u{2069} ") + Self.dayString() + ".json"
        p.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        p.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return "" }
        do {
            try state.exportLayout(to: url)
            return L("已备份到 ", "Backed up to ", "Copia guardada en ", "تم النسخ الاحتياطي إلى ") + (url.path as NSString).abbreviatingWithTildeInPath + " ✅"
        } catch {
            return L("备份失败：", "Backup failed: ", "Error en la copia: ", "فشل النسخ الاحتياطي: ") + error.localizedDescription
        }
    }

    /// 从备份文件恢复排列和设置（默认打开桌面）
    func restoreFromBackup() -> String {
        let p = NSOpenPanel()
        p.title = L("从备份恢复", "Restore from Backup", "Restaurar desde copia", "الاستعادة من نسخة احتياطية")
        p.message = L("选一份之前备份的文件。", "Choose a backup file you saved earlier.", "Elige un archivo de copia que guardaste antes.", "اختر ملف نسخة احتياطية حفظته من قبل.")
        p.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        p.allowedContentTypes = [.json]
        p.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return "" }
        guard ask(L("用这份备份替换现在的排列和设置？", "Replace the current layout and settings with this backup?", "¿Sustituir la disposición y los ajustes actuales por esta copia?", "هل تريد استبدال الترتيب والإعدادات الحالية بهذه النسخة؟"),
                  L("排列和全部设置都换成备份里的。还没装的 App，装好后会回到原来的位置。",
                    "Your layout and all settings are replaced with the backup. Apps that aren’t installed yet go back to their spot once installed.",
                    "La disposición y todos los ajustes se sustituyen por los de la copia. Las apps que aún no están instaladas volverán a su sitio cuando se instalen.",
                    "يُستبدل الترتيب وكل الإعدادات بما في النسخة الاحتياطية. التطبيقات غير المثبتة بعد ستعود إلى مكانها بعد تثبيتها.") + "\n" + savedNote,
                  L("恢复", "Restore", "Restaurar", "استعادة")) else { return "" }
        return state.importLayout(from: url) ? L("已从备份恢复 ✅", "Restored from backup ✅", "Restaurado desde la copia ✅", "تمت الاستعادة من النسخة الاحتياطية ✅")
            : L("这个文件不是启动台+ 的排列备份", "This file isn't a Launchpad+ layout backup", "Este archivo no es una copia de disposición de Launchpad+", "هذا الملف ليس نسخة احتياطية لترتيب \u{2066}Launchpad+\u{2069}")
    }

    private static func dayString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// 设置里的「默认布局」：给新电脑、新用户，不看使用记录
    func resetLayout() -> String {
        guard ask(L("换成默认布局？", "Switch to the default layout?", "¿Cambiar a la disposición predeterminada?", "هل تريد التبديل إلى الترتيب الافتراضي؟"),
                  L("适合新电脑：搜索里屏蔽的 App、实用工具和不常用的系统 App 收进「其他工具」文件夹；终端、快捷指令和其余 App 摆在外面，系统自带的在前，按名称排。",
                    "Best for a new Mac: apps hidden from search, utilities and rarely used Apple apps go into an “Other Tools” folder; Terminal, Shortcuts and all other apps stay outside, Apple apps first, sorted by name.",
                    "Ideal para un Mac nuevo: las apps ocultas en la búsqueda, las utilidades y las apps de Apple poco usadas van a una carpeta “Otras herramientas”; Terminal, Atajos y el resto de apps quedan fuera, primero las de Apple, por nombre.",
                    "مناسب لجهاز Mac جديد: تُوضع التطبيقات المخفية من البحث والأدوات المساعدة وتطبيقات Apple قليلة الاستخدام في مجلد «أدوات أخرى»، ويبقى Terminal والاختصارات وبقية التطبيقات خارجه، تطبيقات Apple أولًا، مرتبة حسب الاسم.") + "\n" + savedNote,
                  L("换成默认布局", "Use Default", "Usar predeterminada", "استخدام الافتراضي")) else { return "" }
        state.resetToDefault()
        return L("已换成默认布局 ✅", "Default layout applied ✅", "Disposición predeterminada aplicada ✅", "تم تطبيق الترتيب الافتراضي ✅")
    }

    /// 设置里的「自适应布局」：给用了一阵的电脑、老用户，按最近 30 天用得多少排；确认框里先说排完的样子
    func usageLayout() -> String {
        let plan = state.usagePlan()
        guard plan.shown >= LauncherState.minUsedApps else {
            return L("这台电脑的使用记录还太少（新电脑或刚装的系统），先用「默认布局」，用一阵再来点这个",
                     "Not enough usage history on this Mac yet (new Mac or fresh system). Use Default Layout for now and try this later",
                     "Este Mac aún tiene poco historial de uso (Mac nuevo o sistema recién instalado). Usa la disposición predeterminada y prueba esto más adelante",
                     "سجل الاستخدام على هذا الـ Mac قليل بعد (جهاز جديد أو نظام مثبت حديثًا). استخدم الترتيب الافتراضي الآن وجرّب هذا لاحقًا")
        }
        let fda = ContentPermission.fullDiskOK
        let shown = plan.shown, folded = plan.folded
        let pagesText = plan.pages.count > 1 ? L("两页", "two pages", "dos páginas", "صفحتين") : L("一页", "one page", "una página", "صفحة واحدة")
        guard ask(L("按使用情况重新排列？", "Arrange by how much you use each app?", "¿Ordenar según cuánto usas cada app?", "هل تريد الترتيب حسب مدى استخدامك لكل تطبيق؟"),
                  L("适合用了一阵的电脑：第一个是「其他」文件夹，放 \(folded) 个最近一个月几乎没用过的和搜索里屏蔽的 App；后面 \(shown) 个按用得多少排，最常用的在最前面，一共\(pagesText)。自己建的文件夹不动。",
                    "Best for a Mac you’ve used for a while. First comes an “Other” folder with \(folded) apps you’ve hardly used in the past month or hidden from search; then \(shown) apps by how much you use them, most used first, on \(pagesText). Your own folders stay as they are.",
                    "Ideal para un Mac que ya llevas tiempo usando. Primero va una carpeta “Otros” con \(folded) apps que casi no has usado en el último mes u ocultas en la búsqueda; después \(shown) apps según cuánto las usas, las más usadas primero, en \(pagesText). Tus carpetas se quedan como están.",
                    "مناسب لجهاز Mac تستخدمه منذ مدة. يأتي أولًا مجلد «أخرى» فيه \(folded) تطبيقًا بالكاد استخدمتها في الشهر الماضي أو مخفية من البحث، ثم \(shown) تطبيقًا حسب مدى استخدامها، الأكثر استخدامًا أولًا، في \(pagesText). مجلداتك تبقى كما هي.")
                  + "\n" + (fda ? L("看的是：屏幕使用时间（每个 App 在前台多久）、每天用过哪些 App、现在开着的 App，都只在本机读取。",
                                     "Based on Screen Time (how long each app is in front), which apps you open each day and which are open now. Read on this Mac only.",
                                     "Se basa en Tiempo de uso (cuánto tiempo está delante cada app), qué apps abres cada día y cuáles están abiertas ahora. Solo se lee en este Mac.",
                                     "يعتمد على مدة استخدام الجهاز (كم يبقى كل تطبيق في المقدمة)، والتطبيقات التي تفتحها كل يوم، والمفتوحة الآن. يُقرأ على هذا الـ Mac فقط.")
                               : L("看的是：每天用过哪些 App、现在开着的 App，都只在本机读取。在「权限」里允许「完全磁盘访问权限」后，还会看屏幕使用时间，排得更准。",
                                   "Based on which apps you open each day and which are open now, read on this Mac only. Allow Full Disk Access in Permissions to also use Screen Time for a better order.",
                                   "Se basa en qué apps abres cada día y cuáles están abiertas ahora, y solo se lee en este Mac. Permite el Acceso total al disco en Permisos para usar también Tiempo de uso y ordenar mejor.",
                                   "يعتمد على التطبيقات التي تفتحها كل يوم والمفتوحة الآن، ويُقرأ على هذا الـ Mac فقط. اسمح بالوصول الكامل إلى القرص في الأذونات لاستخدام مدة استخدام الجهاز أيضًا وترتيب أدق."))
                  + "\n" + savedNote,
                  L("重新排列", "Arrange", "Ordenar", "ترتيب")) else { return "" }
        state.apply(plan.pages, plan.list)
        return L("已按使用情况排好 ✅ 外面 \(shown) 个，「其他」里 \(folded) 个", "Arranged by use ✅ \(shown) apps outside, \(folded) in “Other”", "Ordenado por uso ✅ \(shown) apps fuera, \(folded) en “Otros”", "تم الترتيب حسب الاستخدام ✅ \(shown) تطبيقًا في الخارج و\(folded) في «أخرى»")
    }

    // MARK: 菜单栏右上角的小图标：不用打开启动台也能进设置（显示不显示由系统设置的「菜单栏」管）

    private var statusItem: NSStatusItem?
    /// 设置里点过「在系统设置中管理…」：离开系统设置时菜单栏图标要重放
    var menuIconRecheck = false

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    /// 菜单栏图标拿掉重放一次（程序坞重启后它偶尔会消失）
    private func refreshMenuIcon() {
        if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
        statusItem = nil
        makeStatusItem()
    }

    private func applyMenuIcon() {
        if statusItem == nil { makeStatusItem() }
    }

    private weak var searchMenuItem: NSMenuItem?
    private weak var shotMenuItem: NSMenuItem?
    private var rankMenuItems: [NSMenuItem] = []   // 菜单最后三栏（权限、赞助、关于）：右边依次是感谢榜前三名
    private var rankWatch: AnyCancellable?
    private let menuOpened = MenuOpened()

    /// 感谢榜前三名写在「权限、赞助、关于」三行右边（系统菜单自带的角标），没有那么多人就空着
    private func syncMenuRank(_ list: [Sponsors.Person]) {
        for (i, it) in rankMenuItems.enumerated() {
            it.badge = i < min(list.count, Sponsors.medals.count) ? NSMenuItemBadge(string: "\(Sponsors.medals[i]) \(list[i].shown) \(list[i].money)") : nil
        }
    }

    /// 菜单里「搜索」「截图」旁边标上启动台+ 自己现在的快捷键
    private func syncMenuKeys() {
        let d = settings.data
        if let it = searchMenuItem { setMenuKey(it, code: d.hotKeyCode, mods: d.hotKeyMods) }
        if let it = shotMenuItem { setMenuKey(it, code: d.shotHotCode, mods: d.shotHotMods) }
    }

    private func setMenuKey(_ it: NSMenuItem, code: Int, mods: Int) {
        let key = HotKeyText.key(code)
        guard code == 49 || key.count == 1 else { it.keyEquivalent = ""; return }
        it.keyEquivalent = code == 49 ? " " : key.lowercased()
        var f: NSEvent.ModifierFlags = []
        if mods & cmdKey != 0 { f.insert(.command) }
        if mods & shiftKey != 0 { f.insert(.shift) }
        if mods & optionKey != 0 { f.insert(.option) }
        if mods & controlKey != 0 { f.insert(.control) }
        it.keyEquivalentModifierMask = f
    }

    private func makeStatusItem() {
        // 没装进「应用程序」的不放图标：在别处（安装盘、下载、临时文件夹）放过一次，
        // 系统设置「菜单栏」里的开关就只认那一份，装好的这份拨了没反应
        guard inApplications else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.statusIcon()
        item.button?.toolTip = Lang.app
        let m = NSMenu()   // 系统菜单：磨砂液态玻璃由系统画
        m.autoenablesItems = false
        // 设置左边那 5 栏：点哪个就直接打开设置的哪一页（「通用」旁边标上 ⌘,）
        for pane in SettingsPane.allCases {
            add(m, pane.title) { [weak self] in
                SettingsNav.shared.pane = pane
                self?.openSettings()
            }
            m.items.last?.image = pane.menuIcon
            if pane == .general { m.items.last?.keyEquivalent = "," }
            if pane == .general {
                // 「截图」设置在「通用」页里，菜单里单独一行，标着它的快捷键，点了打开「通用」那页
                add(m, L("截图", "Screenshot", "Captura de pantalla", "لقطة الشاشة")) { [weak self] in
                    SettingsNav.shared.pane = .general
                    self?.openSettings()
                }
                m.items.last?.image = SettingsPane.menuIcon("camera.viewfinder", .red)
                shotMenuItem = m.items.last
            }
            if pane == .search, let it = m.items.last {
                // 系统设置「键盘快捷键 → App 快捷键」里给所有 App 的「搜索」设过快捷键时，会硬盖到这一行上；
                // 名字后面加一个看不见的字，对不上那条，显示的就是启动台+ 自己打开搜索的快捷键
                it.title += "\u{2060}"
                searchMenuItem = it
            }
        }
        syncMenuKeys()
        rankMenuItems = Array(m.items.suffix(3))
        rankWatch = Sponsors.shared.$list.sink { [weak self] in self?.syncMenuRank($0) }
        menuOpened.run = { Sponsors.shared.refresh() }
        m.delegate = menuOpened
        Sponsors.shared.refresh()
        m.addItem(.separator())
        add(m, L("退出启动台+", "Quit Launchpad+", "Salir de Launchpad+", "إنهاء \u{2066}Launchpad+\u{2069}")) { Controller.quit() }
        item.menu = m   // 和别的 App 一样：点一下出菜单
        statusItem = item
    }

    /// 关于启动台+：就是设置里的「关于」（版本和检查更新、功能说明、反馈）
    @objc func showAbout() {
        SettingsNav.shared.pane = .about
        openSettings()
    }

    /// ⌘, ：打开设置的「通用」
    @objc func openGeneralSettings() {
        SettingsNav.shared.pane = .general
        openSettings()
    }

    /// 菜单栏图标：五个圆点拼成的「+」（模板图，深浅色模式自动变色）
    static func statusIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            let d: CGFloat = 4.4, step: CGFloat = 5.6, c: CGFloat = 9
            for (dx, dy) in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)] {
                let x = c + CGFloat(dx) * step - d / 2, y = c + CGFloat(dy) * step - d / 2
                NSBezierPath(ovalIn: NSRect(x: x, y: y, width: d, height: d)).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: 菜单栏

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let am = NSMenu()
        let about = NSMenuItem(title: L("关于启动台+", "About Launchpad+", "Acerca de Launchpad+", "حول \u{2066}Launchpad+\u{2069}"), action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        am.addItem(about)
        am.addItem(.separator())
        let s = NSMenuItem(title: L("设置…", "Settings…", "Ajustes…", "الإعدادات…"), action: #selector(openGeneralSettings), keyEquivalent: ",")
        s.target = self
        am.addItem(s)
        am.addItem(.separator())
        // 系统的「服务」菜单：有了它，启动台+ 在前台时「服务」和「快捷指令」里设的快捷键才管用
        let servicesItem = NSMenuItem(title: L("服务", "Services", "Servicios", "الخدمات"), action: nil, keyEquivalent: "")
        let sm = NSMenu(title: L("服务", "Services", "Servicios", "الخدمات"))
        servicesItem.submenu = sm
        am.addItem(servicesItem)
        NSApp.servicesMenu = sm
        am.addItem(.separator())
        am.addItem(withTitle: L("隐藏启动台+", "Hide Launchpad+", "Ocultar Launchpad+", "إخفاء \u{2066}Launchpad+\u{2069}"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        am.addItem(withTitle: L("隐藏其他", "Hide Others", "Ocultar otros", "إخفاء الآخرين"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        am.addItem(withTitle: L("全部显示", "Show All", "Mostrar todo", "إظهار الكل"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        am.addItem(.separator())
        am.addItem(withTitle: L("退出启动台+", "Quit Launchpad+", "Salir de Launchpad+", "إنهاء \u{2066}Launchpad+\u{2069}"), action: #selector(quitAction), keyEquivalent: "q").target = self
        appItem.submenu = am

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let em = NSMenu(title: L("编辑", "Edit", "Edición", "تحرير"))
        em.addItem(withTitle: L("撤销", "Undo", "Deshacer", "تراجع"), action: Selector(("undo:")), keyEquivalent: "z")
        em.addItem(withTitle: L("重做", "Redo", "Rehacer", "إعادة"), action: Selector(("redo:")), keyEquivalent: "Z")
        em.addItem(.separator())
        em.addItem(withTitle: L("剪切", "Cut", "Cortar", "قص"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        em.addItem(withTitle: L("拷贝", "Copy", "Copiar", "نسخ"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        em.addItem(withTitle: L("粘贴", "Paste", "Pegar", "لصق"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        em.addItem(withTitle: L("全选", "Select All", "Seleccionar todo", "تحديد الكل"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = em

        let winItem = NSMenuItem()
        main.addItem(winItem)
        let wm = NSMenu(title: L("窗口", "Window", "Ventana", "نافذة"))
        wm.addItem(withTitle: L("最小化", "Minimize", "Minimizar", "تصغير"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        wm.addItem(withTitle: L("关闭", "Close", "Cerrar", "إغلاق"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = wm
        NSApp.mainMenu = main
        NSApp.windowsMenu = wm
    }
}

extension Controller: NSDraggingSource {
    /// 只给程序坞「放一个图标」，不给移动 / 删除（免得拖到废纸篓把 App 删了）
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dockDragEnded(at: screenPoint, accepted: !operation.isEmpty)
    }
}

/// 主线程卡住：多久没动静算卡住，守护进程这时把 ⌘Tab、⌘空格、手势交给系统；
/// 卡住那会儿攒下的快捷键、手势缓过来后不再补做（系统已经处理过了）
enum Stall {
    static let limit = 1.0
    private static var lastTick = DispatchTime.now().uptimeNanoseconds
    private static var endedAt: UInt64 = 0
    /// 心跳每 0.2 秒调一次；隔了 limit 以上才轮到，说明刚才卡住了，返回 true
    static func tick() -> Bool {
        let now = DispatchTime.now().uptimeNanoseconds
        let stalled = Double(now &- lastTick) / 1e9 > limit
        if stalled { endedAt = now }
        lastTick = now
        return stalled
    }
    /// 现在是不是正在处理卡住那会儿攒下的（心跳还没轮到，或者刚缓过来 0.3 秒内）
    static var catchingUp: Bool {
        let now = DispatchTime.now().uptimeNanoseconds
        return Double(now &- lastTick) / 1e9 > limit || now &- endedAt < 300_000_000
    }
}

// 「恢复默认」：主程序带着它一起跑，主程序不管怎么没的（正常退出、强制退出、崩溃）它都把接管的再核对一遍、还给系统；
// 主程序卡住（1 秒没心跳）时先把 ⌘Tab、⌘空格、手势还给系统，缓过来由主程序接回去。
// 是崩溃（系统写了崩溃报告）就再把启动台+ 打开，用户自己强制退出的不重开
enum GuardDog {
    private static var parent: pid_t = 0
    private static var lastBeat: UInt64 = 0      // 开机后的时间（睡眠时不走，睡醒不会误判成卡住）
    private static var heard = false             // 收到过心跳才开始盯（老版本、没接管道时不盯）
    private static var quitting = false          // 主程序说「正在退出」
    private static var clean = false             // 主程序说「都还好了」
    private static var gaveBack = false          // 卡住时已经先还给系统了
    private static var appPath = ""              // 启动台+ 装在哪（一开始就记下：自动更新对调后，这个位置上是新版本）

    static func run(parent p: pid_t) -> Never {
        parent = p
        appPath = Bundle.main.bundlePath
        listen()
        let src = DispatchSource.makeProcessSource(identifier: p, eventMask: .exit, queue: .main)
        src.setEventHandler { parentGone() }
        src.resume()
        if kill(p, 0) != 0 { DispatchQueue.main.async { parentGone() } }   // 还没盯上主程序就已经没了：照样还原
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 1, repeating: 0.1, leeway: .milliseconds(20))
        t.setEventHandler { watch() }
        t.resume()
        dispatchMain()
    }

    // MARK: 心跳

    private static var reader: DispatchSourceRead?
    private static func listen() {
        _ = fcntl(0, F_SETFL, fcntl(0, F_GETFL) | O_NONBLOCK)
        let r = DispatchSource.makeReadSource(fileDescriptor: 0, queue: .main)
        r.setEventHandler { if !readBeats() { r.cancel() } }
        r.resume()
        reader = r
    }

    /// 把管子里的都读出来；读到头（主程序那头关了）返回 false
    @discardableResult
    private static func readBeats() -> Bool {
        var buf = [UInt8](repeating: 0, count: 512)
        while true {
            let n = read(0, &buf, buf.count)
            if n == 0 { return false }
            if n < 0 { return errno == EAGAIN || errno == EINTR }
            for b in buf[..<n] {
                if b == UInt8(ascii: "x") { quitting = true }
                if b == UInt8(ascii: "q") { clean = true }
            }
            let now = DispatchTime.now().uptimeNanoseconds
            if gaveBack {
                gaveBack = false
                let gap = Double(now &- lastBeat) / 1e9
                let s = current
                current = nil
                if gap >= 2 {
                    Store.log(String(format: "启动台+ 卡了 %.1f 秒：卡住时 ⌘Tab、⌘空格、手势先交给了系统，缓过来已接回", gap) + (s?.sampled == true ? "（卡在哪记在日志旁边的「卡住现场.txt」）" : ""))
                    if let s { s.keep = true; s.loggedAt = clock(); lastLogged = s.seq }
                } else { s?.drop = true }   // 一晃就过去的不留
                if let s { settle(s) }      // 现场还没写完的，写完再补「卡在：…」那一行
            }
            lastBeat = now
            heard = true
        }
    }

    /// 主程序还在却 1 秒没心跳（卡住了）：先把快捷键、手势还给系统，用户照样能用；退出途中卡 2 秒同样处理。
    /// 卡 2 秒以上的，缓过来时记一条日志
    private static func watch() {
        guard heard, !gaveBack, !gone, kill(parent, 0) == 0 else { return }
        readBeats()   // 先把已经到了的心跳读出来：整台电脑很忙、守护进程自己被拖慢时，可能先轮到这里，把没卡的主程序当成卡住
        let quiet = Double(DispatchTime.now().uptimeNanoseconds &- lastBeat) / 1e9
        guard quiet > (quitting ? 2 : Stall.limit) else { return }
        gaveBack = true
        giveBackKeys(keep: true)
        giveBackGestures()
        if !quitting { snapshotStall() }
        if quitting { Store.log("启动台+ 退出时卡住了，守护进程先把 ⌘Tab、⌘空格、手势还给系统") }
    }

    /// 卡住时主程序正在干什么：用系统的 sample 看 1 秒。每次卡住各取各的，先写进临时文件，互不打断、互不覆盖；
    /// 卡了 2 秒以上的往日志里记一行「卡在：…」，现场挪到日志旁边的「卡住现场.txt」（只留最近一次）；一晃就过去的取完就扔
    private static var stallFile: URL { Store.logURL.deletingLastPathComponent().appendingPathComponent("卡住现场.txt") }
    private final class Snap {
        let seq: Int             // 第几次卡住
        let tmp: URL             // 现场先写在这里
        var sampled = false      // 取了现场（同时在取的太多时不取）
        var done = false         // 现场写完了
        var at: String?          // 从现场里摘出来的「卡在哪」
        var keep = false         // 缓过来了，卡了 2 秒以上：记日志、留现场
        var drop = false         // 缓过来了，一晃就过去：现场不留
        var loggedAt = ""        // 「卡了几秒」那一行是几点记的
        var told = false         // 「卡在：…」记过了
        init(seq: Int) {
            self.seq = seq
            tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("qdt-stall-\(getpid())-\(seq).txt")
        }
    }
    private static var stallSeq = 0          // 一共卡住过几次
    private static var current: Snap?        // 正卡着的这一次
    private static var sampling = 0          // 有几份现场还在写
    private static var lastLogged = 0        // 日志里最后一行「卡了几秒」是第几次的
    private static var savedSeq = 0          // 「卡住现场.txt」里留的是第几次的
    private static func clock() -> String { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: Date()) }

    private static func snapshotStall() {
        stallSeq += 1
        let s = Snap(seq: stallSeq)
        current = s
        // sample 要十几秒才写完。连着卡时上一次的还在写：不打断它，这一次另取一份。
        // 同时最多取两份（再多会把本来就慢的电脑拖得更慢），第三次起只记卡了几秒
        guard sampling < 2 else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        p.arguments = ["\(parent)", "1", "-mayDie", "-file", s.tmp.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        // 现场只留最近一次，所以每次都把「卡在哪」摘一行记进日志：以后翻日志就知道每一次是卡在什么上
        p.terminationHandler = { _ in
            let w = (try? String(contentsOf: s.tmp, encoding: .utf8)).flatMap(stuckSummary)
            DispatchQueue.main.async { sampling -= 1; s.done = true; s.at = w; settle(s) }
        }
        guard (try? p.run()) != nil else { return }
        sampling += 1
        s.sampled = true
    }

    /// 这一次卡住有了新进展（缓过来了、现场写完了）就来一趟：该记的记，现场该留的留、该扔的扔
    private static func settle(_ s: Snap) {
        guard s.done else { return }   // 现场还没写完：写完再来
        if s.drop { try? FileManager.default.removeItem(at: s.tmp); return }
        // 到这里的要么已经缓过来（卡了 2 秒以上），要么还卡着（先记下：一直不缓过来、被强制退出的也留得下）
        if let w = s.at, !s.told {
            s.told = true
            if s.keep { Store.log("卡在：" + w + (s.seq == lastLogged ? "" : "（\(s.loggedAt) 那次的）")) }   // 中间又卡过：写明是哪一次的
            else { Store.log("启动台+ 卡住了还没缓过来，卡在：" + w) }
        }
        guard FileManager.default.fileExists(atPath: s.tmp.path) else { return }
        guard s.seq > savedSeq else { try? FileManager.default.removeItem(at: s.tmp); return }   // 留着的那份比它新
        savedSeq = s.seq
        try? FileManager.default.createDirectory(at: stallFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: stallFile)
        try? FileManager.default.moveItem(at: s.tmp, to: stallFile)
    }

    /// 从 sample 写的现场里摘出主线程卡在哪：我们自己的最后一步 → 它叫的系统那一步 → 最里面等着的那一步
    static func stuckSummary(_ text: String) -> String? {
        var path: [(name: String, mine: Bool)] = []
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // 每个线程开头一行「次数 Thread_编号…」。主线程那行一般带 com.apple.main-thread；
        // 那一秒里它干过好几样事时写的是「Main Thread   DispatchQueue_<multiple>」；都认不出就用第一个线程（主线程排最前）
        let heads = lines.indices.filter { lines[$0].split(separator: " ").dropFirst().first?.hasPrefix("Thread_") == true }
        guard let head = heads.first(where: { lines[$0].contains("com.apple.main-thread") || lines[$0].contains("Main Thread") }) ?? heads.first else { return nil }
        let total = Int(lines[head].split(separator: " ").first ?? "") ?? 0
        for line in lines[(head + 1)..<(heads.first { $0 > head } ?? lines.count)] {   // 到下一个线程为止
            guard !line.isEmpty else { break }
            // 一行：「画树的竖线 次数 名字  (in 哪个库) + 偏移  [地址]」；只要占了一多半次数的那条路（主线程一直停在上面的）
            let body = line.drop { $0 == " " || $0 == "!" || $0 == ":" || $0 == "|" || $0 == "+" }
            guard let sp = body.firstIndex(of: " "), let n = Int(body[..<sp]), n * 2 > total else { continue }
            let rest = body[body.index(after: sp)...]
            guard let cut = rest.range(of: "  (in ") else { continue }
            let name = String(rest[..<cut.lowerBound].prefix(90))
            path.append((name, rest[cut.upperBound...].hasPrefix("QiDongTai)")))
        }
        guard let last = path.last else { return nil }
        // 一多半时间在等下一个事件：没卡在哪一步上（取样时已经缓过来了，或者是整台电脑一起慢）
        if !path.contains(where: { $0.mine && $0.name != "main" }), last.name.hasPrefix("mach_msg") || last.name.contains("CFRunLoop") || last.name.contains("NextEvent") {
            return "主线程闲着在等事件（取样时已经不卡了，或者是整台电脑一起慢）"
        }
        let i = path.lastIndex { $0.mine && $0.name != "main" && !$0.name.hasPrefix("<") } ?? path.lastIndex { $0.mine } ?? 0
        var parts = [path[i].name]
        if i + 1 < path.count { parts.append(path[i + 1].name) }
        if i + 2 < path.count { parts.append(last.name) }
        return parts.joined(separator: " → ")
    }

    // MARK: 主程序没了

    /// 主程序为了权限「退出并重新打开」时留的记号：守护进程看到它就先等新的起来
    private static var relaunchMarker: URL { Store.dir.appendingPathComponent(".relaunching") }
    static func expectRelaunch() { try? Data().write(to: relaunchMarker) }

    private static var gone = false
    private static func parentGone() {
        guard !gone else { return }
        gone = true
        let goneAt = Date()
        readBeats()   // 主程序走之前写的「都还好了」还在管子里，先读出来
        reader?.cancel()
        // 新的启动台+ 已经起来接管了：别去动它的
        if newOneRunning() { exit(0) }
        // 快捷键、滑动、捏合马上还给系统
        giveBackKeys()
        SwipeGuard.restoreIfNeeded()             // 开着启动台时临时关掉的滑动（按设置文件套回去）
        let marker = (try? relaunchMarker.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        try? FileManager.default.removeItem(at: relaunchMarker)
        if let marker, -marker.timeIntervalSinceNow < 30 {
            giveBackGestures()
            // 系统要等守护进程也走了才算「已退出」、才会重新打开，守护进程又在等新的起来，两边互相等，结果谁也不开：
            // 所以这里自己马上开一个新的（-n：系统还当旧的没退完，不加就只是去激活那个已经没了的）
            reopen()
            // 刚自动更新完：新版本第一次打开，多等一会儿（30 秒）；还没起来就换回旧版本
            let updated = Updater.justSwapped
            waitForRelaunch(tries: updated ? 60 : 30, canRollBack: updated)
            return
        }
        // 改键、程序坞图标、捏合手势：正常退出时主程序已经还过，这里再核对一遍（已经还好的不会再动，程序坞不会多重启）；
        // 强制退出、崩溃时就是在这里还
        KeyRemap.restoreIfOn()
        restoreDock()
        if clean {
            checkDock(tries: 3) { exit(0) }
        } else {
            checkDock(tries: 3) {}
            waitForReport(since: goneAt, tries: 16)
        }
    }

    /// 程序坞重启时偶尔会把自己的旧设置写回去，换回的系统 App 又被冲掉：过 2.5 秒看一眼，没还好就再还一次，最多 3 次
    private static func checkDock(tries: Int, then done: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if newOneRunning() { exit(0) }
            CFPreferencesAppSynchronize("com.apple.dock" as CFString)
            let d = AppSettings.shared.data
            if tries > 0, d.didTakeOver, DockTile.isInstalled || !PinchGesture.dockGestureOn {
                Store.log("程序坞把启动台+ 的图标又写回去了，守护进程再还一次")
                restoreDock()
                checkDock(tries: tries - 1, then: done)
            } else {
                done()
            }
        }
    }

    /// 恢复成接管前的样子；keep = 主程序只是卡住，缓过来还要接着用那份记录
    private static func giveBackKeys(keep: Bool = false) {
        for id in [1, 2, 64] + ShotKey.systemIDs { Switcher.symbolic(id, true, keep: keep) }   // ⌘Tab、⌘⇧Tab、⌘空格、截屏
    }

    /// 触控板四指 / 五指捏合、四指滑动：在系统输入服务里改回用户自己选的（马上生效，设置文件不动）
    private static func giveBackGestures() {
        let keys = ["TrackpadFourFingerPinchGesture", "TrackpadFiveFingerPinchGesture",
                    "TrackpadFourFingerVertSwipeGesture", "TrackpadFourFingerHorizSwipeGesture"]
        let vals = keys.map { ($0, TrackpadHID.pref($0)) }
        TrackpadHID.queue.sync { for (k, v) in vals where TrackpadHID.get(k) != v { TrackpadHID.set(k, v) } }
    }

    /// 别的启动台+（不算自己和原来的主程序；进程真的还在才算）
    private static func otherOnes() -> [NSRunningApplication] {
        let me = Bundle.main.bundleIdentifier ?? "com.py.qidongtai"
        return NSRunningApplication.runningApplications(withBundleIdentifier: me).filter {
            let pid = $0.processIdentifier
            return pid != getpid() && pid != parent && !$0.isTerminated && kill(pid, 0) == 0
        }
    }
    private static func newOneRunning() -> Bool { !otherOnes().isEmpty }

    /// 打开一个新的启动台+（-n：系统还当旧的没退完，不加就只是去激活那个已经没了的）
    private static func reopen() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", appPath, "--args", "--relaunched"]
        try? p.run()
    }

    /// 为了权限、自动更新重新打开：守护进程已经开了新的，最多等 15 秒，起来了就交给它；没起来就全部还给系统。
    /// 刚自动更新完：新版本打开 2 秒后会删掉「刚换好」的记录，删了才算起来了（打不开的新版本也会在列表里闪一下，光看在不在会被骗）；
    /// 30 秒还没删：把卡在半路的新版本结束掉，旧版本换回原位再开一次
    private static func waitForRelaunch(tries: Int, canRollBack: Bool = false) {
        if canRollBack ? Updater.pending == nil : newOneRunning() { exit(0) }
        guard tries > 0 else {
            if canRollBack {
                for a in otherOnes() { a.forceTerminate() }
            }
            if canRollBack, Updater.rollback() != nil {
                Store.log("自动更新换上的新版本没能打开，守护进程已换回旧版本并重新打开")
                reopen()
                waitForRelaunch(tries: 30)
                return
            }
            KeyRemap.restoreIfOn()
            restoreDock()
            Store.log("启动台+ 退出后没有重新打开，守护进程已把 ⌘Tab、⌘空格、改键、手势、程序坞还给系统")
            checkDock(tries: 3) { exit(0) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { waitForRelaunch(tries: tries - 1, canRollBack: canRollBack) }
    }

    /// 崩溃时系统几秒内会写一份崩溃报告，强制退出没有：最多等 8 秒看有没有（系统的这时已经还回去了）
    private static func waitForReport(since t: Date, tries: Int) {
        if let r = crashReport(since: t) { crashed(report: r); return }
        guard tries > 0 else {
            Store.log("启动台+ 被强制退出，守护进程已把 ⌘Tab、⌘空格、改键、手势、程序坞还给系统")
            exit(0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { waitForReport(since: t, tries: tries - 1) }
    }

    private static func crashReport(since t: Date) -> String? {
        let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/DiagnosticReports")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.first { u in
            guard u.lastPathComponent.hasPrefix("QiDongTai"), ["ips", "crash"].contains(u.pathExtension) else { return false }
            let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return m > t.addingTimeInterval(-3)
        }?.lastPathComponent
    }

    /// 崩溃了：重新打开（系统的已经还回去了，新开的会重新接管）；10 分钟内崩 3 次就不再重开
    private static func crashed(report: String) {
        let d = UserDefaults.standard, key = "guard.relaunches"
        let now = Date().timeIntervalSince1970
        var recent = (d.array(forKey: key) as? [Double] ?? []).filter { now - $0 < 600 }
        guard recent.count < 3 else {
            Store.log("启动台+ 10 分钟内崩溃了 3 次（崩溃报告 \(report)），不再自动重开，系统的已经还回去了")
            exit(0)
        }
        recent.append(now)
        d.set(recent, forKey: key)
        d.synchronize()
        if newOneRunning() { exit(0) }   // 等崩溃报告的这几秒里已经有新的在跑了（用户自己又打开了）
        Store.log("启动台+ 崩溃了（崩溃报告 \(report)），守护进程重新打开它")
        // 和为了权限重开走同一条路：新开一个（见 reopen），起来了守护进程才走；15 秒没起来会记一条「没有重新打开」，系统的照样都还着
        reopen()
        waitForRelaunch(tries: 30)
    }

    /// 程序坞图标、触控板捏合手势还给系统
    private static func restoreDock() {
        guard AppSettings.shared.data.didTakeOver else { return }
        let tile = DockTile.uninstall()
        PinchBlock.giveBack()   // 触控板捏合按设置文件里用户自己选的改回去
        let dock = !PinchGesture.dockGestureOn
        if dock { PinchGesture.setDockGesture(true) }
        if tile || dock { DockTile.restartDock() }
    }
}

// 打包时自查：`QiDongTai --verify-update 某个.app`，用自动更新同一套办法核对签名（通过退出码是 0）
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--verify-update" {
    if let why = Updater.problem(URL(fileURLWithPath: CommandLine.arguments[2])) {
        print(why)
        exit(1)
    }
    exit(0)
}

if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--guard", let parent = pid_t(CommandLine.arguments[2]) {
    GuardDog.run(parent: parent)
}

// 启动台+ 自己不读系统的「自动隐藏菜单栏」（要在建 App 之前定好）：显示还是藏，由 MenuBarControl 告诉系统。
// 也不要系统的「自动填充」：不然每次光标进搜索框，系统都要看看是不是验证码框，还偷偷新建一个窗口，打开启动台时白费十几毫秒
do {
    let d = UserDefaults.standard
    var args = d.volatileDomain(forName: UserDefaults.argumentDomain)
    args["_HIHideMenuBar"] = false
    args["NSAutoFillHeuristicsEnabled"] = false
    d.removeVolatileDomain(forName: UserDefaults.argumentDomain)
    d.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
}

let app = NSApplication.shared
let controller = Controller()
app.delegate = controller
app.run()

/// 系统提示框：Esc 也能关（2026-12-12 我说「已经是最新版本」按 Esc 关不掉）。
/// 系统只认英文叫「Cancel」的按钮接 Esc：有好几个按钮的，最后那个（「取消」「以后再说」「不用」）接 Esc；
/// 多屏：在启动台里打开的 App，窗口跟到启动台所在的那块屏幕（2026-12-15 我定的：鼠标在哪边，启动台和它打开的 App 就在哪边）。
/// 只管这一下新打开的 App：已经开着的 App 窗口摆在哪是用户自己放的，不动；全屏的、最小化的也不动。
/// 挪窗口用「辅助功能」（启动台+ 本来就要）；窗口比那块屏幕大就缩到放得下，位置按原来在屏幕里的比例摆
enum LaunchFollow {
    private static var target: CGRect?     // 要跟到的那块屏幕（左下角为原点）
    private static var armedAt = Date.distantPast
    // 一个 App 等一路，互不耽误（前一个一直不出窗口的，要等满 8 秒）
    private static let queue = DispatchQueue(label: "qdt.launchfollow", qos: .userInitiated, attributes: .concurrent)
    private static let watch: Void = {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { n in
            guard let t = target, Date().timeIntervalSince(armedAt) < 5,
                  let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app != NSRunningApplication.current, app.activationPolicy != .prohibited else { return }
            target = nil
            let screens = NSScreen.screens.map { (frame: $0.frame, vis: $0.visibleFrame) }
            guard let dst = screens.first(where: { $0.frame == t }), let primaryH = screens.first?.frame.height else { return }
            queue.async { follow(app, to: dst.vis, screens: screens, primaryH: primaryH) }
        }
    }()

    /// 启动台为了打开东西收起来时叫一下：5 秒内新打开的 App 跟到这块屏幕
    static func arm(_ screen: NSScreen?) {
        guard NSScreen.screens.count > 1, AXIsProcessTrusted(), let screen else { target = nil; return }
        _ = watch
        target = screen.frame
        armedAt = Date()
    }

    /// 从启动台点的那个 App 本来就开着（只是切过去，没有新打开的）：不等了，免得这几秒里别处新打开的 App 被挪过来
    static func notNew(_ app: NSRunningApplication) {
        if target != nil, let born = app.launchDate, born < armedAt.addingTimeInterval(-1) { target = nil }
    }

    /// 等它的窗口出来（最多 8 秒），不在目标屏幕上的挪过去；第一个窗口出来后再多看 1.5 秒（有的 App 先出启动画面再出主窗口）
    private static func follow(_ app: NSRunningApplication, to dst: CGRect, screens: [(frame: CGRect, vis: CGRect)], primaryH: CGFloat) {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.3)
        func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
            var v: AnyObject?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
        }
        var done: [AXUIElement] = [], firstAt: Date?
        let start = Date()
        while !app.isTerminated, Date().timeIntervalSince(start) < 8, firstAt.map({ Date().timeIntervalSince($0) < 1.5 }) ?? true {
            for w in attr(ax, kAXWindowsAttribute) as? [AXUIElement] ?? [] where !done.contains(where: { CFEqual($0, w) }) {
                guard (attr(w, kAXSubroleAttribute) as? String) == (kAXStandardWindowSubrole as String),
                      (attr(w, "AXFullScreen") as? Bool) != true, (attr(w, kAXMinimizedAttribute) as? Bool) != true,
                      let pv = attr(w, kAXPositionAttribute), let sv = attr(w, kAXSizeAttribute) else { continue }
                var pos = CGPoint.zero, size = CGSize.zero
                guard CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID(),   // 个别 App 回的不是这种值：不看的话下面会崩
                      AXValueGetValue(pv as! AXValue, .cgPoint, &pos), AXValueGetValue(sv as! AXValue, .cgSize, &size), size.width > 1, size.height > 1 else { continue }
                done.append(w)
                if firstAt == nil { firstAt = Date() }
                // 辅助功能的坐标是左上角为原点：换成和屏幕一样的左下角为原点
                let r = CGRect(x: pos.x, y: primaryH - pos.y - size.height, width: size.width, height: size.height)
                func overlap(_ f: CGRect) -> CGFloat { let i = f.intersection(r); return i.isNull ? 0 : i.width * i.height }
                guard let src = screens.max(by: { overlap($0.frame) < overlap($1.frame) }), src.vis != dst, overlap(dst) < overlap(src.frame) else { continue }
                let w2 = min(size.width, dst.width), h2 = min(size.height, dst.height)
                func ratio(_ v: CGFloat, _ room: CGFloat) -> CGFloat { room > 1 ? min(1, max(0, v / room)) : 0.5 }
                let x = dst.minX + ratio(r.minX - src.vis.minX, src.vis.width - size.width) * (dst.width - w2)
                let y = dst.minY + ratio(r.minY - src.vis.minY, src.vis.height - size.height) * (dst.height - h2)
                var np = CGPoint(x: x.rounded(), y: (primaryH - y - h2).rounded()), ns = CGSize(width: w2, height: h2)
                func put() { if let v = AXValueCreate(.cgPoint, &np) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, v) } }
                put()
                if ns != size, let v = AXValueCreate(.cgSize, &ns) { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, v); put() }
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }
}

/// 随便一块能用的屏幕：主屏幕，没有就第一块；运行中显示器全拔了，用上次那块的尺寸顶着（不崩，接回来就正常）
enum AnyScreen {
    private static var last: NSScreen?
    static var get: NSScreen {
        if let s = NSScreen.main ?? NSScreen.screens.first { last = s; return s }
        return last ?? NSScreen()
    }
}

/// 只有一个按钮的，回车、Esc 都按它（一个按钮只能挂一个键，Esc 另外接）
extension NSAlert {
    func runModalEsc() -> NSApplication.ModalResponse {
        if buttons.isEmpty { addButton(withTitle: L("好", "OK", "Aceptar", "حسنًا")) }
        var monitor: Any?
        if buttons.count > 1 {
            if !buttons.contains(where: { $0.keyEquivalent == "\u{1b}" }) { buttons.last?.keyEquivalent = "\u{1b}" }
        } else {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, e.keyCode == 53, e.window === self.window,
                      e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return e }
                self.buttons.first?.performClick(nil)
                return nil
            }
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        return runModal()
    }
}

/// 向导窗口：有关闭按钮时 Esc 也能关，和点左上角红色按钮一样（再看一次介绍、更新后的向导）。
/// 最后一页的 Esc 是「下次一定」，那页的按钮自己先接（SwiftUI 的取消键比这里先到）
final class WizardWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        if styleMask.contains(.closable) { performClose(sender) } else { super.cancelOperation(sender) }
    }
}

/// 快捷键真的在用吗：功能开着，而且没和排在前面、开着的功能设成同一个键（搜索 > 最近拷贝 > 截图）
extension SettingsData {
    var clipKeyLive: Bool { clipHotOn && !(clipHotCode == hotKeyCode && clipHotMods == hotKeyMods) }
    var shotKeyLive: Bool {
        !(shotHotCode == hotKeyCode && shotHotMods == hotKeyMods)
            && !(clipKeyLive && shotHotCode == clipHotCode && shotHotMods == clipHotMods)
    }
}
