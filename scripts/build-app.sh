#!/usr/bin/env bash
# 在 macOS 上把 SwiftPM 可执行目标打包成 TaskScope.app。
#
# 用法：
#   ./scripts/build-app.sh                 # 通用二进制（arm64 + x86_64），release
#   ARCHS=arm64 ./scripts/build-app.sh     # 只构建 Apple 芯片
#   CONFIG=debug ARCHS=arm64 ./scripts/build-app.sh
#
# 可选环境变量：VERSION、BUILD_NUMBER、BUNDLE_ID、CODESIGN_IDENTITY（默认 "-" 即 ad-hoc 签名）、OUT。
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ "$(uname)" != "Darwin" ]]; then
  echo "error: 只能在 macOS 上构建 .app（Linux 上请运行 swift test 测试核心库）。" >&2
  exit 1
fi

CONFIG="${CONFIG:-release}"
VERSION="${VERSION:-0.1.0}"
BUILD="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
BUNDLE_ID="${BUNDLE_ID:-com.taskscope.TaskScope}"
ARCHS="${ARCHS:-arm64 x86_64}"
OUT="${OUT:-build}"
IDENTITY="${CODESIGN_IDENTITY:--}"

arch_flags=()
for a in $ARCHS; do arch_flags+=(--arch "$a"); done

echo "==> swift build ($CONFIG, $ARCHS)"
swift build -c "$CONFIG" --product TaskScope "${arch_flags[@]}"
BIN_DIR="$(swift build -c "$CONFIG" "${arch_flags[@]}" --show-bin-path)"

APP="$OUT/TaskScope.app"
echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/TaskScope" "$APP/Contents/MacOS/TaskScope"
sed -e "s/__VERSION__/$VERSION/g" \
    -e "s/__BUILD__/$BUILD/g" \
    -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" \
    Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"

# SwiftPM 生成的资源包（目前没有，保留以防以后添加资源）。
for bundle in "$BIN_DIR"/*.bundle; do
  [[ -e "$bundle" ]] && cp -R "$bundle" "$APP/Contents/Resources/"
done

echo "==> icon"
ICONSET="$OUT/AppIcon.iconset"
if [[ ! -f "$OUT/AppIcon.icns" ]]; then
  rm -rf "$ICONSET"
  if swift scripts/make-icon.swift "$ICONSET" && iconutil -c icns "$ICONSET" -o "$OUT/AppIcon.icns"; then
    echo "icon generated"
  else
    echo "warning: 图标生成失败，继续打包（使用系统默认图标）" >&2
  fi
fi
if [[ -f "$OUT/AppIcon.icns" ]]; then
  cp "$OUT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

echo "==> codesign ($IDENTITY)"
codesign --force --deep --sign "$IDENTITY" --timestamp=none "$APP"
codesign --verify --verbose=2 "$APP"
lipo -info "$APP/Contents/MacOS/TaskScope"

echo "==> done: $APP"
