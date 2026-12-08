import Foundation

// MARK: - Notion virtual state

public struct VirtualTab {
    public let id: String
    public let url: String
    public let title: String
    public let isLoaded: Bool
}

public struct VirtualState {
    public let spaceID: String?
    public let userID: String?
    public let activeTabID: String?
    public let tabs: [VirtualTab]

    public static var defaultPath: String {
        NSHomeDirectory() + "/Library/Application Support/Notion/virtual-state.json"
    }

    public static func load(path: String = defaultPath) -> VirtualState? {
        guard let data = FileManager.default.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let history = root["history"] as? [String: Any],
              let restoration = history["appRestorationState"] as? [String: Any],
              let windows = restoration["windows"] as? [Any],
              let first = windows.first as? [String: Any],
              let snapshot = first["virtualTabSnapshot"] as? [String: Any] else {
            return nil
        }

        var tabs: [VirtualTab] = []
        for item in (snapshot["tabs"] as? [Any] ?? []) {
            guard let t = item as? [String: Any] else { continue }
            tabs.append(VirtualTab(
                id: t["tabId"] as? String ?? "",
                url: t["url"] as? String ?? "",
                title: t["title"] as? String ?? "",
                isLoaded: (t["isLoaded"] as? Bool) ?? false
            ))
        }

        return VirtualState(
            spaceID: snapshot["spaceId"] as? String,
            userID: snapshot["userId"] as? String,
            activeTabID: snapshot["activeTabId"] as? String,
            tabs: tabs
        )
    }

    public var activeTab: VirtualTab? {
        if let activeTabID, let t = tabs.first(where: { $0.id == activeTabID }) { return t }
        return tabs.last
    }

    /// `/p/<workspace>/<32hex>` → dashed UUID.
    public static func pageID(fromURL url: String) -> String? {
        guard let range = url.range(of: "/p/") else { return nil }
        let rest = url[range.upperBound...]
        let parts = rest.split(separator: "/")
        guard let last = parts.last else { return nil }
        return normalizePageID(String(last))
    }

    public static func normalizePageID(_ raw: String) -> String? {
        let hex = raw.replacingOccurrences(of: "-", with: "")
        guard hex.count == 32, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        let chars = Array(hex)
        func slice(_ a: Int, _ b: Int) -> String { String(chars[a..<b]) }
        return [slice(0, 8), slice(8, 12), slice(12, 16), slice(16, 20), slice(20, 32)]
            .joined(separator: "-")
    }
}

// MARK: - Block store

public final class BlockStore {
    public static var defaultDatabasePath: String {
        NSHomeDirectory() + "/Library/Application Support/Notion/notion.db"
    }

    public let blocks: [String: Block]
    public let childrenByParent: [String: [String]]
    public let loadMS: Double
    public let userID: String?
    /// `PRAGMA user_version` of notion.db at load time.
    public let schemaVersion: Int

    /// The schema this renderer was written against. A different version is
    /// treated as "format changed": identity still works, body rendering is
    /// skipped in favour of AX text.
    public static let supportedSchemaVersion = 134

    private let db: SQLiteConnection

    private var titleCache: [String: String] = [:]
    private var segmentsCache: [String: [RichText.Segment]] = [:]
    private var pagesByTitle: [String: [String]] = [:]
    private var pagesByNormalizedTitle: [String: [String]] = [:]
    private var collectionsByNormalizedTitle: [String: [String]] = [:]

    public init(databasePath: String = defaultDatabasePath, userID: String? = nil) throws {
        let started = Date()
        let db = try SQLiteConnection(path: databasePath)
        let schemaVersion = (try? db.query("pragma user_version", []) {
            $0.int("user_version") ?? 0
        }.first) ?? 0

        let columns = "id, type, space_id, meta_user_id, properties, format, content, parent_id, last_edited_time"
        let sql: String
        let binds: [String?]
        if let userID {
            sql = "select \(columns) from block where alive=1 and meta_user_id=? order by rowid"
            binds = [userID]
        } else {
            sql = "select \(columns) from block where alive=1 order by rowid"
            binds = []
        }

        let rows = try db.query(sql, binds) { row -> Block in
            Block(
                id: row.string("id") ?? "",
                type: row.string("type") ?? "",
                spaceID: row.string("space_id") ?? "",
                metaUserID: row.string("meta_user_id") ?? "",
                properties: row.string("properties"),
                format: row.string("format"),
                content: row.string("content"),
                parentID: row.string("parent_id"),
                lastEdited: row.double("last_edited_time") ?? 0
            )
        }

        var byID: [String: Block] = [:]
        byID.reserveCapacity(rows.count)
        var childMap: [String: [String]] = [:]
        for b in rows {
            byID[b.id] = b
            if let parent = b.parentID {
                childMap[parent, default: []].append(b.id)
            }
        }

        self.blocks = byID
        self.childrenByParent = childMap
        self.loadMS = Date().timeIntervalSince(started) * 1000
        self.db = db
        self.userID = userID
        self.schemaVersion = schemaVersion

        // Collections (databases) are not `page` blocks; a window titled after a
        // database must not fall back to whatever page the active tab shows.
        let collectionRows = (try? db.query("select id, name from collection where alive=1", []) {
            row -> (String, String) in
            (row.string("id") ?? "", Self.collectionName(row.string("name")))
        }) ?? []
        for (id, name) in collectionRows where !id.isEmpty && !name.isEmpty {
            collectionsByNormalizedTitle[Self.normalizeTitle(name), default: []].append(id)
        }

        // Index pages by title.
        for b in rows where b.type == "page" {
            let title = titleText(of: b)
            guard !title.isEmpty else { continue }
            pagesByTitle[title, default: []].append(b.id)
            pagesByNormalizedTitle[Self.normalizeTitle(title), default: []].append(b.id)
        }
    }

    // MARK: Lookups

    public func findPages(title: String) -> [String] {
        if let exact = pagesByTitle[title] { return exact }
        return pagesByNormalizedTitle[Self.normalizeTitle(title)] ?? []
    }

    /// Snapshot of the page-title index for UI search (title -> page IDs).
    public var pagesByTitleSnapshot: [String: [String]] { pagesByTitle }

    public func findCollections(title: String) -> [String] {
        collectionsByNormalizedTitle[Self.normalizeTitle(title)] ?? []
    }

    public func pageIDs(forExactTitle title: String) -> [String] {
        pagesByTitle[title] ?? []
    }

    public func block(_ id: String) -> Block? { blocks[id] }

    public func titleText(of block: Block) -> String {
        if let cached = titleCache[block.id] { return cached }
        let text = RichText.plainText(segments(of: block), pageTitle: { [weak self] id in
            self?.pageTitle(id)
        })
        titleCache[block.id] = text
        return text
    }

    public func pageTitle(_ pageID: String) -> String? {
        guard let b = blocks[pageID], b.type == "page" else { return nil }
        let t = titleText(of: b)
        return t.isEmpty ? nil : t
    }

    public func segments(of block: Block, key: String = "title") -> [RichText.Segment] {
        let cacheKey = block.id + "|" + key
        if let cached = segmentsCache[cacheKey] { return cached }
        let segs = RichText.segments(fromProperties: block.properties, key: key)
        segmentsCache[cacheKey] = segs
        return segs
    }

    public func plainText(of block: Block, key: String = "title") -> String {
        RichText.plainText(segments(of: block, key: key), pageTitle: { [weak self] id in
            self?.pageTitle(id)
        })
    }

    public func markdownText(of block: Block, key: String = "title") -> String {
        RichText.markdown(segments(of: block, key: key), pageTitle: { [weak self] id in
            self?.pageTitle(id)
        })
    }

    public func orderedChildren(of block: Block) -> [String] {
        if let content = block.content, let data = content.data(using: .utf8),
           let ids = try? JSONSerialization.jsonObject(with: data) as? [String], !ids.isEmpty {
            return ids
        }
        return childrenByParent[block.id] ?? []
    }

    public func mostRecentUserID() throws -> String? {
        let db = try SQLiteConnection(path: Self.defaultDatabasePath)
        return try db.query(
            "select meta_user_id from block where alive=1 order by meta_last_access_timestamp desc limit 1"
        ) { $0.string("meta_user_id") }.first ?? nil
    }

    // MARK: Text matching

    /// Candidate narrowing in SQLite: `instr` on the raw properties JSON is
    /// ~10x faster than scanning 48k Swift strings, and returns the same rows
    /// for single-line selections.
    public func candidateIDs(containing probe: String, limit: Int = 4000) -> [String] {
        guard !probe.isEmpty else { return [] }
        let sql: String
        let binds: [String?]
        if let userID {
            sql = """
            select id from block
            where alive=1 and meta_user_id=? and type!='page'
              and instr(properties, ?)>0
            limit \(limit)
            """
            binds = [userID, probe]
        } else {
            sql = """
            select id from block
            where alive=1 and type!='page' and instr(properties, ?)>0
            limit \(limit)
            """
            binds = [probe]
        }
        return (try? db.query(sql, binds) { $0.string("id") ?? "" }.filter { !$0.isEmpty }) ?? []
    }

    public static func normalizeForMatch(_ s: String) -> String {
        var text = s.replacingOccurrences(of: "\u{200b}", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: " ")

        // Notion can put Markdown on the plain-text pasteboard (emphasis, code,
        // links, list markers). Strip it for matching only.
        text = text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)",
                                         with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?m)^\\s{0,6}(#{1,6}|[-*+]|\\d+\\.)\\s+",
                                         with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?m)^\\s{0,6}>\\s*",
                                         with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func normalizeTitle(_ s: String) -> String {
        normalizeForMatch(s)
    }

    /// `collection.name` is Notion rich text: `[["Title"],[" — note"]]`.
    static func collectionName(_ raw: String?) -> String {
        guard let raw, let data = raw.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return "" }
        var text = ""
        for row in rows {
            guard let parts = row as? [Any], let chunk = parts.first as? String else { continue }
            text += chunk
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
