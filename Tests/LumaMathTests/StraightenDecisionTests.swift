import XCTest
@testable import LumaMath

final class StraightenDecisionTests: XCTestCase {
    func testEachReasonHasItsOwnDecisionAndNote() {
        let level = GeometryMath.straightenDecision(rollDegrees: 0.1, width: 4032, height: 3024)
        XCTAssertEqual(level, .alreadyLevel)
        XCTAssertNil(level.plan)
        XCTAssertEqual(level.note(rollDegrees: 0.1), "already level")

        let slight = GeometryMath.straightenDecision(rollDegrees: -1.2, width: 4032, height: 3024)
        guard case .rotate(let plan) = slight else { return XCTFail("expected a rotation") }
        XCTAssertEqual(plan.rotationDegrees, 1.2, accuracy: 1e-9)
        XCTAssertEqual(slight.note(rollDegrees: -1.2), "straightened 1.2°")

        let past = GeometryMath.straightenDecision(rollDegrees: 9, width: 4032, height: 3024)
        XCTAssertEqual(past, .pastRange)
        XCTAssertNil(past.plan)
        XCTAssertEqual(past.note(rollDegrees: 9), "past 8°, left as shot")

        let off = GeometryMath.straightenDecision(rollDegrees: 2, width: 4032, height: 3024, enabled: false)
        XCTAssertEqual(off, .off)
        XCTAssertNil(off.plan)
        XCTAssertEqual(off.note(rollDegrees: 2), "not straightened, switch off")
    }

    func testDecisionAndPlanAgreeAtTheEdges() {
        for roll in [0.0, 0.19, 0.2, 0.21, 4.0, 7.99, 8.0, 8.01, -0.2, -8.0, -8.01] {
            let plan = GeometryMath.straightenPlan(rollDegrees: roll, width: 4032, height: 3024)
            let decision = GeometryMath.straightenDecision(rollDegrees: roll, width: 4032, height: 3024)
            XCTAssertEqual(plan, decision.plan, "roll \(roll)")
            XCTAssertEqual(decision == .alreadyLevel || decision == .pastRange, plan == nil, "roll \(roll)")
        }
    }

    func testNonFiniteRollAndTinyFramesAreLeftAlone() {
        XCTAssertEqual(GeometryMath.straightenDecision(rollDegrees: .nan, width: 100, height: 100), .alreadyLevel)
        XCTAssertEqual(GeometryMath.straightenDecision(rollDegrees: .infinity, width: 100, height: 100), .alreadyLevel)
        XCTAssertEqual(GeometryMath.straightenDecision(rollDegrees: 2, width: 0, height: 100), .alreadyLevel)
    }
}
