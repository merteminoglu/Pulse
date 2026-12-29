import AppKit

/// What a status item shows, already formatted. Charts are rounded to the
/// pixels they are drawn with, so an unchanged picture compares equal.
enum StatusItemContent: Equatable {
    case stat(label: String, value: String)
    case rates(first: String, firstMark: String, second: String, secondMark: String)
    case graph(label: String, levels: [UInt8])
    case bar(label: String, level: UInt8)
    case lanes([UInt8])

    /// Half points: the finest step a Retina menu bar can show.
    static let steps = Double(Tokens.MenuBar.chartHeight * 2)

    @MainActor
    init(metric: Metric, store: MetricsStore) {
        if metric == .timeline {
            self = .lanes([
                Self.level(store.cpu?.total),
                Self.level(store.gpu?.utilization),
                Self.level(store.memory?.pressurePercent),
                Self.level(store.disk.map { Self.logShare($0.readPerSec + $0.writePerSec) }),
                Self.level(store.network.map { Self.logShare($0.rxPerSec + $0.txPerSec) })
            ])
            return
        }
        switch store.prefs.style(metric) {
        case .number:
            self = Self.number(metric, store)
        case .graph:
            let recent = store.history.minute.suffix(Tokens.MenuBar.graphBars)
            self = .graph(label: metric.menuBarLabel, levels: recent.map { Self.level(Self.percent(metric, $0)) })
        case .bar:
            self = .bar(label: metric.menuBarLabel, level: Self.level(store.history.last.flatMap { Self.percent(metric, $0) }))
        }
    }

    @MainActor
    private static func number(_ metric: Metric, _ store: MetricsStore) -> StatusItemContent {
        func stat(_ value: Double?) -> StatusItemContent {
            .stat(label: metric.menuBarLabel, value: value.map(Fmt.percent) ?? Fmt.placeholder)
        }
        switch metric {
        case .cpu: return stat(store.cpu?.total)
        case .gpu: return stat(store.gpu?.utilization)
        case .memory: return stat(store.memory?.usedPercent)
        case .battery: return stat(store.battery?.level)
        case .network:
            return .rates(first: store.network.map { Fmt.compactRate($0.txPerSec) } ?? Fmt.placeholder, firstMark: "↑",
                          second: store.network.map { Fmt.compactRate($0.rxPerSec) } ?? Fmt.placeholder, secondMark: "↓")
        case .disk:
            return .rates(first: store.disk.map { Fmt.compactRate($0.readPerSec) } ?? Fmt.placeholder, firstMark: "R",
                          second: store.disk.map { Fmt.compactRate($0.writePerSec) } ?? Fmt.placeholder, secondMark: "W")
        case .timeline: return .lanes([])
        }
    }

    private static func percent(_ metric: Metric, _ s: Snapshot) -> Double? {
        switch metric {
        case .cpu: return s.cpu?.total
        case .gpu: return s.gpu
        case .memory: return s.memory.map { $0.used / Double(SystemInfo.physicalMemory) * 100 }
        case .disk: return s.disk.map { logShare($0.total) }
        case .network: return s.network.map { logShare($0.total) }
        case .battery: return s.battery?.level
        case .timeline: return nil
        }
    }

    private static func level(_ percent: Double?) -> UInt8 {
        UInt8(min(100, max(0, percent ?? 0)) / 100 * steps)
    }

    /// Rates have no ceiling: 1 KB/s is empty and 1 GB/s is full, in even
    /// steps per factor of ten.
    static func logShare(_ bytesPerSec: Double) -> Double {
        guard bytesPerSec > 1_000 else { return 0 }
        return min(100, log10(bytesPerSec / 1_000) / 6 * 100)
    }
}

/// Draws the readout into a template image, in solid black: the menu bar only
/// uses the alpha, and tints it for light/dark, inactive screens and clicks.
///
/// Plain Core Text rather than SwiftUI's ImageRenderer, which spun up a render
/// pass (and a Metal device) on every value change. Each string is laid out
/// once and kept (percentages repeat constantly), so most updates only draw
/// glyphs. The image draws lazily, so it is sharp at each display's scale.
///
/// Layout: stats are a label row (9 pt) over a value row (13 pt); network is
/// an arrow column, then right-aligned rates so short values don't leave a gap.
@MainActor
enum StatusItemImage {
    @MainActor private enum Style: Hashable {
        case label, value, net

        var font: NSFont {
            switch self {
            case .label: return StatusItemImage.labelFont
            case .value: return StatusItemImage.valueFont
            case .net: return StatusItemImage.netFont
            }
        }

        var spacing: CGFloat {
            switch self {
            case .label: return 0.18
            case .value: return -0.14
            case .net: return 0
            }
        }
    }

    private static let labelFont = NSFont.systemFont(ofSize: Tokens.MenuBar.labelSize, weight: .medium)
    private static let valueFont = numberFont(size: Tokens.MenuBar.valueSize)
    private static let netFont = numberFont(size: Tokens.MenuBar.netSize)

    /// A typeset string. Laying text out is the expensive part (Core Text
    /// rebuilds the variable-weight font each time), drawing a line is not.
    @MainActor private final class Line {
        let ctLine: CTLine
        let width: CGFloat
        let height: CGFloat     // what NSAttributedString.size() reports
        let ascent: CGFloat

        init(_ string: String, style: Style) {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: style.font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
            ]
            // Not `.tracking`: that makes a font of its own, which macOS drops
            // whenever another size is drawn and then takes 8 million
            // instructions to make again.
            if style.spacing != 0 { attributes[.kern] = style.spacing }
            ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            width = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading))
            height = (ascent + descent).rounded(.up)
            self.ascent = ascent
        }

        /// Vertically centred in a row of `height` and snapped to device
        /// pixels. The rounding rule per item is what reproduces the old
        /// SwiftUI rendering pixel for pixel at both 1x and 2x.
        func draw(in context: CGContext, x: CGFloat, rowY: CGFloat, rowHeight: CGFloat,
                  scale: CGFloat, rounding: FloatingPointRoundingRule) {
            let top = ((rowY + (rowHeight - height) / 2) * scale).rounded(rounding) / scale
            context.textPosition = CGPoint(x: (x * scale).rounded() / scale, y: top + ascent)
            CTLineDraw(ctLine, context)
        }
    }

    private struct LineKey: Hashable {
        let string: String
        let style: Style
    }

    /// Labels and percentages: bounded by construction (six labels, the
    /// placeholder and 0–100%), so kept for good.
    private static var lines: [LineKey: Line] = [:]
    /// Network rates rarely repeat; keep only the ones in recent use.
    private static var netLines = GenerationCache<String, Line>(generationSize: 64)

    private static func line(_ string: String, _ style: Style) -> Line {
        if style == .net {
            return netLines.value(for: string) { Line(string, style: .net) }
        }
        let key = LineKey(string: string, style: style)
        if let cached = lines[key] { return cached }
        let line = Line(string, style: style)
        lines[key] = line
        return line
    }

    static func make(_ content: StatusItemContent) -> NSImage {
        let height = Tokens.MenuBar.itemHeight
        let width: CGFloat
        let draw: (CGContext, CGFloat) -> Void

        switch content {
        case let .stat(label, value):
            let top = line(label, .label)
            let bottom = line(value, .value)
            width = max(Tokens.MenuBar.statMinWidth, top.width, bottom.width)
            let y = (height - 22) / 2   // 9 + 13 rows
            draw = { context, scale in
                top.draw(in: context, x: 0, rowY: y, rowHeight: 9, scale: scale, rounding: .up)
                bottom.draw(in: context, x: 0, rowY: y + 9, rowHeight: 13, scale: scale, rounding: .up)
            }

        case let .rates(first, firstMark, second, secondMark):
            let arrows = [line(firstMark, .net), line(secondMark, .net)]
            let rates = [line(first, .net), line(second, .net)]
            let arrowWidth = arrows.map(\.width).max() ?? 0
            let rateWidth = max(Tokens.MenuBar.netWidth, rates.map(\.width).max() ?? 0)
            let rateX = arrowWidth + 3
            width = rateX + rateWidth
            let row: CGFloat = 10.5
            let y = (height - row * 2) / 2
            draw = { context, scale in
                for i in 0..<2 {
                    let rowY = y + row * CGFloat(i)
                    arrows[i].draw(in: context, x: (arrowWidth - arrows[i].width) / 2, rowY: rowY, rowHeight: row,
                                   scale: scale, rounding: .toNearestOrAwayFromZero)
                    rates[i].draw(in: context, x: rateX + rateWidth - rates[i].width, rowY: rowY, rowHeight: row,
                                  scale: scale, rounding: .toNearestOrAwayFromZero)
                }
            }

        case let .graph(label, levels):
            let bar: CGFloat = 2, gap: CGFloat = 1
            let count = Tokens.MenuBar.graphBars
            let chartWidth = CGFloat(count) * (bar + gap) - gap + 4
            let text = line(label, .label)
            let x = text.height + 1
            width = x + chartWidth
            draw = { context, _ in
                let y = (height - Tokens.MenuBar.chartHeight) / 2
                drawSideways(text, in: context, height: height)
                fill(CGRect(x: x, y: y, width: chartWidth, height: Tokens.MenuBar.chartHeight), radius: 3, alpha: 0.18, in: context)
                for (i, level) in levels.enumerated() {
                    let h = max(0.5, CGFloat(level) / 2 - 3)
                    let left = x + 2 + CGFloat(count - levels.count + i) * (bar + gap)
                    fill(CGRect(x: left, y: y + Tokens.MenuBar.chartHeight - 1.5 - h, width: bar, height: h), radius: 0.5, in: context)
                }
            }

        case let .bar(label, level):
            let text = line(label, .label)
            let x = text.height + 1
            width = x + 7
            draw = { context, _ in
                drawSideways(text, in: context, height: height)
                drawBar(level, x: x, width: 7, height: height, in: context)
            }

        case let .lanes(levels):
            width = CGFloat(levels.count) * 6 - 1.5
            draw = { context, _ in
                for (i, level) in levels.enumerated() {
                    drawBar(level, x: CGFloat(i) * 6, width: 4.5, height: height, in: context)
                }
            }
        }

        let image = NSImage(size: NSSize(width: retinaCeil(width), height: height), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let scale = max(1, abs(context.userSpaceToDeviceSpaceTransform.a))
            context.saveGState()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)   // flipped image
            draw(context, scale)
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func fill(_ rect: CGRect, radius: CGFloat, alpha: CGFloat = 1, in context: CGContext) {
        context.setFillColor(CGColor(gray: 0, alpha: alpha))
        let r = min(radius, rect.width / 2, rect.height / 2)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
        context.fillPath()
    }

    private static func drawBar(_ level: UInt8, x: CGFloat, width: CGFloat, height: CGFloat, in context: CGContext) {
        let full = Tokens.MenuBar.chartHeight
        let y = (height - full) / 2
        fill(CGRect(x: x, y: y, width: width, height: full), radius: 1.5, alpha: 0.26, in: context)
        let h = max(1, CGFloat(level) / 2)
        fill(CGRect(x: x, y: y + full - h, width: width, height: h), radius: 1.5, in: context)
    }

    /// The label reads upwards along the left edge of a chart.
    private static func drawSideways(_ text: Line, in context: CGContext, height: CGFloat) {
        context.saveGState()
        context.translateBy(x: 0, y: (height + text.width) / 2)
        context.rotate(by: -.pi / 2)
        context.textPosition = CGPoint(x: 0, y: text.ascent - 0.5)
        CTLineDraw(text.ctLine, context)
        context.restoreGState()
    }

    /// Item widths land on the 2x pixel grid, as SwiftUI sized them at 2x.
    private static func retinaCeil(_ value: CGFloat) -> CGFloat {
        (value * 2).rounded(.up) / 2
    }

    /// System font with monospaced digits at an in-between weight. The named
    /// weights snap (regular 400, medium 510), so set SF's variable weight axis.
    private static func numberFont(size: CGFloat) -> NSFont {
        let base = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        let weightAxis = 0x7767_6874 // 'wght'
        let descriptor = base.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String):
                [weightAxis: Tokens.MenuBar.numberWeight]
        ])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }
}
