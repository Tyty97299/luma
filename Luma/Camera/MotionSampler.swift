import CoreMotion
import Foundation
import QuartzCore

/// One reading of how the phone was moving.
struct MotionSample {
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
final class MotionSampler {
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "luma.motion"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let lock = NSLock()
    private var samples: [MotionSample] = []
    private let capacity = 300
    private(set) var isRunning = false

    func start() {
        guard manager.isDeviceMotionAvailable, isRunning == false else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60.0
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
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        manager.stopDeviceMotionUpdates()
        isRunning = false
    }

    private func append(_ sample: MotionSample) {
        lock.lock()
        samples.append(sample)
        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
        lock.unlock()
    }

    /// The sample closest to a moment, or nil when motion is not available.
    func sample(at timestamp: TimeInterval) -> MotionSample? {
        lock.lock()
        defer { lock.unlock() }
        guard samples.isEmpty == false else { return nil }
        var best = samples[0]
        var bestDelta = abs(best.timestamp - timestamp)
        for sample in samples {
            let delta = abs(sample.timestamp - timestamp)
            if delta < bestDelta {
                best = sample
                bestDelta = delta
            }
        }
        return bestDelta < 0.25 ? best : nil
    }

    func latest() -> MotionSample? {
        lock.lock()
        defer { lock.unlock() }
        return samples.last
    }

    /// How far the phone rolled while a stack was shot, in degrees.
    func rollDrift(from start: TimeInterval, to end: TimeInterval) -> Double {
        guard let first = sample(at: start), let last = sample(at: end) else { return 0 }
        return abs(last.roll - first.roll) * 180 / .pi
    }

    static func now() -> TimeInterval { CACurrentMediaTime() }
}
