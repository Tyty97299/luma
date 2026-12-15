import AVFoundation
import Combine
import Photos
import SwiftUI
import UIKit

/// Camera and photo library permission, asked only from a live screen.
///
/// The GlassData lesson: a permission request made outside a real UI context
/// never shows the system pop-up. So every ask here happens on the main actor,
/// from `.task` on a visible view, and the true status is shown either way.
final class PermissionStore: ObservableObject {
    @Published var camera: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var photos: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var isAsking = false

    var cameraAllowed: Bool { camera == .authorized }
    var photosAllowed: Bool { photos == .authorized || photos == .limited }

    var cameraLabel: String {
        switch camera {
        case .authorized: "Allowed"
        case .denied: "Denied"
        case .restricted: "Restricted"
        case .notDetermined: "Not asked yet"
        @unknown default: "Unknown"
        }
    }

    var photosLabel: String {
        switch photos {
        case .authorized: "Allowed"
        case .limited: "Limited"
        case .denied: "Denied"
        case .restricted: "Restricted"
        case .notDetermined: "Not asked yet"
        @unknown default: "Unknown"
        }
    }

    func refresh() {
        camera = AVCaptureDevice.authorizationStatus(for: .video)
        photos = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    /// Ask for camera access. Returns the final status.
    @MainActor
    func askCamera() async -> AVAuthorizationStatus {
        refresh()
        guard camera == .notDetermined else { return camera }
        isAsking = true
        _ = await AVCaptureDevice.requestAccess(for: .video)
        refresh()
        isAsking = false
        return camera
    }

    /// Ask for photo library access. Returns the final status.
    @MainActor
    func askPhotos() async -> PHAuthorizationStatus {
        refresh()
        guard photos == .notDetermined else { return photos }
        isAsking = true
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        refresh()
        isAsking = false
        return photos
    }

    /// Open Luma's own page in Settings, where a denied permission can be changed.
    @MainActor
    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
