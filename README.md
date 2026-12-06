# Proxit

[![Proudly Vibe Coded - Neon Flame](https://vibecoded.fyi/badges/flat/main/proudly-vibe-coded-neon-flame.svg)](https://vibecoded.fyi/)
[![Coded with Claude Code](https://vibecoded.fyi/badges/flat/agents/claude-code.svg)](https://vibecoded.fyi/)
[![Built with DeepSeek](https://vibecoded.fyi/badges/flat/llms/deepseek.svg)](https://vibecoded.fyi/)

Per-app and per-domain routing through a SOCKS5 proxy on macOS, with a menu-bar
app and a small root daemon. Matched traffic is relayed through your proxy;
everything else stays on the normal network path.

Built without a Developer account: no Network Extension, no entitlements, no
notarization. Rust data plane, SwiftUI interface.

## Download

[![Latest release](https://img.shields.io/github/v/release/alirasoli/proxit)](https://github.com/alirasoli/proxit/releases/latest)

Download the `.pkg` from the latest release and follow [INSTALL.md](INSTALL.md).
The package installs the app in `/Applications` and registers the root daemon.
The build is ad-hoc signed and not notarized; the guide covers Gatekeeper.
Release binaries are built for Apple silicon; Intel Macs can build from source
with the commands below.

<p align="center">
  <img src="docs/overview.png" width="880" alt="Proxit overview">
</p>
<p align="center">
  <img src="docs/rules.png" width="430" alt="Rules editor">
  <img src="docs/apps.png" width="430" alt="Apps tab">
</p>

## How it works

```text
 app asks DNS for a name
        │
        ▼
 127.0.0.1:53 (Proxit DNS gatekeeper)
        │
        ├── name or app matches a rule
        │       └── answer with a fake IP from 198.18.2.1–198.19.255.255
        │           or fd00:64::100–fd00:64::ffff
        │
        └── no match
                └── forward to the real resolver and return the real answer

 only 198.18.0.0/15 and fd00:64::/32 are routed into a utun.
 The tunnel terminates TCP, identifies the app, applies the rules again,
 resolves the real address and connects through SOCKS5 (or directly for an
 explicit `direct` rule, or aborts for `block`).
```

Key properties:

- The real default route is never touched. Only the fake-IP ranges point at the
  tunnel, so unmatched traffic cannot be captured or broken by Proxit.
- While routing is on, the active network service's DNS is set to
  `127.0.0.1`. The original servers are saved and restored on disable, on a
  clean exit, and by a janitor (plus startup recovery) after a crash.
- The daemon resolves captured names against the upstream resolver itself and
  sends an IP address to SOCKS5. The proxy never sees a fake address, so it
  cannot loop back into the tunnel.
- The proxy process is excluded from DNS capture; a local proxy on
  `127.0.0.1:10808` works out of the box.
- QUIC/UDP to fake addresses is dropped, so apps fall back to TCP.

## Requirements

- macOS 14 or newer (the release package is Apple silicon).
- Rust toolchain and the Swift toolchain (Command Line Tools is enough; the UI
  is SwiftUI, so no Xcode is required).
- Root for the daemon (the installer sets up a LaunchDaemon).

## Build and install

```bash
cargo test
./install/build-app.sh          # dist/Proxit.app
sudo ./install/install.sh       # /Applications + com.ayport.proxit.core
open /Applications/Proxit.app
```

For release assets (`.pkg`, `.zip`, `SHA256SUMS`):

```bash
PROXIT_VERSION=1.0.0 ./install/build-release.sh
```

The installer removes a previous Proxit installation first. To remove
everything:

```bash
sudo ./install/uninstall.sh
```

## Releases

Tagging `v*` runs `.github/workflows/release.yml` on a macOS runner. It builds
the app, creates `Proxit-<version>.pkg`, a zip of the app and `SHA256SUMS`, and
publishes them to a GitHub Release. The `.pkg` installs the app and the root
LaunchDaemon; the zip is for a manual install.

## Using it

1. **Proxies** — add `socks5://127.0.0.1:10808` (or `user:pass@host:port`).
   `Test` performs a real SOCKS5 handshake and a TCP CONNECT.
2. **Rules** — checked top to bottom, first match wins. A rule can constrain:
   - **Apps**: bundle id (`notion.id`, which also covers helpers), process name
     (`curl`), app name, or executable path (`/Applications/Docker.app/*`).
   - **Domains**: `google.com`, `*.docker.io`.
   - **Ports**: `443`, `8000-8100`.
   - **Action**: a proxy, `direct`, or `block`.
3. Turn routing on from **Overview**, the menu-bar shield, or the switch.
   Rule fields are **ANDed**: a connection must match every field you fill in.
   Empty fields mean “any”, and a rule with every field empty is ignored.

The shipped config proxies nothing until you add rules. `direct` means "do not
capture"; it is useful as an early rule that keeps a domain or app out of a
later, broader rule.

While routing is on, saving a rule re-applies DNS capture and flushes the system
cache, so the next connection uses the new rule. Turning routing off restores
DNS immediately and keeps a short **direct drain** (60 seconds) so browsers that
cached a fake answer can keep loading; after the drain the tunnel and routes are
removed.

## Why not a Network Extension?

Proxifier for Mac v3 is built on `NETransparentProxyProvider`: macOS hands it
every flow before routing, it declines the flows it wants to leave direct, and
the system supplies the signing identity of the requesting app. Building that
requires an Apple Developer entitlement. Proxit deliberately works without one:
it captures names with a DNS gatekeeper, routes only the fake-IP ranges, and
relays matched TCP through a small userspace stack. That keeps unmatched traffic
untouched, but it also means app rules depend on DNS attribution and that
captured direct traffic is relayed rather than declined. The trade-offs are
listed above.

## Interface

- **Overview** — on/off switch, tunnel and DNS status, byte counters, live flow
  count, top apps, and a short explanation of the routing model.
- **Rules** — searchable list and editor with token fields for apps, domains
  and ports, reorder buttons, and a rule tester that answers without opening a
  connection.
- **Apps** — running applications with their bundle IDs, process names and
  executable paths. Copy an ID, add an app to the selected rule, or create a new
  rule in one click. System agents are hidden by default.
- **Proxies** — credentials-aware SOCKS5 URLs and a live latency test.
- **Activity** — every captured flow with app, target, rule, action, bytes,
  duration and errors; search, filters, pause and clear.
- Menu bar: a filled shield while routing is on, a slashed shield while it is
  off; turn routing on/off, open the window, jump to Rules or Activity, quit.
- Proxit is a regular app: it appears in the Dock and Cmd+Tab, its window joins
  all Spaces, and it stays open when another app is focused.

The window uses adaptive light/dark colors, glass materials, custom focus
rings, token inputs and a quiet data-dense activity table.

## Layout

```
core/            root daemon (utun, smoltcp, DNS gatekeeper, SOCKS5 client)
app/             SwiftUI menu-bar app
install/         build, install, uninstall, icon
tests/e2e.sh     end-to-end check against the installed daemon
```

## Limitations

- **DNS capture is required.** Apps that resolve through the system resolver
  are captured (Safari, `curl`, most native apps) because the system DNS points
  at Proxit. Apps that use DNS-over-HTTPS or hardcoded resolvers bypass capture.
- **App rules need a query Proxit can attribute.** When an app resolves through
  the system resolver, the query comes from `mDNSResponder`, so the *domain*
  rules still work but the *app* is unknown. Apps with their own resolver
  (Chromium/Electron, Go binaries) expose their identity and app rules work.
- **UDP is not proxied.** QUIC is dropped so apps retry over TCP.
- **DNS attribution.** A rule that combines an app with other fields only
  matches when Proxit can identify the app at DNS time. Chromium, Electron, Go
  and other apps with their own resolver expose that identity; apps that use the
  macOS system resolver only expose the domain. Use a domain-only rule for
  those. (Proxifier does not have this limitation because its Network Extension
  gives it the app identity before DNS.)
- **Network changes.** The DNS override is applied to the active network
  service, and a watchdog re-applies it if the system switches resolvers. A VPN
  that enforces its own scoped DNS can still bypass domain rules; re-enable after
  connecting such a VPN if rules stop matching.
- **One daemon at a time.** A VPN that owns the default route is refused rather
  than fought.
- **Proxifier or any transparent network extension** can intercept the daemon's
  own sockets. Quit it while using Proxit.
- No TLS interception; domains come from DNS.

## Recovery

```bash
sudo /Applications/Proxit.app/Contents/MacOS/proxit-core --cleanup
sudo ./install/uninstall.sh
```

`--cleanup` removes the fake routes, restores captured DNS, and clears stale
state.
