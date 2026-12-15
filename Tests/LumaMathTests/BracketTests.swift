import XCTest
@testable import LumaMath

/// The exposure ladders are the promise the app makes before the shutter. These
/// tests pin every mode to its frame count, its limits and its order.
final class BracketTests: XCTestCase {
    private let minSeconds = 1.0 / 8000.0
    /// Longer than Astro's 2 s, so the ladder itself is checked, not a clamp.
    private let maxSeconds = 4.0

    private func steps(_ mode: CaptureMode, base: Double = 1.0 / 60.0, iso: Float = 200) -> [ExposureStep] {
        mode.steps(baseSeconds: base, iso: iso, minSeconds: minSeconds, maxSeconds: maxSeconds)
    }

    func testEveryModeProducesItsFrameCount() {
        for mode in CaptureMode.allCases {
            XCTAssertEqual(steps(mode).count, mode.frameCount, "\(mode.rawValue)")
        }
    }

    func testEveryExposureIsInsideTheFormatLimits() {
        for mode in CaptureMode.allCases {
            for step in steps(mode) {
                XCTAssertGreaterThanOrEqual(step.seconds, minSeconds, "\(mode.rawValue)")
                XCTAssertLessThanOrEqual(step.seconds, maxSeconds, "\(mode.rawValue)")
                XCTAssertGreaterThan(step.iso, 0, "\(mode.rawValue)")
            }
        }
    }

    func testPhotoIsOneAutomaticFrame() {
        let steps = steps(.photo)
        XCTAssertEqual(steps.count, 1)
        XCTAssertTrue(steps[0].automatic)
        XCTAssertEqual(steps[0].bias, 0)
    }

    func testNightIsIdenticalShortFrames() {
        let steps = steps(.night)
        XCTAssertEqual(steps.count, 5)
        XCTAssertFalse(steps.contains { $0.automatic })
        XCTAssertEqual(Set(steps.map { $0.seconds }).count, 1)
        XCTAssertEqual(Set(steps.map { $0.iso }).count, 1)
        XCTAssertLessThanOrEqual(steps[0].seconds, 0.4)
        XCTAssertLessThanOrEqual(steps[0].iso, 800)
    }

    func testAstroUsesLongFramesAndHighIso() {
        let steps = steps(.astro, iso: 100)
        XCTAssertEqual(steps.count, 7)
        XCTAssertEqual(steps[0].seconds, 2.0, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(steps[0].iso, 800)
        XCTAssertLessThanOrEqual(steps[0].iso, 3200)
    }

    func testBrightNightIsARealFourToOneBracket() {
        let steps = steps(.brightNight)
        XCTAssertEqual(steps.count, 3)
        XCTAssertEqual(steps.map { $0.bias }, [-2, 0, 2])
        // Dark, base, bright: the shutter quadruples each step, ISO is equal.
        XCTAssertEqual(steps[1].seconds, steps[0].seconds * 4, accuracy: 1e-9)
        XCTAssertEqual(steps[2].seconds, steps[1].seconds * 4, accuracy: 1e-9)
        XCTAssertEqual(Set(steps.map { $0.iso }).count, 1)
        XCTAssertLessThanOrEqual(steps[2].seconds, CaptureMode.brightNight.longestExposure + 1e-9)
        // The engine's gains, from the recorded shutter and ISO, are 4, 1, 0.25.
        let gains = steps.map { step in
            PhotoTuning.exposureGain(seconds: step.seconds, iso: step.iso,
                                     referenceSeconds: steps[1].seconds, referenceISO: steps[1].iso)
        }
        XCTAssertEqual(gains[0], 4, accuracy: 1e-4)
        XCTAssertEqual(gains[1], 1, accuracy: 1e-4)
        XCTAssertEqual(gains[2], 0.25, accuracy: 1e-4)
    }

    func testLongExposureIsOneSecondOrLessPerFrame() {
        let steps = steps(.longExposure)
        XCTAssertEqual(steps.count, 7)
        XCTAssertEqual(steps[0].seconds, 0.8, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(steps[0].iso, 400)
    }

    func testDurationGrowsWithFrameCountAndMode() {
        let base = 1.0 / 60.0
        let short = CaptureMode.night.durationText(baseSeconds: base, frames: 3)
        let long = CaptureMode.night.durationText(baseSeconds: base, frames: 5)
        XCTAssertNotEqual(short, long)
        XCTAssertLessThan(CaptureMode.night.estimatedSeconds(baseSeconds: base, frames: 3),
                          CaptureMode.night.estimatedSeconds(baseSeconds: base, frames: 5))
        XCTAssertGreaterThan(CaptureMode.astro.estimatedSeconds(baseSeconds: base),
                             CaptureMode.photo.estimatedSeconds(baseSeconds: base))
    }

    func testASlowBaseExposureIsCappedForNight() {
        let slow = steps(.night, base: 0.5)
        XCTAssertLessThanOrEqual(slow[0].seconds, 0.4)
    }
}
