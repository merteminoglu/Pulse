import XCTest
@testable import Pulse

final class DiskSamplerTests: XCTestCase {
    func testRatesAreSummedOverDisks() throws {
        var step: UInt64 = 0
        let sampler = DiskSampler { [RawDiskCounters(id: 1, read: step * 100, written: step * 10),
                                     RawDiskCounters(id: 2, read: step * 200, written: 0)] }
        let start = ContinuousClock.now
        XCTAssertNil(sampler.sample(now: start))
        step = 2
        let sample = try XCTUnwrap(sampler.sample(now: start + .seconds(2)))
        XCTAssertEqual(sample, DiskSample(readPerSec: 300, writePerSec: 10, deviceCount: 2))
    }

    func testANewDiskDoesNotSpike() throws {
        var disks = [RawDiskCounters(id: 1, read: 0, written: 0)]
        let sampler = DiskSampler { disks }
        let start = ContinuousClock.now
        _ = sampler.sample(now: start)
        disks.append(RawDiskCounters(id: 2, read: 1_000_000_000, written: 0))
        XCTAssertEqual(try XCTUnwrap(sampler.sample(now: start + .seconds(1))).readPerSec, 0)
    }

    func testReplacedDiskWithLowerCountersIsZero() throws {
        var read: UInt64 = 500
        let sampler = DiskSampler { [RawDiskCounters(id: 1, read: read, written: 0)] }
        let start = ContinuousClock.now
        _ = sampler.sample(now: start)
        read = 10
        XCTAssertEqual(try XCTUnwrap(sampler.sample(now: start + .seconds(1))).readPerSec, 0)
    }

    func testSleepStartsOver() {
        let sampler = DiskSampler { [RawDiskCounters(id: 1, read: 0, written: 0)] }
        let start = ContinuousClock.now
        _ = sampler.sample(now: start)
        XCTAssertNil(sampler.sample(now: start + .seconds(100)))
    }

    func testFindsThisMacsDisk() {
        let sampler = DiskSampler()
        let start = ContinuousClock.now
        _ = sampler.sample(now: start)
        XCTAssertGreaterThan(sampler.sample(now: start + .seconds(1))?.deviceCount ?? 0, 0)
    }

    func testGPUCreatorParsing() {
        XCTAssertEqual(GPUClientSampler.pid(fromCreator: "pid 484, WindowServer"), 484)
        XCTAssertNil(GPUClientSampler.pid(fromCreator: "WindowServer"))
    }
}
