import XCTest
@testable import LumaMath

/// The shared tuning is the single source for the app and the picture bench.
/// These tests pin the numbers the bench report quotes.
final class PhotoTuningTests: XCTestCase {
    func testToneMapPresetsMatchTheEngineTable() {
        let standard = PhotoTuning.toneMap(look: .standard, mode: .photo, tuningContrast: 1, skinProtect: true)
        XCTAssertEqual(standard.exposure, 1, accuracy: 1e-6)
        XCTAssertEqual(standard.contrast, 1.0, accuracy: 1e-6)
        XCTAssertEqual(standard.shadowLift, 0.25, accuracy: 1e-6)
        XCTAssertEqual(standard.whitePoint, 1, accuracy: 1e-6)
        XCTAssertEqual(standard.skyLift, 0.45, accuracy: 1e-6)
        XCTAssertEqual(standard.foliageLift, 0.3, accuracy: 1e-6)
        XCTAssertEqual(standard.skinProtect, 0.8, accuracy: 1e-6)
        XCTAssertEqual(standard.faceProtect, 0)

        let natural = PhotoTuning.toneMap(look: .natural, mode: .photo, tuningContrast: 1, skinProtect: true)
        XCTAssertEqual(natural.contrast, 0.9, accuracy: 1e-6)
        XCTAssertEqual(natural.shadowLift, 0.6, accuracy: 1e-6)

        let bright = PhotoTuning.toneMap(look: .standard, mode: .brightNight, tuningContrast: 1, skinProtect: true)
        XCTAssertEqual(bright.shadowLift, 0.95, accuracy: 1e-6)
        XCTAssertEqual(bright.skyLift, 0.7, accuracy: 1e-6)

        let night = PhotoTuning.toneMap(look: .vivid, mode: .astro, tuningContrast: 1, skinProtect: false)
        XCTAssertEqual(night.shadowLift, 0.55, accuracy: 1e-6)
        XCTAssertEqual(night.skinProtect, 0)
        XCTAssertEqual(night.contrast, 1.12, accuracy: 1e-6)

        let portrait = PhotoTuning.toneMap(look: .standard, mode: .nightPortrait, tuningContrast: 1.02, skinProtect: true)
        XCTAssertEqual(portrait.contrast, 1.02, accuracy: 1e-6)
        XCTAssertEqual(portrait.faceProtect, 0.65, accuracy: 1e-6)
    }

    func testDenoiseParameters() {
        let typical = PhotoTuning.denoise(iso: 400, strength: 0.5)
        XCTAssertEqual(typical.sigmaRange, 0.04384, accuracy: 0.0005)
        XCTAssertEqual(typical.sigmaSpace, 2.7, accuracy: 1e-6)
        XCTAssertEqual(typical.radius, 2)

        let strong = PhotoTuning.denoise(iso: 3200, strength: 1.0)
        XCTAssertEqual(strong.sigmaSpace, 4.2, accuracy: 1e-6)
        XCTAssertEqual(strong.radius, 3)
        XCTAssertEqual(strong.sigmaRange, NoiseModel.sigmaRange(iso: 3200, strength: 1.0), accuracy: 1e-6)

        let weak = PhotoTuning.denoise(iso: 100, strength: 0.1)
        XCTAssertEqual(weak.sigmaSpace, 1.5, accuracy: 1e-6)
        XCTAssertEqual(weak.radius, 1)

        let withReadNoise = PhotoTuning.denoise(iso: 800, strength: 0.5, readNoise: 32)
        XCTAssertEqual(withReadNoise.sigmaRange, NoiseModel.sigmaRange(iso: 800, strength: 0.5, readNoise: 32), accuracy: 1e-6)
    }

    func testDetailParametersAndBlurScaleWithFrame() {
        let small = PhotoTuning.detail(amount: 0.5, width: 512, height: 512)
        XCTAssertEqual(small.amount, 0.625, accuracy: 1e-6)
        XCTAssertEqual(small.micro, 0.24, accuracy: 1e-6)
        XCTAssertEqual(small.edgeThreshold, 0.012, accuracy: 1e-6)
        XCTAssertEqual(small.haloLimit, 1.6, accuracy: 1e-6)
        XCTAssertEqual(small.overshoot, 0.02, accuracy: 1e-6)
        XCTAssertEqual(small.fineSigma, 0.8, accuracy: 1e-9)
        XCTAssertEqual(small.coarseSigma, 3.0, accuracy: 1e-9)

        let phone = PhotoTuning.detail(amount: 0.5, width: 4032, height: 3024)
        XCTAssertEqual(phone.fineSigma, 1.2 * 4032.0 / 4000.0, accuracy: 1e-9)
        XCTAssertEqual(phone.coarseSigma, 6.0 * 4032.0 / 4000.0, accuracy: 1e-9)
        XCTAssertEqual(phone.amount, 0.625, accuracy: 1e-6)

        let off = PhotoTuning.detail(amount: 0, width: 4032, height: 3024)
        XCTAssertEqual(off.amount, 0.35, accuracy: 1e-6)
        let full = PhotoTuning.detail(amount: 5, width: 4032, height: 3024)
        XCTAssertEqual(full.amount, 0.9, accuracy: 1e-6)
        XCTAssertEqual(full.micro, 0.3, accuracy: 1e-6)
    }

    func testLookAndSkinConstantsAreShared() {
        XCTAssertEqual(Look.standard.contrast, 1.0, accuracy: 1e-9)
        XCTAssertEqual(Look.natural.contrast, 0.9, accuracy: 1e-9)
        XCTAssertEqual(PhotoTuning.skinStrength, 0.85, accuracy: 1e-6)
    }

    func testDemosaicAndBracketTuning() {
        let demosaic = PhotoTuning.demosaic()
        XCTAssertEqual(demosaic.greenGradient, 1, accuracy: 1e-6)
        XCTAssertEqual(demosaic.edgeDirected, 1, accuracy: 1e-6)
        XCTAssertEqual(demosaic.clampGreen, 1, accuracy: 1e-6)

        let bracket = PhotoTuning.bracket()
        XCTAssertEqual(bracket.shadowHigh, 0.08, accuracy: 1e-6)
        XCTAssertEqual(bracket.shadowPower, 3, accuracy: 1e-6)
        XCTAssertEqual(bracket.highlightLow, 0.92, accuracy: 1e-6)
        XCTAssertEqual(bracket.highlightHigh, 0.995, accuracy: 1e-6)
    }

    func testExposureGainFromShutterAndIso() {
        // Same exposure: gain 1, whatever the shutter and ISO are.
        XCTAssertEqual(PhotoTuning.exposureGain(seconds: 1.0 / 60, iso: 400,
                                                referenceSeconds: 1.0 / 60, referenceISO: 400), 1, accuracy: 1e-6)
        // -2 EV (1/4 the light): gain 4; +2 EV: gain 0.25.
        XCTAssertEqual(PhotoTuning.exposureGain(seconds: 1.0 / 240, iso: 400,
                                                referenceSeconds: 1.0 / 60, referenceISO: 400), 4, accuracy: 1e-4)
        XCTAssertEqual(PhotoTuning.exposureGain(seconds: 1.0 / 15, iso: 400,
                                                referenceSeconds: 1.0 / 60, referenceISO: 400), 0.25, accuracy: 1e-4)
        // ISO alone scales the gain the same way.
        XCTAssertEqual(PhotoTuning.exposureGain(seconds: 1.0 / 60, iso: 100,
                                                referenceSeconds: 1.0 / 60, referenceISO: 400), 4, accuracy: 1e-4)
        // Insane metadata is clamped to 1/64...64 and never divides by zero.
        XCTAssertEqual(PhotoTuning.exposureGain(seconds: 0, iso: 0,
                                                referenceSeconds: 1, referenceISO: 100), 64, accuracy: 1e-4)
        XCTAssertEqual(PhotoTuning.exposureGain(seconds: 1000, iso: 100,
                                                referenceSeconds: 1e-6, referenceISO: 1), 1.0 / 64, accuracy: 1e-6)
    }
}
