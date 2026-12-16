// 设置：只留必须由人决定的几项：要不要代替系统自带的启动台 / ⌘空格 / ⌘Tab、键盘映射、登录时打开、排列
import AppKit
import SwiftUI
import Carbon
import ServiceManagement
import CoreImage

struct SettingsData: Codable, Equatable {
    var replaceSystem = true     // 代替系统启动台：程序坞图标换成自己，接管捏合 / 张开手势
    var didTakeOver = false      // 第一次运行时已经问过、替换过
    var switcherOn = true        // 代替系统的 ⌘Tab
    var switcherPreview = true   // ⌘Tab 选到哪个 App，面板下面摆出它的窗口
    var spotlightOn = true       // 快捷键打开启动台+ 搜索（默认 ⌘空格，代替系统聚焦）
    var keyMapOn = true          // 键盘映射一直开着，没有开关（2026-12-13 我定的），这一项永远是 true。新装时列表里只有「大写锁定 → 大写锁定」，换成自己 = 不改，键盘原样
    var keyMaps = SettingsData.defaultKeyMaps   // 改哪些键
    var hotKeyCode = 49          // 快捷键：按键（49 = 空格）
    var hotKeyMods = 256         // 快捷键：修饰键（Carbon 写法，256 = ⌘）
    var askedPermissions = false // 已经统一请求过权限
    var askedLogin = false       // 已经问过要不要登录时自动打开
    var defaultLayoutDone = false // 排列已经是「新装用默认布局」这一版之后的了（新装时记下；老用户更新后先备份、换成默认布局再记下，只做一次）
    var guideDismissed = ""      // 在哪个版本点过权限引导的「以后再说」（这个版本里不再自动弹）
    var seenVersion = ""         // 看过向导的版本（新装打开欢迎页、更新后打开向导时记下）；和现在的版本不一样 = 刚换了新版，打开时弹一次向导
    var showMenuBar = false      // 默认关：启动台一打开就让系统把菜单栏藏起来（全屏）；打开后让系统显示菜单栏
    var searchOff: [String] = [] // ⌘空格 搜索里关掉的种类（SpotKind），新加的种类默认打开
    var searchHiddenApps: [String] = []   // 搜索时不显示的 App（按 App 身份记，没有身份的记路径）
    var searchHiddenExts: [String] = []   // 搜索时不显示的文件后缀（小写、不带点，比如 py）；默认一个都不屏蔽
    var clipHotOn = true         // 「最近拷贝」一直开着，没有开关（2026-12-13 我定的），只有快捷键能改；这一项永远是 true
    var clipHotCode = 9          // 最近拷贝的快捷键：按键（9 = V）
    var clipHotMods = 2048       // 最近拷贝的快捷键：修饰键（Carbon 写法，2048 = ⌥）
    var askOn = false            // 问 AI（默认关：要先填自己的 AI 接口）：截图后点「问 ✦ AI」、搜索框里选「问 AI」
    var askHotCode = 19          // 框一块直接问 AI 小窗的快捷键：按键（19 = 2）
    var askHotMods = 768         // 框一块直接问 AI 小窗的快捷键：修饰键（768 = ⇧⌘）
    var shotOn = true            // 截图（默认 ⇧⌘4，代替系统的「截取所选部分」）：框一块或点一个窗口，原地画框、箭头、圈、马赛克，好了拷贝并存进「下载」里的「截图」文件夹
    var shotHotCode = 21         // 截图的快捷键：按键（21 = 4）
    var shotHotMods = 768        // 截图的快捷键：修饰键（768 = ⇧⌘）
    var askApp = ""              // 问 AI 用什么问：空 = API 小窗（自己填的 AI 接口），否则是本机一个 AI App 的身份（Claude、ChatGPT、豆包等）
    var askFirst = false         // 搜索框里打的字：false =「在网上搜索」排在「问 AI」上面，true = 反过来
    var moreIcons = false        // 每页图标：false = 标准 7 列 × 5 行（和系统原版一样），true = 更多 8 列 × 5 行
    var pageCols: Int { moreIcons ? 8 : 7 }
    static let pageRows = 5

    /// 打开键盘映射时带的示范那一条：大写锁定 → 回车（开关默认关着，不打开不生效）
    static let defaultKeyMaps = [KeyMap(from: KeyRemap.capsLock, to: KeyRemap.capsLock)]   // 摆一条不改的当起步，点右边那个键就能换
    static let maxKeyMaps = 5

    private enum OldKeys: String, CodingKey { case capsOn, capsTo, pageCols, pageRows }

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = SettingsData()
        replaceSystem = try c.decodeIfPresent(Bool.self, forKey: .replaceSystem) ?? def.replaceSystem
        didTakeOver = try c.decodeIfPresent(Bool.self, forKey: .didTakeOver) ?? def.didTakeOver
        switcherOn = try c.decodeIfPresent(Bool.self, forKey: .switcherOn) ?? def.switcherOn
        switcherPreview = try c.decodeIfPresent(Bool.self, forKey: .switcherPreview) ?? def.switcherPreview
        spotlightOn = try c.decodeIfPresent(Bool.self, forKey: .spotlightOn) ?? def.spotlightOn
        keyMapOn = try c.decodeIfPresent(Bool.self, forKey: .keyMapOn) ?? def.keyMapOn
        keyMaps = try c.decodeIfPresent([KeyMap].self, forKey: .keyMaps) ?? def.keyMaps
        // 以前只有「大写锁定键换成…」一项：搬进改键列表
        let old = try d.container(keyedBy: OldKeys.self)
        if !c.contains(.keyMaps), let on = try old.decodeIfPresent(Bool.self, forKey: .capsOn) {
            keyMapOn = on
            keyMaps = !on ? def.keyMaps : [KeyMap(from: KeyRemap.capsLock, to: 0x700000000 + (try old.decodeIfPresent(Int.self, forKey: .capsTo) ?? 0x28))]
        }
        // 以前有开关：关着的人键盘要保持原样，列表换回那条不改的；之后一律算开着
        if !keyMapOn { keyMaps = def.keyMaps }
        keyMapOn = true
        hotKeyCode = try c.decodeIfPresent(Int.self, forKey: .hotKeyCode) ?? def.hotKeyCode
        hotKeyMods = try c.decodeIfPresent(Int.self, forKey: .hotKeyMods) ?? def.hotKeyMods
        askedPermissions = try c.decodeIfPresent(Bool.self, forKey: .askedPermissions) ?? def.askedPermissions
        askedLogin = try c.decodeIfPresent(Bool.self, forKey: .askedLogin) ?? def.askedLogin
        defaultLayoutDone = try c.decodeIfPresent(Bool.self, forKey: .defaultLayoutDone) ?? def.defaultLayoutDone
        guideDismissed = try c.decodeIfPresent(String.self, forKey: .guideDismissed) ?? def.guideDismissed
        seenVersion = try c.decodeIfPresent(String.self, forKey: .seenVersion) ?? def.seenVersion
        showMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showMenuBar) ?? def.showMenuBar
        searchOff = (try c.decodeIfPresent([String].self, forKey: .searchOff) ?? def.searchOff).filter { SpotKind(rawValue: $0) != nil }   // 已经没有的种类不留
        searchHiddenApps = try c.decodeIfPresent([String].self, forKey: .searchHiddenApps) ?? def.searchHiddenApps
        searchHiddenExts = try c.decodeIfPresent([String].self, forKey: .searchHiddenExts) ?? def.searchHiddenExts
        clipHotOn = true   // 以前有开关时关过的、备份里关着的，都算开着
        clipHotCode = try c.decodeIfPresent(Int.self, forKey: .clipHotCode) ?? def.clipHotCode
        clipHotMods = try c.decodeIfPresent(Int.self, forKey: .clipHotMods) ?? def.clipHotMods
        askOn = try c.decodeIfPresent(Bool.self, forKey: .askOn) ?? def.askOn
        askFirst = try c.decodeIfPresent(Bool.self, forKey: .askFirst) ?? def.askFirst
        askHotCode = try c.decodeIfPresent(Int.self, forKey: .askHotCode) ?? def.askHotCode
        askHotMods = try c.decodeIfPresent(Int.self, forKey: .askHotMods) ?? def.askHotMods
        askApp = try c.decodeIfPresent(String.self, forKey: .askApp) ?? def.askApp
        shotOn = try c.decodeIfPresent(Bool.self, forKey: .shotOn) ?? def.shotOn
        shotHotCode = try c.decodeIfPresent(Int.self, forKey: .shotHotCode) ?? def.shotHotCode
        shotHotMods = try c.decodeIfPresent(Int.self, forKey: .shotHotMods) ?? def.shotHotMods
        // 以前能自己选几列几行：比 7×5 多的算「更多」
        let oldCols = try old.decodeIfPresent(Int.self, forKey: .pageCols) ?? 7, oldRows = try old.decodeIfPresent(Int.self, forKey: .pageRows) ?? 5
        moreIcons = try c.decodeIfPresent(Bool.self, forKey: .moreIcons) ?? (oldCols > 7 || oldRows > 5)
    }
}

/// 打开启动台+ 的快捷键：怎么显示、和底层按键的对应
enum HotKeyText {
    static let isDefault = { (code: Int, mods: Int) in code == 49 && mods == cmdKey }
    static func text(code: Int, mods: Int) -> String {
        var s = ""
        if mods & controlKey != 0 { s += "⌃" }
        if mods & optionKey != 0 { s += "⌥" }
        if mods & shiftKey != 0 { s += "⇧" }
        if mods & cmdKey != 0 { s += "⌘" }
        return s + key(code)
    }
    static func key(_ code: Int) -> String {
        let named: [Int: String] = [49: L("空格", "Space", "Espacio", "مسافة"), 36: "↩", 48: "⇥", 51: "⌫", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                    122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let n = named[code] { return n }
        // 按当前键盘布局把按键换成字符
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "#\(code)" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0, len = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let st = data.withUnsafeBytes { raw -> OSStatus in
            UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
        }
        return st == noErr && len > 0 ? String(utf16CodeUnits: chars, count: len).uppercased() : "#\(code)"
    }
    static func carbon(_ f: NSEvent.ModifierFlags) -> Int {
        (f.contains(.command) ? cmdKey : 0) | (f.contains(.shift) ? shiftKey : 0) | (f.contains(.option) ? optionKey : 0) | (f.contains(.control) ? controlKey : 0)
    }
    static func cgFlags(_ mods: Int) -> CGEventFlags {
        var f: CGEventFlags = []
        if mods & cmdKey != 0 { f.insert(.maskCommand) }
        if mods & shiftKey != 0 { f.insert(.maskShift) }
        if mods & optionKey != 0 { f.insert(.maskAlternate) }
        if mods & controlKey != 0 { f.insert(.maskControl) }
        return f
    }
}

/// 设置里按键的按钮（快捷键、改键都用它，样子一样）：显示按键，点一下开始录，再点一下取消
struct KeyButton: View {
    let title: String
    let recording: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).frame(minWidth: 130)
                .foregroundStyle(recording ? Color.accentColor : Color.primary)
        }
    }
}

/// 录快捷键：点一下，按下新的组合键（要带 ⌘ ⌥ ⌃ 之一）；Esc 或再点一下取消。
/// 打开搜索、打开最近拷贝、截图三个快捷键都用它（code / mods 指向哪两项设置）
struct HotKeyRecorder: View {
    @ObservedObject var settings: AppSettings
    let controller: Controller
    var code: WritableKeyPath<SettingsData, Int> = \.hotKeyCode
    var mods: WritableKeyPath<SettingsData, Int> = \.hotKeyMods
    var defCode = 49
    var defMods = cmdKey
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            if !recording && (settings.data[keyPath: code] != defCode || settings.data[keyPath: mods] != defMods) {
                Button(L("恢复 ", "Reset to ", "Restablecer ", "إعادة إلى ") + HotKeyText.text(code: defCode, mods: defMods)) {
                    var d = settings.data
                    d[keyPath: code] = defCode
                    d[keyPath: mods] = defMods
                    settings.data = d
                }
                .buttonStyle(.borderless)
            }
            KeyButton(title: recording ? L("按下新的快捷键…", "Press new shortcut…", "Pulsa el nuevo atajo…", "اضغط الاختصار الجديد…") : HotKeyText.text(code: settings.data[keyPath: code], mods: settings.data[keyPath: mods]),
                      recording: recording) { recording ? stop() : start() }
        }
        .onDisappear { if recording { stop() } }
        .onReceive(NotificationCenter.default.publisher(for: .settingsPaneLeft)) { _ in if recording { stop() } }
    }

    private func start() {
        recording = true
        KeyTap.shared.recording = true
        HotKeys.unregister(130)   // 录的时候别被现在的快捷键截走
        HotKeys.unregister(131)
        HotKeys.unregister(132)
        HotKeys.unregister(133)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            let m = HotKeyText.carbon(e.modifierFlags)
            guard m & (cmdKey | optionKey | controlKey) != 0 else { NSSound.beep(); return nil }
            var d = settings.data
            d[keyPath: code] = Int(e.keyCode)
            d[keyPath: mods] = m
            settings.data = d
            stop()
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
        KeyTap.shared.recording = false
        controller.applySpotlight()
        controller.applyClipKey()
        controller.applyAsk()
        controller.applyShotKey()
    }
}

/// 键盘映射列表：每行「[⇪ 大写锁定] 换成 [↩ 回车]」，两边都是按钮，点哪边按下新的键就改哪边；
/// 下面只有一个「添加…」：先按要改的键，再按换成的键，最多 5 条。录键时任何键都算数（Esc 也能当目标），再点一下按钮取消
struct KeyMapEditor: View {
    @ObservedObject var settings: AppSettings
    var inline = false   // 欢迎页里：一行排开「[改哪个键] 换成 [换成什么] ⊖」（设置里是左右两头对齐的表单行）
    private enum Rec: Equatable { case from, fromOf(Int), to(Int) }   // 正在录：新加的键 / 某条换成别的键 / 某个键换成什么
    @State private var rec: Rec?
    @State private var monitor: Any?
    @State private var half: Int?   // 点「添加…」刚加上、还没选换成什么的那条

    var body: some View {
        ForEach(settings.data.keyMaps, id: \.from) { m in
            if inline {
                HStack(spacing: 8) {
                    KeyButton(title: rec == .fromOf(m.from) ? pressKey : KeyRemap.name(m.from),
                              recording: rec == .fromOf(m.from)) { toggle(.fromOf(m.from)) }
                    Text(L("换成", "→", "→", "←")).foregroundStyle(.secondary)
                    KeyButton(title: rec == .to(m.from) ? pressKey : KeyRemap.name(m.to),
                              recording: rec == .to(m.from)) { toggle(.to(m.from)) }
                    Button { remove(m.from) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).help(L("删除这条映射", "Remove", "Eliminar", "إزالة"))
                    Spacer(minLength: 0)
                }
            } else {
            LabeledContent {
                HStack(spacing: 8) {
                    Button { remove(m.from) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).help(L("删除这条映射", "Remove", "Eliminar", "إزالة"))
                    KeyButton(title: rec == .to(m.from) ? pressKey : KeyRemap.name(m.to),
                              recording: rec == .to(m.from)) { toggle(.to(m.from)) }
                }
            } label: {
                HStack(spacing: 8) {
                    KeyButton(title: rec == .fromOf(m.from) ? pressKey : KeyRemap.name(m.from),
                              recording: rec == .fromOf(m.from)) { toggle(.fromOf(m.from)) }
                    Text(L("换成", "→", "→", "←"))
                }
            }
            }
        }
        let full = settings.data.keyMaps.count >= SettingsData.maxKeyMaps && rec != .from
        HStack {
            KeyButton(title: rec == .from ? L("按下要改的键…", "Press the key to remap…", "Pulsa la tecla que quieres cambiar…", "اضغط المفتاح المراد تغييره…")
                          : full ? L("最多 \(SettingsData.maxKeyMaps) 个", "Up to \(SettingsData.maxKeyMaps)", "Máximo \(SettingsData.maxKeyMaps)", "\(SettingsData.maxKeyMaps) كحد أقصى")
                          : L("添加…", "Add…", "Añadir…", "إضافة…"),
                      recording: rec == .from) { toggle(.from) }
                .disabled(full)
            Spacer()
        }
        .onDisappear { stop() }
        .onReceive(NotificationCenter.default.publisher(for: .settingsPaneLeft)) { _ in stop() }
    }

    private var pressKey: String { L("按下新的键…", "Press a key…", "Pulsa una tecla…", "اضغط مفتاحًا…") }

    private func toggle(_ r: Rec) {
        if rec == r { stop(); return }
        stop()
        rec = r
        KeyTap.shared.recording = true
        KeyRemap.beginRecording()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            guard let hid = KeyRemap.hid(e) else { return e.type == .keyDown ? nil : e }
            got(hid)
            return nil
        }
    }

    private func got(_ hid: Int) {
        guard let r = rec else { return }
        var d = settings.data
        switch r {
        case .from:
            // 已经改过的键：直接接着改它换成什么
            if !d.keyMaps.contains(where: { $0.from == hid }) { d.keyMaps.append(KeyMap(from: hid, to: hid)); half = hid }
            rec = .to(hid)
            settings.data = d   // 录键中不会真的去改，录完才生效
            return
        case .fromOf(let old):
            // 这一条改成别的键；别的条已经在改这个键的，让给这一条
            if hid != old {
                d.keyMaps.removeAll { $0.from == hid }
                if let i = d.keyMaps.firstIndex(where: { $0.from == old }) { d.keyMaps[i].from = hid }
            }
        case .to(let from):
            if let i = d.keyMaps.firstIndex(where: { $0.from == from }) { d.keyMaps[i].to = hid }
            half = nil   // 选完了：换成自己也留着（= 不改）
        }
        stop()
        settings.data = d
    }

    private func remove(_ from: Int) {
        stop()
        settings.data.keyMaps.removeAll { $0.from == from }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        guard rec != nil else { return }
        rec = nil
        KeyTap.shared.recording = false
        // 中途取消的半条（还没选换成什么）不留
        if let h = half { settings.data.keyMaps.removeAll { $0.from == h && $0.to == h } }
        half = nil
        KeyRemap.endRecording()
        KeyRemap.apply(settings.data.keyMapOn, settings.data.keyMaps)
    }
}

/// 登录 Mac 时自动打开（系统设置 → 通用 → 登录项）
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    /// 打开或关闭；系统要求用户确认时，直接打开「登录项」设置页
    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Store.log("登录时打开设置失败：\(error.localizedDescription)")
        }
        if on && SMAppService.mainApp.status == .requiresApproval { DispatchQueue.main.async { SMAppService.openSystemSettingsLoginItems() } }
    }
}

/// 设置窗口、权限引导里要问系统的状态（权限、登录时打开、上次检查更新）：问系统要时间，
/// 所以只在窗口看得见时每秒在后台问一次，变了才刷新界面；窗口关了、缩进程序坞、被完全挡住就不问
final class SettingsStatus: ObservableObject {
    static let shared = SettingsStatus()
    @Published private(set) var perms: [String: Bool]   // 权限名 → 允许了没有；这台电脑不需要的不在里面
    @Published private(set) var loginOn: Bool
    @Published private(set) var lastCheck: Date?
    private var watchers = Set<String>()
    private var timer: Timer?
    private var busy = false
    private var loginPending = 0   // 正在改登录项：改完之前不拿系统的旧状态盖回去
    private let queue = DispatchQueue(label: "qdt.status", qos: .utility)

    private init() {
        perms = Self.check(Permissions.items)
        loginOn = LoginItem.isOn
        lastCheck = Updater.lastCheck
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.watchers.isEmpty == false { self?.refresh() }
        }
    }

    private static func check(_ items: [Permissions.Item]) -> [String: Bool] {
        var out: [String: Bool] = [:]
        for i in items { if let ok = i.ok() { out[i.name] = ok } }
        return out
    }

    /// 谁在看（设置窗口、权限引导）：有人看就每秒问一次，没人看就停
    func watch(_ who: String, _ on: Bool) {
        if on { watchers.insert(who) } else { watchers.remove(who) }
        guard !watchers.isEmpty else { timer?.invalidate(); timer = nil; return }
        refresh()
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 剪贴板那一项在主线程问，其余的在后台问
    func refresh() {
        guard !busy else { return }
        busy = true
        let onMain = Self.check(Permissions.items.filter { $0.onMain })
        queue.async {
            let rest = Self.check(Permissions.items.filter { !$0.onMain })
            let login = LoginItem.isOn
            let last = Updater.lastCheck
            DispatchQueue.main.async {
                self.busy = false
                let p = onMain.merging(rest) { a, _ in a }
                if p != self.perms { self.perms = p }
                if self.loginPending == 0 && login != self.loginOn { self.loginOn = login }
                if last != self.lastCheck { self.lastCheck = last }
            }
        }
    }

    /// 开关马上动，系统那边在后台改（要等系统回话，放主线程上开关会顿一下）
    func setLogin(_ on: Bool) {
        loginOn = on
        loginPending += 1
        queue.async {
            LoginItem.set(on)
            DispatchQueue.main.async {
                self.loginPending -= 1
                self.refresh()
            }
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    var onChange: (() -> Void)?

    @Published var data: SettingsData {
        didSet {
            guard data != oldValue else { return }
            save()
            onChange?()
        }
    }

    init() {
        if let d = try? Data(contentsOf: Store.settingsURL), let v = try? JSONDecoder().decode(SettingsData.self, from: d) {
            data = v
        } else {
            data = SettingsData()
        }
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try enc.encode(data).write(to: Store.settingsURL, options: .atomic) }
        catch { Store.log("保存设置失败：\(error.localizedDescription)") }
    }
}

// MARK: - 全局快捷键（不需要任何权限）

/// 可以同时注册多个全局快捷键；按下时直接在主线程回调（不排队，响应最快）
enum HotKeys {
    private static var handler: EventHandlerRef?
    private static var refs: [UInt32: EventHotKeyRef] = [:]
    private static var actions: [UInt32: () -> Void] = [:]

    @discardableResult
    static func register(_ id: UInt32, code: UInt32, mods: UInt32, _ action: @escaping () -> Void) -> Bool {
        unregister(id)
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                if Stall.catchingUp { return noErr }   // 卡住那会儿按的：系统已经处理过了，不再补做
                HotKeys.actions[hk.id]?()
                return noErr
            }, 1, &spec, nil, &handler)
        }
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(code, mods, EventHotKeyID(signature: OSType(0x5144_5448), id: id),
                                     GetEventDispatcherTarget(), 0, &ref)
        guard st == noErr, let ref else { return false }
        refs[id] = ref
        actions[id] = action
        return true
    }

    static func unregister(_ id: UInt32) {
        if let r = refs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
        actions[id] = nil
    }
}

// MARK: - 设置窗口

/// 设置的分类（左边一栏）
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, search, ask, permissions, donate, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return L("通用", "General", "General", "عام")
        case .search: return L("搜索", "Search", "Búsqueda", "البحث")
        case .ask: return L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي")
        case .permissions: return L("权限", "Permissions", "Permisos", "الأذونات")
        case .donate: return L("赞助", "Sponsor", "Patrocinio", "الرعاية")
        case .about: return L("关于", "About", "Acerca de", "حول")
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .search: return "magnifyingglass"
        case .ask: return "sparkles"
        case .permissions: return "hand.raised.fill"
        case .donate: return "heart.fill"
        case .about: return "info"
        }
    }
    var color: Color {
        switch self {
        case .general, .about: return .gray
        case .search, .permissions: return .blue
        case .ask: return .purple
        case .donate: return .pink
        }
    }
    /// 菜单栏菜单里用的小图标：和设置左边一栏的彩色小方块一样
    var menuIcon: NSImage { Self.menuIcon(symbol, color) }
    static func menuIcon(_ symbol: String, _ color: Color) -> NSImage {
        let side: CGFloat = 16
        let base = NSColor(color)
        // 图形涂成白色，镂空的地方照样透出底色
        let white = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
            .map { s in
                NSImage(size: s.size, flipped: false) { r in
                    s.draw(in: r)
                    NSColor.white.set()
                    r.fill(using: .sourceAtop)
                    return true
                }
            }
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            let box = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
            NSGradient(starting: base.highlight(withLevel: 0.2) ?? base, ending: base)?.draw(in: box, angle: -90)
            if let s = white {
                let sz = s.size
                s.draw(in: NSRect(x: (side - sz.width) / 2, y: (side - sz.height) / 2, width: sz.width, height: sz.height))
            }
            return true
        }
    }
}

/// 设置窗口现在在哪一栏（菜单里的「关于启动台+」直接打开「关于」）
final class SettingsNav: ObservableObject {
    static let shared = SettingsNav()
    @Published var pane: SettingsPane? = .general
}

/// 系统设置那种彩色小方块图标
struct PaneIcon: View {
    let pane: SettingsPane
    var body: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(pane.color.gradient))
    }
}

/// 设置窗口：和 macOS 27 的系统设置一样，左边分类，右边内容（多了就上下滚动）
struct SettingsView: View {
    let settings: AppSettings
    let controller: Controller
    @ObservedObject private var nav = SettingsNav.shared

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $nav.pane) { p in
                Label { Text(p.title) } icon: { PaneIcon(pane: p) }
                    .tag(p)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            let p = nav.pane ?? .general
            PaneHost(pane: p) { pane in AnyView(SettingsPaneView(pane: pane, settings: settings, controller: controller)) }
                .ignoresSafeArea()
                .navigationTitle(p.title)
        }
        // 窗口背景用系统默认的（和系统设置 App 一样：左边栏是系统玻璃，右边是系统窗口底色），不另外铺玻璃：
        // 整块铺液态玻璃时，系统液态玻璃调成「透明」的电脑上背后的东西全透出来，字都看不清
        .frame(minWidth: 680, minHeight: 420)
    }
}

extension Notification.Name {
    /// 设置换了一页、或者窗口关了：正在录的快捷键 / 改键停下来
    static let settingsPaneLeft = Notification.Name("qdt.settingsPaneLeft")
}

/// 设置右边的内容：每一页第一次打开时搭好就留着（和系统设置一样），切回来直接显示，不用从头重新搭；
/// 窗口打开后趁空闲把其他几页也先搭好，第一次点过去也不用等
struct PaneHost: NSViewRepresentable {
    let pane: SettingsPane
    let make: (SettingsPane) -> AnyView
    func makeNSView(context: Context) -> PaneContainer { PaneContainer(make: make) }
    func updateNSView(_ v: PaneContainer, context: Context) { v.show(pane) }
}

final class PaneContainer: NSView {
    private let make: (SettingsPane) -> AnyView
    private var hosts: [SettingsPane: NSHostingView<AnyView>] = [:]
    private var current: SettingsPane?
    private var warming = false

    init(make: @escaping (SettingsPane) -> AnyView) {
        self.make = make
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func host(_ p: SettingsPane) -> NSHostingView<AnyView> {
        if let h = hosts[p] { return h }
        let h = NSHostingView(rootView: make(p))
        h.sizingOptions = []
        h.autoresizingMask = [.width, .height]
        hosts[p] = h
        return h
    }

    /// 换页：搭好的页从窗口里拿下来留着（不在窗口里的页不接按键，比如「搜索」页的 ⌘A、删除键），要用时放回去
    func show(_ p: SettingsPane) {
        guard p != current else { return }
        if let c = current {
            hosts[c]?.removeFromSuperview()
            NotificationCenter.default.post(name: .settingsPaneLeft, object: nil)
        }
        let h = host(p)
        h.frame = bounds
        addSubview(h)
        current = p
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { warm() }
    }

    /// 一页一页先搭好：只在人停手的时候搭（0.6 秒没点、没滚、没打字），每页之间歇一下，不和人抢
    private func warm() {
        guard !warming else { return }
        warming = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.warming = false
            guard let w = self.window, w.isVisible,
                  let p = SettingsPane.allCases.first(where: { self.hosts[$0] == nil }) else { return }
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            if idle > 0.6 && NSEvent.pressedMouseButtons == 0 {
                let h = self.host(p)
                h.frame = self.bounds
                h.alphaValue = 0
                self.addSubview(h, positioned: .below, relativeTo: nil)
                h.layoutSubtreeIfNeeded()
                h.removeFromSuperview()
                h.alphaValue = 1
            }
            self.warm()
        }
    }
}

/// 设置右边的一页
struct SettingsPaneView: View {
    let pane: SettingsPane
    @ObservedObject var settings: AppSettings
    let controller: Controller
    @ObservedObject private var status = SettingsStatus.shared   // 权限、登录项：在系统设置里打开后，这里自己变成「已允许」
    @State private var note = ""

    var body: some View {
        Form { content(pane) }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .textSelection(.enabled)   // 设置里的字都能选中拷贝（2026-12-12 我定的）
    }

    private var arrangeActions: [(title: String, run: () -> String)] {
        var list: [(title: String, run: () -> String)] = []
        list.append((L("备份排列和设置…", "Back Up Layout & Settings…", "Copia de disposición y ajustes…", "نسخ الترتيب والإعدادات…"), { controller.backupLayout() }))
        list.append((L("从备份恢复…", "Restore from Backup…", "Restaurar desde copia…", "الاستعادة من نسخة احتياطية…"), { controller.restoreFromBackup() }))
        list.append((L("默认布局…", "Default Layout…", "Disposición predeterminada…", "الترتيب الافتراضي…"), { controller.resetLayout() }))
        list.append((L("自适应布局…", "Arrange by Use…", "Ordenar por uso…", "الترتيب حسب الاستخدام…"), { controller.usageLayout() }))
        return list
    }

    private func arrangeButton(_ a: (title: String, run: () -> String)) -> some View {
        Button { note = a.run() } label: { Text(a.title).frame(maxWidth: .infinity) }
    }

    @ViewBuilder
    private func content(_ p: SettingsPane) -> some View {
        switch p {
        case .general:
            Section {
                Toggle(isOn: $settings.data.replaceSystem) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("启动台", "Launchpad"))
                        Text(L("拇指和三指合拢，或点程序坞图标", "Thumb-and-three-finger pinch, or the Dock icon", "Pellizco con el pulgar y tres dedos, o el icono del Dock", "ضم الإبهام وثلاثة أصابع، أو أيقونة شريط Dock"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                LabeledContent {
                    HotKeyRecorder(settings: settings, controller: controller, code: \.clipHotCode, mods: \.clipHotMods, defCode: 9, defMods: optionKey)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("最近拷贝", "Recent Copies", "Copias recientes", "النسخ الأخيرة"))
                        Text(L("空格预览，回车拷贝，按 1～9 直接拷第几条", "Space previews, Return copies, 1–9 copies that one right away", "Espacio previsualiza, Retorno copia y 1–9 copia esa directamente", "المسافة للمعاينة، وزر الرجوع للنسخ، و\u{2066}1–9\u{2069} لنسخ ذلك العنصر مباشرة"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $settings.data.shotOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("截图", "Screenshot", "Captura de pantalla", "لقطة الشاشة"))
                        Text(L("框一块或点一个窗口，直接在上面画；好了拷贝，并存进「下载」里的「截图」文件夹",
                               "Drag an area or click a window, then draw on it. Done copies it and saves it to the Screenshots folder in Downloads",
                               "Arrastra una zona o haz clic en una ventana y luego dibuja encima. Al terminar se copia y se guarda en la carpeta Capturas de pantalla de Descargas",
                               "اسحب منطقة أو انقر نافذة، ثم ارسم عليها. عند الانتهاء تُنسخ وتُحفظ في مجلد «لقطات الشاشة» داخل التنزيلات"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if settings.data.shotOn {
                    LabeledContent(L("快捷键", "Shortcut", "Atajo", "الاختصار")) {
                        HotKeyRecorder(settings: settings, controller: controller, code: \.shotHotCode, mods: \.shotHotMods, defCode: 21, defMods: shiftKey | cmdKey)
                    }
                }
                Toggle(isOn: $settings.data.switcherOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("⌘Tab 切换 App", "⌘Tab app switcher", "Selector de apps ⌘Tab", "مبدّل التطبيقات \u{2066}⌘Tab\u{2069}"))
                        Text(L("只显示有窗口的 App；切换时按 Q 强制退出", "Only apps with windows; while switching, Q force quits", "Solo apps con ventanas; al cambiar, Q fuerza la salida", "التطبيقات ذات النوافذ فقط؛ أثناء التبديل: \u{2066}Q\u{2069} لفرض الإنهاء"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if settings.data.switcherOn {
                    Toggle(isOn: $settings.data.switcherPreview) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("窗口预览", "Window previews", "Vista previa de ventanas", "معاينة النوافذ"))
                            Text(L("选到哪个 App，下面就显示它的窗口，点一下直接切到那个窗口；要「录屏与系统录音」权限",
                                   "Shows the selected app's windows below; click one to switch straight to it. Needs Screen & System Audio Recording",
                                   "Muestra debajo las ventanas de la app seleccionada; haz clic en una para ir directamente a ella. Requiere Grabación de pantalla y audio del sistema",
                                   "تعرض نوافذ التطبيق المحدد في الأسفل؛ انقر إحداها للانتقال إليها مباشرة. تتطلب إذن تسجيل الشاشة وصوت النظام"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                // 没有开关：一条「换成它自己」就是不改
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("键盘映射", "Key mapping", "Asignación de teclas", "تعيين المفاتيح"))
                    // 推荐的用法：🌐 和 Control 互换交给系统设置的「修饰键」（系统按键盘分开记，地球键那一层功能也跟着走），不放进这里的列表
                    Text(L("把一个键换成别的键，全局生效。推荐：大写锁定换成回车，再到系统设置的「修饰键」里把 🌐\u{00A0}键和 Control 互换，让 Control 在左下角。这样右手一直放在触控板上，回车和组合键都交给左手",
                           "Turn a key into another key, everywhere. Tip: make Caps Lock Return, then swap 🌐 and Control in System Settings › Modifier Keys so Control sits in the bottom-left corner. Your right hand stays on the trackpad while your left hand handles Return and shortcuts",
                           "Convierte una tecla en otra en todo el sistema. Consejo: convierte Bloq Mayús en Retorno y, en Teclas de modificación de Ajustes del Sistema, intercambia 🌐 y Control para dejar Control en la esquina inferior izquierda. Así la mano derecha se queda en el trackpad y la izquierda se encarga de Retorno y los atajos",
                           "حوّل مفتاحًا إلى مفتاح آخر في كل مكان. نصيحة: اجعل \u{2066}Caps Lock\u{2069} مفتاح الإدخال، ثم بدّل بين 🌐 و\u{2066}Control\u{2069} من «مفاتيح التعديل» في إعدادات النظام ليصبح \u{2066}Control\u{2069} في الزاوية السفلية اليسرى. هكذا تبقى يدك اليمنى على لوحة التعقب، وتتولى اليسرى الإدخال والاختصارات"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                KeyMapEditor(settings: settings)
            } header: {
                Text(L("代替系统自带的", "Replace System Features", "Sustituir funciones del sistema", "استبدال ميزات النظام"))
            } footer: {
                Text(L("远程控制、虚拟机全屏时（或在它的窗口里点一下），快捷键和 ⌘Tab 就交给那台电脑；鼠标移出它的窗口、滑到别的桌面就回到这台。",
                       "When a remote-control or VM app is full screen (or after you click in its window), the shortcut and ⌘Tab go to that computer; move the pointer out of its window, or swipe to another desktop, and they come back to this Mac.", "Cuando una app de control remoto o máquina virtual está a pantalla completa (o tras hacer clic en su ventana), el atajo y ⌘Tab van a ese ordenador; al sacar el puntero de su ventana o deslizar a otro escritorio, vuelven a este Mac.", "عندما يكون تطبيق تحكم عن بُعد أو جهاز افتراضي بملء الشاشة (أو بعد النقر في نافذته)، يذهب الاختصار و\u{2066}⌘Tab\u{2069} إلى ذلك الكمبيوتر؛ وعند إخراج المؤشر من نافذته أو التمرير إلى مكتب آخر يعودان إلى هذا الـ Mac."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Toggle(L("登录 Mac 时自动打开", "Open at login", "Abrir al iniciar sesión", "الفتح عند تسجيل الدخول"), isOn: Binding(get: { status.loginOn },
                                                                         set: { status.setLogin($0) }))
                LabeledContent {
                    Button(L("在系统设置中管理…", "Manage in System Settings…", "Gestionar en Ajustes del Sistema…", "الإدارة في إعدادات النظام…")) {
                        controller.menuIconRecheck = true
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("菜单栏图标", "Menu bar icon", "Icono de la barra de menús", "أيقونة شريط القوائم"))
                        Text(L("关掉后，在「应用程序」里再打开启动台+ 进设置", "If you turn it off, open Launchpad+ again from Applications to get to Settings", "Si lo desactivas, vuelve a abrir Launchpad+ desde Aplicaciones para ir a Ajustes", "عند إيقافها، افتح \u{2066}Launchpad+\u{2069} مرة أخرى من التطبيقات للوصول إلى الإعدادات"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Toggle(L("打开启动台时显示菜单栏", "Show menu bar while Launchpad is open", "Mostrar la barra de menús con Launchpad abierto", "إظهار شريط القوائم أثناء فتح Launchpad"), isOn: $settings.data.showMenuBar)
                // 每页图标只给两种（像系统设置里选显示器分辨率）：默认（7×5，和系统原版一样）、更多（8×5，选中了才写出 8 × 5）。换了以后排列不打乱，一页放不下的挪到后面一页
                LabeledContent {
                    Picker("", selection: $settings.data.moreIcons) {
                        Text(L("默认", "Default", "Predeterminado", "افتراضي")).tag(false)
                        Text(L("更多", "More", "Más", "أكثر") + (settings.data.moreIcons ? "  8 × 5" : "")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("每页图标", "Icons per page", "Iconos por página", "الأيقونات في كل صفحة"))
                        Text(L("「更多」每页多一列，图标稍小，排列不乱", "More adds a column per page with slightly smaller icons; your layout is kept", "Más añade una columna por página con iconos algo más pequeños; se conserva tu disposición", "يضيف «أكثر» عمودًا في كل صفحة بأيقونات أصغر قليلًا، ويبقى ترتيبك"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                // 两列排开
                let actions = arrangeActions
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                    ForEach(Array(stride(from: 0, to: actions.count, by: 2)), id: \.self) { i in
                        GridRow {
                            arrangeButton(actions[i])
                            if i + 1 < actions.count { arrangeButton(actions[i + 1]) } else { Color.clear.frame(height: 1) }
                        }
                    }
                }
                if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text(L("排列与备份", "Layout & Backup", "Disposición y copia", "الترتيب والنسخ الاحتياطي"))
            } footer: {
                Text(L("备份里有问 AI 的密钥，别发给别人。", "A backup includes your Ask AI key, so don’t share it.", "Una copia incluye la clave de Preguntar a la IA, así que no la compartas.", "تتضمن النسخة الاحتياطية مفتاح اسأل الذكاء الاصطناعي، فلا تشاركها."))

                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .search:
            // 最上面打开搜索的快捷键（⌘空格）；下面「问 AI」一组（截图快速问 AI、接口）；再下面是搜索结果里显示什么
            Section {
                Toggle(isOn: $settings.data.spotlightOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("打开搜索", "Open search", "Abrir búsqueda", "فتح البحث"))
                        Text(L("用 ⌘空格 时代替系统的聚焦", "With ⌘Space it replaces Spotlight", "Con ⌘Espacio sustituye a Spotlight", "مع ⌘مسافة يحل محل Spotlight"))
                            .font(.footnote).foregroundStyle(.secondary)
                        if SiriAI.available && settings.data.spotlightOn && HotKeyText.isDefault(settings.data.hotKeyCode, settings.data.hotKeyMods) {
                            Text(L("Siri AI：启动台里按空格或双指下拉；打了字再下拉就问它", "Siri AI: in Launchpad, press Space or swipe down with two fingers; after typing, swipe down to ask Siri AI", "Siri AI: en Launchpad, pulsa Espacio o desliza dos dedos hacia abajo; tras escribir, desliza hacia abajo para preguntar a Siri AI", "Siri AI: داخل Launchpad اضغط مسافة أو اسحب بإصبعين للأسفل؛ وبعد الكتابة اسحب للأسفل لسؤال Siri AI"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if settings.data.spotlightOn {
                    LabeledContent(L("快捷键", "Shortcut", "Atajo", "الاختصار")) { HotKeyRecorder(settings: settings, controller: controller) }
                }
            }
            SearchSettingsSections(settings: settings)
        case .ask:
            AskSettings(settings: settings, controller: controller)
        case .permissions:
            Section {
                ForEach(Permissions.items, id: \.name) { p in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name)
                            Text(p.why).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let ok = status.perms[p.name] {
                            if ok {
                                Label(L("已允许", "Allowed", "Permitido", "مسموح"), systemImage: "checkmark.circle.fill").foregroundStyle(.green).labelStyle(.titleAndIcon)
                            } else {
                                Button(L("去允许", "Allow", "Permitir", "السماح")) { p.fix() }
                            }
                        } else {
                            Text(L("不需要", "Not needed", "No necesario", "غير مطلوب")).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text(L("点「去允许」后，在打开的系统设置里把「启动台+」的开关打开；这里会自动变成「已允许」。", "After clicking “Allow”, turn on Launchpad+ in the System Settings page that opens. This will change to “Allowed” automatically.", "Tras hacer clic en “Permitir”, activa Launchpad+ en la página de Ajustes del Sistema que se abre. Esto cambiará a “Permitido” automáticamente.", "بعد النقر على «السماح»، فعّل \u{2066}Launchpad+\u{2069} في صفحة إعدادات النظام التي تُفتح. سيتغير هذا إلى «مسموح» تلقائيًا."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .donate:
            SponsorSections()
        case .about:
            AboutSections(controller: controller)
        }
    }
}

// MARK: - 权限：用到的都列在这里，统一请求、统一查看

enum Permissions {
    struct Item {
        let name: String
        let why: String
        let ok: () -> Bool?     // nil = 这台电脑上不需要
        let fix: () -> Void
        var important = false   // 缺了它主要功能就不完整：开机后会弹权限引导
        var needed: () -> Bool = { true }   // 现在开着的功能用不用得到它：用得到的才列进权限引导、欢迎页
        var onMain = false      // 只能在主线程问（剪贴板）
    }

    /// 还有没开的重要权限
    static var missingImportant: Bool { items.contains { $0.important && $0.ok() == false } }
    /// 权限引导、欢迎页里列的：现在开着的功能用得到的，全部列出来
    static var guideItems: [Item] { items.filter { $0.needed() } }

    private static func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }
    private static let privacy = "x-apple.systempreferences:com.apple.preference.security"

    static let items: [Item] = {
        var list: [Item] = []
        list.append(Item(name: L("系统与 App 保护覆盖", "System & App Protection Override", "Anulación de las protecciones del sistema y las apps", "تجاوز حماية النظام والتطبيقات"), why: L("⌘Tab 和快捷键响应更快，远程控制、虚拟机在前台时也能用", "Faster ⌘Tab and shortcuts, even with remote-control or VM apps in front", "⌘Tab y los atajos más rápidos, incluso con apps de control remoto o máquinas virtuales delante", "\u{2066}⌘Tab\u{2069} والاختصارات أسرع، حتى مع تطبيقات التحكم عن بُعد أو الأجهزة الافتراضية في المقدمة"),
                         ok: { AXIsProcessTrusted() },
                         fix: {
                             let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                             _ = AXIsProcessTrustedWithOptions(opts)
                             open(privacy + "?Privacy_Accessibility")
                         }, important: true))
        list.append(Item(name: L("从其他 App 粘贴", "Paste from Other Apps", "Pegar desde otras apps", "اللصق من تطبيقات أخرى"), why: L("「最近拷贝」要记住拷贝过的内容", "Lets Recent Copies remember what you copy", "Permite que Copias recientes recuerde lo que copias", "يتيح للنسخ الأخيرة تذكّر ما تنسخه"),
                         ok: { ClipboardHistory.needsPermission ? ClipboardHistory.readAllowed : nil },
                         fix: { _ = NSPasteboard.general.string(forType: .string); open(privacy + "?Privacy_Pasteboard") }, onMain: true))
        list.append(Item(name: L("录屏与系统录音", "Screen & System Audio Recording", "Grabación de pantalla y audio del sistema", "تسجيل الشاشة وصوت النظام"), why: L("「截图」要截下你框选的那一块屏幕、点选的窗口；⌘Tab 的窗口预览也靠它", "Lets Screenshot capture the area or window you pick, and ⌘Tab show window previews", "Permite que Captura capture la zona o ventana que elijas, y que ⌘Tab muestre las ventanas", "يتيح للقطة الشاشة التقاط المنطقة أو النافذة التي تختارها، ولـ \u{2066}⌘Tab\u{2069} عرض معاينة النوافذ"),
                         ok: { AppSettings.shared.data.shotOn || (AppSettings.shared.data.switcherOn && AppSettings.shared.data.switcherPreview) ? CGPreflightScreenCaptureAccess() : nil },
                         fix: { CGRequestScreenCaptureAccess(); open(privacy + "?Privacy_ScreenCapture") }))
        // 搜索苹果自带 App 的内容：完全磁盘访问（备忘录、信息、Safari）、通讯录、日历、提醒事项
        for p in ContentPermission.allCases {
            list.append(Item(name: p.name, why: p.why, ok: { p.ok }, fix: { p.request() },
                             needed: { AppSettings.shared.data.spotlightOn && SpotKind.contentKinds.contains { $0.permission == p && $0.isOn } }))
        }
        return list
    }()

    /// 没有苹果正式签名：装了新版后，系统里旧的「允许」对新程序不算数（系统设置里开关看着开着，其实没用，要手动删掉重加）。
    /// 所以换了一版程序后第一次打开时，把现在不算数的权限在系统里的旧记录全清掉，再让用户重新允许一次
    private static func checks(clipboard: Bool?) -> [(service: String, key: String, ok: Bool)] {
        var list = [("Accessibility", "perm.ok.accessibility", AXIsProcessTrusted()),
                    ("ScreenCapture", "perm.ok.screen", CGPreflightScreenCaptureAccess())]
        if let clipboard { list.append(("Pasteboard", "perm.ok.clipboard", clipboard)) }
        return list + ContentPermission.allCases.map { ($0.tcc, "perm.ok." + $0.rawValue, $0.ok) }
    }
    /// 读取剪贴板允许了没有（只能在主线程问）；这台电脑不需要这项权限时是 nil
    static var clipboardOK: Bool? { ClipboardHistory.needsPermission ? ClipboardHistory.readAllowed : nil }
    /// 运行中随时记下：哪些权限已经允许了（用户常常是用到一半才去开）
    static func remember(clipboard: Bool?) {
        for c in checks(clipboard: clipboard) where c.ok { UserDefaults.standard.set(true, forKey: c.key) }
    }
    /// 这一版程序的记号：版本号 + 程序文件的时间和大小（换了一版就不一样）
    private static var buildID: String {
        let info = Bundle.main.infoDictionary
        let attrs = Bundle.main.executableURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
        let time = Int((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        return "\(info?["CFBundleShortVersionString"] ?? "")-\(info?["CFBundleVersion"] ?? "")-\(time)-\(size)"
    }
    /// 返回 true = 有以前允许过、这次被清掉的（要弹权限引导让用户重新允许）
    @discardableResult
    static func clearStale() -> Bool {
        let d = UserDefaults.standard
        let build = buildID
        let newBuild = d.string(forKey: "perm.build") != build
        d.set(build, forKey: "perm.build")
        var lost = false
        for (service, key, ok) in checks(clipboard: clipboardOK) {
            if ok { d.set(true, forKey: key); continue }
            // 以前允许过；以前的版本没记这个，用过启动台+（接管过）的也当作允许过（只算辅助功能）
            let legacy = service == "Accessibility"
            let before = d.object(forKey: key) == nil ? (legacy && AppSettings.shared.data.didTakeOver) : d.bool(forKey: key)
            d.set(false, forKey: key)
            // 同一版程序里不算数：是用户自己关的，不动它
            guard newBuild, let id = Bundle.main.bundleIdentifier else { continue }
            if before { lost = true }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            p.arguments = ["reset", service, id]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
        return lost
    }

    /// 依次触发：系统会弹出各自的确认窗口；已经允许的不会再弹
    static func requestAll() {
        #if PERSONAL
        _ = try? FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory() + "/Documents/PY")
        #endif
        if ClipboardHistory.needsPermission && !ClipboardHistory.readAllowed {
            _ = NSPasteboard.general.string(forType: .string)   // 让系统自己问一次
        }
    }
}

// MARK: - 赞助

enum Support {
    static let email = "vrv@live.com"
    static let github = URL(string: "https://github.com/dy21288/launchpad-plus")!
    /// 小红书主页：填上才显示这一行
    static let rednote: (name: String, url: URL)? = ("DY", URL(string: "https://xhslink.com/o/tfHVjSbABg")!)
    /// 数字币收 USDT：每个网络一个地址（选错网络转不过来）
    static let wallets: [(network: String, address: String)] = [
        ("TRON (TRC20)", "TTWJoriohELeJHr8bcDPHYn15HrZa3faCk"),
        ("Arbitrum One", "0xceba66fbf73875ac80a166026228b574ca4e969d"),
    ]
    /// 法币：人民币用支付宝收款码（打开支付宝扫一扫）
    static let alipay = "https://qr.alipay.com/fkx17440hycxoo4878kumce"
    /// 支付宝 logo：收款码中间那块（和支付宝自己的码一样）
    static let alipayLogo: NSImage? = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAFQAAABUCAMAAAArteDzAAABCGlDQ1BJQ0MgUHJvZmlsZQAAeJxjYGA8wQAELAYMDLl5JUVB7k4KEZFRCuwPGBiBEAwSk4sLGHADoKpv1yBqL+viUYcLcKakFicD6Q9ArFIEtBxopAiQLZIOYWuA2EkQtg2IXV5SUAJkB4DYRSFBzkB2CpCtkY7ETkJiJxcUgdT3ANk2uTmlyQh3M/Ck5oUGA2kOIJZhKGYIYnBncAL5H6IkfxEDg8VXBgbmCQixpJkMDNtbGRgkbiHEVBYwMPC3MDBsO48QQ4RJQWJRIliIBYiZ0tIYGD4tZ2DgjWRgEL7AwMAVDQsIHG5TALvNnSEfCNMZchhSgSKeDHkMyQx6QJYRgwGDIYMZAKbWPz9HbOBQAAAAkFBMVEUgbPIzg+1WldwbbfPh7/4ugOyjz/g5i+cWd/37/f0neOkAAAA4hOlEi+3M5vyGt/Sly/my1vmYxfja8v1vp+9VlevE3v0AVf8advh8tPUGff42gd4WdPoseNwVefwXd/gWgP8leecld+W84ftHhdpkne4kd+ohd/QbbvUAAP8rge8A//8yfeoAqv8uf9w/it9CU4SgAAAAMHRSTlMUzf9B/5nOFv7+/gD+/v////7//////wOW/wb9V/7ZOP+Yzf///1U0/wFbARYDFhig7E3sAAADmElEQVR42s2ZiXKqMBSG094NQ/ZFkVardaltve37v91NQAhCgKjpnf6joyPMZ3JyNhKQlnqdpenxLXuGV2gBn9dvxzSdvZ5goPwwyJcsuUnZS4Fx0FkKbkQmySrJwIkKSubjMomg5WNJtdC/6WMSSY8GVkBn8ZiWOrPQPH1KIurJAMF7ni9jQpcgfwd5miVRlaU5iDv50gAgzVbj97noCRoq+BNwG1ScTAkhG0JDqB9gH3AXIpOTeAh0D9YBd2FZQVkI9Bd4vggaNNI7AOND8XeAsu800oPHpW6FQow6undQz1U0DlVF7Ng3mRqVXye17I/FhZNMlHE0ChWTSyXxGBR+BTTRlM7Ny7wLlV/c7Mvf6sv2ukJXudSWfEs//V/QbYwwbXdg258O2lIwFFEmKjEjwd3qs4bMRYFCoZhc76MxoF4b903fibOunDnU9QvV1ryG6utdqv2ffNhtr4I6m9MkGrTOL0RHg47Nvg8KbZXo68a0HFx7b41CigpeiAmqNG6zoZs9DoNCLc49XxIu1BlYu2WCIVC44/5gJExpdGgtk7wPyVJoqD5JbuoGTA7OnwQch0LMxyLdWsINVAfkU7yp7M+FLWmME9nlksl4vnZQVI6TU12HOMKK8r6MRXRA5i+mxVXHwzT1W4UtxqGFR8+9M0JtNytHKvRizKVof4CY4W6pBys3czyYpezzx+DjDFLc62fKw62gysxnO/YwNfUumOhre2xbRsey04L1OYLQ0AflAxbtJBIvd+fs4KADfpdUFhoUoZV9K+h0DApVHV6Eyz4uo9YQGCRB028wpVpoIXvzjklo6rT6bHih4FyelXrojYdaJyjtz+OtNaq8GVMyBrVR2pcfD7jhS3QxEg8NaFEh/SEFlRuSPL8F7ZgcgJYO46FC3RimnHeTmM+4FbQs5u3Ut9g119nvdZhO+6BVkSyTdNGjoVYq9Ta4pXFZD7T2RGLKiaBCtKrJ4J5MywqNaqqGXI/r4f4IYrpx0EZV0L3ltFtm/FaQXahpoX2DlWwX2MVVVjhve8wkpueeRzjVFzSGEM/NdDtbSKZ8mopfaGqaB31xqwnVb99mF4RYa40xuqIhtloHbctdqD04xod+gNh7ssnKbHXG35R9Se328SryQPP4G91Hs9H9JVvyX3N4EPmYY+YOZPbLGKu1/OEOZCw1z5KbsVnePDqKc8j11DrkKo/jPt/Wd+gBBenhTOY47rNxHPcP3iUJtn1IFiMAAAAASUVORK5CYII=").flatMap { NSImage(data: $0) }

    /// 「关于」第一张卡片最上面的介绍：先一句说它是什么（字大一点），再一段开发者的话（灰字）；
    /// 系统要求、开发测试、自动更新这些一行一项写在下面（AboutSections），卡片下面不挂小字（2026-12-12 我定的）
    static var lead: String {
        L("启动台回来了，还顺手带上了搜索、最近拷贝、截图和 ⌘Tab 切换。",
          "Launchpad is back on your Mac, with search, Recent Copies, screenshots and ⌘Tab switching built in.",
          "Launchpad vuelve a tu Mac, con búsqueda, Copias recientes, capturas y cambio de apps con ⌘Tab.",
          "يعود Launchpad إلى جهاز Mac لديك، ومعه البحث والنسخ الأخيرة ولقطات الشاشة والتبديل بـ \u{2066}⌘Tab\u{2069}.")
    }
    static var note: String {
        L("交互的每个细节我都琢磨过，不是一味地加功能；样子和手感尽量和系统一致。建议花几分钟看看下面的新手引导，希望每个功能你都用得上。",
          "I’ve thought through every detail of how it works instead of just piling on features, and made it look and feel as close to macOS as possible. Take a few minutes to go through the Welcome Guide below; I hope you’ll find every feature useful.",
          "He cuidado cada detalle de la interacción en vez de limitarme a añadir funciones, y he hecho que se vea y se sienta lo más parecido posible a macOS. Dedica unos minutos a la Guía de bienvenida de abajo: ojalá cada función te resulte útil.",
          "فكّرتُ في كل تفصيلة من تفاصيل التفاعل بدل تكديس الميزات، وجعلتُ شكله وإحساسه أقرب ما يمكن إلى النظام. خصّص بضع دقائق لتصفّح «دليل الترحيب» أدناه، وأتمنى أن تجد كل ميزة مفيدة لك.")
    }

    /// 收款码的二维码（钱包、支付宝扫一下就能付）：画成普通图片记住；
    /// 打开设置窗口时就在后台先画好（第一次画要准备图像引擎，放在主线程上会卡一下）。
    /// high：中间要盖 logo 的用最高纠错，盖住一块照样扫得出
    private static var qrCache: [String: NSImage] = [:]
    private static func key(_ text: String, _ high: Bool) -> String { (high ? "H " : "M ") + text }
    static func qrImage(_ text: String, high: Bool = false) -> NSImage? {
        if let img = qrCache[key(text, high)] { return img }
        guard let img = drawQR(text, high: high) else { return nil }
        qrCache[key(text, high)] = img
        return img
    }
    private static func drawQR(_ text: String, high: Bool) -> NSImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue(high ? "H" : "M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext(options: [.useSoftwareRenderer: false]).createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: out.extent.size)
    }
    static func prepareQR() {
        let need = (wallets.map { ($0.address, false) } + [(alipay, true)]).filter { qrCache[key($0.0, $0.1)] == nil }
        guard !need.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            let drawn = need.compactMap { p in drawQR(p.0, high: p.1).map { (key(p.0, p.1), $0) } }
            DispatchQueue.main.async { for (k, img) in drawn where qrCache[k] == nil { qrCache[k] = img } }
        }
    }
}

/// 一个收款码：白底二维码；logo 不为空时中间垫一块白底放 logo（和支付宝自己的码一样）
struct QRCode: View {
    let text: String
    var logo: NSImage? = nil
    var side: CGFloat = 104

    var body: some View {
        if let qr = Support.qrImage(text, high: logo != nil) {
            Image(nsImage: qr).interpolation(.none).resizable().frame(width: side, height: side)
                .overlay {
                    if let logo {
                        Image(nsImage: logo).resizable().interpolation(.high)
                            .frame(width: (side * 0.22).rounded(), height: (side * 0.22).rounded())
                            .padding((side * 0.025).rounded())
                            .background(RoundedRectangle(cornerRadius: side * 0.06, style: .continuous).fill(.white))
                    }
                }
                .padding(7).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// 赞助方式：数字币、法币平时收着，点一下才展开（一次只开一个）；「更多支付方式」请用下面紧跟着的「联系开发者」。设置「赞助」、向导最后一页共用
struct SponsorWays: View {
    @State private var open: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(0, "bitcoinsign.circle.fill", .orange, L("数字币", "Crypto", "Cripto", "العملات الرقمية"), "USDT · TRON · Arbitrum")
            if open == 0 { crypto.padding(.top, 4).padding(.bottom, 14) }
            Divider()
            row(1, "chineseyuanrenminbisign.circle.fill", .blue, L("法币", "Fiat", "Moneda fiat", "العملات الورقية"),
                L("人民币 · 支付宝", "CNY · Alipay", "CNY · Alipay", "اليوان الصيني · Alipay"))
            if open == 1 { fiat.padding(.top, 4).padding(.bottom, 14) }
            Divider()
            HStack(spacing: 10) {
                icon("ellipsis.circle.fill", .gray)
                Text(L("更多支付方式", "More payment methods", "Más métodos de pago", "طرق دفع أخرى"))
                Text(L("请通过下面的方式联系开发者", "Contact me using the options below", "Contáctame por los medios de abajo", "تواصل معي عبر الوسائل أدناه"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 9)
        }
    }

    private func icon(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 19)).foregroundStyle(color).frame(width: 26)
    }

    private func row(_ i: Int, _ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.2)) { open = open == i ? nil : i }
        } label: {
            HStack(spacing: 10) {
                icon(symbol, color)
                Text(title)
                Text(detail).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open == i ? 90 : 0))
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var crypto: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Support.wallets, id: \.address) { w in WalletCard(network: w.network, address: w.address) }
            }
            Text(L("请按地址对应的网络转账，选错网络将无法找回。", "Send on the matching network only. Funds sent on another network can’t be recovered.",
                   "Envía solo por la red que corresponde a cada dirección. Lo enviado por otra red no se puede recuperar.", "أرسل عبر الشبكة المطابقة للعنوان فقط. لا يمكن استرداد ما يُرسل عبر شبكة أخرى."))
                .font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var fiat: some View {
        VStack(spacing: 8) {
            QRCode(text: Support.alipay, logo: Support.alipayLogo, side: 132)
            Text(L("支付宝 · 人民币", "Alipay · CNY", "Alipay · CNY", "Alipay · اليوان الصيني")).font(.callout.weight(.semibold))
            Text(L("打开支付宝，扫一扫", "Scan with the Alipay app", "Escanéalo con la app de Alipay", "امسحه بتطبيق Alipay")).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 设置里「赞助」那一栏：赞助方式（点一下才展开）、联系开发者（更多支付方式用，2026-12-12 我定的）
struct SponsorSections: View {
    var body: some View {
        // 「赞助」只在页标题说一次（2026-12-12 我说这页提到太多次赞助）：开头一句和赞助方式放一张卡片，不另起小标题，下面不挂小字
        Section {
            Text(L("启动台+ 免费，所有功能都能用。如果它帮到了你，欢迎支持后续更新。", "Launchpad+ is free, every feature included. If it helps you, your support keeps the updates coming.", "Launchpad+ es gratis, con todas las funciones. Si te resulta útil, tu apoyo ayuda a que sigan llegando actualizaciones.", "\u{2066}Launchpad+\u{2069} مجاني بكل ميزاته. إذا كان مفيدًا لك، فدعمك يساعد على استمرار التحديثات."))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 2)
            SponsorWays()
        }
        ContactSection()
    }
}

/// 设置「赞助」里的「联系开发者」：GitHub、邮箱（拷贝）、小红书（2026-12-12 我定的顺序）；下面不挂小字（反馈、其他支付方式上面都说过了）
struct ContactSection: View {
    var body: some View {
        Section {
            LabeledContent {
                Button(L("打开", "Open", "Abrir", "فتح")) { NSWorkspace.shared.open(Support.github) }
            } label: {
                contactLabel("GitHub", "dy21288/launchpad-plus")
            }
            LabeledContent {
                CopyButton(title: L("拷贝邮箱", "Copy Email", "Copiar correo", "نسخ البريد الإلكتروني"), text: Support.email)
            } label: {
                contactLabel(L("邮箱", "Email", "Correo", "البريد الإلكتروني"), Support.email)
            }
            if let r = Support.rednote {
                LabeledContent {
                    Button(L("打开", "Open", "Abrir", "فتح")) { NSWorkspace.shared.open(r.url) }
                } label: {
                    contactLabel(L("小红书", "RedNote", "RedNote", "RedNote"), r.name)
                }
            }
        } header: {
            Text(L("联系开发者", "Contact the Developer", "Contactar con el desarrollador", "التواصل مع المطوّر"))
        }
    }

    private func contactLabel(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// 向导「赞助」页里的联系开发者：和设置里那组一样的三行（向导不是表单，自己排）
struct ContactRows: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("GitHub", "dy21288/launchpad-plus") {
                Button(L("打开", "Open", "Abrir", "فتح")) { NSWorkspace.shared.open(Support.github) }
            }
            Divider()
            row(L("邮箱", "Email", "Correo", "البريد الإلكتروني"), Support.email) {
                CopyButton(title: L("拷贝邮箱", "Copy Email", "Copiar correo", "نسخ البريد الإلكتروني"), text: Support.email)
            }
            if let r = Support.rednote {
                Divider()
                row(L("小红书", "RedNote", "RedNote", "RedNote"), r.name) {
                    Button(L("打开", "Open", "Abrir", "فتح")) { NSWorkspace.shared.open(r.url) }
                }
            }
        }
    }

    private func row(_ title: String, _ detail: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            button()
        }
        .padding(.vertical, 8)
    }
}

/// 拷贝按钮：点了变成「已拷贝 ✓」，1.5 秒后变回原来的字（2026-12-12 我说一直显示已拷贝）
struct CopyButton: View {
    let title: String
    let text: String
    @State private var shown = 0   // 第几次点；变回去时认得出是不是最后那次

    var body: some View {
        Button(shown > 0 ? L("已拷贝 ✓", "Copied ✓", "Copiado ✓", "تم النسخ ✓") : title) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            shown += 1
            let n = shown
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if shown == n { shown = 0 } }
        }
    }
}

/// 一个 USDT 收款码：二维码、哪个网络、地址、拷贝
struct WalletCard: View {
    let network: String
    let address: String

    var body: some View {
        VStack(spacing: 8) {
            QRCode(text: address)
            Text("USDT · \(network)").font(.callout.weight(.semibold))
            Text(address).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.secondary)
            CopyButton(title: L("拷贝地址", "Copy Address", "Copiar dirección", "نسخ العنوان"), text: address)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 设置里「关于」那一栏：第一张卡片（版本、介绍、检查更新、新手引导）、本次更新（联系开发者只在「赞助」页留一份，2026-12-13 我定的：两页都有重复了）
struct AboutSections: View {
    let controller: Controller
    @ObservedObject private var status = SettingsStatus.shared
    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true   // 今天 05:43、昨天 21:10
        return f
    }()

    var body: some View {
        // 第一张卡片就是「关于启动台+」（2026-12-12 我定的：写在一起，下面不挂小字）。
        // 照系统设置「通用 → 关于」排：上面图标、名字、版本和介绍，下面一行一项，按钮放在那一行右边
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Lang.app).font(.title2.bold())
                        Text(L("版本 ", "Version ", "Versión ", "الإصدار ") + Controller.version).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(Support.lead).font(.title3)
                    Text(Support.note).foregroundStyle(.secondary)
                }
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
            LabeledContent(L("系统要求", "Requirements", "Requisitos", "المتطلبات"),
                           value: L("macOS 27 或更高版本", "macOS 27 or later", "macOS 27 o posterior", "\u{2066}macOS 27\u{2069} أو أحدث"))
            LabeledContent {
                Text(L("MacBook Air（M1，8GB）", "MacBook Air (M1, 8 GB)", "MacBook Air (M1, 8 GB)", "\u{2066}MacBook Air\u{2069} (\u{2066}M1\u{2069}، 8 جيجابايت)"))
            } label: {
                rowLabel(L("开发测试", "Built and tested on", "Desarrollado y probado en", "التطوير والاختبار على"),
                         L("其他机型遇到问题，欢迎反馈", "Trouble on another Mac? Let me know.", "¿Problemas en otro Mac? Avísame.", "هل واجهت مشكلة على جهاز Mac آخر؟ أخبرني."))
            }
            LabeledContent {
                Button(L("检查更新…", "Check for Updates…", "Buscar actualizaciones…", "التحقق من التحديثات…")) { Updater.manualCheck() }
            } label: {
                rowLabel(L("自动更新", "Automatic Updates", "Actualizaciones automáticas", "التحديثات التلقائية"), updateText)
            }
            LabeledContent {
                Text(L("不收集任何数据", "No data collected", "No recopila datos", "لا يجمع أي بيانات"))
            } label: {
                rowLabel(L("隐私", "Privacy", "Privacidad", "الخصوصية"),
                         L("检查和下载更新只连 GitHub", "Updates are checked for and downloaded from GitHub only", "Las actualizaciones se buscan y descargan solo desde GitHub", "يتم التحقق من التحديثات وتنزيلها من \u{2066}GitHub\u{2069} فقط"))
            }
            LabeledContent(L("新手引导", "Welcome Guide", "Guía de bienvenida", "دليل الترحيب")) {
                Button(L("再看一次…", "Show Again…", "Ver otra vez…", "عرض مجددًا…")) { controller.showWelcome(replay: true) }
            }
        }
        ReleaseNotesSection()   // 只放这一版更新了什么；功能怎么用看「新手引导」（2026-12-12 我定的）
    }

    private func rowLabel(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 自动更新那行下面的小字：多久查一次、上次什么时候查的
    private var updateText: String {
        let often = L("每天检查一次", "Checks once a day", "Una vez al día", "مرة يوميًا")
        guard let d = status.lastCheck else {
            return often + " · " + L("还没检查过", "Not checked yet", "Aún no se ha comprobado", "لم يتم التحقق بعد")
        }
        return often + " · " + L("上次：", "Last checked: ", "Última comprobación: ", "آخر تحقق: ") + Self.dateFormat.string(from: d)
    }
}

// MARK: - 权限列表：逐项「去允许」，状态实时打勾（开机的权限引导、欢迎页第 2 页共用）

struct PermissionRows: View {
    @ObservedObject private var status = SettingsStatus.shared

    var body: some View {
        let items = Permissions.guideItems.filter { status.perms[$0.name] != nil }
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, p in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name)
                        Text(p.why).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if status.perms[p.name] == true {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
                    } else {
                        Button(L("去允许", "Allow", "Permitir", "السماح")) { p.fix() }
                    }
                }
                .padding(.vertical, 9)
                if i < items.count - 1 { Divider() }
            }
        }
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }
}

/// 列出来的权限都开了
func permissionsAllOK(_ status: SettingsStatus) -> Bool {
    !Permissions.guideItems.contains { status.perms[$0.name] == false }
}

// MARK: - 权限引导：缺重要权限、或装了新版后旧的「允许」不算数了，开机弹一次，用得到的权限全列出来，逐项点「去允许」，状态实时变；都好了自己关

struct PermissionGuideView: View {
    let done: (_ later: Bool) -> Void
    @ObservedObject private var status = SettingsStatus.shared
    @State private var closing = false

    var body: some View {
        let allOK = permissionsAllOK(status)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(allOK ? L("都准备好了", "All set", "Todo listo", "كل شيء جاهز") : L("启动台+ 还差几个权限", "Launchpad+ needs a few permissions", "Launchpad+ necesita algunos permisos", "يحتاج \u{2066}Launchpad+\u{2069} إلى بعض الأذونات"))
                        .font(.title3.bold())
                    Text(allOK ? L("手势、快捷键、⌘Tab 都能用了。", "Gestures, shortcuts and ⌘Tab are ready.", "Los gestos, los atajos y ⌘Tab están listos.", "الإيماءات والاختصارات و\u{2066}⌘Tab\u{2069} جاهزة.")
                               : Welcome.allowHint)
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            PermissionRows()
            HStack {
                if !allOK { Button(L("以后再说", "Later", "Más tarde", "لاحقًا")) { done(true) } }
                Spacer()
                Button(allOK ? L("完成", "Done", "Listo", "تم") : L("关闭", "Close", "Cerrar", "إغلاق")) { done(false) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { SettingsStatus.shared.watch("guide", true) }
        .onDisappear { SettingsStatus.shared.watch("guide", false) }
        .onChange(of: status.perms) {
            // 列出来的都开好了：停一下让人看到打勾，再自己关掉
            if permissionsAllOK(status) && !closing {
                closing = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { done(false) }
            }
        }
    }
}
