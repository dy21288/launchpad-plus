// 鼠标滚轮：平滑滚动（一格一跳改成缓起、缓停地滚过去）和反向（只把滚轮的方向反过来）；触控板、触摸屏、妙控鼠标原样不动
import AppKit
import QuartzCore

/// 做法：滚轮的那一跳在送到 App 之前吞掉，只记下「还要滚多远」；之后屏幕每刷新一次补发一小段，
/// 走多少照系统触控板松手后的惯性来（见 Glide），按「实际过了多少时间」算，所以 60 / 120 / 144 Hz、可变刷新率都一样顺，连着滚距离累加、越滚越快。
/// 和别的滚动工具并存：排在它们后面接，它们吞掉、改成连续滚动的这里不再碰（两个同时开，只有一个在处理）。
/// Mos 例外：这里补发的滚动它也看得到，而且会当成鼠标再处理一遍，所以 Mos 开着时这里整个让开，滚轮全交给它。
/// 反向：系统的「自然滚动」鼠标和触控板共用一个开关，这里只把真鼠标滚轮那一格的方向反过来（平滑时反的是要滚的距离，不平滑时原地改那一格的数），触控板照旧。
/// 别的程序发来的滚动（远程控制软件转发的）不反：已经按那边的习惯转好了，再反就反回去了
final class SmoothScroll: NSObject {
    static let shared = SmoothScroll()

    // 手感就这三个数（多久停不用定：照系统触控板的惯性走）
    private static let step = 90.0     // 慢慢滚一格走多少点
    private static let gain = 3.0      // 滚得快时系统报的距离放大几倍（快慢跟着「系统设置 → 鼠标 → 滚动速度」走）
    private static let attack = 0.025  // 起步缓多久（秒）：一格的距离分两三帧放出来，不是一下子冲出去
    /// 开着时这里让开的滚动工具（App 的身份）
    private static let others: Set<String> = ["com.caldis.Mos"]

    /// 一个方向上的滚动。停下来的过程和系统触控板松手后的惯性一样：
    /// 还剩 R 点时，再过 (R / 1000)^¼ 秒停下，中途「剩下的距离 = 1000 × 剩下的秒数⁴」。
    /// 这条规律是问系统自己的惯性计算（系统滚动视图算惯性落点用的那个）量出来的：
    /// 松手速度 500 点/秒滑 62.5 点、0.5 秒；4000 点/秒滑 1000 点、1 秒……整条轨迹都对得上。
    /// 所以一格（90 点）大约 0.55 秒停，连滚攒到 450 点大约 0.8 秒停
    private struct Glide {
        var left = 0.0      // 已经放出来、还没滚完的距离（点）
        var held = 0.0      // 刚滚的这一格里还没放出来的距离（起步缓一下）
        var frac = 0.0      // 不够一个点的零头，留到下一帧
        var lineFrac = 0.0  // 不够一行（10 点）的零头：只认「行」的老 App 靠它算对总行数
        var idle: Bool { left == 0 && held == 0 }

        mutating func push(_ d: Double) {
            if !idle, (d < 0) != (left + held < 0) { left = 0; held = 0 }   // 反着滚：剩下的不走了，马上掉头
            held += d
        }

        /// 过了 dt 秒，这一段该走多少点
        mutating func move(_ dt: Double) -> Double {
            guard !idle else { return 0 }
            let out = abs(held) < 0.5 ? held : held * (1 - exp(-dt / SmoothScroll.attack))
            held -= out
            left += out
            let all = abs(left), rest = max(0, pow(all / 1000, 0.25) - dt)   // 还要滑几秒
            var moved = (left < 0 ? -1 : 1) * (all - 1000 * rest * rest * rest * rest)
            left -= moved
            if held == 0, abs(left) < 0.5 {   // 快到了：剩下的一点这一帧走完
                moved += left
                left = 0
            }
            return moved
        }

        /// 这一帧发几个整点、算几行
        mutating func whole(_ moved: Double) -> (points: Int64, lines: Int64) {
            frac += moved
            let p = frac.rounded(.towardZero)
            frac -= p
            lineFrac += p
            let l = (lineFrac / 10).rounded(.towardZero)
            lineFrac -= l * 10
            return (Int64(p), Int64(l))
        }

        mutating func reset() { self = Glide() }
    }

    // 下面这些只在自己那个线程上用
    private var loop: CFRunLoop?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var link: CADisplayLink?
    private var linkDisplay: CGDirectDisplayID = 0
    private var last: CFTimeInterval = 0       // 上一帧的时间
    private var fresh = false                  // 刚开始出帧：第一帧只算一帧的时间（不然起步那一下偏大）
    private var y = Glide(), x = Glide()
    private var template: CGEvent?             // 最近一次滚轮事件：补发的每一小段照它拷一份（带着发给哪个窗口、按着哪些键）
    private var target: pid_t = 0              // 滚的是哪个 App
    private var remote: [pid_t: Bool] = [:]    // 这个 App 是不是远程控制 / 虚拟机
    private var yielding = false               // Mos 开着：滚轮全交给它
    private var rawWindows: Set<Int> = []      // 启动台+ 自己的窗口里，这几个要原样的滚轮（启动台：一格翻一页）
    private var smooth = false                 // 平滑开着
    private var reverse = false                // 反向开着
    private var complained = false             // 接不上已经记过日志了（接上之前不再记）
    private var eaten = 0, sent = 0, passed = 0, flipped = 0   // 测试用：吞了几格、发了几帧、放行了几次、反了几格
    private let me = getpid()

    // 主线程用
    private var asked = (smooth: false, reverse: false)   // 设置里现在要的
    private var wanted = false      // 要接滚轮（平滑、反向至少开着一样）
    private var installed = false   // 已经交给滚动线程去接了
    private var retry: Timer?
    private var watching = false
    private let lock = NSLock()
    private var screens: [CGDirectDisplayID: NSScreen] = [:]   // 主线程记下，滚动线程查（要哪块屏幕的刷新）

    /// 开关变了、启动时调（主线程；设置里随便改一项都会调到，没变就不动）。两样都关着才不接滚轮。
    /// 没给「辅助功能」权限时每 5 秒再试一次，给了自动生效
    func apply(smooth: Bool, reverse: Bool) {
        if asked != (smooth, reverse) {
            asked = (smooth, reverse)
            if smooth || reverse || wanted {   // 两样一直关着的：连滚动线程都不用开
                run {
                    self.smooth = smooth
                    self.reverse = reverse
                    if !smooth { self.halt() }   // 平滑关了：正滚着的那一下停下
                }
            }
        }
        let on = smooth || reverse
        if on == wanted, !on || installed || retry != nil { return }
        wanted = on
        retry?.invalidate()
        retry = nil
        installed = false
        guard on else { run { self.uninstall() }; return }
        watch()
        guard AXIsProcessTrusted() else { startRetry(); return }
        installed = true
        run { self.install() }
    }

    private func startRetry() {
        retry = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, AXIsProcessTrusted() else { return }
            self.retry?.invalidate()
            self.retry = nil
            self.installed = true
            self.run { self.install() }
        }
    }

    /// 接不上（用到一半权限被收回了）：回到每 5 秒再试一次，权限回来自动接上（主线程）
    private func lost() {
        guard wanted, installed, retry == nil else { return }
        installed = false
        startRetry()
    }

    /// 「辅助功能」权限被收回了（按键钩子那边发现的，见 KeyTap.checkLost）：钩子马上拆掉，别挂在系统里；权限回来自动接上（主线程）
    func permissionLost() {
        guard wanted, installed else { return }
        run { self.uninstall() }
        lost()
    }

    /// 屏幕变了重新记一遍；别的 App 打开、电脑醒来后重新排到最后面（让后开的滚动工具排在前面，它先处理）
    private func watch() {
        guard !watching else { return }
        watching = true
        snapScreens()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.snapScreens()
            self?.run { self?.stopLink() }   // 那块屏幕可能没了：下一格重新挑
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didWakeNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    guard let self, self.wanted, self.installed else { return }
                    self.run { self.remote.removeAll(); self.install() }
                }
            }
        }
        ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.run { self?.remote.removeAll() }   // 进程号会被别的 App 再用
            self?.checkOthers()
        }
        ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.checkOthers() }
        checkOthers()
    }

    private func checkOthers() {
        let on = NSWorkspace.shared.runningApplications.contains { Self.others.contains($0.bundleIdentifier ?? "") }
        run { self.yielding = on }
    }

    /// 启动台+ 自己的窗口里，哪几个要原样的滚轮（主线程调）
    func keepRaw(_ windows: [Int]) {
        run { self.rawWindows = Set(windows) }
    }

    private func snapScreens() {
        var m: [CGDirectDisplayID: NSScreen] = [:]
        for s in NSScreen.screens {
            if let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID { m[id] = s }
        }
        lock.lock()
        screens = m
        lock.unlock()
    }

    /// 交给滚动线程去做（第一次用时开线程）。单独一个线程：主线程忙的时候滚动照样顺
    private func run(_ work: @escaping () -> Void) {
        lock.lock()
        if loop == nil {
            let ready = DispatchSemaphore(value: 0)
            let th = Thread { [weak self] in
                self?.loop = CFRunLoopGetCurrent()
                // 放一个永远不响的定时器，线程闲着也不退出
                let keep = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1e10, 1e10, 0, 0) { _ in }
                CFRunLoopAddTimer(CFRunLoopGetCurrent(), keep, .commonModes)
                ready.signal()
                CFRunLoopRun()
            }
            th.name = "启动台+ 平滑滚动"
            th.qualityOfService = .userInteractive
            th.start()
            ready.wait()
        }
        let l = loop
        lock.unlock()
        guard let l else { return }
        CFRunLoopPerformBlock(l, CFRunLoopMode.commonModes.rawValue, work)
        CFRunLoopWakeUp(l)
    }

    /// 接上（已经接着就拆了重接，排到最后面）
    private func install() {
        if link != nil {   // 正滚着：等这一下滚完再重接
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.wanted, self.installed else { return }
                self.run { self.install() }
            }
            return
        }
        uninstall()
        guard let t = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(1 << CGEventType.scrollWheel.rawValue),
                                        callback: { _, type, e, _ in SmoothScroll.shared.handle(type, e) }, userInfo: nil),
              let src = CFMachPortCreateRunLoopSource(nil, t, 0) else {
            if !complained { Store.log("鼠标滚轮：接不上（没给「辅助功能」权限？），平滑滚动、滚轮反向先不管用，权限回来自动接上") }
            complained = true
            DispatchQueue.main.async { self.lost() }
            return
        }
        complained = false
        CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        tap = t
        source = src
    }

    /// 正滚着的那一下停下，剩下的不滚了
    private func halt() {
        stopLink()
        y.reset()
        x.reset()
        template = nil
    }

    private func uninstall() {
        halt()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(e)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        guard type == .scrollWheel else { return pass }
        // 只管鼠标滚轮：触控板、触摸屏、妙控鼠标、别的工具已经平滑过的，都是「连续」的或带着手指的阶段，原样放行
        guard e.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              e.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              e.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 else { return pass }
        let pid = pid_t(e.getIntegerValueField(.eventTargetUnixProcessID))
        // Mos 开着（滚轮全交给它）、启动台那个窗口（靠滚轮一格翻一页，认的是滚轮实际往哪转，不看方向设置）：不动
        guard !yielding, pid > 0, !(pid == me && onRawWindow(e.location)) else { passed += 1; return pass }
        // 反向只管真鼠标：别的程序发来的（远程控制软件转发的）已经按那边的习惯转好了
        var real = e.getIntegerValueField(.eventSourceUnixProcessID) == 0
        #if PERSONAL
        if e.getIntegerValueField(.eventSourceUserData) == Self.fakeMark { real = true }
        #endif
        let flip = reverse && real
        // 不平滑的：平滑关着、按着 ⌃（系统的「滚动缩放屏幕」）、远程 / 虚拟机的窗口（那边自己定怎么滚）。要反向的原地反过来再放行
        guard smooth, !e.flags.contains(.maskControl), !isRemote(pid) else {
            if flip { Self.flip(e); flipped += 1 }
            passed += 1
            return pass
        }
        var dy = Self.distance(e, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventDeltaAxis1)
        var dx = Self.distance(e, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventDeltaAxis2)
        guard dy != 0 || dx != 0 else { return pass }
        if flip { (dx, dy) = (-dx, -dy); flipped += 1 }
        // 按着 ⇧ 滚 = 左右滚：系统只替「一格一跳」的滚轮换方向，补发的是连续滚动，要自己换
        if e.flags.contains(.maskShift), dx == 0 { (dx, dy) = (dy, 0) }
        if pid != target {   // 鼠标挪到另一个 App 上了：上一个 App 剩下的不带过来
            y.reset()
            x.reset()
            target = pid
        }
        template = e.copy()
        y.push(dy)
        x.push(dx)
        eaten += 1
        startLink(at: e.location)
        return nil
    }

    /// 这一格要滚多少点：慢慢滚每格固定一段；滚得快时系统报的距离会变大，跟着放大
    private static func distance(_ e: CGEvent, _ point: CGEventField, _ fixed: CGEventField, _ line: CGEventField) -> Double {
        var p = e.getDoubleValueField(point)
        if p == 0 { p = e.getDoubleValueField(fixed) * 10 }
        if p == 0 { p = Double(e.getIntegerValueField(line)) * 10 }
        guard p != 0 else { return 0 }
        return (p < 0 ? -1 : 1) * max(step, abs(p) * gain)
    }

    /// 原地把这一格的方向反过来：上下、左右都反。先写「行」（写它会把另外两个数一起改掉），再写小数的行、点
    private static func flip(_ e: CGEvent) {
        let axes: [(CGEventField, CGEventField, CGEventField)] = [
            (.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1),
            (.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2)]
        for (line, fixed, point) in axes {
            let l = e.getIntegerValueField(line), f = e.getDoubleValueField(fixed), p = e.getIntegerValueField(point)
            guard l != 0 || f != 0 || p != 0 else { continue }
            e.setIntegerValueField(line, value: -l)
            e.setDoubleValueField(fixed, value: -f)
            e.setIntegerValueField(point, value: -p)
        }
    }

    /// 鼠标底下最上面那个窗口是不是要原样滚轮的（事件里不带窗口号，按位置现查）
    private func onRawWindow(_ p: CGPoint) -> Bool {
        guard !rawWindows.isEmpty else { return false }
        let top = CGDisplayBounds(CGMainDisplayID()).height   // 事件的位置从屏幕左上角起算，查窗口要从左下角起算
        return rawWindows.contains(NSWindow.windowNumber(at: NSPoint(x: p.x, y: top - p.y), belowWindowWithWindowNumber: 0))
    }

    private func isRemote(_ pid: pid_t) -> Bool {
        if let v = remote[pid] { return v }
        let v = NSRunningApplication(processIdentifier: pid).map { KeyTap.remoteKind($0) } ?? false
        remote[pid] = v
        return v
    }

    /// 按鼠标所在那块屏幕的刷新来出帧
    private func startLink(at p: CGPoint) {
        var id: CGDirectDisplayID = 0
        var n: UInt32 = 0
        CGGetDisplaysWithPoint(p, 1, &id, &n)
        let now = CACurrentMediaTime()
        if link != nil, n == 0 || id == linkDisplay, now - last < 0.25 { return }   // 已经在出帧（屏幕没换、也没卡住）
        stopLink()
        lock.lock()
        let sc = (n > 0 ? screens[id] : nil) ?? screens.values.first
        lock.unlock()
        guard let sc else { return }
        let l = sc.displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = Refresh.range(sc)
        l.add(to: .current, forMode: .common)
        link = l
        linkDisplay = id
        last = now
        fresh = true
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.targetTimestamp   // 按这一帧真正上屏的时间算：帧率多高、中间掉没掉帧，走的距离都对
        let dt = fresh ? l.targetTimestamp - l.timestamp : min(0.05, now - last)
        fresh = false
        guard dt > 0 else { return }
        last = now
        let my = y.whole(y.move(dt)), mx = x.whole(x.move(dt))
        if my.points != 0 || mx.points != 0 { post(my, mx) }
        if y.idle, x.idle { stopLink() }
    }

    /// 补发一小段：照最近那次滚轮事件拷一份，改成「连续滚动」，直接投给那个 App
    private func post(_ my: (points: Int64, lines: Int64), _ mx: (points: Int64, lines: Int64)) {
        guard let ev = template?.copy() else { return }
        ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        // 先写「行」（写它会把另外两个数一起改掉），再写小数的行、点
        ev.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: my.lines)
        ev.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: mx.lines)
        ev.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(my.points) / 10)
        ev.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(mx.points) / 10)
        ev.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: my.points)
        ev.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: mx.points)
        ev.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        ev.postToPid(target)
        sent += 1
    }

    /// 测试用（通知 scrollstate）：现在接没接上、吞了几格、发了几帧、反了几格
    func stateText(_ done: @escaping (String) -> Void) {
        let wanted = wanted, trusted = AXIsProcessTrusted()
        run {
            let on = self.tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
            done("鼠标滚轮：平滑 \(self.smooth)，反向 \(self.reverse)，要接 \(wanted)，权限 \(trusted)，接上 \(on)，让给 Mos \(self.yielding)，吞了 \(self.eaten) 格，发了 \(self.sent) 帧，放行 \(self.passed) 次，反了 \(self.flipped) 格，正在滚 \(self.link != nil)（屏幕 \(self.linkDisplay)，发给进程 \(self.target)），还剩 \(Int(self.y.left + self.y.held)),\(Int(self.x.left + self.x.held))")
        }
    }
}

#if PERSONAL
extension SmoothScroll {
    /// 测试用：带这个记号的滚动当成真鼠标滚的（别的程序发的滚动本来不反向）
    static let fakeMark: Int64 = 0x5144_5453
    /// 测试用（通知 scrollfake:-1）：在指针所在的地方滚 n 格（负的 = 内容往上走）。real = 当成真鼠标滚的；不然就是「别的程序发来的」
    static func fake(_ lines: Int32, real: Bool) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: lines, wheel2: 0, wheel3: 0) else { return }
        if real { e.setIntegerValueField(.eventSourceUserData, value: fakeMark) }
        e.post(tap: .cghidEventTap)
    }
}
#endif
