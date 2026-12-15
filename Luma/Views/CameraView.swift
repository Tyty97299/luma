import AVFoundation
import SwiftUI

/// The viewfinder. Glass chrome floats over the image and fades when idle.
struct CameraView: View {
    @ObservedObject var settings: LumaSettings
    @ObservedObject var permissions: PermissionStore
    @ObservedObject var camera: CameraController
    @ObservedObject var library: ShotLibrary

    @StateObject private var level = LevelModel()

    @State private var mode: CameraMode = .photo
    @State private var zoom: CGFloat = 1
    @State private var showSettings = false
    @State private var showGallery = false
    @State private var chromeVisible = true
    @State private var interactionTick = 0
    @State private var focusRing: CGPoint?
    @State private var isDeveloping = false
    @State private var progress: Double = 0
    @State private var stage = ""
    @State private var toast: String?
    @State private var countdown: Int?
    @State private var isCapturing = false

    enum CameraMode: String, CaseIterable {
        case photo = "Photo"
        case pro = "Pro"
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()

                if permissions.cameraAllowed {
                    CameraPreviewView(session: camera.session,
                                      onFocus: { devicePoint, viewPoint in
                                          focusGesture(devicePoint: devicePoint, viewPoint: viewPoint)
                                      },
                                      onZoom: { factor in
                                          zoom = factor
                                          camera.setZoom(Double(factor))
                                      },
                                      zoomBase: { CGFloat(camera.currentZoom()) })
                        .ignoresSafeArea()
                } else {
                    emptyCameraState
                }

                if settings.grid {
                    GridOverlay()
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .opacity(chromeVisible ? 1 : 0)
                }

                if settings.level, permissions.cameraAllowed {
                    LevelIndicator(angle: level.roll, isLevel: abs(level.roll) < 1.5)
                        .position(x: proxy.size.width / 2, y: proxy.size.height * 0.5)
                        .opacity(chromeVisible ? 0.9 : 0)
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

                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    bottomBar
                }
                .padding(.horizontal, Theme.Space.screen)
                .padding(.top, Theme.Space.tight)
                .padding(.bottom, Theme.Space.small)
                .opacity(chromeVisible ? 1 : 0.14)

                if let toast {
                    VStack {
                        Spacer()
                        ToastPill(text: toast)
                            .padding(.bottom, 150)
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                registerInteraction()
            }
        }
        .task {
            registerInteraction()
        }
        .task(id: interactionTick) {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard isDeveloping == false, countdown == nil else { return }
            withAnimation(.easeInOut(duration: 0.45)) { chromeVisible = false }
        }
        .onChange(of: camera.isCapturing) { _, value in isCapturing = value }
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: settings,
                         permissions: permissions,
                         camera: camera,
                         library: library)
        }
        .sheet(isPresented: $showGallery) {
            GalleryView(library: library, settings: settings, camera: camera)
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
                }
                .buttonStyle(.plain)
                .glassSurface(cornerRadius: 22, overDark: true)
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
                }
                .buttonStyle(.plain)
                .glassSurface(cornerRadius: 22, overDark: true)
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
                    registerInteraction()
                    showSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .glassSurface(cornerRadius: 22, overDark: true)
                .accessibilityLabel("Settings")
            }

            HStack(spacing: Theme.Space.tight) {
                if camera.lenses.count > 1 {
                    LensRail(lenses: camera.lenses,
                             selected: camera.selectedLensID,
                             zoom: zoom) { lens in
                        registerInteraction()
                        Haptics.select()
                        Task {
                            await camera.selectLens(lens)
                            zoom = 1
                        }
                    }
                }

                Spacer()

                if let planLabel = planBadge {
                    Text(planLabel)
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.accent.opacity(0.85)))
                        .accessibilityLabel("Capture plan: \(planLabel)")
                }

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
                }
                .buttonStyle(.plain)
                .glassSurface(cornerRadius: 16, overDark: true)
                .accessibilityLabel(settings.timerSeconds > 0 ? "Timer \(settings.timerSeconds) seconds" : "Timer off")
            }
        }
    }

    private var planBadge: String? {
        guard camera.capabilities.supportsHDRBracket else { return nil }
        if camera.capabilities.supportsNightStack, settings.nightStack, camera.liveISO > 640 {
            return "NIGHT 5"
        }
        if settings.hdrStack, isHighContrastScene() {
            return "HDR 3"
        }
        return nil
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: Theme.Space.small) {
            if mode == .pro {
                ProControlsView(settings: settings, camera: camera)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(alignment: .center) {
                Button {
                    registerInteraction()
                    showGallery = true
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
                    ModeSwitch(mode: $mode) { registerInteraction() }
                    Text(mode == .pro ? "MANUAL" : "AUTO")
                        .font(.system(size: 8, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.horizontal, Theme.Space.tight)
            .padding(.vertical, Theme.Space.small)
            .glassSurface(cornerRadius: 34, overDark: true)
        }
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
            Button("Open Settings") {
                Haptics.tap()
                permissions.openSettings()
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .padding(.top, Theme.Space.tight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0x0A0C10))
    }

    // MARK: - Actions

    private func registerInteraction() {
        if chromeVisible == false {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { chromeVisible = true }
        }
        interactionTick += 1
    }

    private func cycleFlash() {
        registerInteraction()
        Haptics.select()
        switch camera.flashSetting {
        case .off: camera.flashSetting = .on
        case .on: camera.flashSetting = .auto
        case .auto: camera.flashSetting = .off
        }
    }

    private func cycleFormat() {
        registerInteraction()
        Haptics.select()
        let all = OutputFormat.allCases
        guard let index = all.firstIndex(of: settings.outputFormat) else { return }
        settings.outputFormat = all[(index + 1) % all.count]
        if settings.outputFormat != .heif, camera.capabilities.hasRaw == false {
            toast = "This iPhone does not offer Bayer RAW. Luma will save its processed HEIF."
        }
    }

    private func cycleTimer() {
        registerInteraction()
        Haptics.select()
        switch settings.timerSeconds {
        case 0: settings.timerSeconds = 3
        case 3: settings.timerSeconds = 10
        default: settings.timerSeconds = 0
        }
    }

    private func focusGesture(devicePoint: CGPoint, viewPoint: CGPoint) {
        registerInteraction()
        Haptics.tap()
        camera.focus(at: devicePoint)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            focusRing = viewPoint
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation(.easeOut(duration: 0.3)) { focusRing = nil }
        }
    }

    private func isHighContrastScene() -> Bool {
        let bins = camera.histogram
        guard bins.count >= 8 else { return false }
        let highlights = bins.suffix(3).reduce(0, +) / 3
        let shadows = bins.prefix(3).reduce(0, +) / 3
        return highlights > 0.10 || shadows > 0.34
    }

    private func chosenPlan() -> CapturePlan {
        if settings.nightStack, camera.capabilities.supportsNightStack, camera.liveISO > 640 {
            return .night
        }
        if settings.hdrStack, camera.capabilities.supportsHDRBracket, isHighContrastScene() {
            return .hdr
        }
        return .single
    }

    private func takePhoto() {
        guard isCapturing == false, isDeveloping == false else { return }
        guard permissions.cameraAllowed else {
            toast = "Allow Camera access first."
            permissions.openSettings()
            return
        }
        registerInteraction()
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
        let plan = chosenPlan()
        stage = "Capturing"
        do {
            let bundle = try await camera.capture(plan: plan, useRaw: true) { text in
                stage = text
            }
            withAnimation(.easeInOut(duration: 0.2)) { isDeveloping = true }
            progress = 0.02

            let reference = bundle.frames[min(max(bundle.referenceIndex, 0), bundle.frames.count - 1)]
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("luma-final-\(UUID().uuidString).heic")
            let request = LumaEngine.Request(bundle: bundle,
                                            look: settings.look,
                                            denoise: settings.effectiveDenoise(iso: reference.iso),
                                            hdrEnabled: settings.hdrStack,
                                            nightEnabled: settings.nightStack,
                                            manualKelvin: camera.useManualWhiteBalance ? camera.manualKelvin : nil,
                                            outputURL: output)
            let developed = try await Task.detached(priority: .userInitiated) {
                try LumaEngine.shared.develop(request) { value, text in
                    DispatchQueue.main.async {
                        progress = value
                        stage = text
                    }
                }
            }.value

            let wantsRaw = settings.outputFormat != .heif && camera.capabilities.hasRaw
            let shot = try await library.save(developed: developed,
                                              heifURL: output,
                                              rawURL: wantsRaw ? reference.url : nil,
                                              bundle: bundle,
                                              look: settings.look,
                                              denoise: settings.effectiveDenoise(iso: reference.iso),
                                              format: wantsRaw ? settings.outputFormat : .heif,
                                              keepRaw: settings.keepRawForReDevelop)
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
        }
        .buttonStyle(.plain)
        .glassSurface(cornerRadius: 22, overDark: true)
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
                        .contentShape(Capsule())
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
    var onTap: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(CameraView.CameraMode.allCases, id: \.self) { item in
                Button {
                    onTap()
                    Haptics.select()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { mode = item }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 10, weight: mode == item ? .bold : .medium))
                        .foregroundStyle(mode == item ? Theme.onAccent : .white.opacity(0.75))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(mode == item ? Color.white : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(mode == item ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(Capsule().fill(.white.opacity(0.12)))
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
