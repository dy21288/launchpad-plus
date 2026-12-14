// 欢迎向导和功能介绍：新装打开时出来，以后在 设置 → 关于 →「新手引导」能再看。
// 新装、再看一次：欢迎（6 个功能，点哪个翻到哪页）→ 每个功能一页（开关、快捷键、怎么用）→ 权限 → 赞助；
// 换了新版：本次更新 → 权限 → 赞助
import AppKit
import SwiftUI
import Carbon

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

/// 一排键帽放不下就折到下一行（介绍页左边那一列，最宽 230 点）
struct ChipFlow: Layout {
    var spacing: CGFloat = 4, lineSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(bounds.width, subviews).frames
        for (s, f) in zip(subviews, frames) {
            s.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }

    private func arrange(_ maxW: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, w: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x > 0 && x + spacing + d.width > maxW + 0.5 { x = 0; y += lineH + lineSpacing; lineH = 0 }
            if x > 0 { x += spacing }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: d))
            x += d.width
            lineH = max(lineH, d.height)
            w = max(w, x)
        }
        return (frames, CGSize(width: w, height: y + lineH))
    }
}

/// 功能的彩色小图标（欢迎页的格子、每页最上面）
struct FeatureIcon: View {
    let feature: TourFeature
    var size: CGFloat = 28
    var body: some View {
        Image(systemName: feature.symbol)
            .font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(feature.color.gradient))
    }
}

/// 本次更新的一条条说明（换了新版后向导第一页、设置 → 关于 共用）：说明只有中文、英文两份，阿拉伯语系统里也从左往右排
struct NewsItems: View {
    let items: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(.secondary)
                    Text(item).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - 介绍页的内容

/// 介绍页讲的功能：一页一个；⌘Tab 和键盘映射在同一页（⌘Tab 有开关，键盘映射没有）
enum TourFeature {
    case launchpad, search, clips, shot, ask, switcher, keymap

    var symbol: String {
        switch self {
        case .launchpad: return "square.grid.3x3.fill"
        case .search: return "magnifyingglass"
        case .clips: return "doc.on.clipboard"
        case .shot: return "camera.viewfinder"
        case .ask: return "sparkles"
        case .switcher: return "command"
        case .keymap: return "keyboard"
        }
    }
    var color: Color {
        switch self {
        case .launchpad: return .blue
        case .search: return .indigo
        case .clips: return .orange
        case .shot: return .red
        case .ask: return .purple
        case .switcher, .keymap: return .green
        }
    }
}

/// 左边的一个键帽：快捷键跟着设置走（search 搜索、clip 最近拷贝、shot 截图），手势、空格按系统语言，key 是写死的键，text 是一段字
enum TourKey {
    case search, clip, shot, ask, pinch, swipe, space
    case key(String)
    case text(String)
}

/// 一行：左边几个键帽（「或」的关系），右边做什么
struct TourRow {
    let keys: [TourKey]
    let text: String
    init(_ keys: [TourKey], _ text: String) { self.keys = keys; self.text = text }
}

/// 一组：小标题 + 几行；toggle = 这组自己带开关（⌘Tab、键盘映射）；siriOnly = 这台电脑有 Siri AI 才显示
struct TourGroup {
    let heading: String
    let rows: [TourRow]
    var toggle: TourFeature? = nil
    var siriOnly = false
    init(_ heading: String, _ rows: [TourRow]) { self.heading = heading; self.rows = rows }
}

struct TourPage {
    let feature: TourFeature
    let title: String
    let short: String   // 欢迎页格子里的名字
    let pitch: String
    let groups: [TourGroup]
    let tips: [String]
}

/// 每个功能一页的内容（四种语言）：每一行都按代码核过（2026-12-12），改了功能记得跟着改这里
enum Tour {
    static var pages: [TourPage] {
        var s = search
        s.groups = s.groups.map { g in var g = g; if g.heading.contains("Siri") { g.siriOnly = true }; return g }
        var w = switcher
        if w.groups.count == 3 { w.groups[0].toggle = .switcher; w.groups[2].toggle = .keymap }
        return [
            page(.launchpad, launchpad),
            page(.search, s),
            page(.clips, clips),
            page(.shot, shot),
            page(.ask, ask),
            page(.switcher, w, short: L("⌘Tab 和键盘映射", "⌘Tab & Key Mapping", "⌘Tab y teclas", "\u{2066}⌘Tab\u{2069} وتعيين المفاتيح")),
        ]
    }

    private typealias Content = (title: String, pitch: String, groups: [TourGroup], tips: [String])
    private static func page(_ f: TourFeature, _ c: Content, short: String? = nil) -> TourPage {
        TourPage(feature: f, title: c.title, short: short ?? c.title, pitch: c.pitch, groups: c.groups, tips: c.tips)
    }

    // launchpad
    static var launchpad: (title: String, pitch: String, groups: [TourGroup], tips: [String]) {
        (L("启动台", "Launchpad", "Launchpad", "\u{2066}Launchpad\u{2069}"),
         L("所有 App 一页页铺开，点一下就打开", "All your apps, laid out page by page; click one to open it", "Todas tus apps, página a página; haz clic en una para abrirla", "كل تطبيقاتك معروضة صفحة بعد صفحة، انقر أيًّا منها لفتحه"),
         [
            TourGroup(L("打开和翻页", "Open and Turn Pages", "Abrir y pasar páginas", "الفتح وتقليب الصفحات"), [
                TourRow([.pinch, .text(L("程序坞图标", "Dock icon", "Icono del Dock", "أيقونة \u{2066}Dock\u{2069}")), .search], L("打开启动台；手指张开就关上", "Open Launchpad; spread your fingers to close it", "Abre Launchpad; separa los dedos para cerrarlo", "افتح \u{2066}Launchpad\u{2069}، وافرد أصابعك لإغلاقه")),
                TourRow([.text(L("双指左右滑", "2-finger swipe ←→", "Deslizar 2 dedos ←→", "سحب بإصبعين \u{2066}←→\u{2069}")), .text(L("滚轮", "Scroll wheel", "Rueda del ratón", "عجلة الماوس"))], L("翻页；也能点最下面的小圆点", "Turn pages, or click the dots at the bottom", "Pasa de página, o haz clic en los puntos de abajo", "قلّب الصفحات، أو انقر النقاط في الأسفل")),
            ]),
            TourGroup(L("整理", "Arrange", "Organizar", "الترتيب"), [
                TourRow([.text(L("拖动", "Drag", "Arrastrar", "اسحب"))], L("换位置；拖到屏幕左右边停一下就翻页", "Move an icon; hold it at the left or right edge to turn the page", "Mueve un icono; mantenlo en el borde izquierdo o derecho para pasar de página", "انقل الأيقونة، وأبقِها عند الحافة اليسرى أو اليمنى لتقليب الصفحة")),
                TourRow([.text(L("拖到图标上", "Drag onto an icon", "Arrastrar sobre un icono", "اسحب فوق أيقونة"))], L("停一下就合成文件夹；拖到文件夹上松手就放进去", "Pause to make a folder; drop it on a folder to put it in", "Espera un momento para crear una carpeta; suéltalo sobre una carpeta para meterlo", "توقّف قليلًا لإنشاء مجلد، أو أفلته فوق مجلد لوضعه فيه")),
                TourRow([.text(L("点文件夹名", "Click folder name", "Clic en el nombre", "انقر اسم المجلد"))], L("改名字；文件夹要先点开", "Rename it (open the folder first)", "Cambia el nombre (abre antes la carpeta)", "أعد تسميته (افتح المجلد أولًا)")),
                TourRow([.text(L("空白处拉框", "Drag in empty space", "Arrastrar en zona vacía", "اسحب في مكان فارغ")), .text(L("⌘ 点图标", "⌘-click", "⌘ + clic", "\u{2066}⌘\u{2069} + نقر")), .key("⌘A")], L("选中好几个，一起拖走", "Select several icons and drag them together", "Selecciona varios iconos y arrástralos juntos", "حدّد عدة أيقونات واسحبها معًا")),
                TourRow([.text(L("拖进程序坞", "Drag to the Dock", "Arrastrar al Dock", "اسحب إلى \u{2066}Dock\u{2069}"))], L("固定在程序坞里", "Keep it in the Dock", "Se queda fija en el Dock", "يبقى مثبّتًا في \u{2066}Dock\u{2069}")),
                TourRow([.key("⌥")], L("按住，自己装的 App 出现 ✕，点它移到废纸篓", "Hold it: apps you installed show ✕; click ✕ to move one to the Trash", "Mantenla pulsada: las apps que instalaste muestran ✕; haz clic en ✕ para trasladar una a la Papelera", "اضغط عليه مع الاستمرار فتظهر علامة \u{2066}✕\u{2069} على التطبيقات التي ثبّتّها؛ انقرها لنقل التطبيق إلى سلة المهملات")),
            ]),
         ],
         [
            L("新装、刚更新的 App 名字前有蓝点；新装的排在最后一页", "New or just-updated apps have a blue dot before their name; new ones go on the last page", "Las apps nuevas o recién actualizadas llevan un punto azul antes del nombre; las nuevas van a la última página", "تظهر نقطة زرقاء قبل اسم التطبيق الجديد أو المحدَّث للتو، وتُضاف التطبيقات الجديدة إلى الصفحة الأخيرة"),
            L("想一键重排或备份：启动台里按 ⌘, 开设置，看「排列与备份」", "To rearrange everything at once or back it up, press ⌘, in Launchpad to open Settings, then see Layout & Backup", "Para reordenarlo todo de una vez o hacer una copia, pulsa ⌘, en Launchpad para abrir Ajustes y mira Disposición y copia", "لإعادة الترتيب دفعة واحدة أو للنسخ الاحتياطي، اضغط \u{2066}⌘,\u{2069} داخل \u{2066}Launchpad\u{2069} لفتح الإعدادات، ثم انظر «الترتيب والنسخ الاحتياطي»"),
              L("图标用的是系统原图，换到大屏幕上也一样清晰", "Icons use the system’s original artwork, so they stay sharp on large displays too", "Los iconos usan la ilustración original del sistema y se ven nítidos también en pantallas grandes", "الأيقونات تستخدم رسم النظام الأصلي فتبقى واضحة حتى على الشاشات الكبيرة"),
         ])
    }

    // search
    static var search: (title: String, pitch: String, groups: [TourGroup], tips: [String]) {
        (L("全能搜索", "Search Everything", "Búsqueda total", "البحث الشامل"),
         L("代替聚焦，一个框搜 App、系统设置、文件、网页和词典", "Replaces Spotlight: search apps, System Settings, files, the web and the dictionary from one field", "Sustituye a Spotlight: busca apps, Ajustes del Sistema, archivos, la web y el diccionario desde un solo campo", "يحل محل \u{2066}Spotlight\u{2069}: ابحث في التطبيقات وإعدادات النظام والملفات والويب والقاموس من حقل واحد"),
         [
            TourGroup("", [
                TourRow([.search], L("打开启动台，直接打字就搜；再按一次关", "Opens Launchpad; just start typing to search. Press again to close", "Abre Launchpad; empieza a escribir para buscar. Pulsa otra vez para cerrar", "يفتح \u{2066}Launchpad\u{2069}؛ ابدأ الكتابة للبحث مباشرة، واضغط مجددًا للإغلاق")),
                TourRow([], L("App 按名字、拼音首字母、用途找，打错字母也行，常选的排第一", "Find apps by name, initials or what they do, even with typos; your usual pick comes first", "Busca apps por nombre, iniciales o para qué sirven, aunque escribas mal; lo que sueles elegir sale primero", "ابحث عن التطبيقات بالاسم أو بما تفعله، حتى مع خطأ إملائي، ويأتي اختيارك المعتاد أولًا")),
                TourRow([], L("算式、换算单位直接出结果，回车拷贝（12*3、100斤）", "Sums and unit conversions show the answer right away; Return copies it (12*3, 5km)", "Las operaciones y conversiones de unidades dan el resultado al instante; Retorno lo copia (12*3, 5km)", "العمليات الحسابية وتحويل الوحدات تظهر نتيجتها فورًا، وزر الرجوع ينسخها (\u{2066}12*3\u{2069}، \u{2066}5km\u{2069})")),
                TourRow([], L("打「锁屏」「关机」「退出 备忘录」回车执行，关机这类会先问", "Type “Lock Screen”, “Shut Down” or “Quit Notes” and press Return; Shut Down and the like ask first", "Escribe “Bloquear pantalla”, “Apagar” o “Salir de Notas” y pulsa Retorno; Apagar y similares preguntan antes", "اكتب «قفل الشاشة» أو «إيقاف التشغيل» أو «إنهاء الملاحظات» واضغط رجوع؛ وإيقاف التشغيل وما شابهه يسأل أولًا")),
                TourRow([], L("打网址回车直接打开，比如 apple.com", "Type an address like apple.com and press Return to open it", "Escribe una dirección como apple.com y pulsa Retorno para abrirla", "اكتب عنوانًا مثل \u{2066}apple.com\u{2069} واضغط رجوع لفتحه")),
            ]),
            TourGroup(L("文件", "Files", "Archivos", "الملفات"), [
                TourRow([.key("↩"), .key("⌘C")], L("拷贝选中的文件，回到原来的 App 就能粘贴，和最近拷贝一样；⌘C 还能拷算式结果、网址", "Copy the selected file and you’re back in your app, ready to paste, just like Recent Copies; ⌘C also copies results and web addresses", "Copia el archivo seleccionado y vuelves a tu app, listo para pegar, igual que en Copias recientes; ⌘C también copia resultados y direcciones web", "انسخ الملف المحدد لتعود إلى تطبيقك جاهزًا للصق، كما في النسخ الأخيرة؛ و\u{2066}⌘C\u{2069} ينسخ النتائج وعناوين الويب أيضًا")),
                TourRow([.key("⌘↩")], L("在访达中显示这个文件；文件夹按回车直接在访达里打开", "Show the file in Finder; Return on a folder opens it in Finder", "Muestra el archivo en Finder; Retorno sobre una carpeta la abre en Finder", "أظهر الملف في Finder؛ والضغط على رجوع فوق مجلد يفتحه في Finder")),
                TourRow([.space, .key("⌘Y")], L("预览文件，能点进去选字拷贝；空格要先用 ↑↓ 选到或鼠标指到", "Preview a file and select or copy its text; for Space, pick the file with ↑↓ or point at it first", "Previsualiza el archivo y selecciona o copia su texto; para usar Espacio, elígelo antes con ↑↓ o apunta a él", "عاين الملف وحدّد نصه وانسخه؛ وللمعاينة بالمسافة اختره أولًا بـ \u{2066}↑↓\u{2069} أو أشِر إليه بالمؤشر")),
                TourRow([.text(L("右键", "Right-click", "Clic derecho", "النقر الأيمن"))], L("文件上选「搜索时不显示 .py 文件」，这类文件不再出现", "On a file, choose “Hide .py Files from Search” to stop seeing that file type", "Sobre un archivo, elige “Ocultar archivos .py en la búsqueda” y ese tipo deja de aparecer", "على ملف، اختر «إخفاء ملفات \u{2066}.py\u{2069} من البحث» فيختفي هذا النوع من النتائج")),
            ]),
            TourGroup(L("和 Siri AI 一起用", "Working with Siri AI", "Con Siri AI", "العمل مع \u{2066}Siri AI\u{2069}"), [
                TourRow([.space, .swipe], L("在启动台里切到 Siri AI", "In Launchpad, switch to Siri AI", "En Launchpad, pasa a Siri AI", "داخل \u{2066}Launchpad\u{2069}، انتقل إلى \u{2066}Siri AI\u{2069}")),
                TourRow([.swipe], L("打了字再下拉，把这句话交给 Siri AI 回答", "After typing, swipe down and Siri AI answers what you typed", "Tras escribir, desliza hacia abajo y Siri AI responde a lo que escribiste", "بعد الكتابة اسحب للأسفل ليجيب \u{2066}Siri AI\u{2069} عمّا كتبته")),
            ]),
         ],
         [
            L("在 设置 → 搜索 里允许后，还能搜备忘录、信息、邮件、日历等", "Allow access in Settings → Search to also search Notes, Messages, Mail, Calendar and more", "Permite el acceso en Ajustes → Búsqueda para buscar también en Notas, Mensajes, Mail, Calendario y más", "اسمح بالوصول من الإعدادات ← البحث لتبحث أيضًا في الملاحظات والرسائل والبريد والتقويم وغيرها"),
              L("用 ↑↓ 选到 App、网页搜索、问 AI 这些不是文件的，按空格和回车一样直接打开", "With ↑↓ on an app, web search or Ask AI (anything that isn’t a file), Space opens it just like Return", "Con ↑↓ sobre una app, la búsqueda web o Preguntar a la IA (lo que no sea un archivo), Espacio lo abre igual que Retorno", "عند اختيار تطبيق أو بحث الويب أو «اسأل الذكاء الاصطناعي» بـ ↑↓ (أي ما ليس ملفًا)، تفتحه المسافة مثل مفتاح الرجوع"),
         ])
    }

    // clips
    static var clips: (title: String, pitch: String, groups: [TourGroup], tips: [String]) {
        (L("最近拷贝", "Recent Copies", "Copias recientes", "النسخ الأخيرة"),
         L("记住最近拷过的文字、图片和文件，随时拿回来再用", "Remembers the text, images and files you’ve copied lately, ready to use again", "Recuerda el texto, las imágenes y los archivos que has copiado hace poco, listos para volver a usarlos", "يتذكر النصوص والصور والملفات التي نسختها مؤخرًا لتستخدمها مجددًا متى شئت"),
         [
            TourGroup(L("打开和收起", "Open and close", "Abrir y cerrar", "الفتح والإغلاق"), [
                TourRow([.clip], L("随时打开最近拷贝，再按一次关掉", "Open Recent Copies from anywhere; press again to close", "Abre Copias recientes desde cualquier lugar; pulsa otra vez para cerrar", "افتح النسخ الأخيرة من أي مكان، واضغط مجددًا للإغلاق")),
                TourRow([.key("↓")], L("启动台里点一下搜索框，再按 ↓ 也能打开", "In Launchpad, click the search field, then press ↓ to open it too", "En Launchpad, haz clic en el campo de búsqueda y pulsa ↓ para abrirlas también", "في \u{2066}Launchpad\u{2069}، انقر حقل البحث ثم اضغط \u{2066}↓\u{2069} لفتحها أيضًا")),
                TourRow([.key("Esc"), .text(L("点外面", "Click outside", "Clic fuera", "انقر خارجها")), .swipe], L("收起；在别的 App 里打开的，直接回到那个 App", "Close it; if you opened it from another app, you’re right back in that app", "Ciérralas; si las abriste desde otra app, vuelves directamente a ella", "أغلقها؛ وإن فتحتها من تطبيق آخر تعود إليه مباشرة")),
            ]),
            TourGroup(L("拷贝和预览", "Copy and preview", "Copiar y previsualizar", "النسخ والمعاينة"), [
                TourRow([.key("↩"), .key("⌘C"), .text(L("单击", "Click", "Clic", "نقرة"))], L("拷贝这条并自动回到原来的 App，按 ⌘V 就能粘贴", "Copies it and takes you right back to your app; paste with ⌘V", "Lo copia y te devuelve al instante a tu app; pégalo con ⌘V", "ينسخه ويعيدك فورًا إلى تطبيقك؛ الصقه بـ \u{2066}⌘V\u{2069}")),
                TourRow([.key("1–9")], L("直接拷第几条，不用先选", "Copy that numbered item right away, no selecting needed", "Copia al instante el elemento con ese número, sin seleccionarlo", "انسخ العنصر بهذا الرقم فورًا دون تحديده أولًا")),
                TourRow([.space], L("预览选中这条，↑↓ 换着看，Esc 只关预览", "Preview the selected item; ↑↓ switches items, Esc closes just the preview", "Previsualiza el elemento seleccionado; ↑↓ cambia de elemento y Esc cierra solo la vista previa", "عاين العنصر المحدد؛ \u{2066}↑↓\u{2069} للتنقل بين العناصر، و\u{2066}Esc\u{2069} يغلق المعاينة فقط")),
                TourRow([.key("→")], L("一次拷的好几个文件：在右边拆开，一个一行；回车、⌘C 只拷选中的那个，空格预览，← 收起", "When one copy holds several files: open them on the right, one per row; Return or ⌘C copies just the selected one, Space previews it, ← closes them", "Si una copia tiene varios archivos: ábrelos a la derecha, uno por fila; Retorno o ⌘C copian solo el seleccionado, Espacio lo previsualiza y ← los cierra", "إذا ضمّت نسخة واحدة عدة ملفات: افتحها على اليمين، ملف في كل صف؛ الرجوع أو \u{2066}⌘C\u{2069} ينسخ المحدد فقط، والمسافة تعاينه، و\u{2066}←\u{2069} يغلقها")),
                TourRow([.text(L("拖动", "Drag", "Arrastrar", "سحب"))], L("在预览里拖着选字，⌘C 拷一段，⌘A 全选", "Drag in the preview to select text; ⌘C copies it, ⌘A selects all", "Arrastra en la vista previa para seleccionar texto; ⌘C lo copia y ⌘A selecciona todo", "اسحب داخل المعاينة لتحديد النص؛ \u{2066}⌘C\u{2069} ينسخه و\u{2066}⌘A\u{2069} يحدد الكل")),
            ]),
            TourGroup(L("记什么", "What it keeps", "Qué guarda", "ما الذي يحتفظ به"), [
                TourRow([], L("最多记 9 条，平时只放在内存里；退出、更新后再打开还在", "Keeps up to 9 copies, in memory while running; they’re still there after you quit or update and open it again", "Guarda hasta 9 copias, en memoria mientras está abierto; siguen ahí tras salir o actualizar y volver a abrirlo", "يحتفظ بما يصل إلى 9 نسخ في الذاكرة أثناء التشغيل، وتبقى موجودة بعد الإنهاء أو التحديث وإعادة الفتح")),
            ]),
         ],
         [
            L("在别的 App 里打开时，直接打字就能搜索，删光字又回到最近拷贝", "Opened it from another app? Just type to search; delete the text to get back to Recent Copies", "¿Las abriste desde otra app? Escribe para buscar y borra el texto para volver a Copias recientes", "إذا فتحتها من تطبيق آخر، فاكتب مباشرة للبحث، وامسح ما كتبته لتعود إلى النسخ الأخيرة"),
         ])
    }

    // shot
    static var shot: (title: String, pitch: String, groups: [TourGroup], tips: [String]) {
        (L("截图", "Screenshot", "Captura de pantalla", "لقطة الشاشة"),
         L("代替系统截图，截下来原地就能圈重点、遮隐私", "Replaces the system screenshot: point things out and hide private details right on the shot", "Sustituye la captura del sistema: señala lo importante y oculta lo privado sobre la propia captura", "بديل للقطة الشاشة في النظام: أبرز المهم وأخفِ الخاص على اللقطة نفسها"),
         [
            TourGroup(L("截取", "Capture", "Capturar", "الالتقاط"), [
                TourRow([.shot], L("出十字线，拖一块就截这块；触控板上双指滑着也能框", "Crosshairs appear: drag over an area to capture it, or just slide two fingers on the trackpad", "Aparece la cruz: arrastra sobre una zona para capturarla, o simplemente desliza dos dedos en el trackpad", "يظهر مؤشر التصويب: اسحب فوق منطقة لالتقاطها، أو مرّر إصبعين على لوحة التتبع")),
                TourRow([.text(L("点一下", "Click", "Clic", "نقرة")), .key("↩"), .space], L("截指针下面的窗口；指针在桌面上就截整个屏幕", "Capture the window under the pointer, or the whole screen if it’s over the desktop", "Captura la ventana bajo el puntero, o toda la pantalla si está sobre el escritorio", "التقاط النافذة تحت المؤشر، أو الشاشة كلها إذا كان فوق سطح المكتب")),
            ]),
            TourGroup(L("在图上画", "Draw on it", "Dibuja encima", "ارسم عليها"), [
                TourRow([.text(L("拖动", "Drag", "Arrastrar", "سحب"))], L("往右下拖是框，末尾勾一下变箭头；往别处拖是箭头", "Down-right makes a box (hook back at the end to get an arrow); any other direction makes an arrow", "Hacia abajo a la derecha, un recuadro (con un gancho al final, una flecha); en otra dirección, una flecha", "لأسفل اليمين لمربع (واعطف آخره قليلًا ليصير سهمًا)، وبأي اتجاه آخر لسهم")),
                TourRow([.text(L("双指画", "Two fingers", "Dos dedos", "بإصبعين"))], L("画线是箭头；圈画得圆变圆或椭圆，画得方变圆角框", "Lines become arrows; loops become a circle or ellipse if round, a rounded rectangle if boxy", "Las líneas se vuelven flechas; los trazos cerrados, círculo o elipse si son redondos y rectángulo redondeado si son cuadrados", "الخطوط تصبح أسهمًا، والحلقات تصبح دائرة أو قطعًا ناقصًا إن كانت مستديرة، ومستطيلًا بزوايا مستديرة إن كانت مربّعة")),
                TourRow([.text(L("来回搓", "Scrub", "Frotar", "فرك"))], L("打马赛克，搓到哪盖到哪", "Pixelate: whatever you scrub over gets covered", "Pixela: lo que frotes queda tapado", "للتمويه: كل ما تفركه يُغطّى")),
                TourRow([.text(L("双指轻点两下", "Two-finger double-tap", "Doble toque con dos dedos", "نقرتان بإصبعين"))], L("放大到 2 倍，细处好画，再点两下还原；按钮一直跟在截图右下角", "Zoom to 2× for fine details; do it again to go back. The buttons stay at the shot’s bottom-right corner", "Amplía al doble para los detalles; repítelo para volver. Los botones siguen en la esquina inferior derecha de la captura", "للتكبير إلى الضعف والعمل على التفاصيل، وكرّرها للعودة؛ تبقى الأزرار عند الزاوية السفلية اليمنى للّقطة")),
            ]),
            TourGroup(L("画好了", "When you’re done", "Al terminar", "عند الانتهاء"), [
                TourRow([.key("↩"), .text(L("双击", "Double-click", "Doble clic", "نقر مزدوج")), .key("⌘C")], L("拷贝好，也存一份进「下载」里的「截图」文件夹；截图外面双击也行", "Copy it and save a copy to the Screenshots folder in Downloads; double-clicking outside the shot works too", "Cópiala y guarda una copia en la carpeta Capturas de pantalla de Descargas; también vale doble clic fuera de la captura", "نسخها وحفظ نسخة في مجلد «لقطات الشاشة» داخل التنزيلات؛ ويصلح أيضًا النقر المزدوج خارج اللقطة")),
                TourRow([.key("⌘1–⌘4")], L("对应下面从左往右的按钮：问 ✦ AI、置顶、换颜色、完成", "The buttons below, left to right: Ask ✦ AI, Pin, Color, Done", "Los botones de abajo, de izquierda a derecha: Pregunta ✦ IA, Fijar, Color y Listo", "أزرار أسفل اللقطة بالترتيب: اسأل ✦ الذكاء، تثبيت، اللون، تم")),
                TourRow([.text(L("置顶", "Pin", "Fijar", "تثبيت"))], L("钉在原处浮在最上面：拖着挪，双指捏合缩放，双击关", "Keeps it floating on top, right where you took it: drag to move, pinch to resize, double-click to close", "La deja flotando encima, donde la tomaste: arrástrala para moverla, pellizca para cambiar el tamaño y haz doble clic para cerrarla", "تبقى عائمة فوق كل شيء في مكانها: اسحبها لنقلها، واضمم إصبعين لتغيير حجمها، وانقر مرتين لإغلاقها")),
            ]),
         ],
         [
            L("画错了按 ⌘Z 撤回，⇧⌘Z 重做；整张不要了按 Esc", "Made a mistake? ⌘Z undoes and ⇧⌘Z redoes; Esc throws the whole shot away", "¿Te equivocaste? ⌘Z deshace y ⇧⌘Z rehace; Esc descarta toda la captura", "أخطأت؟ \u{2066}⌘Z\u{2069} للتراجع و\u{2066}⇧⌘Z\u{2069} للإعادة، و\u{2066}Esc\u{2069} لإلغاء اللقطة كلها"),
            L("菜单开着也能截：先点开菜单，再按快捷键", "Open menus can be captured too: open the menu first, then press the shortcut", "También puedes capturar menús abiertos: abre el menú y luego pulsa el atajo", "يمكن التقاط القوائم المفتوحة أيضًا: افتح القائمة أولًا ثم اضغط الاختصار"),
              L("截图按屏幕上的原样存：16 位、广色域，颜色不打折", "Shots are saved exactly as shown on screen: 16-bit, wide color, nothing lost", "Las capturas se guardan tal como se ven en pantalla: 16 bits, color amplio, sin pérdidas", "تُحفظ اللقطات كما تظهر على الشاشة تمامًا: 16 بت وألوان واسعة دون فقد"),
         ])
    }

    // ask：本机的 AI App、API 小窗两种都讲（设置 →「问 AI」→「用什么问」）
    static var ask: (title: String, pitch: String, groups: [TourGroup], tips: [String]) {
        (L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي"),
         L("截图、文件、随手一句话，都能拿去问 AI", "Ask AI about a screenshot, a file or anything you type", "Pregunta a la IA sobre una captura, un archivo o lo que escribas", "اسأل الذكاء الاصطناعي عن لقطة شاشة أو ملف أو أي شيء تكتبه"),
         [
            TourGroup(L("怎么问", "How to ask", "Cómo preguntar", "كيف تسأل"), [
                TourRow([.ask], L("框一块屏幕直接进 API 小窗问，不经过编辑；不框按回车开一个空白的小窗", "Drag a box on the screen to ask in the API window right away, no editing; press Return without a box for an empty window", "Arrastra un recuadro para preguntar directamente en la ventana de API, sin editar; pulsa Retorno sin recuadro para una ventana vacía", "اسحب مربعًا على الشاشة لتسأل مباشرة في نافذة API دون تحرير، واضغط رجوع دون مربع لنافذة فارغة")),
                TourRow([.shot], L("截好图点「问 ✦ AI」（⌘1），画好的图一起带过去", "Take a screenshot, then click Ask ✦ AI (⌘1) to send it, markup and all", "Tras la captura, haz clic en Pregunta ✦ IA (⌘1) para enviarla con lo que dibujaste", "بعد اللقطة انقر «اسأل ✦ الذكاء» (\u{2066}⌘1\u{2069}) لإرسالها مع ما رسمته")),
                TourRow([.search], L("打字后选「问 AI」那一行回车；⌘↩ 让它以后排在「在网上搜索」前面", "Type, pick the Ask AI row and press Return; ⌘↩ puts it above Search the Web from then on", "Escribe, elige la fila Preguntar a la IA y pulsa Retorno; con ⌘↩ queda por encima de Buscar en la web desde entonces", "اكتب واختر سطر «اسأل الذكاء الاصطناعي» واضغط رجوع؛ و\u{2066}⌘↩\u{2069} يجعله فوق «البحث في الويب» من الآن فصاعدًا")),
                TourRow([.search], L("选到「问 AI」右边会列出本机能用的 AI：鼠标移过去或按 → 挑一个问，⌘↩ 把它设为默认", "With Ask AI selected, the AIs on this Mac are listed on the right: move the pointer over or press → to pick one, ⌘↩ makes it the default", "Con Preguntar a la IA seleccionado, a la derecha aparecen las IA de este Mac: mueve el puntero o pulsa → para elegir una; ⌘↩ la deja como predeterminada", "عند تحديد «اسأل الذكاء الاصطناعي» تظهر على اليمين تطبيقات الذكاء المتاحة على هذا الـ \u{2066}Mac\u{2069}: حرّك المؤشر إليها أو اضغط → لاختيار أحدها، و\u{2066}⌘↩\u{2069} يجعله الافتراضي")),
            ]),
            TourGroup(L("用什么问", "Ask with", "Preguntar con", "اسأل باستخدام"), [
                TourRow([], L("本机装的 AI App（Claude、ChatGPT、豆包等）：截图贴进它的对话框，你接着打字问；搜索框里打的字直接发出去", "An AI app on this Mac (Claude, ChatGPT and others): the screenshot is pasted into its chat for you to type your question; text from the search field is sent right away", "Una app de IA de este Mac (Claude, ChatGPT y otras): la captura se pega en su chat para que escribas la pregunta; el texto de la búsqueda se envía al momento", "تطبيق ذكاء اصطناعي على هذا الـ \u{2066}Mac\u{2069} (مثل \u{2066}Claude\u{2069} و\u{2066}ChatGPT\u{2069}): تُلصق لقطة الشاشة في محادثته لتكتب سؤالك، والنص من حقل البحث يُرسل فورًا")),
                TourRow([], L("API 小窗：到 设置 →「问 AI」填自己的 AI 接口，Claude、ChatGPT、Gemini、DeepSeek 这类都行，选能看图的模型", "API window: add your own AI service in Settings → Ask AI. Claude, ChatGPT, Gemini, DeepSeek and similar all work; pick a model that accepts images", "Ventana de API: añade tu propio servicio de IA en Ajustes → Preguntar a la IA. Sirven Claude, ChatGPT, Gemini, DeepSeek y similares; elige un modelo que acepte imágenes", "نافذة API: أضف خدمة الذكاء الاصطناعي الخاصة بك في الإعدادات ← اسأل الذكاء الاصطناعي. تعمل \u{2066}Claude\u{2069} و\u{2066}ChatGPT\u{2069} و\u{2066}Gemini\u{2069} و\u{2066}DeepSeek\u{2069} وما شابهها؛ اختر نموذجًا يقبل الصور")),
            ]),
            TourGroup(L("API 小窗里", "In the API window", "En la ventana de API", "في نافذة API"), [
                TourRow([.key("↩")], L("发出去；答完还能接着问", "Sends your question; after the answer, keep asking", "Envía la pregunta; tras la respuesta, puedes seguir preguntando", "يرسل السؤال؛ وبعد الإجابة يمكنك متابعة السؤال")),
                TourRow([.key("⌘V"), .text(L("拖进来", "Drag in", "Arrastrar", "اسحب وأفلت"))], L("加图片、文件，一次几个都行；文字、代码、PDF、Word 都能读", "Add images and files, several at once; text, code, PDF and Word all work", "Añade imágenes y archivos, varios a la vez; sirven texto, código, PDF y Word", "أضف صورًا وملفات، عدة منها معًا؛ تعمل النصوص والأكواد و\u{2066}PDF\u{2069} و\u{2066}Word\u{2069}")),
                TourRow([], L("回答能选字拷贝；输入框右边的按钮一下拷走最新的回答", "Select text in an answer to copy it; the button next to the input copies the latest answer", "Selecciona texto de la respuesta para copiarlo; el botón junto al campo copia la última respuesta", "حدّد نصًا من الإجابة لنسخه؛ والزر بجانب حقل الكتابة ينسخ آخر إجابة")),
                TourRow([], L("AI 写的文件出成小卡片：点「存到下载」，或直接拖到桌面", "Files the AI writes show up as cards: click Save to Downloads, or drag one to the desktop", "Los archivos que escribe la IA salen como tarjetas: haz clic en Guardar en Descargas o arrástralos al escritorio", "الملفات التي يكتبها الذكاء الاصطناعي تظهر كبطاقات: انقر «حفظ في التنزيلات» أو اسحبها إلى سطح المكتب")),
                TourRow([.key("⌘W")], L("关掉这个小窗口；⌥⌘W 全关，最多同时开 2 个", "Closes this window; ⌥⌘W closes them all. Up to 2 can be open at once", "Cierra esta ventana; ⌥⌘W las cierra todas. Puede haber hasta 2 abiertas a la vez", "يغلق هذه النافذة؛ و\u{2066}⌥⌘W\u{2069} يغلقها كلها. يمكن فتح نافذتين معًا كحد أقصى")),
            ]),
         ],
         [
            L("API 小窗用 Claude 时会自己上网查；别家要选自带联网的模型", "In the API window, Claude searches the web by itself when needed; with other services, pick a model that can search the web", "En la ventana de API, Claude busca en la web por sí solo cuando hace falta; con otros servicios, elige un modelo que busque en la web", "في نافذة API يبحث \u{2066}Claude\u{2069} في الويب بنفسه عند الحاجة؛ ومع الخدمات الأخرى اختر نموذجًا يبحث في الويب"),
              L("小窗已经开满 2 个时，截图会先放进剪贴板：⌘W 关一个，再 ⌘V 贴进去", "If 2 windows are already open, the shot goes to the clipboard: close one with ⌘W, then paste with ⌘V", "Si ya hay 2 ventanas abiertas, la captura va al portapapeles: cierra una con ⌘W y pega con ⌘V", "إذا كانت نافذتان مفتوحتين فستُنسخ اللقطة إلى الحافظة: أغلق واحدة بـ \u{2066}⌘W\u{2069} ثم الصق بـ \u{2066}⌘V\u{2069}"),
         ])
    }

    // switcher
    static var switcher: (title: String, pitch: String, groups: [TourGroup], tips: [String]) {
        (L("⌘Tab 切换 App 和键盘映射", "⌘Tab App Switcher & Key Mapping", "Selector de apps ⌘Tab y asignación de teclas", "مبدّل التطبيقات \u{2066}⌘Tab\u{2069} وتعيين المفاتيح"),
         L("⌘Tab 只列有窗口的 App，选到哪个就预览它的窗口；还能让一个键当另一个键用，比如让大写锁定当回车", "⌘Tab shows only apps with windows and previews the selected app’s windows, and you can make one key act as another, for example Caps Lock as Return", "⌘Tab solo muestra apps con ventanas y previsualiza las de la app elegida, y puedes hacer que una tecla funcione como otra, por ejemplo Bloq Mayús como Retorno", "يعرض \u{2066}⌘Tab\u{2069} التطبيقات ذات النوافذ فقط مع معاينة نوافذ التطبيق المحدد، ويمكنك جعل مفتاح يعمل كمفتاح آخر، مثل \u{2066}Caps Lock\u{2069} كمفتاح الإدخال"),
         [
            TourGroup(L("⌘Tab 切换 App", "⌘Tab app switcher", "Selector de apps ⌘Tab", "مبدّل التطبيقات \u{2066}⌘Tab\u{2069}"), [
                TourRow([.key("⌘Tab")], L("按住 ⌘ 连按 Tab 选 App，松开 ⌘ 就切过去", "Hold ⌘ and press Tab to pick an app; release ⌘ to switch to it", "Mantén ⌘ y pulsa Tab para elegir una app; suelta ⌘ para cambiar a ella", "اضغط \u{2066}⌘\u{2069} مع الاستمرار واضغط \u{2066}Tab\u{2069} لاختيار تطبيق، ثم أفلت \u{2066}⌘\u{2069} للانتقال إليه")),
                TourRow([], L("选到哪个 App，面板下面就显示它的窗口；点其中一个，直接切到那个窗口（可以在设置里关掉）", "The selected app’s windows appear below the switcher; click one to go straight to that window (you can turn this off in Settings)", "Las ventanas de la app elegida aparecen debajo del selector; haz clic en una para ir directamente a ella (puedes desactivarlo en Ajustes)", "تظهر نوافذ التطبيق المحدد أسفل المبدّل؛ انقر إحداها للانتقال إليها مباشرة (يمكن إيقاف ذلك من الإعدادات)")),
                TourRow([], L("窗口全最小化的 App，切过去会自动放出一个", "If all of an app’s windows are minimized, switching to it brings one back", "Si todas las ventanas de una app están minimizadas, al cambiar a ella se restaura una", "إذا كانت كل نوافذ التطبيق مصغّرة، فإن التبديل إليه يعيد إحداها")),
            ]),
            TourGroup(L("⌘ 还按着时", "While still holding ⌘", "Sin soltar ⌘", "دون إفلات \u{2066}⌘\u{2069}"), [
                TourRow([.key("⇧⌘Tab"), .key("←→")], L("往回选；方向键也能左右选", "Go backward; the arrow keys work too", "Ve hacia atrás; las flechas también sirven", "التنقل إلى الخلف؛ وتعمل مفاتيح الأسهم أيضًا")),
                TourRow([.key("Q")], L("强制退出选中的 App，它留在菜单栏、后台的也一起关；没存的可能会丢", "Force quit the selected app, plus anything it leaves in the menu bar or background; unsaved changes may be lost", "Fuerza la salida de la app elegida y de lo que deja en la barra de menús o en segundo plano; puedes perder lo que no hayas guardado", "فرض إنهاء التطبيق المحدد مع ما يتركه في شريط القوائم أو في الخلفية؛ قد يضيع ما لم يُحفظ")),
                TourRow([.key("↑↓")], L("切过去并显示它的所有窗口", "Switch to it and show all its windows", "Cambia a ella y muestra todas sus ventanas", "الانتقال إليه وعرض كل نوافذه")),
                TourRow([.key("Esc")], L("不切了，留在原来的 App", "Cancel and stay in the current app", "Cancela y quédate en la app actual", "الإلغاء والبقاء في التطبيق الحالي")),
            ]),
            TourGroup(L("键盘映射", "Key mapping", "Asignación de teclas", "تعيين المفاتيح"), [
                TourRow([], L("点右边那个键，再按想换成的键，比如大写锁定换成回车；点「添加…」改别的键", "Click the key on the right, then press what it should become, such as Caps Lock into Return; click Add… to change another key", "Haz clic en la tecla de la derecha y pulsa en qué se convierte, por ejemplo Bloq Mayús en Retorno; con Añadir… cambias otra tecla", "انقر المفتاح على اليمين ثم اضغط ما يصبح عليه، مثل Caps Lock إلى Return؛ وانقر «إضافة…» لتغيير مفتاح آخر")),
                TourRow([], L("所有键盘、所有 App 都有效，输密码时也一样", "Works on every keyboard and in every app, even in password fields", "Funciona en todos los teclados y apps, incluso al escribir contraseñas", "يعمل على كل لوحات المفاتيح وفي كل التطبيقات، حتى عند كتابة كلمات المرور")),
                TourRow([], L("换成它自己就是不改；退出启动台+，键盘就还原", "A key set to itself is left unchanged; quit Launchpad+ and your keys go back to normal", "Una tecla asignada a sí misma no cambia; sal de Launchpad+ y las teclas vuelven a ser como antes", "المفتاح المعيَّن إلى نفسه لا يتغير؛ وأنهِ \u{2066}Launchpad+\u{2069} لتعود المفاتيح كما كانت")),
            ]),
         ],
         [
            L("远程控制、虚拟机全屏时（或在它的窗口里点一下），⌘Tab 和快捷键交给那台电脑", "When a remote-control or VM app is full screen (or after you click in its window), ⌘Tab and the shortcuts go to that computer", "Cuando una app de control remoto o máquina virtual está a pantalla completa (o tras hacer clic en su ventana), ⌘Tab y los atajos van a ese ordenador", "عندما يكون تطبيق تحكم عن بُعد أو جهاز افتراضي بملء الشاشة (أو بعد النقر في نافذته)، يذهب \u{2066}⌘Tab\u{2069} والاختصارات إلى ذلك الكمبيوتر"),
              L("面板开着时也能按截图快捷键，把面板截下来", "The screenshot shortcut still works while the switcher is showing, so you can capture it", "El atajo de captura sigue funcionando con el selector abierto, así puedes capturarlo", "يعمل اختصار لقطة الشاشة أثناء ظهور المبدّل، فيمكنك التقاطه"),
              L("按 Q 只关这个 App 自己的进程，终端里正在跑的命令不受影响", "Q only ends the app’s own processes; commands running in Terminal are left alone", "Q solo termina los procesos de la propia app; los comandos que se ejecutan en Terminal no se tocan", "\u{2066}Q\u{2069} ينهي عمليات التطبيق نفسه فقط، ولا يمسّ الأوامر الجارية في الطرفية"),
         ])
    }
}

// MARK: - 向导窗口

struct WelcomeView: View {
    @ObservedObject var settings: AppSettings
    let controller: Controller
    let firstRun: Bool      // 第一次打开：翻到权限页时才按开关接管；再看一次：开关马上生效（和设置里一样）
    var updated: String? = nil   // 换了新版后打开：更新到的版本
    var news: [(title: String, items: [String])] = []   // 本次更新：发布页上比原来那版新的几版各改了什么
    var newsImage: NSImage? = nil   // 发布页说明里带的图
    @ObservedObject private var status = SettingsStatus.shared
    @ObservedObject private var askStore = AskStore.shared
    @State private var page: Int
    @State private var login = true   // 第一次打开时的「登录时自动打开」（翻到权限页时才生效）
    @State private var chose = false  // 第一次打开：已经按开关接管了
    @State private var askApps: [AskApp.Found] = []
    @State private var hoverTile: Int?

    init(settings: AppSettings, controller: Controller, firstRun: Bool,
         updated: String? = nil, news: [(title: String, items: [String])] = [], newsImage: NSImage? = nil, startPage: Int = 0) {
        self.settings = settings
        self.controller = controller
        self.firstRun = firstRun
        self.updated = updated
        self.news = news
        self.newsImage = newsImage
        _page = State(initialValue: max(0, min(startPage, Self.steps(updated).count - 1)))
    }

    /// 有哪几页：新装、再看一次是 欢迎 → 6 个功能 → 权限 → 赞助；换了新版是 本次更新 → 6 个功能 → 权限 → 赞助（2026-12-13 我定的：本次更新在点更新时已经看过，更新完还要把每个功能怎么用再讲一遍）
    private enum Step: Equatable { case news, welcome, feature(Int), permissions, sponsor }
    private static func steps(_ updated: String?) -> [Step] {
        updated == nil ? [.welcome] + Tour.pages.indices.map { .feature($0) } + [.permissions, .sponsor]
                       : [.news] + Tour.pages.indices.map { .feature($0) } + [.permissions, .sponsor]
    }
    private var steps: [Step] { Self.steps(updated) }
    private var step: Step { steps[min(page, steps.count - 1)] }

    private var hk: String { HotKeyText.text(code: settings.data.hotKeyCode, mods: settings.data.hotKeyMods) }
    private var clipHK: String { HotKeyText.text(code: settings.data.clipHotCode, mods: settings.data.clipHotMods) }
    private var shotHK: String { HotKeyText.text(code: settings.data.shotHotCode, mods: settings.data.shotHotMods) }

    var flat = false   // 测试画图用：不套滚动区，整页多高画多高（画图的画不出滚动区里的东西）

    var body: some View {
        VStack(spacing: 0) {
            if flat {
                pageContent
            } else {
                ScrollView { pageContent }.scrollBounceBehavior(.basedOnSize)
            }
            Divider().opacity(0.6)
            buttons.padding(.horizontal, 26).padding(.top, 14).padding(.bottom, 20)
        }
        // 高度跟着窗口走、不写死：窗口顶上标题栏那一条系统不让放东西，写死成窗口那么高的话整页被往下顶，按钮就贴到窗口底边上了
        .frame(width: 700).frame(maxHeight: flat ? nil : .infinity)
        .animation(.smooth(duration: 0.2), value: page)
        .onChange(of: page) { SettingsStatus.shared.watch("welcome", step == .permissions) }
        .onAppear { if step == .permissions { SettingsStatus.shared.watch("welcome", true) } }
        .onDisappear { SettingsStatus.shared.watch("welcome", false) }
    }

    private var pageContent: some View {
        let pages = Tour.pages
        return Group {
            switch step {
            case .news: newsPage
            case .welcome: welcomePage(pages)
            case .feature(let i): featurePage(pages[i])
            case .permissions: permissionsPage
            case .sponsor: sponsor
            }
        }
        .padding(.horizontal, 26).padding(.top, flat ? 26 : 12).padding(.bottom, 16)   // 上面已经空着标题栏那一条
        .id(page)
        .transition(.opacity)
    }

    /// 翻到第 p 页（继续、上一步、欢迎页的格子、下面的小圆点都走这里）。第一次打开：翻到权限页或赞助页时按开关接管
    private func go(_ p: Int) {
        let p = max(0, min(p, steps.count - 1))
        if firstRun && updated == nil && !chose && (steps[p] == .permissions || steps[p] == .sponsor) {
            chose = true
            controller.welcomeChose(skipAll: false, login: login)
        }
        page = p
    }

    // MARK: 欢迎：一句话介绍，6 个功能各一个格子（点了翻到那一页）

    private func welcomePage(_ pages: [TourPage]) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("欢迎使用启动台+", "Welcome to Launchpad+", "Te damos la bienvenida a Launchpad+", "مرحبًا بك في \u{2066}Launchpad+\u{2069}"))
                        .font(.title2.bold())
                    Text(L("找回 Mac 上的启动台，另带全能搜索、最近拷贝、截图、问 AI、⌘Tab 切换和键盘映射。接下来一个功能一页，开关、快捷键当场就能改，以后在设置里也能改。",
                           "Brings Launchpad back to your Mac, plus all-in-one search, Recent Copies, screenshots, Ask AI, ⌘Tab switching and key mapping. Each feature gets its own page next, where you can set it up right away; you can change them later in Settings too.",
                           "Recupera Launchpad en tu Mac, con búsqueda total, Copias recientes, capturas, Preguntar a la IA, cambio de apps con ⌘Tab y asignación de teclas. A continuación cada función tiene su página, donde puedes configurarla al momento; también puedes cambiarlas luego en Ajustes.",
                           "يعيد \u{2066}Launchpad\u{2069} إلى جهاز \u{2066}Mac\u{2069}، مع بحث شامل والنسخ الأخيرة ولقطات الشاشة وسؤال الذكاء الاصطناعي والتبديل بـ \u{2066}⌘Tab\u{2069} وتعيين المفاتيح. تاليًا لكل ميزة صفحتها حيث يمكنك إعدادها فورًا، ويمكنك تغييرها لاحقًا من الإعدادات أيضًا."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(Array(pages.enumerated()), id: \.offset) { i, p in
                    Button { go(i + 1) } label: {
                        VStack(spacing: 10) {
                            FeatureIcon(feature: p.feature, size: 44)
                            Text(p.short).font(.body.weight(.medium)).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 112)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(hoverTile == i ? 0.09 : 0.05)))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoverTile = $0 ? i : (hoverTile == i ? nil : hoverTile) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(L("登录 Mac 时自动打开", "Open at login", "Abrir al iniciar sesión", "الفتح عند تسجيل الدخول"), isOn: loginBinding)
                    .toggleStyle(.checkbox)
                Text(L("退出启动台+ 就把这些全部还给系统。不收集任何数据。",
                       "Quit Launchpad+ to give all of this back to the system. It collects no data.",
                       "Sal de Launchpad+ para devolver todo esto al sistema. No recopila datos.",
                       "أنهِ \u{2066}Launchpad+\u{2069} لإعادة كل هذا إلى النظام. لا يجمع أي بيانات."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var loginBinding: Binding<Bool> {
        firstRun ? $login : Binding(get: { status.loginOn }, set: { status.setLogin($0) })
    }

    // MARK: 一个功能一页：上面名字、一句话、开关（和快捷键），下面一组一组「键帽 → 做什么」，最后小技巧

    private func featurePage(_ p: TourPage) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                FeatureIcon(feature: p.feature, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.title).font(.title2.bold())
                    Text(p.pitch).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                // 最近拷贝一直开着，没有开关
                if p.feature != .clips, !p.groups.contains(where: { $0.toggle != nil }) { toggle(p.feature).padding(.top, 4) }
            }
            setup(p.feature)
            guideCard(p)
            if !p.tips.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(p.tips.enumerated()), id: \.offset) { _, t in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "lightbulb").foregroundStyle(.secondary)
                            Text(t).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private func toggle(_ f: TourFeature) -> some View {
        Toggle("", isOn: binding(f)).labelsHidden().toggleStyle(.switch)
    }

    private func binding(_ f: TourFeature) -> Binding<Bool> {
        switch f {
        case .launchpad: return $settings.data.replaceSystem
        case .search: return $settings.data.spotlightOn
        case .clips: return $settings.data.clipHotOn
        case .shot: return $settings.data.shotOn
        case .ask: return $settings.data.askOn
        case .switcher: return $settings.data.switcherOn
        case .keymap: return .constant(true)   // 没有开关，一直开着
        }
    }

    /// 开着时标题下面一行：快捷键就地改；问 AI 选用什么问
    @ViewBuilder private func setup(_ f: TourFeature) -> some View {
        let d = settings.data
        switch f {
        case .search where d.spotlightOn:
            setupRow(L("快捷键", "Shortcut", "Atajo", "الاختصار")) { HotKeyRecorder(settings: settings, controller: controller) }
        case .clips where d.clipHotOn:
            setupRow(L("快捷键", "Shortcut", "Atajo", "الاختصار")) {
                HotKeyRecorder(settings: settings, controller: controller, code: \.clipHotCode, mods: \.clipHotMods, defCode: 9, defMods: optionKey)
            }
        case .shot where d.shotOn:
            setupRow(L("快捷键", "Shortcut", "Atajo", "الاختصار")) {
                HotKeyRecorder(settings: settings, controller: controller, code: \.shotHotCode, mods: \.shotHotMods, defCode: 21, defMods: shiftKey | cmdKey)
            }
        case .ask where d.askOn:
            setupRow(L("快捷键", "Shortcut", "Atajo", "الاختصار")) {
                HotKeyRecorder(settings: settings, controller: controller, code: \.askHotCode, mods: \.askHotMods, defCode: 19, defMods: shiftKey | cmdKey)
            }
            setupRow(L("用什么问", "Ask with", "Preguntar con", "اسأل باستخدام")) {
                Picker("", selection: askChoice) {
                    Text(L("API 小窗", "API window", "Ventana de API", "نافذة API")).tag("")
                    ForEach(askApps) { Text($0.name).tag($0.id) }
                    if let a = AskApp.find(d.askApp), !askApps.contains(a) { Text(a.name).tag(a.id) }
                    Divider()
                    Text(L("其他 App…", "Other App…", "Otra app…", "تطبيق آخر…")).tag("?")
                }
                .labelsHidden().fixedSize()
                .onAppear { askApps = AskApp.installed() }
                if AskApp.find(d.askApp) == nil && !askStore.config.ready {
                    Button(L("填 AI 接口…", "Set Up AI Service…", "Configurar servicio de IA…", "إعداد خدمة الذكاء الاصطناعي…")) {
                        SettingsNav.shared.pane = .ask
                        controller.openSettings()
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    private func setupRow<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10) {
            Text(label)
            content()
            Spacer(minLength: 0)
        }
        .padding(.leading, 70)   // 和标题对齐（图标 56 + 间距 14）
    }

    /// 「用什么问」：空 = API 小窗；"?" = 其他 App…（弹出来挑，挑好才换）。和 设置 →「问 AI」里那个一样
    private var askChoice: Binding<String> {
        Binding(get: { AskApp.find(settings.data.askApp) == nil ? "" : settings.data.askApp },
                set: { v in
                    if v == "?" { AskApp.pick { settings.data.askApp = $0 } } else { settings.data.askApp = v }
                })
    }

    /// 一页的说明：一组一个小标题，每行左边键帽、右边做什么。左边那列跟着这页最宽的一排键帽走（最宽 230 点，放不下就折行），右边的字都从同一条线开始
    private func guideCard(_ p: TourPage) -> some View {
        let groups = p.groups.filter { !$0.siriOnly || SiriAI.available }
        let keyW = keyColumnWidth(groups.flatMap { $0.rows.map { chips($0.keys, on: p.feature) } })
        return VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(groups.enumerated()), id: \.offset) { gi, g in
                if !g.heading.isEmpty {
                    HStack(spacing: 10) {
                        Text(g.heading).font(.body.weight(.semibold))
                        Spacer(minLength: 0)
                        if let t = g.toggle, t != .keymap { toggle(t).controlSize(.small) }   // 键盘映射没有开关
                    }
                    .padding(.top, gi > 0 ? 10 : 0)
                }
                ForEach(Array(g.rows.enumerated()), id: \.offset) { _, r in
                    let keys = chips(r.keys, on: p.feature)
                    HStack(alignment: .top, spacing: 16) {
                        ChipFlow {
                            ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
                                HStack(spacing: 4) {
                                    KeyChip(text: k)
                                    if i < keys.count - 1 { Text("/").foregroundStyle(.tertiary) }
                                }
                            }
                        }
                        .frame(width: keyW, alignment: .leading)
                        Text(r.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, keys.isEmpty ? 0 : 1.5)   // 和键帽里的字对齐
                    }
                }
                if g.toggle == .keymap {
                    VStack(alignment: .leading, spacing: 6) { KeyMapEditor(settings: settings, inline: true) }
                        .padding(.top, 2)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    /// 左边那列多宽：这页最宽的一排键帽一行排开有多宽（键帽的字 + 左右各 7 点，中间「/」两边各 4 点），最宽 230 点
    private func keyColumnWidth(_ rows: [[String]]) -> CGFloat {
        let chipFont = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .medium)
        let slash = ("/" as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: .body)]).width
        func w(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: chipFont]).width + 14 }
        var widest: CGFloat = 0
        for ks in rows where !ks.isEmpty {
            var line: CGFloat = 0
            for k in ks { line += w(k) }
            line += CGFloat(ks.count - 1) * (slash + 8)
            widest = max(widest, line)
        }
        return min(230, ceil(widest) + 2)
    }

    /// 键帽上写什么：快捷键按设置里的写；在别的功能页上提到的快捷键，那个功能关着就不写（比如搜索关了，启动台那页不写搜索快捷键）
    private func chips(_ keys: [TourKey], on page: TourFeature) -> [String] {
        let d = settings.data
        return keys.compactMap { k in
            switch k {
            case .search: return page == .search || d.spotlightOn ? hk : nil
            case .clip: return page == .clips || d.clipHotOn ? clipHK : nil
            case .shot: return page == .shot || d.shotOn ? shotHK : nil
            case .ask: return HotKeyText.text(code: d.askHotCode, mods: d.askHotMods)
            case .pinch: return Welcome.pinch
            case .swipe: return Welcome.swipe
            case .space: return Welcome.space
            case .key(let s): return s
            case .text(let s): return s
            }
        }
    }

    // MARK: 权限（只列开着的功能用得到的，实时打勾）

    private var permissionsPage: some View {
        let allOK = permissionsAllOK(status)
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(allOK ? L("都准备好了", "All set", "Todo listo", "كل شيء جاهز")
                         : updated != nil ? L("更新后有权限要重新打开", "Some permissions need turning on again", "Hay permisos que volver a activar", "بعض الأذونات تحتاج إلى التفعيل مجددًا")
                         : L("打开权限", "Turn On Permissions", "Activa los permisos", "تفعيل الأذونات"))
                        .font(.title2.bold())
                    Text(allOK ? L("开着的功能现在都能用了。", "Everything you turned on works now.", "Ya funciona todo lo que activaste.", "كل ما شغّلته يعمل الآن.") : Welcome.allowHint)
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            PermissionRows()
        }
    }

    // MARK: 本次更新（换了新版后的第 1 页）

    private var newsPage: some View {
        let v = updated ?? Controller.version
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("已更新到 \(v)", "Updated to \(v)", "Actualizado a la \(v)", "تم التحديث إلى \(v)")).font(.title2.bold())
                    Text(news.isEmpty ? L("排列和设置都还在。", "Your layout and settings are unchanged.", "Tu disposición y tus ajustes no han cambiado.", "لم يتغيّر ترتيبك ولا إعداداتك.")
                         : L("排列和设置都还在。这次更新了这些：", "Your layout and settings are unchanged. Here’s what’s new:", "Tu disposición y tus ajustes no han cambiado. Esto es lo nuevo:", "لم يتغيّر ترتيبك ولا إعداداتك. إليك الجديد:"))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let img = newsImage {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 250)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if news.isEmpty {   // 没联网、发布页上还没写说明：给个链接
                Button(L("在 GitHub 上看这次更新了什么", "See What’s New on GitHub", "Ver las novedades en GitHub", "عرض الجديد على GitHub")) {
                    NSWorkspace.shared.open(Updater.releasePage(v))
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(news.enumerated()), id: \.offset) { _, s in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(s.title).font(.body.weight(.semibold))
                            NewsItems(items: s.items)
                        }
                    }
                }
                .environment(\.layoutDirection, .leftToRight)   // 说明只有中文、英文两份：阿拉伯语系统里也从左往右排
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            }
        }
    }

    // MARK: 赞助（最后一页）：「更多支付方式」用下面的联系开发者；不赞助也能用全部功能

    private var sponsor: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "heart.fill").font(.system(size: 26)).foregroundStyle(.pink)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(Color.pink.opacity(0.12)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("赞助", "Sponsor", "Patrocinio", "الرعاية")).font(.title2.bold())
                    Text(L("你好，我是启动台+ 的开发者。启动台+ 免费，所有功能都能用，以后也一样。如果它帮到了你，欢迎支持后续更新。",
                           "Hi, I make Launchpad+. It’s free, every feature included, and it’ll stay that way. If it helps you, your support keeps the updates coming.",
                           "Hola, te escribe quien desarrolla Launchpad+. Es gratis, con todas las funciones, y seguirá así. Si te resulta útil, tu apoyo ayuda a que sigan llegando actualizaciones.",
                           "مرحبًا! \u{2066}Launchpad+\u{2069} مجاني بكل ميزاته وسيبقى كذلك. إذا كان مفيدًا لك، فدعمك يساعد على استمرار التحديثات."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            // 「赞助」只在页标题说一次（2026-12-12 我说提到太多次赞助）：上面一句已经说了欢迎支持，这里不再起「赞助方式」的小标题
            SponsorWays()
            .padding(.horizontal, 14).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            VStack(alignment: .leading, spacing: 4) {
                Text(L("联系开发者", "Contact the Developer", "Contactar con el desarrollador", "التواصل مع المطوّر")).font(.body.weight(.semibold))
                ContactRows()
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
    }

    // MARK: 按钮：左边上一步（第一次打开的第 1 页是「全都不用」），中间小圆点（点了翻到那页），右边继续

    private var buttons: some View {
        HStack(spacing: 10) {
            if page == 0 {
                if firstRun && updated == nil {
                    Button(L("全都不用", "Use None", "No usar ninguna", "عدم استخدام أي منها")) { controller.welcomeChose(skipAll: true, login: false) }
                }
            } else {
                Button(L("上一步", "Back", "Atrás", "رجوع")) { go(page - 1) }
            }
            Spacer()
            if step == .sponsor {
                // 不赞助照样用：「下次一定」（Esc）和「开始使用」都是关掉向导，只是说法不同
                Button(L("下次一定", "Next Time, I Promise", "La próxima, prometido", "في المرة القادمة، أعدك")) { controller.welcomeFinished() }
                    .keyboardShortcut(.cancelAction)
                Button(updated == nil ? L("开始使用", "Get Started", "Empezar", "ابدأ") : L("继续使用", "Done", "Listo", "تم")) { controller.welcomeFinished() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(L("继续", "Continue", "Continuar", "متابعة")) { go(page + 1) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
        .overlay { dots }
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(0..<steps.count, id: \.self) { i in
                Capsule()
                    .fill(Color.primary.opacity(i == page ? 0.5 : 0.17))
                    .frame(width: i == page ? 18 : 7, height: 7)
                    .padding(4)
                    .contentShape(Rectangle())
                    .onTapGesture { go(i) }
            }
        }
    }
}

// MARK: - 设置 → 关于 里「本次更新」：这一版发布页上写的说明（和换了新版后向导第一页同一段）；没联网就给个去 GitHub 看的按钮

final class ReleaseNotes: ObservableObject {
    static let shared = ReleaseNotes()
    enum Load { case loading, done, failed }
    @Published private(set) var load: Load = .loading
    @Published private(set) var section: (title: String, items: [String])?
    private var started = false

    /// 打开「关于」时拿一次，拿到了就记住；没拿到下次打开再试
    func fetch() {
        guard !started || load == .failed else { return }
        started = true
        load = .loading
        Updater.notes(for: Controller.version) { [weak self] body in
            guard let self else { return }
            self.section = Updater.whatsNew(body, after: "", zh: Lang.zh).first
            self.load = self.section == nil ? .failed : .done
        }
    }
}

struct ReleaseNotesSection: View {
    @ObservedObject private var notes = ReleaseNotes.shared

    var body: some View {
        Section {
            switch notes.load {
            case .done:
                NewsItems(items: notes.section?.items ?? []).padding(.vertical, 4)
            case .loading:
                HStack { ProgressView().controlSize(.small); Spacer() }
            case .failed:
                Button(L("在 GitHub 上看这次更新了什么", "See What’s New on GitHub", "Ver las novedades en GitHub", "عرض الجديد على GitHub")) {
                    NSWorkspace.shared.open(Updater.releasePage(Controller.version))
                }
            }
        } header: {
            Text(notes.section?.title ?? L("本次更新（\(Controller.version)）", "What’s New in \(Controller.version)", "Novedades de la \(Controller.version)", "الجديد في \(Controller.version)"))
        }
        .onAppear { notes.fetch() }
    }
}

#if PERSONAL
extension Controller {
    /// 测试用：把向导第 page 页画成图片存进临时文件夹的 qdt-welcome-页.png（不开窗口、不动屏幕），看排版。
    /// 开关、按钮这些系统控件画不出来（是占位的框）
    @MainActor func renderWelcome(page: Int, dark: Bool, updated: String? = nil) {
        var w = WelcomeView(settings: AppSettings.shared, controller: self, firstRun: false, updated: updated, startPage: page)
        w.flat = true
        let v = w
            .environment(\.colorScheme, dark ? .dark : .light)
            .background(dark ? Color(white: 0.16) : Color(white: 0.93))
        let r = ImageRenderer(content: v)
        r.scale = 2
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("qdt-welcome-\(page).png")
        guard let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }
}
#endif
