import AVFoundation
import Combine
import SwiftUI
import UIKit

/// The viewfinder. Glass chrome floats over the image and stays readable at all times.
/// Upright, it is a top bar and a compact bottom deck. Sideways, the shutter and
/// mode switch move to the right edge and the modes sit along the bottom, so the
/// preview stays open and no control covers another.
struct CameraView: View {
    @ObservedObject var settings: LumaSettings
    @ObservedObject var permissions: PermissionStore
    @ObservedObject var camera: CameraController
    @ObservedObject var library: ShotLibrary
    @ObservedObject var calibration: CalibrationStore
    @ObservedObject var tuning: LensTuningStore

    @StateObject private var level = LevelModel()

    @State private var mode: CameraMode = .photo
    @State private var captureMode: CaptureMode = .photo
    @State private var overlay: CinemaOverlay = .off
    @State private var zoom: CGFloat = 1
    @State private var activeSheet: CameraSheet?
    @State private var previewReference = CameraPreviewReference()
    @State private var pinchStartZoom: CGFloat?
    @State private var focusRing: CGPoint?
    @State private var isDeveloping = false
    @State private var progress: Double = 0
    @State private var stage = ""
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var countdown: Int?
    @State private var isShooting = false
    @State private var captureTask: Task<Void, Never>?

    enum CameraMode: String, CaseIterable {
        case photo = "Auto"
        case pro = "Pro"
    }

    private enum CameraSheet: String, Identifiable {
        case settings
        case gallery
        var id: String { rawValue }
    }

    private var isBusy: Bool { isShooting || isDeveloping }

    var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height
            ZStack {
                Color.black.ignoresSafeArea()

                cameraContent(proxy: proxy)

                if permissions.cameraAllowed {
                    if isLandscape {
                        landscapeChrome
                    } else {
                        portraitChrome
                    }
                }

                if let countdown {
                    countdownOverlay(countdown)
                }

                if isDeveloping {
                    developingBlocker
                }

                if let toast {
                    toastView(toast, isLandscape: isLandscape)
                }
            }
            .onAppear {
                Task { await camera.updateOrientation() }
            }
            .onChange(of: proxy.size) { _, _ in
                Task { await camera.updateOrientation() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                Task { await camera.updateOrientation() }
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .settings:
                SettingsView(settings: settings,
                             permissions: permissions,
                             camera: camera,
                             library: library,
                             calibration: calibration,
                             tuning: tuning)
            case .gallery:
                GalleryView(library: library, settings: settings, camera: camera)
            }
        }
        .onChange(of: mode) { _, newMode in
            if newMode == .photo {
                overlay = .off
                camera.setOverlay(.off)
            }
        }
    }

    // MARK: - Preview and overlays

    @ViewBuilder
    private func cameraContent(proxy: GeometryProxy) -> some View {
        let isLandscape = proxy.size.width > proxy.size.height
        if permissions.cameraAllowed {
            CameraPreviewView(session: camera.session, reference: previewReference)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // Focus and zoom layer. It sits under the chrome, so buttons always
            // win a tap and the rest of the screen focuses or zooms. It is off
            // until the camera is running so the error card is not fighting
            // invisible gesture layers.
            if camera.isRunning {
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .gesture(
                        SpatialTapGesture(coordinateSpace: .global)
                            .onEnded { value in
                                focusGesture(atWindowPoint: value.location,
                                             rootOrigin: proxy.frame(in: .global).origin)
                            }
                    )
                    .simultaneousGesture(
                        MagnifyGesture(minimumScaleDelta: 0.01)
                            .onChanged { value in
                                let base = pinchStartZoom ?? CGFloat(camera.currentZoom())
                                if pinchStartZoom == nil { pinchStartZoom = base }
                                let deviceMax = camera.capabilities.maxZoom > 1 ? CGFloat(camera.capabilities.maxZoom) : 12
                                let upper = max(1, min(12, deviceMax))
                                let next = min(max(base * value.magnification, 1), upper)
                                zoom = next
                                camera.setZoom(Double(next))
                            }
                            .onEnded { _ in pinchStartZoom = nil }
                    )
                    .accessibilityHidden(true)
            }
        } else {
            emptyCameraState
        }

        if let image = camera.overlayImage, overlay != .off, camera.isRunning {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
                .blendMode(.screen)
                .opacity(0.9)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }

        if settings.grid, permissions.cameraAllowed, camera.isRunning {
            GridOverlay()
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }

        if settings.level, permissions.cameraAllowed, camera.isRunning {
            LevelIndicator(angle: level.roll)
                .position(x: proxy.size.width / 2, y: proxy.size.height * 0.5)
                .opacity(0.9)
                .allowsHitTesting(false)
        }

        if let focusRing, camera.isRunning {
            FocusRing()
                .position(focusRing)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.7)))
        }

        if permissions.cameraAllowed, camera.isRunning == false, let error = camera.lastError {
            cameraErrorCard(error, isLandscape: isLandscape)
        }
    }

    @ViewBuilder
    private func cameraErrorCard(_ message: String, isLandscape: Bool) -> some View {
        if isLandscape {
            // In landscape, the Pro panel and the bottom mode rail leave a
            // narrow band. One horizontal card is used in both Auto and Pro so
            // the view keeps its identity when the mode changes; it shifts
            // down in Pro to sit between the panel and the mode rail.
            HStack(spacing: Theme.Space.small) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Camera did not start")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .accessibilityIdentifier("camera-error-title")
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    Haptics.tap()
                    Task { await camera.start() }
                } label: {
                    Text("Try again")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, Theme.Space.medium)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.lumaPrimary)
                .accessibilityIdentifier("camera-retry")
            }
            .padding(.horizontal, Theme.Space.medium)
            .padding(.vertical, Theme.Space.small)
            .frame(maxWidth: 560)
            .background {
                // A plain dark card avoids Liquid Glass sampling artifacts
                // between the Pro panel and the bottom rail in landscape.
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Color(hex: 0x14171C).opacity(0.96))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                            .strokeBorder(.white.opacity(0.16), lineWidth: 0.8)
                    }
            }
            .padding(.horizontal, Theme.Space.screen)
            .offset(y: mode == .pro ? 48 : 0)
        } else {
            VStack(spacing: Theme.Space.tight) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Theme.warning)
                Text("Camera did not start")
                    .font(Theme.TypeScale.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityIdentifier("camera-error-title")
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Haptics.tap()
                    Task { await camera.start() }
                } label: {
                    Text("Try again")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, Theme.Space.medium)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.lumaPrimary)
                .accessibilityIdentifier("camera-retry")
            }
            .padding(Theme.Space.medium)
            .frame(maxWidth: 300)
            .glassSurface(cornerRadius: Theme.Radius.card, overDark: true)
            .padding(.horizontal, Theme.Space.screen)
        }
    }

    // MARK: - Chrome

    private var portraitChrome: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            portraitBottomBar
        }
        .padding(.horizontal, Theme.Space.screen)
        .padding(.top, Theme.Space.tight)
        .padding(.bottom, Theme.Space.small)
    }

    private var landscapeChrome: some View {
        ZStack {
            VStack(spacing: 0) {
                topBar
                if mode == .pro {
                    ProControlsView(camera: camera, overlay: $overlay, landscape: true)
                        .padding(.top, Theme.Space.tight)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.screen)
            .padding(.top, Theme.Space.tight)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: Theme.Space.tight) {
                    galleryButton
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 6) {
                        ModeSwitch(mode: $mode)
                            .padding(4)
                            .glassSurface(cornerRadius: 22, overDark: true)
                        ShutterButton(isBusy: isBusy) {
                            takePhoto()
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.tight)
                .padding(.bottom, Theme.Space.tight)
            }

            VStack(spacing: 6) {
                Spacer(minLength: 0)
                if shouldShowPreflight {
                    preflightStrip
                }
                if camera.lenses.count > 1 {
                    lensRail
                }
                ModeRail(selection: $captureMode, budget: camera.budget)
            }
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, Theme.Space.screen)
            .padding(.bottom, Theme.Space.small)
        }
    }

    private var portraitBottomBar: some View {
        VStack(spacing: Theme.Space.small) {
            if mode == .pro {
                ProControlsView(camera: camera, overlay: $overlay, landscape: false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if camera.lenses.count > 1 {
                lensRail
            }
            ModeRail(selection: $captureMode, budget: camera.budget)
            if shouldShowPreflight {
                preflightStrip
            }
            HStack(alignment: .center) {
                galleryButton
                    .frame(minWidth: 88, alignment: .leading)
                Spacer(minLength: 0)
                ShutterButton(isBusy: isBusy) {
                    takePhoto()
                }
                Spacer(minLength: 0)
                ModeSwitch(mode: $mode)
                    .frame(minWidth: 88, alignment: .trailing)
            }
            .padding(.horizontal, Theme.Space.tight)
            .padding(.vertical, Theme.Space.small)
            .glassSurface(cornerRadius: 32, overDark: true)
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: Theme.Space.tight) {
            if camera.capabilities.hasFlash {
                Button {
                    cycleFlash()
                } label: {
                    Image(systemName: camera.flashSetting.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(camera.flashSetting == .off ? .white : Theme.accent)
                        .frame(width: 44, height: 44)
                        .glassSurface(cornerRadius: 22, overDark: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Flash, \(camera.flashSetting.title)")
            }

            if camera.capabilities.hasTorch {
                TorchButton(camera: camera)
            }

            Button {
                cycleTimer()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 13, weight: .semibold))
                    if settings.timerSeconds > 0 {
                        Text("\(settings.timerSeconds)s")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                    }
                }
                .foregroundStyle(settings.timerSeconds > 0 ? Theme.accent : .white)
                .padding(.horizontal, 12)
                .frame(minWidth: 44)
                .frame(height: 44)
                .glassSurface(cornerRadius: 22, overDark: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(settings.timerSeconds > 0 ? "Timer \(settings.timerSeconds) seconds" : "Timer off")

            Spacer(minLength: 0)

            if settings.showHistogram, camera.histogram.isEmpty == false {
                LiveHistogram(bins: camera.histogram, tint: .white)
                    .frame(width: 64, height: 26)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .glassSurface(cornerRadius: 19, overDark: true)
                    .accessibilityLabel("Live histogram")
            }

            Button {
                Haptics.tap()
                activeSheet = .settings
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .glassSurface(cornerRadius: 22, overDark: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    private var galleryButton: some View {
        Button {
            Haptics.tap()
            activeSheet = .gallery
        } label: {
            GalleryThumbnail(shot: library.shots.first, library: library)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Gallery, \(library.shots.count) photos")
    }

    private var lensRail: some View {
        LensRail(lenses: camera.lenses,
                 selected: camera.selectedLensID,
                 zoom: zoom) { lens in
            Haptics.select()
            pinchStartZoom = nil
            Task {
                let selected = await camera.selectLens(lens)
                zoom = 1
                if selected == false {
                    showToast("That lens could not be selected.")
                }
            }
        }
    }

    private var captureBaseSeconds: Double {
        let live = camera.liveShutter > 0 ? camera.liveShutter : 1.0 / 60.0
        return min(max(live, 1.0 / 500.0), 1.0 / 40.0)
    }

    private var shouldShowPreflight: Bool {
        captureMode != .photo || camera.budget.reason != nil
    }

    /// The cost of the selected mode, stated before it starts.
    private var preflightStrip: some View {
        let base = captureBaseSeconds
        let frames = camera.budget.frameCount(for: captureMode)
        let reason = camera.budget.reason
        let headline: String
        if captureMode == .photo {
            headline = reason ?? ""
        } else {
            let maxSeconds = max(0.04, camera.capabilities.slowestShutter)
            let steps = captureMode.steps(baseSeconds: base,
                                          iso: max(camera.liveISO, 50),
                                          minSeconds: 1.0 / 8000.0,
                                          maxSeconds: maxSeconds)
            let shutter = steps.first?.seconds ?? captureMode.longestExposure
            headline = "\(frames) frame\(frames == 1 ? "" : "s") · \(Format.shutter(shutter)) each · \(captureMode.durationText(baseSeconds: base, frames: frames))"
        }
        return VStack(spacing: 2) {
            if headline.isEmpty == false {
                Text(headline)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(captureMode == .photo ? Theme.warning : .white.opacity(0.85))
                    .multilineTextAlignment(.center)
            }
            if let reason, captureMode != .photo {
                Text(reason)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.warning)
                    .multilineTextAlignment(.center)
            } else if captureMode.needsTripod, reason == nil {
                Text("Keep the phone still. A tripod gives the best result.")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.35)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 0.6))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Developing, countdown and toast

    private var developingBlocker: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
            developingOverlay
        }
        .transition(.opacity)
        .zIndex(20)
    }

    private var developingOverlay: some View {
        VStack(spacing: Theme.Space.small) {
            HStack(spacing: Theme.Space.tight) {
                ProgressView()
                    .tint(Theme.accent)
                Text(stage.isEmpty ? "Developing" : stage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("\(Int(progress * 100))%")
                    .font(Theme.TypeScale.figure(.subheadline))
                    .foregroundStyle(Theme.textSecondary)
            }
            ProgressView(value: progress)
                .tint(Theme.accent)
            Text("Luma engine · on this iPhone · GPU")
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(Theme.Space.medium)
        .frame(maxWidth: 320)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.7))
        }
        .padding(.horizontal, Theme.Space.screen)
    }

    private func countdownOverlay(_ value: Int) -> some View {
        VStack(spacing: Theme.Space.medium) {
            Text("\(value)")
                .font(.system(size: 96, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 12)
                .transition(.scale(scale: 1.4).combined(with: .opacity))
            Button {
                Haptics.tap()
                captureTask?.cancel()
            } label: {
                Text("Cancel")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(.black.opacity(0.5)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel timer")
            .accessibilityIdentifier("cancel-timer")
        }
    }

    private func toastView(_ text: String, isLandscape: Bool) -> some View {
        VStack(spacing: 0) {
            ToastPill(text: text)
                .padding(.top, isLandscape ? (mode == .pro ? 184 : 60) : 60)
            Spacer(minLength: 0)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
        .allowsHitTesting(false)
    }

    private var emptyCameraState: some View {
        VStack(spacing: Theme.Space.small) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text("Camera access is off")
                .font(Theme.TypeScale.headline)
                .foregroundStyle(Theme.textPrimary)
            Text("Allow Camera for Luma in iPhone Settings.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                Haptics.tap()
                permissions.openSettings()
            } label: {
                Text("Open Settings")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, Theme.Space.large)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.lumaPrimary)
            .padding(.top, Theme.Space.tight)
        }
        .padding(Theme.Space.screen)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0x0A0C10))
    }

    // MARK: - Actions

    private func cycleFlash() {
        Haptics.select()
        switch camera.flashSetting {
        case .off: camera.flashSetting = .on
        case .on: camera.flashSetting = .auto
        case .auto: camera.flashSetting = .off
        }
        if camera.flashSetting != .off, camera.isTorchOn {
            camera.setTorch(false)
        }
    }

    private func cycleTimer() {
        Haptics.select()
        switch settings.timerSeconds {
        case 0: settings.timerSeconds = 3
        case 3: settings.timerSeconds = 10
        default: settings.timerSeconds = 0
        }
    }

    private func focusGesture(atWindowPoint windowPoint: CGPoint, rootOrigin: CGPoint) {
        guard permissions.cameraAllowed,
              let devicePoint = previewReference.devicePoint(fromWindowPoint: windowPoint) else { return }
        Haptics.tap()
        camera.focus(at: devicePoint)
        let viewPoint = CGPoint(x: windowPoint.x - rootOrigin.x, y: windowPoint.y - rootOrigin.y)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            focusRing = viewPoint
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation(.easeOut(duration: 0.3)) { focusRing = nil }
        }
    }

    private func takePhoto() {
        guard isBusy == false else { return }
        guard permissions.cameraAllowed else {
            showToast("Allow Camera access first.")
            permissions.openSettings()
            return
        }
        isShooting = true
        captureTask = Task { await runCapture() }
    }

    @MainActor
    private func runCapture() async {
        defer {
            isShooting = false
            countdown = nil
            captureTask = nil
        }

        if settings.timerSeconds > 0 {
            for remaining in stride(from: settings.timerSeconds, through: 1, by: -1) {
                if Task.isCancelled { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { countdown = remaining }
                Haptics.tap()
                do {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                } catch {
                    return
                }
            }
            countdown = nil
        }
        if Task.isCancelled { return }

        Haptics.shutter()
        stage = "Capturing"
        do {
            let bundle: CaptureBundle
            if settings.bestShot, captureMode == .photo {
                bundle = try await camera.captureBestShot(useRaw: true) { text in
                    stage = text
                }
            } else {
                bundle = try await camera.capture(mode: captureMode, useRaw: true) { text in
                    stage = text
                }
            }

            withAnimation(.easeInOut(duration: 0.2)) { isDeveloping = true }
            progress = 0.02

            let shot = try await ShotPipeline.developAndSave(bundle: bundle,
                                                             settings: settings,
                                                             camera: camera,
                                                             library: library,
                                                             calibration: calibration,
                                                             tuning: tuning) { value, text in
                progress = value
                stage = text
            }
            isDeveloping = false
            Haptics.success()
            let message = shot.assetIdentifier != nil
                ? "Saved to Photos"
                : "Saved in Luma. Allow Photos to add it to your library."
            showToast(message)
        } catch {
            isDeveloping = false
            Haptics.error()
            showToast(error.localizedDescription)
        }
    }

    private func showToast(_ text: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            toast = text
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_400_000_000)
            guard Task.isCancelled == false else { return }
            withAnimation(.easeOut(duration: 0.3)) { toast = nil }
        }
    }
}

// MARK: - Mode rail

private struct ModeRail: View {
    @Binding var selection: CaptureMode
    var budget: DeviceBudget

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(CaptureMode.featured) { mode in
                    let active = mode == selection
                    let frames = budget.frameCount(for: mode)
                    Button {
                        Haptics.select()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            selection = mode
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: mode.symbol)
                                .font(.system(size: 10, weight: .semibold))
                            Text(mode.shortTitle)
                                .font(.system(size: 11, weight: active ? .bold : .medium))
                            if mode.frameCount > 1 {
                                Text("\(frames)")
                                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                                    .foregroundStyle(active ? Theme.onAccent.opacity(0.7) : .white.opacity(0.5))
                            }
                        }
                        .foregroundStyle(active ? Theme.onAccent : .white.opacity(0.8))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Capsule().fill(active ? Theme.accent : Color.white.opacity(0.10)))
                        .frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(mode.title), \(frames) frame\(frames == 1 ? "" : "s")")
                    .accessibilityIdentifier("mode-\(mode.rawValue)")
                    .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 44)
        .mask(
            HStack(spacing: 0) {
                Rectangle().fill(.black)
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 28)
            }
        )
    }
}

// MARK: - Small chrome pieces

private struct TorchButton: View {
    @ObservedObject var camera: CameraController

    var body: some View {
        Button {
            Haptics.tap()
            camera.setTorch(camera.isTorchOn == false)
        } label: {
            Image(systemName: camera.isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(camera.isTorchOn ? Theme.accent : .white)
                .frame(width: 44, height: 44)
                .glassSurface(cornerRadius: 22, overDark: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(camera.isTorchOn ? "Torch on" : "Torch off")
        .accessibilityAddTraits(camera.isTorchOn ? [.isButton, .isSelected] : .isButton)
    }
}

private struct LensRail: View {
    var lenses: [LensOption]
    var selected: String
    var zoom: CGFloat
    var onSelect: (LensOption) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(lenses) { lens in
                let active = lens.id == selected
                Button {
                    onSelect(lens)
                } label: {
                    Text(lens.chipTitle)
                        .font(.system(size: 12, weight: active ? .bold : .semibold).monospacedDigit())
                        .foregroundStyle(active ? Theme.onAccent : .white)
                        .frame(minWidth: 38, minHeight: 32)
                        .padding(.horizontal, 2)
                        .background(Capsule().fill(active ? Theme.accent : Color.clear))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(lens.name) lens")
                .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            }
            if zoom > 1.06 {
                Text(String(format: "%.1fx", zoom))
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.leading, 2)
            }
        }
        .padding(4)
        .glassSurface(cornerRadius: 20, overDark: true)
    }
}

private struct ModeSwitch: View {
    @Binding var mode: CameraView.CameraMode

    var body: some View {
        ZStack {
            Capsule()
                .fill(.white.opacity(0.12))
                .frame(height: 30)
            HStack(spacing: 2) {
                ForEach(CameraView.CameraMode.allCases, id: \.self) { item in
                    Button {
                        Haptics.select()
                        mode = item
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 10, weight: mode == item ? .bold : .medium))
                            .foregroundStyle(mode == item ? Theme.onAccent : .white.opacity(0.75))
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(mode == item ? Color.white : Color.clear))
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.rawValue)
                    .accessibilityIdentifier("camera-mode-\(item == .pro ? "pro" : "auto")")
                    .accessibilityAddTraits(mode == item ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct GalleryThumbnail: View {
    var shot: Shot?
    @ObservedObject var library: ShotLibrary

    var body: some View {
        Group {
            if let shot, let image = library.thumbnail(for: shot) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: 48, height: 48)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(.white.opacity(0.28), lineWidth: 0.8))
    }
}

private struct ShutterButton: View {
    var isBusy: Bool
    var action: () -> Void
    @State private var pressed = false

    var body: some View {
        Button {
            action()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(.white.opacity(0.9), lineWidth: 3)
                    .frame(width: 76, height: 76)
                Circle()
                    .fill(isBusy ? Color(hex: 0x8A8F98) : .white)
                    .frame(width: 62, height: 62)
                    .scaleEffect(pressed ? 0.86 : 1)
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
            }
            .frame(width: 88, height: 88)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if pressed == false {
                        withAnimation(.spring(response: 0.18, dampingFraction: 0.7)) { pressed = true }
                    }
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { pressed = false }
                }
        )
        .accessibilityLabel(isBusy ? "Processing a photo" : "Take photo")
        .disabled(isBusy)
    }
}

private struct ToastPill: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(.black.opacity(0.62)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
            .padding(.horizontal, Theme.Space.screen)
            .fixedSize(horizontal: false, vertical: true)
    }
}
