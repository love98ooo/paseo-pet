import Foundation
import XCTest
@testable import PaseoPet

final class PetDragTests: XCTestCase {
    func testPureVerticalDragInBothDirectionsPreservesGrabOffset() {
        for dy: CGFloat in [-4, 4] {
            var drag = PetDragState()
            drag.begin(at: CGPoint(x: 22, y: 37), windowOrigin: CGPoint(x: 10, y: 20))
            XCTAssertNil(drag.move(to: CGPoint(x: 22, y: 37 + dy / 2)))
            XCTAssertEqual(drag.move(to: CGPoint(x: 22, y: 37 + dy)),
                           .init(origin: CGPoint(x: 10, y: 20 + dy), horizontalDelta: 0))
            // Once recognized, even a sub-threshold move still updates the requested origin.
            XCTAssertEqual(drag.move(to: CGPoint(x: 22, y: 38 + dy)),
                           .init(origin: CGPoint(x: 10, y: 21 + dy), horizontalDelta: 0))
        }
    }

    func testVerticalThresholdResetsBothDirectionAxes() {
        var drag = PetDragState()
        drag.begin(at: .zero, windowOrigin: .zero)
        XCTAssertEqual(drag.move(to: CGPoint(x: 3, y: 4))?.horizontalDelta, 0)
        XCTAssertEqual(drag.move(to: CGPoint(x: 4, y: 4))?.horizontalDelta, 0)
        XCTAssertEqual(drag.move(to: CGPoint(x: 7, y: 4))?.horizontalDelta, 4)
    }

    func testSteepDiagonalSetsDirectionAndVerticalMovementDoesNotReplaceIt() {
        var drag = PetDragState()
        drag.begin(at: .zero, windowOrigin: .zero)
        XCTAssertEqual(drag.move(to: CGPoint(x: 4, y: 40))?.horizontalDelta, 4)
        XCTAssertEqual(drag.move(to: CGPoint(x: 4, y: 44))?.horizontalDelta, 0)
        XCTAssertEqual(drag.move(to: CGPoint(x: 1, y: 44))?.horizontalDelta, 0)
        XCTAssertEqual(drag.move(to: CGPoint(x: 0, y: 44))?.horizontalDelta, -4)
    }

    func testReleaseCanCrossThresholdWithoutAnyDragEvent() {
        var drag = PetDragState()
        drag.begin(at: CGPoint(x: 10, y: 15), windowOrigin: CGPoint(x: 2, y: 3))
        XCTAssertEqual(drag.release(at: CGPoint(x: 13, y: 19)), .drag(CGPoint(x: 5, y: 7)))
        XCTAssertNil(drag.release(at: .zero))
    }

    func testReleaseUsesFinalPointAfterDraggingAndOnlyClicksBelowThreshold() {
        var drag = PetDragState()
        drag.begin(at: .zero, windowOrigin: .zero)
        XCTAssertNotNil(drag.move(to: CGPoint(x: 6, y: 0)))
        XCTAssertEqual(drag.release(at: CGPoint(x: 1, y: 2)), .drag(CGPoint(x: 1, y: 2)))
        drag.begin(at: .zero, windowOrigin: .zero)
        XCTAssertEqual(drag.release(at: CGPoint(x: 3, y: 3)), .click)
    }

    func testCancelClearsPendingAndActiveGesturesWithoutAClickOrMove() {
        for hasMoved in [false, true] {
            var drag = PetDragState()
            drag.begin(at: .zero, windowOrigin: .zero)
            if hasMoved { XCTAssertNotNil(drag.move(to: CGPoint(x: 4, y: 0))) }
            XCTAssertTrue(drag.cancel())
            XCTAssertFalse(drag.cancel())
            XCTAssertNil(drag.move(to: CGPoint(x: 10, y: 10)))
            XCTAssertNil(drag.release(at: CGPoint(x: 10, y: 10)))
        }
    }

    func testSelectsNearestDisplayByRequestedPetCenter() {
        let left = display(x: 0)
        let right = display(x: 1_000)
        var drag = PetDragState()
        drag.begin(at: CGPoint(x: 945, y: 60), windowOrigin: CGPoint(x: 940, y: 50))
        let pointer = CGPoint(x: 950, y: 60)
        let movement = drag.move(to: pointer)!
        let requested = CGRect(origin: movement.origin, size: CGSize(width: 112, height: 121))
        XCTAssertTrue(left.bounds.contains(pointer))
        XCTAssertEqual(PetDragGeometry.placement(for: requested, on: [left, right], isDragging: true)?.displayIndex, 1)

        let acrossGap = display(x: 1_200)
        XCTAssertEqual(PetDragGeometry.placement(for: requested, on: [left, acrossGap], isDragging: true)?.displayIndex, 0)
        XCTAssertEqual(PetDragGeometry.placement(for: requested.offsetBy(dx: 150, dy: 0), on: [left, acrossGap], isDragging: true)?.displayIndex, 1)
    }

    func testMultidisplayDragDoesNotClampUntilRelease() {
        let displays = [display(x: 0), display(x: 1_000)]
        for (x, index) in [(930, 0), (970, 1), (1_010, 1)] {
            let requested = CGRect(x: x, y: -20, width: 112, height: 121)
            XCTAssertEqual(PetDragGeometry.placement(for: requested, on: displays, isDragging: true),
                           .init(displayIndex: index, origin: requested.origin))
        }
        let requested = CGRect(x: 970, y: -20, width: 112, height: 121)
        let released = PetDragGeometry.placement(for: requested, on: displays, isDragging: false)
        XCTAssertEqual(released, .init(displayIndex: 1, origin: CGPoint(x: 1_010, y: 8)))
    }

    func testSingleDisplayKeepsWorkAreaTopAndSidesButExtendsThroughBottomInset() {
        let displays = [display(x: 0)]
        let requested = CGRect(x: 950, y: 730, width: 112, height: 121)
        XCTAssertEqual(PetDragGeometry.placement(for: requested, on: displays, isDragging: true)?.origin,
                       CGPoint(x: 878, y: 655))
        let bottomLeft = CGRect(x: -20, y: -20, width: 112, height: 121)
        XCTAssertEqual(PetDragGeometry.placement(for: bottomLeft, on: displays, isDragging: true)?.origin,
                       CGPoint(x: 10, y: 8))
    }

    private func display(x: CGFloat) -> PetDragGeometry.Display {
        .init(bounds: CGRect(x: x, y: 0, width: 1_000, height: 800),
              workArea: CGRect(x: x + 10, y: 48, width: 980, height: 728))
    }
}
