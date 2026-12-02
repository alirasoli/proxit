# Installing Proxit

Proxit is a menu-bar app plus a small root daemon. The daemon creates the
tunnel, runs the DNS gatekeeper and relays captured TCP through SOCKS5. The UI
talks to it over a local Unix socket and never needs root itself.

## Requirements

- macOS 14 (Sonoma) or newer. The release package is built for Apple silicon;
  Intel Macs can build from source (see the end of this guide).
- An administrator password for the one-time daemon install.
- A SOCKS5 proxy, local or remote. The default config points at
  `socks5://127.0.0.1:10808`.

## Install from a release (recommended)

1. Download `Proxit-<version>.pkg` and `SHA256SUMS` from
   [Releases](https://github.com/alirasoli/proxit/releases/latest).
2. Verify the download:

   ```bash
   shasum -a 256 -c SHA256SUMS
   ```

3. Open the package. The build is ad-hoc signed and not notarized, so
   right-click the `.pkg` and choose **Open**, or approve it in
   **System Settings → Privacy & Security → Open Anyway**. From a terminal:

   ```bash
   sudo installer -pkg Proxit-<version>.pkg -target /
   ```

4. The package installs:
   - `/Applications/Proxit.app`
   - `/Library/LaunchDaemons/com.ayport.proxit.core.plist`
   - `/Library/Application Support/Proxit/config.json` (only if it does not
     already exist)

   It starts the daemon idle.
5. Open **Proxit** from Applications. It appears in the Dock, Cmd+Tab and the
   menu bar.

## Manual install from the zip

1. Unzip and move `Proxit.app` to `/Applications`.
2. Install the daemon:

   ```bash
   sudo /Applications/Proxit.app/Contents/Resources/install-daemon.sh
   ```

3. Open Proxit.

If macOS refuses the app, remove the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/Proxit.app
```

## First run

1. **Proxies** — add your SOCKS5 URL (`socks5://host:port` or
   `socks5://user:pass@host:port`) and press **Test**.
2. **Rules** — add rules. Applications, domains and ports are ANDed; empty
   fields mean “any”; the first enabled match wins.
3. **Apps** — find a running app, copy its bundle ID, or add it to a rule in
   one click.
4. Turn routing on from **Overview**, the switch, or the menu-bar shield. The
   shield is filled while routing is on and slashed while it is off.

Nothing is captured until you turn routing on.

## Files and service

| Path | Purpose |
| --- | --- |
| `/Applications/Proxit.app` | App and daemon binaries |
| `/Library/LaunchDaemons/com.ayport.proxit.core.plist` | Root LaunchDaemon |
| `/Library/Application Support/Proxit/config.json` | Proxies and rules |
| `/var/log/proxit.log` | Daemon log |
| `/var/run/com.ayport.proxit.sock` | Local control socket |

The daemon label is `com.ayport.proxit.core`. It is kept alive by launchd and
starts idle.

## Updating

Run the newer `.pkg` (or replace the app and run `install-daemon.sh` again).
The installer replaces the binaries and restarts the daemon but does not
overwrite an existing config.

## Uninstall

```bash
sudo /Applications/Proxit.app/Contents/Resources/uninstall.sh
```

If the app is damaged or already removed:

```bash
sudo launchctl bootout system /Library/LaunchDaemons/com.ayport.proxit.core.plist
sudo rm -rf /Applications/Proxit.app \
  "/Library/Application Support/Proxit" \
  /Library/LaunchDaemons/com.ayport.proxit.core.plist \
  /var/log/proxit.log /var/run/com.ayport.proxit.sock
sudo dscacheutil -flushcache
```

## Troubleshooting

- **“Proxit daemon is not running”** — check the service and log:

  ```bash
  launchctl print system/com.ayport.proxit.core
  sudo tail -50 /var/log/proxit.log
  ```

  Re-run `install-daemon.sh` if the plist or binary is missing.

- **Gatekeeper blocks the app or package** — right-click and choose **Open**;
  for the app, `xattr -dr com.apple.quarantine /Applications/Proxit.app`.

- **Proxy test fails** — confirm the server is listening
  (`nc -z 127.0.0.1 10808`), the URL starts with `socks5://`, and Proxifier or
  another transparent Network Extension is quit while testing.

- **A rule does not match** — every filled field must match. Domain rules
  depend on DNS capture: check the System card says “DNS capture active”.
  DNS-over-HTTPS, hardcoded resolvers and IP literals bypass capture. App +
  domain rules additionally need Proxit to see the app's DNS query; use a
  domain-only rule for apps that use the macOS system resolver.

- **Turning routing off** — DNS is restored immediately and a 60 second direct
  drain keeps cached fake-IP answers working; the tunnel and routes are removed
  after the drain.

- **VPN** — a VPN that owns the default route is refused. A VPN that enforces
  its own DNS can bypass domain rules; turn routing off and on after connecting
  the VPN to re-apply capture.

- **Proxifier / any Network Extension transparent proxy** — quit it while using
  Proxit; it intercepts the daemon's own sockets.

## Build from source

```bash
cargo test
./install/build-app.sh
sudo ./install/install.sh
```

`install/build-release.sh` builds the app, the `.pkg`, the `.zip` and
`SHA256SUMS`. Pushing a `v*` tag runs `.github/workflows/release.yml`, which
publishes those assets to a GitHub Release.
