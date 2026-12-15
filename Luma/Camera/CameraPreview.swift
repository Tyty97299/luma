import AVFoundation
import SwiftUI
import UIKit

/// The live viewfinder, with tap to focus and pinch to zoom.
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    /// Gives the device point (0...1) and the point in the view's own space.
    let onFocus: (CGPoint, CGPoint) -> Void
    let onZoom: (CGFloat) -> Void
    /// The zoom at the start of a pinch, so the gesture is relative.
    var zoomBase: () -> CGFloat

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onFocus = onFocus
        view.onZoom = onZoom
        view.zoomBase = zoomBase
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        uiView.onFocus = onFocus
        uiView.onZoom = onZoom
        uiView.zoomBase = zoomBase
    }

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        var onFocus: ((CGPoint, CGPoint) -> Void)?
        var onZoom: ((CGFloat) -> Void)?
        var zoomBase: (() -> CGFloat)?
        private var startZoom: CGFloat = 1

        override init(frame: CGRect) {
            super.init(frame: frame)
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            addGestureRecognizer(tap)
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            addGestureRecognizer(pinch)
            isAccessibilityElement = true
            accessibilityLabel = "Camera preview"
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: self)
            let normalized = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
            onFocus?(normalized, point)
        }

        @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                startZoom = zoomBase?() ?? 1
            case .changed:
                onZoom?(min(max(startZoom * gesture.scale, 1), 12))
            default:
                break
            }
        }
    }
}

/// A thin "the phone is level" line, driven by Core Motion.
struct LevelIndicator: View {
    var angle: Double
    var isLevel: Bool

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.white.opacity(isLevel ? 0.9 : 0.45))
                .frame(width: 120, height: 1)
            if isLevel {
                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: 120, height: 2)
            }
        }
        .rotationEffect(.degrees(angle))
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: angle)
        .accessibilityHidden(true)
    }
}
