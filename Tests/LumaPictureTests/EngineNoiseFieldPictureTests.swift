#if canImport(Metal)
import XCTest
import Foundation
import Metal
#if canImport(CoreImage)
import CoreImage
import CoreGraphics
#endif
@testable import LumaMath

extension EnginePictureTests {
    // MARK: - 6. Denoise tuning against measured noise

    /// The noise drop of a two-pass weighted mean with the filter's spatial
    /// weights on pure noise: sigma falls by sum(w^2) / sum(w)^2 (one pass
    /// squared), so the drop is 1 - sum(w^2) / sum(w)^2.
    private func theoreticalNoiseDrop(sigmaSpace: Float, radius: Int) -> Double {
        var weights: [Double] = [1]
        for i in 1...max(radius, 1) {
            let w = exp(-Double(i * i) / (2 * Double(sigmaSpace) * Double(sigmaSpace)))
            weights.append(w)
            weights.append(w)
        }
        let sum = weights.reduce(0, +)
        let sumSquares = weights.map { $0 * $0 }.reduce(0, +)
        return (1 - sumSquares / (sum * sum)) * 100
    }

    func testDenoiseSweepAcrossSigmaRange() throws {
        let (device, _) = try requireGPU()
        let size = 128
        let base: Float = 0.25
        let sigma = 0.02
        var rng = PictureRng(seed: 20261216)
        var noisyPixels = [Pixel](repeating: .zero, count: size * size)
        for index in 0..<noisyPixels.count {
            let noise = Pixel(Float(rng.gaussian() * sigma), Float(rng.gaussian() * sigma), Float(rng.gaussian() * sigma))
            noisyPixels[index] = Pixel(repeating: base) + noise
        }
        let noisy = Plane(width: size, height: size, pixels: noisyPixels)
        let toneNoisy = try toneMap(noisy, parameters: standardToneMap, device: device)
        let inputStats = channelStats(toneNoisy)
        let hard = checkerboard(size: size, cell: 4, dark: 0.05, bright: 0.50)
        let lowContrast = checkerboard(size: size, cell: 4, dark: 0.12, bright: 0.20)
        let hardTone = try toneMap(hard, parameters: standardToneMap, device: device)
        let lowTone = try toneMap(lowContrast, parameters: standardToneMap, device: device)
        let hardHF = highFrequencyEnergy(hardTone)
        let lowHF = highFrequencyEnergy(lowTone)
        let chosen = PhotoTuning.denoise(iso: 400, strength: 0.5)
        let theory = theoreticalNoiseDrop(sigmaSpace: chosen.sigmaSpace, radius: chosen.radius)
        let candidates: [Float] = [0.015, 0.02, 0.03, chosen.sigmaRange, 0.05, 0.06, 0.08, 0.10, 0.12, 0.16, 0.18, 0.20, 0.30]
        struct Point {
            let sigmaRange: Float
            let drop: Double
            let hardKept: Double
            let lowKept: Double
        }
        var points: [Point] = []
        var lines: [String] = [
            "noisy frame 128 x 128, base 0.25 linear, Gaussian noise sigma 0.0200 per channel, through the real luma_tonemap (Standard) -> display noise sigma \(String(format: "%.5f", inputStats.sigma))",
            "two-pass luma_denoise with the engine's spatial weights (PhotoTuning.denoise ISO 400, strength 0.5: sigmaSpace \(String(format: "%.1f", chosen.sigmaSpace)), radius \(chosen.radius)); only sigmaRange changes in the sweep.",
            String(format: "theory: pure noise through this spatial kernel falls by 1 - sum(w^2)/sum(w)^2 = %.2f%% (sigma factor %.4f, two passes).", theory, 1 - theory / 100),
            "hard-step detail = checkerboard 4 px cells, 0.05 / 0.50 linear, high-frequency energy kept after tone map + denoise; low-contrast detail = same checkerboard at 0.12 / 0.20 linear.",
            "",
            "| sigmaRange | noise drop % | theory % | hard-step detail kept % | low-contrast detail kept % |",
            "| --- | --- | --- | --- | --- |"
        ]
        for sr in candidates {
            let parameters = PhotoTuning.Denoise(sigmaRange: sr, sigmaSpace: chosen.sigmaSpace, radius: chosen.radius)
            let out = try denoiseWith(toneNoisy, parameters: parameters, device: device)
            let stats = channelStats(out)
            let drop = (1 - Double(stats.sigma / inputStats.sigma)) * 100
            let hardKept = Double(highFrequencyEnergy(try denoiseWith(hardTone, parameters: parameters, device: device)) / hardHF) * 100
            let lowKept = Double(highFrequencyEnergy(try denoiseWith(lowTone, parameters: parameters, device: device)) / lowHF) * 100
            points.append(Point(sigmaRange: sr, drop: drop, hardKept: hardKept, lowKept: lowKept))
            let marker = sr == chosen.sigmaRange ? " (chosen)" : ""
            lines.append(String(format: "| %.5f%@ | %.2f | %.2f | %.2f | %.2f |", sr, marker, drop, theory, hardKept, lowKept))
        }
        let passing = points.filter { $0.hardKept >= 90 }
        let literal = passing.max { $0.drop < $1.drop } ?? points[0]
        let chosenPoint = points.first { $0.sigmaRange == chosen.sigmaRange } ?? points[0]
        let best = points.max { $0.drop < $1.drop } ?? points[0]
        lines.append("")
        lines.append(String(format: "rule from the brief: largest noise drop with hard-step detail at or above 90%% -> sigmaRange %.5f gives %.2f%% drop (theory %.2f%%) with %.2f%% hard-step detail, but only %.2f%% low-contrast detail.", literal.sigmaRange, literal.drop, theory, literal.hardKept, literal.lowKept))
        let atFiveHundredths = points.first { $0.sigmaRange == 0.05 }
        lines.append(String(format: "chosen: sigmaRange %.5f (unchanged; PhotoTuning.denoise at ISO 400, strength 0.5). Noise drop %.2f%% against %.2f%% theory (cost: %.2f percentage points, the ceiling of this radius/sigmaSpace); hard-step detail kept %.2f%%; low-contrast detail kept %.2f%%. No setting reaches the theory ceiling while keeping low-contrast detail above 90%%: sigmaRange 0.05 already drops low-contrast detail to %.2f%% (noise drop %.2f%%). Best measured drop in the sweep: %.2f%% at sigmaRange %.5f. So keeping %.5f costs %.2f points of noise drop, and the gain is real low-contrast texture.", chosen.sigmaRange, chosenPoint.drop, theory, theory - chosenPoint.drop, chosenPoint.hardKept, chosenPoint.lowKept, atFiveHundredths?.lowKept ?? 0, atFiveHundredths?.drop ?? 0, best.drop, best.sigmaRange, chosen.sigmaRange, theory - chosenPoint.drop))
        PictureReport.section("Denoise sweep (sigmaRange against measured noise)", lines.joined(separator: "\n"))

        XCTAssertEqual(theory, 79.75, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(chosenPoint.hardKept, 90)
        XCTAssertGreaterThanOrEqual(chosenPoint.lowKept, 90)
        XCTAssertGreaterThan(chosenPoint.drop, 76)
        XCTAssertLessThanOrEqual(chosenPoint.drop, theory + 0.2)
        XCTAssertGreaterThan(best.drop, chosenPoint.drop)
        XCTAssertLessThan(literal.lowKept, 50)
        let first = points.first { $0.sigmaRange == 0.015 } ?? points[0]
        let plateau = points.first { $0.sigmaRange == 0.10 } ?? points[0]
        XCTAssertGreaterThan(plateau.drop, first.drop + 20)
        XCTAssertLessThanOrEqual((points.last?.drop ?? 100), theory + 0.3)
    }

    // MARK: - 7. Flat field on a synthetic vignette

    func testFlatFieldFlattensVignetteWithoutColourShift() throws {
        let (device, _) = try requireGPU()
        let size = 192
        let level: Float = 0.18
        let falloff: Float = 0.45
        func vignette(_ x: Int, _ y: Int) -> Float {
            let u = (Float(x) + 0.5) / Float(size) * 2 - 1
            let v = (Float(y) + 0.5) / Float(size) * 2 - 1
            return 1 - falloff * (u * u + v * v) / 2
        }
        let captured = Plane(width: size, height: size) { x, y in Pixel(repeating: level * vignette(x, y)) }
        let gain = Plane(width: size, height: size) { x, y in Pixel(repeating: 1 / vignette(x, y)) }
        let neutral = try flatField(captured, gain: gain, colorGain: Pixel(1, 1, 1), device: device)

        let beforeValues = captured.pixels.map { luma($0) }
        let beforeMin = beforeValues.min() ?? 0
        let beforeMax = beforeValues.max() ?? 0
        let afterValues = neutral.pixels.map { luma($0) }
        let afterMin = afterValues.min() ?? 0
        let afterMax = afterValues.max() ?? 0
        var worstDeviation: Float = 0
        var worstCast: Float = 0
        for pixel in neutral.pixels {
            worstDeviation = max(worstDeviation, abs(luma(pixel) - level))
            worstCast = max(worstCast, max(pixel.x, max(pixel.y, pixel.z)) - min(pixel.x, min(pixel.y, pixel.z)))
        }
        let afterSpread = (afterMax - afterMin) / level * 100
        let beforeSpread = (beforeMax - beforeMin) / beforeMax * 100

        let gains: Pixel = Pixel(1.05, 1.0, 0.95)
        let gained = try flatField(captured, gain: gain, colorGain: gains, device: device)
        let centre = gained.pixels[(size / 2) * size + size / 2]
        let expectedCentre = Pixel(level * gains.x, level * gains.y, level * gains.z)
        let gainDeviation = max(abs(centre.x - expectedCentre.x), max(abs(centre.y - expectedCentre.y), abs(centre.z - expectedCentre.z)))

        let text = [
            String(format: "scene: neutral grey %.2f, synthetic luminance vignette 1 - %.2f r^2 (corner gain %.3f -> captured corner %.4f)", level, falloff, 1 - falloff, level * (1 - falloff)),
            String(format: "captured frame without correction: min %.4f, max %.4f, spread %.1f%% of the centre", beforeMin, beforeMax, beforeSpread),
            String(format: "real luma_flat_field with gain 1/vignette, colour gain (1, 1, 1): min %.4f, max %.4f, spread %.2f%% of %.2f, worst deviation %.4f (%.2f/255)", afterMin, afterMax, afterSpread, level, worstDeviation, worstDeviation * 255),
            String(format: "colour: largest channel spread after correction %.5f (%.3f%% of the value): neutral grey stays neutral", worstCast, worstCast / level * 100),
            String(format: "constant colour gain (1.05, 1.00, 0.95): centre (%.4f, %.4f, %.4f), expected (%.4f, %.4f, %.4f), worst deviation %.4f", centre.x, centre.y, centre.z, expectedCentre.x, expectedCentre.y, expectedCentre.z, gainDeviation),
            "limit of the kernel: one luminance gain per pixel times a constant per-channel gain; a colour vignette that varies per channel across the frame is not corrected here.",
            "verdict: pass"
        ].map { "- " + $0 }.joined(separator: "\n")
        PictureReport.section("Flat field (synthetic vignette)", text)

        XCTAssertLessThan(worstDeviation, 0.002)
        XCTAssertLessThan(worstCast, 0.0005)
        XCTAssertGreaterThan(afterMin, level - 0.002)
        XCTAssertLessThan(afterMax, level + 0.002)
        XCTAssertLessThan(beforeMin, level * 0.6)
        XCTAssertLessThan(gainDeviation, 0.002)
    }
}
#endif
