import XCTest
@testable import PaseoPet

final class PetReplyTests: XCTestCase {
    func testPanelClosesReplyWhenItsTurnChangesOrMovesBehindStack() async {
        await MainActor.run {
            let panel = PetMessagePanelView(petSize: CGSize(width: 112, height: 121))
            let original = PetReplyTarget(threadId: "first", turnKey: "1")
            let next = PetReplyTarget(threadId: "first", turnKey: "2")
            let other = PetReplyTarget(threadId: "other", turnKey: "1")
            var bubble = PetBubble(title: "First", indicator: .working, onReply: { _ in }, turnKey: "1")
            panel.setBubble(bubble, threadId: original.threadId)
            let restingHeight = panel.contentHeight
            panel.toggleReply(for: original)
            XCTAssertTrue(panel.isReplyVisible)
            XCTAssertGreaterThan(panel.contentHeight, restingHeight)
            panel.setBubble(bubble, threadId: original.threadId)
            XCTAssertTrue(panel.isReplyVisible)

            bubble.turnKey = "2"
            panel.setBubble(bubble, threadId: next.threadId)
            XCTAssertFalse(panel.isReplyVisible)
            XCTAssertEqual(panel.contentHeight, restingHeight)
            panel.toggleReply(for: original)
            XCTAssertFalse(panel.isReplyVisible)

            panel.setBubble(PetBubble(title: "Other", indicator: .waiting, onReply: { _ in }, turnKey: "1"), threadId: other.threadId)
            panel.toggleReply(for: other)
            XCTAssertFalse(panel.isReplyVisible)
            panel.expandStack()
            panel.toggleReply(for: next)
            XCTAssertTrue(panel.isReplyVisible)
            panel.advanceStackModeFromInteractionButton()
            XCTAssertFalse(panel.isReplyVisible)

            panel.expandStack()
            panel.toggleReply(for: other)
            XCTAssertTrue(panel.isReplyVisible)
            panel.clearBubble(threadId: other.threadId)
            XCTAssertFalse(panel.isReplyVisible)
        }
    }

    @MainActor
    func testBlankAndDuplicateSubmitAreIgnoredAndSuccessCloses() async throws {
        let state = PetReplyState()
        state.toggle(.init(threadId: "first", turnKey: "1"))
        let id = try XCTUnwrap(state.editor?.id)
        let gate = ReplyGate()

        state.updateDraft(" \n ", id: id)
        XCTAssertNil(state.submit(id: id, send: gate.send))
        state.updateDraft(" First line\nSecond line \n", id: id)
        let task = try XCTUnwrap(state.submit(id: id, send: gate.send))
        let sent = await gate.waitForPrompt()
        XCTAssertEqual(sent, "First line\nSecond line")
        XCTAssertEqual(state.editor?.status, .submitting)
        XCTAssertNil(state.submit(id: id, send: gate.send))
        gate.complete(.success(()))
        await task.value
        XCTAssertNil(state.editor)
    }

    @MainActor
    func testErrorPreservesDraftAndCanRetry() async throws {
        let state = PetReplyState()
        state.toggle(.init(threadId: "first", turnKey: "1"))
        let id = try XCTUnwrap(state.editor?.id)
        state.updateDraft(" draft ", id: id)
        let first = ReplyGate()
        let task = try XCTUnwrap(state.submit(id: id, send: first.send))
        _ = await first.waitForPrompt()
        first.complete(.failure(ReplyFailure.example))
        await task.value
        XCTAssertEqual(state.editor?.status, .error)
        XCTAssertEqual(state.editor?.draft, " draft ")

        let retry = ReplyGate()
        let retryTask = try XCTUnwrap(state.submit(id: id, send: retry.send))
        let sent = await retry.waitForPrompt()
        XCTAssertEqual(sent, "draft")
        retry.complete(.success(()))
        await retryTask.value
        XCTAssertNil(state.editor)
    }

    @MainActor
    func testStaleSuccessDoesNotCloseReopenedEditorForSameTurn() async throws {
        let state = PetReplyState()
        let target = PetReplyTarget(threadId: "first", turnKey: "1")
        state.toggle(target)
        let oldID = try XCTUnwrap(state.editor?.id)
        state.updateDraft("old", id: oldID)
        let gate = ReplyGate()
        let task = try XCTUnwrap(state.submit(id: oldID, send: gate.send))
        _ = await gate.waitForPrompt()

        state.close(id: oldID)
        state.toggle(target)
        let newID = try XCTUnwrap(state.editor?.id)
        XCTAssertNotEqual(newID, oldID)
        XCTAssertEqual(state.editor?.draft, "")
        state.updateDraft("new", id: newID)
        gate.complete(.success(()))
        await task.value
        XCTAssertEqual(state.editor?.id, newID)
        XCTAssertEqual(state.editor?.draft, "new")
    }

    @MainActor
    func testStaleFailureDoesNotAffectNewTurnOrCard() async throws {
        let state = PetReplyState()
        let original = PetReplyTarget(threadId: "first", turnKey: "1")
        let next = PetReplyTarget(threadId: "first", turnKey: "2")
        let other = PetReplyTarget(threadId: "other", turnKey: "2")
        state.toggle(original)
        let id = try XCTUnwrap(state.editor?.id)
        state.updateDraft("old", id: id)
        let gate = ReplyGate()
        let task = try XCTUnwrap(state.submit(id: id, send: gate.send))
        _ = await gate.waitForPrompt()

        state.toggle(next)
        XCTAssertEqual(state.editor?.target, next)
        state.toggle(other)
        gate.complete(.failure(ReplyFailure.example))
        await task.value
        state.updateDraft("stale", id: id)
        state.close(id: id)
        XCTAssertEqual(state.editor?.target, other)
        XCTAssertEqual(state.editor?.status, .idle)
        XCTAssertEqual(state.editor?.draft, "")
        state.toggle(other)
        XCTAssertNil(state.editor)
    }
}

private enum ReplyFailure: Error { case example }

@MainActor
private final class ReplyGate {
    private var prompt: String?
    private var request: CheckedContinuation<String, Never>?
    private var response: CheckedContinuation<Void, Error>?

    func waitForPrompt() async -> String {
        if let prompt { return prompt }
        return await withCheckedContinuation { request = $0 }
    }

    func send(_ value: String) async throws {
        try await withCheckedThrowingContinuation {
            response = $0
            prompt = value
            request?.resume(returning: value)
            request = nil
        }
    }

    func complete(_ result: Result<Void, Error>) {
        response?.resume(with: result)
        response = nil
    }
}
