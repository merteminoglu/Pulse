import XCTest
@testable import Pulse

final class FmtTests: XCTestCase {
    func testRateFormatting() {
        XCTAssertEqual(Fmt.rate(0), "0 B/s")
        XCTAssertEqual(Fmt.rate(999), "999 B/s")
        XCTAssertEqual(Fmt.rate(1_000), "1.0 KB/s")
        XCTAssertEqual(Fmt.rate(99_900), "99.9 KB/s")
        XCTAssertEqual(Fmt.rate(100_000), "100 KB/s")
        XCTAssertEqual(Fmt.rate(402_000), "402 KB/s")
        XCTAssertEqual(Fmt.rate(1_000_000), "1.0 MB/s")
        XCTAssertEqual(Fmt.rate(100_000_000), "100 MB/s")
    }

    func testUptimeFormatting() {
        XCTAssertEqual(Fmt.uptime(0), "0d 0h 0m")
        XCTAssertEqual(Fmt.uptime(59), "0d 0h 0m")
        XCTAssertEqual(Fmt.uptime(86_400), "1d 0h 0m")
        XCTAssertEqual(Fmt.uptime(3 * 86_400 + 4 * 3_600 + 12 * 60), "3d 4h 12m")
    }

    func testPercentBytesLoadAndPlaceholder() {
        XCTAssertEqual(Fmt.placeholder, "—")
        XCTAssertEqual(Fmt.percent(28.2), "28%")
        XCTAssertEqual(Fmt.percent1(29.5), "29.5%")
        XCTAssertEqual(Fmt.bytes(2_360_000_000), "2.4 GB")
        XCTAssertEqual(Fmt.bytes(423_700_000), "424 MB")
        XCTAssertEqual(Fmt.load(LoadAverage(one: 3.25, five: 2.86, fifteen: 2.47)), "3.25, 2.86, 2.47")
    }

    func testShareKeepsADecimalOnlyWhereItSaysSomething() {
        XCTAssertEqual(Fmt.share(0.04), "0.0%")
        XCTAssertEqual(Fmt.share(2.34), "2.3%")
        XCTAssertEqual(Fmt.share(9.96), "10%")
        XCTAssertEqual(Fmt.share(640), "640%")
    }

    func testDurations() {
        XCTAssertEqual(Fmt.minutes(45), "45 min")
        XCTAssertEqual(Fmt.minutes(120), "2 h")
        XCTAssertEqual(Fmt.minutes(135), "2 h 15 min")
        XCTAssertEqual(Fmt.minutes(59_853), "41 d 13 h")
        XCTAssertEqual(Fmt.ago(24), "24 s ago")
        XCTAssertEqual(Fmt.ago(0.2), "Now")
        XCTAssertEqual(Fmt.ago(300), "5 min ago")
    }

    func testSplit() {
        XCTAssertTrue(Fmt.split("1.3 KB/s") == ("1.3", "KB/s"))
        XCTAssertTrue(Fmt.split("—") == ("—", ""))
    }

    func testCompactRate() {
        XCTAssertEqual(Fmt.compactRate(320), "0 KB/s")
        XCTAssertEqual(Fmt.compactRate(7_400), "7 KB/s")
        XCTAssertEqual(Fmt.compactRate(999_400), "999 KB/s")
        XCTAssertEqual(Fmt.compactRate(999_600), "1.0 MB/s")
        XCTAssertEqual(Fmt.compactRate(38_000_000), "38.0 MB/s")
    }
}
