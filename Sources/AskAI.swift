// 截图问 AI：按快捷键框选截图，补一句提问，发给自己填的 AI 接口，答案显示在小窗口里
import AppKit
import SwiftUI
import Carbon
import ScreenCaptureKit

// MARK: - 接口的设置（单独一个文件，只有自己能读；不进排列和设置的备份）

struct AskConfig: Codable, Equatable {
    var baseURL = ""             // 接口地址（自己填，没有默认的）
    var apiKey = ""
    var model = ""               // 模型名（自己填）
    var web = false              // 联网搜索（Claude 的接口直接支持；其他服务要选自带联网的模型）
    var question = ""            // 不打字直接回车时问的那句，不填用默认的

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = AskConfig()
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? def.baseURL
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? def.apiKey
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? def.model
        web = try c.decodeIfPresent(Bool.self, forKey: .web) ?? def.web
        question = try c.decodeIfPresent(String.self, forKey: .question) ?? def.question
    }

    static var defaultQuestion: String { L("认真分析回答", "Analyze this carefully and answer", "Analiza esto con cuidado y responde", "حلّل هذا بعناية وأجب") }

    /// 地址是 Anthropic 的就按 Claude 的写法发，其他都按 OpenAI 兼容的写法发（ChatGPT、Gemini、DeepSeek 等都支持）
    var isClaude: Bool { baseURL.lowercased().contains("anthropic") }
    var useModel: String { model.trimmingCharacters(in: .whitespaces) }
    var useQuestion: String { let q = question.trimmingCharacters(in: .whitespaces); return q.isEmpty ? Self.defaultQuestion : q }
    /// 地址、密钥、模型三样都填了才能问
    var ready: Bool { !baseURL.trimmingCharacters(in: .whitespaces).isEmpty && !apiKey.trimmingCharacters(in: .whitespaces).isEmpty && !useModel.isEmpty }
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

enum AskAPI {
    struct Failure: Error { let text: String }

    private static var system: String {
        L("用户发来一张电脑截图，请认真看清图里的内容再回答。用中文回答，先说结论，再说理由或步骤。回答会按纯文本显示：不要用 Markdown 符号（不要 #、**、表格、代码块围栏），分点就用「1.」「2.」或「-」。",
          "The user sent a screenshot. Read it carefully before answering. Lead with the conclusion, then the reasoning or steps. The answer is shown as plain text: no Markdown symbols (no #, **, tables or code fences); use \"1.\", \"2.\" or \"-\" for lists.",
          "El usuario envió una captura de pantalla. Léela con atención antes de responder, en español. Empieza por la conclusión y luego explica. La respuesta se muestra como texto sin formato: no uses símbolos de Markdown (ni #, **, tablas ni bloques de código); para listas usa «1.», «2.» o «-».",
          "أرسل المستخدم لقطة شاشة. اقرأها بعناية قبل الإجابة، وأجب بالعربية. ابدأ بالخلاصة ثم الشرح. تُعرض الإجابة كنص عادي: لا تستخدم رموز Markdown (لا # ولا ** ولا جداول ولا كتل كود)؛ للقوائم استخدم «1.» و«2.» أو «-».")
    }

    /// turns：一问一答轮流排（第一条是带截图的提问）。回调在主线程
    static func ask(_ cfg: AskConfig, image: Data, mediaType: String, turns: [(mine: Bool, text: String)],
                    done: @escaping (Result<String, Failure>) -> Void) {
        let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = cfg.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        let b64 = image.base64EncodedString()
        var req: URLRequest
        var body: [String: Any]
        if cfg.isClaude {
            if base.hasSuffix("/v1") { base.removeLast(3) }
            guard let u = URL(string: base + "/v1/messages") else { return done(.failure(Failure(text: badURL))) }
            req = URLRequest(url: u)
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if key.hasPrefix("sk-ant-oat") { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
            else { req.setValue(key, forHTTPHeaderField: "x-api-key") }
            var msgs: [[String: Any]] = []
            for (i, t) in turns.enumerated() {
                if i == 0 {
                    msgs.append(["role": "user", "content": [
                        ["type": "image", "source": ["type": "base64", "media_type": mediaType, "data": b64]],
                        ["type": "text", "text": t.text]]])
                } else {
                    msgs.append(["role": t.mine ? "user" : "assistant", "content": t.text])
                }
            }
            body = ["model": cfg.useModel, "max_tokens": 16000, "system": system, "messages": msgs]
            if cfg.web { body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": 5]] }
        } else {
            if base.hasSuffix("/chat/completions") { base.removeLast("/chat/completions".count) }
            guard let u = URL(string: base + "/chat/completions") else { return done(.failure(Failure(text: badURL))) }
            req = URLRequest(url: u)
            req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            var msgs: [[String: Any]] = [["role": "system", "content": system]]
            for (i, t) in turns.enumerated() {
                if i == 0 {
                    msgs.append(["role": "user", "content": [
                        ["type": "image_url", "image_url": ["url": "data:\(mediaType);base64,\(b64)"]],
                        ["type": "text", "text": t.text]]])
                } else {
                    msgs.append(["role": t.mine ? "user" : "assistant", "content": t.text])
                }
            }
            body = ["model": cfg.useModel, "messages": msgs]
        }
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        run(req, body, claude: cfg.isClaude, left: 3, done: done)
    }

    /// 发出去等结果。联网搜索时间长了接口会先停一下（pause_turn）：把已有的内容原样带上接着要，最多接 3 次
    private static func run(_ req: URLRequest, _ body: [String: Any], claude: Bool, left: Int, done: @escaping (Result<String, Failure>) -> Void) {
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
                return run(req, next, claude: claude, left: left - 1, done: done)
            }
            let result = parse(claude: claude, data: data, status: status, err: err)
            DispatchQueue.main.async { done(result) }
        }.resume()
    }

    private static var badURL: String { L("接口地址不对，到设置里检查一下", "The API address is not valid. Check it in Settings.", "La dirección de la API no es válida. Revísala en Ajustes.", "عنوان الواجهة غير صالح. تحقق منه في الإعدادات.") }

    private static func parse(claude: Bool, data: Data?, status: Int, err: Error?) -> Result<String, Failure> {
        if let err { return .failure(Failure(text: L("连不上接口：", "Can’t reach the API: ", "No se puede conectar con la API: ", "تعذّر الاتصال بالواجهة: ") + err.localizedDescription)) }
        let obj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        if status < 200 || status >= 300 {
            var why = ""
            if let e = obj?["error"] as? [String: Any] { why = e["message"] as? String ?? "" }
            else if let e = obj?["error"] as? String { why = e }
            if why.isEmpty, let data { why = String(String(decoding: data, as: UTF8.self).prefix(300)) }
            let head: String
            switch status {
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

// MARK: - 一次提问（一张截图 + 来回几句）

final class AskSession: ObservableObject {
    struct Turn: Identifiable { let id = UUID(); let mine: Bool; let text: String }
    let image: NSImage
    let data: Data
    let mediaType: String
    @Published var turns: [Turn] = []
    @Published var input = ""
    @Published var busy = false
    @Published var error = ""
    @Published var note = ""      // 已拷贝
    var onHeight: ((CGFloat) -> Void)?   // 内容多高：窗口跟着变
    private var alive = true

    init(image: NSImage, data: Data, mediaType: String) {
        self.image = image
        self.data = data
        self.mediaType = mediaType
    }

    func close() { alive = false }

    func send() {
        guard !busy else { return }
        let cfg = AskStore.shared.config
        var q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            guard turns.isEmpty else { return }   // 追问时什么都没写：不发
            q = cfg.useQuestion
        }
        input = ""
        error = ""
        note = ""
        turns.append(Turn(mine: true, text: q))
        busy = true
        AskAPI.ask(cfg, image: data, mediaType: mediaType, turns: turns.map { ($0.mine, $0.text) }) { [weak self] r in
            guard let self, self.alive else { return }
            self.busy = false
            switch r {
            case .success(let text):
                self.turns.append(Turn(mine: false, text: text))
            case .failure(let f):
                self.turns.removeLast()   // 没问成：这句放回输入框，改改再发
                self.input = q == cfg.useQuestion && self.turns.isEmpty ? "" : q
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
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    /// ⌘W 关、⌘M 缩进程序坞：启动台+ 不在前台时菜单栏的快捷键不一定轮得到，这里自己接
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "w": performClose(nil); return true
            case "m": performMiniaturize(nil); return true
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
                    thumb
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("还没填 AI 接口", "No AI service set up yet", "Aún no hay servicio de IA configurado", "لم تُضبط خدمة الذكاء الاصطناعي بعد")).font(.headline)
                        Text(L("到 设置 → 问 AI 填上自己的接口地址、密钥和模型", "Open Settings → Ask AI and enter your own API address, key and model", "Abre Ajustes → Preguntar a la IA e introduce tu dirección, clave y modelo", "افتح الإعدادات ← اسأل الذكاء الاصطناعي وأدخل العنوان والمفتاح والنموذج"))
                            .font(.callout).foregroundStyle(.secondary)
                        Button(L("打开设置…", "Open Settings…", "Abrir Ajustes…", "فتح الإعدادات…"), action: openSettings)
                    }
                }
                Spacer(minLength: 0)
            } else {
                do {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                if session.turns.isEmpty && !session.busy {
                                    HStack { Spacer(); thumb.frame(maxHeight: 180); Spacer() }
                                } else {
                                    HStack { thumb.frame(maxHeight: 70); Spacer() }
                                }
                                ForEach(session.turns) { t in
                                    if t.mine {
                                        Text(t.text).font(.callout).foregroundStyle(.secondary)
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
                                    } else {
                                        Text(t.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                if session.busy { ProgressView().controlSize(.small) }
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
                    }
                }
                if !session.error.isEmpty {
                    Text(session.error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    TextField(session.turns.isEmpty
                              ? L("想问什么？不写直接回车 = ", "Ask anything. Return with nothing typed = ", "Pregunta lo que quieras. Retorno sin escribir = ", "اسأل ما تشاء. زر الرجوع دون كتابة = ") + store.config.useQuestion
                              : L("接着问…", "Ask a follow-up…", "Sigue preguntando…", "تابع السؤال…"),
                              text: $session.input)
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
        .onAppear { focused = true }
        .onChange(of: session.busy) { _, b in if !b { focused = true } }
    }

    private var thumb: some View {
        Image(nsImage: session.image).resizable().scaledToFit()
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

    /// 截图太大就缩小再发（最长边 2576，超过 3.5MB 改存 JPEG）
    private static func shrink(_ data: Data) -> (Data, String) {
        guard let rep = NSBitmapImageRep(data: data) else { return (data, "image/png") }
        let w = rep.pixelsWide, h = rep.pixelsHigh, edge = 2576, maxBytes = 3_500_000
        if max(w, h) <= edge && data.count <= maxBytes { return (data, "image/png") }
        let k = min(1, CGFloat(edge) / CGFloat(max(w, h)))
        let nw = max(1, Int(CGFloat(w) * k)), nh = max(1, Int(CGFloat(h) * k))
        guard let cg = rep.cgImage,
              let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return (data, "image/png") }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        guard let out = ctx.makeImage() else { return (data, "image/png") }
        let small = NSBitmapImageRep(cgImage: out)
        if let png = small.representation(using: .png, properties: [:]), png.count <= maxBytes { return (png, "image/png") }
        if let jpg = small.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) { return (jpg, "image/jpeg") }
        return (data, "image/png")
    }

    private func show(_ raw: Data) {
        guard let image = NSImage(data: raw) else { return }
        let (data, type) = Self.shrink(raw)
        panel?.close()
        let s = AskSession(image: image, data: data, mediaType: type)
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

// MARK: - 设置里的「问 AI」一页

struct AskSettings: View {
    @ObservedObject var settings: AppSettings
    let controller: Controller
    @ObservedObject private var store = AskStore.shared

    var body: some View {
        Section {
            Toggle(isOn: $settings.data.askOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("截图问 AI", "Ask AI about a screenshot", "Preguntar a la IA sobre una captura", "اسأل الذكاء الاصطناعي عن لقطة شاشة"))
                    Text(L("按快捷键框选屏幕上的一块，补一句提问，答案显示在小窗口里。AI 服务自己填",
                           "Press the shortcut, drag over part of the screen, add a question, and read the answer in a small window. You bring your own AI service.",
                           "Pulsa el atajo, selecciona una zona de la pantalla, añade una pregunta y lee la respuesta en una ventana pequeña. El servicio de IA lo pones tú.",
                           "اضغط الاختصار، حدّد جزءًا من الشاشة، أضف سؤالًا، واقرأ الإجابة في نافذة صغيرة. خدمة الذكاء الاصطناعي تُدخلها أنت."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if settings.data.askOn {
                LabeledContent(L("截图提问", "Capture and ask", "Capturar y preguntar", "التقاط وسؤال")) {
                    HotKeyRecorder(settings: settings, controller: controller, code: \.askHotCode, mods: \.askHotMods, defCode: 19, defMods: shiftKey | cmdKey)
                }
            }
        }
        if settings.data.askOn {
            Section {
                TextField(L("接口地址", "API address", "Dirección de la API", "عنوان الواجهة"), text: $store.config.baseURL, prompt: Text(""))
                SecureField(L("密钥", "API key", "Clave de API", "مفتاح الواجهة"), text: $store.config.apiKey, prompt: Text(""))
                TextField(L("模型", "Model", "Modelo", "النموذج"), text: $store.config.model, prompt: Text(""))
                TextField(L("默认提问", "Default question", "Pregunta predeterminada", "السؤال الافتراضي"), text: $store.config.question, prompt: Text(AskConfig.defaultQuestion))
                Toggle(L("联网搜索", "Web search", "Búsqueda web", "البحث في الويب"), isOn: $store.config.web)
            } footer: {
                Text(L("填你自己的 AI 服务，模型要能看图。ChatGPT、Gemini、DeepSeek 这类填到 /v1 这一层的地址；Claude 填 https://api.anthropic.com。联网搜索：Claude 直接支持，其他服务请选自带联网的模型",
                       "Enter your own AI service; the model must accept images. For ChatGPT, Gemini, DeepSeek and similar, use the address up to /v1; for Claude use https://api.anthropic.com. Web search works directly with Claude; with other services, pick a model that searches the web itself",
                       "Introduce tu propio servicio de IA; el modelo debe aceptar imágenes. Para ChatGPT, Gemini, DeepSeek y similares, la dirección hasta /v1; para Claude, https://api.anthropic.com. La búsqueda web funciona directamente con Claude; con otros servicios, elige un modelo que busque en la web",
                       "أدخل خدمة الذكاء الاصطناعي الخاصة بك؛ يجب أن يقبل النموذج الصور. لـ ChatGPT و Gemini و DeepSeek وما شابه اكتب العنوان حتى ‎/v1؛ ولـ Claude اكتب https://api.anthropic.com. البحث في الويب يعمل مباشرة مع Claude؛ ومع الخدمات الأخرى اختر نموذجًا يبحث في الويب بنفسه"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
