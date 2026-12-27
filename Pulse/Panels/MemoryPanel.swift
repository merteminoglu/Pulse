import SwiftUI

struct MemoryPanel: View {
    let model: PanelModel

    var body: some View {
        let points = model.points
        let frame = model.timeframe
        let shown = model.shown(in: points)?.memory

        VStack(spacing: Tokens.Panel.cardGap) {
            Card {
                PanelHeader(model: model, title: "Memory", subtitle: Fmt.gb(SystemInfo.physicalMemory, decimals: 0))
                HStack {
                    if let shown {
                        Figure(Fmt.gb(UInt64(shown.used)) + " used")
                    } else {
                        NoReading(isLive: model.cursor == nil)
                    }
                    Spacer()
                }
                .padding(.top, 5)
                MemoryBreakdown(memory: shown).padding(.top, 9)
            }
            Card {
                HStack(spacing: 8) {
                    Text("Pressure").font(.panelTitle)
                    if let shown {
                        Text(Fmt.percent(shown.pressure)).font(.panelNote).monospacedDigit().foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                    // The kernel's own verdict, which only exists for the present.
                    if model.cursor == nil, let pressure = model.store.memory?.pressure {
                        StatusLabel(text: Thresholds.pressureLabel(pressure),
                                    symbol: pressure == .normal ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                    color: Thresholds.pressureColor(pressure))
                    }
                }
                HistoryChart(points: points, frame: frame,
                             series: [ChartSeries(color: Palette.Drawn.memory) { $0.memory?.pressure }],
                             maximum: 100, height: 62, label: Fmt.percent)
                    .scrubbing(model)
                    .padding(.top, 9)
                TimeAxis(frame: frame).padding(.top, 4)
                ValueRow(label: "Swap used", value: shown.map { Fmt.bytes(UInt64($0.swap)) } ?? Fmt.placeholder)
                    .padding(.top, 6)
                    .padding(.bottom, -4)
            }
            Card {
                AppList(model: model, note: "Memory footprint", color: Palette.memory) { Fmt.bytes(UInt64($0)) }
            }
            PanelFooter(link: .activityMonitor)
        }
    }
}

struct MemoryBreakdown: View {
    let memory: MemoryPoint?
    var isCompact = false

    var body: some View {
        let total = Double(SystemInfo.physicalMemory)
        let parts: [(String, Double, Color)] = [
            ("App", memory?.app ?? 0, Palette.memory),
            ("Wired", memory?.wired ?? 0, Palette.memoryWired),
            ("Compressed", memory?.compressed ?? 0, Palette.memoryCompressed),
            ("Available", max(0, total - (memory?.used ?? 0)), Palette.track)
        ]
        VStack(spacing: 7) {
            SegmentedBar(segments: parts.map { ($0.1, $0.2) })
            // "Compressed" is the longest name, so its column gets more room.
            HStack(spacing: 18) {
                VStack(spacing: 0) { row(parts[0]); row(parts[2]) }.frame(width: 144)
                VStack(spacing: 0) { row(parts[1]); row(parts[3]) }
            }
        }
    }

    private func row(_ part: (String, Double, Color)) -> some View {
        ValueRow(swatch: part.2, label: part.0, value: memory == nil ? Fmt.placeholder : Fmt.gb(UInt64(part.1)))
            .font(isCompact ? .panelNote : .panelBody)
    }
}
