#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

echo "Building AuraNotch (release)..."
swift build -c release

APP_DIR="AuraNotch.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR" "Aura.app"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp ".build/release/AuraNotch" "$MACOS_DIR/AuraNotch"
chmod +x "$MACOS_DIR/AuraNotch"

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
    <string>AuraNotch</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.custom.AuraNotch</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>AuraNotch</string>
    <key>CFBundleDisplayName</key>
    <string>AuraNotch</string>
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
    <string>AuraNotch optionally communicates with Music and Spotify to read playback status and control tracks.</string>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>AuraNotch listens for Bluetooth headphones, speakers, and game controllers connecting so it can show Dynamic Island animations.</string>
</dict>
</plist>
EOF

# Ad-hoc code sign the bundle so Apple Silicon macOS never reports it as "damaged"
codesign --force --deep --sign - "$APP_DIR"
touch "$APP_DIR"

echo "Built $APP_DIR successfully."
