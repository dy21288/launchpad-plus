// 问 AI：按快捷键框选截图补一句提问（不框直接回车 / 空格 = 不截图打字问），或在搜索框里打字直接问（小窗口里 ⌘V 贴图、拖图进来一起问），
// 发给自己填的 AI 接口，答案显示在小窗口里；小窗口可以同时开好几个
import AppKit
import SwiftUI
import Carbon
import ScreenCaptureKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

// MARK: - 接口的设置（单独一个文件，只有自己能读；不进排列和设置的备份）

struct AskConfig: Codable, Equatable {
    var baseURL = ""             // 接口地址（自己填，没有默认的）
    var apiKey = ""
    var login = false            // Claude 用 ant 登录代替密钥（登录一次，之后自己续期）
    var model = ""               // 模型名（自己填）
    var web = false              // 联网搜索（Claude 的接口直接支持；其他服务要选自带联网的模型）
    var question = ""            // 不打字直接回车时问的那句，不填用默认的

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = AskConfig()
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? def.baseURL
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? def.apiKey
        login = try c.decodeIfPresent(Bool.self, forKey: .login) ?? def.login
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? def.model
        web = try c.decodeIfPresent(Bool.self, forKey: .web) ?? def.web
        question = try c.decodeIfPresent(String.self, forKey: .question) ?? def.question
    }

    static var defaultQuestion: String { L("认真分析回答", "Analyze this carefully and answer", "Analiza esto con cuidado y responde", "حلّل هذا بعناية وأجب") }

    /// 地址是 Anthropic 的（或用 Claude 登录）就按 Claude 的写法发，其他都按 OpenAI 兼容的写法发（ChatGPT、Gemini、DeepSeek 等都支持）
    /// 选了 Claude 登录、这台电脑也装了 ant 才算用登录；没装 ant 就照常用地址和密钥
    var useLogin: Bool { login && ClaudeLogin.antPath != nil }
    var isClaude: Bool { useLogin || baseURL.lowercased().contains("anthropic") }
    var useModel: String { model.trimmingCharacters(in: .whitespaces) }
    var useQuestion: String { let q = question.trimmingCharacters(in: .whitespaces); return q.isEmpty ? Self.defaultQuestion : q }
    /// 地址、密钥、模型三样都填了才能问；用 Claude 登录的只要填模型（登没登录问的时候再说）
    var ready: Bool {
        if useLogin { return !useModel.isEmpty }
        return !baseURL.trimmingCharacters(in: .whitespaces).isEmpty && !apiKey.trimmingCharacters(in: .whitespaces).isEmpty && !useModel.isEmpty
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
    static var expired: String { L("Claude 登录过期了：到 设置 → 搜索 →「问 AI」点「重新登录」", "Your Claude sign-in has expired. In Settings → Search → Ask AI, click Sign In Again", "Tu sesión de Claude ha caducado. En Ajustes → Búsqueda → Preguntar a la IA, haz clic en Volver a iniciar sesión", "انتهت صلاحية تسجيل الدخول إلى Claude. في الإعدادات ← البحث ← اسأل الذكاء الاصطناعي انقر إعادة تسجيل الدخول") }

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
        var base = token != nil ? "https://api.anthropic.com" : cfg.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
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
                parts.append(["type": "text", "text": words(t) { $0.pdf != nil }])
                return ["role": "user", "content": parts]
            }
            body = ["model": cfg.useModel, "max_tokens": 16000, "system": system, "messages": msgs]
            if cfg.web { body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": 5]] }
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
                parts.append(["type": "text", "text": words(t, skip: scan)])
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
            guard !imgs.isEmpty || !fs.isEmpty else { return }   // 没写字也没有图、文件：不发
            q = cfg.useQuestion                                 // 只有图、文件：问默认那句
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
        note = L("已拷贝", "Copied", "Copiado", "تم النسخ")
    }

    /// AI 写的文件：存进「下载」，在访达里选中
    func save(_ f: AskOutFile) {
        do {
            let url = try f.saveToDownloads()
            NSWorkspace.shared.activateFileViewerSelecting([url])
            error = ""
            note = L("已存到「下载」：", "Saved to Downloads: ", "Guardado en Descargas: ", "حُفظ في التنزيلات: ") + url.lastPathComponent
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
                        Text(L("到 设置 → 搜索 →「问 AI」填上自己的接口地址、密钥和模型", "In Settings → Search → Ask AI, enter your own API address, key and model", "En Ajustes → Búsqueda → Preguntar a la IA, introduce tu dirección, clave y modelo", "في الإعدادات ← البحث ← اسأل الذكاء الاصطناعي أدخل العنوان والمفتاح والنموذج"))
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
                                    Text(t.text).font(.callout).foregroundStyle(.secondary)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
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

// MARK: - 框选屏幕上的一块（自己画，按下快捷键马上出来）

private final class SelectPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SelectView: NSView {
    enum Pick { case area(NSRect), text, cancel }   // 框了一块（这块屏幕里的坐标）/ 不截图直接打字问 / 取消
    var onDone: ((Pick) -> Void)?
    private var from: NSPoint?
    private var to: NSPoint?
    private var hover: NSPoint?   // 还没按下时鼠标在哪
    private var area: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var sel: NSRect? {
        guard let a = from, let b = to else { return nil }
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// 样子照系统的 ⌘⇧4：屏幕不变暗，框出来的那块盖一层淡淡的灰、描一圈细边（里面的内容照样看得清），十字线旁边标数字
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.01).setFill()   // 几乎看不见，只为了让这层接得到鼠标
        bounds.fill()
        if let s = sel, s.width >= 1, s.height >= 1 {
            NSColor(white: 0.5, alpha: 0.22).setFill()
            NSBezierPath(rect: s).fill()
            let edge = NSBezierPath(rect: s.insetBy(dx: 0.5, dy: 0.5))
            edge.lineWidth = 1
            NSColor(white: 1, alpha: 0.75).setStroke()
            edge.stroke()
        }
        guard let m = to ?? hover else { return }
        let a: Int, b: Int
        if let s = sel { a = Int(s.width); b = Int(s.height) } else {
            let w = window?.frame ?? .zero
            a = Int(w.minX + m.x); b = Int((NSScreen.screens.first?.frame.height ?? w.maxY) - (w.minY + m.y))
        }
        let shadow = NSShadow()
        // 数字跟着深浅色：浅色模式黑字、深色模式白字，外面描一圈反色，压在什么背景上都看得清
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        shadow.shadowColor = (dark ? NSColor.black : NSColor.white).withAlphaComponent(0.85)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = .zero
        let text = NSAttributedString(string: "\(a)\n\(b)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: dark ? NSColor.white : NSColor.black, .shadow: shadow])
        let size = text.size()
        var at = NSPoint(x: m.x + 9, y: m.y - 9 - size.height)
        if at.x + size.width > bounds.maxX { at.x = m.x - 9 - size.width }
        if at.y < bounds.minY { at.y = m.y + 9 }
        text.draw(at: at)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: bounds, options: [.activeAlways, .cursorUpdate, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        hover = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) { hover = nil; needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
        from = convert(event.locationInWindow, from: nil)
        to = from
    }
    override func mouseDragged(with event: NSEvent) {
        to = convert(event.locationInWindow, from: nil)
        NSCursor.crosshair.set()
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) { onDone?(sel.map { .area($0) } ?? .cancel) }
    override func rightMouseDown(with event: NSEvent) { onDone?(.cancel) }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onDone?(.cancel)                            // Esc
        case 36, 76, 49: if from == nil { onDone?(.text) }   // 回车、小键盘回车、空格：还没开始框 = 不截图，直接打开小窗口打字问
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

// MARK: - 快捷键 → 截图 → 小窗口

final class AskAI: NSObject {
    static let shared = AskAI()
    var openSettings: (() -> Void)?
    private var capturing = false
    private var selectPanels: [NSPanel] = []
    private var windows: [AskWindow] = []   // 开着的小窗口：每按一次快捷键开一个新的，旧的不关
    /// 最多同时开几个（2026-12-11 从 3 个改成 2 个）
    static let maxWindows = 2

    /// 有问 AI 小窗口开着（这时 ⌘Q 不退出启动台+）
    var hasWindows: Bool { !windows.isEmpty }

    /// ⌥⌘W：问 AI 小窗口全关
    func closeAll() { for w in windows { w.panel.close() } }

    /// 启动台+ 不在前台时系统不让它改鼠标指针：先跟系统说一声，框选时才显示得出十字线
    private static let cursorInBackground: Void = {
        typealias ConnFn = @convention(c) () -> Int32
        typealias SetFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let c = dlsym(sky, "SLSMainConnectionID"), let f = dlsym(sky, "SLSSetConnectionProperty") else { return }
        let conn = unsafeBitCast(c, to: ConnFn.self)()
        _ = unsafeBitCast(f, to: SetFn.self)(conn, conn, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()

    /// 按了快捷键：自己马上画出框选的十字线（不等系统的截图工具启动）；框好了截下那一块、弹一个新的小窗口；
    /// 不框直接按回车或空格 = 不截图，弹一个打字问的小窗口；Esc、右键、没拖开 = 取消
    func start() {
        guard !capturing else { return }
        guard windows.count < Self.maxWindows else { full(); return }
        capturing = true
        _ = Self.cursorInBackground
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let w = SelectPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.isReleasedWhenClosed = false
            w.acceptsMouseMovedEvents = true
            let v = SelectView(frame: NSRect(origin: .zero, size: screen.frame.size))
            let origin = screen.frame.origin
            v.onDone = { [weak self] p in self?.picked(p, origin: origin) }
            w.contentView = v
            w.setFrame(screen.frame, display: true)
            selectPanels.append(w)
            if screen.frame.contains(mouse) { w.makeKeyAndOrderFront(nil); w.makeFirstResponder(v) } else { w.orderFrontRegardless() }
        }
        NSCursor.crosshair.set()
    }

    /// 框选层收掉；框了一块就截下来，按了回车 / 空格就直接开打字问的小窗口
    private func picked(_ p: SelectView.Pick, origin: NSPoint) {
        selectPanels.forEach { $0.close() }
        selectPanels = []
        NSCursor.arrow.set()
        switch p {
        case .cancel:
            capturing = false
        case .text:
            capturing = false
            openText()
        case .area(let r):
            selected(r.offsetBy(dx: origin.x, dy: origin.y))
        }
    }

    /// 框好了（rect 是屏幕坐标）：等画面刷新一下（框选层已经收掉）再截
    private func selected(_ rect: NSRect) {
        guard rect.width >= 5, rect.height >= 5 else { capturing = false; return }
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let cg = CGRect(x: rect.minX, y: primary - rect.maxY, width: rect.width, height: rect.height)   // 系统截图用左上角为原点的坐标
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            SCScreenshotManager.captureImage(in: cg) { [weak self] image, error in
                let data = image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.capturing = false
                    if let data, !data.isEmpty { self.show(data); return }
                    Store.log("截图问 AI：截图失败 \(error?.localizedDescription ?? "")")
                    if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }   // 多半是没给「录屏与系统录音」权限
                }
            }
        }
    }

    /// 不截图，开一个打字问的小窗口
    func openText() { open(AskSession()) }

    /// 已经开满了：不再开新的，把开着的都摆到前面，在最近那个里说一声
    private func full() {
        NSSound.beep()
        NSApp.activate(ignoringOtherApps: true)
        for w in windows {
            if w.panel.isMiniaturized { w.panel.deminiaturize(nil) }
            w.panel.orderFront(nil)
        }
        guard let last = windows.last else { return }
        last.panel.makeKeyAndOrderFront(nil)
        last.session.note = L("最多开 \(Self.maxWindows) 个，⌘W 关掉一个再开",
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
    func ask(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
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

// MARK: - 设置 →「搜索」最上面的「问 AI」

/// 设置 →「搜索」里的「问 AI」一组：截图快速问 AI 的开关、快捷键、搜索框里排谁在前，下面是接口（地址、密钥、模型、默认提问、联网搜索）
struct AskSettings: View {
    @ObservedObject var settings: AppSettings
    let controller: Controller
    @ObservedObject private var store = AskStore.shared

    var body: some View {
        Section {
            Toggle(isOn: $settings.data.askOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("截图快速问 AI", "Quick Ask AI with a screenshot", "Preguntar rápido a la IA con una captura", "اسأل الذكاء الاصطناعي بسرعة بلقطة شاشة"))
                    Text(L("按快捷键框一块屏幕提问，答案出在小窗口里；不框直接按回车或空格，就不截图打字问。每按一次开一个新窗口，⌘W 关一个，⌥⌘W 全关。AI 服务自己填",
                           "Press the shortcut, drag over part of the screen and ask; the answer shows in a small window. Press Return or Space instead of dragging to just type. Each press opens a new window; ⌘W closes one, ⌥⌘W closes all. You bring your own AI service.",
                           "Pulsa el atajo, selecciona una zona de la pantalla y pregunta; la respuesta sale en una ventana pequeña. Pulsa Retorno o Espacio sin seleccionar para solo escribir. Cada pulsación abre una ventana nueva; ⌘W cierra una y ⌥⌘W todas. El servicio de IA lo pones tú.",
                           "اضغط الاختصار وحدّد جزءًا من الشاشة واسأل؛ تظهر الإجابة في نافذة صغيرة. اضغط رجوع أو مسافة دون تحديد لتكتب فقط. كل ضغطة تفتح نافذة جديدة؛ \u{2066}⌘W\u{2069} تغلق واحدة و\u{2066}⌥⌘W\u{2069} تغلقها كلها. خدمة الذكاء الاصطناعي تُدخلها أنت."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if settings.data.askOn {
                LabeledContent(L("快捷键", "Shortcut", "Atajo", "الاختصار")) {
                    HotKeyRecorder(settings: settings, controller: controller, code: \.askHotCode, mods: \.askHotMods, defCode: 19, defMods: shiftKey | cmdKey)
                }
                Picker(selection: $settings.data.askFirst) {
                    Text(L("在网上搜索", "Search the Web", "Buscar en la web", "البحث في الويب")).tag(false)
                    Text(L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي")).tag(true)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("搜索框里排在前面", "Listed first in search", "Primero en la búsqueda", "يظهر أولًا في البحث"))
                        Text(L("别的都没对上时回车用它；在结果里对另一行按 ⌘↩ 就换成那个",
                               "When nothing else matches, Return uses this one; press ⌘↩ on the other row in the results to switch",
                               "Si nada más coincide, Retorno usa esta; pulsa ⌘↩ en la otra fila de los resultados para cambiar",
                               "إذا لم يطابق شيء آخر فزر الرجوع يستخدم هذا؛ واضغط \u{2066}⌘↩\u{2069} على السطر الآخر في النتائج للتبديل"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if ClaudeLogin.antPath != nil {   // 没装 ant 的电脑不出现「用什么连」，只有地址和密钥
                    Picker(L("用什么连", "Connect with", "Conectar con", "الاتصال عبر"), selection: $store.config.login) {
                        Text(L("接口地址和密钥", "API address and key", "Dirección y clave de API", "عنوان الواجهة والمفتاح")).tag(false)
                        Text(L("Claude 登录（不用密钥）", "Claude sign-in (no key)", "Inicio de sesión de Claude (sin clave)", "تسجيل الدخول إلى Claude (بلا مفتاح)")).tag(true)
                    }
                }
                if store.config.useLogin {
                    ClaudeLoginRow()
                } else {
                    TextField(L("接口地址", "API address", "Dirección de la API", "عنوان الواجهة"), text: $store.config.baseURL, prompt: Text(""))
                    SecureField(L("密钥", "API key", "Clave de API", "مفتاح الواجهة"), text: $store.config.apiKey, prompt: Text(""))
                }
                TextField(L("模型", "Model", "Modelo", "النموذج"), text: $store.config.model, prompt: Text(""))
                TextField(L("默认提问", "Default question", "Pregunta predeterminada", "السؤال الافتراضي"), text: $store.config.question, prompt: Text(AskConfig.defaultQuestion))
                Toggle(L("联网搜索", "Web search", "Búsqueda web", "البحث في الويب"), isOn: $store.config.web)
            }
        } header: {
            Text(L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي"))
        } footer: {
            if settings.data.askOn && store.config.useLogin {
                Text(L("Claude 登录：用 ant 在浏览器里授权一次，之后自己续期，不用密钥。模型填 Claude 的模型名",
                       "Claude sign-in: authorize once in the browser with ant; it renews itself, no key needed. Enter a Claude model name",
                       "Inicio de sesión de Claude: autoriza una vez en el navegador con ant; se renueva solo, sin clave. Introduce un nombre de modelo de Claude",
                       "تسجيل الدخول إلى Claude: امنح الإذن مرة واحدة في المتصفح عبر ant؛ يتجدد تلقائيًا بلا مفتاح. أدخل اسم نموذج Claude"))
                    .font(.footnote).foregroundStyle(.secondary)
            } else if settings.data.askOn {
                Text(L("模型要能看图。ChatGPT、Gemini、DeepSeek 这类地址填到 /v1，Claude 填 https://api.anthropic.com。联网搜索 Claude 直接能用，其他要选自带联网的模型",
                       "The model must accept images. For ChatGPT, Gemini, DeepSeek and similar, use the address up to /v1; for Claude use https://api.anthropic.com. Web search works directly with Claude; with other services, pick a model that searches the web itself",
                       "El modelo debe aceptar imágenes. Para ChatGPT, Gemini, DeepSeek y similares, la dirección hasta /v1; para Claude, https://api.anthropic.com. La búsqueda web funciona directamente con Claude; con otros servicios, elige un modelo que busque en la web",
                       "يجب أن يقبل النموذج الصور. لـ ChatGPT و Gemini و DeepSeek وما شابه اكتب العنوان حتى ‎/v1؛ ولـ Claude اكتب https://api.anthropic.com. البحث في الويب يعمل مباشرة مع Claude؛ ومع الخدمات الأخرى اختر نموذجًا يبحث في الويب بنفسه"))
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
