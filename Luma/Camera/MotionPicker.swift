import Foundation

/// Decides which frames of a gyro-assisted stack stay in the merge.
///
/// A frame is dropped when the phone turned faster than `dropLimit` degrees per
/// second while it was shot. The reference frame is never dropped, even when
/// the phone moved fast during it, because the merge needs a base frame.
enum MotionPicker {
    /// Frames at or above this angular speed are dropped, in degrees per second.
    static let dropLimit: Double = 12

    struct Selection<Frame> {
        /// Kept frames, in their original order.
        var frames: [Frame]
        /// Index of the reference frame inside `frames`.
        var referenceIndex: Int
        /// Original indices of the frames that were dropped.
        var droppedIndices: [Int]
    }

    static func select<Frame>(_ frames: [Frame],
                              referenceIndex: Int,
                              angularSpeed: (Frame) -> Double) -> Selection<Frame> {
        guard frames.isEmpty == false else {
            return Selection(frames: [], referenceIndex: 0, droppedIndices: [])
        }
        let reference = min(max(referenceIndex, 0), frames.count - 1)
        var kept: [Frame] = []
        var dropped: [Int] = []
        var newReference = 0
        for (index, frame) in frames.enumerated() {
            let isReference = index == reference
            let speed = angularSpeed(frame)
            let isFast = speed.isNaN == false && speed >= dropLimit
            if isReference || isFast == false {
                if isReference { newReference = kept.count }
                kept.append(frame)
            } else {
                dropped.append(index)
            }
        }
        return Selection(frames: kept, referenceIndex: newReference, droppedIndices: dropped)
    }
}
