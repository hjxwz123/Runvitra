#!/usr/bin/env bash
# 在 macOS 上把 SwiftPM 可执行目标打包成 Runvitra.app。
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
BUNDLE_ID="${BUNDLE_ID:-com.runvitra.Runvitra}"
ARCHS="${ARCHS:-arm64 x86_64}"
OUT="${OUT:-build}"
IDENTITY="${CODESIGN_IDENTITY:--}"

arch_flags=()
for a in $ARCHS; do arch_flags+=(--arch "$a"); done

echo "==> swift build ($CONFIG, $ARCHS)"
swift build -c "$CONFIG" --product Runvitra "${arch_flags[@]}"
swift build -c "$CONFIG" --product runvitra-fan "${arch_flags[@]}"
BIN_DIR="$(swift build -c "$CONFIG" "${arch_flags[@]}" --show-bin-path)"

APP="$OUT/Runvitra.app"
echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Runvitra" "$APP/Contents/MacOS/Runvitra"
# 风扇调节助手：每次调节时经系统管理员授权运行一次，不常驻。
cp "$BIN_DIR/runvitra-fan" "$APP/Contents/MacOS/runvitra-fan"
sed -e "s/__VERSION__/$VERSION/g" \
    -e "s/__BUILD__/$BUILD/g" \
    -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" \
    Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"

# 界面支持的语言（系统菜单项据此选择语言；Runvitra 自己的文字在 RunvitraCore/Translations.swift）。
mkdir -p "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/zh-Hans.lproj"
cat > "$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "Runvitra";
"NSAppleEventsUsageDescription" = "Runvitra reads the login items list from System Events only when you click “Read Login Items”. It never changes anything.";
STRINGS
cat > "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "Runvitra";
"NSAppleEventsUsageDescription" = "Runvitra 只在你点按「读取登录项」时，向「系统事件」读取登录项列表，不做任何修改。";
STRINGS

# 许可证全文（关于页和仓库页「阅读许可证」显示这份文件）。
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"

# SwiftPM 生成的资源包（目前没有，保留以防以后添加资源）。
for bundle in "$BIN_DIR"/*.bundle; do
  [[ -e "$bundle" ]] && cp -R "$bundle" "$APP/Contents/Resources/"
done

echo "==> icon"
# 图标源文件是 assets/logo/*.svg，Resources/AppIcon.iconset 由 scripts/logo.py --png 渲染后提交。
if iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"; then
  echo "icon: AppIcon.icns"
else
  echo "warning: 图标转换失败，继续打包（使用系统默认图标）" >&2
fi

echo "==> codesign ($IDENTITY)"
codesign --force --deep --sign "$IDENTITY" --timestamp=none "$APP"
codesign --verify --verbose=2 "$APP"
lipo -info "$APP/Contents/MacOS/Runvitra"
lipo -info "$APP/Contents/MacOS/runvitra-fan"

echo "==> done: $APP"
