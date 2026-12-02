#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${PROXIT_VERSION:-1.0.0}"

echo "==> building core"
cargo build --release -p proxit-core

echo "==> building app"
(cd app && swift build -c release)

echo "==> drawing icon"
mkdir -p install/build
if swift install/make-icon.swift install/build/icon-1024.png; then
    ICONSET=install/build/AppIcon.iconset
    rm -rf "$ICONSET"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" install/build/icon-1024.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z "$double" "$double" install/build/icon-1024.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o install/build/AppIcon.icns
else
    echo "  (icon generation skipped)"
fi

APP=dist/Proxit.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp app/.build/release/Proxit "$APP/Contents/MacOS/Proxit"
cp target/release/proxit-core "$APP/Contents/MacOS/proxit-core"
if [ -f install/build/AppIcon.icns ]; then
    cp install/build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
cp install/com.ayport.proxit.core.plist "$APP/Contents/Resources/com.ayport.proxit.core.plist"
cp install/install-daemon.sh "$APP/Contents/Resources/install-daemon.sh"
cp install/uninstall.sh "$APP/Contents/Resources/uninstall.sh"
chmod +x "$APP/Contents/Resources/install-daemon.sh" "$APP/Contents/Resources/uninstall.sh"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>Proxit</string>
    <key>CFBundleIdentifier</key><string>com.ayport.proxit</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleName</key><string>Proxit</string>
    <key>CFBundleDisplayName</key><string>Proxit</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSMultipleInstancesProhibited</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>Proxit</string>
    <key>NSLocalNetworkUsageDescription</key><string>Proxit routes selected apps and domains through your SOCKS5 proxy.</string>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
echo "==> built $APP"
