#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DST=/Applications/Proxit.app
PLIST=/Library/LaunchDaemons/com.ayport.proxit.core.plist
SUPPORT="/Library/Application Support/Proxit"

if [ "$(id -u)" -ne 0 ]; then
    echo "install.sh must run as root (use: sudo $0)" >&2
    exit 1
fi
if [ ! -d "$ROOT/dist/Proxit.app" ]; then
    echo "dist/Proxit.app is missing; run install/build-app.sh first" >&2
    exit 1
fi

echo "==> stopping any previous Proxit"
launchctl bootout system "$PLIST" 2>/dev/null || true
pkill -9 -f "proxit-core" 2>/dev/null || true
pkill -9 -f "/Applications/Proxit.app/Contents/MacOS/Proxit" 2>/dev/null || true
sleep 0.5
if [ -x "$APP_DST/Contents/MacOS/proxit-core" ]; then
    "$APP_DST/Contents/MacOS/proxit-core" --cleanup >/dev/null 2>&1 || true
fi
"$ROOT/dist/Proxit.app/Contents/MacOS/proxit-core" --cleanup >/dev/null 2>&1 || true
rm -rf "$APP_DST"
rm -f "$PLIST"
rm -f /var/log/proxit.log /var/run/com.ayport.proxit.sock

echo "==> installing app"
cp -R "$ROOT/dist/Proxit.app" "$APP_DST"
chown -R root:wheel "$APP_DST"
chmod -R go-w "$APP_DST"
codesign --force --deep --sign - "$APP_DST" >/dev/null 2>&1 || true

echo "==> config"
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

echo "==> installing launch daemon"
cp "$ROOT/install/com.ayport.proxit.core.plist" "$PLIST"
chown root:wheel "$PLIST"
chmod 644 "$PLIST"
launchctl bootstrap system "$PLIST"
launchctl enable system/com.ayport.proxit.core 2>/dev/null || true
sleep 1

echo "==> status"
launchctl print system/com.ayport.proxit.core 2>/dev/null | grep -E "state =|pid =" | head -3 || true
ls -l /var/run/com.ayport.proxit.sock 2>/dev/null || echo "  (socket is still coming up)"

echo
echo "Proxit is installed. Open it from /Applications or Spotlight."
echo "It starts idle: add rules, then turn routing on."

exit 0
