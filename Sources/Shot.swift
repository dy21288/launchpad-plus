// 截图（默认 ⇧⌘4，代替系统的「截取所选部分」）：框一块屏幕（或点一下截一个窗口），截下来原地出编辑界面，直接在图上画——
// 单点拖（鼠标、触控板按下去拖、触摸屏单指）：沿左上到右下的对角线拖 = 圆角框（推回来就缩小），往别的方向拖 = 箭头，中间拐了弯就认弯箭头、圈、打码；双指滑（触控板、触摸屏）画箭头、画圈，来回搓打马赛克。
// 指针在哪直接打字，字就从哪开始写（点一下也能放光标），底下垫一整块系统玻璃（浅色底垫浅色玻璃配深色字，别的垫 Siri AI 深色玻璃配白字），碰到截图右边自动换行，停下自动写完；画笔和字的颜色截好时自动挑（默认红，图里红的多就换蓝或绿）。
// 截图右下角下面横着一排按钮（框完手正好停在右下角），从左往右：问 AI、置顶、✓ 完成（拷贝并存一份进「下载」里的「截图」文件夹，回车、双击、⌘C 也一样），⌘1～⌘3 依次按它们；鼠标停在按钮上才显示名字和快捷键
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
        a.informativeText = L("在系统设置里打开「启动台+」的开关，再按一次快捷键就能截。",
                              "Turn on Launchpad+ in System Settings, then press the shortcut again.",
                              "Activa Launchpad+ en Ajustes del Sistema y vuelve a pulsar el atajo.",
                              "شغّل \u{2066}Launchpad+\u{2069} في إعدادات النظام ثم اضغط الاختصار مجددًا.")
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
    func testEdit(_ w: CGFloat = 500, _ h: CGFloat = 300) {
        guard !busy, let sc = NSScreen.main else { return }
        busy = true
        capture(NSRect(x: sc.frame.midX - w / 2, y: sc.frame.midY - h / 2, width: w, height: h), window: nil, on: sc)
    }

    /// 测试用：像一个字一个字打那样把 s 打进去（中文也行，不走输入法）；指针在哪从哪写，规则和按键一样
    func testType(_ s: String) { canvas?.testType(s) }
    /// 测试用：之后打的字不看底色，一律垫这种（量玻璃用）。浅 = 整块浅色玻璃 + 深色字，深 = 整块 Siri 深色玻璃 + 白字，抬 = 整块浅色玻璃 + 白字，
    /// 压 = 整块浅色玻璃上盖 14% 深色玻璃 + 深色字；别的 = 恢复自动
    func testLook(_ s: String) {
        if s == "普通" || s == "Siri" { ShotCanvas.plainDark = s == "普通" || !SiriGlass.real; return }   // 普通 = 深色那块换成普通系统玻璃（macOS 26 的样子），Siri = 换回来
        ShotCanvas.forceLook = ["浅": ShotLook(white: false, dark: false, op: 1), "深": ShotLook(white: true, dark: true, op: 1), "抬": ShotLook(white: true, dark: false, op: 1),
                                "压": ShotLook(white: false, dark: false, op: 1, press: 0.14)][s]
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

    /// 测试用：正在编辑的截图自动挑了什么颜色（记进日志）
    func testInk() { Store.log("截图：自动挑的颜色 \(canvas.map { ShotInk.names[$0.inkIndex] } ?? "没在编辑")") }
    /// 测试用：把正在编辑的截图连同画的、写的存成 PNG（和点完成时一样的图，不收编辑界面）
    func testOut(_ path: String) {
        guard let out = canvas?.render() else { return }
        try? NSBitmapImageRep(cgImage: ShotCanvas.eight(out)).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    /// 测试用：在编辑界面里一个一个按键（走系统输入法，和真按一样）。↩ 回车、⇧ ⌘ 下一个键带 Shift、⌘，⎋ Esc、⌫ 删除，别的照字母按
    func testKeys(_ keys: String) {
        guard let w = panel else { return }
        let codes: [Character: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
                                          "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32,
                                          "i": 34, "p": 35, "↩": 36, "=": 24, "-": 27, "l": 37, "j": 38, "k": 40, ",": 43, "n": 45, "m": 46, ".": 47, " ": 49, "⌫": 51, "⎋": 53]
        let ctl: [Character: String] = ["↩": "\r", "⌫": "\u{7F}", "⎋": "\u{1B}"]
        var t = 0.0, shift = false, cmd = false
        for ch in keys {
            if ch == "⇧" { shift = true; continue }
            if ch == "⌘" { cmd = true; continue }
            guard let code = codes[Character(ch.lowercased())] else { continue }
            var f: NSEvent.ModifierFlags = shift || ch.isUppercase ? .shift : []
            if cmd { f.insert(.command) }
            let chars = ctl[ch] ?? String(ch)
            shift = false; cmd = false
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                                context: nil, characters: chars, charactersIgnoringModifiers: chars.lowercased(), isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
                }
                t += 0.04
            }
        }
    }

    #if PERSONAL
    /// 测试用：在正在编辑的截图中间点 n 下，结果写进临时文件夹的 qdt-shotclick.txt（见 ShotCanvas.testClick）
    func testClick(_ n: Int) {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("qdt-shotclick.txt")
        guard let c = canvas else { try? "没在编辑".write(to: out, atomically: true, encoding: .utf8); return }
        c.testClick(n) { try? $0.write(to: out, atomically: true, encoding: .utf8) }
    }
    #endif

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
        if case .copy = a { Self.copyAndSave(out, scale: scale); return }
        // 问 AI：压图放后台（整屏的大图要零点几秒），好了回主线程交出去
        DispatchQueue.global(qos: .userInitiated).async {
            guard let png = Self.png(ShotCanvas.eight(out), dpi: 72 * scale) else { return }
            DispatchQueue.main.async { AskAI.shared.ask(png: png) }
        }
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

/// 画好的一笔：描边的图形（箭头是填色的一整块，带着画的时候的颜色）、一片马赛克（格子拼成的形状），或者一段字
private struct ShotMark {
    enum Kind { case stroke(CGPath, Bool, CGColor), mosaic(CGPath), text(ShotText) }
    let kind: Kind
    let layer: CALayer
}

/// 字底下垫什么：white = 白字（否则深色字）；dark = 垫 Siri AI 深色玻璃（否则系统浅色玻璃）；op = 玻璃露几成（1 = 整块）；
/// press = 浅色玻璃上面再盖几成深色玻璃（白页上把片压成浅灰）
struct ShotLook: Equatable {
    var white: Bool, dark: Bool, op: Double, press = 0.0
    /// 露哪几层玻璃、各几成
    var layers: [(dark: Bool, op: Double)] { dark ? [(true, op)] : press > 0 ? [(false, op), (true, press)] : [(false, op)] }
}

/// 字底下那块片外面的一圈淡影子，浅灰页上也看得出是一块片。数照苹果输入法光标旁那块提示的（18% 的黑、糊 9 点、往下 3 点），
/// 按 16 号字算，字大跟着大。片自己那块挖空：玻璃是透的，影子垫在底下会把它压暗
enum ShotShade {
    static func shape(_ r: CGRect, _ radius: CGFloat) -> CGPath { Path(roundedRect: r, cornerRadius: radius, style: .continuous).cgPath }
    /// 屏幕上用的那层（坐标从片的左下角算）
    final class Ring: CALayer {
        private let caster = CALayer(), hole = CAShapeLayer()
        override init() {
            super.init()
            caster.shadowColor = CGColor(gray: 0, alpha: 1)
            caster.shadowOpacity = 0.18
            hole.fillRule = .evenOdd
            addSublayer(caster)
            mask = hole
        }
        override init(layer: Any) { super.init(layer: layer) }
        required init?(coder: NSCoder) { fatalError() }
        func fit(_ size: CGSize, radius: CGFloat, k: CGFloat) {
            let r = CGRect(origin: .zero, size: size), shape = ShotShade.shape(r, radius)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            caster.frame = r
            caster.shadowPath = shape
            caster.shadowRadius = 9 * k
            caster.shadowOffset = CGSize(width: 0, height: -3 * k)
            hole.frame = r
            let p = CGMutablePath()
            p.addRect(r.insetBy(dx: -40 * k, dy: -40 * k))
            p.addPath(shape)
            hole.path = p
            CATransaction.commit()
        }
    }
    /// 出图时画的（和屏幕上那层一个样）。影子偏多少、糊多少系统按像素算，不跟着画布放大，这里自己乘上
    static func draw(_ ctx: CGContext, _ r: CGRect, radius: CGFloat, k: CGFloat) {
        let s = hypot(ctx.ctm.a, ctx.ctm.b), shape = shape(r, radius)
        ctx.saveGState()
        ctx.addRect(r.insetBy(dx: -40 * k, dy: -40 * k))
        ctx.addPath(shape)
        ctx.clip(using: .evenOdd)
        ctx.setShadow(offset: CGSize(width: 0, height: -3 * k * s), blur: 18 * k * s, color: CGColor(gray: 0, alpha: 0.18))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.addPath(shape)
        ctx.fillPath()
        ctx.restoreGState()
    }
}

/// 写好的一段字：屏幕上看到的那块（玻璃连同上面的字，从屏幕上原样取下来），屏幕上、存下来的图里都用它。
/// 系统的玻璃没法直接画进图片，只能这样取；万一没取到，就照打字时的排版只画字。也记着当时怎么写的：点它、或者停下后没挪指针接着打，能接着改
final class ShotText {
    let label: CGRect                 // 玻璃连同字在截图里的位置（点，左下角为原点）
    let string: String
    let left: CGFloat, anchor: CGFloat, size: CGFloat   // 字的左边、第一行顶上本来在哪（截图里，点）；字号（存下来的图里多少点）
    let color: CGColor
    let start: ShotLook               // 开头垫的什么玻璃
    let radius: CGFloat, shade: CGFloat   // 片的圆角；影子按字号放大几倍
    var seen: CGImage?
    private let textRect: CGRect
    private let storage: NSTextStorage
    private let lm = NSLayoutManager()
    private let tc: NSTextContainer
    init(_ attr: NSAttributedString, label: CGRect, pad: CGSize, width: CGFloat, left: CGFloat, anchor: CGFloat, size: CGFloat, color: CGColor,
         start: ShotLook, radius: CGFloat, shade: CGFloat) {
        self.label = label
        string = attr.string
        self.left = left; self.anchor = anchor; self.size = size; self.color = color
        self.start = start; self.radius = radius; self.shade = shade
        textRect = label.insetBy(dx: pad.width, dy: pad.height)
        storage = NSTextStorage(attributedString: attr)
        tc = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
    }
    /// 画进 ctx（截图里的坐标，点，左下角为原点）。shadow = 连片外面那圈影子一起画（出图时；屏幕上影子另有一层）。
    /// 取下来的那块裁成片的圆角：四个角上是当时屏幕上的截图和影子，不要
    func draw(_ ctx: CGContext, shadow: Bool = false) {
        if shadow { ShotShade.draw(ctx, label, radius: radius, k: shade) }
        ctx.saveGState()
        if let seen {
            ctx.addPath(ShotShade.shape(label, radius))
            ctx.clip()
            ctx.interpolationQuality = .high
            ctx.draw(seen, in: label)
        } else {
            ctx.translateBy(x: textRect.minX, y: textRect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            let old = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            lm.drawGlyphs(forGlyphRange: lm.glyphRange(for: tc), at: .zero)
            NSGraphicsContext.current = old
        }
        ctx.restoreGState()
    }
}

/// 截图上写好的一段字（一层）：取下来之前是空的（上面还盖着打字时那块真玻璃），取到了就换成它，外面带一圈影子
private final class ShotTextLayer: CALayer {
    private final class Plate: CALayer {
        var text: ShotText?
        override func draw(in ctx: CGContext) {
            guard let text else { return }
            ctx.translateBy(x: -text.label.minX, y: -text.label.minY)
            text.draw(ctx)
        }
    }
    let text: ShotText
    private let ring = ShotShade.Ring(), plate = Plate()
    init(_ t: ShotText, scale: CGFloat) {
        text = t
        super.init()
        frame = t.label
        ring.frame = bounds
        ring.fit(bounds.size, radius: t.radius, k: t.shade)
        ring.isHidden = true
        addSublayer(ring)
        plate.text = t
        plate.frame = bounds
        plate.contentsScale = scale
        let cut = CAShapeLayer()
        cut.path = ShotShade.shape(bounds, t.radius)
        plate.mask = cut
        addSublayer(plate)
    }
    override init(layer: Any) { text = (layer as! ShotTextLayer).text; super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    /// 取到了（或者没取到，只画字）：显示出来
    func show() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.isHidden = false
        if let img = text.seen { plate.contents = img; plate.contentsGravity = .resize } else { plate.setNeedsDisplay() }
        CATransaction.commit()
    }
}

/// 正在打的这段字：系统的文字框（拼音输入法、删字、挪光标、选字都照系统的来），底下垫一整块系统玻璃；字的左边落在指针那儿，宽到截图右边为止，写满自动换行。
/// 回车换行（和备忘录一样）；停下 1.5 秒自动写完，接着打又能续上；Esc 马上写完。还什么都没打时，回车、Esc、方向键照截图的用法，不进字框（2026-12-21 我定的）
private final class ShotTyping: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
    final class Flipped: NSView { override var isFlipped: Bool { true } }   // 字框从上往下长
    /// 底下的玻璃：两层叠着，下面浅色的（系统的普通玻璃）、上面深色的（Siri AI 面板那块），每个字底下露哪层、露几成由画布定（见 ShotCanvas.Ink），
    /// 一般整块露：系统玻璃自己是透的，又把底下的字糊掉。接的地方前后约 10 点慢慢过渡（蒙版糊开）。
    /// 玻璃比露出来的大一圈、外圈裁掉，边上折射的那圈不露出来
    struct Seg: Equatable { var rect: CGRect; var dark: Bool; var op: Double }   // 一块玻璃（字框里的坐标，左上角为原点）：dark = 深色玻璃，op = 露几成
    struct Pane: View {
        var radius: CGFloat
        var segs: [Seg] = []
        var body: some View {
            ZStack { layer(false); layer(true) }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        private func layer(_ dark: Bool) -> some View {
            let mine = segs.filter { $0.dark == dark }
            return Color.clear
                .glassEffect(dark && !ShotCanvas.plainDark ? SiriGlass.panel : .regular, in: RoundedRectangle(cornerRadius: radius + 5, style: .continuous))
                .padding(-5)
                .environment(\.colorScheme, dark ? .dark : .light)
                .mask {
                    // 画蒙版的画布比玻璃四周多出一圈，糊开以后边上还是实的；不然玻璃靠边的地方会淡一截
                    Canvas { ctx, _ in
                        ctx.translateBy(x: 5 + Self.spill, y: 5 + Self.spill)   // 玻璃比字框大 5 点，画布又多出一圈：挪回字框的坐标
                        for g in mine { ctx.fill(Path(g.rect), with: .color(.white.opacity(g.op))) }
                    }
                    .padding(-Self.spill)
                    .blur(radius: 4)
                }
        }
        private static let spill: CGFloat = 12
    }
    /// 片外面那圈影子（垫在玻璃下面，不接鼠标）
    final class Shade: NSView {
        let ring = ShotShade.Ring()
        init() { super.init(frame: .zero); layer = ring; wantsLayer = true }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    let host = Flipped()              // 外面一层：放大时这层跟着放大，里面的不用管
    let shade = Shade()
    let pane = NSHostingView(rootView: Pane(radius: 8))
    /// 点一下开的字框还空着时，紧跟着的第二下是双击 = 完成：交回截图（字框叠在点的那个位置上，不交回的话双击永远到不了截图）。
    /// 已经打了字的字框里双击照常是选词
    final class Field: NSTextView {
        override func mouseDown(with e: NSEvent) {
            if e.clickCount >= 2, string.isEmpty, !hasMarkedText(), let canvas = superview?.superview as? ShotCanvas {
                canvas.mouseDown(with: e)   // 字框 → 外面一层 → 截图画布
                return
            }
            super.mouseDown(with: e)
        }
    }
    let tv: NSTextView = Field(usingTextLayoutManager: false)   // 和写好以后画字用同一套排版（ShotText），写完那一下字不会跳
    let left: CGFloat                 // 在截图里：字的左边
    let anchor: CGFloat               // 在截图里：第一行顶上本来在哪（字多了往下超出截图，整段往上挪；删短了挪回来）
    let color: CGColor                // 开头的颜色（看指针往后三个字宽的一段定的）；后面的字由画布一个一个看底下上色
    let start: ShotLook               // 开头垫的什么玻璃（还没打字时整块用它）
    private(set) var font: NSFont
    private(set) var para = NSParagraphStyle()
    private(set) var lineH: CGFloat = 0
    var label = CGRect.zero           // 玻璃连同字在截图里的位置（点，左下角为原点）
    private let undo = UndoManager()  // 每段字自己撤，不撤到别的段上
    private var idle: Timer?
    static let idleTime: TimeInterval = 1.5   // 停下多久算写完
    var changed: (() -> Void)?
    var done: (() -> Void)?
    var pass: ((NSEvent) -> Void)?    // 还没打字时按的回车、Esc、方向键：交回截图

    /// 玻璃比字四周多出来多少、圆角多大（跟着字号）
    static func pad(_ f: NSFont) -> CGSize { CGSize(width: (f.pointSize * 0.55).rounded(), height: (f.pointSize * 0.3).rounded()) }
    var pad: CGSize { Self.pad(font) }
    var radius: CGFloat { (font.pointSize * 0.5).rounded() }

    init(font: NSFont, color: CGColor, start: ShotLook, left: CGFloat, anchor: CGFloat) {
        self.font = font; self.left = left; self.anchor = anchor; self.color = color; self.start = start
        super.init()
        pane.sizingOptions = []
        host.addSubview(shade)
        host.addSubview(pane)
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.focusRingType = .none
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = false   // 多高由画布按字算好再摆
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.delegate = self
        tv.textStorage?.delegate = self
        setFont(font)
        host.addSubview(tv)
    }

    /// 换字号（⌘+ ⌘-）：已经打的字一起换，行距跟着（字号的 0.35 倍，换了行看得出是两行）。玻璃先整块一种，排完版画布再分段
    func setFont(_ f: NSFont) {
        font = f
        let p = NSMutableParagraphStyle()
        p.lineSpacing = (f.pointSize * 0.35).rounded()
        para = p
        lineH = NSLayoutManager().defaultLineHeight(for: f)
        tv.defaultParagraphStyle = p
        let col = NSColor(cgColor: color) ?? .white
        tv.textColor = col
        tv.insertionPointColor = col
        tv.typingAttributes = [.font: f, .foregroundColor: col, .paragraphStyle: p]
        if let st = tv.textStorage, st.length > 0 { st.addAttributes([.font: f, .paragraphStyle: p, .foregroundColor: col], range: NSRange(location: 0, length: st.length)) }
        pane.rootView = Pane(radius: radius, segs: pane.rootView.segs)
    }

    /// 排好的字占多大（宽 = 最长那行的字；高至少一行，刚回车的空行也算上，光标在玻璃里）。
    /// 宽要一行一行量：系统算总的大小时，末尾是回车就把新起的空行算成整行宽，玻璃会一下拉到截图右边
    var used: CGSize {
        guard let lm = tv.layoutManager, let tc = tv.textContainer else { return CGSize(width: 0, height: lineH) }
        lm.ensureLayout(for: tc)
        var w: CGFloat = 0
        lm.enumerateLineFragments(forGlyphRange: lm.glyphRange(for: tc)) { _, r, _, _, _ in w = max(w, r.maxX) }
        return CGSize(width: ceil(w), height: max(lineH, ceil(lm.usedRect(for: tc).height)))
    }

    /// 又动了一下：重新数停下的时间（输入法还在拼的不算停）
    func poke() {
        idle?.invalidate()
        let t = Timer(timeInterval: Self.idleTime, repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.tv.hasMarkedText() { self.poke() } else { self.done?() }
        }
        RunLoop.main.add(t, forMode: .common)
        idle = t
    }
    func stop() { idle?.invalidate(); idle = nil }

    // 字一变（输入法正在拼的也算）就重新摆：等系统排完版再摆
    func textStorage(_ s: NSTextStorage, didProcessEditing e: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {
        guard e.contains(.editedCharacters) else { return }
        DispatchQueue.main.async { [weak self] in self?.changed?() }
        poke()
    }
    func textViewDidChangeSelection(_ n: Notification) {
        if idle != nil { poke() }
        // 光标挪了：颜色跟它前面那个字
        if let st = tv.textStorage, st.length > 0, case let at = tv.selectedRange().location, at > 0,
           let c = st.attribute(.foregroundColor, at: min(at, st.length) - 1, effectiveRange: nil) as? NSColor { tv.insertionPointColor = c }
    }
    func undoManager(for view: NSTextView) -> UndoManager? { undo }
    func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)),
             #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)):
            if tv.string.isEmpty, !tv.hasMarkedText(), let e = NSApp.currentEvent, e.type == .keyDown { pass?(e); return true }   // 还没打字：交回截图
            if sel == #selector(NSResponder.cancelOperation(_:)) || sel == #selector(NSTextView.complete(_:)) { done?(); return true }
            return false
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): return true
        default: return false
        }
    }
}

/// 画笔和字的颜色：红、蓝、绿三种，比系统色淡一点、不那么扎眼（2026-12-12 我定的）。没有换颜色的按钮，截好时看一眼图自己挑：
/// 一般用红；图里红的占得多（红色报错页之类），换成蓝、绿里图上少的那种（2026-12-21 我定的）
enum ShotInk {
    private static let rgb: [(CGFloat, CGFloat, CGFloat)] = [(0.90, 0.27, 0.25), (0.20, 0.47, 0.87), (0.22, 0.66, 0.34)]   // 红、蓝、绿：一样少时排前面的先用
    private static let hues: [CGFloat] = [2, 216, 136]   // 上面三种的色相（度）
    static let names = ["红", "蓝", "绿"]
    static func color(_ i: Int) -> CGColor { let c = rgb[i % rgb.count]; return CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1) }

    /// 设置里用系统取色器选的颜色；没选 = nil，自动挑
    static var custom: CGColor? { hex(AppSettings.shared.data.shotInk) }
    static func hex(_ s: String) -> CGColor? {
        guard s.count == 7, s.hasPrefix("#"), let v = UInt32(s.dropFirst(), radix: 16) else { return nil }
        return CGColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    static func hex(_ c: CGColor) -> String {
        let n = NSColor(cgColor: c)?.usingColorSpace(.sRGB) ?? .red
        func b(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(n.redComponent), b(n.greenComponent), b(n.blueComponent))
    }

    /// 看图挑颜色：图缩到长边 128 个点抽样，数每种颜色「撞色」的点占多少（够鲜艳、不太暗、色相差 25° 以内）。
    /// 红的不到 4% 就用红（零星几个红图标、红点不算）；多了挑三种里撞色最少的
    static func pick(_ img: CGImage) -> Int {
        let k = 128 / CGFloat(max(1, max(img.width, img.height)))
        let w = max(1, Int((CGFloat(img.width) * k).rounded())), h = max(1, Int((CGFloat(img.height) * k).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.interpolationQuality = .none   // 抽点，不求平均：红字和白底平均成淡粉就数不到了
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return 0 }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var hits = [0, 0, 0]
        for i in 0..<(w * h) where px[i * 4 + 3] > 128 {
            let r = CGFloat(px[i * 4]) / 255, g = CGFloat(px[i * 4 + 1]) / 255, b = CGFloat(px[i * 4 + 2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
            guard mx > 0.35, d > 0.4 * mx else { continue }   // 灰的、黑的、很淡的不算
            var hue = mx == r ? (g - b) / d : mx == g ? 2 + (b - r) / d : 4 + (r - g) / d
            hue = (hue * 60).truncatingRemainder(dividingBy: 360)
            if hue < 0 { hue += 360 }
            for c in 0..<3 {
                let off = abs(hue - hues[c])
                if min(off, 360 - off) < 25 { hits[c] += 1 }
            }
        }
        if Double(hits[0]) < 0.04 * Double(w * h) { return 0 }
        return (0..<3).min { hits[$0] < hits[$1] } ?? 0
    }
}

/// 按钮：横着一排放在截图右下角下面、右边和截图右边对齐，只有三个（2026-12-21 我定的，换颜色按钮去掉了）：从右往左是 ✓ 完成、置顶、
/// 问 AI（「问 ✦ AI」横着写，开了问 AI 才有）；都是系统透明玻璃（✓ 也不用蓝色，2026-12-12 我定的）。
/// 从左往右 ⌘1～⌘3；鼠标停在上面才在旁边标名字和快捷键（ShotTip，平时不显示）。
/// 方向键选中的那个（focus：0 ✓、1 置顶、2 问 AI）玻璃亮一点、描一圈白边
struct ShotBar: View {
    let pin: () -> Void
    let ask: (() -> Void)?
    let done: () -> Void
    var focus: Int? = nil
    static let size: CGFloat = 40, gap: CGFloat = 8

    /// 这一排占多大（只跟开没开问 AI 有关：量一次记住，开编辑界面时不用每次多搭两遍界面）
    private static var sizes: [Bool: NSSize] = [:]
    static func measure(ask: Bool) -> NSSize {
        if let s = sizes[ask] { return s }
        let s = NSHostingView(rootView: ShotBar(pin: {}, ask: ask ? {} : nil, done: {})).fittingSize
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
                        .environment(\.layoutDirection, Lang.rtl ? .rightToLeft : .leftToRight)   // 这几段照语言本来的方向摆：阿拉伯语「اسأل」在右边
                        .padding(.horizontal, 14)
                        .frame(minWidth: Self.size, minHeight: Self.size)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(glass(2), in: Capsule(style: .continuous))
                    .overlay { ring(2, Capsule(style: .continuous)) }
                }
                icon("pin", 1, pin)
                icon("checkmark", 0, done)
            }
        }
        .padding(2)
        .fixedSize()
        // 三个按钮任何语言都从左往右排（问 AI、置顶、完成 = ⌘1～⌘3）：指针停在哪个上、⌘ 数字选的是哪个，都是按这个顺序算位置的（见 span），
        // 所以这里写死，不跟着系统的排法走
        .environment(\.layoutDirection, .leftToRight)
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

    /// 第 i 个按钮（0 ✓、1 置顶、2 问 AI）在这一排里占哪一段（从左边量，含左右各半个间隔）；w：这一排多宽
    static func span(_ i: Int, width w: CGFloat) -> ClosedRange<CGFloat> {
        let right = w - 2 - CGFloat(min(i, 2)) * (size + gap)   // 外面一圈留了 2
        let left = i == 2 ? 2 : right - size
        return (left - gap / 2)...(right + gap / 2)
    }

    /// 第 i 个按钮叫什么、快捷键（从左往右 ⌘1～⌘3）
    static func name(_ i: Int) -> (String, String) {
        switch i {
        case 2: return (L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي"), "⌘1")
        case 1: return (L("置顶", "Pin", "Fijar", "تثبيت"), "⌘2")
        default: return (L("完成", "Done", "Listo", "تم"), "⌘3")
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
            Text(L("往右下拖画框，往别的方向拖画箭头 · 双指画箭头、画圈，来回搓打马赛克",
                   "Drag down-right for a box, any other way for an arrow · Two fingers draw arrows and circles, scrub to pixelate",
                   "Arrastra hacia abajo a la derecha para un recuadro y en otra dirección para una flecha · Con dos dedos, flechas y círculos; frota para pixelar",
                   "اسحب لأسفل اليمين لمربع، وبأي اتجاه آخر لسهم · بإصبعين ارسم الأسهم والدوائر، وافرك للتمويه"))
            Text(L("直接打字，字写在指针那儿 · 回车或双击：拷贝并存进「截图」文件夹 · ⌘Z 撤回 · Esc 取消",
                   "Type to add text at the pointer · Return or double-click copies and saves to Screenshots · ⌘Z undo · Esc cancel",
                   "Escribe para añadir texto en el puntero · Retorno o doble clic copia y guarda en Capturas de pantalla · ⌘Z deshacer · Esc cancelar",
                   "اكتب لإضافة نص عند المؤشر · رجوع أو نقر مزدوج للنسخ والحفظ في «لقطات الشاشة» · \u{2066}⌘Z\u{2069} تراجع · \u{2066}Esc\u{2069} إلغاء"))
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
    private var red = ShotInk.custom ?? ShotInk.color(0)   // 现在画的颜色：设置里选了就用它；没选先用红，看完图（几毫秒）换成挑好的
    private(set) var inkIndex = 0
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
        // 头 3 次用时，截图下面带两行提示（加了打字，重新数）
        let seen = UserDefaults.standard.integer(forKey: "shot.hint3")
        UserDefaults.standard.set(seen + 1, forKey: "shot.hint3")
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
        // 看图挑颜色放后台（不占松手那一下），挑好了之后画的都用它；设置里自己选了颜色就不挑
        if ShotInk.custom == nil {
            DispatchQueue.global(qos: .userInteractive).async { [weak self] in
                let i = ShotInk.pick(image)
                DispatchQueue.main.async { self?.useInk(i) }
            }
        }
    }

    private func useInk(_ i: Int) {
        guard i != inkIndex else { return }
        inkIndex = i
        red = ShotInk.color(i)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inkLayer.strokeColor = red
        if inkLayer.fillColor != nil { inkLayer.fillColor = red }
        CATransaction.commit()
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
        guard closing == nil else { return }
        #if PERSONAL
        if let probe = Self.testFinish { Self.testFinish = nil; probe(a); onFinish?(.cancel); return }   // 测试：只记下走到了哪种完成，不真拷贝、不存，直接收起
        #endif
        DragLock.set(false)
        cancelStroke()
        endTyping()   // 正在打的字算写完，一起存进去
        // 刚写完的字还在从屏幕上取（几十毫秒）：等取好再收；最多等 0.8 秒，再不来就只画字
        if a != .cancel, capturing > 0 {
            closing = a
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, let a = self.closing else { return }
                self.closing = nil
                self.marks.forEach { if case .text = $0.kind { ($0.layer as? ShotTextLayer)?.show() } }
                self.onFinish?(a)
            }
            return
        }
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
        placeTyping()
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
        guard marks.count > strokesAtTap else { return }
        let extra = Array(marks[strokesAtTap...])
        marks.removeSubrange(strokesAtTap...)
        // 这两下之间写完的字（正好停够 1.5 秒自动写完，或者手指微微一动起笔时收的）不是小点：留着
        for m in extra { if case .text = m.kind { marks.append(m) } else { m.layer.removeFromSuperlayer() } }
    }
    override func touchesBegan(with e: NSEvent) { fingers(e) }
    override func touchesMoved(with e: NSEvent) { fingers(e) }
    override func touchesEnded(with e: NSEvent) { fingers(e) }
    override func touchesCancelled(with e: NSEvent) { fingers(e) }

    override func mouseDown(with e: NSEvent) {
        guard closing == nil else { return }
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
        // 点一下没拖开：在那儿放光标，接着打字
        if let f = points.first, imageRect.contains(f), points.allSatisfy({ hypot($0.x - f.x, $0.y - f.y) < 3 }) {
            cancelStroke()
            typeAt(f, click: true)
            return
        }
        end()
    }
    override func rightMouseDown(with e: NSEvent) {}   // 右键不做事

    // MARK: 双指滑着画：触控板从指针所在的地方起笔（指针跟着笔尖走），触摸屏从手指底下起笔

    override func scrollWheel(with e: NSEvent) {
        guard closing == nil, TwoFinger.isSwipe(e) else { return }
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

    /// p 底下是哪个按钮（0 ✓、1 置顶、2 问 AI；不在按钮上是 nil）
    private func button(at p: CGPoint) -> Int? {
        guard bar.frame.contains(p) else { return nil }
        let x = p.x - bar.frame.minX
        return (0..<(bar.rootView.ask == nil ? 2 : 3)).first { ShotBar.span($0, width: bar.frame.width).contains(x) }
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
        guard closing == nil else { return }
        if command(e) { return }
        switch e.keyCode {
        case 53: finishNow(.cancel)                        // Esc
        case 36, 76: press()                               // 回车：按下选中的按钮（没用方向键选过就是 ✓）
        case 49 where focus != nil: press()                // 空格：用方向键选过了才算按钮，没选过就是打字的空格
        case 126, 123: moveFocus(1)                        // ↑ ←：往左一个（往问 AI 那边）
        case 125, 124: moveFocus(-1)                       // ↓ →：往右一个（往 ✓ 那边）
        default:                                           // 能打出字的键：指针在哪就从哪开始写，这一下也算进去（拼音输入法照常拼）
            guard source == nil, Self.typable(e) else { break }
            typeAt(toStage(convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)), click: false)
            typing?.tv.keyDown(with: e)
        }
    }

    /// 这个键按下去打得出字（不是 ⌘、⌃ 组合键，不是方向键、功能键、删除这类）
    private static func typable(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .control]).isEmpty, let c = e.characters?.unicodeScalars.first else { return false }
        return c.value >= 0x20 && c.value != 0x7F && !(0xF700...0xF8FF).contains(c.value)
    }

    /// 方向键选中的按钮（0 ✓、1 置顶、2 问 AI，nil = 还没用方向键）；上下左右都能挪，到头了绕回另一头
    private var focus: Int?
    private func moveFocus(_ d: Int) {
        let n = bar.rootView.ask == nil ? 2 : 3
        focus = ((focus ?? 0) + d + n) % n
        bar.rootView.focus = focus
        showTip(focus, now: true)
    }
    private func press() {
        switch focus {
        case 1: finishNow(.pin)
        case 2: finishNow(.ask)
        default: finishNow(.copy)
        }
    }
    /// 别的 ⌘ 组合键一律不理：⌘Q 不退出启动台+、⌘, 不开设置，⌘H 也不隐藏（藏起来了鼠标键盘还包着，电脑就像卡住了）
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if command(e) { return true }
        if e.type == .keyDown, e.modifierFlags.contains(.command) { return true }
        return super.performKeyEquivalent(with: e)
    }

    /// ⌘Z 撤回、⇧⌘Z 重做、⌘C / ⌘S 拷贝并存好、⌘W 取消；
    /// ⌘1～⌘3 = 下面从左往右三个按钮：问 AI、置顶、完成（按键的位置算，换了键盘布局也一样）；
    /// 正在打字时 ⌘Z、⌘A、⌘X、⌘V 管字框里的字，选着字时 ⌘C 拷字（字框里撤到头了，⌘Z 接着撤前面画的）
    private func command(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard e.type == .keyDown, f.contains(.command) else { return false }
        guard closing == nil else { return true }   // 正在等字取下来、马上要收：什么都不理
        if typing != nil, f.isDisjoint(with: [.option, .control]), [24, 69, 27, 78].contains(e.keyCode) {   // ⌘+（⌘=）、⌘-：正在打的字大一档、小一档
            resizeText(e.keyCode == 24 || e.keyCode == 69 ? 1 : -1)
            return true
        }
        if f.isDisjoint(with: [.shift, .option, .control]) {
            switch e.keyCode {
            case 18: if bar.rootView.ask != nil { finishNow(.ask) } else { NSSound.beep() }; return true   // ⌘1（没开问 AI 就没有这个按钮）
            case 19: finishNow(.pin); return true
            case 20: finishNow(.copy); return true
            default: break
            }
        }
        let key = e.charactersIgnoringModifiers?.lowercased()
        if let tv = typing?.tv {
            switch key {
            case "z":
                if let um = tv.undoManager, f.contains(.shift) ? um.canRedo : um.canUndo { f.contains(.shift) ? um.redo() : um.undo(); return true }
                endTyping()
            case "a": tv.selectAll(nil); return true
            case "x": tv.cut(nil); return true
            case "v":   // 剪贴板放后台读（远程控制同步过来的内容，对方不给会卡住读的人）；读好时还在打这一段、没再拷别的才贴
                let began = Date()
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let raw = PastedFiles.fetch(files: false)
                    DispatchQueue.main.async {
                        guard let self, self.typing?.tv === tv, Date().timeIntervalSince(began) < 5, NSPasteboard.general.changeCount == raw.stamp else { return }
                        PastedFiles.paste(raw, into: tv)
                    }
                }
                return true
            case "c" where tv.selectedRange().length > 0: tv.copy(nil); return true
            default: break
            }
        }
        switch key {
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
    private func cursor(_ p: CGPoint) {
        if bar.frame.contains(p) || hint?.frame.contains(p) == true { NSCursor.arrow.set() }
        else if typing?.host.frame.contains(p) == true { NSCursor.iBeam.set() }
        else { NSCursor.crosshair.set() }
    }

    /// 测试用：见 Shot.testType
    func testType(_ s: String) {
        var t = 0.0
        for ch in s {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in
                guard let self else { return }
                if self.typing == nil { self.typeAt(self.toStage(self.convert(self.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)), click: false) }
                self.typing?.tv.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            t += 0.05
        }
    }

    // MARK: 打字（2026-12-21 我要的：指针在哪直接打字，字底下垫系统玻璃，停下自动写完、接着打能续上）

    static var forceLook: ShotLook?                // 测试用：见 Shot.testLook
    #if PERSONAL
    static var testFinish: ((Action) -> Void)?     // 测试用：见 testClick
    /// 测试用（通知 shotclick:2）：在截图中间点 n 下（只排进启动台+ 自己的事件队列，不动真的鼠标），记下每一下之后那个点上谁在接鼠标、
    /// 字框开没开、走没走到「完成」。走到「完成」时只记下、不真拷贝不存，直接收起；没走到的 1 秒后收起。
    /// 按下、松开要一起排进事件队列：字框里按下以后，系统的文字框原地等队列里的「松开」，等不到就一直卡在那儿
    func testClick(_ n: Int, done: @escaping (String) -> Void) {
        guard let w = window else { done("没在编辑"); return }
        var lines: [String] = []
        Self.testFinish = { a in lines.append("走到完成：\(a)") }
        let p = convert(CGPoint(x: imageRect.midX * zoom + pan.x, y: imageRect.midY * zoom + pan.y), to: nil)
        func post(_ type: NSEvent.EventType, _ k: Int) {
            if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: k, pressure: type == .leftMouseDown ? 1 : 0) { NSApp.postEvent(e, atStart: false) }
        }
        var t = 0.0
        for k in 1...max(1, n) {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { post(.leftMouseDown, k); post(.leftMouseUp, k) }
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.08) { [weak self] in
                guard let self, self.window != nil else { return }
                let hit = w.contentView?.hitTest(w.contentView?.convert(p, from: nil) ?? p)
                lines.append("第 \(k) 下之后：这个点上接鼠标的是 \(hit.map { String(describing: type(of: $0)) } ?? "没有")，字框\(self.typing == nil ? "没开" : "开着")")
            }
            t += 0.12
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.9) { [weak self] in
            if Self.testFinish != nil { Self.testFinish = nil; lines.append("没走到完成"); self?.onFinish?(.cancel) }
            done(lines.joined(separator: "\n"))
        }
    }
    #endif
    static var plainDark = !SiriGlass.real         // 深色那块用普通系统玻璃的深色样子（系统里没有 Siri AI 的玻璃时；测试时也能硬开）
    private var typing: ShotTyping?
    /// 字号（存下来的图里多少点）：16（2026-12-21 我让 Claude 定的）。中等粗细的字，16 号是 APCA 里对比度落到 Lc 75 还能顺着读的最小一档，
    /// 灰底、花底上对比度最低就在这附近；也比页面自己的字（系统 13 号）明显大一圈，一眼看得出是标注，图发出去被缩小了也还认得。
    /// 打字时 ⌘+ ⌘- 调，只管这张截图，下一张回到 16
    private var textSize: CGFloat = 16
    private static let textSizes: [CGFloat] = [10, 12, 14, 16, 18, 20, 24, 28, 32, 40, 48]
    /// 系统字体、中等粗细；截图摆的时候放大缩小过，字跟着，存下来的图里还是 size 点
    private func textFont(_ size: CGFloat) -> NSFont { NSFont.systemFont(ofSize: size * imageRect.width / max(1, shot.width), weight: .medium) }
    private var capturing = 0                      // 写好的字还有几段在等从屏幕上取下来
    private var closing: Action?                   // 点了完成（置顶、问 AI）：等字都取下来再收
    private var lastText: (text: ShotText, mouse: NSPoint)?   // 上一段写完时指针在哪：指针没挪就接着打，续在这段后面

    /// 在 p（画布上的点）打字：点在写好的字上 = 接着改那段（光标落在点的地方）；按键时指针没挪过 = 续在刚写完的那段后面；别的就在 p 开一段新的
    private func typeAt(_ p: CGPoint, click: Bool) {
        endTyping()
        let local = CGPoint(x: p.x - imageRect.minX, y: p.y - imageRect.minY)
        if let i = marks.lastIndex(where: { if case .text(let t) = $0.kind { return t.label.contains(local) }; return false }) {
            reopen(i, caret: click ? p : nil)
            return
        }
        if !click, let (t, m) = lastText, hypot(NSEvent.mouseLocation.x - m.x, NSEvent.mouseLocation.y - m.y) < 3,
           let i = marks.lastIndex(where: { if case .text(let x) = $0.kind { return x === t }; return false }) {
            reopen(i, caret: nil)
            return
        }
        startTyping(at: p)
    }

    /// 在 p 开一段新的：字的左边落在 p，第一行的中间对着 p；离截图右边太近就往左挪，留出写七八个字的宽
    private func startTyping(at p: CGPoint) {
        let font = textFont(textSize), pad = ShotTyping.pad(font), m: CGFloat = 3, iw = imageRect.width
        let lineH = NSLayoutManager().defaultLineHeight(for: font)
        let lo = m + pad.width, hi = iw - m - pad.width
        let minW = min(hi - lo, font.pointSize * 8)
        var x = min(max(p.x - imageRect.minX, lo), hi)
        if hi - x < minW { x = max(lo, hi - minW) }
        let anchor = p.y - imageRect.minY + lineH / 2
        // 开头的颜色和玻璃：看指针往后三个字宽的一段
        var look = ShotLook(white: false, dark: false, op: 1)
        var color = Ink.color(Ink.darkText(Ink.seen(1, look))).cgColor
        if let s = spread(CGRect(x: x - 2, y: anchor - lineH, width: font.pointSize * 3 + 4, height: lineH)) {
            let c = Ink.scores(s)
            look = Ink.look(s, white: c.light > c.dark)
            color = Ink.ink(s, look).cgColor
        }
        if let f = Self.forceLook { look = f; color = Ink.color(f.white ? 1 : Ink.darkest).cgColor }
        openTyping(ShotTyping(font: font, color: color, start: look, left: x, anchor: anchor), string: nil, caret: nil)
    }

    /// 接着改写好的第 i 段：把它拿掉，照原样开回字框（位置、字号、颜色都不变），光标放在点的地方（按键续写放最后）
    private func reopen(_ i: Int, caret p: CGPoint?) {
        let m = marks.remove(at: i)
        guard case .text(let x) = m.kind else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        m.layer.removeFromSuperlayer()
        CATransaction.commit()
        textSize = x.size
        openTyping(ShotTyping(font: textFont(x.size), color: x.color, start: x.start, left: x.left, anchor: x.anchor), string: x.string, caret: p)
    }

    private func openTyping(_ t: ShotTyping, string: String?, caret p: CGPoint?) {
        t.changed = { [weak self, weak t] in if let self, let t, self.typing === t { self.layoutTyping(t) } }
        t.done = { [weak self] in self?.endTyping() }
        t.pass = { [weak self] e in DispatchQueue.main.async { self?.endTyping(); self?.keyDown(with: e) } }   // 等字框这一下按键处理完再收
        if let string { t.tv.textStorage?.setAttributedString(NSAttributedString(string: string, attributes: t.tv.typingAttributes)) }
        addSubview(t.host, positioned: .below, relativeTo: bar)
        typing = t
        layoutTyping(t)
        focus = nil
        bar.rootView.focus = nil
        showTip(nil)
        window?.makeFirstResponder(t.tv)
        let n = (t.tv.string as NSString).length
        if let p {
            let v = t.tv.convert(CGPoint(x: p.x * zoom + pan.x, y: p.y * zoom + pan.y), from: self)
            t.tv.setSelectedRange(NSRange(location: min(n, t.tv.characterIndexForInsertion(at: v)), length: 0))
        } else {
            t.tv.setSelectedRange(NSRange(location: n, length: 0))
        }
        t.tv.inputContext?.activate()   // 接着按的键要交给输入法
        t.poke()
    }

    // 字的颜色和底下的玻璃（2026-12-21 我让 Claude 定的一整套，程序自动算）：
    // - 玻璃整块用，不冲淡。系统玻璃自己就是透的（透出底下的颜色），同时把底下的字、花纹糊掉，标注不会和页面自己的字搅在一起；
    //   冲淡了底下的字原样透上来，白页、黑页上那块玻璃也淡得看不出来
    // - 照苹果的做法看底色（苹果输入法光标旁那块提示、系统的玻璃按钮都是：玻璃跟着底色走，字跟玻璃反着）：
    //   浅色底垫系统浅色玻璃 + 深色字，别的垫 Siri AI 深色玻璃 + 白字。
    //   哪种清楚按隔着玻璃实际看到的亮度算（APCA，新一代对比度算法，按人眼实际感觉）；底下颜色越鲜艳越偏白字
    //   （Telegram 选中那种蓝、红、紫上白字看着清楚，光按亮度算会给黑字）；另一种清楚 8 以上才换，免得来回跳
    // - 片在页面上要看得出来，又不能亏了字：字在片上要 Lc 95，片就往页面的反方向挪到这儿为止——
    //   白页：浅色玻璃垫上去还是白的，上面再盖一成多深色玻璃，压成浅灰片；
    //   黑页、很暗又干净的底：深色玻璃垫上去和页面一个颜色，改垫浅色玻璃把底抬亮成深灰片，还是白字（纯黑上露七成，底越亮露得越少；
    //   露不到两成就不抬了）。底下有字、有花纹的不抬（露不满糊不掉底下的东西），垫整块深色玻璃
    // - 字在黑、灰、白之间挑：够 Lc 95 就不用死黑死白，做不到用纯黑纯白
    // - 看底下多亮，看的是糊开以后的样子（玻璃把底下糊掉了，页面上的细字在玻璃底下只剩一片平均的灰）；
    //   花不花另外按没糊的看（露不满的玻璃糊不掉）
    // - 截图先换成标准颜色（sRGB）再算亮度：直接按屏幕的 P3 换灰会偏暗一截，蓝色这类地方就判错了
    struct Spot { var lo: Double; var hi: Double; var busy: Double; var chroma: Double }   // 一块底：糊开以后暗的那头、亮的那头多亮（线性），有多花、多鲜艳（0～1）
    private enum Ink {
        static let target = 95.0, margin = 8.0   // 字在片上要多清楚（Lc）；另一种搭配清楚多少才换
        static let minLift = 0.2, calm = 0.25   // 抬亮至少露两成才算数；多花以内算干净
        static let maxPress = 0.3   // 压暗最多盖三成深色玻璃
        static let darkest = pow(0.08, 2.4)   // 最深用 0.08 的灰
        static func clamp(_ y: Double) -> Double { y < 0.022 ? y + pow(0.022 - y, 1.414) : y }
        /// 深色字（亮度 t）在底 b 上有多清楚（Lc）
        static func dark(_ t: Double, _ b: Double) -> Double { let s = (pow(clamp(b), 0.56) - pow(clamp(t), 0.57)) * 1.14; return s < 0.1 ? 0 : (s - 0.027) * 100 }
        /// 浅色字在底 b 上有多清楚
        static func light(_ t: Double, _ b: Double) -> Double { let s = (pow(clamp(b), 0.65) - pow(clamp(t), 0.62)) * 1.14; return s > -0.1 ? 0 : -(s + 0.027) * 100 }
        /// 在底 b 上刚好够清楚（Lc 95）的深色字、浅色字有多亮（做不到就最深、纯白）
        static func darkText(_ b: Double) -> Double { let v = pow(clamp(b), 0.56) - (target / 100 + 0.027) / 1.14; return v <= pow(darkest, 0.57) ? darkest : pow(v, 1 / 0.57) }
        static func lightText(_ b: Double) -> Double { let v = pow(clamp(b), 0.65) + (target / 100 + 0.027) / 1.14; return v >= 1 ? 1 : pow(v, 1 / 0.62) }
        static func color(_ y: Double) -> NSColor { let g = pow(min(1, max(0, y)), 1 / 2.4); return NSColor(srgbRed: g, green: g, blue: g, alpha: 1) }
        /// 整块玻璃时量的（2026-12-21 在 A2337 的编辑界面里，13 级灰底上各打一段、存下来量）：底下多亮 → 隔着玻璃多亮（线性亮度）。
        /// 浅色玻璃把黑抬成中灰，白的基本不动；Siri 深色玻璃上深下浅，这里是亮的那头（靠下）。
        /// 要在编辑界面里量：别的窗口不在最前面时系统玻璃是另一个样子（发灰）
        static let steps: [Double] = [0, 0.001, 0.004, 0.010, 0.021, 0.056, 0.111, 0.191, 0.293, 0.428, 0.585, 0.773, 1]
        static let lightGlass: [Double] = [0.110, 0.132, 0.154, 0.181, 0.210, 0.275, 0.344, 0.427, 0.515, 0.616, 0.720, 0.834, 0.962]
        static let darkGlass: [Double] = [0.003, 0.006, 0.011, 0.018, 0.027, 0.050, 0.078, 0.114, 0.152, 0.193, 0.237, 0.282, 0.314]
        static func full(_ y: Double, dark: Bool) -> Double {
            let t = dark ? darkGlass : lightGlass
            for k in 1..<steps.count where y <= steps[k] {
                return t[k - 1] + (t[k] - t[k - 1]) * (y - steps[k - 1]) / (steps[k] - steps[k - 1])
            }
            return t[t.count - 1]
        }
        /// 屏幕上的灰度（露几成是按它掺的，不是按线性亮度，量过）
        static func tone(_ y: Double) -> Double { pow(max(0, y), 1 / 2.4) }
        /// 隔着玻璃看到的亮度
        static func seen(_ y: Double, _ l: ShotLook) -> Double {
            if l.dark { return full(y, dark: true) }
            var t = l.op >= 1 ? tone(full(y, dark: false)) : (1 - l.op) * tone(y) + l.op * tone(full(y, dark: false))
            if l.press > 0 { t = (1 - l.press) * t + l.press * tone(full(y, dark: true)) }
            return pow(t, 2.4)
        }
        /// 白字（垫整块深色玻璃，看底下亮的那头）、深色字（垫整块浅色玻璃，看暗的那头）各自多清楚；越鲜艳白字多加分
        static func scores(_ s: Spot) -> (light: Double, dark: Double) {
            (light(1, full(s.hi, dark: true)) + 15 * s.chroma, dark(darkest, full(s.lo, dark: false)))
        }
        /// 纯白、最深的字在片上刚好够清楚时片的灰度：白字的（深灰）、深色字的（浅灰）
        static let whiteChip = tone(pow(1 - (target / 100 + 0.027) / 1.14, 1 / 0.65))
        static let darkChip = tone(pow((target / 100 + 0.027) / 1.14 + pow(clamp(darkest), 0.57), 1 / 0.56))
        /// 定了白字还是深色字，底下垫什么
        static func look(_ s: Spot, white: Bool) -> ShotLook {
            let page = tone(s.hi), glass = tone(full(s.hi, dark: false))
            if white {
                // 页面比深灰片暗得多又干净：用浅色玻璃抬到深灰
                let op = min(1, (whiteChip - page) / max(0.001, glass - page))
                if s.busy < calm, op >= minLift { return ShotLook(white: true, dark: false, op: (op * 50).rounded() / 50) }
                return ShotLook(white: true, dark: true, op: 1)
            }
            // 垫了浅色玻璃还比浅灰片亮（白页）：上面盖一点深色玻璃压到浅灰
            let press = (glass - darkChip) / max(0.001, glass - tone(full(s.hi, dark: true)))
            return ShotLook(white: false, dark: false, op: 1, press: press > 0.02 ? min(maxPress, (press * 50).rounded() / 50) : 0)
        }
        static func ink(_ s: Spot, _ l: ShotLook) -> NSColor {
            color(l.white ? lightText(seen(s.hi, l)) : darkText(seen(s.lo, l)))
        }
    }

    /// 截图每个点（一点一格）：亮度（线性亮度开 2.4 次方存，暗处也分得细）、糊开以后的亮度（玻璃底下看到的差不多是这样，前后左右各糊 4 点、糊两遍）、
    /// 鲜艳程度（最亮和最暗的颜色差）。这张截图第一次打字时算一次
    private lazy var lumMap: (y: [UInt8], soft: [UInt8], c: [UInt8], w: Int, h: Int)? = {
        let w = max(1, Int(imageRect.width.rounded())), h = max(1, Int(imageRect.height.rounded()))
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        let ok = rgba.withUnsafeMutableBytes { p -> Bool in
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        let lin = (0..<256).map { pow(Double($0) / 255, 2.4) }
        var y = [UInt8](repeating: 0, count: w * h), c = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2]
            let Y = 0.2126729 * lin[Int(r)] + 0.7151522 * lin[Int(g)] + 0.0721750 * lin[Int(b)]
            y[i] = UInt8(min(255, (pow(Y, 1 / 2.4) * 255).rounded()))
            c[i] = max(r, g, b) - min(r, g, b)
        }
        return (y, Self.blurred(Self.blurred(y, w, h, 4), w, h, 4), c, w, h)
    }()

    /// 一张灰度图前后左右各糊 r 格（边上按边上的点算）
    private static func blurred(_ src: [UInt8], _ w: Int, _ h: Int, _ r: Int) -> [UInt8] {
        var tmp = [UInt8](repeating: 0, count: w * h), out = tmp
        let n = 2 * r + 1
        src.withUnsafeBufferPointer { s in
            tmp.withUnsafeMutableBufferPointer { t in
                for y in 0..<h {
                    let row = y * w
                    var sum = 0
                    for k in -r...r { sum += Int(s[row + min(w - 1, max(0, k))]) }
                    for x in 0..<w {
                        t[row + x] = UInt8(sum / n)
                        sum += Int(s[row + min(w - 1, x + r + 1)]) - Int(s[row + max(0, x - r)])
                    }
                }
            }
        }
        tmp.withUnsafeBufferPointer { t in
            out.withUnsafeMutableBufferPointer { o in
                for x in 0..<w {
                    var sum = 0
                    for k in -r...r { sum += Int(t[min(h - 1, max(0, k)) * w + x]) }
                    for y in 0..<h {
                        o[y * w + x] = UInt8(sum / n)
                        sum += Int(t[min(h - 1, y + r + 1) * w + x]) - Int(t[max(0, y - r) * w + x])
                    }
                }
            }
        }
        return out
    }

    /// 截图上 r 这块（截图里的坐标，点，左下角为原点）是什么样的底：糊开以后暗的那头（两成处）、亮的那头（八成处）多亮；
    /// 有多花（没糊的一成处和九成处差多少，压着别的字、花纹的地方大）；平均多鲜艳
    private func spread(_ r: CGRect) -> Spot? {
        guard let m = lumMap else { return nil }
        let x0 = max(0, Int(r.minX.rounded(.down))), x1 = min(m.w, Int(r.maxX.rounded(.up)))
        let y0 = max(0, Int(r.minY.rounded(.down))), y1 = min(m.h, Int(r.maxY.rounded(.up)))
        guard x1 > x0, y1 > y0 else { return nil }
        var soft = [Int](repeating: 0, count: 256), sharp = soft, chroma = 0
        m.y.withUnsafeBufferPointer { d in
            m.soft.withUnsafeBufferPointer { sd in
                m.c.withUnsafeBufferPointer { cc in
                    for y in y0..<y1 {
                        let row = (m.h - 1 - y) * m.w
                        for x in x0..<x1 { sharp[Int(d[row + x])] += 1; soft[Int(sd[row + x])] += 1; chroma += Int(cc[row + x]) }
                    }
                }
            }
        }
        let n = (x1 - x0) * (y1 - y0)
        func at(_ hist: [Int], _ p: Double) -> Double {
            let k = Int(Double(n) * p)
            var c = 0
            for v in 0..<256 { c += hist[v]; if c > k { return Double(v) / 255 } }
            return 1
        }
        let lo = at(soft, 0.2), hi = at(soft, 0.8), spreadV = at(sharp, 0.9) - at(sharp, 0.1)
        return Spot(lo: pow(lo, 2.4), hi: pow(hi, 2.4), busy: min(1, max(0, (spreadV - 0.15) / 0.35)), chroma: Double(chroma) / Double(n) / 255)
    }

    /// 给正在打的字一个一个上色（左右多看 2 点，玻璃会把旁边的糊过来一点），每个字底下的玻璃跟着配；光标跟它前面那个字
    private func recolorTyping(_ t: ShotTyping) {
        let size = t.host.bounds.size, out: CGFloat = 16
        let all = CGRect(origin: .zero, size: size).insetBy(dx: -out, dy: -out)
        let whole = t.start.layers.map { ShotTyping.Seg(rect: all, dark: $0.dark, op: $0.op) }
        guard let st = t.tv.textStorage, st.length > 0, let lm = t.tv.layoutManager, let tc = t.tv.textContainer else {
            t.tv.insertionPointColor = NSColor(cgColor: t.color) ?? .black
            if t.pane.rootView.segs != whole { t.pane.rootView = ShotTyping.Pane(radius: t.radius, segs: whole) }
            return
        }
        let tvf = t.tv.frame, label = t.label, ns = st.string as NSString
        /// 字框里 r 这块底下垫什么、上面的字用什么颜色：跟着前一块来，另一种明显更清楚才换
        func judge(_ r: CGRect, after prev: ShotLook) -> (look: ShotLook, color: NSColor)? {
            let h = min(r.height, t.lineH)
            guard let s = spread(CGRect(x: label.minX + r.minX - 2, y: label.maxY - r.minY - h, width: r.width + 4, height: h)) else { return nil }
            if let f = Self.forceLook { return (f, Ink.color(f.white ? 1 : Ink.darkest)) }
            let c = Ink.scores(s)
            var white = prev.white
            if white, c.dark > c.light + Ink.margin { white = false } else if !white, c.light > c.dark + Ink.margin { white = true }
            let l = Ink.look(s, white: white)
            return (l, Ink.ink(s, l))
        }
        var look = t.start
        var col = NSColor(cgColor: t.color) ?? .black
        var runs: [(NSRange, NSColor)] = []
        var seen: [(rect: CGRect, look: ShotLook)] = []   // 看得见的字：在哪（字框里的坐标）、底下垫什么
        var i = 0
        while i < ns.length {
            let r = ns.rangeOfComposedCharacterSequence(at: i)
            i = NSMaxRange(r)
            if ns.substring(with: r).rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted) != nil {   // 空格、回车不看，跟前一个字
                let b = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: tc).offsetBy(dx: tvf.minX, dy: tvf.minY)
                if let j = judge(b, after: look) { look = j.look; col = j.color }
                seen.append((b, look))
            }
            if let last = runs.last, last.1 == col { runs[runs.count - 1].0.length += r.length } else { runs.append((r, col)) }
        }
        st.beginEditing()
        for (r, c) in runs { st.addAttribute(.foregroundColor, value: c, range: r) }
        st.endEditing()
        let at = t.tv.selectedRange().location
        t.tv.insertionPointColor = at > 0 ? st.attribute(.foregroundColor, at: min(at, st.length) - 1, effectiveRange: nil) as? NSColor ?? .black
                                          : NSColor(cgColor: t.color) ?? .black

        // 玻璃：一行一条，最上一条伸到玻璃上边外、最下一条到下边外；一条里每个字一块，从两个字中间分开，头尾伸到左右两边外
        // （外边被圆角裁掉，蒙版糊开的过渡只留在里面）；一行后面空着的、整行空着的，按一个字宽一格照样看底色配
        var lines: [CGRect] = []
        lm.enumerateLineFragments(forGlyphRange: lm.glyphRange(for: tc)) { r, _, _, _, _ in lines.append(r.offsetBy(dx: tvf.minX, dy: tvf.minY)) }
        var segs: [ShotTyping.Seg] = []
        var lastOf: [Bool: Int] = [:]   // 深色、浅色两层各自上一块是第几个：一样的接着并上
        func put(_ r: CGRect, _ l: ShotLook) {
            for (dark, op) in l.layers {
                if let k = lastOf[dark], segs[k].op == op, segs[k].rect.minY == r.minY, segs[k].rect.maxX == r.minX {
                    segs[k].rect.size.width = r.maxX - segs[k].rect.minX
                } else {
                    segs.append(.init(rect: r, dark: dark, op: op))
                    lastOf[dark] = segs.count - 1
                }
            }
        }
        var carry = t.start
        let cell = t.font.pointSize
        for (k, l) in lines.enumerated() {
            let y0 = k == 0 ? -out : l.minY, y1 = k == lines.count - 1 ? size.height + out : l.maxY
            let mine = seen.filter { $0.rect.midY > l.minY && $0.rect.midY < l.maxY }
            // 这一行的字后面还空着几格（不到大半格就算在最后一个字上）
            let from = mine.last?.rect.maxX ?? 0
            let n = size.width - from > cell * 0.75 ? max(1, Int(((size.width - from) / cell).rounded())) : 0
            let w = n > 0 ? (size.width - from) / CGFloat(n) : 0
            for (j, g) in mine.enumerated() {
                let x0 = j == 0 ? -out : (mine[j - 1].rect.maxX + g.rect.minX) / 2
                let x1 = j < mine.count - 1 ? (g.rect.maxX + mine[j + 1].rect.minX) / 2 : n > 0 ? from : size.width + out
                put(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), g.look)
            }
            if let last = mine.last { carry = last.look }
            var prev = carry
            for j in 0..<n {
                let x0 = j == 0 && mine.isEmpty ? -out : from + CGFloat(j) * w, x1 = j == n - 1 ? size.width + out : from + CGFloat(j + 1) * w
                if let g = judge(CGRect(x: from + CGFloat(j) * w, y: l.minY, width: w, height: l.height), after: prev) { prev = g.look }
                put(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), prev)
            }
        }
        if segs.isEmpty { segs = whole }
        if t.pane.rootView.segs != segs { t.pane.rootView = ShotTyping.Pane(radius: t.radius, segs: segs) }
    }

    /// 一行最宽多少：到截图右边（留出玻璃的边）
    private func typingWidth(_ t: ShotTyping) -> CGFloat { max(t.font.pointSize * 2, imageRect.width - 3 - t.pad.width - t.left) }
    /// 字第一行顶上在截图里的哪儿：往下超出截图就整段往上挪（挪到顶为止）
    private func typingTop(_ t: ShotTyping, _ h: CGFloat) -> CGFloat { min(imageRect.height - 3 - t.pad.height, max(t.anchor, 3 + t.pad.height + h)) }

    /// 按字有多大摆好玻璃和字框（对齐到屏幕像素，取下来的图不发虚）；放大了跟着截图一起放大
    private func placeTyping() { if let t = typing { layoutTyping(t) } }
    private func layoutTyping(_ t: ShotTyping) {
        let w = typingWidth(t), pad = t.pad, bs = window?.backingScaleFactor ?? 2
        t.tv.frame.size.width = w   // 先定宽，按这个宽排版
        let u = t.used
        let top = typingTop(t, u.height)
        func px(_ v: CGFloat) -> CGFloat { (v * bs).rounded() / bs }
        let x0 = px(t.left - pad.width), y0 = px(top - u.height - pad.height)
        let label = CGRect(x: x0, y: y0, width: px(t.left + max(u.width, t.font.pointSize * 0.5) + pad.width) - x0, height: px(top + pad.height) - y0)
        t.label = label
        let r = label.offsetBy(dx: imageRect.minX, dy: imageRect.minY)
        t.host.frame = CGRect(x: r.minX * zoom + pan.x, y: r.minY * zoom + pan.y, width: r.width * zoom, height: r.height * zoom)
        t.host.bounds = CGRect(origin: .zero, size: r.size)
        t.pane.frame = t.host.bounds
        t.shade.frame = t.host.bounds
        t.shade.ring.fit(r.size, radius: t.radius, k: t.font.pointSize / 16)
        t.tv.frame = CGRect(x: t.left - label.minX, y: label.maxY - top, width: w, height: u.height)
        recolorTyping(t)
    }

    /// ⌘+ ⌘-：正在打的这段字大一档、小一档（这张截图后面再写的也用这个大小）
    private func resizeText(_ d: Int) {
        guard let t = typing else { return }
        let all = Self.textSizes, i = all.firstIndex(of: textSize) ?? 3, j = min(max(i + d, 0), all.count - 1)
        guard j != i else { return }
        textSize = all[j]
        t.setFont(textFont(textSize))
        layoutTyping(t)
        t.poke()
    }

    /// 这段字写完：收起光标，按屏幕上看到的样子（玻璃连同字）取下来留在图上（算一笔，⌘Z 能撤）；什么都没写就不要了
    private func endTyping() {
        guard let t = typing else { return }
        typing = nil
        t.stop()
        if t.tv.hasMarkedText() { t.tv.unmarkText() }   // 输入法还在拼的，拼了多少算多少
        if let st = t.tv.textStorage {   // 末尾的空格、空行不要
            var n = st.length
            let ns = st.string as NSString
            while n > 0, let u = UnicodeScalar(ns.character(at: n - 1)), CharacterSet.whitespacesAndNewlines.contains(u) { n -= 1 }
            if n < st.length { st.deleteCharacters(in: NSRange(location: n, length: st.length - n)) }
        }
        window?.makeFirstResponder(self)
        t.tv.isEditable = false
        t.tv.isSelectable = false
        guard let st = t.tv.textStorage, st.length > 0 else { t.host.removeFromSuperview(); return }
        layoutTyping(t)
        let text = ShotText(NSAttributedString(attributedString: st), label: t.label, pad: t.pad, width: typingWidth(t),
                            left: t.left, anchor: t.anchor, size: textSize, color: t.color, start: t.start, radius: t.radius, shade: t.font.pointSize / 16)
        lastText = (text, NSEvent.mouseLocation)
        let l = ShotTextLayer(text, scale: window?.backingScaleFactor ?? 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marksLayer.addSublayer(l)
        CATransaction.commit()
        push(ShotMark(kind: .text(text), layer: l))
        capturing += 1
        let host = t.host
        let done: (CGImage?) -> Void = { [weak self] img in
            text.seen = img
            l.show()
            host.removeFromSuperview()
            guard let self else { return }
            self.capturing -= 1
            if self.capturing == 0, let a = self.closing { self.closing = nil; self.onFinish?(a) }
        }
        guard let w = window, let screen = w.screen else { done(nil); return }
        let rect = w.convertToScreen(convert(host.frame, to: nil))
        // 光标收掉、画面刷新了再取（取的是屏幕上看到的样子，系统的玻璃只有这样才进得了图）
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { AreaPicker.captureSeen(rect, on: screen, done: done) }
    }

    // MARK: 画

    private func begin(_ p: CGPoint, _ s: Source) {
        endTyping()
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
            case .text(let t):
                guard strokes else { break }
                t.draw(ctx, shadow: true)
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

    /// 压图放后台（整屏的大图要零点几秒），好了回主线程放剪贴板
    func copy() {
        let img = image, dpi = 72 * CGFloat(image.width) / base.width
        let stamp = NSPasteboard.general.changeCount   // 压图这会儿人又拷了别的：不盖掉刚拷的
        DispatchQueue.global(qos: .userInitiated).async {
            let png = Shot.png(img, dpi: dpi)
            let tiff = NSBitmapImageRep(cgImage: img).tiffRepresentation(using: .lzw, factor: 0)
            DispatchQueue.main.async {
                let pb = NSPasteboard.general
                guard let png, pb.changeCount == stamp else { return }
                pb.clearContents()
                let item = NSPasteboardItem()
                item.setData(png, forType: .png)
                if let tiff { item.setData(tiff, forType: .tiff) }
                pb.writeObjects([item])
            }
        }
    }

    func save() {
        Shot.copyAndSave(image, scale: CGFloat(image.width) / base.width)
    }

    func ask() {
        let img = image, dpi = 72 * CGFloat(image.width) / base.width
        DispatchQueue.global(qos: .userInitiated).async {
            guard let png = Shot.png(ShotCanvas.eight(img), dpi: dpi) else { return }
            DispatchQueue.main.async { AskAI.shared.ask(png: png) }
        }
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
