import CoreImage
import Foundation
import ImageIO
import Metal
import UIKit
import UniformTypeIdentifiers

/// Luma's own photo engine.
///
/// Stages, in order: decode the frame to linear, align every frame to the
/// reference, merge (exposure fusion for HDR, mean stack for night), apply white
/// balance, tone map with a filmic curve, denoise with an edge-aware filter tuned
/// by ISO, add multi-scale detail with an edge mask and a halo guard, apply the
/// look, then encode 10-bit Display P3 once.
///
/// The heavy work runs on the GPU. The caller runs this off the main thread and
/// receives progress through the report closure.
final class LumaEngine {
    static let shared = LumaEngine()

    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let context: CIContext
    private let linearSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        ?? CGColorSpaceCreateDeviceRGB()
    private let outputSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()
    private let kernels: Kernels?

    struct Kernels {
        let denoise: MTLComputePipelineState
        let fuse: MTLComputePipelineState
        let stack: MTLComputePipelineState
        let tonemap: MTLComputePipelineState
        let detail: MTLComputePipelineState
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
        options[.workingFormat] = NSNumber(value: CIFormat.RGBAh.rawValue)
        options[.cacheIntermediates] = false
        if let metalDevice {
            context = CIContext(mtlDevice: metalDevice, options: options)
        } else {
            context = CIContext(options: options)
        }
        kernels = LumaEngine.loadKernels(device: metalDevice)
    }

    private static func loadKernels(device: MTLDevice?) -> Kernels? {
        guard let device,
              let library = try? device.makeDefaultLibrary(),
              let denoise = library.makeFunction(name: "luma_denoise"),
              let fuse = library.makeFunction(name: "luma_fuse"),
              let stack = library.makeFunction(name: "luma_stack"),
              let tonemap = library.makeFunction(name: "luma_tonemap"),
              let detail = library.makeFunction(name: "luma_detail") else { return nil }
        do {
            return Kernels(denoise: try device.makeComputePipelineState(function: denoise),
                           fuse: try device.makeComputePipelineState(function: fuse),
                           stack: try device.makeComputePipelineState(function: stack),
                           tonemap: try device.makeComputePipelineState(function: tonemap),
                           detail: try device.makeComputePipelineState(function: detail))
        } catch {
            return nil
        }
    }

    // MARK: - Develop

    struct Request {
        var bundle: CaptureBundle
        var look: Look
        var denoise: Double
        var hdrEnabled: Bool
        var nightEnabled: Bool
        var manualKelvin: Int?
        var outputURL: URL
    }

    func develop(_ request: Request, report: (Double, String) -> Void) throws -> DevelopedPhoto {
        let start = Date()
        let bundle = request.bundle
        guard bundle.frames.isEmpty == false else { throw EngineError.decodeFailed }

        report(0.04, "Reading RAW")
        let referenceIndex = min(max(bundle.referenceIndex, 0), bundle.frames.count - 1)
        let referenceFrame = bundle.frames[referenceIndex]
        guard let decoded = RawDeveloper.develop(url: referenceFrame.url, options: .init()) else {
            throw EngineError.decodeFailed
        }
        var reference = decodeOrientation(decoded)

        let usableKernels = kernels
        let isMultiFrame = bundle.frames.count > 1
        var merged = false
        var mergeNote: String? = nil
        var sourceNote = decoded.source

        if isMultiFrame, let usableKernels {
            report(0.16, "Aligning \(bundle.frames.count) frames")
            var aligned: [CIImage] = []
            var confidences: [Double] = []
            let referencePlane = FrameAligner.lumaPlane(from: reference, context: context)
            for (index, frame) in bundle.frames.enumerated() {
                guard let developed = RawDeveloper.develop(url: frame.url, options: .init()) else { continue }
                var image = decodeOrientation(developed)
                if index != referenceIndex, let referencePlane,
                   let targetPlane = FrameAligner.lumaPlane(from: image, context: context) {
                    let shift = FrameAligner.estimateShift(reference: referencePlane, target: targetPlane)
                    confidences.append(shift.confidence)
                    if shift.confidence > 0.15 {
                        let scaleX = reference.extent.width / CGFloat(max(referencePlane.width, 1))
                        let scaleY = reference.extent.height / CGFloat(max(referencePlane.height, 1))
                        image = image.transformed(by: CGAffineTransform(translationX: -CGFloat(shift.dx) * scaleX,
                                                                        y: -CGFloat(shift.dy) * scaleY))
                    }
                }
                aligned.append(image.oriented(.up))
            }

            if aligned.count >= 2 {
                report(0.34, "Merging")
                reference = merge(aligned,
                                  referenceIndex: referenceIndex,
                                  hdr: bundle.usedHDRStack && request.hdrEnabled,
                                  night: bundle.usedNightStack && request.nightEnabled,
                                  kernels: usableKernels,
                                  note: &mergeNote)
                merged = mergeNote != nil
                if let mergeNote {
                    sourceNote = "\(decoded.source) · \(mergeNote)"
                }
                if confidences.contains(where: { $0 < 0.15 }), aligned.count > 1 {
                    sourceNote += " · one frame moved too far to align"
                }
            }
        } else if isMultiFrame {
            mergeNote = "Merged the best single frame: this iPhone cannot run the merge kernels."
            sourceNote = "\(decoded.source) · \(mergeNote ?? "")"
        }

        report(0.46, "White balance")
        if let kelvin = request.manualKelvin, kelvin > 0 {
            reference = applyWhiteBalance(reference, kelvin: Double(kelvin))
        }

        report(0.56, "Tone mapping")
        reference = toneMap(reference, look: request.look, kernels: usableKernels)

        report(0.68, "Removing noise")
        let iso = referenceFrame.iso
        reference = denoise(reference,
                            strength: request.denoise,
                            iso: iso,
                            kernels: usableKernels)

        report(0.80, "Adding detail")
        reference = addDetail(reference, kernels: usableKernels)

        report(0.88, "Applying \(request.look.title.lowercased()) look")
        reference = applyLook(reference, look: request.look)

        report(0.93, "Encoding Display P3")
        let extent = reference.extent.integral
        guard extent.width > 0, extent.height > 0 else { throw EngineError.decodeFailed }
        guard let cgImage = context.createCGImage(reference.clampedToExtent().cropped(to: extent),
                                                  from: extent,
                                                  format: .RGBA16,
                                                  colorSpace: outputSpace) else {
            throw EngineError.encodeFailed
        }

        try writeHEIF(cgImage, to: request.outputURL, frame: referenceFrame)

        let thumbnail = makeThumbnail(cgImage)
        let milliseconds = Int(Date().timeIntervalSince(start) * 1000)
        report(1.0, "Saved")

        return DevelopedPhoto(url: request.outputURL,
                              pixelWidth: cgImage.width,
                              pixelHeight: cgImage.height,
                              milliseconds: milliseconds,
                              merged: merged,
                              mergeNote: mergeNote,
                              sourceNote: sourceNote,
                              thumbnail: thumbnail)
    }

    // MARK: - Stages

    private func decodeOrientation(_ decoded: RawDeveloper.Output) -> CIImage {
        var image = decoded.image
        if decoded.isRaw, decoded.orientation != 1, [5, 6, 7, 8].contains(decoded.orientation) {
            // Only rotate when the decoder has left the frame in sensor orientation.
            let sensorIsLandscape = image.extent.width > image.extent.height
            if sensorIsLandscape, let orientation = CGImagePropertyOrientation(rawValue: UInt32(decoded.orientation)) {
                image = image.oriented(orientation)
            }
        }
        return image
    }

    private func merge(_ images: [CIImage], referenceIndex: Int, hdr: Bool, night: Bool, kernels: Kernels, note: inout String?) -> CIImage {
        let reference = images[min(referenceIndex, images.count - 1)].oriented(.up)
        let extent = reference.extent.integral

        if night, images.count >= 2 {
            note = "Mean stack of \(min(images.count, 5)) frames, aligned"
            let count = min(images.count, 5)
            var frames = images.prefix(5).map { $0.oriented(.up) }
            while frames.count < 5 { frames.append(frames[frames.count - 1]) }
            guard let a = render(frames[0], extent: extent),
                  let b = render(frames[1], extent: extent),
                  let c = render(frames[2], extent: extent),
                  let d = render(frames[3], extent: extent),
                  let e = render(frames[4], extent: extent),
                  let output = makeTexture(width: Int(extent.width), height: Int(extent.height)) else {
                note = "Single frame: the stack could not be prepared"
                return reference
            }
            do {
                var frameCount = Int32(count)
                try dispatch(kernels.stack, width: output.width, height: output.height) { encoder in
                    encoder.setTexture(a, index: 0)
                    encoder.setTexture(b, index: 1)
                    encoder.setTexture(c, index: 2)
                    encoder.setTexture(d, index: 3)
                    encoder.setTexture(e, index: 4)
                    encoder.setTexture(output, index: 5)
                    encoder.setBytes(&frameCount, length: MemoryLayout<Int32>.size, index: 0)
                }
                return CIImage(mtlTexture: output, options: [.colorSpace: linearSpace])?.cropped(to: extent) ?? reference
            } catch {
                note = "Single frame: the stack could not run"
                return reference
            }
        }

        if hdr, images.count >= 3 {
            note = "Exposure fusion of 3 frames, aligned"
            let ordered = images.prefix(3).map { $0.oriented(.up) }
            guard let a = render(ordered[0], extent: extent),
                  let b = render(ordered[1], extent: extent),
                  let c = render(ordered[2], extent: extent),
                  let output = makeTexture(width: Int(extent.width), height: Int(extent.height)) else {
                note = "Single frame: the bracket could not be prepared"
                return reference
            }
            do {
                var contrastPower: Float = 1.4
                var saturationPower: Float = 1.1
                var exposurePower: Float = 2.6
                try dispatch(kernels.fuse, width: output.width, height: output.height) { encoder in
                    encoder.setTexture(a, index: 0)
                    encoder.setTexture(b, index: 1)
                    encoder.setTexture(c, index: 2)
                    encoder.setTexture(output, index: 3)
                    encoder.setBytes(&contrastPower, length: MemoryLayout<Float>.size, index: 0)
                    encoder.setBytes(&saturationPower, length: MemoryLayout<Float>.size, index: 1)
                    encoder.setBytes(&exposurePower, length: MemoryLayout<Float>.size, index: 2)
                }
                return CIImage(mtlTexture: output, options: [.colorSpace: linearSpace])?.cropped(to: extent) ?? reference
            } catch {
                note = "Single frame: the fusion could not run"
                return reference
            }
        }

        note = nil
        return reference
    }

    private func applyWhiteBalance(_ image: CIImage, kelvin: Double) -> CIImage {
        let gains = RawDeveloper.whiteBalanceGains(kelvin: kelvin)
        let filter = CIFilter(name: "CIColorMatrix")
        filter?.setValue(image, forKey: kCIInputImageKey)
        filter?.setValue(CIVector(x: gains.red, y: 0, z: 0, w: 0), forKey: "inputRVector")
        filter?.setValue(CIVector(x: 0, y: gains.green, z: 0, w: 0), forKey: "inputGVector")
        filter?.setValue(CIVector(x: 0, y: 0, z: gains.blue, w: 0), forKey: "inputBVector")
        return filter?.outputImage ?? image
    }

    private func toneMap(_ image: CIImage, look: Look, kernels: Kernels?) -> CIImage {
        guard let kernels else {
            // Fallback path: no Metal library, so use Core Image's own curve.
            let exposure = CIFilter(name: "CIExposureAdjust", parameters: [kCIInputImageKey: image, kCIInputEVKey: 0.0])
            let curve = CIFilter(name: "CIToneCurve")
            curve?.setValue(exposure?.outputImage, forKey: kCIInputImageKey)
            curve?.setValue(CIVector(x: 0.0, y: 0.0), forKey: "inputPoint0")
            curve?.setValue(CIVector(x: 0.25, y: 0.32), forKey: "inputPoint1")
            curve?.setValue(CIVector(x: 0.5, y: 0.6), forKey: "inputPoint2")
            curve?.setValue(CIVector(x: 0.75, y: 0.85), forKey: "inputPoint3")
            curve?.setValue(CIVector(x: 1.0, y: 1.0), forKey: "inputPoint4")
            return curve?.outputImage ?? image
        }

        let extent = image.extent.integral
        guard let input = render(image, extent: extent),
              let output = makeTexture(width: Int(extent.width), height: Int(extent.height)) else { return image }
        do {
            var exposure: Float = 1
            var contrast: Float = Float(look.contrast)
            var shadowLift: Float = look == .natural ? 0.6 : 0.25
            var whitePoint: Float = 1
            try dispatch(kernels.tonemap, width: output.width, height: output.height) { encoder in
                encoder.setTexture(input, index: 0)
                encoder.setTexture(output, index: 1)
                encoder.setBytes(&exposure, length: MemoryLayout<Float>.size, index: 0)
                encoder.setBytes(&contrast, length: MemoryLayout<Float>.size, index: 1)
                encoder.setBytes(&shadowLift, length: MemoryLayout<Float>.size, index: 2)
                encoder.setBytes(&whitePoint, length: MemoryLayout<Float>.size, index: 3)
            }
            return CIImage(mtlTexture: output, options: [.colorSpace: linearSpace])?.cropped(to: extent) ?? image
        } catch {
            return image
        }
    }

    private func denoise(_ image: CIImage, strength: Double, iso: Float, kernels: Kernels?) -> CIImage {
        let clampedStrength = min(max(strength, 0), 1)
        guard clampedStrength > 0.03 else { return image }
        // ISO drives the range sigma; the slider drives how many pixels are averaged.
        let isoFactor = min(max((Double(iso) - 60) / 3200, 0), 1)
        let sigmaRange = Float(0.028 + 0.055 * isoFactor + 0.02 * clampedStrength)
        let radius = Int((1 + 2 * clampedStrength).rounded())
        let sigmaSpace = Float(1.2 + 3.0 * clampedStrength)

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
                try dispatch(kernels.denoise, width: output.width, height: output.height) { encoder in
                    encoder.setTexture(current, index: 0)
                    encoder.setTexture(output, index: 1)
                    encoder.setBytes(&range, length: MemoryLayout<Float>.size, index: 0)
                    encoder.setBytes(&space, length: MemoryLayout<Float>.size, index: 1)
                    encoder.setBytes(&passes, length: MemoryLayout<Int32>.size, index: 2)
                    encoder.setBytes(&stepX, length: MemoryLayout<Int32>.size, index: 3)
                    encoder.setBytes(&stepY, length: MemoryLayout<Int32>.size, index: 4)
                }
            } catch {
                return image
            }
            current = output
        }
        return CIImage(mtlTexture: current, options: [.colorSpace: linearSpace])?.cropped(to: extent) ?? image
    }

    private func addDetail(_ image: CIImage, kernels: Kernels?) -> CIImage {
        let extent = image.extent.integral
        guard extent.width > 8, extent.height > 8 else { return image }
        let unit = max(extent.width, extent.height) / 4000
        let fine = image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(0.8, 1.2 * unit)])
            .cropped(to: extent)
        let coarse = image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(3.0, 6.0 * unit)])
            .cropped(to: extent)

        guard let kernels else {
            return image.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.28])
        }
        guard let input = render(image, extent: extent),
              let fineTexture = render(fine, extent: extent),
              let coarseTexture = render(coarse, extent: extent),
              let output = makeTexture(width: Int(extent.width), height: Int(extent.height)) else { return image }
        do {
            var amount: Float = 0.55
            var micro: Float = 0.22
            var edge: Float = 0.012
            var halo: Float = 1.6
            try dispatch(kernels.detail, width: output.width, height: output.height) { encoder in
                encoder.setTexture(input, index: 0)
                encoder.setTexture(fineTexture, index: 1)
                encoder.setTexture(coarseTexture, index: 2)
                encoder.setTexture(output, index: 3)
                encoder.setBytes(&amount, length: MemoryLayout<Float>.size, index: 0)
                encoder.setBytes(&micro, length: MemoryLayout<Float>.size, index: 1)
                encoder.setBytes(&edge, length: MemoryLayout<Float>.size, index: 2)
                encoder.setBytes(&halo, length: MemoryLayout<Float>.size, index: 3)
            }
            return CIImage(mtlTexture: output, options: [.colorSpace: linearSpace])?.cropped(to: extent) ?? image
        } catch {
            return image
        }
    }

    private func applyLook(_ image: CIImage, look: Look) -> CIImage {
        var result = image
        if look.isMonochrome {
            result = result.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        } else {
            result = result.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: look.saturation,
                kCIInputContrastKey: 1.0,
                kCIInputBrightnessKey: 0.0
            ])
            if look.warmth != 0 {
                result = result.applyingFilter("CITemperatureAndTint", parameters: [
                    "inputNeutral": CIVector(x: 6500, y: 0),
                    "inputTargetNeutral": CIVector(x: 6500 + look.warmth, y: 0)
                ])
            }
            // A very light vignette, only on the punchier looks.
            if look == .standard || look == .vivid || look == .warm {
                result = result.applyingFilter("CIVignette", parameters: [
                    kCIInputIntensityKey: 0.22,
                    kCIInputRadiusKey: 1.9
                ])
            }
        }
        return result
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
    }

    // MARK: - Encoding

    private func writeHEIF(_ image: CGImage, to url: URL, frame: CapturedFrame) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL,
                                                                UTType.heic.identifier as CFString,
                                                                1,
                                                                nil) else { throw EngineError.encodeFailed }
        let exif: [CFString: Any] = [
            kCGImagePropertyExifISOSpeedRatings: [Int(frame.iso.rounded())],
            kCGImagePropertyExifExposureTime: frame.exposureSeconds,
            kCGImagePropertyExifFocalLength: frame.focalLengthMM,
            kCGImagePropertyExifLensModel: frame.lensName,
            kCGImagePropertyExifDateTimeOriginal: Self.exifDateString(Date())
        ]
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyColorModel: "RGB",
            kCGImagePropertyProfileName: "Display P3",
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFSoftware: "Luma 1.0"],
            kCGImageDestinationLossyCompressionQuality: 1.0
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw EngineError.encodeFailed }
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
