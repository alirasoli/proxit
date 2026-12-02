import SwiftUI

struct ActivityView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelHeader("Activity", subtitle: "Every connection Proxit decided on") {
                HStack(spacing: 8) {
                    Pill(text: "\(model.flows.count) total", color: .secondary)
                    if model.snapshot.activeFlows > 0 {
                        Pill(text: "\(model.snapshot.activeFlows) live", color: Theme.green, filled: true)
                    }
                }
            }

            HStack(spacing: 10) {
                ProxitField(text: $model.search, placeholder: "Search app, domain, rule…", icon: "magnifyingglass", height: 32)
                    .frame(maxWidth: 300)

                HStack(spacing: 4) {
                    ForEach(FlowFilter.allCases) { filter in
                        Button(filter.title) { model.filter = filter }
                            .buttonStyle(FilterChipStyle(selected: model.filter == filter))
                    }
                }

                Spacer()

                Button {
                    model.paused.toggle()
                } label: {
                    Label(model.paused ? "Resume" : "Pause", systemImage: model.paused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(GhostButtonStyle())

                Button {
                    model.clearLog()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .buttonStyle(GhostButtonStyle(destructive: true))
            }

            GlassCard(padding: 0) {
                VStack(spacing: 0) {
                    headerRow
                    DividerLine()
                    if model.filteredFlows.isEmpty {
                        EmptyStateView(
                            symbol: "waveform.path.ecg",
                            title: model.flows.isEmpty ? "No activity yet" : "Nothing matches",
                            message: model.flows.isEmpty
                                ? "Turn routing on and open a matched app. Flows appear here in real time."
                                : "Try another filter or clear the search."
                        )
                        .frame(height: 300)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(model.filteredFlows) { flow in
                                    flowRow(flow)
                                    DividerLine().opacity(0.6)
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
        .padding(26)
        .padding(.top, 4)
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Text("TIME").frame(width: 62, alignment: .leading)
            Text("APP").frame(width: 148, alignment: .leading)
            Text("TARGET").frame(maxWidth: .infinity, alignment: .leading)
            Text("RULE").frame(width: 84, alignment: .leading)
            Text("ACTION").frame(width: 78, alignment: .leading)
            Text("TRAFFIC").frame(width: 92, alignment: .trailing)
            Text("DURATION").frame(width: 64, alignment: .trailing)
        }
        .font(.system(size: 9.5, weight: .bold))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func flowRow(_ flow: FlowRecord) -> some View {
        HStack(spacing: 10) {
            Text(formatTime(flow.tsMs))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 62, alignment: .leading)

            HStack(spacing: 7) {
                AppDot(name: flow.app ?? "?")
                VStack(alignment: .leading, spacing: 1) {
                    Text(flow.app ?? "Unknown")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    if let bundle = flow.bundleId, flow.app == nil {
                        Text(bundle)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 148, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(flow.domain ?? flow.target)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(flow.target)
                        .font(.system(size: 9.5, design: .monospaced))
                    Text(":\(flow.port)")
                        .font(.system(size: 9.5, design: .monospaced))
                    if flow.error != nil {
                        Text("· \(flow.error ?? "")")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.red)
                    }
                }
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                if let rule = flow.rule {
                    Text(rule)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Theme.faintFill, in: Capsule())
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 84, alignment: .leading)

            Pill(
                text: Theme.actionLabel(flow.action),
                color: Theme.actionColor(flow.action),
                filled: flow.isBlocked
            )
            .frame(width: 78, alignment: .leading)

            VStack(alignment: .trailing, spacing: 1) {
                Text(formatBytes(flow.bytesDown))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                Text("↑ \(formatBytes(flow.bytesUp))")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 92, alignment: .trailing)

            Text(formatDuration(flow.durationMs))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

struct FilterChipStyle: ButtonStyle {
    var selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(selected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.faintFill))
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct AppDot: View {
    var name: String

    private var color: Color {
        let colors: [Color] = [Theme.accent, Theme.cyan, Theme.green, Theme.orange, Theme.red]
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return colors[abs(sum) % colors.count]
    }

    var body: some View {
        ZStack {
            Circle().fill(color.opacity(0.18)).frame(width: 20, height: 20)
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(color)
        }
    }
}
