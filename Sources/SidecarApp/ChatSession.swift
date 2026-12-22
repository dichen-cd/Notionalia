import AppKit
import SidecarCore

/// Owns the OpenCode connection and the current chat turn.
///
/// One long-lived SSE connection feeds every turn; events are filtered by the
/// active session id. Document injection is tracked per page here so M4 can
/// replace it with the persisted `injected` state without touching the panel.
@MainActor
final class ChatSession {
    var onAssistantStart: (() -> Void)?
    var onAssistantDiscard: (() -> Void)?
    var onDelta: ((String) -> Void)?
    var onRender: ((String, Bool) -> Void)?
    var onUsage: ((String) -> Void)?
    var onStreamingChanged: ((Bool) -> Void)?
    var onAgentModel: ((String, String) -> Void)?
    var onModelResolved: ((ModelRef) -> Void)?
    var onNotice: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onCompaction: (() -> Void)?
    var onSessionCreated: ((String, String, String) -> Void)?
    /// Server-generated title (OpenCode summarises the first prompt). The
    /// second argument is the new title, not the page name.
    var onSessionRenamed: ((String, String) -> Void)?
    var onPermission: ((PermissionRequest) -> Void)?
    var onPermissionResolved: (() -> Void)?
    var onToolActivity: ((String?) -> Void)?
    var onToolEnded: (() -> Void)?
    var onToolCard: ((String, String, Int) -> Void)?
    var onReasoningStart: (() -> Void)?
    var onReasoningDelta: ((String) -> Void)?
    var onReasoningEnd: (() -> Void)?

    private var toolStartedAt: Date?
    private var toolName: String?
    private var segmentHasContent = false
    private var reasoningOpen = false

    struct PermissionRequest: Sendable, Equatable {
        let id: String
        let action: String
        let preview: WritePreview?
    }

    /// Set by PanelController from the unified plan/build switch:
    /// `plan` = read-only (writes denied server-side), `build` = read & write
    /// (writes prompt with a preview card before applying).
    var isReadOnly = true

    /// MCP server name the guard rules are built for (`config.mcpServer`).
    var mcpServer = WorkspaceGuardRules.defaultServer

    /// Tools that bypass a `notion_*` rule when Code Mode is on (or that touch
    /// the local machine). Read-only denies them too, so a tampered guard file
    /// cannot turn into a silent write.
    static let readOnlyDenied = ["execute", "bash", "edit", "write", "patch"]

    private var pendingPermission: PermissionRequest?
    private var deniedPermission = false
    private var blockedNoticeShown = false
    /// When the user clicks "Allow session" on a write preview card, subsequent
    /// Notion writes in this session auto-approve until reset or switching to plan.
    private var autoApproveWritesThisSession = false

    private(set) var sessionID: String?
    private(set) var streaming = false

    private var client: OpenCodeClient?
    private var eventTask: Task<Void, Never>?
    private var accumulator = StreamAccumulator()
    private var idleTimer: Timer?
    private var healthTimer: Timer?
    private var probingHealth = false
    private var streamConnected = false
    private var lastEventAt = Date()
    private var injected = Set<String>()
    private var firstTokenLogged = false

    let directory: String = PanelPaths.workspace

    // MARK: - Connection

    private func connect() throws -> OpenCodeClient {
        if let client { return client }
        let created = try OpenCodeClient()
        client = created
        Log.write("chat: client ready for \(created.credentials.baseURL.absoluteString)")
        return created
    }

    /// Starts the SSE loop once. Reconnects with a capped backoff and tells the
    /// UI when it comes back, so a spinner never survives a dropped stream.
    private func ensureEventStream() {
        guard eventTask == nil, let client else { return }
        eventTask = Task { [weak self] in
            var delay: UInt64 = 300_000_000
            while !Task.isCancelled {
                do {
                    let stream = client.eventStream()
                    for try await event in stream {
                        if Task.isCancelled { break }
                        if self?.streamConnected != true {
                            Log.write("chat: event stream connected")
                        }
                        self?.streamConnected = true
                        self?.lastEventAt = Date()
                        self?.handle(event)
                    }
                    if Task.isCancelled { break }
                    Log.write("chat: event stream closed")
                } catch is CancellationError {
                    break
                } catch {
                    if Task.isCancelled { break }
                    Log.write("chat: event stream error: \(error.localizedDescription)")
                }
                self?.streamConnected = false
                // A dropped stream during a turn leaves no terminal event
                // coming, so end the turn instead of spinning forever.
                if let self, self.streaming {
                    self.finishTurn(notice: nil, error: L10n.t("notice.stream_lost"))
                }
                if self == nil { break }
                try? await Task.sleep(nanoseconds: delay)
                delay = min(delay * 2, 2_000_000_000)
            }
        }
    }

    private func requireSession(agent: String, title: String) async throws -> String {
        if let sessionID { return sessionID }
        let client = try connect()
        // No title: OpenCode names the session with an LLM summary after the
        // first prompt (`session.renamed`). A preset title would silence it;
        // `title` here is only the local page-name fallback for history.
        let id = try await client.createSession(directory: directory, title: nil, agent: agent)
        sessionID = id
        injected.removeAll()
        Log.write("chat: session created \(id) agent=\(agent) dir=\(directory)")
        onSessionCreated?(id, title, agent)
        await applySessionPermissions(id)
        ensureEventStream()
        return id
    }

    // MARK: - Sending

    func needsDocument(pageID: String?) -> Bool {
        guard let pageID else { return true }
        return !injected.contains(pageID)
    }

    func markDocumentInjected(pageID: String?) {
        if let pageID { injected.insert(pageID) }
    }

    func send(prompt: String, agent: String, model: ModelRef?, title: String) async throws {
        let client = try connect()
        let id = try await requireSession(agent: agent, title: title)
        if streaming {
            throw OpenCodeError.malformed("another turn is still running")
        }
        accumulator.reset()
        segmentHasContent = false
        reasoningOpen = false
        firstTokenLogged = false
        deniedPermission = false
        blockedNoticeShown = false
        streaming = true
        onStreamingChanged?(true)
        startHealthProbe()
        do {
            try await client.setAgent(agent, sessionID: id)
            if let sessionID {
                await applySessionPermissions(sessionID)
            }
            if let model {
                try await client.setModel(model, sessionID: id)
            }
            try await client.prompt(sessionID: id, text: prompt)
            // Only create the bubble once the prompt is accepted; a failed
            // POST must not leave an empty assistant message behind.
            onAssistantStart?()
            Log.write("chat: prompt accepted session=\(id) chars=\(prompt.count)")
        } catch {
            streaming = false
            onStreamingChanged?(false)
            throw error
        }
    }

    func setReadOnly(_ flag: Bool) {
        isReadOnly = flag
        if flag {
            autoApproveWritesThisSession = false
        }
        if let sessionID, self.client != nil {
            Task { [weak self] in
                guard let self else { return }
                await self.applySessionPermissions(sessionID)
            }
        }
    }

    /// `plan` (read-only) denies every Notion write and tools that could reach
    /// Notion around the prefix (`execute` runs Code Mode); reads (remote + local)
    /// are allowed. `build` (read & write) sets Notion writes to `ask` so the
    /// panel renders a diff/preview card before applying.
    private func applySessionPermissions(_ sessionID: String) async {
        guard let client else { return }
        var rules: [[String: String]] = [[
            "action": "\(mcpServer)_*", "resource": "*",
            "effect": isReadOnly ? "deny" : "ask",
        ]]
        for tool in WorkspaceGuardRules.readTools {
            rules.append(["action": "\(mcpServer)_\(tool)", "resource": "*", "effect": "allow"])
        }
        for localTool in WorkspaceGuardRules.localReadTools {
            rules.append(["action": localTool, "resource": "*", "effect": "allow"])
        }
        if isReadOnly {
            for action in Self.readOnlyDenied {
                rules.append(["action": action, "resource": "*", "effect": "deny"])
            }
        }
        do {
            try await client.updateSessionPermissions(sessionID: sessionID, permissions: rules)
            Log.write("permissions: session \(sessionID) -> \(isReadOnly ? "plan (read-only)" : "build (ask before write)") server=\(mcpServer)")
        } catch {
            Log.write("permissions: session update failed: \(error.localizedDescription)")
        }
    }

    func respondPermission(_ decision: String) {
        guard let request = pendingPermission else { return }
        if decision == "reject" {
            deniedPermission = true
            onNotice?(L10n.t("notice.write_denied"))
            reply(request, decision: "reject")
            return
        }
        if decision == "session" {
            autoApproveWritesThisSession = true
            reply(request, decision: "once", message: "Approved for session")
            return
        }
        reply(request, decision: decision)
    }

    func rejectPendingPermission() {
        guard let request = pendingPermission else { return }
        reply(request, decision: "reject", message: "Turn ended before approval")
    }

    private func reply(_ request: PermissionRequest, decision: String, message: String? = nil) {
        guard let client, let sessionID else { return }
        if pendingPermission?.id == request.id {
            pendingPermission = nil
            onPermissionResolved?()
        }
        Task {
            do {
                try await client.replyPermission(sessionID: sessionID,
                                                 requestID: request.id,
                                                 decision: decision,
                                                 message: message)
                Log.write("permission: replied \(decision) to \(request.id) (\(request.action))")
            } catch {
                Log.write("permission: reply failed for \(request.id): \(error.localizedDescription)")
            }
        }
    }

    /// Resume a session from history: the server owns the conversation, we just
    /// point at it and let the next turn continue.
    func adopt(sessionID: String) {
        onToolEnded?()
        deniedPermission = false
        autoApproveWritesThisSession = false
        pendingPermission = nil
        onPermissionResolved?()
        if client == nil { client = try? OpenCodeClient() }
        self.sessionID = sessionID
        if client != nil { Task { await applySessionPermissions(sessionID) } }
        accumulator.reset()
        idleTimer?.invalidate()
        healthTimer?.invalidate()
        healthTimer = nil
        probingHealth = false
        streaming = false
        onStreamingChanged?(false)
        ensureEventStream()
        Log.write("chat: adopted session \(sessionID)")
    }

    func fetchMessages(sessionID: String) async throws -> [ChatMessage] {
        let client = try connect()
        return try await client.messages(sessionID: sessionID)
    }

    func stop() {
        rejectPendingPermission()
        guard let client, let sessionID else { return }
        Log.write("chat: stop requested")
        Task {
            do {
                _ = try await client.interrupt(sessionID: sessionID)
            } catch {
                Log.write("chat: interrupt failed: \(error.localizedDescription)")
            }
        }
        finishTurn(notice: L10n.t("notice.stopped"))
    }

    func reset() {
        onToolEnded?()
        rejectPendingPermission()
        autoApproveWritesThisSession = false
        sessionID = nil
        healthTimer?.invalidate()
        healthTimer = nil
        probingHealth = false
        injected.removeAll()
        accumulator.reset()
        idleTimer?.invalidate()
        streaming = false
        onStreamingChanged?(false)
        Log.write("chat: new session next turn")
    }

    // MARK: - Events

    private func handle(_ event: ChatEvent) {
        guard let sessionID else { return }
        if let eventSession = event.sessionID, eventSession != sessionID { return }

        switch event.type {
        case "session.step.started":
            if let agent = event.agent, let model = event.model {
                onAgentModel?(agent, model.display)
                onModelResolved?(model)
            }

        case "session.text.started":
            guard streaming else { return }
            if !accumulator.text.isEmpty {
                onRender?(accumulator.text, true)
                onAssistantStart?()
            }
            accumulator.reset()

        case "session.reasoning.started":
            guard streaming else { return }
            if !accumulator.text.isEmpty {
                onRender?(accumulator.text, true)
                onAssistantStart?()
                accumulator.reset()
            }
            segmentHasContent = true
            reasoningOpen = true
            onReasoningStart?()

        case "session.reasoning.delta":
            guard streaming, let delta = event.delta else { return }
            segmentHasContent = true
            onReasoningDelta?(delta)

        case "session.reasoning.ended":
            reasoningOpen = false
            onReasoningEnd?()

        case "session.text.delta":
            guard streaming, let delta = event.delta else { return }
            segmentHasContent = true
            accumulator.appendDelta(delta, at: Date().timeIntervalSince1970)
            onDelta?(delta)
            scheduleIdleRender()
            if !firstTokenLogged {
                firstTokenLogged = true
                Log.write("chat: first text delta")
            }

        case "session.text.ended":
            guard streaming else { return }
            idleTimer?.invalidate()
            accumulator.end(fullText: event.text, at: Date().timeIntervalSince1970)
            onRender?(accumulator.text, true)

        case "session.usage.updated":
            if let usage = event.tokens {
                let cost = event.cost.map { String(format: " · $%.4f", $0) } ?? ""
                onUsage?("↑\(usage.input) · ↓\(usage.output)\(cost)")
            }

        case "session.execution.succeeded":
            deniedPermission = false
            finishTurn(notice: nil)

        case "session.execution.failed":
            finishTurn(notice: nil, error: failureMessage(event))

        case "session.execution.interrupted":
            let notice = deniedPermission ? nil : L10n.t("notice.stopped")
            deniedPermission = false
            finishTurn(notice: notice)

        case "session.renamed":
            guard let title = event.title, !title.isEmpty else { return }
            Log.write("chat: session renamed to \(title)")
            onSessionRenamed?(sessionID, title)

        case "session.compaction.ended":
            Log.write("chat: context compacted by the server")
            onCompaction?()
            onNotice?(L10n.t("notice.compacted"))

        case "session.tool.input.started", "session.tool.called":
            if toolStartedAt == nil { toolStartedAt = Date() }
            if let name = event.tool {
                toolName = name
                onToolActivity?(name)
            } else if toolStartedAt != nil, toolName == nil {
                onToolActivity?(nil)
            }

        case "session.tool.success", "session.tool.failed":
            let ms = toolStartedAt.map { Int(Date().timeIntervalSince($0) * 1000) } ?? 0
            let name = event.tool ?? toolName
            toolStartedAt = nil
            toolName = nil
            onToolEnded?()
            if let name {
                segmentHasContent = true
                onToolCard?(name, event.type == "session.tool.success" ? "done" : "failed", ms)
            }

        case "permission.asked":
            guard streaming, let id = event.permissionID else { return }
            let rawAction = event.permissionAction ?? "\(mcpServer)_write"
            let request = PermissionRequest(
                id: id,
                action: NotionToolPolicy.displayName(rawAction, server: mcpServer),
                preview: event.permissionPreview)
            if NotionToolPolicy.isLocalReadTool(rawAction) {
                reply(request, decision: "once", message: "Notionalia local read")
                return
            }
            if NotionToolPolicy.isNotionTool(rawAction, server: mcpServer) {
                if NotionToolPolicy.isRead(rawAction, server: mcpServer) {
                    reply(request, decision: "once", message: "Notion read")
                    return
                }
                if isReadOnly {
                    deniedPermission = true
                    if !blockedNoticeShown {
                        blockedNoticeShown = true
                        onNotice?(L10n.t("notice.write_blocked"))
                    }
                    reply(request, decision: "reject", message: "Notionalia is in plan (read-only) mode")
                } else if autoApproveWritesThisSession {
                    Log.write("permission: session auto-allow notion write \(rawAction)")
                    reply(request, decision: "once", message: "Approved for session")
                } else {
                    pendingPermission = request
                    onPermission?(request)
                }
                return
            }
            // Non-Notion tools are rare. Read-only refuses the ones that could
            // reach Notion (Code Mode) or write to the machine.
            if isReadOnly, Self.readOnlyDenied.contains(rawAction.lowercased()) {
                deniedPermission = true
                if !blockedNoticeShown {
                    blockedNoticeShown = true
                    onNotice?(L10n.t("notice.write_blocked"))
                }
                reply(request, decision: "reject", message: "Sidecar is read-only")
                return
            }
            pendingPermission = request
            onPermission?(request)

        case "permission.replied":
            if pendingPermission != nil {
                // Another OpenCode client (e.g. the TUI) answered the shared
                // request before the panel did.
                pendingPermission = nil
                onPermissionResolved?()
                onNotice?(L10n.t("notice.permission_external"))
            }

        default:
            break
        }
    }

    /// Long-thinking models and slow MCP/web tools can stay silent for minutes.
    /// Never fail a turn on silence alone; instead, probe `opencode serve`
    /// every 60s of silence and only report an error if the server is actually
    /// unreachable (catching half-open TCP connections without false positives).
    private func startHealthProbe() {
        healthTimer?.invalidate()
        probingHealth = false
        lastEventAt = Date()
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.streaming, !self.probingHealth else { return }
                if self.pendingPermission != nil { return }
                guard Date().timeIntervalSince(self.lastEventAt) >= 60 else { return }
                guard let client = self.client else { return }
                self.probingHealth = true
                let reachable = await client.isReachable()
                self.probingHealth = false
                guard self.streaming else { return }
                if reachable {
                    self.lastEventAt = Date()
                } else {
                    Log.write("chat: health probe failed during turn; server unreachable")
                    self.finishTurn(notice: nil, error: L10n.t("notice.server_unreachable"))
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        healthTimer = timer
    }

    private func scheduleIdleRender() {
        idleTimer?.invalidate()
        let timer = Timer(timeInterval: RenderPolicy.idleInterval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.accumulator.text.isEmpty else { return }
                Log.write("chat: idle render \(self.accumulator.text.count) chars")
                self.onRender?(self.accumulator.text, false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    /// 429/401 from the provider carry actionable text; surface it verbatim
    /// instead of the generic "the model stopped with an error".
    private func failureMessage(_ event: ChatEvent) -> String {
        if event.errorType == "provider.free-limit" || event.errorStatus == 429 {
            return L10n.t("notice.free_limit")
        }
        if event.errorStatus == 401 || event.errorStatus == 403 {
            return L10n.t("notice.unauthorized")
        }
        if let message = event.errorMessage, !message.isEmpty {
            let lowered = message.lowercased()
            if lowered.contains("mcp") && lowered.contains("notion") {
                return L10n.t("notice.mcp_offline")
            }
            return L10n.t("notice.turn_failed_detail", message)
        }
        return L10n.t("notice.turn_failed")
    }

    private func finishTurn(notice: String?, error: String? = nil) {
        if reasoningOpen {
            reasoningOpen = false
            onReasoningEnd?()
        }
        toolStartedAt = nil
        toolName = nil
        onToolEnded?()
        idleTimer?.invalidate()
        healthTimer?.invalidate()
        healthTimer = nil
        probingHealth = false
        guard streaming else { return }
        streaming = false
        onStreamingChanged?(false)
        switch TurnCompletion.action(hasText: !accumulator.text.isEmpty,
                                      hasContent: segmentHasContent) {
        case .discard:
            onAssistantDiscard?()
        case .render:
            // A stop during thinking/reasoning has no text yet, but the
            // bubble must still be finalized: the final render removes the
            // pulsing dots (and keeps any reasoning or tool cards).
            onRender?(accumulator.text, true)
        }
        if let notice { onNotice?(notice) }
        if let error { onError?(error) }
        Log.write("chat: turn finished\(error.map { " — \($0)" } ?? notice.map { " — \($0)" } ?? "")")
    }
}
