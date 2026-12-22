// ⌘空格 搜索里苹果自带 App 的内容：快捷指令、联系人、备忘录、信息、日历、提醒事项、Safari 书签（含个人收藏）。
// 系统聚焦的 App 内容索引不对别的 App 开放（实测查不到），所以像 Raycast 一样直接读这些 App 自己的数据，各要对应的权限
import AppKit
import Contacts
import EventKit
import SQLite3
import Compression

// MARK: - 一条结果

enum ContentOpen: Equatable {
    case url(URL)                            // 用对应的 App 打开到这一条
    case safari(URL)                         // 网页：用 Safari 打开
    case browser(URL, String)                // 网页：用这个浏览器（App 身份）打开
    case shortcut(id: String, name: String)  // 运行快捷指令
}

struct ContentHit: Identifiable, Equatable {
    let id: String
    let kind: SpotKind
    let title: String
    let sub: String
    let open: ContentOpen
    var copy: String? = nil      // ⌘↩ 拷贝的内容
    var image: NSImage? = nil    // 联系人头像；没有就用 App 图标
    var square: NSImage? = nil   // 这一行自己的 App 图标（哪个浏览器的书签）
    static func == (a: ContentHit, b: ContentHit) -> Bool { a.id == b.id && a.title == b.title && a.sub == b.sub }
}

// MARK: - 权限

enum ContentPermission: String, CaseIterable {
    case fullDisk, contacts, calendar, reminders

    var name: String {
        switch self {
        case .fullDisk: return L("完全磁盘访问权限", "Full Disk Access", "Acceso total al disco", "الوصول الكامل إلى القرص")
        case .contacts: return L("联系人", "Contacts", "Contactos", "جهات الاتصال")
        case .calendar: return L("日历", "Calendars", "Calendarios", "التقويمات")
        case .reminders: return L("提醒事项", "Reminders", "Recordatorios", "التذكيرات")
        }
    }
    var why: String {
        switch self {
        // macOS 27.3 起不会直接跳到那一页，App 也不一定自己出现在列表里，还会劝人改成只选几个文件夹：照现在的点法写，按钮名字和系统一样
        case .fullDisk: return L("搜索备忘录、信息、邮件、Safari 书签要用它，只在本机读取。在「隐私与安全性」里点「完全磁盘访问权限」，打开启动台+；列表里没有就点 ＋ 加进去。系统问要不要选取文件夹时，点「绕过系统保护」",
                                 "Used to search Notes, Messages, Mail and Safari bookmarks, read on this Mac only. In Privacy & Security, click Full Disk Access and turn on Launchpad+; if it isn’t listed, add it with +. If macOS suggests choosing folders, click Bypass System Protections",
                                 "Para buscar en Notas, Mensajes, Mail y marcadores de Safari; solo se lee en este Mac. En Privacidad y seguridad, haz clic en Acceso total al disco y activa Launchpad+; si no aparece, añádelo con +. Si macOS propone seleccionar carpetas, haz clic en Eludir protecciones del sistema",
                                 "للبحث في الملاحظات والرسائل والبريد وإشارات \u{2066}Safari\u{2069}، ويُقرأ على هذا الجهاز فقط. في «الخصوصية والأمن» انقر «الوصول الكامل إلى القرص» وشغّل \u{2066}Launchpad+\u{2069}؛ وإن لم يكن في القائمة فأضفه بـ +. وإذا اقترح النظام اختيار مجلدات فانقر «تجاوز حمايات النظام»")
        case .contacts: return L("搜索联系人；信息里显示对方名字", "Search contacts and show names in Messages results", "Buscar contactos y mostrar nombres en los resultados de Mensajes", "البحث في جهات الاتصال وإظهار الأسماء في نتائج الرسائل")
        case .calendar: return L("搜索日历里的日程", "Search calendar events", "Buscar eventos del calendario", "البحث في أحداث التقويم")
        case .reminders: return L("搜索提醒事项", "Search reminders", "Buscar recordatorios", "البحث في التذكيرات")
        }
    }
    var ok: Bool {
        switch self {
        case .fullDisk: return Self.fullDiskOK
        case .contacts:
            let s = CNContactStore.authorizationStatus(for: .contacts)
            return s == .authorized || s.rawValue == 4   // 4 = 只给了部分联系人，也能用
        case .calendar: return EKEventStore.authorizationStatus(for: .event) == .fullAccess
        case .reminders: return EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        }
    }
    /// tccutil 用的名字（换新版后旧记录不算数时清掉）
    var tcc: String {
        switch self {
        case .fullDisk: return "SystemPolicyAllFiles"
        case .contacts: return "AddressBook"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        }
    }

    /// 完全磁盘访问：只有它才打得开的几个文件，有一个打得开就是有（macOS 27 的权限数据库在 /Library 下面）
    static var fullDiskOK: Bool {
        let home = NSHomeDirectory()
        for path in ["/Library/Application Support/com.apple.TCC/TCC.db", home + "/Library/Application Support/com.apple.TCC/TCC.db",
                     home + "/Library/Messages/chat.db", home + "/Library/Safari/Bookmarks.plist"] {
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd); return true }
        }
        return false
    }

    private static var asking: EKEventStore?   // 请求期间留着，不然窗口还没弹就被释放了

    /// 还没问过的让系统弹窗问；问过被拒的、完全磁盘访问（系统不弹窗），打开系统设置对应那一页
    func request() {
        let pane: String
        switch self {
        case .fullDisk: pane = "Privacy_AllFiles"
        case .contacts:
            if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
                NSApp.activate()
                CNContactStore().requestAccess(for: .contacts) { _, _ in ContentSearch.shared.permissionChanged() }
                return
            }
            pane = "Privacy_Contacts"
        case .calendar:
            if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
                NSApp.activate()
                let s = EKEventStore(); Self.asking = s
                s.requestFullAccessToEvents { _, _ in ContentSearch.shared.permissionChanged() }
                return
            }
            pane = "Privacy_Calendars"
        case .reminders:
            if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined {
                NSApp.activate()
                let s = EKEventStore(); Self.asking = s
                s.requestFullAccessToReminders { _, _ in ContentSearch.shared.permissionChanged() }
                return
            }
            pane = "Privacy_Reminders"
        }
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) { NSWorkspace.shared.open(u) }
    }
}

extension SpotKind {
    static let contentKinds: [SpotKind] = [.shortcuts, .contacts, .notes, .messages, .mail, .events, .reminders, .safari, .browsers]

    var permission: ContentPermission? {
        switch self {
        case .contacts: return .contacts
        case .notes, .messages, .mail, .safari: return .fullDisk
        case .events: return .calendar
        case .reminders: return .reminders
        default: return nil
        }
    }

    /// 结果里每一行用这个 App 的图标
    var appIcon: NSImage {
        let id: String
        switch self {
        case .shortcuts: id = "com.apple.shortcuts"
        case .contacts: id = "com.apple.AddressBook"
        case .notes: id = "com.apple.Notes"
        case .messages: id = "com.apple.MobileSMS"
        case .mail: id = "com.apple.mail"
        case .events: id = "com.apple.iCal"
        case .reminders: id = "com.apple.reminders"
        case .safari: id = "com.apple.Safari"
        default: return NSWorkspace.shared.icon(for: .application)
        }
        if let i = Self.iconCache[id] { return i }
        let i = IconStore.small(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.resolvingSymlinksInPath().path) } ?? NSWorkspace.shared.icon(for: .application))
        Self.iconCache[id] = i
        return i
    }
    private static var iconCache: [String: NSImage] = [:]
}

// MARK: - 搜索：各家的数据在后台读好放在内存里（信息每次直接查数据库）

final class ContentSearch {
    static let shared = ContentSearch()
    private let queue = DispatchQueue(label: "qidongtai.content", qos: .userInitiated)
    private let lock = NSLock()
    private var latest = 0   // 每打一个字加一，旧的搜索做到一半就不做了

    private init() {
        NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.contactsAt = .distantPast }
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.eventsAt = .distantPast; self?.remindersAt = .distantPast }
        }
    }

    /// 打字太少不搜：一个英文字母、数字太多结果没意义；一个汉字可以
    static func worth(_ q: String) -> Bool {
        !q.isEmpty && (q.count >= 2 || q.contains { !$0.isASCII })
    }

    /// 设置里开着的种类（主线程读设置）
    private static var kindsOn: [SpotKind] { SpotKind.contentKinds.filter { $0.isOn } }
    /// 其中权限也有的。在后台看：查日历、提醒事项、联系人的权限要问别的系统进程，它慢的时候不拖住主线程（每次打开启动台、每打一个字都要看）
    private static func allowed(_ on: [SpotKind]) -> [SpotKind] { on.filter { $0.permission?.ok ?? true } }

    /// 打开启动台时先在后台把变过的数据重新读一遍，打字时就快了
    func warm() {
        let on = Self.kindsOn
        guard !on.isEmpty else { return }
        queue.async {
            let kinds = Self.allowed(on)
            guard !kinds.isEmpty else { return }
            self.refreshContacts()   // 信息里显示对方名字也要（没给联系人权限的它自己不读）
            for k in kinds { self.refresh(k) }
        }
    }

    func permissionChanged() {
        queue.async { self.contactsAt = .distantPast; self.eventsAt = .distantPast; self.remindersAt = .distantPast; self.ek = nil }
    }

    func cancel() {
        lock.lock(); latest += 1; lock.unlock()
    }
    private func current(_ g: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return g == latest
    }

    /// 在后台按种类搜，全部搜完一次交回主线程
    func search(_ raw: String, done: @escaping ([SpotKind: [ContentHit]]) -> Void) {
        lock.lock(); latest += 1; let g = latest; lock.unlock()
        let on = Self.kindsOn
        guard !on.isEmpty else { done([:]); return }
        queue.async {
            let kinds = Self.allowed(on)
            let q = searchFold(raw)
            if !kinds.isEmpty { self.refreshContacts() }
            var out: [SpotKind: [ContentHit]] = [:]
            for k in kinds {
                guard self.current(g) else { return }
                self.refresh(k)
                let hits: [ContentHit]
                switch k {
                case .shortcuts: hits = self.findShortcuts(q)
                case .contacts: hits = self.findContacts(q, raw: raw)
                case .notes: hits = self.findNotes(q, raw: raw)
                case .messages: hits = self.findMessages(q, raw: raw)
                case .mail: hits = self.findMail(q, raw: raw)
                case .events: hits = self.findEvents(q)
                case .reminders: hits = self.findReminders(q)
                case .safari: hits = self.findSafari(q)
                case .browsers: hits = self.findBrowsers(q)
                default: hits = []
                }
                if !hits.isEmpty { out[k] = hits }
            }
            DispatchQueue.main.async { if self.current(g) { done(out) } }
        }
    }

    private func refresh(_ k: SpotKind) {
        switch k {
        case .shortcuts: if Date().timeIntervalSince(shortcutsAt) > 15 { loadShortcuts() }
        case .contacts: refreshContacts()
        case .notes: if let s = Self.stamp(Self.notesDB), s != notesStamp, loadNotes() { notesStamp = s }   // 没读成的下次再读
        case .events: if Date().timeIntervalSince(eventsAt) > 1800 { loadEvents() }
        case .reminders: if Date().timeIntervalSince(remindersAt) > 1800 { loadReminders() }
        case .safari: if let s = Self.stamp(Self.safariDir + "/Bookmarks.plist"), s != bookmarksStamp { loadBookmarks(); bookmarksStamp = s }
        case .browsers:
            let s = Self.browserFiles().compactMap { Self.stamp($0.path) }.joined(separator: "|")
            if s != browserStamp { loadBrowsers(); browserStamp = s }
        default: break
        }
    }

    /// 数据库和它的 -wal 文件的修改时间：变了才重新读
    private static func stamp(_ path: String) -> String? {
        let fm = FileManager.default
        guard let a = try? fm.attributesOfItem(atPath: path) else { return nil }
        let w = try? fm.attributesOfItem(atPath: path + "-wal")
        return "\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\((w?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\(w?[.size] as? Int ?? 0)"
    }

    /// 标题开头对上 0，中间对上 1；没对上 nil
    private static func match(_ folded: String, _ q: String) -> Int? {
        if folded.hasPrefix(q) { return 0 }
        return folded.contains(q) ? 1 : nil
    }

    // MARK: 快捷指令

    private struct ShortcutEntry { let id: String; let name: String; let fold: String; let full: String; let initials: String }
    private var shortcuts: [ShortcutEntry] = []
    private var shortcutsAt = Date.distantPast

    private func loadShortcuts() {
        shortcutsAt = Date()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["list", "--show-identifiers"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        // 快捷指令的后台服务偶尔不回话：5 秒还没列完就不等了（不然这条队列一直堵着，联系人、备忘录这些都搜不出来）
        let giveUp = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: giveUp)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        giveUp.cancel()
        var list: [ShortcutEntry] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            // 每行：名字 (编号)
            guard line.hasSuffix(")"), let open = line.lastIndex(of: "(") else { continue }
            let id = String(line[line.index(after: open)..<line.index(before: line.endIndex)])
            let name = line[..<open].trimmingCharacters(in: .whitespaces)
            guard id.count == 36, !name.isEmpty else { continue }
            let py = Lang.zh ? AppScanner.pinyin(name) : (full: "", initials: "")
            list.append(ShortcutEntry(id: id, name: name, fold: searchFold(name), full: py.full, initials: py.initials))
        }
        shortcuts = list
    }

    private func findShortcuts(_ q: String) -> [ContentHit] {
        let ascii = q.allSatisfy { $0.isASCII }
        var scored: [(Int, ShortcutEntry)] = []
        for s in shortcuts {
            if let m = Self.match(s.fold, q) { scored.append((m, s)) }
            else if ascii, !s.initials.isEmpty, s.initials.hasPrefix(q) || s.full.hasPrefix(q) { scored.append((2, s)) }
        }
        scored.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.name.count < $1.1.name.count }
        return scored.prefix(4).map { _, s in
            ContentHit(id: "sc:" + s.id, kind: .shortcuts, title: s.name, sub: L("快捷指令", "Shortcut", "Atajo", "اختصار"),
                       open: .shortcut(id: s.id, name: s.name))
        }
    }

    /// 在后台运行快捷指令（和在快捷指令里点运行一样），出错记日志
    static func run(shortcut id: String, name: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            p.arguments = ["run", id]
            let err = Pipe()
            p.standardError = err
            p.standardOutput = FileHandle.nullDevice
            do { try p.run() } catch { Store.log("运行快捷指令「\(name)」失败：\(error.localizedDescription)"); return }
            p.waitUntilExit()
            if p.terminationStatus != 0 {
                let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                Store.log("运行快捷指令「\(name)」失败（\(p.terminationStatus)）：\(msg)")
            }
        }
    }

    // MARK: 联系人

    private struct Person {
        let id: String
        let name: String
        let fold: String
        let full: String       // 名字的拼音
        let initials: String
        let other: String      // 昵称、公司、注音、邮箱（都已折叠）
        let digits: [String]   // 电话只留数字
        let phones: [String]
        let emails: [String]
        let org: String
    }
    private var people: [Person] = []
    private var names: [String: String] = [:]   // 号码后 8 位 / 邮箱 → 名字：信息里显示对方是谁
    private var contactsAt = Date.distantPast
    private lazy var contactStore = CNContactStore()   // 只在后台队列上用，用到才建（建它要几十毫秒，不放在第一次打开启动台的那一下）
    private var photos: [String: NSImage?] = [:]

    private func refreshContacts() {
        guard contactsAt == .distantPast, ContentPermission.contacts.ok else { return }
        contactsAt = Date()
        let keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                                       CNContactNicknameKey as CNKeyDescriptor, CNContactOrganizationNameKey as CNKeyDescriptor,
                                       CNContactPhoneticGivenNameKey as CNKeyDescriptor, CNContactPhoneticFamilyNameKey as CNKeyDescriptor,
                                       CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]
        let req = CNContactFetchRequest(keysToFetch: keys)
        req.unifyResults = true
        var list: [Person] = []
        var map: [String: String] = [:]
        do {
            try contactStore.enumerateContacts(with: req) { c, _ in
                let phones = c.phoneNumbers.map { $0.value.stringValue }
                let emails = c.emailAddresses.map { String($0.value) }
                var name = CNContactFormatter.string(from: c, style: .fullName) ?? ""
                if name.isEmpty { name = c.organizationName }
                if name.isEmpty { name = phones.first ?? emails.first ?? "" }
                guard !name.isEmpty else { return }
                let han = name.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
                let py = Lang.zh && han ? AppScanner.pinyin(name) : (full: "", initials: "")
                let other = searchFold([c.nickname, c.organizationName, c.phoneticFamilyName + c.phoneticGivenName, c.phoneticGivenName] .joined(separator: " ") + " " + emails.joined(separator: " "))
                let digits = phones.map { $0.filter(\.isNumber) }
                list.append(Person(id: c.identifier, name: name, fold: searchFold(name), full: py.full, initials: py.initials, other: other,
                                   digits: digits, phones: phones, emails: emails, org: c.organizationName))
                for d in digits where d.count >= 5 { map[Self.phoneKey(d)] = name }
                for e in emails { map[e.lowercased()] = name }
            }
        } catch {
            Store.log("读取联系人失败：\(error.localizedDescription)")
        }
        people = list
        names = map
        photos = [:]
    }

    /// 号码只比后 8 位：+86 138…、138… 都算同一个人
    private static func phoneKey(_ digits: String) -> String { String(digits.suffix(8)) }

    private func photo(_ id: String) -> NSImage? {
        if let p = photos[id] { return p }
        let c = try? contactStore.unifiedContact(withIdentifier: id, keysToFetch: [CNContactThumbnailImageDataKey as CNKeyDescriptor])
        let img = c?.thumbnailImageData.flatMap { NSImage(data: $0) }
        photos[id] = img
        return img
    }

    private func findContacts(_ q: String, raw: String) -> [ContentHit] {
        let ascii = q.allSatisfy { $0.isASCII }
        let qDigits = raw.filter(\.isNumber)
        let phoneLike = qDigits.count >= 3 && raw.allSatisfy { $0.isNumber || "+-() ".contains($0) }
        var scored: [(Int, Person)] = []
        for p in people {
            var s: Int?
            if let m = Self.match(p.fold, q) { s = m }
            else if ascii, q.count >= 2, !p.initials.isEmpty, p.initials == q || p.initials.hasPrefix(q) || p.full.hasPrefix(q) { s = 2 }
            else if q.count >= 2, p.other.contains(q) { s = 3 }
            else if phoneLike, p.digits.contains(where: { $0.contains(qDigits) }) { s = 3 }
            if let s { scored.append((s, p)) }
        }
        scored.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.name.count < $1.1.name.count }
        return scored.prefix(4).map { _, p in
            var bits: [String] = []
            if let ph = phoneLike ? p.phones.first(where: { $0.filter(\.isNumber).contains(qDigits) }) : p.phones.first { bits.append(ph) }
            if let e = p.emails.first { bits.append(e) }
            if !p.org.isEmpty && p.org != p.name { bits.append(p.org) }
            var h = ContentHit(id: "ct:" + p.id, kind: .contacts, title: p.name,
                               sub: bits.isEmpty ? L("联系人", "Contact", "Contacto", "جهة اتصال") : bits.joined(separator: " · "),
                               open: .url(URL(string: "addressbook://" + (p.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? p.id))!),
                               copy: p.phones.first ?? p.emails.first)
            h.image = photo(p.id)
            return h
        }
    }

    // MARK: 备忘录

    private struct Note { let id: String; let title: String; let fold: String; let text: String; let textFold: String; let folder: String; let date: Date }
    private var notes: [Note] = []
    private var notesStamp: String?
    private static var notesDB: String { NSHomeDirectory() + "/Library/Group Containers/group.com.apple.notes/NoteStore.sqlite" }

    /// 读成了才换掉上次读好的（库正被备忘录锁着时读不全：留着旧的，下次再读）
    private func loadNotes() -> Bool {
        guard let db = SQLiteRO(Self.notesDB) else { return false }
        // 最近删除的（文件夹类型 1）、标了删除的不要；上了锁的只搜标题
        let sql = """
        SELECT n.ZIDENTIFIER, n.ZTITLE1, n.ZMODIFICATIONDATE1, IFNULL(n.ZISPASSWORDPROTECTED, 0), f.ZTITLE2, d.ZDATA
        FROM ZICCLOUDSYNCINGOBJECT n
        LEFT JOIN ZICCLOUDSYNCINGOBJECT f ON f.Z_PK = n.ZFOLDER
        LEFT JOIN ZICNOTEDATA d ON d.Z_PK = n.ZNOTEDATA
        WHERE n.ZTITLE1 IS NOT NULL AND n.ZNOTEDATA IS NOT NULL AND IFNULL(n.ZMARKEDFORDELETION, 0) = 0 AND IFNULL(f.ZFOLDERTYPE, 0) != 1
        """
        var list: [Note] = []
        let ok = db.query(sql) { r in
            guard let id = r.text(0), let title = r.text(1) else { return true }
            var text = ""
            if r.int(3) == 0, let blob = r.blob(5), let raw = Gzip.decompress(blob) { text = Proto.noteText(raw) ?? "" }
            var folder = r.text(4) ?? ""
            if folder == "Notes" { folder = L("备忘录", "Notes", "Notas", "الملاحظات") }
            else if folder == "Quick Notes" { folder = L("快速备忘录", "Quick Notes", "Notas rápidas", "الملاحظات السريعة") }
            list.append(Note(id: id, title: title, fold: searchFold(title), text: text, textFold: searchFold(text), folder: folder,
                             date: Date(timeIntervalSinceReferenceDate: r.double(2))))
            return true
        }
        guard ok else { Store.log("读取备忘录失败：\(db.error)"); return false }
        notes = list
        return true
    }

    private func findNotes(_ q: String, raw: String) -> [ContentHit] {
        var scored: [(Int, Note)] = []
        for n in notes {
            if let m = Self.match(n.fold, q) { scored.append((m, n)) }
            else if n.textFold.contains(q) { scored.append((2, n)) }
        }
        scored.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.date > $1.1.date }
        return scored.prefix(4).map { s, n in
            // 标题没对上：副标题显示正文里对上的那一段
            var bits = [n.folder, ContentText.date(n.date)].filter { !$0.isEmpty }
            if s == 2 { bits.append(ContentText.snippet(n.text, around: raw)) }
            return ContentHit(id: "nt:" + n.id, kind: .notes, title: n.title, sub: bits.joined(separator: " · "),
                              open: .url(URL(string: "applenotes://showNote?identifier=" + n.id)!), copy: n.text.isEmpty ? nil : n.text)
        }
    }

    // MARK: 信息（每次直接查数据库，几十万条也只扫一遍）

    private static var messagesDB: String { NSHomeDirectory() + "/Library/Messages/chat.db" }

    private func findMessages(_ q: String, raw: String) -> [ContentHit] {
        guard let db = SQLiteRO(Self.messagesDB) else { return [] }
        // 新版的信息正文有时只在 attributedBody 里（text 为空）：在二进制里直接找这几个字。
        // 只要还在对话里的：删掉的对话，文字还留在数据库里，但「信息」里已经没有、打不开
        let sql = """
        SELECT m.guid, m.text, m.attributedBody, m.date, m.is_from_me, IFNULL(h.id, c.chat_identifier), c.display_name, c.style
        FROM message m
        JOIN chat_message_join j ON j.message_id = m.ROWID
        JOIN chat c ON c.ROWID = j.chat_id
        LEFT JOIN handle h ON h.ROWID = m.handle_id
        WHERE IFNULL(m.associated_message_type, 0) = 0
          AND (m.text LIKE ?1 ESCAPE '\\' OR (m.text IS NULL AND (instr(m.attributedBody, ?2) > 0 OR instr(m.attributedBody, ?3) > 0)))
        ORDER BY m.date DESC LIMIT 30
        """
        let like = "%" + raw.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
        var out: [ContentHit] = []
        var seen = Set<String>()
        let ok = db.query(sql, [like, Data(raw.utf8), Data(raw.lowercased().utf8)]) { r in
            guard let guid = r.text(0), !seen.contains(guid) else { return true }
            let text = r.text(1) ?? r.blob(2).flatMap(Typedstream.string) ?? ""
            guard searchFold(text).contains(q) else { return true }   // 二进制里碰巧对上的不算
            seen.insert(guid)
            let handle = r.text(5) ?? ""
            var who: String
            if r.int(7) == 43 {   // 群聊
                who = r.text(6).flatMap { $0.isEmpty ? nil : $0 } ?? L("群聊", "Group", "Grupo", "مجموعة")
            } else {
                who = self.name(forHandle: handle) ?? handle
            }
            if r.int(4) != 0 { who = who.isEmpty ? L("我", "Me", "Yo", "أنا") : L("我 → ", "Me → ", "Yo → ", "أنا ← ") + who }
            let date = ContentText.messageDate(r.int(3))
            out.append(ContentHit(id: "ms:" + guid, kind: .messages, title: ContentText.snippet(text, around: raw),
                                  sub: [who, date.map(ContentText.date) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                                  open: .url(Self.messageURL(guid: guid, handle: handle)), copy: text))
            return out.count < 4
        }
        if !ok { Store.log("读取信息失败：\(db.error)") }
        return out
    }

    // MARK: 邮件（「邮件」App 收到本机的；每次直接查它的数据库，只读）

    /// ~/Library/Mail 里版本最新的那个文件夹（V10、V11……）里的索引
    private static var mailDB: String? {
        let base = NSHomeDirectory() + "/Library/Mail"
        let vers = ((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []).compactMap { n -> (Int, String)? in
            guard n.hasPrefix("V"), let v = Int(n.dropFirst()) else { return nil }
            return (v, n)
        }
        guard let top = vers.max(by: { $0.0 < $1.0 }) else { return nil }
        let p = base + "/" + top.1 + "/MailData/Envelope Index"
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }

    private func findMail(_ q: String, raw: String) -> [ContentHit] {
        guard let path = Self.mailDB, let db = SQLiteRO(path) else { return [] }
        let sql = """
        SELECT m.ROWID, IFNULL(m.subject_prefix, '') || s.subject, a.address, a.comment, su.summary, m.date_received, g.message_id_header
        FROM messages m
        JOIN subjects s ON s.ROWID = m.subject
        LEFT JOIN addresses a ON a.ROWID = m.sender
        LEFT JOIN summaries su ON su.ROWID = m.summary
        LEFT JOIN message_global_data g ON g.ROWID = m.global_message_id
        WHERE m.deleted = 0
          AND (s.subject LIKE ?1 ESCAPE '\\' OR a.address LIKE ?1 ESCAPE '\\' OR a.comment LIKE ?1 ESCAPE '\\' OR su.summary LIKE ?1 ESCAPE '\\')
        ORDER BY m.date_received DESC LIMIT 40
        """
        let like = "%" + raw.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
        var out: [ContentHit] = []
        var seen = Set<String>()   // 同一封邮件在几个邮箱里都有（收件箱、所有邮件），只列一次
        let ok = db.query(sql, [like]) { r in
            let header = r.text(6) ?? ""
            let key = header.isEmpty ? "row\(r.int(0))" : header
            guard seen.insert(key).inserted else { return true }
            let subject = (r.text(1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let address = r.text(2) ?? "", name = r.text(3) ?? "", summary = r.text(4) ?? ""
            var bits = [name.isEmpty ? address : name, ContentText.date(Date(timeIntervalSince1970: TimeInterval(r.int(5))))]
            // 对上的是正文不是主题：把正文里那一段也显示出来
            if !searchFold(subject).contains(q), searchFold(summary).contains(q) { bits.append(ContentText.snippet(summary, around: raw, width: 50)) }
            // 跳到那一封：message://<邮件编号>；没有编号的就只打开「邮件」
            let id = header.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "@.-_")
            let url = id.isEmpty ? nil : URL(string: "message://%3C" + (id.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "%3E")
            out.append(ContentHit(id: "ml:" + key, kind: .mail, title: subject.isEmpty ? L("（无主题）", "(No Subject)", "(Sin asunto)", "(بلا موضوع)") : subject,
                                  sub: bits.filter { !$0.isEmpty }.joined(separator: " · "),
                                  open: .url(url ?? URL(fileURLWithPath: "/System/Applications/Mail.app")), copy: summary.isEmpty ? nil : summary))
            return out.count < 4
        }
        if !ok { Store.log("读取邮件失败：\(db.error)") }
        return out
    }

    private func name(forHandle h: String) -> String? {
        if h.contains("@") { return names[h.lowercased()] }
        let d = h.filter(\.isNumber)
        return d.count >= 5 ? names[Self.phoneKey(d)] : nil
    }

    /// 打开「信息」并跳到这一条
    private static func messageURL(guid: String, handle: String) -> URL {
        URL(string: "sms://open?message-guid=" + guid)!
    }

    // MARK: 日历、提醒事项

    private var ek: EKEventStore?
    private var store: EKEventStore {
        if let ek { return ek }
        let s = EKEventStore()
        ek = s
        return s
    }

    private struct EventEntry { let id: String; let title: String; let fold: String; let other: String; let start: Date; let allDay: Bool; let cal: String; let location: String }
    private var events: [EventEntry] = []
    private var eventsAt = Date.distantPast

    /// 前后各一年的日程；重复的日程只留离现在最近的那次
    private func loadEvents() {
        eventsAt = Date()
        guard ContentPermission.calendar.ok else { events = []; return }
        let now = Date()
        let pred = store.predicateForEvents(withStart: now.addingTimeInterval(-365 * 86400), end: now.addingTimeInterval(365 * 86400), calendars: nil)
        var best: [String: EKEvent] = [:]
        for e in store.events(matching: pred) {
            let key = e.calendarItemIdentifier
            if let old = best[key] {
                // 还没过的里面取最早的；都过了取最近的
                let a = old.endDate >= now, b = e.endDate >= now
                if (b && (!a || e.startDate < old.startDate)) || (!a && !b && e.startDate > old.startDate) { best[key] = e }
            } else {
                best[key] = e
            }
        }
        events = best.values.compactMap { e in
            guard let title = e.title, !title.isEmpty else { return nil }
            let id = e.calendarItemIdentifier   // 「日历」认这个编号：ical://ekevent/编号 会跳到那天并弹出日程
            let other = searchFold([e.location ?? "", String((e.notes ?? "").prefix(500))].joined(separator: " "))
            return EventEntry(id: id, title: title, fold: searchFold(title), other: other, start: e.startDate, allDay: e.isAllDay,
                              cal: e.calendar?.title ?? "", location: e.location ?? "")
        }
    }

    private func findEvents(_ q: String) -> [ContentHit] {
        let now = Date()
        var scored: [(Int, EventEntry)] = []
        for e in events {
            if let m = Self.match(e.fold, q) { scored.append((m, e)) }
            else if q.count >= 2, e.other.contains(q) { scored.append((2, e)) }
        }
        // 先按对上的程度；同一档里还没到的排前面（越近越前），过去的按越近越前
        scored.sort { a, b in
            if a.0 != b.0 { return a.0 < b.0 }
            let fa = a.1.start >= now.addingTimeInterval(-86400), fb = b.1.start >= now.addingTimeInterval(-86400)
            if fa != fb { return fa }
            return fa ? a.1.start < b.1.start : a.1.start > b.1.start
        }
        return scored.prefix(4).map { _, e in
            let when = ContentText.eventDate(e.start, allDay: e.allDay)
            let sub = [when, e.cal, e.location].filter { !$0.isEmpty }.joined(separator: " · ")
            let enc = e.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-"))) ?? e.id
            return ContentHit(id: "ev:" + e.id, kind: .events, title: e.title, sub: sub,
                              open: .url(URL(string: "ical://ekevent/\(enc)?method=show&options=more")!))
        }
    }

    private struct ReminderEntry { let id: String; let title: String; let fold: String; let notes: String; let list: String; let due: Date?; let done: Bool }
    private var reminders: [ReminderEntry] = []
    private var remindersAt = Date.distantPast

    private func loadReminders() {
        remindersAt = Date()
        guard ContentPermission.reminders.ok else { reminders = []; return }
        let sem = DispatchSemaphore(value: 0)
        var got: [EKReminder] = []
        store.fetchReminders(matching: store.predicateForReminders(in: nil)) { r in
            got = r ?? []
            sem.signal()
        }
        // 8 秒没等到（提醒事项那边没回话）：留着上次读好的，一分钟后再试
        guard sem.wait(timeout: .now() + 8) == .success else { remindersAt = Date().addingTimeInterval(60 - 1800); return }
        let cal = Calendar.current
        reminders = got.compactMap { r in
            guard let title = r.title, !title.isEmpty else { return nil }
            return ReminderEntry(id: r.calendarItemIdentifier, title: title, fold: searchFold(title), notes: searchFold(String((r.notes ?? "").prefix(500))),
                                 list: r.calendar?.title ?? "", due: r.dueDateComponents.flatMap { cal.date(from: $0) }, done: r.isCompleted)
        }
    }

    private func findReminders(_ q: String) -> [ContentHit] {
        var scored: [(Int, ReminderEntry)] = []
        for r in reminders {
            if let m = Self.match(r.fold, q) { scored.append((m + (r.done ? 3 : 0), r)) }
            else if q.count >= 2, r.notes.contains(q) { scored.append((2 + (r.done ? 3 : 0), r)) }
        }
        scored.sort { $0.0 != $1.0 ? $0.0 < $1.0 : ($0.1.due ?? .distantFuture) < ($1.1.due ?? .distantFuture) }
        return scored.prefix(4).map { _, r in
            var bits = [r.list]
            if let d = r.due { bits.append(ContentText.date(d)) }
            if r.done { bits.append(L("已完成", "Completed", "Completado", "مكتمل")) }
            return ContentHit(id: "rm:" + r.id, kind: .reminders, title: r.title, sub: bits.filter { !$0.isEmpty }.joined(separator: " · "),
                              open: .url(URL(string: "x-apple-reminderkit://REMCDReminder/" + r.id)!))
        }
    }

    // MARK: Safari 书签和个人收藏（历史记录、阅读列表不搜，2026-11-29 我定的）

    private static var safariDir: String { NSHomeDirectory() + "/Library/Safari" }
    private struct Bookmark { let title: String; let url: String; let fold: String; let urlFold: String; let folder: String }
    private var bookmarks: [Bookmark] = []
    private var bookmarksStamp: String?

    private func loadBookmarks() {
        guard let data = FileManager.default.contents(atPath: Self.safariDir + "/Bookmarks.plist"),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { bookmarks = []; return }
        var list: [Bookmark] = []
        func folderName(_ t: String) -> String {
            switch t {
            case "BookmarksBar": return L("个人收藏", "Favorites", "Favoritos", "المفضلة")
            case "BookmarksMenu": return L("书签菜单", "Bookmarks Menu", "Menú Marcadores", "قائمة الإشارات")
            default: return t
            }
        }
        func walk(_ node: [String: Any], _ folder: String) {
            if (node["Title"] as? String) == "com.apple.ReadingList" { return }   // 阅读列表不算书签
            if (node["WebBookmarkType"] as? String) == "WebBookmarkTypeLeaf", let url = node["URLString"] as? String {
                let title = ((node["URIDictionary"] as? [String: Any])?["title"] as? String) ?? url
                list.append(Bookmark(title: title, url: url, fold: searchFold(title), urlFold: url.lowercased(), folder: folder))
            }
            let name = (node["Title"] as? String).map(folderName) ?? folder
            for c in node["Children"] as? [[String: Any]] ?? [] { walk(c, name.isEmpty ? folder : name) }
        }
        walk(root, "")
        bookmarks = list
    }

    private func findSafari(_ q: String) -> [ContentHit] {
        var scored: [(Int, Bookmark)] = []
        for b in bookmarks {
            if let m = Self.match(b.fold, q) { scored.append((m, b)) }
            else if q.count >= 3, b.urlFold.contains(q) { scored.append((2, b)) }
        }
        scored.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.title.count < $1.1.title.count }
        var out: [ContentHit] = []
        var seen = Set<String>()   // 同一个网页在几个文件夹里都有，只列一次
        for (_, b) in scored {
            guard out.count < 4, let u = URL(string: b.url), seen.insert(b.url).inserted else { continue }
            out.append(ContentHit(id: "sb:" + b.url, kind: .safari, title: b.title,
                                  sub: [b.folder.isEmpty ? L("书签", "Bookmark", "Marcador", "إشارة") : b.folder, ContentText.shortURL(b.url)].joined(separator: " · "),
                                  open: .safari(u), copy: b.url))
        }
        return out
    }

    // MARK: Chrome 这类浏览器的书签（Chrome、Edge、Brave、Arc、Vivaldi 存法一样；历史记录不搜）

    private static let browserDirs: [(dir: String, id: String, name: String)] = [
        ("Google/Chrome", "com.google.Chrome", "Chrome"), ("Google/Chrome Beta", "com.google.Chrome.beta", "Chrome Beta"),
        ("Microsoft Edge", "com.microsoft.edgemac", "Edge"), ("BraveSoftware/Brave-Browser", "com.brave.Browser", "Brave"),
        ("Arc/User Data", "company.thebrowser.Browser", "Arc"), ("Vivaldi", "com.vivaldi.Vivaldi", "Vivaldi"),
    ]
    private struct BrowserMark { let title: String; let url: String; let fold: String; let urlFold: String; let folder: String; let app: String; let appName: String }
    private var browserMarks: [BrowserMark] = []
    private var browserStamp: String?
    private var browserIcons: [String: NSImage] = [:]

    /// 每个装着的浏览器、每个用户（Default、Profile 1……）的书签文件
    private static func browserFiles() -> [(path: String, id: String, name: String)] {
        let fm = FileManager.default, base = NSHomeDirectory() + "/Library/Application Support/"
        var out: [(String, String, String)] = []
        for b in browserDirs {
            for prof in (try? fm.contentsOfDirectory(atPath: base + b.dir)) ?? [] where prof == "Default" || prof.hasPrefix("Profile ") {
                let p = base + b.dir + "/" + prof + "/Bookmarks"
                if fm.fileExists(atPath: p) { out.append((p, b.id, b.name)) }
            }
        }
        return out
    }

    private func loadBrowsers() {
        var list: [BrowserMark] = []
        for f in Self.browserFiles() {
            guard let data = FileManager.default.contents(atPath: f.path),
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let roots = root["roots"] as? [String: Any] else { continue }
            func walk(_ node: [String: Any], _ folder: String) {
                if (node["type"] as? String) == "url", let url = node["url"] as? String, url.hasPrefix("http") {
                    let title = (node["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url
                    list.append(BrowserMark(title: title, url: url, fold: searchFold(title), urlFold: url.lowercased(), folder: folder, app: f.id, appName: f.name))
                }
                let name = (node["name"] as? String) ?? folder
                for c in node["children"] as? [[String: Any]] ?? [] { walk(c, name.isEmpty ? folder : name) }
            }
            for case let r as [String: Any] in roots.values { walk(r, "") }
            if browserIcons[f.id] == nil, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: f.id) {
                browserIcons[f.id] = IconStore.small(NSWorkspace.shared.icon(forFile: app.path))
            }
        }
        browserMarks = list
    }

    private func findBrowsers(_ q: String) -> [ContentHit] {
        var scored: [(Int, BrowserMark)] = []
        for b in browserMarks {
            if let m = Self.match(b.fold, q) { scored.append((m, b)) }
            else if q.count >= 3, b.urlFold.contains(q) { scored.append((2, b)) }
        }
        scored.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.title.count < $1.1.title.count }
        var out: [ContentHit] = []
        var seen = Set<String>()   // 同一个网页在几个文件夹、几个浏览器里都有，只列一次
        for (_, b) in scored {
            guard out.count < 4, let u = URL(string: b.url), seen.insert(b.url).inserted else { continue }
            out.append(ContentHit(id: "bb:" + b.url, kind: .browsers, title: b.title,
                                  sub: [b.appName, b.folder, ContentText.shortURL(b.url)].filter { !$0.isEmpty }.joined(separator: " · "),
                                  open: .browser(u, b.app), copy: b.url, square: browserIcons[b.app]))
        }
        return out
    }
}

// MARK: - 显示用的小工具：日期、摘要、网址

enum ContentText {
    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: ["zh": "zh_CN", "es": "es_ES", "ar": "ar@numbers=latn"][Lang.code] ?? "en_US")
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
    private static let time = formatter("jm")
    private static let monthDay = formatter("MMMd")
    private static let full = formatter("yMMMd")
    private static let monthDayWeek = formatter("MMMdE")
    private static let fullWeek = formatter("yMMMdE")

    /// 今天显示时间，昨天写「昨天」，今年只写月日，更早的带年份
    static func date(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return time.string(from: d) }
        if cal.isDateInYesterday(d) { return L("昨天", "Yesterday", "Ayer", "أمس") }
        if cal.isDate(d, equalTo: Date(), toGranularity: .year) { return monthDay.string(from: d) }
        return full.string(from: d)
    }

    /// 日程：日期（带星期）+ 时间；全天的不写时间
    static func eventDate(_ d: Date, allDay: Bool) -> String {
        let cal = Calendar.current
        var s: String
        if cal.isDateInToday(d) { s = L("今天", "Today", "Hoy", "اليوم") }
        else if cal.isDateInTomorrow(d) { s = L("明天", "Tomorrow", "Mañana", "غدًا") }
        else if cal.isDateInYesterday(d) { s = L("昨天", "Yesterday", "Ayer", "أمس") }
        else { s = (cal.isDate(d, equalTo: Date(), toGranularity: .year) ? monthDayWeek : fullWeek).string(from: d) }
        if !allDay { s += " " + time.string(from: d) }
        return s
    }

    /// 信息的时间：2001 年起的纳秒（老数据是秒）
    static func messageDate(_ v: Int64) -> Date? {
        guard v > 0 else { return nil }
        return Date(timeIntervalSinceReferenceDate: v > 100_000_000_000 ? Double(v) / 1e9 : Double(v))
    }

    /// 一行摘要：从对上的那几个字前面一点开始，换行变空格
    static func snippet(_ text: String, around q: String, width: Int = 80) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard let r = flat.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) else { return String(flat.prefix(width)) }
        let before = flat.distance(from: flat.startIndex, to: r.lowerBound)
        // 对上的地方离开头不远（一行里看得到）就从头显示，免得把前面的验证码之类截掉
        let lead = 20
        if before + q.count <= 40 || before <= lead { return String(flat.prefix(width)) }
        let from = flat.index(r.lowerBound, offsetBy: -lead)
        return "…" + String(flat[from...].prefix(width))
    }

    /// 网址去掉 https://、www. 和查询参数
    static func shortURL(_ s: String) -> String {
        guard let c = URLComponents(string: s), let host = c.host else { return s }
        let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return c.path.count > 1 ? h + c.path : h
    }
}

// MARK: - 只读打开别的 App 的数据库（它们正开着也没关系）

final class SQLiteRO {
    private var db: OpaquePointer?
    private(set) var error = ""

    /// immutable：不加锁直接读（浏览器开着时会锁住自己的数据库）
    init?(_ path: String, immutable: Bool = false) {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        var name = path, flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        if immutable, let p = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            name = "file:" + p + "?immutable=1"
            flags |= SQLITE_OPEN_URI
        }
        if sqlite3_open_v2(name, &db, flags, nil) != SQLITE_OK {
            sqlite3_close(db)
            db = nil   // 不然 return nil 以后收尾时（deinit）会把同一个句柄再关一次
            return nil
        }
        sqlite3_busy_timeout(db, 500)
    }
    deinit { sqlite3_close(db) }

    struct Row {
        let st: OpaquePointer
        func isNull(_ i: Int32) -> Bool { sqlite3_column_type(st, i) == SQLITE_NULL }
        func text(_ i: Int32) -> String? { isNull(i) ? nil : sqlite3_column_text(st, i).map { String(cString: $0) } }
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(st, i) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(st, i) }
        func blob(_ i: Int32) -> Data? {
            guard !isNull(i), let p = sqlite3_column_blob(st, i) else { return nil }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(st, i)))
        }
    }

    /// 跑一条查询，每一行交给 row（返回 false 就停）；参数是字符串或二进制。出错返回 false
    @discardableResult
    func query(_ sql: String, _ args: [Any] = [], row: (Row) -> Bool) -> Bool {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else {
            error = String(cString: sqlite3_errmsg(db))
            return false
        }
        defer { sqlite3_finalize(st) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            if let s = a as? String { sqlite3_bind_text(st, n, s, -1, transient) }
            else if let d = a as? Data { _ = d.withUnsafeBytes { sqlite3_bind_blob(st, n, $0.baseAddress, Int32(d.count), transient) } }
        }
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_ROW {
                if !row(Row(st: st)) { break }
            } else if rc == SQLITE_DONE {
                break
            } else {
                error = String(cString: sqlite3_errmsg(db))
                return false
            }
        }
        return true
    }
}

// MARK: - 备忘录正文：gzip 压缩的 protobuf，正文在 2 → 3 → 2 这一格

enum Gzip {
    static func decompress(_ data: Data) -> Data? {
        let b = [UInt8](data)
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 4 != 0 { guard i + 2 <= b.count else { return nil }; i += 2 + (Int(b[i]) | Int(b[i + 1]) << 8) }
        if flags & 8 != 0 { while i < b.count && b[i] != 0 { i += 1 }; i += 1 }
        if flags & 16 != 0 { while i < b.count && b[i] != 0 { i += 1 }; i += 1 }
        if flags & 2 != 0 { i += 2 }
        guard i < b.count - 8 else { return nil }
        let n = b.count
        let size = Int(UInt32(b[n - 4]) | UInt32(b[n - 3]) << 8 | UInt32(b[n - 2]) << 16 | UInt32(b[n - 1]) << 24)
        let src = Array(b[i..<(n - 8)])
        var cap = max(size, src.count * 4) + 64
        for _ in 0..<3 {
            var dst = [UInt8](repeating: 0, count: cap)
            let got = compression_decode_buffer(&dst, cap, src, src.count, nil, COMPRESSION_ZLIB)
            if got > 0 && got < cap { return Data(dst[0..<got]) }
            if got == 0 { return nil }
            cap *= 4
        }
        return nil
    }
}

enum Proto {
    static func noteText(_ data: Data) -> String? {
        let b = [UInt8](data)
        guard let doc = field(b, 2), let note = field(doc, 3), let text = field(note, 2) else { return nil }
        return String(decoding: text, as: UTF8.self)
    }

    private static func varint(_ b: [UInt8], _ i: inout Int) -> UInt64? {
        var v: UInt64 = 0, shift: UInt64 = 0
        while i < b.count {
            let c = b[i]; i += 1
            v |= UInt64(c & 0x7f) << shift
            if c < 0x80 { return v }
            shift += 7
            if shift > 63 { return nil }
        }
        return nil
    }

    /// 找第一个编号是 num 的长度型字段
    private static func field(_ b: [UInt8], _ num: UInt64) -> [UInt8]? {
        var i = 0
        while i < b.count {
            guard let key = varint(b, &i) else { return nil }
            switch key & 7 {
            case 0: guard varint(b, &i) != nil else { return nil }
            case 1: i += 8
            case 5: i += 4
            case 2:
                guard let len = varint(b, &i), len <= UInt64(b.count - i) else { return nil }
                if key >> 3 == num { return Array(b[i..<i + Int(len)]) }
                i += Int(len)
            default: return nil
            }
        }
        return nil
    }
}

// MARK: - 信息正文：text 为空时在 attributedBody（老式归档格式）里取 NSString 后面那段字

enum Typedstream {
    static func string(_ data: Data) -> String? {
        let b = [UInt8](data)
        let mark: [UInt8] = Array("NSString".utf8)
        guard b.count > mark.count + 6 else { return nil }
        var start = -1
        for i in 0...(b.count - mark.count) where b[i] == mark[0] && Array(b[i..<i + mark.count]) == mark { start = i + mark.count; break }
        guard start >= 0 else { return nil }
        // NSString 后面几个字节里有个 '+'，紧跟着长度和 UTF-8 正文
        var i = start
        while i < min(b.count, start + 12) && b[i] != 0x2B { i += 1 }
        i += 1
        guard i < b.count else { return nil }
        var len = Int(b[i]); i += 1
        if len == 0x81 {
            guard i + 2 <= b.count else { return nil }
            len = Int(b[i]) | Int(b[i + 1]) << 8; i += 2
        } else if len == 0x82 {
            guard i + 4 <= b.count else { return nil }
            len = Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24; i += 4
        }
        guard len > 0, i + len <= b.count else { return nil }
        return String(decoding: b[i..<i + len], as: UTF8.self)
    }
}
