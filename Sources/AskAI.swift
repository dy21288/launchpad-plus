// 问 AI：按快捷键框选截图补一句提问，或在搜索框里打字直接问（小窗口里 ⌘V 贴图、拖图进来一起问），发给自己填的 AI 接口，答案显示在小窗口里
import AppKit
import SwiftUI
import Carbon
import ScreenCaptureKit
import ImageIO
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

enum AskAPI {
    struct Failure: Error { let text: String }
    typealias Turn = (mine: Bool, text: String, images: [AskImage])

    /// 现在几点：AI 自己不知道今天是哪天，问天气、新闻时会说错日子
    private static var now: String {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .short
        return f.string(from: Date())
    }

    private static var system: String {
        L("现在是 \(now)。用户在电脑上提问，可能附上截图或图片：有图就认真看清图里的内容再回答。用中文回答，先说结论，再说理由或步骤。回答会按纯文本显示：不要用 Markdown 符号（不要 #、**、表格、代码块围栏），分点就用「1.」「2.」或「-」。",
          "It is now \(now). The user is asking from their computer and may attach screenshots or images; if there are any, read them carefully before answering. Lead with the conclusion, then the reasoning or steps. The answer is shown as plain text: no Markdown symbols (no #, **, tables or code fences); use \"1.\", \"2.\" or \"-\" for lists.",
          "Ahora es \(now). El usuario pregunta desde su ordenador y puede adjuntar capturas o imágenes; si las hay, léelas con atención antes de responder, en español. Empieza por la conclusión y luego explica. La respuesta se muestra como texto sin formato: no uses símbolos de Markdown (ni #, **, tablas ni bloques de código); para listas usa «1.», «2.» o «-».",
          "الوقت الآن \(now). يسأل المستخدم من حاسوبه وقد يرفق لقطات شاشة أو صورًا؛ إن وُجدت فاقرأها بعناية قبل الإجابة، وأجب بالعربية. ابدأ بالخلاصة ثم الشرح. تُعرض الإجابة كنص عادي: لا تستخدم رموز Markdown (لا # ولا ** ولا جداول ولا كتل كود)؛ للقوائم استخدم «1.» و«2.» أو «-».")
    }

    /// turns：一问一答轮流排，问的那句可以带几张图。回调在主线程
    static func ask(_ cfg: AskConfig, turns: [Turn], done: @escaping (Result<String, Failure>) -> Void) {
        guard cfg.useLogin else { return send(cfg, turns: turns, token: nil, done: done) }
        // 用 Claude 登录的：先找 ant 要一个能用的令牌
        ClaudeLogin.token { r in
            switch r {
            case .success(let info): send(cfg, turns: turns, token: info.token, done: done)
            case .failure(let f): DispatchQueue.main.async { done(.failure(f)) }
            }
        }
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
                guard t.mine, !t.images.isEmpty else { return ["role": t.mine ? "user" : "assistant", "content": t.text] }
                var parts: [[String: Any]] = t.images.map {
                    ["type": "image", "source": ["type": "base64", "media_type": $0.mediaType, "data": $0.data.base64EncodedString()]]
                }
                parts.append(["type": "text", "text": t.text])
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
                guard t.mine, !t.images.isEmpty else { msgs.append(["role": t.mine ? "user" : "assistant", "content": t.text]); continue }
                var parts: [[String: Any]] = t.images.map {
                    ["type": "image_url", "image_url": ["url": "data:\($0.mediaType);base64,\($0.data.base64EncodedString())"]]
                }
                parts.append(["type": "text", "text": t.text])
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
            let result = parse(claude: claude, login: login, data: data, status: status, err: err)
            DispatchQueue.main.async { done(result) }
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

// MARK: - 一次提问（来回几句，每句可以带几张图）

final class AskSession: ObservableObject {
    struct Turn: Identifiable { let id = UUID(); let mine: Bool; let text: String; var images: [AskImage] = [] }
    static let maxImages = 10
    @Published var turns: [Turn] = []
    @Published var pending: [AskImage] = []   // 下一句一起问的图：框选的截图、⌘V 贴进来的
    @Published var input = ""
    @Published var busy = false
    @Published var error = ""
    @Published var note = ""      // 已拷贝、图读不出来
    var onHeight: ((CGFloat) -> Void)?   // 内容多高：窗口跟着变
    private var alive = true

    init(images: [AskImage] = []) { pending = images }

    func close() { alive = false }

    /// ⌘V：剪贴板里有图就贴进来，和下一句一起问；没有图返回 false（照常粘贴文字）
    func paste() -> Bool {
        guard let imgs = AskImage.fromPasteboard() else { return false }
        error = ""
        if imgs.isEmpty {
            note = L("这张图读不出来", "Couldn’t read that image", "No se pudo leer esa imagen", "تعذّرت قراءة هذه الصورة")
            return true
        }
        add(imgs)
        return true
    }

    /// 贴进来、拖进来的图：排在下一句一起问，一次最多 10 张
    func add(_ imgs: [AskImage]) {
        let room = max(0, Self.maxImages - pending.count)
        pending += imgs.prefix(room)
        note = imgs.count > room ? L("一次最多 10 张图", "Up to 10 images at a time", "Hasta 10 imágenes a la vez", "حتى 10 صور في المرة") : ""
    }

    /// 从访达拖进来的图片文件、从网页 / 别的 App 拖进来的图
    func drop(_ providers: [NSItemProvider]) -> Bool {
        var took = false
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                took = true
                _ = p.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url, UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
                          ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) <= 100_000_000,
                          let d = try? Data(contentsOf: url), let a = AskImage.make(d) else { return }
                    DispatchQueue.main.async { self?.error = ""; self?.add([a]) }
                }
            } else if let t = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) {
                took = true
                _ = p.loadDataRepresentation(forTypeIdentifier: t) { [weak self] d, _ in
                    guard let d, let a = AskImage.make(d) else { return }
                    DispatchQueue.main.async { self?.error = ""; self?.add([a]) }
                }
            }
        }
        return took
    }

    func remove(_ a: AskImage) { pending.removeAll { $0.id == a.id } }

    func send() {
        guard !busy else { return }
        let cfg = AskStore.shared.config
        var q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let imgs = pending
        let typed = !q.isEmpty
        if !typed {
            guard !imgs.isEmpty else { return }   // 没写字也没有图：不发
            q = cfg.useQuestion                  // 只有图：问默认那句
        }
        input = ""
        error = ""
        note = ""
        pending = []
        turns.append(Turn(mine: true, text: q, images: imgs))
        busy = true
        AskAPI.ask(cfg, turns: turns.map { ($0.mine, $0.text, $0.images) }) { [weak self] r in
            guard let self, self.alive else { return }
            self.busy = false
            switch r {
            case .success(let text):
                self.turns.append(Turn(mine: false, text: text))
            case .failure(let f):
                self.turns.removeLast()   // 没问成：字和图都放回去，改改再发
                self.pending = imgs + self.pending
                self.input = typed ? q : ""
                self.error = f.text
            }
        }
    }

    func copyLast() {
        guard let t = turns.last(where: { !$0.mine }) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t.text, forType: .string)
        note = L("已拷贝", "Copied", "Copiado", "تم النسخ")
    }
}

// MARK: - 小窗口

private final class AskPanel: NSPanel {
    var onPaste: (() -> Bool)?   // ⌘V 时剪贴板里有图：贴进来一起问
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    /// ⌘W 关、⌘M 缩进程序坞：启动台+ 不在前台时菜单栏的快捷键不一定轮得到，这里自己接
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "w": performClose(nil); return true
            case "m": performMiniaturize(nil); return true
            case "v": if onPaste?() == true { return true }
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct AskHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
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
                                    Text(t.text).font(.callout).foregroundStyle(.secondary)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
                                } else {
                                    Text(t.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            if session.busy { ProgressView().controlSize(.small) }
                            // 还没发的图：刚框好的截图大一点放中间，后来贴进来的小图排在最下面，右上角 × 拿掉
                            if !session.pending.isEmpty {
                                let first = session.turns.isEmpty && !session.busy
                                images(session.pending, height: first ? 180 : 70, removable: true, center: first && session.pending.count == 1)
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(GeometryReader { g in Color.clear.preference(key: AskHeightKey.self, value: g.size.height) })
                    }
                    .onPreferenceChange(AskHeightKey.self) { h in
                        // 滚动区以外还有：上下留白、输入框一行、报错 / 提示
                        session.onHeight?(h + 18 + 34 + (session.error.isEmpty ? 0 : 60) + (session.note.isEmpty ? 0 : 22))
                    }
                    .onChange(of: session.turns.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                    .onChange(of: session.pending.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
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
                    if session.turns.contains(where: { !$0.mine }) {
                        Button(L("拷贝答案", "Copy Answer", "Copiar respuesta", "نسخ الإجابة")) { session.copyLast() }
                    }
                }
                if !session.note.isEmpty {
                    Text(session.note).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .padding(.top, 4)   // 上面还有标题栏那一条（红绿灯）
        .frame(minWidth: 420, minHeight: 120)
        // 背景：系统液态玻璃铺满整个窗口（连标题栏那一条），跟着深浅色、「液态玻璃」滑块走
        .background { Rectangle().fill(Color.clear).glassEffect(.regular, in: Rectangle()).ignoresSafeArea() }
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { session.drop($0) }
        .onAppear { focused = true }
        .onChange(of: session.busy) { _, b in if !b { focused = true } }
    }

    private var placeholder: String {
        if !session.turns.isEmpty { return L("接着问，⌘V 可以贴图", "Ask a follow-up (⌘V pastes an image)", "Sigue preguntando (⌘V pega una imagen)", "تابع السؤال (\u{2066}⌘V\u{2069} للصق صورة)") }
        if session.pending.isEmpty { return L("想问什么？⌘V 可以贴图", "Ask anything (⌘V pastes an image)", "Pregunta lo que quieras (⌘V pega una imagen)", "اسأل ما تشاء (\u{2066}⌘V\u{2069} للصق صورة)") }
        return L("想问什么？不写直接回车 = ", "Ask anything. Return with nothing typed = ", "Pregunta lo que quieras. Retorno sin escribir = ", "اسأل ما تشاء. زر الرجوع دون كتابة = ") + store.config.useQuestion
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

    private func thumb(_ a: AskImage) -> some View {
        Image(nsImage: a.image).resizable().scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
    }
}

// MARK: - 框选屏幕上的一块（自己画，按下快捷键马上出来）

private final class SelectPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SelectView: NSView {
    var onDone: ((NSRect?) -> Void)?   // 框出来的那一块（这块屏幕里的坐标），nil = 取消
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
    override func mouseUp(with event: NSEvent) { onDone?(sel) }
    override func rightMouseDown(with event: NSEvent) { onDone?(nil) }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onDone?(nil) } }
}

// MARK: - 快捷键 → 截图 → 小窗口

final class AskAI: NSObject, NSWindowDelegate {
    static let shared = AskAI()
    var openSettings: (() -> Void)?
    private var capturing = false
    private var panel: NSPanel?
    private var session: AskSession?

    private var selectPanels: [NSPanel] = []
    private var userHeight: CGFloat = 0   // 自己拖过大小、点过绿灯后的高度：之后窗口只往高了长，不缩回去
    private var fitting = false           // 正在按内容调高度（不算自己拖的）

    /// 启动台+ 不在前台时系统不让它改鼠标指针：先跟系统说一声，框选时才显示得出十字线
    private static let cursorInBackground: Void = {
        typealias ConnFn = @convention(c) () -> Int32
        typealias SetFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let c = dlsym(sky, "SLSMainConnectionID"), let f = dlsym(sky, "SLSSetConnectionProperty") else { return }
        let conn = unsafeBitCast(c, to: ConnFn.self)()
        _ = unsafeBitCast(f, to: SetFn.self)(conn, conn, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()

    /// 按了快捷键：自己马上画出框选的十字线（不等系统的截图工具启动）；框好了截下那一块、弹小窗口；Esc、右键、没拖开 = 取消
    func start() {
        guard !capturing else { return }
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
            v.onDone = { [weak self] r in self?.selected(r.map { $0.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }) }
            w.contentView = v
            w.setFrame(screen.frame, display: true)
            selectPanels.append(w)
            if screen.frame.contains(mouse) { w.makeKeyAndOrderFront(nil); w.makeFirstResponder(v) } else { w.orderFrontRegardless() }
        }
        NSCursor.crosshair.set()
    }

    /// 框好了（rect 是屏幕坐标，nil = 取消）：先把框选层收掉，等画面刷新一下再截
    private func selected(_ rect: NSRect?) {
        selectPanels.forEach { $0.close() }
        selectPanels = []
        NSCursor.arrow.set()
        guard let rect, rect.width >= 5, rect.height >= 5 else { capturing = false; return }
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

    private func show(_ raw: Data) {
        guard let a = AskImage.make(raw) else { return }
        open(AskSession(images: [a]))
    }

    /// 搜索框里打的字直接问（没有截图）：弹小窗口马上发出去；没填接口就直接打开设置的「问 AI」一页
    func ask(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        guard AskStore.shared.config.ready else { openSettings?(); return }
        let s = AskSession()
        open(s)
        s.input = q
        s.send()
    }

    private func open(_ s: AskSession) {
        panel?.close()
        session = s
        let size = NSSize(width: 520, height: 300)
        // 正常的窗口：左上角红绿灯，⌘W 关、能缩进程序坞、能拖大小；标题栏透明，整块还是一片系统玻璃
        let w = AskPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.contentMinSize = NSSize(width: 420, height: 150)
        w.isMovableByWindowBackground = true
        userHeight = 0
        w.title = L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي")
        w.isFloatingPanel = true
        w.level = .floating
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.delegate = self
        let hc = NSHostingController(rootView: AskView(session: s) { [weak self] in
            self?.panel?.close()
            self?.openSettings?()
        })
        hc.sizingOptions = []
        w.isOpaque = false
        w.backgroundColor = .clear   // 背景由界面里的系统玻璃画
        // 窗口跟着内容变高（顶边不动），最高到屏幕的八成半，再长就在里面上下滚
        s.onHeight = { [weak self, weak w] h in
            guard let self, let w, self.panel === w, !self.fitting, !w.inLiveResize, !w.isMiniaturized else { return }
            let vis = (w.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            let bar = w.frame.height - w.contentLayoutRect.height   // 标题栏那一条
            let want = max(self.userHeight, min(max(h + bar, 150), vis.height * 0.85))
            var f = w.frame
            guard abs(f.height - want) > 1 else { return }
            f.origin.y = max(vis.minY, f.maxY - want)
            f.size.height = want
            self.fitting = true
            w.setFrame(f, display: true, animate: w.isVisible)
            self.fitting = false
        }
        w.contentViewController = hc
        w.setContentSize(size)
        // 开在鼠标所在的显示器：左右居中，顶边紧贴菜单栏、不留缝（答案变长时往下长）
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let screen {
            w.setFrameOrigin(NSPoint(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height))
        }
        w.onPaste = { [weak s] in s?.paste() ?? false }
        panel = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        session?.close()
        session = nil
        panel = nil
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if !fitting, let w = panel { userHeight = w.frame.height }
    }

    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        userHeight = newFrame.height
        return true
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
                    Text(L("按快捷键框选屏幕上的一块，补一句提问，答案显示在小窗口里；不用截图的，在搜索框里打字选「问 AI」那一行。AI 服务自己填",
                           "Press the shortcut, drag over part of the screen, add a question, and read the answer in a small window. Without a screenshot, type in the search field and pick the Ask AI row. You bring your own AI service.",
                           "Pulsa el atajo, selecciona una zona de la pantalla, añade una pregunta y lee la respuesta en una ventana pequeña. Sin captura, escribe en el campo de búsqueda y elige la fila Preguntar a la IA. El servicio de IA lo pones tú.",
                           "اضغط الاختصار، حدّد جزءًا من الشاشة، أضف سؤالًا، واقرأ الإجابة في نافذة صغيرة. ودون لقطة، اكتب في حقل البحث واختر سطر اسأل الذكاء الاصطناعي. خدمة الذكاء الاصطناعي تُدخلها أنت."))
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
                        Text(L("别的都没对上时，回车就是排在前面的那行。在搜索结果里选中另一行按 ⌥↩，用它并直接设为默认",
                               "When nothing else matches, Return picks the first one. In the results, select the other row and press ⌥↩ to use it and make it the default",
                               "Si nada más coincide, Retorno elige la primera. En los resultados, selecciona la otra fila y pulsa ⌥↩ para usarla y dejarla como predeterminada",
                               "إذا لم يطابق شيء آخر فزر الرجوع يختار الأول. في النتائج حدّد السطر الآخر واضغط \u{2066}⌥↩\u{2069} لاستخدامه وجعله الافتراضي"))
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
                Text(L("Claude 登录：用 Anthropic 的命令行工具 ant 登录，浏览器里选好组织和工作区点授权，之后自己续期，不用密钥。模型填 Claude 的模型名，联网搜索直接能用",
                       "Claude sign-in uses Anthropic’s ant command-line tool: pick your organization and workspace in the browser and authorize. It renews itself, no key needed. Enter a Claude model name; web search works directly",
                       "El inicio de sesión de Claude usa la herramienta de línea de comandos ant de Anthropic: elige tu organización y espacio de trabajo en el navegador y autoriza. Se renueva solo, sin clave. Introduce un nombre de modelo de Claude; la búsqueda web funciona directamente",
                       "يستخدم تسجيل الدخول إلى Claude أداة سطر الأوامر ant من Anthropic: اختر مؤسستك ومساحة العمل في المتصفح ثم امنح الإذن. يتجدد تلقائيًا بلا مفتاح. أدخل اسم نموذج Claude؛ والبحث في الويب يعمل مباشرة"))
                    .font(.footnote).foregroundStyle(.secondary)
            } else if settings.data.askOn {
                Text(L("填你自己的 AI 服务，模型要能看图。ChatGPT、Gemini、DeepSeek 这类填到 /v1 这一层的地址；Claude 填 https://api.anthropic.com。联网搜索：Claude 直接支持，其他服务请选自带联网的模型",
                       "Enter your own AI service; the model must accept images. For ChatGPT, Gemini, DeepSeek and similar, use the address up to /v1; for Claude use https://api.anthropic.com. Web search works directly with Claude; with other services, pick a model that searches the web itself",
                       "Introduce tu propio servicio de IA; el modelo debe aceptar imágenes. Para ChatGPT, Gemini, DeepSeek y similares, la dirección hasta /v1; para Claude, https://api.anthropic.com. La búsqueda web funciona directamente con Claude; con otros servicios, elige un modelo que busque en la web",
                       "أدخل خدمة الذكاء الاصطناعي الخاصة بك؛ يجب أن يقبل النموذج الصور. لـ ChatGPT و Gemini و DeepSeek وما شابه اكتب العنوان حتى ‎/v1؛ ولـ Claude اكتب https://api.anthropic.com. البحث في الويب يعمل مباشرة مع Claude؛ ومع الخدمات الأخرى اختر نموذجًا يبحث في الويب بنفسه"))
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
