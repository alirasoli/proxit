#!/bin/bash
set -uo pipefail
PLIST=/Library/LaunchDaemons/com.ayport.proxit.core.plist
SUPPORT="/Library/Application Support/Proxit"

if [ "$(id -u)" -ne 0 ]; then
    echo "uninstall.sh must run as root (use: sudo $0)" >&2
    exit 1
fi

launchctl bootout system "$PLIST" 2>/dev/null || true
pkill -9 -f "/Applications/Proxit.app/Contents/MacOS/Proxit" 2>/dev/null || true
if [ -x /Applications/Proxit.app/Contents/MacOS/proxit-core ]; then
    /Applications/Proxit.app/Contents/MacOS/proxit-core --cleanup >/dev/null 2>&1 || true
fi
pkill -9 -f "proxit-core" 2>/dev/null || true
sleep 0.5

rm -f "$PLIST"
rm -rf /Applications/Proxit.app
rm -rf "$SUPPORT"
rm -f /var/log/proxit.log /var/run/com.ayport.proxit.sock
dscacheutil -flushcache 2>/dev/null || true
killall -HUP mDNSResponder 2>/dev/null || true

echo "Proxit removed. Routes are gone and system DNS has been restored."
