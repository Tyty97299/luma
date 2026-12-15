#if canImport(Metal)
import XCTest
import Foundation
import Metal
import simd
#if canImport(CoreImage)
import CoreImage
import CoreGraphics
#endif
@testable import LumaMath

extension EnginePictureTests {
    // MARK: - Harness for demosaic, fuse, lighten and the CoreImage stages

    /// A 16-bit unsigned raw plane: `scene` sampled on the RGGB Bayer grid.
    /// Each sample is rounded to the nearest of 65536 codes, as a 16-bit DNG
    /// would hold it.
    func makeRawTexture(_ scene: Plane, device: MTLDevice) -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Uint,
                                                                  width: scene.width,
                                                                  height: scene.height,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            fatalError("raw texture allocation failed")
        }
        var values = [UInt16](repeating: 0, count: scene.width * scene.height)
        for y in 0..<scene.height {
            for x in 0..<scene.width {
                let pixel = scene.pixels[y * scene.width + x]
                // RGGB (cfa 0): R at even x / even y, B at odd x / odd y, G elsewhere.
                let channel: Float
                if x % 2 == 0 && y % 2 == 0 {
                    channel = pixel.x
                } else if x % 2 == 1 && y % 2 == 1 {
                    channel = pixel.z
                } else {
                    channel = pixel.y
                }
                values[y * scene.width + x] = UInt16(max(0, min(65535, (channel * 65535).rounded())))
            }
        }
        values.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(0, 0, scene.width, scene.height),
                            mipmapLevel: 0,
                            withBytes: base,
                            bytesPerRow: scene.width * MemoryLayout<UInt16>.size)
        }
        return texture
    }

    /// `luma_demosaic` on a linear scene, with identity white balance and
    /// colour matrix, black 0, white 65535, no bias map and PhotoTuning.demosaic().
    func demosaic(_ scene: Plane, device: MTLDevice) throws -> Plane {
        let raw = makeRawTexture(scene, device: device)
        let output = makeTexture(Plane.flat(width: scene.width, height: scene.height, .zero), device: device)
        let bias = makeTexture(Plane.flat(width: 1, height: 1, .zero), device: device)
        var cfa: Int32 = 0
        var black = SIMD4<Float>(0, 0, 0, 0)
        var white: Float = 65535
        var wb = SIMD3<Float>(1, 1, 1)
        var biasStrength: Float = 0
        var matrix = simd_float3x3(SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 1, 0), SIMD3<Float>(0, 0, 1))
        try run("luma_demosaic", width: scene.width, height: scene.height) { encoder in
            encoder.setTexture(raw, index: 0)
            encoder.setTexture(output, index: 1)
            encoder.setTexture(bias, index: 2)
            encoder.setBytes(&cfa, length: MemoryLayout<Int32>.size, index: 0)
            encoder.setBytes(&black, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
            encoder.setBytes(&white, length: MemoryLayout<Float>.size, index: 2)
            encoder.setBytes(&wb, length: MemoryLayout<SIMD3<Float>>.size, index: 3)
            encoder.setBytes(&biasStrength, length: MemoryLayout<Float>.size, index: 4)
            encoder.setBytes(&matrix, length: MemoryLayout<simd_float3x3>.size, index: 5)
            let settings = PhotoTuning.demosaic()
            var tune = SIMD4<Float>(settings.greenGradient, settings.edgeDirected, settings.clampGreen, 0)
            encoder.setBytes(&tune, length: MemoryLayout<SIMD4<Float>>.size, index: 6)
        }
        return readTexture(output)
    }

    /// `luma_fuse` with the engine's real arguments: three bracket frames,
    /// PhotoTuning.bracket() validity weights, and per-frame gains that put
    /// each frame in the base frame's exposure units.
    func fuseKernel(_ frames: [Plane], gains: [Float], device: MTLDevice) throws -> Plane {
        let width = frames[0].width
        let height = frames[0].height
        let textures = frames.prefix(3).map { makeTexture($0, device: device) }
        let output = makeTexture(Plane.flat(width: width, height: height, .zero), device: device)
        let bracket = PhotoTuning.bracket()
        var shadowHigh = bracket.shadowHigh
        var shadowPower = bracket.shadowPower
        var highlightLow = bracket.highlightLow
        var highlightHigh = bracket.highlightHigh
        var offset = SIMD2<Int32>(0, 0)
        var frameGains = SIMD3<Float>(gains.count > 0 ? gains[0] : 1,
                                      gains.count > 1 ? gains[1] : 1,
                                      gains.count > 2 ? gains[2] : 1)
        try run("luma_fuse", width: width, height: height) { encoder in
            encoder.setTexture(textures[0], index: 0)
            encoder.setTexture(textures[1], index: 1)
            encoder.setTexture(textures[2], index: 2)
            encoder.setTexture(output, index: 3)
            encoder.setBytes(&shadowHigh, length: MemoryLayout<Float>.size, index: 0)
            encoder.setBytes(&shadowPower, length: MemoryLayout<Float>.size, index: 1)
            encoder.setBytes(&highlightLow, length: MemoryLayout<Float>.size, index: 2)
            encoder.setBytes(&highlightHigh, length: MemoryLayout<Float>.size, index: 3)
            encoder.setBytes(&offset, length: MemoryLayout<SIMD2<Int32>>.size, index: 4)
            encoder.setBytes(&frameGains, length: MemoryLayout<SIMD3<Float>>.size, index: 5)
        }
        return readTexture(output)
    }

    /// `luma_lighten` with the engine's real arguments: up to seven frames in
    /// one pass, exposure gains, and PhotoTuning.bracket().highlightHigh.
    /// Unused texture slots are padded with inputs[0], as LumaEngine does.
    func lightenKernel(_ frames: [Plane], gains: [Float], device: MTLDevice) throws -> Plane {
        let width = frames[0].width
        let height = frames[0].height
        let inputs = frames.prefix(7).map { makeTexture($0, device: device) }
        let output = makeTexture(Plane.flat(width: width, height: height, .zero), device: device)
        var count = Int32(inputs.count)
        var offset = SIMD2<Int32>(0, 0)
        var highlightHigh = PhotoTuning.bracket().highlightHigh
        var padded = [Float](repeating: 1, count: 7)
        for index in 0..<inputs.count {
            padded[index] = index < gains.count ? gains[index] : 1
        }
        try run("luma_lighten", width: width, height: height) { encoder in
            for index in 0..<7 {
                encoder.setTexture(index < inputs.count ? inputs[index] : inputs[0], index: index)
            }
            encoder.setTexture(output, index: 7)
            encoder.setBytes(&count, length: MemoryLayout<Int32>.size, index: 0)
            encoder.setBytes(&offset, length: MemoryLayout<SIMD2<Int32>>.size, index: 1)
            padded.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress {
                    encoder.setBytes(base, length: 7 * MemoryLayout<Float>.size, index: 2)
                }
            }
            encoder.setBytes(&highlightHigh, length: MemoryLayout<Float>.size, index: 3)
        }
        return readTexture(output)
    }

#if canImport(CoreImage)
    /// CoreImage's software renderer in the engine's working space, so the
    /// bench never touches the phone GPU.
    func lumaCIContext() -> CIContext {
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? CGColorSpaceCreateDeviceRGB()
        return CIContext(options: [.useSoftwareRenderer: true,
                                   .workingColorSpace: space,
                                   .cacheIntermediates: false])
    }

    /// A solid patch as a CIImage in linear Display P3 (.RGBAf), the format
    /// the engine's working space uses.
    func ciPatch(_ red: Float, _ green: Float, _ blue: Float, width: Int = 5, height: Int = 5) -> CIImage? {
        var data = [Float]()
        data.reserveCapacity(width * height * 4)
        for _ in 0..<(width * height) {
            data.append(contentsOf: [red, green, blue, 1])
        }
        let bytes = data.withUnsafeBufferPointer { Data(buffer: $0) }
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? CGColorSpaceCreateDeviceRGB()
        return CIImage(bitmapData: bytes,
                       bytesPerRow: width * 16,
                       size: CGSize(width: width, height: height),
                       format: .RGBAf,
                       colorSpace: space)
    }

    /// Renders the centre pixel of a patch and returns its three channels.
    func ciCentre(_ image: CIImage, context: CIContext, width: Int = 5, height: Int = 5) -> (Float, Float, Float)? {
        var output = [Float](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? CGColorSpaceCreateDeviceRGB()
        output.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            context.render(image, toBitmap: base, rowBytes: width * 16,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           format: .RGBAf, colorSpace: space)
        }
        let index = ((height / 2) * width + width / 2) * 4
        guard output[index].isFinite, output[index + 1].isFinite, output[index + 2].isFinite else { return nil }
        return (output[index], output[index + 1], output[index + 2])
    }
#endif
}
#endif
