import XCTest
@testable import LumaMath

/// White balance: known values at daylight, the direction of the correction,
/// the Planckian model and the device clamp. These fail if the formula or its
/// constants drift.
final class WhiteBalanceTests: XCTestCase {
    func testDaylightIsNeutral() {
        let gains = ColorScience.whiteBalanceGains(kelvin: 6500)
        XCTAssertEqual(gains.red, 1.0, accuracy: 0.0001)
        XCTAssertEqual(gains.green, 1.0, accuracy: 0.0001)
        XCTAssertEqual(gains.blue, 1.0, accuracy: 0.0001)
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

    func testKnownBlackbodyValues() {
        // Pin the Planck integral and the CIE 1931 table.
        let tungsten = ColorScience.whiteBalanceGains(kelvin: 3000)
        XCTAssertEqual(tungsten.red, 0.5708, accuracy: 0.005)
        XCTAssertEqual(tungsten.green, 1.0, accuracy: 0.0001)
        XCTAssertEqual(tungsten.blue, 2.700, accuracy: 0.01)

        let white = ColorScience.whiteBalanceGains(kelvin: 4500)
        XCTAssertEqual(white.red, 0.8105, accuracy: 0.005)
        XCTAssertEqual(white.blue, 1.4626, accuracy: 0.005)

        let shade = ColorScience.whiteBalanceGains(kelvin: 9000)
        XCTAssertEqual(shade.red, 1.1283, accuracy: 0.005)
        XCTAssertEqual(shade.blue, 0.7915, accuracy: 0.005)
    }

    func testNeutralCardUnderABlackbodyBecomesNeutral() {
        let reference = ColorScience.blackbodyP3(ColorScience.referenceKelvin)
        for kelvin in [1500.0, 3000.0, 4500.0, 6500.0, 9000.0, 12000.0] {
            let light = ColorScience.blackbodyP3(kelvin)
            let card = (light.r / reference.r, 1.0, light.b / reference.b)
            let gains = ColorScience.whiteBalanceGains(kelvin: kelvin)
            let out = (card.0 * gains.red, card.1 * gains.green, card.2 * gains.blue)
            XCTAssertEqual(out.0, 1.0, accuracy: 1e-9, "red at \(kelvin) K")
            XCTAssertEqual(out.1, 1.0, accuracy: 1e-9, "green at \(kelvin) K")
            XCTAssertEqual(out.2, 1.0, accuracy: 1e-9, "blue at \(kelvin) K")
        }
    }

    func testDeviceClampKeepsGainsUsable() {
        // 1200 K is clamped to 1500 K: red is the smallest gain, so all gains
        // are divided by it and green and blue hit the device ceiling.
        let low = ColorScience.whiteBalanceGains(kelvin: 1200, maxGain: 2)
        XCTAssertEqual(low.red, 1.0, accuracy: 0.0001)
        XCTAssertEqual(low.green, 2.0, accuracy: 0.0001)
        XCTAssertEqual(low.blue, 2.0, accuracy: 0.0001)

        // 9000 K: blue is the smallest gain; green is below the 1.5 limit.
        let high = ColorScience.whiteBalanceGains(kelvin: 9000, maxGain: 1.5)
        XCTAssertEqual(high.red, 1.4255, accuracy: 0.01)
        XCTAssertEqual(high.green, 1.2634, accuracy: 0.01)
        XCTAssertEqual(high.blue, 1.0, accuracy: 0.0001)

        // Every device gain stays at or above 1 and at or below the limit.
        for kelvin in [1500.0, 2400.0, 4000.0, 6500.0, 9000.0] {
            let gains = ColorScience.whiteBalanceGains(kelvin: kelvin, maxGain: 2.5)
            for value in [gains.red, gains.green, gains.blue] {
                XCTAssertGreaterThanOrEqual(value, 1.0)
                XCTAssertLessThanOrEqual(value, 2.5)
            }
        }
    }

    func testOutsideRangeIsClampedNotExtrapolated() {
        let low = ColorScience.whiteBalanceGains(kelvin: 500)
        let atFloor = ColorScience.whiteBalanceGains(kelvin: 1500)
        let high = ColorScience.whiteBalanceGains(kelvin: 20000)
        let atCeiling = ColorScience.whiteBalanceGains(kelvin: 12000)
        XCTAssertEqual(low.red, atFloor.red, accuracy: 1e-9)
        XCTAssertEqual(low.blue, atFloor.blue, accuracy: 1e-9)
        XCTAssertEqual(high.red, atCeiling.red, accuracy: 1e-9)
        XCTAssertEqual(high.blue, atCeiling.blue, accuracy: 1e-9)
    }
}
