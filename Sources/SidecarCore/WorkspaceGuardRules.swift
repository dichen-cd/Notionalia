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
        "notion-fetch",
        "notion-search",
        "notion-memory-search",
        "notion-query-data-sources",
        "notion-get-comments",
        "notion-get-users",
        "notion-get-self",
    ]

    /// Fast local read-only tools exposed by the Notionalia OpenCode plugin.
    public static let localReadTools = [
        "notionalia_read_page",
        "notionalia_query_database",
        "notionalia_search_local",
        "notionalia_current_context",
    ]

    public static let managedAgentsMarker = "<!-- notionalia-managed-agents: v2 -->"
    public static let managedAgentsPrefix = "<!-- notionalia-managed-agents:"

    public static func workspaceAgentsMarkdown(server: String) -> String {
        """
        \(managedAgentsMarker)
        # Notionalia Workspace Instructions

        You are acting as the AI copilot inside **Notionalia**, a floating panel attached to the user's Notion Desktop window.

        ## Prompt Context Layers

        Notionalia deduplicates context across turns so follow-up messages stay lean:
        - `[page]`: current `title`, `pageID`, optional `collectionID` + `dataSourceURL` (`collection://…`), optional focused/anchored `blockID`, and `lastEdited`.
        - `[outline]`: heading hierarchy with exact `blockID`s (`H2 Section · <blockID>`), sent on turn 1 or after edits.
        - `[selection]`: text currently highlighted in Notion, with its resolved `blockID` (and whether it spans multiple blocks).
        - `[viewport]`: text currently visible on screen, sent only when it adds new information (long/scrolled page, uncached page, or unsaved edits not yet in `[document]`).
        - `[database]`: cached schema and recent rows (with each row's `pageID`) when viewing a database (sent on turn 1 or after updates).
        - `[document]`: full Markdown of short/medium pages (≤ 8,000 chars) on turn 1, after edits, or on manual Re-inject. For long pages (> 8,000 chars), `[document]` is omitted on turn 1 — call `notionalia_read_page(page_id)` on demand if you need sections outside `[outline]`/`[viewport]`.
        - `[attached]`: extra pages attached by the user via `@`.

        ## Tool Priority (Avoid Redundant `notion-search`)

        1. **Use provided context first**: if the answer is already in `[document]`, `[database]`, `[viewport]`, `[outline]`, or `[selection]` from this or an earlier turn, answer directly without redundant tool calls.
        2. **Fetch by ID, not search**: whenever you have a `pageID` or `blockID` (including long pages whose `[document]` was omitted), call `notionalia_read_page` (instant local cache) or `\(server)_notion-fetch` directly — **do not** call `notion-search` to rediscover an ID you already have.
        3. **Query databases directly**: for database views, use `[database]` or `notionalia_query_database`, or call `\(server)_notion-query-data-sources` with the provided `dataSourceURL` (`collection://…`).
        4. **Local search before remote search**: when looking up another page or note by keyword, try `notionalia_search_local` first; only fall back to `\(server)_notion-search` if the local cache does not have it.

        ## Modes & Writing Rules

        - **`plan` mode (read-only)**: all Notion writes are blocked server-side. Do not invoke write tools; propose clear drafts, outlines, or diffs directly in your response.
        - **`build` mode (read & write)**: Notion writes prompt the user with a preview card before applying. Make minimal, surgical edits targeting the specific `pageID` / `blockID` instead of rewriting unrelated sections.
        """
    }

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
        let remote = readTools.map { "        \"\(server)_\($0)\": \"allow\"" }
        let local = localReadTools.map { "        \"\($0)\": \"allow\"" }
        return (remote + local).joined(separator: ",\n")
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
