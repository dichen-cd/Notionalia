import Foundation

/// Classifies Notion MCP tool actions for the write guard.
///
/// The panel receives `permission.asked` events whose `action` is the tool name
/// (`notion_notion-update-page` with Code Mode disabled). Reads are allowed
/// automatically; everything else, including unknown tools, is treated as a
/// write so a renamed tool cannot slip through.
public enum NotionToolPolicy {
    /// Verbs that only read. Deliberately conservative: `query` is read, but
    /// anything not listed here counts as a write.
    public static let readVerbs: Set<String> = [
        "search", "fetch", "get", "list", "query", "retrieve",
        "check", "read", "view", "find", "resolve",
    ]

    public static func isNotionTool(_ action: String) -> Bool {
        action.hasPrefix("notion_") || action.hasPrefix("notion-")
    }

    /// `true` when the tool only reads Notion data.
    public static func isRead(_ action: String) -> Bool {
        guard let verb = verb(of: action) else { return false }
        return readVerbs.contains(verb)
    }

    /// `true` for writes *and* for anything unrecognised.
    public static func isWrite(_ action: String) -> Bool {
        !isRead(action)
    }

    /// The leading operation verb: `notion_notion-update-page` → `update`,
    /// `notion_search` → `search`.
    public static func verb(of action: String) -> String? {
        var name = action.lowercased()
        for prefix in ["notion_", "notion-"] {
            while name.hasPrefix(prefix) {
                name.removeFirst(prefix.count)
            }
        }
        let tokens = name
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        return tokens.first { $0 != "notion" }
    }
}
