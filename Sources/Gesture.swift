// 触控板四/五指捏合打开、张开关闭（读取触控板原始触点，不需要任何授权）
import AppKit
import IOKit.hidsystem

enum PinchGesture {
    /// 进度：正数 = 捏合（0~1），负数 = 张开（0~-1）。手指一动就连续报告，界面跟着手走
    static var onUpdate: ((CGFloat) -> Void)?
    /// 手指抬起：最后的进度、速度（每秒进度变化）
    static var onEnd: ((CGFloat, CGFloat) -> Void)?
    /// 大拇指和几根手指一起放上来了（还没开始捏，看着像要捏合）：启动台先把背景玻璃热起来。true = 放上来，false = 没捏就抬走了
    static var onReady: ((Bool) -> Void)?
    /// 手指间距缩小 30% 算捏满（比系统的灵敏一点）
    private static let fullPinch: Float = 0.3

    private typealias CreateList = @convention(c) () -> Unmanaged<CFMutableArray>?
    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias Register = @convention(c) (UnsafeMutableRawPointer?, Callback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer?) -> Void

    private static var handle: UnsafeMutableRawPointer?
    private static var devices: [UnsafeMutableRawPointer] = []
    private static var deviceList: CFMutableArray?
    private static var running = false

    // 识别状态（只在触控板回调线程里用）
    private static var tracking = false
    private static var baseSpread: Float = 0
    private static var lastCount = 0
    private static var lastValue: CGFloat = 0
    private static var lastTime: Double = 0
    private static var velocity: CGFloat = 0
    private static var reported = false
    private static var baseCX: Float = 0, baseCY: Float = 0   // 手指整体的起点（用来分辨是捏合还是整体滑动）
    private static var lastCX: Float = 0, lastCY: Float = 0
    private static var swiping = false   // 这一下是四指左右 / 上下滑（切桌面、调度中心），不是捏合：整段不管
    private static var swipeSent = false // 这一下滑动已经报告过了（手指全抬起来才重新算）
    private static var readySent = false // 这一下已经报过「像要捏合」了

    enum SwipeDir { case left, right, up, down }
    /// 认出是四指（及以上）整体滑动：方向、手指数。系统的左右滑一直开着，这里只是告诉启动台「该收起来了」
    static var onSwipe: ((SwipeDir, Int) -> Void)?

    // 合并发往主线程的更新，主线程忙时只送最新的一次
    private static let lock = NSLock()
    private static var pendingValue: CGFloat = 0
    private static var pending = false

    /// 有手指放在触控板上：最近 0.15 秒内还收到过触点（手指全离开后触控板就不再报了）
    private static var lastTouchAt: CFTimeInterval = 0
    static var fingersDown: Bool { lock.lock(); defer { lock.unlock() }; return CACurrentMediaTime() - lastTouchAt < 0.15 }
    /// 手指都抬起来了：收到「没有触点」那一帧以后 0.05 秒没再碰到（比等 fingersDown 变 false 早 0.1 秒），或者 0.15 秒没收到触点
    static var fingersLifted: Bool {
        lock.lock(); defer { lock.unlock() }
        let now = CACurrentMediaTime()
        return (lastLiftAt > lastTouchAt && now - lastLiftAt >= 0.05) || now - lastTouchAt >= 0.15
    }
    /// 最近 1.5 秒内有三根以上手指放在触控板上（刚才切桌面是不是用手势滑的）
    private static var lastMultiAt: CFTimeInterval = 0
    static var recentMultiFinger: Bool { lock.lock(); defer { lock.unlock() }; return CACurrentMediaTime() - lastMultiAt < 1.5 }
    /// 捏合 / 张开那一下结束后，手指还一直留在触控板上（一次都没全抬起来过）。
    /// 抬起来的那一刻就记下：收到一帧没有触点，或者隔了 0.1 秒以上才又有触点
    private static var lastLiftAt: CFTimeInterval = 0
    private static var pinchEndAt: CFTimeInterval = 0
    static var heldSincePinch: Bool {
        lock.lock(); defer { lock.unlock() }
        return lastLiftAt < pinchEndAt && CACurrentMediaTime() - lastTouchAt < 0.1
    }

    private static let callback: Callback = { _, data, count, time, _ in
        PinchGesture.frame(data, Int(count), time)
        return 0
    }

    static func start() {
        guard !running else { return }
        if handle == nil {
            handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
        }
        guard let h = handle,
              let c = dlsym(h, "MTDeviceCreateList"),
              let r = dlsym(h, "MTRegisterContactFrameCallback"),
              let s = dlsym(h, "MTDeviceStart") else {
            Store.log("读取触控板失败：系统里找不到 MultitouchSupport")
            return
        }
        let create = unsafeBitCast(c, to: CreateList.self)
        let register = unsafeBitCast(r, to: Register.self)
        let startDev = unsafeBitCast(s, to: Start.self)
        guard let list = create()?.takeRetainedValue() else { return }
        deviceList = list
        devices = []
        for i in 0..<CFArrayGetCount(list) {
            guard let p = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: p)
            register(dev, callback)
            startDev(dev, 0)
            devices.append(dev)
        }
        running = true
        watchDevices()
    }

    // 启动以后才连上的触控板（妙控板换电池、蓝牙重连）：名单是 start 那一刻的，新来的没登记，
    // 系统自己的捏合又被关着，这块板上两边都没反应。有新触控板出现就重新连一遍
    private static var hotplug: IONotificationPortRef?
    private static var hotplugIter: io_iterator_t = 0
    private static var hotplugWork: DispatchWorkItem?
    private static func watchDevices() {
        guard hotplug == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        hotplug = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        let arrived: IOServiceMatchingCallback = { _, it in
            while case let o = IOIteratorNext(it), o != 0 { IOObjectRelease(o) }
            PinchGesture.hotplugWork?.cancel()
            let w = DispatchWorkItem { PinchGesture.restart() }
            PinchGesture.hotplugWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)   // 等它准备好；一下来几个只连一遍
        }
        guard IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("AppleMultitouchDevice"), arrived, nil, &hotplugIter) == KERN_SUCCESS else { return }
        while case let o = IOIteratorNext(hotplugIter), o != 0 { IOObjectRelease(o) }   // 现在已经连着的：取走，不算新来的
    }

    static func stop() {
        guard running, let h = handle else { return }
        if let u = dlsym(h, "MTUnregisterContactFrameCallback"), let st = dlsym(h, "MTDeviceStop") {
            let unregister = unsafeBitCast(u, to: Register.self)
            let stopDev = unsafeBitCast(st, to: Stop.self)
            for d in devices {
                unregister(d, callback)
                stopDev(d)
            }
        }
        devices = []
        deviceList = nil
        running = false
    }

    /// 睡眠唤醒、接上新触控板后重新连接
    static func restart() {
        guard running else { return }
        stop()
        start()
    }

    private static func send(_ v: CGFloat) {
        lock.lock()
        pendingValue = v
        let needDispatch = !pending
        pending = true
        lock.unlock()
        guard needDispatch else { return }
        let t = DispatchTime.now().uptimeNanoseconds
        DispatchQueue.main.async {
            lock.lock()
            let v = pendingValue
            pending = false
            lock.unlock()
            guard !stale(t) else { return }
            onUpdate?(v)
        }
    }

    /// 主程序卡住那会儿攒下的（卡住的时间到了 Stall.limit 才轮到）：那时守护进程已经把手势交给系统了，缓过来不再补做
    static func stale(_ t: UInt64) -> Bool { Double(DispatchTime.now().uptimeNanoseconds &- t) / 1e9 > Stall.limit }

    // 每个触点 96 字节：偏移 20 是状态，32/36 是归一化的 x/y（0~1）
    private static func frame(_ data: UnsafeMutableRawPointer?, _ count: Int, _ time: Double) {
        guard let data else { return }
        var xs: [Float] = [], ys: [Float] = []
        xs.reserveCapacity(count); ys.reserveCapacity(count)
        for i in 0..<count {
            let base = data.advanced(by: i * 96)
            let state = base.load(fromByteOffset: 20, as: Int32.self)
            guard state == 3 || state == 4 else { continue }   // 按下 / 接触中
            xs.append(base.load(fromByteOffset: 32, as: Float.self) * 1.5)   // 触控板是横向长方形，x 放大一点
            ys.append(base.load(fromByteOffset: 36, as: Float.self))
        }
        let n = xs.count
        let now = CACurrentMediaTime()
        lock.lock()
        if n > 0 {
            if now - lastTouchAt > 0.1 { lastLiftAt = now }   // 隔了一会儿才又有触点：中间抬起过
            lastTouchAt = now
            if n >= 3 { lastMultiAt = now }
        } else if lastLiftAt < lastTouchAt {
            lastLiftAt = now   // 手指全抬起来了
        }
        lock.unlock()
        if n < 3 {
            if tracking && reported {
                lock.lock(); pinchEndAt = now; lock.unlock()
                let v = lastValue, vel = velocity, t = DispatchTime.now().uptimeNanoseconds
                DispatchQueue.main.async { stale(t) ? onEnd?(0, 0) : onEnd?(v, vel) }   // 过时的当作没捏够：打开一半的收回去
            }
            if readySent && !reported {
                let t = DispatchTime.now().uptimeNanoseconds
                DispatchQueue.main.async { if !stale(t) { onReady?(false) } }
            }
            tracking = false
            reported = false
            swiping = false
            swipeSent = false
            readySent = false
            return
        }
        let cx = xs.reduce(0, +) / Float(n), cy = ys.reduce(0, +) / Float(n)
        var d: Float = 0
        for i in 0..<n { d += ((xs[i] - cx) * (xs[i] - cx) + (ys[i] - cy) * (ys[i] - cy)).squareRoot() }
        d /= Float(n)
        // 三指滑动完全交给系统（2026-11-29 我定的：三指先不定义，系统自己有功能），也不当捏合
        if n == 3 { return }
        guard !swiping else { return }
        if !tracking {
            tracking = true
            baseSpread = d
            baseCX = cx; baseCY = cy
            lastCX = cx; lastCY = cy
            lastCount = n
            lastValue = 0
            lastTime = time
            velocity = 0
            ready(xs, ys)
            return
        }
        if n != lastCount {
            // 手指数变了（比如第五根手指放下来）：换算基准，让进度和移动距离都接着走不跳
            let ratio = 1 - Float(lastValue) * (lastValue >= 0 ? fullPinch : 0.5)
            baseSpread = ratio > 0.05 ? d / ratio : d
            baseCX += cx - lastCX; baseCY += cy - lastCY
            lastCX = cx; lastCY = cy
            lastCount = n
            if !reported { ready(xs, ys) }
            return
        }
        lastCX = cx; lastCY = cy
        guard baseSpread > 0.05 else { return }
        // 还没认出是捏合时：手指整体挪动得多、间距却没怎么变，是在滑（切桌面、调度中心），这一下不管。
        // 认出是捏合以后就一直跟手：大拇指来回动、手指整体挪一挪都只看间距，捏进张开随便来回，抬手才决定开还是关
        let move = hypot(cx - baseCX, cy - baseCY), change = abs(d - baseSpread)
        if !reported && move > 0.04 && move > change * 2.5 {
            swiping = true
            if !swipeSent { swipeSent = true; report(cx - baseCX, cy - baseCY, n) }
            return
        }
        let ratio = d / baseSpread
        var v: CGFloat
        if ratio < 1 { v = CGFloat((1 - ratio) / fullPinch) } else { v = -CGFloat((ratio - 1) / 0.5) }
        v = max(-1, min(1, v))
        let dt = time - lastTime
        if dt > 0.001 { velocity = velocity * 0.6 + (v - lastValue) / CGFloat(dt) * 0.4 }
        lastTime = time
        lastValue = v
        if !reported && (abs(v) < 0.05 || change < move) { return }   // 手指只是放着没动，或者还看不出是捏合
        reported = true
        send(v)
    }

    /// 放上来的手指里有大拇指（像要捏合，不是四指并排滑）：告诉启动台一声，一下手势只说一次
    private static func ready(_ xs: [Float], _ ys: [Float]) {
        guard !readySent, hasThumb(xs, ys) else { return }
        readySent = true
        let t = DispatchTime.now().uptimeNanoseconds
        DispatchQueue.main.async { if !stale(t) { onReady?(true) } }
    }

    /// 有没有大拇指：五根以上一定有；四根时看最靠下的那根，离另外三根连成的那一排够远（大拇指在下面隔着一段）才算。
    /// 四指并排滑动时最靠下的是小指，就挨在那一排边上，不算。按那一排的长度比，手大手小、触控板大小都一样
    private static func hasThumb(_ xs: [Float], _ ys: [Float]) -> Bool {
        let n = xs.count
        guard n >= 4 else { return false }
        if n >= 5 { return true }
        guard let low = ys.indices.min(by: { ys[$0] < ys[$1] }) else { return false }
        let rest = (0..<n).filter { $0 != low }
        guard let a = rest.min(by: { xs[$0] < xs[$1] }), let b = rest.max(by: { xs[$0] < xs[$1] }), a != b else { return false }
        let dx = xs[b] - xs[a], dy = ys[b] - ys[a], len = (dx * dx + dy * dy).squareRoot()   // 另外三根：最左到最右连一条线
        guard len > 0.05 else { return false }
        let dist = abs((xs[low] - xs[a]) * dy - (ys[low] - ys[a]) * dx) / len   // 最靠下那根到这条线有多远
        return dist > len * 0.7
    }

    /// 触控板坐标 y 往上是变大的；x 已经按触控板长宽比放大过，横竖可以直接比
    private static func report(_ dx: Float, _ dy: Float, _ fingers: Int) {
        let dir: SwipeDir = abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .up : .down)
        let t = DispatchTime.now().uptimeNanoseconds
        DispatchQueue.main.async { if !stale(t) { onSwipe?(dir, fingers) } }
    }

    // MARK: 系统自带的「启动台」捏合手势：接管时关掉，免得两个一起弹出来

    // 捏合（打开）和张开（显示桌面）都由启动台+ 接管；显示桌面再由启动台+ 转交给系统去做。
    // 系统「App」的捏合归触控板的「四指 / 五指捏合」开关管（在系统输入服务里关，见 PinchBlock）；显示桌面的张开归程序坞里的开关管
    private static let dockKeys = ["showDesktopGestureEnabled"]

    /// 程序坞里「显示桌面」的张开手势是否开着
    static var dockGestureOn: Bool {
        dockKeys.contains { (CFPreferencesCopyAppValue($0 as CFString, "com.apple.dock" as CFString) as? Bool) ?? true }
    }

    /// 改程序坞里的手势开关（重启程序坞后生效）
    static func setDockGesture(_ on: Bool) {
        for k in dockKeys { CFPreferencesSetAppValue(k as CFString, on as CFBoolean, "com.apple.dock" as CFString) }
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
    }
}

// MARK: - 系统输入服务里的触控板手势开关（直接改，约 10 毫秒生效；用户的触控板设置文件一点不动）

enum TrackpadHID {
    static let queue = DispatchQueue(label: "qidongtai.trackpadhid", qos: .userInteractive)
    private static var hid: io_connect_t = 0
    private static func connect() -> Bool {
        if hid == 0 {
            let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
            if svc != 0 { IOServiceOpen(svc, mach_task_self_, UInt32(kIOHIDParamConnectType), &hid); IOObjectRelease(svc) }
        }
        return hid != 0
    }
    /// 只在 queue 上调用
    static func get(_ key: String) -> Int? {
        guard connect() else { return nil }
        var v: Unmanaged<CFTypeRef>?
        guard IOHIDCopyCFTypeParameter(hid, key as CFString, &v) == KERN_SUCCESS else { return nil }
        return (v?.takeRetainedValue() as? NSNumber)?.intValue
    }
    /// 只在 queue 上调用；失败就跑一次系统工具按设置文件套回去，记日志
    static func set(_ key: String, _ v: Int) {
        if !connect() || IOHIDSetCFTypeParameter(hid, key as CFString, NSNumber(value: v)) != KERN_SUCCESS {
            Store.log("改触控板手势失败（\(key)=\(v)），改用系统工具按设置文件套回去")
            reapplyPrefs()
        }
    }
    /// 用户在系统设置里选的（设置文件我们不改）：0 关，其他是开着的方式；没设过当作开（2）
    static func pref(_ key: String) -> Int {
        let vals = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"].map { d -> Int in
            (CFPreferencesCopyAppValue(key as CFString, d as CFString) as? Int) ?? 2
        }
        return vals.max() ?? 0
    }
    /// 按设置文件把触控板等设置重新套一遍（系统自带的工具，约 0.3 秒）
    static func reapplyPrefs() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings")
        p.arguments = ["-u"]
        do { try p.run(); p.waitUntilExit() } catch { Store.log("触控板设置没能马上生效：\(error.localizedDescription)") }
    }
}

// MARK: - 接管期间关掉系统「App」的四指 / 五指捏合（2026-11-29 改：只在输入服务里关，不动触控板设置文件）
// 睡眠唤醒、触控板重新连接、在系统设置里改触控板时，系统会按设置文件重新套一遍（捏合又开了）：每 2 秒看一眼，开了就再关。
// 还给系统时按设置文件里用户自己选的改回去（原来关着的还是关着）；被强制退出时守护进程同样按设置文件改回去

enum PinchBlock {
    private static let keys = ["TrackpadFourFingerPinchGesture", "TrackpadFiveFingerPinchGesture"]
    private(set) static var held = false
    private static var timer: Timer?

    static func hold() {
        migrate()
        held = true
        ensure()
        if timer == nil {
            let t = Timer(timeInterval: 2, repeats: true) { _ in ensure() }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    /// 系统又把捏合打开了就再关
    static func ensure() {
        guard held else { return }
        TrackpadHID.queue.async {
            for k in keys where (TrackpadHID.get(k) ?? 1) != 0 { TrackpadHID.set(k, 0) }
        }
    }

    /// 还给系统（退出、设置里不再代替时）：按设置文件里用户自己选的改回去
    static func release() {
        guard held else { return }
        held = false
        timer?.invalidate()
        timer = nil
        giveBack()
    }

    /// 守护进程、退出时用：不管有没有在关，都按设置文件改回去（等它改好），
    /// 再让系统按设置文件整体套一遍（和在系统设置里改触控板后一样），手势马上按用户自己选的生效
    static func giveBack() {
        let vals = keys.map { ($0, TrackpadHID.pref($0)) }
        TrackpadHID.queue.sync { for (k, v) in vals { TrackpadHID.set(k, v) } }
        TrackpadHID.reapplyPrefs()
    }

    /// 老版本接管时把设置文件里的这两个开关写成了关（老版本退出时本来就会改回开）：改回开，以后设置文件不再动
    private static func migrate() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "pinch.prefsUntouched") else { return }
        d.set(true, forKey: "pinch.prefsUntouched")
        guard AppSettings.shared.data.didTakeOver else { return }
        let domains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
        for dom in domains {
            for k in keys where (CFPreferencesCopyAppValue(k as CFString, dom as CFString) as? Int) == 0 {
                CFPreferencesSetAppValue(k as CFString, NSNumber(value: 2), dom as CFString)
            }
            CFPreferencesAppSynchronize(dom as CFString)
        }
        for k in ["com.apple.trackpad.fourFingerPinchSwipeGesture", "com.apple.trackpad.fiveFingerPinchSwipeGesture"]
        where (CFPreferencesCopyValue(k as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? Int) == 0 {
            CFPreferencesSetValue(k as CFString, NSNumber(value: 2), kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    }
}

// MARK: - 菜单栏：显示还是藏起来，全交给系统（系统自己的滑动动画、自己算可用区域）
// 启动台+ 自己不读系统的「自动隐藏菜单栏」（main.swift 末尾那一行），改由这里告诉系统：
// 平时照系统设置；启动台开着时，设置里要显示就让系统显示，不要就让系统藏起来（鼠标碰到顶边照样滑出来，和全屏 App 一样）。
// 只管启动台+ 在前台的时候：不动真鼠标、不改系统设置，别的 App 和窗口一点不动

enum MenuBarControl {
    /// 系统设置里开了自动隐藏菜单栏（启动台+ 自己读到的是 false，所以直接读系统那一份）
    static var systemAutoHide: Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return (CFPreferencesCopyValue("_HIHideMenuBar" as CFString, kCFPreferencesAnyApplication,
                                       kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Bool) ?? false
    }
    /// true = 显示，false = 藏起来，nil = 照系统设置
    private static var shown: Bool?

    static func set(shown s: Bool?) { shown = s; apply() }

    static func apply() {
        let hide = shown.map { !$0 } ?? systemAutoHide
        var o = NSApp.presentationOptions
        if hide { o.insert(.autoHideMenuBar) } else { o.remove(.autoHideMenuBar) }
        if o != NSApp.presentationOptions { NSApp.presentationOptions = o }
    }
}

// MARK: - 打开时让程序坞「浮」出来：和鼠标碰到屏幕边上时一模一样，浮在窗口上面、不占位置
// 不去改系统的自动隐藏：一改，系统会重新划分屏幕可用区域，贴边、并排的窗口（Telegram、Chrome、Claude 这些）会被挤开，关掉后也不回来

enum DockControl {
    private typealias SetB = @convention(c) (Bool) -> Void
    private typealias GetB = @convention(c) () -> Bool
    private static let h = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
    private static let setAuto: SetB? = h.flatMap { dlsym($0, "CoreDockSetAutoHideEnabled") }.map { unsafeBitCast($0, to: SetB.self) }
    private static let getAuto: GetB? = h.flatMap { dlsym($0, "CoreDockGetAutoHideEnabled") }.map { unsafeBitCast($0, to: GetB.self) }

    static var autoHide: Bool { getAuto?() ?? false }
    static var orientation: String {
        CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String ?? "bottom"
    }
    private static var tileSize: Double {
        (CFPreferencesCopyAppValue("tilesize" as CFString, "com.apple.dock" as CFString) as? NSNumber)?.doubleValue ?? 48
    }
    /// 程序坞显示时占掉的宽度（或高度）：量到过就用量到的，没量过按图标大小估
    static var thickness: CGFloat {
        let saved = UserDefaults.standard.double(forKey: measuredKey)
        return saved > 0 ? CGFloat(saved) : CGFloat(tileSize) + 36   // 实测默认大小（48）时占 84
    }
    private static var measuredKey: String { "dockInset.\(orientation).\(Int(tileSize))" }

    /// 自动隐藏的程序坞在这么大的屏幕上浮出来时实际占多少。图标多、屏幕小（比如 iPad 当扩展屏）时系统会把程序坞的图标缩小，
    /// 比按图标大小估的窄一大截，照估的留位置，搜索框和图标就整块偏到一边。浮出来时量到过就用量到的（按屏幕大小分开记）
    static func thickness(on size: CGSize) -> CGFloat {
        let saved = CGFloat(UserDefaults.standard.double(forKey: shownKey(size))), t = thickness
        return saved > 0 && saved < t - 8 ? saved : t   // 只在明显变窄时用量到的；差不多宽的照原来的留，位置不动
    }
    private static func shownKey(_ s: CGSize) -> String { "dockShown.\(orientation).\(Int(tileSize)).\(Int(s.width))x\(Int(s.height))" }
    /// 量到的和记着的不一样了（第一次在这块屏幕上打开、程序坞里的图标多了少了）：启动台按新的重新摆
    static var onMeasured: (() -> Void)?
    /// 程序坞整个浮出来了（l 是图标那一排的位置）：它离屏幕边多远，另一侧也留多远
    private static func measure(_ l: CGRect) {
        let inset: CGFloat
        switch orientation {
        case "left": inset = l.maxX - area.minX + max(0, l.minX - area.minX)
        case "right": inset = area.maxX - l.minX + max(0, area.maxX - l.maxX)
        default: inset = area.maxY - l.minY + max(0, area.maxY - l.maxY)
        }
        let key = shownKey(area.size)
        guard inset > 16, inset < 300, abs(Double(inset) - UserDefaults.standard.double(forKey: key)) > 1 else { return }
        UserDefaults.standard.set(Double(inset), forKey: key)
        onMeasured?()
    }
    /// 程序坞一直显示（没设自动隐藏）时，系统给出的实际占位
    static func remember(_ inset: CGFloat) {
        guard inset > 8, abs(Double(inset) - UserDefaults.standard.double(forKey: measuredKey)) > 0.5 else { return }
        UserDefaults.standard.set(Double(inset), forKey: measuredKey)
    }

    /// 现在是不是我们让它浮出来的
    private(set) static var revealed = false
    private static var area = CGRect.zero   // 浮出来的那块屏幕（左上角为原点）

    /// 程序坞进程：找一次记住，程序坞重启了再找。它还在不在最多 2 秒问一次系统：
    /// 启动台开着时每 0.1 秒要用到它两回，每问一次都要等系统回话、占主线程一两毫秒，翻页跟手时会顿
    private static var cachedDock: NSRunningApplication?
    private static var dockChecked = Date.distantPast
    private static var dock: NSRunningApplication? {
        if let d = cachedDock {
            if Date().timeIntervalSince(dockChecked) < 2 { return d }
            dockChecked = Date()
            if !d.isTerminated { return d }
        }
        cachedDock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        dockChecked = Date()
        return cachedDock
    }
    static var dockPid: pid_t? { dock?.processIdentifier }
    /// 读程序坞位置（辅助功能）、开关拦截、给它发「鼠标」都要等系统回话：放在这条后台队列上按顺序做，不卡启动台的动画
    static let queue = DispatchQueue(label: "qdt.dock", qos: .userInteractive)
    /// 程序坞在运行、而且不是刚重启
    private static var dockReady: Bool {
        guard let d = dock else { return false }
        return Date().timeIntervalSince(d.launchDate ?? .distantPast) > 2
    }
    /// 在这块屏幕上打开启动台时程序坞会浮出来（要给它留出位置）。给程序坞发事件要「辅助功能」权限；程序坞刚重启还没好也算，守着的会等它好了补上
    static func willReveal(on screen: NSScreen?) -> Bool {
        revealed || (dock != nil && autoHide && AXIsProcessTrusted() && canShow(on: screen))
    }

    /// 程序坞能不能在这块屏幕上浮出来。系统只让它出现在外侧的边上：程序坞那一侧的边和别的屏幕挨着
    /// （比如程序坞在左边、外接屏摆在笔记本右边，外接屏的左边），或者没开「显示器具有单独的空间」时不是主屏幕，
    /// 它都不会在这块屏幕上出来，这时不去碰边、也不给它留位置
    static func canShow(on screen: NSScreen?) -> Bool {
        let all = NSScreen.screens.map(\.frame)
        guard let f = screen?.frame, all.count > 1 else { return true }
        if !NSScreen.screensHaveSeparateSpaces && f != all.first { return false }
        return edgeFree(f, others: all.filter { $0 != f }, side: orientation)
    }

    /// 屏幕 f（左下角为原点）程序坞那一侧的边没有和别的屏幕挨着
    static func edgeFree(_ f: CGRect, others: [CGRect], side: String) -> Bool {
        !others.contains { g in
            switch side {
            case "left": return abs(g.maxX - f.minX) < 1 && g.minY < f.maxY - 1 && g.maxY > f.minY + 1
            case "right": return abs(g.minX - f.maxX) < 1 && g.minY < f.maxY - 1 && g.maxY > f.minY + 1
            default: return abs(g.maxY - f.minY) < 1 && g.minX < f.maxX - 1 && g.maxX > f.minX + 1
            }
        }
    }

    /// 原本自动隐藏的：让它像鼠标碰到边上一样滑出来。真鼠标不动，这个「碰边」只发给程序坞，别的 App 收不到
    static func reveal(on screen: NSScreen?) {
        guard !revealed, dock != nil, autoHide, AXIsProcessTrusted(), canShow(on: screen) else { return }
        revealed = true
        area = cgFrame(screen ?? AnyScreen.get)
        _ = appHook
        if let pid = dock?.processIdentifier, dockReady {
            holdOpen(pid)
            touchEdge(pid, at: edgePoint(away: true))
        }
        watch()
    }

    /// 自动隐藏的程序坞碰边后要等多久才开始滑出来（系统设置里的「延迟」，没改过按 0.5 秒算）
    private static var showDelay: Double {
        (CFPreferencesCopyAppValue("autohide-delay" as CFString, "com.apple.dock" as CFString) as? NSNumber)?.doubleValue ?? 0.5
    }

    /// 启动台开着时守着（保活）：每 0.1 秒看一眼，程序坞一开始往回缩、或者还藏着，就再碰一次边；
    /// 碰边至少隔 0.3 秒（碰得太密，它可能一直等不到该出来的时候）。
    /// 手指还在触控板上（捏合打开）时程序坞可能不理碰边；它还会以为「鼠标」一直停在边上，之后再碰也不算新的一次：
    /// 等过了它该出来的时间还没出来，就先发「鼠标离开」把这个状态清掉，再碰边、在边上多停一会儿。
    /// 程序坞中途重启了：等新的准备好，接着守、接着碰
    private static var watchGen = 0
    private static func watch() {
        watchGen += 1
        let g = watchGen
        var touches = 0, resets = 0
        var lastTry = Date(), lastTouch = Date()   // 浮出来时已经碰过一次
        var goneSince: Date?
        var logged = false
        var still: CGRect?   // 上一眼看到的位置（整个在屏幕里时）
        func tick() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                guard revealed, g == watchGen else { return }
                guard let pid = dock?.processIdentifier, dockReady else { tick(); return }
                if tap == nil || tapPid != pid { holdOpen(pid) }
                queue.async {
                    let l = DockTile.listFrame(pid: pid)
                    DispatchQueue.main.async { if revealed, g == watchGen { check(pid, l) } }
                }
            }
        }
        func check(_ pid: pid_t, _ l: CGRect?) {
            let now = Date()
            remember(list: l)
            guard let l else {   // 一时读不到位置：轻轻碰一下，不清状态（万一它其实已经出来了）
                if now.timeIntervalSince(lastTouch) >= 0.3 {
                    lastTouch = now
                    touchEdge(pid, at: edgePoint(away: true))
                }
                tick()
                return
            }
            guard offEdge(l) else {
                goneSince = nil
                logged = false
                // 连着两眼位置一样（停稳了）才量：滑出来的最后一小段已经整个在屏幕里、但还没到位，
                // 这时量到的偏窄，启动台会跟着往程序坞那边挪一下，停稳后又挪回来
                if l == still { measure(l) }
                still = l
                tick()
                return
            }
            still = nil
            let since = goneSince ?? now
            goneSince = since
            if now.timeIntervalSince(lastTry) > showDelay + 0.6 {
                lastTry = now
                lastTouch = now
                resets += 1
                resetAndTouch(pid, at: edgePoint(away: resets % 2 == 1))
            } else if now.timeIntervalSince(lastTouch) >= 0.3 {
                lastTouch = now
                touches += 1
                touchEdge(pid, at: edgePoint(away: touches % 2 == 1))
            }
            if !logged, now.timeIntervalSince(since) > 3 {
                logged = true
                Store.log("程序坞守了 3 秒多还没浮出来（清过 \(resets) 次）：边=\(orientation) 屏幕=\(area.integral) 图标排=\(l.integral)")
            }
            tick()
        }
        tick()
    }

    /// 先把程序坞记着的「鼠标还在边上」清掉（这一下的「鼠标离开」放行），再碰边、在边上多停一会儿，最后挪到屏幕中间
    private static func resetAndTouch(_ pid: pid_t, at p: CGPoint) {
        releaseHold()
        postExit(at: CGPoint(x: area.midX, y: area.midY), to: pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard revealed else { return }
            holdOpen(pid)
            move(p, pid)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard revealed else { return }
                move(CGPoint(x: area.midX, y: area.midY), pid)
            }
        }
    }

    // MARK: 点了程序坞（比如菜单里的「退出」）后稳住它
    // 自动隐藏的程序坞：菜单一关、或者图标有增减，它会自己判断鼠标不在上面就缩回去。这一下不走「鼠标离开」，拦不住，
    // 等守着的发现再叫回来，就是「跑掉又出现」。所以菜单一关就提前碰几下边，让它以为鼠标还在边上；接下来 1.5 秒
    // 每 0.05 秒看一眼，一开始往回缩就马上再碰，不等它藏好

    /// App 开了、退了：程序坞的图标会增减
    private static let appHook: Void = {
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { _ in steady() }
        }
    }()

    private static var steadyGen = 0
    static func steady() {
        guard revealed else { return }
        steadyGen += 1
        let g = steadyGen, begin = Date()
        var closedAt: Date?   // 菜单关掉的时刻
        var touched = 0
        func step() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard revealed, g == steadyGen, Date().timeIntervalSince(begin) < 30,
                      let pid = dock?.processIdentifier, dockReady else { return }
                if menuOpen(pid) { closedAt = nil; step(); return }   // 菜单还开着：别动，碰了会让菜单里选中的那一项闪
                let since = closedAt ?? Date()
                closedAt = since
                let t = Date().timeIntervalSince(since)
                guard t < 1.5 else { return }
                if !cursorOnDock() {
                    let l = DockTile.listFrame()
                    remember(list: l)
                    if let l, offEdge(l) {
                        nudge(pid)
                    } else if touched < 3, t >= [0, 0.2, 0.5][touched] {
                        touched += 1
                        nudge(pid)
                    }
                }
                step()
            }
        }
        step()
    }

    /// 程序坞的菜单（或图标名字提示）开着
    private static func menuOpen(_ pid: pid_t) -> Bool {
        let menu = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int ?? 0) >= menu }
    }

    /// 真鼠标正停在程序坞上：它自己不会缩，不用管
    private static func cursorOnDock() -> Bool {
        guard let f = DockTile.listFrame(), f.width > 1 else { return false }
        return f.insetBy(dx: -12, dy: -12).contains(CGEvent(source: nil)?.location ?? .zero)
    }

    /// 图标那一排有一部分到了屏幕外面：正在往回缩（或者已经藏了）
    private static func offEdge(_ l: CGRect) -> Bool {
        if l.width < 1 || l.height < 1 { return true }
        switch orientation {
        case "left": return l.minX < area.minX - 2
        case "right": return l.maxX > area.maxX + 2
        default: return l.maxY > area.maxY + 2
        }
    }

    /// 让程序坞以为鼠标停在边上图标外面的空档里：知道空档在哪就停在那（不挪回中间，免得它以为鼠标走了）
    private static func nudge(_ pid: pid_t) {
        let p = edgePoint(away: true)
        if lastList != nil { move(p, pid) } else { touchEdge(pid, at: p) }
    }

    /// 收回去：告诉程序坞「鼠标离开了」，它照平时的样子滑回去。真鼠标正停在程序坞上就不管，等它自己移开时系统会收
    static func restore() {
        guard revealed else { return }
        revealed = false
        releaseHold()
        guard let pid = dock?.processIdentifier else { return }
        let cursor = CGEvent(source: nil)?.location ?? .zero
        queue.async {
            let f = DockTile.listFrame(pid: pid)
            DispatchQueue.main.async { remember(list: f) }
            if let f, f.insetBy(dx: -12, dy: -12).contains(cursor) { return }
            post(exitAt: cursor, to: pid)
        }
    }

    /// 程序坞重启过：拦截作废、重新挂（启动台还开着的话，守着的会等新的程序坞好了再让它浮出来）
    static func dockRestarted() {
        cachedDock = nil
        holding = false
        // 关掉、作废放在同一条后台队列上按顺序做：前面排着的开关先做完再作废（先作废了后台再去开关会崩溃）
        if let t = tap { queue.async { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) } }
        if let src = tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
        tap = nil
        tapSource = nil
    }

    /// 以前的版本会临时关掉自动隐藏来显示程序坞；那时意外退出留下的记号还在，就还原成自动隐藏
    static func cleanupOldReveal() {
        let marker = Store.dir.appendingPathComponent(".dock_autohide_restore")
        guard FileManager.default.fileExists(atPath: marker.path) else { return }
        setAuto?(true)
        try? FileManager.default.removeItem(at: marker)
    }

    // MARK: 发给程序坞的「鼠标」

    /// 先碰一下边，马上把「鼠标」挪到屏幕中间：程序坞滑出来，但不会停在某个图标上冒名字、放大
    private static func touchEdge(_ pid: pid_t, at p: CGPoint) {
        move(p, pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            guard revealed else { return }
            move(CGPoint(x: area.midX, y: area.midY), pid)
        }
    }

    private static func move(_ p: CGPoint, _ pid: pid_t) {
        queue.async { CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.postToPid(pid) }
    }

    /// 「鼠标离开了」：和系统发给程序坞的一样（类型 9，系统还在第 55 格再记一次类型）
    private static func postExit(at p: CGPoint, to pid: pid_t) {
        queue.async { post(exitAt: p, to: pid) }
    }
    private static func post(exitAt p: CGPoint, to pid: pid_t) {
        guard let e = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left),
              let exited = CGEventType(rawValue: 9), let f = CGEventField(rawValue: 55) else { return }
        e.type = exited
        e.setIntegerValueField(f, value: 9)
        e.postToPid(pid)
    }

    /// 程序坞上次露出来时图标那一排的位置：藏着时系统报的是 0×0，挑碰的点靠它
    private static var lastList: CGRect?
    private static func remember(list l: CGRect?) {
        if let l, l.width > 1, l.height > 1 { lastList = l }
    }

    /// 要碰的那条边上的一点。away = true 时挑图标那一排外面的空档；不管怎样都离屏幕四个角 30 点以上（别碰到触发角）
    private static func edgePoint(away: Bool) -> CGPoint {
        let r = area, gap: CGFloat = 10, corner: CGFloat = 30
        let list = away ? lastList : nil
        switch orientation {
        case "left", "right":
            var y = r.midY
            if let l = list, l.minY >= r.minY - 1, l.maxY <= r.maxY + 1 {
                if l.maxY + gap < r.maxY - corner { y = l.maxY + gap } else if l.minY - gap > r.minY + corner { y = l.minY - gap }
            }
            y = min(max(y, r.minY + corner + 1), r.maxY - corner - 1)
            return CGPoint(x: orientation == "left" ? r.minX : r.maxX - 1, y: y)
        default:
            var x = r.midX
            if let l = list, l.minX >= r.minX - 1, l.maxX <= r.maxX + 1 {
                if l.maxX + gap < r.maxX - corner { x = l.maxX + gap } else if l.minX - gap > r.minX + corner { x = l.minX - gap }
            }
            x = min(max(x, r.minX + corner + 1), r.maxX - corner - 1)
            return CGPoint(x: x, y: r.maxY - 1)
        }
    }

    /// 屏幕在「左上角为原点」坐标里的位置
    private static func cgFrame(_ s: NSScreen) -> CGRect {
        let primaryH = NSScreen.screens.first?.frame.height ?? s.frame.height
        return CGRect(x: s.frame.minX, y: primaryH - s.frame.maxY, width: s.frame.width, height: s.frame.height)
    }

    // MARK: 启动台开着时，程序坞一直留着
    // 真鼠标移到程序坞上再移开，系统会发「鼠标离开」让它收回去：启动台开着时把这个拦下来（只拦发给程序坞的这一种），
    // 再把程序坞里的「鼠标」挪到屏幕中间，免得图标停在放大、冒名字的样子

    private static var tap: CFMachPort?
    private static var tapSource: CFRunLoopSource?
    private static var tapPid: pid_t = 0
    private static var holding = false

    private static func holdOpen(_ pid: pid_t) {
        if tap != nil && tapPid != pid { dockRestarted() }
        if tap == nil {
            let cb: CGEventTapCallBack = { _, type, ev, _ in
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if DockControl.holding, let t = DockControl.tap { CGEvent.tapEnable(tap: t, enable: true) }
                    return Unmanaged.passUnretained(ev)
                }
                if type == .leftMouseUp || type == .rightMouseUp {   // 在程序坞里点了东西：菜单关掉后它会自己缩，提前稳住
                    if DockControl.holding { DispatchQueue.main.async { DockControl.steady() } }
                    return Unmanaged.passUnretained(ev)
                }
                guard DockControl.holding, type.rawValue == 9, !DockControl.nearCorner(ev.location) else { return Unmanaged.passUnretained(ev) }
                DispatchQueue.main.async { DockControl.clearHover() }
                return nil
            }
            guard let t = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .defaultTap,
                                                  eventsOfInterest: CGEventMask(1 << 9) | CGEventMask(1 << CGEventType.leftMouseUp.rawValue) | CGEventMask(1 << CGEventType.rightMouseUp.rawValue),
                                                  callback: cb, userInfo: nil) else { return }
            let src = CFMachPortCreateRunLoopSource(nil, t, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
            tap = t
            tapSource = src
            tapPid = pid
        }
        holding = true
        if let tap { queue.async { CGEvent.tapEnable(tap: tap, enable: true) } }
    }

    private static func releaseHold() {
        holding = false
        if let tap { queue.async { CGEvent.tapEnable(tap: tap, enable: false) } }
    }

    /// 触发角那里的进出照常放行
    private static func nearCorner(_ p: CGPoint) -> Bool {
        NSScreen.screens.contains { s in
            let r = cgFrame(s)
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
                .contains { abs($0.x - p.x) < 12 && abs($0.y - p.y) < 12 }
        }
    }

    private static func clearHover() {
        guard revealed, let pid = dock?.processIdentifier else { return }
        move(CGPoint(x: area.midX, y: area.midY), pid)
    }
}

// MARK: - 程序坞：把系统的「启动台」（新系统里是「App」）换成启动台+

enum DockTile {
    static let systemLaunchers = ["com.apple.launchpad.launcher", "com.apple.apps.launcher", "com.apple.AppsLauncher"]

    static func restartDock() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["Dock"]
        try? p.run()
    }

    private static func tile(path: String, label: String, bundleID: String) -> [String: Any] {
        let url = URL(fileURLWithPath: path, isDirectory: true).absoluteString
        return [
            "tile-type": "file-tile",
            "tile-data": [
                "bundle-identifier": bundleID,
                "file-label": label,
                "file-type": 41,
                "file-data": ["_CFURLString": url, "_CFURLStringType": 15],
            ] as [String: Any],
        ]
    }

    private static func bundleID(of entry: [String: Any]) -> String? {
        (entry["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
    }

    /// 程序坞里固定的 App（读之前先同步，免得拿到旧的）
    private static var persistentApps: [[String: Any]] {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        return CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
    }

    private static func path(of entry: [String: Any]) -> String? {
        guard let s = ((entry["tile-data"] as? [String: Any])?["file-data"] as? [String: Any])?["_CFURLString"] as? String,
              let u = URL(string: s) else { return nil }
        return u.standardizedFileURL.path
    }

    /// 把一个 App 固定到程序坞，插在第 index 个固定图标前面（nil 放最后）；已经在了就不动。返回是否改了
    @discardableResult
    static func add(path: String, label: String, bundleID: String?, at index: Int?) -> Bool {
        var apps = persistentApps
        let name = (path as NSString).lastPathComponent
        if apps.contains(where: { e in
            (bundleID != nil && Self.bundleID(of: e) == bundleID) || (Self.path(of: e).map { ($0 as NSString).lastPathComponent == name } ?? false)
        }) { return false }
        apps.insert(tile(path: path, label: label, bundleID: bundleID ?? ""), at: min(max(0, index ?? apps.count), apps.count))
        CFPreferencesSetAppValue("persistent-apps" as CFString, apps as CFArray, "com.apple.dock" as CFString)
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        return true
    }

    /// 松手的位置（屏幕坐标，左上角为原点）落在第几个固定图标前面：读程序坞的辅助功能信息，拿每个图标的位置
    /// 程序坞图标那一排在屏幕上的位置（左上角为原点）
    static func listFrame(pid: pid_t? = nil) -> CGRect? {
        guard let pid = pid ?? DockControl.dockPid else { return nil }
        func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
        }
        let app = AXUIElementCreateApplication(pid)
        guard let lists = attr(app, kAXChildrenAttribute) as? [AXUIElement],
              let list = lists.first(where: { (attr($0, kAXRoleAttribute) as? String) == kAXListRole }),
              let pv = attr(list, kAXPositionAttribute), let sv = attr(list, kAXSizeAttribute) else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sv as! AXValue, .cgSize, &size)
        return CGRect(origin: pos, size: size)
    }

    static func insertIndex(at p: CGPoint, vertical: Bool) -> Int? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
        }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        guard let lists = attr(app, kAXChildrenAttribute) as? [AXUIElement],
              let list = lists.first(where: { (attr($0, kAXRoleAttribute) as? String) == kAXListRole }),
              let items = attr(list, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        let names = Set(persistentApps.compactMap { path(of: $0).map { ($0 as NSString).lastPathComponent } })
        var index = 0
        for it in items where (attr(it, kAXSubroleAttribute) as? String) == "AXApplicationDockItem" {
            guard let u = attr(it, "AXURL"), CFGetTypeID(u) == CFURLGetTypeID(),
                  names.contains(((u as! URL).standardizedFileURL.path as NSString).lastPathComponent),
                  let pv = attr(it, kAXPositionAttribute), let sv = attr(it, kAXSizeAttribute) else { continue }
            var pos = CGPoint.zero, size = CGSize.zero
            AXValueGetValue(pv as! AXValue, .cgPoint, &pos)
            AXValueGetValue(sv as! AXValue, .cgSize, &size)
            let center = vertical ? pos.y + size.height / 2 : pos.x + size.width / 2
            if center < (vertical ? p.y : p.x) { index += 1 }
        }
        return index
    }

    /// 换成自己；已经在程序坞里就不动。返回是否改了
    @discardableResult
    static func install() -> Bool {
        let me = Bundle.main.bundleIdentifier ?? "com.py.qidongtai"
        let path = Bundle.main.bundlePath
        guard path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/") else { return false }
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        var apps = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
        if apps.contains(where: { bundleID(of: $0) == me }) {
            // 已经在了：顺手把系统启动台去掉
            let before = apps.count
            apps.removeAll { systemLaunchers.contains(bundleID(of: $0) ?? "") }
            guard apps.count != before else { return false }
        } else {
            let mine = tile(path: path, label: Lang.app, bundleID: me)
            if let i = apps.firstIndex(where: { systemLaunchers.contains(bundleID(of: $0) ?? "") }) {
                apps[i] = mine
                apps.removeAll { systemLaunchers.contains(bundleID(of: $0) ?? "") }
            } else {
                apps.insert(mine, at: 0)
            }
        }
        CFPreferencesSetAppValue("persistent-apps" as CFString, apps as CFArray, "com.apple.dock" as CFString)
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        return true
    }

    /// 还原：把自己换回系统的启动台（有的话）
    @discardableResult
    static func uninstall() -> Bool {
        let me = Bundle.main.bundleIdentifier ?? "com.py.qidongtai"
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        var apps = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
        guard let i = apps.firstIndex(where: { bundleID(of: $0) == me }) else { return false }
        let candidates = [("/System/Applications/Apps.app", "com.apple.apps.launcher")]
        if let sys = candidates.first(where: { FileManager.default.fileExists(atPath: $0.0) }) {
            let label = FileManager.default.displayName(atPath: sys.0).replacingOccurrences(of: ".app", with: "")
            let bid = Bundle(path: sys.0)?.bundleIdentifier ?? sys.1
            apps[i] = tile(path: sys.0, label: label, bundleID: bid)
        } else {
            apps.remove(at: i)
        }
        CFPreferencesSetAppValue("persistent-apps" as CFString, apps as CFArray, "com.apple.dock" as CFString)
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        return true
    }

    static var isInstalled: Bool {
        let me = Bundle.main.bundleIdentifier ?? "com.py.qidongtai"
        let apps = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
        return apps.contains { bundleID(of: $0) == me }
    }
}

// MARK: - 临时关掉系统的四指 / 五指滑动（三指一律不碰）
// 两种情况各管各的，都结束了才还原：
// · 启动台开着（open）：关上下滑。用张开手势关启动台时手指常顺带往上走，系统会当成「上滑打开调度中心」；
//   这期间故意上下滑，由启动台+ 认出来替系统打开调度中心 / App 窗口。左右滑照常归系统（切桌面、切全屏 App）
// · 正在捏合 / 张开操作启动台（pinch，2026-11-29 我定的）：左右滑、上下滑都关。这一下手势归启动台，
//   中途手指往旁边带一点也不能切屏幕；手指全部离开触控板才还原，下一次滑动照常切
// 直接改系统输入服务里的手势开关（约 10 毫秒生效；以前改设置文件再跑 activateSettings 要 0.3 秒），
// 用户的触控板设置文件一点不动。意外退出时，下次启动或守护进程跑一次 activateSettings，按设置文件重新套回去

enum SwipeGuard {
    enum Hold { case open, pinch }
    private static let domains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
    private static let vert = "TrackpadFourFingerVertSwipeGesture", horiz = "TrackpadFourFingerHorizSwipeGesture"
    private static func keys(_ h: Hold) -> [String] { h == .open ? [vert] : [vert, horiz] }
    private static var marker: URL { Store.dir.appendingPathComponent(".swipe_restore.json") }
    private static var holds = Set<Hold>()
    private static var original: [String: Int] = [:]   // 现在被关掉的开关原来的值

    static func isOn(_ h: Hold) -> Bool { holds.contains(h) }

    static func engage(_ h: Hold = .open) {
        guard !holds.contains(h) else { return }
        holds.insert(h)
        update()
    }

    static func release(_ h: Hold = .open) {
        guard holds.contains(h) else { return }
        holds.remove(h)
        update()
    }

    /// 算出现在该关哪些：新要关的先记下原来的值再关，不用关了的改回原来的值
    private static func update() {
        let want = Set(holds.flatMap(keys))
        var out: [String: Int] = [:]
        for k in want where original[k] == nil {
            original[k] = value(k)   // 用户在系统设置里选的（设置文件我们不改，读到的就是原来的）
            out[k] = 0
        }
        for k in Array(original.keys) where !want.contains(k) {
            out[k] = original.removeValue(forKey: k)!
        }
        guard !out.isEmpty else { return }
        // 记号文件和改开关都放后台按顺序做（先留记号再改，改回来了再删记号）：每次手势一开始、一结束都会走到这里，不占主线程
        let held = !original.isEmpty, file = marker
        TrackpadHID.queue.async {
            if held { try? Data("{}".utf8).write(to: file) }   // 有关着的：意外退出时要按设置文件套回去
            for (k, v) in out { TrackpadHID.set(k, v) }
            if !held { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// 退出时马上还原（等它真的写好）
    static func restoreNow() {
        holds = []
        let out = original
        original = [:]
        let file = marker
        TrackpadHID.queue.sync {
            for (k, v) in out { TrackpadHID.set(k, v) }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// 关着的又被打开了（启动台+ 卡住时守护进程先还给了系统）：再关回来
    static func reassert() {
        let keys = Array(original.keys)
        guard !keys.isEmpty else { return }
        TrackpadHID.queue.async { for k in keys where (TrackpadHID.get(k) ?? 0) != 0 { TrackpadHID.set(k, 0) } }
    }

    /// 上次没来得及还原（意外退出）：按设置文件把触控板手势重新套一遍。老版本记下的是设置文件原来的值，先写回去
    static func restoreIfNeeded() {
        guard let d = try? Data(contentsOf: marker) else { return }
        if let old = try? JSONSerialization.jsonObject(with: d) as? [String: Int], !old.isEmpty { write(old) }
        TrackpadHID.reapplyPrefs()
        try? FileManager.default.removeItem(at: marker)
    }

    /// 用户在系统设置里给这个滑动选的：0 关，1 翻页，2 切桌面 / 调度中心
    static func value(_ key: String) -> Int { TrackpadHID.pref(key) }

    /// 老版本意外退出留下的：设置文件原来的值写回去（-1 = 原来没设，删掉）
    private static func write(_ v: [String: Int]) {
        for (key, value) in v {
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let num: NSNumber? = value < 0 ? nil : NSNumber(value: value)
            if parts[0] == "host" {
                CFPreferencesSetValue(parts[1] as CFString, num, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
            } else {
                CFPreferencesSetAppValue(parts[1] as CFString, num, parts[0] as CFString)
            }
        }
        for d in domains { CFPreferencesAppSynchronize(d as CFString) }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    }
}
