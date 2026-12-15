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
    // MARK: - Harness

    func requireGPU() throws -> (MTLDevice, MTLLibrary) {
        guard let device = Self.device, let library = Self.library else {
            throw XCTSkip("Metal is not available: \(Self.unavailable)")
        }
        return (device, library)
    }

    func makeTexture(_ plane: Plane, device: MTLDevice) -> MTLTexture {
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

    func readTexture(_ texture: MTLTexture) -> Plane {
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

    func run(_ name: String,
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

    func toneMap(_ plane: Plane, parameters: PhotoTuning.ToneMap, device: MTLDevice) throws -> Plane {
        let input = makeTexture(plane, device: device)
        let output = makeTexture(Plane.flat(width: plane.width, height: plane.height, .zero), device: device)
        let mask = makeTexture(Plane.flat(width: 1, height: 1, .zero), device: device)
        var exposure = parameters.exposure
        var contrast = parameters.contrast
        var shadowLift = parameters.shadowLift
        var whitePoint = parameters.whitePoint
        var skyLift = parameters.skyLift
        var foliageLift = parameters.foliageLift
        var skinProtect = parameters.skinProtect
        var faceProtect = parameters.faceProtect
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

    func denoisePass(_ plane: Plane,
                             sigmaRange: Float,
                             sigmaSpace: Float,
                             radius: Int,
                             dx: Int32,
                             dy: Int32,
                             protect starProtect: Float,
                             device: MTLDevice) throws -> Plane {
        let input = makeTexture(plane, device: device)
        let output = makeTexture(Plane.flat(width: plane.width, height: plane.height, .zero), device: device)
        var range = sigmaRange
        var space = sigmaSpace
        var passes = Int32(radius)
        var stepX = dx
        var stepY = dy
        var protect = starProtect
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
    /// the parameters PhotoTuning gives the engine.
    func denoiseWith(_ plane: Plane, parameters: PhotoTuning.Denoise, device: MTLDevice) throws -> Plane {
        let horizontal = try denoisePass(plane, sigmaRange: parameters.sigmaRange, sigmaSpace: parameters.sigmaSpace,
                                         radius: parameters.radius, dx: 1, dy: 0, protect: 0, device: device)
        return try denoisePass(horizontal, sigmaRange: parameters.sigmaRange, sigmaSpace: parameters.sigmaSpace,
                               radius: parameters.radius, dx: 0, dy: 1, protect: 0, device: device)
    }

    func denoiseThroughEngine(_ plane: Plane, iso: Float, strength: Double, device: MTLDevice) throws -> Plane {
        try denoiseWith(plane, parameters: PhotoTuning.denoise(iso: iso, strength: strength), device: device)
    }

    func detailKernel(_ base: Plane,
                              fine: Plane,
                              coarse: Plane,
                              parameters: PhotoTuning.Detail,
                              haloLimit: Float? = nil,
                              overshoot: Float? = nil,
                              device: MTLDevice) throws -> Plane {
        let baseTexture = makeTexture(base, device: device)
        let fineTexture = makeTexture(fine, device: device)
        let coarseTexture = makeTexture(coarse, device: device)
        let output = makeTexture(Plane.flat(width: base.width, height: base.height, .zero), device: device)
        var amount = parameters.amount
        var micro = parameters.micro
        var edge = parameters.edgeThreshold
        var halo = haloLimit ?? parameters.haloLimit
        var slack = overshoot ?? parameters.overshoot
        try run("luma_detail", width: base.width, height: base.height) { encoder in
            encoder.setTexture(baseTexture, index: 0)
            encoder.setTexture(fineTexture, index: 1)
            encoder.setTexture(coarseTexture, index: 2)
            encoder.setTexture(output, index: 3)
            encoder.setBytes(&amount, length: MemoryLayout<Float>.size, index: 0)
            encoder.setBytes(&micro, length: MemoryLayout<Float>.size, index: 1)
            encoder.setBytes(&edge, length: MemoryLayout<Float>.size, index: 2)
            encoder.setBytes(&halo, length: MemoryLayout<Float>.size, index: 3)
            encoder.setBytes(&slack, length: MemoryLayout<Float>.size, index: 4)
        }
        return readTexture(output)
    }

    func flatField(_ plane: Plane, gain: Plane, colorGain: Pixel, device: MTLDevice) throws -> Plane {
        let input = makeTexture(plane, device: device)
        let output = makeTexture(Plane.flat(width: plane.width, height: plane.height, .zero), device: device)
        let gainTexture = makeTexture(gain, device: device)
        var colour = colorGain
        try run("luma_flat_field", width: plane.width, height: plane.height) { encoder in
            encoder.setTexture(input, index: 0)
            encoder.setTexture(output, index: 1)
            encoder.setTexture(gainTexture, index: 2)
            encoder.setBytes(&colour, length: MemoryLayout<SIMD3<Float>>.size, index: 0)
        }
        return readTexture(output)
    }

    func skin(_ plane: Plane, strength: Float, device: MTLDevice) throws -> Plane {
        let input = makeTexture(plane, device: device)
        let output = makeTexture(Plane.flat(width: plane.width, height: plane.height, .zero), device: device)
        var value = strength
        try run("luma_skin", width: plane.width, height: plane.height) { encoder in
            encoder.setTexture(input, index: 0)
            encoder.setTexture(output, index: 1)
            encoder.setBytes(&value, length: MemoryLayout<Float>.size, index: 0)
        }
        return readTexture(output)
    }

    /// The engine's mean stack: up to five frames use luma_stack; six or seven
    /// use luma_stack4, luma_stack3 and luma_combine, exactly like mergeMean.
    func meanStack(_ frames: [Plane], device: MTLDevice) throws -> Plane {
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

    var standardToneMap: PhotoTuning.ToneMap {
        PhotoTuning.toneMap(look: .standard, mode: .photo, tuningContrast: 1, skinProtect: true)
    }
}
#endif
