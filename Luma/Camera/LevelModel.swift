import Combine
import CoreMotion
import Foundation
import UIKit
import os

/// The horizon line, from the phone's own gyro.
@MainActor
final class LevelModel: ObservableObject {
    @Published private(set) var roll: Double = 0
    @Published private(set) var pitch: Double = 0

    private struct State {
        var manager: CMMotionManager?
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    init() {
        let manager = CMMotionManager()
        guard manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        state.withLockUnchecked { $0.manager = manager }
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            let gx = motion.gravity.x
            let gy = motion.gravity.y
            let gz = motion.gravity.z
            Task { @MainActor [weak self] in
                self?.ingest(gx: gx, gy: gy, gz: gz)
            }
        }
    }

    private func ingest(gx: Double, gy: Double, gz: Double) {
        // The guide, the capture and the engine use the same formula and the
        // same interface orientation, so landscape shows the real tilt.
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let orientation = CaptureOrientation(interfaceOrientation: scene?.interfaceOrientation ?? .portrait)
        let rawRoll = GeometryMath.rollDegrees(gravityX: gx, gravityY: gy)
        roll = orientation.residualRollDegrees(rawRollDegrees: rawRoll)
        pitch = atan2(gz, sqrt(gx * gx + gy * gy)) * 180 / .pi
    }

    deinit {
        state.withLockUnchecked { state in
            state.manager?.stopDeviceMotionUpdates()
            state.manager = nil
        }
    }
}
