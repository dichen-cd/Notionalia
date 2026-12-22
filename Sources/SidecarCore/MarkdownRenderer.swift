import Foundation

public final class MarkdownRenderer {
    private let store: BlockStore
    private let maxChars: Int

    public init(store: BlockStore, maxChars: Int = 60_000) {
        self.store = store
        self.maxChars = maxChars
    }

    /// Headings only: no inline text rendering, no size cap.
    public func outline(pageID: String, limit: Int = 200) -> String {
        store.ensureSubtreeLoaded(pageID: pageID)
        guard let page = store.block(pageID) else { return "" }
        var lines: [String] = []
        var visited = 0
        func walk(_ id: String, depth: Int) {
            guard visited < limit, let b = store.block(id) else { return }
            visited += 1
            let level: Int?
            switch b.type {
            case "header": level = 1
            case "sub_header": level = 2
            case "sub_sub_header": level = 3
            case "header_4": level = 4
            default: level = nil
            }
            if let level {
                let pad = String(repeating: "  ", count: max(0, min(level - 1, 4)))
                let text = store.plainText(of: b).trimmingCharacters(in: .whitespaces)
                lines.append("\(pad)H\(level) \(text) · \(b.id)")
            }
            for child in store.orderedChildren(of: b) {
                walk(child, depth: depth + 1)
            }
        }
        for child in store.orderedChildren(of: page) {
            walk(child, depth: 1)
        }
        return lines.joined(separator: "\n")
    }

    public func render(pageID: String) -> RenderedDocument {
        store.ensureSubtreeLoaded(pageID: pageID)
        guard let page = store.block(pageID) else {
            return RenderedDocument(markdown: "", blockCount: 0, truncated: false, outline: "")
        }

        var lines: [String] = []
        var chars = 0
        var truncated = false
        var seen = Set<String>()
        var visited = 0

        let title = store.titleText(of: page)
        if !title.isEmpty {
            lines.append("# " + title)
            chars += title.count + 2
        }

        func append(_ line: String) -> Bool {
            if chars + line.count + 1 > maxChars {
                truncated = true
                return false
            }
            lines.append(line)
            chars += line.count + 1
            return true
        }

        func walk(_ id: String, depth: Int, number: Int = 1) {
            guard !truncated, !seen.contains(id), seen.count < 50_000 else { return }
            seen.insert(id)
            guard let b = store.block(id) else { return }
            visited += 1

            let pad = String(repeating: "  ", count: min(depth, 10))
            let text = store.markdownText(of: b)
            let plain = store.plainText(of: b)

            var line: String?
            var childDepth = depth

            switch b.type {
            case "page":
                // A child page: link it, never inline its whole body.
                let name = plain.isEmpty ? "Untitled" : plain
                line = "\(pad)[[page: \(name)|\(b.id)]]"
                return

            case "header":
                line = "# " + text
            case "sub_header":
                line = "## " + text
            case "sub_sub_header":
                line = "### " + text
            case "header_4":
                line = "#### " + text
            case "text":
                if !text.isEmpty { line = text }
            case "bulleted_list":
                line = "\(pad)- " + text
                childDepth = depth + 1
            case "numbered_list":
                line = "\(pad)\(number). " + text
                childDepth = depth + 1
            case "to_do":
                let checked = RichText.field(b.properties, "checked") == "Yes"
                line = "\(pad)- " + (checked ? "[x] " : "[ ] ") + text
                childDepth = depth + 1
            case "quote":
                line = "\(pad)> " + text
                childDepth = depth + 1
            case "callout":
                line = "\(pad)> " + text
                childDepth = depth + 1
            case "toggle":
                line = "\(pad)- " + text
                childDepth = depth + 1
            case "divider":
                line = "---"
            case "code":
                let langs = RichText.field(b.properties, "language") ?? ""
                let lang = langs.split(separator: " ").first.map(String.init)?.lowercased() ?? ""
                let fence = plain.contains("```") ? "~~~~" : "```"
                line = "\(fence)\(lang)\n\(plain)\n\(fence)"
            case "equation":
                line = "$$\n\(plain)\n$$"
            case "table":
                renderTable(b, depth: depth, append: append)
            case "table_row":
                break // handled by the table
            case "image":
                let src = RichText.field(b.properties, "source") ?? ""
                let caption = plain
                line = caption.isEmpty ? "![image](\(src))" : "![\(caption)](\(src))"
            case "video", "file", "pdf", "embed":
                let src = RichText.field(b.properties, "source")
                    ?? RichText.field(b.properties, "link") ?? ""
                line = "[[\(b.type): \(src)]]"
            case "bookmark":
                let link = RichText.field(b.properties, "link") ?? ""
                let name = RichText.field(b.properties, "title") ?? link
                line = "[\(name)](\(link))"
            case "collection_view":
                if let collID = b.collectionID, !collID.isEmpty {
                    let name = store.collectionName(collID)
                    let label = name.map { "database view: \($0)" } ?? "database view"
                    line = "[[\(label)|collection://\(collID)]]"
                } else {
                    line = "[[database view|\(b.id)]]"
                }
            case "collection_view_page":
                let name = plain.isEmpty
                    ? (b.collectionID.flatMap { store.collectionName($0) } ?? b.id)
                    : plain
                if let collID = b.collectionID, !collID.isEmpty {
                    line = "[[database: \(name)|\(b.id)|collection://\(collID)]]"
                } else {
                    line = "[[database: \(name)|\(b.id)]]"
                }
            case "transclusion_reference", "transclusion_container", "alias":
                line = "[[\(b.type)]]"
            case "table_of_contents":
                line = nil
            case "column", "column_list":
                line = nil
            case "external_object_instance", "maps", "tweet", "gist", "transcription", "ai_block":
                if !text.isEmpty { line = text }
            case "personal_home_page":
                line = nil
            default:
                if !text.isEmpty { line = text }
            }

            if let line, !line.isEmpty {
                guard append(line) else { return }
            }

            var numbered = 0
            for child in store.orderedChildren(of: b) {
                if store.block(child)?.type == "numbered_list" {
                    numbered += 1
                } else {
                    numbered = 0
                }
                walk(child, depth: childDepth, number: numbered)
                if truncated { return }
            }
        }

        var numbered = 0
        for child in store.orderedChildren(of: page) {
            if store.block(child)?.type == "numbered_list" {
                numbered += 1
            } else {
                numbered = 0
            }
            walk(child, depth: 0, number: numbered)
            if truncated { break }
        }

        return RenderedDocument(markdown: lines.joined(separator: "\n"),
                                blockCount: visited,
                                truncated: truncated,
                                outline: outline(pageID: pageID))
    }

    // MARK: Tables

    private func renderTable(_ table: Block, depth: Int,
                             append: (String) -> Bool) {
        var columnOrder: [String] = []
        var header = false
        if let format = table.format, let data = format.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            columnOrder = obj["table_block_column_order"] as? [String] ?? []
            header = (obj["table_block_column_header"] as? Bool) ?? false
        }

        let rows = store.orderedChildren(of: table).compactMap { store.block($0) }
            .filter { $0.type == "table_row" }
        guard !rows.isEmpty else {
            _ = append("[table]")
            return
        }

        // If the format has no order, fall back to the union of row keys in JSON order.
        if columnOrder.isEmpty {
            for row in rows {
                guard let props = row.properties, let data = props.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                for key in obj.keys where !columnOrder.contains(key) { columnOrder.append(key) }
            }
        }

        func cells(_ row: Block) -> [String] {
            guard let props = row.properties, let data = props.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return Array(repeating: "", count: columnOrder.count)
            }
            return columnOrder.map { col in
                let raw = obj[col] as? [Any] ?? []
                let segs = RichText.segments(fromRaw: raw)
                return RichText.markdown(segs, pageTitle: { [weak self] id in
                    self?.store.pageTitle(id)
                })
                .replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\n", with: "<br>")
            }
        }

        var out: [String] = []
        for (i, row) in rows.enumerated() {
            let c = cells(row)
            out.append("| " + c.joined(separator: " | ") + " |")
            if i == 0 && header {
                out.append("| " + Array(repeating: "---", count: columnOrder.count).joined(separator: " | ") + " |")
            }
        }
        _ = append(out.joined(separator: "\n"))
    }
}
