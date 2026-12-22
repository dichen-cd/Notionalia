import Foundation

/// Classifies Notion MCP tool actions for the write guard.
///
/// The panel receives `permission.asked` events whose `action` is the tool name
/// (`<server>_notion-update-page` with Code Mode disabled). Reads are allowed
/// automatically; everything else, including unknown tools, is treated as a
/// write so a renamed tool cannot slip through.
public enum NotionToolPolicy {
    /// Verbs that only read. Deliberately conservative: `query` is read, but
    /// anything not listed here counts as a write.
    public static let readVerbs: Set<String> = [
        "search", "fetch", "get", "list", "query", "retrieve",
        "check", "read", "view", "find", "resolve", "describe",
    ]

    /// `true` for Notionalia's own fast local read-only plugin tools.
    public static func isLocalReadTool(_ action: String) -> Bool {
        let lowered = action.lowercased()
        return WorkspaceGuardRules.localReadTools.contains(lowered)
            || lowered.hasPrefix("notionalia_")
    }

    /// Matches the tool ids of the configured MCP server. `notion` is always
    /// accepted because Notion's own tool names start with it.
    public static func isNotionTool(_ action: String, server: String = WorkspaceGuardRules.defaultServer) -> Bool {
        let lowered = action.lowercased()
        if isLocalReadTool(lowered) { return false }
        let names = Set([server.lowercased(), WorkspaceGuardRules.defaultServer])
        return names.contains { lowered.hasPrefix("\($0)_") || lowered.hasPrefix("\($0)-") }
    }

    /// `true` when the tool only reads Notion data.
    public static func isRead(_ action: String, server: String = WorkspaceGuardRules.defaultServer) -> Bool {
        guard let verb = verb(of: action, server: server) else { return false }
        return readVerbs.contains(verb)
    }

    /// `true` for writes *and* for anything unrecognised.
    public static func isWrite(_ action: String, server: String = WorkspaceGuardRules.defaultServer) -> Bool {
        !isRead(action, server: server)
    }

    /// `notion_notion-update-page` → `notion-update-page`, for permission cards.
    public static func displayName(_ action: String, server: String = WorkspaceGuardRules.defaultServer) -> String {
        let prefix = "\(server.lowercased())_"
        guard action.lowercased().hasPrefix(prefix) else { return action }
        return String(action.dropFirst(prefix.count))
    }

    /// The leading operation verb: `notion_notion-update-page` → `update`,
    /// `notion_search` → `search`. A custom server name
    /// (`my-notion_notion-update-page`) is stripped the same way.
    public static func verb(of action: String, server: String = WorkspaceGuardRules.defaultServer) -> String? {
        var name = action.lowercased()
        var prefixes = ["\(server.lowercased())_", "\(server.lowercased())-"]
        if server.lowercased() != WorkspaceGuardRules.defaultServer {
            // The tool id itself (`notion-fetch`) still carries Notion's prefix.
            prefixes += ["\(WorkspaceGuardRules.defaultServer)_", "\(WorkspaceGuardRules.defaultServer)-"]
        }
        var stripped = true
        while stripped {
            stripped = false
            for prefix in prefixes where name.hasPrefix(prefix) {
                name.removeFirst(prefix.count)
                stripped = true
            }
        }
        let tokens = name
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        return tokens.first { $0 != WorkspaceGuardRules.defaultServer }
    }
}
