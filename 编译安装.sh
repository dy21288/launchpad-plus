#!/bin/bash
# 编译「启动台+」并装进「应用程序」文件夹，然后打开它。用法：bash ~/Documents/PY/QiDongTai/编译安装.sh
# 在 PY 里编译的是测试版：比发布版多一些测试用的通知，排列和设置跟发布版用同一份；发了新版在 App 里点「更新」就换回发布版
# 电脑上没有编译工具时，直接用同目录打包好的 启动台+.zip
set -e
cd "$(dirname "$0")"
APP="启动台+.app"
BUILD="${TMPDIR:-/tmp}/qidongtai-build"
OUT="$BUILD/$APP"
rm -rf "$BUILD"
mkdir -p "$BUILD"

if xcrun --find swiftc >/dev/null 2>&1; then
    echo "🔨 正在编译（大约半分钟）……"
    mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources/zh-Hans.lproj" "$OUT/Contents/Resources/en.lproj" "$OUT/Contents/Resources/es.lproj" "$OUT/Contents/Resources/ar.lproj"
    # 放在自己的 PY 里编译时带上测试用的通知
    FLAGS=()
    case "$(pwd)" in "$HOME/Documents/PY/"*) FLAGS=(-D PERSONAL) ;; esac
    # SiriGlass.c：调 Siri AI 自己用的系统玻璃配方（Swift 里写不出来），先编好再和 Swift 一起链接
    xcrun clang -O -c -target arm64-apple-macos26.0 -isysroot "$(xcrun --show-sdk-path)" Sources/SiriGlass.c -o "$BUILD/SiriGlass.o"
    xcrun swiftc -O -swift-version 5 -target arm64-apple-macos26.0 -sdk "$(xcrun --show-sdk-path)" "${FLAGS[@]}" \
        -import-objc-header Sources/SiriGlass.h Sources/*.swift "$BUILD/SiriGlass.o" -o "$OUT/Contents/MacOS/QiDongTai"
    bash Sources/Rates/build.sh "$BUILD/rates" "$OUT/Contents/MacOS/FetchRates"
    cp "$OUT/Contents/MacOS/QiDongTai" "$OUT/Contents/MacOS/恢复默认"   # 守护进程：同一个程序换个名字，活动监视器里好分辨
    cp Info.plist "$OUT/Contents/Info.plist"
    cp AppIcon.icns "$OUT/Contents/Resources/AppIcon.icns"
    cp wechat.png "$OUT/Contents/Resources/wechat.png"   # 赞助页的微信赞赏码
    # App 名字、权限说明：中文系统显示中文，其他语言显示英文
    printf '%s\n' 'CFBundleDisplayName = "启动台+";' 'CFBundleName = "启动台+";' 'NSDownloadsFolderUsageDescription = "截图后把图片存进「下载」里的「截图」文件夹。";' 'NSAppleEventsUsageDescription = "删除 App 时请访达把它移到废纸篓；在搜索里选「清空废纸篓」时请访达清空废纸篓。";' 'NSContactsUsageDescription = "搜索联系人，并在信息结果里显示对方名字。只在本机读取。";' 'NSCalendarsFullAccessUsageDescription = "搜索日历里的日程。只在本机读取。";' 'NSCalendarsUsageDescription = "搜索日历里的日程。只在本机读取。";' 'NSRemindersFullAccessUsageDescription = "搜索提醒事项。只在本机读取。";' 'NSRemindersUsageDescription = "搜索提醒事项。只在本机读取。";' \
        'NSDocumentsFolderUsageDescription = "用来在搜索结果里显示和打开“文稿”中的文件。";' 'NSHumanReadableCopyright = "© 2026 启动台+ · 免费使用";' \
        > "$OUT/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
    printf '%s\n' 'CFBundleDisplayName = "Launchpad+";' 'CFBundleName = "Launchpad+";' > "$OUT/Contents/Resources/en.lproj/InfoPlist.strings"
    printf '%s\n' 'CFBundleDisplayName = "Launchpad+";' 'CFBundleName = "Launchpad+";' 'NSDownloadsFolderUsageDescription = "Guardar tus capturas en la carpeta de capturas de pantalla de Descargas.";' 'NSAppleEventsUsageDescription = "Al eliminar una app, se pide a Finder que la traslade a la Papelera; al elegir Vaciar Papelera en la búsqueda, se pide a Finder que la vacíe.";' 'NSContactsUsageDescription = "Buscar tus contactos y mostrar nombres en los resultados de Mensajes. Solo se lee en este Mac.";' 'NSCalendarsFullAccessUsageDescription = "Buscar eventos del calendario. Solo se lee en este Mac.";' 'NSCalendarsUsageDescription = "Buscar eventos del calendario. Solo se lee en este Mac.";' 'NSRemindersFullAccessUsageDescription = "Buscar recordatorios. Solo se lee en este Mac.";' 'NSRemindersUsageDescription = "Buscar recordatorios. Solo se lee en este Mac.";' > "$OUT/Contents/Resources/es.lproj/InfoPlist.strings"
    printf '%s\n' 'CFBundleDisplayName = "Launchpad+";' 'CFBundleName = "Launchpad+";' 'NSDownloadsFolderUsageDescription = "حفظ لقطات الشاشة في مجلد لقطات الشاشة داخل التنزيلات.";' 'NSAppleEventsUsageDescription = "عند حذف تطبيق، يُطلب من Finder نقله إلى سلة المهملات، وعند اختيار إفراغ سلة المهملات في البحث يُطلب منه إفراغها.";' 'NSContactsUsageDescription = "البحث في جهات الاتصال وإظهار الأسماء في نتائج الرسائل. يُقرأ على هذا الـ Mac فقط.";' 'NSCalendarsFullAccessUsageDescription = "البحث في أحداث التقويم. يُقرأ على هذا الـ Mac فقط.";' 'NSCalendarsUsageDescription = "البحث في أحداث التقويم. يُقرأ على هذا الـ Mac فقط.";' 'NSRemindersFullAccessUsageDescription = "البحث في التذكيرات. يُقرأ على هذا الـ Mac فقط.";' 'NSRemindersUsageDescription = "البحث في التذكيرات. يُقرأ على هذا الـ Mac فقط.";' > "$OUT/Contents/Resources/ar.lproj/InfoPlist.strings"
    # 用本机固定签名（.signing 里的证书）：重新编译后，辅助功能这些权限不会失效；不行就用临时签名
    KC="$(pwd)/.signing/qidongtai.keychain-db"
    if [ -f "$KC" ] && security unlock-keychain -p qidongtai "$KC" 2>/dev/null; then
        OLDKC=$(security list-keychains -d user | tr -d '"' | xargs)
        security list-keychains -d user -s $OLDKC "$KC"
        codesign --force --sign "QiDongTai Local Signing" -i com.py.qidongtai.rates "$OUT/Contents/MacOS/FetchRates" 2>/dev/null || codesign --force --sign - -i com.py.qidongtai.rates "$OUT/Contents/MacOS/FetchRates"
        codesign --force --sign "QiDongTai Local Signing" -i com.py.qidongtai.guard "$OUT/Contents/MacOS/恢复默认" 2>/dev/null || codesign --force --sign - -i com.py.qidongtai.guard "$OUT/Contents/MacOS/恢复默认"
        for n in "Restore Defaults" "Restablecer" "استعادة الضبط"; do ln -f "$OUT/Contents/MacOS/恢复默认" "$OUT/Contents/MacOS/$n"; done   # 守护进程跟着系统语言起名：同一个文件（硬链接），签好名再链
        codesign --force --sign "QiDongTai Local Signing" "$OUT" 2>/dev/null || codesign --force --sign - "$OUT"
        security list-keychains -d user -s $OLDKC
    else
        codesign --force --sign - -i com.py.qidongtai.rates "$OUT/Contents/MacOS/FetchRates"
        codesign --force --sign - -i com.py.qidongtai.guard "$OUT/Contents/MacOS/恢复默认"
        for n in "Restore Defaults" "Restablecer" "استعادة الضبط"; do ln -f "$OUT/Contents/MacOS/恢复默认" "$OUT/Contents/MacOS/$n"; done   # 守护进程跟着系统语言起名：同一个文件（硬链接），签好名再链
        codesign --force --sign - "$OUT"
    fi
    rm -f "启动台+.zip"
    ditto -c -k --keepParent "$OUT" "启动台+.zip"
    echo "📦 已更新打包好的版本：启动台+.zip"
elif [ -f "启动台+.zip" ]; then
    echo "这台电脑没有编译工具，用打包好的 启动台+.zip"
    ditto -x -k "启动台+.zip" "$BUILD"
else
    echo "❌ 没有编译工具，也找不到 启动台+.zip"
    exit 1
fi

# 先等旧的完全退出（它要先把程序坞、手势、触控板设置还给系统，要一两秒），不然 open 会落到正在退出的旧的上
pkill -x QiDongTai 2>/dev/null || true
for i in $(seq 1 50); do pgrep -x QiDongTai >/dev/null || break; sleep 0.2; done
# 守护进程还在收尾时，系统还当旧的没退完：等它也走了再装
for i in $(seq 1 50); do pgrep -f "/Applications/$APP/Contents/MacOS/" >/dev/null || break; sleep 0.2; done
# 在 PY 里装测试版之前，先把排列和设置备份到这个文件夹（挪乱了能找回来，也跟着 PY 一起备份）
DATA="$HOME/Library/Application Support/QiDongTai"
case "$(pwd)" in "$HOME/Documents/PY/"*)
    for f in .layout.json .settings.json .search_memory.json; do if [ -f "$DATA/$f" ]; then cp -p "$DATA/$f" "./$f"; fi; done
    echo "🗂  排列和设置已备份到 $(pwd)" ;;
esac
rm -rf "/Applications/$APP"
ditto "$OUT" "/Applications/$APP"
xattr -dr com.apple.quarantine "/Applications/$APP" 2>/dev/null || true
rm -rf "$BUILD"
# 偶尔第一下打不开（系统还没反应过来旧的已经退了）：隔一秒再试，最多 5 次
for i in 1 2 3 4 5; do
    open "/Applications/$APP" 2>/dev/null && sleep 1 && pgrep -x QiDongTai >/dev/null && break
    sleep 1
done
if pgrep -x QiDongTai >/dev/null; then
    echo "✅ 已装好并打开：/Applications/$APP"
else
    echo "❌ 已装好，但没能打开：/Applications/$APP"
    exit 1
fi
