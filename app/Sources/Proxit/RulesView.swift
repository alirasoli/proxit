import SwiftUI

struct RulesView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelHeader("Rules", subtitle: "Checked top to bottom. The first match decides.") {
                Button {
                    model.addRule()
                } label: {
                    Label("New rule", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle())
            }

            HStack(alignment: .top, spacing: 16) {
                ruleList
                    .frame(width: 304)
                VStack(spacing: 12) {
                    ScrollView {
                        VStack(spacing: 16) {
                            editor
                            tester
                        }
                        .padding(.bottom, 4)
                    }
                    .scrollIndicators(.never)
        .scrollContentBackground(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if let rule = model.selectedRule() {
                        HStack(spacing: 10) {
                            Text("An empty field means “any”. A rule with every field empty is ignored.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                            Spacer(minLength: 8)
                            Button("Delete") {
                                model.deleteRule(rule.id)
                            }
                            .buttonStyle(GhostButtonStyle(destructive: true))
                            Button("Save") {
                                model.saveConfig(immediate: true)
                                model.showToast("Rule saved")
                            }
                            .buttonStyle(PrimaryButtonStyle())
                        }
                        .padding(.horizontal, 2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(26)
        .padding(.top, 4)
    }

    private var ruleList: some View {
        GlassCard(padding: 12) {
            VStack(spacing: 10) {
                ProxitField(text: $model.ruleSearch, placeholder: "Search rules", icon: "magnifyingglass", height: 32)

                if model.config.rules.isEmpty {
                    EmptyStateView(
                        symbol: "list.bullet.indent",
                        title: "No rules yet",
                        message: "Add a rule to choose which apps or domains use your proxy.",
                        actionTitle: "Add a rule",
                        action: { model.addRule() }
                    )
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(Array(model.filteredRules.enumerated()), id: \.element.id) { _, rule in
                                ruleRow(rule)
                            }
                        }
                    }
                    .scrollIndicators(.never)
        .scrollContentBackground(.hidden)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func ruleRow(_ rule: Rule) -> some View {
        let selected = rule.id == model.selectedRuleId
        return Button {
            model.selectedRuleId = rule.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(rule.enabled ? Theme.green : Color.secondary.opacity(0.5))
                        .frame(width: 6, height: 6)
                    Text(rule.name.isEmpty ? rule.id : rule.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Pill(text: Theme.actionLabel(rule.action), color: Theme.actionColor(rule.action))
                }
                Text(summary(rule))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Theme.accent.opacity(0.14) : Theme.faintFill.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Theme.accent.opacity(0.45) : Theme.stroke, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func summary(_ rule: Rule) -> String {
        if rule.apps.isEmpty && rule.domains.isEmpty && rule.ports.isEmpty {
            return "Empty rule — add a match criterion"
        }
        var parts: [String] = []
        if !rule.apps.isEmpty { parts.append("app: " + rule.apps.prefix(2).joined(separator: ", ")) }
        if !rule.domains.isEmpty { parts.append("domain: " + rule.domains.prefix(2).joined(separator: ", ")) }
        if !rule.ports.isEmpty { parts.append("port: " + rule.ports.joined(separator: ", ")) }
        return parts.joined(separator: "  ·  ")
    }

    private func matchSummary(_ rule: Rule) -> String {
        "\(summarise(rule.apps, "app"))   AND   \(summarise(rule.domains, "domain"))   AND   \(summarise(rule.ports, "port"))"
    }

    private func summarise(_ values: [String], _ label: String) -> String {
        if values.isEmpty { return "any \(label)" }
        let shown = values.prefix(4).joined(separator: ", ")
        let extra = values.count > 4 ? " … +\(values.count - 4) more" : ""
        return "\(label): \(shown)\(extra)"
    }

    @ViewBuilder
    private var editor: some View {
        GlassCard(padding: 20) {
            if let rule = model.selectedRule(), let index = model.selectedRuleIndex() {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        IconTile(symbol: "line.3.horizontal.decrease", tint: Theme.accent, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name.isEmpty ? "Untitled rule" : rule.name)
                                .font(.system(size: 15, weight: .semibold))
                            Text("Rule #\(index + 1) of \(model.config.rules.count)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            QuietIconButton(symbol: "chevron.up", help: "Move up") {
                                model.moveRule(rule.id, by: -1)
                            }
                            QuietIconButton(symbol: "chevron.down", help: "Move down") {
                                model.moveRule(rule.id, by: 1)
                            }
                        }
                        ToggleSwitch(isOn: rule.enabled, scale: 0.78) { value in
                            model.toggleRule(rule.id, enabled: value)
                        }
                    }

                    DividerLine()

                    HStack(alignment: .top, spacing: 14) {
                        LabeledField(
                            label: "Name",
                            hint: nil,
                            text: textBinding(\.name),
                            placeholder: "e.g. Work apps",
                            icon: "textformat"
                        )
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text("Action")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            MenuField(icon: "arrow.triangle.branch", options: actionOptions(), value: actionBinding())
                        }
                        .frame(width: 205)
                    }

                    TokenEditor(
                        label: "Apps",
                        hint: "bundle id, process name or path — ANDed with the other fields",
                        tokens: tokenBinding(\.apps),
                        placeholder: "Type an app and press Return — notion.id, com.brave.Browser",
                        icon: "app.badge"
                    )

                    TokenEditor(
                        label: "Domains",
                        hint: "*.example.com also matches the bare domain",
                        tokens: tokenBinding(\.domains),
                        placeholder: "Type a domain and press Return — *.docker.io",
                        icon: "globe"
                    )

                    HStack(alignment: .top, spacing: 14) {
                        TokenEditor(
                            label: "Ports",
                            hint: "empty means every port",
                            tokens: tokenBinding(\.ports),
                            placeholder: "443 or 8000-8100",
                            icon: "number",
                            mono: true
                        )
                        .frame(width: 280)
                        Spacer()
                    }

                    matchCard(rule)

                }
                .id(rule.id)
            } else {
                EmptyStateView(
                    symbol: "hand.point.up.left",
                    title: "Pick a rule",
                    message: "Select a rule on the left to edit it, or create a new one.",
                    actionTitle: model.config.rules.isEmpty ? "New rule" : nil,
                    action: model.config.rules.isEmpty ? { model.addRule() } : nil
                )
            }
        }
    }

    private func matchCard(_ rule: Rule) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.accent)
                Text("A connection matches when all of these are true")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(matchSummary(rule))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if !rule.apps.isEmpty && !rule.domains.isEmpty {
                Text("This rule also requires the app. For apps that use the macOS resolver (Safari, curl), Proxit cannot identify the app at DNS time — use a domain-only rule for those.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !rule.apps.isEmpty {
                Text("App-only rules work when Proxit can attribute the app's DNS query (Chromium, Electron, Go, CLI tools). Otherwise add a domain too.")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Theme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.accent.opacity(0.18), lineWidth: 1))
    }

    private var tester: some View {
        GlassCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "testtube.2")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.cyan)
                    Text("Rule tester")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text("Answers without opening a connection")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                HStack(alignment: .top, spacing: 10) {
                    LabeledField(label: "App", hint: nil, text: $model.testerApp, placeholder: "com.brave.Browser", icon: "app.badge")
                    LabeledField(label: "Domain", hint: nil, text: $model.testerDomain, placeholder: "registry-1.docker.io", icon: "globe")
                    LabeledField(label: "Port", hint: nil, text: $model.testerPort, placeholder: "443", icon: "number")
                        .frame(width: 96)
                    Button("Test") { model.runCheck() }
                        .buttonStyle(PrimaryButtonStyle(tint: Theme.cyan))
                        .padding(.top, 20)
                }

                if let result = model.testerResult {
                    HStack(spacing: 8) {
                        Image(systemName: result.action == "direct" ? "arrow.up.right" : result.action == "block" ? "hand.raised.fill" : "arrow.triangle.swap")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.actionColor(result.action))
                        Text(result.action == "direct" ? "Goes direct" : result.action == "block" ? "Blocked" : "Proxied through \(result.action)")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(result.rule.map { "· rule \($0)" } ?? "· no rule matched")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(10)
                    .background(Theme.actionColor(result.action).opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
    }

    private func textBinding(_ keyPath: WritableKeyPath<Rule, String>) -> Binding<String> {
        Binding(
            get: { model.selectedRule()?[keyPath: keyPath] ?? "" },
            set: { value in
                guard let index = model.selectedRuleIndex() else { return }
                model.config.rules[index][keyPath: keyPath] = value
                model.saveConfig()
            }
        )
    }

    private func tokenBinding(_ keyPath: WritableKeyPath<Rule, [String]>) -> Binding<[String]> {
        Binding(
            get: { model.selectedRule()?[keyPath: keyPath] ?? [] },
            set: { value in
                guard let index = model.selectedRuleIndex() else { return }
                model.config.rules[index][keyPath: keyPath] = value
                model.saveConfig()
            }
        )
    }

    private func actionOptions() -> [(label: String, value: String)] {
        var options: [(label: String, value: String)] = [
            ("Direct — never proxy", "direct"),
            ("Block connections", "block"),
        ]
        options += model.config.proxies.map { proxy in
            (label: "Proxy · \(proxy.name)", value: proxy.name)
        }
        return options
    }

    private func actionBinding() -> Binding<String> {
        Binding(
            get: { model.selectedRule()?.action ?? "direct" },
            set: { value in
                guard let index = model.selectedRuleIndex() else { return }
                model.config.rules[index].action = value
                model.saveConfig(immediate: true)
            }
        )
    }
}
