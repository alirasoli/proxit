#!/bin/bash
set -euo pipefail
SOCK=/var/run/com.ayport.proxit.sock
SUPPORT="/Library/Application Support/Proxit"
PROXY="socks5://127.0.0.1:10808"
TMP=$(mktemp -d /tmp/proxit-e2e.XXXXXX)
BACKUP="$TMP/config.json"
FAILURES=0

rpc() {
    python3 - "$1" "$SOCK" <<'PY'
import json, socket, sys
request = json.loads(sys.argv[1])
sock = socket.socket(socket.AF_UNIX)
sock.settimeout(30)
sock.connect(sys.argv[2])
stream = sock.makefile("rwb")
stream.write((json.dumps(request) + "\n").encode())
stream.flush()
line = stream.readline().decode().strip()
print(line if line else '{"ok":false,"error":"no reply"}')
PY
}

check() {
    local label="$1" expected="$2" actual="$3"
    if [ "$expected" = "$actual" ]; then
        printf "  ok    %-42s %s\n" "$label" "$actual"
    else
        printf "  FAIL  %-42s expected %s, got %s\n" "$label" "$expected" "$actual"
        FAILURES=$((FAILURES + 1))
    fi
}

cleanup() {
    rpc '{"id":90,"method":"disable","grace_ms":0}' >/dev/null 2>&1 || true
    if [ -f "$BACKUP" ]; then
        python3 - "$BACKUP" "$SOCK" <<'PY' >/dev/null 2>&1 || true
import json, socket, sys
config = json.load(open(sys.argv[1]))
sock = socket.socket(socket.AF_UNIX)
sock.settimeout(10)
sock.connect(sys.argv[2])
stream = sock.makefile("rwb")
stream.write((json.dumps({"id": 91, "method": "set_config", "config": config}) + "\n").encode())
stream.flush()
stream.readline()
PY
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

if ! rpc '{"id":0,"method":"status"}' | grep -q '"ok":true'; then
    echo "proxit daemon is not responding on $SOCK" >&2
    exit 1
fi

PROXY_BODY=$(curl -sS -m 15 --socks5-hostname 127.0.0.1:10808 https://api.ipify.org || true)
DIRECT_BODY=$(curl -sS -m 15 https://api.ipify.org || true)
if [ -z "$PROXY_BODY" ]; then
    echo "the SOCKS5 proxy at 127.0.0.1:10808 is not reachable" >&2
    exit 1
fi

if [ -f "$SUPPORT/config.json" ]; then
    cp "$SUPPORT/config.json" "$BACKUP"
fi

echo "== configuring"
rpc '{"id":1,"method":"set_config","config":{
  "proxies":[{"name":"test","url":"socks5://127.0.0.1:10808"}],
  "rules":[
    {"id":"ipify","name":"ipify","enabled":true,"apps":[],"domains":["api.ipify.org"],"ports":["443"],"action":"test"},
    {"id":"block","name":"block","enabled":true,"apps":[],"domains":["blocked.test"],"ports":[],"action":"block"}
  ],
  "default":"direct","capture_system_dns":true,"log_to_disk":true}}' >/dev/null

echo "== enabling"
rpc '{"id":2,"method":"enable"}' >/dev/null
sleep 1

check "DNS pointed at Proxit" "127.0.0.1" "$(networksetup -getdnsservers Wi-Fi 2>/dev/null | head -1)"
check "fake route present" "yes" "$(netstat -rn -f inet | grep -q '^198.18.0/15' && echo yes || echo no)"
check "default route untouched" "en0" "$(route -n get default 2>/dev/null | awk '/interface:/{print $2}')"

FAKE=$(nslookup api.ipify.org 127.0.0.1 2>/dev/null | awk '/^Address: /{print $2}' | tail -1)
check "matched domain is fake-IP" "yes" "$(echo "$FAKE" | grep -q '^198\.18\.' && echo yes || echo no)"

MATCHED=$(curl -sS -m 20 https://api.ipify.org || true)
check "matched traffic uses the proxy" "$PROXY_BODY" "$MATCHED"

UNMATCHED=$(curl -sS -m 20 https://example.com -o /dev/null -w '%{http_code}' || true)
check "unmatched traffic still works" "200" "$UNMATCHED"

BLOCKED=$(curl -sS -m 8 https://blocked.test -o /dev/null -w '%{http_code}' 2>/dev/null || true)
check "block rule refuses the connection" "000" "$BLOCKED"

CHECK_PROXY=$(rpc '{"id":3,"method":"check","domain":"api.ipify.org","port":443}')
check "rule tester picks the proxy rule" "test" "$(echo "$CHECK_PROXY" | python3 -c 'import json,sys;print(json.load(sys.stdin)["data"]["action"])')"
CHECK_DIRECT=$(rpc '{"id":4,"method":"check","domain":"example.com","port":443}')
check "rule tester falls through to direct" "direct" "$(echo "$CHECK_DIRECT" | python3 -c 'import json,sys;print(json.load(sys.stdin)["data"]["action"])')"

PROBE=$(rpc '{"id":5,"method":"test_proxy","name":"test"}')
check "SOCKS5 probe" "True" "$(echo "$PROBE" | python3 -c 'import json,sys;print(json.load(sys.stdin)["data"]["ok"])')"

HISTORY=$(rpc '{"id":6,"method":"history","limit":20}')
check "flow log recorded the proxy rule" "1" "$(echo "$HISTORY" | python3 -c 'import json,sys;print(sum(1 for f in json.load(sys.stdin)["data"] if f.get("rule")=="ipify"))')"
check "flow log recorded the block" "1" "$(echo "$HISTORY" | python3 -c 'import json,sys;print(sum(1 for f in json.load(sys.stdin)["data"] if f.get("action")=="block"))')"

echo "== disabling"
rpc '{"id":7,"method":"disable","grace_ms":0}' >/dev/null
sleep 1
check "fake routes removed" "no" "$(netstat -rn -f inet | grep -q '^198.18.0/15' && echo yes || echo no)"
check "internet is direct again" "200" "$(curl -sS -m 15 https://example.com -o /dev/null -w '%{http_code}' || true)"

if [ "$FAILURES" -ne 0 ]; then
    echo
    echo "$FAILURES check(s) failed"
    exit 1
fi
echo
echo "all checks passed"
