import SwiftUI

struct CPUPanel: View {
    let model: PanelModel

    var body: some View {
        let points = model.points
        let frame = model.timeframe
        let shown = model.shown(in: points)?.cpu
        let layout = SystemInfo.coreLayout

        VStack(spacing: Tokens.Panel.cardGap) {
            Card {
                PanelHeader(model: model, title: "CPU", subtitle: SystemInfo.chipName)
                HStack(alignment: .lastTextBaseline) {
                    if let shown {
                        Figure(Fmt.percent(shown.total))
                        Spacer()
                        KeyedValue(color: Palette.cpu, label: "User", value: Fmt.share(shown.user))
                        KeyedValue(color: Palette.cpuSystem, label: "System", value: Fmt.share(shown.system))
                            .padding(.leading, 6)
                    } else {
                        NoReading(isLive: model.cursor == nil)
                    }
                }
                .padding(.top, 5)
                HistoryChart(
                    points: points, frame: frame,
                    series: [
                        ChartSeries(color: Palette.Drawn.cpuSystem, fill: 0.5) { $0.cpu?.system },
                        ChartSeries(color: Palette.Drawn.cpu, fill: 0.28) { $0.cpu?.user }
                    ],
                    maximum: 100, label: Fmt.percent)
                    .scrubbing(model)
                    .padding(.top, 9)
                TimeAxis(frame: frame).padding(.top, 4)
            }
            Card {
                CardTitle(title: "Cores", note: shown.map { summary($0.cores, layout) } ?? "").padding(.bottom, 8)
                CoreHistory(points: points, frame: frame, layout: layout).scrubbing(model)
            }
            Card {
                let perCore = model.prefs.cpuPerCore ? Double(layout.total) : 1
                AppList(model: model, note: perCore > 1 ? "100% is one core" : "Share of this Mac",
                        color: Palette.cpu, maximum: 100) { Fmt.share($0 * perCore) }
            }
            HStack(spacing: Tokens.Panel.cardGap) {
                Fact(label: "Load average", value: model.store.cpu.map { Fmt.load($0.load) } ?? Fmt.placeholder)
                Fact(label: "Uptime", value: Fmt.uptime(SystemInfo.uptimeSeconds))
            }
            PanelFooter(link: .activityMonitor)
        }
    }

    private func summary(_ cores: [Float], _ layout: CoreLayout) -> String {
        func mean(_ slice: ArraySlice<Float>) -> String {
            Fmt.percent(slice.isEmpty ? 0 : Double(slice.reduce(0, +)) / Double(slice.count))
        }
        guard layout.efficiency > 0 else { return "\(layout.total) cores" }
        return "Performance \(mean(cores.prefix(layout.performance))), Efficiency \(mean(cores.dropFirst(layout.performance)))"
    }
}

/// A single fact in a small card of its own.
struct Fact: View {
    let label: String
    let value: String

    var body: some View {
        Card {
            Text(label).font(.panelNote).foregroundStyle(Palette.secondary)
            Text(value).font(.panelBody).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85).padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
    }
}
