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
    /// colour matrix, black 0, white 65535 and no bias map.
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
            var tune = SIMD4<Float>(1, 1, 1, 0)
            encoder.setBytes(&tune, length: MemoryLayout<SIMD4<Float>>.size, index: 6)
        }
        return readTexture(output)
    }

    /// Today's `luma_fuse` call, exactly as LumaEngine makes it: three frames,
    /// Mertens weights with fixed powers, no exposure gains.
    func fuseKernel(_ frames: [Plane], device: MTLDevice) throws -> Plane {
        let width = frames[0].width
        let height = frames[0].height
        let textures = frames.prefix(3).map { makeTexture($0, device: device) }
        let output = makeTexture(Plane.flat(width: width, height: height, .zero), device: device)
        var contrastPower: Float = 1.4
        var saturationPower: Float = 1.1
        var exposurePower: Float = 2.6
        var offset = SIMD2<Int32>(0, 0)
        try run("luma_fuse", width: width, height: height) { encoder in
            encoder.setTexture(textures[0], index: 0)
            encoder.setTexture(textures[1], index: 1)
            encoder.setTexture(textures[2], index: 2)
            encoder.setTexture(output, index: 3)
            encoder.setBytes(&contrastPower, length: MemoryLayout<Float>.size, index: 0)
            encoder.setBytes(&saturationPower, length: MemoryLayout<Float>.size, index: 1)
            encoder.setBytes(&exposurePower, length: MemoryLayout<Float>.size, index: 2)
            encoder.setBytes(&offset, length: MemoryLayout<SIMD2<Int32>>.size, index: 3)
        }
        return readTexture(output)
    }

    /// Today's `luma_lighten` loop, exactly as LumaEngine runs it: pairwise
    /// maximum of the raw frames, no exposure gains.
    func lightenKernel(_ frames: [Plane], device: MTLDevice) throws -> Plane {
        let width = frames[0].width
        let height = frames[0].height
        let inputs = frames.map { makeTexture($0, device: device) }
        var accumulator = inputs[0]
        if inputs.count > 1 {
            for index in 1..<inputs.count {
                let next = makeTexture(Plane.flat(width: width, height: height, .zero), device: device)
                var zero = SIMD2<Int32>(0, 0)
                try run("luma_lighten", width: width, height: height) { encoder in
                    encoder.setTexture(accumulator, index: 0)
                    encoder.setTexture(inputs[index], index: 1)
                    encoder.setTexture(next, index: 2)
                    encoder.setBytes(&zero, length: MemoryLayout<SIMD2<Int32>>.size, index: 0)
                }
                accumulator = next
            }
        }
        return readTexture(accumulator)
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
        let ok: Bool = output.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return false }
            context.render(image, toBitmap: base, rowBytes: width * 16,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           format: .RGBAf, colorSpace: space)
            let index = ((height / 2) * width + width / 2) * 4
            return output[index].isFinite && output[index + 1].isFinite && output[index + 2].isFinite
        }
        guard ok else { return nil }
        let index = ((height / 2) * width + width / 2) * 4
        return (output[index], output[index + 1], output[index + 2])
    }
#endif
}
#endif
