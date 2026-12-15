import Combine
import CoreMotion
import Foundation

/// The horizon line, from the phone's own gyro.
final class LevelModel: ObservableObject {
    @Published private(set) var roll: Double = 0
    @Published private(set) var pitch: Double = 0

    private let manager = CMMotionManager()

    init() {
        guard manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let gravity = motion.gravity
            // One formula for the guide, the capture and the engine.
            let angle = GeometryMath.rollDegrees(gravityX: gravity.x, gravityY: gravity.y)
            let tilt = atan2(gravity.z, sqrt(gravity.x * gravity.x + gravity.y * gravity.y)) * 180 / .pi
            self.roll = angle
            self.pitch = tilt
        }
    }

    deinit {
        manager.stopDeviceMotionUpdates()
    }
}
