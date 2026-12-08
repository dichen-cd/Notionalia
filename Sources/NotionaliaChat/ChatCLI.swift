import Foundation
import SidecarCore

/// Headless chat client: proves the same `SidecarCore` path the panel uses,
/// without any UI. `--json` emits one NDJSON record per event.
///
/// Test hygiene rules:
/// * a session this tool creates is deleted before the process exits — on
///   success, on error, on timeout and on SIGTERM/SIGINT;
/// * `--session`/`--reuse` borrow a session and never delete it;
/// * `--sweep` removes only stale `notionalia-chat` root sessions (and any
///   leftovers from the old `sidecar-chat` title).
@main
struct ChatCLI {
    struct Options {
        var text: String?
        var agent = "plan"
        var directory = Options.defaultDirectory
        var document: String?
        var selection: String?
        var json = false
        var health = false
        var messagesFor: String?
        var interruptAfter: Double?
        var timeout: Double = 120
        var keep = false
        var showReasoning = false
        var session: String?
        var reuse = false
        var sweep = false
        var olderThanMinutes: Double = 10

        static var defaultDirectory: String {
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/state/notionalia/workspace").path
        }

        static var reuseFile: URL {
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/state/notionalia/chat-cli.session")
        }
    }

    /// Exit status for a turn that ran out of time (`timeout(1)` convention).
    static let timedOutStatus: Int32 = 124

    static var signalSources: [DispatchSourceSignal] = []

    static func main() async {
        var code: Int32 = 0
        do {
            let options = try parse(Array(CommandLine.arguments.dropFirst()))
            code = try await run(options)
        } catch let error as OpenCodeError {
            fail("notionalia-chat: " + (error.errorDescription ?? "\(error)"))
            code = 2
        } catch {
            fail("notionalia-chat: \(error)")
            code = 2
        }
        // `run` has already awaited its cleanup, so exiting here cannot orphan
        // a session behind a still-suspended task.
        exit(code)
    }

    static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var index = 0
        func value() -> String {
            index += 1
            return index < arguments.count ? arguments[index] : ""
        }
        while index < arguments.count {
            switch arguments[index] {
            case "--text": options.text = value()
            case "--agent": options.agent = value()
            case "--dir": options.directory = value()
            case "--document": options.document = try String(contentsOfFile: value(), encoding: .utf8)
            case "--selection": options.selection = value()
            case "--json": options.json = true
            case "--health": options.health = true
            case "--reasoning": options.showReasoning = true
            case "--messages": options.messagesFor = value()
            case "--interrupt-after": options.interruptAfter = Double(value())
            case "--timeout": options.timeout = Double(value()) ?? options.timeout
            case "--keep": options.keep = true
            case "--session": options.session = value()
            case "--reuse": options.reuse = true
            case "--sweep": options.sweep = true
            case "--older-than": options.olderThanMinutes = Double(value()) ?? options.olderThanMinutes
            case "-h", "--help":
                print("""
                usage: notionalia-chat --text "..." [--agent plan|build] [--dir PATH]
                                    [--document FILE] [--selection TEXT] [--json]
                                    [--interrupt-after MS] [--timeout SECONDS]
                                    [--session SES_ID | --reuse] [--keep]
                       notionalia-chat --health
                       notionalia-chat --messages SES_ID
                       notionalia-chat --sweep [--older-than MINUTES]
                """)
                exit(0)
            default:
                if arguments[index].hasPrefix("-") {
                    throw OpenCodeError.malformed("unknown flag \(arguments[index])")
                }
            }
            index += 1
        }
        return options
    }

    // MARK: - Entry points

    static func run(_ options: Options) async throws -> Int32 {
        let client = try OpenCodeClient()
        if options.health {
            let ok = await client.isReachable()
            print(ok ? "ok \(client.credentials.baseURL.absoluteString)" : "unreachable")
            return ok ? 0 : 3
        }
        if let sessionID = options.messagesFor {
            for message in try await client.messages(sessionID: sessionID) {
                print("[\(message.role.rawValue)] \(message.text)")
            }
            return 0
        }
        if options.sweep {
            return try await sweep(client, olderThanMinutes: options.olderThanMinutes)
        }
        guard let text = options.text, !text.isEmpty else {
            throw OpenCodeError.malformed("--text is required")
        }

        let holder = SessionHolder()
        installSignalHandlers(client: client, holder: holder)

        let borrowed = options.session != nil || options.reuse
        let sessionID = try await resolveSession(client, options: options)
        holder.set(sessionID)
        // Only sessions this run created are ours to delete.
        let ownsSession = !borrowed
        note("session \(sessionID)\(borrowed ? " (borrowed)" : "")")

        var context = PromptContext()
        context.document = options.document
        if let selection = options.selection {
            context.selection = SelectionContext(text: selection)
        }
        let prompt = PromptBuilder.build(context: context, userText: text)

        func cleanup() async {
            guard ownsSession, !options.keep else { return }
            await deleteSessionBestEffort(client, sessionID)
            holder.set(nil)
        }

        do {
            let status = try await takeTurn(client, sessionID: sessionID, prompt: prompt, options: options)
            await cleanup()
            return status
        } catch {
            await cleanup()
            throw error
        }
    }

    /// `--session` borrows a given id, `--reuse` reuses the id stored beside
    /// this tool, and the default creates a fresh session.
    static func resolveSession(_ client: OpenCodeClient, options: Options) async throws -> String {
        if let sessionID = options.session, !sessionID.isEmpty {
            return sessionID
        }
        if options.reuse {
            if let cached = readReuseFile(), (try? await client.messages(sessionID: cached)) != nil {
                note("reusing session \(cached)")
                return cached
            }
            let created = try await client.createSession(directory: options.directory,
                                                         title: "notionalia-chat",
                                                         agent: options.agent)
            try? FileManager.default.createDirectory(
                at: Options.reuseFile.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? Data((created + "\n").utf8).write(to: Options.reuseFile)
            note("created reusable session \(created) -> \(Options.reuseFile.path)")
            return created
        }
        try FileManager.default.createDirectory(atPath: options.directory,
                                                withIntermediateDirectories: true)
        return try await client.createSession(directory: options.directory,
                                              title: "notionalia-chat",
                                              agent: options.agent)
    }

    static func readReuseFile() -> String? {
        guard let text = try? String(contentsOf: Options.reuseFile, encoding: .utf8) else { return nil }
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.hasPrefix("ses_") ? id : nil
    }

    // MARK: - One turn

    static func takeTurn(_ client: OpenCodeClient, sessionID: String,
                         prompt: String, options: Options) async throws -> Int32 {
        let started = Date()
        let state = TurnState()

        let interruptTask: Task<Void, Never>? = options.interruptAfter.map { delay in
            Task {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000))
                let stopped = (try? await client.interrupt(sessionID: sessionID)) ?? false
                note("interrupt requested (running=\(stopped))")
            }
        }

        let events = client.eventStream()
        try await client.prompt(sessionID: sessionID, text: prompt)

        // The event loop races a wall-clock timeout and a quiet-period watchdog,
        // so a stream that simply stops sending can never hang the process.
        let outcome = await withTaskGroup(of: TurnOutcome.self) { group -> TurnOutcome in
            group.addTask {
                await consume(events, sessionID: sessionID, options: options,
                              started: started, state: state)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(options.timeout * 1_000_000_000))
                return .timedOut
            }
            group.addTask {
                await silenceWatchdog(state: state)
            }
            let first = await group.next() ?? .streamEnded
            group.cancelAll()
            return first
        }
        interruptTask?.cancel()

        let total = Int(Date().timeIntervalSince(started) * 1000)
        if !options.json {
            print("")
            let first = state.firstTokenMs.map { "\($0) ms" } ?? "n/a"
            note("done \(total) ms (first token \(first), \(state.text.count) chars, outcome=\(outcome))")
        }

        switch outcome {
        case .timedOut:
            note("timed out after \(Int(options.timeout))s; interrupting")
            _ = await withTimeout(seconds: 2) { try await client.interrupt(sessionID: sessionID) }
            return timedOutStatus
        case .silentFallback:
            note("warning: no terminal event \(Int(TurnState.silenceGrace))s after text ended; treating turn as complete")
            return state.text.isEmpty ? 1 : 0
        case .failed:
            return 1
        case .completed, .streamEnded:
            return state.text.isEmpty ? 1 : 0
        }
    }

    static func consume(_ events: AsyncThrowingStream<ChatEvent, Error>,
                        sessionID: String, options: Options, started: Date,
                        state: TurnState) async -> TurnOutcome {
        do {
            for try await event in events {
                if Task.isCancelled { break }
                guard event.sessionID == nil || event.sessionID == sessionID else { continue }
                let ms = Int(Date().timeIntervalSince(started) * 1000)

                if options.json {
                    var record: [String: Any] = ["ms": ms, "type": event.type]
                    if let delta = event.delta { record["delta"] = delta }
                    if let text = event.text { record["text"] = text }
                    if let agent = event.agent { record["agent"] = agent }
                    if let model = event.model { record["model"] = model.id }
                    printJSON(record)
                } else if event.showKind(options) {
                    switch event.type {
                    case "session.text.delta":
                        if let delta = event.delta { print(delta, terminator: ""); fflush(stdout) }
                    case "session.reasoning.delta":
                        if options.showReasoning, let delta = event.delta {
                            FileHandle.standardError.write(Data(delta.utf8))
                        }
                    case "session.step.started":
                        note("[step \(event.agent ?? "?") \(event.model?.id ?? "")]")
                    default:
                        break
                    }
                }

                switch event.type {
                case "session.step.first-token":
                    if state.firstTokenMs == nil {
                        state.firstTokenMs = ms
                        if !options.json { note("first token \(ms) ms") }
                    }
                case "session.text.delta":
                    if let delta = event.delta {
                        state.appendDelta(delta, at: Date().timeIntervalSince(started))
                    }
                case "session.text.ended":
                    state.end(fullText: event.text, at: Date().timeIntervalSince(started))
                    if options.json {
                        printJSON(["ms": ms, "type": "final", "text": state.text])
                    }
                case "session.execution.failed":
                    state.markTerminal()
                    note("execution failed\(event.errorMessage.map { ": \($0)" } ?? "")")
                    return .failed
                case "session.execution.interrupted":
                    state.markTerminal()
                    return .completed
                case "session.execution.succeeded":
                    state.markTerminal()
                    return .completed
                case "session.idle":
                    // Older builds emit `session.idle` instead of an execution
                    // terminal; either one ends the turn.
                    state.markTerminal()
                    return .completed
                case "session.usage.updated":
                    if let usage = event.tokens, !options.json {
                        note("tokens in=\(usage.input) out=\(usage.output) reasoning=\(usage.reasoning) cost=\(event.cost ?? 0)")
                    }
                default:
                    break
                }
            }
        } catch {
            if Task.isCancelled { return .completed }
            note("event stream ended: \(error.localizedDescription)")
        }
        return .streamEnded
    }

    /// Completes once `text.ended` has been followed by `silenceGrace` seconds
    /// with no terminal event.
    static func silenceWatchdog(state: TurnState) async -> TurnOutcome {
        while !Task.isCancelled {
            if state.isTerminal { return .completed }
            if let ended = state.textEndedAt,
               Date().timeIntervalSince(ended) >= TurnState.silenceGrace {
                if state.markTerminalIfOpen() { return .silentFallback }
                return .completed
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return .completed
    }

    // MARK: - Cleanup

    /// Deletes a session and reports the result on stderr. Bounded so a stuck
    /// DELETE cannot keep the process alive.
    static func deleteSessionBestEffort(_ client: OpenCodeClient, _ sessionID: String,
                                        seconds: Double = 5) async {
        note("deleting session \(sessionID)")
        let deleted: Bool? = await withTimeout(seconds: seconds) {
            do {
                try await client.deleteSession(sessionID)
                return true
            } catch {
                note("delete failed: \(error.localizedDescription)")
                return false
            }
        }
        switch deleted {
        case true?: note("deleted session \(sessionID)")
        case false?: break           // error already reported
        case nil: note("delete timed out: \(sessionID)")
        }
    }

    /// SIGTERM/SIGINT: delete the active session, then exit with 128+signal.
    static func installSignalHandlers(client: OpenCodeClient, holder: SessionHolder) {
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                let name = number == SIGTERM ? "SIGTERM" : "SIGINT"
                let code = 128 + Int32(number)
                if let sessionID = holder.take() {
                    note("\(name) received; cleaning up session \(sessionID)")
                    Task {
                        await deleteSessionBestEffort(client, sessionID, seconds: 2)
                        exit(code)
                    }
                    // Hard stop in case the DELETE never returns.
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) { exit(code) }
                } else {
                    note("\(name) received")
                    exit(code)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    /// Runs `body`, returning nil when it exceeds `seconds`.
    static func withTimeout<T: Sendable>(seconds: Double,
                                         _ body: @escaping @Sendable () async throws -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask {
                do { return try await body() } catch { return nil }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: - Sweep

    static func sweep(_ client: OpenCodeClient, olderThanMinutes: Double) async throws -> Int32 {
        let cutoff = Date().timeIntervalSince1970 * 1000 - olderThanMinutes * 60_000
        let all = try await client.sessions()
        // Only our own root sessions: never a child of the panel or a long task.
        let targets = all.filter { summary in
            summary.title == "notionalia-chat" || summary.title == "sidecar-chat"
                && summary.parentID == nil
                && Double(summary.updated) < cutoff
        }
        note("sweep: \(targets.count) of \(all.count) sessions are stale notionalia-chat roots older than \(Int(olderThanMinutes)) min")
        guard !targets.isEmpty else {
            note("sweep: nothing to delete")
            return 0
        }
        for target in targets {
            note("sweep: \(target.id) updated \(Int(Double(target.updated) / 1000))")
            await deleteSessionBestEffort(client, target.id)
        }
        note("sweep: deleted \(targets.count) session(s)")
        return 0
    }

    // MARK: - Output

    static func printJSON(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        print(line)
    }

    static func note(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    static func fail(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

// MARK: - Shared turn state

enum TurnOutcome: String, Sendable {
    case completed
    case failed
    case timedOut
    case silentFallback
    case streamEnded
}

/// Minimal lock-protected state shared between the consumer and the watchdogs.
final class TurnState: @unchecked Sendable {
    static let silenceGrace: TimeInterval = 5

    private let lock = NSLock()
    private var endedAt: Date?
    private var terminal = false
    private var firstToken: Int?
    private var accumulator = StreamAccumulator()

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return accumulator.text
    }

    func appendDelta(_ delta: String, at time: TimeInterval) {
        lock.lock(); accumulator.appendDelta(delta, at: time); lock.unlock()
    }

    func end(fullText: String?, at time: TimeInterval) {
        lock.lock(); accumulator.end(fullText: fullText, at: time); endedAt = Date(); lock.unlock()
    }

    var textEndedAt: Date? {
        lock.lock(); defer { lock.unlock() }
        return endedAt
    }

    var isTerminal: Bool {
        lock.lock(); defer { lock.unlock() }
        return terminal
    }

    var firstTokenMs: Int? {
        get { lock.lock(); defer { lock.unlock() }; return firstToken }
        set { lock.lock(); firstToken = newValue; lock.unlock() }
    }

    func markTerminal() {
        lock.lock(); terminal = true; lock.unlock()
    }

    func markTerminalIfOpen() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if terminal { return false }
        terminal = true
        return true
    }
}

/// Carries the active session id to the signal handler.
final class SessionHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    func set(_ id: String?) {
        lock.lock(); value = id; lock.unlock()
    }

    func take() -> String? {
        lock.lock(); defer { lock.unlock() }
        let current = value
        value = nil
        return current
    }
}

private extension ChatEvent {
    func showKind(_ options: ChatCLI.Options) -> Bool {
        switch type {
        case "session.text.delta", "session.reasoning.delta", "session.step.started":
            return true
        default:
            return false
        }
    }
}
