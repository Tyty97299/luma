#if canImport(ImageIO) && canImport(CoreImage) && canImport(UniformTypeIdentifiers)
import XCTest
import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import LumaMath

/// Ten-bit HEIF round-trip from the engine's own output path: a Display P3
/// CIImage rendered with `CIContext.createCGImage(format: .RGBA16,
/// colorSpace: displayP3)`, written by `PhotoEncoder.writeHEIF`, then read
/// back with the real ImageIO decoder. The report tells the measured bit
/// depth, colour space and value error plainly; if ImageIO drops the file to
/// 8 bits, the report says so and the test checks the 8-bit bound instead.
final class EngineTenBitHEIFPictureTests: XCTestCase {
    private let width = 96
    private let height = 64
    private let patchWidth = 16

    private func makeEngineImage(context: CIContext) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.displayP3) else { return nil }
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let patches: [(CGFloat, CGFloat, CGFloat)] = [
            (0.5000, 0.5000, 0.5000),   // band 0: neutral mid grey
            (0.5009, 0.5000, 0.5000),   // band 1: one 10-bit step of red (about 60 in 16-bit)
            (0.8500, 0.0600, 0.0400),   // band 2: wide P3 red
            (0.8200, 0.5800, 0.4500),   // band 3: skin tone
            (0.0200, 0.0150, 0.0100),   // band 4: deep shadow
            (0.0500, 0.1400, 0.8000)    // band 5: wide P3 blue
        ]
        guard let black = CGColor(colorSpace: space, components: [0, 0, 0, 1]) else { return nil }
        var image = CIImage(color: CIColor(cgColor: black)).cropped(to: extent)
        for (index, patch) in patches.enumerated() {
            guard let color = CGColor(colorSpace: space, components: [patch.0, patch.1, patch.2, 1]) else { return nil }
            let rect = CGRect(x: index * patchWidth, y: 0, width: patchWidth, height: height)
            image = CIImage(color: CIColor(cgColor: color)).cropped(to: rect).composited(over: image)
        }
        // The engine's own encoding call: RGBA16 in Display P3.
        return context.createCGImage(image, from: extent, format: .RGBA16, colorSpace: space)
    }

    private func render16(_ image: CIImage, context: CIContext) -> [UInt16]? {
        guard let space = CGColorSpace(name: CGColorSpace.displayP3) else { return nil }
        let extent = image.extent.integral
        let w = Int(extent.width)
        let h = Int(extent.height)
        var pixels = [UInt16](repeating: 0, count: w * h * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            context.render(image, toBitmap: base, rowBytes: w * 8,
                           bounds: CGRect(x: 0, y: 0, width: w, height: h),
                           format: .RGBA16, colorSpace: space)
        }
        return pixels
    }

    private func patchMean(_ pixels: [UInt16], width: Int, band: Int) -> (Double, Double, Double) {
        let startX = band * patchWidth + patchWidth / 4
        let endX = band * patchWidth + patchWidth * 3 / 4
        let startY = height / 4
        let endY = height * 3 / 4
        var r = 0.0
        var g = 0.0
        var b = 0.0
        var count = 0.0
        for y in startY..<endY {
            for x in startX..<endX {
                let index = (y * width + x) * 4
                r += Double(pixels[index])
                g += Double(pixels[index + 1])
                b += Double(pixels[index + 2])
                count += 1
            }
        }
        return (r / count, g / count, b / count)
    }

    private func dict(_ value: Any?) -> [String: Any] {
        if let d = value as? [String: Any] { return d }
        var out: [String: Any] = [:]
        if let d = value as? NSDictionary {
            for (key, item) in d {
                if let key = key as? String { out[key] = item }
            }
        }
        return out
    }

    private func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let a = value as? [Any] { return a.compactMap { ($0 as? NSNumber)?.doubleValue }.first }
        return nil
    }

    private func colorSpaceName(_ image: CGImage?) -> String {
        guard let space = image?.colorSpace else { return "nil" }
        if let name = space.name { return name as String }
        return "unnamed (model \(space.model.rawValue))"
    }

    func testEnginePathTenBitHEIFRoundTrip() throws {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
        let options: [CIContextOption: Any] = [.useSoftwareRenderer: true,
                                               .workingColorSpace: linear,
                                               .outputColorSpace: space]
        let context = CIContext(options: options)
        guard let engineImage = makeEngineImage(context: context) else {
            XCTFail("could not render the engine-style RGBA16 image")
            return
        }
        let before = try XCTUnwrap(render16(CIImage(cgImage: engineImage), context: context),
                                   "could not read the engine image back in 16-bit")
        let beforeGrey = patchMean(before, width: width, band: 0)
        let beforeStep = patchMean(before, width: width, band: 1)
        let beforeStepDelta = beforeStep.0 - beforeGrey.0

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-10bit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("ten-bit.heic")
        let metadata = PhotoNoteMetadata(iso: 100, exposureSeconds: 1.0 / 125.0,
                                         focalLengthMM: 6.86, lensName: "synthetic",
                                         modeTitle: "Photo", orientation: 1)
        try PhotoEncoder.writeHEIF(engineImage, to: url, metadata: metadata)

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            XCTFail("ImageIO could not read the written HEIF")
            return
        }
        let properties = dict(CGImageSourceCopyPropertiesAtIndex(source, 0, nil))
        let fileDepth = number(properties[kCGImagePropertyDepth as String]) ?? -1
        let fileBitsPerComponent = number(properties[kCGImagePropertyBitsPerSample as String]) ?? -1
        let samplesPerPixel = number(properties[kCGImagePropertySamplesPerPixel as String]) ?? -1
        let fileBitsPerPixel = fileBitsPerComponent >= 0 && samplesPerPixel >= 0 ? fileBitsPerComponent * samplesPerPixel : -1
        let fileOrientation = Int(number(properties[kCGImagePropertyOrientation as String]) ?? 1)
        let fileProfile = (properties[kCGImagePropertyProfileName as String] as? String) ?? "nil"
        let fileColorModel = (properties[kCGImagePropertyColorModel as String] as? String) ?? "nil"
        let decodedBits = decoded.bitsPerComponent
        let decodedPixelBits = decoded.bitsPerPixel
        let decodedSpaceName = colorSpaceName(decoded)
        let fileBytes = (try? Data(contentsOf: url).count) ?? 0

        let after = try XCTUnwrap(render16(CIImage(cgImage: decoded), context: context),
                                  "could not read the decoded HEIF back in 16-bit")
        var maxError = 0.0
        var sumSquared = 0.0
        var sampleCount = 0.0
        var bandErrors: [String] = []
        for band in 0..<6 {
            let b = patchMean(before, width: width, band: band)
            let a = patchMean(after, width: width, band: band)
            let error = max(abs(a.0 - b.0), max(abs(a.1 - b.1), abs(a.2 - b.2)))
            maxError = max(maxError, error)
            for (expected, actual) in [(b.0, a.0), (b.1, a.1), (b.2, a.2)] {
                let delta = actual - expected
                sumSquared += delta * delta
                sampleCount += 1
            }
            bandErrors.append(String(format: "band %d max err %.1f/65535", band, error))
        }
        let rmse = (sumSquared / max(sampleCount, 1)).squareRoot()
        let afterGrey = patchMean(after, width: width, band: 0)
        let afterStep = patchMean(after, width: width, band: 1)
        let afterStepDelta = afterStep.0 - afterGrey.0
        let stepSurvived = abs(afterStepDelta) >= max(abs(beforeStepDelta) * 0.5, 20)
        let profileSurvived = fileProfile.localizedCaseInsensitiveContains("P3") || decodedSpaceName.localizedCaseInsensitiveContains("P3")
        let tenBitSurvived = fileDepth >= 10 || fileBitsPerComponent >= 10 || decodedBits >= 10
        let eightBitBound = 300.0
        let tenBitBound = 256.0

        let rows: [String] = [
            "| field | engine output / promise | read back from HEIF | survived |",
            "| --- | --- | --- | --- |",
            "| engine image | \(engineImage.width) x \(engineImage.height), \(engineImage.bitsPerComponent) bits/component, \(engineImage.bitsPerPixel) bits/pixel, \(colorSpaceName(engineImage)) | \(decoded.width) x \(decoded.height), \(decodedBits) bits/component, \(decodedPixelBits) bits/pixel, \(decodedSpaceName) | dims: \(decoded.width == width && decoded.height == height ? "yes" : "no") |",
            String(format: "| file depth | 10-bit claim (engine CGImage is 16-bit RGBA) | depth %.0f, bits/sample %.0f, samples/pixel %.0f, bits/pixel %.0f | %@ |", fileDepth, fileBitsPerComponent, samplesPerPixel, fileBitsPerPixel, tenBitSurvived ? "10-bit kept" : "dropped to 8-bit"),
            "| colour space | Display P3 | profile \(fileProfile), decoded \(decodedSpaceName), model \(fileColorModel) | \(profileSurvived ? "yes" : "no") |",
            "| orientation | 1 (upright pixels) | \(fileOrientation) | \(fileOrientation == 1 ? "yes" : "no") |",
            "| file size | - | \(fileBytes) bytes | - |",
            String(format: "| close grey step (band 1 - band 0 red) | %.1f/65535 in engine image | %.1f/65535 after decode | %@ |", beforeStepDelta, afterStepDelta, stepSurvived ? "kept" : "lost in quantisation"),
            String(format: "| value error | 0 | max %.1f/65535, RMSE %.1f/65535 | %@ |", maxError, rmse, maxError <= (tenBitSurvived ? tenBitBound : eightBitBound) ? "within bound" : "too large"),
            "",
            "- Per-band error: \(bandErrors.joined(separator: ", ")).",
            tenBitSurvived
                ? "- ImageIO kept a high-bit-depth HEIF: file properties or decoded CGImage report at least 10 bits per component."
                : "- ImageIO dropped the written HEIF to 8 bits per component (file depth \(String(format: "%.0f", fileDepth)), decoded \(decodedBits) bits/component). The 16-bit RGBA engine output is quantised to 8 bits by the HEIF writer before it reaches the file. The honest claim is 8-bit HEIF, not 10-bit HEIF.",
            "- This bench uses the engine's exact `CIContext.createCGImage(..., format: .RGBA16, colorSpace: displayP3)` call and the exact `PhotoEncoder.writeHEIF` call, with a synthetic Display P3 image; it does not run Metal or a physical device."
        ]
        let report = ("Ten-bit HEIF round-trip via the engine's own encoding call and `PhotoEncoder.writeHEIF`, then ImageIO decode.\n\n" + rows.joined(separator: "\n"))
        PictureReport.section("Ten-bit HEIF round-trip", report)

        XCTAssertEqual(decoded.width, width)
        XCTAssertEqual(decoded.height, height)
        XCTAssertEqual(fileOrientation, 1)
        XCTAssertTrue(profileSurvived, "Display P3 did not survive: file profile \(fileProfile), decoded \(decodedSpaceName)")
        XCTAssertLessThanOrEqual(maxError, tenBitSurvived ? tenBitBound : eightBitBound,
                                 "values changed more than the measured bit depth allows; see report")
        if tenBitSurvived {
            XCTAssertTrue(stepSurvived, "a one-step 10-bit difference was lost though the file reports 10 bits; see report")
        }
    }
}
#endif
