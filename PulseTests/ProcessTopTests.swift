import XCTest
@testable import Pulse

/// Pins the ordering of the top-N selection against a full sort (the
/// original implementation): value descending, ties by name ascending.
final class ProcessTopTests: XCTestCase {
    private func referenceByCPU(_ list: [AppUsage], limit: Int) -> [AppUsage] {
        Array(list.sorted {
            if $0.cpuPercent != $1.cpuPercent { return $0.cpuPercent > $1.cpuPercent }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }.prefix(limit))
    }

    private func referenceByMemory(_ list: [AppUsage], limit: Int) -> [AppUsage] {
        Array(list.sorted {
            if $0.memoryBytes != $1.memoryBytes { return $0.memoryBytes > $1.memoryBytes }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }.prefix(limit))
    }

    /// Twelve entries, six at 0% CPU, distinct names, some memory ties.
    private let fixture: [AppUsage] = {
        let rows: [(String, Double, UInt64)] = [
            ("Safari", 12.5, 900), ("kernel_task", 0, 2_000), ("Mail", 3.0, 400),
            ("WindowServer", 25.0, 1_200), ("bird", 0, 50), ("Finder", 0.4, 300),
            ("cloudd", 0, 400), ("Xcode", 3.0, 3_000), ("app10", 0, 100),
            ("app2", 0, 100), ("Pulse", 0.9, 30), ("zsh", 0, 10),
        ]
        return rows.enumerated().map { i, row in
            AppUsage(id: "/\(row.0)", name: row.0, bundlePath: nil, mainPID: pid_t(100 + i), cpuPercent: row.1, memoryBytes: row.2)
        }
    }()

    func testTopByCPUMatchesFullSort() {
        XCTAssertEqual(ProcessSampler.top(fixture, limit: 5, by: \.cpuPercent), referenceByCPU(fixture, limit: 5))
    }

    func testTopByMemoryMatchesFullSort() {
        XCTAssertEqual(ProcessSampler.top(fixture, limit: 5) { Double($0.memoryBytes) }, referenceByMemory(fixture, limit: 5))
    }

    func testLimitLargerThanList() {
        let top = ProcessSampler.top(fixture, limit: 50, by: \.cpuPercent)
        XCTAssertEqual(top.count, 12)
        XCTAssertEqual(top, referenceByCPU(fixture, limit: 50))
        XCTAssertEqual(ProcessSampler.top(fixture, limit: 50) { Double($0.memoryBytes) }, referenceByMemory(fixture, limit: 50))
    }

    func testEmptyList() {
        XCTAssertEqual(ProcessSampler.top([], limit: 5, by: \.cpuPercent), [])
        XCTAssertEqual(ProcessSampler.top([], limit: 5) { Double($0.memoryBytes) }, [])
    }

    func testAllTiedOrdersByName() {
        let tied = fixture.map {
            AppUsage(id: $0.id, name: $0.name, bundlePath: nil, mainPID: $0.mainPID, cpuPercent: 0, memoryBytes: 1)
        }
        XCTAssertEqual(ProcessSampler.top(tied, limit: 3, by: \.cpuPercent), referenceByCPU(tied, limit: 3))
        XCTAssertEqual(ProcessSampler.top(tied, limit: 3) { Double($0.memoryBytes) }, referenceByMemory(tied, limit: 3))
    }
}

/// Against the running system: the test host itself has to show up.
final class ProcessSamplerTests: XCTestCase {
    func testFirstReadingIsABaseline() {
        XCTAssertNil(ProcessSampler().sample(now: .now))
    }

    func testReportsThisProcessWithItsWork() throws {
        let sampler = ProcessSampler()
        let me = try XCTUnwrap(ProcessSampler.executablePath(getpid()))
        let id = try XCTUnwrap(AppGrouping.bundlePath(forExecutable: me))
        sampler.detailAppID = id
        _ = sampler.sample(now: .now)
        let end = Date().addingTimeInterval(0.3)
        var x = 0.0
        while Date() < end { x += sin(x) }
        let apps = try XCTUnwrap(sampler.sample(now: .now))
        let app = try XCTUnwrap(apps.first { $0.id == id })
        XCTAssertEqual(app.name, "Pulse")
        XCTAssertGreaterThan(app.cpuPercent, 50)
        XCTAssertGreaterThan(app.memoryBytes, 1_000_000)
        XCTAssertTrue(sampler.detail.contains { $0.id == getpid() })
        XCTAssertEqual(Set(apps.map(\.id)).count, apps.count, "an app is listed twice")
    }

    func testLongGapStartsOver() {
        let sampler = ProcessSampler()
        let start = ContinuousClock.now
        _ = sampler.sample(now: start)
        XCTAssertNil(sampler.sample(now: start + .seconds(60)))
        XCTAssertNotNil(sampler.sample(now: start + .seconds(61)))
    }
}
