import SwiftUI

struct OverviewView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PanelHeader("Overview", subtitle: "Everything Proxit is doing, at a glance") {
                    HStack(spacing: 8) {
                        Pill(
                            text: model.snapshot.enabled ? "Protected" : "Off",
                            color: model.snapshot.enabled ? Theme.green : Color.secondary,
                            filled: model.snapshot.enabled,
                            icon: model.snapshot.enabled ? "checkmark.shield.fill" : "shield.slash"
                        )
                        if model.busy {
                            ProgressView().controlSize(.small)
                        }
                    }
                }

                if let error = model.snapshot.error, !error.isEmpty {
                    errorBanner(error)
                }

                hero

                HStack(spacing: 12) {
                    StatTile(title: "Proxied", value: "\(model.stats.proxied)", symbol: "arrow.triangle.swap", tint: Theme.accent)
                    StatTile(title: "Direct", value: "\(model.stats.direct)", symbol: "arrow.up.right", tint: Theme.cyan)
                    StatTile(title: "Blocked", value: "\(model.stats.blocked)", symbol: "hand.raised.fill", tint: Theme.red)
                    StatTile(title: "Live flows", value: "\(model.snapshot.activeFlows)", symbol: "bolt.horizontal.fill", tint: Theme.orange)
                }

                HStack(alignment: .top, spacing: 12) {
                    trafficCard
                    systemCard
                }

                howItWorks
            }
            .padding(26)
            .padding(.top, 4)
        }
        .scrollIndicators(.never)
        .scrollContentBackground(.hidden)
    }

    private var hero: some View {
        GlassCard(padding: 22) {
            HStack(spacing: 22) {
                statusOrb

                VStack(alignment: .leading, spacing: 7) {
                    Text(model.snapshot.enabled ? "Protection is on" : "Proxit is standing by")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text(
                        model.snapshot.enabled
                            ? "Matched traffic is flowing through your SOCKS5 proxy. Everything else stays on your normal route."
                            : "Turn it on to route the apps and domains you choose. Nothing is captured until you do."
                    )
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 470, alignment: .leading)

                    HStack(spacing: 7) {
                        if let utun = model.snapshot.utun {
                            Pill(text: utun, color: Theme.accent, icon: "cable.connector")
                        }
                        if let iface = model.snapshot.physicalIface {
                            Pill(text: iface, color: Theme.cyan, icon: "wifi")
                        }
                        if model.snapshot.enabled {
                            Pill(text: formatUptime(model.snapshot.uptimeS), color: .secondary, icon: "clock")
                        }
                        if model.snapshot.dnsCapture {
                            Pill(text: "DNS capture", color: Theme.green, icon: "globe")
                        }
                    }
                    .padding(.top, 3)
                }

                Spacer(minLength: 18)

                VStack(spacing: 12) {
                    ToggleSwitch(isOn: model.snapshot.enabled, scale: 1.12) { value in
                        model.setEnabled(value)
                    }
                    .disabled(model.busy)
                    .opacity(model.busy ? 0.6 : 1)

                    Button(model.snapshot.enabled ? "Turn off" : "Turn on") {
                        model.setEnabled(!model.snapshot.enabled)
                    }
                    .buttonStyle(PrimaryButtonStyle(tint: model.snapshot.enabled ? Theme.red : Theme.accent))
                    .disabled(model.busy)
                }
                .frame(width: 112)
            }
        }
    }

    private var statusOrb: some View {
        ZStack {
            Circle()
                .fill(Theme.accent.opacity(model.snapshot.enabled ? 0.18 : 0.07))
                .frame(width: 96, height: 96)
            Circle()
                .fill(Theme.accent.opacity(model.snapshot.enabled ? 0.22 : 0.08))
                .frame(width: 76, height: 76)
            Circle()
                .fill(model.snapshot.enabled ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.faintFill))
                .frame(width: 58, height: 58)
                .shadow(color: model.snapshot.enabled ? Theme.accent.opacity(0.6) : .clear, radius: 16, y: 5)
            Image(systemName: model.snapshot.enabled ? "shield.lefthalf.filled" : "shield.slash")
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(model.snapshot.enabled ? Color.white : Color.secondary)
        }
        .frame(width: 96, height: 96)
    }

    private var trafficCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                cardTitle("Traffic", symbol: "chart.bar.fill", tint: Theme.cyan)

                HStack(alignment: .bottom, spacing: 10) {
                    Text(formatBytes(model.stats.bytesDown))
                        .font(.system(size: 27, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("down")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 5)
                    Spacer()
                    Text("\(formatBytes(model.stats.bytesUp)) up")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .padding(.bottom, 5)
                }

                VStack(spacing: 7) {
                    bar(fraction: ratio(model.stats.bytesDown), color: Theme.cyan)
                    bar(fraction: ratio(model.stats.bytesUp), color: Theme.accentSoft)
                }

                DividerLine().padding(.vertical, 2)

                HStack {
                    Text("Top apps")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(model.stats.totalFlows) connections")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }

                VStack(spacing: 8) {
                    if model.stats.topApps.isEmpty {
                        Text("No traffic yet. Turn routing on and use a matched app.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(Array(model.stats.topApps.prefix(4)), id: \.name) { entry in
                            HStack(spacing: 9) {
                                Text(entry.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                    .frame(width: 120, alignment: .leading)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Theme.faintFill)
                                        Capsule()
                                            .fill(Theme.accent.opacity(0.55))
                                            .frame(width: max(4, geo.size.width * appFraction(entry.count)))
                                    }
                                }
                                .frame(height: 6)
                                Text("\(entry.count)")
                                    .font(.system(size: 10, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 28, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var systemCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                cardTitle("System", symbol: "gearshape.fill", tint: Theme.accent)

                infoRow("DNS capture", value: model.snapshot.dnsCapture ? "Active" : "Idle", color: model.snapshot.dnsCapture ? Theme.green : .secondary)
                infoRow("Rules", value: "\(model.config.rules.filter(\.enabled).count) enabled", color: .primary)
                infoRow("Proxies", value: "\(model.config.proxies.count)", color: .primary)
                infoRow("Tunnel", value: model.snapshot.utun ?? "—", color: .primary)

                DividerLine().padding(.vertical, 1)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Config")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(model.snapshot.configPath)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.green)
                    Text("Only the fake-IP ranges are routed. Your default route is never touched.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(width: 330)
    }

    private var howItWorks: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                cardTitle("How it works", symbol: "sparkles", tint: Theme.accent)
                HStack(alignment: .top, spacing: 14) {
                    step(number: "1", symbol: "globe", title: "DNS gatekeeper", text: "A query that matches a rule gets a fake address. Everything else gets a real answer.")
                    step(number: "2", symbol: "point.3.connected.trianglepath.dotted", title: "Fake-IP routing", text: "Only 198.18.0.0/15 and fd00:64::/32 point at the tunnel. The default route stays untouched.")
                    step(number: "3", symbol: "arrow.triangle.swap", title: "SOCKS5 relay", text: "Proxit resolves the real address and hands it to your proxy. Direct traffic is never re-dialed.")
                }
            }
        }
    }

    private func step(number: String, symbol: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.14)).frame(width: 24, height: 24)
                Text(number)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Theme.accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(text)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.orange)
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.orange.opacity(0.3), lineWidth: 1))
    }

    private func cardTitle(_ title: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
            Spacer()
        }
    }

    private func infoRow(_ label: String, value: String, color: Color) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func bar(fraction: Double, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.faintFill)
                Capsule().fill(color).frame(width: max(4, geo.size.width * fraction))
            }
        }
        .frame(height: 7)
    }

    private func ratio(_ value: UInt64) -> Double {
        let max = max(model.stats.bytesDown, model.stats.bytesUp, 1)
        return Double(value) / Double(max)
    }

    private func appFraction(_ count: UInt64) -> Double {
        let peak = model.stats.topApps.map(\.count).max() ?? 1
        return Double(count) / Double(Swift.max(peak, 1))
    }
}
