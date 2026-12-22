import Foundation

// MARK: - Notion virtual state

public struct VirtualTab: Sendable, Equatable {
    public let id: String
    public let url: String
    public let title: String
    public let isLoaded: Bool

    public init(id: String, url: String, title: String, isLoaded: Bool) {
        self.id = id
        self.url = url
        self.title = title
        self.isLoaded = isLoaded
    }
}

public struct ParsedNotionURL: Sendable, Equatable {
    public let pathPageID: String?
    public let peekPageID: String?
    public let blockID: String?

    /// The page the user is actually looking at: a side/center peek (`?p=`)
    /// overrides the underlying database/page path.
    public var pageID: String? { peekPageID ?? pathPageID }
}

public struct VirtualState: Sendable {
    public let spaceID: String?
    public let userID: String?
    public let activeTabID: String?
    public let tabs: [VirtualTab]
    /// Active tabs across all restored Notion windows (first window first).
    public let activeTabs: [VirtualTab]
    /// All tabs across all restored Notion windows.
    public let allTabs: [VirtualTab]

    public init(spaceID: String? = nil, userID: String? = nil, activeTabID: String? = nil,
                tabs: [VirtualTab] = [], activeTabs: [VirtualTab]? = nil,
                allTabs: [VirtualTab]? = nil) {
        self.spaceID = spaceID
        self.userID = userID
        self.activeTabID = activeTabID
        self.tabs = tabs
        if let activeTabs {
            self.activeTabs = activeTabs
        } else if let activeTabID, let t = tabs.first(where: { $0.id == activeTabID }) {
            self.activeTabs = [t]
        } else if let last = tabs.last {
            self.activeTabs = [last]
        } else {
            self.activeTabs = []
        }
        self.allTabs = allTabs ?? tabs
    }

    public static var defaultPath: String {
        NSHomeDirectory() + "/Library/Application Support/Notion/virtual-state.json"
    }

    public static func load(path: String = defaultPath) -> VirtualState? {
        guard let data = FileManager.default.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let history = root["history"] as? [String: Any],
              let restoration = history["appRestorationState"] as? [String: Any],
              let windows = restoration["windows"] as? [Any],
              !windows.isEmpty else {
            return nil
        }

        var firstSpaceID: String?
        var firstUserID: String?
        var firstActiveTabID: String?
        var firstTabs: [VirtualTab] = []
        var activeTabs: [VirtualTab] = []
        var allTabs: [VirtualTab] = []
        var sawFirst = false

        for item in windows {
            guard let win = item as? [String: Any],
                  let snapshot = win["virtualTabSnapshot"] as? [String: Any] else { continue }
            var windowTabs: [VirtualTab] = []
            for rawTab in (snapshot["tabs"] as? [Any] ?? []) {
                guard let t = rawTab as? [String: Any] else { continue }
                windowTabs.append(VirtualTab(
                    id: t["tabId"] as? String ?? "",
                    url: t["url"] as? String ?? "",
                    title: t["title"] as? String ?? "",
                    isLoaded: (t["isLoaded"] as? Bool) ?? false
                ))
            }
            let activeID = snapshot["activeTabId"] as? String
            if !sawFirst {
                sawFirst = true
                firstSpaceID = snapshot["spaceId"] as? String
                firstUserID = snapshot["userId"] as? String
                firstActiveTabID = activeID
                firstTabs = windowTabs
            }
            if let activeID, let match = windowTabs.first(where: { $0.id == activeID }) {
                activeTabs.append(match)
            } else if let last = windowTabs.last {
                activeTabs.append(last)
            }
            allTabs.append(contentsOf: windowTabs)
        }

        guard sawFirst else { return nil }
        return VirtualState(
            spaceID: firstSpaceID,
            userID: firstUserID,
            activeTabID: firstActiveTabID,
            tabs: firstTabs,
            activeTabs: activeTabs,
            allTabs: allTabs
        )
    }

    public var activeTab: VirtualTab? {
        if let activeTabID, let t = tabs.first(where: { $0.id == activeTabID }) { return t }
        return tabs.last
    }

    /// Finds the best tab whose title matches `windowTitle`, preferring active tabs
    /// across all Notion windows before falling back to inactive tabs.
    public func matchingTab(forTitle title: String) -> VirtualTab? {
        let target = BlockStore.normalizeTitle(title)
        guard !target.isEmpty else { return nil }
        if let match = activeTabs.first(where: { BlockStore.normalizeTitle($0.title) == target }) {
            return match
        }
        return allTabs.first(where: { BlockStore.normalizeTitle($0.title) == target })
    }

    /// Parses Notion desktop/web URLs into page, peek (`?p=`), and block (`#`) UUIDs.
    /// Supports bare IDs, slugged titles (`My-Page-<32hex>`), query parameters (`?v=`, `?p=`),
    /// and block fragments (`#<32hex>`), while ignoring non-page routes such as `/chat`.
    public static func parseURL(_ url: String) -> ParsedNotionURL? {
        guard let components = URLComponents(string: url) else { return nil }
        let pathParts = components.path.split(separator: "/").map(String.init)
        guard let first = pathParts.first else { return nil }
        let ignoredRoots: Set<String> = ["chat", "ai", "login", "settings", "home", "inbox"]
        if ignoredRoots.contains(first.lowercased()) { return nil }

        let pathPageID = pathParts.last.flatMap(extractID(fromSegment:))
        let peekPageID = components.queryItems?
            .first(where: { $0.name == "p" })?.value
            .flatMap(extractID(fromSegment:))
        let blockID = components.fragment.flatMap(extractID(fromSegment:))

        guard pathPageID != nil || peekPageID != nil || blockID != nil else { return nil }
        return ParsedNotionURL(pathPageID: pathPageID, peekPageID: peekPageID, blockID: blockID)
    }

    /// Extracts a Notion UUID from a bare 32-hex ID, dashed UUID, or `<slug>-<32hex>` segment.
    public static func extractID(fromSegment segment: String) -> String? {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let direct = normalizePageID(trimmed) { return direct }
        if trimmed.count >= 36 {
            let tail36 = String(trimmed.suffix(36))
            if isDashedUUID(tail36) {
                let prefixEnd = trimmed.index(trimmed.endIndex, offsetBy: -36)
                if prefixEnd == trimmed.startIndex || trimmed[trimmed.index(before: prefixEnd)] == "-" {
                    return tail36.lowercased()
                }
            }
        }
        if trimmed.count >= 32 {
            let tail32 = String(trimmed.suffix(32))
            if let id = normalizePageID(tail32) {
                let prefixEnd = trimmed.index(trimmed.endIndex, offsetBy: -32)
                if prefixEnd == trimmed.startIndex || trimmed[trimmed.index(before: prefixEnd)] == "-" {
                    return id
                }
            }
        }
        return nil
    }

    private static func isDashedUUID(_ s: String) -> Bool {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 5,
              parts[0].count == 8, parts[1].count == 4, parts[2].count == 4,
              parts[3].count == 4, parts[4].count == 12 else { return false }
        return parts.allSatisfy { $0.allSatisfy(\.isHexDigit) }
    }

    /// `/p/<workspace>/<slug>-<32hex>` (with optional `?v=...`, `?p=...`, `#block`) → dashed UUID.
    public static func pageID(fromURL url: String) -> String? {
        parseURL(url)?.pageID
    }

    public static func blockID(fromURL url: String) -> String? {
        parseURL(url)?.blockID
    }

    public static func normalizePageID(_ raw: String) -> String? {
        let hex = raw.replacingOccurrences(of: "-", with: "").lowercased()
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
    private var collectionNameByID: [String: String] = [:]
    private var collectionViewPageByCollectionID: [String: String] = [:]

    /// Fast on-disk change token (`mtime:size` of `notion.db` and its WAL) so
    /// long-running callers know when to reload the index.
    public static func databaseFingerprint(path: String = defaultDatabasePath) -> String? {
        let fm = FileManager.default
        guard let main = try? fm.attributesOfItem(atPath: path) else { return nil }
        func stamp(_ attrs: [FileAttributeKey: Any]?) -> String {
            guard let attrs else { return "0:0" }
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            return "\(Int64(mtime * 1000)):\(size)"
        }
        let wal = try? fm.attributesOfItem(atPath: path + "-wal")
        return stamp(main) + "|" + stamp(wal)
    }

    public init(databasePath: String = defaultDatabasePath, userID: String? = nil) throws {
        let started = Date()
        let db = try SQLiteConnection(path: databasePath)
        let schemaVersion = (try? db.query("pragma user_version", []) {
            $0.int("user_version") ?? 0
        }.first) ?? 0

        let columns = "id, type, space_id, meta_user_id, properties, format, content, parent_id, collection_id, last_edited_time"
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
                collectionID: row.string("collection_id"),
                lastEdited: row.double("last_edited_time") ?? 0
            )
        }

        var byID: [String: Block] = [:]
        byID.reserveCapacity(rows.count)
        var childMap: [String: [String]] = [:]
        var cvpByCollection: [String: String] = [:]
        for b in rows {
            byID[b.id] = b
            if let parent = b.parentID {
                childMap[parent, default: []].append(b.id)
            }
            if b.type == "collection_view_page", let collID = b.collectionID, !collID.isEmpty,
               cvpByCollection[collID] == nil {
                cvpByCollection[collID] = b.id
            }
        }

        self.blocks = byID
        self.childrenByParent = childMap
        self.collectionViewPageByCollectionID = cvpByCollection
        self.loadMS = Date().timeIntervalSince(started) * 1000
        self.db = db
        self.userID = userID
        self.schemaVersion = schemaVersion

        // Collections (databases) are not `page` blocks; index both their names
        // and their `parent_id` (which is the `collection_view_page` block ID).
        let collectionRows = (try? db.query("select id, name, parent_id from collection where alive=1", []) {
            row -> (String, String, String?) in
            (row.string("id") ?? "", Self.collectionName(row.string("name")), row.string("parent_id"))
        }) ?? []
        for (id, name, parentID) in collectionRows where !id.isEmpty {
            if !name.isEmpty {
                collectionNameByID[id] = name
                collectionsByNormalizedTitle[Self.normalizeTitle(name), default: []].append(id)
            }
            if let parentID, !parentID.isEmpty,
               collectionViewPageByCollectionID[id] == nil,
               byID[parentID]?.type == "collection_view_page" {
                collectionViewPageByCollectionID[id] = parentID
            }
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

    public func collectionName(_ collectionID: String) -> String? {
        collectionNameByID[collectionID]
    }

    public func collectionViewPageID(forCollectionID collectionID: String) -> String? {
        collectionViewPageByCollectionID[collectionID]
    }

    public func collectionID(forBlockID blockID: String) -> String? {
        guard let b = blocks[blockID], b.type == "collection_view_page" || b.type == "collection_view" else {
            return nil
        }
        return b.collectionID
    }

    /// All non-page descendant block IDs belonging to `pageID` (stops at nested child pages).
    public func descendantBlockIDs(ofPage pageID: String, limit: Int = 5000) -> [String] {
        guard let page = blocks[pageID], page.type == "page" else { return [] }
        var result: [String] = []
        var seen = Set<String>([pageID])
        var stack = orderedChildren(of: page).reversed().map { $0 }
        while let id = stack.popLast(), result.count < limit {
            guard seen.insert(id).inserted, let b = blocks[id] else { continue }
            if b.type == "page" || b.type == "collection_view_page" { continue }
            result.append(id)
            for child in orderedChildren(of: b).reversed() {
                stack.append(child)
            }
        }
        return result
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
