#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

echo "Building Aura (release)..."
swift build -c release

APP_DIR="Aura.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp ".build/release/Aura" "$MACOS_DIR/Aura"
chmod +x "$MACOS_DIR/Aura"

if [ -f "Assets/AppIcon.icns" ]; then
    cp "Assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Aura</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.custom.Aura</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Aura</string>
    <key>CFBundleDisplayName</key>
    <string>Aura</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Aura optionally communicates with Music and Spotify to read playback status and control tracks.</string>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Aura listens for Bluetooth headphones, speakers, and game controllers connecting so it can show Dynamic Island animations.</string>
</dict>
</plist>
EOF

# Ad-hoc code sign the bundle so Apple Silicon macOS never reports it as "damaged"
codesign --force --deep --sign - "$APP_DIR"
touch "$APP_DIR"

echo "Built $APP_DIR successfully."
