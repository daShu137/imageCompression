#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# 仅安装 Command Line Tools 时，使用其本地 Swift Testing 框架；若默认 Swift Build 后端初始化失败则自动回退到 native 后端。
developer_dir="$(xcode-select -p)"
frameworks="$developer_dir/Library/Developer/Frameworks"
extra=()
if [[ -d "$frameworks/Testing.framework" && ! -d "$frameworks/XCTest.framework" ]]; then
    extra=(--disable-xctest --enable-swift-testing -Xswiftc -F -Xswiftc "$frameworks" -Xlinker -rpath -Xlinker "$frameworks")
fi

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

if swift test "${extra[@]}" "$@" >"$log" 2>&1; then
    cat "$log"
elif [[ $# -eq 0 ]] && grep -Eq 'Could not initialize build system|sandbox_apply: Operation not permitted' "$log"; then
    swift test --build-system native "${extra[@]}"
else
    cat "$log" >&2
    exit 1
fi
