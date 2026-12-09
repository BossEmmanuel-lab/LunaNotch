#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

SAVER_NAME="Aura"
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
    -module-name AuraSaver \
    -Xlinker -bundle \
    -framework AppKit \
    -framework SwiftUI \
    -framework Combine \
    -framework Metal \
    -framework MetalKit \
    -framework ScreenSaver \
    Sources/Aura/Models/Track.swift \
    Sources/Aura/Services/LyricsService.swift \
    Sources/Aura/Views/AppleMusicMetalBackdrop.swift \
    Sources/Aura/Views/AmbientBackdropView.swift \
    Sources/Aura/Views/SerifClockView.swift \
    Sources/Aura/Views/SyncedLyricsView.swift \
    ScreenSaver/AuraScreenSaverView.swift \
    -o "$BUILD_SAVER/Contents/MacOS/$SAVER_NAME"

cat > "$BUILD_SAVER/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Aura</string>
    <key>CFBundleIdentifier</key>
    <string>com.custom.Aura.saver</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Aura</string>
    <key>CFBundlePackageType</key>
    <string>BNDL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSPrincipalClass</key>
    <string>AuraScreenSaverView</string>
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
