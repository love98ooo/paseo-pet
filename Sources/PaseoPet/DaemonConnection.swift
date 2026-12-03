import Foundation

enum ActivityStatus {
    case running, completed
}

struct ActivityEvent {
    let agentId: String
    let id: String
    let title: String
    let subtitle: String?
    let status: ActivityStatus
}

enum DaemonConnectionState: Equatable {
    case disconnected, connecting, connected, failed(String)
}

@MainActor
struct DaemonSocket {
    let send: (String, @escaping @MainActor (Error?) -> Void) -> Void
    let receive: (@escaping @MainActor (Result<String, Error>) -> Void) -> Void
    let close: () -> Void
    let closeCode: () -> Int

    static func open(_ url: URL) -> Self {
        // A bearer subprotocol is always interpreted as a password. Local tokens belong in hello.auth.
        let task = URLSession.shared.webSocketTask(with: url)
        task.resume()
        return Self(
            send: { text, completion in
                task.send(.string(text)) { error in Task { @MainActor in completion(error) } }
            },
            receive: { completion in
                task.receive { result in
                    let text = result.map { message in
                        switch message {
                        case .string(let text): text
                        case .data(let data): String(decoding: data, as: UTF8.self)
                        @unknown default: ""
                        }
                    }
                    Task { @MainActor in completion(text) }
                }
            },
            close: { task.cancel(with: .goingAway, reason: nil) },
            closeCode: { task.closeCode.rawValue }
        )
    }
}

@MainActor
final class DaemonConnection {
    private enum RequestError: LocalizedError {
        case message(String)

        var errorDescription: String? {
            switch self { case .message(let message): message }
        }
    }

    private struct PendingRequest {
        let token: UUID
        let requestType: String
        let responseType: String
        let agentId: String
        let permissionBehavior: String?
        let permissionAction: String?
        let needsExactPermissionAction: Bool
        let continuation: CheckedContinuation<Void, Error>
        let timeout: Task<Void, Never>
    }

    private struct DirectoryRefresh {
        var requestId = UUID().uuidString
        var seen: Set<String> = []
        var updatedLive: Set<String> = []
        var updatedPermissions: Set<String> = []
        var requestedCursors: Set<String> = []
    }

    private struct Agent {
        var lifecycle: String?
        var title = "Agent"
        var requiresAttention = false
        var permissions: [PermissionNotification] = []
        var resolvedPermissions: [String] = []
        var lastUserMessageAt: String?
        var updatedAt: Date?
        var startedAt: Date?
        var turnKey = ""
        var assistantSnippet = ""
        var assistantMessageId: String?
        var timelineEpoch: String?
        var timelineSequence: Int?

        var status: SessionStatus {
            if !permissions.isEmpty { return .waiting }
            if lifecycle == "error" { return .failed }
            if lifecycle == "running" { return .running }
            if requiresAttention { return .review }
            return .idle
        }

        func notification(id: String) -> SessionNotification? {
            guard lifecycle != nil else { return nil }
            let snippet = status == .review || status == .idle
                ? assistantSnippet.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                : ""
            return SessionNotification(
                id: id, agentId: id, title: title, subtitle: snippet.isEmpty ? nil : String(snippet.prefix(160)),
                status: status, turnKey: turnKey, updatedAt: updatedAt, sortAt: startedAt ?? updatedAt
            )
        }

        mutating func setTurn(_ key: String) {
            guard turnKey != key else { return }
            turnKey = key
            assistantSnippet = ""
            assistantMessageId = nil
        }
    }

    private let onStateChange: (PetState) -> Void
    private let onActivity: (ActivityEvent) -> Void
    private let openSocket: @MainActor (URL) -> DaemonSocket
    private let authentication: (String) -> DaemonAuthentication?
    private let timeoutOverride: Duration?
    private let retryDelay: Duration
    private let clientId = "paseo-pet-\(UUID().uuidString.prefix(8))"
    private let port: String
    private var socket: DaemonSocket?
    private var generation = 0
    private var retry: Task<Void, Never>?
    private var handshakeTimeout: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var pending: [String: PendingRequest] = [:]
    private var directory: DirectoryRefresh?
    private var directoryTimeout: Task<Void, Never>?
    private var refreshAfterDirectory = false
    private var hasDirectorySubscription = false
    private var timelineSelection: [String]? = []
    private var timelineRequestId: String?
    private var timelineTimeout: Task<Void, Never>?
    private var agents: [String: Agent] = [:]
    private var displayed: Set<String> = []
    private var shownPermissions: [String: String] = [:]
    private(set) var serverId: String?
    private(set) var connectionState: DaemonConnectionState = .disconnected {
        didSet { if oldValue != connectionState { onConnectionStateChange?(connectionState) } }
    }

    var onConnectionStateChange: ((DaemonConnectionState) -> Void)?
    var onAvailableSessions: (([SessionNotification]) -> Void)?
    var onPermission: ((PermissionNotification) -> Void)?
    var onPermissionCleared: ((String) -> Void)?
    var onSessionNotification: ((SessionNotification) -> Void)?
    var onAgentRemoved: ((String) -> Void)?
    var onPermissionResolved: ((String, String) -> Void)?

    init(
        onStateChange: @escaping (PetState) -> Void,
        onActivity: @escaping (ActivityEvent) -> Void,
        openSocket: @escaping @MainActor (URL) -> DaemonSocket = DaemonSocket.open,
        authentication: @escaping (String) -> DaemonAuthentication? = { CredentialStore.daemonAuthentication(port: $0) },
        requestTimeout: Duration? = nil,
        retryDelay: Duration = .seconds(5)
    ) {
        port = ProcessInfo.processInfo.environment["PASEO_PORT"] ?? "6767"
        self.onStateChange = onStateChange
        self.onActivity = onActivity
        self.openSocket = openSocket
        self.authentication = authentication
        timeoutOverride = requestTimeout
        self.retryDelay = retryDelay
#if DEBUG
        CredentialStore.assertSecurityRules()
#endif
    }

    func connect() {
        guard socket == nil else { return }
        retry?.cancel()
        retry = nil
        guard let url = URL(string: "ws://localhost:\(port)/ws") else {
            connectionState = .failed("Invalid Paseo daemon port.")
            return
        }
        generation &+= 1
        let attempt = generation
        socket = openSocket(url)
        connectionState = .connecting
        guard generation == attempt else { return }
        handshakeTimeout = Task { [weak self] in
            guard await Self.wait(.seconds(10)) else { return }
            self?.connectionFailed("Paseo did not complete the handshake. Check that the daemon is running.", generation: attempt)
        }
        // The daemon rotates the local token on restart; resolve it for every new connection.
        var hello = Self.helloMessage(clientId: clientId, authentication: authentication(port))
        var capabilities = hello["capabilities"] as? [String: Bool] ?? [:]
        capabilities["selective_agent_timeline"] = true
        capabilities["hello_rejection"] = true
        hello["capabilities"] = capabilities
        appendDebugLog("connecting to \(url)")
        send(hello)
        receiveNext(generation: attempt)
    }

    func disconnect() {
        retry?.cancel()
        retry = nil
        closeTransport(reason: "Disconnected from Paseo.")
        connectionState = .disconnected
        serverId = nil
        clearAgents()
    }

    private static func wait(_ duration: Duration) async -> Bool {
        do { try await Task.sleep(for: duration); return true } catch { return false }
    }

    private func closeTransport(reason: String) {
        generation &+= 1
        socket?.close()
        socket = nil
        handshakeTimeout?.cancel()
        handshakeTimeout = nil
        poll?.cancel()
        poll = nil
        directoryTimeout?.cancel()
        directoryTimeout = nil
        directory = nil
        refreshAfterDirectory = false
        hasDirectorySubscription = false
        timelineSelection = []
        finishTimelineSubscription()
        for id in Array(pending.keys) {
            finish(id, result: .failure(RequestError.message(reason)))
        }
    }

    private func connectionFailed(_ reason: String, generation attempt: Int) {
        guard attempt == generation, socket != nil else { return }
        closeTransport(reason: reason)
        let closedGeneration = generation
        retry = Task { [weak self, delay = retryDelay] in
            guard await Self.wait(delay), let self, self.generation == closedGeneration else { return }
            self.connect()
        }
        connectionState = .failed(reason)
        appendDebugLog(reason)
    }

    private func appendDebugLog(_ message: String) {
        guard ProcessInfo.processInfo.environment["PASEO_PET_DEBUG"] == "1" else { return }
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PaseoPet", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("debug.log")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data("[PaseoPet] \(message)\n".utf8))
    }

    private static let authenticationFailure = "Paseo authentication failed. Check the daemon password or reconnect to the local daemon."

    private func socketFailed(_ reason: String, generation attempt: Int) {
        guard attempt == generation else { return }
        connectionFailed(socket?.closeCode() == 4401 ? Self.authenticationFailure : reason, generation: attempt)
    }

    static func helloMessage(clientId: String, authentication: DaemonAuthentication?) -> [String: Any] {
        var hello: [String: Any] = [
            "type": "hello", "clientId": clientId, "clientType": "browser", "protocolVersion": 1,
            // Without this capability, Paseo hides Pi and other plugin providers from the directory.
            "capabilities": ["all_providers": true],
        ]
        if let authentication { hello["auth"] = authentication.helloValue }
        return hello
    }

    private func send(_ json: [String: Any]) {
        let attempt = generation
        guard let data = try? JSONSerialization.data(withJSONObject: json) else {
            connectionFailed("Could not encode a Paseo request.", generation: attempt)
            return
        }
        socket?.send(String(decoding: data, as: UTF8.self)) { [weak self] error in
            guard error != nil else { return }
            self?.socketFailed("Could not send to Paseo. Check the connection and try again.", generation: attempt)
        }
    }

    private func sendSession(_ message: [String: Any]) {
        send(["type": "session", "message": message])
    }

    private func receiveNext(generation attempt: Int) {
        guard attempt == generation else { return }
        socket?.receive { [weak self] result in
            guard let self, attempt == self.generation else { return }
            switch result {
            case .success(let text):
                self.handleMessage(text)
                self.receiveNext(generation: attempt)
            case .failure:
                self.socketFailed("Lost the connection to Paseo. Reconnecting…", generation: attempt)
            }
        }
    }

    private func handleMessage(_ text: String) {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return }
        if json["type"] as? String == "hello.rejected" {
            let reason = json["reason"] as? String == "incompatible_protocol"
                ? "Paseo does not support this connection protocol. Update Paseo and the pet."
                : Self.authenticationFailure
            connectionFailed(reason, generation: generation)
            return
        }
        guard json["type"] as? String == "session", let message = json["message"] as? [String: Any],
              let type = message["type"] as? String, let payload = message["payload"] as? [String: Any] else { return }
        if type == "status", payload["status"] as? String == "server_info", connectionState == .connecting {
            handshakeTimeout?.cancel()
            handshakeTimeout = nil
            let nextServerId = payload["serverId"] as? String
            if serverId != nil, nextServerId != serverId { clearAgents() }
            serverId = nextServerId
            connectionState = .connected
            appendDebugLog("daemon connected")
            refreshDirectory()
            startPolling()
            return
        }
        guard connectionState == .connected else { return }
        switch type {
        case "agent_update": handleAgentUpdate(payload)
        case "fetch_agents_response": handleDirectoryPage(payload)
        case "agent_stream": handleAgentStream(payload)
        case "agent.timeline.set_subscription.response":
            if let id = payload["requestId"] as? String, timelineRequestId == id { finishTimelineSubscription() }
        case "agent_permission_request": handlePermissionRequest(payload)
        case "agent_permission_resolved": handlePermissionResolution(payload)
        case "send_agent_message_response", "cancel_agent_response": handleCommandResponse(type, payload: payload)
        case "rpc_error": handleRPCError(payload)
        default: break
        }
    }

    // MARK: - Correlated commands

    func sendMessage(to agentId: String, text: String) async throws {
        let target = agentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { throw RequestError.message("Choose a Paseo conversation first.") }
        guard !message.isEmpty else { throw RequestError.message("Enter a message first.") }
        guard connectionState == .connected else { throw RequestError.message("Connect to Paseo and try again.") }
        guard let lifecycle = agents[target]?.lifecycle else { throw RequestError.message("That conversation is no longer listed. Choose a Paseo conversation and try again.") }
        var fields: [String: Any] = ["text": message]
        if lifecycle == "running" { fields["activeTurnBehavior"] = "steer" }
        // Paseo itself can wait up to 60 seconds for a provider to start a run.
        try await request("send_agent_message_request", response: "send_agent_message_response", agentId: target,
                          fields: fields, timeout: .seconds(65), timeoutMessage: "Paseo did not confirm the message. Check the conversation before sending again.")
    }

    func stopAgent(agentId: String) async throws {
        let target = agentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { throw RequestError.message("No Paseo conversation to stop.") }
        try await request("cancel_agent_request", response: "cancel_agent_response", agentId: target,
                          timeoutMessage: "Paseo did not confirm the stop. Check the conversation in Paseo.")
    }

    func respondToPermission(agentId: String, requestId: String, behavior: String, selectedActionId: String) async throws {
        guard let permission = agents[agentId]?.permissions.first(where: { $0.requestId == requestId }) else {
            throw RequestError.message("This request is no longer pending. Check the conversation in Paseo.")
        }
        guard permission.kind != "question" else {
            throw RequestError.message("Open Paseo to answer this question.")
        }
        guard behavior == "allow" || behavior == "deny" else { throw RequestError.message("Invalid permission response.") }
        var response = ["behavior": behavior]
        if !selectedActionId.isEmpty { response["selectedActionId"] = selectedActionId }
        try await request("agent_permission_response", response: "agent_permission_resolved", agentId: agentId,
                          id: requestId, fields: ["response": response], permissionBehavior: behavior,
                          permissionAction: response["selectedActionId"],
                          needsExactPermissionAction: permission.actions.filter { $0.behavior == behavior }.count > 1,
                          timeoutMessage: "Paseo did not confirm this decision. Check whether the request is still pending in Paseo.")
    }

    private func request(_ type: String, response: String, agentId: String, id: String = UUID().uuidString,
                         fields: [String: Any] = [:], permissionBehavior: String? = nil, permissionAction: String? = nil,
                         needsExactPermissionAction: Bool = false, timeout: Duration = .seconds(15), timeoutMessage: String) async throws {
        try Task.checkCancellation()
        guard connectionState == .connected else { throw RequestError.message("Connect to Paseo and try again.") }
        guard pending[id] == nil else { throw RequestError.message("This request is already being sent to Paseo.") }
        let token = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timer = Task { [weak self, duration = timeoutOverride ?? timeout] in
                    guard await Self.wait(duration), let self, self.pending[id]?.token == token else { return }
                    self.finish(id, result: .failure(RequestError.message(timeoutMessage)))
                }
                pending[id] = PendingRequest(token: token, requestType: type, responseType: response, agentId: agentId,
                                             permissionBehavior: permissionBehavior, permissionAction: permissionAction,
                                             needsExactPermissionAction: needsExactPermissionAction, continuation: continuation, timeout: timer)
                var message = fields
                message["type"] = type
                message["requestId"] = id
                message["agentId"] = agentId
                sendSession(message)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.pending[id]?.token == token else { return }
                self.finish(id, result: .failure(CancellationError()))
            }
        }
    }

    private func finish(_ id: String, result: Result<Void, Error>) {
        guard let request = pending.removeValue(forKey: id) else { return }
        request.timeout.cancel()
        request.continuation.resume(with: result)
    }

    private func handleCommandResponse(_ type: String, payload: [String: Any]) {
        guard let id = payload["requestId"] as? String, let request = pending[id],
              request.responseType == type, request.agentId == payload["agentId"] as? String else { return }
        if let error = payload["error"] as? String {
            finish(id, result: .failure(RequestError.message(error)))
        } else if type == "send_agent_message_response", payload["accepted"] as? Bool != true {
            finish(id, result: .failure(RequestError.message("Paseo did not accept the message.")))
        } else {
            finish(id, result: .success(()))
        }
    }

    private func handleRPCError(_ payload: [String: Any]) {
        guard let id = payload["requestId"] as? String, let type = payload["requestType"] as? String else { return }
        if pending[id]?.requestType == type {
            finish(id, result: .failure(RequestError.message(payload["error"] as? String ?? "Paseo rejected the request.")))
        } else if type == "fetch_agents_request", directory?.requestId == id {
            appendDebugLog("Paseo rejected the directory request")
            finishDirectory()
        } else if type == "agent.timeline.set_subscription.request", timelineRequestId == id {
            appendDebugLog("Paseo rejected the timeline subscription")
            finishTimelineSubscription()
            timelineSelection = nil
        }
    }

    // MARK: - Directory and display state

    private func startPolling() {
        guard connectionState == .connected else { return }
        poll = Task { [weak self] in
            while await Self.wait(.seconds(15)) {
                guard let self, self.connectionState == .connected else { return }
                self.refreshDirectory()
            }
        }
    }

    private func refreshDirectory(afterCurrent: Bool = false) {
        guard connectionState == .connected else { return }
        guard directory == nil else {
            refreshAfterDirectory = refreshAfterDirectory || afterCurrent
            return
        }
        directory = DirectoryRefresh()
        requestDirectoryPage(cursor: nil)
    }

    private func requestDirectoryPage(cursor: String?) {
        guard let id = directory?.requestId else { return }
        var page: [String: Any] = ["limit": 200]
        if let cursor { page["cursor"] = cursor }
        var message: [String: Any] = ["type": "fetch_agents_request", "requestId": id, "scope": "active", "page": page]
        if !hasDirectorySubscription { message["subscribe"] = ["subscriptionId": "paseo-pet"] }
        directoryTimeout?.cancel()
        directoryTimeout = Task { [weak self, duration = timeoutOverride ?? .seconds(15)] in
            guard await Self.wait(duration), let self, self.directory?.requestId == id else { return }
            self.finishDirectory()
        }
        sendSession(message)
    }

    private func finishDirectory() {
        directoryTimeout?.cancel()
        directoryTimeout = nil
        directory = nil
        if refreshAfterDirectory {
            refreshAfterDirectory = false
            refreshDirectory()
        }
    }

    private func handleDirectoryPage(_ payload: [String: Any]) {
        guard var refresh = directory, refresh.requestId == payload["requestId"] as? String,
              let entries = payload["entries"] as? [[String: Any]],
              let page = payload["pageInfo"] as? [String: Any], let hasMore = page["hasMore"] as? Bool else { return }
        if payload["subscriptionId"] is String { hasDirectorySubscription = true }
        appendDebugLog("fetch_agents_response entries=\(entries.count)")
        var changed: Set<String> = []
        for entry in entries {
            guard let snapshot = entry["agent"] as? [String: Any], let id = snapshot["id"] as? String, !id.isEmpty else { continue }
            refresh.seen.insert(id)
            guard !refresh.updatedLive.contains(id) else { continue }
            applySnapshot(snapshot, id: id, keepLivePermissions: refresh.updatedPermissions.contains(id))
            changed.insert(id)
        }
        if !hasMore {
            for id in Set(agents.keys).subtracting(refresh.seen).subtracting(refresh.updatedLive) {
                agents.removeValue(forKey: id)
                changed.insert(id)
            }
            finishDirectory()
        } else if let cursor = page["nextCursor"] as? String, !cursor.isEmpty, refresh.requestedCursors.insert(cursor).inserted {
            refresh.requestId = UUID().uuidString
            directory = refresh
            requestDirectoryPage(cursor: cursor)
        } else {
            // A malformed page can never establish that a conversation vanished.
            finishDirectory()
        }
        publish(changed)
    }

    private func handleAgentUpdate(_ payload: [String: Any]) {
        switch payload["kind"] as? String {
        case "remove":
            guard let id = payload["agentId"] as? String else { return }
            directory?.updatedLive.insert(id)
            agents.removeValue(forKey: id)
            publish([id])
        case "upsert":
            guard let snapshot = payload["agent"] as? [String: Any], let id = snapshot["id"] as? String, !id.isEmpty else { return }
            directory?.updatedLive.insert(id)
            applySnapshot(snapshot, id: id)
            publish([id])
        default: break
        }
    }

    private func applySnapshot(_ snapshot: [String: Any], id: String, keepLivePermissions: Bool = false) {
        if snapshot["archivedAt"] is String {
            agents.removeValue(forKey: id)
            return
        }
        guard let lifecycle = snapshot["status"] as? String else { return }
        var agent = agents[id] ?? Agent()
        let activeTurn = snapshot["activeTurn"] as? [String: Any]
        let userMessage = snapshot["lastUserMessageAt"] as? String
        if let key = activeTurn?["turnId"] as? String, !key.isEmpty {
            agent.setTurn(key)
        } else if let userMessage, agent.turnKey.isEmpty || agent.lastUserMessageAt != userMessage {
            // A stream may have already attached the actual ID before the first snapshot of this turn.
            if agent.lifecycle != "running" || agent.turnKey.isEmpty || agent.turnKey.hasPrefix("message:") {
                agent.setTurn("message:\(userMessage)")
            }
        }
        agent.lifecycle = lifecycle
        agent.lastUserMessageAt = userMessage ?? agent.lastUserMessageAt
        agent.startedAt = Self.parseDate(activeTurn?["startedAt"])
        agent.updatedAt = Self.parseDate(snapshot["updatedAt"])
        agent.title = snapshot["title"] as? String ?? "Agent"
        agent.requiresAttention = snapshot["requiresAttention"] as? Bool ?? false
        if let requests = snapshot["pendingPermissions"] as? [[String: Any]] {
            var permissions = requests.compactMap { request -> PermissionNotification? in
                guard let permission = Self.permission(agentId: id, request: request),
                      !agent.resolvedPermissions.contains(permission.requestId) else { return nil }
                return permission
            }
            if keepLivePermissions {
                let known = Set(permissions.map(\.requestId))
                permissions.append(contentsOf: agent.permissions.filter { !known.contains($0.requestId) })
            }
            agent.permissions = permissions
        }
        agents[id] = agent
    }

    private static func parseDate(_ value: Any?) -> Date? {
        guard let timestamp = value as? String else { return nil }
        return (try? Date(timestamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(timestamp, strategy: .iso8601))
    }

    private func clearAgents() {
        let ids = Set(agents.keys).union(displayed)
        agents.removeAll()
        publish(ids)
    }

    private func publish(_ changed: Set<String>) {
        for id in changed.sorted() {
            guard let notification = agents[id]?.notification(id: id), notification.status != .idle else {
                if shownPermissions.removeValue(forKey: id) != nil { onPermissionCleared?(id) }
                if displayed.remove(id) != nil { onAgentRemoved?(id) }
                continue
            }
            displayed.insert(id)
            onSessionNotification?(notification)
            if let first = agents[id]?.permissions.first {
                if shownPermissions.updateValue(first.requestId, forKey: id) != first.requestId { onPermission?(first) }
            } else if shownPermissions.removeValue(forKey: id) != nil {
                onPermissionCleared?(id)
            }
        }
        let sessions = agents.compactMap { $0.value.notification(id: $0.key) }.sorted { lhs, rhs in
            let left = lhs.sortAt ?? .distantPast, right = rhs.sortAt ?? .distantPast
            return left == right ? lhs.agentId < rhs.agentId : left > right
        }
        onAvailableSessions?(sessions)
        let statuses = Set(sessions.map(\.status))
        let state: PetState
        if statuses.contains(.waiting) { state = .waiting }
        else if statuses.contains(.failed) { state = .failed }
        else if statuses.contains(.running) { state = .running }
        else if statuses.contains(.review) { state = .review }
        else { state = .idle }
        onStateChange(state)
        subscribeToTimelines(for: sessions.filter { $0.status != .idle }.map(\.agentId).sorted())
    }

    private func subscribeToTimelines(for agentIds: [String]) {
        guard connectionState == .connected, timelineSelection != agentIds else { return }
        finishTimelineSubscription()
        timelineSelection = agentIds
        let id = UUID().uuidString
        timelineRequestId = id
        timelineTimeout = Task { [weak self, duration = timeoutOverride ?? .seconds(15)] in
            guard await Self.wait(duration), let self, self.timelineRequestId == id else { return }
            self.appendDebugLog("Paseo did not confirm the timeline subscription")
            self.finishTimelineSubscription()
            self.timelineSelection = nil
        }
        // This scoped request replaces the previous selection; it does not replay history.
        sendSession(["type": "agent.timeline.set_subscription.request", "requestId": id, "agentIds": agentIds])
    }

    private func finishTimelineSubscription() {
        timelineRequestId = nil
        timelineTimeout?.cancel()
        timelineTimeout = nil
    }

    // MARK: - Live activity and permissions

    private func handleAgentStream(_ payload: [String: Any]) {
        guard let event = payload["event"] as? [String: Any], let id = payload["agentId"] as? String else { return }
        switch event["type"] as? String {
        case "permission_requested", "permission_resolved":
            var permissionEvent = event
            permissionEvent["agentId"] = id
            if event["type"] as? String == "permission_requested" { handlePermissionRequest(permissionEvent) }
            else { handlePermissionResolution(permissionEvent) }
        case "turn_started":
            guard var agent = agents[id], let turnId = event["turnId"] as? String, !turnId.isEmpty else { return }
            agent.setTurn(turnId)
            agents[id] = agent
            publish([id])
        case "timeline":
            guard var agent = agents[id], agent.lifecycle != nil, let item = event["item"] as? [String: Any] else { return }
            if let seq = payload["seq"] as? Int, let epoch = payload["epoch"] as? String {
                if agent.timelineEpoch == epoch, let previous = agent.timelineSequence, previous >= seq { return }
                agent.timelineEpoch = epoch
                agent.timelineSequence = seq
            }
            if let turnId = event["turnId"] as? String, !turnId.isEmpty { agent.setTurn(turnId) }
            if item["type"] as? String == "assistant_message", let text = item["text"] as? String {
                let messageId = item["messageId"] as? String
                if agent.assistantMessageId != messageId { agent.assistantSnippet = "" }
                agent.assistantMessageId = messageId
                let remaining = 320 - agent.assistantSnippet.count
                if remaining > 0 { agent.assistantSnippet += text.prefix(remaining) }
                agents[id] = agent
                if agent.status == .review || agent.status == .idle { publish([id]) }
            } else {
                agents[id] = agent
                guard item["type"] as? String == "tool_call", let callId = item["callId"] as? String else { return }
                let status = item["status"] as? String ?? "completed"
                let (title, subtitle) = formatActivityParts(name: item["name"] as? String ?? "tool", detail: item["detail"] as? [String: Any], status: status)
                onActivity(ActivityEvent(agentId: id, id: callId, title: title, subtitle: subtitle, status: status == "running" ? .running : .completed))
            }
        default: break
        }
    }

    private func handlePermissionRequest(_ payload: [String: Any]) {
        guard let id = payload["agentId"] as? String, let request = payload["request"] as? [String: Any],
              let permission = Self.permission(agentId: id, request: request) else { return }
        var agent = agents[id] ?? Agent()
        guard !agent.resolvedPermissions.contains(permission.requestId),
              !agent.permissions.contains(where: { $0.requestId == permission.requestId }) else { return }
        directory?.updatedPermissions.insert(id)
        agent.permissions.append(permission)
        agents[id] = agent
        publish([id])
    }

    private func handlePermissionResolution(_ payload: [String: Any]) {
        guard let id = payload["agentId"] as? String, let requestId = payload["requestId"] as? String,
              let resolution = payload["resolution"] as? [String: Any], let behavior = resolution["behavior"] as? String,
              behavior == "allow" || behavior == "deny" else { return }
        let request = pending[requestId]
        let matches = request?.responseType == "agent_permission_resolved" && request?.agentId == id
        if matches, let request {
            let action = resolution["selectedActionId"] as? String
            if behavior != request.permissionBehavior || (action != nil && request.permissionAction != nil && action != request.permissionAction) {
                finish(requestId, result: .failure(RequestError.message("This request was already resolved with a different decision in Paseo.")))
            } else if action == nil && request.needsExactPermissionAction {
                finish(requestId, result: .failure(RequestError.message("Paseo resolved this request without confirming which action was selected.")))
            } else {
                finish(requestId, result: .success(()))
            }
        }
        var agent = agents[id] ?? Agent()
        guard !agent.resolvedPermissions.contains(requestId) else { return }
        directory?.updatedPermissions.insert(id)
        agent.resolvedPermissions.append(requestId)
        if agent.resolvedPermissions.count > 64 { agent.resolvedPermissions.removeFirst() }
        let known = agent.permissions.contains { $0.requestId == requestId }
        agent.permissions.removeAll { $0.requestId == requestId }
        agents[id] = agent
        if known || matches {
            onPermissionResolved?(id, requestId)
            publish([id])
            refreshDirectory(afterCurrent: true)
        }
    }

    private static func detailDescription(_ detail: [String: Any]) -> String? {
        switch detail["type"] as? String {
        case "shell": detail["command"] as? String
        case "read", "edit", "write": detail["filePath"] as? String
        case "search": detail["query"] as? String
        case "fetch": detail["url"] as? String
        default: nil
        }
    }

    private static func permission(agentId: String, request: [String: Any]) -> PermissionNotification? {
        guard let requestId = request["id"] as? String, !requestId.isEmpty else { return nil }
        let title = request["title"] as? String ?? request["name"] as? String ?? "Permission"
        let kind = request["kind"] as? String ?? "other"
        var description = request["description"] as? String
        if description?.isEmpty != false, let detail = request["detail"] as? [String: Any] {
            description = detailDescription(detail)
        }
        var actions: [(id: String, label: String, behavior: String, variant: String?)] = []
        if kind == "question" {
            description = "Open Paseo to answer this question."
        } else {
            for action in request["actions"] as? [[String: Any]] ?? [] {
                guard let id = action["id"] as? String, let label = action["label"] as? String,
                      let behavior = action["behavior"] as? String, behavior == "allow" || behavior == "deny" else { continue }
                actions.append((id, label, behavior, action["variant"] as? String))
            }
            if actions.isEmpty { actions = [("allow", "Allow", "allow", "primary"), ("deny", "Deny", "deny", "secondary")] }
        }
        return PermissionNotification(agentId: agentId, requestId: requestId, title: title, description: description, kind: kind, actions: actions)
    }

    private static let activityTextLimit = 60

    private func formatActivityParts(name: String, detail: [String: Any]?, status: String) -> (title: String, subtitle: String?) {
        let done = status != "running"
        func sub(_ s: String?) -> String? {
            guard let s, !s.isEmpty, let cleaned = cleanActivityText(s) else { return nil }
            return cleaned.count > Self.activityTextLimit ? nil : cleaned
        }
        switch detail?["type"] as? String {
        case "shell":
            return (done ? "Ran command" : "Running command", sub(detail?["command"] as? String))
        case "edit", "write":
            let path = detail?["filePath"] as? String
            return (done ? "Edited files" : "Editing files", sub(path.map(basename)))
        case "read":
            let path = detail?["filePath"] as? String
            return (done ? "Read files" : "Reading files", sub(path.map(basename)))
        case "search":
            let query = detail?["query"] as? String
            return (done ? "Searched web" : "Searching web", sub(query.map { "Searched \"\($0)\"" } ?? "Searched web"))
        case "fetch":
            return (done ? "Searched web" : "Searching web", sub(detail?["url"] as? String))
        default:
            let label = name.replacingOccurrences(of: "_", with: " ")
            return (done ? "Called \(label)" : "Calling \(label)", nil)
        }
    }

    private func cleanActivityText(_ raw: String) -> String? {
        var t = raw
        t = t.replacingOccurrences(of: #"^\s{0,3}#{1,6}\s+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*\*([^*]+)\*\*"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"__([^_]+)__"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"`([^`]+)`"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*([^*]+)\*"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"_([^_]+)_"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    private func basename(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }
}
