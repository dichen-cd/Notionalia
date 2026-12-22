import Foundation

/// Structured summary of a pending tool permission request (especially Notion
/// MCP writes) so the panel can render a diff/preview card before applying.
public struct WritePreview: Sendable, Equatable {
    public let headline: String
    public let detailLines: [String]
    public let isNotionWrite: Bool

    public init(headline: String, detailLines: [String], isNotionWrite: Bool) {
        self.headline = headline
        self.detailLines = detailLines
        self.isNotionWrite = isNotionWrite
    }

    public var previewText: String {
        detailLines.joined(separator: "\n")
    }
}

public enum WritePreviewFormatter {
    public static func format(action: String,
                              input: [String: Any]?,
                              server: String = WorkspaceGuardRules.defaultServer) -> WritePreview {
        let display = NotionToolPolicy.displayName(action, server: server)
        let isNotion = NotionToolPolicy.isNotionTool(action, server: server)
            && NotionToolPolicy.isWrite(action, server: server)
        guard let input, !input.isEmpty else {
            return WritePreview(headline: display, detailLines: [], isNotionWrite: isNotion)
        }

        // Notion MCP tools sometimes wrap arguments under `data`.
        let body = (input["data"] as? [String: Any]) ?? input
        let lower = display.lowercased()

        if lower.contains("update-page") {
            return formatUpdatePage(display: display, body: body, isNotion: isNotion)
        }
        if lower.contains("create-pages") || lower.contains("create-page") {
            return formatCreatePages(display: display, body: body, isNotion: isNotion)
        }
        if lower.contains("comment") {
            return formatComment(display: display, body: body, isNotion: isNotion)
        }
        if lower.contains("move-page") {
            return formatMovePages(display: display, body: body, isNotion: isNotion)
        }

        return formatGeneric(display: display, body: body, isNotion: isNotion)
    }

    private static func formatUpdatePage(display: String, body: [String: Any], isNotion: Bool) -> WritePreview {
        let pageID = (body["page_id"] as? String).map(shortID)
        let command = (body["command"] as? String) ?? "update"
        var headline = "Update page"
        if let pageID { headline += " · \(pageID)" }
        if command != "update" { headline += " (\(command))" }

        var lines: [String] = []

        if let updates = body["content_updates"] as? [[String: Any]], !updates.isEmpty {
            for item in updates.prefix(4) {
                if let old = item["old_str"] as? String, !old.isEmpty {
                    lines.append(contentsOf: diffLines(prefix: "- ", text: old, maxLines: 3))
                }
                if let new = item["new_str"] as? String, !new.isEmpty {
                    lines.append(contentsOf: diffLines(prefix: "+ ", text: new, maxLines: 3))
                }
            }
        }
        if let old = body["selection_with_ellipsis"] as? String, !old.isEmpty {
            lines.append(contentsOf: diffLines(prefix: "- ", text: old, maxLines: 3))
        }
        if let new = (body["new_str"] as? String) ?? (body["new_content"] as? String), !new.isEmpty {
            lines.append(contentsOf: diffLines(prefix: "+ ", text: new, maxLines: 4))
        }
        if let props = body["properties"] as? [String: Any], !props.isEmpty {
            for key in props.keys.sorted().prefix(5) {
                let val = stringify(props[key])
                lines.append("~ \(key): \(truncate(val, max: 90))")
            }
        }
        if lines.isEmpty {
            lines = genericLines(body)
        }
        return WritePreview(headline: headline, detailLines: Array(lines.prefix(12)), isNotionWrite: isNotion)
    }

    private static func formatCreatePages(display: String, body: [String: Any], isNotion: Bool) -> WritePreview {
        let pages = body["pages"] as? [[String: Any]] ?? []
        var headline = pages.count > 1 ? "Create \(pages.count) pages" : "Create page"
        if let parent = body["parent"] as? [String: Any] {
            if let pid = parent["page_id"] as? String {
                headline += " under \(shortID(pid))"
            } else if let dsid = (parent["data_source_id"] as? String) ?? (parent["database_id"] as? String) {
                headline += " in db \(shortID(dsid))"
            }
        }

        var lines: [String] = []
        for page in pages.prefix(3) {
            if let props = page["properties"] as? [String: Any],
               let title = (props["title"] as? String) ?? (props["Name"] as? String),
               !title.isEmpty {
                lines.append("+ Title: \(truncate(title, max: 90))")
            }
            if let content = page["content"] as? String, !content.isEmpty {
                lines.append(contentsOf: diffLines(prefix: "+ ", text: content, maxLines: 3))
            }
        }
        if lines.isEmpty { lines = genericLines(body) }
        return WritePreview(headline: headline, detailLines: Array(lines.prefix(10)), isNotionWrite: isNotion)
    }

    private static func formatComment(display: String, body: [String: Any], isNotion: Bool) -> WritePreview {
        var headline = "Add comment"
        if let pid = body["page_id"] as? String {
            headline += " · \(shortID(pid))"
        }
        var lines: [String] = []
        if let text = (body["text"] as? String) ?? (body["content"] as? String), !text.isEmpty {
            lines.append(contentsOf: diffLines(prefix: "+ ", text: text, maxLines: 4))
        } else if let rich = body["rich_text"] as? [[String: Any]] {
            let joined = rich.compactMap { ($0["text"] as? [String: Any])?["content"] as? String }.joined()
            if !joined.isEmpty {
                lines.append(contentsOf: diffLines(prefix: "+ ", text: joined, maxLines: 4))
            }
        }
        if lines.isEmpty { lines = genericLines(body) }
        return WritePreview(headline: headline, detailLines: Array(lines.prefix(8)), isNotionWrite: isNotion)
    }

    private static func formatMovePages(display: String, body: [String: Any], isNotion: Bool) -> WritePreview {
        let ids = (body["page_or_database_ids"] as? [String]) ?? []
        let headline = ids.count > 1 ? "Move \(ids.count) pages" : "Move page"
        var lines: [String] = []
        if !ids.isEmpty {
            lines.append("pages: " + ids.prefix(3).map(shortID).joined(separator: ", "))
        }
        if let parent = body["new_parent"] as? [String: Any] {
            lines.append("→ " + genericLines(parent).joined(separator: ", "))
        }
        if lines.isEmpty { lines = genericLines(body) }
        return WritePreview(headline: headline, detailLines: Array(lines.prefix(6)), isNotionWrite: isNotion)
    }

    private static func formatGeneric(display: String, body: [String: Any], isNotion: Bool) -> WritePreview {
        WritePreview(headline: display,
                     detailLines: Array(genericLines(body).prefix(8)),
                     isNotionWrite: isNotion)
    }

    private static func genericLines(_ dict: [String: Any]) -> [String] {
        dict.keys.sorted().prefix(6).map { key in
            "\(key): \(truncate(stringify(dict[key]), max: 90))"
        }
    }

    private static func diffLines(prefix: String, text: String, maxLines: Int) -> [String] {
        let raw = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var out = raw.prefix(maxLines).map { prefix + truncate($0, max: 95) }
        if raw.count > maxLines {
            out.append(prefix + "… (+\(raw.count - maxLines) more line\(raw.count - maxLines == 1 ? "" : "s"))")
        }
        return out
    }

    private static func shortID(_ raw: String) -> String {
        let clean = raw.replacingOccurrences(of: "collection://", with: "")
        return String(clean.prefix(8))
    }

    private static func truncate(_ s: String, max: Int) -> String {
        let flat = s.replacingOccurrences(of: "\n", with: " ")
        guard flat.count > max else { return flat }
        return String(flat.prefix(max - 1)) + "…"
    }

    private static func stringify(_ value: Any?) -> String {
        guard let value else { return "null" }
        if let s = value as? String { return s }
        if let b = value as? Bool { return b ? "true" : "false" }
        if let n = value as? NSNumber { return n.stringValue }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            return json
        }
        return String(describing: value)
    }
}
