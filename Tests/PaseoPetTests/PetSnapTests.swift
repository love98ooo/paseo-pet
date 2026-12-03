import Foundation
import XCTest
@testable import PaseoPet

final class PetSnapTests: XCTestCase {
    func testReleaseChoosesSixRegionsAndUsesWorkAreaMargins() {
        let display = PetDragGeometry.Display(bounds: CGRect(x: -1000, y: 0, width: 1000, height: 800),
            workArea: CGRect(x: -920, y: 40, width: 920, height: 736))
        let size = CGSize(width: 112, height: 121)
        for (pointerX, expectedX): (CGFloat, CGFloat) in [(-900, -904), (-500, -556), (-10, -128)] {
            XCTAssertEqual(PetSnapMotion.target(pointer: CGPoint(x: pointerX, y: 700), petSize: size, display: display),
                           CGPoint(x: expectedX, y: 639))
            XCTAssertEqual(PetSnapMotion.target(pointer: CGPoint(x: pointerX, y: 100), petSize: size, display: display),
                           CGPoint(x: expectedX, y: 56))
        }
        // Center snaps use the full display center even with a side Dock.
        let middle = PetSnapMotion.target(pointer: CGPoint(x: -500, y: display.workArea.midY), petSize: size, display: display)
        XCTAssertEqual(middle, CGPoint(x: -556, y: 56))
    }

    func testSourceSpringIntegratesVelocityBeforePositionAndCapsLongFrames() {
        var motion = PetSnapMotion(origin: .zero, target: CGPoint(x: 100, y: -50))
        let first = motion.step(milliseconds: 16)
        XCTAssertEqual(motion.velocity.x, 352, accuracy: 0.000001)
        XCTAssertEqual(motion.velocity.y, -176, accuracy: 0.000001)
        XCTAssertEqual(first.x, 5.632, accuracy: 0.000001)
        XCTAssertEqual(first.y, -2.816, accuracy: 0.000001)
        var longFrame = PetSnapMotion(origin: .zero, target: CGPoint(x: 100, y: 0))
        XCTAssertEqual(longFrame.step(milliseconds: 500).x, 22.528, accuracy: 0.000001)
        XCTAssertFalse(longFrame.isFinished)
        XCTAssertEqual(longFrame.step(milliseconds: 500), CGPoint(x: 100, y: 0))
        XCTAssertTrue(longFrame.isFinished)
    }

    func testSpringSettlesAtExactTargetAndDoesNotMoveAfterward() {
        let target = CGPoint(x: 16, y: 639)
        var motion = PetSnapMotion(origin: CGPoint(x: 450, y: 100), target: target)
        for _ in 0..<60 { _ = motion.step(milliseconds: 1000.0 / 60) }
        XCTAssertTrue(motion.isFinished)
        XCTAssertEqual(motion.origin, target)
        XCTAssertEqual(motion.step(milliseconds: 16), target)
    }
}
