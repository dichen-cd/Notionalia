import Foundation

// MARK: - Credentials

public struct ServiceCredentials: Sendable {
    public var baseURL: URL
    public var username: String
    public var password: String

    public init(baseURL: URL, username: String, password: String) {
        self.baseURL = baseURL
        self.username = username
        self.password = password
    }

    /// `~/.config/opencode/service.json` is written by `opencode serve`.
    /// `NOTIONALIA_SERVICE_FILE` points at a different file so acceptance runs can
    /// simulate a missing or unreachable server without touching the real one.
    public static func defaultURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        if let override = ProcessInfo.processInfo.environment["NOTIONALIA_SERVICE_FILE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return home.appendingPathComponent(".config/opencode/service.json")
    }

    public static func load(from url: URL = ServiceCredentials.defaultURL()) throws -> ServiceCredentials {
        guard let data = try? Data(contentsOf: url) else {
            throw OpenCodeError.credentialsMissing(url.path)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OpenCodeError.malformed("service.json is not an object")
        }
        let host = (object["hostname"] as? String).flatMap { value -> String? in
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || trimmed == "0.0.0.0" ? "127.0.0.1" : trimmed
        } ?? "127.0.0.1"
        let port = (object["port"] as? NSNumber)?.intValue ?? 49374
        guard let password = object["password"] as? String, !password.isEmpty else {
            throw OpenCodeError.malformed("service.json has no password")
        }
        let username = (object["username"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "opencode"
        guard let base = URL(string: "http://\(host):\(port)") else {
            throw OpenCodeError.malformed("service.json has an invalid host/port")
        }
        return ServiceCredentials(baseURL: base, username: username, password: password)
    }

    public var authorizationHeader: String {
        let raw = "\(username):\(password)"
        return "Basic " + Data(raw.utf8).base64EncodedString()
    }
}

// MARK: - Errors

public enum OpenCodeError: Error, LocalizedError, Equatable {
    case credentialsMissing(String)
    case unauthorized
    case unreachable(String)
    case http(status: Int, body: String)
    case malformed(String)

    public var errorDescription: String? {
        switch self {
        case .credentialsMissing(let path): return "OpenCode service.json not found at \(path)"
        case .unauthorized: return "OpenCode rejected the credentials"
        case .unreachable(let detail): return "Cannot reach opencode serve: \(detail)"
        case .http(let status, let body): return "OpenCode returned HTTP \(status): \(body)"
        case .malformed(let detail): return "Unexpected OpenCode response: \(detail)"
        }
    }
}

// MARK: - Wire models

public struct ModelRef: Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var providerID: String
    public var variant: String?

    public init(id: String, providerID: String, variant: String? = nil) {
        self.id = id
        self.providerID = providerID
        self.variant = variant
    }

    public var display: String {
        let base = id.split(separator: "/").last.map(String.init) ?? id
        return variant.map { "\(base) · \($0)" } ?? base
    }
}

public struct TokenUsage: Codable, Sendable, Equatable {
    public var input: Int
    public var output: Int
    public var reasoning: Int
    public var cost: Double?

    public init(input: Int, output: Int, reasoning: Int, cost: Double? = nil) {
        self.input = input
        self.output = output
        self.reasoning = reasoning
        self.cost = cost
    }
}

public struct ModelInfo: Sendable, Equatable, Identifiable {
    public let id: String
    public let providerID: String
    public let name: String

    public init(id: String, providerID: String, name: String) {
        self.id = id
        self.providerID = providerID
        self.name = name
    }

    public var ref: ModelRef { ModelRef(id: id, providerID: providerID) }
    public var key: String { "\(providerID)/\(id)" }
}

public struct ProviderInfo: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct MCPServerStatus: Sendable, Equatable {
    public let name: String
    public let status: String
    public let error: String?

    public init(name: String, status: String, error: String?) {
        self.name = name
        self.status = status
        self.error = error
    }
}

public struct SessionSummary: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let agent: String?
    public let model: ModelRef?
    public let updated: Int
    public let directory: String?
    /// Set for child sessions (subagent work); `nil` for roots.
    public let parentID: String?

    public init(id: String, title: String, agent: String?, model: ModelRef?,
                updated: Int, directory: String?, parentID: String? = nil) {
        self.id = id
        self.title = title
        self.agent = agent
        self.model = model
        self.updated = updated
        self.directory = directory
        self.parentID = parentID
    }
}

public struct ChatMessage: Sendable, Equatable, Identifiable {
    public enum Role: String, Sendable {
        case user, assistant, system, idle, unknown
    }

    public struct ToolActivity: Sendable, Equatable {
        public let name: String
        public let status: String
        public let summary: String
        public let output: String?

        public init(name: String, status: String, summary: String, output: String?) {
            self.name = name
            self.status = status
            self.summary = summary
            self.output = output
        }
    }

    public let id: String
    public let role: Role
    public let text: String
    public let reasoning: String?
    public let model: ModelRef?
    public let created: Int?
    public let tools: [ToolActivity]

    public init(id: String, role: Role, text: String, reasoning: String?,
                model: ModelRef?, created: Int?, tools: [ToolActivity] = []) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.model = model
        self.created = created
        self.tools = tools
    }
}

/// A decoded `/api/event` payload, flattened to the fields the panel uses.
public struct ChatEvent: Sendable, Equatable {
    public let type: String
    public let sessionID: String?
    public let messageID: String?
    public let delta: String?
    public let text: String?
    /// New session title from `session.renamed` (OpenCode's LLM summary).
    public let title: String?
    public let agent: String?
    public let model: ModelRef?
    public let tokens: TokenUsage?
    public let cost: Double?
    public let tool: String?
    public let permissionID: String?
    public let permissionAction: String?
    public let permissionPreview: WritePreview?
    public let permissionRejected: Bool?
    public let errorType: String?
    public let errorMessage: String?
    public let errorStatus: Int?
    public let errorRetryAfterMs: Int?

    public var isTextDelta: Bool { type == "session.text.delta" }
    public var isTextEnded: Bool { type == "session.text.ended" }
    public var isReasoningDelta: Bool { type == "session.reasoning.delta" }
    public var isStepStarted: Bool { type == "session.step.started" }
    public var isExecutionStarted: Bool { type == "session.execution.started" }
    public var isExecutionSucceeded: Bool { type == "session.execution.succeeded" }
    public var isExecutionFailed: Bool { type == "session.execution.failed" }
    public var isInterrupted: Bool { type == "session.execution.interrupted" }
    public var isUsage: Bool { type == "session.usage.updated" }
    public var isPermissionAsked: Bool { type == "permission.asked" }
    public var isPermissionRejected: Bool { type == "permission.rejected" }
    public var isRenamed: Bool { type == "session.renamed" }

    public init(type: String, sessionID: String?, messageID: String? = nil,
                delta: String? = nil, text: String? = nil, title: String? = nil,
                agent: String? = nil,
                model: ModelRef? = nil, tokens: TokenUsage? = nil, cost: Double? = nil,
                tool: String? = nil, permissionID: String? = nil,
                permissionAction: String? = nil, permissionPreview: WritePreview? = nil,
                permissionRejected: Bool? = nil,
                errorType: String? = nil, errorMessage: String? = nil,
                errorStatus: Int? = nil, errorRetryAfterMs: Int? = nil) {
        self.type = type
        self.sessionID = sessionID
        self.messageID = messageID
        self.delta = delta
        self.text = text
        self.title = title
        self.agent = agent
        self.model = model
        self.tokens = tokens
        self.cost = cost
        self.tool = tool
        self.permissionID = permissionID
        self.permissionAction = permissionAction
        self.permissionPreview = permissionPreview
        self.permissionRejected = permissionRejected
        self.errorType = errorType
        self.errorMessage = errorMessage
        self.errorStatus = errorStatus
        self.errorRetryAfterMs = errorRetryAfterMs
    }

    /// Decodes one SSE `data:` JSON object.
    public static func decode(_ data: Data) -> ChatEvent? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        let payload = object["data"] as? [String: Any] ?? [:]

        var model: ModelRef?
        if let modelObject = payload["model"] as? [String: Any],
           let id = modelObject["id"] as? String,
           let provider = modelObject["providerID"] as? String {
            model = ModelRef(id: id, providerID: provider, variant: modelObject["variant"] as? String)
        }

        var tokens: TokenUsage?
        if let tokenObject = payload["tokens"] as? [String: Any] {
            tokens = TokenUsage(input: (tokenObject["input"] as? NSNumber)?.intValue ?? 0,
                                output: (tokenObject["output"] as? NSNumber)?.intValue ?? 0,
                                reasoning: (tokenObject["reasoning"] as? NSNumber)?.intValue ?? 0,
                                cost: (payload["cost"] as? NSNumber)?.doubleValue)
        }

        var permissionID: String?
        var permissionAction: String?
        var permissionPreview: WritePreview?
        var permissionRejected: Bool?
        if type == "permission.asked" {
            permissionID = payload["id"] as? String
            permissionAction = payload["action"] as? String
            let metadata = payload["metadata"] as? [String: Any]
            let input = (metadata?["input"] as? [String: Any])
                ?? (payload["input"] as? [String: Any])
                ?? (metadata?["args"] as? [String: Any])
                ?? metadata
            if let action = permissionAction {
                permissionPreview = WritePreviewFormatter.format(action: action, input: input)
            }
        } else if type == "permission.rejected" {
            permissionID = payload["requestID"] as? String
            permissionRejected = true
        }

        var errorType: String?
        var errorMessage: String?
        var errorStatus: Int?
        var errorRetryAfterMs: Int?
        if let error = payload["error"] as? [String: Any] {
            errorType = error["type"] as? String
            errorMessage = error["message"] as? String
            errorStatus = (error["status"] as? NSNumber)?.intValue
            errorRetryAfterMs = (error["retryAfterMs"] as? NSNumber)?.intValue
        } else if let message = payload["message"] as? String {
            errorMessage = message
        }

        var tool: String?
        if let toolObject = payload["tool"] as? [String: Any] {
            tool = toolObject["name"] as? String
        } else if let name = payload["tool"] as? String {
            tool = name
        } else if let name = payload["name"] as? String {
            tool = name
        }

        return ChatEvent(
            type: type,
            sessionID: payload["sessionID"] as? String,
            messageID: payload["assistantMessageID"] as? String ?? payload["messageID"] as? String,
            delta: payload["delta"] as? String,
            text: payload["text"] as? String,
            title: payload["title"] as? String,
            agent: payload["agent"] as? String,
            model: model,
            tokens: tokens,
            cost: (payload["cost"] as? NSNumber)?.doubleValue,
            tool: tool,
            permissionID: permissionID,
            permissionAction: permissionAction,
            permissionPreview: permissionPreview,
            permissionRejected: permissionRejected,
            errorType: errorType,
            errorMessage: errorMessage,
            errorStatus: errorStatus,
            errorRetryAfterMs: errorRetryAfterMs)
    }
}

// MARK: - Client

/// Minimal client for the endpoints the panel needs. No SDK: a handful of
/// paths and a hand-written SSE loop over `URLSession.AsyncBytes`.
public final class OpenCodeClient: @unchecked Sendable {
    public let credentials: ServiceCredentials
    private let session: URLSession
    private let encoder = JSONEncoder()

    public init(credentials: ServiceCredentials, timeout: TimeInterval = 30) {
        self.credentials = credentials
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = 3600
        configuration.httpAdditionalHeaders = ["Authorization": credentials.authorizationHeader]
        session = URLSession(configuration: configuration)
    }

    public convenience init(timeout: TimeInterval = 30) throws {
        self.init(credentials: try ServiceCredentials.load(), timeout: timeout)
    }

    // MARK: Request plumbing

    private func request(_ method: String, _ path: String, body: Any? = nil) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: credentials.baseURL) else {
            throw OpenCodeError.malformed("bad path \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(credentials.authorizationHeader, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    @discardableResult
    private func send(_ method: String, _ path: String, body: Any? = nil,
                      allow: Set<Int> = [200, 201, 204]) async throws -> Data {
        let request = try request(method, path, body: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw OpenCodeError.unreachable((error as NSError).localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 401 else { throw OpenCodeError.unauthorized }
        guard allow.contains(status) else {
            throw OpenCodeError.http(status: status,
                                     body: String(data: data, encoding: .utf8)?.prefix(400).description ?? "")
        }
        return data
    }

    private func envelope(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OpenCodeError.malformed("response is not an object")
        }
        return object
    }

    // MARK: Endpoints

    public func isReachable() async -> Bool {
        do {
            _ = try await send("GET", "/api/agent", allow: [200])
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    /// Pass `title: nil` to let OpenCode summarise a title from the first
    /// prompt. A preset title is kept verbatim and suppresses that summary.
    public func createSession(directory: String, title: String? = nil,
                              agent: String? = nil) async throws -> String {
        var body: [String: Any] = ["location": ["directory": directory]]
        if let title, !title.isEmpty { body["title"] = title }
        if let agent { body["agent"] = agent }
        let data = try await send("POST", "/api/session", body: body)
        guard let id = (try envelope(data)["data"] as? [String: Any])?["id"] as? String else {
            throw OpenCodeError.malformed("session id missing")
        }
        return id
    }

    public func prompt(sessionID: String, text: String) async throws {
        _ = try await send("POST", "/api/session/\(sessionID)/prompt", body: ["text": text])
    }

    public func deleteSession(_ sessionID: String) async throws {
        _ = try await send("DELETE", "/api/session/\(sessionID)", allow: [200, 204])
    }

    /// Returns true when an execution was actually running.
    @discardableResult
    public func interrupt(sessionID: String) async throws -> Bool {
        let data = try await send("POST", "/api/session/\(sessionID)/interrupt", allow: [200, 204])
        if data.isEmpty { return true }
        let payload = try envelope(data)["data"] as? [String: Any]
        return payload?["interrupted"] as? Bool ?? true
    }

    /// `decision` is "once" | "always" | "reject" (Permission.Reply).
    public func replyPermission(sessionID: String, requestID: String,
                                decision: String, message: String? = nil) async throws {
        var body: [String: Any] = ["decision": decision]
        if let message { body["message"] = message }
        _ = try await send("POST",
                           "/api/session/\(sessionID)/permission/\(requestID)/reply",
                           body: body, allow: [200, 204])
    }

    /// Session-scoped permission rules; `nil` clears them and falls back to the
    /// agent's rules. Used by the panel's write lock so read-only is enforced
    /// by the server (no request other clients could approve).
    public func updateSessionPermissions(sessionID: String,
                                         permissions: [[String: String]]?) async throws {
        let body: [String: Any] = ["permissions": permissions ?? NSNull()]
        _ = try await send("PATCH", "/api/session/\(sessionID)", body: body, allow: [200, 204])
    }

    public func setAgent(_ agent: String, sessionID: String) async throws {
        _ = try await send("POST", "/api/session/\(sessionID)/agent", body: ["agent": agent])
    }

    public func setModel(_ model: ModelRef, sessionID: String) async throws {
        var value: [String: Any] = ["id": model.id, "providerID": model.providerID]
        if let variant = model.variant { value["variant"] = variant }
        _ = try await send("POST", "/api/session/\(sessionID)/model", body: ["model": value])
    }

    public func sessions(directory: String? = nil) async throws -> [SessionSummary] {
        var path = "/api/session"
        if let directory {
            let encoded = directory.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? directory
            path += "?directory=\(encoded)"
        }
        let data = try await send("GET", path, allow: [200])
        let rows = try envelope(data)["data"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let id = row["id"] as? String else { return nil }
            let modelRow = row["model"] as? [String: Any]
            let model = modelRow.flatMap { row -> ModelRef? in
                guard let mid = row["id"] as? String, let provider = row["providerID"] as? String else { return nil }
                return ModelRef(id: mid, providerID: provider, variant: row["variant"] as? String)
            }
            let time = row["time"] as? [String: Any]
            return SessionSummary(
                id: id,
                title: row["title"] as? String ?? "",
                agent: row["agent"] as? String,
                model: model,
                updated: (time?["updated"] as? NSNumber)?.intValue ?? 0,
                directory: (row["location"] as? [String: Any])?["directory"] as? String,
                parentID: row["parentID"] as? String)
        }
    }

    /// Models are resolved per directory on the server, so the call must carry
    /// one; without it the endpoint returns an empty list.
    public func models(directory: String) async throws -> [ModelInfo] {
        let encoded = directory.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? directory
        let data = try await send("GET", "/api/model?location%5Bdirectory%5D=\(encoded)", allow: [200])
        let rows = try envelope(data)["data"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let provider = row["providerID"] as? String else { return nil }
            let id = (row["modelID"] as? String) ?? (row["id"] as? String)
            guard let id, !id.isEmpty else { return nil }
            let name = (row["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            return ModelInfo(id: id, providerID: provider, name: name)
        }
    }

    /// MCP status uses the deepObject query (`location[directory]`); a plain
    /// `directory` param is ignored by the server.
    public func mcpStatus(directory: String) async throws -> [MCPServerStatus] {
        let encoded = directory.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? directory
        let data = try await send("GET", "/api/mcp?location%5Bdirectory%5D=\(encoded)", allow: [200])
        let rows = try envelope(data)["data"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let name = row["name"] as? String else { return nil }
            let status = row["status"] as? [String: Any] ?? [:]
            return MCPServerStatus(name: name,
                                   status: status["status"] as? String ?? "unknown",
                                   error: status["error"] as? String)
        }
    }

    public func providers(directory: String) async throws -> [ProviderInfo] {
        let encoded = directory.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? directory
        let data = try await send("GET", "/api/provider?location%5Bdirectory%5D=\(encoded)", allow: [200])
        let rows = try envelope(data)["data"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let id = row["id"] as? String else { return nil }
            return ProviderInfo(id: id, name: (row["name"] as? String) ?? id)
        }
    }

    /// Pure selection for the conservative session cleanup.
    public enum SessionCleanup {
        public static func staleIDs(_ sessions: [SessionSummary],
                                    keeping keep: Set<String>,
                                    olderThanDays days: Double,
                                    now: Date = Date()) -> [String] {
            let cutoff = now.timeIntervalSince1970 * 1000 - days * 86_400_000
            return sessions
                .filter { !keep.contains($0.id) && Double($0.updated) < cutoff }
                .map(\.id)
        }
    }

    public func lastUsedModel(directory: String? = nil) async throws -> ModelRef? {
        try await sessions(directory: directory).max { $0.updated < $1.updated }?.model
    }

    public func messages(sessionID: String) async throws -> [ChatMessage] {
        let data = try await send("GET", "/api/session/\(sessionID)/message", allow: [200])
        let rows = try envelope(data)["data"] as? [[String: Any]] ?? []
        // The server returns newest first; history replay needs oldest first.
        return rows.enumerated()
            .compactMap { index, row in Self.decodeMessage(row).map { (index, $0) } }
            .sorted { lhs, rhs in
                let l = lhs.1.created ?? 0
                let r = rhs.1.created ?? 0
                return l == r ? lhs.0 < rhs.0 : l < r
            }
            .map(\.1)
    }

    static func decodeMessage(_ row: [String: Any]) -> ChatMessage? {
        guard let id = row["id"] as? String, let type = row["type"] as? String else { return nil }
        var text = row["text"] as? String ?? ""
        var reasoning = ""
        var tools: [ChatMessage.ToolActivity] = []
        for part in row["content"] as? [[String: Any]] ?? [] {
            switch part["type"] as? String {
            case "text": text += part["text"] as? String ?? ""
            case "reasoning": reasoning += part["text"] as? String ?? ""
            case "tool": tools.append(decodeTool(part))
            default: break
            }
        }
        let modelRow = row["model"] as? [String: Any]
        let model = modelRow.flatMap { row -> ModelRef? in
            guard let mid = row["id"] as? String, let provider = row["providerID"] as? String else { return nil }
            return ModelRef(id: mid, providerID: provider, variant: row["variant"] as? String)
        }
        return ChatMessage(id: id,
                           role: ChatMessage.Role(rawValue: type) ?? .unknown,
                           text: text,
                           reasoning: reasoning.isEmpty ? nil : reasoning,
                           model: model,
                           created: (row["time"] as? [String: Any]).flatMap { ($0["created"] as? NSNumber)?.intValue },
                           tools: tools)
    }

    static func decodeTool(_ part: [String: Any]) -> ChatMessage.ToolActivity {
        let state = part["state"] as? [String: Any] ?? [:]
        let input = state["input"] as? [String: Any]
        var summary = ""
        for key in ["query", "url", "path", "pattern", "command", "description"] {
            if let value = input?[key] as? String, !value.isEmpty {
                summary = value
                break
            }
        }
        if summary.isEmpty, let code = input?["code"] as? String {
            summary = code.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
                .map { String($0.prefix(90)) } ?? ""
        }
        if summary.isEmpty, let input {
            summary = input.keys.sorted().prefix(3).joined(separator: ", ")
        }
        let error = (state["error"] as? [String: Any])?["message"] as? String
        let output = (state["content"] as? [[String: Any]] ?? [])
            .compactMap { $0["text"] as? String }
            .joined(separator: "\n")
        return ChatMessage.ToolActivity(
            name: part["name"] as? String ?? "tool",
            status: state["status"] as? String ?? "unknown",
            summary: summary,
            output: error ?? (output.isEmpty ? nil : String(output.prefix(2000))))
    }

    // MARK: Event stream

    /// One long-lived SSE connection. The caller filters by `sessionID`.
    public func eventStream() -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [credentials, session] in
                let path = "/api/event"
                guard let url = URL(string: path, relativeTo: credentials.baseURL) else {
                    continuation.finish(throwing: OpenCodeError.malformed("bad event path"))
                    return
                }
                var request = URLRequest(url: url)
                request.setValue(credentials.authorizationHeader, forHTTPHeaderField: "Authorization")
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                request.timeoutInterval = 3600
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if status == 401 { throw OpenCodeError.unauthorized }
                    guard status == 200 else {
                        throw OpenCodeError.http(status: status, body: "event stream refused")
                    }
                    var parser = SSEParser()
                    var chunk = Data()
                    chunk.reserveCapacity(2048)
                    func dispatch(_ data: Data) {
                        for message in parser.feed(bytes: data) {
                            if let event = ChatEvent.decode(Data(message.data.utf8)) {
                                continuation.yield(event)
                            }
                        }
                    }
                    for try await byte in bytes {
                        chunk.append(byte)
                        let count = chunk.count
                        let endsWithLF = count >= 2 && chunk[count - 1] == 0x0A && chunk[count - 2] == 0x0A
                        let endsWithCRLF = count >= 4 && chunk[count - 1] == 0x0A && chunk[count - 2] == 0x0D
                            && chunk[count - 3] == 0x0A && chunk[count - 4] == 0x0D
                        if endsWithLF || endsWithCRLF || count >= 2048 {
                            dispatch(chunk)
                            chunk.removeAll(keepingCapacity: true)
                        }
                    }
                    if !chunk.isEmpty { dispatch(chunk) }
                    if let last = parser.flush(), let event = ChatEvent.decode(Data(last.data.utf8)) {
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
