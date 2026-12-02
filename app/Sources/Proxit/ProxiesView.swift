import SwiftUI

struct ProxiesView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PanelHeader("Proxies", subtitle: "SOCKS5 servers that proxied traffic flows through") {
                    Button {
                        model.addProxy()
                    } label: {
                        Label("Add proxy", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }

                if model.config.proxies.isEmpty {
                    GlassCard {
                        EmptyStateView(
                            symbol: "network",
                            title: "No proxies yet",
                            message: "Add a SOCKS5 server. A local xray or v2ray listener on 127.0.0.1:10808 is a good start.",
                            actionTitle: "Add a proxy",
                            action: { model.addProxy() }
                        )
                    }
                } else {
                    VStack(spacing: 12) {
                        ForEach(Array(model.config.proxies.enumerated()), id: \.offset) { index, proxy in
                            proxyCard(proxy, index: index)
                        }
                    }
                }

                defaultCard
                tipsCard
            }
            .padding(26)
            .padding(.top, 4)
        }
        .scrollIndicators(.never)
        .scrollContentBackground(.hidden)
    }

    private func proxyCard(_ proxy: ProxyConfig, index: Int) -> some View {
        GlassCard(padding: 16) {
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 12) {
                    IconTile(symbol: "network", tint: Theme.accent, size: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(proxy.name.isEmpty ? "SOCKS5 proxy" : proxy.name)
                                .font(.system(size: 14, weight: .semibold))
                            Pill(text: "SOCKS5", color: Theme.cyan)
                            if let result = model.probeResults[proxy.name] {
                                if result.ok {
                                    Pill(text: "\(result.latencyMs) ms", color: Theme.green, icon: "bolt.fill")
                                } else {
                                    Pill(text: "Failed", color: Theme.red, icon: "xmark")
                                }
                            }
                        }
                        Text(proxy.url)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if model.testingProxy == proxy.name {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Test") { model.testProxy(proxy.name) }
                            .buttonStyle(GhostButtonStyle(tint: Theme.accent))
                    }
                    QuietIconButton(symbol: "trash", help: "Delete proxy") {
                        model.deleteProxy(proxy.name)
                    }
                }

                HStack(alignment: .top, spacing: 12) {
                    LabeledField(label: "Name", hint: nil, text: nameBinding(index), placeholder: "xray", icon: "tag")
                        .frame(width: 190)
                    LabeledField(label: "SOCKS5 URL", hint: "user:pass@ is supported", text: urlBinding(index), placeholder: "socks5://127.0.0.1:10808", mono: true, icon: "link")
                }

                if let result = model.probeResults[proxy.name], !result.detail.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(result.ok ? Theme.green : Theme.red)
                        Text(result.detail)
                            .font(.system(size: 10))
                            .foregroundStyle(result.ok ? Color.secondary : Theme.red)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private var defaultCard: some View {
        GlassCard {
            HStack(spacing: 16) {
                IconTile(symbol: "arrow.triangle.branch", tint: Theme.cyan, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Unmatched traffic")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("What happens when no rule matches. Direct is the safe default — nothing is captured.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                MenuField(
                    icon: "arrow.triangle.branch",
                    options: defaultOptions(),
                    value: Binding(
                        get: { model.config.defaultAction },
                        set: { value in
                            model.config.defaultAction = value
                            model.saveConfig(immediate: true)
                        }
                    ),
                    height: 34
                )
                .frame(width: 170)
            }
        }
    }

    private var tipsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.orange)
                    Text("Good to know")
                        .font(.system(size: 12, weight: .semibold))
                }
                tip("Proxit never resolves captured names through the proxy. It sends the real IP, so the proxy cannot loop back through the tunnel.")
                tip("Test performs a real SOCKS5 handshake and a TCP CONNECT to 1.1.1.1:443.")
                tip("A local proxy on 127.0.0.1 is automatically excluded from DNS capture.")
            }
        }
    }

    private func defaultOptions() -> [(label: String, value: String)] {
        var options: [(label: String, value: String)] = [("Direct", "direct"), ("Block", "block")]
        options += model.config.proxies.map { (label: $0.name, value: $0.name) }
        return options
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Circle().fill(Theme.accent.opacity(0.6)).frame(width: 4, height: 4).padding(.top, 6)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func nameBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { model.config.proxies.indices.contains(index) ? model.config.proxies[index].name : "" },
            set: { value in
                guard model.config.proxies.indices.contains(index) else { return }
                let old = model.config.proxies[index].name
                guard old != value else { return }
                model.config.proxies[index].name = value
                for ruleIndex in model.config.rules.indices where model.config.rules[ruleIndex].action == old {
                    model.config.rules[ruleIndex].action = value
                }
                if model.config.defaultAction == old {
                    model.config.defaultAction = value
                }
                model.saveConfig()
            }
        )
    }

    private func urlBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { model.config.proxies.indices.contains(index) ? model.config.proxies[index].url : "" },
            set: { value in
                guard model.config.proxies.indices.contains(index) else { return }
                model.config.proxies[index].url = value
                model.saveConfig()
            }
        )
    }
}
