import AppKit
import XCTest
@testable import Pulse

/// Bugs found in 1.1, one test each.
@MainActor
final class RegressionTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func wait(upTo seconds: TimeInterval, for condition: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { wait(0.05) }
    }

    private func makeStore() -> MetricsStore {
        let defaults = UserDefaults(suiteName: "PulseRegressionTests")!
        defaults.removePersistentDomain(forName: "PulseRegressionTests")
        addTeardownBlock { defaults.removePersistentDomain(forName: "PulseRegressionTests") }
        return MetricsStore(prefs: Prefs(defaults: defaults))
    }

    // MARK: - Alerts

    /// Asleep for an hour with the CPU busy on both ends is not two busy minutes.
    func testSleepDoesNotCountTowardsAnAlert() {
        var engine = AlertEngine()
        let busy = AlertReadings(cpu: 95)
        for t in 0..<60 { XCTAssertEqual(engine.evaluate(busy, enabled: [.cpu], now: Double(t)), []) }
        for t in 3_600..<3_700 { XCTAssertEqual(engine.evaluate(busy, enabled: [.cpu], now: Double(t)), [], "at \(t)") }
        XCTAssertFalse(engine.evaluate(busy, enabled: [.cpu], now: 3_721).isEmpty)
    }

    func testTurningAnAlertOffAndOnStartsItOver() {
        var engine = AlertEngine()
        let full = AlertReadings(diskAvailable: 5_000_000_000)
        XCTAssertEqual(engine.evaluate(full, enabled: [.diskSpace], now: 0).count, 1)
        XCTAssertEqual(engine.evaluate(full, enabled: [.diskSpace], now: 1).count, 0)
        engine.reset(except: [])
        XCTAssertEqual(engine.evaluate(full, enabled: [.diskSpace], now: 2).count, 1)
    }

    /// A dip during which another app is briefly ahead doesn't re-arm the alert.
    func testABusyAppIsReportedOnce() {
        var engine = AlertEngine()
        var fired: [Int] = []
        for t in 0..<1_200 {
            let dip = t % 400 == 399
            let top: (String, String, Double) = dip ? ("b", "B", 46) : ("a", "A", 60)
            if !engine.evaluate(AlertReadings(busiestApp: top), enabled: [.busyApp], now: Double(t)).isEmpty { fired.append(t) }
        }
        XCTAssertEqual(fired, [300])
    }

    func testAnAlertLeadsToWhatExplainsIt() {
        XCTAssertEqual(AlertDestination(AlertMessage(rule: .cpu, title: "", body: ""), time: 5), .timeline(5))
        XCTAssertEqual(AlertDestination(AlertMessage(rule: .memory, title: "", body: ""), time: 5), .timeline(5))
        XCTAssertEqual(AlertDestination(AlertMessage(rule: .busyApp, title: "", body: "", appID: "/a"), time: 5), .timeline(5))
        XCTAssertEqual(AlertDestination(AlertMessage(rule: .diskSpace, title: "", body: ""), time: 5), .disk)
        XCTAssertEqual(AlertDestination(AlertMessage(rule: .unidentifiedApp, title: "", body: "", appID: "/a"), time: 5), .app("/a"))
        for destination in [AlertDestination.timeline(5.25), .disk, .app("/a b.app")] {
            XCTAssertEqual(AlertDestination(userInfo: destination.userInfo), destination, "survives the trip through macOS")
        }
        XCTAssertNil(AlertDestination(userInfo: [:]))
    }

    func testAppsAreWatchedWhileTroubleBuilds() {
        let store = makeStore()
        let now = ContinuousClock.now
        store.prefs.setAlert(.cpu, on: true)
        XCTAssertFalse(store.watchesApps, "nothing extra while the Mac is calm")
        store.noteTrouble(AlertReadings(cpu: 95), now: now)
        XCTAssertTrue(store.watchesApps)
        store.noteTrouble(AlertReadings(cpu: 70), now: now + .seconds(10))
        XCTAssertTrue(store.watchesApps, "a short dip doesn't throw the reading away")
        store.noteTrouble(AlertReadings(cpu: 20), now: now + .seconds(60))
        XCTAssertFalse(store.watchesApps)
        store.noteTrouble(AlertReadings(cpu: 20, pressure: .warning), now: now + .seconds(61))
        XCTAssertFalse(store.watchesApps, "the memory alert is off")
    }

    // MARK: - Looking back

    private func store(from start: TimeInterval, to end: TimeInterval) -> MetricsStore {
        let store = makeStore()
        var history = MetricHistory()
        for t in stride(from: start, through: end, by: 5) { history.append(Snapshot(time: t, cpu: CPUPoint(user: 50, system: 5, cores: []))) }
        store.setHistory(history)
        return store
    }

    func testLookingBackPicksTheRangeThatFits() throws {
        let end = 800_000_000.0
        let model = PanelModel(store: store(from: end - 80_000, to: end))
        for (age, range) in [(0.0, HistoryRange.minute), (30, .minute), (300, .hour), (3_000, .hour), (20_000, .day)] {
            model.lookBack(to: end - age)
            XCTAssertEqual(model.range, range, "\(age) s ago")
            XCTAssertTrue(model.isPinned)
            XCTAssertEqual(try XCTUnwrap(model.cursorTime), end - age, accuracy: 0.01)
            XCTAssertNotNil(model.shown(in: model.points), "\(age) s ago")
            XCTAssertNil(model.notice)
        }
        model.unpin()
        XCTAssertEqual(model.range, .minute, "the user's own choice of range is untouched")
    }

    func testAMomentThatIsGoneIsSaidToBeGone() {
        let end = 800_000_000.0
        let model = PanelModel(store: store(from: end - 100, to: end))
        model.lookBack(to: end - 2_000)
        XCTAssertNil(model.cursor)
        XCTAssertNotNil(model.notice)
        model.unpin()
        XCTAssertNil(model.notice)
    }

    func testRightArrowEndsAtNow() {
        let end = 800_000_000.0
        let model = PanelModel(store: store(from: end - 100, to: end))
        model.step(1)
        XCTAssertNil(model.cursor, "there is nothing after now")
        model.step(-1)
        XCTAssertTrue(model.isPinned)
        model.step(1)
        XCTAssertFalse(model.isPinned, "back to live, not pinned to a moment that ages")
    }

    func testLongAgoReadsInHours() {
        XCTAssertEqual(Fmt.ago(3_600), "1 h ago")
        XCTAssertEqual(Fmt.ago(72_600), "20 h 10 min ago")
        XCTAssertEqual(Fmt.bytes(999_700_000), "1.0 GB")
        XCTAssertEqual(Fmt.rate(999_960), "1.0 MB/s")
    }

    func testHistoryOffKeepsNoLongAppHistory() {
        var history = AppHistory()
        history.keepsLongRanges = false
        for t in stride(from: 0.0, to: 300, by: 10) {
            history.append(time: t, apps: [AppSlice(id: "a", name: "A", bundlePath: nil, cpu: 50, memory: 0, disk: 0)])
        }
        XCTAssertFalse(history.records(.minute).isEmpty)
        XCTAssertTrue(history.records(.hour).isEmpty)
        XCTAssertTrue(history.records(.day).isEmpty)
    }

    // MARK: - Panels

    private func panel() -> NSWindow? { NSApp.windows.last { $0 is NSPanel && $0.isVisible && $0.level == .statusBar } }

    /// An alert can open a panel whose menu bar item is hidden.
    func testAHiddenItemsPanelOpensAndMeasures() throws {
        let store = makeStore()
        store.setVisibleMetrics([.cpu])
        let panels = PanelController(store: store)
        store.start()
        defer { store.stop(); panels.close() }
        XCTAssertNil(store.disk)
        panels.show(.disk, anchor: nil)
        let screen = try XCTUnwrap(NSScreen.main)
        XCTAssertTrue(screen.frame.contains(try XCTUnwrap(panel()).frame))
        wait(upTo: 4) { store.disk != nil }
        XCTAssertNotNil(store.disk, "the open panel's metric is measured")
        panels.close()
        XCTAssertNil(store.disk, "and no longer once it is closed")
    }

    func testTimelineOpensAtTheAlert() throws {
        let end = Date().timeIntervalSinceReferenceDate
        let store = store(from: end - 2_000, to: end)
        let panels = PanelController(store: store)
        defer { panels.close() }
        panels.show(.timeline, anchor: nil, at: end - 300)
        XCTAssertEqual(store.openPanel, .timeline)
        XCTAssertEqual(panels.shownMoment ?? 0, end - 300, accuracy: 0.01)
    }

    /// The details used to say an app had quit until its first reading was in.
    func testDetailsWaitForAReadingBeforeSayingAnAppIsGone() {
        let store = makeStore()
        store.setVisibleMetrics([.gpu])
        store.openPanel = .gpu
        store.inspectedID = "/no/such/app"
        XCTAssertFalse(store.inspectedWasRead)
        wait(upTo: 3) { store.inspectedWasRead }
        XCTAssertTrue(store.inspectedWasRead)
        XCTAssertNil(store.inspected)
        store.openPanel = nil
    }

    func testGPUListSurvivesALookAtTheDetails() {
        let store = makeStore()
        store.setVisibleMetrics([.gpu])
        store.openPanel = .gpu
        store.setRows([AppRow(id: "a", name: "A", bundlePath: nil, pid: 1, value: 5)], remainder: nil)
        store.inspectedID = "a"
        wait(0.6)
        XCTAssertFalse(store.rows.isEmpty)
        store.openPanel = nil
    }

    // MARK: - Menu bar

    /// A percentage not shown before used to cost as much as a whole tick.
    func testANewPercentageIsCheapToDraw() {
        func instructions() -> UInt64 {
            var usage = rusage_info_v4()
            _ = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
            }
            return usage.ri_instructions
        }
        var costs: [UInt64] = []
        for i in 0..<9 {
            _ = StatusItemImage.make(.rates(first: "\(i).7 KB/s", firstMark: "↑", second: "\(i).3 KB/s", secondMark: "↓"))
            let before = instructions()
            _ = StatusItemImage.make(.stat(label: "CPU", value: "\(300 + i)%"))
            costs.append(instructions() - before)
        }
        XCTAssertLessThan(costs.sorted()[4], 2_000_000, "\(costs)")
    }

    // MARK: - Samplers

    /// A shell that turns into another program with `exec` keeps its pid.
    func testAProgramThatReplacesItselfIsRenamed() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", "/bin/sleep 0.5; exec /bin/sleep 20"]
        try process.run()
        defer { process.terminate() }
        let pid = process.processIdentifier
        let sampler = ProcessSampler()
        let start = ContinuousClock.now
        usleep(150_000)
        sampler.detailAppID = "/bin/bash"
        _ = sampler.sample(now: start)
        _ = sampler.sample(now: start + .seconds(1))
        XCTAssertTrue(sampler.detail.contains { $0.id == pid }, "starts out as bash")
        usleep(900_000)
        sampler.detailAppID = "/bin/sleep"
        _ = sampler.sample(now: start + .seconds(2))    // learns the new name
        _ = sampler.sample(now: start + .seconds(3))
        XCTAssertTrue(sampler.detail.contains { $0.id == pid }, "and is sleep after exec")
    }

    /// Swapping the file of a running program must not lend it the new
    /// file's signature.
    func testAReplacedProgramIsNotTakenForItsReplacement() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = folder.appendingPathComponent("tool")
        let source = folder.appendingPathComponent("tool.c")
        try "#include <unistd.h>\nint main(void) { sleep(20); return 0; }".write(to: source, atomically: true, encoding: .utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/clang")
        compiler.arguments = [source.path, "-o", tool.path]
        try compiler.run()
        compiler.waitUntilExit()
        try XCTSkipIf(compiler.terminationStatus != 0, "no compiler")

        let process = Process()
        process.executableURL = tool
        try process.run()
        defer { process.terminate() }
        usleep(200_000)
        XCTAssertEqual(CodeIdentity.read(pid: process.processIdentifier).origin, .adHoc)

        try FileManager.default.removeItem(at: tool)
        try FileManager.default.copyItem(atPath: "/bin/ls", toPath: tool.path)
        let identity = CodeIdentity.read(pid: process.processIdentifier)
        XCTAssertEqual(identity.origin, .replaced)
        XCTAssertFalse(identity.signer.contains("Apple"), identity.signer)
        XCTAssertNil(identity.identifier)
        XCTAssertFalse(identity.isValid)
    }

    /// The parent may exit between opening the details and pressing Quit.
    func testAProcessIsTheSameWithoutItsParent() {
        let started = Date(timeIntervalSince1970: 1)
        let a = ProcessFacts(pid: 5, path: "/x", parent: "zsh (4)", started: started)
        XCTAssertTrue(a.isSameProcess(as: ProcessFacts(pid: 5, path: "/x", parent: "launchd (1)", started: started)))
        XCTAssertFalse(a.isSameProcess(as: ProcessFacts(pid: 5, path: "/x", parent: "zsh (4)", started: Date(timeIntervalSince1970: 2))))
    }

    /// Apple silicon reports percent, Intel milliampere hours.
    func testBatteryLevelOnBothKindsOfMac() {
        XCTAssertEqual(BatterySampler.level(current: 76, maximum: 100), 76)
        XCTAssertEqual(BatterySampler.level(current: 2_400, maximum: 4_800), 50)
        XCTAssertEqual(BatterySampler.level(current: 76, maximum: nil), 76)
        XCTAssertEqual(BatterySampler.level(current: 76, maximum: 0), 76)
    }

    func testUnknownPowerIsNotZero() {
        let unknown = BatteryPoint(level: 50, watts: nil), known = BatteryPoint(level: 50, watts: 8)
        XCTAssertNil((unknown + unknown).divided(by: 2).watts)
        XCTAssertEqual((known + known).divided(by: 2).watts, 8)
    }

    /// Traffic of virtual machines and tunnels passes the real interface too.
    func testVirtualInterfacesAreNotCountedTwice() {
        for name in ["vmenet0", "vmnet8", "vnic0", "feth100", "ipsec0", "ppp0", "tap0", "tun0", "pktap0"] {
            XCTAssertFalse(NetworkSampler.shouldIncludeInterface(name: name, flags: Int32(IFF_UP)), name)
        }
    }
}
