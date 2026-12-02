#!/bin/bash
set -euo pipefail
APP_SRC="$(cd "$(dirname "$0")/../.." && pwd)"
APP_DST=/Applications/Proxit.app
PLIST=/Library/LaunchDaemons/com.ayport.proxit.core.plist
SUPPORT="/Library/Application Support/Proxit"

if [ "$(id -u)" -ne 0 ]; then
    echo "install-daemon.sh must run as root (use: sudo \"$0\")" >&2
    exit 1
fi

if [ "$APP_SRC" != "$APP_DST" ]; then
    rm -rf "$APP_DST"
    ditto "$APP_SRC" "$APP_DST"
fi
chown -R root:wheel "$APP_DST"
chmod -R go-w "$APP_DST"
codesign --force --deep --sign - "$APP_DST" >/dev/null 2>&1 || true

mkdir -p "$SUPPORT"
if [ ! -f "$SUPPORT/config.json" ]; then
    cat > "$SUPPORT/config.json" <<'JSON'
{
  "proxies": [
    { "name": "xray", "url": "socks5://127.0.0.1:10808" }
  ],
  "rules": [],
  "default": "direct",
  "capture_system_dns": true,
  "log_to_disk": true
}
JSON
fi
chown -R root:wheel "$SUPPORT"
chmod 755 "$SUPPORT"
chmod 644 "$SUPPORT/config.json"

cp "$APP_DST/Contents/Resources/com.ayport.proxit.core.plist" "$PLIST"
chown root:wheel "$PLIST"
chmod 644 "$PLIST"

launchctl bootout system "$PLIST" 2>/dev/null || true
pkill -9 -f "proxit-core --socket" 2>/dev/null || true
sleep 0.5
launchctl bootstrap system "$PLIST"
launchctl enable system/com.ayport.proxit.core 2>/dev/null || true

echo "Daemon installed. Open /Applications/Proxit.app"
