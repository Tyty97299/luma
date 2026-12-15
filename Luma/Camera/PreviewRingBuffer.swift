import CoreVideo
import Foundation

/// One preview frame kept in memory before the shutter is pressed.
struct PreviewFrame {
    var pixelBuffer: CVPixelBuffer
    var timestamp: TimeInterval
    var motion: MotionSample?
}

/// Keeps the last few preview frames, with a hard byte ceiling.
///
/// The buffer exists so the app knows what the viewfinder showed at the moment
/// of the press, and so a blurred still can be rejected. A preview frame is
/// never upscaled into a still: it is 1080p, and a still is 12 MP.
final class PreviewRingBuffer {
    private let lock = NSLock()
    private var frames: [PreviewFrame] = []
    private var bytes = 0
    private let capacity: Int
    private let maxBytes: Int

    init(capacity: Int = 6, maxBytes: Int = 48 * 1024 * 1024) {
        self.capacity = max(1, capacity)
        self.maxBytes = max(1, maxBytes)
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return frames.count
    }

    var storedBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }

    func push(_ source: CVPixelBuffer, timestamp: TimeInterval, motion: MotionSample?) {
        guard let copy = Self.copy(source) else { return }
        let size = Self.size(of: copy)
        lock.lock()
        frames.append(PreviewFrame(pixelBuffer: copy, timestamp: timestamp, motion: motion))
        bytes += size
        while frames.count > capacity || (bytes > maxBytes && frames.count > 1) {
            let removed = frames.removeFirst()
            bytes -= Self.size(of: removed.pixelBuffer)
        }
        lock.unlock()
    }

    func latest() -> PreviewFrame? {
        lock.lock()
        defer { lock.unlock() }
        return frames.last
    }

    func snapshot() -> [PreviewFrame] {
        lock.lock()
        defer { lock.unlock() }
        return frames
    }

    func clear() {
        lock.lock()
        frames.removeAll()
        bytes = 0
        lock.unlock()
    }

    private static func size(of buffer: CVPixelBuffer) -> Int {
        CVPixelBufferGetDataSize(buffer)
    }

    /// A private copy, so the capture pool can reuse its own buffer at once.
    private static func copy(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        let format = CVPixelBufferGetPixelFormatType(source)
        guard width > 0, height > 0 else { return nil }

        var destination: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(kCFAllocatorDefault,
                                         width,
                                         height,
                                         format,
                                         attributes as CFDictionary,
                                         &destination)
        guard status == kCVReturnSuccess, let destination else { return nil }

        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let sourceBase = CVPixelBufferGetBaseAddress(source),
              let destinationBase = CVPixelBufferGetBaseAddress(destination) else { return nil }

        let sourceStride = CVPixelBufferGetBytesPerRow(source)
        let destinationStride = CVPixelBufferGetBytesPerRow(destination)
        let rowBytes = min(sourceStride, destinationStride)
        for row in 0..<height {
            memcpy(destinationBase.advanced(by: row * destinationStride),
                   sourceBase.advanced(by: row * sourceStride),
                   rowBytes)
        }
        return destination
    }
}
