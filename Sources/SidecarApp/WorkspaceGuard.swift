import Foundation

/// Writes the OpenCode workspace guard on first launch. The file is created
/// once and never overwritten, so users can tune it.
enum WorkspaceGuard {
    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/notionalia/workspace/opencode.jsonc")
    }

    static var legacyFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/sidecar/workspace/opencode.jsonc")
    }

    static let content = """
    {
      "$schema": "https://opencode.ai/config.json",

      // Notionalia workspace guard:
      // Notion MCP tools run individually (not inside Code Mode), so writes
      // produce a permission request. The panel answers it and also sets
      // session-level rules: read-only denies writes server-side.
      "mcp": {
        "servers": {
          "notion": {
            "type": "remote",
            "url": "https://mcp.notion.com/mcp",
            "codemode": false,
            "timeout": { "startup": 30000 }
          }
        }
      },

      "agent": {
        "plan": {
          "permission": {
            "notion_*": "ask",
            "notion_notion-fetch": "allow",
            "notion_notion-search": "allow",
            "notion_notion-memory-search": "allow"
          }
        },
        "build": {
          "permission": {
            "notion_*": "ask",
            "notion_notion-fetch": "allow",
            "notion_notion-search": "allow",
            "notion_notion-memory-search": "allow"
          }
        }
      }
    }
    """

    static func ensure() {
        let manager = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        if !manager.fileExists(atPath: fileURL.path),
           manager.fileExists(atPath: legacyFileURL.path) {
            try? manager.copyItem(at: legacyFileURL, to: fileURL)
            Log.write("workspace: migrated guard from \(legacyFileURL.path)")
            return
        }
        guard !manager.fileExists(atPath: fileURL.path) else { return }
        try? content.write(to: fileURL, atomically: true, encoding: .utf8)
        Log.write("workspace: wrote guard \(fileURL.path)")
    }
}
