import AVFoundation
import SwiftUI
import UIKit

/// Lets SwiftUI gestures ask the preview layer which capture device point
/// sits under a touch in window coordinates.
final class CameraPreviewReference {
    weak var view: CameraPreviewView.PreviewUIView?

    @MainActor
    func devicePoint(fromWindowPoint point: CGPoint) -> CGPoint? {
        guard let view, let window = view.window else { return nil }
        let inView = view.convert(point, from: window)
        return view.previewLayer.captureDevicePointConverted(fromLayerPoint: inView)
    }
}

/// The live viewfinder. It takes no touches itself; the SwiftUI layer above it
/// owns tap to focus and pinch to zoom, so the glass controls stay reachable.
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    let reference: CameraPreviewReference

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        reference.view = view
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        reference.view = uiView
        uiView.updateRotation()
    }

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            // The preview spans the whole screen. If it took touches, it would
            // sit in front of every SwiftUI control and swallow the tap.
            isUserInteractionEnabled = false
            isAccessibilityElement = true
            accessibilityLabel = "Camera preview"
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            updateRotation()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateRotation()
        }

        /// The preview uses the same interface orientation and angle as the
        /// capture layer, so the viewfinder and the saved photo agree.
        func updateRotation() {
            guard let connection = previewLayer.connection else { return }
            let interface = window?.windowScene?.interfaceOrientation ?? .portrait
            let angle = CGFloat(CaptureOrientation(interfaceOrientation: interface).videoRotationAngle)
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }

    }
}

/// The horizon guide: a glass bar that tilts with the phone, a reading in
/// degrees, and a clear level state. It never touches the saved photo.
struct LevelIndicator: View {
    var angle: Double

    /// One rule decides when the frame is level: half a degree, the point
    /// where the eye stops seeing a tilt. The engine uses its own 0.2 degree
    /// floor for the decision to straighten; this is the guide, not the plan.
    private var level: Bool { abs(angle) < 0.5 }

    private var reading: String {
        level ? "Level" : String(format: "%.1f°", abs(angle))
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .frame(width: 176, height: 30)
                    .overlay(
                        Capsule()
                            .strokeBorder(.white.opacity(level ? 0.55 : 0.22), lineWidth: 0.8)
                    )
                HStack(spacing: 24) {
                    bar
                    bar
                }
                .rotationEffect(.degrees(angle))
                .animation(.spring(response: 0.22, dampingFraction: 0.85), value: angle)
                Rectangle()
                    .fill(.white.opacity(0.9))
                    .frame(width: 1.5, height: 12)
            }
            Text(reading)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(level ? Theme.accent : .white.opacity(0.85))
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .onChange(of: level) { _, nowLevel in
            if nowLevel { Haptics.level() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Horizon")
        .accessibilityValue(level ? "Level" : String(format: "%.1f degrees", abs(angle)))
    }

    private var bar: some View {
        Capsule()
            .fill(level ? Theme.accent : .white.opacity(0.85))
            .frame(width: 56, height: 2)
    }
}
