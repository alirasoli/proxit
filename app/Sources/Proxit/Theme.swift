import AppKit
import SwiftUI

enum Theme {
    static let accent = Color(red: 0.44, green: 0.39, blue: 0.98)
    static let accentSoft = Color(red: 0.55, green: 0.51, blue: 1.0)
    static let cyan = Color(red: 0.16, green: 0.79, blue: 0.93)
    static let green = Color(red: 0.22, green: 0.83, blue: 0.55)
    static let orange = Color(red: 1.0, green: 0.66, blue: 0.25)
    static let red = Color(red: 0.98, green: 0.36, blue: 0.41)

    static let accentGradient = LinearGradient(
        colors: [Color(red: 0.50, green: 0.42, blue: 1.0), Color(red: 0.20, green: 0.72, blue: 0.99)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let backgroundTop = dynamic(
        dark: NSColor(srgbRed: 0.045, green: 0.055, blue: 0.085, alpha: 1),
        light: NSColor(srgbRed: 0.965, green: 0.972, blue: 0.99, alpha: 1)
    )
    static let backgroundBottom = dynamic(
        dark: NSColor(srgbRed: 0.075, green: 0.085, blue: 0.125, alpha: 1),
        light: NSColor(srgbRed: 0.905, green: 0.922, blue: 0.96, alpha: 1)
    )
    static let cardTint = dynamic(
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.045),
        light: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.72)
    )
    static let stroke = dynamic(
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.085),
        light: NSColor(srgbRed: 0.1, green: 0.12, blue: 0.2, alpha: 0.07)
    )
    static let faintFill = dynamic(
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.055),
        light: NSColor(srgbRed: 0.1, green: 0.12, blue: 0.2, alpha: 0.045)
    )
    static let sidebarTint = dynamic(
        dark: NSColor(srgbRed: 0.02, green: 0.025, blue: 0.045, alpha: 0.35),
        light: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.42)
    )
    static let rowHover = dynamic(
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.045),
        light: NSColor(srgbRed: 0.1, green: 0.12, blue: 0.2, alpha: 0.04)
    )
    static let fieldFill = dynamic(
        dark: NSColor(srgbRed: 0.055, green: 0.065, blue: 0.095, alpha: 0.92),
        light: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.92)
    )

    static func dynamic(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua])
            return match == .darkAqua ? dark : light
        })
    }

    static func actionColor(_ action: String) -> Color {
        if action == "direct" { return .secondary }
        if action == "block" { return red }
        return green
    }

    static func actionLabel(_ action: String) -> String {
        if action == "direct" { return "Direct" }
        if action == "block" { return "Blocked" }
        if action == "xray" { return "xray" }
        return action
    }
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.backgroundTop, Theme.backgroundBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(
                colors: [Theme.accent.opacity(0.20), Theme.accent.opacity(0.0)],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 560
            )
            RadialGradient(
                colors: [Theme.cyan.opacity(0.10), Theme.cyan.opacity(0.0)],
                center: .bottomLeading,
                startRadius: 10,
                endRadius: 480
            )
        }
        .ignoresSafeArea()
    }
}

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .background(Theme.cardTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 18, x: 0, y: 8)
    }
}

struct PanelHeader: View {
    var title: String
    var subtitle: String?
    var trailing: AnyView?

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> some View = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = AnyView(trailing())
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

struct Pill: View {
    var text: String
    var color: Color
    var filled: Bool = false
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 9, weight: .bold))
            }
            Text(text).font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(filled ? Color.white : color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            Capsule().fill(filled ? color : color.opacity(0.14))
        )
    }
}

struct IconTile: View {
    var symbol: String
    var tint: Color
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .fill(tint.opacity(0.16))
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: size, height: size)
    }
}

struct FieldShell: View {
    @Binding var text: String
    var placeholder: String
    var mono: Bool = false

    var body: some View {
        ProxitField(text: $text, placeholder: placeholder, mono: mono)
    }
}

struct LabeledField: View {
    var label: String
    var hint: String?
    @Binding var text: String
    var placeholder: String
    var mono: Bool = false
    var icon: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let hint {
                    Text(hint)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            ProxitField(text: $text, placeholder: placeholder, icon: icon, mono: mono)
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .padding(.vertical, 8)
            .background(
                LinearGradient(
                    colors: [tint.opacity(configuration.isPressed ? 0.75 : 1), tint.opacity(configuration.isPressed ? 0.55 : 0.78)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: Capsule()
            )
            .shadow(color: tint.opacity(0.35), radius: 8, y: 3)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct GhostButtonStyle: ButtonStyle {
    var tint: Color = .primary
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(destructive ? Theme.red : tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Theme.faintFill.opacity(configuration.isPressed ? 1 : 0.7), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
    }
}

struct QuietIconButton: View {
    var symbol: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Theme.faintFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct StatTile: View {
    var title: String
    var value: String
    var symbol: String
    var tint: Color

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, tint: tint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .background(Theme.cardTint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
    }
}

struct DividerLine: View {
    var body: some View {
        Rectangle().fill(Theme.stroke).frame(height: 1)
    }
}

struct EmptyStateView: View {
    var symbol: String
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.accent.opacity(0.9))
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }
}


struct ToggleSwitch: View {
    var isOn: Bool
    var scale: CGFloat = 1
    var action: (Bool) -> Void

    var body: some View {
        Button {
            action(!isOn)
        } label: {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(isOn ? AnyShapeStyle(Theme.green) : AnyShapeStyle(Theme.faintFill))
                    .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: isOn ? 0 : 1))
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .padding(3 * scale)
                    .offset(x: isOn ? 18 * scale : 0)
            }
            .frame(width: 46 * scale, height: 28 * scale)
            .animation(.spring(response: 0.26, dampingFraction: 0.82), value: isOn)
        }
        .buttonStyle(.plain)
    }
}
