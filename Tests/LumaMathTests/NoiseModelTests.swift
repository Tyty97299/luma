import XCTest
@testable import LumaMath

/// The noise model is fitted to a synthetic table whose line is known, so a
/// broken least squares cannot hide behind "it looks about right".
final class NoiseModelTests: XCTestCase {
    func testFitRecoversAKnownLine() {
        let table: [(iso: Double, sigma: Double)] = [
            (100, 0.02), (200, 0.05), (400, 0.08), (800, 0.11)
        ]
        guard let fit = NoiseModel.fit(points: table) else {
            return XCTFail("Four points on a line must fit")
        }
        XCTAssertEqual(fit.intercept, 0.02, accuracy: 0.001)
        XCTAssertEqual(fit.slope, 0.03, accuracy: 0.001)
        XCTAssertEqual(NoiseModel.sigma(iso: 1600, fit: fit), 0.14, accuracy: 0.002)
    }

    func testFlatTableHasNoSlope() {
        let table: [(iso: Double, sigma: Double)] = [(100, 0.05), (400, 0.05), (1600, 0.05)]
        guard let fit = NoiseModel.fit(points: table) else {
            return XCTFail("Three points must fit")
        }
        XCTAssertEqual(fit.slope, 0, accuracy: 1e-9)
        XCTAssertEqual(fit.intercept, 0.05, accuracy: 1e-9)
    }

    func testTooFewPointsAreRejected() {
        XCTAssertNil(NoiseModel.fit(points: [(400, 0.08)]))
        XCTAssertNil(NoiseModel.fit(points: []))
    }

    func testOneIsoCannotConstraintALine() {
        XCTAssertNil(NoiseModel.fit(points: [(400, 0.08), (400, 0.09)]))
    }

    func testNegativeAndNonFinitePointsAreIgnored() {
        let table: [(iso: Double, sigma: Double)] = [(100, 0.02), (200, 0.05), (400, -1), (800, .infinity), (1600, 0.14)]
        guard let fit = NoiseModel.fit(points: table) else {
            return XCTFail("The three good points must fit")
        }
        XCTAssertEqual(fit.slope, 0.03, accuracy: 0.001)
    }

    func testSigmaRangeGrowsWithIsoAndStrength() {
        let low = NoiseModel.sigmaRange(iso: 100, strength: 0)
        let high = NoiseModel.sigmaRange(iso: 3200, strength: 1)
        XCTAssertEqual(low, 0.0287, accuracy: 0.002)
        XCTAssertEqual(high, 0.102, accuracy: 0.004)
        XCTAssertLessThan(low, high)
    }

    func testMeasuredReadNoiseAddsABoundedTerm() {
        let without = NoiseModel.sigmaRange(iso: 800, strength: 0.5, readNoise: 0)
        let with = NoiseModel.sigmaRange(iso: 800, strength: 0.5, readNoise: 64)
        let saturated = NoiseModel.sigmaRange(iso: 800, strength: 0.5, readNoise: 100_000)
        XCTAssertEqual(with - without, 0.012, accuracy: 0.0005)
        XCTAssertEqual(saturated - without, 0.012, accuracy: 0.0005)
    }

    func testStrengthIsClamped() {
        let normal = NoiseModel.sigmaRange(iso: 400, strength: 0.5)
        XCTAssertEqual(NoiseModel.sigmaRange(iso: 400, strength: -4), NoiseModel.sigmaRange(iso: 400, strength: 0), accuracy: 0.0001)
        XCTAssertEqual(NoiseModel.sigmaRange(iso: 400, strength: 4), NoiseModel.sigmaRange(iso: 400, strength: 1), accuracy: 0.0001)
        XCTAssertGreaterThan(normal, 0)
    }
}
