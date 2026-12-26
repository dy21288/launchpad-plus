// 欢迎向导和功能介绍：新装打开时出来，以后在 设置 → 关于 →「新手引导」能再看。
// 新装、再看一次：欢迎（每个功能一个格子，点哪个翻到哪页）→ 每个功能一页（配图、快捷键、怎么用）→ 权限 → 赞助；
// 换了新版：本次更新 → 权限 → 赞助
import AppKit
import SwiftUI
import Carbon
import CoreImage

enum Welcome {
    static var allowHint: String {
        L("点「去允许」，再在系统设置里打开「启动台+」的开关", "Click “Allow”, then turn on Launchpad+ in System Settings", "Haz clic en “Permitir” y activa Launchpad+ en Ajustes del Sistema", "انقر «السماح»، ثم فعّل \u{2066}Launchpad+\u{2069} في إعدادات النظام")
    }
    static var pinch: String { L("拇指和三四指合拢", "Thumb + 3 or 4-finger pinch", "Pellizco pulgar + 3 o 4 dedos", "ضمّ الإبهام و3 أو 4 أصابع") }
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

/// 介绍页讲的功能：一页一个；⌘Tab 和键盘映射在同一页
enum TourFeature {
    case launchpad, search, clips, shot, ask, switcher, scroll

    var symbol: String {
        switch self {
        case .launchpad: return "square.grid.3x3.fill"
        case .search: return "magnifyingglass"
        case .clips: return "doc.on.clipboard"
        case .shot: return "camera.viewfinder"
        case .ask: return "sparkles"
        case .switcher: return "command"
        case .scroll: return "computermouse.fill"
        }
    }
    var color: Color {
        switch self {
        case .launchpad: return .blue
        case .search: return .indigo
        case .clips: return .orange
        case .shot: return .red
        case .ask: return .purple
        case .switcher: return .green
        case .scroll: return .teal
        }
    }
    /// 向导里没有开关（2026-12-16 我定的：要关去设置里关）；在设置里关掉的，这一页说一声去哪打开
    func isOn(_ d: SettingsData) -> Bool {
        switch self {
        case .launchpad, .search, .clips, .shot, .switcher: return true
        case .ask: return d.askOn
        case .scroll: return d.smoothScroll
        }
    }
    var pane: SettingsPane {
        switch self {
        case .search, .ask: return .search
        default: return .general
        }
    }
}

/// 左边的一个键帽：快捷键跟着设置走（search 搜索、clip 最近拷贝、shot 截图），手势、空格按系统语言，key 是写死的键，text 是一段字
enum TourKey {
    case search, clip, shot, pinch, swipe, space
    case key(String)
    case text(String)
}

/// 一行：左边几个键帽（「或」的关系），右边做什么；每行都要有键帽，只有整组就一句话的才不写
struct TourRow {
    let keys: [TourKey]
    let text: String
    init(_ keys: [TourKey], _ text: String) { self.keys = keys; self.text = text }
}

/// 一组：小标题 + 几行；siriOnly = 这台电脑有 Siri AI 才显示；keymap = 下面接键盘映射的列表
struct TourGroup {
    let heading: String
    let rows: [TourRow]
    var siriOnly = false
    var keymap = false
}

struct TourPage {
    let feature: TourFeature
    let title: String
    var short: String? = nil   // 欢迎页格子里的名字（不写就用标题）
    let pitch: String
    let groups: [TourGroup]
    var tips: [String] = []
}

/// 每个功能一页的内容（四种语言）：只讲最常用的几样，一行一句大白话（2026-12-16 我定的：普通人看得懂、别写没必要的）；改了功能记得跟着改这里
enum Tour {
    static var pages: [TourPage] { [launchpad, search, clips, shot, ask, switcher, scroll] }

    static var launchpad: TourPage {
        TourPage(feature: .launchpad, title: L("启动台", "Launchpad", "Launchpad", "\u{2066}Launchpad\u{2069}"),
                 pitch: L("所有 App 一页页铺开，点一下就打开", "All your apps, laid out page by page; click one to open it", "Todas tus apps, página a página; haz clic en una para abrirla", "كل تطبيقاتك معروضة صفحة بعد صفحة، انقر أيًّا منها لفتحه"),
                 groups: [
            TourGroup(heading: L("打开和翻页", "Open and Turn Pages", "Abrir y pasar páginas", "الفتح وتقليب الصفحات"), rows: [
                TourRow([.pinch, .text(L("程序坞图标", "Dock icon", "Icono del Dock", "أيقونة \u{2066}Dock\u{2069}"))], L("打开启动台", "Open Launchpad", "Abre Launchpad", "افتح \u{2066}Launchpad\u{2069}")),
                TourRow([.text(L("双指左右滑", "2-finger swipe ←→", "Deslizar 2 dedos ←→", "سحب بإصبعين \u{2066}←→\u{2069}")), .text(L("滚轮", "Scroll wheel", "Rueda del ratón", "عجلة الماوس"))], L("翻页", "Turn pages", "Pasa de página", "قلّب الصفحات")),
                TourRow([.key("Esc"), .text(L("点空白处", "Click empty space", "Clic en zona vacía", "انقر مكانًا فارغًا"))], L("关上", "Close it", "Ciérralo", "أغلقه")),
            ]),
            TourGroup(heading: L("整理", "Arrange", "Organizar", "الترتيب"), rows: [
                TourRow([.text(L("拖动", "Drag", "Arrastrar", "اسحب"))], L("换位置；拖到屏幕左右边停一下就翻页", "Move an icon; hold it at the left or right edge to turn the page", "Mueve un icono; mantenlo en el borde izquierdo o derecho para pasar de página", "انقل الأيقونة، وأبقِها عند الحافة اليسرى أو اليمنى لتقليب الصفحة")),
                TourRow([.text(L("拖到图标上", "Drag onto an icon", "Arrastrar sobre un icono", "اسحب فوق أيقونة"))], L("停一下再松手，两个 App 合成文件夹", "Pause, then let go to put both apps in a folder", "Espera un momento y suelta: las dos apps quedan en una carpeta", "توقّف قليلًا ثم أفلت ليُجمع التطبيقان في مجلد")),
                TourRow([.text(L("⌘ 点图标", "⌘-click", "⌘ + clic", "\u{2066}⌘\u{2069} + نقر"))], L("选中好几个，一起拖走", "Select several icons and drag them together", "Selecciona varios iconos y arrástralos juntos", "حدّد عدة أيقونات واسحبها معًا")),
                TourRow([.text(L("按住 ⌥", "Hold ⌥", "Mantener ⌥", "استمر بضغط \u{2066}⌥\u{2069}"))], L("自己装的 App 出现 ✕，点它就移到废纸篓", "Apps you installed show ✕; click it to move one to the Trash", "Las apps que instalaste muestran ✕; haz clic para trasladar una a la Papelera", "تظهر علامة \u{2066}✕\u{2069} على التطبيقات التي ثبّتّها؛ انقرها لنقل التطبيق إلى سلة المهملات")),
            ]),
        ], tips: [
            L("名字前有蓝点的，是刚装好或刚更新的 App", "A blue dot before a name means the app is new or just updated", "Un punto azul antes del nombre indica una app nueva o recién actualizada", "النقطة الزرقاء قبل الاسم تعني تطبيقًا جديدًا أو محدَّثًا للتو"),
        ])
    }

    static var search: TourPage {
        TourPage(feature: .search, title: L("全能搜索", "Search Everything", "Búsqueda total", "البحث الشامل"),
                 pitch: L("App、文件、系统设置、网页，一个框都能搜", "Search apps, files, System Settings and the web from one field", "Busca apps, archivos, Ajustes del Sistema y la web desde un solo campo", "ابحث في التطبيقات والملفات وإعدادات النظام والويب من حقل واحد"),
                 groups: [
            TourGroup(heading: L("打这些试试", "Try typing", "Prueba a escribir", "جرّب كتابة"), rows: [
                TourRow([.text(L("bwl", "notes", "notas", "\u{2066}notes\u{2069}"))], L("找到「备忘录」：App 打拼音首字母就行", "Finds Notes; a few letters of an app’s name are enough", "Encuentra Notas; bastan unas letras del nombre", "يجد الملاحظات؛ تكفي بضعة أحرف من اسم التطبيق")),
                TourRow([.key("12*3"), .text(L("100斤", "5km", "5km", "\u{2066}5km\u{2069}"))], L("直接出结果，回车拷贝", "Shows the answer right away; Return copies it", "Muestra el resultado al instante; Retorno lo copia", "تظهر النتيجة فورًا، وزر الرجوع ينسخها")),
                // 货币换算单独一行，说法和设置 → 搜索里那两个菜单（本币、常用货币）一致
                TourRow([.key("100usd"), .key("100")], L("货币换算；光打一个数就当成本币。本币和常用货币在设置里选", "Converts currencies; a number alone is your home currency. Choose currencies in Settings", "Convierte divisas; un número solo es tu moneda local. Elige las monedas en Ajustes", "يحوّل العملات؛ والرقم وحده يُعدّ بعملتك المحلية. اختر العملات من الإعدادات")),
                TourRow([.text(L("锁屏", "Lock Screen", "Bloquear pantalla", "قفل الشاشة")), .text(L("关机", "Shut Down", "Apagar", "إيقاف التشغيل"))], L("回车执行；关机会先问一下", "Return does it; Shut Down asks first", "Retorno lo ejecuta; Apagar pregunta antes", "زر الرجوع ينفّذه؛ وإيقاف التشغيل يسأل أولًا")),
                TourRow([.key("apple.com")], L("回车打开这个网页", "Return opens the website", "Retorno abre la web", "زر الرجوع يفتح الموقع")),
            ]),
            TourGroup(heading: L("搜到文件", "When you find a file", "Al encontrar un archivo", "عند العثور على ملف"), rows: [
                TourRow([.space], L("预览；先用 ↑↓ 或鼠标选中它", "Preview it; pick it first with ↑↓ or the pointer", "Previsualízalo; elígelo antes con ↑↓ o el puntero", "عاينه؛ اختره أولًا بـ \u{2066}↑↓\u{2069} أو بالمؤشر")),
                TourRow([.key("↩")], L("拷贝，回到原来的 App 按 ⌘V 粘贴", "Copy it, then paste with ⌘V back in your app", "Cópialo y pégalo con ⌘V en tu app", "انسخه ثم الصقه بـ \u{2066}⌘V\u{2069} في تطبيقك")),
                TourRow([.key("⌘↩")], L("在访达中显示", "Show it in Finder", "Muéstralo en el Finder", "أظهره في \u{2066}Finder\u{2069}")),
            ]),
            TourGroup(heading: "Siri AI", rows: [
                TourRow([.swipe], L("换成 Siri AI；已经打了字，就直接拿去问它", "Switch to Siri AI; if you’ve typed something, it gets asked right away", "Pasa a Siri AI; si ya has escrito algo, se lo pregunta directamente", "انتقل إلى \u{2066}Siri AI\u{2069}؛ وإن كنت قد كتبت شيئًا فسيُسأل عنه مباشرة")),
            ], siriOnly: true),
        ])
    }

    static var clips: TourPage {
        TourPage(feature: .clips, title: L("最近拷贝", "Recent Copies", "Copias recientes", "النسخ الأخيرة"),
                 pitch: L("记住最近拷过的 9 条文字、图片和文件，随时拿回来用", "Keeps the last 9 texts, images and files you copied, ready to use again", "Guarda los 9 últimos textos, imágenes y archivos que copiaste", "يحتفظ بآخر 9 نصوص وصور وملفات نسختها لتستخدمها مجددًا"),
                 groups: [
            TourGroup(heading: "", rows: [
                TourRow([.clip], L("在哪个 App 里都能打开，再按一次关掉", "Open it from any app; press again to close", "Ábrelas desde cualquier app; pulsa otra vez para cerrar", "افتحها من أي تطبيق، واضغط مجددًا للإغلاق")),
                TourRow([.key("↩"), .text(L("单击", "Click", "Clic", "نقرة"))], L("拷贝这条，回到原来的 App 按 ⌘V 粘贴", "Copy it, then paste with ⌘V back in your app", "Cópialo y pégalo con ⌘V en tu app", "انسخه ثم الصقه بـ \u{2066}⌘V\u{2069} في تطبيقك")),
                TourRow([.key("1–9")], L("直接拷第几条", "Copy that numbered item right away", "Copia al instante el elemento con ese número", "انسخ العنصر بهذا الرقم فورًا")),
                TourRow([.space], L("在旁边预览；里面的字能选中一段，按 ⌘C 拷走", "Preview it alongside; select part of the text and press ⌘C to copy just that", "Previsualízalo al lado; selecciona parte del texto y pulsa ⌘C para copiar solo eso", "عاينه جانبًا؛ حدّد جزءًا من النص واضغط \u{2066}⌘C\u{2069} لنسخه وحده")),
                TourRow([.key("→")], L("一次拷了好几个文件时，拆开来单独拷", "If you copied several files at once, open them up and copy one", "Si copiaste varios archivos a la vez, sepáralos y copia solo uno", "إذا نسخت عدة ملفات معًا، فاعرضها منفصلة وانسخ واحدًا منها")),
            ]),
        ])
    }

    static var shot: TourPage {
        TourPage(feature: .shot, title: L("截图", "Screenshot", "Captura de pantalla", "لقطة الشاشة"),
                 pitch: L("截下来直接在上面圈重点、遮隐私", "Point things out and hide private details right on the shot", "Señala lo importante y oculta lo privado sobre la propia captura", "أبرز المهم وأخفِ الخاص على اللقطة نفسها"),
                 groups: [
            TourGroup(heading: L("截取", "Capture", "Capturar", "الالتقاط"), rows: [
                TourRow([.shot], L("拖一块，就截这一块", "Drag over an area to capture it", "Arrastra sobre una zona para capturarla", "اسحب فوق منطقة لالتقاطها")),
                TourRow([.text(L("点一下", "Click", "Clic", "نقرة")), .key("↩")], L("不拖：截鼠标下面的窗口，在桌面上就截整个屏幕", "Without dragging: capture the window under the pointer, or the whole screen over the desktop", "Sin arrastrar: captura la ventana bajo el puntero, o toda la pantalla sobre el escritorio", "دون سحب: التقط النافذة تحت المؤشر، أو الشاشة كلها فوق سطح المكتب")),
            ]),
            TourGroup(heading: L("在图上画", "Draw on it", "Dibuja encima", "ارسم عليها"), rows: [
                TourRow([.text(L("拖动", "Drag", "Arrastrar", "سحب"))], L("往右下拖画框，往别的方向拖画箭头", "Down-right makes a box, any other direction an arrow", "Hacia abajo a la derecha, un recuadro; en otra dirección, una flecha", "لأسفل اليمين لمربع، وبأي اتجاه آخر لسهم")),
                TourRow([.text(L("双指画", "Two fingers", "Dos dedos", "بإصبعين"))], L("画线变箭头，画圈变圆圈，来回搓打马赛克", "Lines become arrows, loops become circles, scrubbing pixelates", "Las líneas se vuelven flechas, los trazos cerrados círculos, y frotar pixela", "الخطوط تصبح أسهمًا، والحلقات دوائر، والفرك للتمويه")),
                TourRow([.text(L("打字", "Type", "Escribir", "اكتب"))], L("指针在哪，字就从哪开始写；回车换行，停一下自动写完", "Text starts right at the pointer; Return for a new line, pause to finish", "El texto empieza en el puntero; Retorno para otra línea, haz una pausa para terminar", "يبدأ النص عند المؤشر؛ رجوع لسطر جديد، وتوقّف قليلًا للإنهاء")),
                TourRow([.key("⌘Z")], L("撤回；整张不要了按 Esc", "Undo; press Esc to discard the shot", "Deshacer; pulsa Esc para descartar la captura", "تراجع؛ واضغط \u{2066}Esc\u{2069} لإلغاء اللقطة")),
            ]),
            TourGroup(heading: L("画好了", "When you’re done", "Al terminar", "عند الانتهاء"), rows: [
                TourRow([.key("↩"), .text(L("双击", "Double-click", "Doble clic", "نقر مزدوج"))], L("拷贝，也存一份进「下载」里的「截图」文件夹", "Copy it, and save it to the Screenshots folder in Downloads", "Cópiala y guárdala en la carpeta Capturas de pantalla de Descargas", "انسخها واحفظها في مجلد «لقطات الشاشة» داخل التنزيلات")),
                TourRow([.text(L("置顶", "Pin", "Fijar", "تثبيت"))], L("让截图一直浮在最上面，双击关掉", "Keep the shot floating on top; double-click to close it", "Deja la captura flotando encima; doble clic para cerrarla", "أبقِ اللقطة عائمة فوق كل شيء، وانقر مرتين لإغلاقها")),
            ]),
        ])
    }

    // 问 AI：交给本机的 AI App（设置 → 搜索 →「用什么问」）
    static var ask: TourPage {
        TourPage(feature: .ask, title: L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي"),
                 pitch: L("截图、文字、文件，直接交给电脑上的 AI App", "Take screenshots, text and files straight to an AI app on your Mac", "Lleva capturas, texto y archivos directamente a una app de IA de tu Mac", "أرسل اللقطات والنصوص والملفات مباشرة إلى تطبيق ذكاء اصطناعي على جهازك"),
                 groups: [
            TourGroup(heading: "", rows: [
                TourRow([.shot], L("截好图点「问 ✦ AI」，图会贴进对话框，你接着打字问", "Take a screenshot and click Ask ✦ AI; it’s pasted into the chat, so just type your question", "Haz una captura y haz clic en Pregunta ✦ IA; se pega en el chat y solo escribes tu pregunta", "التقط لقطة وانقر «اسأل ✦ الذكاء»؛ تُلصق في المحادثة وما عليك إلا كتابة سؤالك")),
                TourRow([.search], L("打字，选「问 AI」按回车，直接发出去问", "Type, choose Ask AI and press Return; your question is sent right away", "Escribe, elige Preguntar a la IA y pulsa Retorno; la pregunta se envía al momento", "اكتب واختر «اسأل الذكاء الاصطناعي» واضغط رجوع؛ يُرسل سؤالك فورًا")),
                TourRow([.key("→")], L("选到「问 AI」时换一个 AI；⌘↩ 设为默认", "On Ask AI, pick another AI; ⌘↩ makes it the default", "En Preguntar a la IA, elige otra IA; ⌘↩ la deja como predeterminada", "عند «اسأل الذكاء الاصطناعي»، اختر ذكاءً آخر؛ و\u{2066}⌘↩\u{2069} لجعله الافتراضي")),
                TourRow([.key("⌘V")], L("拷了文件，在启动台里粘贴：选一个 AI，文件会贴进对话框，你接着打字问", "Copied a file? Paste it in Launchpad and pick an AI; it’s pasted into the chat, so just type your question", "¿Copiaste un archivo? Pégalo en Launchpad y elige una IA; se pega en el chat y solo escribes tu pregunta", "نسخت ملفًا؟ الصقه في \u{2066}Launchpad\u{2069} واختر ذكاءً؛ يُلصق في المحادثة وما عليك إلا كتابة سؤالك")),
                TourRow([.text(L("AI App", "AI app", "App de IA", "تطبيق ذكاء"))], L("自动认 ChatGPT、Claude、Gemini、豆包、千问等；别的在上面选「其他 App…」", "Finds ChatGPT, Claude, Gemini and more; for any other, choose Other App… above", "Detecta ChatGPT, Claude, Gemini y más; para otra, elige Otra app… arriba", "يتعرّف على \u{2066}ChatGPT\u{2069} و\u{2066}Claude\u{2069} و\u{2066}Gemini\u{2069} وغيرها؛ ولغيرها اختر «تطبيق آخر…» أعلاه")),
            ]),
        ])
    }

    static var switcher: TourPage {
        TourPage(feature: .switcher, title: L("⌘Tab 切换 App 和键盘映射", "⌘Tab App Switcher & Key Mapping", "Selector de apps ⌘Tab y asignación de teclas", "مبدّل التطبيقات \u{2066}⌘Tab\u{2069} وتعيين المفاتيح"),
                 short: L("⌘Tab 和键盘映射", "⌘Tab & Key Mapping", "⌘Tab y teclas", "\u{2066}⌘Tab\u{2069} وتعيين المفاتيح"),
                 pitch: L("切换 App 时先看到它的窗口；还能让一个键当另一个键用", "See an app’s windows before you switch, and make one key act as another", "Mira las ventanas de una app antes de cambiar, y haz que una tecla funcione como otra", "شاهد نوافذ التطبيق قبل الانتقال إليه، واجعل مفتاحًا يعمل كمفتاح آخر"),
                 groups: [
            TourGroup(heading: L("⌘Tab 切换 App", "⌘Tab app switcher", "Selector de apps ⌘Tab", "مبدّل التطبيقات \u{2066}⌘Tab\u{2069}"), rows: [
                TourRow([.key("⌘Tab")], L("按住 ⌘ 连按 Tab 选 App，松开就切过去", "Hold ⌘ and press Tab to pick an app; release to switch", "Mantén ⌘ y pulsa Tab para elegir una app; suelta para cambiar", "اضغط \u{2066}⌘\u{2069} مع الاستمرار ثم \u{2066}Tab\u{2069} لاختيار تطبيق، وأفلت للانتقال")),
                TourRow([.text(L("点窗口", "Click a window", "Clic en una ventana", "انقر نافذة"))], L("直接切到这个窗口", "Go straight to that window", "Ve directamente a esa ventana", "انتقل إليها مباشرة")),
                TourRow([.key("Q")], L("⌘ 别松，按 Q 强制退出选中的 App，没保存的会丢", "Keep holding ⌘ and press Q to force quit the selected app; unsaved changes are lost", "Sin soltar ⌘, pulsa Q para forzar la salida de la app elegida; se pierde lo no guardado", "دون إفلات \u{2066}⌘\u{2069}، اضغط \u{2066}Q\u{2069} لفرض إنهاء التطبيق المحدد؛ ويضيع ما لم يُحفظ")),
                TourRow([.key("Esc")], L("不切了", "Cancel", "Cancelar", "إلغاء")),
            ]),
            TourGroup(heading: L("键盘映射", "Key mapping", "Asignación de teclas", "تعيين المفاتيح"), rows: [
                TourRow([], L("点「换成」后面的键，再按想换成的键，比如让大写锁定当回车", "Click the key after the arrow, then press the new one, for example to make Caps Lock act as Return", "Haz clic en la tecla tras la flecha y pulsa la nueva, por ejemplo para que Bloq Mayús funcione como Retorno", "انقر المفتاح بعد السهم ثم اضغط المفتاح الجديد، مثلًا لجعل \u{2066}Caps Lock\u{2069} مفتاح الإدخال")),
            ], keymap: true),
        ])
    }

    // 鼠标平滑滚动：只管鼠标滚轮；不认游戏，这里提一句玩的时候自己关（2026-12-20 我定的）。滚轮反向的开关在设置里（向导里没有开关），这里说一句去哪开
    static var scroll: TourPage {
        TourPage(feature: .scroll, title: L("鼠标平滑滚动", "Smooth Mouse Scrolling", "Desplazamiento suave del ratón", "تمرير سلس للماوس"),
                 pitch: L("鼠标滚轮像触控板一样顺，不再一格一跳", "The mouse wheel glides like a trackpad instead of jumping notch by notch", "La rueda del ratón se desliza como un trackpad, sin ir a saltos", "تنساب عجلة الماوس كلوحة التعقب بدل القفز درجة درجة"),
                 groups: [
            TourGroup(heading: "", rows: [
                TourRow([.text(L("鼠标滚轮", "Mouse wheel", "Rueda del ratón", "عجلة الماوس"))], L("支持了平滑滚动", "Now scrolls smoothly", "Ahora se desplaza con suavidad", "صار تمريرها سلسًا")),
                TourRow([.text(L("触控板", "Trackpad", "Trackpad", "لوحة التعقب")), .text(L("妙控鼠标", "Magic Mouse", "Magic Mouse", "\u{2066}Magic Mouse\u{2069}"))], L("不影响", "Not affected", "No les afecta", "لا تتأثران")),
                TourRow([.text(L("滚轮反向", "Reverse wheel", "Invertir rueda", "عكس العجلة"))], L("觉得滚轮的方向反了，在设置里打开「鼠标滚轮反向」，触控板照旧", "If the wheel feels backwards, turn on Reverse mouse wheel in Settings; your trackpad stays as it is", "Si la rueda te parece al revés, activa Invertir la rueda del ratón en Ajustes; el trackpad sigue igual", "إن بدا اتجاه العجلة معكوسًا، فعّل «عكس عجلة الماوس» من الإعدادات؛ وتبقى لوحة التعقب كما هي")),
            ]),
        ], tips: [
            L("游戏里可能受影响，玩的时候在设置里关掉", "Games may be affected; turn it off in Settings while you play", "Los juegos pueden verse afectados; desactívalo en Ajustes mientras juegas", "قد تتأثر الألعاب؛ أوقفه من الإعدادات أثناء اللعب"),
        ])
    }
}

// MARK: - 每页上面的示意图：照现在的界面用代码画（不是截图）：四种语言都对、多大屏幕都清楚，图标用这台电脑上苹果自带的 App

struct TourPicture: View {
    let feature: TourFeature
    var siri = false
    static let height: CGFloat = 178

    /// 苹果自带的 App：图标 + 系统语言的名字（没有的跳过）
    struct Sample { let icon: NSImage; let name: String }
    private static func sample(_ n: String) -> Sample? {
        let p = "/System/Applications/\(n).app"
        guard FileManager.default.fileExists(atPath: p) else { return nil }
        let name = FileManager.default.displayName(atPath: p)
        return Sample(icon: NSWorkspace.shared.icon(forFile: p), name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
    }
    static let apps: [Sample] = ["Notes", "Maps", "Photos", "Calendar", "Music", "Mail", "Messages", "Weather", "Clock", "Reminders", "Books", "Podcasts", "FaceTime", "Home", "Calculator", "Freeform"]
        .compactMap(sample)
    private static let notes = sample("Notes"), photos = sample("Photos"), textEdit = sample("TextEdit"), music = sample("Music"), maps = sample("Maps"), calendar = sample("Calendar")

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.20, blue: 0.46), Color(red: 0.36, green: 0.27, blue: 0.58), Color(red: 0.72, green: 0.42, blue: 0.53)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            switch feature {
            case .launchpad: launchpad
            case .search: search
            case .clips: clips
            case .shot: shot
            case .ask: ask
            case .switcher: switcher
            case .scroll: wheel
            }
        }
        .frame(maxWidth: .infinity).frame(height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .environment(\.colorScheme, .dark)
        .environment(\.layoutDirection, .leftToRight)
        .foregroundStyle(.white)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // 启动台的背景：上深下浅
    private var dim: some View {
        LinearGradient(colors: [.black.opacity(0.8), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
    }
    private func panel<S: InsettableShape>(_ s: S) -> some View {
        s.fill(Color.black.opacity(0.42)).overlay { s.strokeBorder(.white.opacity(0.18), lineWidth: 0.75) }
    }
    private func field(_ t: String, typed: Bool) -> some View {
        HStack(spacing: 2) {
            Text(t).font(.system(size: 12)).foregroundStyle(.white.opacity(typed ? 1 : 0.55))
            if typed { Rectangle().fill(.white).frame(width: 1.2, height: 14) }
            Spacer(minLength: 0)
            if !typed && siri { Text(Welcome.swipe + " → Siri").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)) }
        }
        .lineLimit(1)
        .padding(.horizontal, 14).frame(width: 270, height: 28)
        .background { panel(Capsule()) }
    }
    private func icon(_ s: Sample?, _ side: CGFloat) -> some View {
        Group { if let s { Image(nsImage: s.icon).resizable().interpolation(.high) } else { Color.clear } }.frame(width: side, height: side)
    }

    private var launchpad: some View {
        let apps = Array(Self.apps.prefix(14))
        return ZStack {
            dim
            VStack(spacing: 9) {
                field(L("搜或问", "Search or Ask", "Busca o pregunta", "ابحث أو اسأل"), typed: false)
                VStack(spacing: 7) {
                    ForEach(0..<2, id: \.self) { r in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { c in
                                let a = apps.indices.contains(r * 7 + c) ? apps[r * 7 + c] : nil
                                VStack(spacing: 1) {
                                    icon(a, 38)
                                    Text(a?.name ?? "").font(.system(size: 9, weight: .medium)).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                .padding(.horizontal, 46)
                HStack(spacing: 6) {
                    Circle().fill(.white).frame(width: 5, height: 5)
                    Circle().fill(.white.opacity(0.35)).frame(width: 5, height: 5)
                }
            }
        }
    }

    /// 列表里的一行
    private func row<I: View>(_ title: String, _ right: String = "", on: Bool = false, @ViewBuilder icon: () -> I) -> some View {
        HStack(spacing: 8) {
            icon().frame(width: 20, height: 20)
            Text(title).font(.system(size: 11.5, weight: on ? .medium : .regular))
            Spacer(minLength: 4)
            Text(right).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.75))
        }
        .lineLimit(1)
        .padding(.horizontal, 8).frame(height: 27)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? Color.blue : .clear))
    }
    private func symbol(_ n: String) -> some View { Image(systemName: n).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)) }

    private var search: some View {
        let q = Self.notes?.name ?? "Notes"
        return ZStack {
            dim
            VStack(spacing: 7) {
                field(q, typed: true)
                VStack(spacing: 1) {
                    row(q, "↩ " + L("打开", "Open", "Abrir", "فتح"), on: true) { icon(Self.notes, 22) }
                    row(L("在网上搜索「\(q)」", "Search the web for “\(q)”", "Buscar “\(q)” en la web", "البحث في الويب عن «\(q)»")) { symbol("globe") }
                    row(L("问 AI", "Ask AI", "Preguntar a la IA", "اسأل الذكاء الاصطناعي")) { symbol("sparkles") }
                    row(q + ".pdf", L("文稿", "Documents", "Documentos", "المستندات")) { symbol("doc.richtext") }
                }
                .padding(5).frame(width: 330)
                .background { panel(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
            }
        }
    }

    private var clips: some View {
        let copy = L("↩ 拷贝", "↩ Copy", "↩ Copiar", "↩ نسخ")
        return ZStack {
            dim
            HStack(spacing: 10) {
                VStack(spacing: 1) {
                    row(L("图片 1440×900", "Image 1440×900", "Imagen 1440×900", "صورة 1440×900"), copy + "   1", on: true) { photo.frame(width: 20, height: 20).clipShape(RoundedRectangle(cornerRadius: 4)) }
                    row(L("周六下午三点见", "See you Saturday at 3", "Nos vemos el sábado a las 3", "أراك السبت الساعة 3"), "2") { symbol("doc.on.clipboard") }
                    row("https://www.apple.com", "3") { symbol("link") }
                    row(L("3 个文件", "3 files", "3 archivos", "3 ملفات"), "4") { symbol("doc.on.doc") }
                    row("0912 345 678", "5") { symbol("doc.on.clipboard") }
                }
                .padding(5).frame(width: 290)
                .background { panel(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
                photo.frame(width: 222, height: 139)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(6)
                    .background { panel(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
            }
        }
    }

    /// 一张小风景画：当「被截的图」「拷过的图片」用
    private var photo: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: [Color(red: 0.42, green: 0.70, blue: 0.95), Color(red: 0.98, green: 0.86, blue: 0.70)], startPoint: .top, endPoint: .bottom)
                Circle().fill(Color(red: 1, green: 0.93, blue: 0.65)).frame(width: h * 0.24).position(x: w * 0.74, y: h * 0.28)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: 0, y: h * 0.72))
                    p.addLine(to: CGPoint(x: w * 0.28, y: h * 0.36)); p.addLine(to: CGPoint(x: w * 0.52, y: h * 0.70))
                    p.addLine(to: CGPoint(x: w * 0.70, y: h * 0.52)); p.addLine(to: CGPoint(x: w, y: h * 0.78)); p.addLine(to: CGPoint(x: w, y: h))
                }.fill(Color(red: 0.35, green: 0.47, blue: 0.66))
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: 0, y: h * 0.82))
                    p.addQuadCurve(to: CGPoint(x: w, y: h * 0.84), control: CGPoint(x: w * 0.45, y: h * 0.62)); p.addLine(to: CGPoint(x: w, y: h))
                }.fill(Color(red: 0.25, green: 0.52, blue: 0.42))
            }
        }
    }

    /// 截图下面那排按钮；lit = 「问 AI」那个亮着
    private func bar(lit: Bool = false) -> some View {
        let glass = Color.white.opacity(0.2)
        func round<V: View>(_ v: V) -> some View { v.frame(width: 26, height: 26).background(Circle().fill(glass)) }
        return HStack(spacing: 5) {
            HStack(spacing: 3) {
                Text(L("问", "Ask", "Pregunta", "اسأل"))
                Image(systemName: "sparkles")
                Text(L("AI", "AI", "IA", "الذكاء"))
            }
            .environment(\.layoutDirection, Lang.rtl ? .rightToLeft : .leftToRight)   // 和真的那个按钮一样：阿拉伯语「اسأل」在右边
            .font(.system(size: 10, weight: .semibold)).fixedSize()
            .padding(.horizontal, 10).frame(height: 26)
            .background(Capsule().fill(lit ? Color.purple : glass))
            .overlay { if lit { Capsule().strokeBorder(.white.opacity(0.9), lineWidth: 1.2) } }
            if !lit {
                round(Image(systemName: "pin").font(.system(size: 11, weight: .semibold)))
                round(Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)))
            }
        }
    }

    private var shot: some View {
        ZStack {
            Color.black.opacity(0.4)
            VStack(alignment: .trailing, spacing: 6) {
                photo.frame(width: 300, height: 126)
                    .overlay { marks }
                    .overlay { Rectangle().strokeBorder(.white.opacity(0.7), lineWidth: 0.75) }
                bar()
            }
        }
    }
    /// 画好的框、箭头、马赛克、一段字（字和真的一样：白字垫一块深色玻璃，不跟着画笔的颜色）
    private var marks: some View {
        let ink = Color(red: 0.95, green: 0.28, blue: 0.25)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(ink, lineWidth: 2.5).frame(width: 62, height: 48).offset(x: 190, y: 12)
            Path { p in
                p.move(to: CGPoint(x: 128, y: 92)); p.addLine(to: CGPoint(x: 180, y: 62))
                p.move(to: CGPoint(x: 168, y: 61)); p.addLine(to: CGPoint(x: 181, y: 61)); p.addLine(to: CGPoint(x: 175, y: 73))
            }.stroke(ink, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            VStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<8, id: \.self) { c in
                            Rectangle().fill(Color(white: [0.62, 0.8, 0.5, 0.72, 0.56][(r * 3 + c * 2) % 5])).frame(width: 9, height: 9)
                        }
                    }
                }
            }
            .offset(x: 22, y: 84)
            Text(L("看这里", "Look here", "Mira aquí", "انظر هنا")).font(.system(size: 9, weight: .medium)).fixedSize()
                .padding(.horizontal, 5).padding(.vertical, 3)
                .background { panel(RoundedRectangle(cornerRadius: 4.5, style: .continuous)) }
                .offset(x: 99, y: 96)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var ask: some View {
        HStack(spacing: 22) {
            VStack(alignment: .trailing, spacing: 6) {
                photo.frame(width: 190, height: 104)
                    .overlay { Rectangle().strokeBorder(.white.opacity(0.7), lineWidth: 0.75) }
                bar(lit: true)
            }
            Image(systemName: "arrow.right").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 7, height: 7) }
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    photo.frame(width: 44, height: 28).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Text(L("这是哪里？", "Where is this?", "¿Dónde es esto?", "أين هذا المكان؟")).font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().fill(.blue))
                }
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(.purple)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach([168, 186, 120] as [CGFloat], id: \.self) { Capsule().fill(.white.opacity(0.35)).frame(width: $0, height: 6) }
                    }
                    .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
            .padding(12).frame(width: 250, height: 138)
            .background { panel(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
        }
    }

    private var switcher: some View {
        let apps = [Self.notes, Self.photos, Self.maps, Self.calendar, Self.music]
        return HStack(spacing: 40) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    ForEach(0..<apps.count, id: \.self) { i in
                        VStack(spacing: 1) {
                            icon(apps[i], 42).padding(4)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(i == 1 ? 0.28 : 0)))
                            Text(i == 1 ? apps[i]?.name ?? "" : " ").font(.system(size: 9.5, weight: .bold)).fixedSize()
                        }
                        .frame(width: 52)
                    }
                }
                .padding(.horizontal, 10).padding(.top, 7).padding(.bottom, 4)
                .background { panel(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
                HStack(spacing: 6) {
                    ForEach(0..<2, id: \.self) { i in
                        Group { if i == 0 { photo } else { photo.scaleEffect(1.7, anchor: .topTrailing) } }
                            .frame(width: 92, height: 56).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
                .padding(6)
                .background { panel(RoundedRectangle(cornerRadius: 10, style: .continuous)) }
                .padding(.leading, 12)
            }
            HStack(spacing: 10) {
                cap("capslock")
                Image(systemName: "arrow.right").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                cap("return")
            }
        }
    }
    private func cap(_ s: String) -> some View {
        Image(systemName: s).font(.system(size: 20, weight: .medium))
            .frame(width: 54, height: 48)
            .background { panel(RoundedRectangle(cornerRadius: 9, style: .continuous)) }
    }

    // 鼠标平滑滚动：一页字上下滚。左边是原来的滚轮（一格一跳：上下的箭头断成一截一截），右边是平滑以后（箭头连成一条，字到上下两头慢慢淡掉）
    private var wheel: some View {
        HStack(spacing: 18) {
            Image(systemName: "computermouse.fill").font(.system(size: 38))
            scrolling(smooth: false)
            Image(systemName: "arrow.right").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
            scrolling(smooth: true)
        }
    }
    private func scrolling(smooth: Bool) -> some View {
        let h: CGFloat = 84
        return HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(([70, 96, 84, 52, 96, 78, 60] as [CGFloat]).enumerated()), id: \.offset) { _, w in
                    Capsule().fill(.white.opacity(0.38)).frame(width: w, height: 6)
                }
            }
            .frame(width: 96, height: h, alignment: .leading)
            .mask {
                if smooth {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3), .init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                } else { Rectangle() }
            }
            Path { p in
                let x: CGFloat = 7
                if smooth {
                    p.move(to: CGPoint(x: x, y: 1)); p.addLine(to: CGPoint(x: x, y: h - 1))
                } else {
                    let n = 4, gap: CGFloat = 9, top: CGFloat = 5, len = (h - 10 - gap * CGFloat(n - 1)) / CGFloat(n)
                    for i in 0..<n {
                        let y = top + (len + gap) * CGFloat(i)
                        p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y + len))
                    }
                }
                p.move(to: CGPoint(x: x - 6, y: 7.5)); p.addLine(to: CGPoint(x: x, y: 1)); p.addLine(to: CGPoint(x: x + 6, y: 7.5))               // 上箭头
                p.move(to: CGPoint(x: x - 6, y: h - 7.5)); p.addLine(to: CGPoint(x: x, y: h - 1)); p.addLine(to: CGPoint(x: x + 6, y: h - 7.5))   // 下箭头
            }
            .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            .frame(width: 14, height: h)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background { panel(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
    }
}

// MARK: - 向导窗口

struct WelcomeView: View {
    @ObservedObject var settings: AppSettings
    let controller: Controller
    let firstRun: Bool      // 第一次打开：翻到权限页时才接管
    var updated: String? = nil   // 换了新版后打开：更新到的版本
    var news: [(title: String, items: [String])] = []   // 本次更新：发布页上比原来那版新的几版各改了什么
    var newsImage: NSImage? = nil   // 发布页说明里带的图
    @ObservedObject private var status = SettingsStatus.shared
    @State private var page: Int
    @State private var login = true   // 第一次打开时的「登录时自动打开」（翻到权限页时才生效）
    @State private var chose = false  // 第一次打开：已经接管了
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

    /// 有哪几页：新装、再看一次是 欢迎 → 每个功能一页 → 权限 → 赞助；换了新版是 本次更新 → 每个功能一页 → 权限 → 赞助（2026-12-13 我定的：本次更新在点更新时已经看过，更新完还要把每个功能怎么用再讲一遍）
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

    /// 翻到第 p 页（继续、上一步、欢迎页的格子都走这里）。第一次打开：翻到权限页或赞助页时接管
    private func go(_ p: Int) {
        let p = max(0, min(p, steps.count - 1))
        if firstRun && updated == nil && !chose && (steps[p] == .permissions || steps[p] == .sponsor) {
            chose = true
            controller.welcomeChose(login: login)
        }
        page = p
    }

    // MARK: 欢迎：一句话介绍，每个功能一个格子（点了翻到那一页）

    private func welcomePage(_ pages: [TourPage]) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("欢迎使用启动台+", "Welcome to Launchpad+", "Te damos la bienvenida a Launchpad+", "مرحبًا بك في \u{2066}Launchpad+\u{2069}"))
                        .font(.title2.bold())
                    Text(L("启动台回来了，还带上了搜索、最近拷贝、截图、问 AI、⌘Tab 切换和鼠标平滑滚动。花两分钟看看怎么用，以后在设置里能调整。", "Launchpad is back on your Mac, with search, Recent Copies, screenshots, Ask AI, ⌘Tab switching and smooth mouse scrolling. Take two minutes to see how it works; you can adjust things later in Settings.", "Launchpad vuelve a tu Mac, con búsqueda, Copias recientes, capturas, Preguntar a la IA, cambio de apps con ⌘Tab y desplazamiento suave del ratón. Dedica dos minutos a ver cómo funciona; después podrás ajustarlo en Ajustes.", "يعود \u{2066}Launchpad\u{2069} إلى جهازك، ومعه البحث والنسخ الأخيرة ولقطات الشاشة وسؤال الذكاء الاصطناعي والتبديل بـ \u{2066}⌘Tab\u{2069} والتمرير السلس للماوس. خصّص دقيقتين لمعرفة طريقة العمل، ويمكنك تعديلها لاحقًا من الإعدادات."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(Array(pages.enumerated()), id: \.offset) { i, p in
                    Button { go(i + 1) } label: {
                        VStack(spacing: 10) {
                            FeatureIcon(feature: p.feature, size: 44)
                            Text(p.short ?? p.title).font(.body.weight(.medium)).multilineTextAlignment(.center)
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
                Text(L("退出启动台+，一切恢复成原来的样子。不收集任何数据。", "Quit Launchpad+ and everything goes back to how it was. No data collected.", "Sal de Launchpad+ y todo vuelve a ser como antes. No recopila datos.", "أنهِ \u{2066}Launchpad+\u{2069} ليعود كل شيء كما كان. لا يجمع أي بيانات."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var loginBinding: Binding<Bool> {
        firstRun ? $login : Binding(get: { status.loginOn }, set: { status.setLogin($0) })
    }

    // MARK: 一个功能一页：上面名字、一句话，示意图，快捷键，下面一组一组「键帽 → 做什么」。没有开关（2026-12-16 我定的）

    private func featurePage(_ p: TourPage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                FeatureIcon(feature: p.feature, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.title).font(.title2.bold())
                    Text(p.pitch).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            TourPicture(feature: p.feature, siri: SiriAI.available)
            if p.feature.isOn(settings.data) {
                setup(p.feature)
            } else {
                HStack(spacing: 10) {
                    Text(L("这个功能现在关着", "This feature is turned off", "Esta función está desactivada", "هذه الميزة متوقفة")).foregroundStyle(.secondary)
                    Button(L("去设置里打开…", "Turn On in Settings…", "Activar en Ajustes…", "التشغيل من الإعدادات…")) {
                        SettingsNav.shared.pane = p.feature.pane
                        controller.openSettings()
                    }
                }
            }
            guideCard(p)
            ForEach(p.tips, id: \.self) { t in
                Label { Text(t).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "lightbulb") }
                    .foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        }
    }

    /// 配图下面一行：快捷键就地改；问 AI 选用什么问
    @ViewBuilder private func setup(_ f: TourFeature) -> some View {
        switch f {
        case .search:
            setupRow(L("快捷键", "Shortcut", "Atajo", "الاختصار")) { HotKeyRecorder(settings: settings, controller: controller) }
        case .clips:
            setupRow(L("快捷键", "Shortcut", "Atajo", "الاختصار")) {
                HotKeyRecorder(settings: settings, controller: controller, code: \.clipHotCode, mods: \.clipHotMods, defCode: 9, defMods: optionKey)
            }
        case .shot:
            setupRow(L("快捷键", "Shortcut", "Atajo", "الاختصار")) {
                HotKeyRecorder(settings: settings, controller: controller, code: \.shotHotCode, mods: \.shotHotMods, defCode: 21, defMods: shiftKey | cmdKey)
            }
        case .ask:
            setupRow(L("用什么问", "Ask with", "Preguntar con", "اسأل باستخدام")) {
                AskAppPicker(settings: settings) { EmptyView() }.labelsHidden().fixedSize()
            }
        case .launchpad, .switcher, .scroll:
            EmptyView()
        }
    }

    private func setupRow<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10) {
            Text(label)
            content()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    /// 一页的说明：一组一个小标题，每行左边键帽、右边做什么。左边那列跟着这页最宽的一排键帽走（最宽 230 点，放不下就折行），右边的字都从同一条线开始
    private func guideCard(_ p: TourPage) -> some View {
        let groups = p.groups.filter { !$0.siriOnly || SiriAI.available }
        let keyW = keyColumnWidth(groups.flatMap { $0.rows.map { chips($0.keys, on: p.feature) } })
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(groups.enumerated()), id: \.offset) { gi, g in
                if !g.heading.isEmpty {
                    Text(g.heading).font(.body.weight(.semibold)).padding(.top, gi > 0 ? 8 : 0)
                }
                ForEach(Array(g.rows.enumerated()), id: \.offset) { _, r in
                    let keys = chips(r.keys, on: p.feature)
                    HStack(alignment: .top, spacing: 16) {
                        if !keys.isEmpty { ChipFlow {
                            ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
                                HStack(spacing: 4) {
                                    KeyChip(text: k)
                                    if i < keys.count - 1 { Text("/").foregroundStyle(.tertiary) }
                                }
                            }
                        }
                        .frame(width: keyW, alignment: .leading) }   // 没有键帽的那句从最左边写起，不空出一列
                        Text(r.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, keys.isEmpty ? 0 : 1.5)   // 和键帽里的字对齐
                    }
                }
                if g.keymap {
                    VStack(alignment: .leading, spacing: 6) { KeyMapEditor(settings: settings, inline: true) }
                        .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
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

    /// 键帽上写什么：快捷键按设置里的写；在别的功能页上提到的快捷键，那个功能关着就不写（搜索、最近拷贝一直开着）
    private func chips(_ keys: [TourKey], on page: TourFeature) -> [String] {
        let d = settings.data
        return keys.compactMap { k in
            switch k {
            case .search: return hk
            case .clip: return page == .clips || d.clipHotOn ? clipHK : nil
            case .shot: return shotHK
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
                    Text(allOK ? L("现在都能用了。", "Everything works now.", "Ya funciona todo.", "كل شيء يعمل الآن.") : Welcome.allowHint)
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

    // MARK: 赞助（最后一页）：「更多」用上面的联系开发者；不赞助也能用全部功能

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
            // 和设置「赞助」那页一样的顺序：联系开发者、赞助方式、感谢榜。「赞助」只在页标题说一次，不起「赞助方式」的小标题
            VStack(alignment: .leading, spacing: 4) {
                Text(L("联系开发者", "Contact the Developer", "Contactar con el desarrollador", "التواصل مع المطوّر")).font(.body.weight(.semibold))
                ContactRows()
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            SponsorWays()
            .padding(.horizontal, 14).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            VStack(alignment: .leading, spacing: 4) {
                Text(Sponsors.title).font(.body.weight(.semibold))
                VStack(alignment: .leading, spacing: 0) { SponsorBoard(card: true) }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
    }

    // MARK: 按钮：左边上一步（第 1 页没有），右边继续

    private var buttons: some View {
        HStack(spacing: 10) {
            if page > 0 {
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
        let bg: CGFloat = dark ? 0.16 : 0.93
        let v = w
            .environment(\.colorScheme, dark ? .dark : .light)
            .background(Color(white: bg))
        let r = ImageRenderer(content: v)
        r.scale = 2
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("qdt-welcome-\(page).png")
        guard let cg = r.cgImage, let png = Self.plainPNG(cg, bg: bg) else { return }
        try? png.write(to: url)
    }

    /// 测试画图用：页面里有系统 App 图标时，画出来的图是「比白更亮也留着」的那种编码，直接存成 PNG 整页发暗（不是向导真的暗）。
    /// 换成普通的 sRGB，再按左上角的底色（已知是 bg）把亮度对回来
    static func plainPNG(_ cg: CGImage, bg: CGFloat) -> Data? {
        guard cg.bitsPerComponent > 8, let srgb = CGColorSpace(name: CGColorSpace.sRGB) else {
            return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        }
        let ci = CIImage(cgImage: cg), ctx = CIContext()
        guard var out = ctx.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: srgb) else { return nil }
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        if let got = NSBitmapImageRep(cgImage: out).colorAt(x: 2, y: 2)?.redComponent, got > 0.02, abs(got - bg) > 0.01 {
            let g = lin(bg) / lin(got)
            let fixed = ci.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: g, y: 0, z: 0, w: 0),
                                                                     "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                                                                     "inputBVector": CIVector(x: 0, y: 0, z: g, w: 0)])
            out = ctx.createCGImage(fixed, from: ci.extent, format: .RGBA8, colorSpace: srgb) ?? out
        }
        return NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])
    }

    /// 测试用：把赞助方式画成图片存进临时文件夹的 qdt-sponsor.png，open = 展开第几行（0 数字币、1 法币），看收款码显示得对不对
    @MainActor func renderSponsor(open: Int, dark: Bool) {
        let bg: CGFloat = dark ? 0.16 : 0.93
        let v = SponsorWays(open: open).frame(width: 420).padding(20)
            .environment(\.colorScheme, dark ? .dark : .light)
            .background(Color(white: bg))
        let r = ImageRenderer(content: v)
        r.scale = 2
        guard let cg = r.cgImage, let png = Self.plainPNG(cg, bg: bg) else { return }
        try? png.write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("qdt-sponsor.png"))
    }
}
#endif
