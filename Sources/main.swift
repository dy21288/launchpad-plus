// 程序入口：窗口、显示/隐藏、鼠标键盘触控板、快捷键、拖到程序坞、菜单
import AppKit
import SwiftUI
import Carbon
import ServiceManagement
import Quartz

final class LauncherWindow: NSWindow {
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
        return t
    }()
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

final class ComposeTextView: NSTextView {
    var onComposing: ((Bool) -> Void)?
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onComposing?(hasMarkedText())
    }
    override func unmarkText() {
        super.unmarkText()
        onComposing?(hasMarkedText())
    }
    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        onComposing?(hasMarkedText())
    }
}

final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

final class Controller: NSObject, NSApplicationDelegate {
    let settings = AppSettings.shared
    lazy var state = LauncherState(settings: settings)

    var win: LauncherWindow!
    private var content: NSView!   // 图标、搜索框这一层（背景在它下面）：打开时比背景晚一点出来，关闭时早一点消失
    var settingsWindow: NSWindow?
    private(set) var visible = false
    private var shownAt = Date.distantPast
    private var hiddenAt = Date.distantPast

    private var press: Press?
    private var longPressTimer: Timer?
    private var scrollAccum: CGFloat = 0
    private var lastScrollDelta: CGFloat = 0
    /// 这一下双指滑动是什么：还没看出来 / 翻页 / 往下拉（进搜索框）/ 往上推（打开最近拷贝）/ 最近拷贝开着时往下拉（收起）/ 拉完了（剩下的不管）
    private enum SwipeKind { case undecided, page, pull, push, fold, done }
    private var swipeKind = SwipeKind.undecided
    /// 启动台正在打开 / 关闭：手势还没走完、捏合的手指还没全抬起来，或者刚打开不到 0.35 秒。
    /// 这时开始的双指滑（上下拉搜索、推最近拷贝，左右翻页）整段不管，免得手指抬起时顺带滑一下就误触发
    private var settling: Bool {
        interactive != nil || SwipeGuard.isOn(.pinch) || Date().timeIntervalSince(shownAt) < 0.35
    }
    private var swipeSum = CGPoint.zero   // 这一下手指走了多远（手指方向，往右、往下为正）
    private static let pullSpring = Animation.spring(response: 0.26, dampingFraction: 0.72)   // 搜索框弹回去：快、带一点点回弹
    private var lastWheel = Date.distantPast
    private var editByOption = false
    private var dockDragApps: [AppInfo] = []   // 正在拖进程序坞的 App（一起拖的可以有好几个）
    private let launchedAt = Date()
    private var quickRelaunch = false       // 系统设置开了权限后让我们「退出并重新打开」：退出时不把程序坞、手势还回去，马上回来
    private var guideWindow: NSWindow?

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
        lastOtherApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  a != NSRunningApplication.current else { return }
            self?.lastOtherApp = a
        }
        if settings.data.replaceSystem && !settings.data.didTakeOver { askTakeOver() } else { lastReplace = settings.data.replaceSystem }
        askLoginIfNeeded()
        askPermissionsIfNeeded()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.spaceChanged()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.visible else { return }
            self.layout(on: self.win.screen ?? NSScreen.main ?? NSScreen.screens[0])
        }
        park()   // 打开 App 只在后台待命，不弹出启动台；之后用手势、⌘空格、程序坞图标打开
        // 刚启动时程序坞可能在重启（接管时会重启它），菜单栏图标偶尔被冲掉：等它稳下来再放一次
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.refreshMenuIcon()
            self?.showGuideIfNeeded()
        }
        // 检查更新：开机后 1 分钟查一次，之后每 6 小时看一眼（一天最多真的去问一次 GitHub）
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.checkUpdates() }
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.checkUpdates() }
        // 记下已经允许的权限，换新版时好认出失效的（在后台问，不占主线程）
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in DispatchQueue.global(qos: .utility).async { Permissions.remember() } }
        // 「辅助功能」一打开马上接管 ⌘Tab、⌘空格（不用重启，也不用等）
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { KeyTap.shared.ensure() }
        }
    }

    /// 缺重要权限（辅助功能）时弹一次权限引导；这个版本里点过「以后再说」就不弹
    private func showGuideIfNeeded(force: Bool = false) {
        Permissions.clearStale()   // 换了新版、旧的「允许」不算数了：先清掉，下面的引导让用户重新打开一次
        guard inApplications, Permissions.missingImportant, force || settings.data.guideDismissed != Self.version else { return }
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
    /// 谁让我们退出：系统设置开了权限后点的「退出并重新打开」，马上就会重新打开
    @objc func quitAction() {
        if visible, NSApp.currentEvent?.type == .keyDown { return }   // 启动台开着时按 ⌘Q 不退；从菜单里点「退出启动台+」照常退
        Controller.quit()
    }

    /// 退出：设置里的页面、选 App 的窗口开着时系统会拦着不让退（装新版时旧的就一直不走），先关掉、等关好了再退
    static func quit() {
        if NSApp.modalWindow != nil { NSApp.abortModal() }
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
            var buf = [CChar](repeating: 0, count: 64)
            proc_name(pid, &buf, UInt32(buf.count))
            let name = String(cString: buf)
            if ["com.apple.systempreferences", "com.apple.Settings"].contains(bid) || name == "tccd" { quickRelaunch = true }
        }
        return .terminateNow
    }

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
        // 点了程序坞里的别的 App 等：跟原版一样淡出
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
        win = LauncherWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)   // 在程序坞下面一层
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        win.isReleasedWhenClosed = false
        win.animationBehavior = .none
        win.acceptsMouseMovedEvents = true
        // 背景（系统液态玻璃）和图标分两层：整个窗口淡入的同时，图标那层再单独淡入，
        // 刚开始窗口还半透明时图标几乎看不见，不会和桌面叠在一起显得发虚，也看不到图标缩放时的位移
        let base = NSView(frame: NSRect(origin: .zero, size: frame.size))
        base.autoresizingMask = [.width, .height]
        base.addSubview(Self.host(base.bounds, LauncherBackground(s: state)))
        content = Self.host(base.bounds, LauncherView(s: state))
        content.wantsLayer = true
        base.addSubview(content)
        win.contentView = base
        win.onComposing = { [weak self] m in
            guard let self, self.state.composing != m else { return }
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
        win.alphaValue = 0
        content.alphaValue = 0
        win.ignoresMouseEvents = true
        win.orderOut(nil)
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
        if g != state.geo {
            let perChanged = g.perPage != state.geo.perPage
            state.geo = g
            if perChanged { state.relayout() }
        }
    }

    private func layout(on screen: NSScreen) {
        updateGeo(for: screen)
        let f = screen.frame
        if win.frame != f { win.setFrame(f, display: false) }
    }

    private func screenUnderMouse() -> NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    // MARK: 显示 / 隐藏

    func toggle() { visible && interactive == nil ? hide() : show() }

    /// ⌘空格：按一下打开启动台，再按一下关掉（和其他打开方式一样，先是方向键选 App）
    func showSpotlight() {
        if visible && interactive == nil { hide(); return }
        show()
    }

    /// search = true：一打开就在搜索框里（⌘空格）；否则方向键在图标里选
    func show(search: Bool = false) {
        if !visible {
            beginShow()
            state.openedForSearch = search
            state.searchActive = search
        } else if search {
            enterSearch()
        }
        commitShow()
    }

    /// 图标模式：键盘不进搜索框；搜索模式：光标在搜索框里
    private func focusForMode() {
        if !win.isKeyWindow { win.makeKey() }
        if state.searchActive, let f = state.searchField { win.makeFirstResponder(f) } else { win.makeFirstResponder(nil) }
    }

    /// 按空格或直接打字：搜索框出来，光标进去
    private func enterSearch() {
        state.searchActive = true
        focusSearchField()
    }

    /// 确保光标真的在搜索框里（点过图标、开关过文件夹后可能跑掉了，打的字会没地方去）
    private func focusSearchField() {
        guard let f = state.searchField else { return }
        if !win.isKeyWindow { win.makeKey() }
        if win.firstResponder !== f.currentEditor() { win.makeFirstResponder(f) }
    }

    private func typeIntoSearch(_ e: NSEvent) -> NSEvent? {
        focusSearchField()
        return e
    }

    /// 退出搜索框，回到图标里选
    private func exitSearch() {
        state.query = ""
        state.searchField?.stringValue = ""
        state.clipOpen = false
        state.searchActive = false
        win.makeFirstResponder(nil)
    }

    /// 准备好、摆到最前面，但还是透明的（进度 0）。手势会接着一点点把它拉出来
    private func beginShow() {
        visible = true
        SwipeGuard.engage()   // 开着时系统的四指上下滑先关掉，张开手势关的时候不会误开调度中心（左右滑不关，三指不碰）
        shownAt = Date()
        swipeKind = .done   // 打开前就开始的双指滑（在别的 App 里滑到一半）不算启动台的，等下一次重新放手指
        desktopShownAt = nil
        // 从程序坞点开时系统已经先把启动台+ 切到前台了，所以用「最近一个别的 App」
        if let front = NSWorkspace.shared.frontmostApplication, front != NSRunningApplication.current {
            previousApp = front
        } else {
            previousApp = lastOtherApp
        }
        state.prepareForShow()
        dockReserve = DockControl.willReveal   // 手势打开时等图标清楚了再显示程序坞，跟着一起进退
        if !settings.data.showMenuBar { MenuBarControl.set(shown: false) }   // 不显示菜单栏：一打开就让系统把它藏起来
        layout(on: screenUnderMouse())
        state.rescan()
        state.refreshBadges()
        state.appear.exitScale = SystemLook.reduceMotion ? 1 : 1.05   // 从稍大一点收进来，幅度小、不晃眼
        // 还在收起的半路上又打开：从现在看到的样子接着出来，不先闪没再出来
        if win.isVisible && win.alphaValue > 0.02 { freezeAlpha() } else { setProgress(0) }
        win.ignoresMouseEvents = false
        win.orderFrontRegardless()
        state.refreshLabelInk(screen: win.frame, below: CGWindowID(win.windowNumber), on: win.screen)   // 看一眼背后：定图标名字用白字还是深色字、背后亮不亮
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

    private func setProgress(_ p: CGFloat) {
        content.layer?.removeAllAnimations()   // 手势接手：停掉还在跑的淡入淡出，跟着手指走
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0
            win.animator().alphaValue = p
        }
        content.alphaValue = p   // 图标层再乘一次：手势拉到一半时背景先出来，图标后出来
        state.appear.progress = p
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
        layer.add(anim, forKey: "appearScale")
    }

    /// 停在现在看到的透明度上（动画进行到一半被打断时用），接下来的动画从这里接着走
    private func freezeAlpha() {
        if let layer = content.layer {
            let pres = layer.presentation()
            let shown = CGFloat(pres?.opacity ?? layer.opacity)
            let scale = pres?.sublayerTransform ?? layer.sublayerTransform
            layer.removeAllAnimations()
            content.alphaValue = shown
            setScale(scale)
        }
        let a = win.alphaValue
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0
            win.animator().alphaValue = a
        }
    }

    /// 完成显示：从当前进度顺滑地走到完全显示
    private func commitShow() {
        interactive = nil
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        revealBars()   // 键盘、点图标打开：和启动台一起出来；手势打开：松手确定打开时还没出来的这时出来
        focusForMode()
        // 手势、开机这类不是直接点到它的情况，系统可能不让它切到前台：没切过去就强制切，
        // 保证按键都到启动台这里（否则 Esc、方向键会落到别的 App 上「哒」一声）
        ensureFront(tries: 6)
        let remain = 1 - state.appear.progress
        freezeAlpha()
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.06 + 0.1 * Double(remain)   // 渐显短一点，少透出后面的桌面
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            win.animator().alphaValue = 1
        }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.16 + 0.08 * Double(remain)   // 图标比背景晚一点点出来
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            content.animator().alphaValue = 1
        }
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
            self.focusForMode()
            if tries > 1 { self.ensureFront(tries: tries - 1) }
        }
    }

    enum HideStyle { case dismiss, launch, instant }

    func hide(animated: Bool = true, deactivate: Bool = true) {
        hide(animated ? .dismiss : .instant, deactivate: deactivate)
    }

    func hide(_ style: HideStyle, deactivate: Bool = true) {
        guard visible else { return }
        closePreview(refocus: false)
        visible = false
        interactive = nil
        hiddenAt = Date()
        longPressTimer?.invalidate()
        badgeTimer?.invalidate()
        press = nil
        editByOption = false
        state.pressedID = nil
        state.finishRename()
        state.cancelDrag()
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
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = dur
            c.timingFunction = CAMediaTimingFunction(name: .easeIn)
            win.animator().alphaValue = 0
            content.animator().alphaValue = 0
        }, completionHandler: finish)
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
        case .showing: setProgress(max(0, min(1, v)))
        case .hiding: setProgress(max(0, min(1, 1 + v)))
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
            // 窗口还没完全拿到焦点时，按键可能不带窗口：也算启动台的，免得落空响提示音
            return (e.window === win || (e.window == nil && settingsWindow?.isKeyWindow != true)) ? keyDown(e) : e
        case .flagsChanged:
            if mine || NSApp.keyWindow === win { flagsChanged(e) }
            return e
        case .scrollWheel:
            guard mine else { return e }
            scroll(e)
            return nil
        case .leftMouseDown:
            guard mine else { return e }
            return mouseDown(e)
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
            // 搜索列表：鼠标移到哪条就选哪条
            if e.window === win, state.searching, let i = state.spotHit(point(e)), i != state.spotSelected {
                state.spotSelected = i
                previewFollow()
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
                if let i = s.spotHit(p) { s.spotSelected = i; press = Press(point: p, hit: .spotRow(i)) }
            } else {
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
            // 在空白处拖：横着拖 = 翻页（和原版一样）；斜着、竖着拖，或者按着 ⌘ / ⇧ = 拉选框多选（和访达一样）
            if !pr.swiping, dist > 6, abs(dx) <= abs(dy) * 2 || pr.mode != .replace {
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
                pr.swiping = true
                let now = CACurrentMediaTime()
                if now - pr.lastT > 0.001 { pr.velocity = (p.x - pr.lastX) / CGFloat(now - pr.lastT) }
                pr.lastX = p.x
                pr.lastT = now
                press = pr
                if case .folderEmpty = pr.hit { state.setFolderDrag(dx) } else { state.setPageDrag(dx) }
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
        switch pr.hit {
        case .item(_, _, let item):
            if !pr.longPressed && !pr.toggled { s.clearPicks(); s.activate(item) }
        case .folderItem(_, _, let appID):
            if !pr.longPressed && !pr.toggled { s.clearPicks(); s.launch(appID) }
        case .badge(let id):
            if s.badgeHit(p) == id || s.folderBadgeHit(p) == id { confirmTrash(id) }
        case .empty:
            if pr.marquee { s.endMarquee() }
            else if pr.swiping { s.snapPage(velocity: pr.velocity) }
            else if !s.picked.isEmpty { s.clearPicks() }   // 有选中的：点空白处先取消选择，不关启动台
            else if s.editing { s.setEditing(false) }
            else { hide() }
        case .folderEmpty:
            if pr.marquee { s.endMarquee() }
            else if pr.swiping { s.snapFolderPage(velocity: pr.velocity) }
            else if !s.picked.isEmpty { s.clearPicks() }
            else if s.editing { s.setEditing(false) }
        case .outside:
            if s.openFolderID != nil { s.closeFolder() } else { hide() }
        case .spotRow(let i):
            if s.spotHit(p) == i { s.spotActivate(i, reveal: NSEvent.modifierFlags.contains(.command)) }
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

    private func scroll(_ e: NSEvent) {
        let s = state
        s.finishLanding()
        guard s.draggingID == nil, !s.searching else { return }
        let inFolder = s.openFolderID != nil
        if inFolder && s.folderGeo.pages < 2 { return }
        if e.hasPreciseScrollingDeltas {
            if !e.momentumPhase.isEmpty { return }
            let flip: CGFloat = naturalDeltas(e) ? 1 : -1   // 换算成手指方向（页面跟着手指走）
            let d = (abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY) * flip
            if e.phase.isEmpty { wheel(d, inFolder); return }
            if e.phase.contains(.began) {
                scrollAccum = 0
                swipeKind = settling ? .done : .undecided
                swipeSum = .zero
            }
            if e.phase.contains(.began) || e.phase.contains(.changed) {
                swipeSum.x += e.scrollingDeltaX * flip
                swipeSum.y += e.scrollingDeltaY * flip
                // 先看清楚往哪边滑：明显是上下（不在文件夹里、没在排列图标）：往下拉进搜索，往上推开最近拷贝；左右照旧翻页
                if swipeKind == .undecided, abs(swipeSum.x) + abs(swipeSum.y) > 6 {
                    let vertical = abs(swipeSum.y) > abs(swipeSum.x) * 1.3 && !inFolder && !s.editing
                    if !vertical { swipeKind = .page }
                    else if swipeSum.y > 0 { swipeKind = s.clipOpen ? .fold : .pull }
                    else if s.clipOpen { swipeKind = .done }   // 最近拷贝已经开着
                    else { swipeKind = .push; s.clipSelected = 0 }
                    if swipeKind == .page {   // 前面看方向时攒下的距离一起算上
                        scrollAccum = (abs(swipeSum.x) >= abs(swipeSum.y) ? swipeSum.x : swipeSum.y) - d
                    }
                }
                switch swipeKind {
                case .undecided, .done:
                    break
                case .pull:
                    // 往下拉：搜索框跟着手指被拽下来（像橡皮筋，越拉越沉，最多 30 点）；拉够 50 点：弹簧缩回原位、光标进搜索框，
                    // 触控板轻震一下，这一下剩下的不再管
                    if swipeSum.y > 50 {
                        swipeKind = .done
                        withAnimation(Self.pullSpring) { s.searchPull = 0 }
                        enterSearch()
                        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)   // 系统最明显的那种轻震
                    } else {
                        s.searchPull = 30 * (1 - exp(-max(0, swipeSum.y) / 45))
                    }
                case .push:
                    // 往上推：搜索框被顶上去一点（最多 14 点），最近拷贝跟着手指从下面浮出来、背后图标跟着变暗；
                    // 推够 50 点：弹簧收好、列表完全打开（光标进搜索框，↑↓ 选、回车拷贝），触控板轻震一下
                    let y = max(0, -swipeSum.y)
                    if y > 50 {
                        swipeKind = .done
                        enterSearch()
                        withAnimation(Self.pullSpring) {
                            s.searchPull = 0
                            s.clipPeek = 0
                            s.clipOpen = true
                        }
                        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)   // 系统最明显的那种轻震
                    } else {
                        s.searchPull = -14 * (1 - exp(-y / 45))
                        s.clipPeek = min(1, y / 50) * 0.8
                    }
                case .fold:
                    // 最近拷贝开着时往下拉：和上推反过来，搜索框被拽下来一点，列表跟着手指淡出、缩小、往下沉，背后图标跟着变清楚；
                    // 拉够 50 点：弹簧一收、列表收起，回到搜索框和 App 页面，触控板轻震一下
                    let y = max(0, swipeSum.y)
                    if y > 50 {
                        swipeKind = .done
                        withAnimation(Self.pullSpring) {
                            s.searchPull = 0
                            s.clipFold = 0
                            s.clipOpen = false
                        }
                        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)   // 系统最明显的那种轻震
                    } else {
                        s.searchPull = 14 * (1 - exp(-y / 45))
                        s.clipFold = min(1, y / 50) * 0.8
                    }
                case .page:
                    scrollAccum += d
                    lastScrollDelta = d
                    inFolder ? s.setFolderDrag(scrollAccum) : s.setPageDrag(scrollAccum)
                }
            }
            if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
                if swipeKind == .pull || swipeKind == .push || swipeKind == .fold {   // 没拉够、没推够就松手：弹回去，列表回到原来的样子
                    withAnimation(Self.pullSpring) {
                        s.searchPull = 0
                        s.clipPeek = 0
                        s.clipFold = 0
                    }
                }
                if swipeKind == .page {
                    let v = lastScrollDelta * 60
                    inFolder ? s.snapFolderPage(velocity: v) : s.snapPage(velocity: v)
                }
                scrollAccum = 0
                lastScrollDelta = 0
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
            case 36 where s.searching, 76 where s.searching: s.spotActivate(reveal: true); return nil   // ⌘↩ 在访达中显示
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
                case 36, 76: s.spotActivate(); return nil
                case 53 where previewOpen, 49 where previewOpen: closePreview(); return nil   // 预览开着：Esc、空格先关预览
                case 53: escape(); return nil
                default: closePreview(); return typeIntoSearch(e)   // 打字、← → 移动光标
                }
            }
            // 还没打字：↑↓ 是最近拷贝
            switch e.keyCode {
            case 125: if s.clipOpen { s.clipMove(1) } else { s.openClips() }; return nil
            case 126: if s.clipOpen { s.clipMove(-1) } else { s.openClips() }; return nil
            case 36, 76, 49:   // 回车或空格：选中这条，粘贴回原来的地方
                if s.clipOpen { s.clipActivate() }
                return nil
            case 53:   // Esc：收起最近拷贝，回到上下左右选 App
                if s.clipOpen || !s.openedForSearch { exitSearch() } else { hide() }
                return nil
            default:
                if s.clipOpen { s.closeClips() }
                return typeIntoSearch(e)
            }
        }
        // 默认：方向键在图标里选
        switch e.keyCode {
        case 53: escape(); return nil
        case 36, 76:   // 回车：选中了 App 就打开；没选中就进搜索框
            if s.selected == nil && s.openFolderID == nil { enterSearch() } else { s.activateSelected() }
            return nil
        case 123: s.moveSelection(-1, 0); return nil
        case 124: s.moveSelection(1, 0); return nil
        case 125: s.moveSelection(0, 1); return nil
        case 126: s.moveSelection(0, -1); return nil
        case 48: return nil
        case 49: enterSearch(); return nil   // 空格：进搜索框
        default:
            // 直接打字：搜索框出来，这个字也打进去
            if e.specialKey == nil, let c = e.characters, !c.isEmpty, !f.contains(.control) {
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
        else if s.clipOpen { exitSearch() }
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
            m.addItem(.separator())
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
        win.level = .normal
        let r = alert.runModal()
        win.level = level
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
            win.level = .normal
            al.runModal()
            win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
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
        win.level = .normal
        let r = alert.runModal()
        win.level = level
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

    // MARK: ⌘Y 预览搜索结果里的文件（系统的「快速查看」）

    private var previewOpen: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    private func togglePreview() {
        if previewOpen { closePreview(); return }
        guard let u = state.selectedFileURL, let p = QLPreviewPanel.shared() else { return }
        win.previewURL = u
        p.orderFront(nil)   // 不抢键盘：↑↓ 换文件、接着打字都还在搜索框
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)   // 启动台在很高的一层，预览要在它和菜单栏上面
        p.reloadData()
    }

    /// 选中的换了：是文件就跟着换，不是文件就关掉预览
    private func previewFollow() {
        guard previewOpen else { return }
        if let u = state.selectedFileURL {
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
    private func askTakeOver() {
        let path = Bundle.main.bundlePath
        guard path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/") else {
            lastReplace = settings.data.replaceSystem
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("用「启动台+」替代系统启动台？", "Replace the system Launchpad with Launchpad+?", "¿Sustituir el Launchpad del sistema por Launchpad+?", "هل تريد استبدال Launchpad النظام بـ \u{2066}Launchpad+\u{2069}؟")
        a.informativeText = L("程序坞里系统自带的「App」会换成启动台+，触控板合拢 / 张开手势、⌘Tab 切换 App、⌘空格 搜索也改由启动台+ 处理。以后可以随时在设置里改回来。",
                              "The system “Apps” icon in the Dock will be replaced by Launchpad+, and the trackpad pinch / spread gestures, ⌘Tab app switching and ⌘Space search will be handled by Launchpad+. You can change this anytime in Settings.", "El icono “Apps” del sistema en el Dock se sustituirá por Launchpad+, y Launchpad+ gestionará los gestos de pellizcar / separar del trackpad, el cambio de apps con ⌘Tab y la búsqueda con ⌘Espacio. Puedes cambiarlo cuando quieras en Ajustes.", "ستُستبدل أيقونة «التطبيقات» الخاصة بالنظام في شريط Dock بـ \u{2066}Launchpad+\u{2069}، وسيتولى \u{2066}Launchpad+\u{2069} إيماءات الضم / الفرد على لوحة التعقب والتبديل بين التطبيقات بـ \u{2066}⌘Tab\u{2069} والبحث بـ ⌘مسافة. يمكنك تغيير ذلك في أي وقت من الإعدادات.")
        a.addButton(withTitle: L("替代", "Replace", "Sustituir", "استبدال"))
        a.addButton(withTitle: L("先不用", "Not Now", "Ahora no", "ليس الآن"))
        a.showsSuppressionButton = true   // 借用这个勾选框：问要不要登录时自动打开
        a.suppressionButton?.title = L("登录 Mac 时自动打开启动台+", "Open Launchpad+ when I log in", "Abrir Launchpad+ al iniciar sesión", "فتح \u{2066}Launchpad+\u{2069} عند تسجيل الدخول")
        a.suppressionButton?.state = .on
        let r = a.runModal()
        // 选「替代」才按勾选框设置登录时打开；「先不用」时什么都没接管，开机打开也没用
        let login = r == .alertFirstButtonReturn && a.suppressionButton?.state == .on
        if login != LoginItem.isOn { LoginItem.set(login) }
        settings.data.askedLogin = true
        if r == .alertFirstButtonReturn {
            takeOver(true)
        } else {
            lastReplace = false
            var d = settings.data
            d.replaceSystem = false
            d.switcherOn = false
            d.spotlightOn = false
            d.didTakeOver = true
            settings.data = d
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
    private func settingsChanged() {
        let d = settings.data, old = appliedData
        appliedData = d
        applyMenuIcon()
        applyGesture()
        applySwitcher()
        if old == nil || old!.spotlightOn != d.spotlightOn || old!.hotKeyCode != d.hotKeyCode || old!.hotKeyMods != d.hotKeyMods { applySpotlight() }
        applyKeyMap()
        if let last = lastReplace, last != d.replaceSystem { takeOver(d.replaceSystem) }
        if old == nil || old!.showMenuBar != d.showMenuBar { updateGeo(for: win?.screen ?? NSScreen.main ?? NSScreen.screens[0]) }
        scheduleBackup()   // 设置也在备份里：改了就更新当天的自动备份
    }

    /// 连着改好几项时只备份一次：停手 2 秒后再写
    private var backupWork: DispatchWorkItem?
    func scheduleBackup() {
        backupWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.backupWork = nil; self?.state.autoBackup() }
        backupWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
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
            w.isOpaque = false
            w.backgroundColor = .clear   // 背景由界面里的系统玻璃画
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
        Updater.autoCheck { [weak self] v in self?.offerUpdateWhenIdle(v) }
    }
    /// 启动台开着时先不弹，关了再提醒
    private func offerUpdateWhenIdle(_ v: String) {
        if visible {
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.offerUpdateWhenIdle(v) }
            return
        }
        Updater.offer(v)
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
        L("现在的排列会先存一份，不满意可以在「从备份恢复」里找回。", "The current layout is saved first. If you don’t like the result, find it in Restore from Backup.", "Primero se guarda la disposición actual. Si no te gusta el resultado, la encontrarás en Restaurar desde copia.", "يُحفظ الترتيب الحالي أولًا. إن لم تعجبك النتيجة فستجده في الاستعادة من نسخة احتياطية.")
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

    /// 从备份文件恢复排列和设置（默认打开自动备份所在的文件夹）
    func restoreFromBackup() -> String {
        let p = NSOpenPanel()
        p.title = L("从备份恢复", "Restore from Backup", "Restaurar desde copia", "الاستعادة من نسخة احتياطية")
        p.message = L("选一份备份。自动备份每天一份，就在这个文件夹里（文件名是日期）。",
                      "Choose a backup. Automatic backups (one per day, named by date) are in this folder.", "Elige una copia. Las copias automáticas (una al día, con la fecha como nombre) están en esta carpeta.", "اختر نسخة احتياطية. النسخ التلقائية (واحدة يوميًا، باسم التاريخ) موجودة في هذا المجلد.")
        p.directoryURL = LauncherState.backupDir
        p.showsHiddenFiles = true
        p.allowedContentTypes = [.json]
        p.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return "" }
        guard ask(L("用这份备份替换现在的排列和设置？", "Replace the current layout and settings with this backup?", "¿Sustituir la disposición y los ajustes actuales por esta copia?", "هل تريد استبدال الترتيب والإعدادات الحالية بهذه النسخة؟"),
                  L("设置包括：代替系统的启动台 / 快捷键 / ⌘Tab、快捷键、搜索开关、搜索时不显示的 App、登录时打开、菜单栏。还没装的 App 装好后会自动回到备份里的位置。",
                    "Settings include: replacing Launchpad / the shortcut / ⌘Tab, the shortcut, search options, apps hidden from search, open at login and the menu bar. Apps that aren't installed yet go back to their saved spot once installed.",
                    "Los ajustes incluyen: sustituir Launchpad / el atajo / ⌘Tab, el atajo, las opciones de búsqueda, las apps ocultas en la búsqueda, abrir al iniciar sesión y la barra de menús. Las apps que aún no están instaladas volverán a su sitio cuando se instalen.",
                    "تشمل الإعدادات: استبدال Launchpad والاختصار و\u{2066}⌘Tab\u{2069}، والاختصار، وخيارات البحث، والتطبيقات المخفية من البحث، والفتح عند تسجيل الدخول، وشريط القوائم. التطبيقات غير المثبتة بعد ستعود إلى مكانها المحفوظ بعد تثبيتها.") + "\n" + savedNote,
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
                  L("适合新电脑、刚开始用：搜索里屏蔽的 App、实用工具和小工具放进一个「其他工具」文件夹（一页放得下）；终端、快捷指令和其余 App 摆在外面，系统自带的在前，按名称排列。",
                    "Best for a new Mac: apps hidden from search, utilities and small Apple tools go into one “Other Tools” folder (one page); Terminal, Shortcuts and all other apps stay outside, Apple apps first, sorted by name.",
                    "Ideal para un Mac nuevo: las apps ocultas en la búsqueda, las utilidades y pequeñas herramientas de Apple van a una carpeta “Otras herramientas” (una página); Terminal, Atajos y el resto de apps quedan fuera, primero las de Apple, por nombre.",
                    "مناسب لجهاز Mac جديد: تُوضع التطبيقات المخفية من البحث والأدوات المساعدة وأدوات Apple الصغيرة في مجلد واحد باسم «أدوات أخرى» (صفحة واحدة)، ويبقى Terminal والاختصارات وبقية التطبيقات خارجه، تطبيقات Apple أولًا، مرتبة حسب الاسم.") + "\n" + savedNote,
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

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.statusIcon()
        item.button?.toolTip = Lang.app
        let m = NSMenu()   // 系统菜单：磨砂液态玻璃由系统画
        m.autoenablesItems = false
        // 设置左边那 6 栏：点哪个就直接打开设置的哪一页（「通用」旁边标上 ⌘,）
        for pane in SettingsPane.allCases {
            add(m, pane.title) { [weak self] in
                SettingsNav.shared.pane = pane
                self?.openSettings()
            }
            m.items.last?.image = pane.menuIcon
            if pane == .general { m.items.last?.keyEquivalent = "," }
        }
        m.addItem(.separator())
        add(m, L("退出启动台+", "Quit Launchpad+", "Salir de Launchpad+", "إنهاء \u{2066}Launchpad+\u{2069}")) { Controller.quit() }
        item.menu = m
        statusItem = item
    }

    /// 关于启动台+：就是设置里的「关于」（版本、功能说明、反馈、捐赠）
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

    /// 「关于」里的功能说明（中文、英文各一份，按系统语言挑）
    static var guideIntro: String { ["zh": guideIntroZh, "es": guideIntroEs, "ar": guideIntroAr][Lang.code] ?? guideIntroEn }
    static var guide: [GuideSection] { ["zh": guideZh, "es": guideEs, "ar": guideAr][Lang.code] ?? guideEn }

    private static let guideIntroZh = "找回 Mac 上的「启动台」，另带 ⌘Tab 切换和 ⌘空格 搜索。适用于 macOS 27 及以后。"
    private static let guideZh: [GuideSection] = [
        GuideSection(title: "打开", lines: [
            "拇指和三指合拢打开，张开关闭；也可以按 ⌘空格 或点程序坞图标",
        ]),
        GuideSection(title: "整理", lines: [
            "拖动排位置，拖到另一个图标上建文件夹",
            "在空白处斜着拖出选框（或按住 ⌘ 点）选好几个，一起拖走、一起放进文件夹",
            "按住 Option 点 ✕ 删除；设置里「默认布局」排回新电脑的样子，「自适应布局」按用得多少重排",
        ]),
        GuideSection(title: "搜索", lines: [
            "打字搜 App、设置、文件、网页，还能算算式、换算单位（5km、100斤）、查词典",
            "打网址直接打开；打「锁屏」「睡眠」「关机」直接执行；文件按 ⌘Y 预览",
            "也能搜备忘录、信息、联系人、日历、提醒事项、快捷指令、Safari（在设置里允许后）",
            "支持拼音首字母，打错字也能找到；常选的排第一",
        ]),
        GuideSection(title: "最近拷贝", lines: [
            "搜索框空着时按 ↑↓（或启动台里双指往上推）打开最近拷贝；回车拷贝那一条，再自己 ⌘V 粘贴",
        ]),
        GuideSection(title: "⌘Tab", lines: [
            "只列有窗口的 App；切换时 Q 退出",
        ]),
        GuideSection(title: "键盘映射", lines: [
            "在设置里把任意键换成别的键，比如大写锁定换成回车",
        ]),
        GuideSection(title: "还原", lines: [
            "退出启动台+ 就全部还给系统；只联网检查更新，不收集数据",
        ]),
    ]

    private static let guideIntroEn = "Brings Launchpad back to your Mac, plus ⌘Tab switching and ⌘Space search. For macOS 27 and later."
    private static let guideEn: [GuideSection] = [
        GuideSection(title: "Open", lines: [
            "Pinch with thumb and three fingers to open, spread to close; or press ⌘Space or click the Dock icon",
        ]),
        GuideSection(title: "Arrange", lines: [
            "Drag to move, drop onto another icon to make a folder",
            "Drag a box on empty space (or ⌘-click) to select several, then move them or drop them into a folder together",
            "Hold Option and click ✕ to delete; in Settings, Default Layout starts fresh and Arrange by Use sorts apps by how much you use them",
        ]),
        GuideSection(title: "Search", lines: [
            "Type to find apps, settings, files and the web, do sums, convert units (5km, 30°C) or look up words",
            "Type an address to open it; type “Lock Screen”, “Sleep” or “Shut Down” to run it; press ⌘Y to preview a file",
            "Also searches Notes, Messages, Contacts, Calendar, Reminders, Shortcuts and Safari (allow it in Settings)",
            "Finds apps even with a typo, and puts what you usually pick first",
        ]),
        GuideSection(title: "Recent Copies", lines: [
            "Press ↑↓ in the empty search field (or swipe up with two fingers in Launchpad) to open recent copies; Return copies one, then paste with ⌘V",
        ]),
        GuideSection(title: "⌘Tab", lines: [
            "Shows only apps with windows; press Q to quit",
        ]),
        GuideSection(title: "Key Mapping", lines: [
            "Turn any key into another in Settings, like Caps Lock into Return",
        ]),
        GuideSection(title: "Restore", lines: [
            "Quit Launchpad+ to give everything back to the system. Only goes online to check for updates; no data collection",
        ]),
    ]

    private static let guideIntroEs = "Recupera Launchpad en tu Mac, con cambio de apps ⌘Tab y búsqueda ⌘Espacio. Para macOS 27 y posteriores."
    private static let guideEs: [GuideSection] = [
        GuideSection(title: "Abrir", lines: [
            "Pellizca con el pulgar y tres dedos para abrir y sepáralos para cerrar; o pulsa ⌘Espacio o haz clic en el icono del Dock",
        ]),
        GuideSection(title: "Organizar", lines: [
            "Arrastra para mover y suelta sobre otro icono para crear una carpeta",
            "Arrastra un recuadro en un espacio vacío (o haz ⌘clic) para seleccionar varias y moverlas o meterlas juntas en una carpeta",
            "Mantén Opción y haz clic en ✕ para eliminar; en Ajustes, Disposición predeterminada lo deja como en un Mac nuevo y Ordenar por uso coloca las apps según cuánto las usas",
        ]),
        GuideSection(title: "Buscar", lines: [
            "Escribe para encontrar apps, ajustes, archivos y la web, hacer cálculos, convertir unidades (5km, 30°C) o consultar palabras",
            "Escribe una dirección para abrirla; escribe “Bloquear pantalla”, “Reposo” o “Apagar” para ejecutarlo; pulsa ⌘Y para previsualizar un archivo",
            "También busca en Notas, Mensajes, Contactos, Calendario, Recordatorios, Atajos y Safari (permítelo en Ajustes)",
            "Encuentra apps aunque escribas mal, y pone primero lo que sueles elegir",
        ]),
        GuideSection(title: "Copias recientes", lines: [
            "Pulsa ↑↓ con la búsqueda vacía (o desliza hacia arriba con dos dedos en Launchpad) para ver lo que copiaste; Retorno copia uno y luego pegas con ⌘V",
        ]),
        GuideSection(title: "⌘Tab", lines: [
            "Solo muestra apps con ventanas; pulsa Q para salir",
        ]),
        GuideSection(title: "Asignación de teclas", lines: [
            "En Ajustes puedes convertir cualquier tecla en otra, como Bloq Mayús en Retorno",
        ]),
        GuideSection(title: "Restaurar", lines: [
            "Sal de Launchpad+ y todo vuelve al sistema. Solo se conecta para buscar actualizaciones; no recopila datos",
        ]),
    ]

    private static let guideIntroAr = "يعيد Launchpad إلى جهاز Mac، مع التبديل بين التطبيقات بـ \u{2066}⌘Tab\u{2069} والبحث بـ ⌘مسافة. لنظام \u{2066}macOS 27\u{2069} والأحدث."
    private static let guideAr: [GuideSection] = [
        GuideSection(title: "الفتح", lines: [
            "اضمم الإبهام وثلاثة أصابع للفتح وافردها للإغلاق، أو اضغط ⌘مسافة أو انقر أيقونة شريط Dock",
        ]),
        GuideSection(title: "الترتيب", lines: [
            "اسحب لنقل الأيقونة، وأفلتها فوق أيقونة أخرى لإنشاء مجلد",
            "اسحب مستطيلًا في مساحة فارغة (أو انقر مع \u{2066}⌘\u{2069}) لتحديد عدة أيقونات ونقلها أو وضعها في مجلد معًا",
            "اضغط Option مع الاستمرار وانقر ✕ للحذف؛ وفي الإعدادات يعيد «الترتيب الافتراضي» كل شيء كجهاز جديد، ويرتب «الترتيب حسب الاستخدام» التطبيقات حسب مدى استخدامك لها",
        ]),
        GuideSection(title: "البحث", lines: [
            "اكتب للعثور على التطبيقات والإعدادات والملفات والويب، أو لإجراء عملية حسابية أو تحويل الوحدات (5km و30°C) أو معرفة معنى كلمة",
            "اكتب عنوانًا لفتحه، واكتب «قفل الشاشة» أو «إسكات» أو «إيقاف التشغيل» لتنفيذه، واضغط \u{2066}⌘Y\u{2069} لمعاينة ملف",
            "ويبحث أيضًا في الملاحظات والرسائل وجهات الاتصال والتقويم والتذكيرات والاختصارات وSafari (اسمح بذلك في الإعدادات)",
            "يجد التطبيقات حتى مع خطأ في الكتابة، ويضع ما تختاره عادةً أولًا",
        ]),
        GuideSection(title: "النسخ الأخيرة", lines: [
            "اضغط ↑↓ وحقل البحث فارغ (أو اسحب بإصبعين إلى الأعلى داخل Launchpad) لعرض ما نسخته مؤخرًا؛ زر الرجوع ينسخ عنصرًا ثم الصق بـ \u{2066}⌘V\u{2069}",
        ]),
        GuideSection(title: "⌘Tab", lines: [
            "يعرض التطبيقات ذات النوافذ فقط، اضغط Q للإنهاء",
        ]),
        GuideSection(title: "تعيين المفاتيح", lines: [
            "حوّل أي مفتاح إلى آخر من الإعدادات، مثل \u{2066}Caps Lock\u{2069} إلى الإدخال",
        ]),
        GuideSection(title: "الاستعادة", lines: [
            "أنهِ \u{2066}Launchpad+\u{2069} ليعود كل شيء إلى النظام. يتصل بالإنترنت فقط للتحقق من التحديثات ولا يجمع أي بيانات",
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

    static func run(parent p: pid_t) -> Never {
        parent = p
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
            waitForRelaunch(tries: 30)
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

    private static func newOneRunning() -> Bool {
        let me = Bundle.main.bundleIdentifier ?? "com.py.qidongtai"
        return NSRunningApplication.runningApplications(withBundleIdentifier: me)
            .contains { $0.processIdentifier != getpid() && $0.processIdentifier != parent && !$0.isTerminated }
    }

    /// 为了权限重新打开：最多等 15 秒，新的启动台+ 起来了就交给它；没起来就全部还给系统
    private static func waitForRelaunch(tries: Int) {
        if newOneRunning() { exit(0) }
        guard tries > 0 else {
            KeyRemap.restoreIfOn()
            restoreDock()
            Store.log("启动台+ 为了权限退出后没有重新打开，守护进程已把 ⌘Tab、⌘空格、改键、手势、程序坞还给系统")
            checkDock(tries: 3) { exit(0) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { waitForRelaunch(tries: tries - 1) }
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

if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--guard", let parent = pid_t(CommandLine.arguments[2]) {
    GuardDog.run(parent: parent)
}

// 启动台+ 自己不读系统的「自动隐藏菜单栏」（要在建 App 之前定好）：显示还是藏，由 MenuBarControl 告诉系统
do {
    let d = UserDefaults.standard
    var args = d.volatileDomain(forName: UserDefaults.argumentDomain)
    args["_HIHideMenuBar"] = false
    d.removeVolatileDomain(forName: UserDefaults.argumentDomain)
    d.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
}

let app = NSApplication.shared
let controller = Controller()
app.delegate = controller
app.run()
