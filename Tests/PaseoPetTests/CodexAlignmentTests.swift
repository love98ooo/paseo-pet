import AppKit
import XCTest
@testable import PaseoPet

final class CodexAlignmentTests: XCTestCase {
    func testMessagesStayReachableAndUpdatesKeepOrder() {
        var stack = PetMessageStack()
        for index in 0..<8 {
            stack.setBubble(PetBubble(title: "Task \(index)", indicator: .working), threadId: "\(index)")
        }
        stack.setBubble(PetBubble(title: "Needs approval", indicator: .waiting), threadId: "6")
        XCTAssertEqual(stack.visibleMessages().count, 8)
        XCTAssertEqual(stack.visibleMessages().first?.threadId, "6")
        stack.setBubble(PetBubble(title: "Resumed", indicator: .working), threadId: "6")
        XCTAssertEqual(stack.visibleMessages().map(\.threadId), (0..<8).map(String.init))
    }

    func testHiddenStackSurvivesNewActivity() async {
        await MainActor.run {
            let panel = PetMessagePanelView(petSize: CGSize(width: 112, height: 121))
            panel.setBubble(PetBubble(title: "A", indicator: .working), threadId: "a")
            panel.advanceStackModeFromInteractionButton()
            panel.setBubble(PetBubble(title: "B", indicator: .waiting), threadId: "b")
            XCTAssertEqual(panel.mode, .collapsed)
            XCTAssertFalse(panel.showsMessageCards)
            XCTAssertEqual(panel.activeMessageCount, 2)
            panel.advanceStackModeFromInteractionButton()
            panel.expandStack()
            XCTAssertEqual(panel.mode, .expanded)
            panel.advanceStackModeFromInteractionButton()
            XCTAssertEqual(panel.mode, .stacked)
            XCTAssertEqual(panel.contentHeight, 64)
        }
    }

    func testSourceStackTransforms() {
        let front = CGRect(x: 0, y: 0, width: 330, height: 56)
        let second = CodexPetStyle.backplate(front: front, depth: 1)
        let third = CodexPetStyle.backplate(front: front, depth: 2)
        XCTAssertEqual(second.width, 310.2, accuracy: 0.001)
        XCTAssertEqual(second.height, 52.64, accuracy: 0.001)
        XCTAssertEqual(second.maxY, 64, accuracy: 0.001)
        XCTAssertEqual(third.width, 283.8, accuracy: 0.001)
        XCTAssertEqual(third.maxY, 72, accuracy: 0.001)
        XCTAssertEqual(second.midX, front.midX)
        XCTAssertEqual(third.midX, front.midX)
    }

    func testWheelGestureRequiresThresholdAndResets() {
        var gesture = StackScrollGesture()
        XCTAssertNil(gesture.update(delta: -20, at: 1, expandsUpward: true, mode: .stacked))
        XCTAssertEqual(gesture.update(delta: -12, at: 1.01, expandsUpward: true, mode: .stacked), .expanded)
        XCTAssertNil(gesture.update(delta: 60, at: 1.02, expandsUpward: true, mode: .expanded))
        XCTAssertEqual(gesture.update(delta: 32, at: 1.30, expandsUpward: true, mode: .expanded), .stacked)
    }

    func testWheelIntentDoesNotChangeWhenGestureReverses() {
        var gesture = StackScrollGesture()
        XCTAssertNil(gesture.update(delta: 1, at: 1, expandsUpward: true, mode: .stacked))
        XCTAssertNil(gesture.update(delta: -80, at: 1.01, expandsUpward: true, mode: .stacked))
        XCTAssertEqual(gesture.update(delta: -32, at: 1.3, expandsUpward: true, mode: .stacked), .expanded)
        XCTAssertNil(gesture.update(delta: 32, at: 2, expandsUpward: true, mode: .expanded, maxScrollOffset: 10))
        XCTAssertNil(gesture.update(delta: 32, at: 2.01, expandsUpward: true, mode: .expanded, maxScrollOffset: 0))
        XCTAssertEqual(gesture.update(delta: 32, at: 2.3, expandsUpward: true, mode: .expanded), .stacked)
        // Activity arriving mid-gesture can make the list scrollable; that locks scroll intent too.
        XCTAssertNil(gesture.update(delta: 16, at: 3, expandsUpward: true, mode: .expanded))
        XCTAssertNil(gesture.update(delta: 16, at: 3.01, expandsUpward: true, mode: .expanded, maxScrollOffset: 100))
        XCTAssertNil(gesture.update(delta: 80, at: 3.02, expandsUpward: true, mode: .expanded))
    }

    func testAnchorSpacingExcludesShadowAndClampsToScreen() async {
        await MainActor.run {
            let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
            let pet = CGRect(x: 400, y: 300, width: 112, height: 121)
            let above = CodexOverlayGeometry.layout(pet: pet, requestedHeight: 72, area: visible, previous: .above).tray
            let below = CodexOverlayGeometry.layout(pet: pet, requestedHeight: 72, area: visible, previous: .below).tray
            XCTAssertEqual(above.minY, pet.maxY + 12)
            XCTAssertEqual(below.maxY, pet.minY - 12)
            XCTAssertEqual(above.midX, pet.midX)
            let edge = CodexOverlayGeometry.layout(pet: pet.offsetBy(dx: 520, dy: 350), requestedHeight: 72, area: visible, previous: .above).tray
            XCTAssertLessThanOrEqual(edge.maxX, visible.maxX - 16)
            XCTAssertLessThanOrEqual(edge.maxY, visible.maxY - 12)
            let badge = MessagePanelWindow.badgeFrame(pet: pet, corner: .topEnd)
            XCTAssertEqual(badge.maxX - 8, pet.maxX)
            XCTAssertEqual(badge.maxY - 8, pet.maxY)
            XCTAssertEqual(MessagePanelWindow.badgeFrame(pet: pet, corner: .bottomEnd).maxX - 8, pet.maxX - 28)
        }
    }

    func testDismissHitTarget() async {
        await MainActor.run {
            let card = CGRect(x: 20, y: 20, width: 330, height: 56)
            XCTAssertTrue(PetMessagePanelView.cardContains(NSPoint(x: 30, y: 70), frame: card))
            XCTAssertFalse(PetMessagePanelView.cardContains(NSPoint(x: 0, y: 40), frame: card))
        }
    }

    func testConfiguredSizeUsesSourceRoundingAndCeiling() {
        XCTAssertEqual(CodexPetStyle.mascotSize(width: nil), CGSize(width: 112, height: 121))
        XCTAssertEqual(CodexPetStyle.mascotSize(width: 112), CGSize(width: 112, height: 122))
        XCTAssertEqual(CodexPetStyle.mascotSize(width: 80.5), CGSize(width: 81, height: 88))
        XCTAssertEqual(CodexPetStyle.mascotSize(width: 79), CGSize(width: 80, height: 87))
        XCTAssertEqual(CodexPetStyle.mascotSize(width: 1000), CGSize(width: 224, height: 243))
        XCTAssertEqual(CodexPetStyle.mascotSize(width: .nan), CGSize(width: 112, height: 122))
    }

    func testDefaultSpriteWorksWithoutCustomPets() throws {
        let pet = try XCTUnwrap(PetCatalog.scan().first { $0.id == "builtin:codex" })
        XCTAssertEqual(PetCatalog.detectVersion(path: pet.spritesheetPath), 2)
        XCTAssertEqual(pet.rows, 11)
        XCTAssertNil(PetCatalog.detectVersion(path: "/does-not-exist.webp"))
    }
}
