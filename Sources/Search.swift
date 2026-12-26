// ⌘空格 搜索里 App 以外的内容：系统设置、系统命令、计算器、单位和货币换算、网址、词典、按种类分的文件、记住常选的、打错字容错，以及设置里「搜索」那一页（苹果自带 App 的内容在 Content.swift）
import AppKit
import SwiftUI
import CoreServices
import UniformTypeIdentifiers

// MARK: - 搜哪些种类（设置里可以逐项关掉）

enum SpotKind: String, CaseIterable, Identifiable {
    case settings, commands, calc, dict, local, cloud, web
    case shortcuts, contacts, notes, messages, mail, events, reminders, safari   // 苹果自带 App 里的内容
    case browsers   // Chrome 这类浏览器的书签
    var id: String { rawValue }

    var title: String {
        switch self {
        case .settings: return L("系统设置", "System Settings", "Ajustes del Sistema", "إعدادات النظام")
        case .commands: return L("系统命令", "System Commands", "Comandos del sistema", "أوامر النظام")
        case .calc: return L("计算器", "Calculator", "Calculadora", "الآلة الحاسبة")
        case .dict: return L("词典", "Dictionary", "Diccionario", "القاموس")
        case .local: return L("本机文件", "Files on This Mac", "Archivos en este Mac", "الملفات على هذا الـ Mac")
        case .cloud: return L("iCloud 云盘文件", "iCloud Drive Files", "Archivos de iCloud Drive", "ملفات iCloud Drive")
        case .web: return L("网页搜索", "Web Search", "Búsqueda web", "البحث في الويب")
        case .shortcuts: return L("快捷指令", "Shortcuts", "Atajos", "الاختصارات")
        case .contacts: return L("联系人", "Contacts", "Contactos", "جهات الاتصال")
        case .notes: return L("备忘录", "Notes", "Notas", "الملاحظات")
        case .messages: return L("信息", "Messages", "Mensajes", "الرسائل")
        case .mail: return L("邮件", "Mail", "Mail", "البريد")
        case .events: return L("日历", "Calendar", "Calendario", "التقويم")
        case .reminders: return L("提醒事项", "Reminders", "Recordatorios", "التذكيرات")
        case .safari: return L("Safari 书签", "Safari Bookmarks", "Marcadores de Safari", "إشارات Safari")
        case .browsers: return L("Chrome 等浏览器书签", "Chrome & Other Browser Bookmarks", "Marcadores de Chrome y otros", "إشارات Chrome والمتصفحات الأخرى")
        }
    }
    var note: String {
        switch self {
        case .settings: return L("设置页和里面的选项，比如「蓝牙」「触控板」「不活跃时关闭显示器」", "Settings pages and the options inside them, like “Bluetooth” or “Turn display off when inactive”", "Páginas de ajustes y sus opciones, como “Bluetooth” o “Apagar la pantalla en inactividad”", "صفحات الإعدادات والخيارات داخلها، مثل «Bluetooth» أو «إيقاف الشاشة عند عدم النشاط»")
        case .commands: return L("打「锁屏」「关机」「清空废纸篓」「深色模式」这类回车就执行，打「退出 微信」退出 App；关机这类会先问", "Type “Lock Screen”, “Shut Down”, “Empty Trash”, “Dark Mode” and the like, then Return; type “Quit Safari” to quit an app. Shut Down and the like ask first", "Escribe “Bloquear pantalla”, “Apagar”, “Vaciar Papelera”, “Modo oscuro” y similares, y pulsa Retorno; escribe “Cerrar Safari” para salir de una app. Apagar y similares preguntan antes", "اكتب «قفل الشاشة» أو «إيقاف التشغيل» أو «إفراغ سلة المهملات» أو «الوضع الداكن» وما شابه ثم اضغط زر الرجوع؛ واكتب «إنهاء Safari» لإنهاء تطبيق. إيقاف التشغيل وما شابه تسأل أولًا")
        case .calc: return L("算式直接出结果（12*3+5、15%），也能换算单位（5km、100斤、30°C）和货币（100usd、光打 100）", "Type a sum to see the answer, like 12*3+5 or 15%. Also converts units, like 5km or 30°C, and currencies, like 100usd or just 100", "Escribe una operación para ver el resultado, como 12*3+5 o 15%. También convierte unidades, como 5km o 30°C, y monedas, como 100usd o solo 100", "اكتب عملية حسابية لترى النتيجة، مثل 12*3+5 أو 15%. ويحوّل الوحدات أيضًا مثل 5km أو 30°C، والعملات مثل \u{2066}100usd\u{2069} أو 100 فقط")
        case .dict: return L("输入一个词，显示词典里的解释", "Type a word to see its definition", "Escribe una palabra para ver su definición", "اكتب كلمة لترى معناها")
        case .local: return L("电脑里的文件和文件夹（系统资料库、隐藏文件、缓存这些不算）", "Files and folders on this Mac (not system library, hidden or cache files)", "Archivos y carpetas de este Mac (sin bibliotecas del sistema, archivos ocultos ni cachés)", "الملفات والمجلدات على هذا الـ Mac (دون مكتبات النظام أو الملفات المخفية أو ملفات التخزين المؤقت)")
        case .cloud: return L("iCloud 云盘里的文件和文件夹", "Files and folders in iCloud Drive", "Archivos y carpetas de iCloud Drive", "الملفات والمجلدات في iCloud Drive")
        case .web: return L("用默认浏览器的搜索引擎搜；打网址（比如 github.com）直接打开", "Uses your default browser’s search engine; typing an address like github.com opens it directly", "Usa el buscador de tu navegador predeterminado; si escribes una dirección como github.com, se abre directamente", "يستخدم محرك البحث في متصفحك الافتراضي؛ وإذا كتبت عنوانًا مثل github.com يُفتح مباشرة")
        case .shortcuts: return L("按名字找快捷指令，回车运行", "Find shortcuts by name; Return runs them", "Busca atajos por nombre; Retorno los ejecuta", "ابحث عن الاختصارات بالاسم، وزر الرجوع يشغّلها")
        case .contacts: return L("名字、拼音首字母、电话、邮箱、公司", "Names, phone numbers, emails and companies", "Nombres, teléfonos, correos y empresas", "الأسماء وأرقام الهواتف والبريد والشركات")
        case .notes: return L("标题和正文（上了锁的只搜标题）", "Titles and text (locked notes: titles only)", "Títulos y texto (notas bloqueadas: solo títulos)", "العناوين والنص (الملاحظات المقفلة: العناوين فقط)")
        case .messages: return L("短信和 iMessage 的内容，回车跳到那一条", "Text of SMS and iMessage; Return jumps to the message", "Texto de SMS e iMessage; Retorno lleva al mensaje", "نص الرسائل القصيرة وiMessage، وزر الرجوع ينتقل إلى الرسالة")
        case .mail: return L("「邮件」App 下载到本机的邮件：主题、发件人、正文开头，回车跳到那一封", "Mail already downloaded to this Mac in the Mail app: subjects, senders and the start of the text; Return opens the message", "Correos ya descargados en este Mac en la app Mail: asuntos, remitentes y el inicio del texto; Retorno abre el mensaje", "الرسائل التي تم تنزيلها على هذا الـ Mac في تطبيق البريد: المواضيع والمرسلون وبداية النص، وزر الرجوع يفتح الرسالة")
        case .events: return L("前后一年的日程：标题、地点、备注", "Events from a year back to a year ahead: titles, places, notes", "Eventos de un año atrás a un año adelante: títulos, lugares y notas", "الأحداث من سنة مضت إلى سنة قادمة: العناوين والأماكن والملاحظات")
        case .reminders: return L("提醒事项的标题和备注（没完成的排前面）", "Reminder titles and notes (unfinished first)", "Títulos y notas de recordatorios (pendientes primero)", "عناوين التذكيرات وملاحظاتها (غير المكتملة أولًا)")
        case .safari: return L("书签和个人收藏（不搜历史记录）", "Bookmarks and Favorites (not history)", "Marcadores y Favoritos (sin historial)", "الإشارات والمفضلة (دون السجل)")
        case .browsers: return L("Chrome、Edge、Brave、Arc、Vivaldi 的书签（不搜历史记录），用原来那个浏览器打开", "Bookmarks from Chrome, Edge, Brave, Arc and Vivaldi (not history), opened in the same browser", "Marcadores de Chrome, Edge, Brave, Arc y Vivaldi (sin historial), abiertos en el mismo navegador", "إشارات Chrome وEdge وBrave وArc وVivaldi (دون السجل)، وتُفتح في المتصفح نفسه")
        }
    }
    var symbol: String {
        switch self {
        case .settings: return "gearshape"
        case .commands: return "power"
        case .calc: return "plus.forwardslash.minus"
        case .dict: return "character.book.closed"
        case .local: return "internaldrive"
        case .cloud: return "icloud"
        case .web: return "globe"
        case .shortcuts: return "square.2.layers.3d"
        case .contacts: return "person.crop.circle"
        case .notes: return "note.text"
        case .messages: return "message"
        case .mail: return "envelope"
        case .events: return "calendar"
        case .reminders: return "checklist"
        case .safari: return "safari"
        case .browsers: return "bookmark"
        }
    }
    static let fileKinds: [SpotKind] = [.local, .cloud]

    var isOn: Bool { !AppSettings.shared.data.searchOff.contains(rawValue) }
    static var anyFileOn: Bool { fileKinds.contains { $0.isOn } }
}

// MARK: - 计算器

struct CalcHit: Equatable {
    let expr: String
    let value: Double
    var display: String { Calc.format(value, grouping: true) }
    var plain: String { Calc.format(value, grouping: false) }
}

enum Calc {
    /// 是算式就算出来；普通的字、单独一个数字、日期电话这类不算
    static func evaluate(_ raw: String) -> CalcHit? {
        let s = normalize(raw)
        guard !s.isEmpty, s.count <= 160, s.contains(where: { $0.isNumber }) else { return nil }
        if s.range(of: #"^\d+(-\d+){2,}$"#, options: .regularExpression) != nil { return nil }
        var p = CalcParser(c: Array(s))
        guard let v = p.parse(), p.ops > 0, v.isFinite else { return nil }
        return CalcHit(expr: raw.trimmingCharacters(in: .whitespaces), value: v)
    }

    /// 这台电脑的地区用逗号当小数点（西班牙、拉美大部分地区等）：3,5 = 3.5，1.000 = 一千
    static let commaDecimal = Locale.current.decimalSeparator == ","

    /// 全角、中文符号换成普通的；阿拉伯数字（٣٫٥）换成普通数字；千位分隔去掉；数字之间的 x 当乘号
    static func normalize(_ s: String, comma: Bool = commaDecimal) -> String {
        let map: [Character: Character] = ["×": "*", "✕": "*", "÷": "/", "（": "(", "）": ")", "＋": "+", "－": "-", "−": "-", "–": "-",
                                           "＊": "*", "／": "/", "＾": "^", "％": "%", "．": ".", "。": ".", "，": ",",
                                           "٫": ".", "٪": "%"]
        var out = ""
        for ch in s where !ch.isWhitespace && ch != "٬" {   // ٬ 是阿拉伯文的千位分隔
            if let m = map[ch] { out.append(m); continue }
            if let v = ch.unicodeScalars.first?.value, ch.unicodeScalars.count == 1 {
                if (0xFF10...0xFF19).contains(v) { out.append(Character(UnicodeScalar(v - 0xFF10 + 0x30)!)); continue }   // 全角数字
                if (0x0660...0x0669).contains(v) { out.append(Character(UnicodeScalar(v - 0x0660 + 0x30)!)); continue }   // 阿拉伯数字
                if (0x06F0...0x06F9).contains(v) { out.append(Character(UnicodeScalar(v - 0x06F0 + 0x30)!)); continue }   // 波斯写法的阿拉伯数字
            }
            out.append(ch)
        }
        if comma {
            out = out.replacingOccurrences(of: #"(?<=\d)\.(?=\d{3}(\D|$))"#, with: "", options: .regularExpression)   // 1.000 的点是千位
            out = out.replacingOccurrences(of: #"(?<=\d),(?=\d)"#, with: ".", options: .regularExpression)           // 3,5 的逗号是小数点
        } else {
            out = out.replacingOccurrences(of: #"(?<=\d),(?=\d{3}(\D|$))"#, with: "", options: .regularExpression)
        }
        out = out.replacingOccurrences(of: #"(?<=[\d)])[xX](?=[\d(])"#, with: "*", options: .regularExpression)
        return out.lowercased()
    }

    /// digits：最多几位有效数字（计算器 12 位，单位换算 6 位）
    static func format(_ v: Double, grouping: Bool, digits: Int = 12) -> String {
        if v == 0 { return "0" }
        if abs(v) >= 1e15 || abs(v) < 1e-9 { return String(format: "%.\(min(digits, 10))g", v) }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = grouping
        f.decimalSeparator = commaDecimal ? "," : "."   // 结果按这台电脑的习惯写小数点，数字一律用普通数字
        f.groupingSeparator = commaDecimal ? "." : ","
        f.usesSignificantDigits = true
        f.maximumSignificantDigits = digits
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }
}

/// 加减乘除、乘方 ^、百分号 %、括号、sqrt / √、pi / π
struct CalcParser {
    let c: [Character]
    var i = 0
    var ops = 0   // 真正算过几步：单独一个数字不算算式

    mutating func parse() -> Double? {
        guard let v = expr(), i == c.count else { return nil }
        return v
    }
    private func peek(_ ch: Character) -> Bool { i < c.count && c[i] == ch }
    private mutating func eat(_ word: String) -> Bool {
        let w = Array(word)
        guard i + w.count <= c.count, Array(c[i..<i + w.count]) == w else { return false }
        i += w.count
        return true
    }
    private mutating func expr() -> Double? {
        guard var v = term() else { return nil }
        while peek("+") || peek("-") {
            let plus = c[i] == "+"; i += 1
            guard let r = term() else { return nil }
            v = plus ? v + r : v - r; ops += 1
        }
        return v
    }
    private mutating func term() -> Double? {
        guard var v = unary() else { return nil }
        while peek("*") || peek("/") {
            let mul = c[i] == "*"; i += 1
            guard let r = unary() else { return nil }
            v = mul ? v * r : v / r; ops += 1
        }
        return v
    }
    private mutating func unary() -> Double? {
        if peek("-") { i += 1; return unary().map { -$0 } }
        if peek("+") { i += 1; return unary() }
        return power()
    }
    private mutating func power() -> Double? {
        guard let b = postfix() else { return nil }
        if peek("^") {
            i += 1
            guard let e = unary() else { return nil }
            ops += 1
            return pow(b, e)
        }
        return b
    }
    private mutating func postfix() -> Double? {
        guard var v = primary() else { return nil }
        while peek("%") { i += 1; v /= 100; ops += 1 }
        return v
    }
    private mutating func primary() -> Double? {
        if peek("(") {
            i += 1
            guard let v = expr(), peek(")") else { return nil }
            i += 1
            return v
        }
        if eat("sqrt") || eat("√") {
            guard let v = postfix() else { return nil }
            ops += 1
            return v.squareRoot()
        }
        if eat("pi") || eat("π") { return Double.pi }
        var s = ""
        while i < c.count, c[i].isASCII, c[i].isNumber || c[i] == "." { s.append(c[i]); i += 1 }
        return Double(s)
    }
}

// MARK: - 单位换算（不联网）：5km、100斤、30°C、1.5GB、5公里是多少英里

struct ConvertHit: Equatable, Identifiable {
    let id: String       // 换成的单位
    let input: String    // 「5 公里」
    let value: Double
    let unit: String     // 换成的单位，显示用
    var display: String { Calc.format(value, grouping: true, digits: 6) + " " + unit }
    var plain: String { Calc.format(value, grouping: false, digits: 6) }
    var withUnit: String { plain + " " + unit }
}

enum Convert {
    enum Dim { case length, mass, temp, data, area, volume, speed }
    struct CUnit {
        let id: String
        let dim: Dim
        let factor: Double     // 1 个这种单位 = 多少基准单位（米、千克、开尔文、字节、平方米、升、米/秒）
        let offset: Double     // 只有温度用：基准 = 数 × factor + offset
        let labels: [String]   // 显示的名字：中、英、西、阿
        let names: [String]    // 打哪些字算这个单位
        let to: [String]       // 没说换成什么时，默认换成这几个
        let zhOnly: Bool       // 市制（斤、两、亩、尺、寸、里）：只有中文界面才拿来当默认换算目标
        var label: String { L(labels[0], labels[1], labels[2], labels[3]) }
    }
    private static func u(_ id: String, _ dim: Dim, _ factor: Double, _ labels: [String], _ names: [String],
                          to: [String], offset: Double = 0, zhOnly: Bool = false) -> CUnit {
        CUnit(id: id, dim: dim, factor: factor, offset: offset, labels: labels, names: names, to: to, zhOnly: zhOnly)
    }

    static let units: [CUnit] = [
        // 长度（米）
        u("mm", .length, 0.001, ["毫米", "mm", "mm", "مم"], ["mm", "毫米", "millimeter", "millimeters", "millimetre", "millimetres", "milímetro", "milímetros", "ملم", "مم"], to: ["cm", "in"]),
        u("cm", .length, 0.01, ["厘米", "cm", "cm", "سم"], ["cm", "厘米", "公分", "centimeter", "centimeters", "centimetre", "centimetres", "centímetro", "centímetros", "سم"], to: ["in", "ft"]),
        u("m", .length, 1, ["米", "m", "m", "م"], ["m", "米", "公尺", "meter", "meters", "metre", "metres", "metro", "metros", "متر", "م"], to: ["ft", "cm"]),
        u("km", .length, 1000, ["公里", "km", "km", "كم"], ["km", "公里", "千米", "kilometer", "kilometers", "kilometre", "kilometres", "kilómetro", "kilómetros", "كم", "كيلومتر"], to: ["mi", "m"]),
        u("in", .length, 0.0254, ["英寸", "in", "pulg", "بوصة"], ["in", "inch", "inches", "英寸", "吋", "pulgada", "pulgadas", "بوصة", "إنش"], to: ["cm", "ft"]),
        u("ft", .length, 0.3048, ["英尺", "ft", "pies", "قدم"], ["ft", "foot", "feet", "英尺", "呎", "pie", "pies", "قدم"], to: ["m", "cm"]),
        u("yd", .length, 0.9144, ["码", "yd", "yd", "ياردة"], ["yd", "yard", "yards", "码", "yarda", "yardas", "ياردة"], to: ["m", "ft"]),
        u("mi", .length, 1609.344, ["英里", "mi", "mi", "ميل"], ["mi", "mile", "miles", "英里", "milla", "millas", "ميل"], to: ["km", "m"]),
        u("nmi", .length, 1852, ["海里", "nmi", "mn", "ميل بحري"], ["nmi", "nautical mile", "nautical miles", "海里", "milla náutica", "millas náuticas", "ميل بحري"], to: ["km", "mi"]),
        u("chi", .length, 1.0 / 3, ["尺", "chi", "chi", "chi"], ["尺", "市尺"], to: ["m", "cm"], zhOnly: true),
        u("cun", .length, 1.0 / 30, ["寸", "cun", "cun", "cun"], ["寸", "市寸"], to: ["cm"], zhOnly: true),
        u("li", .length, 500, ["里", "li", "li", "li"], ["里", "市里", "华里"], to: ["km", "m"], zhOnly: true),
        // 重量（千克）
        u("mg", .mass, 1e-6, ["毫克", "mg", "mg", "ملغ"], ["mg", "毫克", "milligram", "milligrams", "miligramo", "miligramos", "ملغ", "مغ"], to: ["g"]),
        u("g", .mass, 0.001, ["克", "g", "g", "غ"], ["g", "克", "公克", "gram", "grams", "gramme", "gramo", "gramos", "غ", "غرام", "جرام"], to: ["oz", "liang", "kg"]),
        u("kg", .mass, 1, ["公斤", "kg", "kg", "كغ"], ["kg", "公斤", "千克", "kilogram", "kilograms", "kilo", "kilos", "kilogramo", "kilogramos", "كغ", "كيلوغرام", "كيلو"], to: ["lb", "jin", "g"]),
        u("t", .mass, 1000, ["吨", "t", "t", "طن"], ["t", "吨", "公吨", "tonne", "tonnes", "ton", "tons", "tonelada", "toneladas", "طن"], to: ["kg", "lb"]),
        u("lb", .mass, 0.45359237, ["磅", "lb", "lb", "رطل"], ["lb", "lbs", "pound", "pounds", "磅", "libra", "libras", "رطل", "باوند"], to: ["kg", "jin", "oz"]),
        u("oz", .mass, 0.028349523125, ["盎司", "oz", "oz", "أونصة"], ["oz", "ounce", "ounces", "盎司", "onza", "onzas", "أونصة"], to: ["g", "lb"]),
        u("jin", .mass, 0.5, ["斤", "jin", "jin", "jin"], ["斤", "市斤"], to: ["kg", "g", "lb"], zhOnly: true),
        u("liang", .mass, 0.05, ["两", "liang", "liang", "liang"], ["两", "市两"], to: ["g", "jin"], zhOnly: true),
        u("ct", .mass, 0.0002, ["克拉", "ct", "ct", "قيراط"], ["ct", "carat", "carats", "克拉", "quilate", "quilates", "قيراط"], to: ["g"]),
        // 温度（开尔文）
        u("c", .temp, 1, ["°C", "°C", "°C", "°C"], ["c", "°c", "℃", "celsius", "摄氏度", "摄氏", "grados celsius", "centígrados", "درجة مئوية", "مئوية"], to: ["f", "k"], offset: 273.15),
        u("f", .temp, 5.0 / 9, ["°F", "°F", "°F", "°F"], ["f", "°f", "℉", "fahrenheit", "华氏度", "华氏", "فهرنهايت"], to: ["c"], offset: 273.15 - 32 * 5.0 / 9),
        u("k", .temp, 1, ["K", "K", "K", "K"], ["kelvin", "开尔文"], to: ["c", "f"]),
        // 存储（字节）：KB、MB、GB 按 1000 算（和访达一样），KiB、MiB、GiB 按 1024
        u("byte", .data, 1, ["字节", "bytes", "bytes", "بايت"], ["byte", "bytes", "字节", "بايت"], to: ["kb"]),
        u("kb", .data, 1e3, ["KB", "KB", "KB", "KB"], ["kb", "kilobyte", "kilobytes", "千字节"], to: ["mb", "kib"]),
        u("mb", .data, 1e6, ["MB", "MB", "MB", "MB"], ["mb", "megabyte", "megabytes", "兆字节"], to: ["gb", "kb", "mib"]),
        u("gb", .data, 1e9, ["GB", "GB", "GB", "GB"], ["gb", "gigabyte", "gigabytes", "吉字节"], to: ["mb", "tb", "gib"]),
        u("tb", .data, 1e12, ["TB", "TB", "TB", "TB"], ["tb", "terabyte", "terabytes", "太字节"], to: ["gb", "tib"]),
        u("pb", .data, 1e15, ["PB", "PB", "PB", "PB"], ["pb", "petabyte", "petabytes"], to: ["tb"]),
        u("kib", .data, 1024, ["KiB", "KiB", "KiB", "KiB"], ["kib"], to: ["kb"]),
        u("mib", .data, 1_048_576, ["MiB", "MiB", "MiB", "MiB"], ["mib"], to: ["mb", "kib"]),
        u("gib", .data, 1_073_741_824, ["GiB", "GiB", "GiB", "GiB"], ["gib"], to: ["gb", "mib"]),
        u("tib", .data, 1_099_511_627_776, ["TiB", "TiB", "TiB", "TiB"], ["tib"], to: ["tb", "gib"]),
        // 面积（平方米）
        u("m2", .area, 1, ["平方米", "m²", "m²", "م²"], ["m2", "m²", "㎡", "平方米", "平米", "sqm", "sq m", "square meter", "square meters", "square metre", "metro cuadrado", "metros cuadrados", "متر مربع"], to: ["ft2", "mu"]),
        u("cm2", .area, 1e-4, ["平方厘米", "cm²", "cm²", "سم²"], ["cm2", "cm²", "平方厘米", "square centimeter", "square centimeters"], to: ["m2"]),
        u("km2", .area, 1e6, ["平方公里", "km²", "km²", "كم²"], ["km2", "km²", "平方公里", "平方千米", "square kilometer", "square kilometers", "kilómetro cuadrado", "kilómetros cuadrados", "كيلومتر مربع"], to: ["mi2", "ha", "mu"]),
        u("ha", .area, 1e4, ["公顷", "ha", "ha", "هكتار"], ["ha", "公顷", "hectare", "hectares", "hectárea", "hectáreas", "هكتار"], to: ["mu", "acre", "m2"]),
        u("mu", .area, 10000.0 / 15, ["亩", "mu", "mu", "mu"], ["亩", "市亩"], to: ["m2", "ha"], zhOnly: true),
        u("ft2", .area, 0.09290304, ["平方英尺", "ft²", "ft²", "قدم²"], ["ft2", "ft²", "sqft", "sq ft", "平方英尺", "square foot", "square feet", "pie cuadrado", "pies cuadrados", "قدم مربع"], to: ["m2"]),
        u("acre", .area, 4046.8564224, ["英亩", "acres", "acres", "أكر"], ["acre", "acres", "英亩", "أكر"], to: ["m2", "mu", "ha"]),
        u("mi2", .area, 2_589_988.110336, ["平方英里", "mi²", "mi²", "ميل²"], ["mi2", "mi²", "sq mi", "平方英里", "square mile", "square miles", "milla cuadrada", "millas cuadradas", "ميل مربع"], to: ["km2"]),
        // 容量（升）
        u("ml", .volume, 0.001, ["毫升", "mL", "mL", "مل"], ["ml", "毫升", "milliliter", "milliliters", "millilitre", "mililitro", "mililitros", "مل"], to: ["floz", "l"]),
        u("l", .volume, 1, ["升", "L", "L", "لتر"], ["l", "升", "公升", "liter", "liters", "litre", "litres", "litro", "litros", "لتر"], to: ["gal", "ml"]),
        u("gal", .volume, 3.785411784, ["加仑", "gal", "gal", "غالون"], ["gal", "gallon", "gallons", "加仑", "galón", "galones", "غالون", "جالون"], to: ["l"]),
        u("floz", .volume, 0.0295735295625, ["液量盎司", "fl oz", "fl oz", "أونصة سائلة"], ["fl oz", "floz", "液量盎司", "fluid ounce", "fluid ounces", "onza líquida", "أونصة سائلة"], to: ["ml"]),
        u("m3", .volume, 1000, ["立方米", "m³", "m³", "م³"], ["m3", "m³", "立方米", "方", "cubic meter", "cubic meters", "metro cúbico", "metros cúbicos", "متر مكعب"], to: ["l", "gal"]),
        // 速度（米/秒）
        u("kmh", .speed, 1 / 3.6, ["公里/小时", "km/h", "km/h", "كم/س"], ["km/h", "kmh", "kph", "km/hr", "公里/小时", "公里每小时", "千米每小时", "千米/小时", "كم/س", "كم/ساعة"], to: ["mph", "ms"]),
        u("ms", .speed, 1, ["米/秒", "m/s", "m/s", "م/ث"], ["m/s", "mps", "米/秒", "米每秒", "م/ث"], to: ["kmh", "mph"]),
        u("mph", .speed, 0.44704, ["英里/小时", "mph", "mph", "ميل/س"], ["mph", "mi/h", "英里/小时", "英里每小时", "ميل/س"], to: ["kmh", "ms"]),
        u("kn", .speed, 0.5144444444, ["节", "kn", "nudos", "عقدة"], ["kn", "knot", "knots", "节", "nudo", "nudos", "عقدة"], to: ["kmh", "mph"]),
    ]
    private static let byID: [String: CUnit] = Dictionary(uniqueKeysWithValues: units.map { ($0.id, $0) })
    private static let byName: [String: CUnit] = {
        var d: [String: CUnit] = [:]
        for u in units {
            for n in u.names {
                let f = searchFold(n)
                if d[f] == nil { d[f] = u }
                let tight = f.replacingOccurrences(of: " ", with: "")
                if d[tight] == nil { d[tight] = u }
            }
        }
        return d
    }()
    /// 「换成什么」的说法：5km to mi、5公里是多少英里、5 km a millas、5 كم إلى ميل
    static let seps = [" to ", " into ", " in ", " a ", " en ", " إلى ", "→", "->", "=", "换算成", "换算为", "转换成", "转换为", "换成", "转成", "转为",
                               "等于多少", "等于", "是多少", "合多少", "多少", "转"].map(searchFold)
    private static let tails = ["等于多少", "是多少", "多少", "呢", "?", "=", "。"].map(searchFold)

    /// 是「数 + 单位」就换算：说了换成什么就只出那一个，没说就出最常用的几个（最多 3 个）
    static func evaluate(_ raw: String) -> [ConvertHit] {
        var s = arabicDigits(searchFold(raw)).trimmingCharacters(in: .whitespaces)
        guard s.count <= 60, let first = s.first, first.isNumber || "-+.".contains(first) else { return [] }
        s = trimTail(s)
        for sep in seps {
            guard let r = s.range(of: sep) else { continue }
            let right = trimTail(String(s[r.upperBound...]))
            guard let q = quantity(String(s[..<r.lowerBound])), let t = unit(right), t.dim == q.unit.dim, t.id != q.unit.id else { continue }
            return [hit(q, t)].compactMap { $0 }
        }
        guard let q = quantity(s) else { return [] }
        let targets = q.unit.to.compactMap { byID[$0] }.filter { Lang.zh || !$0.zhOnly }
        return targets.prefix(3).compactMap { hit(q, $0) }
    }

    static func trimTail(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        var changed = true
        while changed {
            changed = false
            for x in tails where t.hasSuffix(x) {
                t = String(t.dropLast(x.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        return t
    }

    /// 阿拉伯数字（٣٫٥）换成普通数字
    static func arabicDigits(_ s: String) -> String {
        String(s.map { ch -> Character in
            guard let v = ch.unicodeScalars.first?.value, ch.unicodeScalars.count == 1 else { return ch }
            if (0x0660...0x0669).contains(v) { return Character(UnicodeScalar(v - 0x0660 + 0x30)!) }
            if (0x06F0...0x06F9).contains(v) { return Character(UnicodeScalar(v - 0x06F0 + 0x30)!) }
            return ch == "٫" ? "." : ch
        })
    }

    private static let numRx = try! NSRegularExpression(pattern: #"^([-+]?(?:\d[\d,.]*|\.\d+))\s*(\S.*)$"#)

    /// 「5 km」→ 5 和公里
    private static func quantity(_ s: String) -> (value: Double, unit: CUnit)? {
        let t = s.trimmingCharacters(in: .whitespaces)
        let ns = t as NSString
        guard let m = numRx.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)),
              let v = Double(Calc.normalize(ns.substring(with: m.range(at: 1)))), v.isFinite,
              let u = unit(ns.substring(with: m.range(at: 2))) else { return nil }
        return (v, u)
    }

    private static func unit(_ s: String) -> CUnit? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return byName[t] ?? byName[t.replacingOccurrences(of: " ", with: "")]
    }

    private static func hit(_ q: (value: Double, unit: CUnit), _ t: CUnit) -> ConvertHit? {
        let base = q.value * q.unit.factor + q.unit.offset
        let v = (base - t.offset) / t.factor
        guard v.isFinite else { return nil }
        return ConvertHit(id: t.id, input: Calc.format(q.value, grouping: true) + " " + q.unit.label, value: v, unit: t.label)
    }
}

// MARK: - 货币换算：100usd、cny 100、$100、100美元是多少泰铢；光打一个数（100）= 本币换成常用货币（2026-12-26 我要的）

struct FxHit: Equatable, Identifiable {
    let id: String       // 换成的货币（THB）
    let input: String    // 「100 人民币」
    let value: Double
    let day: String      // 汇率是哪天的（12月25日）
    var display: String { Fx.format(value, id, grouping: true) + " " + Fx.short(id) }
    var plain: String { Fx.format(value, id, grouping: false) }
    var withUnit: String { plain + " " + id }
    var note: String {
        L("\(input) · \(day)汇率", "\(input) · \(day) rate", "\(input) · cambio del \(day)", "\u{2066}\(input)\u{2069} · سعر \(day)")
    }
}

enum Fx {
    /// 数字币只认这几种（汇率数据里有；系统没有它们的名字，直接写代号）
    static let coins = ["USDT", "USDC", "BTC", "ETH", "BNB", "SOL", "XRP", "DOGE", "TRX"]
    /// 能换的：系统认识的现行货币，加上面几种数字币
    static let codes: [String] = Locale.commonISOCurrencyCodes + coins
    static let codeSet = Set(codes)
    /// 设置的菜单里排在前面的
    static let common = ["USD", "EUR", "CNY", "JPY", "GBP", "HKD", "TWD", "KRW", "THB", "SGD", "MYR", "VND", "AUD", "CAD", "CHF", "INR", "RUB", "MXN", "BRL", "AED", "SAR", "USDT"]
    static let maxFavs = 5

    /// 这台电脑所在地区的货币
    static let regionCode: String = {
        let c = Locale.current.currency?.identifier ?? "USD"
        return codeSet.contains(c) ? c : "USD"
    }()
    /// 本币：设置里挑的；没挑过用系统地区的货币
    static var home: String {
        let h = AppSettings.shared.data.fxHome
        return codeSet.contains(h) ? h : regionCode
    }
    /// 常用货币：设置里挑的；没挑过就是这几种里不是本币的前三种
    static var favs: [String] {
        let h = home
        if let f = AppSettings.shared.data.fxFavs { return Array(f.filter { codeSet.contains($0) && $0 != h }.prefix(maxFavs)) }
        return Array(["USD", "EUR", "CNY", "JPY", "GBP"].filter { $0 != h }.prefix(3))
    }

    private static let nameLocale = Locale(identifier: Lang.zh ? "zh_CN" : Lang.code)
    /// 货币的名字照系统的叫法（人民币 / Chinese Yuan）；数字币写代号
    static func name(_ code: String) -> String {
        guard !coins.contains(code), let n = nameLocale.localizedString(forCurrencyCode: code) else { return code }
        return n.prefix(1).uppercased() + n.dropFirst()
    }
    /// 结果里数字后面写的：中文写名字（泰铢），别的语言写代号（THB）
    static func short(_ code: String) -> String { Lang.zh ? name(code) : code }
    /// 设置的菜单里写的：人民币 CNY
    static func label(_ code: String) -> String { coins.contains(code) ? code : name(code) + " " + code }

    /// 每种货币平常写几位小数（日元 0 位、美元 2 位），照系统的
    private static let fracs: [String: Int] = {
        var d: [String: Int] = [:]
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "en_US_POSIX")
        for c in Locale.commonISOCurrencyCodes { f.currencyCode = c; d[c] = f.maximumFractionDigits }
        return d
    }()

    /// 一块钱以上按那种货币平常的小数位写（485.20、2,187）；不到一块的、数字币，写 4～8 位有效数字
    static func format(_ v: Double, _ code: String, grouping: Bool) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = grouping
        f.decimalSeparator = Calc.commaDecimal ? "," : "."
        f.groupingSeparator = Calc.commaDecimal ? "." : ","
        let stable = code == "USDT" || code == "USDC"
        if abs(v) >= 1, stable || !coins.contains(code) {
            let n = stable ? 2 : (fracs[code] ?? 2)
            f.minimumFractionDigits = n
            f.maximumFractionDigits = n
        } else {
            f.usesSignificantDigits = true
            f.maximumSignificantDigits = abs(v) >= 1 ? 8 : 4
        }
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    /// 平常的叫法和符号（系统里的正式名字、代号另外自动加）。一个叫法对上好几种时（$、元、比索）：先认本币，再认常用货币，最后认这里排在最前面的
    private static let slang: [(String, [String])] = {
        let yuan: (String, [String]) = ("CNY", ["¥", "cn¥", "rmb", "元", "块", "块钱", "圆", "yuan", "renminbi", "يوان"])
        let yen: (String, [String]) = ("JPY", ["¥", "jp¥", "円", "日币", "日圆", "yen", "yenes", "ين"])
        var list: [(String, [String])] = [
            ("USD", ["$", "us$", "美金", "美刀", "刀", "dollar", "dollars", "bucks", "dólar", "dólares", "دولار"]),
            ("EUR", ["€", "欧", "euro", "euros", "يورو"]),
            ("GBP", ["£", "镑", "quid", "sterling", "libra esterlina", "libras esterlinas", "جنيه استرليني"]),
            ("THB", ["฿", "铢", "泰币", "baht", "bath", "บาท", "بات"]),
            ("HKD", ["hk$", "港币", "港纸", "$", "元", "块", "dollar", "dollars"]),
            ("TWD", ["nt$", "ntd", "台币", "台幣", "新台币", "$", "元", "块", "dollar", "dollars"]),
            ("MOP", ["mop$", "澳门币", "葡币", "元", "块"]),
            ("KRW", ["₩", "韩币", "韩圆", "won", "وون"]),
            ("SGD", ["s$", "新币", "新元", "坡币", "$", "dollar", "dollars", "dólar", "dólares"]),
            ("AUD", ["a$", "au$", "澳币", "澳元", "$", "dollar", "dollars", "dólar", "dólares"]),
            ("CAD", ["c$", "ca$", "加币", "加元", "$", "dollar", "dollars", "dólar", "dólares"]),
            ("NZD", ["nz$", "纽币", "纽元", "$", "dollar", "dollars"]),
            ("MYR", ["rm", "马币", "令吉", "林吉特", "ringgit"]),
            ("VND", ["₫", "盾", "dong", "đồng"]),
            ("IDR", ["rp", "印尼盾", "盾", "rupiah", "rupia", "rupias"]),
            ("MXN", ["mx$", "比索", "披索", "peso", "pesos", "$"]),
            ("PHP", ["₱", "菲律宾比索", "比索", "披索", "peso", "pesos"]),
            ("INR", ["₹", "卢比", "rupee", "rupees", "rupia", "rupias", "روبية"]),
            ("PKR", ["卢比", "rupee", "rupees", "روبية"]),
            ("RUB", ["₽", "卢布", "ruble", "rubles", "rouble", "roubles", "rublo", "rublos", "روبل"]),
            ("CHF", ["瑞郎", "法郎", "franc", "francs", "franco", "francos", "فرنك"]),
            ("ARS", ["比索", "peso", "pesos", "$"]),
            ("CLP", ["比索", "peso", "pesos", "$"]),
            ("COP", ["比索", "peso", "pesos", "$"]),
            ("UYU", ["比索", "peso", "pesos", "$"]),
            ("DOP", ["比索", "peso", "pesos"]),
            ("PEN", ["s/", "索尔", "sol", "soles"]),
            ("BRL", ["r$", "雷亚尔", "real", "reais", "reales"]),
            ("AED", ["迪拉姆", "dirham", "dirhams", "dírham", "درهم"]),
            ("MAD", ["迪拉姆", "dirham", "dirhams", "dírham", "درهم"]),
            ("SAR", ["里亚尔", "riyal", "riyals", "rial", "ريال"]),
            ("QAR", ["里亚尔", "riyal", "riyals", "rial", "ريال"]),
            ("OMR", ["里亚尔", "rial", "ريال"]),
            ("EGP", ["e£", "埃镑", "جنيه"]),
            ("KWD", ["第纳尔", "dinar", "dinars", "دينار"]),
            ("BHD", ["第纳尔", "dinar", "dinars", "دينار"]),
            ("JOD", ["第纳尔", "dinar", "dinars", "دينار"]),
            ("IQD", ["第纳尔", "dinar", "dinars", "دينار"]),
            ("TRY", ["₺", "里拉", "lira", "liras", "ليرة"]),
            ("ILS", ["₪", "谢克尔", "shekel", "shekels"]),
            ("SEK", ["kr", "克朗", "krona", "kronor", "corona", "coronas"]),
            ("NOK", ["kr", "克朗", "krone", "kroner", "corona", "coronas"]),
            ("DKK", ["kr", "克朗", "krone", "kroner", "corona", "coronas"]),
            ("PLN", ["zł", "兹罗提", "zloty", "zlotys"]),
            ("ZAR", ["兰特", "rand"]),
            ("UAH", ["₴", "格里夫纳"]),
            ("NGN", ["₦", "奈拉", "naira"]),
            ("USDT", ["u", "泰达币", "tether"]),
            ("BTC", ["₿", "比特币", "大饼", "bitcoin", "bitcoins", "بيتكوين"]),
            ("ETH", ["以太坊", "以太币", "ethereum", "ether", "إيثيريوم"]),
            ("DOGE", ["狗狗币", "dogecoin"]),
        ]
        list.insert(contentsOf: Lang.zh ? [yuan, yen] : [yen, yuan], at: 1)   // ¥：中文里先当人民币，别的语言先当日元
        return list
    }()

    /// 打哪些字算哪种货币
    private static let table: [String: [String]] = {
        var d: [String: [String]] = [:]
        func add(_ name: String, _ code: String) {
            let f = searchFold(name).trimmingCharacters(in: .whitespaces)
            guard !f.isEmpty else { return }
            for k in Set([f, f.replacingOccurrences(of: " ", with: "")]) where !(d[k] ?? []).contains(code) { d[k, default: []].append(code) }
        }
        for (code, names) in slang { for n in names { add(n, code) } }
        let en = Locale(identifier: "en_US")
        let others = ["zh_CN", "zh_TW", "es_ES", "ar_SA"].map { Locale(identifier: $0) }
        for c in codes {
            add(c, c)
            guard !coins.contains(c) else { continue }
            if let n = en.localizedString(forCurrencyCode: c) { add(n, c); add(n + "s", c) }
            for l in others { if let n = l.localizedString(forCurrencyCode: c) { add(n, c) } }
        }
        return d
    }()

    /// 上面两张表第一次用要十来毫秒：一打开就在后台备好，打字时不等
    static func warm() {
        DispatchQueue.global(qos: .utility).async { _ = table; _ = fracs }
    }

    private static func code(_ name: String) -> String? {
        let t = name.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let list = table[t] ?? table[t.replacingOccurrences(of: " ", with: "")] else { return nil }
        if list.count == 1 { return list[0] }
        let h = home
        if list.contains(h) { return h }
        return favs.first { list.contains($0) } ?? list[0]
    }

    struct Ask: Equatable {
        let amount: Double
        let from: String?   // 没写哪种货币（光一个数）= 本币
        let to: String?     // 没说换成什么 = 本币和常用货币
    }

    /// 「100」「100usd」「usd 100」「$100」「5万日元」「100 usd to thb」「100美元是多少泰铢」「100 usd thb」
    static func parse(_ raw: String) -> Ask? {
        var s = Convert.arabicDigits(searchFold(raw)).trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s.count <= 60, s.contains(where: { $0.isASCII && $0.isNumber }) else { return nil }
        if s.hasSuffix("多少钱") { s.removeLast() }
        s = Convert.trimTail(s)
        for sep in Convert.seps {
            guard let r = s.range(of: sep) else { continue }
            guard let to = code(Convert.trimTail(String(s[r.upperBound...]))), let m = money(String(s[..<r.lowerBound])), m.from != to else { continue }
            return Ask(amount: m.amount, from: m.from, to: to)
        }
        if let m = money(s) { return Ask(amount: m.amount, from: m.from, to: nil) }
        // 数和货币后面再跟一种货币：100 usd thb
        if let sp = s.lastIndex(of: " "), let to = code(String(s[s.index(after: sp)...])),
           let m = money(String(s[..<sp])), let from = m.from, from != to {
            return Ask(amount: m.amount, from: from, to: to)
        }
        return nil
    }

    private static let numFirst = try! NSRegularExpression(pattern: #"^(\d[\d,.]*|\.\d+)\s*(.*)$"#)
    private static let nameFirst = try! NSRegularExpression(pattern: #"^(\D+?)\s*(\d[\d,.]*|\.\d+)\s*(\D*)$"#)
    /// 数后面的「万、亿、千、k、w」
    private static let scales: [(String, Double)] = [("万", 1e4), ("亿", 1e8), ("千", 1e3), ("k", 1e3), ("w", 1e4)]

    /// 「100」「100usd」「usd 100」「5万日元」→ 多少、哪种货币（光一个数就是 nil）
    private static func money(_ text: String) -> (amount: Double, from: String?)? {
        let t = text.trimmingCharacters(in: .whitespaces)
        let ns = t as NSString, all = NSRange(location: 0, length: ns.length)
        var num = "", rest = "", lead = ""
        if let m = numFirst.firstMatch(in: t, range: all) {
            num = ns.substring(with: m.range(at: 1)); rest = ns.substring(with: m.range(at: 2))
        } else if let m = nameFirst.firstMatch(in: t, range: all) {
            lead = ns.substring(with: m.range(at: 1)); num = ns.substring(with: m.range(at: 2)); rest = ns.substring(with: m.range(at: 3))
        } else { return nil }
        // 0 开头的整数（007、0086）、太长的数不当成钱
        let whole = num.prefix { $0.isNumber }
        guard !(whole.count > 1 && whole.hasPrefix("0")), num.filter(\.isNumber).count <= 15,
              let v = Double(Calc.normalize(num)), v > 0, v.isFinite else { return nil }
        rest = rest.trimmingCharacters(in: .whitespaces)
        // 货币写在前面：后面只能再跟「万」这类
        if !lead.isEmpty {
            guard let c = code(lead) else { return nil }
            if rest.isEmpty { return (v, c) }
            return scales.first { $0.0 == rest }.map { (v * $0.1, c) }
        }
        if rest.isEmpty { return whole.count <= 9 ? (v, nil) : nil }   // 光一个数：十位以上的多半是电话号码，不当成钱
        if let c = code(rest) { return (v, c) }
        for (word, times) in scales where rest.hasPrefix(word) {
            let tail = rest.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
            if tail.isEmpty { return (v * times, nil) }
            if let c = code(tail) { return (v * times, c) }
        }
        return nil
    }

    /// 换算结果：说了换成什么就只出那一个；没说就出本币和常用货币（去掉原来那种）。还没有汇率时先空着，取到了自己冒出来
    static func evaluate(_ raw: String) -> [FxHit] {
        guard let q = parse(raw) else { return [] }
        let rates = FxRates.shared
        rates.need()
        let from = q.from ?? home
        guard let a = rates.rate(from) else { return [] }
        var seen: Set<String> = [from]
        let targets = (q.to.map { [$0] } ?? [home] + favs).filter { seen.insert($0).inserted }
        let input = Calc.format(q.amount, grouping: true) + " " + short(from)
        let day = rates.dayText
        return targets.compactMap { t in
            guard let b = rates.rate(t) else { return nil }
            let v = q.amount / a * b
            return v.isFinite ? FxHit(id: t, input: input, value: v, day: day) : nil
        }
    }

    #if PERSONAL
    /// 测试用：这些字各认成什么、换出来多少，一行一条
    static func dump(_ inputs: [String]) -> String {
        inputs.map { s in
            let hits = evaluate(s).map { "\($0.display) [\($0.plain)]" }.joined(separator: " | ")
            return "\(s)  →  \(parse(s).map { "\($0.amount) \($0.from ?? "本币") → \($0.to ?? "常用")" } ?? "不认")  \(hits)"
        }.joined(separator: "\n") + "\n本币 \(home)，常用 \(favs)，汇率 \(FxRates.shared.day)\n"
    }
    #endif
}

/// 汇率：1 美元换多少别的货币。用公开的免费数据（github.com/fawazahmed0/exchange-api，每天更新一次的中间价，不用注册），
/// 用到时才联网取、最多 6 小时取一次，记在本机；断网时用上次取到的。只取数据，不发任何东西出去。
/// 下面几个地址要从中国大陆和别的国家都连得上（换地址前先从两边实测）
final class FxRates {
    static let shared = FxRates()
    private var usd: [String: Double] = [:]   // 代号 → 1 美元换多少
    private(set) var day = ""                 // 这份汇率是哪天的（2026-12-25）
    private var got = Date.distantPast        // 什么时候取到的
    private var asked = Date.distantPast      // 上次去取的时间（没取到也记，免得连着问）
    private var asking = false
    private var round = 0                     // 第几轮去取：上一轮晚到的回答不算
    private var left = 0                      // 这一轮还有几个地址没回话
    private var best = 0                      // 上次哪个地址先答上来，下次从它问起
    var onUpdate: (() -> Void)?               // 取到新的了：列着的换算跟着重算

    private static let file = Store.dir.appendingPathComponent(".rates.json")
    /// 同一份数据的四个地址（第二个是阿里在国内的镜像）：隔 1.5 秒多问一个，谁先答上来用谁
    private static let urls = ["https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.min.json",
                               "https://registry.npmmirror.com/@fawazahmed0/currency-api/latest/files/v1/currencies/usd.min.json",
                               "https://fastly.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.min.json",
                               "https://latest.currency-api.pages.dev/v1/currencies/usd.min.json"].compactMap { URL(string: $0) }

    private init() {
        guard let d = try? Data(contentsOf: Self.file), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let r = Self.read(obj), let t = (obj["got"] as? NSNumber)?.doubleValue else { return }
        usd = r.usd
        day = r.day
        got = Date(timeIntervalSince1970: t)
        if let v = (obj["via"] as? NSNumber)?.intValue, Self.urls.indices.contains(v) { best = v }
    }

    func rate(_ code: String) -> Double? { usd[code] }

    /// 「12月25日」
    var dayText: String {
        if let c = dayCache, c.day == day { return c.text }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        let loc = Locale(identifier: Lang.zh ? "zh_CN" : Lang.code == "ar" ? "ar@numbers=latn" : Lang.code)
        let text = f.date(from: day).map { $0.formatted(.dateTime.month().day().locale(loc)) } ?? day
        dayCache = (day, text)
        return text
    }
    private var dayCache: (day: String, text: String)?

    /// 没有汇率、或者取了 6 小时以上了：后台去取
    func need() {
        guard !asking, -got.timeIntervalSinceNow > 6 * 3600, -asked.timeIntervalSinceNow > 60 else { return }
        asking = true
        asked = Date()
        round += 1
        let n = Self.urls.count, r = round
        left = n
        for k in 0..<n {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(k) * 1.5) {
                guard self.asking, self.round == r else { return }   // 前面的地址已经答上来了：不用再问
                self.ask((self.best + k) % n, r)
            }
        }
    }

    private func ask(_ i: Int, _ r: Int) {
        var req = URLRequest(url: Self.urls[i], cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.setValue("Launchpad-Plus", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            var found: (day: String, usd: [String: Double])?
            if (resp as? HTTPURLResponse)?.statusCode == 200, let data, data.count < 1_000_000,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { found = Self.read(obj) }
            DispatchQueue.main.async {
                guard self.asking, self.round == r else { return }
                self.left -= 1
                if let found, found.day >= self.day {   // 比手上的还旧的不要（有的地址同步得慢）
                    self.asking = false
                    self.best = i
                    self.use(found.day, found.usd)
                } else if self.left == 0 {
                    self.asking = false
                }
            }
        }.resume()
    }

    private func use(_ day: String, _ usd: [String: Double]) {
        let changed = usd != self.usd
        self.usd = usd
        self.day = day
        got = Date()
        let keep: [String: Any] = ["date": day, "got": got.timeIntervalSince1970, "via": best, "usd": usd]
        if let d = try? JSONSerialization.data(withJSONObject: keep) { try? d.write(to: Self.file, options: .atomic) }
        if changed { onUpdate?() }
    }

    /// {"date": "2026-12-25", "usd": {"cny": 6.68, …}}：只留认识的货币，数不对的不要；缺了主要货币的整份不要
    private static func read(_ obj: [String: Any]) -> (day: String, usd: [String: Double])? {
        guard let day = obj["date"] as? String, day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
              let raw = obj["usd"] as? [String: Any] else { return nil }
        var out: [String: Double] = [:]
        for (k, v) in raw {
            let code = k.uppercased()
            guard Fx.codeSet.contains(code), let n = (v as? NSNumber)?.doubleValue, n.isFinite, n > 0 else { continue }
            out[code] = n
        }
        out["USD"] = 1
        guard out.count >= 100, ["EUR", "CNY", "JPY", "GBP"].allSatisfy({ out[$0] != nil }) else { return nil }
        return (day, out)
    }
}

// MARK: - 系统命令：锁屏、睡眠、重启……（只认完整的词或打了一大半的词，不认拼音首字母，免得和平常打字撞上）

struct SysCommand: Identifiable, Equatable {
    let id: String
    let names: [String]   // 中、英、西、阿
    let symbol: String
    let words: [String]   // 叫得出它的词，各种语言都认
    let asks: Bool        // 执行前会先问一下（系统自己的确认窗口，或者清空废纸篓的提示）
    var title: String { L(names[0], names[1], names[2], names[3]) }
    static func == (a: SysCommand, b: SysCommand) -> Bool { a.id == b.id }
}

enum SysCommands {
    static let all: [SysCommand] = [
        SysCommand(id: "lock", names: ["锁定屏幕", "Lock Screen", "Bloquear pantalla", "قفل الشاشة"], symbol: "lock.fill",
                   words: ["锁屏", "锁定屏幕", "锁定", "锁住屏幕", "锁电脑", "lock", "lock screen", "bloquear", "bloquear pantalla", "قفل", "قفل الشاشة"], asks: false),
        SysCommand(id: "sleep", names: ["睡眠", "Sleep", "Reposo", "إسكات"], symbol: "moon.fill",
                   words: ["睡眠", "休眠", "待机", "sleep", "reposo", "dormir", "إسكات"], asks: false),
        SysCommand(id: "display", names: ["关闭显示器", "Turn Display Off", "Apagar pantalla", "إيقاف تشغيل الشاشة"], symbol: "display",
                   words: ["关闭显示器", "关显示器", "关屏", "息屏", "熄屏", "display off", "turn display off", "screen off", "apagar pantalla", "إيقاف الشاشة", "إيقاف تشغيل الشاشة"], asks: false),
        SysCommand(id: "restart", names: ["重新启动…", "Restart…", "Reiniciar…", "إعادة التشغيل…"], symbol: "arrow.clockwise",
                   words: ["重新启动", "重启", "restart", "reboot", "reiniciar", "إعادة التشغيل"], asks: true),
        SysCommand(id: "shutdown", names: ["关机…", "Shut Down…", "Apagar…", "إيقاف التشغيل…"], symbol: "power",
                   words: ["关机", "关闭电脑", "关电脑", "shut down", "shutdown", "power off", "apagar", "إيقاف التشغيل"], asks: true),
        SysCommand(id: "logout", names: ["退出登录…", "Log Out…", "Cerrar sesión…", "تسجيل الخروج…"], symbol: "rectangle.portrait.and.arrow.right",
                   words: ["退出登录", "注销", "登出", "log out", "logout", "sign out", "cerrar sesión", "تسجيل الخروج"], asks: true),
        SysCommand(id: "trash", names: ["清空废纸篓…", "Empty Trash…", "Vaciar Papelera…", "إفراغ سلة المهملات…"], symbol: "trash",
                   words: ["清空废纸篓", "废纸篓", "清空回收站", "回收站", "清空垃圾桶", "垃圾桶", "empty trash", "vaciar papelera", "papelera", "إفراغ سلة المهملات", "سلة المهملات"], asks: true),
        SysCommand(id: "dark", names: ["切换深色 / 浅色外观", "Switch Light / Dark Appearance", "Cambiar aspecto claro / oscuro", "تبديل المظهر الفاتح / الداكن"], symbol: "circle.lefthalf.filled",
                   words: ["深色模式", "浅色模式", "深色外观", "浅色外观", "暗黑模式", "夜间模式", "切换外观", "dark mode", "light mode", "appearance", "modo oscuro", "modo claro", "الوضع الداكن", "الوضع الفاتح"], asks: false),
        SysCommand(id: "saver", names: ["启动屏幕保护程序", "Start Screen Saver", "Iniciar salvapantallas", "بدء شاشة التوقف"], symbol: "sparkles.tv",
                   words: ["屏幕保护程序", "屏幕保护", "屏保", "screen saver", "screensaver", "salvapantallas", "شاشة التوقف"], asks: false),
        SysCommand(id: "mute", names: ["静音 / 取消静音", "Mute / Unmute", "Silenciar / activar sonido", "كتم / إلغاء كتم الصوت"], symbol: "speaker.slash.fill",
                   words: ["静音", "取消静音", "关声音", "mute", "unmute", "silenciar", "كتم الصوت", "كتم"], asks: false),
        SysCommand(id: "eject", names: ["推出所有磁盘", "Eject All Disks", "Expulsar todos los discos", "إخراج كل الأقراص"], symbol: "eject.fill",
                   words: ["推出所有磁盘", "推出磁盘", "推出", "弹出磁盘", "弹出U盘", "推出U盘", "eject", "eject all", "expulsar", "إخراج"], asks: false),
        SysCommand(id: "forcequit", names: ["强制退出…", "Force Quit…", "Forzar salida…", "فرض الإنهاء…"], symbol: "xmark.octagon.fill",
                   words: ["强制退出", "强退", "强制关闭", "force quit", "forzar salida", "فرض الإنهاء"], asks: true),
    ]
    private static let folded: [(SysCommand, [String])] = all.map { c in (c, c.words.map(searchFold)) }

    /// 打「退出 微信」「关闭 chrome」「quit safari」：退出那个正开着的 App（访达、启动台+ 自己不算）。名字对上开头或中间都行，最多列 3 个
    private static let quitVerbs = ["退出", "关闭", "关掉", "quit ", "close ", "salir de ", "cerrar ", "انهاء "]
    private static func quitHits(_ q: String) -> [SysCommand] {
        guard let v = quitVerbs.first(where: { q.hasPrefix($0) }) else { return [] }
        let name = q.dropFirst(v.count).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return [] }
        var out: [SysCommand] = []
        for a in NSWorkspace.shared.runningApplications where a.activationPolicy == .regular && a != NSRunningApplication.current {
            guard let id = a.bundleIdentifier, id != "com.apple.finder", let shown = a.localizedName, !out.contains(where: { $0.id == "quit:" + id }) else { continue }
            let file = a.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
            guard searchFold(shown).contains(name) || searchFold(file).contains(name) else { continue }
            out.append(SysCommand(id: "quit:" + id, names: ["退出 " + shown, "Quit " + shown, "Salir de " + shown, "إنهاء " + shown],
                                  symbol: "xmark.circle.fill", words: [], asks: false))
            if out.count == 3 { break }
        }
        return out
    }

    /// 整个词对上就算；打了一大半也算：中文两个字以上，其他文字五个字母以上
    static func search(_ q: String) -> [SysCommand] {
        let q = searchFold(q.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return [] }
        let cjk = q.unicodeScalars.contains { $0.value >= 0x2E80 }
        let tight = q.replacingOccurrences(of: " ", with: "")
        return folded.filter { _, words in
            words.contains { w in
                w.replacingOccurrences(of: " ", with: "") == tight || (w.hasPrefix(q) && q.count >= (cjk ? 2 : 5))
            }
        }.map { $0.0 } + quitHits(q)
    }

    /// 执行（清空废纸篓要先问，在 Controller 里）
    static func perform(_ id: String) {
        switch id {
        case "lock":
            // 和菜单「锁定屏幕」一样：系统登录框架里的那个函数
            if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
               let f = dlsym(h, "SACLockScreenImmediate") {
                typealias Lock = @convention(c) () -> Int32
                _ = unsafeBitCast(f, to: Lock.self)()
            } else {
                Store.log("锁屏失败：找不到系统的锁屏函数")
            }
        case "sleep": run("/usr/bin/pmset", ["sleepnow"])
        case "display": run("/usr/bin/pmset", ["displaysleepnow"])
        // 重启、关机、退出登录：让系统弹出它自己的确认窗口（和苹果菜单里的一样，能取消）
        case "restart": loginwindow("rrst")
        case "shutdown": loginwindow("rsdn")
        case "logout": loginwindow("logo")
        case "dark":
            // 和「系统设置 → 外观」里点深色 / 浅色一样（原来是自动的会变成固定）
            typealias Get = @convention(c) () -> Bool
            typealias Set = @convention(c) (Bool) -> Void
            if let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
               let g = dlsym(h, "SLSGetAppearanceThemeLegacy"), let s = dlsym(h, "SLSSetAppearanceThemeLegacy") {
                unsafeBitCast(s, to: Set.self)(!unsafeBitCast(g, to: Get.self)())
            } else {
                Store.log("切换深色 / 浅色失败：找不到系统的函数")
            }
        case "saver":
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"), configuration: NSWorkspace.OpenConfiguration())
        case "mute":
            run("/usr/bin/osascript", ["-e", "set volume output muted (not (output muted of (get volume settings)))"])
        case "eject":
            // 外接的盘、U 盘、打开的磁盘映像（本机内置的盘、网络上的共享不动）
            let keys: [URLResourceKey] = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsInternalKey]
            // 放后台：机械盘、正被占用的盘要等几秒，在主线程上等整个启动台+ 都不动
            DispatchQueue.global(qos: .userInitiated).async {
                for u in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [] {
                    guard let v = try? u.resourceValues(forKeys: Set(keys)), v.volumeIsLocal == true,
                          v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsInternal == false, u.path != "/" else { continue }
                    do { try NSWorkspace.shared.unmountAndEjectDevice(at: u) }
                    catch { Store.log("推出磁盘失败 \(u.lastPathComponent)：\(error.localizedDescription)") }
                }
            }
        case "forcequit":
            // 和按 ⌥⌘Esc 一样：打开系统的「强制退出应用程序」窗口
            let src = CGEventSource(stateID: .privateState)
            if let d = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: true), let u = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: false) {
                d.flags = [.maskCommand, .maskAlternate]
                u.flags = [.maskCommand, .maskAlternate]
                d.post(tap: .cgSessionEventTap)
                u.post(tap: .cgSessionEventTap)
            }
        case let q where q.hasPrefix("quit:"):
            for a in NSRunningApplication.runningApplications(withBundleIdentifier: String(q.dropFirst(5))) { a.terminate() }
        default: break
        }
    }

    static func run(_ path: String, _ args: [String], done: ((Int32, String) -> Void)? = nil) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        p.terminationHandler = { pr in
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            DispatchQueue.main.async {
                if pr.terminationStatus != 0 { Store.log("系统命令失败 \(path) \(args.joined(separator: " "))：\(msg)") }
                done?(pr.terminationStatus, msg)
            }
        }
        do { try p.run() } catch { Store.log("系统命令没能运行 \(path)：\(error.localizedDescription)") }
    }

    private static func loginwindow(_ code: String) {
        let id = code.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
        let ev = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(id), targetDescriptor: target,
                                        returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        do { _ = try ev.sendEvent(options: [.noReply], timeout: 5) }
        catch { Store.log("系统命令失败 \(code)：\(error.localizedDescription)") }
    }
}

// MARK: - 网址：打的是网址就直接打开（github.com、localhost:3000、192.168.1.1）

enum SiteLink {
    /// 常见的网址结尾；故意不放 app、md、py、sh、rs、pl 这些（和文件后缀撞）
    private static let tlds: Set<String> = [
        "com", "net", "org", "cn", "io", "ai", "dev", "co", "me", "tv", "cc", "info", "edu", "gov", "mil", "int", "uk", "jp", "de", "fr", "ru",
        "hk", "tw", "mo", "sg", "kr", "xyz", "top", "site", "online", "tech", "so", "gg", "ly", "to", "us", "ca", "au", "nz", "in", "br", "es",
        "it", "nl", "eu", "ch", "se", "no", "fi", "dk", "cz", "at", "be", "ie", "mx", "ar", "cl", "pe", "za", "tr", "ae", "sa", "eg", "il",
        "vn", "th", "id", "my", "ph", "biz", "pro", "link", "live", "news", "blog", "shop", "store", "cloud", "fm", "im", "la", "one", "vip",
        "club", "wiki", "art", "design", "page", "work", "run", "website", "space", "fun", "icu", "ltd", "group", "media", "games", "studio",
    ]

    static func detect(_ raw: String) -> URL? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s.count <= 2000, !s.contains(where: { $0.isWhitespace }) else { return nil }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let u = make(s), let h = u.host, !h.isEmpty else { return nil }
            return u
        }
        // 第一个 / ? # 前面是主机名，可以带端口
        var host = String(lower.prefix { !"/?#".contains($0) })
        if let c = host.lastIndex(of: ":") {
            let port = host[host.index(after: c)...]
            guard !port.isEmpty, port.count <= 5, port.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            host = String(host[..<c])
        }
        if host == "localhost" { return make("http://" + s) }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        if labels.count == 4, labels.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy { $0.isASCII && $0.isNumber } && Int($0)! <= 255 }) {
            return make("http://" + s)
        }
        guard labels.count >= 2, let tld = labels.last, tlds.contains(String(tld)),
              labels.allSatisfy({ l in !l.isEmpty && !l.hasPrefix("-") && !l.hasSuffix("-") && l.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } })
        else { return nil }
        return make("https://" + s)
    }

    private static func make(_ s: String) -> URL? {
        URL(string: s) ?? s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(.urlQueryAllowed)).flatMap { URL(string: $0) }
    }
}

// MARK: - 记住搜什么、选了什么：同样对得上时，常选的排第一（只记 App、系统设置、系统命令；只存在本机）

final class SearchMemory {
    static let shared = SearchMemory()
    private struct Rec: Codable { var q: String; var k: String; var w: Double; var t: Double }
    private var recs: [Rec]
    private let url = Store.dir.appendingPathComponent(".search_memory.json")
    private static let halfLife = 14.0 * 86400   // 两个星期没再选，分量减一半
    private static let maxRecs = 400
    /// 分量够这么多才算「常选」：大约是近一个月里选过一次
    static let enough = 0.25

    init() {
        recs = (try? JSONDecoder().decode([Rec].self, from: Data(contentsOf: url))) ?? []
    }

    private static func decay(_ t: Double, _ now: Double) -> Double { pow(0.5, max(0, now - t) / halfLife) }

    /// q：折叠过的搜索词；key：选中那一行的编号（SpotRow.id）
    func record(_ q: String, _ key: String) {
        guard !q.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        if let i = recs.firstIndex(where: { $0.q == q && $0.k == key }) {
            recs[i].w = recs[i].w * Self.decay(recs[i].t, now) + 1
            recs[i].t = now
        } else {
            recs.append(Rec(q: q, k: key, w: 1, t: now))
        }
        if recs.count > Self.maxRecs {
            recs.sort { $0.w * Self.decay($0.t, now) > $1.w * Self.decay($1.t, now) }
            recs.removeLast(recs.count - Self.maxRecs)
        }
        let snapshot = recs, url = url
        DispatchQueue.global(qos: .utility).async {
            if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: url, options: .atomic) }
        }
    }

    /// 每一行的分量：打的字一模一样算两倍；前后接得上（现在打 s，以前打 saf 选了 Safari）算一倍
    func weights(_ q: String) -> [String: Double] {
        guard !q.isEmpty, !recs.isEmpty else { return [:] }
        let now = Date().timeIntervalSince1970
        var out: [String: Double] = [:]
        for r in recs {
            let k: Double
            if r.q == q { k = 2 } else if r.q.hasPrefix(q) || q.hasPrefix(r.q) { k = 1 } else { continue }
            out[r.k, default: 0] += k * r.w * Self.decay(r.t, now)
        }
        return out.filter { $0.value >= Self.enough }
    }
}

// MARK: - 打错字也能找到 App（chorme → Chrome、safri → Safari）

enum Fuzzy {
    /// 英文字母、数字打了五个以上才猜：太短的猜了反而乱
    static func worth(_ q: String) -> Bool {
        q.count >= 5 && q.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } && q.contains { $0.isLetter }
    }

    /// 和 App 名字里某个词的开头差不多（第一个字母要对；打错、多打、少打、两个字母颠倒各算差一个；八个字母以内只许差一个）
    static func near(_ q: String, _ a: AppInfo) -> Bool {
        let qa = Array(q)
        let limit = qa.count >= 8 ? 2 : 1
        var words = a.fileName.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        words += a.lname.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.allSatisfy(\.isASCII) }
        words.append(a.fileName.filter { $0.isLetter || $0.isNumber })
        return words.contains { w in
            guard w.first == qa[0], w.count >= 3 else { return false }
            return prefixDistance(qa, Array(w)) <= limit
        }
    }

    /// q 和 w 的某一段开头最少差几个字
    static func prefixDistance(_ a: [Character], _ b: [Character]) -> Int {
        let n = a.count, m = b.count
        guard n > 0 else { return 0 }
        guard m > 0 else { return n }
        var d = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { d[i][0] = i }
        for j in 0...m { d[0][j] = j }
        for i in 1...n {
            for j in 1...m {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[n].min() ?? n
    }
}

// MARK: - 系统设置

struct SettingHit: Identifiable, Equatable {
    let id: String
    let title: String
    let pane: String       // 所在的设置页（设置页本身这一行为空）
    let paneID: String     // 用来打开的编号
    let appexPath: String  // 取图标用
    let words: [String]    // 系统自带的搜索关键词
    let pinyin: String
    let initials: String
    static func == (a: SettingHit, b: SettingHit) -> Bool { a.id == b.id }
    var url: URL? { URL(string: "x-apple.systempreferences:" + paneID) }
}

/// 系统设置的每个页面和里面的选项：名字、关键词都是系统自带的那份（和系统设置自己的搜索一样）
final class SettingsIndex {
    static let shared = SettingsIndex()
    private(set) var items: [SettingHit] = []
    private var loading = false
    private var icons: [String: NSImage] = [:]

    /// 第一次搜索前在后台读一遍（大约几十毫秒），之后一直用
    func load() {
        guard items.isEmpty, !loading else { return }
        loading = true
        DispatchQueue.global(qos: .utility).async {
            let list = Self.scan()
            // 图标也在后台画好：打字时列表里直接用，不用等系统
            var drawn: [String: NSImage] = [:]
            for p in Set(list.map(\.appexPath)) { drawn[p] = IconStore.small(NSWorkspace.shared.icon(forFile: p)) }
            DispatchQueue.main.async {
                self.items = list
                self.icons.merge(drawn) { a, _ in a }
                self.loading = false
            }
        }
    }

    func icon(_ h: SettingHit) -> NSImage {
        if let i = icons[h.appexPath] { return i }
        let i = IconStore.small(NSWorkspace.shared.icon(forFile: h.appexPath))
        icons[h.appexPath] = i
        return i
    }

    func search(_ q: String, limit: Int) -> [SettingHit] {
        guard !q.isEmpty else { return [] }
        let q = searchFold(q)
        let ascii = q.allSatisfy { $0.isASCII }
        var scored: [(Int, SettingHit)] = []
        for h in items {
            let t = searchFold(h.title)
            var s: Int?
            if t.hasPrefix(q) { s = 0 }
            else if t.contains(q) { s = 1 }
            // 拼音：首字母要整个对上（ly → 蓝牙），打三个字母以上才按开头算，免得两个字母乱配一堆长选项
            else if ascii && q.count >= 2 && (h.initials == q || (q.count >= 3 && (h.pinyin.hasPrefix(q) || h.initials.hasPrefix(q)))) { s = 2 }
            else if q.count >= 2 && h.words.contains(where: { ascii ? $0.hasPrefix(q) : $0.contains(q) }) { s = 3 }
            if let s { scored.append((s * 2 + (h.pane.isEmpty ? 0 : 1), h)) }   // 同样匹配时设置页本身排前面
        }
        scored.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.title.count < $1.1.title.count }
        return Array(scored.prefix(limit).map { $0.1 })
    }

    private static func scan() -> [SettingHit] {
        let dir = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions")
        let langs: [String] = ["zh": ["zh_CN", "zh-Hans", "zh_Hans"], "es": ["es", "es_419", "es_ES", "es_US"], "ar": ["ar"]][Lang.code] ?? ["en", "Base"]
        let known: [String: String] = ["com.apple.Battery-Settings.extension": L("电池", "Battery", "Batería", "البطارية")]
        // 系统没带关键词、或者大家习惯别的叫法的设置页
        let alias: [String: [String]] = [
            "com.apple.Wallpaper-Settings.extension": ["壁纸", "桌面背景", "屏幕保护程序", "屏保", "screen saver"],
            "com.apple.Desktop-Settings.extension": ["程序坞", "台前调度", "调度中心", "触发角", "窗口", "stage manager", "mission control", "hot corners"],
            "com.apple.Battery-Settings.extension": ["电源", "充电", "节能", "power"],
            "com.apple.Sound-Settings.extension": ["声音", "音量", "音效", "volume"],
            "com.apple.Displays-Settings.extension": ["屏幕", "分辨率", "亮度", "夜览", "resolution"],
            "com.apple.wifi-settings-extension": ["无线", "无线网", "wlan"],
            "com.apple.Keyboard-Settings.extension": ["输入法", "快捷键", "听写", "input"],
            "com.apple.Trackpad-Settings.extension": ["手势", "gesture"],
            "com.apple.ControlCenter-Settings.extension": ["控制中心", "control center", "menu bar"],
            "com.apple.Notifications-Settings.extension": ["提醒", "横幅"],
            "com.apple.LoginItems-Settings.extension": ["开机启动", "开机自启", "启动项"],
            "com.apple.settings.PrivacySecurity.extension": ["权限", "隐私", "安全", "辅助功能权限", "屏幕录制"],
        ]
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var out: [SettingHit] = []
        var seen = Set<String>()
        for u in urls where u.pathExtension == "appex" {
            guard let info = NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
                  let ex = info["EXAppExtensionAttributes"] as? [String: Any],
                  (ex["EXExtensionPointIdentifier"] as? String) == "com.apple.Settings.extension.ui",
                  let paneID = info["CFBundleIdentifier"] as? String else { continue }
            let attrs = (ex["SettingsExtensionAttributes"] ?? info["SettingsExtensionAttributes"]) as? [String: Any] ?? [:]
            guard (attrs["allowsXAppleSystemPreferencesURLScheme"] as? NSNumber)?.boolValue == true else { continue }
            let res = u.appendingPathComponent("Contents/Resources")
            // 名字：系统语言那份；英文名是程序内部名（带 Extension、Settings 之类）的不要
            var name = known[paneID] ?? ""
            if name.isEmpty, let table = NSDictionary(contentsOf: res.appendingPathComponent("InfoPlist.loctable")) as? [String: Any] {
                for l in langs {
                    if let d = table[l] as? [String: String], let n = d["CFBundleDisplayName"] ?? d["CFBundleName"], !n.isEmpty { name = n; break }
                }
            }
            if name.isEmpty { name = info["CFBundleDisplayName"] as? String ?? "" }
            // 设置页本身的关键词：英文名（中文界面下打 dock、wifi、bluetooth 也能找到）和上面的常用叫法
            var paneWords = alias[paneID] ?? []
            if let table = NSDictionary(contentsOf: res.appendingPathComponent("InfoPlist.loctable")) as? [String: Any],
               let en = (table["en"] as? [String: String])?["CFBundleDisplayName"], !en.isEmpty {
                let lower = en.lowercased()
                paneWords.append(lower)
                paneWords.append(String(lower.filter { $0.isLetter || $0.isNumber }))
                paneWords += lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            }
            paneWords = paneWords.map(searchFold)
            let bad = name.isEmpty || name.hasSuffix("Extension") || name.hasSuffix("Settings") || name.hasSuffix("Preferences")
                || name.hasSuffix("Ext") || name.contains("_") || name == "FollowUp"
            let path = u.path
            func add(_ title: String, pane: String, words: [String]) {
                let key = paneID + "|" + title
                guard !title.isEmpty, !seen.contains(key) else { return }
                seen.insert(key)
                let py = Lang.zh ? AppScanner.pinyin(title) : (full: "", initials: "")
                out.append(SettingHit(id: key, title: title, pane: pane, paneID: paneID, appexPath: path, words: words,
                                      pinyin: py.full, initials: py.initials))
            }
            if !bad { add(name, pane: "", words: paneWords) }
            // 页面里的选项：系统设置自己搜索用的那份
            for l in langs {
                let lp = res.appendingPathComponent(l + ".lproj")
                guard let files = try? FileManager.default.contentsOfDirectory(at: lp, includingPropertiesForKeys: nil) else { continue }
                for f in files where f.pathExtension == "searchTerms" {
                    guard let d = NSDictionary(contentsOf: f) as? [String: Any] else { continue }
                    for case let entry as [String: Any] in d.values {
                        for case let s as [String: Any] in (entry["localizableStrings"] as? [Any] ?? []) {
                            guard let title = s["title"] as? String else { continue }
                            let words = searchFold(s["index"] as? String ?? "")
                                .components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                            add(title, pane: bad ? "" : name, words: words)
                        }
                    }
                }
                break
            }
        }
        return out
    }
}

// MARK: - 词典

struct DefineHit: Equatable {
    let word: String
    let text: String
}

enum Define {
    /// 一个完整的词（英文单词或几个汉字）才查；查不到就没有
    static func lookup(_ q: String) -> DefineHit? {
        let w = q.trimmingCharacters(in: .whitespaces)
        let n = (w as NSString).length
        guard n >= 1, n <= 24 else { return nil }
        let latin = w.allSatisfy { ($0.isASCII && $0.isLetter) || $0 == "-" || $0 == "'" }
        let han = w.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
        guard (latin && n >= 2) || (han && n <= 6) else { return nil }
        let r = DCSGetTermRangeInString(nil, w as CFString, 0)
        guard r.location == 0, r.length == n,
              let d = DCSCopyTextDefinition(nil, w as CFString, CFRangeMake(0, n))?.takeRetainedValue() as String? else { return nil }
        var text = d.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "▸", with: " · ")
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasPrefix(w.lowercased()) { text = String(text.dropFirst(w.count)) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " |·:：-"))
        guard !text.isEmpty else { return nil }
        return DefineHit(word: w, text: String(text.prefix(200)))
    }
}

// MARK: - 网页搜索：用默认浏览器自己设的搜索引擎（浏览器里改成百度、Bing 这里跟着变）

enum WebSearch {
    struct Engine {
        let name: String         // 搜索引擎的名字：Google、百度……
        let template: String     // 搜索网址，{q} 处放关键词
        let browser: URL?        // 默认浏览器
        let browserName: String
    }
    private static var cached: Engine?
    static var current: Engine {
        if let cached { return cached }
        let e = load()
        cached = e
        return e
    }

    /// 每次打开启动台时在后台重新读一次
    static func refresh() {
        DispatchQueue.global(qos: .utility).async {
            let e = load()
            DispatchQueue.main.async { cached = e }
        }
    }

    static func open(_ q: String) {
        let e = current
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let s = e.template.replacingOccurrences(of: "{q}", with: q.addingPercentEncoding(withAllowedCharacters: allowed) ?? q)
        guard let u = URL(string: s) else { return }
        openPage(u)
    }

    /// 用默认浏览器打开网址
    static func openPage(_ u: URL) {
        if let b = current.browser {
            NSWorkspace.shared.open([u], withApplicationAt: b, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(u)
        }
    }

    /// Chrome 系浏览器的资料目录（~/Library/Application Support 下面）
    private static let chromium: [String: String] = [
        "com.google.chrome": "Google/Chrome", "com.google.chrome.beta": "Google/Chrome Beta", "com.google.chrome.dev": "Google/Chrome Dev",
        "com.google.chrome.canary": "Google/Chrome Canary", "com.google.chrome.for.testing": "Google/Chrome for Testing",
        "com.microsoft.edgemac": "Microsoft Edge", "com.microsoft.edgemac.beta": "Microsoft Edge Beta", "com.microsoft.edgemac.dev": "Microsoft Edge Dev",
        "com.brave.browser": "BraveSoftware/Brave-Browser", "com.vivaldi.vivaldi": "Vivaldi", "company.thebrowser.browser": "Arc/User Data",
        "com.operasoftware.opera": "com.operasoftware.Opera", "org.chromium.chromium": "Chromium",
    ]

    private static func load() -> Engine {
        let browser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
        let id = (browser.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? "").lowercased()
        var bname = browser.map { FileManager.default.displayName(atPath: $0.path) } ?? ""
        if bname.hasSuffix(".app") { bname = String(bname.dropLast(4)) }
        var found: (name: String, template: String)?
        if id == "com.apple.safari" { found = safari() }
        else if let dir = chromium[id] { found = chromiumEngine(NSHomeDirectory() + "/Library/Application Support/" + dir) }
        // 读不到（没改过、或者不认识的浏览器）：用 Google
        let e = found ?? ("Google", "https://www.google.com/search?q={q}")
        return Engine(name: e.name, template: e.template, browser: browser, browserName: bname)
    }

    /// Chrome 系：最近用的那个资料里记着默认引擎的编号，网址在 Web Data 的 keywords 表里
    private static func chromiumEngine(_ dir: String) -> (name: String, template: String)? {
        var profile = "Default"
        if let d = FileManager.default.contents(atPath: dir + "/Local State"),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let p = (j["profile"] as? [String: Any])?["last_used"] as? String, !p.isEmpty { profile = p }
        let pdir = dir + "/" + profile
        guard let d = FileManager.default.contents(atPath: pdir + "/Preferences"),
              let prefs = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        // 公司统一设定的、老版本的：直接写在 Preferences 里
        if let t = (prefs["default_search_provider_data"] as? [String: Any])?["template_url_data"] as? [String: Any],
           let url = t["url"] as? String, !url.isEmpty {
            return ((t["short_name"] as? String) ?? "", clean(url))
        }
        guard let guid = (prefs["default_search_provider"] as? [String: Any])?["guid"] as? String, !guid.isEmpty,
              let db = SQLiteRO(pdir + "/Web Data", immutable: true) else { return nil }
        var out: (name: String, template: String)?
        db.query("SELECT short_name, url FROM keywords WHERE sync_guid = ?1 LIMIT 1", [guid]) { r in
            if let n = r.text(0), let u = r.text(1), u.contains("{searchTerms}") { out = (n, clean(u)) }
            return false
        }
        return out
    }

    /// Chrome 的网址模板换成 {q}：{google:baseURL} 换成 Google 的地址，其他 {…} 占位去掉
    private static func clean(_ t: String) -> String {
        var s = t.replacingOccurrences(of: "{google:baseURL}", with: "https://www.google.com/")
        s = s.replacingOccurrences(of: "{inputEncoding}", with: "UTF-8").replacingOccurrences(of: "{outputEncoding}", with: "UTF-8")
        s = s.replacingOccurrences(of: "{searchTerms}", with: "\u{1}")
        s = s.replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"&{2,}"#, with: "&", options: .regularExpression).replacingOccurrences(of: "?&", with: "?")
        while s.hasSuffix("&") || s.hasSuffix("?") { s.removeLast() }
        return s.replacingOccurrences(of: "\u{1}", with: "{q}")
    }

    /// Safari：设置记在它自己的容器里，要完全磁盘访问权限才读（没有就不碰，免得系统弹窗）
    private static func safari() -> (name: String, template: String)? {
        guard ContentPermission.fullDiskOK,
              let d = NSDictionary(contentsOfFile: NSHomeDirectory() + "/Library/Containers/com.apple.Safari/Data/Library/Preferences/com.apple.Safari.plist"),
              let n = d["SearchProviderShortName"] as? String else { return nil }
        let map: [String: String] = [
            "google": "https://www.google.com/search?q={q}", "bing": "https://www.bing.com/search?q={q}",
            "yahoo": "https://search.yahoo.com/search?p={q}", "duckduckgo": "https://duckduckgo.com/?q={q}",
            "ecosia": "https://www.ecosia.org/search?q={q}", "baidu": "https://www.baidu.com/s?wd={q}",
            "sogou": "https://www.sogou.com/web?query={q}", "yandex": "https://yandex.ru/search/?text={q}", "360": "https://www.so.com/s?q={q}",
        ]
        guard let t = map.first(where: { n.lowercased().contains($0.key) })?.value else { return nil }
        return (n, t)
    }
}

// MARK: - 文件：分种类、去掉自动生成的东西

enum FileFilter {
    /// iCloud 云盘里的算 iCloud，其他都算本机
    static func kind(_ path: String) -> SpotKind {
        path.contains("/Library/Mobile Documents/") ? .cloud : .local
    }

    /// 程序自动生成、不是给人看的：浏览器配置、缓存、依赖包这些
    private static let junk = ["/IndexedDB/", "/Local Storage/", "/Session Storage/", "/Service Worker/", "/Cache/", "/Caches/",
                               "/GPUCache/", "/Code Cache/", "/blob_storage/", "/File System/", "/node_modules/", "/__pycache__/",
                               "/site-packages/", "/DerivedData/", "/.build/", "/Pods/"]
    private static var browserDirs: [String: Bool] = [:]

    static func isJunk(_ path: String) -> Bool {
        if path.contains("/Library/") && !path.contains("/Library/Mobile Documents/") { return true }
        if path.contains("/.") || path.contains(".app/") { return true }
        if junk.contains(where: { path.contains($0) }) { return true }
        // 浏览器的用户资料目录（里面有「Local State」）：比如测试浏览器的配置，里面全是自动生成的文件
        let home = NSHomeDirectory()
        var dir = (path as NSString).deletingLastPathComponent
        while dir.count > home.count {
            if let v = browserDirs[dir] { if v { return true } }
            else {
                let v = FileManager.default.fileExists(atPath: dir + "/Local State")
                browserDirs[dir] = v
                if v { return true }
            }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return false
    }

    /// 文件名和关键词的贴合程度：开头就对上 0，某个词的开头对上 1，中间夹着 2
    static func nameScore(_ name: String, _ q: String) -> Int {
        let a = Array(name)
        let la = a.map { String($0).lowercased().first ?? $0 }
        let lq = Array(q.lowercased())
        guard !lq.isEmpty, lq.count <= la.count else { return 2 }
        var best = 2
        for i in 0...(la.count - lq.count) where Array(la[i..<i + lq.count]) == lq {
            if i == 0 { return 0 }
            let prev = a[i - 1], cur = a[i]
            if !prev.isLetter && !prev.isNumber { best = 1 }          // 空格、下划线、点后面
            else if !prev.isASCII || !cur.isASCII { best = 1 }        // 中文没有空格分词
            else if cur.isUppercase && prev.isLowercase { best = 1 }  // 驼峰：ParserPro 里的 Pro
            else if cur.isLetter != prev.isLetter { best = 1 }        // 字母数字交界：v2Ray 里的 Ray
        }
        return best
    }
}

// MARK: - 搜索时不显示的 App

/// 按 App 身份记（改名、更新、挪位置都还认得），没有身份的才记路径
enum HiddenApps {
    static func key(_ a: AppInfo) -> String { a.bundleID ?? a.id }
    static func isHidden(_ a: AppInfo, in keys: Set<String>) -> Bool {
        keys.contains(a.id) || (a.bundleID.map { keys.contains($0) } ?? false)
    }
    static func isHidden(_ a: AppInfo) -> Bool { isHidden(a, in: Set(AppSettings.shared.data.searchHiddenApps)) }

    static func set(_ key: String, hidden: Bool) {
        var list = AppSettings.shared.data.searchHiddenApps.filter { $0 != key }
        if hidden { list.append(key) }
        AppSettings.shared.data.searchHiddenApps = list
    }

    static func remove(_ keys: Set<String>) {
        AppSettings.shared.data.searchHiddenApps.removeAll { keys.contains($0) }
    }

    /// 名单里一项对应的 App：名字、图标；App 已经删掉的显示原来记的内容。找过的记住，设置里刷新时不再去问系统
    private static var described: [String: (name: String, icon: NSImage)] = [:]
    static func describe(_ key: String) -> (name: String, icon: NSImage) {
        if let d = described[key] { return d }
        let url = key.hasPrefix("/") ? URL(fileURLWithPath: key) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: key)
        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            return (key, NSWorkspace.shared.icon(for: .application))
        }
        var name = FileManager.default.displayName(atPath: url.resolvingSymlinksInPath().path)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        let d = (name: name, icon: NSWorkspace.shared.icon(forFile: url.resolvingSymlinksInPath().path))
        described[key] = d
        return d
    }

    /// 让人从「应用程序」文件夹里挑（可以一次挑几个）
    static func pick() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = true
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.prompt = L("不在搜索里显示", "Hide from Search", "Ocultar en la búsqueda", "إخفاء من البحث")
        p.message = L("选择搜索时不想看到的 App", "Choose apps you don’t want to see in search", "Elige las apps que no quieres ver en la búsqueda", "اختر التطبيقات التي لا تريد رؤيتها في البحث")
        p.begin { r in
            guard r == .OK else { return }
            for u in p.urls { set(Bundle(url: u)?.bundleIdentifier ?? u.path, hidden: true) }
        }
    }
}

// MARK: - 搜索时不显示的文件后缀（.py 这类）

enum HiddenExts {
    /// 打的字拆成后缀：空格、逗号隔开，去掉 * 和点，统一小写（「*.PY, .txt」→ py、txt）
    static func parse(_ s: String) -> [String] {
        s.split(whereSeparator: { " ,，、;；\n\t".contains($0) }).compactMap { part in
            var e = part.trimmingCharacters(in: .whitespaces).lowercased()
            while e.hasPrefix("*") || e.hasPrefix(".") { e.removeFirst() }
            return !e.isEmpty && e.count <= 20 && e.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." }) ? e : nil
        }
    }
    static func add(_ exts: [String]) {
        var list = AppSettings.shared.data.searchHiddenExts
        for e in exts where !list.contains(e) { list.append(e) }
        AppSettings.shared.data.searchHiddenExts = list
    }
    static func remove(_ exts: Set<String>) {
        AppSettings.shared.data.searchHiddenExts.removeAll { exts.contains($0) }
    }
    /// 文件的后缀在名单里（.tar.gz 这种两段的也认）
    static func isHidden(_ path: String, in set: Set<String>) -> Bool {
        guard !set.isEmpty else { return false }
        let name = (path as NSString).lastPathComponent.lowercased()
        return set.contains { name.hasSuffix("." + $0) }
    }
    /// 设置列表里每种后缀的图标：问过一次就记住
    private static var icons: [String: NSImage] = [:]
    static func icon(_ ext: String) -> NSImage {
        if let i = icons[ext] { return i }
        let i = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        icons[ext] = i
        return i
    }
}

// MARK: - 设置里「搜索」那一栏

/// 设置里的小列表：最多露 6 行（每行 30 点），再多才在列表里滚；行少时不套滚动框（套一层滚动框打开这页要慢不少）
struct MaybeScroll<Content: View>: View {
    let rows: Int
    @ViewBuilder let content: Content
    var body: some View {
        if rows > 6 {
            ScrollView { content }.frame(height: 6 * 30)
        } else {
            content
        }
    }
}

/// 搜什么、不搜什么，和屏蔽的 App（像系统设置的「登录项」：可以多选一起删）
struct SearchSettingsSections: View {
    @ObservedObject var settings: AppSettings
    private enum PickList { case apps, exts }
    @State private var picked: Set<String> = []
    @State private var anchor: String?   // 按住 ⇧ 连选时从这行开始
    @ObservedObject private var status = SettingsStatus.shared   // 权限：在系统设置里打开后，「去允许」自己消失
    @State private var pickedExts: Set<String> = []
    @State private var extAnchor: String?
    @State private var newExt = ""
    @State private var lastList = PickList.apps   // ⌘A、删除键管最后点过的那个列表
    @FocusState private var typingExt: Bool       // 在后缀输入框里打字时，⌘A、删除键归输入框
    @ObservedObject private var nav = SettingsNav.shared   // 换到别的页（这页藏起来了）时 ⌘A、删除键不归这里

    private func binding(_ k: SpotKind) -> Binding<Bool> {
        Binding(get: { !settings.data.searchOff.contains(k.rawValue) },
                set: { on in
                    var off = settings.data.searchOff.filter { $0 != k.rawValue }
                    if !on { off.append(k.rawValue) }
                    settings.data.searchOff = off
                })
    }

    /// 一行一项：图标 + 名字 + 开关；说明放在鼠标停留的提示里
    private func row(_ k: SpotKind) -> some View {
        Toggle(isOn: binding(k)) { Label(k.title, systemImage: k.symbol) }
            .help(k.note)
    }

    /// App 里的内容：开关；缺权限时开关前面有「去允许」
    private func contentRow(_ k: SpotKind) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                if let p = k.permission, status.perms[p.name] == false {
                    Button(L("去允许", "Allow", "Permitir", "السماح")) { p.request() }
                        .help(p.name)
                }
                Toggle("", isOn: binding(k)).labelsHidden().toggleStyle(.switch)
            }
        } label: {
            Label(k.title, systemImage: k.symbol)
        }
        .help(k.note)
    }

    /// 点一下只选这行；按住 ⌘ 点加选 / 取消；按住 ⇧ 点连选一段。点了这个列表，另一个列表的选中清掉
    private func click(_ key: String, in keys: [String], _ list: PickList) {
        typingExt = false
        if list != lastList { picked = []; pickedExts = [] }
        lastList = list
        var sel = list == .apps ? picked : pickedExts
        var anc = list == .apps ? anchor : extAnchor
        let f = NSEvent.modifierFlags
        if f.contains(.command) {
            if sel.contains(key) { sel.remove(key) } else { sel.insert(key) }
            anc = key
        } else if f.contains(.shift), let a = anc, let i = keys.firstIndex(of: a), let j = keys.firstIndex(of: key) {
            sel = Set(keys[min(i, j)...max(i, j)])
        } else {
            sel = [key]
            anc = key
        }
        if list == .apps { picked = sel; anchor = anc } else { pickedExts = sel; extAnchor = anc }
    }

    /// ⌘A：全选最后点过的那个列表
    private func selectAll() {
        if lastList == .apps { picked = Set(settings.data.searchHiddenApps) } else { pickedExts = Set(settings.data.searchHiddenExts) }
    }

    /// 删除键：移除最后点过的那个列表里选中的
    private func removePicked() {
        if lastList == .apps { HiddenApps.remove(picked); picked = [] } else { HiddenExts.remove(pickedExts); pickedExts = [] }
    }

    var body: some View {
        let keys = settings.data.searchHiddenApps
        Section {
            LabeledContent {
                Text(L("一直显示", "Always shown", "Siempre visible", "تظهر دائمًا")).foregroundStyle(.secondary)
            } label: {
                Label(L("应用程序", "Applications", "Aplicaciones", "التطبيقات"), systemImage: "square.grid.3x3")
            }
            ForEach([SpotKind.settings, .commands, .calc, .dict, .web], id: \.self) { row($0) }
        } header: {
            Text(L("搜索结果里显示", "Show in Results", "Mostrar en los resultados", "الإظهار في النتائج"))
        }
        fxSection
        Section {
            ForEach(SpotKind.contentKinds, id: \.self) { contentRow($0) }
        } header: {
            Text(L("App 里的内容", "Inside Apps", "Dentro de las apps", "داخل التطبيقات"))
        } footer: {
            Text(L("只在本机读取，不会传出去", "Read on this Mac only; nothing is sent anywhere", "Solo se lee en este Mac; no se envía nada", "يُقرأ على هذا الجهاز فقط ولا يُرسل شيء"))
                .font(.footnote).foregroundStyle(.secondary)
        }
        Section {
            ForEach(SpotKind.fileKinds, id: \.self) { row($0) }
        } header: {
            Text(L("文件", "Files", "Archivos", "الملفات"))
        }
        Section {
            VStack(spacing: 0) {
                if keys.isEmpty {
                    Text(L("没有。点 ＋ 添加，或在启动台的图标上右键选「搜索时不显示」", "None. Click + to add, or right-click an app icon in Launchpad and choose “Hide from Search”", "Ninguna. Haz clic en + para añadir o haz clic derecho en el icono de una app en Launchpad y elige “Ocultar en la búsqueda”", "لا شيء. انقر + للإضافة، أو انقر بزر الماوس الأيمن على أيقونة تطبيق في Launchpad واختر «إخفاء من البحث»"))
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                } else {
                    MaybeScroll(rows: keys.count) {
                        VStack(spacing: 0) {
                            ForEach(keys, id: \.self) { key in
                                let d = HiddenApps.describe(key)
                                HStack(spacing: 8) {
                                    Image(nsImage: d.icon).resizable().frame(width: 20, height: 20)
                                    Text(d.name)
                                    Spacer()
                                }
                                .padding(.horizontal, 6)
                                .frame(height: 30)
                                .background(RoundedRectangle(cornerRadius: 6).fill(picked.contains(key) ? Color.accentColor.opacity(0.25) : .clear))
                                .contentShape(Rectangle())
                                .textSelection(.disabled)   // 点一下选中这一行：字不做成可选中的（可选中的字会接走这一下）
                                .onTapGesture { click(key, in: keys, .apps) }
                            }
                        }
                    }
                }
                Divider().padding(.vertical, 4)
                HStack(spacing: 2) {
                    Button { HiddenApps.pick() } label: { Image(systemName: "plus").frame(width: 22, height: 18) }
                        .help(L("添加 App（可以一次选好几个）", "Add apps (you can pick several)", "Añadir apps (puedes elegir varias)", "إضافة تطبيقات (يمكنك اختيار عدة تطبيقات)"))
                    Button {
                        HiddenApps.remove(picked)
                        picked = []
                    } label: { Image(systemName: "minus").frame(width: 22, height: 18) }
                        .disabled(picked.isEmpty)
                        .help(L("移除选中的（可以多选）", "Remove the selected apps", "Quitar las apps seleccionadas", "إزالة التطبيقات المحددة"))
                    Spacer()
                    if !picked.isEmpty {
                        Text(L("已选 \(picked.count) 个", "\(picked.count) selected", "\(picked.count) seleccionadas", "تم تحديد \(picked.count)")).font(.footnote).foregroundStyle(.secondary)
                    }
                    // ⌘A 全选（和访达一样），全选后按删除键一次删光；管最后点过的那个列表，在输入框里打字时不管
                    Button(L("全选", "Select All", "Seleccionar todo", "تحديد الكل")) { selectAll() }
                        .keyboardShortcut("a", modifiers: .command)
                        .disabled(nav.pane != .search || typingExt || (lastList == .apps ? keys.isEmpty : settings.data.searchHiddenExts.isEmpty))
                        .opacity(0).frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                    Button(L("移除", "Remove", "Quitar", "إزالة")) { removePicked() }
                        .keyboardShortcut(.delete, modifiers: [])
                        .disabled(nav.pane != .search || typingExt || (lastList == .apps ? picked.isEmpty : pickedExts.isEmpty))
                        .opacity(0).frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text(L("搜索时不显示这些 App", "Never Show These Apps in Search", "No mostrar nunca estas apps en la búsqueda", "عدم إظهار هذه التطبيقات في البحث أبدًا"))
        }
        extSection
    }

    /// 货币换算：本币、常用货币各一个菜单。常见的排前面，别的收在「其他货币」里；常用货币点一下选上、再点一下去掉
    private var fxSection: some View {
        let home = Fx.home, favs = Fx.favs
        return Section {
            LabeledContent {
                Menu(Fx.label(home)) { fxItems(marked: [home], hidden: [], full: false) { setFxHome($0) } }
                    .fixedSize()
            } label: {
                Label(L("本币", "Home Currency", "Moneda local", "العملة المحلية"), systemImage: "house")
            }
            .help(L("搜索里打 100usd、$100、100美元，换成它是多少", "Type 100usd, $100 or 100 euros in search to see the amount in this currency", "Escribe 100usd, $100 o 100 euros en la búsqueda para ver cuánto es en esta moneda", "اكتب \u{2066}100usd\u{2069} أو \u{2066}$100\u{2069} في البحث لترى المبلغ بهذه العملة"))
            LabeledContent {
                Menu(favs.isEmpty ? L("无", "None", "Ninguna", "لا شيء") : favs.map(Fx.short).joined(separator: L("、", ", "))) {
                    fxItems(marked: favs, hidden: [home], full: favs.count >= Fx.maxFavs) { toggleFxFav($0) }
                }
                .fixedSize()
            } label: {
                Label(L("常用货币", "Favorite Currencies", "Monedas favoritas", "العملات المفضلة"), systemImage: "star")
            }
            .help(L("搜索里光打一个数（比如 100），在 App 下面列出换成这几种是多少。最多 \(Fx.maxFavs) 种；一种都不选就不列",
                    "Type just a number, like 100, in search to see it in these currencies, listed below apps. Up to \(Fx.maxFavs); choose none to turn this off",
                    "Escribe solo un número, como 100, en la búsqueda para verlo en estas monedas, debajo de las apps. Hasta \(Fx.maxFavs); si no eliges ninguna, no se muestra",
                    "اكتب رقمًا فقط مثل 100 في البحث لتراه بهذه العملات أسفل التطبيقات. حتى \(Fx.maxFavs) عملات؛ وإذا لم تختر أيًّا منها فلن تظهر"))
        } header: {
            Text(L("货币换算", "Currency Conversion", "Conversión de divisas", "تحويل العملات"))
        }
        .disabled(!SpotKind.calc.isOn)   // 跟着上面「计算器」的开关
    }

    /// 菜单里的货币：选着的在最前面，接着是常见的，别的按名字排在「其他货币」里。full = 已经选满，没选上的点不了
    @ViewBuilder
    private func fxItems(marked: [String], hidden: [String], full: Bool, _ pick: @escaping (String) -> Void) -> some View {
        let top = (marked + Fx.common.filter { !marked.contains($0) }).filter { !hidden.contains($0) }
        ForEach(top, id: \.self) { c in
            Toggle(Fx.label(c), isOn: Binding(get: { marked.contains(c) }, set: { _ in pick(c) }))
                .disabled(full && !marked.contains(c))
        }
        Divider()
        Menu(L("其他货币", "Other Currencies", "Otras monedas", "عملات أخرى")) {
            ForEach(Self.fxByName.filter { !top.contains($0) && !hidden.contains($0) }, id: \.self) { c in
                Button(Fx.label(c)) { pick(c) }
            }
        }
        .disabled(full)
    }
    private static let fxByName = Fx.codes.sorted { Fx.label($0).localizedStandardCompare(Fx.label($1)) == .orderedAscending }

    /// 换本币。新本币原来在常用货币里：让原来的本币顶它的位置（还是那几种货币）
    private func setFxHome(_ c: String) {
        let old = Fx.home
        guard c != old else { return }
        var favs = Fx.favs
        var d = settings.data
        if let i = favs.firstIndex(of: c) { favs[i] = old; d.fxFavs = favs }
        d.fxHome = c
        settings.data = d
    }

    private func toggleFxFav(_ c: String) {
        var favs = Fx.favs
        if let i = favs.firstIndex(of: c) { favs.remove(at: i) } else if favs.count < Fx.maxFavs { favs.append(c) } else { return }
        settings.data.fxFavs = favs
    }

    /// 搜索时不显示的文件后缀：输入框里打 py（可以一次打几个），回车或点 ＋ 加进去；点选（⌘ 多选、⇧ 连选、⌘A 全选）再点 － 或按删除键移除
    private var extSection: some View {
        let exts = settings.data.searchHiddenExts
        return Section {
            VStack(spacing: 0) {
                if exts.isEmpty {
                    Text(L("没有。也可以在搜索结果的文件上右键，选「搜索时不显示 .py 文件」", "None. You can also right-click a file in search results and choose “Hide .py Files from Search”", "Ninguna. También puedes hacer clic derecho en un archivo de los resultados y elegir “Ocultar archivos .py en la búsqueda”", "لا شيء. يمكنك أيضًا النقر بزر الماوس الأيمن على ملف في النتائج واختيار «إخفاء ملفات ‎.py من البحث»"))
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                } else {
                    MaybeScroll(rows: exts.count) {
                        VStack(spacing: 0) {
                            ForEach(exts, id: \.self) { e in
                                HStack(spacing: 8) {
                                    Image(nsImage: HiddenExts.icon(e)).resizable().frame(width: 20, height: 20)
                                    Text("." + e)
                                    Spacer()
                                }
                                .padding(.horizontal, 6)
                                .frame(height: 30)
                                .background(RoundedRectangle(cornerRadius: 6).fill(pickedExts.contains(e) ? Color.accentColor.opacity(0.25) : .clear))
                                .contentShape(Rectangle())
                                .textSelection(.disabled)   // 点一下选中这一行：字不做成可选中的（可选中的字会接走这一下）
                                .onTapGesture { click(e, in: exts, .exts) }
                            }
                        }
                    }
                }
                Divider().padding(.vertical, 4)
                HStack(spacing: 6) {
                    Button { addExts() } label: { Image(systemName: "plus").frame(width: 22, height: 18) }
                        .disabled(HiddenExts.parse(newExt).isEmpty)
                        .help(L("加进名单", "Add to the list", "Añadir a la lista", "إضافة إلى القائمة"))
                    Button {
                        HiddenExts.remove(pickedExts)
                        pickedExts = []
                    } label: { Image(systemName: "minus").frame(width: 22, height: 18) }
                        .disabled(pickedExts.isEmpty)
                        .help(L("移除选中的（可以多选）", "Remove the selected ones", "Quitar las seleccionadas", "إزالة المحدد"))
                    // 提示字放在框里（表单里的输入框默认把标题放在左边）
                    TextField("", text: $newExt, prompt: Text(L("输入后缀，比如 py txt，回车加入", "Type extensions, like py txt, then Return", "Escribe extensiones, como py txt, y pulsa Retorno", "اكتب امتدادات مثل py txt ثم اضغط رجوع")))
                        .labelsHidden()
                        .focused($typingExt)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .onSubmit { addExts() }
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text(L("搜索时不显示这些类型的文件", "Never Show These File Types in Search", "No mostrar nunca estos tipos de archivo en la búsqueda", "عدم إظهار أنواع الملفات هذه في البحث أبدًا"))
        }
    }

    private func addExts() {
        let list = HiddenExts.parse(newExt)
        guard !list.isEmpty else { return }
        HiddenExts.add(list)
        newExt = ""
    }
}
