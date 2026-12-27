import SwiftUI

struct Card<Content: View>: View {
    var padding = EdgeInsets(top: Tokens.Panel.cardPadY, leading: Tokens.Panel.cardPadX,
                             bottom: Tokens.Panel.cardPadY, trailing: Tokens.Panel.cardPadX)
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Panel.cardRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(shape.fill(Palette.card))
            .overlay(shape.strokeBorder(Palette.cardEdge, lineWidth: 0.5))
    }
}

struct CardTitle: View {
    let title: String
    var note = ""

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.panelTitle)
            Spacer(minLength: 8)
            Text(note).font(.panelNote).foregroundStyle(Palette.secondary).monospacedDigit().lineLimit(1)
        }
    }
}

/// A number with its unit set smaller.
struct Figure: View {
    enum Size { case large, medium }

    let number: String
    let unit: String
    let size: Size

    init(_ text: String, size: Size = .large) {
        // "83%" and "1.3 KB/s" both split into number and unit.
        if text.hasSuffix("%") {
            number = String(text.dropLast())
            unit = "%"
        } else {
            (number, unit) = Fmt.split(text)
        }
        self.size = size
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(number)
                .font(.system(size: size == .large ? 30 : 19, weight: .semibold))
                .tracking(size == .large ? -0.6 : -0.2)
            Text(unit)
                .font(.system(size: size == .large ? 15 : 11, weight: .medium))
                .foregroundStyle(Palette.secondary)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct Swatch: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(color)
            .frame(width: 8, height: 8)
    }
}

struct KeyedValue: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 5) {
            Swatch(color: color)
            Text(label).foregroundStyle(Palette.secondary)
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .font(.panelNote)
        .accessibilityElement(children: .combine)
    }
}

struct ValueRow: View {
    var swatch: Color?
    let label: String
    let value: String
    var isSelectable = false

    var body: some View {
        HStack(spacing: 0) {
            if let swatch { Swatch(color: swatch).padding(.trailing, 6) }
            Text(label).lineLimit(1).fixedSize()
            Spacer(minLength: 6)
            let text = Text(value).monospacedDigit().foregroundStyle(Palette.secondary).lineLimit(1)
            if isSelectable { text.textSelection(.enabled) } else { text }
        }
        .frame(height: 22)
        .accessibilityElement(children: .combine)
    }
}

struct Meter: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        Capsule()
            .fill(Palette.track)
            .overlay { MeterFill(fraction: fraction).fill(color) }
            .frame(height: height)
            .accessibilityHidden(true)
    }
}

/// The filled part of a meter, never wider than the track nor taller at the
/// tip than the track's own end.
private struct MeterFill: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        let width = rect.width * min(1, max(0, fraction))
        guard width >= 1 else { return Path() }
        // Shorter than the end cap: the slice of the cap that is visible.
        let height = width >= rect.height ? rect.height : max(1, 2 * (width * (rect.height - width)).squareRoot())
        return Path(roundedRect: CGRect(x: 0, y: rect.midY - min(rect.height, height) / 2, width: width, height: min(rect.height, height)),
                    cornerRadius: min(width, rect.height) / 2)
    }
}

struct SegmentedBar: View {
    let segments: [(value: Double, color: Color)]

    var body: some View {
        let total = max(segments.reduce(0) { $0 + $1.value }, .leastNonzeroMagnitude)
        ZStack {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                Segment(start: segments[..<index].reduce(0) { $0 + $1.value } / total, share: segment.value / total)
                    .fill(segment.color)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private struct Segment: Shape {
        let start: Double
        let share: Double

        func path(in rect: CGRect) -> Path {
            let width = rect.width * share - (start + share < 0.999 ? 2 : 0)
            guard width > 0 else { return Path() }
            return Path(roundedRect: CGRect(x: rect.width * start, y: 0, width: width, height: rect.height), cornerRadius: min(2, width / 2))
        }
    }
}

/// State as an icon and a word, never as a colour alone.
struct StatusLabel: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text)
        }
        .font(.system(size: 12, weight: .medium))
        .accessibilityElement(children: .combine)
    }
}

struct RangePicker: View {
    let model: PanelModel

    var body: some View {
        // Without longer history there is nothing to switch between.
        if model.prefs.keepsHistory {
            HStack(spacing: 1) {
                ForEach(HistoryRange.allCases) { range in
                    let isSelected = model.range == range
                    Button { model.range = range } label: {
                        Text(range.label)
                            .font(.system(size: 11, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(isSelected ? Color.primary : Palette.secondary)
                            .padding(.horizontal, 8)
                            .frame(height: 17)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color(nsColor: .controlColor))
                                        .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(range.spokenLabel)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.button))
        }
    }
}

struct PanelButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.16 : 0.09)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(isHovered ? Color.primary : Palette.secondary)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? Palette.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .onHover { isHovered = $0 }
    }
}
