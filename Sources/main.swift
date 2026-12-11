// 程序入口：窗口、显示/隐藏、鼠标键盘触控板、快捷键、拖到程序坞、菜单
import AppKit
import SwiftUI
import Carbon
import ServiceManagement
import Quartz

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

    /// ⌘Y 预览搜索结果里的文件：系统的「快速查看」窗口从这里拿要看哪个文件
    var previewURL: URL?
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
}

extension LauncherWindow: QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURL == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { previewURL as NSURL? }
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
    private let views: [NSView]   // 一起淡的几层（图标窗口、玻璃窗口的根图层），永远同一个透明度
    private var gen = 0
    init(_ v: NSView...) { views = v }
    private var layers: [CALayer] { views.compactMap(\.layer) }

    /// 现在屏幕上看到的透明度（动画半路上也准）
    var shown: CGFloat {
        guard let l = layers.first else { return 0 }
        return CGFloat((l.presentation() ?? l).opacity)
    }

    /// 马上到 value（手指拖着、收起后）
    func set(_ value: CGFloat) {
        stop()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in layers { l.opacity = Float(value) }
        CATransaction.commit()
    }

    /// 停在现在看到的样子（手势接手、反过来走），原来的收尾不再做
    func stop() {
        gen += 1
        let running = layers.filter { $0.animation(forKey: "fade") != nil }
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

    /// 系统「平滑」弹簧（不回弹）淡到 value，d = 看起来的时长
    func fade(to value: CGFloat, spring d: Double, completion: (() -> Void)? = nil) {
        let a = CASpringAnimation(perceptualDuration: d, bounce: 0)
        a.duration = a.settlingDuration
        run(a, to: value, completion)
    }

    /// 按给定的快慢曲线淡到 value（关启动台时先慢后快地离开）
    func fade(to value: CGFloat, duration d: Double, timing: CAMediaTimingFunction, completion: (() -> Void)? = nil) {
        let a = CABasicAnimation()
        a.duration = d
        a.timingFunction = timing
        run(a, to: value, completion)
    }

    private func run(_ a: CABasicAnimation, to value: CGFloat, _ completion: (() -> Void)?) {
        stop()
        let ls = layers
        guard let first = ls.first else { completion?(); return }
        let from = first.opacity
        guard abs(CGFloat(from) - value) > 0.001, a.duration > 0 else { set(value); completion?(); return }
        let g = gen
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.gen == g else { return }   // 半路被停下、换了新动画：原来的收尾不做
            completion?()
        }
        a.keyPath = "opacity"
        a.fromValue = from
        a.toValue = Float(value)
        a.preferredFrameRateRange = Refresh.range(views.first?.window?.screen)
        for l in ls {
            l.opacity = Float(value)
            l.add(a, forKey: "fade")   // 加进去的是一份拷贝，几层用同一个也没事；同一次提交，同时开始
        }
        CATransaction.commit()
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
/// ⌘空格 归启动台+ 时，由这里替你按一下系统的 ⌘空格 把它叫出来；要问的话先放进去再回车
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

    static func pressCmdSpace() { key(49, .maskCommand) }

    /// 收起 Siri AI 的输入条：只给它自己发一下 Esc。Esc 只会关、不会开，它已经关了（窗口还残留在系统列表里）再发也没事。
    /// 以前用系统的 ⌘空格 收：那是个开关，它刚关掉的一瞬间再按一下反而把它又叫出来，盖在启动台上（2026-12-02 截图）
    static func dismissBar() {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.campo").first?.processIdentifier else { return }
        let src = CGEventSource(stateID: .privateState)
        guard let d = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: true),
              let u = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: false) else { return }
        d.postToPid(pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { u.postToPid(pid) }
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

    /// 等输入框出来（最多 1.5 秒），把 text 粘进去回车提问。借一下剪贴板（标成临时的，最近拷贝不记），用完放回原来的
    static func ask(_ text: String, tries: Int = 30) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if !shown {
                if tries > 0 { ask(text, tries: tries - 1) } else { Store.log("问 Siri AI：等了 1.5 秒输入框没出来") }
                return
            }
            let pb = NSPasteboard.general
            let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
            let saved: [NSPasteboardItem] = (pb.pasteboardItems ?? []).map { old in
                let n = NSPasteboardItem()
                for t in old.types { if let d = old.data(forType: t) { n.setData(d, forType: t) } }
                n.setData(Data(), forType: transient)
                return n
            }
            pb.clearContents()
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            item.setData(Data(), forType: transient)
            pb.writeObjects([item])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                key(9, .maskCommand)   // ⌘V
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    key(36, [])        // 回车：提问
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        pb.clearContents()
                        if !saved.isEmpty { pb.writeObjects(saved) }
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
    private var content: NSView!   // 图标、搜索框这一层（背景在它下面）：打开时比背景晚一点出来，关闭时早一点消失
    private var pager: PagerView?  // 图标网格（content 里最下面那层）
    private var gridBox: NSView!   // 包着图标网格的一层：交给 Siri AI 时单独淡掉它（PagerView 自己的透明度留给变糊变暗用）
    private var backdrop: NSView!  // 整屏背景玻璃（LauncherGlass）
    private var appearanceWatch: NSKeyValueObservation?
    private var glassWin: NSWindow!   // 背景玻璃单独一个窗口，垫在图标窗口正下方
    private var handoffBar = false // 这次关启动台是交给 Siri AI 的输入条（搜索框留在原地等它盖上来）
    private var handoffGen = 0
    private lazy var rootFader = LayerFader(win.contentView!, glassWin.contentView!)   // 整屏淡入淡出：图标窗口和玻璃窗口一起（系统图层动画，按显示器最高刷新率跑）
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
        // 系统换了深 / 浅色：背景玻璃浅色模式压深（照系统「着色」），深色模式用默认的
        appearanceWatch = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.systemAppearanceChanged() }
        }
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
        // 常驻待命：不让系统把它判成闲置程序而降速（App Nap），手势和快捷键随时秒响应
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                                                         reason: "随时响应手势和快捷键")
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
        updateGeo(for: NSScreen.main ?? NSScreen.screens[0])
        state.bootstrap()
        makeWindows()
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown,
                                                    .scrollWheel, .keyDown, .flagsChanged, .mouseMoved]) { [weak self] e in
            self?.handle(e) ?? e
        }
        settings.onChange = { [weak self] in self?.settingsChanged() }
        PinchGesture.onUpdate = { [weak self] v in self?.gestureUpdate(v) }
        PinchGesture.onEnd = { [weak self] v, vel in self?.gestureEnd(v, vel) }
        PinchGesture.onSwipe = { [weak self] dir, fingers in self?.systemSwipe(dir, fingers) }
        applyGesture()
        applySwitcher()
        applySpotlight()
        applyClipKey()
        applyAskKey()
        applyKeyMap()
        appliedData = settings.data
        ClipboardHistory.shared.start()
        // 每次启动都接管（退出时会还给系统）
        if settings.data.replaceSystem && settings.data.didTakeOver { engage() }
        startGuard()
        startHeartbeat()
        // 被结束进程（不是正常退出）也要先把系统的还回去再退；卡住了退不掉就 6 秒后直接结束，由守护进程还给系统
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        term.setEventHandler {
            DispatchQueue.main.async { Controller.quit() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
                Store.log("启动台+ 收到退出请求 6 秒还没退完（卡住了），直接结束，由守护进程把系统的还回去")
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
            guard (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.dock" else { return }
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
        // 第一次装好打开：出欢迎页（介绍 + 选哪些接管 + 权限），选完才接管；以后打开一律不弹页面
        if settings.data.replaceSystem && !settings.data.didTakeOver && inApplications {
            showWelcome(replay: false)
        } else {
            lastReplace = settings.data.replaceSystem
            askLoginIfNeeded()
            askPermissionsIfNeeded()
        }
#if PERSONAL
        // 自己电脑上测试用（发布的版本里没有）：从终端发个通知，让启动台打开 / 关掉 / 打开第一个文件夹 / 把 ⌘Tab 面板摆出来两秒，不用手按
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.py.qidongtai.test"), object: nil, queue: .main) { [weak self] n in
            guard let self else { return }
            switch n.object as? String {
            case "show": self.show()
            case "hide": self.hide()
            case "search": self.show(search: true)
            case "folder":
                self.show()
                if let f = self.state.pages.joined().compactMap({ $0.folder }).first { self.state.openFolder(f.id) }
            case "switcher": Switcher.shared.peek()
            case "ask": AskAI.shared.openText()   // 开一个打字问的问 AI 小窗口（每发一次多开一个）
            case "askclose": AskAI.shared.closeAll()
            case "askpaste": AskAI.shared.pasteTest()   // 和在最近那个问 AI 小窗口里按 ⌘V 一样
            case "asktestclose": AskAI.shared.closeTests()
            case let t? where t.hasPrefix("askfiles:"):   // askfiles:要问的话|文件1|文件2…
                let parts = t.dropFirst(9).components(separatedBy: "|")
                AskAI.shared.openTest(files: parts.dropFirst().map { URL(fileURLWithPath: $0) }, question: parts.first ?? "")
            case "select": AskAI.shared.start()   // 和按 ⇧⌘2 一样出框选的十字线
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
            self.layout(on: self.win.screen ?? NSScreen.main ?? NSScreen.screens[0])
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
        // 记下已经允许的权限，换新版时好认出失效的（在后台问，不占主线程）
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            let clipboard = Permissions.clipboardOK   // 剪贴板那项只能在主线程问
            DispatchQueue.global(qos: .utility).async { Permissions.remember(clipboard: clipboard) }
        }
        // 「辅助功能」一打开马上接管 ⌘Tab、⌘空格（不用重启，也不用等）
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { KeyTap.shared.ensure() }
        }
    }

    /// 缺重要权限（辅助功能）、或换了新版后有权限不算数被清掉时，弹一次权限引导；这个版本里点过「以后再说」就不弹
    private func showGuideIfNeeded(force: Bool = false) {
        // 换了新版、旧的「允许」不算数了：先清掉，下面的引导让用户重新允许一次
        let lost = Permissions.clearStale() && Permissions.guideItems.contains { $0.ok() == false }
        guard inApplications, Permissions.missingImportant || lost, force || settings.data.guideDismissed != Self.version,
              welcomeWindow?.isVisible != true else { return }   // 欢迎页开着：权限在它的第 2 页
        if guideWindow == nil {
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
            guideWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        guideWindow?.makeKeyAndOrderFront(nil)
    }

    /// 退出时把接管的都还给系统：程序坞图标、捏合 / 张开手势、⌘Tab、⌘空格
    /// 谁让我们退出：系统设置开了权限后点的「退出并重新打开」，守护进程马上把它重新打开
    @objc func quitAction() {
        // 启动台开着、问 AI 小窗口开着时按 ⌘Q 不退（免得一按把整个启动台+ 关掉）；从菜单里点「退出启动台+」照常退
        if visible || AskAI.shared.hasWindows, NSApp.currentEvent?.type == .keyDown { return }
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
        SwipeGuard.restoreNow()
        DockControl.restore()
        // 只是为了权限重开一下：程序坞图标先不还，免得程序坞连着重启两次、屏幕闪半天；
        // 守护进程马上还捏合手势，再盯 15 秒：新的启动台+ 没起来，就由它把程序坞图标、改键全部还给系统
        if quickRelaunch {
            GuardDog.expectRelaunch()
            return
        }
        KeyRemap.restore()
        if settings.data.replaceSystem && settings.data.didTakeOver { disengage(restartDock: !poweringOff) }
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
        let frame = (NSScreen.main ?? NSScreen.screens[0]).frame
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
        lg.update(tinted: !SystemLook.dark)   // 系统浅色模式：系统「着色」玻璃，和深色模式一样深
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
        // 图标和背景分两层：整个启动台淡入的同时，图标那层再单独淡入，
        // 刚开始还半透明时图标几乎看不见，不会和桌面叠在一起显得发虚，也看不到图标缩放时的位移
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
        content.addSubview(Self.host(content.bounds, LauncherView(s: state)))
        base.addSubview(content)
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
        base.addSubview(host)
        return base
    }

    /// 收起来：不在屏幕上留任何窗口（否则切换全屏 App 时系统会把启动台+ 当成当前 App）
    private func park() {
        progressPacer.stop()
        pagePacer.stop()
        rootFader.set(0)
        content.layer?.removeAllAnimations()
        content.alphaValue = 0
        win.ignoresMouseEvents = true
        win.orderOut(nil)
        glassWin.orderOut(nil)
    }

    /// 玻璃窗口跟着图标窗口：一样大、紧贴在它下面一层
    private func orderGlass() {
        if glassWin.frame != win.frame { glassWin.setFrame(win.frame, display: false) }
        if glassWin.level != win.level { glassWin.level = win.level }
        glassWin.order(.below, relativeTo: win.windowNumber)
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
        if dockReserve && screen == NSScreen.screens.first {
            // 程序坞浮在上面、不占可用区域：按它的厚度预留好，图标不被挡住
            let t = DockControl.thickness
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
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// 焦点显示器：菜单栏亮着的那块（正在用的那块，和系统的聚焦搜索出现在同一块）。问不到就用鼠标所在的
    private func focusedScreen() -> NSScreen {
        if let conn = Self.skyConn, let active = Self.activeDisplay,
           let id = active(conn())?.takeRetainedValue() as String?,
           let s = NSScreen.screens.first(where: { Self.displayUUID($0)?.caseInsensitiveCompare(id) == .orderedSame }) {
            return s
        }
        return screenUnderMouse()
    }
    private typealias ConnFn = @convention(c) () -> Int32
    private typealias ActiveDisplayFn = @convention(c) (Int32) -> Unmanaged<CFString>?
    private static let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static let skyConn: ConnFn? = sky.flatMap { dlsym($0, "SLSMainConnectionID") }.map { unsafeBitCast($0, to: ConnFn.self) }
    private static let activeDisplay: ActiveDisplayFn? = sky.flatMap { dlsym($0, "SLSCopyActiveMenuBarDisplayIdentifier") }.map { unsafeBitCast($0, to: ActiveDisplayFn.self) }
    private static func displayUUID(_ s: NSScreen) -> String? {
        guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let u = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, u) as String
    }

    // MARK: 显示 / 隐藏

    /// ⌘空格：按一下打开启动台，再按一下关掉（和其他打开方式一样，先是方向键选 App）。开在焦点显示器上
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
        show(on: focusedScreen())
    }

    /// 收起浮着的 Siri AI / Siri：Siri AI 和系统一样用 ⌘空格 开关；普通 Siri 把焦点还给原来的 App 它就收起来
    private func closeSiri() {
        if SiriAI.shown {
            // 只有输入条：发 Esc 收（只会关、不会开）；对话页面浮着：和系统一样用 ⌘空格 关
            if SiriAI.chatting { pressSystemCmdSpace() } else { SiriAI.dismissBar() }
        } else if let a = lastOtherApp, !a.isTerminated, a.activate(options: []) {
        } else {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate(options: [])
        }
    }

    /// 替你按一下系统的 ⌘空格（开 / 关 Siri AI）：发在启动台+ 的键盘钩子后面，钩子收不到；备用快捷键会截它，先撤掉。
    /// 27.2 起 Siri AI 只认系统「聚焦搜索」这个快捷键开关（平时被启动台+ 关着）：按的这一下临时打开，0.6 秒后关回去、备用快捷键装回
    private func pressSystemCmdSpace() {
        HotKeys.unregister(130)
        Switcher.symbolic(64, true)
        SiriAI.pressCmdSpace()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.applySpotlight() }
    }

    /// 「最近拷贝」快捷键：按一下打开启动台直接进最近拷贝（开在焦点显示器上），再按一下关掉
    func showClipboard() {
        if editByOption { editByOption = false; state.setEditing(false) }   // 快捷键带 ⌥ 时，按下 ⌥ 那一下图标已进了删除状态：撤掉
        if visible && interactive == nil && state.clipOpen { hide(); return }
        let fresh = !visible
        show(search: true, on: focusedScreen()) { [self] in
            if fresh { state.openedForClips = true }
            state.query = ""
            state.searchField?.stringValue = ""
            state.openClips(animated: !fresh)   // 刚打开：跟启动台一起淡入，不再自己另外动一遍
        }
    }

    /// 下拉算数：交给 Siri AI
    private func pullDone() {
        ScrollEater.start()   // 叫出来这一下就结束了：手指没抬时接着滑、松手后的惯性都不让别的窗口滚
        askSiri(state.searching ? state.query : nil)   // 搜索框里有字：直接拿去问 Siri AI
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
        Switcher.symbolic(64, true)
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
        watchSiriDrag()
        hide(.siri, deactivate: false)
        if let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { SiriAI.ask(t) }
        returnFocusAfterSiri()
    }

    /// 叫出 Siri AI 以后看着它（每 0.15 秒看一眼）：关掉了（Esc、⌘空格、问完），启动台+ 还在前台就把焦点还给原来的 App；
    /// 1.5 秒还没出来也还。点了别的 App（它自己就到前台了）、又打开了启动台，就不管
    private var siriWatch = 0
    private func returnFocusAfterSiri() {
        siriWatch += 1
        let gen = siriWatch, start = Date()
        var seen = false
        func check() {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.15) { [weak self] in
                let up = SiriAI.shown
                DispatchQueue.main.async {
                    guard let self, gen == self.siriWatch, !self.visible else { return }
                    if up { seen = true; check(); return }
                    if !seen && Date().timeIntervalSince(start) < 1.5 { check(); return }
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
    private var siriClosedAt = Date.distantPast   // 打开启动台时上一次替你按 ⌘空格 收起 Siri AI 输入条
    private var cameFromSiriChat = false          // 打开启动台前键盘在 Siri AI 上（对话页面浮着、正在用）：退出启动台时还给它
    private func dismissSiriForShow() {
        // 只按一次收起，0.8 秒内不再按：收起以后它的窗口还会在系统的窗口列表里留一会儿，这时再看一眼会以为它还在，
        // 再按一下就又打开了（2026-12-01 录屏：从启动台切到 Siri AI 搜索框，再捏合回启动台，它收起 → 又冒出来 → 又收起）
        func check() {
            DispatchQueue.global(qos: .userInteractive).async {
                guard SiriAI.shown, !SiriAI.chatting else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.visible, SiriAI.shown, Date().timeIntervalSince(self.siriClosedAt) > 0.8 else { return }
                    self.siriClosedAt = Date()
                    SiriAI.dismissBar()   // 只给它发 Esc：只会关、不会开
                }
            }
        }
        check()
        if Date().timeIntervalSince(siriCalledAt) < 0.6 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { check() } }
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
    func show(search: Bool = false, on screen: NSScreen? = nil, before: (() -> Void)? = nil) {
        if !visible {
            beginShow(on: screen)
            state.openedForSearch = search
            state.searchActive = search
        } else if search {
            enterSearch()
        }
        before?()   // 打开时就要摆好的（比如最近拷贝）：放在淡入之前，跟启动台一起出来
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
        state.searchField?.stringValue = ""
        state.clipOpen = false
        state.searchActive = false
        (state.searchField as? SearchTextField)?.updateCaret()   // 键盘还接在搜索框上，只是光标收起来
    }

    /// 准备好、摆到最前面，但还是透明的（进度 0）。手势会接着一点点把它拉出来。
    /// 开在哪块屏幕：⌘空格 给的是焦点显示器；点程序坞、手势打开的用鼠标所在的那块
    private func beginShow(on target: NSScreen? = nil) {
        systemAppearanceChanged()   // 刚启动时系统还没告诉深浅色，每次打开前再对一下（手势打开也走这里）
        visible = true
        endHandoff()
        stopSiriDragWatch()
        dismissSiriForShow()
        DispatchQueue.main.async { [weak self] in self?.alignSiriBar() }   // 等这块屏幕的布局算好再看
        if SiriAI.available { DispatchQueue.global(qos: .utility).async { SiriAI.poke() } }   // 顺手把歇着的 Siri AI 叫醒：接下来按空格、下拉叫它出来得快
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
        state.prepareForShow()
        let screen = target ?? screenUnderMouse()
        dockReserve = DockControl.willReveal(on: screen)   // 手势打开时等图标清楚了再显示程序坞，跟着一起进退
        if !settings.data.showMenuBar { MenuBarControl.set(shown: false) }   // 不显示菜单栏：一打开就让系统把它藏起来
        layout(on: screen)
        state.rescan()
        state.refreshBadges()
        state.appear.exitScale = SystemLook.reduceMotion ? 1 : 1.05   // 从稍大一点收进来，幅度小、不晃眼
        // 还在收起的半路上又打开：从现在看到的样子接着出来，不先闪没再出来
        if win.isVisible && rootFader.shown > 0.02 { freezeAlpha() } else { setProgress(0) }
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
        content.layer?.removeAllAnimations()   // 手势接手：停掉还在跑的淡入淡出，跟着手指走
        rootFader.set(p)
        content.alphaValue = p   // 图标层再乘一次：手势拉到一半时背景先出来，图标后出来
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
        let from = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        layer.removeAnimation(forKey: "appearScale")
        setScale(to)
        guard !CATransform3DEqualToTransform(from, to) else { return }
        anim.keyPath = "sublayerTransform"
        anim.fromValue = NSValue(caTransform3D: from)
        anim.toValue = NSValue(caTransform3D: to)
        anim.preferredFrameRateRange = Refresh.range(win.screen)   // 按显示器最高刷新率跑
        layer.add(anim, forKey: "appearScale")
    }

    /// 图标层淡入淡出：从现在看到的透明度接着走，按显示器最高刷新率跑
    private func fadeContent(to v: CGFloat, duration: Double, _ timing: CAMediaTimingFunctionName) {
        let a = CABasicAnimation()
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: timing)
        fadeContent(to: v, a)
    }
    /// 用系统「平滑」弹簧淡（d = 看起来的时长）
    private func fadeContent(to v: CGFloat, spring d: Double) {
        let a = CASpringAnimation(perceptualDuration: d, bounce: 0)
        a.duration = a.settlingDuration
        fadeContent(to: v, a)
    }
    private func fadeContent(to v: CGFloat, _ a: CABasicAnimation) {
        guard let layer = content.layer else { content.alphaValue = v; return }
        let from = (layer.presentation() ?? layer).opacity
        layer.removeAnimation(forKey: "fade")
        content.alphaValue = v
        a.keyPath = "opacity"
        a.fromValue = from
        a.toValue = Float(v)
        a.preferredFrameRateRange = Refresh.range(win.screen)
        layer.add(a, forKey: "fade")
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
    /// 交给 Siri AI 的过渡结束（或者半路又打开了启动台）：淡掉的几层马上恢复原样
    private func endHandoff() {
        handoffGen += 1
        for v in [gridBox, backdrop] {
            v?.layer?.removeAnimation(forKey: "handoff")
            v?.layer?.opacity = 1
        }
        if state.handoff {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { state.handoff = false }
        }
    }

    /// 停在现在看到的透明度上（动画进行到一半被打断时用），接下来的动画从这里接着走
    private func freezeAlpha() {
        progressPacer.stop()   // 手指跟随停在现在的样子，接下来交给动画
        if let layer = content.layer {
            let pres = layer.presentation()
            let shown = CGFloat(pres?.opacity ?? layer.opacity)
            let scale = pres?.sublayerTransform ?? layer.sublayerTransform
            layer.removeAllAnimations()
            content.alphaValue = shown
            setScale(scale)
        }
        rootFader.stop()   // 整屏透明度停在现在的样子
    }

    /// 完成显示：从当前进度顺滑地走到完全显示
    private func commitShow() {
        interactive = nil
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        orderGlass()
        revealBars()   // 键盘、点图标打开：和启动台一起出来；手势打开：松手确定打开时还没出来的这时出来
        focusForMode()
        // 手势、开机这类不是直接点到它的情况，系统可能不让它切到前台：没切过去就强制切，
        // 保证按键都到启动台这里（否则 Esc、方向键会落到别的 App 上「哒」一声）
        ensureFront(tries: 6)
        let remain = 1 - state.appear.progress
        freezeAlpha()
        rootFader.fade(to: 1, spring: 0.06 + 0.1 * Double(remain))   // 渐显短一点，少透出后面的桌面
        fadeContent(to: 1, spring: 0.16 + 0.08 * Double(remain))     // 图标比背景晚一点点出来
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
        closePreview(refocus: false)
        visible = false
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
        win.makeFirstResponder(nil)   // 键盘从搜索框上拿下来：输入法拼到一半的字、候选窗跟着收掉
        restoreBars()   // 程序坞、菜单栏和启动台一起退
        // 手指都抬起来以后再还原系统的滑动手势（张开手势关的时候手指还在动）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.releaseSwipeGuardIfIdle() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.visible == false { SwipeGuard.release() }   // 保底：手指一直没抬的信号也还原
        }
        // 键盘焦点马上还给原来的 App，不用等动画
        if deactivate, settingsWindow?.isVisible != true { returnFocus() }
        let finish = { [weak self] in
            guard let self, !self.visible else { return }
            self.park()
            self.state.afterHide()
            self.dockReserve = false
        }
        if style == .instant { finish(); return }
        if style == .siri && handoffBar && !SystemLook.reduceTransparency {
            // 交给 Siri AI 的输入条：图标、背景玻璃、页码点先淡掉，搜索框留在原地不动（它和 Siri AI 的输入条一样大、位置一样）；
            // Siri AI 的输入条用它自己的动画盖上来的那一刻，搜索框才在它下面淡掉，看着像搜索框变成了 Siri AI，中间没有空档。
            // 以前整个启动台 0.2 秒就淡完，Siri AI 要 0.3～0.4 秒才出来，中间空一下（2026-12-01 录屏）
            handoffBar = false
            state.appear.progress = 0
            freezeAlpha()
            win.ignoresMouseEvents = true
            // 退得干脆一点（2026-12-02 我说激活要迅速）：图标 0.18 秒、背景玻璃 0.26 秒（以前 0.3、0.4）
            withAnimation(.smooth(duration: 0.18)) { state.handoff = true }
            fadeLayer(gridBox, to: 0, spring: 0.18)
            fadeLayer(backdrop, to: 0, spring: 0.26)
            handoffGen += 1
            let gen = handoffGen, start = Date()
            func wait() {
                DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.008) { [weak self] in
                    let up = SiriAI.shown
                    DispatchQueue.main.async {
                        guard let self, gen == self.handoffGen, !self.visible else { return }
                        if !up && Date().timeIntervalSince(start) < 0.9 { wait(); return }
                        self.rootFader.fade(to: 0, spring: 0.12) { [weak self] in
                            guard let self, gen == self.handoffGen, !self.visible else { return }
                            finish()
                            self.endHandoff()
                        }
                    }
                }
            }
            wait()
            return
        }
        handoffBar = false
        if style == .siri {
            // 切到 Siri AI：启动台不挪不缩，用系统平滑曲线一次淡掉（图标 0.35 秒，背景玻璃 0.45 秒），按显示器最高刷新率跑。
            // Siri AI 一般按下 0.25～0.35 秒出来（它 23 层，在启动台 19 层上面），正好在淡到一半时盖上来，两边叠着过渡
            state.appear.progress = 0
            freezeAlpha()
            fadeContent(to: 0, spring: 0.35)
            rootFader.fade(to: 0, spring: 0.45, completion: finish)
            return
        }
        let launch = style == .launch
        let p = Double(max(0.2, state.appear.progress))
        let dur = (launch ? 0.22 : 0.16) * p
        state.appear.exitScale = SystemLook.reduceMotion ? 1 : (launch ? 1.12 : 1.05)
        state.appear.progress = 0
        freezeAlpha()   // 正在出来的半路上就关：从现在的样子接着退，不先跳满
        let out = CABasicAnimation()
        out.duration = dur
        out.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.9, 0.6)
        animateScale(to: scaleTransform(0), out)
        fadeContent(to: 0, duration: dur, .easeIn)
        rootFader.fade(to: 0, duration: dur, timing: CAMediaTimingFunction(name: .easeIn), completion: finish)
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

    private func gestureUpdate(_ v: CGFloat) {
        // 没代替系统启动台时，合拢 / 张开手势归系统（系统的手势这时是开着的，两个一起弹就乱了）
        guard settings.data.replaceSystem || interactive != nil else { return }
        // 正在操作远程 / 虚拟机（鼠标点进过它的窗口），或者远程 / 虚拟机全屏在前台：这一下手势整段不管，
        // 这边不开启动台、不放程序坞。远程软件一般不转发触控板手势，键盘（⌘空格、⌘Tab）点进去后照样交给那边
        if interactive == nil && !visible && !gestureUsed && (KeyTap.shared.inRemote || KeyTap.shared.remoteFullScreenFront) {
            gestureUsed = true   // 抬手后才重新判断
            return
        }
        if interactive == nil {
            if gestureUsed { return }
            if !visible {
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
                    beginShow()
                } else if v < -0.15 {
                    // 没打开时张开：显示桌面（和系统一样）
                    gestureUsed = true
                    guard settings.data.replaceSystem else { return }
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
                state.appear.exitScale = SystemLook.reduceMotion ? 1 : 1.05
            } else {
                return
            }
        }
        switch interactive {
        case .showing: setProgress(max(0, min(1, v)), paced: true)
        case .hiding: setProgress(max(0, min(1, 1 + v)), paced: true)
        case nil: return
        }
        // 程序坞、菜单栏的滑出动画系统自己控制，没法跟着手指一点点走：等图标基本看清了（拉到 85%）再出来，
        // 退到 55% 以下再收回去（留一段余量，免得在中间来回跳）
        if dockReserve || settings.data.showMenuBar {
            let p = state.appear.progress
            if p > 0.85 { revealBars() } else if p < 0.55 { restoreBars() }
        }
    }

    private func gestureEnd(_ v: CGFloat, _ vel: CGFloat) {
        gestureUsed = false
        siriUpThisGesture = nil
        releasePinchGuardWhenLifted()
        switch interactive {
        case .showing:
            let p = max(0, min(1, v))
            if vel > 1.2 || (p > 0.33 && vel > -0.8) { commitShow() } else { cancelShow() }
        case .hiding:
            let p = max(0, min(1, -v))
            interactive = nil
            if vel < -1.2 || (p > 0.3 && vel < 0.8) { hide(.dismiss) } else { commitShow() }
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

    private func handle(_ e: NSEvent) -> NSEvent? {
        guard visible else { return e }
        let mine = e.window === win
        switch e.type {
        case .keyDown:
            // 窗口还没完全拿到焦点时，按键可能不带窗口：也算启动台的，免得落空响提示音。
            // 落到预览窗口上的也算启动台的（回车打开、空格 / Esc 关预览、方向键换）
            guard e.window === win || e.window is QLPreviewPanel || (e.window == nil && settingsWindow?.isKeyWindow != true) else { return e }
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
            if e.window is QLPreviewPanel { previewTouched = true }   // 点进了预览里：让它留着键盘，好选字、拷贝
            guard mine else { return e }
            previewTouched = false
            press = nil
            let r = mouseDown(e)
            // 触控屏上的手指（系统把手指点按当成鼠标送来，带着「触摸」的标记）。触控板按下去的点按也带这个标记：
            // 按下时触控板上有手指就是触控板，照访达的规矩（按下拖 = 拉选框），不当触控屏
            press?.touch = e.subtype == .touch && !PinchGesture.fingersDown
            return r
        case .leftMouseDragged:
            guard state.draggingID != nil || press != nil else { return e }
            if e.window === win { mouseDragged(point(e), e) }
            return nil
        case .leftMouseUp:
            guard state.draggingID != nil || press != nil else { return e }
            mouseUp(e.window === win ? point(e) : .zero)
            return nil
        case .rightMouseDown:
            guard e.window === win else { return e }
            rightClick(point(e), e)
            return nil
        case .mouseMoved:
            // 搜索列表：鼠标移到哪条就选哪条。预览开着时不跟（和访达一样只认 ↑↓；不然鼠标在预览上动，底下的列表跟着换）
            if e.window === win, state.searching, !previewOpen, let i = state.spotHit(point(e)), i != state.spotSelected {
                state.spotSelected = i
            } else if e.window === win, state.clipOpen, !state.searching, let i = state.clipHit(point(e)), i != state.clipSelected {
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
            // 最近拷贝打开时：点某一条就拷贝它，点外面就收起
            if s.clipLayout.panel.contains(p) {
                if let i = s.clipHit(p) { s.clipSelected = i; press = Press(point: p, hit: .clipRow(i)) }
            } else {
                s.closeClips()
            }
            return nil
        }
        if s.searching {
            // 搜索列表打开时：点某一条就打开它，点列表外面就清掉搜索
            if s.spotLayout.panel.contains(p) {
                if let i = s.spotHit(p) {
                    s.spotSelected = i
                    if previewOpen && e.clickCount < 2 { s.spotKeyed = true; previewFollow() }   // 预览开着：单击只换预览（和访达一样），双击才打开
                    else { press = Press(point: p, hit: .spotRow(i)) }
                }
            } else {
                closePreview()
                s.query = ""
            }
            return nil
        }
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

    private func mouseDragged(_ p: CGPoint, _ e: NSEvent) {
        if state.draggingID != nil {
            if overDock(p), dragToDock(e) { return }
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
        let inFolder = s.openFolderID != nil
        if inFolder && s.folderGeo.pages < 2 { return }
        if e.hasPreciseScrollingDeltas {
            if !e.momentumPhase.isEmpty { return }
            let flip: CGFloat = naturalDeltas(e) ? 1 : -1   // 换算成手指方向（页面跟着手指走）
            let d = (abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY) * flip
            if e.phase.isEmpty { if !s.searching { wheel(d, inFolder) }; return }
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
                    if e.phase.contains(.ended), Self.pullCommits(swipeSum.y, v, range: 138) {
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
            case 36 where s.searching, 76 where s.searching: s.spotActivate(reveal: true); return nil   // ⌘↩ 在访达中显示；选着「在网上搜索」「问 AI」时是设为默认
            case 16 where s.searching: togglePreview(); return nil   // ⌘Y 预览选中的文件
            case 36 where s.clipOpen, 76 where s.clipOpen: s.clipActivate(); return nil    // 最近拷贝里 ⌘↩ 也是拷贝
            case 123 where s.searching, 124 where s.searching: return e
            case 123: s.goToPage(s.currentPage - 1); return nil
            case 124: s.goToPage(s.currentPage + 1); return nil
            case 12 where !f.contains(.shift) && !f.contains(.option) && !f.contains(.control),
                 13 where !f.contains(.shift) && !f.contains(.option) && !f.contains(.control):
                return nil   // ⌘Q、⌘W：启动台开着时不管用（这时启动台+ 在最前面，顺手一按就把它退了或关了）；关启动台用 Esc，退出从菜单里点
            case 9 where !s.searchActive: enterSearch(); return e   // ⌘V：直接粘贴进搜索框
            case 0 where !s.searchActive && s.draggingID == nil && !f.contains(.shift) && !f.contains(.option):
                s.pickAll(); return nil   // ⌘A：全选这一页（打开的文件夹里就是文件夹里的全部），接着拖就是一起拖
            default: return e
            }
        }
        s.finishLanding()
        if s.draggingID != nil { return nil }
        // 搜索框里
        if s.searchActive {
            if s.searching {
                switch e.keyCode {
                case 125: s.spotMove(1); previewFollow(); return nil
                case 126: s.spotMove(-1); previewFollow(); return nil
                case 36 where f.contains(.option), 76 where f.contains(.option):
                    closePreview(); s.spotActivate(makeDefault: true); return nil   // ⌥↩（⌘↩ 也是）：选着「在网上搜索」「问 AI」时，用它并设为默认（以后排前面）
                case 36, 76: s.spotActivate(); return nil
                case 53 where previewOpen: closePreview(); return nil   // 预览开着：Esc 先关预览
                case 49 where previewOpen || (s.spotKeyed && s.selectedFileURL != nil):
                    togglePreview(); return nil   // 空格：预览开着就关；用 ↑↓ 选到了文件就预览（和访达一样）。没用 ↑↓ 选过就照常打空格
                case 53: escape(); return nil
                default: closePreview(); return typeIntoSearch(e)   // 打字、← → 移动光标
                }
            }
            // 最近拷贝开着：按 1～9 直接拷第几条（小键盘也算；没有那一条就不管，也不当成搜索）
            if s.clipOpen, f.isDisjoint(with: [.control, .option]), let c = e.characters, c.count == 1,
               let n = c.first?.wholeNumberValue, (1...9).contains(n) {
                win.dropInput()
                s.clipActivate(n - 1)
                return nil
            }
            // 还没打字：↑↓ 是最近拷贝
            switch e.keyCode {
            case 125: if s.clipOpen { s.clipMove(1) } else { s.openClips() }; return nil
            case 126: if s.clipOpen { s.clipMove(-1) } else { s.openClips() }; return nil
            case 36, 76, 49:   // 回车或空格：选中这条，粘贴回原来的地方
                if s.clipOpen { s.clipActivate() }
                return nil
            case 53:   // Esc：收起最近拷贝，回到上下左右选 App；用快捷键直接开的最近拷贝就整个关掉
                if s.openedForClips { hide() } else if s.clipOpen || !s.openedForSearch { exitSearch() } else { hide() }
                return nil
            default:
                if s.clipOpen { s.closeClips() }
                return typeIntoSearch(e)
            }
        }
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
        let r = alert.runModal()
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
        var err: NSDictionary?
        NSAppleScript(source: "tell application \"Finder\" to delete (POSIX file \"\(path)\")")?.executeAndReturnError(&err)
        if let err {
            Store.log("删除失败 \(a.name)：\(err)")
            let al = NSAlert()
            al.messageText = L("没能删除“\(a.name)”", "Couldn’t delete “\(a.name)”", "No se pudo eliminar “\(a.name)”", "تعذّر حذف «\(a.name)»")
            al.informativeText = L("可以在访达里手动把它拖到废纸篓。", "You can drag it to the Trash in Finder.", "Puedes arrastrarla a la Papelera en Finder.", "يمكنك سحبه إلى سلة المهملات في Finder.")
            setLevel(.normal)
            al.runModal()
            setLevel(Self.baseLevel)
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
        let r = alert.runModal()
        setLevel(level)
        hide(.dismiss)
        guard n != 0, r == .alertFirstButtonReturn else { return }
        SysCommands.run("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"]) { [weak self] code, msg in
            guard code != 0 else { return }
            let al = NSAlert()
            al.messageText = L("没能清空废纸篓", "Couldn’t empty the Trash", "No se pudo vaciar la Papelera", "تعذّر إفراغ سلة المهملات")
            al.informativeText = msg.contains("-1743")
                ? L("要在「系统设置 → 隐私与安全性 → 自动化」里允许启动台+ 控制「访达」。", "Allow Launchpad+ to control Finder in System Settings → Privacy & Security → Automation.", "Permite que Launchpad+ controle Finder en Ajustes del Sistema → Privacidad y seguridad → Automatización.", "اسمح لـ \u{2066}Launchpad+\u{2069} بالتحكم في Finder من إعدادات النظام ← الخصوصية والأمن ← الأتمتة.")
                : L("可以在程序坞里右键点废纸篓，选「清空废纸篓」。", "You can right-click the Trash in the Dock and choose Empty Trash.", "Puedes hacer clic derecho en la Papelera del Dock y elegir Vaciar Papelera.", "يمكنك النقر بزر الماوس الأيمن على سلة المهملات في Dock واختيار إفراغ سلة المهملات.")
            NSApp.activate()
            al.runModal()
            self?.returnFocus()
        }
    }

    // MARK: 预览（系统的「快速查看」）：搜索结果里的文件按 ⌘Y（↑↓ 选过后也可以按空格），图标里方向键选中的 App 按空格

    private var previewOpen: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    /// 要预览的：搜索时是选中的文件，图标里是方向键选中的 App
    private var previewTarget: URL? { state.searching ? state.selectedFileURL : state.selectedAppURL }

    private func togglePreview() {
        if previewOpen { closePreview(); return }
        guard let u = previewTarget, let p = QLPreviewPanel.shared() else { return }
        previewTouched = false
        win.previewURL = u
        p.orderFront(nil)   // 不抢键盘：↑↓ 换文件、接着打字都还在搜索框
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)   // 启动台在很高的一层，预览要在它和菜单栏上面
        p.reloadData()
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
    /// 点进了预览里（选字、滚动、拷贝）：这时它拿着键盘不抢回来；↑↓ 换文件、空格 / Esc 关、打字回搜索框照样管用
    private var previewTouched = false

    /// 选中的换了：是文件 / App 就跟着换，不是就关掉预览
    private func previewFollow() {
        guard previewOpen else { return }
        if let u = previewTarget {
            win.previewURL = u
            QLPreviewPanel.shared().reloadData()
        } else {
            closePreview()
        }
    }

    private func closePreview(refocus: Bool = true) {
        guard previewOpen else { return }
        QLPreviewPanel.shared().orderOut(nil)
        win.previewURL = nil
        previewTouched = false
        if refocus && visible { win.makeKey() }
    }

    // MARK: 快捷键、接管系统、登录时打开

    private var lastReplace: Bool?

    func applyGesture() {
        PinchGesture.start()
    }

    func applySpotlight() {
        let d = settings.data
        KeyTap.shared.hotCode = Int64(d.hotKeyCode)
        KeyTap.shared.hotFlags = HotKeyText.cgFlags(d.hotKeyMods)
        KeyTap.shared.onCmdSpace = d.spotlightOn ? { [weak self] in self?.showSpotlight() } : nil
        syncMenuKeys()
        if d.spotlightOn { KeyTap.shared.ensure() }
        if d.spotlightOn {
            // 用的是 ⌘空格 才关掉系统聚焦的 ⌘空格；换成别的键就把 ⌘空格 还给聚焦
            Switcher.symbolic(64, !HotKeyText.isDefault(d.hotKeyCode, d.hotKeyMods))
            if !registerSpaceKey() {
                Switcher.symbolic(64, true)
                Store.log("⌘空格 注册失败，已还给系统聚焦")
            }
            // 点进远程 / 虚拟机后 ⌘空格 交给那边：备用快捷键先撤掉（不然照样被这边截走），出来再装回
            KeyTap.shared.onRemoteChange["spotlight"] = { [weak self] inRemote in
                guard let self, self.settings.data.spotlightOn else { return }
                if inRemote { HotKeys.unregister(130) } else { self.registerSpaceKey() }
            }
            if KeyTap.shared.inRemote { HotKeys.unregister(130) }
        } else {
            KeyTap.shared.onRemoteChange["spotlight"] = nil
            HotKeys.unregister(130)
            Switcher.symbolic(64, true)
        }
    }

    /// 备用的 ⌘空格 快捷键：底层接不到时（没开辅助功能、正在输密码）靠它
    @discardableResult
    private func registerSpaceKey() -> Bool {
        HotKeys.register(130, code: UInt32(settings.data.hotKeyCode), mods: UInt32(settings.data.hotKeyMods), { [weak self] in self?.showSpotlight() })
    }

    /// 「最近拷贝」快捷键（默认 ⌥V）：和打开搜索的快捷键一样，底层钩子接，备用快捷键兜底；和打开搜索的设成同一个时不管
    func applyClipKey() {
        let d = settings.data
        let on = d.clipHotOn && !(d.clipHotCode == d.hotKeyCode && d.clipHotMods == d.hotKeyMods)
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
            if KeyTap.shared.inRemote { HotKeys.unregister(131) }
        } else {
            KeyTap.shared.onRemoteChange["clip"] = nil
            HotKeys.unregister(131)
        }
    }

    @discardableResult
    private func registerClipKey() -> Bool {
        HotKeys.register(131, code: UInt32(settings.data.clipHotCode), mods: UInt32(settings.data.clipHotMods), { [weak self] in self?.showClipboard() })
    }

    /// 「截图问 AI」快捷键（默认 ⇧⌘2）：底层钩子接，备用快捷键兜底；和另外两个快捷键设成同一个时不管
    func applyAskKey() {
        let d = settings.data
        let on = d.askOn && !(d.askHotCode == d.hotKeyCode && d.askHotMods == d.hotKeyMods) && !(d.askHotCode == d.clipHotCode && d.askHotMods == d.clipHotMods)
        KeyTap.shared.askCode = Int64(d.askHotCode)
        KeyTap.shared.askFlags = HotKeyText.cgFlags(d.askHotMods)
        KeyTap.shared.onAsk = on ? { AskAI.shared.start() } : nil
        syncMenuKeys()
        AskAI.shared.openSettings = { [weak self] in
            SettingsNav.shared.pane = .search
            self?.openSettings()
        }
        if on {
            KeyTap.shared.ensure()
            registerAskKey()
            // 点进远程 / 虚拟机后交给那边：备用快捷键先撤掉，出来再装回
            KeyTap.shared.onRemoteChange["ask"] = { [weak self] inRemote in
                guard let self, self.settings.data.askOn else { return }
                if inRemote { HotKeys.unregister(132) } else { self.registerAskKey() }
            }
            if KeyTap.shared.inRemote { HotKeys.unregister(132) }
        } else {
            KeyTap.shared.onRemoteChange["ask"] = nil
            HotKeys.unregister(132)
        }
    }

    @discardableResult
    private func registerAskKey() -> Bool {
        HotKeys.register(132, code: UInt32(settings.data.askHotCode), mods: UInt32(settings.data.askHotMods), { AskAI.shared.start() })
    }

    func applySwitcher() {
        settings.data.switcherOn ? Switcher.shared.start() : Switcher.shared.stop()
    }

    func applyKeyMap() {
        KeyRemap.apply(settings.data.keyMapOn, settings.data.keyMaps)
    }

    /// 替代 / 还原系统启动台：程序坞图标 + 系统捏合手势（只在装进「应用程序」后才做）
    func takeOver(_ on: Bool) {
        lastReplace = on
        guard inApplications else { return }
        on ? engage() : disengage(restartDock: true)
        if on && !settings.data.didTakeOver { settings.data.didTakeOver = true }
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
            guard let self, tries > 0, self.settings.data.replaceSystem, self.inApplications else { return }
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

    /// 第一次在「应用程序」里打开时问一下要不要替代系统启动台（装在别人电脑上也不会擅自改）
    /// 欢迎页：第一次装好打开时出来；replay = 设置 → 关于 里点「再看一次介绍」（开关马上生效，和设置里一样）
    func showWelcome(replay: Bool) {
        hide(animated: false, deactivate: false)
        welcomeWindow?.close()
        let vis = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame.size
        let size = NSSize(width: 700, height: min(760, vis.height - 60))
        let hc = NSHostingController(rootView: WelcomeView(settings: settings, controller: self, firstRun: !replay, height: size.height))
        hc.sizingOptions = []
        // 第一次打开没有关闭按钮：要选「继续」或「全都不用」；再看一次可以直接关
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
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
        }
        welcomeWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// 欢迎页第 1 页选好了（第一次打开时）：按开关接管；skipAll =「全都不用」，什么都不接管、关掉欢迎页
    func welcomeChose(skipAll: Bool, login: Bool) {
        var d = settings.data
        d.askedLogin = true
        d.didTakeOver = true
        if skipAll {
            d.replaceSystem = false
            d.spotlightOn = false
            d.clipHotOn = false
            d.askOn = false
            d.switcherOn = false
            d.keyMapOn = false
        }
        let replace = d.replaceSystem
        settings.data = d
        if replace { takeOver(true) } else { lastReplace = false }
        if skipAll { welcomeWindow?.close(); return }
        if login != LoginItem.isOn { LoginItem.set(login) }
        askPermissionsIfNeeded()   // 系统自己要确认的（读取剪贴板）这时弹，第 2 页的列表跟着打勾
    }

    /// 欢迎页点「开始使用」：重要权限还没开的，这个版本里不再自动弹权限引导（欢迎页刚看过）
    func welcomeFinished() {
        if Permissions.missingImportant { settings.data.guideDismissed = Self.version }
        welcomeWindow?.close()
    }

    /// 还没问过要不要登录时自动打开（比如以前的版本装过）：问一次；已经开着就不问
    private func askLoginIfNeeded() {
        guard inApplications, !settings.data.askedLogin else { return }
        settings.data.askedLogin = true
        guard !LoginItem.isOn else { return }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("登录 Mac 时自动打开启动台+？", "Open Launchpad+ when you log in?", "¿Abrir Launchpad+ al iniciar sesión?", "هل تريد فتح \u{2066}Launchpad+\u{2069} عند تسجيل الدخول؟")
        a.informativeText = L("打开后会在后台待命，开机后手势、⌘空格、⌘Tab 马上就能用。以后可以在设置里更改。",
                              "It waits in the background, so gestures, ⌘Space and ⌘Tab work right after you log in. You can change this in Settings.", "Espera en segundo plano, así los gestos, ⌘Espacio y ⌘Tab funcionan nada más iniciar sesión. Puedes cambiarlo en Ajustes.", "يعمل في الخلفية لتعمل الإيماءات و⌘مسافة و\u{2066}⌘Tab\u{2069} فور تسجيل الدخول. يمكنك تغيير ذلك من الإعدادات.")
        a.addButton(withTitle: L("自动打开", "Open at Login", "Abrir al iniciar sesión", "الفتح عند تسجيل الدخول"))
        a.addButton(withTitle: L("不用", "Don’t Open", "No abrir", "عدم الفتح"))
        if a.runModal() == .alertFirstButtonReturn { LoginItem.set(true) }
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
    private func systemAppearanceChanged() {
        (backdrop as? LauncherGlass)?.update(tinted: !SystemLook.dark)
    }

    private func settingsChanged() {
        let d = settings.data, old = appliedData
        appliedData = d
        applyMenuIcon()
        applyGesture()
        applySwitcher()
        if old == nil || old!.spotlightOn != d.spotlightOn || old!.hotKeyCode != d.hotKeyCode || old!.hotKeyMods != d.hotKeyMods { applySpotlight() }
        if old == nil || old!.clipHotOn != d.clipHotOn || old!.clipHotCode != d.clipHotCode || old!.clipHotMods != d.clipHotMods
            || old!.hotKeyCode != d.hotKeyCode || old!.hotKeyMods != d.hotKeyMods { applyClipKey() }
        if old == nil || old!.askOn != d.askOn || old!.askHotCode != d.askHotCode || old!.askHotMods != d.askHotMods
            || old!.hotKeyCode != d.hotKeyCode || old!.hotKeyMods != d.hotKeyMods || old!.clipHotCode != d.clipHotCode || old!.clipHotMods != d.clipHotMods { applyAskKey() }
        applyKeyMap()
        if let last = lastReplace, last != d.replaceSystem { takeOver(d.replaceSystem) }
        if old == nil || old!.showMenuBar != d.showMenuBar || old!.moreIcons != d.moreIcons {
            updateGeo(for: win?.screen ?? NSScreen.main ?? NSScreen.screens[0])   // 列数行数变了：启动台开着的话马上跟着变
        }
    }

    // MARK: 设置窗口

    @objc func openSettings() {
        hide(animated: false, deactivate: false)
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
        return a.runModal() == .alertFirstButtonReturn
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
                  L("适合新电脑、刚开始用：搜索里屏蔽的 App、实用工具和不常用的系统 App 放进一个「其他工具」文件夹（放满一页）；终端、快捷指令和其余 App 摆在外面，系统自带的在前，按名称排列。",
                    "Best for a new Mac: apps hidden from search, utilities and rarely used Apple apps fill one “Other Tools” folder (one full page); Terminal, Shortcuts and all other apps stay outside, Apple apps first, sorted by name.",
                    "Ideal para un Mac nuevo: las apps ocultas en la búsqueda, las utilidades y las apps de Apple poco usadas llenan una carpeta “Otras herramientas” (una página completa); Terminal, Atajos y el resto de apps quedan fuera, primero las de Apple, por nombre.",
                    "مناسب لجهاز Mac جديد: تُوضع التطبيقات المخفية من البحث والأدوات المساعدة وتطبيقات Apple قليلة الاستخدام في مجلد واحد باسم «أدوات أخرى» (صفحة كاملة)، ويبقى Terminal والاختصارات وبقية التطبيقات خارجه، تطبيقات Apple أولًا، مرتبة حسب الاسم.") + "\n" + savedNote,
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
                  L("适合用了一阵的电脑。排完是这样：第一个是「其他」文件夹，放 \(folded) 个最近一个月几乎没用过的 App 和搜索里屏蔽的 App；后面 \(shown) 个按用得多少排，最常用的在最前面，一共\(pagesText)。自己建的文件夹原样保留。",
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
    private weak var askMenuItem: NSMenuItem?

    /// 菜单里「搜索」「问 AI」旁边标上启动台+ 自己现在的快捷键（打开搜索、截图问 AI；功能关着就不标）
    private func syncMenuKeys() {
        let d = settings.data
        if let it = searchMenuItem { setMenuKey(it, on: d.spotlightOn, code: d.hotKeyCode, mods: d.hotKeyMods) }
        if let it = askMenuItem { setMenuKey(it, on: d.askOn, code: d.askHotCode, mods: d.askHotMods) }
    }

    private func setMenuKey(_ it: NSMenuItem, on: Bool, code: Int, mods: Int) {
        let key = HotKeyText.key(code)
        guard on, code == 49 || key.count == 1 else { it.keyEquivalent = ""; return }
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
        // 设置左边那 5 栏：点哪个就直接打开设置的哪一页（「通用」旁边标上 ⌘,）；「搜索」下面多一行「问 AI」
        for pane in SettingsPane.allCases {
            add(m, pane.title) { [weak self] in
                SettingsNav.shared.pane = pane
                self?.openSettings()
            }
            m.items.last?.image = pane.menuIcon
            if pane == .general { m.items.last?.keyEquivalent = "," }
            if pane == .search, let it = m.items.last {
                // 系统设置「键盘快捷键 → App 快捷键」里给所有 App 的「搜索」设过快捷键时，会硬盖到这一行上；
                // 名字后面加一个看不见的字，对不上那条，显示的就是启动台+ 自己打开搜索的快捷键
                it.title += "\u{2060}"
                searchMenuItem = it
                // 「问 AI」设置在「搜索」页里，菜单里照样单独一行「截图问 AI」，标着它的快捷键，点了打开「搜索」那页
                add(m, L("截图问 AI", "Screenshot Ask AI", "Captura a la IA", "لقطة إلى الذكاء الاصطناعي")) { [weak self] in
                    SettingsNav.shared.pane = .search
                    self?.openSettings()
                }
                m.items.last?.image = SettingsPane.menuIcon("sparkles", .purple)
                askMenuItem = m.items.last
            }
        }
        syncMenuKeys()
        m.addItem(.separator())
        add(m, L("退出启动台+", "Quit Launchpad+", "Salir de Launchpad+", "إنهاء \u{2066}Launchpad+\u{2069}")) { Controller.quit() }
        item.menu = m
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

    struct GuideSection: Hashable {
        let title: String
        let lines: [String]
    }

    /// 「关于」里的功能说明（中文、英文、西语、阿语各一份，按系统语言挑）：一行一件事，大白话，不讲细节
    static var guideIntro: String { ["zh": guideIntroZh, "es": guideIntroEs, "ar": guideIntroAr][Lang.code] ?? guideIntroEn }
    static var guide: [GuideSection] { ["zh": guideZh, "es": guideEs, "ar": guideAr][Lang.code] ?? guideEn }

    private static let guideIntroZh = "启动台回来了，顺手带上搜索、⌘Tab 和最近拷贝。需要 macOS 27 或更新版本。"
    private static let guideZh: [GuideSection] = [
        GuideSection(title: "打开", lines: [
            "拇指加三指捏一下打开，张开就关",
            "按 ⌘空格 或点程序坞里的图标也行",
        ]),
        GuideSection(title: "整理", lines: [
            "拖图标换位置，叠到另一个上面就成了文件夹",
            "想删 App：按住 Option，点图标上的 ✕",
        ]),
        GuideSection(title: "搜索", lines: [
            "打开直接打字，App、文件、设置、网页都能找",
            "算数、换算单位也行；打「锁屏」「关机」回车就执行",
            "↑↓ 选到文件按空格预览，和访达一样：↑↓ 换文件，能点进去选字、拷贝",
            "想搜备忘录、邮件、信息，先去 设置 → 搜索 里允许",
        ]),
        GuideSection(title: "Siri AI", lines: [
            "按空格或两指往下滑，换成 Siri AI",
            "打了字再两指往下滑，这句话直接交给它回答",
        ]),
        GuideSection(title: "最近拷贝", lines: [
            "按 ⌥V，最近拷过的 9 样都在，选一个回车就能再用",
        ]),
        GuideSection(title: "问 AI", lines: [
            "在 设置 → 搜索 →「问 AI」打开，填上自己的 AI 接口",
            "按 ⇧⌘2 框一块屏幕，打一句想问的，答案出在小窗口里",
            "按了 ⇧⌘2 不框，直接按回车或空格：不截图，打开小窗口打字问",
            "最多同时开 2 个小窗口，开在右上角：第一个贴着屏幕右边，第二个在它左边；⌘W 关一个，⌥⌘W 全关；小窗口开着时 ⌘Q 不会退出启动台+",
            "小窗口里 ⌘V 或拖进来能加图片和文件（一次几个都行）：文字、代码、PDF、Word 都行，加了密码的不行",
            "AI 写的文件出在小卡片里：点「存到下载」就存好，也能直接拖到桌面",
            "不用截图的：在搜索框里打字，选「问 AI」那一行；按 ⌘↩ 以后它排前面",
        ]),
        GuideSection(title: "⌘Tab", lines: [
            "只列开着窗口的 App；按住 ⌘ 再按 Q，关掉选中的那个",
        ]),
        GuideSection(title: "键盘映射", lines: [
            "让一个键当另一个键用，比如大写锁定当回车",
        ]),
        GuideSection(title: "还原", lines: [
            "退出启动台+，电脑就回到原来的样子",
            "除了检查更新不联网，不收集任何数据",
        ]),
    ]

    private static let guideIntroEn = "Launchpad is back on your Mac, with search, ⌘Tab and Recent Copies built in. Needs macOS 27 or later."
    private static let guideEn: [GuideSection] = [
        GuideSection(title: "Open", lines: [
            "Pinch with your thumb and three fingers to open; spread to close",
            "⌘Space or the Dock icon works too",
        ]),
        GuideSection(title: "Arrange", lines: [
            "Drag icons to move them; drop one on another to make a folder",
            "To delete an app, hold Option and click its ✕",
        ]),
        GuideSection(title: "Search", lines: [
            "Just start typing: apps, files, settings and the web",
            "It does math and unit conversions; type “Lock Screen” or “Shut Down” and press Return",
            "Pick a file with ↑↓ and press Space to preview it, just like Finder: ↑↓ switches files, and you can click in to select and copy text",
            "For Notes, Mail and Messages, allow it in Settings → Search first",
        ]),
        GuideSection(title: "Siri AI", lines: [
            "Press Space or swipe down with two fingers for Siri AI",
            "Typed something? Swipe down with two fingers and Siri AI answers it",
        ]),
        GuideSection(title: "Recent Copies", lines: [
            "Press ⌥V for your last 9 copies; pick one and press Return to use it again",
        ]),
        GuideSection(title: "Ask AI", lines: [
            "Turn it on in Settings → Search → Ask AI and enter your own AI service",
            "Press ⇧⌘2, drag a box on the screen and ask; the answer appears in a small window",
            "Press ⇧⌘2, then Return or Space without dragging, to just open the window and type",
            "Up to 2 windows at once, at the top right: the first against the right edge, the second to its left. ⌘W closes one, ⌥⌘W closes them all; while one is open, ⌘Q won’t quit Launchpad+",
            "In the window, ⌘V or drag in images and files, several at once: text, code, PDF and Word (not password-protected ones)",
            "Files the AI writes appear as cards: click Save to Downloads, or drag one to the desktop",
            "No screenshot needed: type in the search field and pick the Ask AI row; ⌘↩ puts it first from then on",
        ]),
        GuideSection(title: "⌘Tab", lines: [
            "Shows only apps with open windows; hold ⌘ and press Q to quit the selected one",
        ]),
        GuideSection(title: "Key Mapping", lines: [
            "Make one key act as another, like Caps Lock as Return",
        ]),
        GuideSection(title: "Restore", lines: [
            "Quit Launchpad+ and your Mac is back to normal",
            "Goes online only to check for updates; collects no data",
        ]),
    ]

    private static let guideIntroEs = "Launchpad vuelve a tu Mac, con búsqueda, ⌘Tab y Copias recientes. Requiere macOS 27 o posterior."
    private static let guideEs: [GuideSection] = [
        GuideSection(title: "Abrir", lines: [
            "Pellizca con el pulgar y tres dedos para abrir; sepáralos para cerrar",
            "También con ⌘Espacio o el icono del Dock",
        ]),
        GuideSection(title: "Organizar", lines: [
            "Arrastra los iconos para moverlos; suelta uno sobre otro y tienes una carpeta",
            "Para eliminar una app, mantén Opción y haz clic en su ✕",
        ]),
        GuideSection(title: "Buscar", lines: [
            "Solo escribe: apps, archivos, ajustes y la web",
            "Calcula y convierte unidades; escribe “Bloquear pantalla” o “Apagar” y pulsa Retorno",
            "Elige un archivo con ↑↓ y pulsa Espacio para previsualizarlo, como en Finder: ↑↓ cambia de archivo y puedes hacer clic dentro para seleccionar y copiar texto",
            "Para Notas, Mail y Mensajes, permítelo antes en Ajustes → Búsqueda",
        ]),
        GuideSection(title: "Siri AI", lines: [
            "Pulsa Espacio o desliza dos dedos hacia abajo para pasar a Siri AI",
            "¿Ya escribiste algo? Desliza dos dedos hacia abajo y Siri AI lo responde",
        ]),
        GuideSection(title: "Copias recientes", lines: [
            "Pulsa ⌥V para ver tus 9 últimas copias; elige una y pulsa Retorno para usarla otra vez",
        ]),
        GuideSection(title: "Preguntar a la IA", lines: [
            "Actívalo en Ajustes → Búsqueda → Preguntar a la IA e introduce tu propio servicio de IA",
            "Pulsa ⇧⌘2, arrastra un recuadro en la pantalla y pregunta; la respuesta aparece en una ventana pequeña",
            "Pulsa ⇧⌘2 y luego Retorno o Espacio sin arrastrar para abrir solo la ventana y escribir",
            "Hasta 2 ventanas a la vez, arriba a la derecha: la primera junto al borde derecho y la segunda a su izquierda. ⌘W cierra una y ⌥⌘W todas; con una abierta, ⌘Q no cierra Launchpad+",
            "En la ventana, ⌘V o arrastra imágenes y archivos, varios a la vez: texto, código, PDF y Word (no los protegidos con contraseña)",
            "Los archivos que escribe la IA aparecen como tarjetas: pulsa Guardar en Descargas o arrástralos al escritorio",
            "Sin captura: escribe en el campo de búsqueda y elige la fila Preguntar a la IA; ⌘↩ la pone primero desde entonces",
        ]),
        GuideSection(title: "⌘Tab", lines: [
            "Solo muestra apps con ventanas abiertas; mantén ⌘ y pulsa Q para cerrar la seleccionada",
        ]),
        GuideSection(title: "Asignación de teclas", lines: [
            "Haz que una tecla funcione como otra, por ejemplo Bloq Mayús como Retorno",
        ]),
        GuideSection(title: "Restaurar", lines: [
            "Sal de Launchpad+ y tu Mac vuelve a estar como antes",
            "Solo se conecta para buscar actualizaciones; no recopila datos",
        ]),
    ]

    private static let guideIntroAr = "يعود Launchpad إلى جهاز Mac، ومعه البحث و\u{2066}⌘Tab\u{2069} والنسخ الأخيرة. يتطلب \u{2066}macOS 27\u{2069} أو أحدث."
    private static let guideAr: [GuideSection] = [
        GuideSection(title: "الفتح", lines: [
            "اضمم الإبهام وثلاثة أصابع للفتح، وافردها للإغلاق",
            "أو اضغط ⌘مسافة، أو انقر الأيقونة في شريط Dock",
        ]),
        GuideSection(title: "الترتيب", lines: [
            "اسحب الأيقونات لنقلها، وأفلت واحدة فوق أخرى لإنشاء مجلد",
            "لحذف تطبيق: اضغط Option مع الاستمرار وانقر ✕",
        ]),
        GuideSection(title: "البحث", lines: [
            "اكتب مباشرة: التطبيقات والملفات والإعدادات والويب",
            "يحسب ويحوّل الوحدات؛ واكتب «قفل الشاشة» أو «إيقاف التشغيل» ثم اضغط زر الرجوع",
            "حدّد ملفًا بـ \u{2066}↑↓\u{2069} واضغط مسافة لمعاينته كما في Finder: ‏\u{2066}↑↓\u{2069} للتنقل بين الملفات، ويمكنك النقر داخله لتحديد النص ونسخه",
            "للبحث في الملاحظات والبريد والرسائل، اسمح بذلك أولًا من الإعدادات ← البحث",
        ]),
        GuideSection(title: "Siri AI", lines: [
            "اضغط مسافة أو اسحب بإصبعين للأسفل للانتقال إلى Siri AI",
            "كتبت شيئًا؟ اسحب بإصبعين للأسفل ليجيب عنه Siri AI",
        ]),
        GuideSection(title: "النسخ الأخيرة", lines: [
            "اضغط \u{2066}⌥V\u{2069} لعرض آخر 9 عناصر نسختها؛ اختر واحدًا واضغط زر الرجوع لاستخدامه مجددًا",
        ]),
        GuideSection(title: "اسأل الذكاء الاصطناعي", lines: [
            "شغّله من الإعدادات ← البحث ← اسأل الذكاء الاصطناعي وأدخل خدمة الذكاء الاصطناعي الخاصة بك",
            "اضغط \u{2066}⇧⌘2\u{2069} واسحب مربعًا على الشاشة واسأل؛ تظهر الإجابة في نافذة صغيرة",
            "اضغط \u{2066}⇧⌘2\u{2069} ثم رجوع أو مسافة دون سحب لفتح النافذة والكتابة فقط",
            "حتى نافذتين في وقت واحد أعلى اليمين: الأولى عند الحافة اليمنى والثانية إلى يسارها؛ \u{2066}⌘W\u{2069} تغلق واحدة و\u{2066}⌥⌘W\u{2069} تغلقها كلها؛ وأثناء فتح إحداها لا ينهي \u{2066}⌘Q\u{2069} تطبيق \u{2066}Launchpad+\u{2069}",
            "في النافذة استخدم \u{2066}⌘V\u{2069} أو اسحب الصور والملفات، عدة ملفات معًا: نصوص وأكواد و PDF و Word (عدا المحمية بكلمة سر)",
            "الملفات التي يكتبها الذكاء الاصطناعي تظهر كبطاقات: انقر حفظ في التنزيلات أو اسحبها إلى سطح المكتب",
            "دون لقطة: اكتب في حقل البحث واختر سطر اسأل الذكاء الاصطناعي؛ و\u{2066}⌘↩\u{2069} يجعله أولًا بعد ذلك",
        ]),
        GuideSection(title: "⌘Tab", lines: [
            "يعرض فقط التطبيقات التي لها نوافذ مفتوحة؛ اضغط ⌘ مع الاستمرار ثم Q لإنهاء التطبيق المحدد",
        ]),
        GuideSection(title: "تعيين المفاتيح", lines: [
            "اجعل مفتاحًا يعمل كمفتاح آخر، مثل \u{2066}Caps Lock\u{2069} كزر الرجوع",
        ]),
        GuideSection(title: "الاستعادة", lines: [
            "أنهِ \u{2066}Launchpad+\u{2069} ليعود جهاز Mac كما كان",
            "يتصل بالإنترنت فقط للتحقق من التحديثات، ولا يجمع أي بيانات",
        ]),
    ]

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
                if gap >= 2 { Store.log(String(format: "启动台+ 卡了 %.1f 秒：卡住时 ⌘Tab、⌘空格、手势先交给了系统，缓过来已接回", gap)) }
            }
            lastBeat = now
            heard = true
        }
    }

    /// 主程序还在却 1 秒没心跳（卡住了）：先把快捷键、手势还给系统，用户照样能用；退出途中卡 2 秒同样处理。
    /// 卡 2 秒以上的，缓过来时记一条日志
    private static func watch() {
        guard heard, !gaveBack, !gone, kill(parent, 0) == 0 else { return }
        let quiet = Double(DispatchTime.now().uptimeNanoseconds &- lastBeat) / 1e9
        guard quiet > (quitting ? 2 : Stall.limit) else { return }
        gaveBack = true
        giveBackKeys()
        giveBackGestures()
        if quitting { Store.log("启动台+ 退出时卡住了，守护进程先把 ⌘Tab、⌘空格、手势还给系统") }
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
        // 快捷键、滑动、捏合马上还给系统（按用户在系统设置里自己选的）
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
            if tries > 0, d.replaceSystem && d.didTakeOver, DockTile.isInstalled || !PinchGesture.dockGestureOn {
                Store.log("程序坞把启动台+ 的图标又写回去了，守护进程再还一次")
                restoreDock()
                checkDock(tries: tries - 1, then: done)
            } else {
                done()
            }
        }
    }

    private static func giveBackKeys() {
        Switcher.systemSwitcher(true)            // ⌘Tab
        Switcher.symbolic(64, true)              // ⌘空格 还给聚焦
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
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = [Bundle.main.bundlePath]
        var ok = false
        do { try p.run(); p.waitUntilExit(); ok = p.terminationStatus == 0 } catch {}
        if ok {
            Store.log("启动台+ 崩溃了（崩溃报告 \(report)），守护进程已重新打开它")
        } else {
            Store.log("启动台+ 崩溃了（崩溃报告 \(report)），重新打开失败，系统的已经还回去了")
        }
        exit(0)
    }

    /// 程序坞图标、触控板捏合手势还给系统
    private static func restoreDock() {
        let d = AppSettings.shared.data
        guard d.replaceSystem && d.didTakeOver else { return }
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
