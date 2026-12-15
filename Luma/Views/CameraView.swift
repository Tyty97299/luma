import AVFoundation
import SwiftUI

/// The viewfinder. Glass chrome floats over the image and stays readable at all times.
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
    @State private var countdown: Int?
    @State private var isCapturing = false
    @State private var lastShot: Shot?

    enum CameraMode: String, CaseIterable {
        case photo = "Photo"
        case pro = "Pro"
    }

    private enum CameraSheet: String, Identifiable {
        case settings
        case gallery
        var id: String { rawValue }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()

                if permissions.cameraAllowed {
                    CameraPreviewView(session: camera.session, reference: previewReference)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)

                    // Focus and zoom layer. It sits under the chrome, so buttons
                    // always win a tap and the rest of the screen focuses or zooms.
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
                                    let next = min(max(base * value.magnification, 1), 12)
                                    zoom = next
                                    camera.setZoom(Double(next))
                                }
                                .onEnded { _ in pinchStartZoom = nil }
                        )
                        .accessibilityHidden(true)
                } else {
                    emptyCameraState
                }

                if let image = camera.overlayImage, overlay != .off {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .ignoresSafeArea()
                        .blendMode(.screen)
                        .opacity(0.9)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                if settings.grid, permissions.cameraAllowed {
                    GridOverlay()
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                if settings.level, permissions.cameraAllowed {
                    LevelIndicator(angle: level.roll)
                        .position(x: proxy.size.width / 2, y: proxy.size.height * 0.5)
                        .opacity(0.9)
                        .allowsHitTesting(false)
                }

                if let focusRing {
                    FocusRing()
                        .position(focusRing)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.7)))
                }

                if let countdown {
                    Text("\(countdown)")
                        .font(.system(size: 96, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 12)
                        .transition(.scale(scale: 1.4).combined(with: .opacity))
                        .allowsHitTesting(false)
                }

                if isDeveloping {
                    developingOverlay
                        .transition(.opacity)
                }

                // With no camera access, the screen is one empty state:
                // symbol, sentence and one button. The camera chrome stays out of it.
                if permissions.cameraAllowed {
                    VStack(spacing: 0) {
                        topBar
                        Spacer(minLength: 0)
                        bottomBar
                    }
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.top, Theme.Space.tight)
                    .padding(.bottom, Theme.Space.small)
                }

                if let toast {
                    VStack {
                        Spacer()
                        ToastPill(text: toast)
                            .padding(.bottom, 190)
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
                }
            }
        }
        .onChange(of: camera.isCapturing) { _, value in isCapturing = value }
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
    }

    // MARK: - Top bar

    private var topBar: some View {
        VStack(spacing: Theme.Space.tight) {
            HStack(spacing: Theme.Space.tight) {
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
                .disabled(camera.capabilities.hasFlash == false)
                .opacity(camera.capabilities.hasFlash ? 1 : 0.4)
                .accessibilityLabel("Flash, \(camera.flashSetting.title)")

                Button {
                    cycleFormat()
                } label: {
                    Text(settings.outputFormat.shortTitle)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(settings.outputFormat == .heif ? .white : Theme.accent)
                        .frame(height: 44)
                        .padding(.horizontal, 12)
                        .glassSurface(cornerRadius: 22, overDark: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("File format, \(settings.outputFormat.title)")

                if camera.capabilities.hasTorch {
                    TorchButton(camera: camera)
                }

                Spacer()

                if settings.showHistogram, camera.histogram.isEmpty == false {
                    LiveHistogram(bins: camera.histogram, tint: .white)
                        .frame(width: 64, height: 26)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .glassSurface(cornerRadius: 14, overDark: true)
                        .accessibilityLabel("Live histogram")
                }

                Button {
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

            HStack(spacing: Theme.Space.tight) {
                if camera.lenses.count > 1 {
                    LensRail(lenses: camera.lenses,
                             selected: camera.selectedLensID,
                             zoom: zoom) { lens in
                        Haptics.select()
                        Task {
                            await camera.selectLens(lens)
                            zoom = 1
                        }
                    }
                }

                Spacer()

                Button {
                    Haptics.select()
                    let all = CinemaOverlay.allCases
                    let index = all.firstIndex(of: overlay) ?? 0
                    overlay = all[(index + 1) % all.count]
                    camera.setOverlay(overlay)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: overlay.symbol)
                            .font(.system(size: 12, weight: .semibold))
                        if overlay != .off {
                            Text(overlay.shortTitle)
                                .font(.system(size: 10, weight: .bold))
                        }
                    }
                    .foregroundStyle(overlay == .off ? .white : Theme.accent)
                    .frame(height: 32)
                    .padding(.horizontal, 10)
                    .glassSurface(cornerRadius: 16, overDark: true)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cinema overlay, \(overlay.title)")

                Button {
                    cycleTimer()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                            .font(.system(size: 12, weight: .semibold))
                        if settings.timerSeconds > 0 {
                            Text("\(settings.timerSeconds)s")
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                        }
                    }
                    .foregroundStyle(settings.timerSeconds > 0 ? Theme.accent : .white)
                    .frame(height: 32)
                    .padding(.horizontal, 10)
                    .glassSurface(cornerRadius: 16, overDark: true)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(settings.timerSeconds > 0 ? "Timer \(settings.timerSeconds) seconds" : "Timer off")
            }
        }
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: Theme.Space.small) {
            if mode == .pro {
                ProControlsView(settings: settings, camera: camera)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            ModeRail(selection: $captureMode, budget: camera.budget)

            preflightStrip

            HStack(alignment: .center) {
                Button {
                    activeSheet = .gallery
                } label: {
                    GalleryThumbnail(shot: library.shots.first, library: library)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Gallery, \(library.shots.count) photos")

                Spacer()

                ShutterButton(isBusy: isCapturing || isDeveloping) {
                    takePhoto()
                }

                Spacer()

                VStack(spacing: 6) {
                    ModeSwitch(mode: $mode)
                    Text(mode == .pro ? "MANUAL" : "AUTO")
                        .font(.system(size: 8, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.horizontal, Theme.Space.tight)
            .padding(.vertical, Theme.Space.small)
            .glassSurface(cornerRadius: 32, overDark: true)
        }
    }

    /// The cost of the selected mode, stated before it starts.
    private var preflightStrip: some View {
        let base = camera.liveShutter > 0 ? camera.liveShutter : 1.0 / 60.0
        let frames = camera.budget.frameCount(for: captureMode)
        let text: String
        if captureMode == .photo {
            text = "1 frame · \(Format.shutter(base)) · Luma engine"
        } else {
            let shutter = captureMode.longestExposure > 0 ? captureMode.longestExposure : base
            text = "\(frames) frames · \(Format.shutter(shutter)) each · \(captureMode.durationText(baseSeconds: base, frames: frames))"
        }
        return VStack(spacing: 2) {
            Text(text)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
            if let reason = camera.budget.reason {
                Text(reason)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.warning)
                    .multilineTextAlignment(.center)
            } else if captureMode.needsTripod {
                Text("A tripod or a steady rest gives the best result.")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.35)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 0.6))
        .accessibilityElement(children: .combine)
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
    }

    private func cycleFormat() {
        Haptics.select()
        let all = OutputFormat.allCases
        guard let index = all.firstIndex(of: settings.outputFormat) else { return }
        settings.outputFormat = all[(index + 1) % all.count]
        if settings.outputFormat != .heif, camera.capabilities.hasRaw == false {
            toast = "This iPhone does not offer Bayer RAW. Luma will save its processed HEIF."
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
        guard isCapturing == false, isDeveloping == false else { return }
        guard permissions.cameraAllowed else {
            toast = "Allow Camera access first."
            permissions.openSettings()
            return
        }
        Task { await runCapture() }
    }

    @MainActor
    private func runCapture() async {
        isCapturing = true
        defer { isCapturing = false }

        if settings.timerSeconds > 0 {
            for remaining in stride(from: settings.timerSeconds, through: 1, by: -1) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { countdown = remaining }
                Haptics.tap()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            countdown = nil
        }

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
            lastShot = shot
            isDeveloping = false
            Haptics.success()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                toast = "\(shot.pixelText) · \(shot.megapixelText) · \(shot.developMilliseconds) ms"
            }
            hideToastLater()
        } catch {
            isDeveloping = false
            Haptics.error()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                toast = error.localizedDescription
            }
            hideToastLater()
        }
    }

    private func hideToastLater() {
        Task {
            try? await Task.sleep(nanoseconds: 3_400_000_000)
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
                ForEach(CaptureMode.allCases) { mode in
                    let active = mode == selection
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
                                Text("\(budget.frameCount(for: mode))")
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
                    .accessibilityLabel("\(mode.title), \(mode.frameCount) frames")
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
    @State private var isOn = false

    var body: some View {
        Button {
            Haptics.tap()
            isOn.toggle()
            camera.setTorch(isOn)
        } label: {
            Image(systemName: isOn ? "flashlight.on.fill" : "flashlight.off.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isOn ? Theme.accent : .white)
                .frame(width: 44, height: 44)
                .glassSurface(cornerRadius: 22, overDark: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Torch on" : "Torch off")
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
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { mode = item }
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
                    .accessibilityAddTraits(mode == item ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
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
            .background(Capsule().fill(.black.opacity(0.55)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
            .padding(.horizontal, Theme.Space.screen)
    }
}
