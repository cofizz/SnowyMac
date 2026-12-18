#!/bin/bash
# Builds Hearthlight.app (universal arm64 + x86_64) into ./build.
# Signing is ad-hoc and local only (no developer certificate, no notarization).
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
ARCHS=(--arch arm64 --arch x86_64)
[[ "${UNIVERSAL:-1}" == "0" ]] && ARCHS=()
swift build -c "$CONFIG" ${ARCHS[@]+"${ARCHS[@]}"}
BIN_DIR="$(swift build -c "$CONFIG" ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"
APP="build/Hearthlight.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Hearthlight" "$APP/Contents/MacOS/Hearthlight"
VERSION="$(cat VERSION 2>/dev/null || echo 0.1.0)"
BUILD_NUM="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Hearthlight</string>
  <key>CFBundleDisplayName</key><string>Hearthlight</string>
  <key>CFBundleIdentifier</key><string>app.hearthlight.desktop</string>
  <key>CFBundleExecutable</key><string>Hearthlight</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUM}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.lifestyle</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSHumanReadableCopyright</key><string>Hearthlight</string>
</dict>
</plist>
PLIST
if ls Resources/Sounds/*.wav >/dev/null 2>&1; then
  mkdir -p "$APP/Contents/Resources/Sounds" && cp Resources/Sounds/*.wav "$APP/Contents/Resources/Sounds/"
fi
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" && \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Hearthlight"))"
