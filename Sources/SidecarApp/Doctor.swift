import AppKit
import SidecarCore

/// `notionalia --doctor` and the menu's Diagnostics item: one place that answers
/// "why is this not working" without reading the log.
enum Doctor {
    struct Report {
        let lines: [String]
        let failures: Int
        let warnings: Int

        var text: String { lines.joined(separator: "\n") }
        var ok: Bool { failures == 0 }
    }

    @MainActor
    static func report(store: ConfigStore) async -> Report {
        var lines = ["Notionalia diagnostics"]
        var failures = 0
        var warnings = 0

        func row(_ name: String, _ state: String, _ detail: String) {
            let padded = name.padding(toLength: 14, withPad: " ", startingAt: 0)
            lines.append("  \(padded)\(state)  \(detail)")
        }

        // Config
        row("config", "ok", store.configURL.path)
        row("mcp server", "ok", store.config.mcpServer)

        // Workspace guard: the write lock depends on it.
        let guardIssues = WorkspaceGuard.issues(server: store.config.mcpServer)
        if guardIssues.isEmpty {
            row("workspace", "ok", WorkspaceGuard.fileURL.path)
        } else {
            failures += 1
            row("workspace", "FAIL", guardIssues.joined(separator: "; "))
        }

        // OpenCode service
        var client: OpenCodeClient?
        do {
            let created = try OpenCodeClient()
            client = created
            if await created.isReachable() {
                row("opencode", "ok", created.credentials.baseURL.absoluteString)
            } else {
                failures += 1
                row("opencode", "FAIL", "cannot reach \(created.credentials.baseURL.absoluteString); is `opencode serve` running?")
            }
        } catch {
            failures += 1
            row("opencode", "FAIL", error.localizedDescription)
        }

        // Notion MCP status for the configured server.
        if let client {
            let directory = PanelPaths.workspace
            do {
                let servers = try await client.mcpStatus(directory: directory)
                if let server = servers.first(where: { $0.name == store.config.mcpServer }) {
                    if server.status == "connected" {
                        row("mcp", "ok", "\(server.name) connected")
                    } else {
                        failures += 1
                        row("mcp", "FAIL", "\(server.name) \(server.status)\(server.error.map { ": \($0)" } ?? "")")
                    }
                } else {
                    failures += 1
                    let names = servers.map(\.name).joined(separator: ", ")
                    row("mcp", "FAIL", "no server named \"\(store.config.mcpServer)\"" + (names.isEmpty ? "" : " (have: \(names))"))
                }
            } catch {
                failures += 1
                row("mcp", "FAIL", "status check failed: \(error.localizedDescription)")
            }
        }

        // Notion's local cache
        let database = BlockStore.defaultDatabasePath
        if let attributes = try? FileManager.default.attributesOfItem(atPath: database),
           let size = attributes[.size] as? NSNumber {
            let bytes = ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)
            row("notion.db", "ok", "\(bytes) at \(database)")
        } else {
            failures += 1
            row("notion.db", "FAIL", "missing at \(database); open Notion once")
        }

        // Permissions and the app being read
        if AX.isTrusted {
            row("accessibility", "ok", "granted")
        } else {
            failures += 1
            row("accessibility", "FAIL", "grant Notionalia in System Settings → Privacy & Security → Accessibility")
        }
        let tracker = NotionTracker()
        if tracker.isRunning {
            row("notion app", "ok", "running (pid \(tracker.pid ?? 0))")
        } else {
            warnings += 1
            row("notion app", "warn", "not running")
        }

        lines.append("")
        lines.append("\(failures) failed, \(warnings) warning(s)")
        return Report(lines: lines, failures: failures, warnings: warnings)
    }
}
