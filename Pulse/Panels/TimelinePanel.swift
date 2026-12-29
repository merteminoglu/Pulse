import SwiftUI

/// Every metric on one time axis, with the apps that were running at the
/// moment pointed at: a spike in one row lines up with its cause in another.
struct TimelinePanel: View {
    let model: PanelModel

    private static let labelWidth: CGFloat = 84
    private static let valueWidth: CGFloat = 100

    private struct Lane: Identifiable {
        let metric: Metric
        let value: (Snapshot) -> Double?
        /// Full height, given the highest reading in range.
        let scale: (Double) -> Double
        let text: (Snapshot) -> String?
        let peak: (Double) -> String
        var id: Metric { metric }
    }

    private static let lanes: [Lane] = [
        Lane(metric: .cpu, value: { $0.cpu?.total }, scale: { _ in 100 },
             text: { $0.cpu.map { Fmt.percent($0.total) } }, peak: { "peak \(Fmt.percent($0))" }),
        Lane(metric: .gpu, value: { $0.gpu }, scale: { _ in 100 },
             text: { $0.gpu.map(Fmt.percent) }, peak: { "peak \(Fmt.percent($0))" }),
        Lane(metric: .memory, value: { $0.memory?.pressure }, scale: { _ in 100 },
             text: { $0.memory.map { Fmt.gb(UInt64($0.used)) } }, peak: { "pressure \(Fmt.percent($0))" }),
        Lane(metric: .disk, value: { $0.disk?.total }, scale: { max($0 * 1.08, 1_000_000) },
             text: { $0.disk.map { Fmt.rate($0.total) } }, peak: { "peak \(Fmt.rate($0))" }),
        Lane(metric: .network, value: { $0.network?.total }, scale: { max($0 * 1.08, 50_000) },
             text: { $0.network.map { Fmt.rate($0.total) } }, peak: { "peak \(Fmt.rate($0))" })
    ]

    var body: some View {
        let points = model.points
        let frame = model.timeframe
        let shown = model.shown(in: points)

        VStack(spacing: 0) {
            header(frame).padding(.horizontal, 8).padding(.top, 5).padding(.bottom, 10)
            Card(padding: EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)) {
                lanes(points: points, frame: frame, shown: shown)
            }
            TimeAxis(frame: frame)
                .padding(.leading, 12 + Self.labelWidth)
                .padding(.trailing, 12 + Self.valueWidth)
                .padding(.vertical, 5)
            Card { AppTable(model: model, time: model.cursorTime) }
            PanelFooter(link: .activityMonitor)
        }
    }

    private func header(_ frame: Timeframe) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.cursorTime.map { Fmt.clock($0, seconds: frame.range == .minute) } ?? "Now")
                    .font(.system(size: 18, weight: .semibold))
                    .monospacedDigit()
                Text(caption(frame)).font(.panelNote).foregroundStyle(Palette.secondary)
            }
            Spacer()
            if model.isPinned { PanelButton(title: "Back to Now") { model.unpin() } }
            RangePicker(model: model)
        }
        .frame(height: 38)
    }

    private func caption(_ frame: Timeframe) -> String {
        guard let time = model.cursorTime else { return model.notice ?? "Point at the timeline to look back" }
        let ago = Fmt.ago(frame.end - time)
        return model.isPinned ? "\(ago), pinned" : "\(ago). Click to pin"
    }

    private func lanes(points: [Snapshot], frame: Timeframe, shown: Snapshot?) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Busiest app").font(.panelNote).foregroundStyle(Palette.secondary)
                    .frame(width: Self.labelWidth, alignment: .leading)
                BusyRuns(runs: model.appHistory.busyRuns(frame.range, end: frame.end), frame: frame,
                         gaps: frame.gaps(in: points, minimumFraction: 0.18))
                Color.clear.frame(width: Self.valueWidth)
            }
            .frame(height: 42)
            ForEach(Self.lanes) { lane in
                Rectangle().fill(Palette.grid).frame(height: 0.5)
                LaneRow(model: model, title: lane.metric.title, isExpanded: model.expandedLane == lane.metric,
                        labelWidth: Self.labelWidth, valueWidth: Self.valueWidth) {
                    model.expandedLane = model.expandedLane == lane.metric ? nil : lane.metric
                } chart: {
                    let peak = points.reduce(0) { max($0, lane.value($1) ?? 0) }
                    HistoryChart(points: points, frame: frame,
                                 series: [ChartSeries(color: Palette.Drawn.color(for: lane.metric), value: lane.value)],
                                 maximum: lane.scale(peak), height: 34)
                } value: {
                    let peak = lane.metric == .memory
                        ? shown?.memory?.pressure ?? 0
                        : points.reduce(0) { max($0, lane.value($1) ?? 0) }
                    Text(shown.flatMap(lane.text) ?? Fmt.placeholder).font(.system(size: 14, weight: .semibold))
                    Text(lane.peak(peak)).font(.panelAxis).foregroundStyle(Palette.tertiary)
                }
                if model.expandedLane == lane.metric {
                    HStack(alignment: .top, spacing: 0) {
                        Group {
                            if lane.metric == .cpu { CoreLabels(layout: SystemInfo.coreLayout) } else { Color.clear.frame(height: 1) }
                        }
                        .frame(width: Self.labelWidth, alignment: .leading)
                        detail(lane.metric, points: points, frame: frame, shown: shown)
                        Color.clear.frame(width: Self.valueWidth, height: 1)
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 11)
                }
            }
        }
        // One scrub area across all lanes, so the line runs through every one.
        .overlay {
            Color.clear
                .scrubbing(model, pins: true)
                .padding(.leading, Self.labelWidth)
                .padding(.trailing, Self.valueWidth)
        }
    }

    @ViewBuilder
    private func detail(_ metric: Metric, points: [Snapshot], frame: Timeframe, shown: Snapshot?) -> some View {
        switch metric {
        case .cpu:
            CoreHistory(points: points, frame: frame, layout: SystemInfo.coreLayout)
        case .memory:
            MemoryBreakdown(memory: shown?.memory, isCompact: true)
        case .gpu:
            VStack(spacing: 0) {
                ValueRow(label: "Cores", value: SystemInfo.gpuCoreCount.map(String.init) ?? Fmt.placeholder)
                ValueRow(label: "Memory in use, now", value: model.store.gpu?.memoryInUse.map(Fmt.bytes) ?? Fmt.placeholder)
            }
        case .disk:
            VStack(spacing: 0) {
                ValueRow(label: "Read", value: shown?.disk.map { Fmt.rate($0.inbound) } ?? Fmt.placeholder)
                ValueRow(label: "Write", value: shown?.disk.map { Fmt.rate($0.outbound) } ?? Fmt.placeholder)
            }
        case .network:
            VStack(spacing: 0) {
                ValueRow(label: "Download", value: shown?.network.map { Fmt.rate($0.inbound) } ?? Fmt.placeholder)
                ValueRow(label: "Upload", value: shown?.network.map { Fmt.rate($0.outbound) } ?? Fmt.placeholder)
            }
        case .battery, .timeline:
            EmptyView()
        }
    }
}

/// Names the two groups of rows in `CoreHistory`.
private struct CoreLabels: View {
    let layout: CoreLayout

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(layout.efficiency > 0 ? "\(layout.performance) performance" : "\(layout.total) cores")
                .frame(height: CoreHistory.height(ofRows: layout.performance, in: layout) + 5, alignment: .topLeading)
            if layout.efficiency > 0 { Text("\(layout.efficiency) efficiency") }
        }
        .font(.panelNote)
        .foregroundStyle(Palette.secondary)
    }
}

private struct LaneRow<Chart: View, Value: View>: View {
    let model: PanelModel
    let title: String
    let isExpanded: Bool
    let labelWidth: CGFloat
    let valueWidth: CGFloat
    let toggle: () -> Void
    @ViewBuilder let chart: Chart
    @ViewBuilder let value: Value

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .frame(width: labelWidth, height: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Hides details" : "Shows details")
            chart
            VStack(alignment: .trailing, spacing: 1) { value }
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: valueWidth, alignment: .trailing)
                .accessibilityElement(children: .combine)
        }
        .frame(height: 48)
    }
}

/// Which app used the most CPU, stretch by stretch.
private struct BusyRuns: View {
    let runs: [BusyRun]
    let frame: Timeframe
    let gaps: [(start: Double, end: Double, isLeading: Bool)]

    private struct Block: Identifiable {
        let id: Int
        let app: AppSlice
        let x: CGFloat
        let width: CGFloat
    }

    var body: some View {
        GeometryReader { geometry in
            ForEach(Array(gaps.enumerated()), id: \.offset) { _, gap in
                Text(gap.isLeading ? "No history yet" : "No data")
                    .font(.panelAxis)
                    .foregroundStyle(Palette.tertiary)
                    .frame(width: (gap.end - gap.start) * geometry.size.width, height: 22)
                    .offset(x: gap.start * geometry.size.width)
            }
            ForEach(blocks(width: geometry.size.width)) { block in
                HStack(spacing: 4) {
                    AppIcon(bundlePath: block.app.bundlePath, size: 14)
                    if block.width >= 76 {
                        Text(block.app.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, block.width >= 76 ? 4 : 0)
                .frame(width: block.width, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.15)))
                .offset(x: block.x, y: 0)
                .accessibilityLabel(block.app.name)
            }
        }
        .frame(height: 22)
    }

    /// Short stretches are widened to fit an icon; one that would then cover
    /// its neighbour is left out.
    private func blocks(width: CGFloat) -> [Block] {
        var result: [Block] = []
        var end: CGFloat = -10
        for (index, run) in runs.enumerated() {
            var x = min(1, max(0, frame.fraction(run.start))) * width
            var w = min(1, max(0, frame.fraction(run.end))) * width - x
            if w < 20 {
                x = min(max(0, x + w / 2 - 10), width - 20)
                w = 20
            }
            guard x >= end + 2 else { continue }
            result.append(Block(id: index, app: run.app, x: x, width: w))
            end = x + w
        }
        return result
    }
}

private struct AppTable: View {
    let model: PanelModel
    let time: TimeInterval?

    var body: some View {
        let range = model.range
        let record = time.map { model.appHistory.record(at: $0, range: range) } ?? model.appHistory.records(.minute).last
        let perCore = model.prefs.cpuPerCore ? Double(SystemInfo.coreLayout.total) : 1

        VStack(spacing: 1) {
            HStack(spacing: 0) {
                Text(time.map { "Apps at \(Fmt.clock($0, seconds: range == .minute))" } ?? "Apps now")
                    .font(.panelTitle).monospacedDigit()
                Spacer()
                heading("CPU", 62)
                heading("Memory", 78)
                heading("Disk", 88)
            }
            .padding(.bottom, 4)
            if let record {
                ForEach(record.apps) { app in
                    AppRowButton(action: { model.store.inspectedID = app.id }) {
                        AppIcon(bundlePath: app.bundlePath)
                        Text(app.name).lineLimit(1).truncationMode(.middle)
                        UnidentifiedTag(identity: model.store.identities[app.id])
                        Spacer(minLength: 4)
                        HStack(spacing: 0) {
                            cell(app.cpu >= 0.05 ? Fmt.share(app.cpu * perCore) : nil, 62)
                            cell(Fmt.bytes(app.memory), 78)
                            cell(app.disk >= 1_000 ? Fmt.rate(app.disk) : nil, 88)
                        }
                    }
                    .padding(.horizontal, -6)
                }
            } else {
                Text(time == nil ? "Measuring" : "Pulse wasn't watching at this moment")
                    .font(.panelNote)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: Tokens.Panel.rowHeight)
            }
        }
        .font(.panelBody)
        .frame(minHeight: 24 + CGFloat(AppHistory.appsPerRecord) * (Tokens.Panel.rowHeight + 1), alignment: .top)
    }

    private func heading(_ text: String, _ width: CGFloat) -> some View {
        Text(text).font(.panelNote).foregroundStyle(Palette.secondary).frame(width: width, alignment: .trailing)
    }

    private func cell(_ text: String?, _ width: CGFloat) -> some View {
        Text(text ?? "–")
            .monospacedDigit()
            .foregroundStyle(text == nil ? Palette.tertiary : Color.primary)
            .lineLimit(1)
            .frame(width: width, alignment: .trailing)
    }
}
