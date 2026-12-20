#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

SAVER_NAME="LunaNotch"
BUILD_SAVER="$SAVER_NAME.saver"
INSTALL_DIR="$HOME/Library/Screen Savers"
DEST_SAVER="$INSTALL_DIR/$BUILD_SAVER"

echo "Building $BUILD_SAVER..."
rm -rf "$BUILD_SAVER"
mkdir -p "$BUILD_SAVER/Contents/MacOS"

swiftc \
    -O \
    -swift-version 5 \
    -target arm64-apple-macos14.0 \
    -parse-as-library \
    -emit-library \
    -module-name LunaNotchSaver \
    -Xlinker -bundle \
    -framework AppKit \
    -framework SwiftUI \
    -framework Combine \
    -framework Metal \
    -framework MetalKit \
    -framework ScreenSaver \
    -framework CoreText \
    -framework OpenDirectory \
    Sources/LunaNotch/Models/Track.swift \
    Sources/LunaNotch/Services/LyricsService.swift \
    Sources/LunaNotch/Views/AppleMusicMetalBackdrop.swift \
    Sources/LunaNotch/Views/AmbientBackdropView.swift \
    Sources/LunaNotch/Views/SerifClockView.swift \
    Sources/LunaNotch/Views/SyncedLyricsView.swift \
    ScreenSaver/LunaNotchScreenSaverView.swift \
    -o "$BUILD_SAVER/Contents/MacOS/$SAVER_NAME"

cat > "$BUILD_SAVER/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>LunaNotch</string>
    <key>CFBundleIdentifier</key>
    <string>com.custom.LunaNotch.saver</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>LunaNotch</string>
    <key>CFBundlePackageType</key>
    <string>BNDL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSPrincipalClass</key>
    <string>LunaNotchScreenSaverView</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$BUILD_SAVER"

mkdir -p "$INSTALL_DIR"
rm -rf "$DEST_SAVER"
cp -R "$BUILD_SAVER" "$DEST_SAVER"

echo "Installed $DEST_SAVER successfully."
