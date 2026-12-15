import XCTest
@testable import LumaMath

/// The best-shot score must rank a hard-edged frame above a smooth one. A
/// broken sign or a missing square term would flunk both assertions.
final class SharpnessTests: XCTestCase {
    private func checkerboard(size: Int) -> [Float] {
        var values = [Float](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                values[y * size + x] = (x + y) % 2 == 0 ? 1 : 0
            }
        }
        return values
    }

    private func smoothRamp(size: Int) -> [Float] {
        var values = [Float](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                values[y * size + x] = Float(x) / Float(size - 1)
            }
        }
        return values
    }

    func testSharpFrameScoresAboveSoftFrame() {
        let sharp = SharpnessMath.laplacianVariance(checkerboard(size: 64), width: 64, height: 64)
        let soft = SharpnessMath.laplacianVariance(smoothRamp(size: 64), width: 64, height: 64)
        XCTAssertGreaterThan(sharp, 10)
        XCTAssertLessThan(soft, 0.001)
        XCTAssertGreaterThan(sharp, soft * 100)
    }

    func testFlatFrameScoresZero() {
        let flat = [Float](repeating: 0.5, count: 32 * 32)
        XCTAssertEqual(SharpnessMath.laplacianVariance(flat, width: 32, height: 32), 0, accuracy: 1e-9)
    }

    func testTooSmallOrShortInputIsZeroNotACrash() {
        XCTAssertEqual(SharpnessMath.laplacianVariance([1, 2, 3, 4], width: 2, height: 2), 0)
        XCTAssertEqual(SharpnessMath.laplacianVariance([1, 2, 3], width: 8, height: 8), 0)
    }

    func testBlurLowersTheScore() {
        let sharp = checkerboard(size: 64)
        var soft = sharp
        // One pass of a 3-tap box blur, enough to lower the Laplacian energy.
        for y in 1..<63 {
            for x in 1..<63 {
                let index = y * 64 + x
                soft[index] = (sharp[index - 1] + sharp[index] + sharp[index + 1]) / 3
            }
        }
        let sharpScore = SharpnessMath.laplacianVariance(sharp, width: 64, height: 64)
        let softScore = SharpnessMath.laplacianVariance(soft, width: 64, height: 64)
        XCTAssertLessThan(softScore, sharpScore)
    }
}
