import SwiftUI

/// Two opposite rates over time: the shared top half of Disk and Network.
private struct RateCard: View {
    let model: PanelModel
    let title: String
    let subtitle: String
    let color: NSColor
    let labels: (inbound: String, outbound: String)
    let floor: Double
    let rates: (Snapshot) -> RatePoint?

    var body: some View {
        let points = model.points
        let frame = model.timeframe
        let shown = model.shown(in: points).flatMap(rates)
        let peak = points.reduce(0) { max($0, rates($1)?.inbound ?? 0) }

        Card {
            PanelHeader(model: model, title: title, subtitle: subtitle)
            HStack(spacing: 22) {
                if let shown {
                    figure(shown.inbound, labels.inbound, Color(nsColor: color))
                    figure(shown.outbound, labels.outbound, Palette.neutral)
                } else {
                    NoReading(isLive: model.cursor == nil)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 38)
            .padding(.top, 7)
            HistoryChart(
                points: points, frame: frame,
                series: [ChartSeries(color: color, fill: 0.24) { rates($0)?.inbound }],
                mirrored: ChartSeries(color: Palette.Drawn.neutral, fill: 0.4) { rates($0)?.outbound },
                maximum: HistoryChart.niceMaximum(peak, atLeast: floor), label: Fmt.rate)
                .scrubbing(model)
                .padding(.top, 9)
            TimeAxis(frame: frame).padding(.top, 4)
        }
    }

    private func figure(_ value: Double, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Figure(Fmt.rate(value), size: .medium)
            HStack(spacing: 5) {
                Swatch(color: color)
                Text(label).font(.panelNote).foregroundStyle(Palette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct DiskPanel: View {
    let model: PanelModel

    var body: some View {
        let store = model.store
        let volume = store.volume
        VStack(spacing: Tokens.Panel.cardGap) {
            RateCard(model: model, title: "Disk",
                     subtitle: (store.disk?.deviceCount ?? 1) > 1 ? "All disks" : volume?.name ?? "",
                     color: Palette.Drawn.disk, labels: ("Read", "Write"), floor: 100_000) { $0.disk }
            Card {
                CardTitle(title: volume.map { "\(Fmt.bytes(UInt64(max(0, $0.available)))) available" } ?? "Startup disk",
                          note: volume.map { "of \(Fmt.bytes(UInt64($0.total)))" } ?? "")
                    .padding(.bottom, 8)
                Meter(fraction: volume?.usedFraction ?? 0, color: Palette.disk)
            }
            Card {
                AppList(model: model, note: "Read and write", color: Palette.disk, format: Fmt.rate)
            }
            PanelFooter(link: .storage)
        }
    }
}

struct NetworkPanel: View {
    let model: PanelModel

    var body: some View {
        let sample = model.store.network
        let primary = sample?.primary
        VStack(spacing: Tokens.Panel.cardGap) {
            RateCard(model: model, title: "Network", subtitle: subtitle(primary),
                     color: Palette.Drawn.network, labels: ("Download", "Upload"), floor: 10_000) { $0.network }
            Card {
                Text("Since Pulse opened").font(.panelTitle).padding(.bottom, 4)
                ValueRow(label: "Downloaded", value: sample.map { Fmt.bytes($0.sessionRx) } ?? Fmt.placeholder)
                ValueRow(label: "Uploaded", value: sample.map { Fmt.bytes($0.sessionTx) } ?? Fmt.placeholder)
            }
            Card {
                Text("Connection").font(.panelTitle).padding(.bottom, 4)
                ValueRow(label: "Interface", value: primary?.bsdName ?? Fmt.placeholder)
                ValueRow(label: "Local IP", value: primary?.localIPv4 ?? Fmt.placeholder, isSelectable: true)
                if let speed = primary?.linkSpeedMbps {
                    ValueRow(label: "Link speed", value: "\(speed) Mbps")
                }
            }
            PanelFooter(link: .network)
        }
    }

    private func subtitle(_ info: InterfaceInfo?) -> String {
        switch info?.kind {
        case .wifi: return info?.ssid ?? "Wi-Fi"
        case .ethernet: return "Ethernet"
        case .other: return info?.bsdName ?? ""
        case nil: return "Not connected"
        }
    }
}

struct BatteryPanel: View {
    let model: PanelModel

    var body: some View {
        let points = model.points
        let frame = model.timeframe
        let shown = model.shown(in: points)?.battery
        let live = model.store.battery
        let peak = points.reduce(0) { max($0, $1.battery?.watts ?? 0) }

        VStack(spacing: Tokens.Panel.cardGap) {
            Card {
                PanelHeader(model: model, title: "Battery", subtitle: live.map(status) ?? "")
                HStack(alignment: .lastTextBaseline) {
                    if let shown {
                        Figure(Fmt.percent(shown.level))
                        Spacer()
                        if model.cursor == nil, let remaining = live.flatMap(remaining) {
                            Text(remaining).font(.panelNote).monospacedDigit().foregroundStyle(Palette.secondary)
                        }
                    } else {
                        NoReading(isLive: model.cursor == nil)
                    }
                }
                .padding(.top, 5)
                Meter(fraction: (shown?.level ?? 0) / 100, color: Palette.battery).padding(.top, 8)
            }
            Card {
                CardTitle(title: "Power", note: shown.map { Fmt.watts($0.watts) } ?? "")
                HistoryChart(points: points, frame: frame,
                             series: [ChartSeries(color: Palette.Drawn.battery) { $0.battery?.watts }],
                             maximum: HistoryChart.niceMaximum(peak, atLeast: 5), height: 72) { "\(Int($0)) W" }
                    .scrubbing(model)
                    .padding(.top, 9)
                TimeAxis(frame: frame).padding(.top, 4)
            }
            Card {
                AppList(model: model, note: "Processor power", color: Palette.battery, format: Fmt.watts)
            }
            if let cycles = live?.cycles {
                Card { ValueRow(label: "Charge cycles", value: "\(cycles)") }
            }
            PanelFooter(link: .battery)
        }
    }

    private func status(_ sample: BatterySample) -> String {
        switch sample.state {
        case .onBattery: return "On battery"
        case .charging: return "Charging"
        case .pluggedIn: return "Plugged in"
        case .charged: return "Charged"
        }
    }

    private func remaining(_ sample: BatterySample) -> String? {
        guard let minutes = sample.minutesRemaining else { return nil }
        return sample.state == .charging ? "\(Fmt.minutes(minutes)) until full" : "\(Fmt.minutes(minutes)) left"
    }
}
