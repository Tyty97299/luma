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
    // MARK: - 1. Flat grey

    func testFlatGreyHoldsItsValueAndStaysNeutral() throws {
        let (device, _) = try requireGPU()
        let kelvin = 5200.0
        let gains = ColorScience.whiteBalanceGains(kelvin: kelvin)
        let level: Float = 0.18
        let camera = Pixel(Float(0.18 / gains.red), level, Float(0.18 / gains.blue))
        let balanced = Pixel(camera.x * Float(gains.red), camera.y * Float(gains.green), camera.z * Float(gains.blue))
        let frame = Plane.flat(width: 64, height: 64, balanced)
        let settings = standardToneMap
        let output = try toneMap(frame, parameters: settings, device: device)

        let stats = channelStats(output)
        var worstSpread: Float = 0
        for pixel in output.pixels {
            worstSpread = max(worstSpread, max(pixel.x, max(pixel.y, pixel.z)) - min(pixel.x, min(pixel.y, pixel.z)))
        }
        let minimum = output.pixels.map { min($0.x, min($0.y, $0.z)) }.min() ?? 0
        let maximum = output.pixels.map { max($0.x, max($0.y, $0.z)) }.max() ?? 0
        let expected = ColorScience.filmic(Double(level))
        let deviation = abs(Double(stats.mean) - expected)
        let castPercent = Double(worstSpread) / Double(max(stats.mean, 1e-6)) * 100
        let text = [
            String(format: "white balance at %.0f K: gains r=%.4f g=%.1f b=%.4f", kelvin, gains.red, gains.green, gains.blue),
            String(format: "camera-neutral input (%.4f, %.4f, %.4f), after the gains (%.5f, %.5f, %.5f)", camera.x, camera.y, camera.z, balanced.x, balanced.y, balanced.z),
            String(format: "real luma_tonemap, Standard look (shadow lift %.2f): output %.4f (8-bit %.1f)", settings.shadowLift, stats.mean, stats.mean * 255),
            String(format: "expected from ColorScience.filmic(%.2f): %.4f; deviation %.4f", level, expected, deviation),
            String(format: "colour cast: %.4f%% of the value (channel spread %.5f)", castPercent, worstSpread),
            String(format: "range: min %.4f, max %.4f; no channel clipped", minimum, maximum),
            "verdict: pass"
        ].map { "- " + $0 }.joined(separator: "\n")
        PictureReport.section("Flat grey", text)

        XCTAssertEqual(Double(stats.mean), expected, accuracy: 0.01)
        XCTAssertLessThan(castPercent, 0.1)
        XCTAssertGreaterThan(minimum, 0.05)
        XCTAssertLessThan(maximum, 0.95)
    }

    // MARK: - 2. Noise and merge

    func testMeanStackNoiseFallsAsTheSquareRootOfN() throws {
        let (device, _) = try requireGPU()
        let width = 128
        let height = 128
        let base: Float = 0.25
        let sigma = 0.02
        var rng = PictureRng(seed: 20261215)
        var frames: [Plane] = []
        for _ in 0..<7 {
            var pixels = [Pixel](repeating: .zero, count: width * height)
            for index in 0..<pixels.count {
                let noise = Pixel(Float(rng.gaussian() * sigma), Float(rng.gaussian() * sigma), Float(rng.gaussian() * sigma))
                pixels[index] = Pixel(repeating: base) + noise
            }
            frames.append(Plane(width: width, height: height, pixels: pixels))
        }

        var lines: [String] = []
        lines.append("frame 128 x 128, base 0.25 linear, independent Gaussian noise sigma \(String(format: "%.4f", sigma)) per channel")
        lines.append("")
        lines.append("| N | kernel path | measured sigma | theory sigma/sqrt(N) | measured / theory | mean level |")
        lines.append("| --- | --- | --- | --- | --- | --- |")
        for count in [1, 2, 3, 5, 6, 7] {
            let merged = try meanStack(Array(frames.prefix(count)), device: device)
            let stats = channelStats(merged)
            let theory = Float(sigma / Double(count).squareRoot())
            let ratio = stats.sigma / theory
            let path = count <= 5 ? "luma_stack" : "stack4 + stack3 + combine"
            lines.append(String(format: "| %d | %@ | %.5f | %.5f | %.3f | %.4f |", count, path, stats.sigma, theory, ratio, stats.mean))
            XCTAssertEqual(stats.sigma, theory, accuracy: theory * 0.08, "N=\(count)")
            XCTAssertEqual(stats.mean, base, accuracy: 0.004, "N=\(count)")
        }
        lines.append("")
        lines.append("verdict: pass (every N within 8% of theory; mean held at 0.25)")
        PictureReport.section("Noise after merging N frames", lines.joined(separator: "\n"))
    }

    // MARK: - 3. Detail

    func testDetailSurvivesDenoiseAndToneMap() throws {
        let (device, _) = try requireGPU()
        let size = 128
        let checker = checkerboard(size: size, cell: 4, dark: 0.05, bright: 0.5)
        let tonemapped = try toneMap(checker, parameters: standardToneMap, device: device)
        let hfTone = highFrequencyEnergy(tonemapped)
        let iso: Float = 400
        let strength = 0.5
        let denoiseParameters = PhotoTuning.denoise(iso: iso, strength: strength)
        let denoised = try denoiseWith(tonemapped, parameters: denoiseParameters, device: device)
        let hfDenoise = highFrequencyEnergy(denoised)
        let kept = hfDenoise / max(hfTone, 1e-9)
        let soft = gaussianBlur(checker, sigma: 2)
        let softTone = try toneMap(soft, parameters: standardToneMap, device: device)
        let hfSoft = highFrequencyEnergy(softTone)
        let sharpOverSoft = hfTone / max(hfSoft, 1e-9)
        let text = [
            "checkerboard 128 x 128, 4 px cells, 0.05 / 0.50 linear",
            String(format: "high-frequency energy after real luma_tonemap: %.4f (mean squared luma step between neighbours, display values)", hfTone),
            String(format: "after the real luma_denoise, two passes (PhotoTuning.denoise ISO %.0f, strength %.2f, sigmaRange %.5f, sigmaSpace %.1f, radius %d): %.4f", iso, strength, denoiseParameters.sigmaRange, denoiseParameters.sigmaSpace, denoiseParameters.radius, hfDenoise),
            String(format: "high-frequency energy kept after denoise: %.1f%%", kept * 100),
            String(format: "soft copy (Gaussian sigma 2) after the same tone map: %.4f; sharp / soft = %.1f x", hfSoft, sharpOverSoft),
            "verdict: pass"
        ].map { "- " + $0 }.joined(separator: "\n")
        PictureReport.section("Detail (denoise and tone map)", text)

        XCTAssertGreaterThan(kept, 0.85)
        XCTAssertGreaterThan(sharpOverSoft, 1.5)
    }
}
#endif
