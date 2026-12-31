// 最近拷贝：记住最近拷贝过的内容（文字、图片、文件），在搜索框里按 ↑↓ 拿出来再用，空格预览，回车或按 1～9 直接拷第几条；
// 平时只放内存；启动台+ 没在运行时（退出、更新、崩溃）临时存成数据文件夹里的隐藏文件 .clips，下次打开读回来就删
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import CryptoKit

struct ClipItem: Identifiable {
    let id = UUID()
    let data: [[NSPasteboard.PasteboardType: Data]]   // 原样保存，拷回去格式不丢（太大的只留小格式和一份压缩过的图）
    let text: String?
    let image: NSImage?                                // 列表里的小图（缩好的，原图不留在内存里）
    let imageSize: CGSize?                             // 原图多大（标题里显示）
    let files: [URL]
    let date: Date
    let key: String                                    // 去重用
    var bytes: Int { data.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } + (text?.utf8.count ?? 0) }
}

/// 文件图标：在后台取好、画成小图，界面只拿现成的。
/// 文件在断了线的网络盘上时，问系统要它的图标会一直等；在主线程上问，整个启动台+ 就跟着卡
final class FileIcons: ObservableObject {
    static let shared = FileIcons()
    @Published private var ready: [String: NSImage] = [:]
    private var asked = Set<String>()
    /// 最多 4 个同时取：卡在坏掉的网络盘上的最多占住这 4 个，不拖累别的后台活
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInitiated; return q }()
    /// 还没取到时先放的：通用的文件图标（按类型取，不碰硬盘上的文件）
    private static let blank = IconStore.small(NSWorkspace.shared.icon(for: .data), side: 64)

    /// 这个文件的图标；还没取好就先给通用的，取好了界面自己换上。只在主线程调
    func icon(_ path: String) -> NSImage {
        if let i = ready[path] { return i }
        load([path])
        return Self.blank
    }
    /// 先取好备着。只在主线程调
    func load(_ paths: [String]) {
        for p in paths where asked.insert(p).inserted {
            queue.addOperation {
                let img = IconStore.small(NSWorkspace.shared.icon(forFile: p), side: 64)
                DispatchQueue.main.async {
                    if self.ready.count > 300 { self.ready.removeAll(); self.asked.removeAll() }   // 攒多了就清空重来
                    self.ready[p] = img
                }
            }
        }
    }
}

final class ClipboardHistory: ObservableObject {
    static let shared = ClipboardHistory()
    @Published private(set) var items: [ClipItem] = [] { didSet { snapshot(); FileIcons.shared.load(items.flatMap { $0.files.prefix(20).map(\.path) }) } }   // 文件的图标先在后台取好，打开列表时是现成的
    static let shown = 9          // 列表里显示几条，也只记这么多（看不到的不留）
    private var ownCount = -1             // 启动台+ 自己拷回剪贴板的那一次：不再记一遍（只在主线程用）
    private var polled: Int?              // 上一次问到剪贴板是第几次拷贝（只在 poll 队列上用）；还没问过是 nil
    private var timer: DispatchSourceTimer?
    private let poll = DispatchQueue(label: "qdt.clipboard.poll", qos: .userInitiated)   // 每半秒在这里问一次「剪贴板变了没」
    private let keep = ClipboardHistory.shown
    private let maxBytes = 8_000_000      // 一次拷贝超过 8 MB 就不记（读到超了马上停，不往下读）
    private let imageLimit = 100_000_000  // 只有图片的拷贝放宽：Telegram 这类拷的图是没压缩的 TIFF，原图、截图常有十几到几十 MB，读进来压缩了再留
    private let budget = 150_000_000      // 整个列表最多占这么多内存，超了从最旧的删
    private let work = DispatchQueue(label: "qdt.clipboard", qos: .utility)   // 压缩、缩小图、算去重在这里做，按拷贝的先后排队

    /// 一读就可能很大、或者要对方先导出整个文件的格式：视频、音频、压缩包、磁盘映像、文件承诺（照片、浏览器里拷的视频常是这种）。一律不读
    static func heavy(_ t: NSPasteboard.PasteboardType) -> Bool {
        let r = t.rawValue
        if r.localizedCaseInsensitiveContains("promise") { return true }
        guard let u = UTType(r) else { return false }
        return u.conforms(to: .audiovisualContent) || u.conforms(to: .archive) || u.conforms(to: .diskImage)
    }
    /// 拷贝的是文件时只记这几种（文件位置、名字），文件本身一个字节都不读：10G 的视频也只是记一个路径
    private static let fileTypes: Set<String> = ["public.file-url", "NSFilenamesPboardType", "public.url", "public.url-name",
                                                 "public.utf8-plain-text", "public.utf16-external-plain-text"]

    func start() {
        guard timer == nil else { return }
        restore()
        crashPath = strdup(Self.saveURL.path)
        for s in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE] { signal(s, crashSave) }
        // 「剪贴板变了没」要等系统回话，系统偶尔几秒才回：放在后台问，主线程不跟着干等
        let t = DispatchSource.makeTimerSource(queue: poll)
        t.schedule(deadline: .now(), repeating: 0.5, leeway: .milliseconds(250))
        t.setEventHandler { [weak self] in self?.check() }
        t.resume()
        timer = t
    }

    /// macOS 26 起，读别的 App 拷贝的内容要用户在「隐私与安全 → 从其他 App 粘贴」里允许；没允许就不在后台读，免得一直弹窗
    static var needsPermission: Bool { NSPasteboard.general.responds(to: NSSelectorFromString("accessBehavior")) }
    static var readAllowed: Bool {
        guard needsPermission else { return true }
        return (NSPasteboard.general.value(forKey: "accessBehavior") as? Int) == 2   // 2 = 总是允许
    }

    private var reading = 0   // 后台正在读的有几次（只在主线程改）

    /// 在 poll 队列上：问一次剪贴板是第几次拷贝，变了才告诉主线程。打开启动台+ 时剪贴板里本来就有的不记
    private func check() {
        let count = NSPasteboard.general.changeCount
        guard count != polled else { return }
        let first = polled == nil
        polled = count
        guard !first else { return }
        let allowed = Self.readAllowed
        DispatchQueue.main.async { [weak self] in self?.changed(count, allowed: allowed) }
    }

    private func changed(_ count: Int, allowed: Bool) {
        guard count != ownCount, allowed, reading < 4 else { return }
        // 内容放到后台线程读：有的 App（远程控制同步过来的剪贴板）只先挂个名，有人要才现去取，取不来能让读的人干等两分钟，
        // 在主线程读整个启动台+ 就跟着卡死。每次拷贝各读各的，前一次还卡着也不耽误后一次；卡着的攒到 4 次就先不读了
        reading += 1
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.read(count)
            DispatchQueue.main.async { self?.reading -= 1 }
        }
    }

    /// 在后台线程读这一次拷贝的内容。读的途中剪贴板又换了内容，这次就不记（新拷的那次另外读）；
    /// 对方 5 秒都拿不出来的也不记，剩下的格式不再去要（一种一种要下去，每种都可能再等两分钟）
    private func read(_ count: Int) {
        let pb = NSPasteboard.general
        let began = Date()
        func stale() -> Bool { pb.changeCount != count || Date().timeIntervalSince(began) > 5 }
        // 程序自己临时倒腾一下剪贴板的（标了「临时」「自动生成」）不记；密码管理器拷的密码照记
        let skip: Set<String> = ["org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"]
        let types = pb.types ?? []
        if types.contains(where: { skip.contains($0.rawValue) }) { return }

        let files = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let imageOnly = files.isEmpty && !types.contains(.string) && NSImage.canInit(with: pb)   // 只看格式，还没读内容
        let limit = imageOnly ? imageLimit : maxBytes
        var saved: [[NSPasteboard.PasteboardType: Data]] = []
        var total = 0
        for item in pb.pasteboardItems ?? [] {
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types {
                if !files.isEmpty ? !Self.fileTypes.contains(t.rawValue) : Self.heavy(t) { continue }
                if stale() { return }
                guard let data = item.data(forType: t) else { continue }
                total += data.count
                if total > limit { return }   // 太大了：这次不记，后面的也不读
                d[t] = data
            }
            if !d.isEmpty { saved.append(d) }
        }
        guard !saved.isEmpty, !stale() else { return }

        let text = files.isEmpty ? pb.string(forType: .string) : nil
        let hasText = !(text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let isImage = files.isEmpty && !hasText && NSImage.canInit(with: pb)
        guard !files.isEmpty || hasText || isImage, pb.changeCount == count else { return }

        let big = total > maxBytes, date = Date()
        work.async { [weak self] in
            var data = saved
            var image: NSImage?, size: CGSize?, key: String
            if isImage {
                guard let src = Self.imageData(saved.first ?? [:]), let full = NSImage(data: src.data) else { return }
                size = full.size
                image = Self.thumbnail(src.data, full)
                if big { data = Self.compact(saved, image: src) }
                key = "i:" + SHA256.hash(data: src.data).map { String(format: "%02x", $0) }.joined()   // 同一张图分两次写进剪贴板也只记一条
            } else {
                key = !files.isEmpty ? "f:" + files.map(\.path).joined(separator: "|") : "t:" + (text ?? "")
            }
            let clip = ClipItem(data: data, text: hasText ? text : nil, image: image, imageSize: size, files: files, date: date, key: key)
            DispatchQueue.main.async {
                guard let self else { return }
                if self.holding { self.held.append(clip) } else { self.add(clip) }
            }
        }
    }

    /// 启动台开着时新拷的（比如在预览里选了一段按 ⌘C）先攒着，关了再排到最前面：
    /// 不然列表在眼前往下跳一格，选中的那一格换成了别的条目，预览还停在原来那条，这时按回车拷走的是另一条
    var holding = false {
        didSet {
            guard !holding, !held.isEmpty else { return }
            held.forEach(add)
            held.removeAll()
        }
    }
    private var held: [ClipItem] = []
    var heldCount: Int { held.count }

    private func add(_ clip: ClipItem) {
        items.removeAll { $0.key == clip.key }
        items.insert(clip, at: 0)
        if items.count > keep { items.removeLast(items.count - keep) }
        var bytes = items.reduce(0) { $0 + $1.bytes }
        while bytes > budget, items.count > 1 { bytes -= items.removeLast().bytes }
    }

    /// 一次拷贝里那张图：优先用本来就压缩过的（PNG、JPEG、HEIC），没有就用 TIFF，再没有就找系统能打开的别的格式
    static func imageData(_ d: [NSPasteboard.PasteboardType: Data]) -> (type: NSPasteboard.PasteboardType, data: Data)? {
        let order: [NSPasteboard.PasteboardType] = [.png, .init("public.jpeg"), .init("public.heic"), .tiff]
        if let t = order.first(where: { d[$0]?.isEmpty == false }) { return (t, d[t]!) }
        let readable = Set(NSImage.imageTypes)   // 系统能直接打开的图片格式（含 PDF）
        guard let e = d.first(where: { !$0.value.isEmpty && readable.contains($0.key.rawValue) }) else { return nil }
        return (e.key, e.value)
    }

    /// 太大的图不原样留：每种 1 MB 以内的小格式照留（Telegram 自己认的格式这些），再放一份图：
    /// 本来就压缩过的原样放，只有 TIFF 的（Telegram 这类）重新存成无损压缩的 TIFF，各个 App 都认（2560×1600 的截图 16 MB → 1～2 MB）
    private static func compact(_ items: [[NSPasteboard.PasteboardType: Data]],
                                image src: (type: NSPasteboard.PasteboardType, data: Data)) -> [[NSPasteboard.PasteboardType: Data]] {
        var out = items.map { $0.filter { $0.value.count <= 1_000_000 } }
        if src.type == .tiff, let rep = NSBitmapImageRep(data: src.data),
           let lzw = rep.tiffRepresentation(using: .lzw, factor: 0), lzw.count < src.data.count {
            out[0][.tiff] = lzw
        } else {
            out[0][src.type] = src.data
        }
        return out
    }

    /// 列表里那张小图：缩成 76×76 像素（38 点、2 倍屏），铺满、裁掉多的。
    /// 先让系统（ImageIO）照小图的大小直接解出来：几千万像素的照片也不用整张解开（整张解开要好几百 MB），系统读不了的（比如 PDF）才整张画
    private static func thumbnail(_ data: Data, _ img: NSImage) -> NSImage? {
        let small = smallImage(data)
        let s = small.map { CGSize(width: $0.width, height: $0.height) } ?? img.size, side: CGFloat = 38
        guard s.width > 0, s.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 76, pixelsHigh: 76, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: side, height: side)
        let k = side / min(s.width, s.height), w = s.width * k, h = s.height * k
        let r = NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        if let small { NSGraphicsContext.current?.cgContext.draw(small, in: r) } else { img.draw(in: r) }
        NSGraphicsContext.restoreGraphicsState()
        let t = NSImage(size: rep.size)
        t.addRepresentation(rep)
        return t
    }

    /// 照小图要的大小直接解出来：短边 76 像素（长边按比例，最多 2000），照片的方向（横拍竖拍）也摆正；系统读不了就是 nil
    private static func smallImage(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              w > 0, h > 0 else { return nil }
        let long = min(2000, (76 * max(w, h) / min(w, h)).rounded(.up))
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                                            kCGImageSourceShouldCacheImmediately: true,
                                                            kCGImageSourceThumbnailMaxPixelSize: long] as CFDictionary)
    }

    /// 拷回剪贴板（原样）
    func copy(_ c: ClipItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(c.data.map { d in
            let it = NSPasteboardItem()
            for (t, data) in d { it.setData(data, forType: t) }
            return it
        })
        ownCount = pb.changeCount
    }

    /// 排到最前面（启动台关掉以后再排，免得列表在眼前跳）
    #if PERSONAL
    /// 测试用：在最前面放一条「一次拷的好几个文件」（不动剪贴板；退出、崩溃时会跟着存下来，测完要拿掉）；files 空着 = 把测试放的都拿掉
    func testFiles(_ files: [URL]) {
        if files.isEmpty { items.removeAll { $0.key.hasPrefix("test:") }; return }
        items.insert(ClipItem(data: files.map { [.fileURL: Data($0.absoluteString.utf8)] }, text: nil, image: nil, imageSize: nil,
                              files: files, date: Date(), key: "test:" + files.map(\.path).joined(separator: "|")), at: 0)
    }
    #endif

    func moveToFront(_ c: ClipItem) {
        items.removeAll { $0.key == c.key }
        items.insert(c, at: 0)
    }

    // MARK: 没在运行时临时存到硬盘

    static var saveURL: URL { Store.dir.appendingPathComponent(".clips") }

    /// 打成一块数据（新的在前）；limit 是最多装多少，装不下的那条跳过
    private static func pack(_ items: [ClipItem], limit: Int) -> Data? {
        var left = limit
        var out: [[String: Any]] = []
        for c in items where c.bytes <= left {
            left -= c.bytes
            var d: [String: Any] = ["d": c.data.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) },
                                    "f": c.files.map(\.path), "at": c.date, "k": c.key, "i": c.image != nil]
            if let t = c.text { d["t"] = t }
            if let s = c.imageSize { d["w"] = Double(s.width); d["h"] = Double(s.height) }
            out.append(d)
        }
        guard !out.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0)
    }

    /// 退出时（正常退出、更新、重开）：全部写进隐藏文件
    func saveToDisk() {
        guard let data = Self.pack(held.reversed() + items, limit: .max) else { return }
        try? FileManager.default.removeItem(at: Self.saveURL)
        if (try? data.write(to: Self.saveURL, options: .atomic)) != nil {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.saveURL.path)
        } else {
            Store.log("最近拷贝没能临时存到硬盘")
        }
    }

    /// 打开时：读回来，文件马上删
    private func restore() {
        let url = Self.saveURL
        guard let data = try? Data(contentsOf: url) else { return }
        try? FileManager.default.removeItem(at: url)
        work.async { [weak self] in
            guard let list = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]] else { return }
            let clips: [ClipItem] = list.compactMap { d in
                guard let raw = d["d"] as? [[String: Data]], let key = d["k"] as? String else { return nil }
                let data = raw.map { Dictionary(uniqueKeysWithValues: $0.map { (NSPasteboard.PasteboardType($0.key), $0.value) }) }
                var image: NSImage?
                if d["i"] as? Bool == true, let src = Self.imageData(data.first ?? [:]), let full = NSImage(data: src.data) {
                    image = Self.thumbnail(src.data, full)
                }
                let size = (d["w"] as? Double).flatMap { w in (d["h"] as? Double).map { CGSize(width: w, height: $0) } }
                return ClipItem(data: data, text: d["t"] as? String, image: image, imageSize: size,
                                files: (d["f"] as? [String] ?? []).map { URL(fileURLWithPath: $0) },
                                date: d["at"] as? Date ?? Date(), key: key)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                let have = Set(self.items.map(\.key))
                self.items = Array((self.items + clips.filter { !have.contains($0.key) }).prefix(self.keep))
            }
        }
    }

    /// 崩溃时来不及整理，所以每次列表变了先备一份打好的（最多 8 MB：文字、文件、不太大的图），崩溃那一刻原样写出去
    private func snapshot() {
        let now = items
        work.async {
            let data = Self.pack(now, limit: 8_000_000)
            let buf = data.map { d -> UnsafeMutableRawPointer in
                let p = malloc(max(d.count, 1))!
                d.copyBytes(to: p.assumingMemoryBound(to: UInt8.self), count: d.count)
                return p
            }
            let old = crashBuf
            crashLen = 0
            crashBuf = buf
            crashLen = data?.count ?? 0
            free(old)
        }
    }

    /// 卡住了退不掉、要直接结束前：把备好的那份写出去（已经存过完整的就不动）
    static func dumpSnapshot() {
        guard let p = crashPath, let b = crashBuf, crashLen > 0 else { return }
        let fd = open(p, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return }
        var off = 0
        while off < crashLen {
            let n = write(fd, b + off, crashLen - off)
            if n <= 0 { break }
            off += n
        }
        close(fd)
    }
}

nonisolated(unsafe) private var crashPath: UnsafeMutablePointer<CChar>?
nonisolated(unsafe) private var crashBuf: UnsafeMutableRawPointer?
nonisolated(unsafe) private var crashLen = 0

/// 崩溃的那一刻：把备好的那份写进隐藏文件，再照常崩溃（系统的崩溃报告不受影响）
private func crashSave(_ sig: Int32) {
    ClipboardHistory.dumpSnapshot()
    signal(sig, SIG_DFL)
    raise(sig)
}

// MARK: - 空格预览（和访达一样用系统的「快速查看」）：文件就看文件，文字、图片先写成临时文件再看，预览一关就删

enum ClipPreview {
    private static let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qdt-clip-preview", isDirectory: true)

    /// 这一条拿什么给「快速查看」看
    static func urls(_ c: ClipItem) -> [URL] {
        if !c.files.isEmpty { return c.files }
        let fm = FileManager.default
        let folder = dir.appendingPathComponent(c.id.uuidString, isDirectory: true)
        if let done = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil), !done.isEmpty { return done }   // 写过了
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = c.data.first ?? [:]
        if let t = c.text {
            let name = L("拷贝的文字", "Copied Text", "Texto copiado", "نص منسوخ")
            if let rtf = first[.rtf] {   // 带格式的（网页、文稿里拷的）照原样显示
                let u = folder.appendingPathComponent(name + ".rtf")
                if (try? rtf.write(to: u)) != nil { return [u] }
            }
            let u = folder.appendingPathComponent(name + ".txt")
            guard (try? Data(t.utf8).write(to: u)) != nil else { return [] }
            "UTF-8;134217984".withCString { _ = setxattr(u.path, "com.apple.TextEncoding", $0, strlen($0), 0, 0) }   // 告诉「快速查看」是 UTF-8，中文不乱码
            return [u]
        }
        if let img = ClipboardHistory.imageData(first) {
            let ext = img.type == .tiff ? "tiff" : UTType(img.type.rawValue)?.preferredFilenameExtension ?? "png"
            let u = folder.appendingPathComponent(L("拷贝的图片", "Copied Image", "Imagen copiada", "صورة منسوخة") + "." + ext)
            return (try? img.data.write(to: u)) != nil ? [u] : []
        }
        return []
    }

    /// 预览关了：临时文件删掉
    static func clear() { try? FileManager.default.removeItem(at: dir) }
}

// MARK: - 界面：搜索框下面的「最近拷贝」

struct ClipboardLayer: View {
    @ObservedObject var s: LauncherState
    @ObservedObject var clips: ClipboardHistory
    var body: some View {
        let lay = s.clipLayout
        let k = s.geo.barScale   // 小屏幕上跟着搜索框等比缩小
        let shape = RoundedRectangle(cornerRadius: 20 * k, style: .continuous)
        let files = s.clipSubFiles                          // 拆开了：右边列出里面的文件
        let parent = files == nil ? nil : s.clipSubParent   // 拆开的是左边第几条
        ZStack(alignment: .topLeading) {
            if !lay.subCovers {   // 屏幕太窄时右边的文件列表盖在这里，这块就不画
                shape.fill(Color.clear).glassEffect(SiriGlass.panel, in: shape)   // Siri AI「应用程序」面板那块系统玻璃，和启动台背景一个调子
                .frame(width: lay.panel.width, height: lay.panel.height)
                .position(x: lay.panel.midX, y: lay.panel.midY)

                if lay.rows.isEmpty {
                    Text(ClipboardHistory.readAllowed ? L("还没有拷贝过东西，拷贝后会出现在这里", "Nothing copied yet. Things you copy will show up here.", "Aún no has copiado nada. Lo que copies aparecerá aquí.", "لم تنسخ شيئًا بعد. ما تنسخه سيظهر هنا.")
                         : L("在「系统设置 → 隐私与安全性 → 从其他 App 粘贴」里允许启动台+，才能记住拷过的东西", "Allow Launchpad+ in System Settings → Privacy & Security → Paste from Other Apps to remember what you copy.", "Permite Launchpad+ en Ajustes del Sistema → Privacidad y seguridad → Pegar desde otras apps para que recuerde lo que copias.", "اسمح لـ \u{2066}Launchpad+\u{2069} في إعدادات النظام ← الخصوصية والأمن ← اللصق من تطبيقات أخرى ليتذكر ما تنسخه."))
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 14).padding(.trailing, 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .fitted(lay.empty, k)
                }
                ForEach(Array(zip(clips.items.prefix(lay.rows.count), lay.rows).enumerated()), id: \.element.0.id) { i, pair in
                    ClipRowView(item: pair.0, number: i + 1, selected: i == s.clipSelected, opened: i == parent, showNumber: files == nil, height: pair.1.height / k)
                        .fitted(pair.1, k)
                }
            }
            if let files, !s.clipSubCovered {
                // 拆开的那条：里面的文件一个一行，摆在右边原来放预览的地方（2026-12-12 我定的）；预览开着时盖在这上面，先不画
                shape.fill(Color.clear).glassEffect(SiriGlass.panel, in: shape)
                    .frame(width: lay.sub.width, height: lay.sub.height)
                    .position(x: lay.sub.midX, y: lay.sub.midY)
                ForEach(Array(lay.subRows.enumerated()), id: \.offset) { r, rect in
                    let i = s.clipSubTop + r
                    if i < files.count {
                        ClipFileRowView(url: files[i], number: r + 1, selected: i == s.clipSubSelected, height: rect.height / k)
                            .fitted(rect, k)
                    }
                }
            }
        }
        .frame(width: s.geo.W, height: s.geo.H, alignment: .topLeading)
    }
}

struct ClipRowView: View {
    @ObservedObject private var icons = FileIcons.shared
    let item: ClipItem
    let number: Int          // 第几条：按这个数字键直接拷
    let selected: Bool
    var opened = false       // 拆开的就是这条：焦点在右边，高亮淡一点，右边写「← 收起」
    var showNumber = true    // 拆开时左边不显示数字（数字键管右边的文件）
    var height: CGFloat = Geo.rowHeight   // 这一条多高：比搜索列表高的，图和字跟着大一点
    /// 选中一次拷的好几个文件时，右边最后多写的那句（点它也能拆开）
    static var splitHint: String { L("→ 拆开", "→ Show Files", "→ Ver archivos", "→ عرض الملفات") }
    var body: some View {
        let hi = selected || opened
        ClipRowFrame(selected: selected && !opened, dimmed: opened, height: height, title: title, sub: sub, hint: hint,
                     action: selected && !opened && item.files.count > 1 ? Self.splitHint : nil, number: showNumber ? number : nil) { pic, k in
            if let img = item.image {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: pic, height: pic).clipShape(RoundedRectangle(cornerRadius: 7 + k))
            } else if let f = item.files.first {
                Image(nsImage: icons.icon(f.path)).resizable().interpolation(.high).frame(width: pic - 2, height: pic - 2)
            } else {
                Image(systemName: "doc.on.clipboard").font(.system(size: 20 + 2 * k)).foregroundStyle(hi ? Color.white.opacity(0.8) : Color.secondary)
            }
        }
    }
    /// 选中时右边写怎么用（一次拷的好几个文件后面再单独写一段「→ 拆开」，点它能拆开）；拆开的那条写「← 收起」
    private var hint: String? {
        if opened { return L("← 收起", "← Close", "← Cerrar", "← إغلاق") }
        guard selected else { return nil }
        return L("空格 预览   ↩ 拷贝", "Space Preview   ↩ Copy", "Espacio Vista previa   ↩ Copiar", "المسافة معاينة   ↩ نسخ")
    }
    private var title: String {
        if !item.files.isEmpty {
            let n = item.files.first!.lastPathComponent
            return item.files.count > 1 ? L("\(n) 等 \(item.files.count) 个文件", "\(n) and \(item.files.count - 1) more", "\(n) y \(item.files.count - 1) más", "\(n) و\(item.files.count - 1) أخرى") : n
        }
        // 只拿开头一小段排这一行（反正只显示一行）：一次拷了几百万字的，整段交给 Text 每排一次要零点几秒到一秒
        if let t = item.text { return String(t.drop(while: { $0.isWhitespace }).prefix(300)).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
        if let sz = item.imageSize { return L("图片 ", "Image ", "Imagen ", "صورة ") + "\(Int(sz.width))×\(Int(sz.height))" }
        return L("内容", "Content", "Contenido", "محتوى")
    }
    private var sub: String {
        let kind = !item.files.isEmpty ? L("文件", "File", "Archivo", "ملف") : (item.text != nil ? L("文字", "Text", "Texto", "نص") : L("图片", "Image", "Imagen", "صورة"))
        let sec = Int(Date().timeIntervalSince(item.date))
        let when = sec < 60 ? L("刚刚", "Just now", "Ahora mismo", "الآن") : (sec < 3600 ? L("\(sec / 60) 分钟前", "\(sec / 60) min ago", "hace \(sec / 60) min", "قبل \(sec / 60) د")
                   : (sec < 86400 ? L("\(sec / 3600) 小时前", "\(sec / 3600) hr ago", "hace \(sec / 3600) h", "قبل \(sec / 3600) س") : L("\(sec / 86400) 天前", "\(sec / 86400) d ago", "hace \(sec / 86400) d", "قبل \(sec / 86400) يوم")))
        return "\(kind) · \(when)"
    }
}

/// 最近拷贝一行的样子：左边小图，中间两行字，选中时右边写怎么用，最右边是第几条。最近拷贝的每一条、拆开后右边的每个文件都用它
struct ClipRowFrame<Icon: View>: View {
    let selected: Bool
    let dimmed: Bool          // 拆开的那条：焦点在右边，高亮淡一点（和搜索里「问 AI」右边列表开着时一样）
    let height: CGFloat
    let title: String
    let sub: String
    let subMiddle: Bool       // 第二行是路径：从中间省略，两头都看得到
    let hint: String?
    let action: String?       // 紧挨在数字前面单独一段（「→ 拆开」，点它能拆开：位置要算得准，不和前面的字连成一串）
    let number: Int?          // nil = 不显示
    let icon: (CGFloat, CGFloat) -> Icon   // （小图多大，每高 10 点放大几档）
    init(selected: Bool, dimmed: Bool = false, height: CGFloat, title: String, sub: String, subMiddle: Bool = false,
         hint: String?, action: String? = nil, number: Int?, @ViewBuilder icon: @escaping (CGFloat, CGFloat) -> Icon) {
        self.selected = selected; self.dimmed = dimmed; self.height = height; self.title = title; self.sub = sub
        self.subMiddle = subMiddle; self.hint = hint; self.action = action; self.number = number; self.icon = icon
    }
    var body: some View {
        let k = max(0, height - Geo.rowHeight) / 10, pic = 38 + 6 * k   // 比搜索列表高的，图和字跟着大一点（每高 10 点：图大 6 点、字大半号）
        let hi = selected || dimmed
        HStack(spacing: 12) {
            icon(pic, k).frame(width: pic, height: pic)
            VStack(alignment: .leading, spacing: 2 + k) {
                Text(title).font(.system(size: 16.5 + 0.5 * k)).foregroundStyle(hi ? Color.white : Color.primary).lineLimit(1).truncationMode(.tail)
                Text(sub).font(.system(size: 12.5 + 0.5 * k)).foregroundStyle(hi ? Color.white.opacity(0.8) : Color.secondary).lineLimit(1).truncationMode(subMiddle ? .middle : .tail)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                if let hint {
                    Text(hint).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).fixedSize()
                }
                if let action {
                    Text(action).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).fixedSize()
                }
                if let number {
                    // 第几条：小一号的灰色数字，按这个数字键直接拷
                    Text(verbatim: "\(number)")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded)).monospacedDigit()
                        .foregroundStyle(hi ? Color.white.opacity(0.8) : Color.secondary.opacity(0.75))
                        .frame(width: 14)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10 + k, style: .continuous)
            .fill(selected ? Color.accentColor.opacity(0.85) : (dimmed ? Color.white.opacity(0.16) : Color.clear)))
        .animation(.smooth(duration: 0.1), value: selected)
        .animation(.smooth(duration: 0.1), value: dimmed)
    }
}

/// 拆开后右边的一行：一个文件（名字，下面一行是它在哪个文件夹）
struct ClipFileRowView: View {
    @ObservedObject private var icons = FileIcons.shared
    let url: URL
    let number: Int
    let selected: Bool
    var height: CGFloat = Geo.rowHeight
    var body: some View {
        ClipRowFrame(selected: selected, height: height, title: url.lastPathComponent,
                     sub: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath, subMiddle: true,
                     hint: selected ? L("空格 预览   ↩ 拷贝", "Space Preview   ↩ Copy", "Espacio Vista previa   ↩ Copiar", "المسافة معاينة   ↩ نسخ") : nil,
                     number: number) { pic, _ in
            Image(nsImage: icons.icon(url.path)).resizable().interpolation(.high).frame(width: pic - 2, height: pic - 2)
        }
    }
}
