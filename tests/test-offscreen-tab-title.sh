#!/bin/bash
# 离屏截图里设置窗口被选中的页签没有字：重做「这是离屏绘制的假象」的依据（见 tests/OffscreenTabTitleProbe.swift 开头）。
# 不上屏、不激活、不碰产品数据；输出目录默认 build/offscreen-tab-title。
set -euo pipefail
cd "$(dirname "$0")/.."
source /Users/tianli/Dev/tools/dev/lib/tools/macapp/xcode_env.sh
xcode_env_use macosx
out="${1:-$PWD/build/offscreen-tab-title}"
mkdir -p "$out"
xcrun swiftc -O -target "$(uname -m)-apple-macos26.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" tests/OffscreenTabTitleProbe.swift -o "$out/probe"
"$out/probe" "$out"
