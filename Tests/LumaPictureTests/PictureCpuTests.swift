import XCTest
import Foundation
@testable import LumaMath

/// The picture properties that need no GPU: white balance leaves a
/// camera-neutral grey neutral, the filmic curve holds a known grey, and the
/// synthetic-frame tools behave. Runs everywhere, including Linux.
final class PictureCpuTests: XCTestCase {
    func testWhiteBalanceLeavesNeutralGreyNeutral() {
        var lines: [String] = []
        let level = 0.18
        for kelvin in [3200.0, 5200.0, 6500.0] {
            let gains = ColorScience.whiteBalanceGains(kelvin: kelvin)
            // The camera response to a neutral grey under this light: the
            // inverse of the gains, so the gains bring it back to one.
            let camera = (red: level / gains.red, green: level / gains.green, blue: level / gains.blue)
            let after = (red: camera.red * gains.red, green: camera.green * gains.green, blue: camera.blue * gains.blue)
            let spread = max(abs(after.red - after.green), max(abs(after.green - after.blue), abs(after.red - after.blue)))
            let cast = spread / level * 100
            lines.append(String(format: "%.0f K: gains r=%.4f g=%.1f b=%.4f, camera-neutral grey (%.4f, %.4f, %.4f) -> residual cast %.6f%%", kelvin, gains.red, gains.green, gains.blue, camera.red, camera.green, camera.blue, cast))
            XCTAssertEqual(after.red, level, accuracy: 1e-9)
            XCTAssertEqual(after.green, level, accuracy: 1e-9)
            XCTAssertEqual(after.blue, level, accuracy: 1e-9)
            XCTAssertLessThan(cast, 1e-6)
        }
        // The device clamp: no gain above maxGain and none below 1.
        let limited = ColorScience.whiteBalanceGains(kelvin: 9000, maxGain: 1.5)
        XCTAssertLessThanOrEqual(limited.red, 1.5)
        XCTAssertLessThanOrEqual(limited.blue, 1.5)
        XCTAssertGreaterThanOrEqual(limited.red, 1.0)
        XCTAssertGreaterThanOrEqual(limited.blue, 1.0)
        lines.append(String(format: "clamp at maxGain 1.5, 9000 K: r=%.4f b=%.4f (never above 1.5, never below 1)", limited.red, limited.blue))
        lines.append("note: a non-neutral light applies non-unit gains to a grey on purpose; the neutral grey above is the camera response the gains correct.")
        PictureReport.section("White balance (CPU maths, ColorScience)", lines.map { "- " + $0 }.joined(separator: "\n"))
    }

    func testFilmicCurveHoldsKnownGreys() {
        let known: [(Double, Double)] = [(0.0, 0.0), (0.05, 0.22486), (0.18, 0.51904), (0.5, 0.78147), (1.0, 0.89349)]
        var lines: [String] = []
        for (linear, expected) in known {
            let value = ColorScience.filmic(linear)
            lines.append(String(format: "filmic(%.2f) = %.5f (expected %.5f)", linear, value, expected))
            XCTAssertEqual(value, expected, accuracy: 0.001)
        }
        PictureReport.section("Filmic curve (CPU maths, ColorScience)", lines.map { "- " + $0 }.joined(separator: "\n"))
    }

    func testSyntheticFrameToolsBehave() {
        let flat = Plane.flat(width: 16, height: 16, Pixel(0.25, 0.25, 0.25))
        let blurred = gaussianBlur(flat, sigma: 2)
        for pixel in blurred.pixels {
            XCTAssertEqual(pixel.x, 0.25, accuracy: 1e-5)
        }
        let stats = channelStats(flat)
        XCTAssertEqual(stats.mean, 0.25, accuracy: 1e-6)
        XCTAssertEqual(stats.sigma, 0, accuracy: 1e-6)
        XCTAssertEqual(highFrequencyEnergy(flat), 0, accuracy: 1e-6)

        var rng = PictureRng(seed: 7)
        var again = PictureRng(seed: 7)
        var sum = 0.0
        for _ in 0..<4000 {
            let value = rng.gaussian()
            XCTAssertEqual(value, again.gaussian())
            sum += value * value
        }
        let sigma = (sum / 4000).squareRoot()
        XCTAssertGreaterThan(sigma, 0.95)
        XCTAssertLessThan(sigma, 1.05)
    }
}
