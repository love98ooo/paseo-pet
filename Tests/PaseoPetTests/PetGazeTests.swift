import Foundation
import XCTest
@testable import PaseoPet

final class PetGazeTests: XCTestCase {
    private let pet = CGRect(x: -500, y: 300, width: 112, height: 122)

    func testSemanticTargetPriorityAndNoTarget() {
        // Quid:iN uses the active quick-chat caret, then the reply caret, then the
        // computer-use cursor. With none of these, there is no pointer fallback.
        let quickChat = CGPoint(x: 10, y: 20)
        let reply = CGPoint(x: 30, y: 40)
        let cursor = CGPoint(x: 50, y: 60)
        var targets = PetGazeTargets(quickChatCaret: quickChat, replyCaret: reply, computerUseCursor: cursor)

        XCTAssertEqual(targets.activePoint, quickChat)
        targets.quickChatCaret = nil
        XCTAssertEqual(targets.activePoint, reply)
        targets.replyCaret = nil
        XCTAssertEqual(targets.activePoint, cursor)
        targets.computerUseCursor = nil
        XCTAssertNil(targets.activePoint)
        XCTAssertNil(PetGazeTargets.angleIndex(petFrame: pet, point: targets.activePoint, rows: 11))
    }

    func testCardinalDirectionsUseClockwiseIndicesInAppKitCoordinates() {
        XCTAssertEqual(angle(dx: 0, dy: 20), 0) // North
        XCTAssertEqual(angle(dx: 20, dy: 0), 4) // East
        XCTAssertEqual(angle(dx: 0, dy: -20), 8) // South
        XCTAssertEqual(angle(dx: -20, dy: 0), 12) // West
    }

    func testRoundsAcrossAllSixteenSectorBoundariesIncludingNorthWrap() {
        // FPUb:P3 rounds to the nearest 22.5°; the first boundary is 11.25°.
        for index in 0..<16 {
            let boundary = 11.25 + 22.5 * Double(index)
            let next = index == 15 ? 0 : index + 1
            XCTAssertEqual(angle(clockwiseDegrees: boundary - 0.01), index, "Below \(boundary)°")
            XCTAssertEqual(angle(clockwiseDegrees: boundary + 0.01), next, "Above \(boundary)°")
        }
        XCTAssertEqual(angle(clockwiseDegrees: 11.25), 1)
        XCTAssertEqual(angle(clockwiseDegrees: 348.75), 0)
    }

    func testDeadzoneIsRadialAndInclusiveWithNoDistanceCap() {
        XCTAssertNil(angle(dx: 0, dy: 0))
        XCTAssertNil(angle(dx: 0.5, dy: 0.5))
        XCTAssertNil(angle(dx: 1, dy: 0))
        XCTAssertEqual(angle(dx: 0.75, dy: 0.75), 2)
        XCTAssertEqual(angle(dx: 10_000, dy: 0), 4)
    }

    func testOnlyTheElevenRowSheetSupportsGaze() {
        for rows in [9, 10, 12] {
            XCTAssertNil(angle(dx: 20, dy: 0, rows: rows), "\(rows)-row sheet")
        }
        XCTAssertEqual(angle(dx: 20, dy: 0, rows: 11), 4)
    }

    private func angle(clockwiseDegrees: Double) -> Int? {
        let radians = clockwiseDegrees * .pi / 180
        return angle(dx: 100 * sin(radians), dy: 100 * cos(radians))
    }

    private func angle(dx: CGFloat, dy: CGFloat, rows: Int = 11) -> Int? {
        let point = CGPoint(x: pet.midX + dx, y: pet.midY + dy)
        return PetGazeTargets.angleIndex(petFrame: pet, point: point, rows: rows)
    }
}
