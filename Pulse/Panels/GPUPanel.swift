import SwiftUI

struct GPUPanel: View {
    let model: PanelModel

    var body: some View {
        let points = model.points
        let frame = model.timeframe
        let shown = model.shown(in: points)?.gpu
        let live = model.store.gpu

        VStack(spacing: Tokens.Panel.cardGap) {
            Card {
                PanelHeader(model: model, title: "GPU", subtitle: SystemInfo.gpuCoreCount.map { "\($0) cores" } ?? "")
                HStack(alignment: .lastTextBaseline) {
                    if let shown {
                        Figure(Fmt.percent(shown))
                        Spacer()
                        if model.cursor == nil, let renderer = live?.renderer, let tiler = live?.tiler {
                            Text("Renderer \(Fmt.percent(renderer))   Tiler \(Fmt.percent(tiler))")
                                .font(.panelNote).monospacedDigit().foregroundStyle(Palette.secondary)
                        }
                    } else {
                        NoReading(isLive: model.cursor == nil)
                    }
                }
                .padding(.top, 5)
                HistoryChart(points: points, frame: frame,
                             series: [ChartSeries(color: Palette.Drawn.gpu) { $0.gpu }],
                             maximum: 100, label: Fmt.percent)
                    .scrubbing(model)
                    .padding(.top, 9)
                TimeAxis(frame: frame).padding(.top, 4)
            }
            if let memory = live?.memoryInUse {
                Card { ValueRow(label: "Memory in use", value: Fmt.bytes(memory)) }
            }
            Card {
                AppList(model: model, note: "Share of GPU time", color: Palette.gpu, maximum: 100, format: Fmt.share)
            }
            PanelFooter(link: .activityMonitor)
        }
    }
}
