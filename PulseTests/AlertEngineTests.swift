import XCTest
@testable import Pulse

final class AlertEngineTests: XCTestCase {
    private func run(_ engine: inout AlertEngine, _ readings: AlertReadings, _ rule: AlertRule, from: Int, to: Int) -> [Int] {
        (from..<to).filter { !engine.evaluate(readings, enabled: [rule], now: Double($0)).isEmpty }
    }

    func testCPUFiresOnceAfterTwoMinutes() {
        var engine = AlertEngine()
        XCTAssertEqual(run(&engine, AlertReadings(cpu: 95), .cpu, from: 0, to: 600), [120])
    }

    func testADipStartsTheClockAgain() {
        var engine = AlertEngine()
        XCTAssertEqual(run(&engine, AlertReadings(cpu: 95), .cpu, from: 0, to: 100), [])
        XCTAssertEqual(run(&engine, AlertReadings(cpu: 85), .cpu, from: 100, to: 101), [])
        XCTAssertEqual(run(&engine, AlertReadings(cpu: 95), .cpu, from: 101, to: 300), [221])
    }

    func testRearmsOnlyAfterClearlyEnding() {
        var engine = AlertEngine()
        _ = run(&engine, AlertReadings(cpu: 95), .cpu, from: 0, to: 121)
        _ = run(&engine, AlertReadings(cpu: 80), .cpu, from: 121, to: 130)
        XCTAssertEqual(run(&engine, AlertReadings(cpu: 95), .cpu, from: 130, to: 400), [])
        _ = run(&engine, AlertReadings(cpu: 20), .cpu, from: 400, to: 401)
        XCTAssertEqual(run(&engine, AlertReadings(cpu: 95), .cpu, from: 401, to: 700), [521])
    }

    func testBusyAppRestartsWhenAnotherAppTakesOver() {
        var engine = AlertEngine()
        XCTAssertEqual(run(&engine, AlertReadings(busiestApp: ("a", "A", 80)), .busyApp, from: 0, to: 200), [])
        XCTAssertEqual(run(&engine, AlertReadings(busiestApp: ("b", "B", 80)), .busyApp, from: 200, to: 600), [500])
    }

    func testDiskSpaceFiresAtOnceAndNotAgain() {
        var engine = AlertEngine()
        XCTAssertEqual(run(&engine, AlertReadings(diskAvailable: 7_000_000_000), .diskSpace, from: 0, to: 50), [0])
        XCTAssertEqual(run(&engine, AlertReadings(diskAvailable: 11_000_000_000), .diskSpace, from: 50, to: 60), [])
        XCTAssertEqual(run(&engine, AlertReadings(diskAvailable: 9_000_000_000), .diskSpace, from: 60, to: 70), [])
    }

    func testUnidentifiedAppIsReportedOncePerPath() {
        var engine = AlertEngine()
        let readings = AlertReadings(unidentifiedApps: [("x", "x", "/tmp/x")])
        XCTAssertEqual(run(&engine, readings, .unidentifiedApp, from: 0, to: 5), [0])
    }

    func testDisabledRulesStayQuiet() {
        var engine = AlertEngine()
        let readings = AlertReadings(cpu: 100, pressure: .critical, diskAvailable: 0)
        for t in 0..<400 { XCTAssertEqual(engine.evaluate(readings, enabled: [], now: Double(t)), []) }
    }
}
