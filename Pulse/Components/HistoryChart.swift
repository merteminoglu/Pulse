import AppKit
import SwiftUI

struct ChartSeries {
    let color: NSColor
    var fill: Double = 0.2
    let value: (Snapshot) -> Double?
}

/// Lines over time. Series stack on top of each other; `mirrored` hangs below
/// the baseline on the same scale, so equal heights always mean equal rates.
struct HistoryChart: View {
    let points: [Snapshot]
    let frame: Timeframe
    let series: [ChartSeries]
    var mirrored: ChartSeries?
    let maximum: Double
    var height: CGFloat = Tokens.Panel.chartHeight
    /// Scale label; nil draws the bare lines, for rows in Timeline.
    var label: ((Double) -> String)?

    var body: some View {
        Drawing(draw: draw)
            .frame(height: height)
            .accessibilityHidden(true)
    }

    private func draw(_ context: CGContext, _ size: CGSize) {
        let hasGrid = label != nil
        let top: CGFloat = hasGrid ? 1 : 2
        var baseline = size.height - 1
        let labelRoom: CGFloat = 13
        var scale = (baseline - top) / maximum
        if let mirrored {
            let below = max(points.reduce(0) { max($0, mirrored.value($1) ?? 0) }, maximum * 0.04)
            let share = min(0.8, max(0.12, below / (maximum + below)))
            baseline = max(top + labelRoom + 14, size.height * (1 - share)).rounded()
            scale = min((baseline - top) / maximum, (size.height - baseline - 2) / below)
        }

        if hasGrid {
            for value in mirrored == nil ? [maximum, maximum / 2] : [maximum] {
                line(context, y: baseline - value * scale, width: size.width, color: Palette.Drawn.grid)
            }
            line(context, y: baseline, width: size.width, color: Palette.Drawn.track)
        }

        let runs = self.runs(width: size.width)
        for run in runs {
            var floor = [CGFloat](repeating: baseline, count: run.count)
            for (index, item) in series.enumerated() {
                let tops = run.enumerated().map { i, p in floor[i] - CGFloat(item.value(p.snapshot) ?? 0) * scale }
                let xs = run.map(\.x)
                fill(context, xs, tops, floor, item)
                stroke(context, xs, tops, item, width: index == series.count - 1 ? 1.75 : 1.25)
                floor = tops
            }
            if let mirrored {
                let xs = run.map(\.x)
                let bottoms = run.map { baseline + CGFloat(mirrored.value($0.snapshot) ?? 0) * scale }
                fill(context, xs, bottoms, xs.map { _ in baseline }, mirrored)
                stroke(context, xs, bottoms, mirrored, width: 1.25)
            }
        }

        if let label {
            // Under its line, or above it when there is no room for the text.
            let y = baseline - maximum * scale
            let fits = baseline - y > 26
            let scaleLabel = Self.text(label(maximum))
            scaleLabel.draw(at: CGPoint(x: 0, y: fits ? y + 3 : y - 1 - scaleLabel.size().height))
            for gap in frame.gaps(in: measured, minimumFraction: 0.2) {
                let note = Self.text(gap.isLeading ? "No history yet" : "No data")
                let extent = note.size()
                note.draw(at: CGPoint(x: size.width * (gap.start + gap.end) / 2 - extent.width / 2,
                                      y: baseline - (baseline - top) * 0.32 - extent.height / 2))
            }
        }
    }

    private var measured: [Snapshot] {
        guard let first = series.first else { return [] }
        return points.filter { first.value($0) != nil }
    }

    /// Stretches of points close enough in time to be joined.
    private func runs(width: CGFloat) -> [[(x: CGFloat, snapshot: Snapshot)]] {
        var result: [[(x: CGFloat, snapshot: Snapshot)]] = []
        var current: [(x: CGFloat, snapshot: Snapshot)] = []
        for point in measured {
            if let last = current.last, point.time - last.snapshot.time > frame.maxGap {
                result.append(current)
                current = []
            }
            current.append((min(1, max(0, frame.fraction(point.time))) * width, point))
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func text(_ string: String) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: Palette.Drawn.tertiary
        ])
    }

    private func line(_ context: CGContext, y: CGFloat, width: CGFloat, color: NSColor) {
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: y.rounded(), width: width, height: 1))
    }

    private func stroke(_ context: CGContext, _ xs: [CGFloat], _ ys: [CGFloat], _ series: ChartSeries, width: CGFloat) {
        context.addLines(between: zip(xs, ys).map { CGPoint(x: $0, y: $1) })
        context.setStrokeColor(series.color.cgColor)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    }

    private func fill(_ context: CGContext, _ xs: [CGFloat], _ tops: [CGFloat], _ bottoms: [CGFloat], _ series: ChartSeries) {
        context.addLines(between: zip(xs, tops).map { CGPoint(x: $0, y: $1) } + zip(xs, bottoms).reversed().map { CGPoint(x: $0, y: $1) })
        context.closePath()
        context.setFillColor(series.color.cgColor.copy(alpha: series.color.cgColor.alpha * series.fill) ?? series.color.cgColor)
        context.fillPath()
    }

    /// The next 1, 2 or 5 times a power of ten: a scale that's easy to read.
    static func niceMaximum(_ value: Double, atLeast floor: Double) -> Double {
        let v = max(value, floor)
        let power = pow(10, (log10(v)).rounded(.down))
        return [1, 2, 5, 10].map { $0 * power }.first { $0 >= v * 0.999 } ?? v
    }
}

/// Load of every core over the chart's time, performance cores first.
struct CoreHistory: View {
    let points: [Snapshot]
    let frame: Timeframe
    let layout: CoreLayout

    private static let columns = 60
    private static let gap: CGFloat = 2
    private static let clusterGap: CGFloat = 5

    private var rowHeight: CGFloat { Self.rowHeight(layout) }

    private static func rowHeight(_ layout: CoreLayout) -> CGFloat {
        layout.total <= 8 ? 7 : layout.total <= 14 ? 5 : 4
    }

    static func height(ofRows rows: Int, in layout: CoreLayout) -> CGFloat {
        CGFloat(rows) * (rowHeight(layout) + gap)
    }

    private var height: CGFloat {
        CGFloat(layout.total) * (rowHeight + Self.gap) - Self.gap + (layout.efficiency > 0 ? Self.clusterGap : 0)
    }

    var body: some View {
        Drawing { context, size in
            // Loads in five steps, so the grid is six fills however many cores there are.
            var steps = [[CGRect]](repeating: [], count: 6)
            let width = size.width / CGFloat(Self.columns)
            for (column, cores) in columns().enumerated() {
                guard let cores else { continue }
                for (row, load) in cores.prefix(layout.total).enumerated() {
                    let y = CGFloat(row) * (rowHeight + Self.gap) + (row >= layout.performance ? Self.clusterGap : 0)
                    let step = load < 4 ? 0 : min(5, Int((load / 20).rounded(.up)))
                    steps[step].append(CGRect(x: CGFloat(column) * width, y: y, width: width - 0.75, height: rowHeight))
                }
            }
            context.setFillColor(Palette.Drawn.track.cgColor)
            context.fill(steps[0])
            let color = Palette.Drawn.cpu.cgColor
            for step in 1...5 {
                context.setFillColor(color.copy(alpha: 0.2 + 0.16 * Double(step)) ?? color)
                context.fill(steps[step])
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    /// One reading per column; columns between two readings repeat the earlier one.
    private func columns() -> [[Float]?] {
        var result = [[Float]?](repeating: nil, count: Self.columns)
        var last: (column: Int, time: TimeInterval, cores: [Float])?
        for point in points {
            guard let cores = point.cpu?.cores else { continue }
            let column = min(Self.columns - 1, max(0, Int(frame.fraction(point.time) * Double(Self.columns))))
            if let last, point.time - last.time <= frame.maxGap, last.column + 1 < column {
                for i in (last.column + 1)..<column { result[i] = last.cores }
            }
            result[column] = cores
            last = (column, point.time, cores)
        }
        return result
    }
}

/// Follows the pointer over a chart, and marks the moment on every chart that
/// shares the model.
struct ScrubArea: ViewModifier {
    let model: PanelModel
    var pins = false

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                Color.clear
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point): model.hover(at: point.x / width)
                        case .ended: model.hoverEnded()
                        }
                    }
                    .gesture(SpatialTapGesture().onEnded { model.togglePin(at: $0.location.x / width) }, isEnabled: pins)
                    .overlay(alignment: .topLeading) {
                        if let cursor = model.cursor {
                            Rectangle()
                                .fill(Color.primary.opacity(0.75))
                                .frame(width: 1)
                                .offset(x: (cursor * width).rounded() - 0.5)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
    }
}

extension View {
    func scrubbing(_ model: PanelModel, pins: Bool = false) -> some View {
        modifier(ScrubArea(model: model, pins: pins))
    }
}

struct TimeAxis: View {
    let frame: Timeframe

    var body: some View {
        HStack {
            Text(frame.range == .minute ? "60 s ago" : Fmt.clock(frame.start))
            Spacer()
            Text(frame.range == .minute ? "30 s" : Fmt.clock(frame.time(0.5)))
            Spacer()
            Text("Now")
        }
        .font(.panelAxis)
        .monospacedDigit()
        .foregroundStyle(Palette.tertiary)
        .accessibilityHidden(true)
    }
}
