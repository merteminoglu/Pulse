import XCTest
@testable import Pulse

final class MetricHistoryTests: XCTestCase {
    private func snapshot(_ time: TimeInterval, gpu: Double?) -> Snapshot { Snapshot(time: time, gpu: gpu) }

    func testMinuteKeepsEveryTickForAMinute() {
        var history = MetricHistory()
        for t in 0..<200 { history.append(snapshot(Double(t), gpu: Double(t))) }
        XCTAssertEqual(history.minute.first?.time, 138)
        XCTAssertEqual(history.minute.last?.time, 199)
    }

    func testHourAveragesThirtySeconds() {
        var history = MetricHistory()
        for t in 0..<61 { history.append(snapshot(Double(t), gpu: t < 30 ? 10 : 50)) }
        let points = history.points(.hour)
        XCTAssertEqual(points[0].gpu, 10)
        XCTAssertEqual(points[1].gpu, 50)
        XCTAssertEqual(points[0].time, 14.5)
        XCTAssertEqual(points.last?.time, 60, "the line has to reach now")
    }

    func testMissingReadingsDontCountAsZero() {
        var history = MetricHistory()
        for t in 0..<31 { history.append(snapshot(Double(t), gpu: t % 2 == 0 ? 40 : nil)) }
        XCTAssertEqual(history.points(.hour)[0].gpu, 40)
    }

    func testLongRangesStayBounded() {
        var history = MetricHistory()
        for t in stride(from: 0.0, to: 200_000, by: 10) { history.append(snapshot(t, gpu: 1)) }
        XCTAssertLessThanOrEqual(history.points(.hour).count, 124)
        XCTAssertLessThanOrEqual(history.points(.day).count, 148)
        XCTAssertGreaterThanOrEqual(history.points(.day).count, 144)
    }

    func testPointsAreInOrder() {
        var history = MetricHistory()
        for t in 0..<5_000 { history.append(snapshot(Double(t), gpu: 1)) }
        for range in HistoryRange.allCases {
            let times = history.points(range).map(\.time)
            XCTAssertEqual(times, times.sorted())
            XCTAssertEqual(Set(times).count, times.count)
        }
    }

    func testClockSetBackStartsOver() {
        var history = MetricHistory()
        history.append(snapshot(1_000, gpu: 1))
        history.append(snapshot(500, gpu: 2))
        XCTAssertEqual(history.minute.map(\.time), [500])
        XCTAssertEqual(history.points(.hour).map(\.time), [500])
    }

    func testTurningLongRangesOffForgetsThem() {
        var history = MetricHistory()
        for t in 0..<100 { history.append(snapshot(Double(t), gpu: 1)) }
        history.keepsLongRanges = false
        history.append(snapshot(100, gpu: 1))
        XCTAssertEqual(history.points(.day).count, 1)
        XCTAssertFalse(history.minute.isEmpty)
    }

    func testCoresAreAveragedOneByOne() {
        var history = MetricHistory()
        for t in 0..<31 {
            let cores: [Float] = t % 2 == 0 ? [0, 100] : [100, 100]
            history.append(Snapshot(time: Double(t), cpu: CPUPoint(user: 50, system: 0, cores: cores)))
        }
        XCTAssertEqual(history.points(.hour)[0].cpu?.cores, [50, 100])
    }
}

final class TimeframeTests: XCTestCase {
    func testFractions() {
        let frame = Timeframe(range: .minute, end: 100, interval: 1)
        XCTAssertEqual(frame.fraction(40), 0)
        XCTAssertEqual(frame.fraction(100), 1)
        XCTAssertEqual(frame.time(0.5), 70)
    }

    func testLongIntervalsAreNotGaps() {
        let frame = Timeframe(range: .minute, end: 100, interval: 10)
        let points = stride(from: 40.0, through: 100, by: 10).map { Snapshot(time: $0) }
        XCTAssertTrue(frame.gaps(in: points, minimumFraction: 0).isEmpty)
    }

    func testFindsLeadingAndInnerGaps() {
        let frame = Timeframe(range: .minute, end: 100, interval: 1)
        let points = [60, 61, 62, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100].map { Snapshot(time: Double($0)) }
        let gaps = frame.gaps(in: points, minimumFraction: 0.2)
        XCTAssertEqual(gaps.map(\.isLeading), [true, false])
        XCTAssertEqual(gaps[1].start, frame.fraction(62))
    }

    func testNearestRespectsTolerance() {
        let points = [Snapshot(time: 10), Snapshot(time: 20)]
        XCTAssertEqual(points.nearest(to: 12, tolerance: 5)?.time, 10)
        XCTAssertNil(points.nearest(to: 40, tolerance: 5))
        XCTAssertNil([Snapshot]().nearest(to: 1, tolerance: 5))
    }

    func testNiceMaximum() {
        XCTAssertEqual(HistoryChart.niceMaximum(37, atLeast: 1), 50)
        XCTAssertEqual(HistoryChart.niceMaximum(100, atLeast: 1), 100)
        XCTAssertEqual(HistoryChart.niceMaximum(0, atLeast: 10_000), 10_000)
        XCTAssertEqual(HistoryChart.niceMaximum(1_100_000, atLeast: 1), 2_000_000)
    }
}

final class AppHistoryTests: XCTestCase {
    private func app(_ id: String, cpu: Double, memory: UInt64 = 1) -> AppSlice {
        AppSlice(id: id, name: id, bundlePath: nil, cpu: cpu, memory: memory, disk: 0)
    }

    func testKeepsTheHeaviestApps() {
        var history = AppHistory()
        history.append(time: 1, apps: (0..<20).map { app("a\($0)", cpu: Double($0)) })
        XCTAssertEqual(history.records(.minute)[0].apps.map(\.id), ["a19", "a18", "a17", "a16", "a15"])
    }

    func testAnAppMissingFromSomeReadingsIsAveragedOverAll() {
        var history = AppHistory()
        history.append(time: 1, apps: [app("a", cpu: 60)])
        history.append(time: 11, apps: [app("b", cpu: 10)])
        history.append(time: 31, apps: [app("b", cpu: 10)])
        let first = history.records(.hour)[0]
        XCTAssertEqual(first.apps.first { $0.id == "a" }?.cpu, 30)
        XCTAssertEqual(first.apps.first { $0.id == "b" }?.cpu, 5)
    }

    func testRecordAtRespectsRange() {
        var history = AppHistory()
        history.append(time: 100, apps: [app("a", cpu: 1)])
        XCTAssertNotNil(history.record(at: 108, range: .minute))
        XCTAssertNil(history.record(at: 130, range: .minute))
        history.append(time: 110, apps: [app("b", cpu: 1)])
        XCTAssertEqual(history.record(at: 101, range: .minute)?.time, 110, "a reading covers the time before it")
    }

    func testBusyRunsJoinAndSkipIdle() {
        var history = AppHistory()
        for (time, id, cpu) in [(0.0, "a", 50.0), (10, "a", 60), (20, "b", 2), (30, "b", 40), (40, "b", 40)] {
            history.append(time: time, apps: [app(id, cpu: cpu)])
        }
        let runs = history.busyRuns(.minute, end: 41)
        XCTAssertEqual(runs.map(\.app.id), ["a", "b"])
        XCTAssertEqual(runs.map(\.start), [-1, 20])
        XCTAssertEqual(runs.map(\.end), [10, 40])
    }
}
