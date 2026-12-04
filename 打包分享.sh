#!/bin/bash
# 打包「启动台+」给别人用：生成 Downloads/启动台+.dmg（macOS 标准安装包：打开后把 App 拖进「应用程序」）
# 只支持 Apple 芯片的 Mac。这个版本的排列和设置存在系统标准位置（~/Library/Application Support/QiDongTai），不碰 PY
# 用法：bash 打包分享.sh            只打包
#       bash 打包分享.sh public     打包 + 推送到公开仓库并发布到 Releases，旧版本都保留（private = 私有仓库；要先 gh auth login）
set -e
cd "$(dirname "$0")"
HERE="$(pwd)"
VIS="$1"
REPO="launchpad-plus"
NAME="启动台+"
APP="$NAME.app"
VER="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
WORK="${TMPDIR:-/tmp}/qidongtai-share"
STAGE="$WORK/stage"
OUT="$STAGE/$APP"
MNT="$WORK/mnt"   # 做安装包时临时挂在这里、不在桌面露面
[ -d "$MNT" ] && hdiutil detach "$MNT" -force >/dev/null 2>&1 || true   # 上次中途停下没卸掉的
rm -rf "$WORK"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources/zh-Hans.lproj" "$OUT/Contents/Resources/en.lproj" "$OUT/Contents/Resources/es.lproj" "$OUT/Contents/Resources/ar.lproj" "$STAGE/.background"

echo "🔨 正在编译 $NAME $VER（Apple 芯片，大约半分钟）……"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos27.0 -sdk "$(xcrun --show-sdk-path)" \
    Sources/*.swift -o "$OUT/Contents/MacOS/QiDongTai"
cp "$OUT/Contents/MacOS/QiDongTai" "$OUT/Contents/MacOS/恢复默认"   # 守护进程：同一个程序换个名字，活动监视器里好分辨
cp Info.plist "$OUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :NSDocumentsFolderUsageDescription" "$OUT/Contents/Info.plist" 2>/dev/null || true   # 别人的版本不碰文稿文件夹
cp AppIcon.icns "$OUT/Contents/Resources/AppIcon.icns"
# App 名字、权限说明：中文系统显示中文，其他语言显示英文
printf '%s\n' 'CFBundleDisplayName = "启动台+";' 'CFBundleName = "启动台+";' 'NSAppleEventsUsageDescription = "删除 App 时请访达把它移到废纸篓；在搜索里选「清空废纸篓」时请访达清空废纸篓。";' 'NSContactsUsageDescription = "搜索联系人，并在信息结果里显示对方名字。只在本机读取。";' 'NSCalendarsFullAccessUsageDescription = "搜索日历里的日程。只在本机读取。";' 'NSCalendarsUsageDescription = "搜索日历里的日程。只在本机读取。";' 'NSRemindersFullAccessUsageDescription = "搜索提醒事项。只在本机读取。";' 'NSRemindersUsageDescription = "搜索提醒事项。只在本机读取。";' \
    'NSHumanReadableCopyright = "© 2026 启动台+ · 免费使用";' \
    > "$OUT/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
printf '%s\n' 'CFBundleDisplayName = "Launchpad+";' 'CFBundleName = "Launchpad+";' > "$OUT/Contents/Resources/en.lproj/InfoPlist.strings"
printf '%s\n' 'CFBundleDisplayName = "Launchpad+";' 'CFBundleName = "Launchpad+";' 'NSAppleEventsUsageDescription = "Al eliminar una app, se pide a Finder que la traslade a la Papelera; al elegir Vaciar Papelera en la búsqueda, se pide a Finder que la vacíe.";' 'NSContactsUsageDescription = "Buscar tus contactos y mostrar nombres en los resultados de Mensajes. Solo se lee en este Mac.";' 'NSCalendarsFullAccessUsageDescription = "Buscar eventos del calendario. Solo se lee en este Mac.";' 'NSCalendarsUsageDescription = "Buscar eventos del calendario. Solo se lee en este Mac.";' 'NSRemindersFullAccessUsageDescription = "Buscar recordatorios. Solo se lee en este Mac.";' 'NSRemindersUsageDescription = "Buscar recordatorios. Solo se lee en este Mac.";' > "$OUT/Contents/Resources/es.lproj/InfoPlist.strings"
printf '%s\n' 'CFBundleDisplayName = "Launchpad+";' 'CFBundleName = "Launchpad+";' 'NSAppleEventsUsageDescription = "عند حذف تطبيق، يُطلب من Finder نقله إلى سلة المهملات، وعند اختيار إفراغ سلة المهملات في البحث يُطلب منه إفراغها.";' 'NSContactsUsageDescription = "البحث في جهات الاتصال وإظهار الأسماء في نتائج الرسائل. يُقرأ على هذا الـ Mac فقط.";' 'NSCalendarsFullAccessUsageDescription = "البحث في أحداث التقويم. يُقرأ على هذا الـ Mac فقط.";' 'NSCalendarsUsageDescription = "البحث في أحداث التقويم. يُقرأ على هذا الـ Mac فقط.";' 'NSRemindersFullAccessUsageDescription = "البحث في التذكيرات. يُقرأ على هذا الـ Mac فقط.";' 'NSRemindersUsageDescription = "البحث في التذكيرات. يُقرأ على هذا الـ Mac فقط.";' > "$OUT/Contents/Resources/ar.lproj/InfoPlist.strings"
codesign --force --sign - -i com.py.qidongtai.guard "$OUT/Contents/MacOS/恢复默认"
for n in "Restore Defaults" "Restablecer" "استعادة الضبط"; do ln -f "$OUT/Contents/MacOS/恢复默认" "$OUT/Contents/MacOS/$n"; done   # 守护进程跟着系统语言起名：同一个文件（硬链接），签好名再链
codesign --force --sign - "$OUT"   # 没有付费的开发者证书，用临时签名
ln -s /Applications "$STAGE/Applications"

# ---------- 安装窗口的背景图（660×400，带 2 倍清晰度） ----------
cat > "$WORK/bg.swift" <<'SWIFT'
import AppKit
func draw(_ scale: CGFloat, _ path: String) {
    let W: CGFloat = 660, H: CGFloat = 400
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)   // 改成从上往下算，和 Finder 的图标位置一致
    NSGradient(starting: NSColor(calibratedWhite: 0.985, alpha: 1), ending: NSColor(calibratedWhite: 0.925, alpha: 1))!
        .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: 90)
    func text(_ s: String, _ y: CGFloat, _ font: NSFont, _ color: NSColor) {
        let p = NSMutableParagraphStyle(); p.alignment = .center
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
        NSGraphicsContext.saveGraphicsState()
        ctx.translateBy(x: 0, y: y + font.pointSize); ctx.scaleBy(x: 1, y: -1)
        a.draw(in: NSRect(x: 20, y: 0, width: W - 40, height: font.pointSize * 2))
        NSGraphicsContext.restoreGraphicsState()
    }
    text("拖到「应用程序」文件夹完成安装", 26, .systemFont(ofSize: 17, weight: .semibold), NSColor(calibratedWhite: 0.15, alpha: 1))
    text("Drag to the Applications folder to install", 52, .systemFont(ofSize: 13), NSColor(calibratedWhite: 0.35, alpha: 1))
    // 中间的箭头
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 262, y: 190)); arrow.line(to: NSPoint(x: 392, y: 190))
    arrow.lineWidth = 5; arrow.lineCapStyle = .round
    NSColor(calibratedWhite: 0.62, alpha: 1).setStroke(); arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 376, y: 174)); head.line(to: NSPoint(x: 398, y: 190)); head.line(to: NSPoint(x: 376, y: 206))
    head.lineWidth = 5; head.lineCapStyle = .round; head.lineJoinStyle = .round; head.stroke()
    text("第一次打开如果提示「无法验证开发者」：系统设置 → 隐私与安全性 → 仍要打开", 316, .systemFont(ofSize: 12), NSColor(calibratedWhite: 0.42, alpha: 1))
    text("If macOS can’t verify the developer: System Settings → Privacy & Security → Open Anyway", 338, .systemFont(ofSize: 11), NSColor(calibratedWhite: 0.48, alpha: 1))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
let dir = CommandLine.arguments[1]
draw(1, dir + "/bg.png"); draw(2, dir + "/bg@2x.png")
SWIFT
xcrun swiftc -O "$WORK/bg.swift" -o "$WORK/bg" -sdk "$(xcrun --show-sdk-path)"
"$WORK/bg" "$WORK"
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$STAGE/.background/bg.tiff" 2>/dev/null

# ---------- 做安装包：先做可写的，摆好窗口样子，再压缩成只读的（挂在临时文件夹里、不显示在桌面和访达侧边栏） ----------
echo "📀 正在做安装包……"
for v in "/Volumes/$NAME"*; do [ -d "$v" ] && hdiutil detach "$v" -force >/dev/null 2>&1 || true; done
SIZE=$(( $(du -sm "$STAGE" | cut -f1) + 20 ))
hdiutil create -volname "$NAME" -fs HFS+ -size "${SIZE}m" "$WORK/rw.dmg" >/dev/null   # 先建空的（带 -srcfolder 会临时挂到桌面上）
mkdir -p "$MNT"
DEV="$(hdiutil attach -readwrite -noverify -noautoopen -nobrowse -mountpoint "$MNT" "$WORK/rw.dmg" | grep -E '^/dev/' | head -1 | awk '{print $1}')"
ditto "$STAGE" "$MNT"
sleep 1
SetFile -a E "$MNT/$APP" 2>/dev/null || true   # 和普通安装包一样不显示「.app」
osascript <<APPLESCRIPT
tell application "Finder"
    set d to (POSIX file "$MNT" as alias)
    open d
    set w to container window of d
    set current view of w to icon view
    set toolbar visible of w to false
    set statusbar visible of w to false
    set the bounds of w to {200, 120, 860, 548}
    set opts to the icon view options of w
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to (POSIX file "$MNT/.background/bg.tiff" as alias)
    set position of item "$APP" of d to {170, 190}
    set position of item "Applications" of d to {490, 190}
    close w
    open d
    update d without registering applications
    delay 1
    close container window of d
end tell
APPLESCRIPT
cp AppIcon.icns "$MNT/.VolumeIcon.icns"   # 用 App 图标当安装包图标
SetFile -a V "$MNT/.VolumeIcon.icns" 2>/dev/null || true
SetFile -a C "$MNT" 2>/dev/null || true
rm -rf "$MNT/.fseventsd" "$MNT/.Trashes"
chmod -Rf go-w "$MNT" 2>/dev/null || true
sync
hdiutil detach "$DEV" >/dev/null || hdiutil detach "$DEV" -force >/dev/null
mkdir -p Downloads
rm -f "Downloads/$NAME.dmg"
hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "Downloads/$NAME.dmg" >/dev/null
echo "📦 安装包：$HERE/Downloads/$NAME.dmg（$NAME $VER，发给别人就行）"

# ---------- 推送到 GitHub ----------
[ -z "$VIS" ] && exit 0
if ! command -v gh >/dev/null || ! gh auth status >/dev/null 2>&1; then
    echo "❌ 还没登录 GitHub，先运行：gh auth login"
    exit 1
fi
gh auth setup-git >/dev/null 2>&1 || true
LOGIN="$(gh api user --jq .login)"
UID_NUM="$(gh api user --jq .id)"
SRC="$WORK/repo"
CREATE=0
if gh repo view "$LOGIN/$REPO" >/dev/null 2>&1; then
    gh repo clone "$LOGIN/$REPO" "$SRC" -- -q
else
    mkdir -p "$SRC"
    git -C "$SRC" init -q -b main
    CREATE=1
fi
# 只放源代码和说明；排列、设置、日志、签名证书这些个人文件不上传
find "$SRC" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
cp -R Sources Info.plist AppIcon.icns icon.png make_icon.swift README.md 编译安装.sh 打包分享.sh "$SRC/"
printf '.DS_Store\nDownloads/\n.layout.json\n.settings.json\n.search_memory.json\n.signing/\n*.zip\n*.dmg\n' > "$SRC/.gitignore"
cd "$SRC"
git add -A
git -c user.name="$LOGIN" -c user.email="$UID_NUM+$LOGIN@users.noreply.github.com" \
    commit -q -m "启动台+ $VER" || echo "源代码没有变化"
DESC="启动台+ · Launchpad+ — Launchpad, ⌘Tab and ⌘Space search for macOS 27+ (Apple silicon) · 中文 / English / Español / العربية"
if [ "$CREATE" = 1 ]; then
    gh repo create "$REPO" "--$VIS" --source . --push --description "$DESC"
else
    git push -q
    gh repo edit "$LOGIN/$REPO" --description "$DESC" >/dev/null 2>&1 || true
fi
TAG="v$VER"
ASSET="$WORK/LaunchpadPlus-$VER.dmg"
cp "$HERE/Downloads/$NAME.dmg" "$ASSET"
if gh release view "$TAG" >/dev/null 2>&1; then
    gh release upload "$TAG" "$ASSET#$NAME $VER 安装包 / Installer（Apple 芯片 / Apple silicon）" --clobber
else
    gh release create "$TAG" "$ASSET#$NAME $VER 安装包 / Installer（Apple 芯片 / Apple silicon）" --title "$NAME (Launchpad+) $VER" --notes "$(cat <<NOTES
**中文**：把「启动台」带回 Mac（框选多个图标一起拖进文件夹；用了一阵的电脑还能一键按使用情况排：常用的在最前，几乎不用的收进「其他」），另带 ⌘Tab 切换 App、⌘空格 搜索（还能搜备忘录、信息、联系人等苹果 App 的内容，算算式、换算单位、打网址直接打开、打「锁屏」「关机」直接执行，常选的排第一）、最近拷贝、键盘映射（比如大写锁定换成回车）和问 AI（框一块屏幕、或在搜索框里打字就能问，还能贴图一起问，AI 服务自己填）；界面用 macOS 自带的液态玻璃（启动台是像 Siri AI 那样的深色透明玻璃），还能和 Siri AI 一起用（双指上下滑切过去）。下载 LaunchpadPlus-$VER.dmg，把「启动台+」拖进「应用程序」；提示无法验证开发者时，在「系统设置 → 隐私与安全性」点「仍要打开」。退出即还原系统，只联网检查更新，不收集数据。

**English**: Brings Launchpad back to your Mac (select several icons with a box and drop them into a folder together, and it can arrange it by how much you use each app: most used first, rarely used ones in “Other”), plus ⌘Tab switching, ⌘Space search (including Notes, Messages, Contacts and other Apple apps; sums, unit conversions, typed addresses, commands like Lock Screen or Shut Down, and what you usually pick first), Recent Copies, key mapping (like Caps Lock to Return) and Ask AI (drag a box on the screen or just type in search, with pasted images too, using your own AI service), all in macOS’s own Liquid Glass (Launchpad in dark, see-through glass like Siri AI), and it works alongside Siri AI (swipe up or down with two fingers to switch). Download LaunchpadPlus-$VER.dmg and drag Launchpad+ to Applications; if macOS can’t verify the developer, click “Open Anyway” in System Settings → Privacy & Security. Quit it to restore everything; it only goes online to check for updates.

**Español**: Recupera Launchpad en tu Mac (selecciona varios iconos con un recuadro y mételos juntos en una carpeta, y puede ordenarlo según cuánto usas cada app: las más usadas primero y las que casi no usas en “Otros”), con ⌘Tab, búsqueda ⌘Espacio (también en Notas, Mensajes, Contactos y otras apps de Apple; cálculos, conversión de unidades, direcciones web, comandos como Bloquear pantalla o Apagar, y lo que sueles elegir primero), copias recientes, asignación de teclas (como Bloq Mayús a Retorno) y preguntar a la IA (arrastra un recuadro en la pantalla o escribe en la búsqueda, también con imágenes pegadas, con tu propio servicio de IA), todo con el Liquid Glass de macOS (Launchpad en cristal oscuro y translúcido como Siri AI), y convive con Siri AI (desliza arriba o abajo con dos dedos para pasar a él). Descarga LaunchpadPlus-$VER.dmg y arrastra Launchpad+ a Aplicaciones; si macOS no puede verificar el desarrollador, haz clic en “Abrir igualmente” en Ajustes del Sistema → Privacidad y seguridad. Al salir todo vuelve al sistema; solo se conecta para buscar actualizaciones.

<div dir="rtl">

**العربية**: يعيد Launchpad إلى جهاز Mac (حدّد عدة أيقونات بمستطيل وضعها في مجلد معًا، ويمكنه ترتيبه حسب مدى استخدامك لكل تطبيق: الأكثر استخدامًا أولًا، وما بالكاد تستخدمه في «أخرى»)، مع ⌘Tab والبحث بـ ⌘مسافة (ويشمل الملاحظات والرسائل وجهات الاتصال وتطبيقات Apple الأخرى، والحسابات وتحويل الوحدات وفتح العناوين وأوامر مثل قفل الشاشة وإيقاف التشغيل، وما تختاره عادةً أولًا) والنسخ الأخيرة وتعيين المفاتيح (مثل Caps Lock إلى الإدخال) وسؤال الذكاء الاصطناعي (اسحب مربعًا على الشاشة أو اكتب في البحث، مع صور ملصقة أيضًا، بخدمة الذكاء الاصطناعي الخاصة بك)، وكل ذلك بالزجاج السائل في macOS (Launchpad بزجاج داكن وشفاف مثل Siri AI)، ويعمل مع Siri AI (اسحب بإصبعين إلى الأعلى أو الأسفل للانتقال إليه). نزّل LaunchpadPlus-$VER.dmg واسحب Launchpad+ إلى التطبيقات؛ وإذا تعذّر التحقق من المطوّر فانقر «فتح على أي حال» في إعدادات النظام ← الخصوصية والأمن. عند إنهائه يعود كل شيء إلى النظام، ويتصل بالإنترنت فقط للتحقق من التحديثات.

</div>

[README](https://github.com/$LOGIN/$REPO#readme) · vrv@live.com
NOTES
)"
fi
echo "✅ 已推送：https://github.com/$LOGIN/$REPO"
echo "   下载页：https://github.com/$LOGIN/$REPO/releases"
