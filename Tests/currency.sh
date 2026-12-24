# bash Tests/currency.sh 做离线测试，加 --live 再调用一次系统汇率服务。
set -eu
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
# 仅编译搜索用到的纯函数，避免测试启动图形界面、接管系统快捷键。
{
    echo 'import Foundation'
    sed -n '/^enum Lang {/,/^\/\/ MARK: - 保存位置/p; /^func searchFold(/,/^}/p' Sources/Model.swift
    sed -n '/^struct CalcHit:/,/^\/\/ MARK: - 系统命令/p' Sources/Search.swift
} > "$build/SearchCore.swift"
xcrun swiftc -swift-version 5 -parse-as-library "$build/SearchCore.swift" Sources/Currency.swift Tests/CurrencyTests.swift -o "$build/test"
"$build/test"
if [ "${1:-}" = --live ]; then
    bash Sources/Rates/build.sh "$build/stub" "$build/FetchRates"
    "$build/test" --live
fi
