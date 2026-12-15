import CoreImage
import Foundation
import ImageIO
import Metal
import simd
import UIKit
import UniformTypeIdentifiers

/// Luma's own photo engine.
///
/// Stages, in order: read the Bayer frame and demosaic it ourselves, subtract
/// the dark bias, align every frame to the reference, merge in tiles (mean,
/// fusion, lighten or star stack), straighten the horizon, apply white balance,
/// tone map with region curves, denoise with an edge-aware filter tuned by ISO
/// and lens, add multi-scale detail with a halo guard, protect skin, apply the
/// look, then encode 10-bit Display P3 once.
///
/// The heavy work runs on the GPU. The caller runs this off the main thread and
/// receives progress through the report closure.
final class LumaEngine {
    static let shared = LumaEngine()

    /// Non-nil when one or more compute kernels failed to load. The app shows
    /// this rather than silently running a degraded pipeline.
    private(set) static var kernelReport: String?

    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let context: CIContext
    private let linearSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        ?? CGColorSpaceCreateDeviceRGB()
    private let outputSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()
    private let kernels: Kernels?

    struct Kernels {
        let demosaic: MTLComputePipelineState
        let flat: MTLComputePipelineState
        let denoise: MTLComputePipelineState
        let fuse: MTLComputePipelineState
        let stack: MTLComputePipelineState
        let stack4: MTLComputePipelineState
        let stack3: MTLComputePipelineState
        let combine: MTLComputePipelineState
        let lighten: MTLComputePipelineState
        let copy: MTLComputePipelineState
        let tonemap: MTLComputePipelineState
        let detail: MTLComputePipelineState
        let skin: MTLComputePipelineState
    }

    enum EngineError: LocalizedError {
        case decodeFailed
        case gpuUnavailable
        case encodeFailed

        var errorDescription: String? {
            switch self {
            case .decodeFailed: "The captured frame could not be decoded."
            case .gpuUnavailable: "The GPU is not available on this iPhone."
            case .encodeFailed: "The finished photo could not be encoded."
            }
        }
    }

    private init() {
        let metalDevice = MTLCreateSystemDefaultDevice()
        device = metalDevice
        commandQueue = metalDevice?.makeCommandQueue()
        var options: [CIContextOption: Any] = [:]
        options[.workingColorSpace] = linearSpace
        options[.cacheIntermediates] = false
        if let metalDevice {
            context = CIContext(mtlDevice: metalDevice, options: options)
        } else {
            context = CIContext(options: options)
        }
        kernels = LumaEngine.loadKernels(device: metalDevice)
    }

    private static func loadKernels(device: MTLDevice?) -> Kernels? {
        guard let device else {
            kernelReport = "No Metal device."
            return nil
        }
        guard let library = device.makeDefaultLibrary() else {
            kernelReport = "default.metallib is not in the app bundle."
            NSLog("Luma engine: %@", kernelReport ?? "")
            return nil
        }
        var missing: [String] = []
        func pipeline(_ name: String) -> MTLComputePipelineState? {
            guard let function = library.makeFunction(name: name) else {
                missing.append(name)
                return nil
            }
            guard let state = try? device.makeComputePipelineState(function: function) else {
                missing.append("\(name) (pipeline)")
                return nil
            }
            return state
        }
        let demosaic = pipeline("luma_demosaic")
        let flat = pipeline("luma_flat_field")
        let denoise = pipeline("luma_denoise")
        let fuse = pipeline("luma_fuse")
        let stack = pipeline("luma_stack")
        let stack4 = pipeline("luma_stack4")
        let stack3 = pipeline("luma_stack3")
        let combine = pipeline("luma_combine")
        let lighten = pipeline("luma_lighten")
        let copy = pipeline("luma_copy")
        let tonemap = pipeline("luma_tonemap")
        let detail = pipeline("luma_detail")
        let skin = pipeline("luma_skin")

        guard missing.isEmpty,
              let demosaic, let flat, let denoise, let fuse, let stack,
              let stack4, let stack3, let combine, let lighten, let copy,
              let tonemap, let detail, let skin else {
            kernelReport = "Engine kernels missing: \(missing.joined(separator: ", "))"
            NSLog("Luma engine: %@", kernelReport ?? "")
            return nil
        }
        kernelReport = nil
        return Kernels(demosaic: demosaic,
                       flat: flat,
                       denoise: denoise,
                       fuse: fuse,
                       stack: stack,
                       stack4: stack4,
                       stack3: stack3,
                       combine: combine,
                       lighten: lighten,
                       copy: copy,
                       tonemap: tonemap,
                       detail: detail,
                       skin: skin)
    }

    // MARK: - Develop

    struct Request {
        var bundle: CaptureBundle
        var look: Look
        var denoise: Double
        var detail: Double = 0.5
        var hdrEnabled: Bool
        var nightEnabled: Bool
        var manualKelvin: Int?
        var outputURL: URL
        var mode: CaptureMode = .photo
        var lensID: String = ""
        var lensZoom: Double = 1
        var tuning: LensTuning?
        var calibration = CalibrationSnapshot()
        var skinProtect: Bool = true
        var budget = DeviceBudget()
        /// Per-stage timings, peak memory and thermal state. Off by default.
        var measure: Bool = false
        /// Straighten the horizon from the roll the camera recorded.
        var straightenHorizon: Bool = false
    }

    func develop(_ request: Request, report: (Double, String) -> Void) throws -> DevelopedPhoto {
        let start = Date()
        let recorder: MetricsRecorder? = request.measure ? MetricsRecorder() : nil
        func stage(_ value: Double, _ text: String) {
            recorder?.mark(text)
            report(value, text)
        }

        let bundle = request.bundle
        guard bundle.frames.isEmpty == false else { throw EngineError.decodeFailed }

        stage(0.03, "Reading RAW")
        let referenceIndex = min(max(bundle.referenceIndex, 0), bundle.frames.count - 1)
        let referenceFrame = bundle.frames[referenceIndex]

        var decoded: [(image: CIImage, source: String, own: Bool)] = []
        for frame in bundle.frames {
            if let own = ownDevelop(url: frame.url, calibration: request.calibration) {
                decoded.append(own)
            } else if let fallback = RawDeveloper.develop(url: frame.url, options: .init()) {
                decoded.append((decodeOrientation(fallback), fallback.source, false))
            }
        }
        guard decoded.count == bundle.frames.count, decoded.isEmpty == false else {
            throw EngineError.decodeFailed
        }

        var reference = decoded[referenceIndex].image
        var sourceNote = decoded[referenceIndex].source
        let ownCount = decoded.filter { $0.own }.count
        let flatApplied = decoded.contains { $0.source.contains("flat field") }
        if ownCount == decoded.count, decoded.count > 1 {
            sourceNote = "Luma demosaic and merge, \(decoded.count) frames"
            if flatApplied { sourceNote += " · flat field" }
        } else if ownCount == 0, decoded.count > 1 {
            sourceNote += " · system demosaic, Luma merge"
        }

        // A very large frame is scaled down only when the phone cannot hold it.
        // The merge output is one full-size RGBA16 texture, so it counts too.
        let ceiling = max(384 * 1024 * 1024, Int(ProcessInfo.processInfo.physicalMemory) / 3)
        let outputLimit = max(1_000_000, ceiling / 16)
        let budgetPixels = max(1_000_000, min(request.budget.maxPixels, outputLimit))
        var scaledNote: String?
        if Int(reference.extent.width * reference.extent.height) > budgetPixels {
            let scale = sqrt(Double(budgetPixels) / Double(reference.extent.width * reference.extent.height))
            let transform = CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale))
            decoded = decoded.map { (image: $0.image.transformed(by: transform), source: $0.source, own: $0.own) }
            reference = decoded[referenceIndex].image
            scaledNote = String(format: "scaled to %.1f MP for memory", Double(budgetPixels) / 1_000_000)
            sourceNote += " · \(scaledNote ?? "")"
        }

        // Exposure gain of each frame in the reference frame's units, from the
        // shutter time and ISO the capture recorded. A same-exposure stack
        // (mean, star, lighten) gets all ones.
        let referenceExposure = referenceFrame.exposureSeconds > 0 && referenceFrame.iso > 0
        var frameGains: [Float] = bundle.frames.map { frame in
            guard referenceExposure, frame.exposureSeconds > 0, frame.iso > 0 else { return 1 }
            return PhotoTuning.exposureGain(seconds: frame.exposureSeconds,
                                            iso: frame.iso,
                                            referenceSeconds: referenceFrame.exposureSeconds,
                                            referenceISO: referenceFrame.iso)
        }

        // One decoded frame is a full-size RGBA16 texture. A 7-frame 12 MP
        // stack is 672 MB before the merge starts, so trim to what fits.
        var memoryTrimNote: String?
        var trimmedCount = 0
        let frameBytes = max(Int(reference.extent.width * reference.extent.height) * 8, 1)
        // Room for the merge output as well as the working textures.
        let reserve = frameBytes + 96 * 1024 * 1024
        let maxFrames = max(1, (ceiling - reserve) / max(frameBytes, 1) / 2)
        if decoded.count > maxFrames {
            var trimmed = Array(decoded.prefix(maxFrames))
            var newReference = referenceIndex
            if referenceIndex >= maxFrames {
                trimmed[maxFrames - 1] = decoded[referenceIndex]
                newReference = maxFrames - 1
            }
            trimmedCount = decoded.count - trimmed.count
            decoded = trimmed
            let referenceGain = frameGains[min(referenceIndex, frameGains.count - 1)]
            frameGains = Array(frameGains.prefix(maxFrames))
            if referenceIndex >= maxFrames {
                frameGains[maxFrames - 1] = referenceGain
            }
            reference = decoded[newReference].image
            memoryTrimNote = "\(trimmedCount) frame\(trimmedCount == 1 ? "" : "s") skipped: memory ceiling"
            sourceNote += " · \(memoryTrimNote ?? "")"
        }
        let activeReferenceIndex = min(max(referenceIndex, 0), decoded.count - 1)

        let tuning = request.tuning ?? LensTuning.standard(lensID: request.lensID, displayZoom: request.lensZoom)
        let mode = effectiveMerge(request: request)
        var merged = false
        var mergeNote: String?

        if decoded.count > 1, mode != .single, let kernels {
            stage(0.14, "Aligning \(decoded.count) frames")
            var aligned: [CIImage] = []
            var alignedGains: [Float] = []
            var rejected = 0
            let referencePlane = FrameAligner.lumaPlane(from: reference, context: context)
            for (index, frame) in decoded.enumerated() {
                var image = frame.image
                if index != activeReferenceIndex {
                    // A frame we cannot measure or register is not merged:
                    // merging it unaligned would double edges, and calling the
                    // result aligned would make the note a lie.
                    guard let referencePlane,
                          let targetPlane = FrameAligner.lumaPlane(from: image, context: context) else {
                        rejected += 1
                        continue
                    }
                    let transform = FrameAligner.estimateTransform(reference: referencePlane, target: targetPlane)
                    guard transform.confidence > 0.15 else {
                        rejected += 1
                        continue
                    }
                    image = FrameAligner.aligned(image,
                                                 transform: transform,
                                                 referenceExtent: reference.extent,
                                                 planeWidth: referencePlane.width,
                                                 planeHeight: referencePlane.height)
                }
                aligned.append(image.oriented(.up))
                alignedGains.append(index < frameGains.count ? frameGains[index] : 1)
            }

            if aligned.count >= 2 {
                stage(0.30, mergeStage(mode))
                if let result = mergeTiled(aligned, gains: alignedGains, mode: mode, extent: reference.extent.integral, ceiling: ceiling, kernels: kernels) {
                    reference = result.image
                    mergeNote = result.note
                    merged = true
                    sourceNote = "\(sourceNote) · \(result.note)"
                } else {
                    mergeNote = "Single frame: the merge could not run on this iPhone."
                    sourceNote = "\(sourceNote) · \(mergeNote ?? "")"
                }
                if rejected > 0 {
                    sourceNote += " · \(rejected) frame\(rejected == 1 ? "" : "s") could not be aligned and was left out"
                }
            } else {
                // Every other frame was left out (or could not be measured):
                // the saved photo is the reference frame alone. Rebuild the
                // note so it does not claim a merge that never happened.
                let dropped = rejected > 0 ? rejected : max(decoded.count - 1, 0)
                let verb = dropped == 1 ? "was" : "were"
                mergeNote = dropped > 0
                    ? "Single frame: \(dropped) frame\(dropped == 1 ? "" : "s") could not be aligned and \(verb) left out."
                    : "Single frame: no other frames were merged."
                var rebuilt = decoded[activeReferenceIndex].source
                if flatApplied && !rebuilt.contains("flat field") { rebuilt += " · flat field" }
                if let scaledNote { rebuilt += " · \(scaledNote)" }
                if let memoryTrimNote { rebuilt += " · \(memoryTrimNote)" }
                rebuilt += " · \(mergeNote ?? "")"
                sourceNote = rebuilt
            }
        } else if decoded.count > 1, kernels == nil {
            mergeNote = "Single frame: this iPhone cannot run the merge kernels."
            sourceNote = "\(sourceNote) · \(mergeNote ?? "")"
        }

        // The horizon: one decision for the plan and the note. The flat field
        // already ran in sensor space, where its map belongs, and every frame is
        // upright here, so this is the only rotation and EXIF orientation stays 1.
        var straightenNote: String?
        let straighten = GeometryMath.straightenDecision(rollDegrees: bundle.rollDegrees,
                                                         width: Int(reference.extent.width.rounded()),
                                                         height: Int(reference.extent.height.rounded()),
                                                         enabled: request.straightenHorizon)
        if let plan = straighten.plan {
            stage(0.46, "Straightening horizon")
            let radians = plan.rotationDegrees * .pi / 180
            let rotated = reference.transformed(by: CGAffineTransform(rotationAngle: CGFloat(radians)))
            let centre = CGPoint(x: rotated.extent.midX, y: rotated.extent.midY)
            let rect = CGRect(x: (centre.x - CGFloat(plan.width) / 2).rounded(),
                              y: (centre.y - CGFloat(plan.height) / 2).rounded(),
                              width: CGFloat(plan.width),
                              height: CGFloat(plan.height))
            reference = rotated.cropped(to: rect)
                .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            straightenNote = straighten.note(rollDegrees: bundle.rollDegrees)
            sourceNote += " · \(straightenNote ?? "")"
        }
        if request.measure {
            sourceNote += String(format: " · roll %.1f°", bundle.rollDegrees)
            if straightenNote == nil {
                sourceNote += " · \(straighten.note(rollDegrees: bundle.rollDegrees))"
            }
        }

        stage(0.50, "White balance")
        if let kelvin = request.manualKelvin, kelvin > 0 {
            reference = applyWhiteBalance(reference, kelvin: Double(kelvin))
        }

        stage(0.58, "Tone mapping")
        let faceMask = request.mode == .nightPortrait ? faceMaskTexture(for: reference) : nil
        reference = toneMap(reference, look: request.look, mode: request.mode, tuning: tuning,
                            skinProtect: request.skinProtect,
                            faceMask: faceMask,
                            kernels: kernels)

        stage(0.70, "Removing noise")
        let iso = referenceFrame.iso
        reference = denoise(reference,
                            strength: request.denoise * tuning.denoiseScale,
                            iso: iso,
                            starProtect: mode == .star,
                            readNoise: request.calibration.readNoise,
                            kernels: kernels)

        stage(0.80, "Adding detail")
        reference = addDetail(reference, amount: request.detail * tuning.detailAmount, kernels: kernels)

        if request.skinProtect, let kernels {
            stage(0.85, "Protecting skin tones")
            reference = protectSkin(reference, kernels: kernels)
        }

        stage(0.89, "Applying \(request.look.title.lowercased()) look")
        reference = applyLook(reference, look: request.look)

        stage(0.93, "Encoding Display P3")
        let extent = reference.extent.integral
        guard extent.width > 0, extent.height > 0 else { throw EngineError.decodeFailed }
        guard let cgImage = context.createCGImage(reference.clampedToExtent().cropped(to: extent),
                                                  from: extent,
                                                  format: .RGBA16,
                                                  colorSpace: outputSpace) else {
            throw EngineError.encodeFailed
        }

        try writeHEIF(cgImage, to: request.outputURL, frame: referenceFrame, mode: request.mode)

        let thumbnail = makeThumbnail(cgImage)
        let milliseconds = Int(Date().timeIntervalSince(start) * 1000)
        report(1.0, "Saved")

        var dropReasons: [String] = []
        if bundle.droppedFrames > 0 { dropReasons.append("motion") }
        if trimmedCount > 0 { dropReasons.append("memory ceiling") }
        let metrics = recorder?.finish(droppedFrames: bundle.droppedFrames + trimmedCount,
                                       dropReasons: dropReasons,
                                       mergedFrames: merged ? decoded.count : 1,
                                       memoryTrimNote: memoryTrimNote)
        let finalNote = metrics.map { "\(sourceNote) · \($0.summary)" } ?? sourceNote

        return DevelopedPhoto(url: request.outputURL,
                              pixelWidth: cgImage.width,
                              pixelHeight: cgImage.height,
                              milliseconds: milliseconds,
                              merged: merged,
                              mergeNote: mergeNote,
                              sourceNote: finalNote,
                              thumbnail: thumbnail,
                              metrics: metrics)
    }

    private func effectiveMerge(request: Request) -> MergeKind {
        switch request.mode.merge {
        case .single:
            return .single
        case .fuse:
            return request.hdrEnabled ? .fuse : .mean
        case .mean:
            return request.nightEnabled ? .mean : .single
        case .star, .lighten:
            return request.mode.merge
        }
    }

    private func mergeStage(_ mode: MergeKind) -> String {
        switch mode {
        case .mean: "Averaging frames"
        case .star: "Stacking stars"
        case .lighten: "Collecting light"
        case .fuse: "Fusing exposures"
        case .single: "Merging"
        }
    }

    // MARK: - Own RAW path

    private func ownDevelop(url: URL, calibration: CalibrationSnapshot) -> (image: CIImage, source: String, own: Bool)? {
        guard let kernels, let bayer = DNGReader.read(url: url) else { return nil }
        guard let raw = makeRawTexture(bayer),
              let bias = makeBiasTexture(calibration),
              let output = makeTexture(width: bayer.width, height: bayer.height) else { return nil }

        var cfa = Int32(bayer.cfa)
        var black = SIMD4<Float>(bayer.black[0], bayer.black[1], bayer.black[2], bayer.black[3])
        var white = bayer.white
        var wb = SIMD3<Float>(bayer.neutral.0, bayer.neutral.1, bayer.neutral.2)
        var biasStrength: Float = calibration.bias == nil ? 0 : 1
        var matrix = simd_float3x3(rows: [
            SIMD3<Float>(bayer.cameraToP3[0], bayer.cameraToP3[1], bayer.cameraToP3[2]),
            SIMD3<Float>(bayer.cameraToP3[3], bayer.cameraToP3[4], bayer.cameraToP3[5]),
            SIMD3<Float>(bayer.cameraToP3[6], bayer.cameraToP3[7], bayer.cameraToP3[8])
        ])
        let demosaicTuning = PhotoTuning.demosaic()
        var tune = SIMD4<Float>(demosaicTuning.greenGradient, demosaicTuning.edgeDirected,
                                demosaicTuning.clampGreen, 0)

        do {
            try dispatch(kernels.demosaic, width: bayer.width, height: bayer.height) { encoder in
                encoder.setTexture(raw, index: 0)
                encoder.setTexture(output, index: 1)
                encoder.setTexture(bias, index: 2)
                encoder.setBytes(&cfa, length: MemoryLayout<Int32>.size, index: 0)
                encoder.setBytes(&black, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
                encoder.setBytes(&white, length: MemoryLayout<Float>.size, index: 2)
                encoder.setBytes(&wb, length: MemoryLayout<SIMD3<Float>>.size, index: 3)
                encoder.setBytes(&biasStrength, length: MemoryLayout<Float>.size, index: 4)
                encoder.setBytes(&matrix, length: MemoryLayout<simd_float3x3>.size, index: 5)
                encoder.setBytes(&tune, length: MemoryLayout<SIMD4<Float>>.size, index: 6)
            }
        } catch {
            return nil
        }

        guard var image = CIImage(mtlTexture: output, options: [.colorSpace: linearSpace]) else { return nil }
        var noteSuffix = ""
        // The flat field belongs to the sensor, so it must run before the
        // orientation is applied. After a 90 degree turn it would be rotated.
        if calibration.flat != nil, let corrected = applyFlat(image, calibration: calibration, kernels: kernels) {
            image = corrected
            noteSuffix = " · flat field"
        }
        let orientation = RawDeveloper.exifOrientation(url: url)
        if [5, 6, 7, 8].contains(orientation),
           image.extent.width > image.extent.height,
           let value = CGImagePropertyOrientation(rawValue: UInt32(orientation)) {
            image = image.oriented(value)
        }
        let megapixels = Double(bayer.width * bayer.height) / 1_000_000
        let note = bayer.hasColorMatrix
            ? String(format: "Luma demosaic and colour matrix, %.1f MP", megapixels) + noteSuffix
            : String(format: "Luma demosaic, no colour matrix in the DNG, %.1f MP", megapixels) + noteSuffix
        return (image, note, true)
    }

    // MARK: - Merge

    private func mergeTiled(_ images: [CIImage],
                            gains: [Float],
                            mode: MergeKind,
                            extent: CGRect,
                            ceiling: Int,
                            kernels: Kernels) -> (image: CIImage, note: String)? {
        let width = Int(extent.width.rounded())
        let height = Int(extent.height.rounded())
        guard width > 0, height > 0, let output = makeTexture(width: width, height: height) else { return nil }
        let tiles = TilePlanner.plan(width: width, height: height, frames: images.count, ceiling: ceiling)
        guard tiles.isEmpty == false else { return nil }

        for tile in tiles {
            let rect = CGRect(x: tile.x, y: tile.y, width: tile.width, height: tile.height)
            var inputs: [MTLTexture] = []
            for image in images {
                guard let texture = renderTile(image, rect: rect) else { return nil }
                inputs.append(texture)
            }
            let offset = SIMD2<Int32>(Int32(tile.x), Int32(tile.y))

            do {
                switch mode {
                case .mean, .star:
                    try mergeMean(inputs: inputs, output: output, tile: tile, offset: offset, kernels: kernels)
                case .lighten:
                    try mergeLighten(inputs: inputs, gains: gains, output: output,
                                     tile: tile, offset: offset, kernels: kernels)
                case .fuse:
                    guard inputs.count >= 3 else { return nil }
                    let bracket = PhotoTuning.bracket()
                    var shadowHigh = bracket.shadowHigh
                    var shadowPower = bracket.shadowPower
                    var highlightLow = bracket.highlightLow
                    var highlightHigh = bracket.highlightHigh
                    var tileOffset = offset
                    var frameGains = SIMD3<Float>(gains.count > 0 ? gains[0] : 1,
                                                  gains.count > 1 ? gains[1] : 1,
                                                  gains.count > 2 ? gains[2] : 1)
                    try dispatch(kernels.fuse, width: tile.width, height: tile.height) { encoder in
                        encoder.setTexture(inputs[0], index: 0)
                        encoder.setTexture(inputs[1], index: 1)
                        encoder.setTexture(inputs[2], index: 2)
                        encoder.setTexture(output, index: 3)
                        encoder.setBytes(&shadowHigh, length: MemoryLayout<Float>.size, index: 0)
                        encoder.setBytes(&shadowPower, length: MemoryLayout<Float>.size, index: 1)
                        encoder.setBytes(&highlightLow, length: MemoryLayout<Float>.size, index: 2)
                        encoder.setBytes(&highlightHigh, length: MemoryLayout<Float>.size, index: 3)
                        encoder.setBytes(&tileOffset, length: MemoryLayout<SIMD2<Int32>>.size, index: 4)
                        encoder.setBytes(&frameGains, length: MemoryLayout<SIMD3<Float>>.size, index: 5)
                    }
                case .single:
                    try dispatch(kernels.copy, width: tile.width, height: tile.height) { encoder in
                        encoder.setTexture(inputs[0], index: 0)
                        encoder.setTexture(output, index: 1)
                        var tileOffset = offset
                        encoder.setBytes(&tileOffset, length: MemoryLayout<SIMD2<Int32>>.size, index: 0)
                    }
                }
            } catch {
                return nil
            }
        }

        guard let image = CIImage(mtlTexture: output, options: [.colorSpace: linearSpace])?.cropped(to: extent) else {
            return nil
        }
        let note: String
        switch mode {
        case .mean: note = "Mean stack of \(images.count) frames, aligned"
        case .star: note = "Star stack of \(images.count) frames, aligned"
        case .lighten: note = "Lighten stack of \(images.count) frames"
        case .fuse: note = "Exposure fusion of \(images.count) frames, aligned"
        case .single: note = "Single frame"
        }
        return (image, note)
    }

    private func mergeMean(inputs: [MTLTexture],
                           output: MTLTexture,
                           tile: TilePlanner.Tile,
                           offset: SIMD2<Int32>,
                           kernels: Kernels) throws {
        if inputs.count <= 5 {
            try dispatch(kernels.stack, width: tile.width, height: tile.height) { encoder in
                for index in 0..<5 {
                    encoder.setTexture(inputs[min(index, inputs.count - 1)], index: index)
                }
                encoder.setTexture(output, index: 5)
                var count = Int32(inputs.count)
                var tileOffset = offset
                encoder.setBytes(&count, length: MemoryLayout<Int32>.size, index: 0)
                encoder.setBytes(&tileOffset, length: MemoryLayout<SIMD2<Int32>>.size, index: 1)
            }
            return
        }

        // Six or seven frames: mean of the first four, mean of the rest, then a
        // weighted combine. That is an exact mean, not an exponential one.
        guard let first = makeTexture(width: tile.width, height: tile.height),
              let second = makeTexture(width: tile.width, height: tile.height) else {
            throw EngineError.gpuUnavailable
        }
        let firstCount = 4
        let restCount = inputs.count - firstCount
        try dispatch(kernels.stack4, width: tile.width, height: tile.height) { encoder in
            for index in 0..<4 { encoder.setTexture(inputs[index], index: index) }
            encoder.setTexture(first, index: 4)
            var count = Int32(firstCount)
            var zero = SIMD2<Int32>(0, 0)
            encoder.setBytes(&count, length: MemoryLayout<Int32>.size, index: 0)
            encoder.setBytes(&zero, length: MemoryLayout<SIMD2<Int32>>.size, index: 1)
        }
        try dispatch(kernels.stack3, width: tile.width, height: tile.height) { encoder in
            for index in 0..<3 {
                encoder.setTexture(inputs[firstCount + min(index, restCount - 1)], index: index)
            }
            encoder.setTexture(second, index: 3)
            var count = Int32(restCount)
            var zero = SIMD2<Int32>(0, 0)
            encoder.setBytes(&count, length: MemoryLayout<Int32>.size, index: 0)
            encoder.setBytes(&zero, length: MemoryLayout<SIMD2<Int32>>.size, index: 1)
        }
        try dispatch(kernels.combine, width: tile.width, height: tile.height) { encoder in
            encoder.setTexture(first, index: 0)
            encoder.setTexture(second, index: 1)
            encoder.setTexture(output, index: 2)
            var weightA = Float(firstCount)
            var weightB = Float(restCount)
            var tileOffset = offset
            encoder.setBytes(&weightA, length: MemoryLayout<Float>.size, index: 0)
            encoder.setBytes(&weightB, length: MemoryLayout<Float>.size, index: 1)
            encoder.setBytes(&tileOffset, length: MemoryLayout<SIMD2<Int32>>.size, index: 2)
        }
    }

    /// One `luma_lighten` pass over up to seven frames. The kernel pads unused
    /// slots with inputs[0], so the engine always binds all seven textures.
    private func mergeLighten(inputs: [MTLTexture],
                              gains: [Float],
                              output: MTLTexture,
                              tile: TilePlanner.Tile,
                              offset: SIMD2<Int32>,
                              kernels: Kernels) throws {
        guard inputs.count >= 1, inputs.count <= 7 else { throw EngineError.gpuUnavailable }
        var count = Int32(inputs.count)
        var highlightHigh = PhotoTuning.bracket().highlightHigh
        var padded = [Float](repeating: 1, count: 7)
        for index in 0..<inputs.count {
            padded[index] = index < gains.count ? gains[index] : 1
        }
        var tileOffset = offset
        try dispatch(kernels.lighten, width: tile.width, height: tile.height) { encoder in
            for index in 0..<7 {
                encoder.setTexture(index < inputs.count ? inputs[index] : inputs[0], index: index)
            }
            encoder.setTexture(output, index: 7)
            encoder.setBytes(&count, length: MemoryLayout<Int32>.size, index: 0)
            encoder.setBytes(&tileOffset, length: MemoryLayout<SIMD2<Int32>>.size, index: 1)
            padded.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress {
                    encoder.setBytes(base, length: 7 * MemoryLayout<Float>.size, index: 2)
                }
            }
            encoder.setBytes(&highlightHigh, length: MemoryLayout<Float>.size, index: 3)
        }
    }

    // MARK: - Stages

    private func decodeOrientation(_ decoded: RawDeveloper.Output) -> CIImage {
        var image = decoded.image
        if decoded.isRaw, decoded.orientation != 1, [5, 6, 7, 8].contains(decoded.orientation) {
            let sensorIsLandscape = image.extent.width > image.extent.height
            if sensorIsLandscape, let orientation = CGImagePropertyOrientation(rawValue: UInt32(decoded.orientation)) {
                image = image.oriented(orientation)
            }
        }
        return image
    }

    private func applyFlat(_ image: CIImage, calibration: CalibrationSnapshot, kernels: Kernels) -> CIImage? {
        guard let flat = calibration.flat,
              calibration.flatWidth > 0,
              calibration.flatHeight > 0,
              let gain = makeMapTexture(flat, width: calibration.flatWidth, height: calibration.flatHeight) else {
            return nil
        }
        let extent = image.extent.integral
        guard let input = render(image, extent: extent),
              let output = makeTexture(width: Int(extent.width), height: Int(extent.height)) else { return nil }
        var colorGain = SIMD3<Float>(calibration.colorGain.0, calibration.colorGain.1, calibration.colorGain.2)
        do {
            try dispatch(kernels.flat, width: output.width, height: output.height) { encoder in
                encoder.setTexture(input, index: 0)
                encoder.setTexture(output, index: 1)
                encoder.setTexture(gain, index: 2)
                encoder.setBytes(&colorGain, length: MemoryLayout<SIMD3<Float>>.size, index: 0)
            }
        } catch {
            return nil
        }
        return CIImage(mtlTexture: output, options: [.colorSpace: linearSpace])?.cropped(to: extent)
    }

    /// The same `CIColorMatrix` white balance the picture bench runs, from
    /// `PhotoLook` in LumaMath.
    private func applyWhiteBalance(_ image: CIImage, kelvin: Double) -> CIImage {
        PhotoLook.applyWhiteBalance(image, kelvin: kelvin)
    }

    private func toneMap(_ image: CIImage,
                         look: Look,
                         mode: CaptureMode,
                         tuning: LensTuning,
                         skinProtect: Bool,
                         faceMask: MTLTexture?,
                         kernels: Kernels?) -> CIImage {
        guard let kernels else {
            let curve = CIFilter(name: "CIToneCurve")
            curve?.setValue(image, forKey: kCIInputImageKey)
            // The same curve the kernel runs, sampled at five points.
            for (index, point) in ColorScience.toneCurvePoints().enumerated() {
                curve?.setValue(CIVector(x: point.x, y: point.y), forKey: "inputPoint\(index)")
            }
            return curve?.outputImage ?? image
        }

        let extent = image.extent.integral
        guard let input = render(image, extent: extent),
              let output = makeTexture(width: Int(extent.width), height: Int(extent.height)),
              let mask = faceMask ?? makeMapTexture([0], width: 1, height: 1) else { return image }
        do {
            let parameters = PhotoTuning.toneMap(look: look, mode: mode,
                                                 tuningContrast: tuning.contrast,
                                                 skinProtect: skinProtect)
            var exposure = parameters.exposure
            var contrast = parameters.contrast
            var shadowLift = parameters.shadowLift
            var whitePoint = parameters.whitePoint
            var skyLift = parameters.skyLift
            var foliageLift = parameters.foliageLift
            var skin = parameters.skinProtect
            var face = parameters.faceProtect
            try dispatch(kernels.tonemap, width: output.width, height: output.height) { encoder in
                encoder.setTexture(input, index: 0)
                encoder.setTexture(output, index: 1)
                encoder.setTexture(mask, index: 2)
                encoder.setBytes(&exposure, length: MemoryLayout<Float>.size, index: 0)
                encoder.setBytes(&contrast, length: MemoryLayout<Float>.size, index: 1)
                encoder.setBytes(&shadowLift, length: MemoryLayout<Float>.size, index: 2)
                encoder.setBytes(&whitePoint, length: MemoryLayout<Float>.size, index: 3)
                encoder.setBytes(&skyLift, length: MemoryLayout<Float>.size, index: 4)
                encoder.setBytes(&foliageLift, length: MemoryLayout<Float>.size, index: 5)
                encoder.setBytes(&skin, length: MemoryLayout<Float>.size, index: 6)
                encoder.setBytes(&face, length: MemoryLayout<Float>.size, index: 7)
            }
            return CIImage(mtlTexture: output, options: [.colorSpace: linearSpace])?.cropped(to: extent) ?? image
        } catch {
            return image
        }
    }

    private func denoise(_ image: CIImage,
                         strength: Double,
                         iso: Float,
                         starProtect: Bool,
                         readNoise: Float,
                         kernels: Kernels?) -> CIImage {
        let clampedStrength = min(max(strength, 0), 1)
        guard clampedStrength > 0.03 else { return image }
        let parameters = PhotoTuning.denoise(iso: iso, strength: clampedStrength, readNoise: readNoise)
        let sigmaRange = parameters.sigmaRange
        let radius = parameters.radius
        let sigmaSpace = parameters.sigmaSpace

        guard let kernels else {
            let filter = CIFilter(name: "CINoiseReduction")
            filter?.setValue(image, forKey: kCIInputImageKey)
            filter?.setValue(0.02 + 0.06 * clampedStrength, forKey: "inputNoiseLevel")
            filter?.setValue(0.4, forKey: "inputSharpness")
            return filter?.outputImage ?? image
        }

        let extent = image.extent.integral
        guard var current = render(image, extent: extent) else { return image }
        for (dx, dy) in [(1, 0), (0, 1)] {
            guard let output = makeTexture(width: current.width, height: current.height) else { return image }
            do {
                var range = sigmaRange
                var space = sigmaSpace
                var passes = Int32(radius)
                var stepX = Int32(dx)
                var stepY = Int32(dy)
                var protect: Float = starProtect ? 0.85 : 0
                try dispatch(kernels.denoise, width: output.width, height: output.height) { encoder in
                    encoder.setTexture(current, index: 0)
                    encoder.setTexture(output, index: 1)
                    encoder.setBytes(&range, length: MemoryLayout<Float>.size, index: 0)
                    encoder.setBytes(&space, length: MemoryLayout<Float>.size, index: 1)
                    encoder.setBytes(&passes, length: MemoryLayout<Int32>.size, index: 2)
                    encoder.setBytes(&stepX, length: MemoryLayout<Int32>.size, index: 3)
                    encoder.setBytes(&stepY, length: MemoryLayout<Int32>.size, index: 4)
                    encoder.setBytes(&protect, length: MemoryLayout<Float>.size, index: 5)
                }
            } catch {
                return image
            }
            current = output
        }
        return CIImage(mtlTexture: current, options: [.colorSpace: linearSpace])?.cropped(to: extent) ?? image
    }

    private func addDetail(_ image: CIImage, amount: Double, kernels: Kernels?) -> CIImage {
        let extent = image.extent.integral
        guard extent.width > 8, extent.height > 8 else { return image }
        let detail = PhotoTuning.detail(amount: amount, width: Int(extent.width), height: Int(extent.height))
        let fine = image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: CGFloat(detail.fineSigma)])
            .cropped(to: extent)
        let coarse = image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: CGFloat(detail.coarseSigma)])
            .cropped(to: extent)

        guard let kernels else {
            return image.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.28])
        }
        guard let input = render(image, extent: extent),
              let fineTexture = render(fine, extent: extent),
              let coarseTexture = render(coarse, extent: extent),
              let output = makeTexture(width: Int(extent.width), height: Int(extent.height)) else { return image }
        do {
            var detailAmount = detail.amount
            var micro = detail.micro
            var edge = detail.edgeThreshold
            var halo = detail.haloLimit
            var overshoot = detail.overshoot
            try dispatch(kernels.detail, width: output.width, height: output.height) { encoder in
                encoder.setTexture(input, index: 0)
                encoder.setTexture(fineTexture, index: 1)
                encoder.setTexture(coarseTexture, index: 2)
                encoder.setTexture(output, index: 3)
                encoder.setBytes(&detailAmount, length: MemoryLayout<Float>.size, index: 0)
                encoder.setBytes(&micro, length: MemoryLayout<Float>.size, index: 1)
                encoder.setBytes(&edge, length: MemoryLayout<Float>.size, index: 2)
                encoder.setBytes(&halo, length: MemoryLayout<Float>.size, index: 3)
                encoder.setBytes(&overshoot, length: MemoryLayout<Float>.size, index: 4)
            }
            return CIImage(mtlTexture: output, options: [.colorSpace: linearSpace])?.cropped(to: extent) ?? image
        } catch {
            return image
        }
    }

    private func protectSkin(_ image: CIImage, kernels: Kernels) -> CIImage {
        let extent = image.extent.integral
        guard let input = render(image, extent: extent),
              let output = makeTexture(width: Int(extent.width), height: Int(extent.height)) else { return image }
        var strength = PhotoTuning.skinStrength
        do {
            try dispatch(kernels.skin, width: output.width, height: output.height) { encoder in
                encoder.setTexture(input, index: 0)
                encoder.setTexture(output, index: 1)
                encoder.setBytes(&strength, length: MemoryLayout<Float>.size, index: 0)
            }
            return CIImage(mtlTexture: output, options: [.colorSpace: linearSpace])?.cropped(to: extent) ?? image
        } catch {
            return image
        }
    }

    /// The same look chain the picture bench runs, from `PhotoLook` in LumaMath.
    private func applyLook(_ image: CIImage, look: Look) -> CIImage {
        PhotoLook.applyLook(image, look: look)
    }

    /// A 32 x 32 mask of the detected faces, for Night Portrait. Detection only:
    /// the mask lifts and protects skin, it never moves or reshapes a face.
    private func faceMaskTexture(for image: CIImage) -> MTLTexture? {
        let width = 32
        let height = 32
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let detector = CIDetector(ofType: CIDetectorTypeFace,
                                  context: context,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyLow])
        let faces = detector?.features(in: image) ?? []
        guard faces.isEmpty == false else { return makeMapTexture([0], width: 1, height: 1) }
        var mask = [Float](repeating: 0, count: width * height)
        for face in faces {
            let bounds = face.bounds.insetBy(dx: -face.bounds.width * 0.18,
                                             dy: -face.bounds.height * 0.18)
            for y in 0..<height {
                for x in 0..<width {
                    let px = extent.minX + (CGFloat(x) + 0.5) / CGFloat(width) * extent.width
                    let py = extent.minY + (CGFloat(y) + 0.5) / CGFloat(height) * extent.height
                    if bounds.contains(CGPoint(x: px, y: py)) {
                        mask[y * width + x] = 1
                    }
                }
            }
        }
        return makeMapTexture(mask, width: width, height: height)
    }

    // MARK: - GPU helpers

    private func makeTexture(width: Int, height: Int) -> MTLTexture? {
        guard let device, width > 0, height > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    private func makeRawTexture(_ frame: BayerFrame) -> MTLTexture? {
        guard let device, frame.width > 0, frame.height > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Uint,
                                                                  width: frame.width,
                                                                  height: frame.height,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        frame.pixels.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(0, 0, frame.width, frame.height),
                            mipmapLevel: 0,
                            withBytes: base,
                            bytesPerRow: frame.width * MemoryLayout<UInt16>.size)
        }
        return texture
    }

    private func makeMapTexture(_ values: [Float],
                                width: Int,
                                height: Int,
                                highPrecision: Bool = false) -> MTLTexture? {
        guard let device, width > 0, height > 0, values.count >= width * height else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: highPrecision ? .rgba32Float : .rgba16Float,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }

        if highPrecision {
            // A bias map is in raw 16-bit units, so Float16 would overflow or
            // lose the low bits. 32-bit floats cost a few kilobytes.
            var floats = [Float](repeating: 0, count: width * height * 4)
            for index in 0..<(width * height) {
                floats[index * 4] = values[index]
                floats[index * 4 + 1] = 0
                floats[index * 4 + 2] = 0
                floats[index * 4 + 3] = 1
            }
            floats.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                texture.replace(region: MTLRegionMake2D(0, 0, width, height),
                                mipmapLevel: 0,
                                withBytes: base,
                                bytesPerRow: width * 16)
            }
        } else {
            var half = [Float16](repeating: 0, count: width * height * 4)
            for index in 0..<(width * height) {
                half[index * 4] = Float16(values[index])
                half[index * 4 + 1] = 0
                half[index * 4 + 2] = 0
                half[index * 4 + 3] = 1
            }
            half.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                texture.replace(region: MTLRegionMake2D(0, 0, width, height),
                                mipmapLevel: 0,
                                withBytes: base,
                                bytesPerRow: width * 8)
            }
        }
        return texture
    }

    private func makeBiasTexture(_ calibration: CalibrationSnapshot) -> MTLTexture? {
        if let bias = calibration.bias, calibration.biasWidth > 0, calibration.biasHeight > 0 {
            return makeMapTexture(bias, width: calibration.biasWidth, height: calibration.biasHeight, highPrecision: true)
        }
        return makeMapTexture([0], width: 1, height: 1)
    }

    private func render(_ image: CIImage, extent: CGRect) -> MTLTexture? {
        let width = Int(extent.width.rounded())
        let height = Int(extent.height.rounded())
        guard width > 0, height > 0, let texture = makeTexture(width: width, height: height) else { return nil }
        let normalised = image
            .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
            .clampedToExtent()
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        context.render(normalised,
                       to: texture,
                       commandBuffer: nil,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       colorSpace: linearSpace)
        return texture
    }

    private func renderTile(_ image: CIImage, rect: CGRect) -> MTLTexture? {
        let cropped = image.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.origin.x, y: -rect.origin.y))
        return render(cropped, extent: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
    }

    private func dispatch(_ pipeline: MTLComputePipelineState,
                          width: Int,
                          height: Int,
                          configure: (MTLComputeCommandEncoder) -> Void) throws {
        guard let commandQueue,
              let buffer = commandQueue.makeCommandBuffer(),
              let encoder = buffer.makeComputeCommandEncoder() else { throw EngineError.gpuUnavailable }
        encoder.setComputePipelineState(pipeline)
        configure(encoder)
        let threadWidth = max(1, pipeline.threadExecutionWidth)
        let threadHeight = max(1, pipeline.maxTotalThreadsPerThreadgroup / threadWidth)
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: threadWidth, height: threadHeight, depth: 1))
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        // A GPU fault must not produce a silently wrong photo.
        guard buffer.status != .error else { throw EngineError.gpuUnavailable }
    }

    // MARK: - Encoding

    private func writeHEIF(_ image: CGImage, to url: URL, frame: CapturedFrame, mode: CaptureMode) throws {
        let metadata = PhotoNoteMetadata(iso: frame.iso,
                                         exposureSeconds: frame.exposureSeconds,
                                         focalLengthMM: frame.focalLengthMM,
                                         lensName: frame.lensName,
                                         modeTitle: mode.title,
                                         orientation: 1)
        do {
            try PhotoEncoder.writeHEIF(image, to: url, metadata: metadata)
        } catch {
            throw EngineError.encodeFailed
        }
    }

    private func makeThumbnail(_ image: CGImage) -> CGImage? {
        let maxSide: CGFloat = 480
        let scale = min(1, maxSide / max(CGFloat(image.width), CGFloat(image.height)))
        let width = max(1, Int(CGFloat(image.width) * scale))
        let height = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func exifDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date)
    }
}
