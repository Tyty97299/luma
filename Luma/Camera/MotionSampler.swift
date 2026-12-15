import CoreMotion
import Foundation
import QuartzCore
import os

/// One reading of how the phone was moving.
struct MotionSample: Sendable {
    var timestamp: TimeInterval
    var rotationX: Double
    var rotationY: Double
    var rotationZ: Double
    var gravityX: Double
    var gravityY: Double
    var gravityZ: Double
    var roll: Double
    var pitch: Double
    var yaw: Double

    /// Degrees per second around all three axes.
    var angularSpeed: Double {
        let x = rotationX * 180 / .pi
        let y = rotationY * 180 / .pi
        let z = rotationZ * 180 / .pi
        return sqrt(x * x + y * y + z * z)
    }

    var isSteady: Bool { angularSpeed < 2.5 }
}

/// Records device motion at 60 Hz and keeps the last few seconds.
///
/// The capture layer asks for the sample nearest a frame's timestamp, so every
/// frame carries the motion it was shot with. That is what lets the engine
/// reject a blurred frame instead of averaging it into the stack.
final class MotionSampler: Sendable {
    private struct State {
        var manager: CMMotionManager?
        var samples: [MotionSample] = []
        var isRunning = false
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let capacity = 300

    func start() {
        let queue = OperationQueue()
        queue.name = "luma.motion"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        let manager: CMMotionManager? = state.withLockUnchecked { state in
            guard state.isRunning == false else { return nil }
            let manager = CMMotionManager()
            guard manager.isDeviceMotionAvailable else { return nil }
            manager.deviceMotionUpdateInterval = 1.0 / 60.0
            state.manager = manager
            state.isRunning = true
            return manager
        }
        guard let manager else { return }
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let sample = MotionSample(timestamp: motion.timestamp,
                                      rotationX: motion.rotationRate.x,
                                      rotationY: motion.rotationRate.y,
                                      rotationZ: motion.rotationRate.z,
                                      gravityX: motion.gravity.x,
                                      gravityY: motion.gravity.y,
                                      gravityZ: motion.gravity.z,
                                      roll: motion.attitude.roll,
                                      pitch: motion.attitude.pitch,
                                      yaw: motion.attitude.yaw)
            self.append(sample)
        }
    }

    func stop() {
        state.withLockUnchecked { state in
            guard state.isRunning else { return }
            state.manager?.stopDeviceMotionUpdates()
            state.manager = nil
            state.isRunning = false
        }
    }

    private func append(_ sample: MotionSample) {
        state.withLockUnchecked { state in
            state.samples.append(sample)
            if state.samples.count > capacity {
                state.samples.removeFirst(state.samples.count - capacity)
            }
        }
    }

    /// The sample closest to a moment, or nil when motion is not available.
    func sample(at timestamp: TimeInterval) -> MotionSample? {
        state.withLockUnchecked { state in
            guard state.samples.isEmpty == false else { return nil }
            var best = state.samples[0]
            var bestDelta = abs(best.timestamp - timestamp)
            for sample in state.samples {
                let delta = abs(sample.timestamp - timestamp)
                if delta < bestDelta {
                    best = sample
                    bestDelta = delta
                }
            }
            return bestDelta < 0.25 ? best : nil
        }
    }

    func latest() -> MotionSample? {
        state.withLockUnchecked { $0.samples.last }
    }

    /// How far the phone rolled while a stack was shot, in degrees.
    func rollDrift(from start: TimeInterval, to end: TimeInterval) -> Double {
        guard let first = sample(at: start), let last = sample(at: end) else { return 0 }
        return abs(last.roll - first.roll) * 180 / .pi
    }

    static func now() -> TimeInterval { CACurrentMediaTime() }
}
