#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

echo "Building LunaNotch (release)..."
swift build -c release

if [ -f "QuickShareHelper/Cargo.toml" ] && command -v cargo >/dev/null 2>&1; then
    echo "Building QuickShareHelper (release)..."
    (cd QuickShareHelper && cargo build --release --bin lunanotch-quickshare)
fi

APP_DIR="LunaNotch.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp ".build/release/LunaNotch" "$MACOS_DIR/LunaNotch"
chmod +x "$MACOS_DIR/LunaNotch"

if [ -f "Assets/AppIcon.icns" ]; then
    cp "Assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

if [ -f "QuickShareHelper/target/release/lunanotch-quickshare" ]; then
    cp "QuickShareHelper/target/release/lunanotch-quickshare" "$RESOURCES_DIR/lunanotch-quickshare"
    chmod +x "$RESOURCES_DIR/lunanotch-quickshare"
else
    echo "Warning: lunanotch-quickshare helper not found; Quick Share will be unavailable in this bundle."
fi

cat > "$CONTENTS_DIR/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>LunaNotch</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.lunanotch.desktop</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>LunaNotch</string>
    <key>CFBundleDisplayName</key>
    <string>LunaNotch</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAppNap</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>LunaNotch optionally communicates with Music and Spotify to read playback status and control tracks.</string>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>LunaNotch listens for Bluetooth headphones, speakers, and game controllers connecting so it can show Dynamic Island animations.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>LunaNotch displays your upcoming calendar events inside the notch when Calendar integration is enabled.</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>LunaNotch displays and lets you complete scheduled reminders inside the notch when enabled.</string>
    <key>NSCameraUsageDescription</key>
    <string>LunaNotch provides an opt-in live camera mirror inside the notch. Video is never recorded or saved.</string>
    <key>NSLocationWhenInUseUsageDescription</key>
    <string>LunaNotch optionally provides your location to approved desktop widgets that request it.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>LunaNotch uses the local network to discover and exchange files with nearby Android and Windows devices via Quick Share.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_FC9F5ED42C8A._tcp</string>
    </array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.lunanotch.desktop.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>lunanotch</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

# Ad-hoc code sign the bundle so Apple Silicon macOS never reports it as "damaged"
codesign --force --deep --sign - "$APP_DIR"
touch "$APP_DIR"

echo "Built $APP_DIR successfully."
