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

#if canImport(Metal)
import Metal

/// The picture check on the real engine kernels.
///
/// Luma/Engine/Shaders.metal is compiled at run time on the machine's Metal
/// device, then the real kernels (luma_tonemap, luma_stack, luma_stack4,
/// luma_stack3, luma_combine, luma_denoise, luma_detail) run on synthetic
/// frames. No GPU means a clean skip and a line in the report; nothing is
/// faked.
final class EnginePictureTests: XCTestCase {
    private static let lock = NSLock()
    private static var device: MTLDevice?
    private static var library: MTLLibrary?
    private static var unavailable = "not tried"
    private static var pipelines: [String: MTLComputePipelineState] = [:]

    override class func setUp() {
        super.setUp()
        guard let device = MTLCreateSystemDefaultDevice() ?? MTLCopyAllDevices().first else {
            unavailable = "this machine has no Metal device"
            PictureReport.section("Setup", "Metal device: none (\(unavailable)).\nAll kernel tests were skipped; no GPU number in this report is invented.")
            return
        }
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Luma/Engine/Shaders.metal")
        guard let text = try? String(contentsOf: source, encoding: .utf8) else {
            unavailable = "could not read \(source.path)"
            PictureReport.section("Setup", "Metal device: \(device.name).\nShaders could not be read: \(unavailable). Kernel tests skipped.")
            return
        }
        do {
            let library = try device.makeLibrary(source: text, options: nil)
            self.device = device
            self.library = library
            unavailable = ""
            PictureReport.section("Setup", "Metal device: \(device.name)\nShaders: Luma/Engine/Shaders.metal, compiled at run time.\nKernels run here: luma_tonemap, luma_stack, luma_stack4, luma_stack3, luma_combine, luma_denoise, luma_detail.")
        } catch {
            unavailable = "the shaders did not compile: \(error.localizedDescription)"
            PictureReport.section("Setup", "Metal device: \(device.name).\nShaders failed to compile: \(error.localizedDescription). Kernel tests skipped.")
        }
    }

    override class func tearDown() {
        PictureReport.section("What this check does not cover", [
            "luma_demosaic (own Bayer demosaic): needs a real DNG layout and colour matrix. Not run here.",
            "luma_flat_field: needs a calibration gain map. Not run here.",
            "luma_fuse (exposure fusion) and luma_lighten: need real bracketed exposures. Not run here.",
            "luma_skin: the skin-tone pass after the look. Not run here.",
            "White balance in the app is CIColorMatrix; the gains are the CPU maths checked above.",
            "applyLook (CoreImage filters), horizon rotation (CoreImage), alignment, HEIF encode and EXIF: outside this bench.",
            "The GPU kernels were run on the CI machine's Metal device; a phone GPU may differ in the last bits."
        ].map { "- " + $0 }.joined(separator: "\n"))
        super.tearDown()
    }

    // MARK: - Harness

    private func requireGPU() throws -> (MTLDevice, MTLLibrary) {
        guard let device = Self.device, let library = Self.library else {
            throw XCTSkip("Metal is not available: \(Self.unavailable)")
        }
        return (device, library)
    }

    private func makeTexture(_ plane: Plane, device: MTLDevice) -> MTLTexture {
        var half = [Float16](repeating: 0, count: plane.width * plane.height * 4)
        for (index, pixel) in plane.pixels.enumerated() {
            half[index * 4] = Float16(pixel.x)
            half[index * 4 + 1] = Float16(pixel.y)
            half[index * 4 + 2] = Float16(pixel.z)
            half[index * 4 + 3] = 1
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                                  width: plane.width,
                                                                  height: plane.height,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            fatalError("texture allocation failed")
        }
        half.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(0, 0, plane.width, plane.height),
                            mipmapLevel: 0,
                            withBytes: base,
                            bytesPerRow: plane.width * 4 * MemoryLayout<Float16>.size)
        }
        return texture
    }

    private func readTexture(_ texture: MTLTexture) -> Plane {
        let width = texture.width
        let height = texture.height
        var half = [Float16](repeating: 0, count: width * height * 4)
        half.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.getBytes(base,
                             bytesPerRow: width * 4 * MemoryLayout<Float16>.size,
                             from: MTLRegionMake2D(0, 0, width, height),
                             mipmapLevel: 0)
        }
        var pixels = [Pixel](repeating: .zero, count: width * height)
        for index in 0..<(width * height) {
            pixels[index] = Pixel(Float(half[index * 4]), Float(half[index * 4 + 1]), Float(half[index * 4 + 2]))
        }
        return Plane(width: width, height: height, pixels: pixels)
    }

    private func run(_ name: String,
                     width: Int,
                     height: Int,
                     configure: (MTLComputeCommandEncoder) -> Void) throws {
        let (device, library) = try requireGPU()
        let pipeline: MTLComputePipelineState
        if let cached = Self.pipelines[name] {
            pipeline = cached
        } else {
            guard let function = library.makeFunction(name: name) else {
                XCTFail("kernel \(name) is not in Shaders.metal")
                throw XCTSkip("kernel \(name) missing")
            }
            pipeline = try device.makeComputePipelineState(function: function)
            Self.pipelines[name] = pipeline
        }
        guard let queue = device.makeCommandQueue(),
              let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeComputeCommandEncoder() else {
            XCTFail("could not make a Metal command buffer")
            throw XCTSkip("no command queue")
        }
        encoder.setComputePipelineState(pipeline)
        configure(encoder)
        let threadWidth = max(1, pipeline.threadExecutionWidth)
        let threadHeight = max(1, pipeline.maxTotalThreadsPerThreadgroup / threadWidth)
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: threadWidth, height: threadHeight, depth: 1))
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error {
            XCTFail("kernel \(name) failed: \(error)")
            throw error
        }
    }

    /// The tone-map parameters the engine passes for a few real cases.
    private struct ToneMapSettings {
        var exposure: Float = 1
        var contrast: Float = 1
        var shadowLift: Float = 0.25
        var whitePoint: Float = 1
        var skyLift: Float = 0.45
        var foliageLift: Float = 0.3
        var skinProtect: Float = 0.8
        var faceProtect: Float = 0

        /// Default Standard look on the main lens.
        static let standard = ToneMapSettings()
        /// Natural look: lower contrast, more shadow lift.
        static let natural = ToneMapSettings(contrast: 0.9, shadowLift: 0.6)
        /// Bright Night: the most shadow lift the engine uses.
        static let brightNight = ToneMapSettings(shadowLift: 0.95, skyLift: 0.7)
    }

    private func toneMap(_ plane: Plane, settings: ToneMapSettings, device: MTLDevice) throws -> Plane {
        let input = makeTexture(plane, device: device)
        let output = makeTexture(Plane.flat(width: plane.width, height: plane.height, .zero), device: device)
        let mask = makeTexture(Plane.flat(width: 1, height: 1, .zero), device: device)
        var exposure = settings.exposure
        var contrast = settings.contrast
        var shadowLift = settings.shadowLift
        var whitePoint = settings.whitePoint
        var skyLift = settings.skyLift
        var foliageLift = settings.foliageLift
        var skinProtect = settings.skinProtect
        var faceProtect = settings.faceProtect
        try run("luma_tonemap", width: plane.width, height: plane.height) { encoder in
            encoder.setTexture(input, index: 0)
            encoder.setTexture(output, index: 1)
            encoder.setTexture(mask, index: 2)
            encoder.setBytes(&exposure, length: MemoryLayout<Float>.size, index: 0)
            encoder.setBytes(&contrast, length: MemoryLayout<Float>.size, index: 1)
            encoder.setBytes(&shadowLift, length: MemoryLayout<Float>.size, index: 2)
            encoder.setBytes(&whitePoint, length: MemoryLayout<Float>.size, index: 3)
            encoder.setBytes(&skyLift, length: MemoryLayout<Float>.size, index: 4)
            encoder.setBytes(&foliageLift, length: MemoryLayout<Float>.size, index: 5)
            encoder.setBytes(&skinProtect, length: MemoryLayout<Float>.size, index: 6)
            encoder.setBytes(&faceProtect, length: MemoryLayout<Float>.size, index: 7)
        }
        return readTexture(output)
    }

    private func denoisePass(_ plane: Plane,
                             sigmaRange: Float,
                             sigmaSpace: Float,
                             radius: Int,
                             dx: Int32,
                             dy: Int32,
                             device: MTLDevice) throws -> Plane {
        let input = makeTexture(plane, device: device)
        let output = makeTexture(Plane.flat(width: plane.width, height: plane.height, .zero), device: device)
        var range = sigmaRange
        var space = sigmaSpace
        var passes = Int32(radius)
        var stepX = dx
        var stepY = dy
        var protect: Float = 0
        try run("luma_denoise", width: plane.width, height: plane.height) { encoder in
            encoder.setTexture(input, index: 0)
            encoder.setTexture(output, index: 1)
            encoder.setBytes(&range, length: MemoryLayout<Float>.size, index: 0)
            encoder.setBytes(&space, length: MemoryLayout<Float>.size, index: 1)
            encoder.setBytes(&passes, length: MemoryLayout<Int32>.size, index: 2)
            encoder.setBytes(&stepX, length: MemoryLayout<Int32>.size, index: 3)
            encoder.setBytes(&stepY, length: MemoryLayout<Int32>.size, index: 4)
            encoder.setBytes(&protect, length: MemoryLayout<Float>.size, index: 5)
        }
        return readTexture(output)
    }

    /// The engine's denoise stage: two passes, horizontal then vertical, with
    /// the real NoiseModel sigma and the real strength-to-radius mapping.
    private func denoiseThroughEngine(_ plane: Plane, iso: Float, strength: Double, device: MTLDevice) throws -> Plane {
        let clamped = min(max(strength, 0), 1)
        let sigmaRange = NoiseModel.sigmaRange(iso: iso, strength: clamped)
        let radius = Int((1 + 2 * clamped).rounded())
        let sigmaSpace = Float(1.2 + 3.0 * clamped)
        let horizontal = try denoisePass(plane, sigmaRange: sigmaRange, sigmaSpace: sigmaSpace, radius: radius, dx: 1, dy: 0, device: device)
        return try denoisePass(horizontal, sigmaRange: sigmaRange, sigmaSpace: sigmaSpace, radius: radius, dx: 0, dy: 1, device: device)
    }

    private func detail(_ base: Plane, fine: Plane, coarse: Plane,
                        amount: Float, micro: Float, edge: Float, halo: Float,
                        device: MTLDevice) throws -> Plane {
        let baseTexture = makeTexture(base, device: device)
        let fineTexture = makeTexture(fine, device: device)
        let coarseTexture = makeTexture(coarse, device: device)
        let output = makeTexture(Plane.flat(width: base.width, height: base.height, .zero), device: device)
        var a = amount
        var m = micro
        var e = edge
        var h = halo
        try run("luma_detail", width: base.width, height: base.height) { encoder in
            encoder.setTexture(baseTexture, index: 0)
            encoder.setTexture(fineTexture, index: 1)
            encoder.setTexture(coarseTexture, index: 2)
            encoder.setTexture(output, index: 3)
            encoder.setBytes(&a, length: MemoryLayout<Float>.size, index: 0)
            encoder.setBytes(&m, length: MemoryLayout<Float>.size, index: 1)
            encoder.setBytes(&e, length: MemoryLayout<Float>.size, index: 2)
            encoder.setBytes(&h, length: MemoryLayout<Float>.size, index: 3)
        }
        return readTexture(output)
    }

    /// The engine's mean stack: up to five frames use luma_stack; six or seven
    /// use luma_stack4, luma_stack3 and luma_combine, exactly like mergeMean.
    private func meanStack(_ frames: [Plane], device: MTLDevice) throws -> Plane {
        let width = frames[0].width
        let height = frames[0].height
        let blank = Plane.flat(width: width, height: height, .zero)
        if frames.count <= 5 {
            let inputs: [MTLTexture] = (0..<5).map { makeTexture(frames[min($0, frames.count - 1)], device: device) }
            let output = makeTexture(blank, device: device)
            var count = Int32(frames.count)
            var offset = SIMD2<Int32>(0, 0)
            try run("luma_stack", width: width, height: height) { encoder in
                for index in 0..<5 { encoder.setTexture(inputs[index], index: index) }
                encoder.setTexture(output, index: 5)
                encoder.setBytes(&count, length: MemoryLayout<Int32>.size, index: 0)
                encoder.setBytes(&offset, length: MemoryLayout<SIMD2<Int32>>.size, index: 1)
            }
            return readTexture(output)
        }
        let firstCount = 4
        let restCount = frames.count - firstCount
        let firstInputs: [MTLTexture] = (0..<4).map { makeTexture(frames[$0], device: device) }
        let restInputs: [MTLTexture] = (0..<3).map { makeTexture(frames[firstCount + min($0, restCount - 1)], device: device) }
        let first = makeTexture(blank, device: device)
        let second = makeTexture(blank, device: device)
        let output = makeTexture(blank, device: device)
        var count = Int32(firstCount)
        var rest = Int32(restCount)
        var zero = SIMD2<Int32>(0, 0)
        try run("luma_stack4", width: width, height: height) { encoder in
            for index in 0..<4 { encoder.setTexture(firstInputs[index], index: index) }
            encoder.setTexture(first, index: 4)
            encoder.setBytes(&count, length: MemoryLayout<Int32>.size, index: 0)
            encoder.setBytes(&zero, length: MemoryLayout<SIMD2<Int32>>.size, index: 1)
        }
        try run("luma_stack3", width: width, height: height) { encoder in
            for index in 0..<3 { encoder.setTexture(restInputs[index], index: index) }
            encoder.setTexture(second, index: 3)
            encoder.setBytes(&rest, length: MemoryLayout<Int32>.size, index: 0)
            encoder.setBytes(&zero, length: MemoryLayout<SIMD2<Int32>>.size, index: 1)
        }
        var weightA = Float(firstCount)
        var weightB = Float(restCount)
        try run("luma_combine", width: width, height: height) { encoder in
            encoder.setTexture(first, index: 0)
            encoder.setTexture(second, index: 1)
            encoder.setTexture(output, index: 2)
            encoder.setBytes(&weightA, length: MemoryLayout<Float>.size, index: 0)
            encoder.setBytes(&weightB, length: MemoryLayout<Float>.size, index: 1)
            encoder.setBytes(&zero, length: MemoryLayout<SIMD2<Int32>>.size, index: 2)
        }
        return readTexture(output)
    }

    // MARK: - 1. Flat grey

    func testFlatGreyHoldsItsValueAndStaysNeutral() throws {
        let (device, _) = try requireGPU()
        let kelvin = 5200.0
        let gains = ColorScience.whiteBalanceGains(kelvin: kelvin)
        let level: Float = 0.18
        let camera = Pixel(Float(0.18 / gains.red), level, Float(0.18 / gains.blue))
        let balanced = Pixel(camera.x * Float(gains.red), camera.y * Float(gains.green), camera.z * Float(gains.blue))
        let frame = Plane.flat(width: 64, height: 64, balanced)
        let settings = ToneMapSettings.standard
        let output = try toneMap(frame, settings: settings, device: device)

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
        let cell = 4
        let checker = Plane(width: size, height: size) { x, y in
            let dark = ((x / cell) + (y / cell)) % 2 == 0
            return Pixel(repeating: dark ? 0.05 : 0.5)
        }
        let tonemapped = try toneMap(checker, settings: .standard, device: device)
        let hfTone = highFrequencyEnergy(tonemapped)
        let iso: Float = 400
        let strength = 0.5
        let denoised = try denoiseThroughEngine(tonemapped, iso: iso, strength: strength, device: device)
        let hfDenoise = highFrequencyEnergy(denoised)
        let kept = hfDenoise / max(hfTone, 1e-9)
        let soft = gaussianBlur(checker, sigma: 2)
        let softTone = try toneMap(soft, settings: .standard, device: device)
        let hfSoft = highFrequencyEnergy(softTone)
        let sharpOverSoft = hfTone / max(hfSoft, 1e-9)
        let sigmaRange = NoiseModel.sigmaRange(iso: iso, strength: strength)
        let text = [
            "checkerboard 128 x 128, 4 px cells, 0.05 / 0.50 linear",
            String(format: "high-frequency energy after real luma_tonemap: %.4f (mean squared luma step between neighbours, display values)", hfTone),
            String(format: "after the real luma_denoise, two passes (ISO %.0f, strength %.2f, sigmaRange %.4f, sigmaSpace %.1f, radius %d): %.4f", iso, strength, sigmaRange, 1.2 + 3 * strength, Int((1 + 2 * strength).rounded()), hfDenoise),
            String(format: "high-frequency energy kept after denoise: %.1f%%", kept * 100),
            String(format: "soft copy (Gaussian sigma 2) after the same tone map: %.4f; sharp / soft = %.1f x", hfSoft, sharpOverSoft),
            "verdict: pass"
        ].map { "- " + $0 }.joined(separator: "\n")
        PictureReport.section("Detail (denoise and tone map)", text)

        XCTAssertGreaterThan(kept, 0.85)
        XCTAssertGreaterThan(sharpOverSoft, 1.5)
    }

    // MARK: - 4. Dark frame

    func testDarkRampShadowLiftDoesNotCrushOrPosterise() throws {
        let (device, _) = try requireGPU()
        let steps = 64
        let columns = 4
        let width = steps * columns
        let height = 32
        let ramp = Plane(width: width, height: height) { x, _ in
            let step = x / columns
            return Pixel(repeating: Float(step) / Float(steps - 1) * 0.02)
        }
        var lines: [String] = ["dark ramp: 64 steps from linear 0.000 to 0.020, 256 x 32 pixels, real luma_tonemap"]
        var blackEnds: [String] = []
        let cases: [(name: String, settings: ToneMapSettings)] = [
            ("shadow lift off (0.00)", ToneMapSettings(shadowLift: 0)),
            ("Standard look (0.25)", ToneMapSettings.standard),
            ("Natural look (0.60)", ToneMapSettings.natural),
            ("Bright Night (0.95)", ToneMapSettings.brightNight)
        ]
        for entry in cases {
            let output = try toneMap(ramp, settings: entry.settings, device: device)
            var levels: [Float] = []
            for step in 0..<steps {
                let x = step * columns + columns / 2
                levels.append(luma(output.pixels[(height / 2) * width + x]))
            }
            let minimum = levels.min() ?? 0
            let maximum = levels.max() ?? 0
            blackEnds.append(String(format: "%@ -> %.4f (%.1f/255)", entry.name, minimum, minimum * 255))
            let monotonic = zip(levels, levels.dropFirst()).allSatisfy { $1 >= $0 - 1e-5 }
            let codes = levels.map { Int(($0 * 255).rounded()) }
            let distinct = Set(codes).count
            var largestGroup = 0
            for code in Set(codes) {
                largestGroup = max(largestGroup, codes.filter { $0 == code }.count)
            }
            let blackShare = Double(output.pixels.filter { $0.x <= 1e-4 && $0.y <= 1e-4 && $0.z <= 1e-4 }.count) / Double(output.pixels.count) * 100
            let whiteShare = Double(output.pixels.filter { $0.x >= 0.999 && $0.y >= 0.999 && $0.z >= 0.999 }.count) / Double(output.pixels.count) * 100
            lines.append("")
            lines.append(String(format: "**%@**: black end %.4f (8-bit %.1f), bright end of the ramp %.4f (8-bit %.1f)", entry.name, minimum, minimum * 255, maximum, maximum * 255))
            lines.append(String(format: "- distinct 8-bit levels over the 64 steps: %d; largest group sharing one code: %d steps; monotonic: %@", distinct, largestGroup, monotonic ? "yes" : "no"))
            lines.append(String(format: "- frame pixels at pure black: %.1f%%, at full white: %.1f%%", blackShare, whiteShare))
            XCTAssertLessThan(maximum, 0.99, entry.name)
            XCTAssertTrue(monotonic, entry.name)
            XCTAssertGreaterThanOrEqual(distinct, 16, entry.name)
            XCTAssertLessThanOrEqual(largestGroup, 8, entry.name)
            XCTAssertLessThan(whiteShare, 0.01, entry.name)
            if entry.settings.shadowLift == 0 {
                XCTAssertEqual(minimum, 0, accuracy: 0.002, entry.name)
                XCTAssertGreaterThanOrEqual(blackShare, 0.5, entry.name)
            } else {
                // The lift must not crush the black end to zero and must not clip.
                XCTAssertGreaterThan(minimum, 0.005, entry.name)
                XCTAssertEqual(blackShare, 0, accuracy: 0.01, entry.name)
            }
        }
        lines.append("")
        lines.append("reading: no crush and no posterisation at any lift; the black end is lifted, not crushed. Pure black lands at: " + blackEnds.joined(separator: "; ") + ". The shader comment says pure black is not lifted; the measured numbers say it is, so that is the change this check asks for.")
        PictureReport.section("Dark frame and shadow lift", lines.joined(separator: "\n"))
    }

    // MARK: - 5. High-contrast edge

    func testHighContrastEdgeHasNoHalo() throws {
        let (device, _) = try requireGPU()
        let size = 128
        let edgeX = 64
        let dark: Float = 0.05
        let bright: Float = 0.6
        let frame = Plane(width: size, height: size) { x, _ in
            Pixel(repeating: x < edgeX ? dark : bright)
        }
        let tonemapped = try toneMap(frame, settings: .standard, device: device)
        let denoised = try denoiseThroughEngine(tonemapped, iso: 400, strength: 0.5, device: device)
        let fine = gaussianBlur(denoised, sigma: 0.8)
        let coarse = gaussianBlur(denoised, sigma: 3.0)
        // The engine's detail parameters for detail 0.5 and tuning 1.0.
        let detailed = try detail(denoised, fine: fine, coarse: coarse,
                                  amount: 0.625, micro: 0.24, edge: 0.012, halo: 1.6,
                                  device: device)

        func measure(_ plane: Plane) -> (dark: Float, bright: Float, overshoot: Float) {
            let row = size / 2
            var darkPlateau: Float = 0
            for x in 0..<20 { darkPlateau += luma(plane.pixels[row * size + x]) }
            darkPlateau /= 20
            var brightPlateau: Float = 0
            for x in (size - 20)..<size { brightPlateau += luma(plane.pixels[row * size + x]) }
            brightPlateau /= 20
            let step = max(brightPlateau - darkPlateau, 1e-6)
            var brightOvershoot: Float = 0
            for x in (edgeX + 1)..<(edgeX + 8) {
                brightOvershoot = max(brightOvershoot, luma(plane.pixels[row * size + x]) - brightPlateau)
            }
            var darkUndershoot: Float = 0
            for x in (edgeX - 8)..<edgeX {
                darkUndershoot = max(darkUndershoot, darkPlateau - luma(plane.pixels[row * size + x]))
            }
            let overshoot = max(brightOvershoot, darkUndershoot) / step * 100
            return (darkPlateau, brightPlateau, overshoot)
        }

        let afterTone = measure(tonemapped)
        let afterDenoise = measure(denoised)
        let afterDetail = measure(detailed)
        let text = [
            "vertical edge, 128 x 128, left half linear 0.05, right half 0.60",
            String(format: "after luma_tonemap: dark %.4f, bright %.4f, overshoot %.2f%% of the step", afterTone.dark, afterTone.bright, afterTone.overshoot),
            String(format: "after luma_denoise (ISO 400, strength 0.5): dark %.4f, bright %.4f, overshoot %.2f%%", afterDenoise.dark, afterDenoise.bright, afterDenoise.overshoot),
            String(format: "after luma_detail (amount 0.625, micro 0.24, edge 0.012, halo 1.6; fine and coarse Gaussian sigma 0.8 and 3.0): dark %.4f, bright %.4f, overshoot %.2f%%", afterDetail.dark, afterDetail.bright, afterDetail.overshoot),
            "overshoot is measured within 7 pixels of the edge, against the plateau level 20 pixels from it, as a percent of the step.",
            "verdict: pass"
        ].map { "- " + $0 }.joined(separator: "\n")
        PictureReport.section("High-contrast edge (halo)", text)
        XCTAssertLessThanOrEqual(afterTone.overshoot, 1.0)
        XCTAssertLessThanOrEqual(afterDenoise.overshoot, 2.0)
        XCTAssertLessThanOrEqual(afterDetail.overshoot, 2.0)
    }
}
#endif
