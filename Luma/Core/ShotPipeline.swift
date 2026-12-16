import Foundation

/// One place that turns a capture bundle into a saved shot.
///
/// The camera screen and the intervalometer both use it, so the engine request
/// and the save rules cannot drift apart.
@MainActor
enum ShotPipeline {
    static func developAndSave(bundle: CaptureBundle,
                               settings: LumaSettings,
                               camera: CameraController,
                               library: ShotLibrary,
                               calibration: CalibrationStore,
                               tuning: LensTuningStore,
                               progress: @escaping @MainActor @Sendable (Double, String) -> Void) async throws -> Shot {
        guard bundle.frames.isEmpty == false else { throw CaptureError.emptyFrame }
        let reference = bundle.frames[min(max(bundle.referenceIndex, 0), bundle.frames.count - 1)]
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-final-\(UUID().uuidString).heic")
        defer {
            try? FileManager.default.removeItem(at: output)
            cleanupCaptureFrames(bundle)
        }

        let lensID = camera.currentLensID
        let zoom = camera.currentLensZoom
        let denoise = settings.effectiveDenoise(iso: reference.iso)
        let measure = settings.measureEngine
        let request = LumaEngine.Request(bundle: engineBundle(from: bundle),
                                         look: settings.look,
                                         denoise: denoise,
                                         detail: settings.detail,
                                         hdrEnabled: settings.hdrStack,
                                         nightEnabled: settings.nightStack,
                                         manualKelvin: camera.useManualWhiteBalance ? camera.manualKelvin : nil,
                                         outputURL: output,
                                         mode: bundle.mode,
                                         lensID: lensID,
                                         lensZoom: zoom,
                                         tuning: tuning.tuning(for: lensID, displayZoom: zoom),
                                         calibration: calibration.snapshot(lensID: lensID, iso: reference.iso),
                                         skinProtect: true,
                                         budget: camera.budget,
                                         measure: measure,
                                         straightenHorizon: settings.straightenHorizon)

        let developed = try await Task.detached(priority: .userInitiated) {
            try LumaEngine.shared.develop(request) { value, text in
                Task { @MainActor in
                    progress(value, text)
                }
            }
        }.value

        if let metrics = developed.metrics {
            MetricsLog.append(MetricsLogEntry(mode: bundle.mode.rawValue,
                                              iso: reference.iso,
                                              frames: bundle.frames.count,
                                              metrics: metrics))
        }

        let wantsRaw = settings.outputFormat != .heif && camera.capabilities.hasRaw
        return try await library.save(developed: developed,
                                      heifURL: output,
                                      rawURL: wantsRaw ? reference.url : nil,
                                      bundle: bundle,
                                      look: settings.look,
                                      denoise: denoise,
                                      format: wantsRaw ? settings.outputFormat : .heif,
                                      keepRaw: settings.keepRawForReDevelop,
                                      metrics: developed.metrics,
                                      mode: bundle.mode)
    }

    /// Remove the temporary capture folder once the photo is in Luma's own
    /// library. Kept RAW frames have already been copied to Application Support.
    private static func cleanupCaptureFrames(_ bundle: CaptureBundle) {
        let fileManager = FileManager.default
        let tempPath = fileManager.temporaryDirectory.standardizedFileURL.path
        let folders = Set(bundle.frames.map { $0.url.deletingLastPathComponent().standardizedFileURL })
        for folder in folders where folder.path.hasPrefix(tempPath) && folder.lastPathComponent.hasPrefix("luma-") {
            try? fileManager.removeItem(at: folder)
        }
    }

    /// The capture connection already turns processed HEIC frames upright, so
    /// the engine must not apply the device orientation a second time. Keep
    /// only the straightening rotation: tell the engine the frame is already
    /// in the zero-rotation (landscapeRight) base frame and shift the recorded
    /// roll by the same offset so the residual horizon tilt is unchanged.
    /// RAW frames stay sensor-native and pass through unchanged.
    static func engineBundle(from bundle: CaptureBundle) -> CaptureBundle {
        let index = min(max(bundle.referenceIndex, 0), bundle.frames.count - 1)
        guard bundle.frames.isEmpty == false, bundle.frames[index].isRaw == false else { return bundle }
        let residual = bundle.orientation.residualRollDegrees(rawRollDegrees: bundle.rollDegrees)
        var prepared = bundle
        prepared.orientation = .landscapeRight
        prepared.rollDegrees = residual + CaptureOrientation.landscapeRight.frameRollOffsetDegrees
        return prepared
    }
}
