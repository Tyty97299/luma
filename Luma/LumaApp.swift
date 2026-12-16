import SwiftUI

@main
struct LumaApp: App {
    @StateObject private var settings = LumaSettings()
    @StateObject private var permissions = PermissionStore()
    @StateObject private var camera = CameraController()
    @StateObject private var library = ShotLibrary()
    @StateObject private var calibration = CalibrationStore()
    @StateObject private var tuning = LensTuningStore()

    var body: some Scene {
        WindowGroup {
            RootView(settings: settings,
                     permissions: permissions,
                     camera: camera,
                     library: library,
                     calibration: calibration,
                     tuning: tuning)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @ObservedObject var settings: LumaSettings
    @ObservedObject var permissions: PermissionStore
    @ObservedObject var camera: CameraController
    @ObservedObject var library: ShotLibrary
    @ObservedObject var calibration: CalibrationStore
    @ObservedObject var tuning: LensTuningStore

    @State private var showPermissionCard = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            CameraView(settings: settings,
                       permissions: permissions,
                       camera: camera,
                       library: library,
                       calibration: calibration,
                       tuning: tuning)
            if showPermissionCard {
                ZStack {
                    // A modal scrim: the card is the only thing that takes touches
                    // while it is up, and the camera chrome behind it is dimmed.
                    Color.black.opacity(0.55)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {}
                    PermissionsCard(permissions: permissions) {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            showPermissionCard = false
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .task {
            // Ask on the main actor, from a visible screen, after the first frame.
            permissions.refresh()
            try? await Task.sleep(nanoseconds: 400_000_000)
            if permissions.camera == .notDetermined {
                _ = await permissions.askCamera()
            }
            let photosNeedsSettings = permissions.photos == .denied || permissions.photos == .restricted
            if permissions.cameraAllowed == false || permissions.photos == .notDetermined || photosNeedsSettings {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    showPermissionCard = true
                }
            }
            await camera.start()
            await camera.updateOrientation()
        }
        .onChange(of: showPermissionCard) { _, visible in
            if visible == false, permissions.cameraAllowed {
                Task { await camera.start() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Returning from iPhone Settings: read the true status again and
            // start the camera if access was granted while the app was away.
            // Going to the background stops the session to save power.
            switch phase {
            case .active:
                permissions.refresh()
                if permissions.cameraAllowed {
                    Task {
                        await camera.start()
                        await camera.updateOrientation()
                    }
                }
            case .background:
                camera.stop()
            default:
                break
            }
        }
    }
}

/// A first-run card that asks for the permissions from a real screen.
private struct PermissionsCard: View {
    @ObservedObject var permissions: PermissionStore
    var dismiss: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            cardContent
            ScrollView(showsIndicators: false) {
                cardContent
            }
        }
        .frame(maxWidth: 480)
        .padding(Theme.Space.large)
        .glassSurface(cornerRadius: 32, overDark: true)
        .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
        .padding(Theme.Space.screen)
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(spacing: Theme.Space.small) {
                Image(systemName: "camera.aperture")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("Before you shoot")
                    .font(Theme.TypeScale.title)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityIdentifier("permissions-title")
            }

            Text("Luma needs the camera to take photos, and the photo library to save them. Everything is processed on this iPhone. Nothing is uploaded.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            PermissionRow(identifier: "camera", title: "Camera", status: permissions.cameraLabel, granted: permissions.cameraAllowed) {
                Task { _ = await permissions.askCamera() }
            } openSettings: {
                permissions.openSettings()
            }

            PermissionRow(identifier: "photos", title: "Photos", status: permissions.photosLabel, granted: permissions.photosAllowed) {
                Task { _ = await permissions.askPhotos() }
            } openSettings: {
                permissions.openSettings()
            }

            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Text(permissions.cameraAllowed ? "Start shooting" : "Not now")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.lumaPrimary)
            .disabled(permissions.isAsking)
            .accessibilityIdentifier("permissions-dismiss")
        }
    }
}

private struct PermissionRow: View {
    var identifier: String
    var title: String
    var status: String
    var granted: Bool
    var ask: () -> Void
    var openSettings: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.small) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(granted ? Theme.success : Theme.warning)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityIdentifier("permission-\(identifier)-title")
                Text(status)
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .accessibilityIdentifier("permission-\(identifier)-status")
            }
            Spacer()
            if granted == false {
                Button(status == "Not asked yet" ? "Allow" : "Settings") {
                    Haptics.tap()
                    if status == "Not asked yet" { ask() } else { openSettings() }
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
                .accessibilityIdentifier("permission-\(identifier)-action")
            }
        }
        .padding(.vertical, 2)
    }
}
