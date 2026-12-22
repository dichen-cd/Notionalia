import Foundation
import SidecarCore

/// Owns `~/.local/state/notionalia/workspace/opencode.jsonc`.
///
/// The file is created once and never overwritten silently: users may tune it.
/// Because the write lock depends on it, the app validates it at launch and
/// offers a repair (which keeps a timestamped backup) when it drifted.
enum WorkspaceGuard {
    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/notionalia/workspace/opencode.jsonc")
    }

    static var agentsFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/notionalia/workspace/AGENTS.md")
    }

    static var legacyFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/sidecar/workspace/opencode.jsonc")
    }

    static func ensure(server: String) {
        let manager = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        ensureInstructions(server: server)
        if !manager.fileExists(atPath: fileURL.path),
           manager.fileExists(atPath: legacyFileURL.path) {
            try? manager.copyItem(at: legacyFileURL, to: fileURL)
            Log.write("workspace: migrated guard from \(legacyFileURL.path)")
            return
        }
        guard !manager.fileExists(atPath: fileURL.path) else { return }
        try? WorkspaceGuardRules.content(server: server)
            .write(to: fileURL, atomically: true, encoding: .utf8)
        Log.write("workspace: wrote guard \(fileURL.path) server=\(server)")
    }

    /// Writes `~/.local/state/notionalia/workspace/AGENTS.md` on first run and
    /// keeps it current when it still carries the managed marker (so user-owned
    /// edits without the marker are never clobbered).
    static func ensureInstructions(server: String) {
        let manager = FileManager.default
        let expected = WorkspaceGuardRules.workspaceAgentsMarkdown(server: server)
        if manager.fileExists(atPath: agentsFileURL.path),
           let existing = try? String(contentsOf: agentsFileURL, encoding: .utf8) {
            guard existing.contains(WorkspaceGuardRules.managedAgentsPrefix),
                  existing != expected else { return }
        }
        try? expected.write(to: agentsFileURL, atomically: true, encoding: .utf8)
        Log.write("workspace: synced instructions \(agentsFileURL.path)")
    }

    /// Problems with the on-disk guard, or an empty array when it is intact.
    static func issues(server: String) -> [String] {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return ["\(fileURL.path) is missing"]
        }
        return WorkspaceGuardRules.issues(in: text, server: server)
    }

    /// Rewrites the guard for `server`, keeping the old file as
    /// `opencode.jsonc.bak-<timestamp>`. Returns the issues that remain.
    @discardableResult
    static func repair(server: String) -> [String] {
        let manager = FileManager.default
        if manager.fileExists(atPath: fileURL.path) {
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("opencode.jsonc.bak-\(stamp)")
            try? manager.removeItem(at: backup)
            try? manager.copyItem(at: fileURL, to: backup)
            Log.write("workspace: backed up guard to \(backup.lastPathComponent)")
        }
        try? manager.createDirectory(at: fileURL.deletingLastPathComponent(),
                                     withIntermediateDirectories: true)
        try? WorkspaceGuardRules.content(server: server)
            .write(to: fileURL, atomically: true, encoding: .utf8)
        ensureInstructions(server: server)
        let remaining = issues(server: server)
        Log.write("workspace: repaired guard server=\(server) remaining=\(remaining.count)")
        return remaining
    }
}
