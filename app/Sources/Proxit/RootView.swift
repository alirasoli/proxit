import SwiftUI

struct RootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            Backdrop()
            HStack(spacing: 0) {
                SidebarView(model: model)
                Rectangle()
                    .fill(Theme.stroke)
                    .frame(width: 1)
                content
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.thickMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .frame(minWidth: 940, minHeight: 640)
    }

    @ViewBuilder
    private var content: some View {
        switch model.section {
        case .overview:
            OverviewView(model: model)
        case .rules:
            RulesView(model: model)
        case .apps:
            AppsView(model: model)
        case .proxies:
            ProxiesView(model: model)
        case .activity:
            ActivityView(model: model)
        }
    }
}

struct SidebarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand
                .padding(.top, 40)
                .padding(.horizontal, 18)

            VStack(spacing: 4) {
                ForEach(Section.allCases) { section in
                    navRow(section)
                }
            }
            .padding(.top, 22)
            .padding(.horizontal, 12)

            Spacer(minLength: 20)

            statusCard
                .padding(.horizontal, 12)
                .padding(.bottom, 14)

            HStack(spacing: 6) {
                Circle()
                    .fill(model.connected ? Theme.green : Theme.orange)
                    .frame(width: 6, height: 6)
                Text(model.connected ? "Daemon connected" : "Connecting to daemon")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
        .frame(width: 224)
        .background {
            ZStack {
                Rectangle().fill(Theme.sidebarTint)
                Rectangle().fill(.ultraThinMaterial).opacity(0.55)
            }
        }
    }

    private var brand: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.accentGradient)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 36, height: 36)
            .shadow(color: Theme.accent.opacity(0.45), radius: 10, y: 4)

            VStack(alignment: .leading, spacing: 1) {
                Text("Proxit")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Text("SOCKS5 router")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func navRow(_ section: Section) -> some View {
        let selected = model.section == section
        return Button {
            model.section = section
        } label: {
            HStack(spacing: 10) {
                Image(systemName: section.icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 18)
                Text(section.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                Spacer(minLength: 0)
                if section == .rules, !model.config.rules.isEmpty {
                    countBadge("\(model.config.rules.count)", selected: selected)
                }
                if section == .proxies, !model.config.proxies.isEmpty {
                    countBadge("\(model.config.proxies.count)", selected: selected)
                }
            }
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Rectangle())
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.accentGradient)
                        .shadow(color: Theme.accent.opacity(0.35), radius: 8, y: 3)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func countBadge(_ text: String, selected: Bool) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(selected ? Color.white.opacity(0.9) : Color.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
                Capsule().fill(selected ? Color.white.opacity(0.2) : Theme.faintFill)
            )
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(statusColor.opacity(0.16)).frame(width: 26, height: 26)
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.snapshot.enabled ? "Routing is on" : "Routing is off")
                        .font(.system(size: 12, weight: .semibold))
                    Text(model.snapshot.enabled ? formatUptime(model.snapshot.uptimeS) : "Nothing is captured")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 5) {
                Image(systemName: model.snapshot.dnsCapture ? "checkmark.circle.fill" : "minus.circle")
                    .font(.system(size: 9.5))
                    .foregroundStyle(model.snapshot.dnsCapture ? Theme.green : Color.secondary)
                Text(model.snapshot.dnsCapture ? "DNS capture active" : "DNS capture idle")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .background(Theme.cardTint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
    }

    private var statusColor: Color {
        if !model.connected { return Theme.orange }
        return model.snapshot.enabled ? Theme.green : Color.secondary
    }
}
