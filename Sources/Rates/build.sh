# 由编译和打包脚本用 bash 调用，两个参数分别是临时目录和输出文件的绝对路径。
set -eu
cd "$(dirname "$0")"
mkdir -p "$1"
flags=(-swift-version 5 -target arm64-apple-macos26.0 -sdk "$(xcrun --show-sdk-path)")
xcrun swiftc "${flags[@]}" -module-name StocksKit -enable-library-evolution \
    -emit-module -emit-module-path "$1/StocksKit.swiftmodule" -emit-tbd -emit-tbd-path "$1/libStocksKit.tbd" \
    -Xfrontend -tbd-install_name -Xfrontend /System/Library/PrivateFrameworks/StocksKit.framework/Versions/A/StocksKit StocksKit.swift
xcrun swiftc "${flags[@]}" -O -parse-as-library -I "$1" -L "$1" -lStocksKit FetchRates.swift -o "$2"
