// 更新：每天问一次 GitHub 最新发布的是哪一版（不用自己的服务器、不带任何个人信息），有新的就提醒；
// 点「更新」后自己下载、核对签名、换掉旧版本、重新打开。哪一步不对都不动旧版本，改成打开下载页手动装
import AppKit
import SwiftUI
import Security
import CryptoKit

enum Updater {
    #if UPDATE_TEST
    static let api = UpdateTest.api ?? URL(string: "https://api.github.com/repos/dy21288/launchpad-plus/releases/latest")!
    #else
    static let api = URL(string: "https://api.github.com/repos/dy21288/launchpad-plus/releases/latest")!
    #endif
    static let page = URL(string: "https://github.com/dy21288/launchpad-plus/releases/latest")!
    static func releasePage(_ version: String) -> URL {
        URL(string: "https://github.com/dy21288/launchpad-plus/releases/tag/v\(version)") ?? page
    }
    /// 只装这张证书签出来的启动台+（发布的每一版都用它签）：下载到的东西被换过、被改过都装不上
    static let requirement = "identifier \"com.py.qidongtai\" and certificate leaf = H\"d770e35e93efe9e8f9c77566f7faa86d4b7bf918\""
    private static let lastKey = "update.lastCheck", toldKey = "update.toldVersion"
    static var lastCheck: Date? { UserDefaults.standard.object(forKey: lastKey) as? Date }

    /// 发布页上的一版：版本号、发布说明，和给自动更新用的压缩包（.tar.xz；没有就只能手动下载）
    struct Release {
        let version: String
        var notes = ""   // 发布页上写的说明（Markdown），提示里的「本次更新」从这里挑
        var package: URL?
        var size = 0
        var sha256: String?
    }

    /// 版本号比大小：1.10 > 1.9，1.7 > 1.6.1
    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// 更新包只从 GitHub 上这个仓库的发布页下
    private static func trusted(_ u: URL) -> Bool {
        #if UPDATE_TEST
        return true
        #else
        return u.scheme == "https" && u.host == "github.com" && u.path.hasPrefix("/dy21288/launchpad-plus/releases/download/")
        #endif
    }

    /// GitHub 上最新发布的那一版；没联网、查不到就是 nil
    static func latest(_ done: @escaping (Release?) -> Void) {
        var r = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("Launchpad-Plus", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { data, resp, _ in
            var out: Release?
            if (resp as? HTTPURLResponse)?.statusCode == 200, let data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = obj["tag_name"] as? String {
                var rel = Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag)
                rel.notes = obj["body"] as? String ?? ""
                for a in obj["assets"] as? [[String: Any]] ?? [] {
                    guard let name = a["name"] as? String, name.hasSuffix(".tar.xz"),
                          let s = a["browser_download_url"] as? String, let u = URL(string: s), trusted(u) else { continue }
                    rel.package = u
                    rel.size = a["size"] as? Int ?? 0
                    if let d = a["digest"] as? String, d.hasPrefix("sha256:") { rel.sha256 = String(d.dropFirst(7)).lowercased() }
                    break
                }
                out = rel
            }
            DispatchQueue.main.async { done(out) }
        }.resume()
    }

    /// 某一版发布页上写的说明（换了新版后，向导第一页的本次更新从这里挑）；没联网、查不到就是空的
    static func notes(for version: String, _ done: @escaping (String) -> Void) {
        guard let u = URL(string: "https://api.github.com/repos/dy21288/launchpad-plus/releases/tags/v\(version)") else { done(""); return }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("Launchpad-Plus", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { data, resp, _ in
            var body = ""
            if (resp as? HTTPURLResponse)?.statusCode == 200, let data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { body = obj["body"] as? String ?? "" }
            DispatchQueue.main.async { done(body) }
        }.resume()
    }

    /// 发布页说明里带的那张图（写在「本次更新」前面的 ![..](网址)）：只认 GitHub 上的，拿不到、4 秒没回来就算没有
    static func newsImage(_ body: String, _ done: @escaping (NSImage?) -> Void) {
        guard let m = body.range(of: #"!\[[^\]]*\]\((https://[^)\s]+)\)"#, options: .regularExpression),
              let s = body[m].split(separator: "(").last?.dropLast(), let u = URL(string: String(s)),
              let host = u.host, host == "github.com" || host.hasSuffix(".githubusercontent.com") else { done(nil); return }
        var r = URLRequest(url: u, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 4)
        r.setValue("Launchpad-Plus", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { data, resp, _ in
            let img = (resp as? HTTPURLResponse)?.statusCode == 200 ? data.flatMap { NSImage(data: $0) } : nil
            DispatchQueue.main.async { done(img.flatMap { $0.size.width > 1 && $0.size.height > 1 ? $0 : nil }) }
        }.resume()
    }

    /// 自动检查：一天最多查一次；同一个新版本只提醒一次；查不到什么都不说
    static func autoCheck(found: @escaping (Release) -> Void) {
        let d = UserDefaults.standard
        if let last = d.object(forKey: lastKey) as? Date, Date().timeIntervalSince(last) < 20 * 3600 { return }
        latest { r in
            guard let r else { return }
            d.set(Date(), forKey: lastKey)
            guard newer(r.version, than: Controller.version), d.string(forKey: toldKey) != r.version else { return }
            d.set(r.version, forKey: toldKey)
            found(r)
        }
    }

    /// 设置「关于」里的「检查更新…」：不管有没有新版都告诉结果
    static func manualCheck() {
        if let job { job.front(); return }   // 正在更新：把进度窗口拿到前面
        latest { r in
            guard let r else {
                tell(L("暂时连不上 GitHub", "Couldn’t reach GitHub", "No se pudo conectar con GitHub", "تعذّر الوصول إلى GitHub"), L("请检查网络后再试。", "Check your connection and try again.", "Comprueba la conexión e inténtalo de nuevo.", "تحقق من اتصالك وحاول مرة أخرى."))
                return
            }
            UserDefaults.standard.set(Date(), forKey: lastKey)
            SettingsStatus.shared.refresh()
            if newer(r.version, than: Controller.version) { offer(r) }
            else { tell(L("已经是最新版本", "You’re up to date", "Ya tienes la última versión", "لديك أحدث إصدار"), L("启动台+ \(Controller.version) 是现在最新的版本。", "Launchpad+ \(Controller.version) is the latest version.", "Launchpad+ \(Controller.version) es la última versión.", "\u{2066}Launchpad+\u{2069} \(Controller.version) هو أحدث إصدار.")) }
        }
    }

    /// 这台电脑上能不能自己装：要改得动装着的启动台+（不是管理员、直接从安装包里打开的改不动，只能手动装）
    static var canInstall: Bool {
        #if PERSONAL && !UPDATE_TEST
        return false   // 自己电脑上的版本用 编译安装.sh 装，不换成发布版
        #else
        let app = Bundle.main.bundleURL, fm = FileManager.default
        return app.pathExtension == "app" && !app.path.contains("/AppTranslocation/")
            && fm.isWritableFile(atPath: app.path) && fm.isWritableFile(atPath: app.deletingLastPathComponent().path)
        #endif
    }

    static func offer(_ r: Release) {
        guard job == nil else { return }
        newsImage(r.notes) { offer(r, image: $0) }   // 说明里带图的先把图拿下来，再弹提示
    }

    private static func offer(_ r: Release, image: NSImage?) {
        guard job == nil else { return }
        let auto = r.package != nil && canInstall
        let a = prompt(r, current: Controller.version, auto: auto, image: image)
        #if UPDATE_TEST
        let shown = ((a.accessoryView as? NSScrollView)?.documentView as? NSTextView)?.string
        Store.log("测试：本次更新 " + (shown?.replacingOccurrences(of: "\n", with: " / ") ?? "没有"))
        UpdateTest.clickLater(a)
        #endif
        show(a) { resp in
            guard resp == .alertFirstButtonReturn else { return }
            if auto { install(r) } else { NSWorkspace.shared.open(page) }
        }
    }

    /// 「有新版本」的提示：新版本号、现在用的是哪一版、本次更新改了什么（按钮上面那一块），「更新」或「去下载」、「以后再说」
    private static func prompt(_ r: Release, current: String, auto: Bool, image: NSImage? = nil) -> NSAlert {
        let v = r.version
        let a = NSAlert()
        a.messageText = L("启动台+ 有新版本 \(v)", "Launchpad+ \(v) is available", "Launchpad+ \(v) está disponible", "يتوفر \u{2066}Launchpad+\u{2069} \(v)")
        if auto {
            a.informativeText = L("现在用的是 \(current)。点「更新」会自动下载、装好并重新打开，排列和设置都会保留。",
                                  "You have \(current). Update downloads and installs the new version, then reopens Launchpad+. Your layout and settings are kept.", "Tienes la \(current). Actualizar descarga e instala la versión nueva y vuelve a abrir Launchpad+. Se conservan tu disposición y tus ajustes.", "لديك الإصدار \(current). سيُنزَّل الإصدار الجديد ويُثبَّت ثم يُعاد فتح \u{2066}Launchpad+\u{2069}. سيُحتفظ بترتيبك وإعداداتك.")
            a.addButton(withTitle: L("更新", "Update", "Actualizar", "تحديث"))
        } else {
            a.informativeText = L("现在用的是 \(current)。下载后打开安装包，把启动台+ 拖进「应用程序」替换，排列和设置都会保留。",
                                  "You have \(current). Download it, open the installer and drag Launchpad+ to Applications to replace it. Your layout and settings are kept.", "Tienes la \(current). Descárgala, abre el instalador y arrastra Launchpad+ a Aplicaciones para reemplazarla. Se conservan tu disposición y tus ajustes.", "لديك الإصدار \(current). نزّل الإصدار الجديد وافتح المثبّت واسحب \u{2066}Launchpad+\u{2069} إلى التطبيقات لاستبداله. سيُحتفظ بترتيبك وإعداداتك.")
            a.addButton(withTitle: L("去下载", "Download", "Descargar", "تنزيل"))
        }
        a.addButton(withTitle: L("以后再说", "Later", "Más tarde", "لاحقًا"))
        let notes = notesView(whatsNew(r.notes, after: current, zh: Lang.zh))
        if let image, let notes {   // 带图：图在上、说明在下
            let w = notes.frame.width, h = min(240, (w * image.size.height / image.size.width).rounded())
            let box = NSView(frame: NSRect(x: 0, y: 0, width: w, height: notes.frame.height + 10 + h))
            let iv = NSImageView(frame: NSRect(x: 0, y: notes.frame.height + 10, width: w, height: h))
            iv.image = image
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.wantsLayer = true
            iv.layer?.cornerRadius = 8
            iv.layer?.cornerCurve = .continuous
            iv.layer?.masksToBounds = true
            box.addSubview(notes)
            box.addSubview(iv)
            a.accessoryView = box
        } else {
            a.accessoryView = notes
        }
        return a
    }

    /// 发布页上「本次更新」那一段里，比 current 新的那几版各改了什么。中文系统看中文那份（没有就看英文的），其他语言看英文那份。
    /// 发布页的写法：中文「**本次更新（2.8）**」、更早的「**2.7**」，英文「**What's new in 2.8**」「**2.7**」，下面每条「- 」开头，
    /// 到「**安装**：」「**Install:**」这种不是整行标题的地方为止。找不到这一段就是空的，提示里不放
    static func whatsNew(_ body: String, after current: String, zh: Bool) -> [(title: String, items: [String])] {
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        /// 整行加粗或者 # 开头的是标题，返回去掉记号的字
        func heading(_ t: String) -> String? {
            if t.count > 4, t.hasPrefix("**"), t.hasSuffix("**") { return String(t.dropFirst(2).dropLast(2)) }
            if t.hasPrefix("#") { return t.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) }
            return nil
        }
        func start(chinese: Bool) -> Int? {
            lines.firstIndex { t in
                guard let h = heading(t) else { return false }
                return chinese ? h.contains("本次更新") : h.lowercased().replacingOccurrences(of: "’", with: "'").contains("what's new")
            }
        }
        guard let first = zh ? (start(chinese: true) ?? start(chinese: false)) : start(chinese: false) else { return [] }
        var out: [(title: String, version: String?, items: [String])] = []
        for t in lines[first...] where !t.isEmpty {
            if let h = heading(t) {
                out.append((title: h, version: h.range(of: #"\d+(\.\d+)+"#, options: .regularExpression).map { String(h[$0]) }, items: []))
            } else if !out.isEmpty, ["- ", "* ", "• "].contains(where: { t.hasPrefix($0) }) {
                let s = String(t.dropFirst(2))
                    .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)   // 链接只留字
                    .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
                    .trimmingCharacters(in: .whitespaces)
                if !s.isEmpty { out[out.count - 1].items.append(s) }
            } else {
                break   // 安装说明、链接、分隔线：说明到这儿结束
            }
        }
        // 只要比现在这一版新的（跳过了几版的，这几版的都列出来）；标题里没写版本号的算新的
        return out.filter { sec in !sec.items.isEmpty && (sec.version.map { newer($0, than: current) } ?? true) }
            .map { (title: $0.title, items: $0.items) }
    }

    /// 「本次更新」那一块：每一版一个小标题（用发布页上的原话），下面一条一条列出来；太长就上下滚动
    private static func notesView(_ secs: [(title: String, items: [String])]) -> NSView? {
        guard !secs.isEmpty else { return nil }
        let width: CGFloat = 400, maxHeight: CGFloat = 320
        let text = NSMutableAttributedString()
        func add(_ s: String, bold: Bool, indent: CGFloat = 0, gap: CGFloat = 0) {
            let p = NSMutableParagraphStyle()
            p.alignment = .left
            p.baseWritingDirection = .leftToRight   // 说明只有中文、英文两份：阿拉伯语系统里也从左往右排
            p.headIndent = indent   // 一条说明折行时，第二行和第一行的字对齐
            p.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            p.paragraphSpacingBefore = gap
            p.paragraphSpacing = 3
            text.append(NSAttributedString(string: (text.length > 0 ? "\n" : "") + s, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: bold ? .semibold : .regular),
                .foregroundColor: NSColor.labelColor, .paragraphStyle: p]))
        }
        for (i, s) in secs.enumerated() {
            add(s.title, bold: true, gap: i > 0 ? 6 : 0)
            for item in s.items { add("•\t" + item, bold: false, indent: 14) }
        }
        let h = ceil(text.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 4
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: min(h, maxHeight))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = h > maxHeight
        scroll.autohidesScrollers = true
        guard let tv = scroll.documentView as? NSTextView else { return nil }
        tv.isEditable = false
        tv.isSelectable = false   // 能选字的话，提示一弹出来它就成了键盘焦点，系统把整块说明往中间滚，最上面几条看不到
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textStorage?.setAttributedString(text)
        return scroll
    }

    #if PERSONAL
    /// 自己电脑上看「有新版本」提示长什么样（发布的版本里没有）：拿 GitHub 上最新发布的那版，当作现在用的是 current。
    /// 弹出来后把窗口编号写进临时文件夹的 qdt-update-preview.txt（好单独截这一个窗口），8 秒后自己关掉、回到原来的 App；点哪个按钮都不动
    static func preview(as current: String) {
        let back = NSWorkspace.shared.frontmostApplication
        latest { r in
            guard let r else { NSSound.beep(); return }
            newsImage(r.notes) { image in
            let a = prompt(r, current: current, auto: true, image: image)
            RunLoop.main.add(Timer(timeInterval: 0.8, repeats: false) { _ in
                // a.window 的编号截出来是一片白（屏幕上显示的是另一个窗口）：找本程序在屏幕上浮着的那个窗口
                // （平时在浮动那一层；向导这些窗口开着时，系统把它放在更高的模态那一层）
                let wins = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                let levels = Int(CGWindowLevelForKey(.floatingWindow))...Int(CGWindowLevelForKey(.modalPanelWindow))
                let shown = wins.first { ($0[kCGWindowOwnerPID as String] as? Int) == Int(getpid())
                    && levels.contains($0[kCGWindowLayer as String] as? Int ?? -1) }
                if let n = shown?[kCGWindowNumber as String] as? Int {
                    try? String(n).write(toFile: NSTemporaryDirectory() + "qdt-update-preview.txt", atomically: true, encoding: .utf8)
                }
            }, forMode: .common)
            RunLoop.main.add(Timer(timeInterval: 8, repeats: false) { _ in a.buttons.last?.performClick(nil) }, forMode: .common)
            show(a) { _ in if let back, back != NSRunningApplication.current { back.activate(options: []) } }
            }
        }
    }
    #endif

    private static func tell(_ title: String, _ info: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        show(a)
    }

    /// 弹出提示，点了哪个按钮交给 done。
    /// 不在主队列排的代码里直接弹：那样提示开着的这段时间，主队列里排着的别的事（手势、退出……）全得等它关掉。
    /// 启动台+ 平时在后台，系统不一定让它到最前面，所以提示窗口放在别的 App 的窗口上面，不会被挡住看不到
    private static func show(_ a: NSAlert, then done: @escaping (NSApplication.ModalResponse) -> Void = { _ in }) {
        RunLoop.main.perform(inModes: [.common]) {
            NSApp.activate(ignoringOtherApps: true)
            a.window.level = .floating
            done(a.runModalEsc())
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    // MARK: 自己装

    private static var job: UpdateJob?

    static func install(_ r: Release) {
        guard job == nil, let url = r.package else { return }
        let j = UpdateJob(release: r, source: url) { job = nil }
        job = j
        j.start()
    }

    /// 没装成：旧版本原样没动，告诉用户，可以去下载页手动装
    fileprivate static func failed(_ why: String, detail: String) {
        Store.log("自动更新没成功：\(detail)")
        let a = NSAlert()
        a.messageText = L("没能自动更新", "Couldn’t update automatically", "No se pudo actualizar automáticamente", "تعذّر التحديث تلقائيًا")
        a.informativeText = why + L("现在用的版本没有变。可以到下载页手动下载安装，排列和设置都会保留。",
                                    " Your current version is unchanged. You can download and install it manually; your layout and settings are kept.", " Tu versión actual no ha cambiado. Puedes descargarla e instalarla manualmente; se conservan tu disposición y tus ajustes.", " لم يتغيّر إصدارك الحالي. يمكنك تنزيله وتثبيته يدويًا، وسيُحتفظ بترتيبك وإعداداتك.")
        a.addButton(withTitle: L("去下载", "Download", "Descargar", "تنزيل"))
        a.addButton(withTitle: L("取消", "Cancel", "Cancelar", "إلغاء"))
        show(a) { if $0 == .alertFirstButtonReturn { NSWorkspace.shared.open(page) } }
    }

    /// 核对一份启动台+：是不是发布用的那张证书签的、里面的文件有没有被动过；给了 newerThan 还要比它新、这台电脑的系统够得上。
    /// 没问题返回 nil，有问题返回原因
    static func problem(_ app: URL, newerThan cur: String? = nil) -> String? {
        var code: SecStaticCode?
        var st = SecStaticCodeCreateWithPath(app as CFURL, [], &code)
        guard st == errSecSuccess, let code else { return "读不了它的签名（\(st)）" }
        var req: SecRequirement?
        st = SecRequirementCreateWithString(requirement as CFString, [], &req)
        guard st == errSecSuccess, let req else { return "签名要求写错了（\(st)）" }
        // 系统最严的那一档：每个文件都算一遍，多出来的文件、指到外面的链接、文件身上另挂的数据都不放过
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate
                               | kSecCSRestrictSymlinks | kSecCSRestrictSidebandData)
        var err: Unmanaged<CFError>?
        st = SecStaticCodeCheckValidityWithErrors(code, flags, req, &err)
        if st != errSecSuccess {
            err?.release()
            let msg = SecCopyErrorMessageString(st, nil) as String? ?? ""
            return "签名不对：不是发布用的证书签的，或者里面的文件被动过（\(st) \(msg)）"
        }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "com.py.qidongtai", let v = info?["CFBundleShortVersionString"] as? String,
              let exe = info?["CFBundleExecutable"] as? String,
              FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/" + exe).path) else { return "不是完整的启动台+" }
        guard let cur else { return nil }
        guard newer(v, than: cur) else { return "里面是 \(v)，不比现在的 \(cur) 新" }
        if let min = info?["LSMinimumSystemVersion"] as? String {
            let p = min.split(separator: ".").map { Int($0) ?? 0 }
            let need = OperatingSystemVersion(majorVersion: p.count > 0 ? p[0] : 0, minorVersion: p.count > 1 ? p[1] : 0, patchVersion: p.count > 2 ? p[2] : 0)
            if !ProcessInfo.processInfo.isOperatingSystemAtLeast(need) { return "新版本要 macOS \(min) 以上，这台电脑的系统不够新" }
        }
        return nil
    }

    /// 跑一个系统自带的小工具，最多等 timeout 秒。返回退出码和它报的错；没跑起来、超时是 nil
    fileprivate static func run(_ exe: String, _ args: [String], timeout: TimeInterval = 120) -> (code: Int32, err: String)? {
        let fm = FileManager.default
        let errFile = fm.temporaryDirectory.appendingPathComponent("qdt-" + UUID().uuidString + ".err")
        fm.createFile(atPath: errFile.path, contents: nil)
        defer { try? fm.removeItem(at: errFile) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = (try? FileHandle(forWritingTo: errFile)) ?? FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in sem.signal() }
        do { try p.run() } catch { return nil }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            return nil
        }
        let said = (try? String(contentsOf: errFile, encoding: .utf8)) ?? ""
        return (p.terminationStatus, String(said.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)))
    }

    /// 核对过签名的新版本：去掉「从网上下载的」标记（有的话），装上后系统不再拦一次
    fileprivate static func clearQuarantine(_ app: URL) {
        removexattr(app.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        guard let e = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) else { return }
        for case let u as URL in e { removexattr(u.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }

    /// 把装着的旧版本和核对过的新版本对调：一步完成，中间不会出现「应用程序」里没有启动台+ 的时候。
    /// 这个盘不支持一步对调就分两步挪，第二步不成把旧的挪回去。返回换下来的旧版本现在在哪
    fileprivate static func swap(new: URL, installed: URL, spare: URL) throws -> URL {
        if renamex_np(new.path, installed.path, UInt32(RENAME_SWAP)) == 0 { return new }
        let e = errno
        guard e == ENOTSUP else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(e)) }
        try FileManager.default.createDirectory(at: spare, withIntermediateDirectories: true)
        let old = spare.appendingPathComponent(installed.lastPathComponent)
        guard rename(installed.path, old.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard rename(new.path, installed.path) == 0 else {
            let e2 = errno
            if rename(old.path, installed.path) != 0 {
                Store.log("自动更新：新版本没放进去，旧版本也没能挪回原位，它现在在 \(old.path)")
                throw Stranded(old: old, code: Int(e2))
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(e2))
        }
        return old
    }

    /// 两步都没成：旧版本留在临时文件夹里，这个文件夹不能清
    struct Stranded: Error { let old: URL; let code: Int }

    // MARK: 换好以后

    /// 刚换好还没确认的那次更新（存在数据文件夹里，主程序和守护进程都看得到）
    struct Pending: Codable {
        var version: String     // 换上的版本
        var from: String        // 原来的版本
        var app: String         // 启动台+ 装在哪
        var backup: String      // 换下来的旧版本现在在哪
        var staging: String     // 这次更新用的临时文件夹（旧版本就在里面）：确认新版本能用后删掉
        var at: Date
        var failed = false      // 新版本没能打开，已经换回旧版本
    }
    private static var pendingURL: URL { Store.dir.appendingPathComponent(".updating") }
    static var pending: Pending? {
        (try? Data(contentsOf: pendingURL)).flatMap { try? JSONDecoder().decode(Pending.self, from: $0) }
    }
    fileprivate static func save(_ p: Pending?) {
        guard let p, let data = try? JSONEncoder().encode(p) else { try? FileManager.default.removeItem(at: pendingURL); return }
        try? data.write(to: pendingURL, options: .atomic)
    }
    /// 刚刚（2 分钟内）自动更新过、正等着新版本打开
    static var justSwapped: Bool {
        guard let p = pending else { return false }
        return !p.failed && -p.at.timeIntervalSinceNow < 120
    }

    /// 守护进程用：刚换上的新版本没能打开，把旧版本换回原位。返回要重新打开的启动台+ 在哪；没有可换回的是 nil
    static func rollback() -> String? {
        guard var p = pending, !p.failed, -p.at.timeIntervalSinceNow < 600,
              FileManager.default.fileExists(atPath: p.backup + "/Contents/Info.plist") else { return nil }
        if renamex_np(p.backup, p.app, UInt32(RENAME_SWAP)) != 0 {
            let bad = p.backup + ".new"
            guard rename(p.app, bad) == 0 else { return nil }
            guard rename(p.backup, p.app) == 0 else { _ = rename(bad, p.app); return nil }
        }
        p.failed = true
        save(p)
        return p.app
    }

    /// 启动后看一眼：刚自动更新过的话，删掉换下来的那一份，告诉用户结果
    static func finishPending() {
        guard let p = pending else { return }
        save(nil)
        // 换下来的那一份在系统的临时文件夹里；万一现在跑的这个就在里面，不删
        if p.staging.contains("/TemporaryItems/"), !Bundle.main.bundlePath.hasPrefix(p.staging) {
            try? FileManager.default.removeItem(atPath: p.staging)
        }
        guard -p.at.timeIntervalSinceNow < 600 else { return }
        let v = p.version
        #if UPDATE_TEST
        Store.log("测试：更新后启动，现在是 \(Controller.version)，记录 \(p.from) → \(v)，换回过 \(p.failed)，辅助功能 \(AXIsProcessTrusted())")
        #endif
        // 装好了：不另外弹「已更新」，打开时的向导第一页就是「已更新到 x」和本次更新
        guard p.failed || Controller.version != v else { return }
        Store.log("自动更新到 \(v) 没成功：新版本没能打开，已换回 \(Controller.version)")
        let a = NSAlert()
        a.messageText = L("更新到 \(v) 没成功", "Updating to \(v) didn’t work", "No se pudo actualizar a la \(v)", "تعذّر التحديث إلى \(v)")
        a.informativeText = L("新版本没能打开，已经换回 \(Controller.version)。可以到下载页手动下载安装。",
                              "The new version couldn’t open, so \(Controller.version) was put back. You can download and install it manually.", "La versión nueva no se pudo abrir, así que se restauró la \(Controller.version). Puedes descargarla e instalarla manualmente.", "تعذّر فتح الإصدار الجديد، فأُعيد الإصدار \(Controller.version). يمكنك تنزيله وتثبيته يدويًا.")
        a.addButton(withTitle: L("去下载", "Download", "Descargar", "تنزيل"))
        a.addButton(withTitle: L("取消", "Cancel", "Cancelar", "إلغاء"))
        show(a) { if $0 == .alertFirstButtonReturn { NSWorkspace.shared.open(page) } }
    }
}

// MARK: - 一次自动更新：下载 → 核对 → 解开 → 核对签名 → 对调 → 重新打开；小窗口显示进度，下载时可以取消

private final class UpdateProgress: ObservableObject {
    @Published var text = ""
    @Published var fraction: Double?      // 下了多少；nil = 说不准，来回滚动
    @Published var canCancel = true
}

private struct UpdateProgressView: View {
    @ObservedObject var model: UpdateProgress
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.text).font(.headline)
                    if let f = model.fraction { ProgressView(value: f) } else { ProgressView().progressViewStyle(.linear) }
                }
            }
            Button(L("取消", "Cancel", "Cancelar", "إلغاء")) { cancel() }.disabled(!model.canCancel)
        }
        .padding(20)
        .frame(width: 400)
    }
}

private final class UpdateJob: NSObject, URLSessionDownloadDelegate {
    private enum Failure: Error { case download(String), verify(String), install(String) }
    private let release: Updater.Release
    private let source: URL
    private let installed = Bundle.main.bundleURL   // 启动台+ 装在哪：换的就是它
    private let work: URL                           // 放下载文件的临时文件夹
    private let model = UpdateProgress()
    private let finished: () -> Void
    private var window: NSWindow?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var package: URL?
    private var httpStatus = 0
    private var cancelled = false

    init(release: Updater.Release, source: URL, finished: @escaping () -> Void) {
        self.release = release
        self.source = source
        self.finished = finished
        work = FileManager.default.temporaryDirectory.appendingPathComponent("QiDongTaiUpdate-" + UUID().uuidString)
    }

    func start() {
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        model.text = L("正在下载启动台+ \(release.version)…", "Downloading Launchpad+ \(release.version)…", "Descargando Launchpad+ \(release.version)…", "جارٍ تنزيل \u{2066}Launchpad+\u{2069} \(release.version)…")
        let host = NSHostingView(rootView: UpdateProgressView(model: model) { [weak self] in self?.cancel() })
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = L("更新启动台+", "Updating Launchpad+", "Actualizando Launchpad+", "تحديث \u{2066}Launchpad+\u{2069}")
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.center()
        window = w
        front()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30     // 30 秒一点都没下到就算断了
        cfg.timeoutIntervalForResource = 600   // 总共最多下 10 分钟
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        session = s
        var r = URLRequest(url: source)
        r.setValue("Launchpad-Plus", forHTTPHeaderField: "User-Agent")
        let t = s.downloadTask(with: r)
        task = t
        t.resume()
        #if UPDATE_TEST
        if let sec = UpdateTest.seconds("QDT_UPDATE_CANCEL") { DispatchQueue.main.asyncAfter(deadline: .now() + sec) { self.cancel() } }
        #endif
    }

    func front() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func cancel() {
        guard model.canCancel, !cancelled else { return }
        cancelled = true
        task?.cancel()
    }

    // 下载（这三个由系统在后台叫）

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let all = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : Int64(release.size)
        guard all > 0 else { return }
        let f = min(1, Double(totalBytesWritten) / Double(all))
        DispatchQueue.main.async { self.model.fraction = f }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        httpStatus = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard httpStatus == 200 else { return }
        let to = work.appendingPathComponent("update.tar.xz")
        if (try? FileManager.default.moveItem(at: location, to: to)) != nil { package = to }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        let package = self.package, status = httpStatus
        DispatchQueue.main.async {
            if self.cancelled {
                #if UPDATE_TEST
                Store.log("测试：下载到一半取消了")
                #endif
                self.close()
                return
            }
            guard error == nil, let package else {
                self.fail(.download(error?.localizedDescription ?? "下载页回的是 \(status)"))
                return
            }
            // 下好了：后面只要一两秒，不能中途取消
            self.model.canCancel = false
            self.model.fraction = nil
            self.model.text = L("正在安装…", "Installing…", "Instalando…", "جارٍ التثبيت…")
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try self.installPackage(package)
                    DispatchQueue.main.async { self.relaunch() }
                } catch let f as Failure {
                    DispatchQueue.main.async { self.fail(f) }
                } catch {
                    DispatchQueue.main.async { self.fail(.install(error.localizedDescription)) }
                }
            }
        }
    }

    /// 核对下载到的压缩包，解开，核对签名和版本，和装着的旧版本对调
    private func installPackage(_ package: URL) throws {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: package) else { throw Failure.verify("读不了下载到的文件") }
        if release.size > 0, data.count != release.size { throw Failure.verify("大小不对：下到 \(data.count)，应该是 \(release.size)") }
        if let want = release.sha256 {
            let got = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if got != want { throw Failure.verify("校验和不对：下到的是 \(got)，应该是 \(want)") }
        }
        // 新版本先解在和启动台+ 同一个盘上的临时文件夹里（同一个盘才能一步对调）
        let staging: URL
        do { staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true) }
        catch { throw Failure.install("建不了临时文件夹：\(error.localizedDescription)") }
        var keepStaging = false   // 旧版本还躺在里面时不清
        do {
            let unpack = staging.appendingPathComponent("new")
            do { try fm.createDirectory(at: unpack, withIntermediateDirectories: true) }
            catch { throw Failure.install("建不了临时文件夹：\(error.localizedDescription)") }
            guard let r = Updater.run("/usr/bin/tar", ["-xpf", package.path, "-C", unpack.path]) else { throw Failure.install("解压没跑起来或超时") }
            guard r.code == 0 else { throw Failure.verify("解压出错（\(r.code)）：\(r.err)") }
            let apps = ((try? fm.contentsOfDirectory(at: unpack, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "app" }
            guard apps.count == 1 else { throw Failure.verify("压缩包里不是一个启动台+（有 \(apps.count) 个 App）") }
            if let why = Updater.problem(apps[0], newerThan: Controller.version) { throw Failure.verify(why) }
            Updater.clearQuarantine(apps[0])
            let old: URL
            do { old = try Updater.swap(new: apps[0], installed: installed, spare: staging.appendingPathComponent("old")) }
            catch let s as Updater.Stranded {
                keepStaging = true
                NSWorkspace.shared.activateFileViewerSelecting([s.old])   // 让人看得到它在哪，拖回「应用程序」就行
                throw Failure.install("新版本没放进去，旧版本也没能挪回「应用程序」（\(s.code)）。旧版本在 \(s.old.path)，请把它拖回「应用程序」")
            }
            catch { throw Failure.install("换不掉 \(installed.path) 里的旧版本：\(error.localizedDescription)") }
            Updater.save(Updater.Pending(version: release.version, from: Controller.version, app: installed.path, backup: old.path,
                                         staging: staging.path, at: Date()))
            // 让系统知道这个位置上换了一版（图标、版本号跟着刷新）
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: installed.path)
            LSRegisterURL(installed as CFURL, true)
        } catch {
            if !keepStaging { try? fm.removeItem(at: staging) }
            throw error
        }
    }

    private func close() {
        window?.close()
        window = nil
        try? FileManager.default.removeItem(at: work)
        finished()
    }

    private func fail(_ f: Failure) {
        close()
        switch f {
        case .download(let d):
            Updater.failed(L("下载没成功，可能是暂时连不上 GitHub。", "The download didn’t finish. GitHub may be unreachable right now.", "La descarga no se completó. Puede que GitHub no esté disponible ahora.", "لم يكتمل التنزيل. ربما يتعذّر الوصول إلى GitHub حاليًا."), detail: "下载没成功，\(d)")
        case .verify(let d):
            Updater.failed(L("下载到的文件没通过核对，没有安装。", "The downloaded file didn’t pass verification, so it wasn’t installed.", "El archivo descargado no superó la verificación, así que no se instaló.", "لم يجتز الملف الذي تم تنزيله التحقق، لذا لم يُثبَّت."), detail: "下载到的文件没通过核对，\(d)")
        case .install(let d):
            Updater.failed(L("没能换掉「应用程序」里的旧版本。", "The old version in Applications couldn’t be replaced.", "No se pudo reemplazar la versión anterior en Aplicaciones.", "تعذّر استبدال الإصدار القديم في التطبيقات."), detail: d)
        }
    }

    /// 新版本已经在原位了：退出，马上打开新的
    private func relaunch() {
        close()
        guard let c = NSApp.delegate as? Controller else { return }
        c.relaunchForUpdate(app: installed.path)
    }
}

#if UPDATE_TEST
// MARK: - 测试编译专用（编译时加 -D UPDATE_TEST 才有，发布的版本里没有）：不用真的发新版，就能在本机把更新过程跑一遍。
// 全靠打开时带的环境变量控制（下面每个变量各管一件事）；这时更新包从哪个地址下都行，不限 GitHub

enum UpdateTest {
    private static let env = ProcessInfo.processInfo.environment
    static func seconds(_ key: String) -> Double? { env[key].flatMap { Double($0) } }
    /// QDT_UPDATE_API：「最新版本」从这个地址拿
    static var api: URL? { env["QDT_UPDATE_API"].flatMap { URL(string: $0) } }

    /// QDT_UPDATE_AUTO=秒数：启动这么多秒后自己查一次，有新版本就弹「有新版本」（QDT_UPDATE_SKIP_ASK=1：不弹，直接装）。
    /// 更新后自己重新打开的那一次不查，免得装了又装
    static func start() {
        guard let sec = seconds("QDT_UPDATE_AUTO"), !CommandLine.arguments.contains("--relaunched") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + sec) {
            Updater.latest { r in
                Store.log("测试：查到 \(r?.version ?? "查不到")，更新包 \(r?.package?.absoluteString ?? "没有")，能自己装 \(Updater.canInstall)")
                guard let r, Updater.newer(r.version, than: Controller.version) else { return }
                if env["QDT_UPDATE_SKIP_ASK"] == "1" { Updater.install(r) } else { Updater.offer(r) }
            }
        }
    }

    /// QDT_UPDATE_CLICK=秒数：「有新版本」弹出这么多秒后，自己点第一个按钮
    static func clickLater(_ a: NSAlert) {
        guard let sec = seconds("QDT_UPDATE_CLICK") else { return }
        RunLoop.main.add(Timer(timeInterval: sec, repeats: false) { _ in a.buttons.first?.performClick(nil) }, forMode: .common)
    }
}
#endif
