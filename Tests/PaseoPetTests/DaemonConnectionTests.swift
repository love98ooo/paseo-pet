import Foundation
import XCTest
@testable import PaseoPet

@MainActor
private final class CapturedDaemonSocket {
    private(set) var outbound: [[String: Any]] = []
    private(set) var onReceive: (@MainActor (Result<String, Error>) -> Void)?
    private(set) var onSend: (@MainActor (Error?) -> Void)?
    private(set) var closed = false
    var closeCode = 0

    var transport: DaemonSocket {
        DaemonSocket(
            send: { text, completion in
                guard let frame = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                    XCTFail("Invalid outbound JSON")
                    return
                }
                self.outbound.append(frame)
                self.onSend = completion
            },
            receive: { self.onReceive = $0 },
            close: { self.closed = true },
            closeCode: { self.closeCode }
        )
    }

    func inject(_ type: String, _ payload: [String: Any]) throws {
        let receiver = try XCTUnwrap(onReceive)
        let json: [String: Any] = ["type": "session", "message": ["type": type, "payload": payload]]
        let data = try JSONSerialization.data(withJSONObject: json)
        receiver(.success(String(decoding: data, as: UTF8.self)))
    }

    func connected() throws {
        try inject("status", ["status": "server_info", "serverId": "mock-daemon"])
    }

    func requests(_ type: String) -> [[String: Any]] {
        outbound.compactMap { $0["message"] as? [String: Any] }.filter { $0["type"] as? String == type }
    }

    func waitForRequest(_ type: String, count: Int = 1) async throws -> [String: Any] {
        for _ in 0..<100 where requests(type).count < count { await Task.yield() }
        return try XCTUnwrap(requests(type).dropFirst(count - 1).first, "Missing \(type)")
    }

    func page(_ agents: [[String: Any]], next: String? = nil) throws {
        let request = try XCTUnwrap(requests("fetch_agents_request").last)
        let id = try XCTUnwrap(request["requestId"] as? String)
        try inject("fetch_agents_response", [
            "requestId": id, "subscriptionId": "paseo-pet",
            "entries": agents.map { ["agent": $0, "project": [:]] },
            "pageInfo": ["hasMore": next != nil, "nextCursor": next as Any? ?? NSNull(), "prevCursor": NSNull()],
        ])
    }

    func update(_ agent: [String: Any]) throws {
        try inject("agent_update", ["kind": "upsert", "agent": agent])
    }
}

final class DaemonConnectionTests: XCTestCase {
    private struct BrokenPipe: Error {}

    private static func snapshot(
        _ id: String, status: String = "idle", attention: Bool = false,
        permissions: [[String: Any]] = [], updatedAt: String = "2026-05-06T02:00:00.500Z"
    ) -> [String: Any] {
        ["id": id, "title": "Pi \(id)", "provider": "pi", "status": status, "requiresAttention": attention,
         "updatedAt": updatedAt, "lastUserMessageAt": "2026-05-06T01:00:00Z", "pendingPermissions": permissions]
    }

    @MainActor
    private func connection(_ socket: CapturedDaemonSocket, timeout: Duration = .seconds(1)) -> DaemonConnection {
        DaemonConnection(onStateChange: { _ in }, onActivity: { _ in }, openSocket: { _ in socket.transport },
                         authentication: { _ in nil }, requestTimeout: timeout)
    }

    @MainActor
    func testPiDiscoveryPrioritizesRunningAndRetainsTurnSnippetForClosedReview() async throws {
        let socket = CapturedDaemonSocket()
        var state: PetState = .idle
        var available: [SessionNotification] = []
        var cards: [SessionNotification] = []
        var activity: [ActivityEvent] = []
        let connection = DaemonConnection(onStateChange: { state = $0 }, onActivity: { activity.append($0) },
                                          openSocket: { _ in socket.transport }, authentication: { _ in nil })
        defer { connection.disconnect() }
        connection.onAvailableSessions = { available = $0 }
        connection.onSessionNotification = { cards.append($0) }
        connection.connect()
        XCTAssertEqual(connection.connectionState, .connecting)
        try socket.connected()
        XCTAssertEqual(connection.connectionState, .connected)
        let capabilities = try XCTUnwrap(socket.outbound.first?["capabilities"] as? [String: Bool])
        XCTAssertEqual(capabilities["all_providers"], true)
        XCTAssertEqual(capabilities["selective_agent_timeline"], true)
        XCTAssertEqual(socket.requests("fetch_agents_request").last?["scope"] as? String, "active")
        var running = Self.snapshot("pi-running", status: "running", attention: true)
        running["activeTurn"] = ["turnId": "turn-42", "startedAt": "2026-05-06T03:00:00Z"]
        try socket.page([Self.snapshot("closed", status: "closed"), running, Self.snapshot("review", attention: true), Self.snapshot("idle")])
        XCTAssertEqual(state, .running)
        XCTAssertEqual(available.map(\.agentId), ["pi-running", "closed", "idle", "review"])
        XCTAssertEqual(cards.map(\.agentId), ["pi-running", "review"])
        XCTAssertEqual(available.first?.turnKey, "turn-42")
        XCTAssertNotNil(available.first?.updatedAt)
        XCTAssertNotEqual(available.first?.sortAt, available.first?.updatedAt)
        XCTAssertEqual(socket.requests("agent.timeline.set_subscription.request").last?["agentIds"] as? [String], ["pi-running", "review"])

        let item: [String: Any] = ["type": "tool_call", "callId": "tool-1", "name": "read", "status": "running", "detail": ["type": "read", "filePath": "/tmp/sample.txt"]]
        let event: [String: Any] = ["agentId": "pi-running", "seq": 1, "epoch": "e", "event": ["type": "timeline", "turnId": "turn-42", "item": item]]
        try socket.inject("agent_stream", event)
        try socket.inject("agent_stream", event)
        XCTAssertEqual(activity.map(\.id), ["tool-1"])
        XCTAssertEqual(activity.first?.subtitle, "sample.txt")
        try socket.inject("agent_stream", ["agentId": "pi-running", "seq": 2, "epoch": "e",
                                            "event": ["type": "timeline", "turnId": "turn-42", "item": ["type": "assistant_message", "text": "Completed the work.\n"]]])
        try socket.update(Self.snapshot("pi-running", status: "closed", attention: true))
        XCTAssertEqual(state, .review)
        XCTAssertEqual(cards.last?.turnKey, "turn-42")
        XCTAssertEqual(cards.last?.subtitle, "Completed the work.")
        XCTAssertEqual(cards.last?.sortAt, cards.last?.updatedAt)
    }

    @MainActor
    func testFirstSnapshotHydratesPermissionsAndResolutionAdvancesQueueOnce() async throws {
        let socket = CapturedDaemonSocket()
        let connection = connection(socket)
        defer { connection.disconnect() }
        var shown: [PermissionNotification] = []
        var resolved: [String] = []
        var cards: [SessionNotification] = []
        connection.onSessionNotification = { cards.append($0) }
        connection.onPermission = { shown.append($0) }
        connection.onPermissionResolved = { _, request in resolved.append(request) }
        connection.connect()
        try socket.connected()
        let approval: [String: Any] = ["id": "p1", "kind": "tool", "name": "Read file",
                                       "actions": [["id": "accept", "behavior": "allow", "label": "Approve"]]]
        let question: [String: Any] = ["id": "p2", "kind": "question", "name": "Typed input"]
        try socket.page([Self.snapshot("a", status: "running", attention: true, permissions: [approval, question])])
        XCTAssertEqual(cards.last?.status, .waiting)
        XCTAssertEqual(shown.map(\.requestId), ["p1"])
        let deciding = Task { try await connection.respondToPermission(agentId: "a", requestId: "p1", behavior: "allow", selectedActionId: "accept") }
        let outbound = try await socket.waitForRequest("agent_permission_response")
        XCTAssertEqual(outbound["requestId"] as? String, "p1")
        XCTAssertEqual(outbound["response"] as? [String: String], ["behavior": "allow", "selectedActionId": "accept"])
        XCTAssertEqual(shown.map(\.requestId), ["p1"], "Submission alone must not advance the queue")
        let resolution = ["requestId": "p1", "resolution": ["behavior": "allow", "selectedActionId": "accept"]] as [String: Any]
        try socket.inject("agent_permission_resolved", resolution.merging(["agentId": "a"]) { first, _ in first })
        try socket.inject("agent_stream", ["agentId": "a", "event": resolution.merging(["type": "permission_resolved"]) { first, _ in first }])
        try await deciding.value
        XCTAssertEqual(resolved, ["p1"])
        XCTAssertEqual(shown.map(\.requestId), ["p1", "p2"])
        XCTAssertTrue(shown.last?.actions.isEmpty == true)
        try socket.page([Self.snapshot("a", status: "running", permissions: [approval, question])])
        XCTAssertEqual(shown.map(\.requestId), ["p1", "p2"], "An older snapshot must not revive a resolved request")
        do {
            try await connection.respondToPermission(agentId: "a", requestId: "p2", behavior: "allow", selectedActionId: "answer")
            XCTFail("A typed question cannot be answered by pretending it is an approval")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Open Paseo")) }
    }

    @MainActor
    func testDirectoryPaginatesWithoutOverwritingLiveUpdates() async throws {
        let first = CapturedDaemonSocket(), second = CapturedDaemonSocket()
        var sockets = [first, second]
        var available: [SessionNotification] = []
        let connection = DaemonConnection(onStateChange: { _ in }, onActivity: { _ in },
                                          openSocket: { _ in sockets.removeFirst().transport }, authentication: { _ in nil },
                                          retryDelay: .seconds(30))
        defer { connection.disconnect() }
        connection.onAvailableSessions = { available = $0 }
        connection.connect()
        try first.connected()
        try first.page([Self.snapshot("vanished", status: "running")])
        first.onReceive?(.failure(BrokenPipe()))
        connection.connect()
        try second.connected()
        try second.page([Self.snapshot("kept")], next: "cursor-b")
        let pageRequest = second.requests("fetch_agents_request").last?["page"] as? [String: Any]
        XCTAssertEqual(pageRequest?["cursor"] as? String, "cursor-b")
        XCTAssertTrue(available.contains(where: { $0.agentId == "vanished" }), "A first page cannot prove an agent vanished")
        try second.update(Self.snapshot("kept", status: "running"))
        try second.update(Self.snapshot("live-only", status: "running"))
        try second.inject("agent_permission_request", ["agentId": "on-page-two", "request": ["id": "p", "name": "Approval"]])
        try second.page([Self.snapshot("kept"), Self.snapshot("on-page-two")])
        XCTAssertEqual(available.map(\.agentId), ["kept", "live-only", "on-page-two"])
        XCTAssertEqual(available.map(\.status), [.running, .running, .waiting])
    }

    @MainActor
    func testSendUsesSelectedRunningTargetAndCorrelatesAcceptanceAndRejection() async throws {
        let socket = CapturedDaemonSocket()
        let connection = connection(socket)
        defer { connection.disconnect() }
        connection.connect()
        try socket.connected()
        try socket.page([Self.snapshot("running", status: "running"), Self.snapshot("idle")])
        let send = Task { try await connection.sendMessage(to: " running ", text: "  follow up\n") }
        let request = try await socket.waitForRequest("send_agent_message_request")
        let id = try XCTUnwrap(request["requestId"] as? String)
        XCTAssertEqual(request["agentId"] as? String, "running")
        XCTAssertEqual(request["text"] as? String, "follow up")
        XCTAssertEqual(request["activeTurnBehavior"] as? String, "steer")
        try socket.inject("send_agent_message_response", ["requestId": id, "agentId": "idle", "accepted": false, "error": "Wrong agent"])
        try socket.inject("send_agent_message_response", ["requestId": id, "agentId": "running", "accepted": true, "error": NSNull()])
        try await send.value

        let rejected = Task { try await connection.sendMessage(to: "idle", text: "not accepted") }
        let second = try await socket.waitForRequest("send_agent_message_request", count: 2)
        let secondId = try XCTUnwrap(second["requestId"] as? String)
        XCTAssertNil(second["activeTurnBehavior"])
        try socket.inject("send_agent_message_response", ["requestId": id, "agentId": "idle", "accepted": true, "error": NSNull()])
        try socket.inject("send_agent_message_response", ["requestId": secondId, "agentId": "idle", "accepted": false, "error": "Provider unavailable"])
        do { try await rejected.value; XCTFail("Expected rejection") }
        catch { XCTAssertEqual(error.localizedDescription, "Provider unavailable") }
        do { try await connection.sendMessage(to: "missing", text: "test"); XCTFail("Unknown target must not be sent") }
        catch { XCTAssertTrue(error.localizedDescription.contains("no longer listed")) }
        XCTAssertEqual(socket.requests("send_agent_message_request").count, 2)
    }

    @MainActor
    func testStopUsesCancelRPCAndSurfacesTimeout() async throws {
        let socket = CapturedDaemonSocket()
        let connection = connection(socket, timeout: .milliseconds(100))
        defer { connection.disconnect() }
        connection.connect()
        try socket.connected()
        try socket.page([Self.snapshot("a", status: "running")])
        let stop = Task { try await connection.stopAgent(agentId: "a") }
        let request = try await socket.waitForRequest("cancel_agent_request")
        XCTAssertEqual(Set(request.keys), Set(["type", "requestId", "agentId"]))
        XCTAssertEqual(request["agentId"] as? String, "a")
        try socket.inject("cancel_agent_response", ["agentId": "a", "requestId": try XCTUnwrap(request["requestId"] as? String), "error": NSNull(), "agent": NSNull()])
        try await stop.value
        do { try await connection.stopAgent(agentId: "a"); XCTFail("Expected an actionable timeout") }
        catch { XCTAssertTrue(error.localizedDescription.contains("did not confirm the stop")) }
    }

    @MainActor
    func testPermissionErrorAndCompetingResolutionDoNotReportFalseSuccess() async throws {
        let socket = CapturedDaemonSocket()
        let connection = connection(socket)
        defer { connection.disconnect() }
        connection.connect()
        try socket.connected()
        try socket.page([Self.snapshot("a", permissions: [["id": "p", "name": "Read"]])])
        let first = Task { try await connection.respondToPermission(agentId: "a", requestId: "p", behavior: "allow", selectedActionId: "allow") }
        _ = try await socket.waitForRequest("agent_permission_response")
        try socket.inject("rpc_error", ["requestId": "p", "requestType": "agent_permission_response", "error": "Approval rejected"])
        do { try await first.value; XCTFail("Expected permission RPC error") }
        catch { XCTAssertEqual(error.localizedDescription, "Approval rejected") }
        let second = Task { try await connection.respondToPermission(agentId: "a", requestId: "p", behavior: "allow", selectedActionId: "allow") }
        _ = try await socket.waitForRequest("agent_permission_response", count: 2)
        try socket.inject("agent_permission_resolved", ["agentId": "a", "requestId": "p", "resolution": ["behavior": "deny"]])
        do { try await second.value; XCTFail("A different decision is not approval") }
        catch { XCTAssertTrue(error.localizedDescription.contains("different decision")) }
    }

    @MainActor
    func testDisconnectFailsOutstandingAndIgnoresOldReceiveAndSendCallbacks() async throws {
        let first = CapturedDaemonSocket(), second = CapturedDaemonSocket()
        var sockets = [first, second]
        var reads = 0
        let connection = DaemonConnection(onStateChange: { _ in }, onActivity: { _ in },
                                          openSocket: { _ in sockets.removeFirst().transport },
                                          authentication: { _ in reads += 1; return .localCredential("token-\(reads)") })
        defer { connection.disconnect() }
        connection.connect()
        try first.connected()
        try first.page([Self.snapshot("a")])
        let command = Task { try await connection.sendMessage(to: "a", text: "pending") }
        _ = try await first.waitForRequest("send_agent_message_request")
        connection.disconnect()
        XCTAssertTrue(first.closed)
        do { try await command.value; XCTFail("Disconnect must fail an outstanding command") }
        catch { XCTAssertTrue(error.localizedDescription.contains("Disconnected")) }
        connection.connect()
        first.onReceive?(.failure(BrokenPipe()))
        first.onSend?(BrokenPipe())
        XCTAssertEqual(connection.connectionState, .connecting)
        try second.connected()
        XCTAssertEqual(connection.connectionState, .connected)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual((second.outbound.first?["auth"] as? [String: String])?["token"], "token-2")
    }

    @MainActor
    func testAuthenticationFailureAndSendTransportErrorAreVisible() async throws {
        let first = CapturedDaemonSocket(), second = CapturedDaemonSocket()
        var sockets = [first, second]
        var states: [DaemonConnectionState] = []
        let connection = DaemonConnection(onStateChange: { _ in }, onActivity: { _ in },
                                          openSocket: { _ in sockets.removeFirst().transport }, authentication: { _ in nil },
                                          retryDelay: .seconds(30))
        defer { connection.disconnect() }
        connection.onConnectionStateChange = { states.append($0) }
        connection.connect()
        first.closeCode = 4401
        first.onReceive?(.failure(BrokenPipe()))
        if case .failed(let message) = states.last { XCTAssertTrue(message.contains("authentication failed")) }
        else { XCTFail("Expected visible authentication failure") }
        connection.connect()
        try second.connected()
        try second.page([Self.snapshot("a")])
        let command = Task { try await connection.sendMessage(to: "a", text: "pending") }
        _ = try await second.waitForRequest("send_agent_message_request")
        second.onSend?(BrokenPipe())
        do { try await command.value; XCTFail("Expected transport error") }
        catch { XCTAssertTrue(error.localizedDescription.contains("Could not send")) }
    }
}
