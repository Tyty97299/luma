import AVFoundation
import Foundation
import ImageIO

/// Collects the data for one photo, and completes exactly once.
final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let lock = NSLock()
    private var didFinish = false
    private var rawData: Data?
    private var processedData: Data?
    private var error: Error?
    private var metadata: [String: Any] = [:]
    private let completion: (Result<FramePayload, Error>) -> Void

    struct FramePayload {
        var rawData: Data?
        var processedData: Data?
        var metadata: [String: Any]
    }

    init(completion: @escaping (Result<FramePayload, Error>) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        lock.lock()
        if let error {
            self.error = error
        } else {
            let data = photo.fileDataRepresentation()
            if photo.isRawPhoto {
                rawData = data
            } else if processedData == nil {
                processedData = data
            }
            metadata = photo.metadata
        }
        lock.unlock()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        lock.lock()
        guard didFinish == false else { lock.unlock(); return }
        didFinish = true
        let failure = self.error ?? error
        let payload = FramePayload(rawData: rawData, processedData: processedData, metadata: metadata)
        lock.unlock()

        if let failure {
            completion(.failure(failure))
        } else if payload.rawData == nil && payload.processedData == nil {
            completion(.failure(CaptureError.emptyFrame))
        } else {
            completion(.success(payload))
        }
    }
}

enum CaptureError: LocalizedError {
    case noCamera
    case notReady
    case emptyFrame
    case configuration(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .noCamera: "No camera is available."
        case .notReady: "The camera is not ready yet."
        case .emptyFrame: "The camera returned no image."
        case .configuration(let message): message
        case .timedOut: "The camera did not answer in time."
        }
    }
}

/// Reads a still's EXIF, so every number in the app comes from the file itself.
enum PhotoInfo {
    struct Values {
        var width: Int
        var height: Int
        var iso: Double?
        var shutter: Double?
        var focalLength: Double?
        var lensModel: String?
    }

    static func read(url: URL) -> Values? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        var values = Values(width: width, height: height)
        if let isoValues = exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber], let first = isoValues.first {
            values.iso = first.doubleValue
        }
        if let shutter = exif?[kCGImagePropertyExifExposureTime] as? NSNumber {
            values.shutter = shutter.doubleValue
        }
        if let focal = exif?[kCGImagePropertyExifFocalLength] as? NSNumber {
            values.focalLength = focal.doubleValue
        }
        if let lens = exif?[kCGImagePropertyExifLensModel] as? String {
            values.lensModel = lens
        }
        return values
    }
}
