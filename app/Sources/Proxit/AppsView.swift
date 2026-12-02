import AppKit
import SwiftUI

struct AppsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PanelHeader("Apps", subtitle: "Running applications, their bundle IDs and process names") {
                    HStack(spacing: 8) {
                        Button("System agents") { model.showSystemApps.toggle() }
                            .buttonStyle(FilterChipStyle(selected: model.showSystemApps))
                        Pill(text: "\(model.filteredApps.count) apps", color: .secondary)
                        Button {
                            model.refreshRunningApps()
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(GhostButtonStyle())
                    }
                }

                ProxitField(text: $model.appSearch, placeholder: "Search apps, bundle IDs or paths", icon: "magnifyingglass", height: 34)

                GlassCard(padding: 0) {
                    if model.filteredApps.isEmpty {
                        EmptyStateView(
                            symbol: "app.badge",
                            title: "No running apps",
                            message: "Open an app, then refresh. Bundle IDs shown here can be used in any rule."
                        )
                        .frame(height: 240)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(model.filteredApps) { app in
                                appRow(app)
                                DividerLine().opacity(0.55)
                            }
                        }
                    }
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            Image(systemName: "lightbulb.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.orange)
                            Text("Adding an app")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        tip("Bundle IDs also match helper processes: notion.id covers notion.id.helper.")
                        tip("Apps that resolve DNS themselves (Chromium, Electron, Go) can be matched at query time. Apps that use the macOS system resolver expose only the domain, so prefer a domain rule for those.")
                        tip("Each row's ID can be copied with the copy button and pasted into any Apps field.")
                    }
                }
            }
            .padding(26)
            .padding(.top, 4)
        }
        .scrollIndicators(.never)
        .scrollContentBackground(.hidden)
        .onAppear { if !model.isDemo { model.refreshRunningApps() } }
    }

    private func appRow(_ app: RunningApp) -> some View {
        let key = model.appKey(app)
        let used = model.appIsUsed(app)
        return HStack(spacing: 12) {
            appIcon(app)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(app.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if used {
                        Pill(text: "In rules", color: Theme.green, icon: "checkmark")
                    }
                }
                HStack(spacing: 8) {
                    Text(key)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.accent.opacity(0.9))
                        .lineLimit(1)
                    Text("· \(app.processName) · pid \(app.pid)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            QuietIconButton(symbol: "doc.on.doc", help: "Copy ID") {
                model.copyToPasteboard(key)
            }

            if model.selectedRule() != nil {
                Button {
                    model.addAppToSelectedRule(app)
                } label: {
                    Label("Add to rule", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle())
                Button("New rule") {
                    model.addRuleForApp(app)
                }
                .buttonStyle(GhostButtonStyle())
            } else {
                Button("New rule") {
                    model.addRuleForApp(app)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func appIcon(_ app: RunningApp) -> some View {
        if let icon = app.icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
        } else {
            IconTile(symbol: "app", tint: Theme.accent, size: 32)
        }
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
}
