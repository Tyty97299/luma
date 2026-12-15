import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

struct LensOption: Identifiable, Hashable {
    let id: String
    let device: AVCaptureDevice
    let name: String
    let displayZoom: Double

    static func == (lhs: LensOption, rhs: LensOption) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var chipTitle: String {
        let value = displayZoom
        if value < 1 { return String(format: "%.1fx", value) }
        if abs(value.rounded() - value) < 0.05 { return String(format: "%.0fx", value) }
        return String(format: "%.1fx", value)
    }
}

enum CapturePlan: Equatable {
    case single
    case hdr
    case night
}

struct CaptureRequest {
    var plan: CapturePlan
    var flash: AVCaptureDevice.FlashMode
    var useRaw: Bool
}

/// One private spec per frame in a bracket, in seconds and ISO.
private struct ExposureSpec {
    var seconds: Double
    var iso: Float
    var bias: Float
    /// True when the camera should stay on its own auto exposure for this frame.
    var automatic: Bool
}

/// Owns the capture session, the lens choice and every manual control.
final class CameraController: ObservableObject {
    let session = AVCaptureSession()

    @Published private(set) var lenses: [LensOption] = []
    @Published private(set) var selectedLensID: String = ""
    @Published private(set) var capabilities = DeviceCapabilities()
    @Published private(set) var isRunning = false
    @Published private(set) var isCapturing = false
    @Published private(set) var lastError: String?
    @Published private(set) var histogram: [Float] = []
    @Published private(set) var histogramMean: Float = 0

    // Live camera values, read from the device itself.
    @Published private(set) var liveISO: Float = 0
    @Published private(set) var liveShutter: Double = 0
    @Published private(set) var liveEVBias: Float = 0
    @Published private(set) var focusLocked = false
    @Published private(set) var exposureLocked = false

    // User chosen manual values.
    @Published var manualISO: Float = 0
    @Published var manualShutter: Double = 0
    @Published var manualKelvin: Int = 5200
    @Published var exposureBias: Float = 0
    @Published var flashSetting: FlashModeChoice = .off
    @Published var useManualExposure = false
    @Published var useManualWhiteBalance = false

    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let analyzer = HistogramAnalyzer()
    private let sessionQueue = DispatchQueue(label: "luma.session")
    private let metadataQueue = DispatchQueue(label: "luma.metadata")

    private(set) var device: AVCaptureDevice?
    private var currentInput: AVCaptureDeviceInput?
    private var activeDelegates: [Int64: PhotoCaptureDelegate] = [:]
    private var pollTimer: Timer?
    private var configured = false

    /// The largest photo dimensions this lens offers.
    private(set) var maxDimensions = CMVideoDimensions(width: 0, height: 0)
    private(set) var rawAvailable = false

    enum FlashModeChoice: String, CaseIterable, Identifiable {
        case off
        case on
        case auto

        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .off: "bolt.slash.fill"
            case .on: "bolt.fill"
            case .auto: "bolt.badge.automatic.fill"
            }
        }
        var av: AVCaptureDevice.FlashMode {
            switch self {
            case .off: .off
            case .on: .on
            case .auto: .auto
            }
        }
    }

    init() {
        analyzer.onHistogram = { [weak self] bins, mean in
            guard let self else { return }
            self.histogram = bins
            self.histogramMean = mean
        }
        videoOutput.setSampleBufferDelegate(analyzer, queue: metadataQueue)
        videoOutput.alwaysDiscardsLateVideoFrames = true
    }

    deinit {
        pollTimer?.invalidate()
    }

    // MARK: - Lifecycle

    /// Build the session once, then start it away from the main thread.
    func start() async {
        guard configured == false else {
            resume()
            return
        }
        do {
            try await buildSession()
            configured = true
            await runSession(true)
            await MainActor.run { startPolling() }
        } catch {
            await MainActor.run { self.lastError = error.localizedDescription }
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
        DispatchQueue.main.async { self.isRunning = false }
    }

    func resume() {
        sessionQueue.async { [session] in
            if session.isRunning == false { session.startRunning() }
        }
        DispatchQueue.main.async {
            self.isRunning = true
            self.startPolling()
        }
    }

    private func runSession(_ running: Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [session] in
                if running, session.isRunning == false {
                    session.startRunning()
                }
                continuation.resume()
            }
        }
        await MainActor.run { self.isRunning = running }
    }

    private func buildSession() async throws {
        guard let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CaptureError.noCamera
        }
        let all = Self.discoverLenses(wide: wide)
        guard let chosen = all.first(where: { $0.device.deviceType == .builtInWideAngleCamera }) ?? all.first else {
            throw CaptureError.noCamera
        }
        guard let input = try? AVCaptureDeviceInput(device: chosen.device) else {
            throw CaptureError.configuration("The camera could not be opened.")
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [session, photoOutput, videoOutput] in
                session.beginConfiguration()
                session.sessionPreset = .inputPriority
                if session.canAddInput(input) { session.addInput(input) }

                Self.applyBestFormat(to: chosen.device)

                if session.canAddOutput(photoOutput) {
                    session.addOutput(photoOutput)
                    photoOutput.maxPhotoQualityPrioritization = .quality
                    if let largest = Self.largestDimensions(for: chosen.device) {
                        photoOutput.maxPhotoDimensions = largest
                    }
                }
                videoOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
                if session.canAddOutput(videoOutput) {
                    session.addOutput(videoOutput)
                    if let connection = videoOutput.connection(with: .video),
                       connection.isVideoRotationAngleSupported(90) {
                        connection.videoRotationAngle = 90
                    }
                }
                session.commitConfiguration()
                continuation.resume()
            }
        }

        let largest = Self.largestDimensions(for: chosen.device)
        let caps = DeviceCapabilities.measure(device: chosen.device, photoOutput: photoOutput)

        await MainActor.run {
            self.device = chosen.device
            self.currentInput = input
            self.lenses = all
            self.selectedLensID = chosen.id
            self.maxDimensions = largest ?? CMVideoDimensions(width: 0, height: 0)
            self.rawAvailable = self.photoOutput.availableRawPhotoPixelFormatTypes.isEmpty == false
            var measured = caps
            measured.lenses = all.map { "\($0.chipTitle) \($0.name)" }
            self.capabilities = measured
            self.manualISO = chosen.device.activeFormat.minISO
            self.manualShutter = max(chosen.device.activeFormat.minExposureDuration.seconds, 1.0 / 250.0)
        }
    }

    // MARK: - Lenses

    private static func discoverLenses(wide: AVCaptureDevice) -> [LensOption] {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera,
                                                                      .builtInUltraWideCamera,
                                                                      .builtInTelephotoCamera],
                                                        mediaType: .video,
                                                        position: .back)
        let wideFOV = Double(wide.activeFormat.videoFieldOfView)
        var options: [LensOption] = []
        for candidate in discovery.devices {
            let fieldOfView = Double(candidate.activeFormat.videoFieldOfView)
            let zoom: Double
            if wideFOV > 0, fieldOfView > 0 {
                zoom = tan(wideFOV * .pi / 360) / tan(fieldOfView * .pi / 360)
            } else {
                zoom = candidate.deviceType == .builtInUltraWideCamera ? 0.5 : 1
            }
            options.append(LensOption(id: candidate.uniqueID,
                                      device: candidate,
                                      name: candidate.localizedName,
                                      displayZoom: (zoom * 10).rounded() / 10))
        }
        return options.sorted { $0.displayZoom < $1.displayZoom }
    }

    func selectLens(_ lens: LensOption) async {
        guard lens.id != selectedLensID, isCapturing == false else { return }
        guard let input = try? AVCaptureDeviceInput(device: lens.device) else { return }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [session, photoOutput, weak self] in
                session.beginConfiguration()
                if let current = self?.currentInput {
                    session.removeInput(current)
                }
                if session.canAddInput(input) {
                    session.addInput(input)
                }
                Self.applyBestFormat(to: lens.device)
                if let largest = Self.largestDimensions(for: lens.device) {
                    photoOutput.maxPhotoDimensions = largest
                }
                if let connection = photoOutput.connection(with: .video),
                   connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
                session.commitConfiguration()
                continuation.resume()
            }
        }

        await MainActor.run {
            self.device = lens.device
            self.currentInput = input
            self.selectedLensID = lens.id
            self.maxDimensions = Self.largestDimensions(for: lens.device) ?? CMVideoDimensions(width: 0, height: 0)
            self.rawAvailable = self.photoOutput.availableRawPhotoPixelFormatTypes.isEmpty == false
            self.manualISO = lens.device.activeFormat.minISO
            self.manualShutter = max(lens.device.activeFormat.minExposureDuration.seconds, 1.0 / 250.0)
            self.focusLocked = false
            self.exposureLocked = false
            self.useManualExposure = false
            self.manualKelvin = 5200
            self.useManualWhiteBalance = false
            var caps = DeviceCapabilities.measure(device: lens.device, photoOutput: self.photoOutput)
            caps.lenses = self.lenses.map { "\($0.chipTitle) \($0.name)" }
            self.capabilities = caps
        }
    }

    /// Pick the format with the largest still frame for this lens.
    private static func applyBestFormat(to device: AVCaptureDevice) {
        var best: (AVCaptureDevice.Format, CMVideoDimensions)?
        var bestArea = 0
        for format in device.formats {
            guard let largest = format.supportedMaxPhotoDimensions
                .max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) else { continue }
            let area = Int(largest.width) * Int(largest.height)
            guard area > bestArea else { continue }
            bestArea = area
            best = (format, largest)
        }
        guard let best else { return }
        do {
            try device.lockForConfiguration()
            if device.activeFormat != best.0 {
                device.activeFormat = best.0
            }
            device.unlockForConfiguration()
        } catch {
            return
        }
    }

    private static func largestDimensions(for device: AVCaptureDevice) -> CMVideoDimensions? {
        device.activeFormat.supportedMaxPhotoDimensions
            .max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) })
    }

    // MARK: - Zoom, focus, light

    func setZoom(_ factor: Double, animated: Bool = false) {
        guard let device, isCapturing == false else { return }
        let clamped = max(1, min(factor, Double(device.maxAvailableVideoZoomFactor)))
        do {
            try device.lockForConfiguration()
            if animated {
                device.ramp(toVideoZoomFactor: CGFloat(clamped), withRate: 8)
            } else {
                device.videoZoomFactor = CGFloat(clamped)
            }
            device.unlockForConfiguration()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func currentZoom() -> Double {
        Double(device?.videoZoomFactor ?? 1)
    }

    /// Tap to focus: focus and meter at the point, then hold the plane of focus.
    func focus(at devicePoint: CGPoint, lock: Bool = true) {
        guard let device else { return }
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePoint
                if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePoint
                if device.isExposureModeSupported(.autoExpose) {
                    device.exposureMode = .autoExpose
                }
            }
            device.unlockForConfiguration()
        } catch {
            lastError = error.localizedDescription
            return
        }

        guard lock else {
            DispatchQueue.main.async { self.focusLocked = false }
            return
        }
        // Lock after the lens has moved, so the tap holds that distance.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, let device = self.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusModeSupported(.locked) {
                    device.setFocusModeLocked(lensPosition: device.lensPosition, completionHandler: nil)
                }
                device.unlockForConfiguration()
                DispatchQueue.main.async { self.focusLocked = true }
            } catch {
                DispatchQueue.main.async { self.lastError = error.localizedDescription }
            }
        }
    }

    func unlockFocus() {
        guard let device else { return }
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure), useManualExposure == false {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
            focusLocked = false
            exposureLocked = false
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Manual focus, 0 (near) to 1 (far).
    func setFocusPosition(_ position: Float) {
        guard let device, device.isFocusModeSupported(.locked) else { return }
        do {
            try device.lockForConfiguration()
            device.setFocusModeLocked(lensPosition: max(0, min(position, 1)), completionHandler: nil)
            device.unlockForConfiguration()
            DispatchQueue.main.async { self.focusLocked = true }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func setTorch(_ on: Bool, level: Float = 1) {
        guard let device, device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            if on {
                try device.setTorchModeOn(level: max(0.01, min(level, 1)))
            } else {
                device.torchMode = .off
            }
            device.unlockForConfiguration()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Manual controls

    func applyManualExposure(iso: Float, seconds: Double) {
        guard let device, device.isExposureModeSupported(.custom) else { return }
        let format = device.activeFormat
        let clampedISO = max(format.minISO, min(iso, format.maxISO))
        let clampedSeconds = max(format.minExposureDuration.seconds, min(seconds, format.maxExposureDuration.seconds))
        do {
            try device.lockForConfiguration()
            let duration = CMTimeMakeWithSeconds(clampedSeconds, preferredTimescale: 1_000_000)
            device.setExposureModeCustom(duration: duration, iso: clampedISO, completionHandler: nil)
            device.unlockForConfiguration()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func restoreAutoExposure() {
        guard let device, useManualExposure == false else { return }
        do {
            try device.lockForConfiguration()
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
        } catch {
            return
        }
    }

    func applyExposureBias(_ value: Float) {
        guard let device else { return }
        do {
            try device.lockForConfiguration()
            device.setExposureTargetBias(value, completionHandler: nil)
            device.unlockForConfiguration()
            DispatchQueue.main.async { self.liveEVBias = value }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Kelvin to white balance gains. Uses the inverse of the light colour.
    func applyWhiteBalance(kelvin: Int) {
        guard let device, device.isWhiteBalanceModeSupported(.locked) else { return }
        let gains = Self.whiteBalanceGains(kelvin: Double(kelvin),
                                           maxGain: device.maxWhiteBalanceGain)
        do {
            try device.lockForConfiguration()
            device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
            device.unlockForConfiguration()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func setAutoWhiteBalance() {
        guard let device else { return }
        do {
            try device.lockForConfiguration()
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.unlockForConfiguration()
            DispatchQueue.main.async { self.useManualWhiteBalance = false }
        } catch {
            lastError = error.localizedDescription
        }
    }

    static func whiteBalanceGains(kelvin: Double, maxGain: Float) -> AVCaptureDevice.WhiteBalanceGains {
        let temperature = max(1500, min(kelvin, 9000)) / 100
        let red: Double
        let green: Double
        let blue: Double
        if temperature <= 66 {
            red = 255
            green = 99.4708025861 * log(temperature) - 161.1195681661
            blue = temperature <= 19 ? 0 : 138.5177312231 * log(temperature - 10) - 305.0447927307
        } else {
            red = 329.698727446 * pow(temperature - 60, -0.1332047592)
            green = 288.1221695283 * pow(temperature - 60, -0.0755148492)
            blue = 255
        }
        let safeRed = max(red, 1)
        let safeGreen = max(green, 1)
        let safeBlue = max(blue, 1)
        // Inverse of the light colour, normalised on green.
        let gainRed = safeGreen / safeRed
        let gainBlue = safeGreen / safeBlue
        let clamped = {
            (value: Double) -> Float in
            Float(min(max(value, 1.0), Double(max(maxGain, 1))))
        }
        return AVCaptureDevice.WhiteBalanceGains(redGain: clamped(gainRed),
                                                 greenGain: 1,
                                                 blueGain: clamped(gainBlue))
    }

    // MARK: - Capture

    func capture(plan: CapturePlan, useRaw: Bool, onStage: @escaping (String) -> Void) async throws -> CaptureBundle {
        guard let device, session.isRunning else { throw CaptureError.notReady }
        guard isCapturing == false else { throw CaptureError.notReady }
        await MainActor.run { self.isCapturing = true; self.lastError = nil }
        defer {
            restoreAutoExposure()
            unlockForConfigurationQuietly()
            DispatchQueue.main.async { self.isCapturing = false }
        }

        let wantRaw = useRaw && photoOutput.availableRawPhotoPixelFormatTypes.isEmpty == false
        let specs = Self.exposureSpecs(for: plan, device: device)
        let referenceIndex = Self.referenceIndex(for: plan, count: specs.count)

        // A bracket must not drift: hold focus and white balance while it runs.
        if plan != .single, let deviceError = prepareForBracket(device: device) {
            throw deviceError
        }

        var frames: [CapturedFrame] = []
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for (index, spec) in specs.enumerated() {
            await MainActor.run { onStage("Frame \(index + 1) of \(specs.count)") }
            if spec.automatic == false {
                Self.applyExposure(spec, to: device)
            }
            try await Task.sleep(nanoseconds: index == 0 ? 260_000_000 : 150_000_000)

            let payload = try await captureFrame(raw: wantRaw, flash: flashSetting.av)
            let data = wantRaw ? payload.rawData : (payload.processedData ?? payload.rawData)
            guard let data else { throw CaptureError.emptyFrame }

            let fileName = wantRaw ? "frame-\(index).dng" : "frame-\(index).heic"
            let url = folder.appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)

            let info = PhotoInfo.read(url: url)
            let fallbackWidth = Int(device.activeFormat.formatDescription.dimensions.width)
            frames.append(CapturedFrame(url: url,
                                        isRaw: wantRaw,
                                        iso: (info?.iso).map { Float($0) } ?? device.iso,
                                        exposureSeconds: info?.shutter ?? spec.seconds,
                                        width: info?.width ?? fallbackWidth,
                                        height: info?.height ?? Int(device.activeFormat.formatDescription.dimensions.height),
                                        focalLengthMM: info?.focalLength ?? 0,
                                        lensName: device.localizedName,
                                        exposureBias: spec.bias))
        }

        guard frames.isEmpty == false else { throw CaptureError.emptyFrame }

        let note: String?
        if frames.count > 1 {
            note = "Merged \(frames.count) frames on this iPhone."
        } else {
            note = nil
        }

        return CaptureBundle(frames: frames,
                             referenceIndex: referenceIndex,
                             usedNightStack: plan == .night && frames.count > 1,
                             usedHDRStack: plan == .hdr && frames.count > 1,
                             note: note)
    }

    private func captureFrame(raw: Bool, flash: AVCaptureDevice.FlashMode) async throws -> PhotoCaptureDelegate.FramePayload {
        guard let settings = makeSettings(raw: raw, flash: flash) else {
            throw CaptureError.configuration("This lens rejected the photo settings.")
        }
        let identifier = settings.uniqueID
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PhotoCaptureDelegate.FramePayload, Error>) in
            let delegate = PhotoCaptureDelegate { [weak self] result in
                if let self {
                    self.activeDelegates[identifier] = nil
                }
                continuation.resume(with: result)
            }
            activeDelegates[identifier] = delegate
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    private func makeSettings(raw: Bool, flash: AVCaptureDevice.FlashMode) -> AVCapturePhotoSettings? {
        let settings: AVCapturePhotoSettings
        if raw, let rawType = photoOutput.availableRawPhotoPixelFormatTypes.first {
            // A RAW-only capture: one DNG, no Apple-processed sibling.
            settings = AVCapturePhotoSettings(rawPixelFormatType: rawType, processedFormat: nil)
        } else {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            if maxDimensions.width > 0, maxDimensions.height > 0 {
                settings.maxPhotoDimensions = maxDimensions
            }
        }
        settings.photoQualityPrioritization = .quality
        if device?.hasFlash == true {
            settings.flashMode = flash
        }
        return settings
    }

    /// Lock focus and white balance so a bracket stays registered.
    private func prepareForBracket(device: AVCaptureDevice) -> Error? {
        do {
            try device.lockForConfiguration()
            if device.isWhiteBalanceModeSupported(.locked) {
                device.setWhiteBalanceModeLocked(with: device.deviceWhiteBalanceGains, completionHandler: nil)
            }
            if device.isFocusModeSupported(.locked) {
                device.setFocusModeLocked(lensPosition: device.lensPosition, completionHandler: nil)
            }
            if device.isExposureModeSupported(.locked) {
                device.setExposureModeCustom(duration: device.exposureDuration, iso: device.iso, completionHandler: nil)
            }
            device.unlockForConfiguration()
            return nil
        } catch {
            return error
        }
    }

    private func unlockForConfigurationQuietly() {
        guard let device, useManualExposure == false else { return }
        do {
            try device.lockForConfiguration()
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
            DispatchQueue.main.async {
                self.focusLocked = false
                self.exposureLocked = false
            }
        } catch {
            return
        }
    }

    // MARK: - Bracket maths

    private static func exposureSpecs(for plan: CapturePlan, device: AVCaptureDevice) -> [ExposureSpec] {
        let format = device.activeFormat
        let minSeconds = format.minExposureDuration.seconds
        let maxSeconds = min(format.maxExposureDuration.seconds, 1.0)
        let current = device.exposureDuration.seconds
        let base = min(max(current > 0 ? current : 1.0 / 120.0, 1.0 / 500.0), 1.0 / 40.0)
        let iso = max(format.minISO, min(device.iso, 800))

        switch plan {
        case .single:
            return [ExposureSpec(seconds: current, iso: device.iso, bias: 0, automatic: true)]
        case .hdr:
            let durations = [base * 4, base, base * 0.3]
            return durations.enumerated().map { index, seconds in
                ExposureSpec(seconds: min(max(seconds, minSeconds), maxSeconds),
                             iso: iso,
                             bias: index == 0 ? 2 : (index == 2 ? -1.7 : 0),
                             automatic: false)
            }
        case .night:
            // Every frame gets the same exposure, so a mean stack is honest
            // and does not shift brightness or create ghosting by design.
            let count = 5
            let longest = min(max(base * 8, 0.10), maxSeconds)
            let seconds = max(minSeconds, longest)
            let nightISO = max(format.minISO, min(iso, 640))
            return (0..<count).map { _ in
                ExposureSpec(seconds: seconds, iso: nightISO, bias: 0, automatic: false)
            }
        }
    }

    private static func referenceIndex(for plan: CapturePlan, count: Int) -> Int {
        switch plan {
        case .single: 0
        case .hdr: min(count - 1, max(0, 1))
        case .night: 0
        }
    }

    private static func applyExposure(_ spec: ExposureSpec, to device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            let seconds = max(device.activeFormat.minExposureDuration.seconds,
                              min(spec.seconds, device.activeFormat.maxExposureDuration.seconds))
            let duration = CMTimeMakeWithSeconds(seconds, preferredTimescale: 1_000_000)
            if device.isExposureModeSupported(.custom) {
                device.setExposureModeCustom(duration: duration,
                                             iso: max(device.activeFormat.minISO, spec.iso),
                                             completionHandler: nil)
            }
            device.unlockForConfiguration()
        } catch {
            return
        }
    }

    // MARK: - Live values

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self, let device = self.device else { return }
            self.liveISO = device.iso
            self.liveShutter = device.exposureDuration.seconds
        }
        pollTimer?.tolerance = 0.2
    }

    /// The dimensions actually requested for the processed path.
    var processedDimensions: CMVideoDimensions { maxDimensions }
}
