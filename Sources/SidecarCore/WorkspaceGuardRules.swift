import Foundation

/// The workspace guard: an OpenCode project config that exposes Notion MCP
/// tools individually (not inside Code Mode) and marks them `ask`, so a write
/// produces a permission request the panel can answer.
///
/// The content lives here, away from the file I/O in `WorkspaceGuard`, so the
/// rules can be tested without touching `~/.local/state`.
public enum WorkspaceGuardRules {
    /// The MCP server name Notion tools are expected under.
    public static let defaultServer = "notion"

    /// Tool names of the Notion reads the panel allows in both modes.
    public static let readTools = [
        "notion-fetch", "notion-search", "notion-memory-search",
    ]

    public static func content(server: String) -> String {
        """
        {
          "$schema": "https://opencode.ai/config.json",

          // Notionalia workspace guard:
          // Notion MCP tools run individually (not inside Code Mode), so writes
          // produce a permission request. The panel answers it and also sets
          // session-level rules: read-only denies writes server-side.
          "mcp": {
            "servers": {
              "\(server)": {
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
                "\(server)_*": "ask",
        \(permissionReadTools(server: server))
              }
            },
            "build": {
              "permission": {
                "\(server)_*": "ask",
        \(permissionReadTools(server: server))
              }
            }
          }
        }
        """
    }

    private static func permissionReadTools(server: String) -> String {
        readTools
            .map { "        \"\(server)_\($0)\": \"allow\"" }
            .joined(separator: ",\n")
    }

    /// Problems that would weaken the write lock. Empty means the guard is
    /// intact; anything else is shown as a panel banner and by `--doctor`.
    public static func issues(in text: String, server: String) -> [String] {
        guard let object = parse(text) else {
            return ["the file is not valid JSON/JSONC"]
        }
        var issues: [String] = []
        let mcp = (object["mcp"] as? [String: Any])?["servers"] as? [String: Any]
        if let entry = mcp?[server] as? [String: Any] {
            if (entry["codemode"] as? Bool) != false {
                issues.append("\(server) is not `codemode: false`, so Notion tools can run inside `execute`")
            }
        } else {
            issues.append("no MCP server named \"\(server)\"")
        }
        for agent in ["plan", "build"] {
            let permission = ((object["agent"] as? [String: Any])?[agent] as? [String: Any])?["permission"] as? [String: Any]
            if permission?["\(server)_*"] == nil {
                issues.append("agent \(agent) has no \"\(server)_*\" permission rule")
            }
        }
        return issues
    }

    public static func parse(_ text: String) -> [String: Any]? {
        let data = Data(stripComments(text).utf8)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Removes `//` line comments without touching string literals: the guard
    /// embeds a URL, and a naive strip would break it.
    public static func stripComments(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        var inString = false
        var escaped = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if inString {
                out.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
                index = text.index(after: index)
                continue
            }
            if character == "\"" {
                inString = true
                out.append(character)
                index = text.index(after: index)
                continue
            }
            if character == "/" {
                let next = text.index(after: index)
                if next < text.endIndex, text[next] == "/" {
                    while index < text.endIndex, text[index] != "\n" {
                        index = text.index(after: index)
                    }
                    continue
                }
            }
            out.append(character)
            index = text.index(after: index)
        }
        return out
    }
}
