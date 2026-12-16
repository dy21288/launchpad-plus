// 问 AI：截图后点「问 ✦ AI」把画好的图带进来问，或在搜索框里打字直接问（小窗口里还能 ⌘V 贴图、拖文件进来一起问），
// 发给自己填的 AI 接口，答案显示在小窗口里；最多同时开 2 个。设置里也能选交给本机装的 AI App（AskApp）。这个文件里还有截图用的框选（AreaPicker）
import AppKit
import SwiftUI
import Carbon
import ScreenCaptureKit
import CoreImage
import ImageIO
import PDFKit
import IOKit
import UniformTypeIdentifiers

// MARK: - 接口的设置（单独一个文件，只有自己能读；不进排列和设置的备份）

/// API 小窗用哪家（2026-12-16 加的）：选了 Claude、ChatGPT、Gemini，地址和推荐的模型自己带上，一般只要贴密钥；其他的自己填地址
enum AskService: String, CaseIterable, Identifiable {
    case claude, openai, gemini, custom
    var id: String { rawValue }
    var name: String {
        switch self {
        case .claude: return "Claude"
        case .openai: return "ChatGPT"
        case .gemini: return "Gemini"
        case .custom: return L("其他", "Other", "Otro", "أخرى")
        }
    }
    /// 接口地址（其他 = 自己填）
    var url: String? {
        switch self {
        case .claude: return "https://api.anthropic.com"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .custom: return nil
        }
    }
    /// 模型不填就用这个（都能看图）。各家常换新模型：Gemini 用官方一直指向最新 Flash 的别名，另两家用 2026-12 的旗舰，过时了改这里
    var model: String {
        switch self {
        case .claude: return "claude-opus-5-5"
        case .openai: return "gpt-6.3-astra"
        case .gemini: return "gemini-flash-latest"
        case .custom: return ""
        }
    }
    /// 去哪申请密钥
    var keyPage: URL? {
        switch self {
        case .claude: return URL(string: "https://platform.claude.com/settings/keys")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .custom: return nil
        }
    }
    /// 以前的设置没记服务：按填的地址认（没填过的新用户 = Claude）
    static func guess(_ url: String) -> AskService {
        let u = url.trimmingCharacters(in: .whitespaces).lowercased()
        if u.isEmpty || u.contains("anthropic") { return .claude }
        if u.contains("api.openai.com") { return .openai }
        if u.contains("generativelanguage.googleapis.com") { return .gemini }
        return .custom
    }
}

struct AskConfig: Codable, Equatable {
    var service = AskService.claude.rawValue   // 用哪家（AskService）；存成字，认不出来的当「其他」
    var baseURL = ""             // 接口地址：只有「其他」用（自己填）
    var apiKey = ""              // 现在这家的密钥
    var login = false            // Claude 用 ant 登录代替密钥（登录一次，之后自己续期）
    var model = ""               // 模型名：不填用这家推荐的
    var keys: [String: String] = [:]     // 换到别家时，原来那家的密钥、模型先记着，换回来还在
    var models: [String: String] = [:]

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = AskConfig()
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? def.baseURL
        service = try c.decodeIfPresent(String.self, forKey: .service) ?? AskService.guess(baseURL).rawValue
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? def.apiKey
        login = try c.decodeIfPresent(Bool.self, forKey: .login) ?? def.login
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? def.model
        keys = (try? c.decodeIfPresent([String: String].self, forKey: .keys)) ?? [:]
        models = (try? c.decodeIfPresent([String: String].self, forKey: .models)) ?? [:]
    }

    var kind: AskService { AskService(rawValue: service) ?? .custom }
    /// 换一家：这家的密钥、模型记下来，那家以前记着的拿回来
    mutating func switchTo(_ s: AskService) {
        guard s != kind else { return }
        keys[service] = apiKey
        models[service] = model
        service = s.rawValue
        apiKey = keys[service] ?? ""
        model = models[service] ?? ""
        if s == .custom, AskService.allCases.contains(where: { $0.url != nil && baseURL.lowercased().hasPrefix($0.url!.lowercased()) }) { baseURL = "" }
    }
    /// 真正发到哪
    var url: String { kind.url ?? baseURL.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Claude（或用 Claude 登录）按 Claude 的写法发，其他都按 OpenAI 兼容的写法发（ChatGPT、Gemini、DeepSeek 等都支持）
    /// 服务选的是 Claude、选了 Claude 登录、这台电脑也装了 ant 才算用登录；没装 ant 就照常用密钥
    var useLogin: Bool { login && kind == .claude && ClaudeLogin.antPath != nil }
    var isClaude: Bool { useLogin || kind == .claude || (kind == .custom && baseURL.lowercased().contains("anthropic")) }
    var useModel: String { let m = model.trimmingCharacters(in: .whitespaces); return m.isEmpty ? kind.model : m }
    /// 能问了：用 Claude 登录的有模型就行（登没登录问的时候再说）；其他要地址、密钥、模型都有（三家自带的地址和模型不用填）
    var ready: Bool {
        if useLogin { return !useModel.isEmpty }
        return !url.isEmpty && !apiKey.trimmingCharacters(in: .whitespaces).isEmpty && !useModel.isEmpty
    }
}

// MARK: - Claude 登录（不用密钥）

/// 借 Anthropic 的命令行工具 ant 登录：浏览器里选好组织、工作区点一次授权，之后令牌由 ant 自己续期。
/// 用单独的一份登录（launchpad-plus），不动 ant 平时默认用的那份
enum ClaudeLogin {
    static let profile = "launchpad-plus"
    struct Info { let token: String; let expires: Date; let org: String; let workspace: String }

    private static let queue = DispatchQueue(label: "claude-login")   // 一次只跑一个 ant，免得两边同时续期把令牌换乱
    private static var cached: Info?

    /// ant 装在哪（从访达打开的 App 拿不到终端的 PATH，挨个找常见位置）
    static var antPath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin/ant", "/usr/local/bin/ant", home + "/.local/bin/ant", home + "/go/bin/ant"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var noAnt: String { L("这台电脑没装 ant：在终端运行 brew install anthropics/tap/ant", "The ant tool isn’t installed. In Terminal, run: brew install anthropics/tap/ant", "La herramienta ant no está instalada. En Terminal, ejecuta: brew install anthropics/tap/ant", "أداة ant غير مثبتة. في الطرفية شغّل: brew install anthropics/tap/ant") }
    static var notIn: String { L("还没登录 Claude", "Not signed in to Claude", "No has iniciado sesión en Claude", "لم تسجّل الدخول إلى Claude") }
    static var expired: String { L("Claude 登录过期了：到 设置 →「问 AI」点「重新登录」", "Your Claude sign-in has expired. In Settings → Ask AI, click Sign In Again", "Tu sesión de Claude ha caducado. En Ajustes → Preguntar a la IA, haz clic en Volver a iniciar sesión", "انتهت صلاحية تسجيل الدخول إلى Claude. في الإعدادات ← اسأل الذكاء الاصطناعي انقر إعادة تسجيل الدخول") }

    /// 拿能用的令牌：手上的还有 1 分钟以上就直接用，快到期了让 ant 续一下。回调在后台线程
    static func token(done: @escaping (Result<Info, AskAPI.Failure>) -> Void) {
        queue.async {
            if let c = cached, c.expires.timeIntervalSinceNow > 60 { return done(.success(c)) }
            let r = fetch()
            cached = try? r.get()
            done(r)
        }
    }

    /// 接口说令牌不认了（被收回、登录失效）：扔掉手上的，下次重新找 ant 要
    static func forget() { queue.async { cached = nil } }

    /// 登录：打开浏览器等授权（最多 5 分钟）。回调在主线程，带上登录后的状态
    static func signIn(done: @escaping (Result<Info, AskAPI.Failure>) -> Void) {
        queue.async {
            cached = nil
            var r: Result<Info, AskAPI.Failure>
            if let ant = antPath {
                // ant 登录成功会把这份设成电脑默认的登录：记下原来默认的，登完换回去
                let active = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/anthropic/active_config")
                let before = ((try? String(contentsOf: active, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                _ = run(ant, ["--profile", profile, "auth", "login"])
                if !before.isEmpty, before != profile { _ = run(ant, ["profile", "activate", before]) }
                r = fetch()
            } else {
                r = .failure(.init(text: noAnt))
            }
            cached = try? r.get()
            DispatchQueue.main.async { done(r) }
        }
    }

    /// 让 ant 给出这份登录的令牌（快到期会先续期；续不上它照样给旧的，所以自己再看一眼到期时间）
    private static func fetch() -> Result<Info, AskAPI.Failure> {
        guard let ant = antPath else { return .failure(.init(text: noAnt)) }
        let out = run(ant, ["--profile", profile, "auth", "print-credentials"])
        guard let obj = (try? JSONSerialization.jsonObject(with: out)) as? [String: Any],
              let tok = obj["access_token"] as? String, !tok.isEmpty else { return .failure(.init(text: notIn)) }
        let exp = Date(timeIntervalSince1970: (obj["expires_at"] as? NSNumber)?.doubleValue ?? 0)
        guard exp.timeIntervalSinceNow > 30 else { return .failure(.init(text: expired)) }
        return .success(Info(token: tok, expires: exp, org: obj["organization_name"] as? String ?? "",
                             workspace: obj["workspace_name"] as? String ?? ""))
    }

    /// 跑一下 ant，拿回它的输出
    private static func run(_ path: String, _ args: [String]) -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        for k in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_PROFILE"] { env[k] = nil }   // 这些会盖过登录，不让它们掺和
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return Data() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data
    }
}

final class AskStore: ObservableObject {
    static let shared = AskStore()
    static var url: URL { Store.dir.appendingPathComponent(".askai.json") }

    @Published var config: AskConfig {
        didSet { if config != oldValue { save() } }
    }

    init() {
        if let d = try? Data(contentsOf: Self.url), let v = try? JSONDecoder().decode(AskConfig.self, from: d) {
            config = v
        } else {
            config = AskConfig()
        }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(config) else { return }
        try? FileManager.default.createDirectory(at: Store.dir, withIntermediateDirectories: true)
        try? d.write(to: Self.url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.url.path)
    }
}

// MARK: - 问接口

/// 一起问的一张图（截图、⌘V 贴进来的图）：发出去的数据已经缩好
struct AskImage: Identifiable {
    let id = UUID()
    let image: NSImage
    let data: Data
    let mediaType: String

    /// 太大就缩小（最长边 2576），照片的方向摆正；PNG、JPEG 原样发，其他格式（TIFF、HEIC……）转成 PNG，超过 3.5MB 改存 JPEG
    static func make(_ raw: Data) -> AskImage? {
        guard let src = CGImageSourceCreateWithData(raw as CFData, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let turned = (props[kCGImagePropertyOrientation] as? Int ?? 1) != 1
        let type = CGImageSourceGetType(src) as String? ?? ""
        let edge = 2576, maxBytes = 3_500_000
        let keep: String? = type == UTType.png.identifier ? "image/png" : type == UTType.jpeg.identifier ? "image/jpeg" : nil
        if let keep, !turned, w > 0, max(w, h) <= edge, raw.count <= maxBytes, let img = NSImage(data: raw) {
            return AskImage(image: img, data: raw, mediaType: keep)
        }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(w, h) > 0 ? min(edge, max(w, h)) : edge]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        if let png = rep.representation(using: .png, properties: [:]), png.count <= maxBytes { return AskImage(image: img, data: png, mediaType: "image/png") }
        if let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) { return AskImage(image: img, data: jpg, mediaType: "image/jpeg") }
        return nil
    }

    /// 剪贴板里的图：访达里拷的图片文件，或者图片本身（截图到剪贴板、网页 / Telegram 里拷的图）。nil = 剪贴板里没有图
    static func fromPasteboard(_ pb: NSPasteboard = .general) -> [AskImage]? {
        var found = false
        var out: [AskImage] = []
        for item in pb.pasteboardItems ?? [] {
            if let s = item.string(forType: .fileURL), let u = URL(string: s) {
                // 拷的是文件：只看文件本身（访达还会附上文件图标，那个不算）
                guard UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) == true else { continue }
                found = true
                let size = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if size <= 100_000_000, let d = try? Data(contentsOf: u), let a = make(d) { out.append(a) }
            } else if let t = item.types.first(where: { UTType($0.rawValue)?.conforms(to: .image) == true }) {
                found = true
                if let d = item.data(forType: t), let a = make(d) { out.append(a) }
            }
        }
        return found ? out : nil
    }
}

// MARK: - 一起问的文件（图片以外的：文字、代码、PDF、Word 这类文档）

/// 一起问的一个文件：文字、代码、网页源码、CSV 这类原样发；PDF、Word、RTF 取出里面的文字发（Claude 的接口直接看 PDF 原件）。
/// 加了密码的、读不出文字的文件不收
struct AskFile: Identifiable {
    let id = UUID()
    let name: String
    let text: String      // 发给 AI 的文字
    let pdf: Data?        // PDF 原件
    let pages: Int        // PDF 有几页（不是 PDF 为 0）
    let cut: Bool         // 太长，只发了前面 maxChars 个字
    let icon: NSImage

    static let maxChars = 200_000
    static let maxFiles = 10

    enum Loaded { case image(AskImage), file(AskFile) }

    /// 文件名下面那行小字：几页 / 多少字
    var detail: String {
        if pdf != nil { return L("\(pages) 页", "\(pages) pages", "\(pages) páginas", "\(pages) صفحات") }
        let n = NumberFormatter.localizedString(from: NSNumber(value: text.count), number: .decimal)
        return cut ? L("太长，只发前 \(n) 字", "Too long: first \(n) characters", "Muy largo: primeros \(n) caracteres", "طويل جدًا: أول \(n) حرف")
                   : L("\(n) 字", "\(n) characters", "\(n) caracteres", "\(n) حرف")
    }

    /// 发给 AI 的写法：标上文件名包起来
    var block: String {
        var s = "<file name=\"\(name)\">\n\(text)\n</file>"
        if cut {
            s += "\n" + L("（文件太长，只发了前 \(Self.maxChars) 个字）", "(The file is too long; only the first \(Self.maxChars) characters were sent.)",
                          "(El archivo es demasiado largo; solo se enviaron los primeros \(Self.maxChars) caracteres.)", "(الملف طويل جدًا؛ أُرسل أول \(Self.maxChars) حرف فقط.)")
        }
        return s
    }

    /// PDF 读不出文字（扫描件）：前几页画成图（不是 Claude 的接口时用）
    func pageImages(max n: Int = 8) -> [AskImage] {
        guard let pdf, let doc = PDFDocument(data: pdf) else { return [] }
        return (0..<min(n, doc.pageCount)).compactMap { i in
            guard let page = doc.page(at: i) else { return nil }
            let box = page.bounds(for: .mediaBox)
            let k = 1600 / max(1, max(box.width, box.height))
            let img = page.thumbnail(of: NSSize(width: box.width * k, height: box.height * k), for: .mediaBox)
            return img.tiffRepresentation.flatMap { AskImage.make($0) }
        }
    }

    /// Word、RTF、OpenDocument 文档：用系统自带的读法取出文字（RTFD 是个文件夹，也在这里读）
    private static let docTypes: [UTType] = [.rtf, .rtfd, .flatRTFD] +
        ["org.openxmlformats.wordprocessingml.document", "com.microsoft.word.doc", "com.microsoft.word.wordml", "org.oasis-open.opendocument.text"].compactMap { UTType($0) }

    private static func fail(_ zh: String, _ en: String, _ es: String, _ ar: String) -> Result<Loaded, AskAPI.Failure> {
        .failure(.init(text: L(zh, en, es, ar)))
    }

    /// 读一个文件（在后台线程上调）：图片按图发，文字、代码、PDF、Word 这类取出文字；读不了的说清楚为什么
    static func load(_ ref: URL) -> Result<Loaded, AskAPI.Failure> {
        let url = (ref as NSURL).filePathURL ?? ref   // 访达拷的是「file:///.file/id=…」这种引用：换成真正的路径，才有文件名
        let name = url.lastPathComponent
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey])
        let type = v?.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        if docTypes.contains(where: { type.conforms(to: $0) }) {
            guard let s = try? NSAttributedString(url: url, options: [:], documentAttributes: nil).string else {
                return fail("这份文档打不开（可能加了密码）：\(name)", "Couldn’t open this document (it may be password-protected): \(name)",
                            "No se pudo abrir este documento (puede tener contraseña): \(name)", "تعذّر فتح هذا المستند (قد يكون محميًا بكلمة سر): \(name)")
            }
            return text(s, name: name, icon: icon)
        }
        if v?.isDirectory == true {
            return fail("文件夹不能直接发：\(name)", "Folders can’t be sent: \(name)", "No se pueden enviar carpetas: \(name)", "لا يمكن إرسال المجلدات: \(name)")
        }
        if (v?.fileSize ?? 0) > 100_000_000 {
            return fail("文件太大（超过 100MB）：\(name)", "File is too large (over 100 MB): \(name)", "Archivo demasiado grande (más de 100 MB): \(name)", "الملف كبير جدًا (أكثر من 100 م.ب): \(name)")
        }
        guard let data = try? Data(contentsOf: url) else {
            return fail("读不了这个文件：\(name)", "Couldn’t read this file: \(name)", "No se pudo leer este archivo: \(name)", "تعذّرت قراءة هذا الملف: \(name)")
        }
        if type.conforms(to: .pdf) {
            guard let doc = PDFDocument(data: data) else {
                return fail("这份 PDF 打不开：\(name)", "Couldn’t open this PDF: \(name)", "No se pudo abrir este PDF: \(name)", "تعذّر فتح ملف PDF هذا: \(name)")
            }
            if doc.isLocked {
                return fail("加了密码的 PDF 读不了：\(name)", "Password-protected PDFs can’t be read: \(name)", "Los PDF con contraseña no se pueden leer: \(name)", "لا يمكن قراءة ملفات PDF المحمية بكلمة سر: \(name)")
            }
            let s = doc.string ?? ""
            let keep = data.count <= 30_000_000 ? data : nil   // Claude 的接口一次最多收 32MB
            if s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && keep == nil {
                return fail("这份 PDF 读不出文字：\(name)", "No text could be read from this PDF: \(name)", "No se pudo leer texto de este PDF: \(name)", "تعذّرت قراءة نص من ملف PDF هذا: \(name)")
            }
            return .success(.file(AskFile(name: name, text: String(s.prefix(maxChars)), pdf: keep, pages: doc.pageCount, cut: s.count > maxChars, icon: icon)))
        }
        if type.conforms(to: .image), let a = AskImage.make(data) { return .success(.image(a)) }
        if let s = decode(data) { return text(s, name: name, icon: icon) }   // SVG 这类读不成图的，是文字也行
        if type.conforms(to: .image) {
            return fail("这张图读不出来：\(name)", "Couldn’t read this image: \(name)", "No se pudo leer esta imagen: \(name)", "تعذّرت قراءة هذه الصورة: \(name)")
        }
        return fail("这种文件读不了：\(name)（能发图片、文字、代码、PDF、Word 这类）", "This kind of file can’t be read: \(name) (images, text, code, PDF and Word files work)",
                    "Este tipo de archivo no se puede leer: \(name) (sirven imágenes, texto, código, PDF y Word)", "لا يمكن قراءة هذا النوع من الملفات: \(name) (تعمل الصور والنصوص والأكواد وملفات PDF و Word)")
    }

    private static func text(_ s: String, name: String, icon: NSImage) -> Result<Loaded, AskAPI.Failure> {
        if s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return fail("文件是空的：\(name)", "The file is empty: \(name)", "El archivo está vacío: \(name)", "الملف فارغ: \(name)")
        }
        return .success(.file(AskFile(name: name, text: String(s.prefix(maxChars)), pdf: nil, pages: 0, cut: s.count > maxChars, icon: icon)))
    }

    /// 文字文件：UTF-8、带 BOM 的 UTF-16、中文常见的 GB18030（GBK）都认；有 0 字节、控制字符多的当成二进制，不收
    private static func decode(_ d: Data) -> String? {
        var s: String?
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) {
            s = String(data: d, encoding: .utf16)
        } else if !d.prefix(8192).contains(0) {
            let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: gb)
        }
        guard let s else { return nil }
        let head = s.unicodeScalars.prefix(4000)
        let odd = head.filter { $0.value < 32 && ![9, 10, 12, 13].contains($0.value) }.count
        return odd * 100 > max(1, head.count) ? nil : s
    }
}

// MARK: - AI 写出来的文件（可以存下来）

struct AskOutFile: Identifiable {
    let id = UUID()
    let name: String
    let content: String
    var lines: Int { content.split(separator: "\n", omittingEmptySubsequences: false).count }
    var icon: NSImage { NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .plainText) }

    /// 存进「下载」文件夹（同名的不覆盖，后面加 2、3……）
    func saveToDownloads() throws -> URL {
        let dir = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = dir.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// 拖到访达、桌面：先在临时文件夹里写好，拖过去的是这份
    func dragItem() -> NSItemProvider {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("askai-" + id.uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try? content.write(to: url, atomically: true, encoding: .utf8)
        return NSItemProvider(contentsOf: url) ?? NSItemProvider()
    }
}

/// 拆开 AI 的答案：「<<<FILE 文件名」到「>>>FILE」之间是一个文件；没按规矩、用 ``` 包着的代码也当成文件（按语言起名）。
/// 剩下的是说明文字
enum AskReply {
    private static let fileRE = try! NSRegularExpression(pattern: #"^[ \t]*<<<FILE[ \t:：]*([^\n]*)\n([\s\S]*?)(?:^[ \t]*>>>FILE[ \t]*$|\z)"#, options: [.anchorsMatchLines])
    private static let fenceRE = try! NSRegularExpression(pattern: #"^[ \t]*```[ \t]*([A-Za-z0-9_+#.-]*)[^\n]*\n([\s\S]*?)(?:^[ \t]*```[ \t]*$|\z)"#, options: [.anchorsMatchLines])
    private static let exts: [String: String] = [
        "python": "py", "py": "py", "python3": "py", "swift": "swift", "javascript": "js", "js": "js", "typescript": "ts", "ts": "ts",
        "json": "json", "html": "html", "css": "css", "bash": "sh", "sh": "sh", "shell": "sh", "zsh": "sh", "sql": "sql",
        "yaml": "yaml", "yml": "yaml", "xml": "xml", "csv": "csv", "markdown": "md", "md": "md", "java": "java", "c": "c",
        "cpp": "cpp", "c++": "cpp", "go": "go", "rust": "rs", "rs": "rs", "ruby": "rb", "rb": "rb", "php": "php",
        "kotlin": "kt", "kt": "kt", "applescript": "applescript", "powershell": "ps1", "ini": "ini", "toml": "toml"]

    static func parse(_ raw: String) -> (text: String, files: [AskOutFile]) {
        var text = raw
        var files: [AskOutFile] = []
        var code = 0
        for (re, fenced) in [(fileRE, false), (fenceRE, true)] {
            let ns = text as NSString
            let ms = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            guard !ms.isEmpty else { continue }
            for m in ms {
                let head = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                var body = ns.substring(with: m.range(at: 2))
                if body.hasSuffix("\n") { body.removeLast() }
                var name: String
                if fenced {
                    code += 1
                    name = L("代码", "Code", "Código", "كود") + " \(code)." + (exts[head.lowercased()] ?? "txt")
                } else {
                    name = head.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`「」 "))
                        .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                    if name.isEmpty || name.hasPrefix(".") { name = L("文件", "File", "Archivo", "ملف") + " \(files.count + 1).txt" }
                }
                files.append(AskOutFile(name: name, content: body))
            }
            for m in ms.reversed() { text = (text as NSString).replacingCharacters(in: m.range, with: "") }
        }
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, files)
    }
}

enum AskAPI {
    struct Failure: Error { let text: String }
    typealias Turn = (mine: Bool, text: String, images: [AskImage], files: [AskFile])

    /// 现在几点：AI 自己不知道今天是哪天，问天气、新闻时会说错日子
    private static var now: String {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .short
        return f.string(from: Date())
    }

    private static var system: String {
        L("现在是 \(now)。用户在电脑上提问，可能附上截图或图片：有图就认真看清图里的内容再回答。用中文回答，先说结论，再说理由或步骤。回答会按纯文本显示：不要用 Markdown 符号（不要 #、**、表格、代码块围栏），分点就用「1.」「2.」或「-」。用户发来的文件包在 <file name=\"…\"> 和 </file> 里。用户要你写出文件（脚本、代码、网页、文档、CSV 表格等）时，每个文件完整写成一段：单独一行写「<<<FILE 文件名.扩展名」，接着是文件的全部内容（原样，不加围栏），最后单独一行写「>>>FILE」；用户能直接把它存下来。同一份内容不要在文件外面再写一遍。",
          "It is now \(now). The user is asking from their computer and may attach screenshots or images; if there are any, read them carefully before answering. Lead with the conclusion, then the reasoning or steps. The answer is shown as plain text: no Markdown symbols (no #, **, tables or code fences); use \"1.\", \"2.\" or \"-\" for lists. Files the user sends are wrapped in <file name=\"…\"> and </file>. When the user asks you to write a file (a script, code, a web page, a document, a CSV table…), write each file whole as one block: a line with just \"<<<FILE filename.ext\", then the full file content exactly as it is (no fences), then a line with just \">>>FILE\"; the user can save it directly. Don't repeat the same content outside the file.",
          "Ahora es \(now). El usuario pregunta desde su ordenador y puede adjuntar capturas o imágenes; si las hay, léelas con atención antes de responder, en español. Empieza por la conclusión y luego explica. La respuesta se muestra como texto sin formato: no uses símbolos de Markdown (ni #, **, tablas ni bloques de código); para listas usa «1.», «2.» o «-». Los archivos que envía el usuario van entre <file name=\"…\"> y </file>. Cuando el usuario te pida escribir un archivo (un script, código, una página web, un documento, una tabla CSV…), escribe cada archivo completo en un bloque: una línea solo con «<<<FILE nombre.ext», luego todo el contenido tal cual (sin vallas) y una línea solo con «>>>FILE»; el usuario puede guardarlo directamente. No repitas ese contenido fuera del archivo.",
          "الوقت الآن \(now). يسأل المستخدم من حاسوبه وقد يرفق لقطات شاشة أو صورًا؛ إن وُجدت فاقرأها بعناية قبل الإجابة، وأجب بالعربية. ابدأ بالخلاصة ثم الشرح. تُعرض الإجابة كنص عادي: لا تستخدم رموز Markdown (لا # ولا ** ولا جداول ولا كتل كود)؛ للقوائم استخدم «1.» و«2.» أو «-». الملفات التي يرسلها المستخدم تكون بين <file name=\"…\"> و </file>. عندما يطلب المستخدم كتابة ملف (سكربت، كود، صفحة ويب، مستند، جدول CSV…) فاكتب كل ملف كاملًا في كتلة واحدة: سطر فيه فقط «<<<FILE اسم_الملف.الامتداد» ثم محتوى الملف كله كما هو (بلا أسوار) ثم سطر فيه فقط «>>>FILE»؛ ويستطيع المستخدم حفظه مباشرة. لا تكرر المحتوى نفسه خارج الملف.")
    }

    /// turns：一问一答轮流排，问的那句可以带几张图、几个文件。内容在后台拼（PDF 画图、转 base64 不卡界面），回调在主线程
    static func ask(_ cfg: AskConfig, turns: [Turn], done: @escaping (Result<String, Failure>) -> Void) {
        let back: (Result<String, Failure>) -> Void = { r in DispatchQueue.main.async { done(r) } }
        guard cfg.useLogin else {
            return DispatchQueue.global(qos: .userInitiated).async { send(cfg, turns: turns, token: nil, done: back) }
        }
        // 用 Claude 登录的：先找 ant 要一个能用的令牌
        ClaudeLogin.token { r in
            switch r {
            case .success(let info): send(cfg, turns: turns, token: info.token, done: back)
            case .failure(let f): back(.failure(f))
            }
        }
    }

    /// 问的那句的文字：先是一起发的文件（skip 里的不算），最后是问的话
    private static func words(_ t: Turn, skip: (AskFile) -> Bool = { _ in false }) -> String {
        (t.files.filter { !skip($0) }.map(\.block) + [t.text]).joined(separator: "\n\n")
    }

    /// token：Claude 登录拿到的令牌；nil = 用自己填的密钥
    private static func send(_ cfg: AskConfig, turns: [Turn], token: String?, done: @escaping (Result<String, Failure>) -> Void) {
        let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = token != nil ? "https://api.anthropic.com" : cfg.url
        while base.hasSuffix("/") { base.removeLast() }
        var req: URLRequest
        var body: [String: Any]
        if cfg.isClaude {
            if base.hasSuffix("/v1") { base.removeLast(3) }
            guard let u = URL(string: base + "/v1/messages") else { return done(.failure(Failure(text: badURL))) }
            req = URLRequest(url: u)
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            else { req.setValue(key, forHTTPHeaderField: "x-api-key") }
            let msgs: [[String: Any]] = turns.map { t in
                guard t.mine else { return ["role": "assistant", "content": t.text] }
                // PDF 原件直接给 Claude 看（图表、扫描件都看得到），不再另发取出的文字
                let docs = t.files.filter { $0.pdf != nil }
                guard !t.images.isEmpty || !docs.isEmpty else { return ["role": "user", "content": words(t)] }
                var parts: [[String: Any]] = t.images.map {
                    ["type": "image", "source": ["type": "base64", "media_type": $0.mediaType, "data": $0.data.base64EncodedString()]]
                }
                parts += docs.map {
                    ["type": "document", "title": $0.name, "source": ["type": "base64", "media_type": "application/pdf", "data": $0.pdf!.base64EncodedString()]]
                }
                let w = words(t) { $0.pdf != nil }
                if !w.isEmpty { parts.append(["type": "text", "text": w]) }   // 只发图没打字：不带空的文字（Claude 不收）
                return ["role": "user", "content": parts]
            }
            body = ["model": cfg.useModel, "max_tokens": 16000, "system": system, "messages": msgs]
            body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": 5]]   // 一直联网搜索（2026-12-12 我定的，不给开关）
        } else {
            if base.hasSuffix("/chat/completions") { base.removeLast("/chat/completions".count) }
            guard let u = URL(string: base + "/chat/completions") else { return done(.failure(Failure(text: badURL))) }
            req = URLRequest(url: u)
            req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            var msgs: [[String: Any]] = [["role": "system", "content": system]]
            for t in turns {
                guard t.mine else { msgs.append(["role": "assistant", "content": t.text]); continue }
                // 读不出文字的 PDF（扫描件）：前几页画成图发
                let scan: (AskFile) -> Bool = { $0.pdf != nil && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let imgs = t.images + t.files.filter(scan).flatMap { $0.pageImages() }
                guard !imgs.isEmpty else { msgs.append(["role": "user", "content": words(t)]); continue }   // 只有字：照最普通的写法发，不认图的模型也收
                var parts: [[String: Any]] = imgs.map {
                    ["type": "image_url", "image_url": ["url": "data:\($0.mediaType);base64,\($0.data.base64EncodedString())"]]
                }
                let w = words(t, skip: scan)
                if !w.isEmpty { parts.append(["type": "text", "text": w]) }
                msgs.append(["role": "user", "content": parts])
            }
            body = ["model": cfg.useModel, "messages": msgs]
        }
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        run(req, body, claude: cfg.isClaude, login: token != nil, left: 3, done: done)
    }
    /// 发出去等结果。联网搜索时间长了接口会先停一下（pause_turn）：把已有的内容原样带上接着要，最多接 3 次
    private static func run(_ req: URLRequest, _ body: [String: Any], claude: Bool, login: Bool, left: Int, done: @escaping (Result<String, Failure>) -> Void) {
        var r = req
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: r) { data, resp, err in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if claude, left > 0, err == nil, status == 200,
               let obj = data.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any],
               obj["stop_reason"] as? String == "pause_turn", let content = obj["content"], var msgs = body["messages"] as? [[String: Any]] {
                msgs.append(["role": "assistant", "content": content])
                var next = body
                next["messages"] = msgs
                return run(req, next, claude: claude, login: login, left: left - 1, done: done)
            }
            if login, status == 401 { ClaudeLogin.forget() }
            done(parse(claude: claude, login: login, data: data, status: status, err: err))
        }.resume()
    }

    private static var badURL: String { L("接口地址不对，到设置里检查一下", "The API address is not valid. Check it in Settings.", "La dirección de la API no es válida. Revísala en Ajustes.", "عنوان الواجهة غير صالح. تحقق منه في الإعدادات.") }

    private static func parse(claude: Bool, login: Bool, data: Data?, status: Int, err: Error?) -> Result<String, Failure> {
        if let err { return .failure(Failure(text: L("连不上接口：", "Can’t reach the API: ", "No se puede conectar con la API: ", "تعذّر الاتصال بالواجهة: ") + err.localizedDescription)) }
        let obj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        if status < 200 || status >= 300 {
            var why = ""
            if let e = obj?["error"] as? [String: Any] { why = e["message"] as? String ?? "" }
            else if let e = obj?["error"] as? String { why = e }
            if why.isEmpty, let data { why = String(String(decoding: data, as: UTF8.self).prefix(300)) }
            let head: String
            switch status {
            case 401 where login: head = ClaudeLogin.expired
            case 403 where login: head = L("这份 Claude 登录没有权限", "This Claude sign-in lacks permission", "Este inicio de sesión de Claude no tiene permiso", "تسجيل الدخول هذا إلى Claude بلا صلاحية")
            case 401, 403: head = L("密钥不对或没有权限", "The API key is wrong or lacks permission", "La clave de API es incorrecta o no tiene permiso", "مفتاح الواجهة غير صحيح أو بلا صلاحية")
            case 404: head = L("地址或模型名不对", "Wrong address or model name", "Dirección o nombre de modelo incorrectos", "العنوان أو اسم النموذج غير صحيح")
            case 429: head = L("问得太频繁或额度不够", "Too many requests, or out of quota", "Demasiadas solicitudes o sin cuota", "طلبات كثيرة جدًا أو لا يوجد رصيد")
            default: head = L("接口报错", "The API returned an error", "La API devolvió un error", "أعادت الواجهة خطأ")
            }
            return .failure(Failure(text: "\(head)（\(status)）\n\(why)"))
        }
        var text = ""
        if claude {
            for b in obj?["content"] as? [[String: Any]] ?? [] where b["type"] as? String == "text" {
                text += b["text"] as? String ?? ""   // 联网搜索时一段话会拆成好几块，直接接起来
            }
            if obj?["stop_reason"] as? String == "refusal", text.isEmpty {
                return .failure(Failure(text: L("AI 不肯回答这张图", "The AI declined to answer this one", "La IA no quiso responder a esto", "رفض الذكاء الاصطناعي الإجابة عن هذا")))
            }
        } else {
            let msg = ((obj?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"]
            if let s = msg as? String { text = s }
            else if let parts = msg as? [[String: Any]] { text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n") }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .failure(Failure(text: L("AI 没给出答案", "The AI returned no answer", "La IA no devolvió respuesta", "لم يُرجع الذكاء الاصطناعي إجابة"))) }
        return .success(text)
    }

}

// MARK: - 一次提问（来回几句，每句可以带几张图、几个文件）

final class AskSession: ObservableObject {
    struct Turn: Identifiable {
        let id = UUID()
        let mine: Bool
        let text: String            // 原话：AI 的答案连同里面的文件，接着问时原样发回去
        var images: [AskImage] = []
        var files: [AskFile] = []   // 自己发的文件
        let shown: String           // 显示出来的字：AI 的答案去掉文件以后
        let made: [AskOutFile]      // AI 写出来的文件

        init(mine: Bool, text: String, images: [AskImage] = [], files: [AskFile] = []) {
            self.mine = mine
            self.text = text
            self.images = images
            self.files = files
            if mine { shown = text; made = [] } else { (shown, made) = AskReply.parse(text) }
        }
    }
    static let maxImages = 10
    @Published var turns: [Turn] = []
    @Published var pending: [AskImage] = []   // 下一句一起问的图：框选的截图、⌘V 贴进来的
    @Published var files: [AskFile] = []      // 下一句一起问的文件：文字、代码、PDF、Word……
    @Published var input = ""
    @Published var busy = false
    @Published var loading = 0                // 正在读的文件个数
    @Published var error = ""
    @Published var note = ""      // 已拷贝、已存好、读不了的文件
    var onHeight: ((CGFloat) -> Void)?   // 内容多高：窗口跟着变
    private var alive = true

    init(images: [AskImage] = []) { pending = images }

    func close() { alive = false }

    /// ⌘V：访达里拷的文件（图片、文字、代码、PDF、Word）、图片本身都贴进来，和下一句一起问；都不是返回 false（照常粘贴文字）
    func paste() -> Bool {
        let pb = NSPasteboard.general
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { attach(urls); return true }
        guard let imgs = AskImage.fromPasteboard(pb) else { return false }
        error = ""
        if imgs.isEmpty {
            note = L("这张图读不出来", "Couldn’t read that image", "No se pudo leer esa imagen", "تعذّرت قراءة هذه الصورة")
            return true
        }
        add(imgs.map { .image($0) })
        return true
    }

    /// 拖进来的、贴进来的文件（一次几个都行）：在后台读好，排在下一句一起问
    func attach(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        error = ""
        loading += 1
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let rs = urls.map(AskFile.load)
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading -= 1
                self.add(rs.compactMap { try? $0.get() }, failed: rs.compactMap { r in if case .failure(let f) = r { return f.text }; return nil })
            }
        }
    }

    /// 排进下一句：图最多 10 张、文件最多 10 个；读不了的、多出来的在下面说一声
    func add(_ items: [AskFile.Loaded], failed: [String] = []) {
        var why = failed
        var over = false
        for it in items {
            switch it {
            case .image(let a):
                if pending.count < Self.maxImages { pending.append(a) } else { over = true }
            case .file(let f):
                if files.count < AskFile.maxFiles { files.append(f) } else { over = true }
            }
        }
        if over { why.append(L("一次最多 10 张图、10 个文件", "Up to 10 images and 10 files at a time", "Hasta 10 imágenes y 10 archivos a la vez", "حتى 10 صور و10 ملفات في المرة")) }
        note = why.joined(separator: "\n")
    }

    /// 从访达拖进来的文件、从网页 / 别的 App 拖进来的图
    func drop(_ providers: [NSItemProvider]) -> Bool {
        var took = false
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                took = true
                _ = p.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { self?.attach([url]) }
                }
            } else if let t = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) {
                took = true
                _ = p.loadDataRepresentation(forTypeIdentifier: t) { [weak self] d, _ in
                    guard let d, let a = AskImage.make(d) else { return }
                    DispatchQueue.main.async { self?.error = ""; self?.add([.image(a)]) }
                }
            }
        }
        return took
    }

    func remove(_ a: AskImage) { pending.removeAll { $0.id == a.id } }
    func remove(_ f: AskFile) { files.removeAll { $0.id == f.id } }

    func send() {
        guard !busy, loading == 0 else { return }
        let cfg = AskStore.shared.config
        var q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let imgs = pending, fs = files
        let typed = !q.isEmpty
        if !typed {
            guard !imgs.isEmpty || !fs.isEmpty else { return }   // 没写字也没有图、文件：不发；只有图、文件就只发它们，不替人加提问（2026-12-16 我定的）
        }
        input = ""
        error = ""
        note = ""
        pending = []
        files = []
        turns.append(Turn(mine: true, text: q, images: imgs, files: fs))
        busy = true
        AskAPI.ask(cfg, turns: turns.map { ($0.mine, $0.text, $0.images, $0.files) }) { [weak self] r in
            guard let self, self.alive else { return }
            self.busy = false
            switch r {
            case .success(let text):
                self.turns.append(Turn(mine: false, text: text))
            case .failure(let f):
                self.turns.removeLast()   // 没问成：字、图、文件都放回去，改改再发
                self.pending = imgs + self.pending
                self.files = fs + self.files
                self.input = typed ? q : ""
                self.error = f.text
            }
        }
    }

    func copyLast() {
        guard let t = turns.last(where: { !$0.mine }) else { return }
        copy(t.shown.isEmpty ? t.made.map(\.content).joined(separator: "\n\n") : t.shown)
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flash(L("已拷贝", "Copied", "Copiado", "تم النسخ"))
    }

    /// 「已拷贝」「已存到下载」这种：说一声，2 秒后自己消失（2026-12-12）
    private func flash(_ text: String) {
        note = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.note == text { self?.note = "" }
        }
    }

    /// AI 写的文件：存进「下载」，在访达里选中
    func save(_ f: AskOutFile) {
        do {
            let url = try f.saveToDownloads()
            NSWorkspace.shared.activateFileViewerSelecting([url])
            error = ""
            flash(L("已存到「下载」：", "Saved to Downloads: ", "Guardado en Descargas: ", "حُفظ في التنزيلات: ") + url.lastPathComponent)
        } catch {
            self.error = L("存不进「下载」文件夹：", "Couldn’t save to Downloads: ", "No se pudo guardar en Descargas: ", "تعذّر الحفظ في التنزيلات: ") + error.localizedDescription
        }
    }
}

// MARK: - 小窗口

private final class AskPanel: NSPanel {
    var onPaste: (() -> Bool)?   // ⌘V 时剪贴板里有图、文件：贴进来一起问
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }

    /// 点到窗口哪里都能直接打字（2026-12-11 我要的，不用再去点下面的输入框）：窗口一变成当前窗口、在里面点一下，
    /// 键盘就接在输入框上；在回答里拖着选了字先不抢（好拷贝），这时直接打字也照样进输入框
    override func becomeKey() {
        super.becomeKey()
        focusInput()
    }
    override func sendEvent(_ event: NSEvent) {
        // 这种浮动小窗口点在空白处系统不会让它变成当前窗口（只有点输入框才会），这里先让它变成当前窗口
        if event.type == .leftMouseDown, !isKeyWindow { makeKeyAndOrderFront(nil) }
        if event.type == .keyDown, !event.modifierFlags.contains(.command) { focusInput(keepSelection: false) }
        super.sendEvent(event)
        if event.type == .leftMouseDown || event.type == .leftMouseUp { focusInput() }
    }
    private func focusInput(keepSelection: Bool = true) {
        guard isVisible, isKeyWindow else { return }   // 不是当前窗口别抢（几个窗口的输入框共用一个打字的地方）
        if let t = firstResponder as? NSTextView {
            if t.isEditable { return }                                   // 已经在输入框里
            if keepSelection && t.selectedRange().length > 0 { return }  // 回答里选着字
        }
        guard let f = contentView.flatMap(Self.input) else { return }    // 正在等回答（输入框是灰的）
        makeFirstResponder(f)
        if let ed = f.currentEditor() { ed.selectedRange = NSRange(location: (ed.string as NSString).length, length: 0) }   // 光标放最后，不全选
    }
    private static func input(in v: NSView) -> NSTextField? {
        if let t = v as? NSTextField, t.isEditable, t.isEnabled { return t }
        for s in v.subviews { if let t = input(in: s) { return t } }
        return nil
    }

    /// ⌘W 关这一个、⌥⌘W 关掉所有问 AI 小窗口、⌘M 缩进程序坞；⌘Q 不理（不然一按整个启动台+ 都退了）。
    /// 启动台+ 不在前台时菜单栏的快捷键不一定轮得到，这里自己接
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if mods == .command {
            switch key {
            case "w": performClose(nil); return true
            case "m": performMiniaturize(nil); return true
            case "q": return true
            case "v": if onPaste?() == true { return true }
            default: break
            }
        } else if mods == [.command, .option], key == "w" {
            AskAI.shared.closeAll()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct AskHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// 一行排不下就换行（文件小卡片用）
private struct AskFlow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: rows.map(\.w).max() ?? 0, height: rows.reduce(0) { $0 + $1.h } + spacing * CGFloat(max(0, rows.count - 1)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for r in arrange(bounds.width, subviews) {
            var x = bounds.minX
            for i in r.items {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += r.h + spacing
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], w: CGFloat, h: CGFloat)] {
        var rows: [(items: [Int], w: CGFloat, h: CGFloat)] = []
        for i in subviews.indices {
            let s = subviews[i].sizeThatFits(.unspecified)
            if var last = rows.last, last.w + spacing + s.width <= width {
                last.items.append(i); last.w += spacing + s.width; last.h = max(last.h, s.height)
                rows[rows.count - 1] = last
            } else {
                rows.append(([i], s.width, s.height))
            }
        }
        return rows
    }
}

struct AskView: View {
    @ObservedObject var session: AskSession
    @ObservedObject var store = AskStore.shared
    let openSettings: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !store.config.ready {
                HStack(spacing: 10) {
                    if let a = session.pending.first { thumb(a).frame(maxHeight: 120) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("还没填 AI 接口", "No AI service set up yet", "Aún no hay servicio de IA configurado", "لم تُضبط خدمة الذكاء الاصطناعي بعد")).font(.headline)
                        Text(L("到 设置 →「问 AI」选好服务、贴上密钥", "In Settings → Ask AI, pick a service and paste your API key", "En Ajustes → Preguntar a la IA, elige un servicio y pega tu clave", "في الإعدادات ← اسأل الذكاء الاصطناعي اختر خدمة والصق مفتاحك"))
                            .font(.callout).foregroundStyle(.secondary)
                        Button(L("打开设置…", "Open Settings…", "Abrir Ajustes…", "فتح الإعدادات…"), action: openSettings)
                    }
                }
                Spacer(minLength: 0)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(session.turns) { t in
                                if t.mine {
                                    if !t.images.isEmpty { images(t.images, height: 70) }
                                    if !t.files.isEmpty { chips(t.files) }
                                    if !t.text.isEmpty { Text(t.text).font(.callout).foregroundStyle(.secondary)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07))) }
                                } else {
                                    if !t.shown.isEmpty {
                                        Text(t.shown).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    ForEach(t.made) { f in AskMadeRow(file: f, session: session) }
                                }
                            }
                            if session.busy { ProgressView().controlSize(.small) }
                            // 还没发的图：刚框好的截图大一点放中间，后来贴进来的小图排在最下面，右上角 × 拿掉；文件是一排小卡片
                            if !session.pending.isEmpty {
                                let first = session.turns.isEmpty && !session.busy && session.files.isEmpty
                                images(session.pending, height: first ? 180 : 70, removable: true, center: first && session.pending.count == 1)
                            }
                            if !session.files.isEmpty { chips(session.files, removable: true) }
                            if session.loading > 0 {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text(L("正在读文件…", "Reading files…", "Leyendo archivos…", "جارٍ قراءة الملفات…")).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(GeometryReader { g in Color.clear.preference(key: AskHeightKey.self, value: g.size.height) })
                    }
                    .onPreferenceChange(AskHeightKey.self) { h in
                        // 滚动区以外还有：上下留白、输入框一行、报错（提示在标题栏那一条里，不占地方）
                        session.onHeight?(h + 18 + 46 + (session.error.isEmpty ? 0 : 60))
                    }
                    .onChange(of: session.turns.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                    .onChange(of: session.pending.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                    .onChange(of: session.files.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                }
                if !session.error.isEmpty {
                    Text(session.error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    TextField(placeholder, text: $session.input)
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit { session.send() }
                        .disabled(session.busy)
                    if session.turns.contains(where: { !$0.mine }) {   // 窗口窄：拷贝答案只放个图标；按钮做大一点好点（2026-12-11 我要的）
                        Button { session.copyLast() } label: {
                            Image(systemName: "doc.on.doc").font(.system(size: 15, weight: .medium)).frame(width: 30)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .help(L("拷贝答案", "Copy Answer", "Copiar respuesta", "نسخ الإجابة"))
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .padding(.top, 4)   // 上面还有标题栏那一条（红绿灯）
        .frame(minWidth: 300, minHeight: 120)
        // 背景：系统液态玻璃铺满整个窗口（连标题栏那一条），跟着深浅色、「液态玻璃」滑块走
        .background { Rectangle().fill(Color.clear).glassEffect(.regular, in: Rectangle()).ignoresSafeArea() }
        // 提示（已拷贝、最多开 2 个、读不了的文件…）放在标题栏那一条、红绿灯右边，一行放不下就截掉（2026-12-11 我要的，不放输入框下面）
        .overlay(alignment: .topLeading) {
            GeometryReader { g in
                let bar = g.safeAreaInsets.top
                if !session.note.isEmpty && bar > 0 {
                    Text(session.note.replacingOccurrences(of: "\n", with: "；"))
                        .font(.footnote).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, maxHeight: bar, alignment: .leading)
                        .padding(.leading, 78).padding(.trailing, 14)
                        .offset(y: -bar)
                        .allowsHitTesting(false)
                }
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { session.drop($0) }
        .onAppear { focused = true }
        .onChange(of: session.busy) { _, b in if !b { focused = true } }
    }

    /// 提示字短到窗口最窄时也放得下（2026-12-11 我要的：原来那句太长，后面被截掉）
    private var placeholder: String {
        if !session.turns.isEmpty { return L("接着问", "Ask a follow-up", "Sigue preguntando", "تابع السؤال") }
        if session.pending.isEmpty && session.files.isEmpty {
            return L("想问什么？可以贴图、拖文件", "Ask anything, or drop in files", "Pregunta o suelta archivos", "اسأل أو أفلت ملفات")
        }
        return L("想问什么？直接回车也行", "Ask, or just press Return", "Pregunta, o pulsa Retorno", "اسأل، أو اضغط رجوع فقط")
    }

    /// 一排图：图多了每张跟着变窄
    private func images(_ list: [AskImage], height: CGFloat, removable: Bool = false, center: Bool = false) -> some View {
        HStack(spacing: 8) {
            if center { Spacer(minLength: 0) }
            ForEach(list) { a in
                thumb(a).frame(maxHeight: height)
                    .overlay(alignment: .topTrailing) {
                        if removable {
                            Button { session.remove(a) } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 17))
                                    .symbolRenderingMode(.palette).foregroundStyle(.white, Color.black.opacity(0.6))
                            }
                            .buttonStyle(.plain)
                            .padding(4)
                        }
                    }
            }
            Spacer(minLength: 0)
        }
    }

    /// 一起发的文件：图标、文件名、几页 / 多少字；还没发的右边有 × 拿掉
    private func chips(_ list: [AskFile], removable: Bool = false) -> some View {
        AskFlow {
            ForEach(list) { f in
                HStack(spacing: 6) {
                    Image(nsImage: f.icon).resizable().frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(f.name).font(.callout).lineLimit(1).truncationMode(.middle)
                        Text(f.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if removable {
                        Button { session.remove(f) } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(maxWidth: 230, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
            }
        }
    }

    private func thumb(_ a: AskImage) -> some View {
        Image(nsImage: a.image).resizable().scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
    }
}

/// AI 写出来的一个文件：文件名、几行；「看内容」展开，「拷贝」，「存到下载」；也能直接拖到访达、桌面
private struct AskMadeRow: View {
    let file: AskOutFile
    @ObservedObject var session: AskSession
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(nsImage: file.icon).resizable().frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    Text(L("\(file.lines) 行 · 可以拖到访达", "\(file.lines) lines · drag to Finder", "\(file.lines) líneas · arrástralo al Finder", "\(file.lines) سطر · اسحبه إلى Finder"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button(open ? L("收起", "Hide", "Ocultar", "إخفاء") : L("看内容", "View", "Ver", "عرض")) { open.toggle() }
                Button(L("拷贝", "Copy", "Copiar", "نسخ")) { session.copy(file.content) }
                Button(L("存到下载", "Save to Downloads", "Guardar en Descargas", "حفظ في التنزيلات")) { session.save(file) }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
            if open {
                ScrollView {
                    Text(file.content).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .frame(maxHeight: 260)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
        .onDrag { file.dragItem() }
    }
}

// MARK: - 触控板拖动锁定（和系统 ⇧⌘4 一样）

/// 触控板上按下去开始拖以后，不用一直按着：手指不离开触控板就一直算拖着，抬起手指才算松开（系统截图框选就是这样，SkyLight 的拖动锁定）。
/// 框选时触控板一按下就开；在截图上单点画是拖开了（挪了几点）才开（只是点一下、双击照常）；松开、取消、收起来时关；包着鼠标键盘的（InputGrab）放开时也一定关掉
enum DragLock {
    private typealias ConnFn = @convention(c) () -> Int32
    private typealias LockFn = @convention(c) (Int32, UnsafeRawPointer) -> Int32
    private static let api: (cid: Int32, set: LockFn)? = {
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let c = dlsym(sky, "SLSMainConnectionID"), let s = dlsym(sky, "SLSSetCursorDragLock") else { return nil }
        return (unsafeBitCast(c, to: ConnFn.self)(), unsafeBitCast(s, to: LockFn.self))
    }()
    private(set) static var on = false

    static func set(_ v: Bool) {
        guard v != on, let api else { return }
        on = v
        var opts = [UInt8](repeating: 0, count: 32)   // 系统截图传的：32 个字节，第一个 1 = 锁上，全 0 = 放开
        opts[0] = v ? 1 : 0
        opts.withUnsafeBytes { _ = api.set(api.cid, $0.baseAddress!) }
    }

    /// 主线程卡住时从别的线程放开（不管记着的是开是关）
    static func forceOff() {
        guard let api else { return }
        let opts = [UInt8](repeating: 0, count: 32)
        opts.withUnsafeBytes { _ = api.set(api.cid, $0.baseAddress!) }
    }
}

// MARK: - 截图时把鼠标、键盘整个包下来（和系统 ⇧⌘4 一样）

/// 框选、画图时，所有鼠标键盘只交给启动台+：程序坞、菜单栏、触发角都收不到，鼠标碰到屏幕边上也不会弹出来。
/// 程序坞是收到系统单独发给它的「鼠标碰到边」自己滑出来的，这一种包不住：另外在程序坞门口拦下发给它的鼠标移动、进入（muteDock）。
/// 框选、编辑界面各算一份，都放开了才真放开；主线程卡住 2.5 秒就先放开（别让整台电脑点不动），退出、崩溃时系统自己放开
enum InputGrab {
    private typealias ConnFn = @convention(c) () -> Int32
    private typealias CapFn = @convention(c) (Int32, UInt32, UInt32, UInt32) -> Int32
    private static let api: (cid: Int32, set: CapFn)? = {
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let c = dlsym(sky, "SLSMainConnectionID"), let s = dlsym(sky, "SLSSetEventCapture") else { return nil }
        return (unsafeBitCast(c, to: ConnFn.self)(), unsafeBitCast(s, to: CapFn.self))
    }()
    private static var count = 0
    private static let lock = NSLock()
    private static var grabbed = false                 // lock 管着
    private static var beat: CFTimeInterval = 0        // 主线程最近一次报平安（lock 管着）
    private static var pulse: Timer?
    private static var watchdog: DispatchSourceTimer?

    static func begin() {
        count += 1
        guard count == 1, let api else { return }
        _ = api.set(api.cid, 0, 0xFFFF_FFFF, 0)
        lock.withLock { grabbed = true; beat = CACurrentMediaTime() }
        muteDock(true)
        let t = Timer(timeInterval: 0.25, repeats: true) { _ in lock.withLock { beat = CACurrentMediaTime() } }
        RunLoop.main.add(t, forMode: .common)
        pulse = t
        let w = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "qdt.inputgrab", qos: .userInteractive))
        w.schedule(deadline: .now() + 0.5, repeating: 0.5)
        w.setEventHandler { if lock.withLock({ grabbed && CACurrentMediaTime() - beat > 2.5 }) { release() } }
        w.resume()
        watchdog = w
    }

    static func end() {
        guard count > 0 else { return }
        count -= 1
        guard count == 0 else { return }
        pulse?.invalidate(); pulse = nil
        watchdog?.cancel(); watchdog = nil
        release()
        if !dockOnly { muteDock(false) }
        DragLock.set(false)
    }

    private static var dockOnly = false
    /// 只拦程序坞，不包鼠标键盘：框选时用（包了会把别的 App 开着的菜单弹走，2026-12-12），鼠标碰到底边自动隐藏的程序坞照样不滑出来
    static func muteDockOnly(_ on: Bool) {
        guard on != dockOnly else { return }
        dockOnly = on
        if on { muteDock(true) } else if count == 0 { muteDock(false) }
    }

    private static func release() {
        let was = lock.withLock { () -> Bool in let g = grabbed; grabbed = false; return g }
        if was, let api { _ = api.set(api.cid, 0, 0, 0) }
        if let t = lock.withLock({ dockTap }) { CGEvent.tapEnable(tap: t, enable: false) }   // 卡住时也放开程序坞
        if was { DragLock.forceOff() }
    }

    private static var dockTap: CFMachPort?            // lock 管着；建一次留着（每次新建要十几毫秒，按快捷键会慢），程序坞重启了再换
    private static var dockSource: CFRunLoopSource?
    private static var dockPid: pid_t = 0

    /// 包着的时候，系统发给程序坞的鼠标移动、拖动、进入都拦下：鼠标碰到屏幕边，自动隐藏的程序坞不会滑出来（离开照常放行）
    private static func muteDock(_ on: Bool) {
        guard on else {
            if let t = lock.withLock({ dockTap }) { CGEvent.tapEnable(tap: t, enable: false) }
            return
        }
        guard AXIsProcessTrusted(),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else { return }
        if pid != dockPid {
            if let t = lock.withLock({ () -> CFMachPort? in let t = dockTap; dockTap = nil; return t }) {
                CGEvent.tapEnable(tap: t, enable: false)
                CFMachPortInvalidate(t)
            }
            if let src = dockSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
            dockSource = nil
            dockPid = 0
            let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            let mask = types.reduce(CGEventMask(1 << 8)) { $0 | CGEventMask(1 << $1.rawValue) }   // 8 = 鼠标进入
            let cb: CGEventTapCallBack = { _, type, ev, _ in
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let t = InputGrab.lock.withLock({ InputGrab.grabbed ? InputGrab.dockTap : nil }) { CGEvent.tapEnable(tap: t, enable: true) }
                    return Unmanaged.passUnretained(ev)
                }
                return nil
            }
            guard let t = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .defaultTap,
                                                  eventsOfInterest: mask, callback: cb, userInfo: nil) else { return }
            let src = CFMachPortCreateRunLoopSource(nil, t, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
            dockSource = src
            dockPid = pid
            lock.withLock { dockTap = t }
        }
        if let t = lock.withLock({ dockTap }) { CGEvent.tapEnable(tap: t, enable: true) }
    }
}

// MARK: - 框选屏幕上的一块（按下截图快捷键马上出来）

/// 框选：每块屏幕盖一层，鼠标在哪块就在哪块接键盘。照系统 ⇧⌘4：拖一块框选（鼠标、触控板按下去拖，触摸屏单指拖，触控板双指滑不用按）；
/// 不拖、点一下 = 截鼠标下面那个窗口；不框直接按回车 = 截鼠标所在的窗口；
/// 拖的时候按住空格挪选区、按住 ⌥ 从中间往外拉。框好了交回框的那块（屏幕坐标）和所在的屏幕。
/// 十字线和旁边的数字就是系统的指针（ShotCursor），框选层只画选区。
/// 从按快捷键到截好图，鼠标键盘一直包着（InputGrab）；框好以后由调用的一方截图（capture / captureWindow 截完自己放开），不截了就 releaseHold()
enum AreaPicker {
    private static var panels: [NSPanel] = []
    private static var leaving: [NSPanel] = []        // 框好了的框选层：先留在屏幕上（选区一直亮着），截好、编辑界面盖上来再收
    private static var content: SCShareableContent?   // 框选层出来时在后台列好的「能截的东西」（截的时候不用再列一遍）
    private static var holding = false   // 框选开始到截好（编辑界面接手）这一段，鼠标键盘一直扣着
    private static var grabbed = false   // 拦不下来时改用 InputGrab 扣着
    private static var serial = 0        // 第几次框选（过时的「截了太久」检查认得出不是自己这次）

    /// 已经在框了（上一次的框选还没完）就不再开，返回 false
    @discardableResult
    static func run(_ done: @escaping (SelectView.Pick, NSScreen) -> Void) -> Bool {
        guard panels.isEmpty, !holding else { return false }
        let started = CACurrentMediaTime()
        serial += 1
        let mine = serial
        _ = cursorInBackground
        prepare()
        // 照系统 ⇧⌘4 的做法：框选层不抢键盘焦点、不扣全局输入，鼠标键盘只在最前面拦下来交给框选（按快捷键时多半已经开了，arm）。
        // 抢了焦点，别的 App 开着的菜单会被系统收掉、截不进去（2026-12-12 我说：开着菜单想截下来问 AI 翻译，被弹走了）
        let tapped = goLive()
        let mouse = NSEvent.mouseLocation
        // 先换指针：十字和数字马上出来，不等框选层
        if let sc = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) { ShotCursor.show(mouse, size: nil, on: sc.frame) }
        var views: [SelectView] = []
        for screen in NSScreen.screens {
            let w = SelectPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.animationBehavior = .none   // 出来、收起都不要系统的缩放、淡入淡出（2026-12-12 我说截图要快速干脆）
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.isReleasedWhenClosed = false
            w.acceptsMouseMovedEvents = true
            let v = SelectView(frame: NSRect(origin: .zero, size: screen.frame.size))
            let origin = screen.frame.origin
            v.onDone = { p in
                DragLock.set(false)
                ShotCursor.reset()
                if case .cancel = p {
                    panels.forEach { $0.close() }
                    NSCursor.arrow.set()
                } else {
                    // 框好了：框选层先不收（选区一直亮着），截的时候把它除掉，编辑界面盖上来再收（releaseHold）。
                    // 以前先收掉、等 0.06 秒、截好才出编辑界面，松手后屏幕上空一下（2026-12-12 录屏）
                    for w in panels { (w.contentView as? SelectView)?.freeze() }
                    leaving = panels
                    NSCursor.crosshair.set()   // 一直是十字（去掉数字），不闪一下箭头
                    // 系统截图服务迟迟不回话：4 秒后先放开鼠标键盘，别一直扣着
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                        guard serial == mine, holding, panels.isEmpty else { return }
                        Store.log("截图：4 秒还没截好，先放开鼠标键盘")
                        NSCursor.arrow.set()
                        releaseHold()
                    }
                }
                panels = []
                switch p {
                case .cancel: releaseHold(); done(p, screen)
                case .area(let r): done(.area(r.offsetBy(dx: origin.x, dy: origin.y)), screen)
                case .window(let id, let r): done(.window(id, r.offsetBy(dx: origin.x, dy: origin.y)), screen)
                case .key(let w): done(.key(w.map { ($0.id, $0.rect.offsetBy(dx: origin.x, dy: origin.y)) }), screen)
                }
            }
            w.contentView = v
            v.hover = screen.frame.contains(mouse) ? NSPoint(x: mouse.x - origin.x, y: mouse.y - origin.y) : nil
            w.setFrame(screen.frame, display: true)
            panels.append(w)
            views.append(v)
            if !tapped && screen.frame.contains(mouse) { w.makeKeyAndOrderFront(nil); w.makeFirstResponder(v) } else { w.orderFrontRegardless() }
        }
        holding = true
        if !tapped { grabbed = true; InputGrab.begin() } else { InputGrab.muteDockOnly(true) }
        // 截图要用的「能截的东西」现在就在后台列（几十毫秒），框好了马上能截；框选层已经摆上屏幕，列出来的里面有它们（截的时候除掉）。
        // 列好就给截图服务热身（keepWarm）
        content = nil
        if CGPreflightScreenCaptureAccess() {   // 没给「录屏与系统录音」权限时不在这里列（不提前弹权限提示）
            SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { list, _ in
                DispatchQueue.main.async {
                    guard serial == mine, holding, let list else { return }
                    content = list
                    keepWarm(mine)
                }
            }
        }
        // 能点选的窗口在后台列（要十几毫秒，不耽误框选层出来）；列好之前就点了窗口、按了回车，那时再当场列
        let primary = NSScreen.screens.first?.frame.height ?? 0
        DispatchQueue.global(qos: .userInteractive).async {
            let wins = windowList(primary: primary)
            DispatchQueue.main.async { for v in views where v.windows == nil && v.window.map({ w in panels.contains { $0 === w } }) == true { v.windows = windows(for: v, from: wins) } }
        }
        // 框选层出来之前就按下、拖动、按了回车的：接着交给框选
        MainActor.assumeIsolated { drain() }
        let ms = Int((CACurrentMediaTime() - started) * 1000)
        if ms > 50 { Store.log("截图：开框选层用了 \(ms) 毫秒") }
        return true
    }

    /// 这块框选层上能点选的窗口（换成这块屏幕里的坐标，前面的在前）；list 不给就当场列
    static func windows(for v: SelectView, from list: [(CGWindowID, NSRect)]? = nil) -> [(id: CGWindowID, rect: NSRect)] {
        let all = list ?? windowList(primary: NSScreen.screens.first?.frame.height ?? 0)
        let origin = v.window?.frame.origin ?? .zero
        return all.compactMap { id, r in
            let local = r.offsetBy(dx: -origin.x, dy: -origin.y)
            return local.intersects(v.bounds) ? (id, local) : nil
        }
    }

    // 鼠标、触控板、键盘全部直接交给框选（和系统 ⇧⌘4 一样）：在最前面拦下来，别的窗口、菜单栏一个都收不到，也不靠点中框选层。
    // 拦截提前建好、平时关着，在自己的线程上跑（和 ⌘Tab 的按键钩子一样：主线程忙着也不拖慢指针）；按下截图快捷键的那一刻就在
    // 按键钩子线程上打开（arm），框选层还没出来时按下、拖动、按回车的先排着，一出来接着用：按了快捷键马上就能框，第一下不会漏。
    // 拦不下来（没给「辅助功能」权限）才靠框选层自己接
    private enum Gate { case off, armed(UInt64), live }   // 关着 / 按了快捷键、框选层还没出来（按下的时刻）/ 框选层出来了
    private static let gateLock = NSLock()
    private static var tap: CFMachPort?            // 以下几个 gateLock 管着（按键钩子线程、拦截线程、主线程都用）
    private static var tapOn = false               // 拦截开着没有：只在真要变时才去开关
    private static var gate = Gate.off
    private static var queue: [(CGEventType, CGEvent)] = []   // 拦下来、还没交给框选层的
    private static var draining = false            // 已经叫主线程来取了
    private static var askedAt: UInt64 = 0         // 什么时候叫的

    /// 截图快捷键设好时调（主线程）：把拦截建好、先关着，放到自己的线程上
    static func prepare() {
        guard gateLock.withLock({ tap }) == nil else { return }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                    .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .scrollWheel, .keyDown, .keyUp, .flagsChanged]
        var mask = types.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue }
        for raw: UInt64 in [18, 19, 20, 29, 30, 31, 32, 34] { mask |= 1 << raw }   // 触控板手势：旋转、捏合、轻扫、用力按这些也不给别人
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                        callback: { _, type, ev, _ in AreaPicker.intercept(type, ev) }, userInfo: nil) else {
            Store.log("截图：拦不下鼠标键盘（没给「辅助功能」权限？），改由框选层自己接")
            return
        }
        CGEvent.tapEnable(tap: t, enable: false)
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        let th = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CFRunLoopRun()
        }
        th.name = "启动台+ 框选"
        th.qualityOfService = .userInteractive
        th.start()
        gateLock.withLock { tap = t }
    }

    /// 开、关拦截：先在锁里定好，出了锁再去开关（开关要跟系统说一声，不在锁里等）
    private static func turn(_ on: Bool, _ t: CFMachPort?) { if let t { CGEvent.tapEnable(tap: t, enable: on) } }

    /// 按键钩子线程上调：按下截图快捷键的那一刻，马上把鼠标键盘接过来（主线程还没把框选层开出来也不漏）
    static func arm() {
        let t: CFMachPort? = gateLock.withLock {
            guard let t = tap else { return nil }
            if case .live = gate { return nil }   // 已经在框了
            gate = .armed(DispatchTime.now().uptimeNanoseconds)
            queue = []
            guard !tapOn else { return nil }
            tapOn = true
            return t
        }
        turn(true, t)
    }

    /// 框选层要出来了（主线程）：拦截开着（按快捷键时多半已经开了）。返回有没有拦截（没给「辅助功能」权限就没有）
    private static func goLive() -> Bool {
        let (t, has): (CFMachPort?, Bool) = gateLock.withLock {
            gate = .live
            guard let t = tap else { return (nil, false) }
            guard !tapOn else { return (nil, true) }
            tapOn = true
            return (t, true)
        }
        turn(true, t)
        return has
    }

    /// 按了快捷键却没开框选（正忙着）：马上放开
    static func settle() { if panels.isEmpty && !holding { disarm() } }

    /// 不框了：关掉拦截，排着的不要了
    private static func disarm() {
        let t: CFMachPort? = gateLock.withLock {
            gate = .off
            queue = []
            guard tapOn, let t = tap else { return nil }
            tapOn = false
            return t
        }
        turn(false, t)
    }

    /// 拦截线程上：这个事件拦不拦。拦下来的复制一份排队交给主线程，原件谁都不给；这里只做这点事，绝不等主线程
    private static func intercept(_ type: CGEventType, _ ev: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(ev)
        var flip: (Bool, CFMachPort?) = (false, nil)
        defer { turn(flip.0, flip.1) }
        gateLock.lock()
        defer { gateLock.unlock() }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // 被系统关了，或者是自己刚关掉的回音：还在框就再打开。这里绝不去关它（关一次回一声，会来回打转、一直占着电脑）
            if case .off = gate { tapOn = false } else { tapOn = true; flip = (true, tap) }
            return pass
        }
        switch gate {
        case .off:   // 关的时候正好有一个挤进来：放过去，顺手关好
            if tapOn { tapOn = false; flip = (false, tap) }
            return pass
        case .armed(let at) where DispatchTime.now().uptimeNanoseconds &- at > 800_000_000:
            // 按了快捷键 0.8 秒框选层还没出来（主线程卡住、没开成）：放开，别把鼠标键盘一直扣着
            gate = .off
            queue = []
            if tapOn { tapOn = false; flip = (false, tap) }
            return pass
        default: break
        }
        if draining, DispatchTime.now().uptimeNanoseconds &- askedAt > 2_500_000_000 {
            // 叫了主线程 2.5 秒还没来取（卡住了）：放开鼠标键盘，别让人什么都点不了；主线程缓过来会把框选收掉
            gate = .off
            queue = []
            if tapOn { tapOn = false; flip = (false, tap) }
            return pass
        }
        guard let c = ev.copy() else { return nil }
        // 连着的挪动、拖动只留最新的一个：主线程慢一点也不会越攒越多、越跟越慢
        if type == .mouseMoved || type == .leftMouseDragged, let last = queue.last, last.0 == type { queue[queue.count - 1] = (type, c) } else { queue.append((type, c)) }
        if !draining {
            draining = true
            askedAt = DispatchTime.now().uptimeNanoseconds
            DispatchQueue.main.async { MainActor.assumeIsolated { AreaPicker.drain() } }
        }
        return type == .flagsChanged ? pass : nil   // ⇧⌘ 这些照样给前面的 App（不然它以为还按着），框选层只是跟着重画
    }

    /// 主线程上：排着的交给框选层；框选层还没出来就先留着（run 开好以后接着取）
    @MainActor private static func drain() {
        let (batch, gaveUp): ([(CGEventType, CGEvent)], Bool) = gateLock.withLock {
            draining = false
            guard !panels.isEmpty else { return ([], false) }
            if case .off = gate, tap != nil { return ([], true) }   // 卡太久、已经放开了：这次框选不要了
            defer { queue = [] }
            return (queue, false)
        }
        if gaveUp { (panels.first?.contentView as? SelectView)?.cancel(); return }
        for (t, e) in batch { route(t, e) }
    }

    /// 拦下来的一个事件交给哪块屏幕的框选层：正在框的那块，不然指针所在的那块
    @MainActor private static func route(_ type: CGEventType, _ ev: CGEvent) {
        let views = panels.compactMap { $0.contentView as? SelectView }
        guard let first = views.first else { return }
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let g = NSPoint(x: ev.location.x, y: primary - ev.location.y)   // 换成左下角为原点
        func local(_ v: SelectView) -> NSPoint { let o = v.window?.frame.origin ?? .zero; return NSPoint(x: g.x - o.x, y: g.y - o.y) }
        let under = views.first { v in v.window.map { NSMouseInRect(g, $0.frame, false) } ?? false }
        let busy = views.first { $0.busy }
        switch type {
        case .mouseMoved:
            if let b = busy { b.moved(local(b)) } else { for v in views { v.moved(v === under ? local(v) : nil) } }
        case .leftMouseDown: if let v = busy ?? under { v.down(local(v)) }
        case .leftMouseDragged: if let v = busy ?? under { v.dragged(local(v)) }
        case .leftMouseUp: if let v = busy ?? under { v.up(local(v)) }
        case .rightMouseDown: (busy ?? under ?? first).cancel()
        case .scrollWheel: if let v = busy ?? under, let e = NSEvent(cgEvent: ev) { v.scroll(e, at: local(v)) }
        case .keyDown, .keyUp: (busy ?? under ?? first).key(UInt16(ev.getIntegerValueField(.keyboardEventKeycode)), down: type == .keyDown)
        case .flagsChanged: (busy ?? under ?? first).refresh()
        default: break
        }
    }

    /// 截好了（编辑界面接手了）或者不截了：放开鼠标键盘
    static func releaseHold() {
        guard holding else { return }
        holding = false
        content = nil
        // 留着的框选层：编辑界面这时已经摆上来、盖在它上面了，隔 50 毫秒等编辑界面真画到屏幕上再收；没截成、太小、超时也在这里收
        let old = leaving
        leaving = []
        if !old.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { old.forEach { $0.close() } } }
        disarm()
        if grabbed { grabbed = false; InputGrab.end() }
        InputGrab.muteDockOnly(false)
    }

    /// 能点选的窗口（屏幕坐标，前面的在前）：普通窗口、浮动面板、菜单栏这些；程序坞那层透明的大窗口不算，太小、看不见的不算
    /// primary：主屏幕的高（换坐标用；在后台列时由主线程先取好）
    private static func windowList(primary: CGFloat) -> [(CGWindowID, NSRect)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let top = Int(CGWindowLevelForKey(.screenSaverWindow))
        var out: [(CGWindowID, NSRect)] = []
        for d in list {
            let layer = d[kCGWindowLayer as String] as? Int ?? 0
            guard layer >= 0, layer < top, (d[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  (d[kCGWindowOwnerName as String] as? String) != "Dock",
                  let id = d[kCGWindowNumber as String] as? CGWindowID,
                  let bd = d[kCGWindowBounds as String] as? NSDictionary, let b = CGRect(dictionaryRepresentation: bd),
                  b.width >= 40, b.height >= 20 else { continue }
            out.append((id, NSRect(x: b.minX, y: primary - b.maxY, width: b.width, height: b.height)))
        }
        return out
    }

    /// 截图服务歇几秒就「睡」了，醒过来的第一下要多花一百来毫秒（实测歇 10 秒后 150 毫秒左右，热着 55 毫秒左右）：
    /// 框选时先用 2×2 的一小块截一下（扔掉），还在框就每 2.5 秒再来一下，框好了第一下就是热的
    private static func keepWarm(_ mine: Int) {
        guard serial == mine, holding, !panels.isEmpty, let list = content else { return }
        let mouse = NSEvent.mouseLocation
        let sc = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.screens.first
        let id = (sc?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        if let d = list.displays.first(where: { $0.displayID == id }) ?? list.displays.first {
            let c = SCStreamConfiguration()
            c.sourceRect = CGRect(x: 0, y: 0, width: 1, height: 1)
            c.width = 2
            c.height = 2
            c.showsCursor = false
            // 热身走和真截一样的路（10 位原始画面 + 转图），不然真截那一下要现搭
            shoot(SCContentFilter(display: d, excludingWindows: []), c, display: d.displayID) { _, _ in }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { keepWarm(mine) }
    }

    /// 截下屏幕上的一块（rect：屏幕坐标，在 screen 上）。框选层还留在屏幕上（选区一直亮着），截的时候只把框选层除掉——
    /// 置顶的截图、问 AI 小窗口这些照样截得进去；不用等它收掉、画面刷新。结果回到主线程，交出去以后放开鼠标键盘、收框选层
    static var captureNote = ""   // 这次取图走的哪条路、各花多久（写日志用）
    static func capture(_ rect: NSRect, on screen: NSScreen, done: @escaping (CGImage?, Error?) -> Void) {
        let c0 = CACurrentMediaTime()
        captureNote = ""
        let back: (CGImage?, Error?) -> Void = { image, error in DispatchQueue.main.async { done(image, error); releaseHold() } }
        let ids = Set(leaving.map { CGWindowID($0.windowNumber) })
        let display = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        let frame = screen.frame
        let src = CGRect(x: rect.minX - frame.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)   // 这块屏幕里、左上角为原点（点）
        let go: (SCShareableContent?) -> Void = { list in
            let skip = list?.windows.filter { ids.contains($0.windowID) } ?? []
            guard !ids.isEmpty, skip.count == ids.count, frame.contains(rect),
                  let d = list?.displays.first(where: { $0.displayID == display }) else {
                DispatchQueue.main.async { captureNote += "，老办法"; captureOld(rect, back) }   // 找不到这块屏幕、框选层，或者框出了屏幕：照老办法
                return
            }
            let filter = SCContentFilter(display: d, excludingWindows: skip)
            let c = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            c.sourceRect = src
            c.width = max(1, Int((src.width * scale).rounded()))
            c.height = max(1, Int((src.height * scale).rounded()))
            c.captureResolution = .best
            c.showsCursor = false   // 默认带指针
            let c1 = CACurrentMediaTime()
            shoot(filter, c, display: d.displayID) { image, error in
                let c2 = CACurrentMediaTime()
                DispatchQueue.main.async { captureNote += "：准备 \(Int((c1 - c0) * 1000))、系统截 \(Int((c2 - c1) * 1000))、回主线程 \(Int((CACurrentMediaTime() - c2) * 1000))" }
                if image == nil { DispatchQueue.main.async { captureNote += "，没截到改老办法"; captureOld(rect, back) } } else { back(image, error) }
            }
        }
        if let list = content, ids.isSubset(of: Set(list.windows.map(\.windowID))) { go(list) }
        else { captureNote = "，现列窗口"; SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { list, _ in go(list) } }
    }

    /// 按屏幕画面的原样取图（2026-12-13 我定的：要原图效果，有多高用多高）：系统合成画面用的是 10 位，
    /// 普通取图接口只给 8 位，这里直接要 10 位的原始画面，转成 16 位的图（颜色照屏幕自己的色彩配置，不换算）。
    /// 哪一步不行就照原来的 8 位取
    static var deepOff = false   // 测试用：关掉就是原来的 8 位
    private static let deepCI = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    private static func shoot(_ filter: SCContentFilter, _ c: SCStreamConfiguration, display: CGDirectDisplayID, done: @escaping (CGImage?, Error?) -> Void) {
        guard !deepOff else { SCScreenshotManager.captureImage(contentFilter: filter, configuration: c, completionHandler: done); return }
        c.pixelFormat = kCVPixelFormatType_ARGB2101010LEPacked
        SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: c) { sb, _ in
            if let sb, let pb = CMSampleBufferGetImageBuffer(sb), CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_ARGB2101010LEPacked {
                let img = CIImage(cvPixelBuffer: pb)
                if let out = deepCI.createCGImage(img, from: img.extent, format: .RGBA16, colorSpace: CGDisplayCopyColorSpace(display)) {
                    DispatchQueue.main.async { captureNote += "，10 位" }
                    done(out, nil)
                    return
                }
            }
            c.pixelFormat = kCVPixelFormatType_32BGRA
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: c, completionHandler: done)
        }
    }

#if PERSONAL
    /// 测试用（不打开任何界面）：主屏幕中间截一块，10 位、8 位各取一次，存成 path 和 path-8.png，用时和位深记进日志
    static func testDeep(_ path: String) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { list, _ in
            guard let d = list?.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { return }
            func cfg() -> SCStreamConfiguration {
                let f = SCContentFilter(display: d, excludingWindows: [])
                let c = SCStreamConfiguration(), s = CGFloat(f.pointPixelScale)
                c.sourceRect = CGRect(x: CGFloat(d.width) / 2 - 350, y: CGFloat(d.height) / 2 - 250, width: 700, height: 500)
                c.width = Int(700 * s); c.height = Int(500 * s); c.captureResolution = .best; c.showsCursor = false
                return c
            }
            let f = SCContentFilter(display: d, excludingWindows: [])
            let t0 = CACurrentMediaTime()
            shoot(f, cfg(), display: d.displayID) { a, _ in
                let t1 = CACurrentMediaTime()
                SCScreenshotManager.captureImage(contentFilter: f, configuration: cfg()) { b, _ in
                    let t2 = CACurrentMediaTime()
                    var note = "截图测试：10 位那张 \(a?.bitsPerComponent ?? 0) 位 \(Int((t1 - t0) * 1000)) 毫秒，8 位那张 \(b?.bitsPerComponent ?? 0) 位 \(Int((t2 - t1) * 1000)) 毫秒"
                    if let a, let png = Shot.png(a, dpi: 144) { try? png.write(to: URL(fileURLWithPath: path)); note += "，文件 \(png.count / 1024) KB" }
                    if let b, let png = Shot.png(b, dpi: 144) { try? png.write(to: URL(fileURLWithPath: path + "-8.png")); note += " 对 \(png.count / 1024) KB" }
                    if let a, let b, let c = cut(a, like: b) { note += "，修圆角后 \(c.bitsPerComponent) 位" }
                    if let a { let e = ShotCanvas.eight(a); note += "，压给问 AI 的 \(e.bitsPerComponent) 位" }
                    DispatchQueue.main.async { Store.log(note) }
                }
            }
        }
    }
#endif

    /// 老办法：框选层先收掉，等 0.06 秒画面刷新，再按位置截（找不到框选层、框出了屏幕时用）
    private static func captureOld(_ rect: NSRect, _ back: @escaping (CGImage?, Error?) -> Void) {
        leaving.forEach { $0.close() }
        leaving = []
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let cg = CGRect(x: rect.minX, y: primary - rect.maxY, width: rect.width, height: rect.height)   // 系统截图用左上角为原点的坐标
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            SCScreenshotManager.captureImage(in: cg) { image, error in back(image, error) }
        }
    }

    /// 截一个窗口（只要它自己：不带后面的东西、不带阴影，圆角外面是透明的）；系统不给单独截的（菜单栏这类）就按它的位置截屏幕
    static func captureWindow(_ id: CGWindowID, rect: NSRect, on screen: NSScreen, done: @escaping (CGImage?, Error?) -> Void) {
        let go: (SCShareableContent?) -> Void = { list in
            guard let win = list?.windows.first(where: { $0.windowID == id }) else {
                DispatchQueue.main.async { capture(rect, on: screen, done: done) }
                return
            }
            let filter = SCContentFilter(desktopIndependentWindow: win)
            let c = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            c.width = max(1, Int((win.frame.width * scale).rounded()))
            c.height = max(1, Int((win.frame.height * scale).rounded()))
            c.ignoreShadowsSingleWindow = true
            c.showsCursor = false
            c.captureResolution = .best
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: c) { image, error in
                DispatchQueue.main.async {
                    guard let image else { capture(rect, on: screen, done: done); return }
                    // 截窗口 = 截屏幕上看到的那一块（2026-12-13 我定的：按我眼睛看到的样子截）。单独截窗口时系统不带玻璃窗口后面透出来的东西，
                    // 问 AI 小窗这类截出来是一片灰、字发暗。单独截的那张只拿来当形状：按它裁，圆角外面照旧是透明的
                    capture(rect, on: screen) { seen, err in done(seen.map { cut($0, like: image) ?? $0 } ?? image, err) }
                }
            }
        }
        // 框选层出来时已经列好、里面有这个窗口：直接用（不再等 0.06 秒、不再把所有窗口列一遍）
        if let list = content, list.windows.contains(where: { $0.windowID == id }) { go(list) }
        else { SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { list, _ in go(list) } }
    }

    /// 屏幕上截的那一块只修四个圆角：圆角外面照窗口自己的形状变透明，别的地方一律是屏幕上看到的样子，一个像素不动。
    /// 不按整个窗口的透明度裁：菜单栏这类窗口单独截下来九成是透的，照着裁会坑坑洼洼（2026-12-13 把屏幕上的窗口逐个量过）。
    /// 每个角拿角里面一点的地方当「实」的标准（玻璃窗口整个半透也认得出圆角）；那里也是透的（菜单栏）就不修这个角。
    /// 两张图大小对不上（窗口有一部分在屏幕外）也不修
    private static func cut(_ seen: CGImage, like win: CGImage) -> CGImage? {
        let w = win.width, h = win.height
        guard abs(seen.width - w) <= 2, abs(seen.height - h) <= 2 else { return nil }
        let R = min(72, w / 2, h / 2)
        guard R >= 8 else { return nil }
        var a = [UInt8](repeating: 0, count: w * h)
        guard let m = CGContext(data: &a, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        m.draw(win, in: CGRect(x: 0, y: 0, width: w, height: h))
        // 每个角要改哪些点、乘多少（k / 255）
        var fix: [(Int, Int)] = []
        for (cx, cy) in [(0, 0), (w - R, 0), (0, h - R), (w - R, h - R)] {
            let ix = cx == 0 ? R - 1 : cx, iy = cy == 0 ? R - 1 : cy   // 这个角里面那一头
            let ref = Int(a[iy * w + ix])
            let tip = Int(a[(cy == 0 ? 0 : h - 1) * w + (cx == 0 ? 0 : w - 1)])
            guard ref > 24, tip * 4 < ref else { continue }   // 角里面是透的、或者角尖本来就不透（直角窗口）：不修
            for y in cy..<(cy + R) {
                for x in cx..<(cx + R) {
                    let i = y * w + x, k = min(255, Int(a[i]) * 255 / ref)
                    if k < 255 { fix.append((i, k)) }
                }
            }
        }
        guard !fix.isEmpty else { return nil }
        let space = seen.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        if seen.bitsPerComponent > 8 {   // 10 位取的图：照 16 位修，不压成 8 位
            var px = [UInt16](repeating: 0, count: w * h * 4)
            guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue) else { return nil }
            c.draw(seen, in: rect)
            for (i, k) in fix {
                for n in 0..<3 { px[i * 4 + n] = UInt16(Int(px[i * 4 + n]) * k / 255) }
                px[i * 4 + 3] = UInt16(k * 257)
            }
            return c.makeImage()
        }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(seen, in: rect)
        for (i, k) in fix {
            for n in 0..<3 { px[i * 4 + n] = UInt8(Int(px[i * 4 + n]) * k / 255) }
            px[i * 4 + 3] = UInt8(k)
        }
        return c.makeImage()
    }

    /// 启动台+ 不在前台时系统不让它改鼠标指针：先跟系统说一声，框选、画图时才显示得出十字线
    static let cursorInBackground: Void = {
        typealias ConnFn = @convention(c) () -> Int32
        typealias SetFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let c = dlsym(sky, "SLSMainConnectionID"), let f = dlsym(sky, "SLSSetConnectionProperty") else { return }
        let conn = unsafeBitCast(c, to: ConnFn.self)()
        _ = unsafeBitCast(f, to: SetFn.self)(conn, conn, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()
}

/// 触控板、触摸屏双指滑：换算成「手指往哪挪了多少」（屏幕坐标，往上为正）。框选、在截图上画都用它
enum TwoFinger {
    /// 只认有开始、结束的滑动（触控板、触摸屏）；松手后的惯性、普通鼠标滚轮不算
    static func isSwipe(_ e: NSEvent) -> Bool { e.momentumPhase.isEmpty && !e.phase.isEmpty && e.hasPreciseScrollingDeltas }

    /// 触摸屏、远程控制软件转发来的（别的程序发出的事件）：就在手指底下，不加速、不顺
    static func isDirect(_ e: NSEvent) -> Bool { (e.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0) != 0 }

    /// 触控板的跟手：用系统自己给触控板指针的加速（2026-12-12 我定的：自己编的倍数太快，没有苹果触控板挪指针那种感觉）。
    /// 系统把触控板的两条加速曲线都记在设备上：挪指针的（HIDAccelCurves）和双指滚动的（HIDScrollAccelCurves），用哪一档看系统设置里的「跟踪速度」「滚动速度」。
    /// 双指滑收到的是按滚动曲线算过的量：先倒推手指实际多快，再换成指针曲线该走多少，两者一比就是倍数——画起来就和平时挪指针一样快慢。
    /// v：收到的滑动速度（点 / 秒）。读不到系统曲线时用一个接近的固定算法（慢 1.3 倍，快到 2 倍）
    static func gain(_ v: CGFloat) -> CGFloat {
        guard let c = curves else { return 1.3 + 0.7 * min(1, max(0, (v - 100) / 1100)) }
        let target = Double(v) / 96   // 系统按每英寸 96 点把曲线的结果换成屏幕上的点
        guard target > 0.01 else { return CGFloat(max(0.5, min(3, c.pointer.gl / max(0.01, c.scroll.gl)))) }
        var lo = 0.0, hi = 80.0       // 手指速度（英寸 / 秒），曲线一路往上，二分找
        for _ in 0..<24 { let mid = (lo + hi) / 2; if c.scroll.out(mid) < target { lo = mid } else { hi = mid } }
        let s = (lo + hi) / 2
        return CGFloat(max(0.5, min(3, c.pointer.out(s) / max(0.0001, c.scroll.out(s)))))
    }

    /// 系统的一条加速曲线（和系统 IOHIDFamily 里的算法一样）：慢的时候是多项式，过了第一个速度改走切线，再快改成开方（越快涨得越慢）
    struct Curve {
        var gl = 1.0, gp = 0.0, gc = 0.0, gq = 0.0, tl = 7.0, tr = 16.0
        private func poly(_ s: Double) -> Double { gl * s + pow(gp * s, 2) + pow(gc * s, 3) + pow(gq * s, 4) }
        func out(_ s: Double) -> Double {
            if s <= tl { return poly(s) }
            let y0 = poly(tl)
            let m0 = gl + 2 * gp * gp * tl + 3 * pow(gc, 3) * tl * tl + 4 * pow(gq, 4) * pow(tl, 3)
            if s <= tr { return y0 + m0 * (s - tl) }
            let y1 = y0 + m0 * (tr - tl), m1 = 2 * y1 * m0
            return (m1 * s + y1 * y1 - m1 * tr).squareRoot()
        }
        /// 系统设置里的速度落在两档之间时，两档的参数按比例取中间
        static func pick(_ list: [[String: Any]], index: Double) -> Curve? {
            func num(_ d: [String: Any], _ k: String) -> Double { ((d[k] as? NSNumber)?.doubleValue ?? 0) / 65536 }
            let all = list.map { d in (num(d, "HIDAccelIndex"), Curve(gl: num(d, "HIDAccelGainLinear"), gp: num(d, "HIDAccelGainParabolic"), gc: num(d, "HIDAccelGainCubic"), gq: num(d, "HIDAccelGainQuartic"),
                                                                          tl: num(d, "HIDAccelTangentSpeedLinear"), tr: num(d, "HIDAccelTangentSpeedParabolicRoot"))) }
                          .filter { $0.1.tl > 0 && $0.1.tr > $0.1.tl }.sorted { $0.0 < $1.0 }
            guard let first = all.first, let last = all.last else { return nil }
            if index <= first.0 { return first.1 }
            if index >= last.0 { return last.1 }
            guard let hi = all.firstIndex(where: { $0.0 >= index }), hi > 0 else { return first.1 }
            let a = all[hi - 1], b = all[hi], t = (index - a.0) / max(0.0001, b.0 - a.0)
            func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
            return Curve(gl: mix(a.1.gl, b.1.gl), gp: mix(a.1.gp, b.1.gp), gc: mix(a.1.gc, b.1.gc), gq: mix(a.1.gq, b.1.gq), tl: mix(a.1.tl, b.1.tl), tr: mix(a.1.tr, b.1.tr))
        }
    }

    /// 这台电脑触控板的两条曲线（每次截图重读一遍：系统设置里改了速度马上跟上）
    private(set) static var curves: (pointer: Curve, scroll: Curve)? = loadCurves()
    static func reloadCurves() {
        DispatchQueue.global(qos: .utility).async { let c = loadCurves(); DispatchQueue.main.async { curves = c } }
    }
    private static func loadCurves() -> (pointer: Curve, scroll: Curve)? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        let g = UserDefaults.standard
        let pIndex = (g.object(forKey: "com.apple.trackpad.scaling") as? NSNumber)?.doubleValue ?? 0.6875
        let sIndex = (g.object(forKey: "com.apple.scrollwheel.scaling") as? NSNumber)?.doubleValue ?? 0.3125
        while case let dev = IOIteratorNext(it), dev != 0 {
            defer { IOObjectRelease(dev) }
            func list(_ key: String) -> [[String: Any]]? {
                if let v = IORegistryEntryCreateCFProperty(dev, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]] { return v }
                let d = IORegistryEntryCreateCFProperty(dev, "DefaultMultitouchProperties" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
                return d?[key] as? [[String: Any]]
            }
            if let p = list("HIDAccelCurves").flatMap({ Curve.pick($0, index: pIndex) }),
               let s = list("HIDScrollAccelCurves").flatMap({ Curve.pick($0, index: sIndex) }) { return (p, s) }
        }
        return nil
    }

    /// 这一下手指挪了多少（触控板已经乘上跟手的倍数）和挪得多快（点 / 秒）。dt：离上一下多久
    static func step(_ e: NSEvent, dt: TimeInterval) -> (d: CGVector, v: CGFloat) {
        // 换算成手指方向（和启动台翻页同一个算法），屏幕坐标往上为正，上下再反一下
        let flip: CGFloat = naturalDeltas(e) ? 1 : -1
        let dx = e.scrollingDeltaX * flip, dy = -e.scrollingDeltaY * flip
        let v = hypot(dx, dy) / max(0.004, dt)
        let g = isDirect(e) ? 1 : gain(v)
        return (CGVector(dx: dx * g, dy: dy * g), v * g)
    }

    /// 滑动量是不是已经按「自然滚动」转好了（和手指同向）：本机触控板看系统给的标记；
    /// 远程控制软件转发来的不带标记，但已经按控制端的习惯转好了；都没有就看系统设置（默认开）
    private static func naturalDeltas(_ e: NSEvent) -> Bool {
        if e.isDirectionInvertedFromDevice { return true }
        if isDirect(e) { return true }
        return UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
    }

    /// 指针挪到 view 里的 p 点（跟着手指走）
    static func warp(_ p: CGPoint, in view: NSView) {
        guard let w = view.window else { return }
        let s = w.convertPoint(toScreen: view.convert(p, to: nil))
        let primary = NSScreen.screens.first?.frame.height ?? 0
        CGWarpMouseCursorPosition(CGPoint(x: s.x, y: primary - s.y))
        CGAssociateMouseAndMouseCursorPosition(1)   // 挪完马上能接着用鼠标（不然会顿一下）
    }
}

/// 框选时的指针：系统的十字线，旁边带两行数字（没拖时是指针在屏幕上的位置，拖开了是框的宽高）。
/// 数字画进指针图里，跟着指针一起走，不会落在后面、不会抖（和系统 ⇧⌘4 一样）；靠近屏幕右边、底边时数字挪到左边、上面
enum ShotCursor {
    private(set) static var current = NSCursor.crosshair
    private static var key = ""

    /// 指针在 g（屏幕坐标，左下角为原点），size：拖开了的框多大（没拖是 nil），screen：指针所在的那块屏幕
    static func show(_ g: NSPoint, size: NSSize?, on screen: NSRect) {
        let primary = NSScreen.screens.first?.frame.height ?? screen.maxY
        let a = size.map { Int($0.width) } ?? Int(g.x), b = size.map { Int($0.height) } ?? Int(primary - g.y)
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let text = NSAttributedString(string: "\(a)\n\(b)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: dark ? NSColor.white : NSColor.black, .shadow: {
                // 外面描一圈反色：压在什么背景上都看得清
                let s = NSShadow()
                s.shadowColor = (dark ? NSColor.black : NSColor.white).withAlphaComponent(0.85)
                s.shadowBlurRadius = 2
                s.shadowOffset = .zero
                return s
            }()])
        let ts = text.size()
        let gap: CGFloat = 9, pad: CGFloat = 3
        let left = g.x + gap + ts.width + pad > screen.maxX, up = g.y - gap - ts.height - pad < screen.minY
        let k = "\(a) \(b) \(left) \(up) \(dark)"
        if k != key {
            key = k
            current = make(text, ts, left: left, up: up)
        }
        current.set()
    }

    /// 十字线 + 数字拼成一张指针图（左上角为原点，十字线中心是指针点）
    private static func make(_ text: NSAttributedString, _ ts: NSSize, left: Bool, up: Bool) -> NSCursor {
        let base = NSCursor.crosshair
        let cs = base.image.size, h = base.hotSpot
        let gap: CGFloat = 9, pad: CGFloat = 3
        let dx = left ? -(gap + ts.width) : gap, dy = up ? -(gap + ts.height) : gap   // 数字左上角离指针点多远（往下为正）
        let minX = min(-h.x, dx - pad), maxX = max(cs.width - h.x, dx + ts.width + pad)
        let minY = min(-h.y, dy - pad), maxY = max(cs.height - h.y, dy + ts.height + pad)
        let size = NSSize(width: ceil(maxX - minX), height: ceil(maxY - minY))
        let hot = NSPoint(x: -minX, y: -minY)
        let img = NSImage(size: size, flipped: true) { _ in
            base.image.draw(in: NSRect(x: hot.x - h.x, y: hot.y - h.y, width: cs.width, height: cs.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            text.draw(at: NSPoint(x: hot.x + dx, y: hot.y + dy))
            return true
        }
        return NSCursor(image: img, hotSpot: hot)
    }

    /// 框完了：下次重新生成
    static func reset() { key = ""; current = NSCursor.crosshair }
}

final class SelectPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class SelectView: NSView {
    /// 框了一块 / 点了一个窗口（这块屏幕里的坐标）/ 不框直接按回车或空格（带上鼠标下面的窗口，在桌面上是 nil）/ 取消
    enum Pick { case area(NSRect), window(CGWindowID, NSRect), key((id: CGWindowID, rect: NSRect)?), cancel }
    var onDone: ((Pick) -> Void)?
    private var frozen = false     // 框好了：留在屏幕上等编辑界面盖上来，选区不再跟着鼠标键盘变
    var windows: [(id: CGWindowID, rect: NSRect)]?   // 这块屏幕上能点选的窗口，前面的在前（后台列好之前是 nil）
    private var pickable: [(id: CGWindowID, rect: NSRect)] {
        if let windows { return windows }
        let w = AreaPicker.windows(for: self)   // 还没列好就要用了：当场列
        windows = w
        return w
    }
    var hover: NSPoint?            // 还没按下时鼠标在哪
    private var from: NSPoint?     // 开始框的地方
    private var to: NSPoint?
    private var dragging = false   // 拖开了（不拖 = 点窗口）
    private var spaceDown = false  // 按住空格：挪整个选区
    private var floating: Timer?   // 触控板松开了按压、手指还在上面：接着框，等手指抬起来（每 10 毫秒看一次）
    private var swipe: NSPoint?    // 双指滑着框：现在框到哪（没在滑是 nil）
    private var lastT: TimeInterval = 0
    private var area: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var sel: NSRect? {
        guard dragging, let a = from, let b = to else { return nil }
        if NSEvent.modifierFlags.contains(.option) {   // ⌥：按下的地方当中心
            let dx = abs(b.x - a.x), dy = abs(b.y - a.y)
            return NSRect(x: a.x - dx, y: a.y - dy, width: dx * 2, height: dy * 2).intersection(bounds)
        }
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// 鼠标下面是哪个窗口（还没拖开时）
    private var hovered: (id: CGWindowID, rect: NSRect)? {
        guard !dragging, let p = to ?? hover else { return nil }
        return pickable.first { $0.rect.contains(p) }
    }

    /// 样子照系统的 ⌘⇧4：屏幕不变暗，框出来的那块盖一层淡淡的灰、描一圈细边（里面的内容照样看得清）；十字线和旁边的数字是指针自己（ShotCursor）。
    /// 停在窗口上什么都不显示（2026-12-12 我定的：预览不好看）。都是图层：挪指针、拖选区时不用整屏重画
    private let box = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0, alpha: 0.01)   // 几乎看不见，只为了让这层接得到鼠标
        box.backgroundColor = CGColor(gray: 0.5, alpha: 0.22)
        box.borderColor = CGColor(gray: 1, alpha: 0.75)
        box.borderWidth = 1
        box.isHidden = true
        box.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(box)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 选区、指针旁的数字跟上（数字：没拖时是指针在屏幕上的位置，从主屏幕左上角算；拖开了是框的宽高）
    func refresh() {
        guard !frozen else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let s = sel, s.width >= 1, s.height >= 1 { box.frame = s; box.isHidden = false } else { box.isHidden = true }
        CATransaction.commit()
        guard let w = window, let m = to ?? hover else { return }
        ShotCursor.show(NSPoint(x: w.frame.minX + m.x, y: w.frame.minY + m.y), size: sel?.size, on: w.frame)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: bounds, options: [.activeAlways, .cursorUpdate, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }
    override func cursorUpdate(with event: NSEvent) { ShotCursor.current.set() }

    // 平时鼠标键盘由 AreaPicker 在最前面拦下来直接交给下面这几个（down、dragged、up……，点都是这块屏幕里的坐标）；
    // 拦不下来（没给「辅助功能」权限）时才走窗口自己的鼠标键盘事件
    override func mouseMoved(with event: NSEvent) { moved(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { if !busy { moved(nil) } }
    override func mouseDown(with event: NSEvent) { down(convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { dragged(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) { up(convert(event.locationInWindow, from: nil)) }
    override func scrollWheel(with e: NSEvent) { scroll(e, at: convert(e.locationInWindow, from: nil)) }
    override func rightMouseDown(with event: NSEvent) { cancel() }
    override func flagsChanged(with event: NSEvent) { refresh() }
    override func keyDown(with event: NSEvent) { key(event.keyCode, down: true) }
    override func keyUp(with event: NSEvent) { key(event.keyCode, down: false) }

    /// 正在框（按下了、松开按压手指还在触控板上、双指在滑）
    var busy: Bool { from != nil || swipe != nil }

    /// 指针挪到 p（nil = 挪到别的屏幕上去了）
    func moved(_ p: NSPoint?) {
        guard !frozen, swipe == nil else { return }   // 双指滑着框的时候，指针是跟着手指挪过去的
        if floating != nil, let p { dragged(p); return }
        hover = p
        if p != nil { refresh() }   // 指针在别的屏幕上：这块没什么要变的
    }

    // MARK: 鼠标、触控板按下去拖、触摸屏单指拖
    // 触控板（和系统 ⇧⌘4 一样）：按下去就开始框，之后松开按压、换手指都行，触控板上还有手指就一直在框，全抬起来才算框好；
    // 没挪开（只是点一下）= 截那个窗口，也是手指抬起来才截

    func down(_ p: NSPoint) {
        guard !frozen, swipe == nil, floating == nil else { return }   // 松开按压后又按了一下：照样接着框
        from = clamp(p)
        to = from
        dragging = false
        if PinchGesture.fingersDown { DragLock.set(true) }   // 触控板按下的（鼠标不锁）
        refresh()
    }
    func dragged(_ p: NSPoint) {
        guard !frozen, swipe == nil, let a = from, let b = to else { return }
        let p = clamp(p)
        if spaceDown, dragging { from = NSPoint(x: a.x + p.x - b.x, y: a.y + p.y - b.y) }   // 按住空格：选区整个跟着挪
        to = p
        if !dragging, hypot(p.x - a.x, p.y - a.y) >= 4 { dragging = true }
        refresh()
    }
    func up(_ p: NSPoint) {
        guard !frozen, swipe == nil, from != nil, floating == nil else { return }
        dragged(p)
        guard !PinchGesture.fingersLifted else { finish(); return }
        // 松开了按压，手指还在触控板上：接着框，手指抬起来再算（抬起来 0.05 秒就算，以前要等 0.15 秒）。
        // 计时器放在 common 模式：启动台+ 自己的菜单开着时主线程在跟菜单，平常的计时器不走，手指抬起来也一直框着（2026-12-12）
        let t = Timer(timeInterval: 0.01, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }   // 框选层已经收了：计时器自己停
            guard PinchGesture.fingersLifted else { return }
            self.finish()
        }
        RunLoop.main.add(t, forMode: .common)
        floating = t
    }
    private func finish() {
        floating?.invalidate(); floating = nil
        if let s = sel, s.width >= 1, s.height >= 1 { onDone?(.area(whole(s))); return }
        // 没拖开 = 点了一下：截鼠标下面那个窗口；下面没有窗口（桌面）就截整个屏幕
        let p = to ?? from ?? .zero
        if let w = pickable.first(where: { $0.rect.contains(p) }) { onDone?(.window(w.id, w.rect)) } else { onDone?(.area(bounds)) }
    }
    private func clamp(_ p: NSPoint) -> NSPoint { NSPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY)) }
    /// 选区四条边对齐到整点：编辑界面、置顶都按整点摆图，零点几的选区截出来还要再缩放一下，看着发虚
    private func whole(_ r: NSRect) -> NSRect {
        let x0 = r.minX.rounded(), y0 = r.minY.rounded(), x1 = r.maxX.rounded(), y1 = r.maxY.rounded()
        return NSRect(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0))
    }

    // MARK: 触控板、触摸屏双指滑：不用按下去，从指针那儿开始框，指针跟着手指走，手指一离开就框好

    func scroll(_ e: NSEvent, at: NSPoint) {
        guard !frozen, TwoFinger.isSwipe(e) else { return }
        if e.phase.contains(.began) {
            guard from == nil else { return }   // 已经在用鼠标框了
            let p = clamp(at)   // 触控板：指针所在的地方；触摸屏：手指底下
            from = p
            to = p
            dragging = false
            swipe = p
            lastT = e.timestamp
        }
        guard var p = swipe else { return }
        if e.phase.contains(.began) || e.phase.contains(.changed) {
            let (d, _) = TwoFinger.step(e, dt: e.timestamp - lastT)
            lastT = e.timestamp
            p = clamp(NSPoint(x: p.x + d.dx, y: p.y + d.dy))
            swipe = p
            to = p
            if !dragging, let a = from, hypot(p.x - a.x, p.y - a.y) >= 4 { dragging = true }
            TwoFinger.warp(NSPoint(x: min(p.x, bounds.maxX - 1), y: min(p.y, bounds.maxY - 1)), in: self)
            refresh()
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            swipe = nil
            if let s = sel, s.width >= 4, s.height >= 4 { onDone?(.area(whole(s))); return }
            from = nil   // 只滑了一点点：当没框，接着选
            to = nil
            dragging = false
            hover = p
            refresh()
        }
    }

    func cancel() { floating?.invalidate(); floating = nil; onDone?(.cancel) }

    /// 框好了：不会再交第二次，选区定住（等编辑界面盖上来）；之后点、拖、滑、按键都不理（不会再锁拖动、开计时器、挪指针）
    func freeze() { frozen = true; onDone = nil; floating?.invalidate(); floating = nil }

    func key(_ code: UInt16, down: Bool) {
        guard !frozen else { return }
        guard down else { if code == 49 { spaceDown = false }; return }
        switch code {
        case 53: cancel()                               // Esc
        case 49 where from != nil: spaceDown = true     // 拖着的时候按住空格：挪选区
        case 36, 76, 49: if from == nil { onDone?(.key(hovered)) }   // 回车、小键盘回车、空格：还没开始框 = 截鼠标所在的窗口
        default: break
        }
    }
}

// MARK: - 一个问 AI 小窗口（可以同时开好几个，各问各的）

private final class AskWindow: NSObject, NSWindowDelegate {
    /// 打开时的大小：横着的长方形，宽:高 = √2:1（A4 纸横放），397×281（2026-12-11 加大一成），大屏幕上也是这么大；
    /// 这只是开始的大小，之后宽高都跟着内容（贴的图、回答）长
    static let size = NSSize(width: 397, height: (397 / 2.0.squareRoot()).rounded())
    let panel: AskPanel
    let session: AskSession
    var onClose: ((AskWindow) -> Void)?
    var test = false   // 自己电脑上测试开的（只关这种）
    var slot = 0       // 开在哪一格：0 贴着屏幕右边，1 在它左边
    private var userHeight: CGFloat = 0   // 自己拖过大小、点过绿灯后的高度：之后窗口只往高了长，不缩回去
    private var userSized = false         // 自己拖过大小、点过绿灯：宽度不再自动变
    private var fitting = false           // 正在按内容调大小（不算自己拖的）

    init(session s: AskSession, openSettings: @escaping () -> Void) {
        session = s
        // 正常的窗口：左上角红绿灯，⌘W 关、能缩进程序坞、能拖大小；标题栏透明，整块还是一片系统玻璃
        let w = AskPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel = w
        super.init()
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.contentMinSize = NSSize(width: 300, height: 150)
        w.isMovableByWindowBackground = true
        w.title = L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي")
        w.isFloatingPanel = true
        w.level = .floating
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.delegate = self
        let hc = NSHostingController(rootView: AskView(session: s) { [weak w] in
            w?.close()
            openSettings()
        })
        hc.sizingOptions = []
        w.isOpaque = false
        w.backgroundColor = .clear   // 背景由界面里的系统玻璃画
        s.onHeight = { [weak self] h in self?.fit(h) }
        w.contentViewController = hc
        w.setContentSize(Self.size)
        w.onPaste = { [weak s] in s?.paste() ?? false }
    }

    /// 窗口宽高都跟着内容长（右上角不动；2026-12-11 我要的）：内容超过打开时的高度，就一起往宽里、往下长，
    /// 一直是横着的长方形（宽:高 ≈ √2:1）；宽到屏幕一半（最多 760）就只往下长，最高到屏幕的八成半，再长就在里面上下滚。
    /// 宽只长不缩（免得字重新排、来回跳）；自己拖过大小、点过绿灯，宽就不再自动变
    private func fit(_ h: CGFloat) {
        let w = panel
        guard !fitting, !w.inLiveResize, !w.isMiniaturized else { return }
        let vis = (w.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let bar = w.frame.height - w.contentLayoutRect.height   // 标题栏那一条
        var f = w.frame
        var need = h + bar
        if !userSized {
            // 变宽以后字重新排、变矮：按「字占的面积不变」算出正好横着 √2:1 的宽度（标题栏、留白、输入框那几行不跟宽度变）
            let fixed = bar + 64, r = 2.0.squareRoot()
            let area = max(0, need - fixed) * f.width
            let ideal = (r * fixed + (2 * fixed * fixed + 4 * r * area).squareRoot()) / 2
            let newW = min(max(f.width, min(760, vis.width * 0.5)), max(f.width, ideal.rounded()))
            if newW - f.width > 1 {
                need = fixed + area / newW   // 先按面积估高度，字排好量出来再细调
                f.origin.x = max(vis.minX, min(f.maxX, vis.maxX) - newW)   // 右边不动、往左长（窗口靠屏幕右边放）
                f.size.width = newW
            }
        }
        let want = max(userHeight, Self.size.height, min(need, vis.height * 0.85))
        guard abs(f.height - want) > 1 || f.width != w.frame.width else { return }
        f.origin.y = max(vis.minY, f.maxY - want)
        f.size.height = want
        fitting = true
        w.setFrame(f, display: true, animate: w.isVisible)
        fitting = false
    }

    func windowWillClose(_ notification: Notification) {
        session.close()
        onClose?(self)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if !fitting { userHeight = panel.frame.height; userSized = true }
    }

    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        userHeight = newFrame.height
        userSized = true
        return true
    }
}

// MARK: - 小窗口：截图带进来的、搜索框里问的、空白的

final class AskAI: NSObject {
    static let shared = AskAI()
    var openSettings: (() -> Void)?
    private var windows: [AskWindow] = []   // 开着的小窗口：每问一次开一个新的，旧的不关
    /// 最多同时开几个（2026-12-11 从 3 个改成 2 个）
    static let maxWindows = 2

    /// 有问 AI 小窗口开着（这时 ⌘Q 不退出启动台+）
    var hasWindows: Bool { !windows.isEmpty }

    /// ⌥⌘W：问 AI 小窗口全关
    func closeAll() { for w in windows { w.panel.close() } }

    /// 截图编辑界面里点「问 AI」：画好的图带进一个新的小窗口（开满了就提示先关一个）
    func ask(png: Data) {
        if let app = AskApp.effective { AskApp.send(app, png: png, text: nil); return }
        guard windows.count < Self.maxWindows else {
            // 开满了：画好的截图别丢，放进剪贴板，关掉一个再 ⌘V 就能接着问
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(png, forType: .png)
            full(L("开满 \(Self.maxWindows) 个了，截图已拷贝：⌘W 关一个再 ⌘V", "Max \(Self.maxWindows) windows. Shot copied: ⌘W, then ⌘V",
                   "Máximo \(Self.maxWindows). Captura copiada: \u{2318}W y \u{2318}V", "\(Self.maxWindows) كحد أقصى. نُسخت اللقطة: \u{2066}⌘W\u{2069} ثم \u{2066}⌘V\u{2069}"))
            return
        }
        show(png)
    }

    /// ⇧⌘2 按下时：能不能开始框（没填 AI 接口也没选 AI App 就去设置；小窗开满了就说一声）
    func quickReady() -> Bool {
        if !AskStore.shared.config.ready {
            if AskApp.effective != nil { return true }
            openSettings?()
            return false
        }
        if windows.count >= Self.maxWindows { full(); return false }
        return true
    }

    /// ⇧⌘2 框好了（png 没有 = 没框，直接按的回车 / 空格）：填了 AI 接口就进 API 小窗（老用户的习惯），没填、选的是本机 AI App 就交给它
    func quick(png: Data?) {
        guard AskStore.shared.config.ready else {
            guard let app = AskApp.effective else { openSettings?(); return }
            if let png { AskApp.send(app, png: png, text: nil) } else {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: app.url, configuration: cfg, completionHandler: nil)
            }
            return
        }
        guard windows.count < Self.maxWindows else { full(); return }
        if let png { show(png) } else { open(AskSession()) }
    }

    /// 已经开满了：不再开新的，把开着的都摆到前面，在最近那个里说一声
    private func full(_ say: String? = nil) {
        NSSound.beep()
        NSApp.activate(ignoringOtherApps: true)
        for w in windows {
            if w.panel.isMiniaturized { w.panel.deminiaturize(nil) }
            w.panel.orderFront(nil)
        }
        guard let last = windows.last else { return }
        last.panel.makeKeyAndOrderFront(nil)
        last.session.note = say ?? L("最多开 \(Self.maxWindows) 个，⌘W 关掉一个再开",
                              "Max \(Self.maxWindows) windows. Close one with ⌘W",
                              "Máximo \(Self.maxWindows). Cierra una con \u{2318}W",
                              "\(Self.maxWindows) كحد أقصى. أغلق واحدة بـ \u{2066}⌘W\u{2069}")
    }

#if PERSONAL
    /// 自己电脑上测试用：开一个小窗口，带上这些文件，有 question 就直接发出去
    func openTest(files: [URL], question: String) {
        let s = AskSession()
        open(s)
        windows.last?.test = true
        s.add(files.compactMap { try? AskFile.load($0).get() })
        if !question.isEmpty { s.input = question; s.send() }
    }

    /// 带一张图、不打字直接发（测试通知 asknotext）
    func openTestImage(_ url: URL) {
        let s = AskSession()
        open(s)
        windows.last?.test = true
        if let d = try? Data(contentsOf: url), let img = AskImage.make(d) { s.pending = [img]; s.send() }
    }

    /// 只关测试开的小窗口
    func closeTests() { for w in windows where w.test { w.panel.close() } }

    /// 和在最近那个小窗口里按 ⌘V 一样
    func pasteTest() { _ = windows.last?.session.paste() }
#endif

    private func show(_ raw: Data) {
        guard let a = AskImage.make(raw) else { return }
        open(AskSession(images: [a]))
    }

    /// 搜索框里打的字直接问（没有截图）：弹小窗口马上发出去；没填接口就直接打开设置的「问 AI」一页
    /// via：这一次指定用哪个问（搜索结果里「问 AI」右边列表里挑的）：AskApp.apiID = API 小窗，App 的身份 = 那个 App；不给就用现在默认的
    func ask(_ text: String, via: String? = nil) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let app = via.map({ AskApp.find($0) }) ?? AskApp.effective { AskApp.send(app, png: nil, text: q); return }
        guard AskStore.shared.config.ready else { openSettings?(); return }
        guard windows.count < Self.maxWindows else { full(); return }
        let s = AskSession()
        open(s)
        s.input = q
        s.send()
    }

    /// 开一个新的小窗口（已经开着的照样留着）
    private func open(_ s: AskSession) {
        guard windows.count < Self.maxWindows else { full(); return }
        let aw = AskWindow(session: s) { [weak self] in self?.openSettings?() }
        aw.onClose = { [weak self] w in self?.windows.removeAll { $0 === w } }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let used = Set(windows.map(\.slot))
        aw.slot = (0..<Self.maxWindows).first { !used.contains($0) } ?? 0
        if let screen { aw.panel.setFrameTopLeftPoint(slot(aw.slot, on: screen)) }
        windows.append(aw)
        NSApp.activate(ignoringOtherApps: true)
        aw.panel.makeKeyAndOrderFront(nil)
    }

    /// 新窗口放哪（左上角）：开在鼠标所在的显示器，顶边紧贴菜单栏，靠屏幕右边（2026-12-11 我定的）：
    /// 第一格贴着屏幕右边，第二格挨在它左边；关掉一个，下次开的补回那一格。之后跟着内容变宽盖到旁边的也没关系
    private func slot(_ i: Int, on screen: NSScreen) -> NSPoint {
        let vis = screen.visibleFrame, w = AskWindow.size.width, gap: CGFloat = 4
        let x = vis.maxX - gap - w - CGFloat(i) * (w + gap)
        return NSPoint(x: max(vis.minX + gap, x), y: vis.maxY)
    }
}

// MARK: - 交给本机装的 AI App（Claude、ChatGPT、豆包等）

/// 设置里「用什么问」选了本机的 AI App：截图 / 打的字放进剪贴板，打开那个 App，替人按一下 ⌘V（打的字再按一下回车发出去）。
/// 不挑 App，对话框能贴图就行；没给「辅助功能」权限时只打开 App，要自己按 ⌘V
enum AskApp {
    struct Found: Identifiable, Hashable { let id: String; let name: String; let url: URL }

    /// 常见的 AI App（按 App 名字认，小写）；不在这里面的用「其他 App…」自己挑
    private static let known: Set<String> = [
        "claude", "chatgpt", "gemini", "google gemini", "copilot", "microsoft copilot", "perplexity", "grok",
        "le chat", "meta ai", "poe",
        "豆包", "doubao", "通义", "通义千问", "千问", "qwen", "qianwen", "tongyi",   // 国内的只认豆包、通义 / 千问（2026-12-12 定的），别的用「其他 App…」
    ]

    /// 本机装了哪些常见的 AI App（只看两个「应用程序」文件夹）
    static func installed() -> [Found] {
        let fm = FileManager.default
        var out: [Found] = [], seen = Set<String>()
        for dir in ["/Applications", fm.homeDirectoryForCurrentUser.path + "/Applications"] {
            for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".app") {
                let url = URL(fileURLWithPath: dir + "/" + f)
                guard let b = Bundle(url: url), let id = b.bundleIdentifier, !id.lowercased().contains("macpaw"), !seen.contains(id) else { continue }
                let names = [String(f.dropLast(4)), b.infoDictionary?["CFBundleName"] as? String, b.infoDictionary?["CFBundleDisplayName"] as? String, name(url)]
                guard names.contains(where: { known.contains(($0 ?? "").lowercased()) }) else { continue }
                seen.insert(id)
                out.append(Found(id: id, name: name(url), url: url))
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 访达里显示的名字（不带 .app）
    static func name(_ url: URL) -> String {
        let n = FileManager.default.displayName(atPath: url.path)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    /// 设置里「用什么问」记的：apiID = 指定用 API 小窗；空 = 没挑过（自动：接口填好了用 API 小窗，没填就交给本机装的 AI App）；别的是 App 的身份
    static let apiID = "api"

    /// 设置里挑定的那个 App（没挑、挑的是 API 小窗、或者已经卸载了就是 nil）
    static var current: Found? { find(AppSettings.shared.data.askApp) }

    /// 现在实际交给哪个 App 问（nil = API 小窗）。没挑过、接口也没填好时自动用本机装的第一个常见 AI App（2026-12-16 定的：没有密钥的人不用先去设置）
    static var effective: Found? {
        let id = AppSettings.shared.data.askApp
        if let a = find(id) { return a }
        if id == apiID || AskStore.shared.config.ready { return nil }
        if seen == nil { seen = installed() }
        return seen?.first { FileManager.default.fileExists(atPath: $0.url.path) }
    }
    /// 本机装的常见 AI App 记一份（扫「应用程序」要几十毫秒）：打开启动台、打开设置里这一页时跟着更新。只在主线程用
    private static var seen: [Found]?
    static func remember(_ list: [Found]) { seen = list }

    /// 设置、向导里「用什么问」那个选择框：显示现在实际用的（没挑过时是自动用的那个）；"?" = 其他 App…（弹出来挑，挑好才换）
    static func choice(_ settings: AppSettings) -> Binding<String> {
        Binding(get: { effective?.id ?? apiID },
                set: { v in if v == "?" { pick { settings.data.askApp = $0 } } else { settings.data.askApp = v } })
    }
    static func find(_ id: String) -> Found? {
        guard !id.isEmpty, id != apiID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return Found(id: id, name: name(url), url: url)
    }

    /// 「其他 App…」：从「应用程序」文件夹里挑一个
    static func pick(_ done: @escaping (String) -> Void) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.prompt = L("用它问", "Ask with This App", "Preguntar con esta app", "اسأل بهذا التطبيق")
        p.begin { r in
            guard r == .OK, let u = p.url, let id = Bundle(url: u)?.bundleIdentifier else { return }
            done(id)
        }
    }

    fileprivate static var job = 0   // 连着问两次，前一次还没贴的不贴了

    /// 图（或字）放进剪贴板 → 打开 App → 等它到最前面 → ⌘V；字再回车发出去
    static func send(_ app: Found, png: Data?, text: String?) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png {
            pb.setData(png, forType: .png)
            if let tiff = NSImage(data: png)?.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        } else if let text {
            pb.setString(text, forType: .string)
        }
        job += 1
        let mine = job
        let stamp = pb.changeCount   // 等 App 出来的这一会儿里人又拷了别的：不贴了，免得把别的东西发给 AI
        let t0 = Date()
        trace?("开始 \(app.id)")
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: app.id)   // 让它能到最前面（截图编辑界面收起后启动台+ 自己不在前台）
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: cfg) { _, err in
            DispatchQueue.main.async {
                trace?("打开完成")
                if err != nil { NSSound.beep(); return }
                guard AXIsProcessTrusted() else { return }
                let w = Waiter(id: app.id, job: mine, t0: t0) {
                    guard NSPasteboard.general.changeCount == stamp else { Store.log("问 AI：等 App 出来时剪贴板换了内容，没有替人粘贴"); return }
                    if dryRun { trace?(String(format: "该贴了（试跑，没按 ⌘V）%.2f 秒", Date().timeIntervalSince(t0))); return }
                    key(9, .maskCommand)   // ⌘V
                    trace?(String(format: "粘贴 %.2f 秒", Date().timeIntervalSince(t0)))
                    guard png == nil, let text else { return }
                    // 打的字：等字真的进了输入框再回车（最多 1.5 秒）
                    enterWhenIn(app.id, text: text, job: mine, stamp: stamp, until: Date().addingTimeInterval(1.5))
                }
                waitQueue.async { w.tick() }
            }
        }
    }

    /// 测试用：每一步写一行（测试通知 asksend）；dryRun = 走到要贴那一步就停，不按 ⌘V
    static var trace: ((String) -> Void)?
    static var dryRun = false
    /// 看 App 界面要跨进程问，App 刚启动时一问要等好一会儿：放后台，不卡启动台+
    private static let waitQueue = DispatchQueue(label: "qidongtai.askapp.wait", qos: .userInitiated)

    /// 等 App 的输入框能用了就粘贴，不死等（2026-12-16 我定的）：每 0.05 秒看一次——
    /// 到了最前面、窗口出来了、输入框里有光标就贴（豆包、千问、Claude 这类网页做的 App 要先打开它的无障碍信息才看得到输入框）；
    /// 光标不在输入框里（Gemini 打开时就这样）就在窗口里找输入框，把光标放进去；实在认不出输入框，窗口出来 4 秒后照样贴；
    /// 窗口 30 秒还没出来、出来 10 秒还没好、或者人切走了，就不贴，图留在剪贴板里
    private final class Waiter {
        let id: String, job: Int, t0: Date
        let fire: () -> Void
        var ax: AXUIElement?
        var winAt: Date?
        var nudged = false
        var lastLook = Date.distantPast
        var lastAX = Date.distantPast
        var wasFront = false
        var lastRole = ""
        var turnedOn = false   // 这次替它打开了「增强的无障碍界面」，贴完要关回去
        init(id: String, job: Int, t0: Date, fire: @escaping () -> Void) { self.id = id; self.job = job; self.t0 = t0; self.fire = fire }

        /// 在 waitQueue 上跑
        func tick() {
            guard job == AskApp.job else { done(); return }
            let now = Date()
            // App 启动慢的（电脑忙时网页做的 App 要十来秒）等窗口最多 30 秒；窗口出来以后等输入框最多 10 秒
            if now.timeIntervalSince(t0) > 30 || winAt.map({ now.timeIntervalSince($0) > 10 }) == true {
                DispatchQueue.main.async { Store.log("问 AI：等 \(self.id) 的输入框没等到，没有替人粘贴（截图还在剪贴板里，可以自己 ⌘V）") }
                AskApp.trace?("超时")
                done()
                return
            }
            if step(now) {
                DispatchQueue.main.async { self.fire() }
                // 贴完、回车完再把「增强的无障碍界面」关回去（一直开着，有的 App 拖窗口、动画会变慢）
                AskApp.waitQueue.asyncAfter(deadline: .now() + 2.5) { self.done() }
                return
            }
            AskApp.waitQueue.asyncAfter(deadline: .now() + 0.05) { self.tick() }
        }

        private func done() {
            guard turnedOn, let ax else { return }
            turnedOn = false
            AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }

        /// true = 可以贴了（由 tick 回主线程贴）
        private func step(_ now: Date) -> Bool {
            guard let ra = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { return false }
            let pid = ra.processIdentifier
            if ax == nil {
                let e = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(e, 0.25)
                ax = e
            }
            guard let ax else { return false }
            // 窗口出来之前什么都不碰：这时打开下面的开关，网页做的 App 启动要慢好几秒
            guard AskApp.hasWindow(pid) else { return false }
            if winAt == nil { winAt = now; AskApp.trace?(String(format: "窗口 %.2f 秒", now.timeIntervalSince(t0))) }
            // 网页做的 App（Electron、Chromium 这类）平时不把界面告诉系统，打开以后才认得出输入框；刚启动时打开会没生效，每半秒再开一次。
            // 「增强的无障碍界面」是读屏软件用的开关：本来就开着（用读屏的人）就不动它，是这里开的贴完关回去
            if now.timeIntervalSince(lastAX) > 0.5 {
                lastAX = now
                AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                if !turnedOn, (AskApp.attr(ax, "AXEnhancedUserInterface") as? Bool) != true {
                    if AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) == .success { turnedOn = true }
                } else if turnedOn {
                    AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                }
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                // 窗口出来了还没到前面：叫它一次（人自己切走了就不再抢）
                if !nudged, now.timeIntervalSince(winAt!) > 0.3 { nudged = true; ra.activate() }
                return false
            }
            if !wasFront { wasFront = true; AskApp.trace?(String(format: "到最前面 %.2f 秒", now.timeIntervalSince(t0))) }
            let f = AskApp.focused(ax)
            if AskApp.trace != nil {
                let r = f.map { (AskApp.attr($0, kAXRoleAttribute) as? String ?? "?") + "/" + (AskApp.attr($0, kAXSubroleAttribute) as? String ?? "") } ?? "无"
                if r != lastRole { lastRole = r; AskApp.trace?(String(format: "光标在 %@ %.2f 秒", r, now.timeIntervalSince(t0))) }
            }
            if let f, AskApp.isInput(f) {
                AskApp.trace?(String(format: "输入框有光标 %.2f 秒", now.timeIntervalSince(t0)))
                return true
            }
            // 光标不在输入框里：隔一会儿在窗口里找输入框，把光标放进去
            if now.timeIntervalSince(lastLook) > 0.5 {
                lastLook = now
                let w = AskApp.attr(ax, kAXFocusedWindowAttribute) ?? AskApp.attr(ax, kAXMainWindowAttribute)
                if let w, CFGetTypeID(w) == AXUIElementGetTypeID(), let box = AskApp.findInput(w as! AXUIElement) {
                    AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                    AskApp.trace?(String(format: "把光标放进输入框 %.2f 秒", now.timeIntervalSince(t0)))
                }
            }
            if now.timeIntervalSince(winAt!) > 4 {
                AskApp.trace?("认不出输入框，照样贴")
                return true
            }
            return false
        }
    }

    /// 打的字进了输入框（输入框里的字有它）就回车；认不出就到点回车
    private static func enterWhenIn(_ id: String, text: String, job mine: Int, stamp: Int, until: Date) {
        waitQueue.asyncAfter(deadline: .now() + 0.05) {
            guard mine == job, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id,
                  NSPasteboard.general.changeCount == stamp else { return }
            var inBox = false
            if let ra = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
               let f = focused(AXUIElementCreateApplication(ra.processIdentifier)),
               let v = attr(f, kAXValueAttribute) as? String {
                inBox = v.contains(String(text.prefix(12)))
            }
            if inBox || Date() > until {
                key(36, [])   // 回车
                trace?(inBox ? "字进去了，回车" : "认不出字进没进去，到点回车")
            } else {
                enterWhenIn(id, text: text, job: mine, stamp: stamp, until: until)
            }
        }
    }

    fileprivate static func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    fileprivate static func focused(_ app: AXUIElement) -> AXUIElement? {
        guard let f = attr(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        return (f as! AXUIElement)
    }
    /// 能打字的地方：文本框、多行文本、带输入的下拉框
    fileprivate static func isInput(_ e: AXUIElement) -> Bool {
        let role = attr(e, kAXRoleAttribute) as? String ?? ""
        guard role == kAXTextAreaRole || role == kAXTextFieldRole || role == kAXComboBoxRole else { return false }
        var ok: DarwinBoolean = false
        AXUIElementIsAttributeSettable(e, kAXValueAttribute as CFString, &ok)
        return ok.boolValue || role == kAXTextAreaRole
    }
    /// 窗口里第一个能打字的地方：最多看 1200 个元素、花 0.15 秒（App 刚启动时很忙，一个个问很慢，别把等它的整个过程拖住）
    fileprivate static func findInput(_ root: AXUIElement) -> AXUIElement? {
        var queue = [root], i = 0
        let end = Date().addingTimeInterval(0.15)
        while i < queue.count, i < 1200, Date() < end {
            let e = queue[i]
            i += 1
            if isInput(e) { return e }
            if let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] { queue += kids }
        }
        return nil
    }
    /// 这个进程有没有摆在屏幕上的普通窗口（不算菜单栏图标、小浮窗）
    fileprivate static func hasWindow(_ pid: pid_t) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains {
            guard ($0[kCGWindowOwnerPID as String] as? pid_t) == pid, ($0[kCGWindowLayer as String] as? Int) == 0,
                  let b = $0[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return (b["Width"] ?? 0) > 200 && (b["Height"] ?? 0) > 150
        }
    }

    private static func key(_ code: CGKeyCode, _ flags: CGEventFlags) {
        let src = CGEventSource(stateID: .privateState)
        guard let d = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true),
              let u = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false) else { return }
        d.flags = flags
        u.flags = flags
        d.post(tap: .cgSessionEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { u.post(tap: .cgSessionEventTap) }
    }
}

// MARK: - 设置 →「问 AI」一页

/// 设置 →「问 AI」一页（2026-12-12 从「搜索」里分出来单独一页）：开关、⇧⌘2、用什么问；用 API 小窗时下面是服务、密钥、模型（Claude 一直联网搜索，不给开关）
struct AskSettings: View {
    @ObservedObject var settings: AppSettings
    let controller: Controller
    @ObservedObject private var store = AskStore.shared
    @State private var apps: [AskApp.Found] = []

    private var useApp: Bool { AskApp.effective != nil }
    /// 没挑过，是自动用的本机 App（接口还没填）
    private var auto: Bool { useApp && AskApp.current == nil }
    /// 动过下面 API 小窗的设置 = 就是要用它：「用什么问」定成 API 小窗，不然换服务、清掉密钥重贴的半路接口一时没配好，
    /// 自动换成本机 App，填的地方跟着不见了
    private func pin() { if settings.data.askApp.isEmpty { settings.data.askApp = AskApp.apiID } }
    private func edit<T>(_ k: WritableKeyPath<AskConfig, T>) -> Binding<T> {
        Binding(get: { store.config[keyPath: k] }, set: { pin(); store.config[keyPath: k] = $0 })
    }
    private var service: Binding<AskService> {
        Binding(get: { store.config.kind }, set: { pin(); store.config.switchTo($0) })
    }

    var body: some View {
        Section {
            Toggle(isOn: $settings.data.askOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي"))
                    Text(L("截图后点「问 ✦ AI」（⌘1），或在搜索框里打字后选「问 AI」",
                           "After a screenshot, click Ask ✦ AI (⌘1), or type in the search field and choose Ask AI",
                           "Tras una captura, haz clic en Pregunta ✦ IA (⌘1), o escribe en la búsqueda y elige Preguntar a la IA",
                           "بعد لقطة الشاشة انقر «اسأل ✦ الذكاء» (\u{2066}⌘1\u{2069})، أو اكتب في حقل البحث واختر «اسأل الذكاء الاصطناعي»"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if settings.data.askOn {
                LabeledContent {
                    HotKeyRecorder(settings: settings, controller: controller, code: \.askHotCode, mods: \.askHotMods, defCode: 19, defMods: shiftKey | cmdKey)
                } label: {
                    Text(L("快捷键", "Shortcut", "Atajo", "الاختصار"))
                    Text(L("框一块屏幕直接问，不经过截图编辑；填好 API 时进 API 小窗", "Drag a box on the screen and ask right away, skipping the screenshot editor; uses the API window once it’s set up", "Arrastra un recuadro y pregunta directamente, sin pasar por el editor; usa la ventana de API si está configurada", "اسحب مربعًا على الشاشة واسأل مباشرة دون المرور بمحرّر اللقطة؛ ويستخدم نافذة API عند إعدادها"))
                }
                Picker(selection: AskApp.choice(settings)) {
                    Text(L("API 小窗", "API window", "Ventana de API", "نافذة API")).tag(AskApp.apiID)
                    ForEach(apps) { Text($0.name).tag($0.id) }
                    if let a = AskApp.effective, !apps.contains(where: { $0.id == a.id }) { Text(a.name).tag(a.id) }
                    Divider()
                    Text(L("其他 App…", "Other App…", "Otra app…", "تطبيق آخر…")).tag("?")
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("用什么问", "Ask with", "Preguntar con", "اسأل باستخدام"))
                        if useApp {
                            Text(auto ? L("还没填 API，先用它。截图贴进它的对话框，你接着打字问；搜索框里打的字直接发出去。会占用剪贴板",
                                          "No API set up yet, so this app is used. The screenshot is pasted into its chat for you to type your question; text from the search field is sent right away. Uses the clipboard",
                                          "Aún no hay API configurada, así que se usa esta app. La captura se pega en su chat para que escribas la pregunta; el texto de la búsqueda se envía al momento. Usa el portapapeles",
                                          "لم تُضبط واجهة API بعد، لذا يُستخدم هذا التطبيق. تُلصق لقطة الشاشة في محادثته لتكتب سؤالك؛ والنص من حقل البحث يُرسل فورًا. يستخدم الحافظة")
                                      : L("截图贴进它的对话框，你接着打字问；搜索框里打的字直接发出去。会占用剪贴板",
                                          "The screenshot is pasted into its chat for you to type your question; text from the search field is sent right away. Uses the clipboard",
                                          "La captura se pega en su chat para que escribas la pregunta; el texto de la búsqueda se envía al momento. Usa el portapapeles",
                                          "تُلصق لقطة الشاشة في محادثته لتكتب سؤالك؛ والنص من حقل البحث يُرسل فورًا. يستخدم الحافظة"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .onAppear { apps = AskApp.installed(); AskApp.remember(apps) }
                if !useApp {
                    Picker(L("服务", "Service", "Servicio", "الخدمة"), selection: service) {
                        ForEach(AskService.allCases) { Text($0.name).tag($0) }
                    }
                    if store.config.kind == .claude, ClaudeLogin.antPath != nil {   // 没装 ant 的电脑不出现「用什么连」，只有密钥
                        Picker(L("用什么连", "Connect with", "Conectar con", "الاتصال عبر"), selection: edit(\.login)) {
                            Text(L("密钥", "API key", "Clave de API", "مفتاح الواجهة")).tag(false)
                            Text(L("Claude 登录（不用密钥）", "Claude sign-in (no key)", "Inicio de sesión de Claude (sin clave)", "تسجيل الدخول إلى Claude (بلا مفتاح)")).tag(true)
                        }
                    }
                    if store.config.useLogin {
                        ClaudeLoginRow()
                    } else {
                        if store.config.kind == .custom {
                            TextField(L("接口地址", "API address", "Dirección de la API", "عنوان الواجهة"), text: edit(\.baseURL), prompt: Text(verbatim: "https://…/v1"))
                        }
                        LabeledContent {
                            HStack(spacing: 8) {
                                SecureField("", text: edit(\.apiKey), prompt: Text("")).labelsHidden()
                                if let page = store.config.kind.keyPage {
                                    Button(L("去申请…", "Get a Key…", "Obtener clave…", "الحصول على مفتاح…")) { NSWorkspace.shared.open(page) }
                                }
                            }
                        } label: {
                            Text(L("密钥", "API key", "Clave de API", "مفتاح الواجهة"))
                        }
                    }
                    TextField(L("模型", "Model", "Modelo", "النموذج"), text: edit(\.model), prompt: Text(verbatim: store.config.kind.model))
                }
            }
        } footer: {
            if settings.data.askOn && !useApp && store.config.useLogin {
                Text(L("用 ant 在浏览器里授权一次，之后自己续期",
                       "Authorize once in the browser with ant; it renews itself",
                       "Autoriza una vez en el navegador con ant y la sesión se renueva sola",
                       "امنح الإذن مرة واحدة في المتصفح عبر ant، ويتجدد تسجيل الدخول تلقائيًا"))
                    .font(.footnote).foregroundStyle(.secondary)
            } else if settings.data.askOn && !useApp && store.config.kind == .custom {
                Text(L("填兼容 OpenAI 的接口地址（一般到 /v1），模型要能看图",
                       "Use an OpenAI-compatible address (usually ending in /v1) and a model that accepts images",
                       "Usa una dirección compatible con OpenAI (normalmente termina en /v1) y un modelo que acepte imágenes",
                       "استخدم عنوانًا متوافقًا مع OpenAI (ينتهي عادةً بـ ‎/v1) ونموذجًا يقبل الصور"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// 设置里「Claude 登录」那一行：登没登录、登的哪个组织和工作区，右边一个登录按钮
struct ClaudeLoginRow: View {
    @State private var status = ""
    @State private var ok = false
    @State private var everIn = false     // 登录过（过期了按钮写「重新登录」）
    @State private var busy = false

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small) }
                Button(everIn ? L("重新登录…", "Sign In Again…", "Volver a iniciar sesión…", "إعادة تسجيل الدخول…") : L("登录…", "Sign In…", "Iniciar sesión…", "تسجيل الدخول…"), action: signIn)
                    .disabled(busy || ClaudeLogin.antPath == nil)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Claude 登录", "Claude sign-in", "Inicio de sesión de Claude", "تسجيل الدخول إلى Claude"))
                if !status.isEmpty {
                    Text(status).font(.footnote).foregroundStyle(ok ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange)).textSelection(.enabled)
                }
            }
        }
        .onAppear(perform: check)
    }

    private func check() {
        guard ClaudeLogin.antPath != nil else { return show(.failure(.init(text: ClaudeLogin.noAnt))) }
        ClaudeLogin.token { r in DispatchQueue.main.async { show(r) } }
    }

    private func signIn() {
        busy = true
        ok = true
        status = L("在浏览器里选好组织和工作区，点授权…", "In the browser, pick the organization and workspace, then authorize…", "En el navegador, elige la organización y el espacio de trabajo y autoriza…", "في المتصفح اختر المؤسسة ومساحة العمل ثم امنح الإذن…")
        ClaudeLogin.signIn { r in
            busy = false
            show(r)
        }
    }

    private func show(_ r: Result<ClaudeLogin.Info, AskAPI.Failure>) {
        switch r {
        case .success(let i):
            ok = true
            everIn = true
            let ws = i.workspace.isEmpty ? L("没选工作区", "no workspace", "sin espacio de trabajo", "بلا مساحة عمل") : L("工作区 ", "workspace ", "espacio de trabajo ", "مساحة العمل ") + i.workspace
            status = L("已登录：", "Signed in: ", "Sesión iniciada: ", "تم تسجيل الدخول: ") + i.org + " · " + ws
        case .failure(let f):
            ok = false
            if f.text == ClaudeLogin.expired {
                everIn = true
                status = L("登录过期了，点右边「重新登录」", "Sign-in expired. Click Sign In Again", "La sesión caducó. Haz clic en Volver a iniciar sesión", "انتهت صلاحية تسجيل الدخول. انقر إعادة تسجيل الدخول")
            } else {
                everIn = false
                status = f.text
            }
        }
    }
}
