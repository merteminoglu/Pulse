import XCTest
@testable import Pulse

final class ThresholdsTests: XCTestCase {
    func testPressureColorAndLabel() {
        XCTAssertEqual(Thresholds.pressureColor(.normal), Palette.good)
        XCTAssertEqual(Thresholds.pressureColor(.warning), Palette.warning)
        XCTAssertEqual(Thresholds.pressureColor(.critical), Palette.critical)
        XCTAssertEqual(Thresholds.pressureLabel(.normal), "Normal")
        XCTAssertEqual(Thresholds.pressureLabel(.warning), "Elevated")
        XCTAssertEqual(Thresholds.pressureLabel(.critical), "Critical")
    }
}
