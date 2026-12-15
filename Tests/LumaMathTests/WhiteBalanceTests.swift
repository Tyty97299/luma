import XCTest
@testable import LumaMath

/// White balance: known values at daylight, the direction of the correction,
/// and the device clamp. These fail if the formula or its constants drift.
final class WhiteBalanceTests: XCTestCase {
    func testDaylightIsNearlyNeutral() {
        let gains = ColorScience.whiteBalanceGains(kelvin: 6500)
        XCTAssertEqual(gains.red, 0.9965, accuracy: 0.02)
        XCTAssertEqual(gains.green, 1.0, accuracy: 0.0001)
        XCTAssertEqual(gains.blue, 1.0164, accuracy: 0.02)
    }

    func testWarmerLightNeedsLessRedGainAndMoreBlue() {
        let tungsten = ColorScience.whiteBalanceGains(kelvin: 3000)
        let daylight = ColorScience.whiteBalanceGains(kelvin: 6500)
        let shade = ColorScience.whiteBalanceGains(kelvin: 9000)
        XCTAssertLessThan(tungsten.red, daylight.red)
        XCTAssertLessThan(daylight.red, shade.red)
        XCTAssertGreaterThan(tungsten.blue, daylight.blue)
        XCTAssertGreaterThan(daylight.blue, shade.blue)
    }

    func testKnownTungstenValues() {
        let gains = ColorScience.whiteBalanceGains(kelvin: 3000)
        XCTAssertEqual(gains.red, 0.695, accuracy: 0.01)
        XCTAssertEqual(gains.blue, 1.611, accuracy: 0.02)
    }

    func testDeviceClampKeepsGainsUsable() {
        // 1200 K is clamped to 1500 K, where the blue gain is far above 2.
        let gains = ColorScience.whiteBalanceGains(kelvin: 1200, maxGain: 2)
        XCTAssertEqual(gains.red, 1.0, accuracy: 0.0001)
        XCTAssertEqual(gains.green, 1.0, accuracy: 0.0001)
        XCTAssertEqual(gains.blue, 2.0, accuracy: 0.0001)
    }

    func testOutsideRangeIsClampedNotExtrapolated() {
        let low = ColorScience.whiteBalanceGains(kelvin: 500)
        let atFloor = ColorScience.whiteBalanceGains(kelvin: 1500)
        let high = ColorScience.whiteBalanceGains(kelvin: 20000)
        let atCeiling = ColorScience.whiteBalanceGains(kelvin: 12000)
        XCTAssertEqual(low.red, atFloor.red, accuracy: 0.0001)
        XCTAssertEqual(high.blue, atCeiling.blue, accuracy: 0.0001)
    }
}
