#!/usr/bin/env bash
# Build native Apple Silicon macOS SwiftUI app bundle: XRa1n.app
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SRC_DIR="$ROOT/gui/XRa1nApp"
APP_OUT="${1:-$ROOT/XRa1n.app}"
BUILD_TMP="$ROOT/work/gui-build"

if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

SDK=$(xcrun --sdk macosx --show-sdk-path)
SWIFTC=$(xcrun --find swiftc)

rm -rf "$BUILD_TMP"
mkdir -p "$BUILD_TMP"

echo "[*] compiling XRa1n.app (arm64-apple-macosx14.0)..."
"$SWIFTC" \
    -O \
    -parse-as-library \
    -target arm64-apple-macosx14.0 \
    -sdk "$SDK" \
    -framework SwiftUI \
    -framework AppKit \
    -framework Foundation \
    -framework UniformTypeIdentifiers \
    "$SRC_DIR/Localization.swift" \
    "$SRC_DIR/CodexTheme.swift" \
    "$SRC_DIR/Models.swift" \
    "$SRC_DIR/ProcessRunner.swift" \
    "$SRC_DIR/DeviceMonitor.swift" \
    "$SRC_DIR/DFUAssistantView.swift" \
    "$SRC_DIR/ContentView.swift" \
    "$SRC_DIR/XRa1nApp.swift" \
    -o "$BUILD_TMP/XRa1n"

echo "[*] generating AppIcon.icns..."
"$SWIFTC" \
    -O \
    -target arm64-apple-macosx14.0 \
    -sdk "$SDK" \
    -framework AppKit \
    -framework CoreGraphics \
    "$SRC_DIR/IconGen.swift" \
    -o "$BUILD_TMP/icon_gen"

"$BUILD_TMP/icon_gen" "$BUILD_TMP/AppIcon.iconset"
iconutil -c icns "$BUILD_TMP/AppIcon.iconset" -o "$BUILD_TMP/AppIcon.icns"

echo "[*] assembling bundle -> $APP_OUT"
rm -rf "$APP_OUT"
mkdir -p "$APP_OUT/Contents/MacOS" "$APP_OUT/Contents/Resources"
cp "$BUILD_TMP/XRa1n" "$APP_OUT/Contents/MacOS/XRa1n"
chmod 0755 "$APP_OUT/Contents/MacOS/XRa1n"
cp "$BUILD_TMP/AppIcon.icns" "$APP_OUT/Contents/Resources/AppIcon.icns"

cat > "$APP_OUT/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ru</string>
    <key>CFBundleDisplayName</key>
    <string>XRa1n</string>
    <key>CFBundleExecutable</key>
    <string>XRa1n</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>dev.xra1n.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>XRa1n</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>XRa1nRepoRoot</key>
    <string>$ROOT</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_OUT"
rm -rf "$BUILD_TMP"
echo "[+] built: $APP_OUT"
