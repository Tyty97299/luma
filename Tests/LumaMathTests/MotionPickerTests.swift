import XCTest
@testable import LumaMath

/// The gyro-assisted frame picker on invented rotation rates.
///
/// Each score is the magnitude of the phone's rotation rate in degrees per
/// second while that frame was shot. Frames at or above 12 deg/s are dropped,
/// except the reference frame, which is never dropped.
final class MotionPickerTests: XCTestCase {
    private struct Frame: Equatable {
        var id: Int
        var rotationRate: Double
    }

    private func frames(_ rates: [Double]) -> [Frame] {
        rates.enumerated().map { Frame(id: $0.offset, rotationRate: $0.element) }
    }

    private func pick(_ rates: [Double], reference: Int) -> MotionPicker.Selection<Frame> {
        let input = frames(rates)
        return MotionPicker.select(input, referenceIndex: reference, angularSpeed: { $0.rotationRate })
    }

    func testDropsFastFramesAndKeepsReference() {
        // Invented rotation rates in deg/s: one at 13 and one at 12.5 are over
        // the 12 deg/s limit; 1.5, 0.4 and 11.99 are under it.
        let result = pick([1.5, 13.0, 0.4, 12.5, 11.99], reference: 0)
        XCTAssertEqual(result.droppedIndices, [1, 3])
        XCTAssertEqual(result.frames.map(\.id), [0, 2, 4])
        XCTAssertEqual(result.frames.map(\.rotationRate), [1.5, 0.4, 11.99])
        XCTAssertEqual(result.referenceIndex, 0)
        XCTAssertEqual(result.frames[result.referenceIndex].id, 0)
    }

    func testFastReferenceIsNeverDropped() {
        // The reference frame is moving at 15 deg/s, above the drop limit. It
        // must stay, while the 13.2 deg/s non-reference frame is dropped.
        let result = pick([2.0, 15.0, 0.5, 13.2], reference: 1)
        XCTAssertEqual(result.droppedIndices, [3])
        XCTAssertEqual(result.frames.map(\.id), [0, 1, 2])
        XCTAssertEqual(result.referenceIndex, 1)
        XCTAssertEqual(result.frames[result.referenceIndex].id, 1)
    }

    func testDropLimitBoundary() {
        // The rule is "at or above 12 deg/s": 11.999 stays, 12.0 is dropped,
        // and 13 is dropped.
        let result = pick([11.999, 12.0, 13.0], reference: 0)
        XCTAssertEqual(MotionPicker.dropLimit, 12)
        XCTAssertEqual(result.droppedIndices, [1, 2])
        XCTAssertEqual(result.frames.map(\.id), [0])
        XCTAssertEqual(result.referenceIndex, 0)
    }

    func testReferenceIndexTracksRemovedEarlierFrames() {
        // Reference is original index 3. Dropping original index 1 moves it to
        // the second remaining frame, index 1.
        let result = pick([5.0, 16.0, 2.0, 0.3, 3.0], reference: 3)
        XCTAssertEqual(result.droppedIndices, [1])
        XCTAssertEqual(result.frames.map(\.id), [0, 2, 3, 4])
        XCTAssertEqual(result.referenceIndex, 2)
        XCTAssertEqual(result.frames[result.referenceIndex].id, 3)
    }

    func testReferenceClampedAndStays() {
        // An out-of-range reference is clamped to the last frame, which is
        // never dropped even though its rate is high.
        let clampedHigh = pick([18.0, 0.1], reference: 99)
        XCTAssertEqual(clampedHigh.droppedIndices, [0])
        XCTAssertEqual(clampedHigh.frames.map(\.id), [1])
        XCTAssertEqual(clampedHigh.referenceIndex, 0)
        let negative = pick([18.0, 13.0], reference: -5)
        XCTAssertEqual(negative.droppedIndices, [1])
        XCTAssertEqual(negative.frames.map(\.id), [0])
        XCTAssertEqual(negative.referenceIndex, 0)
    }

    func testOnlyReferenceSurvives() {
        // Every other frame is above the limit; the reference stays alone.
        let result = pick([13.0, 1.0, 14.0, 20.0], reference: 1)
        XCTAssertEqual(result.droppedIndices, [0, 2, 3])
        XCTAssertEqual(result.frames.map(\.id), [1])
        XCTAssertEqual(result.referenceIndex, 0)
        XCTAssertEqual(result.frames[result.referenceIndex].id, 1)
    }

    func testAllSlowFramesAreKept() {
        let result = pick([0.0, 1.2, 2.5, 9.9, 11.9], reference: 2)
        XCTAssertTrue(result.droppedIndices.isEmpty)
        XCTAssertEqual(result.frames.map(\.id), [0, 1, 2, 3, 4])
        XCTAssertEqual(result.referenceIndex, 2)
    }

    func testSingleFrameAndEmpty() {
        let single = pick([14.0], reference: 0)
        XCTAssertTrue(single.droppedIndices.isEmpty)
        XCTAssertEqual(single.frames.map(\.id), [0])
        XCTAssertEqual(single.referenceIndex, 0)
        let empty = MotionPicker.select([Frame](), referenceIndex: 0, angularSpeed: { $0.rotationRate })
        XCTAssertTrue(empty.frames.isEmpty)
        XCTAssertTrue(empty.droppedIndices.isEmpty)
        XCTAssertEqual(empty.referenceIndex, 0)
    }

    func testInvalidRates() {
        // NaN means the gyro reading was missing or invalid, so it is kept.
        // A non-finite infinite rate cannot be steady, so it is dropped unless
        // it is the reference frame.
        let result = pick([Double.nan, .infinity, 1.0], reference: 2)
        XCTAssertEqual(result.droppedIndices, [1])
        XCTAssertEqual(result.frames.map(\.id), [0, 2])
        XCTAssertEqual(result.referenceIndex, 1)
        XCTAssertEqual(result.frames[result.referenceIndex].id, 2)
        let referenceInfinite = pick([.infinity, 1.0], reference: 0)
        XCTAssertEqual(referenceInfinite.droppedIndices, [Int]())
        XCTAssertEqual(referenceInfinite.frames.map(\.id), [0, 1])
    }

    func testInputOrderAndIdentifiersArePreserved() {
        let input = frames([3.0, 13.5, 0.0, 12.1, 4.0, 5.0])
        let result = MotionPicker.select(input, referenceIndex: 4, angularSpeed: { $0.rotationRate })
        XCTAssertEqual(result.droppedIndices, [1, 3])
        XCTAssertEqual(result.frames, [input[0], input[2], input[4], input[5]])
        XCTAssertEqual(result.referenceIndex, 2)
        XCTAssertEqual(result.frames[result.referenceIndex].id, 4)
    }
}
