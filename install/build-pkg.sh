#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${PROXIT_VERSION:-1.0.0}"
APP=dist/Proxit.app
OUT="dist/Proxit-${VERSION}.pkg"

if [ ! -d "$APP" ]; then
    echo "dist/Proxit.app is missing; run install/build-app.sh first" >&2
    exit 1
fi

STAGE=$(mktemp -d)
SCRIPTS=$(mktemp -d)
cleanup() { rm -rf "$STAGE" "$SCRIPTS"; }
trap cleanup EXIT

mkdir -p "$STAGE/Applications" "$STAGE/Library/LaunchDaemons"
cp -R "$APP" "$STAGE/Applications/Proxit.app"
cp install/com.ayport.proxit.core.plist "$STAGE/Library/LaunchDaemons/"

xattr -cr "$STAGE/Applications/Proxit.app" 2>/dev/null || true
dot_clean -m "$STAGE" 2>/dev/null || true

cat > "$SCRIPTS/postinstall" <<'POSTINSTALL'
#!/bin/bash
set -e
SUPPORT="/Library/Application Support/Proxit"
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

PLIST=/Library/LaunchDaemons/com.ayport.proxit.core.plist
chown root:wheel "$PLIST"
chmod 644 "$PLIST"
launchctl bootout system "$PLIST" 2>/dev/null || true
pkill -9 -f "proxit-core --socket" 2>/dev/null || true
sleep 0.5
launchctl bootstrap system "$PLIST"
exit 0
POSTINSTALL
chmod +x "$SCRIPTS/postinstall"

pkgbuild \
    --root "$STAGE" \
    --scripts "$SCRIPTS" \
    --identifier com.ayport.proxit \
    --version "$VERSION" \
    --install-location / \
    --ownership recommended \
    "$OUT"

echo "==> built $OUT"
