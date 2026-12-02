import SwiftUI

final class FieldText: ObservableObject {
    @Published var value = ""
}

struct ProxitField: View {
    @Binding var text: String
    var placeholder: String
    var icon: String?
    var mono: Bool = false
    var height: CGFloat = 36
    var tint: Color = Theme.accent
    @FocusState private var focused: Bool

    init(
        text: Binding<String>,
        placeholder: String,
        icon: String? = nil,
        mono: Bool = false,
        height: CGFloat = 36,
        tint: Color = Theme.accent
    ) {
        self._text = text
        self.placeholder = placeholder
        self.icon = icon
        self.mono = mono
        self.height = height
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(focused ? tint : Color.secondary.opacity(0.7))
                    .frame(width: 14)
            }
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(.secondary.opacity(0.65)))
                .textFieldStyle(.plain)
                .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .foregroundStyle(.primary)
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.fieldFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(focused ? tint.opacity(0.72) : Theme.stroke, lineWidth: focused ? 1.5 : 1)
        )
        .shadow(color: focused ? tint.opacity(0.18) : .clear, radius: 7)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture { focused = true }
        .animation(.easeOut(duration: 0.15), value: focused)
    }
}

struct TokenEditor: View {
    var label: String
    var hint: String?
    @Binding var tokens: [String]
    var placeholder: String
    var icon: String
    var mono: Bool = true
    var tint: Color = Theme.accent
    @StateObject private var input = FieldText()
    @FocusState private var focused: Bool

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

            VStack(alignment: .leading, spacing: 8) {
                if !tokens.isEmpty {
                    if tokens.count > 10 {
                        ScrollView {
                            FlowLayout(spacing: 6) {
                                ForEach(tokens, id: \.self) { token in
                                    tokenChip(token)
                                }
                            }
                        }
                        .scrollIndicators(.never)
        .scrollContentBackground(.hidden)
                        .frame(maxHeight: 142)
                    } else {
                        FlowLayout(spacing: 6) {
                            ForEach(tokens, id: \.self) { token in
                                tokenChip(token)
                            }
                        }
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(focused ? tint : Color.secondary.opacity(0.7))
                        .frame(width: 14)
                    TextField("", text: $input.value, prompt: Text(placeholder).foregroundColor(.secondary.opacity(0.65)))
                        .textFieldStyle(.plain)
                        .font(mono ? .system(size: 11.5, design: .monospaced) : .system(size: 12.5))
                        .focused($focused)
                        .onSubmit { commit() }
                        .onChange(of: input.value) { _, value in
                            if value.contains(",") { commit() }
                        }
                    if !input.value.isEmpty {
                        Button { input.value = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.fieldFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(focused ? tint.opacity(0.72) : Theme.stroke, lineWidth: focused ? 1.5 : 1)
            )
            .shadow(color: focused ? tint.opacity(0.16) : .clear, radius: 7)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onTapGesture { focused = true }
            .animation(.easeOut(duration: 0.15), value: focused)
        }
    }

    private func tokenChip(_ token: String) -> some View {
        HStack(spacing: 5) {
            Text(token)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .lineLimit(1)
            Button {
                tokens.removeAll { $0 == token }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(Theme.accent.opacity(0.85))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Theme.accent.opacity(0.13)))
        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.22), lineWidth: 1))
    }

    private func commit() {
        let parts = input.value
            .split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for part in parts where !tokens.contains(part) {
            tokens.append(part)
        }
        input.value = ""
    }
}

struct MenuField: View {
    var icon: String
    var options: [(label: String, value: String)]
    @Binding var value: String
    var height: CGFloat = 36
    var tint: Color = Theme.accent

    var body: some View {
        ZStack(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.fieldFill)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)

            Menu {
                ForEach(options, id: \.value) { option in
                    Button {
                        value = option.value
                    } label: {
                        if option.value == value {
                            Label(option.label, systemImage: "checkmark")
                        } else {
                            Text(option.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 14)
                    Text(currentLabel)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 20)
                }
                .padding(.horizontal, 11)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)

            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.trailing, 12)
                .allowsHitTesting(false)
        }
        .frame(height: height)
    }

    private var currentLabel: String {
        options.first(where: { $0.value == value })?.label ?? value
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width.isFinite ? width : x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
