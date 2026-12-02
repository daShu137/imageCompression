#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.litecompress.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT

# 受限工作环境可能无法启动 Swift Build 服务或再次套用沙盒。
if swift build -c release "$@" >"$stage/build.log" 2>&1; then
    cat "$stage/build.log"
elif [[ $# -eq 0 ]] && grep -Eq 'Could not initialize build system|sandbox_apply: Operation not permitted' "$stage/build.log"; then
    cat "$stage/build.log" >&2
    set -- --build-system native --disable-sandbox --manifest-cache none
    swift build -c release "$@"
else
    cat "$stage/build.log" >&2
    exit 1
fi
binary_dir="$(swift build -c release --show-bin-path "$@")"
app="$stage/图片压缩.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/zh-Hans.lproj"
cp "$binary_dir/LiteCompressApp" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/zh-Hans.lproj/InfoPlist.strings "$app/Contents/Resources/zh-Hans.lproj/"
swiftc -module-cache-path "$PWD/.build/icon-module-cache" scripts/GenerateIcon.swift -o "$stage/generate-icon"
"$stage/generate-icon" "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - --entitlements Resources/LiteCompress.entitlements "$app"
codesign --verify --strict "$app"
if otool -L "$app/Contents/MacOS/LiteCompressApp" | grep -q '/opt/homebrew'; then
    echo "应用包含 Homebrew 动态库依赖。" >&2
    exit 1
fi
if [[ -e dist/图片压缩.app ]]; then
    mv dist/图片压缩.app "$stage/previous.app"
fi
if ! mv "$app" dist/图片压缩.app; then
    if [[ -e "$stage/previous.app" ]]; then
        mv "$stage/previous.app" dist/图片压缩.app
    fi
    exit 1
fi
echo "已生成 dist/图片压缩.app"
