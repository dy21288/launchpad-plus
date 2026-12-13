// 数据：界面语言、保存位置、扫描已装的 App、排列的存取、从系统启动台导入
import AppKit

// MARK: - 界面语言：系统首选语言是中文就用中文，其他语言一律用英文

enum Lang {
    /// 系统首选语言：中文、西班牙语、阿拉伯语，其他一律英文
    static let code: String = {
        let p = (Locale.preferredLanguages.first ?? "en").lowercased()
        return ["zh", "es", "ar"].first { p.hasPrefix($0) } ?? "en"
    }()
    static let zh = code == "zh"
    static var app: String { L("启动台+", "Launchpad+") }
}

/// 界面文字：中文、英文、西班牙语、阿拉伯语写在一起，按系统语言挑；西语、阿语没写的显示英文
func L(_ zh: String, _ en: String, _ es: String? = nil, _ ar: String? = nil) -> String {
    switch Lang.code {
    case "zh": return zh
    case "es": return es ?? en
    case "ar": return ar ?? en
    default: return en
    }
}

// MARK: - 保存位置

enum Store {
    /// 存在「应用程序支持」里（macOS 标准位置）；自己电脑上的版本（编译时带 PERSONAL）有 ~/Documents/PY 就存在 PY/QiDongTai，跟着 PY 迁移
    static let dir: URL = {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["QDT_DATA_DIR"], !env.isEmpty {
            let u = URL(fileURLWithPath: (env as NSString).expandingTildeInPath)
            try? fm.createDirectory(at: u, withIntermediateDirectories: true)
            return u
        }
        #if PERSONAL
        let py = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents/PY")
        if fm.fileExists(atPath: py.path) {
            let mine = py.appendingPathComponent("QiDongTai")
            try? fm.createDirectory(at: mine, withIntermediateDirectories: true)
            if fm.isWritableFile(atPath: mine.path) { return mine }
        }
        #endif
        let sup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("QiDongTai")
        try? fm.createDirectory(at: sup, withIntermediateDirectories: true)
        return sup
    }()

    static var layoutURL: URL { dir.appendingPathComponent(".layout.json") }
    static var settingsURL: URL { dir.appendingPathComponent(".settings.json") }

    /// 只在出问题时写日志：系统标准的 ~/Library/Logs/启动台+/QiDongTai.log（自己电脑上的版本写在同目录 Downloads 里）
    static var logURL: URL {
        #if PERSONAL
        let d = dir.appendingPathComponent("Downloads")
        #else
        let d = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/启动台+")
        #endif
        return d.appendingPathComponent("QiDongTai.log")
    }

    static func log(_ msg: String) {
        let f = logURL
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "\(fmt.string(from: Date()))  \(msg)\n"
        if let h = try? FileHandle(forWritingTo: f) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.write(to: f, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - App 信息

struct AppInfo: Hashable {
    let id: String          // 完整路径
    let url: URL
    let name: String        // 显示名（中文系统下是中文）
    let lname: String       // 小写显示名
    let fileName: String    // 小写文件名（英文名）
    let pinyin: String      // 全拼
    let initials: String    // 拼音首字母
    let bundleID: String?
    let category: String?
    let deletable: Bool
    let mtime: Date
    let tags: [String]      // 按用途搜用的词：浏览器、远程、聊天……
    let tagPinyin: [String] // 这些词的拼音（只按开头匹配）
}

enum AppScanner {
    static var roots: [String] { ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"] }

    static func scan() -> [AppInfo] {
        let fm = FileManager.default
        // 系统登记的：能打开网页的就是浏览器，能发邮件的就是邮件 App（别人电脑上装什么都能认出来）
        let browsers = Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://www.apple.com")!).map { $0.path })
        let mailers = Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "mailto:a@b.c")!).map { $0.path })
        let selfID = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        var out: [AppInfo] = []
        func visit(_ dir: String, depth: Int) {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for n in names where !n.hasPrefix(".") {
                let p = (dir as NSString).appendingPathComponent(n)
                if n.hasSuffix(".app") {
                    let real = (p as NSString).resolvingSymlinksInPath
                    if seen.contains(real) { continue }
                    seen.insert(real)
                    if let a = info(path: p, browsers: browsers, mailers: mailers), a.bundleID == nil || a.bundleID != selfID { out.append(a) }
                } else if depth < 3 {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue,
                       !NSWorkspace.shared.isFilePackage(atPath: p) {
                        visit(p, depth: depth + 1)
                    }
                }
            }
        }
        for r in roots { visit(r, depth: 0) }
        return out
    }

    static func info(path: String, browsers: Set<String> = [], mailers: Set<String> = []) -> AppInfo? {
        let fm = FileManager.default
        var plist = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") as? [String: Any]
        if plist == nil {   // iPhone/iPad App 套了一层 Wrapper
            let w = path + "/Wrapper"
            if let inner = (try? fm.contentsOfDirectory(atPath: w))?.first(where: { $0.hasSuffix(".app") }) {
                plist = NSDictionary(contentsOfFile: w + "/" + inner + "/Info.plist") as? [String: Any]
            }
        }
        // 和系统启动台一样，不显示这些：旧启动台本身、苹果芯片用不了的 Boot Camp、系统隐藏的、本地区不支持的
        let bidRaw = plist?["CFBundleIdentifier"] as? String ?? ""
        if ["com.apple.launchpad.launcher", "com.apple.bootcampassistant"].contains(bidRaw) { return nil }
        if let h = plist?["LSDefaultSystemHidden"] as? Bool, h { return nil }
        if let regions = plist?["LSSupportedRegions"] as? [String], let r = Locale.current.region?.identifier,
           !regions.contains(r) { return nil }

        // 替身（macOS 27 的 Safari 就是：应用程序里的是替身，真身在系统另一个位置）按真身取名字，和访达一样显示「Safari浏览器」
        let real = (path as NSString).resolvingSymlinksInPath
        var name = fm.displayName(atPath: real)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        let py = pinyin(name)
        let bid = plist?["CFBundleIdentifier"] as? String
        let isApple = bid?.hasPrefix("com.apple.") ?? false
        let home = NSHomeDirectory()
        let deletable = !isApple && (path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/"))
        let mtime = (try? fm.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? Date.distantPast
        let (tags, tagPinyin) = AppTags.make(name: name, file: file, bundleID: bid, plist: plist,
                                browser: browsers.contains(path) || browsers.contains(real),
                                mailer: mailers.contains(path) || mailers.contains(real))
        return AppInfo(id: path, url: URL(fileURLWithPath: path), name: name, lname: searchFold(name),
                       fileName: file, pinyin: py.full, initials: py.initials, bundleID: bid,
                       category: plist?["LSApplicationCategoryType"] as? String,
                       deletable: deletable, mtime: mtime, tags: tags, tagPinyin: tagPinyin)
    }

    static func pinyin(_ s: String) -> (full: String, initials: String) {
        let m = NSMutableString(string: s)
        CFStringTransform(m, nil, kCFStringTransformToLatin, false)
        CFStringTransform(m, nil, kCFStringTransformStripDiacritics, false)
        let parts = (m as String).lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return (parts.joined(), String(parts.compactMap { $0.first }))
    }
}

// MARK: - 排列

struct Folder: Hashable {
    var id: String
    var name: String
    var apps: [String]
}

enum Item: Hashable {
    case app(String)
    case folder(Folder)

    var id: String {
        switch self {
        case .app(let p): return p
        case .folder(let f): return "folder:" + f.id
        }
    }
    var appID: String? { if case .app(let a) = self { return a }; return nil }
    var folder: Folder? { if case .folder(let f) = self { return f }; return nil }
}

/// 暂时不见了的 App（更新中、换电脑还没装）原来的位置，回来时放回原处
struct Ghost {
    var page: Int
    var index: Int
    var folderID: String?
    var folderIndex: Int
    var bundleID: String?
    // 文件夹里只有两个 App 时走了一个，文件夹会拆掉：记下文件夹名字和另一个 App，它回来时把文件夹合回去
    var folderName: String? = nil
    var mate: String? = nil
}

enum LayoutStore {
    static func load() -> (pages: [[Item]], ghosts: [String: Ghost], fresh: Set<String>, mtimes: [String: Double])? {
        guard let data = try? Data(contentsOf: Store.layoutURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj["pages"] as? [[[String: Any]]] else { return nil }
        func ex(_ s: String) -> String { (s as NSString).expandingTildeInPath }
        let pages: [[Item]] = raw.map { page in
            page.compactMap { d -> Item? in
                if let a = d["app"] as? String { return .app(ex(a)) }
                if let n = d["folder"] as? String {
                    let apps = (d["apps"] as? [String] ?? []).map(ex)
                    return .folder(Folder(id: d["id"] as? String ?? UUID().uuidString, name: n, apps: apps))
                }
                return nil
            }
        }
        var ghosts: [String: Ghost] = [:]
        for (k, v) in obj["ghosts"] as? [String: [String: Any]] ?? [:] {
            ghosts[ex(k)] = Ghost(page: v["page"] as? Int ?? 0, index: v["index"] as? Int ?? 0,
                                  folderID: v["folder"] as? String, folderIndex: v["folderIndex"] as? Int ?? 0,
                                  bundleID: v["bundle"] as? String,
                                  folderName: v["folderName"] as? String, mate: (v["mate"] as? String).map(ex))
        }
        let fresh = Set((obj["fresh"] as? [String] ?? []).map(ex))
        var mtimes: [String: Double] = [:]
        for (k, v) in obj["mtimes"] as? [String: Double] ?? [:] { mtimes[ex(k)] = v }
        return (pages, ghosts, fresh, mtimes)
    }

    static func save(pages: [[Item]], ghosts: [String: Ghost], fresh: Set<String> = [], mtimes: [String: Double] = [:]) {
        func ab(_ s: String) -> String { (s as NSString).abbreviatingWithTildeInPath }
        let raw: [[[String: Any]]] = pages.map { page in
            page.map { item -> [String: Any] in
                switch item {
                case .app(let a): return ["app": ab(a)]
                case .folder(let f): return ["folder": f.name, "id": f.id, "apps": f.apps.map(ab)]
                }
            }
        }
        var g: [String: [String: Any]] = [:]
        for (k, v) in ghosts {
            var d: [String: Any] = ["page": v.page, "index": v.index, "folderIndex": v.folderIndex]
            if let f = v.folderID { d["folder"] = f }
            if let b = v.bundleID { d["bundle"] = b }
            if let n = v.folderName { d["folderName"] = n }
            if let m = v.mate { d["mate"] = ab(m) }
            g[ab(k)] = d
        }
        var mt: [String: Double] = [:]
        for (k, v) in mtimes { mt[ab(k)] = v }
        let obj: [String: Any] = ["version": 1, "pages": raw, "ghosts": g, "fresh": fresh.map(ab).sorted(), "mtimes": mt]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return }
        do { try data.write(to: Store.layoutURL, options: .atomic) } catch { Store.log("保存排列失败：\(error.localizedDescription)") }
    }
}

/// App Store 分类 → 中文用途词（也是中文界面下新建文件夹的默认名字）
func categoryName(_ c: String) -> String? { categoryNames(c)?.zh }

/// 两个 App 合成新文件夹时的默认名字（按界面语言）
func categoryTitle(_ c: String) -> String? { categoryNames(c).map { L($0.zh, $0.en, $0.es, $0.ar) } }

private func categoryNames(_ c: String) -> (zh: String, en: String, es: String, ar: String)? {
    let k = c.replacingOccurrences(of: "public.app-category.", with: "")
    if k.hasSuffix("-games") || k == "games" { return ("游戏", "Games", "Juegos", "الألعاب") }
    let map: [String: (String, String, String, String)] = [
        "business": ("商务", "Business", "Negocios", "الأعمال"), "developer-tools": ("开发工具", "Developer Tools", "Herramientas de desarrollo", "أدوات المطورين"),
        "education": ("教育", "Education", "Educación", "التعليم"), "entertainment": ("娱乐", "Entertainment", "Entretenimiento", "الترفيه"),
        "finance": ("财务", "Finance", "Finanzas", "المالية"), "graphics-design": ("图形与设计", "Graphics & Design", "Gráficos y diseño", "الرسومات والتصميم"),
        "healthcare-fitness": ("健康", "Health & Fitness", "Salud y forma física", "الصحة واللياقة"), "lifestyle": ("生活", "Lifestyle", "Estilo de vida", "أسلوب الحياة"),
        "medical": ("医疗", "Medical", "Medicina", "الطب"), "music": ("音乐", "Music", "Música", "الموسيقى"), "news": ("新闻", "News", "Noticias", "الأخبار"),
        "photography": ("摄影与录像", "Photography", "Fotografía", "التصوير"), "productivity": ("效率", "Productivity", "Productividad", "الإنتاجية"),
        "reference": ("参考", "Reference", "Consulta", "المراجع"), "social-networking": ("社交", "Social Networking", "Redes sociales", "التواصل الاجتماعي"),
        "sports": ("体育", "Sports", "Deportes", "الرياضة"), "travel": ("旅游", "Travel", "Viajes", "السفر"), "utilities": ("工具", "Utilities", "Utilidades", "الأدوات"),
        "video": ("视频", "Video", "Vídeo", "الفيديو"), "weather": ("天气", "Weather", "Tiempo", "الطقس"),
    ]
    return map[k].map { (zh: $0.0, en: $0.1, es: $0.2, ar: $0.3) }
}

/// 搜索用：不分大小写、重音（música = musica）；阿拉伯文不分元音符号和 أ إ آ ا 这类写法
func searchFold(_ s: String) -> String {
    var t = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    if t.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) {
        t = t.replacingOccurrences(of: "\u{0640}", with: "")
        // 去掉元音符号（ـَ ـُ ـِ ـّ 这些），系统的「去重音」管不到它们
        t = String(String.UnicodeScalarView(t.unicodeScalars.filter { !((0x064B...0x065F).contains($0.value) || $0.value == 0x0670 || (0x06D6...0x06ED).contains($0.value)) }))
        for (a, b) in [("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ٱ", "ا"), ("ى", "ي"), ("ة", "ه"), ("ؤ", "و"), ("ئ", "ي")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
    }
    return t
}

/// 按用途找 App：英文用途词配上西班牙语、阿拉伯语的说法（navegador / متصفح 也能找到浏览器）
enum UseWordsIntl {
    static let map: [String: [String]] = [
        "browser": ["navegador", "متصفح"],
        "web": ["web", "internet", "ويب", "إنترنت"],
        "chat": ["chat", "mensajería", "دردشة", "محادثة"],
        "messaging": ["mensajes", "رسائل"],
        "messenger": ["mensajería", "مراسلة"],
        "call": ["llamada", "مكالمة", "اتصال"],
        "video call": ["videollamada", "مكالمة فيديو"],
        "meeting": ["reunión", "reuniones", "اجتماع"],
        "remote": ["remoto", "control remoto", "تحكم عن بعد", "عن بعد"],
        "remote desktop": ["escritorio remoto", "سطح المكتب البعيد"],
        "virtual machine": ["máquina virtual", "جهاز افتراضي"],
        "ai": ["ia", "inteligencia artificial", "ذكاء اصطناعي"],
        "assistant": ["asistente", "مساعد"],
        "mail": ["correo", "بريد"],
        "email": ["correo electrónico", "بريد إلكتروني"],
        "office": ["oficina", "ofimática", "مكتب"],
        "document": ["documento", "مستند"],
        "spreadsheet": ["hoja de cálculo", "جدول بيانات"],
        "presentation": ["presentación", "عرض تقديمي"],
        "slides": ["diapositivas", "شرائح"],
        "calendar": ["calendario", "تقويم"],
        "todo": ["tareas", "مهام"],
        "tasks": ["tareas", "مهام"],
        "reminder": ["recordatorio", "تذكير"],
        "notes": ["notas", "ملاحظات"],
        "note": ["nota", "ملاحظة"],
        "music": ["música", "موسيقى"],
        "video": ["vídeo", "video", "فيديو"],
        "movie": ["película", "cine", "فيلم"],
        "player": ["reproductor", "مشغل"],
        "audio": ["audio", "sonido", "صوت"],
        "recording": ["grabación", "تسجيل"],
        "screen recording": ["grabación de pantalla", "تسجيل الشاشة"],
        "screenshot": ["captura de pantalla", "لقطة شاشة"],
        "image": ["imagen", "صورة"],
        "photo": ["foto", "fotos", "صور"],
        "design": ["diseño", "تصميم"],
        "graphics": ["gráficos", "رسومات"],
        "video editor": ["editor de vídeo", "محرر فيديو"],
        "editing": ["edición", "تحرير"],
        "developer": ["desarrollo", "تطوير"],
        "programming": ["programación", "برمجة"],
        "code": ["código", "كود"],
        "terminal": ["terminal", "طرفية"],
        "command line": ["línea de comandos", "سطر الأوامر"],
        "network": ["red", "شبكة"],
        "proxy": ["proxy", "وكيل"],
        "download": ["descarga", "descargar", "تنزيل"],
        "cloud": ["nube", "سحابة"],
        "storage": ["almacenamiento", "تخزين"],
        "reading": ["lectura", "قراءة"],
        "ebook": ["libro electrónico", "كتاب إلكتروني"],
        "books": ["libros", "كتب"],
        "news": ["noticias", "أخبار"],
        "phone": ["teléfono", "móvil", "هاتف", "جوال"],
        "finance": ["finanzas", "مالية"],
        "stocks": ["bolsa", "acciones", "أسهم"],
        "trading": ["bolsa", "تداول"],
        "wallet": ["cartera", "monedero", "محفظة"],
        "game": ["juego", "لعبة"],
        "games": ["juegos", "ألعاب"],
        "social": ["redes sociales", "تواصل اجتماعي"],
        "community": ["comunidad", "مجتمع"],
        "travel": ["viajes", "سفر"],
        "maps": ["mapas", "خرائط"],
        "navigation": ["navegación", "ملاحة"],
        "weather": ["tiempo", "clima", "طقس"],
        "utilities": ["utilidades", "أدوات"],
        "utility": ["utilidad", "أداة"],
        "cleaner": ["limpieza", "limpiador", "تنظيف"],
        "compress": ["comprimir", "ضغط"],
        "unzip": ["descomprimir", "فك الضغط"],
        "translate": ["traducir", "traductor", "ترجمة"],
        "dictionary": ["diccionario", "قاموس"],
        "calculator": ["calculadora", "آلة حاسبة"],
        "passwords": ["contraseñas", "كلمات السر"],
        "password": ["contraseña", "كلمة السر"],
        "security": ["seguridad", "أمان"],
        "backup": ["copia de seguridad", "نسخ احتياطي"],
        "clipboard": ["portapapeles", "حافظة"],
        "input method": ["método de entrada", "طريقة الإدخال"],
        "keyboard": ["teclado", "لوحة المفاتيح"],
        "window manager": ["ventanas", "gestor de ventanas", "إدارة النوافذ"],
        "file manager": ["gestor de archivos", "مدير الملفات"],
        "files": ["archivos", "ملفات"],
        "settings": ["ajustes", "configuración", "إعدادات"],
        "launcher": ["lanzador", "مشغل التطبيقات"],
        "uninstall": ["desinstalar", "إلغاء التثبيت"],
        "task manager": ["monitor de actividad", "مدير المهام"],
        "contacts": ["contactos", "جهات الاتصال"],
        "fonts": ["tipografías", "fuentes", "خطوط"],
        "color picker": ["cuentagotas", "منتقي الألوان"],
        "mouse": ["ratón", "ماوس"],
        "display": ["pantalla", "شاشة"],
        "battery": ["batería", "بطارية"],
        "podcast": ["podcast", "بودكاست"],
        "streaming": ["streaming", "directo", "بث"],
        "writing": ["escritura", "كتابة"],
        "text": ["texto", "نص"],
        "mind map": ["mapa mental", "خريطة ذهنية"],
        "whiteboard": ["pizarra", "سبورة"],
        "sync": ["sincronizar", "مزامنة"],
        "automation": ["automatización", "أتمتة"],
        "shortcuts": ["atajos", "اختصارات"],
        "store": ["tienda", "متجر"],
        "database": ["base de datos", "قاعدة بيانات"],
        "diagram": ["diagrama", "مخطط"],
    ]
}

// MARK: - 按用途搜 App

/// 给每个 App 配上「用途词」：
/// 1. 系统登记的能力（能打开网页 = 浏览器，能发邮件 = 邮件，能打开图片 / 视频 / 音乐 / PDF / 压缩包……）
/// 2. App Store 分类（效率、社交、开发工具……）
/// 3. 常见 App 的中英文用途表（UU远程、Parsec 都算「远程」，微信、Telegram 都算「聊天」……）
enum AppTags {
    /// 关键词（App 名字、英文文件名或 Bundle ID 里有它就算）→ 用途词
    /// 英文单词要整个词对上；写了点的按 Bundle ID 认；中文、带空格的只要名字里包含就算
    private static let known: [([String], [String])] = [
        // 浏览器（能打开网页的系统会自动认出来，这里只补常见的名字）
        (["safari", "chrome", "chromium", "firefox", "com.microsoft.edgemac", "microsoft edge", "opera", "brave", "arc", "thebrowser", "vivaldi", "orion", "duckduckgo", "zen", "floorp", "librewolf", "waterfox", "tor browser", "thorium", "sigmaos", "whale", "yandex", "qqbrowser", "360浏览器", "搜狗浏览器", "ucbrowser", "maxthon", "浏览器"], ["浏览器", "browser", "网页", "上网", "web"]),
        // 远程控制、串流
        (["anydesk", "parsec", "deskin", "teamviewer", "uuremote", "uu远程", "todesk", "sunlogin", "向日葵", "awesun", "oray", "rustdesk", "screensharing", "屏幕共享", "remote desktop", "windows app", "jump desktop", "stardesk", "splashtop", "chrome remote", "realvnc", "vnc viewer", "tigervnc", "nomachine", "termius", "royal tsx", "anyviewer", "aweray", "zoho assist", "remotepc", "moonlight", "steam link", "geforce now", "shadow pc", "远程"], ["远程", "远程控制", "远程桌面", "remote", "remote desktop"]),
        // 聊天
        (["wechat", "xinwechat", "qq", "tim", "telegram", "whatsapp", "line", "discord", "slack", "dingtalk", "钉钉", "lark", "feishu", "飞书", "mobilesms", "messages", "skype", "signal", "wework", "企业微信", "kakaotalk", "viber", "messenger", "element", "threema", "wire", "zalo", "mattermost", "zulip", "beeper", "ferdium", "franz", "rambox", "chatwork", "imo", "potato", "safew", "蝙蝠", "letstalk", "ms teams", "microsoft teams"], ["聊天", "通讯", "消息", "chat", "messaging", "messenger"]),
        // 通话、视频会议
        (["contacts", "通讯录"], ["通讯录", "联系人", "电话", "contacts", "phone"]),
        (["zoom", "zoom.us", "teams", "腾讯会议", "wemeet", "tencentmeeting", "voov", "facetime", "webex", "google meet", "飞书会议", "jitsi", "ringcentral", "gotomeeting", "bluejeans", "whereby", "skype", "com.apple.mobilephone", "phone", "电话"], ["通话", "电话", "会议", "视频会议", "视频通话", "call", "meeting", "video call", "phone"]),
        // 虚拟机、容器、Windows 兼容
        (["parallels", "vmware", "virtualbox", "utm", "crossover", "whisky", "orbstack", "docker", "multipass", "qemu", "veertu", "podman", "rancher desktop", "playonmac", "wineskin", "kegworks", "sikarugir", "game porting toolkit"], ["虚拟机", "windows", "虚拟化", "vm", "virtual machine", "virtualization", "container"]),
        // AI
        (["chatgpt", "openai", "claude", "anthropic", "gemini", "copilot", "kimi", "moonshot", "豆包", "doubao", "通义", "tongyi", "qwen", "deepseek", "元宝", "yuanbao", "perplexity", "poe", "文心", "智谱", "chatglm", "grok", "mistral", "ollama", "lm studio", "jan", "msty", "gpt4all", "cherry studio", "chatbox", "monica", "siri", "notebooklm", "macwhisper", "superwhisper", "diffusionbee", "draw things", "comfyui", "ima"], ["ai", "人工智能", "大模型", "智能助手", "assistant", "chatbot", "llm"]),
        // 办公
        (["word", "excel", "powerpoint", "pages", "numbers", "keynote", "textedit", "文本编辑", "wps", "libreoffice", "openoffice", "onlyoffice", "onenote", "腾讯文档", "金山文档", "石墨", "语雀", "airtable"], ["办公", "文档", "office", "document", "docs"]),
        (["excel", "numbers", "wps"], ["表格", "spreadsheet"]),
        (["powerpoint", "keynote"], ["幻灯片", "演示", "ppt", "presentation", "slides"]),
        (["xmind", "mindnode", "mindmanager", "幕布", "processon", "drawio", "omnigraffle", "whimsical", "miro", "思维导图"], ["思维导图", "流程图", "办公", "mind map", "diagram", "whiteboard"]),
        // 笔记、写作
        (["com.apple.notes", "备忘录", "notion", "obsidian", "evernote", "印象笔记", "bear", "craft", "logseq", "有道云笔记", "flomo", "stickies", "便笺", "goodnotes", "notability", "agenda", "ulysses", "typora", "marktext", "ia writer", "drafts", "simplenote", "joplin", "upnote", "heptabase", "siyuan", "思源", "wolai", "workflowy", "day one", "noteplan", "scrivener", "anytype", "affine", "freeform", "无边记"], ["笔记", "记事", "写作", "notes", "note", "writing"]),
        // 邮件（能发邮件的系统会自动认出来）
        (["com.apple.mail", "outlook", "spark", "airmail", "foxmail", "网易邮箱", "mailmaster", "邮箱大师", "thunderbird", "mimestream", "canary mail", "mailmate", "postbox", "edison", "proton mail", "superhuman", "spike", "missive"], ["邮件", "邮箱", "mail", "email"]),
        // 日程、待办
        (["ical", "日历", "fantastical", "busycal", "itsycal", "notion calendar", "reminders", "提醒事项", "things", "todoist", "omnifocus", "ticktick", "滴答清单", "microsoft to do", "2do", "taskpaper", "anydo", "sunsama", "akiflow", "due"], ["日程", "待办", "提醒", "日历", "todo", "calendar", "reminder", "tasks"]),
        // 视频
        (["iina", "vlc", "infuse", "quicktime", "movist", "mpv", "potplayer", "elmedia", "omniplayer", "senplayer", "nplayer", "腾讯视频", "爱奇艺", "iqiyi", "优酷", "youku", "芒果tv", "bilibili", "哔哩哔哩", "抖音", "douyin", "快手", "kwai", "西瓜视频", "com.apple.tv", "netflix", "youtube", "disney", "prime video", "plex", "kodi", "jellyfin", "emby"], ["视频", "播放器", "影音", "电影", "看片", "video", "player", "movie", "media"]),
        // 音乐、播客
        (["com.apple.music", "spotify", "网易云音乐", "neteasemusic", "qqmusic", "qq音乐", "kugou", "酷狗", "kuwo", "酷我", "汽水音乐", "tidal", "deezer", "amazon music", "soundcloud", "foobar2000", "swinsian", "doppler", "colibri", "洛雪", "lx music", "listen1", "podcasts", "播客", "audirvana", "vox"], ["音乐", "听歌", "音频", "music", "audio", "podcast"]),
        // 图片、设计、3D
        (["photoshop", "illustrator", "indesign", "pixelmator", "affinity", "lightroom", "luminar", "capture one", "darktable", "gimp", "krita", "inkscape", "com.apple.preview", "com.apple.photos", "sketch", "figma", "canva", "framer", "lunacy", "penpot", "pixso", "mastergo", "即时设计", "稿定", "美图", "醒图", "image playground", "图乐园", "acdsee", "xnview", "photoscape", "topaz", "excalidraw", "photo booth", "photobooth", "image capture", "图像捕捉"], ["图片", "修图", "看图", "照片", "设计", "image", "photo", "design", "graphics"]),
        (["blender", "cinema 4d", "maya", "sketchup", "zbrush", "fusion 360", "autocad", "shapr3d", "spline", "rhino"], ["3d", "建模", "设计", "modeling", "cad"]),
        // 压缩
        (["keka", "unarchiver", "bandizip", "betterzip", "archive utility", "winrar", "ezip", "entropy", "archiver", "解压"], ["压缩", "解压", "zip", "archive", "unzip", "compress"]),
        // 清理、卸载
        (["appcleaner", "cleanmymac", "腾讯柠檬", "lemon", "mole", "pearcleaner", "buhocleaner", "onyx", "sensei", "macbooster", "uninstaller", "卸载"], ["清理", "卸载", "垃圾清理", "clean", "cleaner", "uninstall"]),
        // 翻译、词典
        (["translate", "翻译", "deepl", "有道", "youdao", "eudic", "欧路", "bob", "easydict", "沉浸式翻译"], ["翻译", "translate", "translation"]),
        (["dictionary", "词典", "eudic", "欧路"], ["词典", "字典", "dictionary"]),
        // 下载、网盘、同步
        (["thunder", "迅雷", "motrix", "downie", "folx", "neat download", "free download manager", "jdownloader", "4k video downloader", "qbittorrent", "transmission", "百度网盘", "baidunetdisk", "阿里云盘", "夸克网盘", "天翼云盘", "123云盘", "115", "onedrive", "google drive", "dropbox", "box drive", "pcloud", "megasync", "坚果云", "nutstore", "synology drive", "syncthing", "resilio"], ["下载", "网盘", "同步", "download", "cloud", "sync", "torrent"]),
        // 终端
        (["terminal", "终端", "iterm", "dev.warp", "ghostty", "kitty", "alacritty", "wezterm", "hyper", "tabby", "securecrt", "finalshell", "electerm", "rio"], ["终端", "命令行", "terminal", "shell", "command line", "ssh"]),
        // 编程
        (["xcode", "visual studio code", "com.microsoft.vscode", "cursor", "sublime", "pycharm", "intellij", "webstorm", "goland", "clion", "phpstorm", "rubymine", "rider", "datagrip", "fleet", "android studio", "nova", "bbedit", "coteditor", "textmate", "macvim", "emacs", "zed", "trae", "windsurf", "kiro", "hbuilder", "微信开发者工具", "github desktop", "sourcetree", "gitkraken", "fork", "tower", "kaleidoscope", "beyond compare", "unity", "godot", "script editor", "脚本编辑器", "jetbrains toolbox"], ["编程", "代码", "开发", "ide", "code", "developer", "programming", "editor", "git"]),
        (["postman", "insomnia", "bruno", "apifox", "paw", "rapidapi", "dbeaver", "tableplus", "navicat", "sequel ace", "dash", "devutils", "he3"], ["编程", "开发", "接口调试", "数据库", "developer", "api", "database"]),
        // 网络、代理
        (["clash", "clashx", "mihomo", "flclash", "surge", "shadowrocket", "v2ray", "v2rayu", "nekoray", "hiddify", "karing", "quantumult", "stash", "loon", "shadowsocks", "outline", "cloudflare warp", "1dot1dot1dot1", "forticlient", "openvpn", "wireguard", "tunnelblick", "tailscale", "zerotier", "expressvpn", "nordvpn", "protonvpn", "surfshark", "mullvad", "astrill", "letsvpn", "快连", "anyconnect", "cisco secure client", "globalprotect", "easyconnect", "atrust", "adguard", "proxyman", "charles", "wireshark", "little snitch", "lulu"], ["vpn", "代理", "网络", "加速", "proxy", "network"]),
        // PDF、阅读
        (["acrobat", "pdf", "pdfgear", "pdf expert", "pdfelement", "foxit", "skim", "highlights", "marginnote"], ["pdf", "阅读器"]),
        (["ibooks", "com.apple.ibooks", "图书", "kindle", "微信读书", "weread", "calibre", "readest", "掌阅", "多看", "得到", "netnewswire", "reeder", "readkit", "inoreader", "feedly", "readwise", "zotero", "mendeley", "漫画"], ["读书", "电子书", "阅读", "books", "ebook", "reading", "rss"]),
        // 截图、录屏、剪辑、录音
        (["screenshot", "截屏", "截图", "snipaste", "cleanshot", "xnip", "shottr", "pixpin", "skitch", "snagit", "monosnap", "lightshot", "ishot"], ["截图", "截屏", "screenshot", "capture"]),
        (["obs", "screenflow", "kap", "camtasia", "screen studio", "录屏"], ["录屏", "录像", "直播", "screen recording", "recording", "streaming"]),
        (["final cut", "imovie", "davinci", "剪映", "capcut", "premiere", "after effects", "filmora", "handbrake", "motion", "compressor"], ["剪辑", "视频剪辑", "视频编辑", "video editor", "editing"]),
        (["garageband", "logic pro", "audacity", "ableton", "fl studio", "reaper", "语音备忘录", "voicememos", "audio hijack", "loopback", "soundsource", "eqmac", "boom"], ["录音", "编曲", "音频编辑", "音频", "audio", "recording", "daw"]),
        // 密码、安全
        (["passwords", "密码", "1password", "bitwarden", "keepass", "keepassxc", "dashlane", "enpass", "钥匙串", "authy", "authenticator", "2fas", "yubico"], ["密码", "安全", "password", "passwords", "security", "2fa"]),
        // 系统设置、监控、磁盘
        (["systempreferences", "system settings", "系统设置", "系统偏好设置"], ["设置", "偏好设置", "控制面板", "settings", "preferences", "system"]),
        (["activity monitor", "活动监视器", "istat", "stats", "menumeters", "coconutbattery", "aldente", "battery"], ["任务管理器", "监控", "进程", "cpu", "内存", "电池", "monitor", "task manager", "memory", "battery"]),
        (["disk utility", "磁盘工具", "daisydisk", "omnidisksweeper", "grandperspective", "disk drill", "carbon copy cloner", "superduper", "balenaetcher", "etcher", "ntfs", "tuxera", "mounty", "time machine", "timemachine", "时间机器"], ["磁盘", "硬盘", "空间", "备份", "disk", "storage", "backup"]),
        (["com.apple.finder", "访达", "path finder", "forklift", "commander one", "qspace", "marta", "transmit", "cyberduck", "filezilla", "yoink", "dropover", "dropzone", "hazel", "irightmouse", "超级右键"], ["文件管理", "资源管理器", "文件夹", "file manager", "files", "ftp"]),
        // 菜单栏、窗口、键鼠、剪贴板、输入法、显示器等小工具
        (["alfred", "raycast", "launchbar", "启动台"], ["启动器", "快速启动", "launcher"]),
        (["hyperkey", "karabiner", "bettertouchtool", "keyboard maestro", "rectangle", "magnet", "bartender", "ice", "hidden bar", "hammerspoon", "moom", "loop", "swish", "divvy", "bettersnaptool", "yabai", "aerospace", "amethyst", "alttab", "contexts", "witch", "dockdoor", "popclip", "mission control", "调度中心", "快捷指令", "shortcuts", "automator", "自动操作"], ["效率", "快捷键", "自动化", "窗口管理", "productivity", "shortcuts", "automation", "window manager"]),
        (["paste", "maccy", "clipy", "pastebot", "flycut", "pasta", "剪贴板"], ["剪贴板", "效率", "clipboard"]),
        (["mos", "linearmouse", "scroll reverser", "steermouse", "logi options", "bettermouse", "keycastr", "monitorcontrol", "betterdisplay", "lunar", "displaylink", "switchresx", "amphetamine", "caffeine", "keepingyouawake", "lungo"], ["鼠标", "显示器", "防休眠", "工具", "mouse", "display", "keep awake", "utility"]),
        (["输入法", "rime", "squirrel", "鼠须管", "搜狗输入法", "微信输入法", "百度输入法", "手心输入法"], ["输入法", "打字", "input method", "keyboard"]),
        (["font book", "字体册", "rightfont", "fontbase", "typeface"], ["字体", "font", "fonts"]),
        (["calculator", "计算器", "soulver", "numi", "pcalc"], ["计算", "计算器", "calculator"]),
        (["clock", "时钟", "findmy", "find my", "查找", "home", "家庭", "tips", "提示"], ["工具", "utility", "utilities"]),
        (["digital color meter", "数码测色计", "sip", "colorslurp", "pastel"], ["取色", "颜色", "设计", "color picker", "color"]),
        // App 商店
        (["app store", "appstore", "setapp"], ["应用商店", "商店", "下载app", "app store", "store"]),
        // 手机、投屏
        (["i4tools", "爱思", "imazing", "3utools", "anytrans", "airdroid", "scrcpy", "apowermirror", "reflector", "airserver", "android file transfer", "openmtp", "macdroid", "handshaker", "vysor", "iphone mirroring", "iphone镜像", "screencontinuity", "华为电脑管家", "小米互联", "phone link"], ["手机", "iphone", "安卓", "投屏", "phone", "android", "mirroring"]),
        // 社区、资讯
        (["rednote", "小红书", "weibo", "微博", "zhihu", "知乎", "douban", "豆瓣", "twitter", "reddit", "instagram", "threads", "mastodon", "ivory"], ["社区", "资讯", "社交", "social", "community"]),
        (["com.apple.news", "新闻", "flipboard", "今日头条", "toutiao"], ["新闻", "资讯", "news"]),
        // 财经
        (["com.apple.stocks", "股市", "富途", "futu", "moomoo", "老虎", "tiger", "同花顺", "东方财富", "雪球", "xueqiu", "tradingview", "webull", "trader workstation", "longbridge", "长桥", "binance", "币安", "okx", "欧易", "bitget", "ledger live", "trezor", "exodus", "moneywiz", "money pro", "随手记", "鲨鱼记账", "banktivity", "quicken"], ["财经", "股票", "记账", "钱包", "finance", "stocks", "trading", "wallet", "budget"]),
        // 地图、天气、出行
        (["maps", "地图", "高德", "amap", "百度地图", "google earth"], ["地图", "导航", "出行", "maps", "navigation", "travel"]),
        (["weather", "天气"], ["天气", "出行", "weather"]),
        // 游戏
        (["steam", "epic games", "battle", "gog galaxy", "ea app", "ubisoft connect", "minecraft", "roblox", "wegame", "league of legends", "openemu", "retroarch", "dolphin", "ppsspp", "pcsx2", "ryujinx", "国际象棋", "chess"], ["游戏", "game", "games", "gaming"]),
        (["python", "python launcher"], ["编程", "python"]),
    ]

    /// 系统登记的能打开的文件类型 → 用途
    private static let docKinds: [([String], [String])] = [
        (["public.image", "public.jpeg", "public.png", "public.heic", "jpg", "jpeg", "png", "heic", "gif", "webp"], ["图片", "看图", "image", "photo"]),
        (["public.movie", "public.video", "public.mpeg-4", "com.apple.quicktime-movie", "mp4", "mkv", "avi", "mov", "flv"], ["视频", "播放器", "video", "player"]),
        (["public.audio", "public.mp3", "mp3", "flac", "m4a", "wav", "aac"], ["音乐", "音频", "music", "audio"]),
        (["com.adobe.pdf", "pdf"], ["pdf", "阅读器"]),
        (["public.zip-archive", "com.rarlab.rar-archive", "org.7-zip.7-zip-archive", "zip", "rar", "7z"], ["压缩", "解压", "archive"]),
        (["public.plain-text", "public.source-code", "txt", "md", "json"], ["文本", "编辑器", "text", "editor"]),
    ]

    private static func tokens(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }

    /// 只按常见 App 用途表认出来的用途词
    static func knownWords(name: String, file: String, bundleID: String?) -> Set<String> {
        var out = Set<String>()
        let lname = name.lowercased(), lbid = (bundleID ?? "").lowercased()
        let toks = tokens(name).union(tokens(file)).union(tokens(lbid))
        for (keys, words) in known {
            let hit = keys.contains { k in
                if k.contains(".") { return lbid.contains(k) }                       // 写了点的按 Bundle ID 认
                if k.unicodeScalars.contains(where: { $0.value > 0x7f }) || k.contains(" ") {
                    return lname.contains(k) || file.contains(k)                      // 中文、多个词：名字里包含就算
                }
                return toks.contains(k)                                               // 英文单词：要整个词对上，免得误认
            }
            if hit { out.formUnion(words.map { $0.lowercased() }) }
        }
        return out
    }

    static func make(name: String, file: String, bundleID: String?, plist: [String: Any]?, browser: Bool, mailer: Bool) -> ([String], [String]) {
        var tags = Array(knownWords(name: name, file: file, bundleID: bundleID))
        if browser { tags += ["浏览器", "browser", "网页", "上网", "web"] }
        if mailer { tags += ["邮件", "邮箱", "mail", "email"] }
        if let c = plist?["LSApplicationCategoryType"] as? String, let n = categoryName(c) {
            tags.append(n)
            tags.append(c.replacingOccurrences(of: "public.app-category.", with: ""))
        }
        // 能打开的文件类型：只认类型少的（浏览器这类什么都能开的不算）
        if !browser, let docs = plist?["CFBundleDocumentTypes"] as? [[String: Any]] {
            var kinds: [[String]] = []
            for (keys, words) in docKinds {
                let hit = docs.contains { d in
                    let types = (d["LSItemContentTypes"] as? [String] ?? []).map { $0.lowercased() }
                    let exts = (d["CFBundleTypeExtensions"] as? [String] ?? []).map { $0.lowercased() }
                    return keys.contains { types.contains($0) || exts.contains($0) }
                }
                if hit { kinds.append(words) }
            }
            if kinds.count <= 3 { tags += kinds.flatMap { $0 } }
        }
        // 能打开远程连接的
        let schemes = ((plist?["CFBundleURLTypes"] as? [[String: Any]]) ?? []).flatMap { ($0["CFBundleURLSchemes"] as? [String]) ?? [] }.map { $0.lowercased() }
        if schemes.contains(where: { ["vnc", "rdp", "anydesk", "parsec", "teamviewer8", "teamviewerapi", "todesk"].contains($0) }) {
            tags += ["远程", "远程控制", "远程桌面", "remote", "remote desktop"]
        }
        tags += tags.flatMap { UseWordsIntl.map[$0.lowercased()] ?? [] }   // 西语、阿语的用途词
        tags = tags.map(searchFold)
        // 中文用途词再配上拼音（打 yc 也能找到「远程」类的 App）
        let words = Set(tags)
        var py = Set<String>()
        for t in words where t.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
            let p = AppScanner.pinyin(t)
            if !p.full.isEmpty { py.insert(p.full) }
            if p.initials.count >= 2 { py.insert(p.initials) }
        }
        return (Array(words), Array(py))
    }
}
