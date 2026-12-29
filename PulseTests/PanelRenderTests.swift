import AppKit
import SwiftUI
import XCTest
@testable import Pulse

/// Lays every panel out with fixed data. Set PULSE_RENDER_DIR to keep the
/// pictures: `TEST_RUNNER_PULSE_RENDER_DIR=/tmp/pulse Scripts/test.sh -only-testing:PulseTests/PanelRenderTests`
@MainActor
final class PanelRenderTests: XCTestCase {
    private let gb = 1_073_741_824.0
    private let end = (Date().timeIntervalSinceReferenceDate - 5).rounded(.down)

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: "PulseRenderTests")
        super.tearDown()
    }

    private func makeStore() -> MetricsStore {
        let defaults = UserDefaults(suiteName: "PulseRenderTests")!
        defaults.removePersistentDomain(forName: "PulseRenderTests")
        let store = MetricsStore(prefs: Prefs(defaults: defaults))

        func wave(_ t: Double, _ seed: Double) -> Double { (sin(t / 3.1 + seed) + sin(t / 1.3 + seed * 2) + 2) / 4 }
        func at(_ t: Double) -> Snapshot {
            let age = end - t
            let build = age < 37 || (age > 960 && age < 1_290) || (age > 2_100 && age < 2_470) ? 1.0 : 0
            let fetch = age > 42 && age < 53 ? 1.0 : 0
            let user = 6 + 4 * wave(t, 1) + build * (62 + 8 * wave(t, 2)) + fetch * 14
            let system = 3 + 2 * wave(t, 3) + build * 10 + fetch * 8
            let total = user + system
            let cores = (0..<8).map { i in Float(min(100, max(0, total * (i < 4 ? 0.7 : 1.4) + 20 * (wave(t, Double(i)) - 0.5)))) }
            return Snapshot(
                time: t, cpu: CPUPoint(user: user, system: system, cores: cores), gpu: 4 + 6 * wave(t, 4) + build * 6,
                memory: MemoryPoint(app: (5.4 + build * 2) * gb, wired: 2.3 * gb, compressed: 1.5 * gb, swap: 4e8, pressure: 24 + build * 12),
                disk: RatePoint(inbound: 2e5 * wave(t, 5) + build * 3e7 * wave(t, 6), outbound: 1e5 + fetch * 2e8 + build * 2e7 * wave(t, 7)),
                network: RatePoint(inbound: 5e3 * wave(t, 8) + fetch * 3.7e7, outbound: 2e3 * wave(t, 9) + fetch * 1e6),
                battery: BatteryPoint(level: 76, watts: 4 + wave(t, 10) + build * 17))
        }
        var history = MetricHistory()
        var apps = AppHistory()
        let chrome = "/Applications/Google Chrome.app", xcode = "/Applications/Xcode.app", terminal = "/System/Applications/Utilities/Terminal.app"
        for t in stride(from: end - 86_000, to: end - 3_700, by: 60) where end - t < 28_000 || end - t > 56_000 { history.append(at(t)) }
        for t in stride(from: end - 3_700, to: end - 62, by: 5) { history.append(at(t)) }
        for t in stride(from: end - 62, through: end, by: 1) { history.append(at(t)) }
        for t in stride(from: end - 3_700, through: end, by: 10) {
            let s = at(t), busy = s.cpu!.user > 50
            apps.append(time: t, apps: [
                AppSlice(id: xcode, name: "Xcode", bundlePath: xcode, cpu: busy ? 66 : 0.5, memory: UInt64((busy ? 5.0 : 1.7) * 1e9), disk: busy ? 4.4e7 : 0),
                AppSlice(id: terminal, name: "Terminal", bundlePath: terminal, cpu: s.network!.inbound > 1e6 ? 13 : 0.5, memory: 170_000_000, disk: s.network!.inbound > 1e6 ? 1.5e8 : 0),
                AppSlice(id: chrome, name: "Google Chrome", bundlePath: chrome, cpu: 2.3, memory: 1_300_000_000, disk: 2e6),
                AppSlice(id: "/usr/local/bin/helperd", name: "helperd", bundlePath: nil, cpu: 0.5, memory: 31_000_000, disk: 0),
                AppSlice(id: "/System/Applications/Music.app", name: "Music", bundlePath: "/System/Applications/Music.app", cpu: 0.6, memory: 240_000_000, disk: 0)
            ])
        }
        let last = history.last!
        store.fill(
            cpu: CPUSample(user: last.cpu!.user, system: last.cpu!.system, perCore: last.cpu!.cores.map(Double.init), load: LoadAverage(one: 6.72, five: 5.63, fifteen: 4.37)),
            gpu: GPUSample(utilization: last.gpu!, renderer: 9, tiler: 4, memoryInUse: 827_000_000),
            memory: MemorySample(total: UInt64(16 * gb), app: UInt64(7.4 * gb), wired: UInt64(2.3 * gb), compressed: UInt64(1.5 * gb), swapUsed: 400_000_000, pressure: .normal, pressurePercent: 36),
            disk: DiskSample(readPerSec: last.disk!.inbound, writePerSec: last.disk!.outbound, deviceCount: 1),
            network: NetworkSample(rxPerSec: 7_000, txPerSec: 2_000, sessionRx: 3_400_000_000, sessionTx: 212_000_000,
                                   primary: InterfaceInfo(bsdName: "en0", kind: .wifi, ssid: nil, localIPv4: "192.168.1.10", linkSpeedMbps: 1200)),
            battery: BatterySample(level: 76, state: .onBattery, minutesRemaining: 435, systemWatts: 21.6, cycles: 144),
            volume: VolumeInfo(name: "Macintosh HD", available: 298_800_000_000, total: 494_400_000_000),
            history: history, appHistory: apps,
            rows: [("Xcode", xcode, 66.0), ("Google Chrome", chrome, 2.3), ("Music", "/System/Applications/Music.app", 0.6), ("Terminal", terminal, 0.5), ("helperd", nil, 0.5)]
                .map { AppRow(id: $0.1 ?? $0.0, name: $0.0, bundlePath: $0.1, pid: 1, value: $0.2) },
            remainder: 12)
        return store
    }

    private func render(_ view: some View, name: String, width: CGFloat, dark: Bool) throws -> NSSize {
        let hosting = NSHostingView(rootView: view.background(dark ? Color(red: 0.125, green: 0.137, blue: 0.15) : Color(red: 0.89, green: 0.9, blue: 0.91)))
        hosting.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: NSRect(x: -5_000, y: -5_000, width: width, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        let size = hosting.fittingSize
        hosting.setFrameSize(size)
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        if let dir = ProcessInfo.processInfo.environment["PULSE_RENDER_DIR"] {
            let scale = 2.0
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(dark ? "dark" : "light").png"))
        }
        window.close()
        return size
    }

    func testEveryPanelLaysOut() throws {
        let store = makeStore()
        let model = PanelModel(store: store)
        model.uptime = { 3 * 86_400 + 4 * 3_600 + 12 * 60 }
        let units: [Metric: Double] = [.memory: 7.5e7, .disk: 6.6e5, .battery: 0.18]
        let rows = store.rows
        for dark in [true, false] {
            for metric in Metric.allCases {
                let unit = units[metric] ?? 1
                store.setRows(rows.map { AppRow(id: $0.id, name: $0.name, bundlePath: $0.bundlePath, pid: 1, value: $0.value * unit) },
                              remainder: metric == .cpu || metric == .disk ? 12 * unit : nil)
                let size = try render(PanelContent(metric: metric, model: model), name: metric.rawValue,
                                      width: Tokens.Panel.width(for: metric), dark: dark)
                XCTAssertEqual(size.width, Tokens.Panel.width(for: metric), "\(metric)")
                XCTAssertLessThan(size.height, 800, "\(metric) is taller than a 13-inch screen")
                XCTAssertGreaterThan(size.height, 200, "\(metric)")
            }
        }
    }

    func testTimelineLookingBack() throws {
        let store = makeStore()
        let model = PanelModel(store: store)
        model.expandedLane = .cpu
        model.togglePin(at: 0.22)
        XCTAssertEqual(model.shown(in: model.points).map { ($0.time - end).rounded() }, -47)
        let size = try render(PanelContent(metric: .timeline, model: model), name: "timeline-back", width: 500, dark: true)
        XCTAssertGreaterThan(size.height, 500)

        model.expandedLane = nil
        model.range = .day
        XCTAssertNil(model.cursor, "changing the range returns to now")
        _ = try render(PanelContent(metric: .timeline, model: model), name: "timeline-day", width: 500, dark: true)
    }

    func testTimelineFromAnAlert() throws {
        let store = makeStore()
        let model = PanelModel(store: store)
        model.lookBack(to: end - 1_000)
        XCTAssertEqual(model.range, .hour)
        _ = try render(PanelContent(metric: .timeline, model: model), name: "timeline-alert", width: 500, dark: true)
        model.lookBack(to: end - 200_000)
        XCTAssertNotNil(model.notice)
        _ = try render(PanelContent(metric: .timeline, model: model), name: "timeline-gone", width: 500, dark: true)
    }

    func testChartsHoldStillWhileLookingBack() {
        let store = makeStore()
        let model = PanelModel(store: store)
        model.hover(at: 0.5)
        let frame = model.timeframe
        store.setVisibleMetrics([.cpu])
        store.start()
        store.stop()
        XCTAssertGreaterThan(store.history.last!.time, end)
        XCTAssertEqual(model.timeframe, frame)
        model.hoverEnded()
        XCTAssertNil(model.cursor)
        XCTAssertNotEqual(model.timeframe, frame)
    }

    func testInspectorLaysOut() throws {
        let store = makeStore()
        store.inspectedID = "/System/Library/CoreServices/Finder.app"
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier ?? getpid()
        let last = store.history.last!
        store.fill(cpu: store.cpu!, gpu: store.gpu!, memory: store.memory!, disk: store.disk!, network: store.network!, battery: store.battery!,
                   volume: store.volume!, history: store.history, appHistory: store.appHistory, rows: store.rows, remainder: nil,
                   inspected: AppUsage(id: store.inspectedID!, name: "Finder", bundlePath: store.inspectedID, mainPID: finder, cpuPercent: last.cpu!.user, memoryBytes: 186_000_000, processCount: 2),
                   processes: [ProcessUsage(id: finder, name: "Finder", cpuPercent: 12, memoryBytes: 180_000_000), ProcessUsage(id: 999, name: "QuickLookUIService", cpuPercent: 1, memoryBytes: 6_000_000)])
        let size = try render(PanelContent(metric: .cpu, model: PanelModel(store: store)), name: "inspector", width: 320, dark: true)
        XCTAssertEqual(size.width, 320)
    }

    func testSettingsLayOut() throws {
        let store = makeStore()
        for pane in SettingsView.Pane.allCases {
            let size = try render(SettingsView(store: store, options: .shared, pane: pane), name: "settings-\(pane)", width: 700, dark: true)
            XCTAssertEqual(size.width, 700)
        }
    }

    func testMenuBarStyles() throws {
        let store = makeStore()
        for (style, name) in [(MenuBarStyle.number, "number"), (.graph, "graph"), (.bar, "bar")] {
            for metric in Metric.allCases { store.prefs.setStyle(style, for: metric) }
            let row = HStack(spacing: 14) {
                ForEach(Metric.allCases) { metric in
                    Image(nsImage: StatusItemImage.make(StatusItemContent(metric: metric, store: store))).renderingMode(.template)
                }
            }.padding(8)
            _ = try render(row, name: "menubar-\(name)", width: 400, dark: true)
        }
        XCTAssertEqual(StatusItemContent.logShare(500), 0)
        XCTAssertEqual(StatusItemContent.logShare(1_000_000), 50, accuracy: 0.01)
        XCTAssertEqual(StatusItemContent.logShare(1e12), 100)
    }
}
