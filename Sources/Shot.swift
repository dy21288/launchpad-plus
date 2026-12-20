// 截图（默认 ⇧⌘4，代替系统的「截取所选部分」）：框一块屏幕（或点一下截一个窗口），截下来原地出编辑界面，直接在图上画——
// 单点拖（鼠标、触控板按下去拖、触摸屏单指）：沿左上到右下的对角线拖 = 圆角框（推回来就缩小），往别的方向拖 = 箭头，中间拐了弯就认弯箭头、圈、打码；双指滑（触控板、触摸屏）画箭头、画圈，来回搓打马赛克。
// 截图右下角下面横着一排按钮（框完手正好停在右下角），从左往右：问 AI、置顶、换颜色（红绿蓝轮着换）、✓ 完成（拷贝并存一份进「下载」里的「截图」文件夹，回车、双击、⌘C 也一样），⌘1～⌘4 依次按它们；鼠标停在按钮上才显示名字和快捷键
import AppKit
import SwiftUI
import Carbon
import UniformTypeIdentifiers
import ImageIO
import AudioToolbox

/// 截图快捷键和系统截屏的快捷键撞上时，用的这段时间把系统那个关掉（退出启动台+ 还回去）
enum ShotKey {
    /// 系统截屏快捷键编号：⇧⌘3 存整屏 28、⌃⇧⌘3 拷整屏 29、⇧⌘4 存框选 30、⌃⇧⌘4 拷框选 31、⇧⌘5 截屏工具 184
    static let systemIDs: [Int32] = [28, 29, 30, 31, 184]
    static func systemID(code: Int, mods: Int) -> Int32? {
        switch (code, mods) {
        case (20, shiftKey | cmdKey): return 28
        case (20, controlKey | shiftKey | cmdKey): return 29
        case (21, shiftKey | cmdKey): return 30
        case (21, controlKey | shiftKey | cmdKey): return 31
        case (23, shiftKey | cmdKey): return 184
        default: return nil
        }
    }
    /// 被启动台+ 关着的系统截屏快捷键全部还回去
    static func giveBack() {
        for id in systemIDs where Switcher.held.contains(id) { Switcher.symbolic(id, true) }
    }
}

// MARK: - 快捷键 → 框选 → 编辑 → 存好

final class Shot: NSObject {
    static let shared = Shot()
    /// 从按快捷键框选，到编辑完收起：这一段 ⌘Tab、打开搜索、最近拷贝、捏合开启动台都不理（截图是前台的事，还没做完）
    private var busy = false { didSet { if busy != oldValue { KeyTap.shared.shotBusy = busy; if !busy { Switcher.shared.thawAfterShot() } } } }
    var isBusy: Bool { busy }
    private var panel: ShotPanel?
    private var pendingEdit: (() -> Void)?   // 等启动台+ 自己的菜单收好再出的编辑界面

    /// 启动台+ 自己开着的菜单（菜单栏「+」那个）：开着时截图，截好了要先把它收起来
    private static var openMenus: [NSMenu] = []
    private static let menuWatch: Void = {
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
            if let m = n.object as? NSMenu, !openMenus.contains(where: { $0 === m }) { openMenus.append(m) }
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { n in
            if let m = n.object as? NSMenu { openMenus.removeAll { $0 === m } }
        }
    }()
    static func watchMenus() { _ = menuWatch }
    private var canvas: ShotCanvas?
    private var captureSerial = 0   // 第几次取图（不回话的那次作废用）

    /// 按了快捷键：马上出十字线框选：拖一块（或者触控板双指滑）= 截这块；点一下 = 截那个窗口；
    /// 不框直接按回车或空格 = 截鼠标所在的窗口（鼠标在桌面上就截整个屏幕）；Esc = 取消
    func start() {
        guard !busy else { return }
        TwoFinger.reloadCurves()   // 系统设置里改了触控板速度：下一笔就跟上
        DispatchQueue.main.async { [weak self] in self?.prewarm() }   // 一般早备好了，这里只是补（比如鼠标换了块屏幕）
        Switcher.shared.freezeForShot()   // ⌘Tab 面板开着：原样定住，能截进去
        busy = true   // 先记上：框选层出来之前就按了 Esc 的，回调在 run 里面当场就来，后记会把「截图中」盖回去
        let ok = AreaPicker.run { [weak self] p, screen in
            guard let self else { AreaPicker.releaseHold(); NSCursor.arrow.set(); return }
            switch p {
            case .cancel: self.busy = false
            case .key(let w): if let w { self.capture(w.rect, window: w.id, on: screen) } else { self.capture(screen.frame, window: nil, on: screen) }
            case .area(let r): self.capture(r, window: nil, on: screen)
            case .window(let id, let r): self.capture(r, window: id, on: screen)
            }
        }
        if !ok { busy = false }
    }

    /// 没给「录屏与系统录音」权限，截不下来：说一声，点「去允许」打开系统设置那一页（系统自己的提示只弹一次）
    private static var asking = false
    static func askPermission() {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("截图要「录屏与系统录音」权限", "Screenshots need Screen & System Audio Recording", "Las capturas necesitan Grabación de pantalla y audio del sistema", "لقطات الشاشة تحتاج إذن «تسجيل الشاشة وصوت النظام»")
        a.informativeText = L("在系统设置里打开「启动台+」的开关，再按一次快捷键就能截。不想用启动台+ 截图，可以在设置 → 通用里关掉，⇧⌘4 就还给系统。",
                              "Turn on Launchpad+ in System Settings, then press the shortcut again. If you’d rather not use it, turn Screenshot off in Settings → General and ⇧⌘4 goes back to macOS.",
                              "Activa Launchpad+ en Ajustes del Sistema y vuelve a pulsar el atajo. Si prefieres no usarlo, desactiva Captura de pantalla en Ajustes → General y ⇧⌘4 vuelve a macOS.",
                              "شغّل \u{2066}Launchpad+\u{2069} في إعدادات النظام ثم اضغط الاختصار مجددًا. وإن لم ترد استخدامه فأوقف «لقطة الشاشة» من الإعدادات ← عام ليعود \u{2066}⇧⌘4\u{2069} إلى النظام.")
        a.addButton(withTitle: L("去允许", "Open Settings", "Abrir Ajustes", "فتح الإعدادات"))
        a.addButton(withTitle: L("取消", "Cancel", "Cancelar", "إلغاء"))
        guard a.runModalEsc() == .alertFirstButtonReturn else { return }
        CGRequestScreenCaptureAccess()
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(u) }
    }

    static var slowMs = 150   // 测试时调成 0：每次都记
    static var editNote = ""
    static var canvasNote = ""
    private func capture(_ rect: NSRect, window: CGWindowID?, on screen: NSScreen) {
        // 框好后十字一直留着、等编辑界面接手；不出编辑界面的（太小、截不下来）要自己换回箭头
        guard rect.width >= 5, rect.height >= 5 else { AreaPicker.releaseHold(); busy = false; NSCursor.arrow.set(); return }
        let t0 = CACurrentMediaTime()
        captureSerial += 1
        let mine = captureSerial
        // 系统截图服务一直不回话：5 秒后这次不要了（不然一直算「截图中」，⌘Tab、搜索、截图快捷键都不理），晚到的图丢掉
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.captureSerial == mine else { return }
            self.captureSerial += 1
            self.busy = false
            AreaPicker.releaseHold()
            NSCursor.arrow.set()
            Store.log("截图：5 秒还没截好，这次不要了")
        }
        let got: (CGImage?, Error?) -> Void = { [weak self] image, error in
            guard let self, self.captureSerial == mine else { return }
            self.captureSerial += 1   // 回来了：上面那个 5 秒的不用管了
            guard let image else {
                self.busy = false
                NSCursor.arrow.set()
                Store.log("截图：截不下来 \(error?.localizedDescription ?? "")")
                if !CGPreflightScreenCaptureAccess() { DispatchQueue.main.async { Self.askPermission() } }   // 等鼠标键盘放开了再弹
                return
            }
            let t1 = CACurrentMediaTime()
            Shutter.play()
            self.afterMenus {
                let t2 = CACurrentMediaTime()
                self.edit(image, rect: rect, isWindow: window != nil, screen: screen)
                Switcher.shared.thawAfterShot()   // ⌘Tab 面板已经截进图里、编辑界面也盖上来了：把它收起（不切 App）
                let t3 = CACurrentMediaTime()
                let ms = Int((t3 - t0) * 1000)
                // 慢了才记（平时 0.1 秒以内），分开记慢在哪一段
                if ms > Self.slowMs { Store.log("截图：松手到出编辑界面用了 \(ms) 毫秒（取图 \(Int((t1 - t0) * 1000))\(AreaPicker.captureNote)，等菜单 \(Int((t2 - t1) * 1000))，摆编辑界面 \(Int((t3 - t2) * 1000))〔\(Self.editNote)〕；\(image.width)×\(image.height)）") }
            }
        }
        if let window { AreaPicker.captureWindow(window, rect: rect, on: screen, done: got) } else { AreaPicker.capture(rect, on: screen, done: got) }
    }

    /// 启动台+ 自己的菜单开着时截的：图已经截好（菜单在图里），先把菜单收起来，等主线程回到平常再出编辑界面——
    /// 菜单开着时主线程一直在跟菜单，编辑界面收不到鼠标键盘（2026-12-12 我说：开着菜单截图，一直框选、确定不了）
    private func afterMenus(_ work: @escaping () -> Void) {
        let open = Self.openMenus
        guard !open.isEmpty else { work(); return }
        pendingEdit = work
        open.forEach { $0.cancelTrackingWithoutAnimation() }
        let go: () -> Void = { [weak self] in
            guard let self, let w = self.pendingEdit else { return }
            self.pendingEdit = nil
            w()
        }
        RunLoop.main.perform(inModes: [.default], block: go)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { go() }   // 万一迟迟没回到平常：照样出来
    }

    private var sparePanel: ShotPanel?
    private static func makePanel(_ screen: NSScreen) -> ShotPanel {
        let w = ShotPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.animationBehavior = .none   // 出来不放大、收起不淡出：截好马上就是编辑界面，点完马上没（2026-12-12 我说截图要快速干脆，不要动画）
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isReleasedWhenClosed = false
        w.acceptsMouseMovedEvents = true
        w.appearance = NSAppearance(named: .darkAqua)
        let holder = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))   // 垫一层：那排按钮先放在这里，画布后放进来
        holder.wantsLayer = true   // 要是图层视图：不然后放进来的画布（压暗、截图那块）画不出来
        w.contentView = holder
        return w
    }
    /// 编辑界面要用的窗口、那排按钮提前备好（闲着时做，不占松手那一下）
    func prewarm() {
        ShotCanvas.prewarm()
        let mouse = NSEvent.mouseLocation
        guard let sc = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        if sparePanel?.frame != sc.frame { sparePanel = Self.makePanel(sc) }
        // 那排按钮先放进备用窗口里搭好、画一遍：系统玻璃的按钮是「进窗口」时才真正搭起来的，松手后现搭要 60～130 毫秒（2026-12-12 分段量出来的）
        if let w = sparePanel, let holder = w.contentView {
            ShotCanvas.park(in: holder)
            w.displayIfNeeded()
        }
    }

    /// 测试用：不框选，直接截主屏幕中间一块进编辑界面
    func testEdit() {
        guard !busy, let sc = NSScreen.main else { return }
        busy = true
        capture(NSRect(x: sc.frame.midX - 250, y: sc.frame.midY - 150, width: 500, height: 300), window: nil, on: sc)
    }

    /// 测试用：像点一下截窗口那样截一个窗口进编辑界面。owner 空着 = 启动台+ 自己最前面的（设置、向导）；
    /// 给名字 = 那个程序最前面的窗口（Finder、System Settings；菜单栏是 Window Server）
    func testEditWindow(_ owner: String = "") {
        guard !busy, let sc = NSScreen.main,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let w = list.first(where: {
                  let mine = owner.isEmpty ? ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() : ($0[kCGWindowOwnerName as String] as? String) == owner
                  return mine && (($0[kCGWindowLayer as String] as? Int) ?? 99) <= 24
              }),
              let id = w[kCGWindowNumber as String] as? CGWindowID, let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return }
        let top = (NSScreen.screens.first ?? AnyScreen.get).frame.maxY
        let r = NSRect(x: b["X"] ?? 0, y: top - (b["Y"] ?? 0) - (b["Height"] ?? 0), width: b["Width"] ?? 0, height: b["Height"] ?? 0)
        busy = true
        capture(r, window: id, on: sc)
    }
    /// 测试用：把正在编辑的那张截图原样存成 PNG（不拷贝、不收编辑界面）
    func testDump(_ path: String) {
        guard let c = canvas else { return }
        let rep = NSBitmapImageRep(cgImage: c.image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// 测试用：把正在编辑的截图在指针那儿放大到 z 倍
    func testZoom(_ z: CGFloat) {
        guard let c = canvas, let w = panel else { return }
        c.setZoom(z, at: c.convert(w.mouseLocationOutsideOfEventStream, from: nil))
    }

    /// 原地打开编辑：整块屏幕盖一层暗色，截下来的那块摆在原来的位置上（下面要留出按钮，太大缩小一点、太小放大一点），在上面画。画的时候鼠标键盘也包着（程序坞、菜单栏不会弹出来）
    private func edit(_ image: CGImage, rect: NSRect, isWindow: Bool, screen: NSScreen) {
        let t00 = CACurrentMediaTime()
        let w = sparePanel?.frame == screen.frame ? sparePanel! : Self.makePanel(screen)   // 用提前建好的窗口（换了屏幕才现建）
        sparePanel = nil
        let local = rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let vis = screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let e0 = CACurrentMediaTime()
        let c = ShotCanvas(frame: NSRect(origin: .zero, size: screen.frame.size), image: image, shot: local, visible: vis, isWindow: isWindow)
        c.onFinish = { [weak self] a in self?.finish(a) }
        if let holder = w.contentView {   // 画布放进垫的那层，按钮在同一个窗口里挪到画布上（不出窗口，不用重搭）
            c.frame = holder.bounds
            c.autoresizingMask = [.width, .height]
            holder.addSubview(c, positioned: .below, relativeTo: nil)
        } else {
            w.contentView = c
        }
        c.adoptBar()
        let e1 = CACurrentMediaTime()
        w.setFrame(screen.frame, display: true)
        let e2 = CACurrentMediaTime()
        panel = w
        canvas = c
        InputGrab.begin()
        let e3 = CACurrentMediaTime()
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(c)
        NSCursor.crosshair.set()
        let e4 = CACurrentMediaTime()
        func ms(_ a: Double, _ b: Double) -> Int { Int((b - a) * 1000) }
        Self.editNote = "建窗口 \(ms(t00, e0))、建画布 \(ms(e0, e1))（\(Self.canvasNote)）、画第一遍 \(ms(e1, e2))、包鼠标键盘 \(ms(e2, e3))、摆上来 \(ms(e3, e4))"
    }

    /// 收起编辑界面，按点的是什么去做：拷贝并存好 / 置顶 / 问 AI / 取消
    private func finish(_ a: ShotCanvas.Action) {
        guard let panel, let canvas else { return }
        let onScreen = canvas.shot.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)            // 截的那块原来在哪
        // 置顶：钉的那张先摆上来（在编辑界面下面一层），编辑界面再收，中间不空一下；
        // 别的先收编辑界面再出图：点了马上就没，不等出图（整屏的图要几十毫秒）
        if case .pin = a, let out = canvas.render() { ShotPin.show(out, frame: onScreen) }
        panel.orderOut(nil)
        panel.close()
        self.panel = nil
        self.canvas = nil
        busy = false
        InputGrab.end()
        NSCursor.arrow.set()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.prewarm() }   // 给下一次备好
        switch a {
        case .copy, .ask: break
        case .pin, .cancel: return
        }
        guard let out = canvas.render() else { return }
        let scale = CGFloat(out.width) / canvas.shot.width   // 一个点几个像素（按截下来时的大小算）
        if case .copy = a { Self.copyAndSave(out, scale: scale) }
        else if let png = Self.png(ShotCanvas.eight(out), dpi: 72 * scale) { AskAI.shared.ask(png: png) }
    }

    /// 拷贝到剪贴板（PNG + TIFF），存一份进「下载」里的「截图」文件夹；不弹提示（2026-12-12 我定的：截图不是什么新功能，用不着提醒）
    static func copyAndSave(_ out: CGImage, scale: CGFloat) {
        // 编码、写文件放后台（整屏的大图要零点几秒），好了回主线程放剪贴板
        let stamp = NSPasteboard.general.changeCount   // 这零点几秒里人又拷了别的：截图只存文件，不盖掉刚拷的
        DispatchQueue.global(qos: .userInitiated).async {
            let png = png(out, dpi: 72 * scale)
            let tiff = NSBitmapImageRep(cgImage: out).tiffRepresentation(using: .lzw, factor: 0)
            if let png {
                do { _ = try saveToDownloads(png) } catch { Store.log("截图：存进「下载」里的「截图」文件夹失败 \(error.localizedDescription)") }
            }
            DispatchQueue.main.async {
                guard let png else { Store.log("截图：生成图片失败"); return }
                let pb = NSPasteboard.general
                guard pb.changeCount == stamp else { Store.log("截图：出图时剪贴板换了内容，没有放进剪贴板（文件照存）"); return }
                pb.clearContents()
                let item = NSPasteboardItem()
                item.setData(png, forType: .png)
                if let tiff { item.setData(tiff, forType: .tiff) }
                pb.writeObjects([item])
            }
        }
    }

    static func png(_ img: CGImage, dpi: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        // 记上分辨率：预览、网页里按实际大小显示（视网膜屏截的不会大一倍）
        CGImageDestinationAddImage(dst, img, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? data as Data : nil
    }

    /// 快门声：系统截屏用的同一个声音，当成界面音效放（和系统截屏一样，跟着「播放用户界面音效」开关、提醒音量）。
    /// 放声音不在主线程上：第一次放要先连上声音服务，在主线程上一等就是零点几秒，刚装好时能卡好几秒（2026-12-12 抓到的），截好的图迟迟出不来
    enum Shutter {
        private static let queue = DispatchQueue(label: "启动台+ 快门声", qos: .userInitiated)
        private static var id: SystemSoundID = 0
        /// 打开截图功能时先在后台连好，按下去马上响
        static func prepare() { queue.async { load() } }
        static func play() { queue.async { load(); if id != 0 { AudioServicesPlaySystemSound(id) } } }
        private static func load() {
            guard id == 0 else { return }
            let url = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif")
            if AudioServicesCreateSystemSoundID(url as CFURL, &id) != noErr { id = 0 }
        }
    }

    /// 「下载」里放截图的文件夹名（跟着系统语言）
    static var folderName: String { L("截图", "Screenshots", "Capturas de pantalla", "لقطات الشاشة") }

    /// 存进「下载」里的「截图」文件夹（没有就建，不直接堆在「下载」里，2026-12-12 我定的）：截图 2026-12-11 22.05.33.png（同名的后面加 2、3……）
    static func saveToDownloads(_ png: Data) throws -> URL {
        let downloads = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = downloads.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = L("截图", "Screenshot", "Captura", "لقطة شاشة") + " " + f.string(from: Date())
        var url = dir.appendingPathComponent(base + ".png")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) \(n).png")
            n += 1
        }
        try png.write(to: url)
        return url
    }
}

final class ShotPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// MARK: - 编辑界面

/// 画好的一笔：描边的图形（箭头是填色的一整块，带着画的时候的颜色），或者一片马赛克（格子拼成的形状）
private struct ShotMark {
    enum Kind { case stroke(CGPath, Bool, CGColor), mosaic(CGPath) }
    let kind: Kind
    let layer: CALayer
}

/// 画笔颜色：只有红、绿、蓝三种，比系统色淡一点、不那么扎眼（2026-12-12 我定的），点颜色按钮轮着换，记住上次用的
enum ShotInk {
    private static let rgb: [(CGFloat, CGFloat, CGFloat)] = [(0.90, 0.27, 0.25), (0.22, 0.66, 0.34), (0.20, 0.47, 0.87)]
    static var index: Int {
        get { min(max(UserDefaults.standard.integer(forKey: "shot.ink"), 0), rgb.count - 1) }
        set { UserDefaults.standard.set(newValue % rgb.count, forKey: "shot.ink") }
    }
    static func color(_ i: Int) -> CGColor { let c = rgb[i % rgb.count]; return CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1) }
}

/// 按钮：横着一排放在截图右下角下面、右边和截图右边对齐，从右往左是 ✓ 完成、换颜色（圆点就是现在的颜色，点一下换下一种）、置顶、
/// 问 AI（「问 ✦ AI」横着写，开了问 AI 才有）；都是系统透明玻璃（✓ 也不用蓝色，2026-12-12 我定的）。
/// 从左往右 ⌘1～⌘4；鼠标停在上面才在旁边标名字和快捷键（ShotTip，平时不显示）。
/// 方向键选中的那个（focus：0 ✓、1 颜色、2 置顶、3 问 AI）玻璃亮一点、描一圈白边
struct ShotBar: View {
    let pin: () -> Void
    let ask: (() -> Void)?
    let color: () -> Void
    let done: () -> Void
    var ink = ShotInk.index
    var focus: Int? = nil
    static let size: CGFloat = 40, gap: CGFloat = 8

    /// 这一排占多大（只跟开没开问 AI 有关：量一次记住，开编辑界面时不用每次多搭两遍界面）
    private static var sizes: [Bool: NSSize] = [:]
    static func measure(ask: Bool) -> NSSize {
        if let s = sizes[ask] { return s }
        let s = NSHostingView(rootView: ShotBar(pin: {}, ask: ask ? {} : nil, color: {}, done: {})).fittingSize
        sizes[ask] = s
        return s
    }

    var body: some View {
        GlassEffectContainer(spacing: Self.gap) {
            HStack(spacing: Self.gap) {
                if let ask {
                    Button(action: ask) {
                        HStack(spacing: 4) {
                            Text(L("问", "Ask", "Pregunta", "اسأل")).font(.system(size: 13, weight: .semibold)).fixedSize()
                            Image(systemName: "sparkles").font(.system(size: 15, weight: .semibold))
                            Text(L("AI", "AI", "IA", "الذكاء")).font(.system(size: 13, weight: .semibold)).fixedSize()
                        }
                        .padding(.horizontal, 14)
                        .frame(minWidth: Self.size, minHeight: Self.size)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(glass(3), in: Capsule(style: .continuous))
                    .overlay { ring(3, Capsule(style: .continuous)) }
                }
                icon("pin", 2, pin)
                Button(action: color) {
                    Circle()
                        .fill(Color(cgColor: ShotInk.color(ink)))
                        .overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5) }
                        .frame(width: 18, height: 18)
                        .animation(.easeOut(duration: 0.15), value: ink)
                        .frame(width: Self.size, height: Self.size)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(glass(1), in: Circle())
                .overlay { ring(1, Circle()) }
                icon("checkmark", 0, done)
            }
        }
        .padding(2)
        .fixedSize()
    }

    private func glass(_ i: Int) -> Glass { focus == i ? Glass.regular.tint(.white.opacity(0.28)).interactive() : Glass.regular.interactive() }
    @ViewBuilder private func ring<S: InsettableShape>(_ i: Int, _ shape: S) -> some View {
        if focus == i { shape.strokeBorder(.white.opacity(0.9), lineWidth: 1.5).allowsHitTesting(false) }
    }

    private func icon(_ name: String, _ i: Int, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: i == 0 ? 17 : 15, weight: i == 0 ? .bold : .semibold))
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(glass(i), in: Circle())
        .overlay { ring(i, Circle()) }
    }

    /// 第 i 个按钮（0 ✓、1 颜色、2 置顶、3 问 AI）在这一排里占哪一段（从左边量，含左右各半个间隔）；w：这一排多宽
    static func span(_ i: Int, width w: CGFloat) -> ClosedRange<CGFloat> {
        let right = w - 2 - CGFloat(min(i, 3)) * (size + gap)   // 外面一圈留了 2
        let left = i == 3 ? 2 : right - size
        return (left - gap / 2)...(right + gap / 2)
    }

    /// 第 i 个按钮叫什么、快捷键（从左往右 ⌘1～⌘4）
    static func name(_ i: Int) -> (String, String) {
        switch i {
        case 3: return (L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي"), "⌘1")
        case 2: return (L("置顶", "Pin", "Fijar", "تثبيت"), "⌘2")
        case 1: return (L("换颜色", "Color", "Color", "اللون"), "⌘3")
        default: return (L("完成", "Done", "Listo", "تم"), "⌘4")
        }
    }
}

/// 鼠标停在截图下面的按钮上（或用方向键选中）时，旁边小字标名字和快捷键，平时不显示（2026-12-12 我定的）
struct ShotTip: View {
    var i = 0
    var body: some View {
        let (name, key) = ShotBar.name(i)
        HStack(spacing: 6) {
            Text(name)
            Text(key).foregroundStyle(.secondary).environment(\.layoutDirection, .leftToRight)
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: Capsule())
        .padding(2)
        .fixedSize()
    }
}

/// 头几次用时，截图下面两行怎么用的提示（系统玻璃）
struct ShotHint: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L("往右下拖画框，往别的方向拖是箭头 · 双指画箭头、画圈，来回搓打码",
                   "Drag down-right for a box, any other way for an arrow · Two fingers draw arrows and circles, scrub to pixelate",
                   "Arrastra hacia abajo a la derecha para un recuadro y en otra dirección para una flecha · Con dos dedos, flechas y círculos; frota para pixelar",
                   "اسحب لأسفل اليمين لمربع، وبأي اتجاه آخر لسهم · بإصبعين ارسم الأسهم والدوائر، وافرك للتمويه"))
            Text(L("回车或双击：拷贝并存进「截图」文件夹 · ⌘Z 撤回 · ⇧⌘Z 重做 · Esc 取消",
                   "Return or double-click copies and saves to Screenshots · ⌘Z undo · ⇧⌘Z redo · Esc cancel",
                   "Retorno o doble clic copia y guarda en Capturas de pantalla · ⌘Z deshacer · ⇧⌘Z rehacer · Esc cancelar",
                   "رجوع أو نقر مزدوج للنسخ والحفظ في «لقطات الشاشة» · \u{2066}⌘Z\u{2069} تراجع · \u{2066}⇧⌘Z\u{2069} إعادة · \u{2066}Esc\u{2069} إلغاء"))
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(2)
        .fixedSize()
    }
}

final class ShotCanvas: NSView {
    enum Action { case cancel, copy, pin, ask }
    var onFinish: ((Action) -> Void)?
    let image: CGImage
    let shot: NSRect                 // 截的是屏幕上哪一块（这块屏幕里的坐标；置顶钉回这里）
    let imageRect: NSRect            // 编辑时截图摆在哪、多大（下面要留出按钮，可能缩小、放大、挪一点）
    private let visible: NSRect      // 屏幕上去掉菜单栏、程序坞的那块（摆工具条用）
    private let lw: CGFloat          // 线多粗
    private var red = ShotInk.color(ShotInk.index)   // 现在画的颜色（红、绿、蓝，点颜色按钮换）
    private let marksLayer = CALayer()
    private let inkLayer = CAShapeLayer()
    private let stage = CALayer()        // 截图、画的东西都在这层里：双指轻点两下放大时整层一起放大
    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero
    private var liveMosaic: CALayer?
    private var marks: [ShotMark] = []
    private var undone: [ShotMark] = []
    private var points: [CGPoint] = []   // 正在画的这一笔（没放大时这块屏幕里的坐标）
    private enum Source { case pointer, fingers }   // 单点（鼠标、触控板按下去、触摸屏单指）/ 双指
    /// 单点画的时候关掉系统的鼠标事件合并（默认会把来不及处理的几下并成一下）：点密，画得快的圈、弯箭头才圆，来回搓才认得准。画完马上开回去
    private var source: Source? { didSet { NSEvent.isMouseCoalescingEnabled = source != .pointer } }
    private var mosaicOn = false
    private var scrub = ShotShape.Scrub()   // 单点拖的这一笔最近搓得快不快
    private var boxedTo = 0                 // 到第几个点为止还是框：推拉框的来回不算打码，只看后面的
    private var box: CGRect?                // 现在是框的话，框多大（对齐到屏幕像素）
    private var boxLeft = false             // 刚才是框、现在偏出去了
    private var boxSince: CFTimeInterval = 0
    private var lastInk: CFTimeInterval = 0
    private var inkDue = false
    private var pen = CGPoint.zero       // 双指画的笔尖（没顺过的）
    private var drawn = CGPoint.zero     // 顺过的笔尖（画出来的）
    private var lastT: TimeInterval = 0
    private var direct = false           // 触摸屏、远程控制：手指在哪笔在哪，不加速
    private let pace: CGFloat            // 触控板双指画的快慢（截图小就慢一点，见 init）
    private var lastCheck: CFTimeInterval = 0
    private var lastMosaic: CFTimeInterval = 0
    private var hold: DispatchWorkItem?
    private let cols: Int, rows: Int     // 马赛克格子
    private lazy var tiny: CGImage? = Self.pixelate(image, cols: cols, rows: rows)
    private var bar: NSHostingView<ShotBar>!
    private var hint: NSHostingView<ShotHint>?
    private var tip: NSHostingView<ShotTip>?   // 按钮的名字和快捷键：鼠标停在按钮上才出
    private var tipFor: Int?
    private var tipWait: Timer?
    private var area: NSTrackingArea?

    init(frame: NSRect, image: CGImage, shot: NSRect, visible: NSRect, isWindow: Bool) {
        let i0 = CACurrentMediaTime()
        self.image = image
        self.shot = shot
        let askOn = AppSettings.shared.data.askOn
        // 能放的地方 = 整块屏幕（编辑界面盖在菜单栏、程序坞上面），只在底下留一条边
        let imageRect = Self.layout(shot, room: NSRect(x: 0, y: 6, width: frame.width, height: frame.height - 6), bar: ShotBar.measure(ask: askOn))
        self.imageRect = imageRect
        self.visible = visible
        let short = min(imageRect.width, imageRect.height)
        lw = (min(4, max(2.5, short / 120)) * 2).rounded() / 2   // 细一点（2.5～4 点）
        // 触控板双指画的快慢跟着截图大小走：长边 1000 点以上不放慢；小了乘 √(长边÷1000)（360 点 0.6 倍、200 点 0.45 倍），最慢 0.3 倍。
        // 用开方：图小一半，划过整张要的手指路程只少三成，小图上手指一动笔不会冲出去，也不会慢得拖不动；大小连着变，不会到哪个尺寸突然变快变慢
        pace = min(1, max(0.3, (max(imageRect.width, imageRect.height) / 1000).squareRoot()))
        let cell = min(14, max(7, short / 24))
        cols = max(1, Int((imageRect.width / cell).rounded(.up)))
        rows = max(1, Int((imageRect.height / cell).rounded(.up)))
        let i1 = CACurrentMediaTime()
        super.init(frame: frame)
        wantsLayer = true
        allowedTouchTypes = [.indirect, .direct]   // 手指本身也要（触控板、触摸屏）：认双指轻点两下
        let root = layer!
        let i2 = CACurrentMediaTime()
        let dim = CALayer()
        dim.frame = bounds
        dim.backgroundColor = CGColor(gray: 0, alpha: 0.4)
        root.addSublayer(dim)
        stage.anchorPoint = .zero
        stage.bounds = bounds
        stage.position = .zero
        root.addSublayer(stage)
        if !isWindow {   // 截的窗口自己有边（圆角外面是透明的），不再描边
            let border = CALayer()
            border.frame = imageRect.insetBy(dx: -1, dy: -1)
            border.borderWidth = 1
            border.borderColor = CGColor(gray: 1, alpha: 0.55)
            stage.addSublayer(border)
        }
        let pic = CALayer()
        pic.frame = imageRect
        pic.contents = image
        pic.contentsGravity = .resize
        stage.addSublayer(pic)
        marksLayer.frame = imageRect
        marksLayer.masksToBounds = true
        stage.addSublayer(marksLayer)
        inkLayer.frame = bounds
        inkLayer.strokeColor = red
        inkLayer.fillColor = nil
        inkLayer.lineWidth = lw
        inkLayer.lineCap = .round
        inkLayer.lineJoin = .round
        stage.addSublayer(inkLayer)

        let i3 = CACurrentMediaTime()
        // 头 3 次用时，截图下面带两行提示（2026-12-11 改了画法，重新数）
        let seen = UserDefaults.standard.integer(forKey: "shot.hint2")
        UserDefaults.standard.set(seen + 1, forKey: "shot.hint2")
        if seen < 3 {
            let h = NSHostingView(rootView: ShotHint())
            addSubview(h)
            hint = h
        }
        // 那排按钮用提前建好的（现建要几十到几百毫秒，松手后会顿一下）；没有备着的才现建
        let i4 = CACurrentMediaTime()
        let had = Self.spare?.ask == askOn
        if Self.spare?.ask != askOn { Self.spare = nil; Self.prewarm() }
        let s = Self.spare!
        Self.spare = nil
        s.relay.canvas = self
        bar = s.bar
        let i5 = CACurrentMediaTime()
        let i6 = CACurrentMediaTime()
        let i7 = CACurrentMediaTime()
        func ms(_ a: Double, _ b: Double) -> Int { Int((b - a) * 1000) }
        Shot.canvasNote = "算位置 \(ms(i0, i1))、建视图 \(ms(i1, i2))、图层 \(ms(i2, i3))、提示 \(ms(i3, i4))、按钮\(had ? "备好的" : "现建") \(ms(i4, i5))、放按钮 \(ms(i5, i6))、摆按钮 \(ms(i6, i7))"
    }

    /// 画布进了窗口以后，把那排按钮接过来摆好
    func adoptBar() {
        addSubview(bar)
        placeBar()
    }
    /// 备着的那排按钮先放进备用窗口里（搭好等着）
    static func park(in holder: NSView) {
        prewarm()
        guard let b = spare?.bar, b.superview !== holder else { return }
        b.setFrameOrigin(.zero)
        holder.addSubview(b)
    }

    /// 那排按钮点了找谁：按钮先建好，画布后到
    private final class Relay { weak var canvas: ShotCanvas? }
    private static var spare: (bar: NSHostingView<ShotBar>, relay: Relay, ask: Bool)?
    /// 提前把那排按钮建好备着（启动后、每次截完、开始框选时各补一次）：松手就能直接摆上来
    static func prewarm() {
        let askOn = AppSettings.shared.data.askOn
        if let s = spare, s.ask == askOn { return }
        let relay = Relay()
        let b = NSHostingView(rootView: ShotBar(pin: { relay.canvas?.finishNow(.pin) },
                                                ask: askOn ? { relay.canvas?.finishNow(.ask) } : nil,
                                                color: { relay.canvas?.nextColor() },
                                                done: { relay.canvas?.finishNow(.copy) }))
        b.sizingOptions = []
        b.frame = NSRect(origin: .zero, size: ShotBar.measure(ask: askOn))
        b.layoutSubtreeIfNeeded()
        spare = (b, relay, askOn)
    }

    required init?(coder: NSCoder) { fatalError() }

    static let barGap: CGFloat = 10

    /// 截图在编辑时摆多大、摆哪：按钮一律放在截图右下角下面（框完手正好停在右下角，鼠标、触控板、触摸屏都顺手；放图里会挡内容，2026-12-12 我定的）。
    /// 截得大、下面放不下按钮：截图缩小一点；只是贴着屏幕底边：往上挪一点；截得很小（不到屏幕的 2.5%）：放大到 1.5 倍好画；别的都原样大小。
    /// 尽量还在原来那个位置（中心对着原来的中心）
    static func layout(_ r: NSRect, room: NSRect, bar: NSSize) -> NSRect {
        guard r.width >= 1, r.height >= 1 else { return r }
        let below = barGap + bar.height
        let maxW = room.width, maxH = room.height - below
        // 不随便缩放（2026-12-12 我定的）：下面放得下那排按钮就原样大小；只有截得很小（不到屏幕的 2.5%）才放大到 1.5 倍好画
        var s: CGFloat = r.width * r.height < 0.025 * room.width * room.height ? 1.5 : 1
        s = min(s, maxW / r.width, maxH / r.height)
        let w = (r.width * s).rounded(), h = (r.height * s).rounded()
        let x = min(max(r.midX - w / 2, room.minX + max(0, bar.width - w)), room.maxX - w)   // 截图比按钮窄时按钮往左伸，也要在屏幕里
        let y = min(max(r.midY - h / 2, room.minY + below), room.maxY - h)
        return NSRect(x: x.rounded(), y: y.rounded(), width: w, height: h)
    }

    /// 按钮放截图右下角下面，右边和截图右边对齐（框完手正好停在右下角）；
    /// 提示放在按钮左边同一行，左边放不下放按钮下面，再不行放截图上面，都不行放进图里左下角
    private func placeBar() {
        let size = ShotBar.measure(ask: bar.rootView.ask != nil)
        // 放大了：按钮不跟着变大，但一直贴着放大后的截图右下角；截图边出了屏幕就停在屏幕边上
        let imageRect = NSRect(x: self.imageRect.minX * zoom + pan.x, y: self.imageRect.minY * zoom + pan.y, width: self.imageRect.width * zoom, height: self.imageRect.height * zoom)
        let bx = min(max(imageRect.maxX - size.width, bounds.minX + 6), bounds.maxX - size.width - 6)
        let by = min(max(imageRect.minY - Self.barGap - size.height, bounds.minY + 6), bounds.maxY - size.height - 6)
        bar.frame = NSRect(x: bx.rounded(), y: by.rounded(), width: size.width, height: size.height)
        guard let hint else { return }
        let hs = hint.fittingSize, gap: CGFloat = 10
        let room = visible.insetBy(dx: 12, dy: 12)
        let x = min(max(imageRect.maxX - hs.width, room.minX), room.maxX - hs.width)
        let spots = [NSRect(x: bar.frame.minX - gap - hs.width, y: bar.frame.midY - hs.height / 2, width: hs.width, height: hs.height),
                     NSRect(x: x, y: bar.frame.minY - gap - hs.height, width: hs.width, height: hs.height),
                     NSRect(x: x, y: imageRect.maxY + gap, width: hs.width, height: hs.height)]
        hint.frame = spots.first { visible.contains($0) }
            ?? NSRect(x: imageRect.minX + 12, y: imageRect.minY + 12, width: hs.width, height: hs.height)
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func finishNow(_ a: Action) {
        DragLock.set(false)
        cancelStroke()
        onFinish?(a)
    }

    // MARK: 单点：按住拖（沿左上到右下的对角线推拉 = 框；往别的方向拖 = 箭头；中间拐了弯 = 弯箭头、圈、打码）

    /// 屏幕上的位置（按钮、指针样子用）
    private func viewPoint(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    /// 画在哪（没放大时和屏幕上的位置一样；放大了要换算回去）
    private func toStage(_ v: CGPoint) -> CGPoint { CGPoint(x: (v.x - pan.x) / zoom, y: (v.y - pan.y) / zoom) }
    private func point(_ e: NSEvent) -> CGPoint { toStage(viewPoint(e)) }

    // MARK: 放大（双指轻点两下：2 倍 / 回原样）：指针 / 手指底下那一点不动；只是看着放大，存下来的图不变。捏合缩放做过，太难用，2026-12-13 我让去掉了

    func setZoom(_ z: CGFloat, at c: CGPoint) {
        let z2 = min(6, max(1, z))
        var o = CGPoint(x: c.x - (c.x - pan.x) * z2 / zoom, y: c.y - (c.y - pan.y) * z2 / zoom)
        // 放大后的截图总盖着它原来那块地方：缩回 1 倍时正好回到原位
        o.x = min(max(o.x, imageRect.maxX * (1 - z2)), imageRect.minX * (1 - z2))
        o.y = min(max(o.y, imageRect.maxY * (1 - z2)), imageRect.minY * (1 - z2))
        zoom = z2
        pan = o
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.setAffineTransform(CGAffineTransform(a: z2, b: 0, c: 0, d: z2, tx: o.x, ty: o.y))
        CATransaction.commit()
        showTip(nil)
        placeBar()
    }
    // MARK: 双指轻点两下（触控板、触摸屏）：放大到 2 倍，再点两下回到原样（和「照片」「预览」一样，2026-12-13 我让加回来的）

    private var lastToggle: TimeInterval = 0
    private func toggleZoom(at p: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastToggle > 0.4, source == nil || source == .fingers else { return }   // 系统的手势和自己认的同时到：只算一次
        lastToggle = now
        if source == .fingers { cancelStroke() }
        dropDot()
        setZoom(zoom > 1.01 ? 1 : 2, at: p)
    }
    /// 系统认出来的「双指轻点两下」（系统设置 → 触控板 →「智能缩放」开着时才有）
    override func smartMagnify(with e: NSEvent) {
        toggleZoom(at: viewPoint(e))
    }

    // MARK: 手指本身（触控板、触摸屏）：自己认双指轻点两下（系统设置里关了「智能缩放」、触摸屏也能用）

    private var seqStart: TimeInterval = 0          // 这一回手指什么时候落下的（0 = 没有手指）
    private var seqMax = 0                          // 这一回最多同时几根
    private var seqMoved = false                    // 有手指挪开了（不是轻点）
    private var seqOrigin: [NSObject: CGPoint] = [:]
    private var seqAnchor = CGPoint.zero            // 这一回落在哪（触摸屏：手指中间；触控板：指针）
    private var lastTap: TimeInterval = 0           // 上一次双指轻点
    private var strokesAtTap = 0

    private func fingerPos(_ t: NSTouch) -> CGPoint {
        if t.type == .direct { return t.location(in: self) }
        return CGPoint(x: t.normalizedPosition.x * t.deviceSize.width, y: t.normalizedPosition.y * t.deviceSize.height)
    }
    private func fingers(_ e: NSEvent) {
        let on = Array(e.touches(matching: .touching, in: self))
        let now = e.timestamp
        guard !on.isEmpty else { fingersLifted(now); return }
        let direct = on[0].type == .direct
        if seqStart == 0 {
            seqStart = now; seqMax = 0; seqMoved = false; seqOrigin = [:]
            if now - lastTap >= 0.5 { strokesAtTap = marks.count }   // 第二下不重记：两下留下的小点一起拿掉
        }
        seqMax = max(seqMax, on.count)
        let pts = on.map(fingerPos)
        for (t, p) in zip(on, pts) {
            guard let k = t.identity as? NSObject else { continue }
            if let o = seqOrigin[k] { if hypot(p.x - o.x, p.y - o.y) > (direct ? 12 : 9) { seqMoved = true } } else { seqOrigin[k] = p }
        }
        let center = CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
        seqAnchor = direct ? center : convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
    }
    private func fingersLifted(_ now: TimeInterval) {
        guard seqStart != 0 else { return }
        let tap = seqMax == 2 && !seqMoved && now - seqStart < 0.35
        seqStart = 0
        guard tap else { lastTap = 0; return }
        if now - lastTap < 0.5 { lastTap = 0; toggleZoom(at: seqAnchor) } else { lastTap = now }
    }
    /// 双指轻点时手指微微一动可能留下一个小点：点完两下放大时把这两下留下的拿掉
    private func dropDot() {
        while marks.count > strokesAtTap, let m = marks.popLast() { m.layer.removeFromSuperlayer() }
    }
    override func touchesBegan(with e: NSEvent) { fingers(e) }
    override func touchesMoved(with e: NSEvent) { fingers(e) }
    override func touchesEnded(with e: NSEvent) { fingers(e) }
    override func touchesCancelled(with e: NSEvent) { fingers(e) }

    override func mouseDown(with e: NSEvent) {
        if e.clickCount >= 2 { finishNow(.copy); return }   // 双击 = 拷贝并存好
        guard source == nil else { return }
        begin(point(e), .pointer)
        scrub.add(points[0], e.timestamp)
    }
    override func mouseDragged(with e: NSEvent) {
        guard source == .pointer else { return }
        add(point(e), at: e.timestamp)
        // 触控板：按下去拖开了，之后手指不抬起来就一直在画（不用一直按着）
        if !DragLock.on, let f = points.first, let l = points.last, hypot(l.x - f.x, l.y - f.y) >= 4 { DragLock.set(true) }
    }
    override func mouseUp(with e: NSEvent) {
        DragLock.set(false)
        guard source == .pointer else { return }
        add(point(e), at: e.timestamp)
        end()
    }
    override func rightMouseDown(with e: NSEvent) {}   // 右键不做事

    // MARK: 双指滑着画：触控板从指针所在的地方起笔（指针跟着笔尖走），触摸屏从手指底下起笔

    override func scrollWheel(with e: NSEvent) {
        guard TwoFinger.isSwipe(e) else { return }
        if e.phase.contains(.began) {
            guard source == nil else { return }
            pen = viewPoint(e)   // 触控板：指针所在的地方；触摸屏：手指按下的地方
            drawn = pen
            lastT = e.timestamp
            direct = TwoFinger.isDirect(e)
            begin(toStage(pen), .fingers)
        }
        guard source == .fingers else { return }
        if e.phase.contains(.began) || e.phase.contains(.changed) {
            let (d, v) = TwoFinger.step(e, dt: e.timestamp - lastT)   // 手指往哪动笔就往哪走（触控板加一点速）
            lastT = e.timestamp
            let s = direct ? 1 : pace   // 截图小了放慢一点（触摸屏、远程控制不放慢）
            pen = CGPoint(x: min(max(pen.x + d.dx * s, bounds.minX), bounds.maxX - 1), y: min(max(pen.y + d.dy * s, bounds.minY), bounds.maxY - 1))
            // 去掉手指的抖动：慢的时候多顺一点，快的时候紧跟
            let k = direct ? 1 : min(1, 0.35 + v / 2400)
            drawn = CGPoint(x: drawn.x + (pen.x - drawn.x) * k, y: drawn.y + (pen.y - drawn.y) * k)
            add(toStage(drawn))
            TwoFinger.warp(pen, in: self)
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            add(toStage(pen))   // 收笔就落在手指停下的地方
            end()
        }
    }

    // MARK: 按钮的名字和快捷键（鼠标停在按钮上、方向键选中时才出，平时不显示）

    /// p 底下是哪个按钮（0 ✓、1 颜色、2 置顶、3 问 AI；不在按钮上是 nil）
    private func button(at p: CGPoint) -> Int? {
        guard bar.frame.contains(p) else { return nil }
        let x = p.x - bar.frame.minX
        return (0..<(bar.rootView.ask == nil ? 3 : 4)).first { ShotBar.span($0, width: bar.frame.width).contains(x) }
    }

    /// 标第 i 个按钮（nil = 收起）。刚停上来等一下再出（只是划过去的不出）；已经在标别的，马上换过去
    private func showTip(_ i: Int?, now: Bool = false) {
        tipWait?.invalidate()
        tipWait = nil
        guard let i else { tip?.isHidden = true; tipFor = nil; return }
        if tipFor == i { return }
        if !now && tipFor == nil {
            let t = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in self?.showTip(i, now: true) }
            RunLoop.main.add(t, forMode: .common)
            tipWait = t
            return
        }
        tipFor = i
        let t = tip ?? NSHostingView(rootView: ShotTip())
        if tip == nil { t.sizingOptions = []; addSubview(t); tip = t }
        t.rootView = ShotTip(i: i)
        let size = t.fittingSize
        let span = ShotBar.span(i, width: bar.frame.width)
        let mid = bar.frame.minX + (span.lowerBound + span.upperBound) / 2
        let room = visible.insetBy(dx: 4, dy: 4)
        let x = min(max(mid - size.width / 2, room.minX), room.maxX - size.width)
        var y = bar.frame.minY - 4 - size.height   // 放按钮下面，下面放不下放上面
        if y < room.minY { y = bar.frame.maxY + 4 }
        t.frame = NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
        t.isHidden = false
    }

    // MARK: 键盘

    override func keyDown(with e: NSEvent) {
        if command(e) { return }
        switch e.keyCode {
        case 53: finishNow(.cancel)                        // Esc
        case 36, 76: press()                               // 回车：按下选中的按钮（没用方向键选过就是 ✓）
        case 49: if focus != nil { press() }               // 空格：用方向键选过了才算
        case 126, 123: moveFocus(1)                        // ↑ ←：往左一个（往问 AI 那边）
        case 125, 124: moveFocus(-1)                       // ↓ →：往右一个（往 ✓ 那边）
        default: break
        }
    }

    /// 方向键选中的按钮（0 ✓、1 颜色、2 置顶、3 问 AI，nil = 还没用方向键）；上下左右都能挪，到头了绕回另一头
    private var focus: Int?
    private func moveFocus(_ d: Int) {
        let n = bar.rootView.ask == nil ? 3 : 4
        focus = ((focus ?? 0) + d + n) % n
        bar.rootView.focus = focus
        showTip(focus, now: true)
    }
    private func press() {
        switch focus {
        case 1: nextColor()
        case 2: finishNow(.pin)
        case 3: finishNow(.ask)
        default: finishNow(.copy)
        }
    }

    /// 换下一种颜色（红 → 绿 → 蓝 → 红），之后画的用新颜色，画好的不变；正在画的那笔也跟着换
    private func nextColor() {
        let i = (ShotInk.index + 1) % 3
        ShotInk.index = i
        red = ShotInk.color(i)
        bar.rootView.ink = i
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inkLayer.strokeColor = red
        if inkLayer.fillColor != nil { inkLayer.fillColor = red }
        CATransaction.commit()
    }
    /// 别的 ⌘ 组合键一律不理：⌘Q 不退出启动台+、⌘, 不开设置，⌘H 也不隐藏（藏起来了鼠标键盘还包着，电脑就像卡住了）
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if command(e) { return true }
        if e.type == .keyDown, e.modifierFlags.contains(.command) { return true }
        return super.performKeyEquivalent(with: e)
    }

    /// ⌘Z 撤回、⇧⌘Z 重做、⌘C / ⌘S 拷贝并存好、⌘W 取消；
    /// ⌘1～⌘4 = 下面从左往右四个按钮：问 AI、置顶、换颜色、完成（2026-12-12 我定的；按键的位置算，换了键盘布局也一样）
    private func command(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard e.type == .keyDown, f.contains(.command) else { return false }
        if f.isDisjoint(with: [.shift, .option, .control]) {
            switch e.keyCode {
            case 18: if bar.rootView.ask != nil { finishNow(.ask) } else { NSSound.beep() }; return true   // ⌘1（没开问 AI 就没有这个按钮）
            case 19: finishNow(.pin); return true
            case 20: nextColor(); return true
            case 21: finishNow(.copy); return true
            default: break
            }
        }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "z": f.contains(.shift) ? redo() : undo()
        case "c", "s": finishNow(.copy)
        case "w": finishNow(.cancel)
        default: return false
        }
        return true
    }

    // MARK: 指针：图上是十字线，工具条上是箭头

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: bounds, options: [.activeAlways, .cursorUpdate, .mouseMoved, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }
    override func cursorUpdate(with event: NSEvent) { cursor(viewPoint(event)) }
    override func mouseMoved(with e: NSEvent) {
        guard source == nil else { return }
        let p = viewPoint(e)
        cursor(p)
        if focus == nil { showTip(button(at: p)) }   // 方向键选着一个时，标的是选中的那个
    }
    private func cursor(_ p: CGPoint) { (bar.frame.contains(p) || hint?.frame.contains(p) == true ? NSCursor.arrow : NSCursor.crosshair).set() }

    // MARK: 画

    private func begin(_ p: CGPoint, _ s: Source) {
        showTip(nil)
        source = s
        points = [p]
        mosaicOn = false
        scrub = ShotShape.Scrub()
        boxedTo = 0
        box = nil
        boxLeft = false
        lastInk = 0
        preview = nil
        lastPreview = 0
        hold?.cancel()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inkLayer.removeAllAnimations()
        inkLayer.path = nil
        inkLayer.fillColor = nil
        inkLayer.opacity = 1
        CATransaction.commit()
    }

    /// t：单点拖时这一下是什么时候的（分得出搓得快不快）
    private func add(_ p: CGPoint, at t: TimeInterval = 0) {
        guard let last = points.last, hypot(p.x - last.x, p.y - last.y) >= 0.7 else { return }
        points.append(p)
        guard source == .pointer else { ink(); armHold(); return }
        scrub.add(p, t)
        // 点全收下，画最快 4 毫秒一次：有的鼠标一秒送 1000 下，每下都画会跟不上手
        let wait = 0.004 - (CACurrentMediaTime() - lastInk)
        if wait <= 0 { ink(); return }
        guard !inkDue else { return }
        inkDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.inkDue = false
            if self.source == .pointer { self.ink() }
        }
    }

    /// 单点拖的这一笔现在是不是框
    private func judge() {
        guard source == .pointer, !mosaicOn else { box = nil; return }
        let now = CACurrentMediaTime(), was = box
        box = ShotShape.box(points, left: boxLeft).map(crisp)
        if box != nil {
            if was == nil { boxSince = now }
            boxLeft = false
            if !scrub.strip { boxedTo = points.count - 1 }
        } else if let was {
            boxLeft = true
            // 已经明显是个框了才变成别的：触控板轻轻「嗒」一下，不用盯着看也知道（起笔那一小段不嗒）
            if now - boxSince > 0.25, hypot(was.width, was.height) >= 80 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
    }

    /// 框线的外边对齐到屏幕像素：横线竖线不发虚
    private func crisp(_ r: CGRect) -> CGRect {
        let s = window?.backingScaleFactor ?? 2, h = lw / 2
        func snap(_ v: CGFloat) -> CGFloat { (v * s).rounded() / s }
        let x0 = snap(r.minX - h) + h, y0 = snap(r.minY - h) + h
        return CGRect(x: x0, y: y0, width: max(0, snap(r.maxX + h) - h - x0), height: max(0, snap(r.maxY + h) - h - y0))
    }

    /// 把正在画的这一笔画出来
    private func ink() {
        judge()
        let now = CACurrentMediaTime()
        lastInk = now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // 来回搓起来了：这一笔改成马赛克，边搓边盖（每 30 毫秒看一次，只看最近这一段，画得再长也不卡）
        if !mosaicOn, points.count > 12, now - lastCheck > 0.03 {
            lastCheck = now
            if box != nil ? scrub.on : ShotShape.isScribble(Array(points[max(boxedTo, points.count - 700)...])) {
                mosaicOn = true
                inkLayer.path = nil
                let m = mosaicLayer()
                marksLayer.addSublayer(m)
                liveMosaic = m
                lastMosaic = 0
            }
        }
        if mosaicOn {
            if now - lastMosaic > 0.95 / Double(Refresh.fps(window?.screen)) {   // 每帧最多算一次（按这块屏的刷新率，120Hz 的屏就是每秒 120 次）
                lastMosaic = now
                (liveMosaic?.mask as? CAShapeLayer)?.path = cells(local(points))
            }
        } else if let r = box {
            // 单点沿着对角线推拉：边拖边显示成框，推到哪就是多大
            inkLayer.fillColor = nil
            inkLayer.path = CGPath(roundedRect: r, cornerWidth: ShotShape.corner(lw, r.width, r.height), cornerHeight: ShotShape.corner(lw, r.width, r.height), transform: nil)
        } else if source == .pointer, let (path, filled) = arrowPreview(now) {
            // 单点往别的方向拖：边拖边显示成箭头
            inkLayer.fillColor = filled ? red : nil
            inkLayer.path = path
        } else {
            inkLayer.fillColor = nil
            inkLayer.path = ShotShape.inkPath(points)
        }
        CATransaction.commit()
    }

    /// 单点拖着的这一笔现在认成箭头的话，箭头的样子（屏幕上的坐标）；每帧最多认一次（按这块屏的刷新率），中间用上一次的
    private var lastPreview: CFTimeInterval = 0
    private var preview: (CGPath, Bool)?
    private func arrowPreview(_ now: CFTimeInterval) -> (CGPath, Bool)? {
        guard now - lastPreview >= 0.95 / Double(Refresh.fps(window?.screen)) else { return preview }
        lastPreview = now
        preview = nil
        let shape = ShotShape.recognize(local(ShotShape.unfold(points, cut: boxedTo)))
        switch shape {
        case .arrow, .curvedArrow:
            var t = CGAffineTransform(translationX: imageRect.minX, y: imageRect.minY)
            if let (path, filled) = shape.path(lineWidth: lw), let moved = path.copy(using: &t) { preview = (moved, filled) }
        default: break
        }
        return preview
    }

    /// 双指画着停住不动 0.45 秒：先把认出来的形状摆出来看看（和 Apple Pencil 在备忘录里画完停一下一样），接着动又变回原样
    private func armHold() {
        hold?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.source == .fingers, !self.mosaicOn, self.points.count > 8,
                  let (path, filled) = ShotShape.recognize(self.local(self.points)).path(lineWidth: self.lw) else { return }
            var t = CGAffineTransform(translationX: self.imageRect.minX, y: self.imageRect.minY)
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            self.inkLayer.fillColor = filled ? self.red : nil
            self.inkLayer.path = path.copy(using: &t)
            CATransaction.commit()
        }
        hold = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: w)
    }

    /// 松手：认出是什么形状，原来那笔淡掉、摆正的形状淡入
    private func end() {
        guard let s = source else { return }
        judge()   // 松手那一下也算上
        let box = self.box?.offsetBy(dx: -imageRect.minX, dy: -imageRect.minY)
        source = nil
        self.box = nil
        hold?.cancel()
        let pts = local(points)
        points = []
        if mosaicOn || (box != nil ? scrub.on : ShotShape.isScribble(Array(pts[min(boxedTo, max(0, pts.count - 1))...]))) {
            let m = liveMosaic ?? mosaicLayer()
            liveMosaic = nil
            let path = cells(pts)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            (m.mask as? CAShapeLayer)?.path = path
            if m.superlayer == nil { marksLayer.addSublayer(m) }
            inkLayer.path = nil
            CATransaction.commit()
            push(ShotMark(kind: .mosaic(path), layer: m))
            return
        }
        var shape = box == nil ? ShotShape.recognize(ShotShape.unfold(pts, cut: boxedTo)) : .none
        if let r = box {
            // 单点拖出来的框：不超出截图；收回到起点那么小就是不要了
            let c = r.intersection(CGRect(origin: .zero, size: imageRect.size).insetBy(dx: lw / 2, dy: lw / 2))
            shape = c.width >= 4 && c.height >= 4 ? .rect(CGPoint(x: c.midX, y: c.midY), c.width, c.height, 0) : .none
        }
        if let (path, filled) = shape.path(lineWidth: lw) {
            let l = strokeLayer(path, filled)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            marksLayer.addSublayer(l)
            CATransaction.commit()
            if s == .pointer {
                // 单点拖的框、箭头拖的时候就是这个样子：松手直接留下，不再描一遍（2026-12-12 我定的：只有双指画、要认形状的才描）
            } else if filled {   // 箭头（一整块填色）：淡入
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = 0
                a.duration = 0.14
                l.add(a, forKey: nil)
            } else {      // 框、圈：像 Mac 开机的「hello」那样一笔描出来
                let a = CABasicAnimation(keyPath: "strokeEnd")
                a.fromValue = 0
                a.duration = 0.3
                a.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
                l.add(a, forKey: nil)
            }
            push(ShotMark(kind: .stroke(path, filled, red), layer: l))
        }
        CATransaction.begin()
        if s == .pointer { CATransaction.setDisableActions(true) } else { CATransaction.setAnimationDuration(0.14) }
        inkLayer.opacity = 0
        CATransaction.commit()
    }

    /// 按了按钮、回车时还在画的那笔不要了
    deinit { NSEvent.isMouseCoalescingEnabled = true }   // 画到一半编辑界面被收掉：合并也要开回去

    private func cancelStroke() {
        source = nil
        hold?.cancel()
        points = []
        liveMosaic?.removeFromSuperlayer()
        liveMosaic = nil
        inkLayer.path = nil
    }

    private func push(_ m: ShotMark) {
        marks.append(m)
        undone = []
    }

    func undo() {
        guard source == nil, let m = marks.popLast() else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)   // 马上没，不淡出
        m.layer.removeFromSuperlayer()
        CATransaction.commit()
        undone.append(m)
    }

    func redo() {
        guard source == nil, let m = undone.popLast() else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)   // 马上回来，不淡入
        marksLayer.addSublayer(m.layer)
        CATransaction.commit()
        marks.append(m)
    }

    private func local(_ p: [CGPoint]) -> [CGPoint] { p.map { CGPoint(x: $0.x - imageRect.minX, y: $0.y - imageRect.minY) } }

    private func cells(_ p: [CGPoint]) -> CGPath {
        let cw = imageRect.width / CGFloat(cols), ch = imageRect.height / CGFloat(rows)
        return ShotShape.mosaicCells(p, size: imageRect.size, cols: cols, rows: rows, radius: max(cw, ch) * 0.6 + lw)
    }

    private func strokeLayer(_ path: CGPath, _ filled: Bool) -> CAShapeLayer {
        let l = CAShapeLayer()
        l.frame = marksLayer.bounds
        l.contentsScale = window?.backingScaleFactor ?? 2
        l.path = path
        l.strokeColor = red
        l.fillColor = filled ? red : nil
        l.lineWidth = filled ? 1 : lw
        l.lineCap = .round
        l.lineJoin = .round
        l.shadowColor = CGColor(gray: 0, alpha: 1)
        l.shadowOpacity = 0.3
        l.shadowRadius = 1.5
        l.shadowOffset = CGSize(width: 0, height: -1)
        return l
    }

    /// 马赛克：整张图缩成一格一个颜色，放大回去不插值（一格一格的色块），用格子形状遮住只露出搓过的地方
    private func mosaicLayer() -> CALayer {
        let m = CALayer()
        m.frame = marksLayer.bounds
        m.contents = tiny
        m.contentsGravity = .resize
        m.magnificationFilter = .nearest
        let mask = CAShapeLayer()
        mask.frame = m.bounds
        m.mask = mask
        return m
    }

    /// 缩小时一次缩一半（每次正好四个点取平均），最后一步缩到格子数：每格是那一块的平均色
    private static func pixelate(_ img: CGImage, cols: Int, rows: Int) -> CGImage? {
        var cur = img
        while cur.width / 2 >= cols * 2, cur.height / 2 >= rows * 2, let half = scaled(cur, cur.width / 2, cur.height / 2) { cur = half }
        return scaled(cur, cols, rows)
    }

    /// 给问 AI 用：压成 8 位的（AI 看图用不上 16 位，文件小一半多）
    static func eight(_ img: CGImage) -> CGImage { img.bitsPerComponent > 8 ? scaled(img, img.width, img.height) ?? img : img }

    fileprivate static func scaled(_ img: CGImage, _ w: Int, _ h: Int) -> CGImage? {
        let cs = img.colorSpace.flatMap { $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    // MARK: 出图

    /// 按截图原来的分辨率画：截图 + 一笔一笔按顺序叠上去（和屏幕上看到的一样）；strokes = false 时只叠马赛克（认字用）
    func render(strokes: Bool = true) -> CGImage? {
        let w = image.width, h = image.height
        let cs = image.colorSpace.flatMap { $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        // 10 位取的图：在 16 位的画布上叠（画的线也跟着是 16 位），不压成 8 位
        let deep = image.bitsPerComponent > 8
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: deep ? 16 : 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: deep ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
                                                   : CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard !marks.isEmpty else { return ctx.makeImage() }
        let s = CGFloat(w) / imageRect.width
        ctx.scaleBy(x: s, y: s)
        for m in marks {
            ctx.saveGState()
            switch m.kind {
            case .mosaic(let cells):
                guard let tiny else { break }
                ctx.addPath(cells)
                ctx.clip()
                ctx.interpolationQuality = .none
                ctx.draw(tiny, in: CGRect(origin: .zero, size: imageRect.size))
            case .stroke(let path, let filled, let color):
                guard strokes else { break }
                ctx.setShadow(offset: CGSize(width: 0, height: -1 * s), blur: 3 * s, color: CGColor(gray: 0, alpha: 0.3))
                ctx.setStrokeColor(color)
                ctx.setFillColor(color)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.setLineWidth(filled ? 1 : lw)
                ctx.addPath(path)
                ctx.drawPath(using: filled ? .fillStroke : .stroke)
            }
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }
}

// MARK: - 置顶：画好的图钉在屏幕上（原来的位置），浮在所有窗口上面

/// 拖着挪；双指捏合放大缩小；鼠标放上去左上角出关闭按钮；双击、Esc、⌘W 关掉；⌘C 拷贝；右键菜单：拷贝、存进「下载」里的「截图」、问 AI、关掉
final class ShotPin: NSObject {
    private static var all: [ShotPin] = []
    fileprivate let panel: PinPanel
    private let image: CGImage
    private let base: NSSize   // 钉上时的大小（放大缩小按它算）

    static func show(_ img: CGImage, frame: NSRect) {
        let p = ShotPin(img, frame: frame)
        all.append(p)
        p.panel.orderFrontRegardless()
        p.panel.makeKey()
        DispatchQueue.main.async { p.panel.invalidateShadow() }
    }

    private init(_ img: CGImage, frame: NSRect) {
        image = img
        base = frame.size
        let w = PinPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.animationBehavior = .none   // 钉上、关掉都不要系统的缩放、淡出
        panel = w
        super.init()
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.level = .floating
        w.collectionBehavior = [.fullScreenAuxiliary]
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.hidesOnDeactivate = false
        let v = PinView(frame: NSRect(origin: .zero, size: frame.size), image: img, owner: self)
        w.contentView = v
        w.setFrame(frame, display: true)
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
        Self.all.removeAll { $0 === self }
    }

    func copy() {
        guard let png = Shot.png(image, dpi: 72 * CGFloat(image.width) / base.width) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = NSBitmapImageRep(cgImage: image).tiffRepresentation(using: .lzw, factor: 0) { item.setData(tiff, forType: .tiff) }
        pb.writeObjects([item])
    }

    func save() {
        Shot.copyAndSave(image, scale: CGFloat(image.width) / base.width)
    }

    func ask() {
        guard let png = Shot.png(ShotCanvas.eight(image), dpi: 72 * CGFloat(image.width) / base.width) else { return }
        AskAI.shared.ask(png: png)
    }

    /// 双指捏合：以中心放大缩小（原来大小的 0.25～4 倍）
    func zoom(_ by: CGFloat) {
        var f = panel.frame
        let k = max(0.25, min(4, f.width * (1 + by) / base.width))
        let size = NSSize(width: base.width * k, height: base.height * k)
        f = NSRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2, width: size.width, height: size.height)
        panel.setFrame(f, display: true)
        panel.invalidateShadow()
    }
}

fileprivate final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class PinView: NSView {
    private weak var owner: ShotPin?
    private var closeButton: NSHostingView<PinClose>!
    private var area: NSTrackingArea?

    init(frame: NSRect, image: CGImage, owner: ShotPin) {
        self.owner = owner
        super.init(frame: frame)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = CGColor(gray: 0.5, alpha: 0.35)
        closeButton = NSHostingView(rootView: PinClose { [weak owner] in owner?.close() })
        let s = closeButton.fittingSize
        closeButton.frame = NSRect(x: 8, y: frame.height - 8 - s.height, width: s.width, height: s.height)
        closeButton.autoresizingMask = [.maxXMargin, .minYMargin]
        closeButton.alphaValue = 0
        addSubview(closeButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) { NSAnimationContext.runAnimationGroup { $0.duration = 0.15; closeButton.animator().alphaValue = 1 } }
    override func mouseExited(with event: NSEvent) { NSAnimationContext.runAnimationGroup { $0.duration = 0.2; closeButton.animator().alphaValue = 0 } }

    override func mouseDown(with e: NSEvent) {
        if e.clickCount >= 2 { owner?.close(); return }
        window?.makeKey()
        window?.performDrag(with: e)
    }
    override func magnify(with e: NSEvent) { owner?.zoom(e.magnification) }

    override func rightMouseDown(with e: NSEvent) {
        let m = NSMenu()
        m.addItem(item(L("拷贝", "Copy", "Copiar", "نسخ"), "c") { $0.copy() })
        m.addItem(item(L("存进「下载」里的「截图」", "Save to Downloads › Screenshots", "Guardar en Descargas › Capturas de pantalla", "حفظ في التنزيلات › لقطات الشاشة"), "") { $0.save() })
        if AppSettings.shared.data.askOn { m.addItem(item(L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي"), "") { $0.ask() }) }
        m.addItem(.separator())
        m.addItem(item(L("关掉", "Close", "Cerrar", "إغلاق"), "w") { $0.close() })
        NSMenu.popUpContextMenu(m, with: e, for: self)
    }

    private func item(_ title: String, _ key: String, _ act: @escaping (ShotPin) -> Void) -> NSMenuItem {
        let it = PinMenuItem(title: title, action: #selector(PinMenuItem.fire), keyEquivalent: key)
        it.target = it
        it.run = { [weak owner] in if let owner { act(owner) } }
        return it
    }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { owner?.close() } else { super.keyDown(with: e) }
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard e.type == .keyDown, f == .command else { return super.performKeyEquivalent(with: e) }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "c": owner?.copy(); return true
        case "w": owner?.close(); return true
        default: return super.performKeyEquivalent(with: e)
        }
    }
}

private final class PinMenuItem: NSMenuItem {
    var run: (() -> Void)?
    @objc func fire() { run?() }
}

private struct PinClose: View {
    let close: () -> Void
    var body: some View {
        Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 14, height: 14) }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.small)
            .help(L("关掉（双击图也能关）", "Close (or double-click)", "Cerrar (o doble clic)", "إغلاق (أو نقر مزدوج)"))
            .fixedSize()
            .padding(2)
    }
}
