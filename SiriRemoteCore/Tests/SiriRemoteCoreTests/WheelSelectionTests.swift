import XCTest
@testable import SiriRemoteCore

final class WheelSelectionTests: XCTestCase {
    /// Pad position for a point `radius` from the centre at `degrees` clockwise from the top.
    private func point(degrees: Double, radius: Double = 0.40) -> CGPoint {
        let angle = Double.pi / 2 - degrees * .pi / 180
        return CGPoint(x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle))
    }

    func testTouchDownAtANewAngleThenClickConfirmsThePreviousItem() {
        var selection = WheelSelection()
        selection.touch(at: point(degrees: 0), itemCount: 5)
        XCTAssertEqual(selection.highlighted, 0)

        selection.lift()
        // The confirm press lands off-centre, toward a different item, and does not circle.
        selection.touch(at: point(degrees: 140), itemCount: 5)
        XCTAssertEqual(selection.highlighted, 0, "touch-down must not replace the kept selection")
        XCTAssertEqual(selection.indexToCommit(), 0)
    }

    func testDeliberateCircleChangesTheItem() {
        var selection = WheelSelection()
        selection.touch(at: point(degrees: 0), itemCount: 5)
        selection.lift()

        selection.touch(at: point(degrees: 10), itemCount: 5)
        XCTAssertEqual(selection.highlighted, 0)
        selection.touch(at: point(degrees: 20), itemCount: 5)
        XCTAssertEqual(selection.highlighted, 0, "travel under 15 degrees must keep the previous item")
        selection.touch(at: point(degrees: 80), itemCount: 5)
        XCTAssertEqual(selection.highlighted, 1)
        XCTAssertEqual(selection.indexToCommit(), 1)
    }

    func testCentreDeadZoneDoesNotSelect() {
        var selection = WheelSelection()
        selection.touch(at: point(degrees: 0), itemCount: 5)
        selection.lift()
        selection.touch(at: point(degrees: 200, radius: 0.20), itemCount: 5)
        XCTAssertEqual(selection.highlighted, 0)
        XCTAssertEqual(selection.indexToCommit(), 0)
        XCTAssertNil(WheelSelection.sector(atOffset: CGPoint(x: 0.1, y: 0.1), itemCount: 5))
    }
}
