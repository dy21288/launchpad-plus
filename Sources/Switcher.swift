// ⌘Tab 切换 App：照系统的做（最近用过的排前面），快按一下直接切、不闪面板；不需要任何授权
import AppKit
import SwiftUI
import Carbon
import IOKit.hidsystem
import ScreenCaptureKit

// MARK: - 面板

struct SwitchItem: Identifiable {
    let id: pid_t
    let app: NSRunningApplication
    let name: String
    let icon: NSImage
    var badge: String?
    var noWindow = false   // 还在运行、但一个窗口都没有：照样列出来，切过去时请它开一个窗口
}

final class SwitcherModel: ObservableObject {
    @Published var items: [SwitchItem] = []
    @Published var selected = 0
    @Published var iconSize: CGFloat = 96
}

/// 尺寸照系统 ⌘Tab 量出来的（2026-12-11 在 13 寸 MacBook Air 上逐个像素对过，图标 128）：
/// 格子 1.047s；选中框 0.9375s、圆角 0.258s，罩在图标正中；图标在面板里上下居中；面板圆角 0.445s；名字 13 号粗体
struct SwitcherMetrics {
    let s: CGFloat
    var pitch: CGFloat { s * 1.047 }
    var highlight: CGFloat { s * 0.9375 }
    var highlightCorner: CGFloat { s * 0.258 }
    var side: CGFloat { s * 0.158 }
    var top: CGFloat { s * 0.1855 }
    var gap: CGFloat { -1.2 }   // 名字紧贴图标下面（图标四周本来就有一圈透明边）
    var label: CGFloat { 16 }
    var bottom: CGFloat { max(2, s * 0.1855 - 14.8) }
    var corner: CGFloat { s * 0.445 }   // 液态玻璃面板：大圆角
    /// 玻璃四周留的透明边：系统玻璃自带的阴影画在这里，窗口太贴边会把它切成方角
    static let margin: CGFloat = 40
    func size(_ n: Int) -> CGSize {
        CGSize(width: CGFloat(max(1, n)) * pitch + side * 2, height: top + s + gap + label + bottom)
    }
}

struct SwitcherView: View {
    @ObservedObject var m: SwitcherModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let M = SwitcherMetrics(s: m.iconSize)
        let s = M.s, dark = scheme == .dark
        HStack(spacing: 0) {
            ForEach(Array(m.items.enumerated()), id: \.element.id) { i, it in
                VStack(spacing: M.gap) {
                    ZStack {
                        if i == m.selected {   // 选中：照系统，图标后面一块圆角块，浅色模式往深压、深色模式往亮提（本机实测：压 57 级、提 65 级灰）
                            RoundedRectangle(cornerRadius: M.highlightCorner, style: .continuous)
                                .fill(Color(white: dark ? 65 / 255 : 1 - 57 / 255))
                                .blendMode(dark ? .plusLighter : .plusDarker)
                                .frame(width: M.highlight, height: M.highlight)
                        }
                        Image(nsImage: it.icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: s, height: s)
                            .overlay(alignment: .topTrailing) {
                                if let b = it.badge {
                                    BadgeView(text: b, size: s * 0.38).offset(x: -s * 0.03, y: s * 0.0)
                                }
                            }
                    }
                    .frame(width: M.pitch, height: s)
                    Text(i == m.selected ? it.name : " ")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(dark ? Color.white : Color.black.opacity(0.85))   // 照系统：深色模式纯白，浅色模式 85% 黑
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: M.pitch, height: M.label)
                }
            }
        }
        .padding(.horizontal, M.side)
        .padding(.top, M.top)
        .padding(.bottom, M.bottom)
        // 玻璃垫在这层下面（SwitcherGlass，单独一层：选中框的明暗混合才能算到玻璃上，和系统一样）
        .padding(SwitcherMetrics.margin)
    }
}

/// 系统 ⌘Tab 那块玻璃：系统液态玻璃里程序坞、⌘Tab 用的那一种（系统内部编号 3，没有公开的名字），不加任何蒙层；
/// 深浅色、「外观 → 液态玻璃」滑块、「降低透明度」都由系统画。2026-12-11 本机实测：白、黑、红、蓝、绿、灰六种背景上和系统 ⌘Tab 逐个像素一样。
/// 哪天系统没有这个编号了，就是普通的系统玻璃
final class SwitcherGlass: NSGlassEffectView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        let sel = NSSelectorFromString("set_variant:")
        if let m = class_getInstanceMethod(NSGlassEffectView.self, sel) {
            typealias SetVariant = @convention(c) (AnyObject, Selector, Int) -> Void
            unsafeBitCast(method_getImplementation(m), to: SetVariant.self)(self, sel, 3)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
}

final class SwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // 系统只给「看起来是当前窗口」的窗口画清透的液态玻璃，别的一律按没激活的样子画（发雾）。
    // ⌘Tab 弹出时用的是别的 App，这块面板永远不是当前窗口：告诉系统按当前窗口的样子画，和系统 ⌘Tab 一样清透；键盘照样留在原来的 App
    @objc func hasKeyAppearance() -> Bool { true }
}

// MARK: - 逻辑

final class Switcher {
    static let shared = Switcher()
    let model = SwitcherModel()
    /// 按住 ⌘Tab 超过这么久才显示面板；快按一下直接切过去，不闪一下面板
    private let showDelay: TimeInterval = 0.08
    private let iconSize: CGFloat = 128

    private var panel: SwitcherPanel!
    private lazy var fader = WindowFader(panel)   // 面板淡入淡出（按显示器最高刷新率逐帧推）
    private var host: NSHostingView<AnyView>!
    private var glass: SwitcherGlass!
    private var mru: [pid_t] = []
    private var observers: [NSObjectProtocol] = []
    private(set) var running = false
    private var active = false
    private var shown = false
    private var poll: Timer?
    private var showWork: DispatchWorkItem?
    private var tabDownAt = CFTimeInterval.infinity
    private var lastRepeat: CFTimeInterval = 0
    private var mouseStart = CGPoint.zero
    private var mouseLast = CGPoint.zero
    private var mouseWasDown = false
    private let preview = SwitcherPreview()
    private var frozen = false   // ⌘Tab 开着时按了截图：面板原样留着给它截，松 ⌘、按键、挪鼠标都不理，截好（或取消）再收
    private var panelScreen: NSScreen?   // 面板这次开在哪块屏幕（鼠标所在的那块），预览跟着它

    // 快捷键编号
    private let kTab: UInt32 = 100, kShiftTab: UInt32 = 101
    private let temp: [(UInt32, UInt32, Int)] = [   // 编号, 按键, 修饰键（按着 ⌘ 时才临时接管）
        (110, 12, cmdKey),                 // Q 退出
        (112, 53, cmdKey),                 // Esc 取消
        (113, 123, cmdKey),                // ←
        (114, 124, cmdKey),                // →
        (115, 125, cmdKey),                // ↓ 看窗口
        (116, 126, cmdKey),                // ↑ 看窗口
        (117, 50, cmdKey),                 // ` 往回
        (118, 50, cmdKey | shiftKey),      // ⇧` 往前
        (119, 12, cmdKey | shiftKey),      // ⇧Q 也算退出
        (121, 53, cmdKey | shiftKey),      // ⇧Esc
    ]

    // MARK: 系统的 ⌘Tab：接管时关掉，退出时还回去

    private typealias SetHK = @convention(c) (Int32, Bool) -> Int32
    private typealias IsHK = @convention(c) (Int32) -> Bool
    private static let setSymbolic: SetHK? = {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSSetSymbolicHotKeyEnabled") else { return nil }
        return unsafeBitCast(p, to: SetHK.self)
    }()
    private static let isSymbolic: IsHK? = {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSIsSymbolicHotKeyEnabled") else { return nil }
        return unsafeBitCast(p, to: IsHK.self)
    }()
    /// 现在被启动台+ 关着的系统快捷键
    private(set) static var held = Set<Int32>()

    /// 接管前系统快捷键原来是开还是关，自己记一份（主程序、守护进程共用），还的时候照这份还，还完就删。
    /// 不能到时候再看系统的设置文件：我们临时关掉时，系统会把「关」也写进那个文件（2026-12-16 查出来的：
    /// 照它还就永远是关着的，退出启动台+ 后 ⇧⌘4 没反应）
    private static let wantKey = "sys.hotkeys.before" as CFString, wantApp = "com.py.qidongtai" as CFString
    private static var before: [String: Bool] {
        get {
            CFPreferencesAppSynchronize(wantApp)
            return CFPreferencesCopyAppValue(wantKey, wantApp) as? [String: Bool] ?? [:]
        }
        set {
            CFPreferencesSetAppValue(wantKey, newValue as CFDictionary, wantApp)
            CFPreferencesAppSynchronize(wantApp)
        }
    }
    /// 记下原来是开还是关；已经记着的不动（现在是关着的，多半是我们自己关的）
    private static func remember(_ id: Int32) {
        var b = before
        guard b[String(id)] == nil else { return }
        var on = isSymbolic?(id) ?? true
        // 从以前的版本换过来、第一次记：截屏快捷键关着的，是以前的版本没还回去，当作原来开着
        let doneKey = "sys.hotkeys.fixed.\(id)"
        if !on, ShotKey.systemIDs.contains(id), AppSettings.shared.data.didTakeOver, !UserDefaults.standard.bool(forKey: doneKey) { on = true }
        UserDefaults.standard.set(true, forKey: doneKey)
        b[String(id)] = on
        before = b
    }

    /// 系统快捷键开关：1 ⌘Tab，2 ⌘⇧Tab，64 聚焦搜索 ⌘空格，截屏的看 ShotKey。
    /// on = 还给系统：恢复成接管前的样子（没接管过的不动）；keep = 只是先还着（主程序卡住时守护进程还的），记的那份留着
    static func symbolic(_ id: Int32, _ on: Bool, keep: Bool = false) {
        if on {
            held.remove(id)
            var b = before
            guard let was = b[String(id)] else { return }
            _ = setSymbolic?(id, was)
            if !keep { b[String(id)] = nil; before = b }
        } else {
            if !held.contains(id) { remember(id) }
            held.insert(id)
            _ = setSymbolic?(id, false)
        }
    }

    /// 临时打开一下系统的快捷键（替你按 ⌘空格 叫 Siri AI）：不管原来开没开都打开；用完由 applySpotlight 接回或还原
    static func lend(_ id: Int32) {
        remember(id)
        held.remove(id)
        _ = setSymbolic?(id, true)
    }

    static func systemSwitcher(_ on: Bool) {
        symbolic(1, on)   // ⌘Tab
        symbolic(2, on)   // ⌘⇧Tab
    }

    /// 系统现在自己管着这个快捷键（启动台+ 卡住时守护进程还回去了）；钩子线程也要用
    static func systemHas(_ id: Int32) -> Bool { isSymbolic?(id) ?? false }

    /// 关着的又被打开了（启动台+ 卡住时守护进程先还给了系统，或者别的程序改了）：再关回来。
    /// 每秒查一次，问窗口服务器要等它回话（动画时要十几毫秒），所以在后台问；真要关回来时再回主线程
    private static let checkQueue = DispatchQueue(label: "qdt.symbolic", qos: .utility)
    static func reassert() {
        guard let isSymbolic, !held.isEmpty else { return }
        let ids = held
        checkQueue.async {
            let back = ids.filter { isSymbolic($0) }
            guard !back.isEmpty else { return }
            DispatchQueue.main.async {
                var b = before
                for id in back where held.contains(id) {
                    b[String(id)] = true   // 在系统设置里自己打开的：启动台+ 开着时照样接管，退出后就是开着的
                    _ = setSymbolic?(id, false)
                }
                if b != before { before = b }
            }
        }
    }

    func start() {
        guard !running else { return }
        if panel == nil { makePanel() }
        Self.systemSwitcher(false)
        guard registerTabKeys() else {
            Store.log("⌘Tab 接管失败，已恢复系统切换器")
            unregisterTabKeys()
            Self.systemSwitcher(true)
            return
        }
        // 点进远程 / 虚拟机后 ⌘Tab 要交给那边：备用快捷键先撤掉，出来再装回
        KeyTap.shared.onRemoteChange["switcher"] = { [weak self] inRemote in
            guard let self, self.running else { return }
            if inRemote { self.unregisterTabKeys() } else { self.registerTabKeys() }
        }
        if KeyTap.shared.remoteEngaged { unregisterTabKeys() }
        // 有「辅助功能」权限时，在系统最底层接 ⌘Tab：远程控制、虚拟机这类会拦快捷键的 App 在前台时也能切回来
        KeyTap.shared.onCmdTab = { [weak self] d in self?.press(d) }
        KeyTap.shared.onCmdDown = { [weak self] in self?.prefetch() }
        KeyTap.shared.onCmdUp = { [weak self] in if self?.active == true, self?.frozen == false { self?.commit() } }
        KeyTap.shared.whileSwitching = { [weak self] code, shift in self?.tapKey(code, shift) ?? false }
        KeyTap.shared.ensure()
        seedMRU()
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.touch(a.processIdentifier)
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self.mru.removeAll { $0 == a.processIdentifier }
            if self.active { self.refreshItems(keeping: true) }
        })
        running = true
    }

    func stop() {
        guard running else { return }
        if active { finish() }
        KeyTap.shared.onCmdTab = nil
        KeyTap.shared.onCmdDown = nil
        KeyTap.shared.onCmdUp = nil
        KeyTap.shared.whileSwitching = nil
        KeyTap.shared.onRemoteChange["switcher"] = nil
        unregisterTabKeys()
        for o in observers { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        observers = []
        Self.systemSwitcher(true)
        running = false
    }

    /// 备用的 ⌘Tab 快捷键：底层接不到时（没开辅助功能、正在输密码）靠它
    @discardableResult
    private func registerTabKeys() -> Bool {
        let a = HotKeys.register(kTab, code: 48, mods: UInt32(cmdKey)) { [weak self] in self?.press(1) }
        let b = HotKeys.register(kShiftTab, code: 48, mods: UInt32(cmdKey | shiftKey)) { [weak self] in self?.press(-1) }
        return a && b
    }
    private func unregisterTabKeys() {
        HotKeys.unregister(kTab)
        HotKeys.unregister(kShiftTab)
    }

    private func makePanel() {
        panel = SwitcherPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 140),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // 不要窗口自己的阴影：面板装成当前窗口后，系统按整个方形窗口画阴影，四个角露出一圈方框；玻璃自带阴影
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        host = NSHostingView(rootView: AnyView(SwitcherView(m: model).environment(\.layoutDirection, .leftToRight)))   // 任何语言都从左往右排
        host.userInterfaceLayoutDirection = .leftToRight
        host.sizingOptions = []
        // 玻璃在下、图标在上，分开两层；玻璃四周留出透明边（画阴影）
        let base = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 140))
        let m = SwitcherMetrics.margin
        glass = SwitcherGlass(frame: base.bounds.insetBy(dx: m, dy: m))
        glass.autoresizingMask = [.width, .height]
        host.frame = base.bounds
        host.autoresizingMask = [.width, .height]
        base.addSubview(glass)
        base.addSubview(host)
        panel.contentView = base
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
    }

    // MARK: 最近使用顺序

    private func seedMRU() {
        var order: [pid_t] = []
        if let f = NSWorkspace.shared.frontmostApplication { order.append(f.processIdentifier) }
        let wins = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in wins where (w[kCGWindowLayer as String] as? Int) == 0 {
            if let pid = w[kCGWindowOwnerPID as String] as? pid_t, !order.contains(pid) { order.append(pid) }
        }
        mru = order
    }

    private func touch(_ pid: pid_t) {
        mru.removeAll { $0 == pid }
        mru.insert(pid, at: 0)
    }

    private typealias ConnFn = @convention(c) () -> Int32
    private typealias SpacesFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias OrderedInFn = @convention(c) (Int32, UInt32, UnsafeMutablePointer<UInt8>) -> Int32
    private static let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static let conn: ConnFn? = sky.flatMap { dlsym($0, "SLSMainConnectionID") }.map { unsafeBitCast($0, to: ConnFn.self) }
    private static let spaces: SpacesFn? = sky.flatMap { dlsym($0, "SLSCopySpacesForWindows") }.map { unsafeBitCast($0, to: SpacesFn.self) }
    private static let orderedIn: OrderedInFn? = sky.flatMap { dlsym($0, "SLSWindowIsOrderedIn") }.map { unsafeBitCast($0, to: OrderedInFn.self) }

    /// 有真正窗口的 App：在屏幕上的、在别的桌面或全屏里的、最小化的、隐藏起来（⌘H）的都算；
    /// 关掉窗口后 App 自己偷偷留着的隐形窗口（Claude、终端、浏览器这类）不算
    private static func appsWithWindows(_ apps: [NSRunningApplication]) -> Set<pid_t> {
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out = Set<pid_t>()
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t, !out.contains(pid),
                  let bd = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bd),
                  r.width >= 100, r.height >= 50, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { continue }
            if (w[kCGWindowIsOnscreen as String] as? Bool) == true { out.insert(pid); continue }
            // 不在屏幕上：还摆在别的桌面（或全屏）上才算。关掉后留着的隐形窗口已经撤下来了，只是还挂着原来桌面的记号
            guard let conn, let spaces, let orderedIn, let wid = w[kCGWindowNumber as String] as? Int else { continue }
            let c = conn()
            var placed: UInt8 = 0
            if orderedIn(c, UInt32(wid), &placed) == 0, placed != 0,
               let s = spaces(c, 7, [wid] as CFArray)?.takeRetainedValue() as? [Any], !s.isEmpty { out.insert(pid) }
        }
        // 最小化的、整个 App 隐藏起来的窗口也撤下来了：问一下 App 自己（只问还没算进去的，最多等 0.1 秒）
        for a in apps where !out.contains(a.processIdentifier) {
            let ax = AXUIElementCreateApplication(a.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.1)
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success, let wins = v as? [AXUIElement] else { continue }
            let real = wins.contains { w in
                var sub: CFTypeRef?, mini: CFTypeRef?
                AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &mini)
                if (mini as? Bool) == true { return true }
                AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &sub)
                // 隐藏起来时有的 App（比如终端）把普通窗口报成对话框
                return a.isHidden && [kAXStandardWindowSubrole as String, kAXDialogSubrole as String].contains(sub as? String ?? "")
            }
            if real { out.insert(a.processIdentifier) }
        }
        return out
    }


    // 按下 ⌘ 的那一刻就在后台先查好「哪些 App 有窗口」（要问窗口服务器和各个 App，十几到几十毫秒），
    // 接着按到 Tab 时直接用，面板马上出来；Tab 来得比查完还快，就等这一份查完（比从头再查快）
    private static let listQueue = DispatchQueue(label: "qdt.switcher.list", qos: .userInteractive)
    private static let listLock = NSLock()
    private static var prefetched: (at: CFTimeInterval, pids: Set<pid_t>)?
    private var prefetching = false

    private static func runningRegular() -> [NSRunningApplication] {
        let me = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != me
        }
    }

    private func prefetch() {
        guard !active, !prefetching else { return }
        prefetching = true
        Self.listQueue.async {
            let pids = Self.appsWithWindows(Self.runningRegular())
            Self.listLock.lock(); Self.prefetched = (CACurrentMediaTime(), pids); Self.listLock.unlock()
            DispatchQueue.main.async { self.prefetching = false }
        }
    }

    /// 刚查好的（1 秒内）就用它，用过就作废
    private func takePrefetched() -> Set<pid_t>? {
        if prefetching { Self.listQueue.sync {} }
        Self.listLock.lock(); defer { Self.listLock.unlock() }
        guard let p = Self.prefetched, CACurrentMediaTime() - p.at < 1 else { return nil }
        Self.prefetched = nil
        return p.pids
    }

    private func buildItems() -> [SwitchItem] {
        // 和系统的 ⌘Tab 一样，开着的都列出来，没有窗口的也在（2026-12-20 我定的：不用切进去，选中按 Q 就能退；切过去会开一个窗口）。
        // 启动台+ 自己什么时候都不出现，设置窗口开着也一样（runningRegular 里已经去掉了）
        let running = Self.runningRegular()
        let withWindows = takePrefetched() ?? Self.appsWithWindows(running)
        var apps = running
        let rank = Dictionary(mru.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        apps.sort { (rank[$0.processIdentifier] ?? Int.max) < (rank[$1.processIdentifier] ?? Int.max) }
        return apps.map { a in
            SwitchItem(id: a.processIdentifier, app: a, name: a.localizedName ?? "",
                       icon: a.icon ?? NSWorkspace.shared.icon(forFile: a.bundleURL?.path ?? "/"),
                       badge: Badges.label(for: a), noWindow: !withWindows.contains(a.processIdentifier))
        }
    }

    private func refreshItems(keeping: Bool) {
        let cur = model.items.indices.contains(model.selected) ? model.items[model.selected].id : nil
        let items = buildItems()
        guard !items.isEmpty else { finish(); return }
        model.items = items
        if keeping, let cur, let i = items.firstIndex(where: { $0.id == cur }) { model.selected = i }
        model.selected = min(model.selected, items.count - 1)
        if shown { layoutPanel() }
    }

    // MARK: 按键

    private func press(_ dir: Int) {
        if frozen { return }
        tabDownAt = CACurrentMediaTime()
        lastRepeat = tabDownAt
        if active { move(dir); return }
        Badges.reloadNotificationPrefs()
        let items = buildItems()
        guard !items.isEmpty else { return }
        model.items = items
        model.iconSize = iconSize
        // 当前在用的排第一个，所以第一下选第二个（上一个用过的）
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if items.first?.id == front {
            model.selected = dir > 0 ? min(1, items.count - 1) : items.count - 1
        } else {
            model.selected = dir > 0 ? 0 : items.count - 1
        }
        active = true
        KeyTap.shared.whileSwitchingActive = true
        for (id, code, mods) in temp {
            HotKeys.register(id, code: code, mods: UInt32(mods)) { [weak self] in self?.tempKey(id) }
        }
        mouseStart = NSEvent.mouseLocation
        mouseLast = mouseStart
        mouseWasDown = NSEvent.pressedMouseButtons & 1 == 1
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        poll = t
        if showDelay <= 0 {
            showPanel()
        } else {
            let w = DispatchWorkItem { [weak self] in self?.showPanel() }
            showWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + showDelay, execute: w)
        }
    }

    private func tempKey(_ id: UInt32) {
        guard active, !frozen else { return }
        switch id {
        case 110, 119:
            // 退出选中的 App：和「强制退出应用程序」窗口里点「强制退出」一样，直接结束，不等它问要不要保存、也不会退不掉（2026-12-11 我定的）；
            // 访达被结束后系统会自己重新打开（就是那个窗口里的「重新开启」）
            if let it = current { quitPids.insert(it.id); quitPids.formUnion(Self.forceQuit(it.app)) }
        case 112, 121: finish()
        case 113, 117: move(-1)
        case 114, 118: move(1)
        case 115, 116:   // 切过去并显示它的所有窗口（App Exposé）
            let it = current
            finish()
            if let it {
                Self.activate(it.app, restore: false)   // 所有窗口里本来就看得到缩下去的
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { Self.dock("com.apple.expose.front.awake") }
            }
        default: break
        }
    }

    /// 强制退出一个 App，连它留下的菜单栏图标一起结束（2026-12-12 我定的：比如 AnyDesk 主程序退了还剩菜单栏图标）。
    /// 同一个 App 开着好几份的（比如四开的测试浏览器）几份一起退（2026-12-24 我定的），返回一起退掉的那几份。
    /// 认法：程序文件在这个 .app 里面的进程都算它的；里面自己单独有窗口、在 ⌘Tab 里另算一个的 App 不动，
    /// 它带起来的进程也不动（比如 Xcode 里的模拟器）；
    /// 系统一直开着的后台服务和它带的进程不动（UU远程、StarDesk 的远程服务：结束了也马上被拉起来，还会让别人连不进这台电脑）；
    /// 系统自带的（/System 下的访达、终端这些）照旧只结束主程序；别的账号、系统账号的进程结束不了，自然跳过
    @discardableResult
    static func forceQuit(_ app: NSRunningApplication) -> Set<pid_t> {
        let main = app.processIdentifier, bid = app.bundleIdentifier
        if !app.forceTerminate() { app.terminate() }
        guard let bundle = app.bundleURL?.resolvingSymlinksInPath().path, bundle.hasSuffix(".app"), !bundle.hasPrefix("/System/") else { return [] }
        let inside = bundle + "/", me = getpid()
        // 系统认得的（菜单栏图标、帮手 App）：按它属于哪个 .app 认
        var family: [pid_t] = []
        var registered: Set<pid_t> = []
        var copies: Set<pid_t> = []   // 同一个 App 开着的另外几份
        var others: Set<pid_t> = []   // 里面别的 App，在 ⌘Tab 里另算一个的
        for a in NSWorkspace.shared.runningApplications {
            let p = a.processIdentifier
            registered.insert(p)
            guard p != main, p != me, let path = a.bundleURL?.resolvingSymlinksInPath().path,
                  path == bundle || path.hasPrefix(inside) else { continue }
            if a.activationPolicy == .regular {
                if path == bundle && a.bundleIdentifier == bid {
                    copies.insert(p)
                    if !a.forceTerminate() { a.terminate() }
                } else { others.insert(p) }
                continue
            }
            family.append(p)
        }
        let mains = copies.union([main])   // 刚结束的这几份：它们带的进程归到系统名下
        DispatchQueue.global(qos: .userInitiated).async {
            func parent(_ p: pid_t) -> pid_t {
                var info = proc_bsdinfo()
                let size = Int32(MemoryLayout<proc_bsdinfo>.size)
                return proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &info, size) == size ? pid_t(info.pbi_ppid) : -1
            }
            /// 是里面别的 App 带起来的（它的帮手进程、菜单栏图标）
            func underOther(_ p: pid_t) -> Bool {
                var up = parent(p), hops = 0
                while up > 1 && hops < 32 { if others.contains(up) { return true }; up = parent(up); hops += 1 }
                return false
            }
            // 系统认不得的后台进程：按程序文件在不在这个 .app 里认
            var pids = [pid_t](repeating: 0, count: Int(max(proc_listallpids(nil, 0), 0)) + 256)
            let n = Int(max(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)), 0))
            var buf = [CChar](repeating: 0, count: 4096)
            var loose: Set<pid_t> = []
            for p in pids.prefix(n) where p > 1 && p != main && p != me && !registered.contains(p) {
                if proc_pidpath(p, &buf, UInt32(buf.count)) > 0, String(cString: buf).hasPrefix(inside) { loose.insert(p) }
            }
            if !others.isEmpty { family.removeAll(where: underOther); loose = loose.filter { !underOther($0) } }
            // 只算这个 App 自己带起来的：一路往上都是它家的进程，到头是系统（主程序刚被结束，它带的进程归到系统名下）。
            // 终端里敲命令跑起来的（Xcode 里的 git、Docker 的命令、数据库）上面是 shell，不动
            let own = Set(family).union(loose).union(mains)
            for p in loose {
                var up = parent(p), hops = 0
                while up > 1 && own.contains(up) && hops < 32 { up = mains.contains(up) ? 1 : parent(up); hops += 1 }
                if up == 1 { family.append(p) }
            }
            let services = launchdServices()
            for p in family where !underService(p, services) { kill(p, SIGKILL) }
        }
        return copies
    }

    /// 本账号 launchd 管着的后台服务（设成一直开着、开机自己启动的那种）正在跑的进程号
    private static func launchdServices() -> Set<pid_t> {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["print", "gui/\(getuid())"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        var set: Set<pid_t> = []
        for line in text.split(separator: "\n") {
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard f.count == 3, let pid = pid_t(f[0]), pid > 1, !f[2].hasPrefix("application."),
                  !f[2].hasPrefix("com.apple.xpc.launchd.unmanaged.") else { continue }
            set.insert(pid)
        }
        return set
    }

    /// 这个进程是不是后台服务本身，或者是服务开出来的
    private static func underService(_ pid: pid_t, _ services: Set<pid_t>) -> Bool {
        var p = pid
        for _ in 0..<16 {
            if services.contains(p) { return true }
            var info = proc_bsdinfo()
            guard p > 1, proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return false }
            p = pid_t(info.pbi_ppid)
        }
        return false
    }

    /// 底层接到的切换中按键：Q Esc ← → ↓ ↑ `
    private func tapKey(_ code: Int, _ shift: Bool) -> Bool {
        guard active, let id = Self.switchingKey(code, shift) else { return false }
        tempKey(id)
        return true
    }

    /// 切换中按的键对应哪个动作（Q 退出、Esc 取消、方向键、` 往回）；钩子线程也要用
    static func switchingKey(_ code: Int, _ shift: Bool) -> UInt32? {
        [12: 110, 53: 112, 123: 113, 124: 114, 125: 115, 126: 116, 50: shift ? 118 : 117][code]
    }

    private var current: SwitchItem? {
        model.items.indices.contains(model.selected) ? model.items[model.selected] : nil
    }

    private func move(_ dir: Int) {
        let n = model.items.count
        guard n > 0 else { return }
        model.selected = ((model.selected + dir) % n + n) % n
    }

    private func tick() {
        if frozen { return }
        let flags = CGEventSource.flagsState(.combinedSessionState).union(CGEventSource.flagsState(.hidSystemState))
        if !flags.contains(.maskCommand) { commit(); return }
        // 按住 Tab 不放：连续往后（或带 ⇧ 往前）；底层接管时系统的自动连按会直接送过来，不用自己算
        if KeyTap.shared.running {
            tabDownAt = .infinity
        } else if CGEventSource.keyState(.combinedSessionState, key: 48) {
            let now = CACurrentMediaTime()
            if now - tabDownAt > 0.35 && now - lastRepeat > 0.07 {
                lastRepeat = now
                move(flags.contains(.maskShift) ? -1 : 1)
            }
        } else {
            tabDownAt = .infinity
        }
        guard shown else { return }
        // 鼠标：移动到哪个图标就选哪个，点一下就切过去
        let p = NSEvent.mouseLocation
        let f = glassFrame
        let down = NSEvent.pressedMouseButtons & 1 == 1
        // 鼠标真动了（和上一帧比）才跟着选；停着不动时键盘说了算，不会被拽回鼠标下面那个
        let moved = hypot(p.x - mouseLast.x, p.y - mouseLast.y) > 0.5
        mouseLast = p
        syncPreview()
        // 预览里的窗口：鼠标移上去亮一下，点一下就切到这个窗口
        let over = preview.hit(p)
        if preview.model.hover != over { preview.model.hover = over }
        if let over, down && !mouseWasDown, let it = current, preview.model.wins.indices.contains(over) {
            let wid = preview.model.wins[over].id
            finish()
            Self.activate(it.app, restore: false)
            Self.raise(wid, of: it.app)
            return
        }
        if f.contains(p) {
            if moved, hypot(p.x - mouseStart.x, p.y - mouseStart.y) > 2, let i = index(at: p) { model.selected = i }
            if down && !mouseWasDown, let i = index(at: p) {
                model.selected = i
                commit()
                return
            }
        }
        mouseWasDown = down
    }

    private func index(at p: CGPoint) -> Int? {
        let M = SwitcherMetrics(s: model.iconSize)
        let x = p.x - glassFrame.minX - M.side
        guard x >= 0 else { return nil }
        let i = Int(x / M.pitch)
        return model.items.indices.contains(i) ? i : nil
    }

    private var quitPids: Set<pid_t> = []   // 这一轮里按 Q 结束过的
    private func commit() {
        var it = current
        // 刚按 Q 退掉的那个（「它退了」的消息还没到、列表还没刷新就松了 ⌘）：不切给它，不然会把它又打开；切给补上来的下一个
        if let c = it, quitPids.contains(c.id) || c.app.isTerminated {
            let live = model.items.enumerated().filter { !quitPids.contains($0.element.id) && !$0.element.app.isTerminated }
            it = (live.first { $0.offset > model.selected } ?? live.last)?.element
        }
        finish()
        if let it { Self.activate(it.app, reopen: it.noWindow) }
    }

    /// 截图开始了：面板摆着的就原样定住，让它能被截进去；还没摆出来的直接作罢
    func freezeForShot() {
        guard active, !frozen else { return }
        if shown { frozen = true } else { finish() }
    }

    /// 截好了（编辑界面已经盖上来）或者不截了：收起面板，不切 App
    func thawAfterShot() {
        guard frozen else { return }
        finish()
    }

    private func finish() {
        frozen = false
        active = false
        quitPids = []
        KeyTap.shared.whileSwitchingActive = false
        poll?.invalidate()
        poll = nil
        showWork?.cancel()
        showWork = nil
        for (id, _, _) in temp { HotKeys.unregister(id) }
        hidePanel()
    }

    // MARK: 显示

    private func layoutPanel() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? AnyScreen.get
        panelScreen = screen
        let f = screen.frame
        let n = model.items.count
        // App 多了放不下就整体缩小（和系统一样一排放完），最宽占屏幕 90%
        var s = iconSize
        let maxW = f.width * 0.9
        if SwitcherMetrics(s: s).size(n).width > maxW { s = max(32, maxW / (CGFloat(max(1, n)) * 1.047 + 0.316)) }
        if model.iconSize != s { model.iconSize = s }
        let size = SwitcherMetrics(s: s).size(n)
        let r = NSRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2, width: size.width, height: size.height)
        let corner = SwitcherMetrics(s: s).corner
        if glass.cornerRadius != corner { glass.cornerRadius = corner }
        panel.setFrame(r.insetBy(dx: -SwitcherMetrics.margin, dy: -SwitcherMetrics.margin), display: true)
    }

    /// 玻璃面板在屏幕上的位置（窗口去掉四周透明边）
    private var glassFrame: NSRect { panel.frame.insetBy(dx: SwitcherMetrics.margin, dy: SwitcherMetrics.margin) }

    private func showPanel() {
        guard active else { return }
        shown = true
        layoutPanel()
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        fader.fade(to: 1, spring: 0.08)   // 按显示器最高刷新率逐帧淡入
        syncPreview()
        if AppSettings.shared.data.switcherPreview { preview.warm(model.items) }
    }

    /// 窗口预览跟着选中的 App 走：摆在面板下面、对着选中的图标
    private func syncPreview() {
        guard shown, AppSettings.shared.data.switcherPreview, let it = current else { preview.hide(); return }
        let M = SwitcherMetrics(s: model.iconSize), g = glassFrame
        let x = g.minX + M.side + (CGFloat(model.selected) + 0.5) * M.pitch
        preview.show(it, under: g, centerX: x, screen: panelScreen ?? panel.screen ?? AnyScreen.get)
    }

#if PERSONAL
    /// 自己电脑上测试用：不按键盘，把面板摆出来看两秒
    func peek() {
        if panel == nil { makePanel() }
        model.items = buildItems()
        model.selected = min(1, max(0, model.items.count - 1))
        let was = active
        active = true
        showPanel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.hidePanel()
            self?.active = was
        }
    }
#endif

#if PERSONAL
    /// 自己电脑上测试用：现在 ⌘Tab 会列出哪些 App（没窗口的后面标出来）
    func listText() -> String {
        buildItems().map { $0.name + ($0.noWindow ? "  （没有窗口）" : "") }.joined(separator: "\n") + "\n"
    }
    /// 自己电脑上测试用：像在面板里选中这个 App 再松手那样切过去
    func pick(_ name: String) {
        if let it = buildItems().first(where: { $0.name == name }) { Self.activate(it.app, reopen: it.noWindow) }
    }
#endif

    private func hidePanel() {
        guard shown else { return }
        shown = false
        preview.hide()
        panel.ignoresMouseEvents = true
        fader.fade(to: 0, spring: 0.07) { [weak self] in   // 约 0.1 秒淡完，松手后面板不拖尾
            guard let self, !self.shown else { return }
            self.panel.orderOut(nil)
        }
    }

    // MARK: 切到前台

    private typealias GetPSN = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias SetFront = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> Int32
    private static let getPSN: GetPSN? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessForPID").map { unsafeBitCast($0, to: GetPSN.self) }
    private static let setFront: SetFront? = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
        .flatMap { dlsym($0, "_SLPSSetFrontProcessWithOptions") }.map { unsafeBitCast($0, to: SetFront.self) }

    /// 直接用系统底层方法把这个进程切到前台
    static func forceFront(_ pid: pid_t) {
        guard let getPSN, let setFront else { return }
        var psn = ProcessSerialNumber()
        if getPSN(pid, &psn) == noErr { _ = setFront(&psn, 0, 0x200) }
    }

    /// reopen：这个 App 一个窗口都没有，切过去的同时请它开一个窗口（不然切过去了只有菜单栏）
    static func activate(_ app: NSRunningApplication, restore: Bool = true, reopen: Bool = false) {
        if app.isHidden { app.unhide() }
        // 新系统不让后台程序把别的 App 切到前台（普通的切换请求被拒）：直接用系统底层的方法切，不再先等 0.05 秒看普通的成没成
        forceFront(app.processIdentifier)
        app.activate(options: [.activateAllWindows])
        if restore { restoreMinimized(app) }
        if reopen { reopenWindow(app) }
        // 万一还没到前台，过一下再切一次
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier else { return }
            forceFront(app.processIdentifier)
        }
    }

    /// 像点它的程序坞图标那样，请没有窗口的 App 开一个窗口（访达开一个新窗口，Claude 这类把主窗口摆回来）。
    /// 同一个 App 开着好几份时（比如四开的测试浏览器）分不清请的是哪一份，就只切过去
    private static func reopenWindow(_ app: NSRunningApplication) {
        guard let url = app.bundleURL, url.pathExtension == "app",
              NSWorkspace.shared.runningApplications.filter({ $0.bundleURL == url }).count == 1 else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in }
    }

    /// 窗口全都缩到程序坞里了（点了黄色按钮）：切过去时放出一个来，不然切过去了也看不到窗口。
    /// 还有正常摆着的窗口就不动，照常切过去
    private static func restoreMinimized(_ app: NSRunningApplication) {
        guard AXIsProcessTrusted() else { return }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.2)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success, let wins = v as? [AXUIElement] else { return }
        var minimized: [AXUIElement] = []
        for w in wins {
            var mini: CFTypeRef?, sub: CFTypeRef?
            AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &mini)
            if (mini as? Bool) == true { minimized.append(w); continue }
            AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &sub)
            if [kAXStandardWindowSubrole as String, kAXDialogSubrole as String].contains(sub as? String ?? "") { return }
        }
        guard let w = minimized.first else { return }   // 排在最前的就是最近用过的那个
        AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementPerformAction(w, kAXRaiseAction as CFString)
    }

    private typealias DockNote = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void
    private static let dockNote: DockNote? = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
        .flatMap { dlsym($0, "CoreDockSendNotification") }.map { unsafeBitCast($0, to: DockNote.self) }
    static func dock(_ name: String) { dockNote?(name as CFString, nil) }
}

// MARK: - 窗口预览：⌘Tab 选到哪个 App，面板下面就摆出它的窗口；松手就没了，平时不存在

struct WinThumb: Identifiable {
    let id: CGWindowID
    let image: CGImage
    let title: String
    var aspect: CGFloat { CGFloat(image.width) / CGFloat(max(1, image.height)) }
}

final class PreviewModel: ObservableObject {
    @Published var wins: [WinThumb] = []
    @Published var hover: Int?
    @Published var height: CGFloat = 150   // 缩略图多高
}

enum PreviewMetrics {
    static let pad: CGFloat = 8, gap: CGFloat = 8, corner: CGFloat = 15, thumbCorner: CGFloat = 7   // 玻璃圆角 = 画面圆角 + 边框，同心
    static let space: CGFloat = 6    // 和 ⌘Tab 面板隔多远：看得出是两块，又明显是一组
    static let most = 8              // 最多摆几个窗口
    /// 一个窗口占多宽：照窗口自己的长宽比，太扁太瘦的收一收
    static func width(_ w: WinThumb, _ h: CGFloat) -> CGFloat { (h * min(2.4, max(0.55, w.aspect))).rounded() }
    static func size(_ wins: [WinThumb], _ h: CGFloat, _ label: CGFloat) -> CGSize {
        CGSize(width: wins.reduce(0) { $0 + width($1, h) } + gap * CGFloat(max(0, wins.count - 1)) + pad * 2,
               height: pad + h + label + pad)
    }
}

struct PreviewView: View {
    @ObservedObject var m: PreviewModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        HStack(alignment: .top, spacing: PreviewMetrics.gap) {
            ForEach(Array(m.wins.enumerated()), id: \.element.id) { i, w in
                let bw = PreviewMetrics.width(w, m.height)
                VStack(spacing: 0) {
                    Image(decorative: w.image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: PreviewMetrics.thumbCorner, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: PreviewMetrics.thumbCorner, style: .continuous)
                            .strokeBorder(dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12), lineWidth: 0.5))
                        .frame(width: bw, height: m.height)
                }
                .background {
                    if i == m.hover {   // 和 ⌘Tab 选中框同一种明暗
                        RoundedRectangle(cornerRadius: PreviewMetrics.thumbCorner + 4, style: .continuous)
                            .fill(Color(white: dark ? 65 / 255 : 1 - 57 / 255))
                            .blendMode(dark ? .plusLighter : .plusDarker)
                            .padding(-4)
                    }
                }
            }
        }
        .padding(PreviewMetrics.pad)
        .padding(SwitcherMetrics.margin)
    }
}

final class SwitcherPreview {
    let model = PreviewModel()
    private var panel: SwitcherPanel!
    private var glass: SwitcherGlass!
    private lazy var fader = WindowFader(panel)
    private var cache: [pid_t: [WinThumb]] = [:]   // 这一次按住 ⌘ 期间截过的
    private var pid: pid_t = 0
    private var anchor = NSRect.zero, centerX: CGFloat = 0
    private var screen: NSScreen?
    private var visible = false
    // 面板一出来就在后台把每个 App 的窗口挨个截好，换到哪个都马上有；正选着的那个插队先截
    private static let queue = DispatchQueue(label: "qdt.switcher.preview", qos: .userInteractive)
    private static let lock = NSLock()
    private static var todo: [NSRunningApplication] = []
    private static var want: pid_t = 0
    private static var session = 0     // 松手一次加一：上一次没截完的结果作废
    private static var working = false

    private func makePanel() {
        panel = SwitcherPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 240),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: AnyView(PreviewView(m: model).environment(\.layoutDirection, .leftToRight)))
        host.userInterfaceLayoutDirection = .leftToRight
        host.sizingOptions = []
        let base = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 240))
        let m = SwitcherMetrics.margin
        glass = SwitcherGlass(frame: base.bounds.insetBy(dx: m, dy: m))
        glass.cornerRadius = PreviewMetrics.corner
        glass.autoresizingMask = [.width, .height]
        host.frame = base.bounds
        host.autoresizingMask = [.width, .height]
        base.addSubview(glass)
        base.addSubview(host)
        panel.contentView = base
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
    }

    /// 面板出来时调：把这些 App 排进队里先截着
    func warm(_ items: [SwitchItem]) {
        guard CGPreflightScreenCaptureAccess() else { return }
        Self.lock.lock()
        let queued = Set(Self.todo.map { $0.processIdentifier })
        Self.todo += items.filter { cache[$0.id] == nil && !queued.contains($0.id) }.map { $0.app }
        let start = !Self.working && !Self.todo.isEmpty
        if start { Self.working = true }
        Self.lock.unlock()
        guard start else { return }
        Self.queue.async { [weak self] in
            while true {
                Self.lock.lock()
                guard !Self.todo.isEmpty else { Self.working = false; Self.lock.unlock(); return }
                let session = Self.session   // 截的这会儿松手了（又按下一次）：这份结果不要
                let i = Self.todo.firstIndex { $0.processIdentifier == Self.want } ?? 0
                let app = Self.todo.remove(at: i)
                Self.lock.unlock()
                let wins = Switcher.thumbs(of: app), id = app.processIdentifier
                DispatchQueue.main.async {
                    Self.lock.lock(); let live = Self.session == session; Self.lock.unlock()
                    guard let self, live else { return }
                    self.cache[id] = wins
                    if self.pid == id { self.present(wins) }
                }
            }
        }
    }

    /// 选中的换了、面板挪了才动；没给「录屏与系统录音」权限就不出预览（不弹提示）
    func show(_ it: SwitchItem, under g: NSRect, centerX x: CGFloat, screen s: NSScreen) {
        if it.id == pid, g == anchor, x == centerX { return }
        pid = it.id; anchor = g; centerX = x; screen = s
        Self.lock.lock(); Self.want = it.id; Self.lock.unlock()
        guard CGPreflightScreenCaptureAccess() else { return }
        if let wins = cache[it.id] { present(wins); return }
        conceal()      // 还没截到它：先收起，截好了自己会摆
        warm([it])     // 不在队里（刚打开的 App）就补进去
    }

    private func present(_ all: [WinThumb]) {
        guard !all.isEmpty, let s = screen else { conceal(); return }
        if panel == nil { makePanel() }
        let f = s.frame, maxW = f.width * 0.9
        var wins = Array(all.prefix(PreviewMetrics.most))
        let label: CGFloat = 0   // 不写窗口名字：上面图标下已经有 App 名字，这里只看画面（2026-12-15 我定的）
        var h = min(180, max(110, (f.height * 0.17).rounded()))
        // 一排放不下：先整体缩小，缩到头还放不下就少摆几个
        while true {
            let w = PreviewMetrics.size(wins, h, label).width
            if w <= maxW { break }
            if h > 84 { h = max(84, (h * maxW / w).rounded(.down) - 1) } else if wins.count > 1 { wins.removeLast() } else { break }
        }
        let size = PreviewMetrics.size(wins, h, label)
        model.height = h
        model.wins = wins
        model.hover = nil
        let x = min(max(centerX - size.width / 2, f.minX + 12), f.maxX - 12 - size.width)
        let r = NSRect(x: x.rounded(), y: anchor.minY - PreviewMetrics.space - size.height, width: size.width, height: size.height)
        panel.setFrame(r.insetBy(dx: -SwitcherMetrics.margin, dy: -SwitcherMetrics.margin), display: true)
        visible = true
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        fader.fade(to: 1, spring: 0.08)
    }

    /// 先收起来（换了个 App、还没截好）
    private func conceal() {
        guard visible else { return }
        visible = false
        model.hover = nil
        panel.ignoresMouseEvents = true
        fader.fade(to: 0, spring: 0.07) { [weak self] in
            guard let self, !self.visible else { return }
            self.panel.orderOut(nil)
        }
    }

    /// 松手、取消：收起来，截的图都扔掉
    func hide() {
        guard pid != 0 || visible else { return }
        pid = 0
        Self.lock.lock(); Self.want = 0; Self.todo = []; Self.session += 1; Self.lock.unlock()
        cache = [:]
        conceal()
    }

    /// 鼠标在预览里的第几个窗口上
    func hit(_ p: CGPoint) -> Int? {
        guard visible else { return nil }
        let g = panel.frame.insetBy(dx: SwitcherMetrics.margin, dy: SwitcherMetrics.margin)
        guard g.contains(p) else { return nil }
        var x = g.minX + PreviewMetrics.pad - PreviewMetrics.gap / 2
        for (i, w) in model.wins.enumerated() {
            let bw = PreviewMetrics.width(w, model.height) + PreviewMetrics.gap
            if p.x >= x && p.x < x + bw { return i }
            x += bw
        }
        return nil
    }
}

extension Switcher {
    private typealias HWCapture = @convention(c) (Int32, UnsafeMutablePointer<UInt32>, UInt32, UInt32) -> Unmanaged<CFArray>?
    private typealias AXGetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    /// 系统自己截单个窗口的办法（调度中心、程序坞缩略图用的）：别的桌面上的、缩到程序坞里的、隐藏起来的窗口都截得到
    private static let hwCapture: HWCapture? = sky.flatMap { dlsym($0, "SLSHWCaptureWindowList") ?? dlsym($0, "CGSHWCaptureWindowList") }
        .map { unsafeBitCast($0, to: HWCapture.self) }
    private static let axGetWindow: AXGetWindow? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
        .map { unsafeBitCast($0, to: AXGetWindow.self) }

    /// 这个 App 的 AX 窗口和各自的窗口编号
    private static func axWindows(_ pid: pid_t, timeout: Float) -> [(AXUIElement, CGWindowID)] {
        guard AXIsProcessTrusted(), let axGetWindow else { return [] }
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, timeout)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success, let wins = v as? [AXUIElement] else { return [] }
        return wins.compactMap { w in
            var id: CGWindowID = 0
            return axGetWindow(w, &id) == .success && id != 0 ? (w, id) : nil
        }
    }

    /// 这个 App 的窗口缩略图，从前到后；缩到程序坞里的、隐藏起来的排后面。在后台线程调
    fileprivate static func thumbs(of app: NSRunningApplication) -> [WinThumb] {
        let pid = app.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var info: [CGWindowID: String] = [:]   // 像样的窗口和它的名字
        var ids: [CGWindowID] = []
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  let n = w[kCGWindowNumber as String] as? Int,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bd),
                  r.width >= 100, r.height >= 50, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { continue }
            let id = CGWindowID(n)
            info[id] = w[kCGWindowName as String] as? String ?? ""
            if (w[kCGWindowIsOnscreen as String] as? Bool) == true { ids.append(id); continue }
            guard let conn, let spaces, let orderedIn else { continue }
            let c = conn()
            var placed: UInt8 = 0
            if orderedIn(c, UInt32(id), &placed) == 0, placed != 0,
               let s = spaces(c, 7, [n] as CFArray)?.takeRetainedValue() as? [Any], !s.isEmpty { ids.append(id) }
        }
        // 缩到程序坞里的、整个 App 隐藏起来的：问 App 自己
        for (w, id) in axWindows(pid, timeout: 0.15) where info[id] != nil && !ids.contains(id) {
            var sub: CFTypeRef?, mini: CFTypeRef?
            AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &mini)
            AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &sub)
            let normal = [kAXStandardWindowSubrole as String, kAXDialogSubrole as String].contains(sub as? String ?? "")
            if (mini as? Bool) == true || (app.isHidden && normal) { ids.append(id) }
        }
        ids = Array(ids.prefix(PreviewMetrics.most))
        guard !ids.isEmpty else { return [] }
        let maxH = 360   // 缩略图最高 180 点，两倍屏正好
        var shots: [CGWindowID: CGImage] = [:]
        if let hwCapture, let conn {
            let c = conn()
            for id in ids {
                var w = UInt32(id)
                // 0x800 不按屏幕形状裁，0x200 按点截（缩略图用不着两倍）
                guard let a = hwCapture(c, &w, 1, 0x800 | 0x200)?.takeRetainedValue() as? [AnyObject], let f = a.first,
                      CFGetTypeID(f) == CGImage.typeID else { continue }
                shots[id] = (f as! CGImage)
            }
        }
        if shots.isEmpty { shots = sckShots(ids, maxH: maxH) }   // 系统那个办法用不了时走公开的截图接口
        return ids.compactMap { id in
            guard let img = shots[id], img.width > 8, img.height > 8 else { return nil }
            return WinThumb(id: id, image: shrink(img, maxH: maxH), title: info[id] ?? "")
        }
    }

    private static func sckShots(_ ids: [CGWindowID], maxH: Int) -> [CGWindowID: CGImage] {
        var out: [CGWindowID: CGImage] = [:]
        let lock = NSLock(), done = DispatchSemaphore(value: 0)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { list, _ in
            let wins = (list?.windows ?? []).filter { ids.contains($0.windowID) }
            guard !wins.isEmpty else { done.signal(); return }
            let group = DispatchGroup()
            for w in wins {
                let c = SCStreamConfiguration()
                let k = min(1, CGFloat(maxH) / max(1, w.frame.height))
                c.width = max(1, Int(w.frame.width * k))
                c.height = max(1, Int(w.frame.height * k))
                c.showsCursor = false
                c.ignoreShadowsSingleWindow = true
                group.enter()
                SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c) { img, _ in
                    if let img { lock.lock(); out[w.windowID] = img; lock.unlock() }
                    group.leave()
                }
            }
            group.notify(queue: .global()) { done.signal() }
        }
        _ = done.wait(timeout: .now() + 1)
        lock.lock(); defer { lock.unlock() }
        return out
    }

    private static func shrink(_ img: CGImage, maxH: Int) -> CGImage {
        guard img.height > maxH else { return img }
        let w = max(1, img.width * maxH / img.height)
        guard let ctx = CGContext(data: nil, width: w, height: maxH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: img.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return img }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: maxH))
        return ctx.makeImage() ?? img
    }

    /// 把这个 App 的某一个窗口拿到最前面（在预览里点了它）；缩在程序坞里的先放出来
    static func raise(_ wid: CGWindowID, of app: NSRunningApplication) {
        let pid = app.processIdentifier
        let go = {
            guard let w = axWindows(pid, timeout: 0.2).first(where: { $0.1 == wid })?.0 else { return }
            var mini: CFTypeRef?
            AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &mini)
            if (mini as? Bool) == true { AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
        go()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: go)   // App 到前台后会把自己原来的主窗口提上来：再提一次
    }
}

// MARK: - 底层按键：在系统最底层接住 ⌘Tab / ⌘空格（要「辅助功能」权限）

/// 在系统底层接 ⌘Tab / ⌘空格，响应更快、更稳。
/// 远程控制（UU远程等）、虚拟机：鼠标在哪就归哪。前台是它，鼠标也正在它的窗口里（它全屏着，或者用鼠标点进过它的窗口）：
/// ⌘Tab、⌘空格 这些原样放过去，给被控的那台电脑用；鼠标移出它的窗口、滑到别的桌面，马上回到这台电脑。
/// 手势只在它全屏、鼠标在它画面里时不管（见 inRemote）。
/// 窗口模式下只是切过去、还没点进去时照常由启动台+ 处理，还能 ⌘Tab 切回别的 App。
/// 远程软件自己的面板（设备列表、输入识别码那种，见 isPanel）不是远程画面：点它不算点进去，鼠标在它上面时快捷键照常归这台电脑
final class KeyTap {
    static let shared = KeyTap()

    /// 点进去了的远程 / 虚拟机 App；前台一换成别的 App、换了桌面就作废，下次回来要再点一下
    private var armedPid: pid_t = 0 { didSet { if armedPid != oldValue { sync() } } }
    /// 前台的远程 / 虚拟机 App（前台不是这类 App 就是 0）：钩子线程拿它去看鼠标在不在它的窗口里
    private var frontRemote: pid_t = 0 { didSet { if frontRemote != oldValue { sync() } } }
    /// 查出来是远程软件自己面板的窗口（不是远程画面）：鼠标在它上面时快捷键不交出去
    private var panels: Set<CGWindowID> = [] { didSet { if panels != oldValue { sync() } } }
    private var pictures: Set<CGWindowID> = []   // 查过、是远程画面的窗口：再点马上算点进去（后台照样再查一遍，窗口会变）
    private var clickSeq = 0                     // 一共点了几下：查窗口的那一会儿又点了别处，查回来的就不算数
    private static let kindQueue = DispatchQueue(label: "qdt.remote.kind", qos: .userInitiated)
    private typealias AXGetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let axWindowID: AXGetWindow? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
        .map { unsafeBitCast($0, to: AXGetWindow.self) }

    /// 这个窗口是不是远程软件自己的面板：带标题栏的普通窗口，大小固定、也没有全屏键（远程画面都能拉大拉小）。
    /// 要问那个 App，只在后台线程叫；问不到、对不上号的都当远程画面，和不查一样
    private static func isPanel(pid: pid_t, window wid: CGWindowID, bounds r: CGRect) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        func value(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
        }
        guard let wins = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return false }
        let win = wins.first { w in
            var id: CGWindowID = 0
            if let f = axWindowID, f(w, &id) == .success { return id == wid }
            // 取不到窗口编号：按位置、大小对
            var pos = CGPoint.zero, size = CGSize.zero
            guard let pv = value(w, kAXPositionAttribute), let sv = value(w, kAXSizeAttribute),
                  CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID(),
                  AXValueGetValue(pv as! AXValue, .cgPoint, &pos), AXValueGetValue(sv as! AXValue, .cgSize, &size) else { return false }
            return abs(pos.x - r.minX) < 3 && abs(pos.y - r.minY) < 3 && abs(size.width - r.width) < 3 && abs(size.height - r.height) < 3
        }
        guard let win, value(win, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole as String else { return false }
        var canResize: DarwinBoolean = true
        guard AXUIElementIsAttributeSettable(win, kAXSizeAttribute as CFString, &canResize) == .success, !canResize.boolValue else { return false }
        return value(win, "AXFullScreenButton") == nil
    }

    /// 「远程 / 虚拟机接着键盘」变了就通知（前台是它，全屏着或点进去过，不看鼠标在哪）：
    /// 接着时 ⌘Tab、⌘空格 的备用快捷键要撤掉（不然照样被这边截走，那边收不到），出来再装回
    var onRemoteChange: [String: (Bool) -> Void] = [:]
    private var wasEngaged = false
    private func remoteMaybeChanged() {
        var pid: pid_t = 0
        if let app = NSWorkspace.shared.frontmostApplication, isRemote(app) { pid = app.processIdentifier }
        frontRemote = pid
        let now = remoteEngaged
        guard now != wasEngaged else { return }
        wasEngaged = now
        for f in onRemoteChange.values { f(now) }
    }

    private init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if a.processIdentifier != self.armedPid { self.armedPid = 0 }
            self.recheckSoon()
        }
        // 切桌面、进出全屏：点进去过的作废（滑到别的桌面，那边剩下的只是它的列表窗口）；全屏动画要一会儿，过一下再看
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.armedPid = 0
            self?.recheckSoon()
        }
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.clicked()
        }
    }

    /// 心跳每秒调一次：前台是不是远程 App、备用快捷键撤不撤跟上（比如远程 App 自己进了全屏）
    func refreshRemote() { remoteMaybeChanged() }

    private func recheckSoon() {
        remoteMaybeChanged()
        for t in [0.4, 1.2] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in self?.remoteMaybeChanged() } }
    }

    /// 前台是全屏的远程 / 虚拟机 App（窗口铺满整块屏幕）
    var remoteFullScreenFront: Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, isRemote(app) else { return false }
        let pid = app.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { w in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowLayer as String] as? Int) == 0,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bd) else { return false }
            return NSScreen.screens.contains { abs($0.frame.width - r.width) < 2 && abs($0.frame.height - r.height) < 2 }
        }
    }

    /// 远程 / 虚拟机接着键盘：前台是它，而且全屏着，或者用鼠标点进过它的窗口（不看鼠标现在在哪）。备用快捷键撤不撤看它
    var remoteEngaged: Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, isRemote(app) else { return false }
        return app.processIdentifier == armedPid || remoteFullScreenFront
    }

    /// 鼠标正在远程 / 虚拟机全屏的画面里（前台是它）：手势看它，这一下不管。鼠标移到别的屏幕、滑到别的桌面就照常。
    /// 窗口模式下手势一直归这台电脑（点进去过也一样：桌面就在眼前，捏合打开启动台是自然的）；按键在钩子线程上自己查
    var inRemote: Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, isRemote(app) else { return false }
        let pid = app.processIdentifier
        let now = DispatchTime.now().uptimeNanoseconds
        // 手势一秒报上百次：刚查过的直接用，不用每次都列一遍窗口
        if let c = lastPointerCheck, c.pid == pid, now &- c.at < 150_000_000 { return c.result }
        let r = Self.pointerInRemote(pid: pid, armed: false, at: pointer)
        lastPointerCheck = (pid, now, r)
        return r
    }
    private var lastPointerCheck: (pid: pid_t, at: UInt64, result: Bool)?

    /// 鼠标现在在哪（从屏幕左上角起算，和系统窗口列表、按键事件里的位置同一套）
    private var pointer: CGPoint {
        let m = NSEvent.mouseLocation
        return CGPoint(x: m.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - m.y)
    }

    /// 鼠标（p）是不是在 pid 这个远程 / 虚拟机 App 的窗口里：点进去过（armed）的，它的哪个窗口都算（它自己的面板 panels 除外）；
    /// 没点进去过的，要它正全屏着（有铺满整块屏幕的窗口）。只看系统的窗口列表，钩子线程、主线程都能调
    static func pointerInRemote(pid: pid_t, armed: Bool, at p: CGPoint, panels: Set<CGWindowID> = []) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        let screens = ids.prefix(Int(n)).map { CGDisplayBounds($0) }
        func fills(_ r: CGRect) -> Bool { screens.contains { abs($0.width - r.width) < 2 && abs($0.height - r.height) < 2 } }
        let me = getpid()
        var full = armed
        var top: pid_t?, topID: CGWindowID = 0   // 鼠标底下最上面那个窗口是谁的、是哪个
        for w in list {
            guard let owner = w[kCGWindowOwnerPID as String] as? pid_t, owner != me,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bd) else { continue }
            // 只看普通窗口那一层：系统的鼠标指针、菜单栏、程序坞盖在上面的整屏透明层都排在窗口列表最前面，不能算「挡在上面」
            guard (w[kCGWindowLayer as String] as? Int ?? 0) == 0 else { continue }
            if owner == pid, fills(r) { full = true }
            if top == nil, r.contains(p), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 {
                top = owner
                topID = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            }
        }
        return full && top == pid && !panels.contains(topID)
    }

    /// 测试用（通知 remote）：现在的判断写成一句；带「:进程号:x,y:1」就按假设的鼠标位置、点没点进去过来算；
    /// 「:click」当作在鼠标这里点了一下，「:click:x,y」当作在 (x,y) 点了一下（查那个窗口是面板还是远程画面，过半秒再发 remote 看结果）
    func remoteTest(_ arg: String) -> String {
        let parts = arg.split(separator: ":").map(String.init)
        if parts.first == "click" {
            let xy = parts.count > 1 ? parts[1].split(separator: ",").compactMap { Double($0) } : []
            let p = xy.count == 2 ? CGPoint(x: xy[0], y: xy[1]) : pointer
            clicked(at: p)
            return "远程：当作在 (\(Int(p.x)),\(Int(p.y))) 点了一下"
        }
        if parts.count >= 2, let pid = pid_t(parts[0]) {
            let xy = parts[1].split(separator: ",").compactMap { Double($0) }
            guard xy.count == 2 else { return "远程：位置写成 x,y" }
            let armed = parts.count > 2 && parts[2] == "1"
            let hit = Self.pointerInRemote(pid: pid, armed: armed, at: CGPoint(x: xy[0], y: xy[1]), panels: panels)
            return "远程：进程 \(pid)，鼠标假设在 (\(Int(xy[0])),\(Int(xy[1])))\(armed ? "，点进去过" : "") → \(hit ? "在它的窗口里" : "不在")"
        }
        let p = pointer
        let keys = frontRemote != 0 && Self.pointerInRemote(pid: frontRemote, armed: frontRemote == armedPid, at: p, panels: panels)
        return "远程：前台的远程 App \(frontRemote)，点进去过的 \(armedPid)，备用快捷键撤掉 \(remoteEngaged)，鼠标 (\(Int(p.x)),\(Int(p.y)))：按键交给它 \(keys)，手势交给它 \(inRemote)；它自己的面板窗口 \(panels.sorted())，远程画面窗口 \(pictures.sorted())"
    }

    /// 点到的是远程 / 虚拟机 App 的窗口，就算点进去了；点的是它自己的面板不算。
    /// 是不是面板要问那个 App，放后台查：第一次点要等查完才算点进去（一般几毫秒），查过是远程画面的马上算
    private func clicked(at point: CGPoint? = nil) {
        let p = point ?? pointer
        clickSeq += 1
        let seq = clickSeq
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let me = ProcessInfo.processInfo.processIdentifier
        for w in list {
            // 只看普通窗口那一层（系统的鼠标指针、菜单栏、程序坞的透明层排在最前面，不是点到的东西）
            guard (w[kCGWindowLayer as String] as? Int ?? 0) == 0,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bd), r.contains(p),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01, (w[kCGWindowOwnerPID as String] as? pid_t) != me else { continue }
            if let pid = w[kCGWindowOwnerPID as String] as? pid_t, let app = NSRunningApplication(processIdentifier: pid), isRemote(app) {
                let wid = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
                if pictures.contains(wid) { arm(pid) }
                Self.kindQueue.async { [weak self] in
                    let panel = Self.isPanel(pid: pid, window: wid, bounds: r)
                    DispatchQueue.main.async {
                        guard let self else { return }
                        if self.panels.count + self.pictures.count > 200 { self.panels = []; self.pictures = [] }
                        if panel {
                            self.pictures.remove(wid)
                            self.panels.insert(wid)
                        } else {
                            self.panels.remove(wid)
                            self.pictures.insert(wid)
                            if seq == self.clickSeq { self.arm(pid) }
                        }
                    }
                }
            }
            return
        }
    }
    private func arm(_ pid: pid_t) {
        armedPid = pid
        remoteMaybeChanged()   // 本来就在前台：马上算进去了；不在前台的等它切到前台时再算
    }
    var onCmdTab: ((Int) -> Void)? { didSet { sync() } }                 // 1 往后，-1 往前
    var whileSwitching: ((Int, Bool) -> Bool)?                           // 切换中按的其他键（Q Esc 方向键 `）
    var onCmdSpace: (() -> Void)? { didSet { sync() } }
    var onCmdDown: (() -> Void)?   // 按下 ⌘（可能马上要按 Tab）
    var onCmdUp: (() -> Void)?     // ⌘Tab 切换中松开 ⌘
    var hotCode: Int64 = 49 { didSet { sync() } }                          // 打开启动台+ 搜索的快捷键（默认 ⌘空格）
    var hotFlags: CGEventFlags = .maskCommand { didSet { sync() } }
    var onClip: (() -> Void)? { didSet { sync() } }                       // 打开最近拷贝的快捷键（默认 ⌥V）
    var clipCode: Int64 = 9 { didSet { sync() } }
    var clipFlags: CGEventFlags = .maskAlternate { didSet { sync() } }
    var onShot: (() -> Void)? { didSet { sync() } }                       // 截图的快捷键（默认 ⇧⌘4）
    var shotCode: Int64 = 20 { didSet { sync() } }
    var shotFlags: CGEventFlags = [.maskShift, .maskCommand] { didSet { sync() } }
    var shotSystem: Int32? { didSet { sync() } }                           // 和它撞上的系统截屏快捷键（启动台+ 卡住时守护进程会先还给系统）
    var recording = false { didSet { sync() } }                            // 设置里正在录新的快捷键：全部放过
    var whileSwitchingActive = false { didSet { sync() } }                 // ⌘Tab 面板正开着（这时照常处理）
    var shotBusy = false { didSet { sync() } }                             // 正在截图（框选到编辑完）：⌘Tab 不切 App，搜索、最近拷贝、截图的快捷键都不理
    private(set) var running = false
    private var tap: CFMachPort?
    private var retry: Timer?

    // 钩子在自己的线程上跑：每个按键都先经过它，所以它绝不等主线程（主线程卡住也不拖慢、不吞掉别的按键）。
    // 放不放行在这里马上定，要做的事（打开搜索、切换 App）交给主线程去做
    private struct Snap {
        var hotCode: Int64 = 49, hotFlags: CGEventFlags = .maskCommand
        var clipCode: Int64 = 9, clipFlags: CGEventFlags = .maskAlternate
        var shotCode: Int64 = 20, shotFlags: CGEventFlags = [.maskShift, .maskCommand], shot = false, shotSystem: Int32?
        var recording = false, switching = false, cmdTab = false, cmdSpace = false, clip = false, shotBusy = false
        var remotePid: pid_t = 0, remoteArmed = false   // 前台的远程 / 虚拟机 App（没有是 0）、点没点进去过
        var panels: Set<CGWindowID> = []                // 远程软件自己的面板窗口（不是远程画面）
    }
    private var snap = Snap()                // 主线程改设置时更新，钩子线程读
    private let snapLock = NSLock()
    private var swallowUp: Set<Int64> = []   // 只在钩子线程用
    private var dropped = false              // 权限没了、钩子已经拆掉（钩子线程也读：拆掉的不再打开）
    private var tabHeld = false              // 只在钩子线程用：⌘Tab 吞下后 ⌘ 还按着（主线程还没把面板开起来时，Q Esc 方向键也归切换器）
    private var cmdDown = false              // 只在钩子线程用：⌘ 现在是不是按着（按下那一下提前准备 ⌘Tab 的列表）

    private func sync() {
        snapLock.lock()
        snap = Snap(hotCode: hotCode, hotFlags: hotFlags, clipCode: clipCode, clipFlags: clipFlags,
                    shotCode: shotCode, shotFlags: shotFlags, shot: onShot != nil, shotSystem: shotSystem,
                    recording: recording,
                    switching: whileSwitchingActive, cmdTab: onCmdTab != nil, cmdSpace: onCmdSpace != nil, clip: onClip != nil,
                    shotBusy: shotBusy, remotePid: frontRemote, remoteArmed: frontRemote != 0 && frontRemote == armedPid, panels: panels)
        snapLock.unlock()
    }

    /// 钩子线程上现查：按这一下时是不是正在操作远程 / 虚拟机（前台是它，鼠标也在它的窗口里）
    private func remoteNow(_ s: Snap, _ e: CGEvent) -> Bool {
        s.remotePid != 0 && Self.pointerInRemote(pid: s.remotePid, armed: s.remoteArmed, at: CGEvent(source: nil)?.location ?? e.location, panels: s.panels)
    }

    /// 没权限时每 5 秒再试一次：在系统设置里打开「辅助功能」后自动生效
    func ensure() {
        guard !running else { return }
        if start() { return }
        guard retry == nil else { return }
        retry = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if self.running || self.start() { t.invalidate(); self.retry = nil }
        }
    }

    // 「辅助功能」用到一半被关掉、或者从名单里删掉了：钩子还挂在系统里的话，整台电脑的键盘可能跟着卡住
    // （苹果开发者论坛 735204、844416 有人报过；这种情况没法在自己电脑上放心实测）。所以每 10 秒、系统说权限有变、
    // 钩子被系统关掉时各看一眼，不行了马上拆掉（鼠标滚轮的钩子也一起），回到每 5 秒再试，权限回来自动接上；
    // 这期间 ⌘Tab、⌘空格 走备用的快捷键。
    // 光问系统「允许没有」不够（从名单里删掉时那句话不一定跟着变），所以再试着建一个钩子（0.25 毫秒，放后台）：
    // 试的那个只要写字板的事件（平时根本没有，不碰真的按键），建不出来就是不让了；锁着屏、这个账号不在前台时建不出来不算
    private static let probeQueue = DispatchQueue(label: "qdt.keytap.probe", qos: .utility)
    func checkLost() {
        guard running else { return }
        Self.probeQueue.async {
            guard !Self.allowed() else { return }
            DispatchQueue.main.async { self.drop() }
        }
    }
    private static func allowed() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        if let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                     eventsOfInterest: CGEventMask(1 << CGEventType.tabletProximity.rawValue),
                                     callback: { _, _, e, _ in Unmanaged.passUnretained(e) }, userInfo: nil) {
            CGEvent.tapEnable(tap: t, enable: false)
            CFMachPortInvalidate(t)
            return true
        }
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return d["CGSSessionScreenIsLocked"] as? Bool == true || d["kCGSSessionOnConsoleKey"] as? Bool == false
    }
    private func drop() {
        guard running, let t = tap else { return }
        dropped = true
        CGEvent.tapEnable(tap: t, enable: false)
        CFMachPortInvalidate(t)   // 端口一作废，钩子线程的事件源跟着失效，那个线程自己结束
        running = false
        Store.log("「辅助功能」权限被收回了：按键和鼠标滚轮的钩子先拆掉（⌘Tab、⌘空格 改走备用的快捷键），权限回来自动接上")
        SmoothScroll.shared.permissionLost()
        ensure()
    }
    #if PERSONAL
    /// 测试用（通知 keytap:drop）：当成权限被收回了，走一遍拆掉、再接上
    func testDrop() { drop() }
    /// 测试用（通知 keytap）：按键钩子现在接没接上
    var stateText: String { "按键钩子：在用 \(running)，开着 \(tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false)，拆过 \(dropped)，系统说允许 \(AXIsProcessTrusted())，试建 \(Self.allowed())，正在录键 \(recording)" }
    #endif

    private func start() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
            | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, event, _ in
                                            KeyTap.shared.handle(type, event)
                                        }, userInfo: nil) else { return false }
        if dropped { dropped = false; Store.log("「辅助功能」权限回来了：按键钩子重新接上") }
        sync()
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        let th = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
            CFRunLoopRun()
        }
        th.name = "启动台+ 按键"
        th.qualityOfService = .userInteractive
        th.start()
        tap = t
        running = true
        return true
    }

    /// 这个 App 是不是远程控制 / 虚拟机（按用途识别，换别人电脑也能认）；按进程记住，不用每次都查
    private var remoteCache: [pid_t: Bool] = [:]
    private func isRemote(_ app: NSRunningApplication) -> Bool {
        if let v = remoteCache[app.processIdentifier] { return v }
        let remote = Self.remoteKind(app)
        remoteCache[app.processIdentifier] = remote
        return remote
    }
    /// 现查一遍，不记（哪个线程都能调；平滑滚动在自己的线程上用，自己记）
    static func remoteKind(_ app: NSRunningApplication) -> Bool {
        guard let path = app.bundleURL?.path, let info = AppScanner.info(path: path) else { return false }
        return info.tags.contains { ["远程", "远程控制", "远程桌面", "虚拟机"].contains($0) }
    }

    /// 交给主线程去做；主线程卡住那会儿攒下的不再补做（那时守护进程已经交给系统处理了）
    private func perform(_ work: @escaping () -> Void) {
        let t = DispatchTime.now().uptimeNanoseconds
        DispatchQueue.main.async {
            guard !Stall.catchingUp, Double(DispatchTime.now().uptimeNanoseconds &- t) / 1e9 < Stall.limit else { return }
            work()
        }
    }

    /// 在钩子线程上跑
    fileprivate func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(e)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // 自己拆掉的（权限没了）不再打开；被系统关掉的照常打开，顺便叫主线程看一眼权限还在不在
            if !dropped {
                if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
                DispatchQueue.main.async { KeyTap.shared.checkLost() }
            }
            tabHeld = false; swallowUp.removeAll(); cmdDown = false   // 停着那会儿漏了松开 ⌘：不清的话下一个 ⌘Q、⌘方向键会被吞掉
            return pass
        }
        let f = e.flags
        snapLock.lock()
        let s = snap
        snapLock.unlock()
        if type == .flagsChanged {
            let cmd = f.contains(.maskCommand)
            // ⌘Tab 切换中松开 ⌘：马上告诉主线程切过去（不用等每 1/120 秒查一次）
            if !cmd && cmdDown && (s.switching || tabHeld) { perform { KeyTap.shared.onCmdUp?() } }
            if !cmd { tabHeld = false }
            if cmd && !cmdDown && s.cmdTab && !s.recording && !s.shotBusy && !remoteNow(s, e) { perform { KeyTap.shared.onCmdDown?() } }
            cmdDown = cmd
            return pass
        }
        if s.recording { return pass }
        let code = e.getIntegerValueField(.keyboardEventKeycode)
        let mods = f.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        let isHot = code == s.hotCode && mods == s.hotFlags
        let hotOn = isHot && s.cmdSpace   // 搜索关着时它的快捷键不占位置，别的功能可以用同一个键
        let isClip = s.clip && code == s.clipCode && mods == s.clipFlags && !hotOn
        let isShot = s.shot && code == s.shotCode && mods == s.shotFlags && !hotOn && !isClip
        let switching = s.switching || tabHeld
        // 正在截图（框选、编辑）：截图是前台的事，还没做完。⌘Tab 不切 App（系统的切换器也不给），
        // 打开搜索（系统聚焦的 ⌘空格 也一样）、最近拷贝、再按截图都不理
        if s.shotBusy, type == .keyDown, (code == 48 && f.contains(.maskCommand)) || isHot || isClip || isShot {
            swallowUp.insert(code)
            return nil
        }
        // 正在操作远程控制 / 虚拟机（前台是它，鼠标在它全屏的画面里或点进去过的窗口里）：快捷键交给它（发给被控的电脑），启动台+ 不管
        if type == .keyDown, s.cmdTab || s.cmdSpace || s.clip || s.shot, (code == 48 && f.contains(.maskCommand)) || isHot || isClip || isShot, !switching, remoteNow(s, e) {
            return pass
        }
        // 一直按着不放时系统会连发：只认按下的那一下（不然按住就一开一关来回闪）
        let repeated = e.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if type == .keyDown, isHot, !switching, s.cmdSpace {   // 打开搜索的快捷键（可以自己设）
            // 主程序卡住、守护进程已经把 ⌘空格 还给了系统聚焦：交给系统
            if code == 49 && s.hotFlags == .maskCommand && Switcher.systemHas(64) { return pass }
            swallowUp.insert(code)
            if !repeated { perform { KeyTap.shared.onCmdSpace?() } }
            return nil
        }
        if type == .keyDown, isClip, !switching {   // 打开最近拷贝的快捷键（可以自己设）
            swallowUp.insert(code)
            if !repeated { perform { KeyTap.shared.onClip?() } }
            return nil
        }
        if type == .keyDown, isShot {   // 截图的快捷键（可以自己设）；⌘Tab 面板开着时也认：能把面板截下来
            // 主程序卡住、守护进程已经把系统截屏还回去了：交给系统
            if let id = s.shotSystem, Switcher.systemHas(id) { return pass }
            swallowUp.insert(code)
            if !repeated { AreaPicker.arm(); perform { KeyTap.shared.onShot?(); AreaPicker.settle() } }   // 按下就把鼠标接过来，框选层出来前按下拖动也不漏
            return nil
        }
        if type == .keyUp {
            return swallowUp.remove(code) != nil ? nil : pass
        }
        guard type == .keyDown, f.contains(.maskCommand), !f.contains(.maskControl), !f.contains(.maskAlternate) else { return pass }
        let shift = f.contains(.maskShift)
        if code == 48, s.cmdTab {                                            // ⌘Tab / ⌘⇧Tab
            if !switching && Switcher.systemHas(1) { return pass }          // 已经还给系统的切换器（主程序卡住时）
            tabHeld = true
            swallowUp.insert(code)
            perform { KeyTap.shared.onCmdTab?(shift ? -1 : 1) }
            return nil
        }
        if switching, let id = Switcher.switchingKey(Int(code), shift) {   // 切换中的 Q Esc 方向键 `
            swallowUp.insert(code)
            // 按住不放时系统会连发：只有左右挪（← → `）跟着连发。Q 只认按下的那一下：它是强制退出、不问保存，
            // 按住稍久就会把补上来的 App 一个接一个结束掉（连发每秒十来下）；要连退几个就一下一下按
            if !repeated || [113, 114, 117, 118].contains(id) { perform { _ = KeyTap.shared.whileSwitching?(Int(code), shift) } }
            return nil
        }
        return pass
    }
}

// MARK: - 改键

/// 一条改键：from 换成 to（HID 键码：高 32 位是页，低 32 位是键，比如 0x700000039 = 大写锁定）
struct KeyMap: Codable, Equatable, Hashable {
    var from: Int
    var to: Int
}

/// 用系统自带的 hidutil 在键盘最底层改键：所有键盘、所有 App、输密码时都有效，不用权限；
/// 比快捷键、⌘Tab 先生效（快捷键认的是改完以后的键）。重启电脑就失效，所以每次打开都重设；退出时还原
enum KeyRemap {
    static let capsLock = 0x700000039
    private static let probe = 0x70000006F     // F20：录键时大写锁定临时换成它（不然一按大写灯就亮了）
    private static var applied: [KeyMap]?      // 现在设上去的；nil = 没改过
    private static var recording = false
    /// 记号：录键用的临时键（大写锁定 → F20）设在系统里。录到一半被强制退出、崩溃时，守护进程和下次打开靠它知道要清；
    /// 写、删都排在设键的那条队列上，和设键的先后不会乱
    private static var probeMark: URL { Store.dir.appendingPathComponent(".keymap_probe") }

    /// 按设置改；从没开过就不碰（免得冲掉别的软件设的）
    static func apply(_ on: Bool, _ maps: [KeyMap]) {
        guard !recording else { return }
        let want = on ? maps.filter { $0.from != $0.to } : []
        // 上次录到一半就没了，临时键还留在系统里（大写锁定会一直失灵）：这次哪怕没改键也设一遍，把它清掉
        let stale = applied == nil && FileManager.default.fileExists(atPath: probeMark.path)
        if applied == nil && want.isEmpty && !stale { return }
        guard want != applied else { return }
        set(want)
        if stale { queue.async { try? FileManager.default.removeItem(at: probeMark) } }
        applied = want
    }

    /// 别的改键软件（比如 Hyperkey 退出时）可能把键位清掉：再设一次
    static func reassert() {
        if !recording, let a = applied, !a.isEmpty { set(a) }
    }

    /// 正常退出时还原
    static func restore() {
        // 正在录键时退出：临时换上去的键也要清掉；没什么要清的，也等排着的设键跑完再走（刚录完键就退出）
        if recording || applied?.isEmpty == false { set([], wait: true) } else { queue.sync {} }
        recording = false
        applied = nil
        try? FileManager.default.removeItem(at: probeMark)
    }

    /// 守护进程用：主程序意外退出时按设置还原
    static func restoreIfOn() {
        let d = AppSettings.shared.data
        let probing = FileManager.default.fileExists(atPath: probeMark.path)   // 主程序没了的时候正在录键：临时键还在系统里
        if probing || d.keyMaps.contains(where: { $0.from != $0.to }) { set([], wait: true) }   // 真改了键才还原，没改过的不碰系统的
        try? FileManager.default.removeItem(at: probeMark)
    }

    /// 录键：先撤掉所有改键，按到的就是键盘上真正的那个键
    static func beginRecording() {
        recording = true
        queue.async { try? Data().write(to: probeMark) }
        set([KeyMap(from: capsLock, to: probe)])
    }

    static func endRecording() {
        guard recording else { return }
        recording = false
        set(applied ?? [])
        queue.async { try? FileManager.default.removeItem(at: probeMark) }
        if applied == nil { applied = [] }
    }

    /// 录键时按下的是哪个键；修饰键只认按下那一下
    static func hid(_ e: NSEvent) -> Int? {
        let code = Int(e.keyCode)
        if e.type == .keyDown { return code == 90 ? capsLock : table[code] }
        guard e.type == .flagsChanged else { return nil }
        let f = e.modifierFlags
        switch code {
        case 57: capsLockOff(); return capsLock   // 没换成 F20（极少见）：大写灯已经亮了，关掉
        case 54, 55: return f.contains(.command) ? table[code] : nil
        case 56, 60: return f.contains(.shift) ? table[code] : nil
        case 58, 61: return f.contains(.option) ? table[code] : nil
        case 59, 62: return f.contains(.control) ? table[code] : nil
        case 63: return f.contains(.function) ? table[code] : nil
        default: return nil
        }
    }

    /// 按键显示的名字
    static func name(_ hid: Int) -> String {
        if let n = named[hid] { return n }
        guard let code = table.first(where: { $0.value == hid })?.key else { return String(format: "#%llX", hid) }
        let pad: Set<Int> = [65, 67, 69, 71, 75, 76, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
        let k = HotKeyText.key(code)
        return pad.contains(code) ? L("小键盘 ", "Keypad ", "Teclado num. ", "لوحة الأرقام ") + k : k
    }

    private static var named: [Int: String] {
        let left = L("左 ", "Left ", "", ""), right = L("右 ", "Right ", "", "")
        let l2 = L("", "", " izq.", " الأيسر"), r2 = L("", "", " der.", " الأيمن")
        return [
            0x700000039: L("⇪ 大写锁定", "⇪ Caps Lock", "⇪ Bloq Mayús", "⇪ \u{2066}Caps Lock\u{2069}"),
            0x700000028: L("↩ 回车", "↩ Return", "↩ Retorno", "↩ إدخال"),
            0x700000058: L("⌤ 小键盘回车", "⌤ Enter", "⌤ Intro", "⌤ إدخال"),
            0x700000029: "⎋ Esc",
            0x70000002A: L("⌫ 删除", "⌫ Delete", "⌫ Borrar", "⌫ حذف"),
            0x70000004C: L("⌦ 向前删除", "⌦ Forward Delete", "⌦ Suprimir", "⌦ حذف للأمام"),
            0x70000002B: "⇥ Tab",
            0x70000002C: L("空格", "Space", "Espacio", "مسافة"),
            0x7000000E0: left + "⌃ Control" + l2, 0x7000000E4: right + "⌃ Control" + r2,
            0x7000000E1: left + "⇧ Shift" + l2, 0x7000000E5: right + "⇧ Shift" + r2,
            0x7000000E2: left + "⌥ Option" + l2, 0x7000000E6: right + "⌥ Option" + r2,
            0x7000000E3: left + "⌘ Command" + l2, 0x7000000E7: right + "⌘ Command" + r2,
            0xFF00000003: "fn 🌐",
            0x700000050: "←", 0x70000004F: "→", 0x700000052: "↑", 0x700000051: "↓",
            0x70000004A: "↖ Home", 0x70000004D: "↘ End", 0x70000004B: "⇞ Page Up", 0x70000004E: "⇟ Page Down",
        ]
    }

    /// 按键（系统键码）对应的 HID 键码
    private static let table: [Int: Int] = {
        let pairs: [(Int, Int)] = [
            (0, 0x04), (1, 0x16), (2, 0x07), (3, 0x09), (4, 0x0B), (5, 0x0A), (6, 0x1D), (7, 0x1B), (8, 0x06), (9, 0x19),
            (10, 0x64), (11, 0x05), (12, 0x14), (13, 0x1A), (14, 0x08), (15, 0x15), (16, 0x1C), (17, 0x17), (18, 0x1E), (19, 0x1F),
            (20, 0x20), (21, 0x21), (22, 0x23), (23, 0x22), (24, 0x2E), (25, 0x26), (26, 0x24), (27, 0x2D), (28, 0x25), (29, 0x27),
            (30, 0x30), (31, 0x12), (32, 0x18), (33, 0x2F), (34, 0x0C), (35, 0x13), (36, 0x28), (37, 0x0F), (38, 0x0D), (39, 0x34),
            (40, 0x0E), (41, 0x33), (42, 0x31), (43, 0x36), (44, 0x38), (45, 0x11), (46, 0x10), (47, 0x37), (48, 0x2B), (49, 0x2C),
            (50, 0x35), (51, 0x2A), (53, 0x29), (54, 0xE7), (55, 0xE3), (56, 0xE1), (57, 0x39), (58, 0xE2), (59, 0xE0), (60, 0xE5),
            (61, 0xE6), (62, 0xE4), (64, 0x6C), (65, 0x63), (67, 0x55), (69, 0x57), (71, 0x53), (75, 0x54), (76, 0x58), (78, 0x56),
            (79, 0x6D), (80, 0x6E), (81, 0x67), (82, 0x62), (83, 0x59), (84, 0x5A), (85, 0x5B), (86, 0x5C), (87, 0x5D), (88, 0x5E),
            (89, 0x5F), (91, 0x60), (92, 0x61), (93, 0x89), (94, 0x87), (95, 0x85), (96, 0x3E), (97, 0x3F), (98, 0x40), (99, 0x3C),
            (100, 0x41), (101, 0x42), (102, 0x91), (103, 0x44), (104, 0x90), (105, 0x68), (106, 0x6B), (107, 0x69), (109, 0x43), (110, 0x65),
            (111, 0x45), (113, 0x6A), (114, 0x49), (115, 0x4A), (116, 0x4B), (117, 0x4C), (118, 0x3D), (119, 0x4D), (120, 0x3B), (121, 0x4E),
            (122, 0x3A), (123, 0x50), (124, 0x4F), (125, 0x51), (126, 0x52),
        ]
        var t = Dictionary(uniqueKeysWithValues: pairs.map { ($0.0, 0x700000000 + $0.1) })
        t[63] = 0xFF00000003   // fn / 🌐
        return t
    }()

    private static func capsLockOff() {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard svc != 0 else { return }
        defer { IOObjectRelease(svc) }
        var c: io_connect_t = 0
        guard IOServiceOpen(svc, mach_task_self_, UInt32(kIOHIDParamConnectType), &c) == KERN_SUCCESS else { return }
        IOHIDSetModifierLockState(c, Int32(kIOHIDCapsLockState), false)
        IOServiceClose(c)
    }

    /// hidutil 一次要几十毫秒：在后台按顺序跑，点设置里的按钮不卡；退出、还原时等它跑完
    private static let queue = DispatchQueue(label: "qdt.keyremap", qos: .userInitiated)
    private static func set(_ maps: [KeyMap], wait: Bool = false) {
        let list = maps.map { "{\"HIDKeyboardModifierMappingSrc\":\($0.from),\"HIDKeyboardModifierMappingDst\":\($0.to)}" }.joined(separator: ",")
        let run = {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
            p.arguments = ["property", "--set", "{\"UserKeyMapping\":[\(list)]}"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run(); p.waitUntilExit() } catch { Store.log("键盘映射没设上：\(error.localizedDescription)"); return }
            if p.terminationStatus != 0 { Store.log("键盘映射没设上：hidutil 返回 \(p.terminationStatus)") }
        }
        wait ? queue.sync(execute: run) : queue.async(execute: run)
    }
}
