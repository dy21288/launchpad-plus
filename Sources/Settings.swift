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
    var spotlightOn = true       // 快捷键打开启动台+ 搜索（默认 ⌘空格，代替系统聚焦）
    var keyMapOn = true          // 键盘映射：把键盘上的键换成别的键（默认开，带一条大写锁定 → 回车）
    var keyMaps = SettingsData.defaultKeyMaps   // 改哪些键
    var hotKeyCode = 49          // 快捷键：按键（49 = 空格）
    var hotKeyMods = 256         // 快捷键：修饰键（Carbon 写法，256 = ⌘）
    var askedPermissions = false // 已经统一请求过权限
    var askedLogin = false       // 已经问过要不要登录时自动打开
    var guideDismissed = ""      // 在哪个版本点过权限引导的「以后再说」（这个版本里不再自动弹）
    var showMenuBar = false      // 默认关：启动台一打开就让系统把菜单栏藏起来（全屏）；打开后让系统显示菜单栏
    var searchOff: [String] = [] // ⌘空格 搜索里关掉的种类（SpotKind），新加的种类默认打开
    var searchHiddenApps: [String] = []   // 搜索时不显示的 App（按 App 身份记，没有身份的记路径）
    var searchHiddenExts: [String] = []   // 搜索时不显示的文件后缀（小写、不带点，比如 py）；默认一个都不屏蔽
    var clipHotOn = true         // 快捷键直接打开「最近拷贝」
    var clipHotCode = 9          // 最近拷贝的快捷键：按键（9 = V）
    var clipHotMods = 2048       // 最近拷贝的快捷键：修饰键（Carbon 写法，2048 = ⌥）
    var askOn = false            // 截图问 AI（默认关：要先填自己的 AI 接口）
    var askHotCode = 19          // 截图问 AI 的快捷键：按键（19 = 2）
    var askHotMods = 768         // 截图问 AI 的快捷键：修饰键（768 = ⇧⌘）
    var moreIcons = false        // 每页图标：false = 标准 7 列 × 5 行（和系统原版一样），true = 更多 8 列 × 5 行
    var pageCols: Int { moreIcons ? 8 : 7 }
    static let pageRows = 5

    /// 键盘映射默认带一条：大写锁定 → 回车
    static let defaultKeyMaps = [KeyMap(from: KeyRemap.capsLock, to: 0x700000028)]
    static let maxKeyMaps = 5

    private enum OldKeys: String, CodingKey { case capsOn, capsTo, pageCols, pageRows }

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = SettingsData()
        replaceSystem = try c.decodeIfPresent(Bool.self, forKey: .replaceSystem) ?? def.replaceSystem
        didTakeOver = try c.decodeIfPresent(Bool.self, forKey: .didTakeOver) ?? def.didTakeOver
        switcherOn = try c.decodeIfPresent(Bool.self, forKey: .switcherOn) ?? def.switcherOn
        spotlightOn = try c.decodeIfPresent(Bool.self, forKey: .spotlightOn) ?? def.spotlightOn
        keyMapOn = try c.decodeIfPresent(Bool.self, forKey: .keyMapOn) ?? def.keyMapOn
        keyMaps = try c.decodeIfPresent([KeyMap].self, forKey: .keyMaps) ?? def.keyMaps
        // 以前只有「大写锁定键换成…」一项：搬进改键列表
        let old = try d.container(keyedBy: OldKeys.self)
        if !c.contains(.keyMaps), let on = try old.decodeIfPresent(Bool.self, forKey: .capsOn) {
            keyMapOn = on
            keyMaps = [KeyMap(from: KeyRemap.capsLock, to: 0x700000000 + (try old.decodeIfPresent(Int.self, forKey: .capsTo) ?? 0x28))]
        }
        hotKeyCode = try c.decodeIfPresent(Int.self, forKey: .hotKeyCode) ?? def.hotKeyCode
        hotKeyMods = try c.decodeIfPresent(Int.self, forKey: .hotKeyMods) ?? def.hotKeyMods
        askedPermissions = try c.decodeIfPresent(Bool.self, forKey: .askedPermissions) ?? def.askedPermissions
        askedLogin = try c.decodeIfPresent(Bool.self, forKey: .askedLogin) ?? def.askedLogin
        guideDismissed = try c.decodeIfPresent(String.self, forKey: .guideDismissed) ?? def.guideDismissed
        showMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showMenuBar) ?? def.showMenuBar
        searchOff = (try c.decodeIfPresent([String].self, forKey: .searchOff) ?? def.searchOff).filter { SpotKind(rawValue: $0) != nil }   // 已经没有的种类不留
        searchHiddenApps = try c.decodeIfPresent([String].self, forKey: .searchHiddenApps) ?? def.searchHiddenApps
        searchHiddenExts = try c.decodeIfPresent([String].self, forKey: .searchHiddenExts) ?? def.searchHiddenExts
        clipHotOn = try c.decodeIfPresent(Bool.self, forKey: .clipHotOn) ?? def.clipHotOn
        clipHotCode = try c.decodeIfPresent(Int.self, forKey: .clipHotCode) ?? def.clipHotCode
        clipHotMods = try c.decodeIfPresent(Int.self, forKey: .clipHotMods) ?? def.clipHotMods
        askOn = try c.decodeIfPresent(Bool.self, forKey: .askOn) ?? def.askOn
        askHotCode = try c.decodeIfPresent(Int.self, forKey: .askHotCode) ?? def.askHotCode
        askHotMods = try c.decodeIfPresent(Int.self, forKey: .askHotMods) ?? def.askHotMods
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
/// 打开搜索、打开最近拷贝、截图问 AI 三个快捷键都用它（code / mods 指向哪两项设置）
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
        controller.applyAskKey()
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
            if !d.keyMaps.contains(where: { $0.from == hid }) { d.keyMaps.append(KeyMap(from: hid, to: hid)) }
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
        }
        d.keyMaps.removeAll { $0.from == $0.to }   // 换成自己 = 不改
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
        if settings.data.keyMaps.contains(where: { $0.from == $0.to }) { settings.data.keyMaps.removeAll { $0.from == $0.to } }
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
    func setLogin(_ on: Bool, then: @escaping () -> Void = {}) {
        loginOn = on
        loginPending += 1
        queue.async {
            LoginItem.set(on)
            DispatchQueue.main.async {
                self.loginPending -= 1
                then()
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
    case general, search, ask, permissions, update, donate, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return L("通用", "General", "General", "عام")
        case .search: return L("搜索", "Search", "Búsqueda", "البحث")
        case .ask: return L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي")
        case .permissions: return L("权限", "Permissions", "Permisos", "الأذونات")
        case .update: return L("更新", "Updates", "Actualizar", "التحديثات")
        case .donate: return L("捐赠", "Donate", "Donar", "التبرع")
        case .about: return L("关于", "About", "Acerca de", "حول")
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .search: return "magnifyingglass"
        case .ask: return "sparkles"
        case .permissions: return "hand.raised.fill"
        case .update: return "arrow.down.circle.fill"
        case .donate: return "heart.fill"
        case .about: return "info"
        }
    }
    var color: Color {
        switch self {
        case .general, .about: return .gray
        case .search, .permissions, .update: return .blue
        case .donate: return .pink
        case .ask: return .purple
        }
    }
    /// 菜单栏菜单里用的小图标：和设置左边一栏的彩色小方块一样
    var menuIcon: NSImage {
        let side: CGFloat = 16
        let base = NSColor(color)
        // 图形涂成白色，镂空的地方（比如「更新」圆圈里的箭头）照样透出底色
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
        // 窗口背景：系统液态玻璃（磨砂的那种，和系统菜单、聚焦搜索一样），跟着「外观 → 液态玻璃」滑块走
        .background { Rectangle().fill(Color.clear).glassEffect(.regular, in: Rectangle()).ignoresSafeArea() }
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
                        Text(L("触控板上拇指和三指合拢 / 张开，点程序坞图标", "Thumb-and-three-finger pinch / spread on the trackpad, and the Dock icon", "Pellizcar / separar con el pulgar y tres dedos en el trackpad, y el icono del Dock", "ضم / فرد الإبهام وثلاثة أصابع على لوحة التعقب، وأيقونة شريط Dock"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $settings.data.spotlightOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("快捷键", "Keyboard shortcut", "Atajo de teclado", "اختصار لوحة المفاتيح"))
                        Text(L("按快捷键打开启动台+ 搜索；用 ⌘空格 时代替系统的聚焦搜索", "Opens Launchpad+ search; with ⌘Space it replaces Spotlight", "Abre la búsqueda de Launchpad+; con ⌘Espacio sustituye a Spotlight", "يفتح بحث \u{2066}Launchpad+\u{2069}؛ ومع ⌘مسافة يحل محل Spotlight"))
                            .font(.footnote).foregroundStyle(.secondary)
                        if SiriAI.available && settings.data.spotlightOn && HotKeyText.isDefault(settings.data.hotKeyCode, settings.data.hotKeyMods) {
                            Text(L("Siri AI：启动台里按空格或双指往下拉；打了字再往下拉，交给 Siri AI 回答", "Siri AI: in Launchpad, press Space or swipe down with two fingers; after typing, swipe down to ask Siri AI", "Siri AI: en Launchpad, pulsa Espacio o desliza dos dedos hacia abajo; tras escribir, desliza hacia abajo para preguntar a Siri AI", "Siri AI: داخل Launchpad اضغط مسافة أو اسحب بإصبعين للأسفل؛ وبعد الكتابة اسحب للأسفل لسؤال Siri AI"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if settings.data.spotlightOn {
                    LabeledContent(L("打开搜索", "Open search", "Abrir búsqueda", "فتح البحث")) { HotKeyRecorder(settings: settings, controller: controller) }
                }
                Toggle(isOn: $settings.data.clipHotOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("最近拷贝", "Recent Copies", "Copias recientes", "النسخ الأخيرة"))
                        Text(L("按快捷键直接打开最近拷贝，选一条回车拷回去，再按一次关掉", "Opens Recent Copies directly; pick one and press Return to copy it, press again to close", "Abre Copias recientes directamente; elige una y pulsa Retorno para copiarla, pulsa otra vez para cerrar", "يفتح النسخ الأخيرة مباشرة؛ اختر عنصرًا واضغط رجوع لنسخه، واضغط مرة أخرى للإغلاق"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if settings.data.clipHotOn {
                    LabeledContent(L("打开最近拷贝", "Open Recent Copies", "Abrir Copias recientes", "فتح النسخ الأخيرة")) {
                        HotKeyRecorder(settings: settings, controller: controller, code: \.clipHotCode, mods: \.clipHotMods, defCode: 9, defMods: optionKey)
                    }
                }
                Toggle(isOn: $settings.data.switcherOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("⌘Tab 切换 App", "⌘Tab app switcher", "Selector de apps ⌘Tab", "مبدّل التطبيقات \u{2066}⌘Tab\u{2069}"))
                        Text(L("只显示有窗口的 App；切换时按 Q 退出", "Only apps with windows; while switching, Q quits", "Solo apps con ventanas; al cambiar, Q cierra", "التطبيقات ذات النوافذ فقط؛ أثناء التبديل: Q للإنهاء"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                // 打开时列表是空的（以前全删了）：补回默认那条「大写锁定 → 回车」
                Toggle(isOn: Binding(get: { settings.data.keyMapOn }, set: { on in
                    var d = settings.data
                    d.keyMapOn = on
                    if on && d.keyMaps.isEmpty { d.keyMaps = SettingsData.defaultKeyMaps }
                    settings.data = d
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("键盘映射", "Key mapping", "Asignación de teclas", "تعيين المفاتيح"))
                        Text(L("比如把大写锁定换成回车，方便一手键盘、一手触控板", "Like Caps Lock to Return: handy with one hand on the keyboard, one on the trackpad", "Como Bloq Mayús a Retorno: cómodo con una mano en el teclado y otra en el trackpad", "مثل \u{2066}Caps Lock\u{2069} إلى الإدخال: مريح بيد على لوحة المفاتيح وأخرى على لوحة التعقب"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if settings.data.keyMapOn { KeyMapEditor(settings: settings) }
            } header: {
                Text(L("代替系统自带的", "Replace System Features", "Sustituir funciones del sistema", "استبدال ميزات النظام"))
            } footer: {
                Text(L("远程控制、虚拟机全屏时（或在它的窗口里点一下），快捷键和 ⌘Tab 就交给那台电脑。",
                       "When a remote-control or VM app is full screen (or after you click in its window), the shortcut and ⌘Tab go to that computer.", "Cuando una app de control remoto o máquina virtual está a pantalla completa (o tras hacer clic en su ventana), el atajo y ⌘Tab van a ese ordenador.", "عندما يكون تطبيق تحكم عن بُعد أو جهاز افتراضي بملء الشاشة (أو بعد النقر في نافذته)، يذهب الاختصار و\u{2066}⌘Tab\u{2069} إلى ذلك الكمبيوتر."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Toggle(L("登录 Mac 时自动打开", "Open at login", "Abrir al iniciar sesión", "الفتح عند تسجيل الدخول"), isOn: Binding(get: { status.loginOn },
                                                                         set: { status.setLogin($0) { controller.scheduleBackup() } }))
                LabeledContent(L("菜单栏图标", "Menu bar icon", "Icono de la barra de menús", "أيقونة شريط القوائم")) {
                    Button(L("在系统设置中管理…", "Manage in System Settings…", "Gestionar en Ajustes del Sistema…", "الإدارة في إعدادات النظام…")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!)
                    }
                }
                Toggle(L("打开启动台时显示菜单栏", "Show menu bar while Launchpad is open", "Mostrar la barra de menús con Launchpad abierto", "إظهار شريط القوائم أثناء فتح Launchpad"), isOn: $settings.data.showMenuBar)
                // 每页图标只给两种（像系统设置里选显示器分辨率）：默认（7×5，和系统原版一样）、更多（8×5，选中了才写出 8 × 5）。换了以后排列不打乱，一页放不下的挪到后面一页
                LabeledContent(L("每页图标", "Icons per page", "Iconos por página", "الأيقونات في كل صفحة")) {
                    Picker("", selection: $settings.data.moreIcons) {
                        Text(L("默认", "Default", "Predeterminado", "افتراضي")).tag(false)
                        Text(L("更多", "More", "Más", "أكثر") + (settings.data.moreIcons ? "  8 × 5" : "")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            } footer: {
                Text(L("菜单栏图标在系统设置的「菜单栏」里打开或关掉；关掉后，在「应用程序」文件夹里再次打开启动台+，就会进入这里的设置。启动台默认全屏、不显示菜单栏；想一直看到菜单栏就打开「显示菜单栏」。\n每页默认和系统原版一样；选「更多」每页多放一列，图标稍微小一点，间距比例不变；图标、间距按 13 寸 MacBook Air 上的比例跟着屏幕等比放大，名字在大屏上适度放大、不会跟图标一样大。换了以后排列不打乱，一页放不下的挪到后面一页。",
                       "Turn the menu bar icon on or off in System Settings → Menu Bar. With it off, open Launchpad+ again from the Applications folder to get to these settings. Launchpad opens full screen with the menu bar hidden; turn on “Show menu bar” to keep it visible.\nPages match the original by default; More adds a column per page, with slightly smaller icons and the same spacing. Icons and spacing scale with the screen in the same proportions as on a 13-inch MacBook Air; names grow more gently on large screens. Switching keeps your layout; whatever no longer fits moves to the next page.", "Activa o desactiva el icono en Ajustes del Sistema → Barra de menús. Si está desactivado, vuelve a abrir Launchpad+ desde la carpeta Aplicaciones para llegar a estos ajustes. Launchpad se abre a pantalla completa, con la barra de menús oculta; activa “Mostrar la barra de menús” para mantenerla visible.\nPor defecto las páginas son como en el original; Más añade una columna por página, con iconos algo más pequeños y el mismo espaciado. Iconos y espacios se escalan con la pantalla en las mismas proporciones que en un MacBook Air de 13 pulgadas; los nombres crecen con más moderación en pantallas grandes. Al cambiar se conserva tu disposición; lo que no cabe pasa a la página siguiente.", "شغّل أيقونة شريط القوائم أو أوقفها من إعدادات النظام ← شريط القوائم. عند إيقافها، افتح \u{2066}Launchpad+\u{2069} مرة أخرى من مجلد التطبيقات للوصول إلى هذه الإعدادات. يفتح Launchpad بملء الشاشة مع إخفاء شريط القوائم؛ شغّل «إظهار شريط القوائم» لإبقائه ظاهرًا.\nتكون الصفحات افتراضيًا مثل الأصل؛ ويضيف «أكثر» عمودًا في كل صفحة بأيقونات أصغر قليلًا والمسافات نفسها. وتتناسب الأيقونات والمسافات مع الشاشة بالنسب نفسها كما في MacBook Air مقاس 13 بوصة، وتكبر الأسماء بقدر أقل على الشاشات الكبيرة. عند التبديل يبقى ترتيبك، وما لا يتسع ينتقل إلى الصفحة التالية."))
                    .font(.footnote).foregroundStyle(.secondary)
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
                Text(L("默认布局适合新电脑：系统 App 在前、按名称排，实用工具收进「其他工具」；自适应布局适合用了一阵的电脑：按最近 30 天用得多少排，几乎不用的收进「其他」。\n备份里有排列和全部设置（代替系统的开关、快捷键、搜索开关、搜索时不显示的 App、登录时打开、菜单栏）。每天自动备份一次，留 10 天；换默认布局、自适应布局、从备份恢复之前也会先存一份，都能在「从备份恢复」里找回。",
                       "Default Layout suits a new Mac: Apple apps first, sorted by name, with utilities in “Other Tools”. Arrange by Use suits a Mac you’ve used for a while: apps sorted by use over the past 30 days, with rarely used ones in “Other”.\nBackups include your layout and all settings (what to replace, the shortcut, search options, apps hidden from search, open at login, menu bar). A backup is made daily and kept for 10 days, and one is saved before any rearranging. Find them in Restore from Backup.",
                       "La disposición predeterminada es ideal para un Mac nuevo: primero las apps de Apple, por nombre, y las utilidades en “Otras herramientas”. Ordenar por uso es ideal para un Mac que ya usas: apps según su uso en los últimos 30 días y las poco usadas en “Otros”.\nLas copias incluyen la disposición y todos los ajustes (qué sustituir, el atajo, las opciones de búsqueda, las apps ocultas en la búsqueda, abrir al iniciar sesión, la barra de menús). Se hace una copia al día durante 10 días y otra antes de reorganizar. Encontrarás las copias en Restaurar desde copia.",
                       "الترتيب الافتراضي مناسب لجهاز Mac جديد: تطبيقات Apple أولًا حسب الاسم، والأدوات المساعدة في «أدوات أخرى». والترتيب حسب الاستخدام مناسب لجهاز تستخدمه منذ مدة: التطبيقات حسب استخدامها في آخر 30 يومًا، وقليلة الاستخدام في «أخرى».\nتشمل النسخ الاحتياطية الترتيب وكل الإعدادات (ما يُستبدل، والاختصار، وخيارات البحث، والتطبيقات المخفية من البحث، والفتح عند تسجيل الدخول، وشريط القوائم). تُنشأ نسخة يوميًا وتُحفظ 10 أيام، ونسخة قبل أي إعادة ترتيب. تجدها في الاستعادة من نسخة احتياطية."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .search:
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
        case .update:
            UpdateSections()
        case .donate:
            DonateSections()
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
        list.append(Item(name: L("辅助功能", "Accessibility", "Accesibilidad", "إمكانية الوصول"), why: L("⌘Tab、⌘空格 响应更快，远程控制、虚拟机在前台时也能用", "Faster ⌘Tab and ⌘Space, even with remote-control or VM apps in front", "⌘Tab y ⌘Espacio más rápidos, incluso con apps de control remoto o máquinas virtuales delante", "\u{2066}⌘Tab\u{2069} و⌘مسافة أسرع، حتى مع تطبيقات التحكم عن بُعد أو الأجهزة الافتراضية في المقدمة"),
                         ok: { AXIsProcessTrusted() },
                         fix: {
                             let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                             _ = AXIsProcessTrustedWithOptions(opts)
                             open(privacy + "?Privacy_Accessibility")
                         }, important: true))
        list.append(Item(name: L("读取剪贴板", "Clipboard access", "Acceso al portapapeles", "الوصول إلى الحافظة"), why: L("「最近拷贝」要记住拷贝过的内容", "Lets Recent Copies remember what you copy", "Permite que Copias recientes recuerde lo que copias", "يتيح للنسخ الأخيرة تذكّر ما تنسخه"),
                         ok: { ClipboardHistory.needsPermission ? ClipboardHistory.readAllowed : nil },
                         fix: { _ = NSPasteboard.general.string(forType: .string); open(privacy + "?Privacy_Pasteboard") }, onMain: true))
        list.append(Item(name: L("录屏与系统录音", "Screen & System Audio Recording", "Grabación de pantalla y audio del sistema", "تسجيل الشاشة وصوت النظام"), why: L("「截图问 AI」要截下你框选的那一块屏幕", "Lets Ask AI capture the part of the screen you select", "Permite que Preguntar a la IA capture la zona de pantalla que selecciones", "يتيح لميزة اسأل الذكاء الاصطناعي التقاط الجزء الذي تحدده من الشاشة"),
                         ok: { AppSettings.shared.data.askOn ? CGPreflightScreenCaptureAccess() : nil },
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

// MARK: - 反馈与捐赠

enum Support {
    static let email = "vrv@live.com"
    /// 捐赠收 USDT：每个网络一个地址（选错网络转不过来）
    static let wallets: [(network: String, address: String)] = [
        ("TRON (TRC20)", "TTWJoriohELeJHr8bcDPHYn15HrZa3faCk"),
        ("Arbitrum One", "0xceba66fbf73875ac80a166026228b574ca4e969d"),
    ]

    /// 捐赠地址的二维码（钱包、交易所 App 扫一下就能填好地址）：画成普通图片记住；
    /// 打开设置窗口时就在后台先画好（第一次画要准备图像引擎，放在主线程上会卡一下）
    private static var qrCache: [String: NSImage] = [:]
    static func qrImage(_ text: String) -> NSImage? {
        if let img = qrCache[text] { return img }
        guard let img = drawQR(text) else { return nil }
        qrCache[text] = img
        return img
    }
    private static func drawQR(_ text: String) -> NSImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext(options: [.useSoftwareRenderer: false]).createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: out.extent.size)
    }
    static func prepareQR() {
        let need = wallets.map(\.address).filter { qrCache[$0] == nil }
        guard !need.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            let drawn = need.compactMap { a in drawQR(a).map { (a, $0) } }
            DispatchQueue.main.async { for (a, img) in drawn where qrCache[a] == nil { qrCache[a] = img } }
        }
    }
}

// MARK: - 检查更新：直接问 GitHub 最新发布的是哪一版（不用自己的服务器、不带任何个人信息）；有新的就提醒，点了打开下载页

enum Updater {
    static let api = URL(string: "https://api.github.com/repos/dy21288/launchpad-plus/releases/latest")!
    static let page = URL(string: "https://github.com/dy21288/launchpad-plus/releases/latest")!
    private static let lastKey = "update.lastCheck", toldKey = "update.toldVersion"
    static var lastCheck: Date? { UserDefaults.standard.object(forKey: lastKey) as? Date }

    /// 版本号比大小：1.10 > 1.9，1.7 > 1.6.1
    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// GitHub 上最新发布的版本号；没联网、查不到就是 nil
    static func latest(_ done: @escaping (String?) -> Void) {
        var r = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("Launchpad-Plus", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { data, resp, _ in
            var v: String?
            if (resp as? HTTPURLResponse)?.statusCode == 200, let data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = obj["tag_name"] as? String {
                v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            }
            DispatchQueue.main.async { done(v) }
        }.resume()
    }

    /// 自动检查：一天最多查一次；同一个新版本只提醒一次；查不到什么都不说
    static func autoCheck(found: @escaping (String) -> Void) {
        let d = UserDefaults.standard
        if let last = d.object(forKey: lastKey) as? Date, Date().timeIntervalSince(last) < 20 * 3600 { return }
        latest { v in
            guard let v else { return }
            d.set(Date(), forKey: lastKey)
            guard newer(v, than: Controller.version), d.string(forKey: toldKey) != v else { return }
            d.set(v, forKey: toldKey)
            found(v)
        }
    }

    /// 设置「关于」里的「检查更新…」：不管有没有新版都告诉结果
    static func manualCheck() {
        latest { v in
            guard let v else {
                tell(L("暂时连不上 GitHub", "Couldn’t reach GitHub", "No se pudo conectar con GitHub", "تعذّر الوصول إلى GitHub"), L("请检查网络后再试。", "Check your connection and try again.", "Comprueba la conexión e inténtalo de nuevo.", "تحقق من اتصالك وحاول مرة أخرى."))
                return
            }
            UserDefaults.standard.set(Date(), forKey: lastKey)
            SettingsStatus.shared.refresh()
            if newer(v, than: Controller.version) { offer(v) }
            else { tell(L("已经是最新版本", "You’re up to date", "Ya tienes la última versión", "لديك أحدث إصدار"), L("启动台+ \(Controller.version) 是现在最新的版本。", "Launchpad+ \(Controller.version) is the latest version.", "Launchpad+ \(Controller.version) es la última versión.", "\u{2066}Launchpad+\u{2069} \(Controller.version) هو أحدث إصدار.")) }
        }
    }

    static func offer(_ v: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("启动台+ 有新版本 \(v)", "Launchpad+ \(v) is available", "Launchpad+ \(v) está disponible", "يتوفر \u{2066}Launchpad+\u{2069} \(v)")
        a.informativeText = L("现在用的是 \(Controller.version)。下载后打开安装包，把启动台+ 拖进「应用程序」替换，排列和设置都会保留。",
                              "You have \(Controller.version). Download it, open the installer and drag Launchpad+ to Applications to replace it. Your layout and settings are kept.", "Tienes la \(Controller.version). Descárgala, abre el instalador y arrastra Launchpad+ a Aplicaciones para reemplazarla. Se conservan tu disposición y tus ajustes.", "لديك الإصدار \(Controller.version). نزّل الإصدار الجديد وافتح المثبّت واسحب \u{2066}Launchpad+\u{2069} إلى التطبيقات لاستبداله. سيُحتفظ بترتيبك وإعداداتك.")
        a.addButton(withTitle: L("去下载", "Download", "Descargar", "تنزيل"))
        a.addButton(withTitle: L("以后再说", "Later", "Más tarde", "لاحقًا"))
        if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(page) }
    }

    private static func tell(_ title: String, _ info: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        a.runModal()
    }
}

/// 关于启动台+：功能说明、反馈邮件、捐赠（地址、二维码、一键拷贝）
/// 设置里「关于」那一栏：版本、功能说明、反馈、捐赠
/// 设置里「更新」那一栏：现在的版本、上次检查时间、手动检查
struct UpdateSections: View {
    @ObservedObject private var status = SettingsStatus.shared
    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("启动台+ \(Controller.version)", "Launchpad+ \(Controller.version)")).font(.headline)
                    Text(lastText).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(L("检查更新…", "Check for Updates…", "Buscar actualizaciones…", "التحقق من التحديثات…")) { Updater.manualCheck() }
            }
            .padding(.vertical, 4)
        } footer: {
            Text(L("每天自动检查一次，有新版本会提醒你，点「去下载」打开 GitHub 下载页。只问 GitHub 最新的版本号，不发送任何个人信息。",
                   "Launchpad+ checks once a day and lets you know when a new version is out; “Download” opens the GitHub download page. It only asks GitHub for the latest version number and sends no personal information.", "Launchpad+ comprueba una vez al día y te avisa cuando hay una versión nueva; “Descargar” abre la página de descarga de GitHub. Solo pregunta a GitHub el número de la última versión y no envía ningún dato personal.", "يتحقق \u{2066}Launchpad+\u{2069} مرة يوميًا وينبهك عند صدور إصدار جديد، وزر «تنزيل» يفتح صفحة التنزيل على GitHub. يسأل GitHub عن رقم أحدث إصدار فقط ولا يرسل أي معلومات شخصية."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var lastText: String {
        guard let d = status.lastCheck else { return L("还没检查过", "Not checked yet", "Aún no se ha comprobado", "لم يتم التحقق بعد") }
        return L("上次检查：", "Last checked: ", "Última comprobación: ", "آخر تحقق: ") + Self.dateFormat.string(from: d)
    }
}

/// 设置里「捐赠」那一栏
struct DonateSections: View {
    @State private var copied = ""

    var body: some View {
        Section {
            Text(L("启动台+ 免费使用。如果它对你有帮助，欢迎捐赠支持后续更新。", "Launchpad+ is free. If it helps you, a donation supports future updates.", "Launchpad+ es gratis. Si te resulta útil, una donación ayuda a futuras actualizaciones.", "\u{2066}Launchpad+\u{2069} مجاني. إن كان مفيدًا لك، فتبرعك يدعم التحديثات القادمة."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Support.wallets, id: \.address) { w in
            Section {
                HStack(alignment: .top, spacing: 16) {
                    if let qr = Support.qrImage(w.address) {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 112, height: 112)
                            .padding(8).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("USDT · \(w.network) 网络", "USDT · \(w.network) network", "USDT · red \(w.network)", "USDT · شبكة \(w.network)")).font(.callout.weight(.semibold))
                        Text(w.address)
                            .font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Button(copied == w.address ? L("已拷贝 ✓", "Copied ✓", "Copiado ✓", "تم النسخ ✓") : L("拷贝地址", "Copy Address", "Copiar dirección", "نسخ العنوان")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(w.address, forType: .string)
                            copied = w.address
                        }
                        Text(L("请选择 \(w.network) 网络转账，选错网络将无法找回。", "Send on the \(w.network) network only. Funds sent on another network cannot be recovered.", "Envía solo por la red \(w.network). Los fondos enviados por otra red no se pueden recuperar.", "أرسل عبر شبكة \(w.network) فقط. لا يمكن استرداد الأموال المرسلة عبر شبكة أخرى."))
                            .font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }
        }
    }
}

struct AboutSections: View {
    let controller: Controller
    @State private var emailCopied = false

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Lang.app).font(.title2.bold())
                    Text(L("版本 ", "Version ", "Versión ", "الإصدار ") + Controller.version).foregroundStyle(.secondary)
                    Text(Controller.guideIntro).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            Button(L("再看一次介绍…", "Show Welcome Again…", "Ver la bienvenida otra vez…", "عرض الترحيب مجددًا…")) { controller.showWelcome(replay: true) }
        }
        Section {
            ForEach(Controller.guide, id: \.self) { sec in
                VStack(alignment: .leading, spacing: 3) {
                    Text(sec.title).font(.headline)
                    ForEach(sec.lines, id: \.self) { line in
                        Text("· " + line).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text(L("功能说明", "Guide", "Guía", "الدليل"))
        }
        Section {
            HStack(spacing: 12) {
                Text(L("遇到问题或想要新功能，欢迎发邮件到 ", "Found a problem or want a new feature? Email ", "¿Algún problema o quieres una función nueva? Escribe a ", "هل واجهت مشكلة أو تريد ميزة جديدة؟ راسلنا على ") + Support.email)
                    .foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(emailCopied ? L("已拷贝 ✓", "Copied ✓", "Copiado ✓", "تم النسخ ✓") : L("拷贝邮箱", "Copy Email", "Copiar correo", "نسخ البريد الإلكتروني")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Support.email, forType: .string)
                    emailCopied = true
                }
            }
        } header: {
            Text(L("反馈", "Feedback", "Comentarios", "الملاحظات"))
        }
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
private func permissionsAllOK(_ status: SettingsStatus) -> Bool {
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
                    Text(allOK ? L("手势、⌘空格、⌘Tab 都能用了。", "Gestures, ⌘Space and ⌘Tab are ready.", "Los gestos, ⌘Espacio y ⌘Tab están listos.", "الإيماءات و⌘مسافة و\u{2066}⌘Tab\u{2069} جاهزة.")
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

// MARK: - 欢迎页：第一次装好打开时出来一次（以后在 设置 → 关于 里能再看）。
// 第 1 页：每个功能一行（说明 + 开关 + 快捷键 / 键盘映射就地改），再加和 Siri AI 怎么一起用；
// 第 2 页：权限（实时打勾）+ 常用操作速查。信息尽量密，一眼看完能直接上手

enum Welcome {
    static var allowHint: String {
        L("点「去允许」，在打开的系统设置里把「启动台+」的开关打开，这里会自动打勾。",
          "Click “Allow”, then turn on Launchpad+ in the System Settings page that opens. This list updates by itself.",
          "Haz clic en “Permitir” y activa Launchpad+ en la página de Ajustes del Sistema que se abre. Esta lista se actualiza sola.",
          "انقر «السماح»، ثم فعّل \u{2066}Launchpad+\u{2069} في صفحة إعدادات النظام التي تُفتح. تتحدث هذه القائمة تلقائيًا.")
    }
    static var pinch: String { L("拇指和三指合拢", "Thumb + 3-finger pinch", "Pellizco pulgar + 3 dedos", "ضمّ الإبهام و3 أصابع") }
    static var swipe: String { L("双指下拉", "2-finger swipe down", "Deslizar 2 dedos abajo", "سحب بإصبعين للأسفل") }
    static var space: String { HotKeyText.key(49) }
}

/// 按键、手势的小标签（像键帽）
struct KeyChip: View {
    let text: String
    var body: some View {
        Text(text).font(.callout.weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
            .fixedSize()
    }
}

/// 速查表：左边几个键 / 手势（「或」的关系），右边做什么
struct KeyGrid: View {
    let rows: [(keys: [String], text: String)]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                GridRow {
                    HStack(spacing: 4) {
                        ForEach(Array(r.keys.enumerated()), id: \.offset) { i, k in
                            if i > 0 { Text("/").foregroundStyle(.tertiary) }
                            KeyChip(text: k)
                        }
                    }
                    Text(r.text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// 欢迎页里一个功能一行：彩色小图标、名字、说明，右边开关（和快捷键），下面可以再挂东西（键盘映射列表）
struct WelcomeRow<Trailing: View, Below: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    let trailing: Trailing
    let below: Below
    init(_ symbol: String, _ color: Color, _ title: String, _ detail: String,
         @ViewBuilder trailing: () -> Trailing, @ViewBuilder below: () -> Below = { EmptyView() }) {
        self.symbol = symbol; self.color = color; self.title = title; self.detail = detail
        self.trailing = trailing(); self.below = below()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                trailing
            }
            below.padding(.leading, 40)
        }
        .padding(.vertical, 10)
    }
}

struct WelcomeView: View {
    @ObservedObject var settings: AppSettings
    let controller: Controller
    let firstRun: Bool      // 第一次打开：选完才接管；再看一次：开关马上生效（和设置里一样）
    let height: CGFloat
    @ObservedObject private var status = SettingsStatus.shared
    @State private var page = 0
    @State private var login = true   // 第一次打开时的「登录时自动打开」（选完才生效）

    private var hk: String { HotKeyText.text(code: settings.data.hotKeyCode, mods: settings.data.hotKeyMods) }
    private var clipHK: String { HotKeyText.text(code: settings.data.clipHotCode, mods: settings.data.clipHotMods) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Group {
                    if page == 0 { features } else { permissions }
                }
                .padding(.horizontal, 26).padding(.top, 26).padding(.bottom, 16)
                .id(page)
                .transition(.opacity)
            }
            .scrollBounceBehavior(.basedOnSize)
            Divider().opacity(0.6)
            buttons.padding(.horizontal, 26).padding(.vertical, 14)
        }
        .frame(width: 700, height: height)
        .background { Rectangle().fill(Color.clear).glassEffect(.regular, in: Rectangle()).ignoresSafeArea() }
        .animation(.smooth(duration: 0.2), value: page)
        .onChange(of: page) { SettingsStatus.shared.watch("welcome", page == 1) }
        .onDisappear { SettingsStatus.shared.watch("welcome", false) }
    }

    // MARK: 第 1 页：功能

    private var features: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("欢迎使用启动台+", "Welcome to Launchpad+", "Te damos la bienvenida a Launchpad+", "مرحبًا بك في \u{2066}Launchpad+\u{2069}"))
                        .font(.title2.bold())
                    Text(L("找回 Mac 上的启动台，另带全能搜索、最近拷贝、⌘Tab 切换和键盘映射。每项都能单独开关、改快捷键，以后在设置里也能改。",
                           "Brings Launchpad back to your Mac, plus all-in-one search, Recent Copies, ⌘Tab switching and key mapping. Turn each on or off and set its shortcut here, or change it later in Settings.",
                           "Recupera Launchpad en tu Mac, con búsqueda total, Copias recientes, cambio de apps con ⌘Tab y asignación de teclas. Activa cada función y elige su atajo aquí, o cámbialo luego en Ajustes.",
                           "يعيد Launchpad إلى جهاز Mac، مع بحث شامل والنسخ الأخيرة والتبديل بـ \u{2066}⌘Tab\u{2069} وتعيين المفاتيح. شغّل كل ميزة أو أوقفها واختر اختصارها هنا، أو غيّرها لاحقًا من الإعدادات."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            featureRows
            if SiriAI.available { siriBox }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(L("登录 Mac 时自动打开", "Open at login", "Abrir al iniciar sesión", "الفتح عند تسجيل الدخول"), isOn: loginBinding)
                    .toggleStyle(.checkbox)
                Text(L("退出启动台+ 就把这些全部还给系统。只联网检查更新，不收集任何数据。",
                       "Quit Launchpad+ to give all of this back to the system. It only goes online to check for updates and collects no data.",
                       "Sal de Launchpad+ para devolver todo esto al sistema. Solo se conecta para buscar actualizaciones y no recopila datos.",
                       "أنهِ \u{2066}Launchpad+\u{2069} لإعادة كل هذا إلى النظام. لا يتصل بالإنترنت إلا للتحقق من التحديثات ولا يجمع أي بيانات."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var loginBinding: Binding<Bool> {
        firstRun ? $login : Binding(get: { status.loginOn }, set: { status.setLogin($0) { controller.scheduleBackup() } })
    }

    private func toggle(_ on: Binding<Bool>) -> some View {
        Toggle("", isOn: on).labelsHidden().toggleStyle(.switch).controlSize(.small)
    }

    private var featureRows: some View {
        VStack(spacing: 0) {
            WelcomeRow("square.grid.3x3.fill", .blue, L("启动台", "Launchpad"),
                       L("拇指和三指合拢打开、张开关闭，也能点程序坞图标。拖动排位置，拖到另一个图标上建文件夹；空白处拉框多选、一起拖；按住 Option 点 ✕ 删除。",
                         "Pinch with thumb and three fingers to open, spread to close, or click the Dock icon. Drag to rearrange, drop onto another icon to make a folder, drag a box on empty space to select several, and hold Option and click ✕ to delete.",
                         "Pellizca con el pulgar y tres dedos para abrir y separa para cerrar, o haz clic en el icono del Dock. Arrastra para ordenar, suelta sobre otro icono para crear una carpeta, arrastra un recuadro en un espacio vacío para seleccionar varias y mantén Opción y haz clic en ✕ para eliminar.",
                         "اضمم الإبهام وثلاثة أصابع للفتح وافردها للإغلاق، أو انقر أيقونة شريط Dock. اسحب لإعادة الترتيب، وأفلت فوق أيقونة أخرى لإنشاء مجلد، واسحب مربعًا في مساحة فارغة لتحديد عدة تطبيقات، واضغط Option مع النقر على ✕ للحذف.")) {
                toggle($settings.data.replaceSystem)
            }
            Divider().padding(.leading, 40)
            WelcomeRow("magnifyingglass", .indigo, L("全能搜索", "Search Everything", "Búsqueda total", "البحث الشامل"),
                       L("默认 ⌘空格，代替系统的聚焦。搜 App、系统设置、文件、网页；算算式、换算单位（5km、100斤）、查词典；打「锁屏」「关机」直接执行；拼音首字母、打错字也能找到，常选的排第一。",
                         "⌘Space by default, in place of Spotlight. Find apps, settings, files and the web; do sums, convert units (5km, 30°C) and look up words; type “Lock Screen” or “Shut Down” to run it. Finds apps even with typos and puts your usual pick first.",
                         "⌘Espacio por defecto, en lugar de Spotlight. Busca apps, ajustes, archivos y la web; haz cálculos, convierte unidades (5km, 30°C) y consulta palabras; escribe “Bloquear pantalla” o “Apagar” para ejecutarlo. Encuentra apps aunque escribas mal y pone primero lo que sueles elegir.",
                         "افتراضيًا ⌘مسافة بدلًا من Spotlight. ابحث عن التطبيقات والإعدادات والملفات والويب؛ وأجرِ العمليات الحسابية وحوّل الوحدات (\u{2066}5km\u{2069}، \u{2066}30°C\u{2069}) وابحث عن معاني الكلمات؛ واكتب «قفل الشاشة» أو «إيقاف التشغيل» لتنفيذه. يجد التطبيقات حتى مع الأخطاء الإملائية ويضع اختيارك المعتاد أولًا.")) {
                toggle($settings.data.spotlightOn)
            } below: {
                if settings.data.spotlightOn {
                    LabeledContent(L("快捷键", "Shortcut", "Atajo", "الاختصار")) { HotKeyRecorder(settings: settings, controller: controller) }
                }
            }
            Divider().padding(.leading, 40)
            WelcomeRow("doc.on.clipboard", .orange, L("最近拷贝", "Recent Copies", "Copias recientes", "النسخ الأخيرة"),
                       L("拷贝过的文字、图片、文件都记着（只在本机）。按快捷键或在空搜索框里按 ↑↓ 打开，选一条回车拷回去，再 ⌘V 粘贴；再按一次快捷键关掉。",
                         "Remembers the text, images and files you copy (on this Mac only). Press the shortcut, or ↑↓ in the empty search field, pick one and press Return to copy it again, then paste with ⌘V. Press the shortcut again to close.",
                         "Recuerda el texto, las imágenes y los archivos que copias (solo en este Mac). Pulsa el atajo, o ↑↓ con la búsqueda vacía, elige uno y pulsa Retorno para copiarlo de nuevo; luego pega con ⌘V. Vuelve a pulsar el atajo para cerrar.",
                         "يتذكر النصوص والصور والملفات التي تنسخها (على هذا الـ Mac فقط). اضغط الاختصار، أو ↑↓ في حقل البحث الفارغ، واختر عنصرًا واضغط رجوع لنسخه مجددًا، ثم الصق بـ \u{2066}⌘V\u{2069}. اضغط الاختصار مرة أخرى للإغلاق.")) {
                toggle($settings.data.clipHotOn)
            } below: {
                if settings.data.clipHotOn {
                    LabeledContent(L("快捷键", "Shortcut", "Atajo", "الاختصار")) {
                        HotKeyRecorder(settings: settings, controller: controller, code: \.clipHotCode, mods: \.clipHotMods, defCode: 9, defMods: optionKey)
                    }
                }
            }
            Divider().padding(.leading, 40)
            WelcomeRow("sparkles", .purple, L("截图问 AI", "Ask AI about a screenshot", "Preguntar a la IA con una captura", "اسأل الذكاء الاصطناعي عن لقطة"),
                       L("按快捷键，框一块屏幕，打一句想问的（不写直接回车也行），答案就出在小窗口里，还能接着问。用你自己的 AI 接口（ChatGPT、Gemini、DeepSeek、Claude 都行），打开后到 设置 → 问 AI 填地址、密钥和模型。",
                         "Press the shortcut, drag a box on the screen and type your question (or just press Return). The answer appears in a small window and you can keep asking. It uses your own AI service (ChatGPT, Gemini, DeepSeek, Claude…): after turning it on, enter the address, key and model in Settings → Ask AI.",
                         "Pulsa el atajo, arrastra un recuadro en la pantalla y escribe tu pregunta (o pulsa Retorno sin más). La respuesta aparece en una ventana pequeña y puedes seguir preguntando. Usa tu propio servicio de IA (ChatGPT, Gemini, DeepSeek, Claude…): tras activarlo, introduce la dirección, la clave y el modelo en Ajustes → Preguntar a la IA.",
                         "اضغط الاختصار واسحب مربعًا على الشاشة واكتب سؤالك (أو اضغط رجوع مباشرة). تظهر الإجابة في نافذة صغيرة ويمكنك متابعة الأسئلة. يستخدم خدمة الذكاء الاصطناعي الخاصة بك (\u{2066}ChatGPT\u{2069}، \u{2066}Gemini\u{2069}، \u{2066}DeepSeek\u{2069}، \u{2066}Claude\u{2069}…): بعد تشغيله أدخل العنوان والمفتاح والنموذج في الإعدادات ← اسأل الذكاء الاصطناعي.")) {
                toggle($settings.data.askOn)
            } below: {
                if settings.data.askOn {
                    LabeledContent(L("快捷键", "Shortcut", "Atajo", "الاختصار")) {
                        HotKeyRecorder(settings: settings, controller: controller, code: \.askHotCode, mods: \.askHotMods, defCode: 19, defMods: shiftKey | cmdKey)
                    }
                }
            }
            Divider().padding(.leading, 40)
            WelcomeRow("command", .purple, L("⌘Tab 切换 App", "⌘Tab app switcher", "Selector de apps ⌘Tab", "مبدّل التطبيقات \u{2066}⌘Tab\u{2069}"),
                       L("只列有窗口的 App；窗口全缩进程序坞的，切过去自动放出来；切换时按 Q 退出那个 App。",
                         "Lists only apps with windows; if all of an app’s windows are minimized, switching to it brings one back. Press Q while switching to quit that app.",
                         "Solo muestra apps con ventanas; si todas sus ventanas están minimizadas, al cambiar a ella se restaura una. Pulsa Q al cambiar para cerrar esa app.",
                         "يعرض التطبيقات ذات النوافذ فقط؛ وإذا كانت كل نوافذ التطبيق مصغّرة فإن التبديل إليه يعيد إحداها. اضغط Q أثناء التبديل لإنهاء ذلك التطبيق.")) {
                toggle($settings.data.switcherOn)
            }
            Divider().padding(.leading, 40)
            WelcomeRow("keyboard", .green, L("键盘映射", "Key mapping", "Asignación de teclas", "تعيين المفاتيح"),
                       L("把键换成别的键（最多 5 个），所有键盘、输密码时都有效，比如大写锁定换成回车，一手键盘、一手触控板更顺手。打开后点左边的键改「哪个键」，点右边改「换成什么」，「添加…」再加一条。",
                         "Turn keys into other keys (up to 5), on every keyboard and even in password fields — like Caps Lock into Return, handy with one hand on the keyboard and one on the trackpad. Once on, click the left key to choose which key, the right one for what it becomes, and Add… for another.",
                         "Convierte unas teclas en otras (hasta 5), en todos los teclados e incluso en contraseñas; por ejemplo Bloq Mayús en Retorno, cómodo con una mano en el teclado y otra en el trackpad. Al activarlo, haz clic en la tecla de la izquierda para elegir cuál, en la de la derecha para elegir en qué se convierte, y en Añadir… para otra.",
                         "حوّل المفاتيح إلى مفاتيح أخرى (حتى 5)، على كل لوحات المفاتيح وحتى عند كتابة كلمات المرور — مثل \u{2066}Caps Lock\u{2069} إلى الإدخال، وهو مريح بيد على لوحة المفاتيح وأخرى على لوحة التعقب. بعد التشغيل، انقر المفتاح الأول لاختيار المفتاح، والثاني لاختيار ما يصبح عليه، و«إضافة…» لإضافة آخر.")) {
                // 打开时列表是空的（以前全删了）：补回默认那条「大写锁定 → 回车」
                toggle(Binding(get: { settings.data.keyMapOn }, set: { on in
                    var d = settings.data
                    d.keyMapOn = on
                    if on && d.keyMaps.isEmpty { d.keyMaps = SettingsData.defaultKeyMaps }
                    settings.data = d
                }))
            } below: {
                if settings.data.keyMapOn {
                    VStack(alignment: .leading, spacing: 6) { KeyMapEditor(settings: settings, inline: true) }
                }
            }
        }
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    /// 和 Siri AI 怎么一起用（系统有 Siri AI 才显示）
    private var siriBox: some View {
        var rows: [(keys: [String], text: String)] = [
            ([Welcome.space, Welcome.swipe], L("在启动台里：启动台让开，切到 Siri AI", "In Launchpad: Launchpad steps aside and Siri AI opens", "En Launchpad: se aparta y se abre Siri AI", "داخل Launchpad: يتنحّى ويُفتح \u{2066}Siri AI\u{2069}")),
            ([Welcome.swipe], L("在搜索里打了字：把这句话交给 Siri AI 回答", "After typing in search: ask Siri AI what you typed", "Tras escribir en la búsqueda: pregunta a Siri AI lo que escribiste", "بعد الكتابة في البحث: اسأل \u{2066}Siri AI\u{2069} عمّا كتبته")),
        ]
        if settings.data.spotlightOn {
            rows.append(([hk], L("Siri AI 浮着时：收起它；再按一次打开启动台", "While Siri AI is up: put it away; press again to open Launchpad", "Con Siri AI abierta: ciérrala; pulsa otra vez para abrir Launchpad", "أثناء ظهور \u{2066}Siri AI\u{2069}: أخفِه؛ واضغط مجددًا لفتح Launchpad")))
        }
        rows.append(([Welcome.pinch],
                     L("Siri AI 浮着时打开启动台：只有搜索框就收起它；正在对话就让对话页面浮着，键盘交给启动台",
                       "Opening Launchpad while Siri AI is up: its search bar closes; a conversation stays afloat and the keyboard moves to Launchpad",
                       "Abrir Launchpad con Siri AI abierta: su barra de búsqueda se cierra; una conversación sigue flotando y el teclado pasa a Launchpad",
                       "فتح Launchpad أثناء ظهور \u{2066}Siri AI\u{2069}: يُغلق شريط البحث؛ وتبقى المحادثة عائمة وتنتقل لوحة المفاتيح إلى Launchpad")))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: SiriAI.icon).resizable().frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("和 Siri AI 一起用", "Working with Siri AI", "Con Siri AI", "العمل مع \u{2066}Siri AI\u{2069}")).font(.body.weight(.semibold))
                    Text(L("启动台+ 和 Siri AI 一下就能互相切换：", "Launchpad+ and Siri AI switch to each other in one move:", "Launchpad+ y Siri AI se alternan con un solo gesto:", "ينتقل \u{2066}Launchpad+\u{2069} و\u{2066}Siri AI\u{2069} أحدهما إلى الآخر بحركة واحدة:"))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            KeyGrid(rows: rows).padding(.leading, 38)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    // MARK: 第 2 页：权限 + 速查

    private var permissions: some View {
        let allOK = permissionsAllOK(status)
        let d = settings.data
        var rows: [(keys: [String], text: String)] = []
        if d.replaceSystem { rows.append(([Welcome.pinch, L("程序坞图标", "Dock icon", "Icono del Dock", "أيقونة Dock")], L("打开启动台；手指张开关闭", "Open Launchpad; spread to close", "Abrir Launchpad; separa para cerrar", "فتح Launchpad؛ افرد للإغلاق"))) }
        if d.spotlightOn { rows.append(([hk], L("搜索（再按一次关）", "Search (press again to close)", "Buscar (pulsa otra vez para cerrar)", "البحث (اضغط مجددًا للإغلاق)"))) }
        if d.clipHotOn { rows.append(([clipHK, "↑↓"], L("最近拷贝：回车拷回去，再 ⌘V 粘贴", "Recent Copies: Return copies, then ⌘V pastes", "Copias recientes: Retorno copia y ⌘V pega", "النسخ الأخيرة: رجوع للنسخ ثم \u{2066}⌘V\u{2069} للصق"))) }
        if d.askOn { rows.append(([HotKeyText.text(code: d.askHotCode, mods: d.askHotMods)], L("截图问 AI：框一块屏幕就能问", "Ask AI: drag a box on the screen and ask", "Preguntar a la IA: arrastra un recuadro y pregunta", "اسأل الذكاء الاصطناعي: اسحب مربعًا على الشاشة واسأل"))) }
        if d.switcherOn { rows.append((["⌘Tab"], L("切换 App；按住 ⌘ 再按 Q 退出它", "Switch apps; keep ⌘ held and press Q to quit one", "Cambiar de app; con ⌘ pulsado, Q cierra", "التبديل بين التطبيقات؛ مع إبقاء ⌘ اضغط Q للإنهاء"))) }
        if SiriAI.available { rows.append(([Welcome.space, Welcome.swipe], L("在启动台里切到 Siri AI", "Switch to Siri AI from Launchpad", "Pasar a Siri AI desde Launchpad", "الانتقال إلى \u{2066}Siri AI\u{2069} من Launchpad"))) }
        rows.append((["⌘,"], L("设置（启动台开着时；菜单栏的「+」图标里也有）", "Settings (while Launchpad is open; also in the menu bar + icon)", "Ajustes (con Launchpad abierto; también en el icono + de la barra de menús)", "الإعدادات (أثناء فتح Launchpad؛ وأيضًا من أيقونة + في شريط القوائم)")))
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(allOK ? L("都准备好了", "All set", "Todo listo", "كل شيء جاهز") : L("最后一步：打开权限", "Last step: permissions", "Último paso: permisos", "الخطوة الأخيرة: الأذونات"))
                        .font(.title2.bold())
                    Text(allOK ? L("下面这些现在就能用。", "Everything below works now.", "Ya puedes usar todo lo de abajo.", "كل ما يلي يعمل الآن.") : Welcome.allowHint)
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            PermissionRows()
            VStack(alignment: .leading, spacing: 10) {
                Text(L("常用操作", "Quick Reference", "Referencia rápida", "مرجع سريع")).font(.body.weight(.semibold))
                KeyGrid(rows: rows)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            VStack(alignment: .leading, spacing: 6) {
                Text(L("更多小技巧", "More Tips", "Más trucos", "نصائح أخرى")).font(.body.weight(.semibold)).padding(.bottom, 2)
                ForEach(Self.tips, id: \.self) { t in
                    Text("· " + t).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
    }

    /// 第 1 页没讲到、又常用的
    private static var tips: [String] {
        [
            L("方向键选中 App 按空格 = 预览（和访达一样）；搜索结果里的文件按 ⌘Y 预览；打网址回车直接打开",
              "Select an app with the arrow keys and press Space to preview it, like in Finder; press ⌘Y to preview a file in search; type an address and press Return to open it",
              "Selecciona una app con las flechas y pulsa Espacio para previsualizarla, como en Finder; pulsa ⌘Y para previsualizar un archivo en la búsqueda; escribe una dirección y pulsa Retorno para abrirla",
              "حدّد تطبيقًا بمفاتيح الأسهم واضغط مسافة لمعاينته كما في Finder؛ واضغط \u{2066}⌘Y\u{2069} لمعاينة ملف في البحث؛ واكتب عنوانًا واضغط رجوع لفتحه"),
            L("App 拖进程序坞 = 固定到程序坞；拖着图标到屏幕左右边上停一下 = 翻页",
              "Drag an app into the Dock to keep it there; hold a dragged icon at the left or right edge to change pages",
              "Arrastra una app al Dock para fijarla; mantén un icono arrastrado en el borde izquierdo o derecho para cambiar de página",
              "اسحب تطبيقًا إلى شريط Dock لتثبيته؛ وأبقِ الأيقونة المسحوبة عند الحافة اليسرى أو اليمنى لتغيير الصفحة"),
            L("设置里「默认布局」排回新电脑的样子，「自适应布局」按用得多少重排；排列每天自动备份",
              "In Settings, Default Layout starts fresh and Arrange by Use sorts apps by how much you use them; your layout is backed up daily",
              "En Ajustes, Disposición predeterminada lo deja como nuevo y Ordenar por uso coloca las apps según cuánto las usas; la disposición se copia a diario",
              "في الإعدادات، يعيد «الترتيب الافتراضي» الشكل الأصلي ويرتّب «الترتيب حسب الاستخدام» التطبيقات حسب استخدامك؛ ويُنسخ الترتيب احتياطيًا يوميًا"),
            L("在 设置 → 搜索 里允许后，还能搜备忘录、信息、联系人、日历、提醒事项、Safari",
              "Allow it in Settings → Search to also search Notes, Messages, Contacts, Calendar, Reminders and Safari",
              "Permítelo en Ajustes → Búsqueda para buscar también en Notas, Mensajes, Contactos, Calendario, Recordatorios y Safari",
              "اسمح بذلك من الإعدادات ← البحث للبحث أيضًا في الملاحظات والرسائل وجهات الاتصال والتقويم والتذكيرات وSafari"),
            L("远程控制、虚拟机全屏时（或在它的窗口里点一下），快捷键和 ⌘Tab 交给那台电脑",
              "When a remote-control or VM app is full screen (or after you click in its window), shortcuts and ⌘Tab go to that computer",
              "Cuando una app de control remoto o máquina virtual está a pantalla completa (o tras hacer clic en su ventana), los atajos y ⌘Tab van a ese ordenador",
              "عندما يكون تطبيق تحكم عن بُعد أو جهاز افتراضي بملء الشاشة (أو بعد النقر في نافذته)، تذهب الاختصارات و\u{2066}⌘Tab\u{2069} إلى ذلك الكمبيوتر"),
        ]
    }

    // MARK: 按钮

    private var buttons: some View {
        HStack(spacing: 10) {
            if page == 0 {
                if firstRun {
                    Button(L("全都不用", "Use None", "No usar ninguna", "عدم استخدام أي منها")) { controller.welcomeChose(skipAll: true, login: false) }
                }
            } else {
                Button(L("上一步", "Back", "Atrás", "رجوع")) { page = 0 }
            }
            Spacer()
            Text("\(page + 1) / 2").font(.footnote).foregroundStyle(.tertiary)
            Spacer()
            if page == 0 {
                Button(L("继续", "Continue", "Continuar", "متابعة")) {
                    if firstRun { controller.welcomeChose(skipAll: false, login: login) }
                    page = 1
                }
                .keyboardShortcut(.defaultAction)
            } else {
                Button(L("开始使用", "Get Started", "Empezar", "ابدأ")) { controller.welcomeFinished() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }
}
