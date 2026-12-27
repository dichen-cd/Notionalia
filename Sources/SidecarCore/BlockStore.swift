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

    /// True when the Notion URL points at Notion's built-in AI full-page view
    /// (`/chat`, `/ai`, or subpaths thereof).
    public static func isAIChatURL(_ url: String) -> Bool {
        guard let components = URLComponents(string: url),
              let first = components.path.split(separator: "/").first else {
            return false
        }
        let root = first.lowercased()
        return root == "chat" || root == "ai"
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

    public private(set) var blocks: [String: Block]
    public private(set) var childrenByParent: [String: [String]]
    public private(set) var loadMS: Double = 0
    public let userID: String?
    /// `PRAGMA user_version` of notion.db at load time.
    public let schemaVersion: Int

    /// The schema this renderer was written against. A different version is
    /// treated as "format changed": identity still works, body rendering is
    /// skipped in favour of AX text.
    public static let supportedSchemaVersion = 134

    /// Notion stores internal AI chat prompts as orphan `type='page'` rows with
    /// this null UUID as `parent_id`.
    public static let nullUUID = "00000000-0000-0000-0000-000000000000"
    private static let allowedPageParentTables: Set<String> = ["space", "block", "collection", "team"]

    private static let baseBlockColumns = "id, type, space_id, meta_user_id, properties, format, content, parent_id, collection_id, last_edited_time"

    private let db: SQLiteConnection
    private let blockColumns: String
    private var loadedAllBlocks = false
    private var loadedSubtrees = Set<String>()
    private var missingBlockIDs = Set<String>()

    private var titleCache: [String: String] = [:]
    private var segmentsCache: [String: [RichText.Segment]] = [:]
    private var pagesByTitle: [String: [String]] = [:]
    private var pagesByNormalizedTitle: [String: [String]] = [:]
    public private(set) var searchablePages: [PageSummary] = []
    private var collectionsByNormalizedTitle: [String: [String]] = [:]
    private var collectionNameByID: [String: String] = [:]
    private var collectionSchemaByID: [String: String] = [:]
    private var collectionViewPageByCollectionID: [String: String] = [:]

    public struct PageSummary: Codable, Sendable, Equatable {
        public let id: String
        public let title: String
        public let isDatabase: Bool
        public let lastEdited: Double

        public init(id: String, title: String, isDatabase: Bool = false, lastEdited: Double = 0) {
            self.id = id
            self.title = title
            self.isDatabase = isDatabase
            self.lastEdited = lastEdited
        }
    }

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

    /// Opens `notion.db` read-only. By default (`preloadIndex: true`) only loads
    /// `page` and `collection_view_page` rows (~3k rows, ~25ms) plus `collection`
    /// metadata, fetching individual page subtrees on demand via indexed SQLite
    /// queries (<2ms per page). Pass `preloadIndex: false` for direct ID lookups
    /// (`--page-id` / `--database-id` / `--search`) to skip even the title index.
    public init(databasePath: String = defaultDatabasePath,
                userID: String? = nil,
                preloadIndex: Bool = true) throws {
        let started = Date()
        let db = try SQLiteConnection(path: databasePath)
        let schemaVersion = (try? db.query("pragma user_version", []) {
            $0.int("user_version") ?? 0
        }.first) ?? 0
        let existingCols = Set((try? db.query("pragma table_info(block)", []) {
            $0.string("name") ?? ""
        }) ?? [])
        let extraCols = [
            existingCols.contains("parent_table") ? "parent_table" : "NULL as parent_table",
            existingCols.contains("is_template") ? "is_template" : "0 as is_template",
            existingCols.contains("archived_time") ? "archived_time" : "NULL as archived_time",
            existingCols.contains("moved_to_trash_time") ? "moved_to_trash_time" : "NULL as moved_to_trash_time",
        ]
        let blockColumns = Self.baseBlockColumns + ", " + extraCols.joined(separator: ", ")

        var byID: [String: Block] = [:]
        var childMap: [String: [String]] = [:]
        var cvpByCollection: [String: String] = [:]

        if preloadIndex {
            let sql: String
            let binds: [String?]
            if let userID {
                sql = "select \(blockColumns) from block where alive=1 and meta_user_id=? and type in ('page','collection_view_page') order by rowid"
                binds = [userID]
            } else {
                sql = "select \(blockColumns) from block where alive=1 and type in ('page','collection_view_page') order by rowid"
                binds = []
            }

            let rows = try db.query(sql, binds, Self.decodeBlock)
            byID.reserveCapacity(rows.count)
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
        }

        self.blocks = byID
        self.childrenByParent = childMap
        self.collectionViewPageByCollectionID = cvpByCollection
        self.db = db
        self.blockColumns = blockColumns
        self.userID = userID
        self.schemaVersion = schemaVersion

        // Collections (databases) are small (~50-200 rows); load name, parent_id
        // and schema (falling back cleanly if a synthetic test table omits schema).
        let collectionRows: [(String, String, String?, String?)]
        if let withSchema = try? db.query("select id, name, parent_id, schema from collection where alive=1", [], { row in
            (row.string("id") ?? "", Self.collectionName(row.string("name")), row.string("parent_id"), row.string("schema"))
        }) {
            collectionRows = withSchema
        } else {
            collectionRows = (try? db.query("select id, name, parent_id from collection where alive=1", [], { row in
                (row.string("id") ?? "", Self.collectionName(row.string("name")), row.string("parent_id"), nil as String?)
            })) ?? []
        }

        for (id, name, parentID, schema) in collectionRows where !id.isEmpty {
            if !name.isEmpty {
                collectionNameByID[id] = name
                collectionsByNormalizedTitle[Self.normalizeTitle(name), default: []].append(id)
            }
            if let schema, !schema.isEmpty {
                collectionSchemaByID[id] = schema
            }
            if let parentID, !parentID.isEmpty, collectionViewPageByCollectionID[id] == nil {
                if !preloadIndex || byID[parentID]?.type == "collection_view_page" {
                    collectionViewPageByCollectionID[id] = parentID
                }
            }
        }

        // Index preloaded real user pages (and full-page databases) by title.
        if preloadIndex {
            var summaries: [PageSummary] = []
            summaries.reserveCapacity(byID.count)
            for b in byID.values where isSearchablePage(b) {
                let isDatabase = b.type == "collection_view_page"
                let title = displayTitle(of: b)
                guard !title.isEmpty else { continue }
                if !isDatabase {
                    let rawTitle = titleText(of: b)
                    if !rawTitle.isEmpty {
                        pagesByTitle[rawTitle, default: []].append(b.id)
                        pagesByNormalizedTitle[Self.normalizeTitle(rawTitle), default: []].append(b.id)
                    }
                }
                summaries.append(PageSummary(id: b.id, title: title,
                                             isDatabase: isDatabase,
                                             lastEdited: b.lastEdited))
            }
            summaries.sort { lhs, rhs in
                if lhs.lastEdited != rhs.lastEdited { return lhs.lastEdited > rhs.lastEdited }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            searchablePages = summaries
        }

        self.loadMS = Date().timeIntervalSince(started) * 1000
    }

    private static func decodeBlock(_ row: Row) -> Block {
        let archived = row.double("archived_time") != nil
        let trashed = row.double("moved_to_trash_time") != nil
        return Block(
            id: row.string("id") ?? "",
            type: row.string("type") ?? "",
            spaceID: row.string("space_id") ?? "",
            metaUserID: row.string("meta_user_id") ?? "",
            properties: row.string("properties"),
            format: row.string("format"),
            content: row.string("content"),
            parentID: row.string("parent_id"),
            parentTable: row.string("parent_table"),
            collectionID: row.string("collection_id"),
            lastEdited: row.double("last_edited_time") ?? 0,
            isTemplate: (row.int("is_template") ?? 0) != 0,
            isArchivedOrTrashed: archived || trashed
        )
    }

    /// True for real user pages and attachable full-page databases. Excludes
    /// Notion AI chat prompt pseudo-pages (`parent_id == 00000000-...`),
    /// workflow/automation/comment internals, database templates, and
    /// archived/trashed blocks.
    public func isSearchablePage(_ block: Block) -> Bool {
        let isRealPage = block.type == "page"
        let isFullPageDatabase = block.type == "collection_view_page"
            && !(block.collectionID?.isEmpty ?? true)
        guard isRealPage || isFullPageDatabase else { return false }
        guard !block.isTemplate, !block.isArchivedOrTrashed else { return false }
        guard let parentID = block.parentID, !parentID.isEmpty, parentID != Self.nullUUID else {
            return false
        }
        if let parentTable = block.parentTable, !parentTable.isEmpty,
           !Self.allowedPageParentTables.contains(parentTable) {
            return false
        }
        return true
    }

    /// Clean single-line title for display and search. For `collection_view_page`
    /// blocks, prefers the live `collection.name` over stale `block.properties.title`.
    public func displayTitle(of block: Block) -> String {
        let raw: String
        if block.type == "collection_view_page",
           let collID = block.collectionID,
           let name = collectionNameByID[collID], !name.isEmpty {
            raw = name
        } else {
            raw = titleText(of: block)
        }
        return raw
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ranked page-title search for `@` mentions. Evaluates all searchable pages
    /// before slicing to `limit`: exact → prefix → substring → multi-token,
    /// tie-broken by `lastEdited` descending. Empty queries return the most
    /// recently edited pages first.
    public func searchPages(query: String, limit: Int = 20) -> [PageSummary] {
        let cap = max(1, limit)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if needle.isEmpty {
            var out: [PageSummary] = []
            out.reserveCapacity(min(cap, searchablePages.count))
            var seenKeys = Set<String>()
            for page in searchablePages {
                let key = "\(page.isDatabase ? "d" : "p")|\(page.title.lowercased())"
                guard seenKeys.insert(key).inserted else { continue }
                out.append(page)
                if out.count >= cap { break }
            }
            return out
        }

        let tokens = needle.split(whereSeparator: \.isWhitespace).map(String.init)
        var scored: [(tier: Int, page: PageSummary)] = []
        for page in searchablePages {
            let lowered = page.title.lowercased()
            let tier: Int
            if lowered == needle {
                tier = 0
            } else if lowered.hasPrefix(needle) {
                tier = 1
            } else if lowered.contains(needle) {
                tier = 2
            } else if tokens.count > 1 && tokens.allSatisfy({ lowered.contains($0) }) {
                tier = 3
            } else {
                continue
            }
            scored.append((tier, page))
        }

        scored.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.page.lastEdited != rhs.page.lastEdited {
                return lhs.page.lastEdited > rhs.page.lastEdited
            }
            return lhs.page.title.localizedCaseInsensitiveCompare(rhs.page.title) == .orderedAscending
        }

        var out: [PageSummary] = []
        out.reserveCapacity(min(cap, scored.count))
        var seenKeys = Set<String>()
        for entry in scored {
            let key = "\(entry.page.isDatabase ? "d" : "p")|\(entry.page.title.lowercased())"
            guard seenKeys.insert(key).inserted else { continue }
            out.append(entry.page)
            if out.count >= cap { break }
        }
        return out
    }

    private func cacheBlock(_ b: Block) {
        if blocks[b.id] == nil {
            blocks[b.id] = b
            if let parent = b.parentID {
                var list = childrenByParent[parent] ?? []
                if !list.contains(b.id) {
                    list.append(b.id)
                    childrenByParent[parent] = list
                }
            }
            if b.type == "collection_view_page", let collID = b.collectionID, !collID.isEmpty,
               collectionViewPageByCollectionID[collID] == nil {
                collectionViewPageByCollectionID[collID] = b.id
            }
        }
    }

    /// Loads the full non-page subtree of `pageID` via indexed SQLite queries
    /// (`id IN (...)` and `parent_id IN (...)`). Typically < 2ms per page.
    public func ensureSubtreeLoaded(pageID: String, maxBlocks: Int = 5000) {
        guard !loadedAllBlocks, !loadedSubtrees.contains(pageID) else { return }
        loadedSubtrees.insert(pageID)
        guard let root = block(pageID) else { return }

        var frontier: [Block] = [root]
        var expanded = Set<String>([pageID])
        var loadedCount = 1

        while !frontier.isEmpty, loadedCount < maxBlocks {
            var directIDs: [String] = []
            var parentIDs: [String] = []
            var seenDirect = Set<String>()

            for node in frontier {
                parentIDs.append(node.id)
                for cid in contentIDs(of: node) {
                    if blocks[cid] == nil, !missingBlockIDs.contains(cid), seenDirect.insert(cid).inserted {
                        directIDs.append(cid)
                    }
                }
            }

            var fetched: [Block] = []
            if !directIDs.isEmpty {
                fetched.append(contentsOf: fetchBlocks(byIDs: directIDs))
            }
            if !parentIDs.isEmpty {
                fetched.append(contentsOf: fetchBlocks(byParentIDs: parentIDs))
            }
            for b in fetched { cacheBlock(b) }

            var nextFrontier: [Block] = []
            for node in frontier {
                for cid in orderedChildren(of: node) {
                    guard expanded.insert(cid).inserted, let child = blocks[cid] else { continue }
                    loadedCount += 1
                    // Keep child page metadata for link titles, but never descend into child pages.
                    if child.type != "page" && child.type != "collection_view_page" {
                        nextFrontier.append(child)
                    }
                    if loadedCount >= maxBlocks { break }
                }
                if loadedCount >= maxBlocks { break }
            }
            frontier = nextFrontier
        }
    }

    /// Loads every alive block into memory (only needed as a last-resort global scan).
    public func ensureAllBlocksLoaded() {
        guard !loadedAllBlocks else { return }
        loadedAllBlocks = true
        let sql: String
        let binds: [String?]
        if let userID {
            sql = "select \(blockColumns) from block where alive=1 and meta_user_id=? order by rowid"
            binds = [userID]
        } else {
            sql = "select \(blockColumns) from block where alive=1 order by rowid"
            binds = []
        }
        if let rows = try? db.query(sql, binds, Self.decodeBlock) {
            for b in rows { cacheBlock(b) }
        }
    }

    private func fetchBlocks(byIDs ids: [String]) -> [Block] {
        guard !ids.isEmpty else { return [] }
        var out: [Block] = []
        var offset = 0
        let chunkSize = 400
        while offset < ids.count {
            let chunk = Array(ids[offset..<min(offset + chunkSize, ids.count)])
            offset += chunkSize
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let sql: String
            var binds: [String?] = chunk.map { Optional($0) }
            if let userID {
                sql = "select \(blockColumns) from block where alive=1 and id in (\(placeholders)) and meta_user_id=?"
                binds.append(userID)
            } else {
                sql = "select \(blockColumns) from block where alive=1 and id in (\(placeholders))"
            }
            if let rows = try? db.query(sql, binds, Self.decodeBlock) {
                let found = Set(rows.map(\.id))
                for id in chunk where !found.contains(id) { missingBlockIDs.insert(id) }
                out.append(contentsOf: rows)
            }
        }
        return out
    }

    private func fetchBlocks(byParentIDs parentIDs: [String]) -> [Block] {
        guard !parentIDs.isEmpty else { return [] }
        var out: [Block] = []
        var offset = 0
        let chunkSize = 400
        while offset < parentIDs.count {
            let chunk = Array(parentIDs[offset..<min(offset + chunkSize, parentIDs.count)])
            offset += chunkSize
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let sql: String
            var binds: [String?] = chunk.map { Optional($0) }
            if let userID {
                sql = "select \(blockColumns) from block where alive=1 and parent_id in (\(placeholders)) and meta_user_id=? order by rowid"
                binds.append(userID)
            } else {
                sql = "select \(blockColumns) from block where alive=1 and parent_id in (\(placeholders)) order by rowid"
            }
            if let rows = try? db.query(sql, binds, Self.decodeBlock) {
                out.append(contentsOf: rows)
            }
        }
        return out
    }

    private func contentIDs(of block: Block) -> [String] {
        guard let content = block.content, let data = content.data(using: .utf8),
              let ids = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return []
        }
        return ids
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
        guard let b = block(blockID), b.type == "collection_view_page" || b.type == "collection_view" else {
            return nil
        }
        return b.collectionID
    }

    /// All non-page descendant block IDs belonging to `pageID` (stops at nested child pages).
    public func descendantBlockIDs(ofPage pageID: String, limit: Int = 5000) -> [String] {
        ensureSubtreeLoaded(pageID: pageID, maxBlocks: limit)
        guard let page = block(pageID), page.type == "page" else { return [] }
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

    public func block(_ id: String) -> Block? {
        if let cached = blocks[id] { return cached }
        if loadedAllBlocks || missingBlockIDs.contains(id) { return nil }
        let sql: String
        let binds: [String?]
        if let userID {
            sql = "select \(blockColumns) from block where id=? and alive=1 and meta_user_id=? limit 1"
            binds = [id, userID]
        } else {
            sql = "select \(blockColumns) from block where id=? and alive=1 limit 1"
            binds = [id]
        }
        if let fetched = (try? db.query(sql, binds, Self.decodeBlock))?.first {
            cacheBlock(fetched)
            return fetched
        }
        missingBlockIDs.insert(id)
        return nil
    }

    public func titleText(of block: Block) -> String {
        if let cached = titleCache[block.id] { return cached }
        let text = RichText.plainText(segments(of: block), pageTitle: { [weak self] id in
            self?.pageTitle(id)
        })
        titleCache[block.id] = text
        return text
    }

    public func pageTitle(_ pageID: String) -> String? {
        guard let b = block(pageID), b.type == "page" else { return nil }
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

    // MARK: Local database (collection) rendering & search

    public struct CollectionProperty: Codable, Sendable, Equatable {
        public let key: String
        public let name: String
        public let type: String
    }

    public struct DatabaseRow: Codable, Sendable, Equatable {
        public let pageID: String
        public let title: String
        public let lastEdited: Double
        public let properties: [String: String]
    }

    public struct DatabaseSnapshot: Codable, Sendable {
        public let collectionID: String
        public let pageID: String?
        public let name: String
        public let totalRows: Int
        public let properties: [CollectionProperty]
        public let rows: [DatabaseRow]
        public let markdown: String
    }

    public struct LocalSearchHit: Codable, Sendable, Equatable {
        public let pageID: String
        public let blockID: String?
        public let pageTitle: String
        public let snippet: String
        public let kind: String
    }

    /// Resolves either a `collectionID`, `collection://<id>`, or a
    /// `collection_view_page` block ID to its canonical `collectionID`.
    public func resolveCollectionID(_ raw: String) -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("collection://") {
            cleaned = String(cleaned.dropFirst("collection://".count))
        }
        let normalized = VirtualState.normalizePageID(cleaned) ?? cleaned
        if collectionNameByID[normalized] != nil || collectionSchemaByID[normalized] != nil {
            return normalized
        }
        if let mapped = collectionID(forBlockID: normalized) {
            return mapped
        }
        return nil
    }

    /// Reads a database's schema and most recently edited cached rows directly
    /// from `notion.db` using the `(parent_id, meta_user_id)` index (< 2 ms).
    public func databaseSnapshot(collectionID rawID: String,
                                 limit: Int = 40,
                                 maxChars: Int = 16_000) -> DatabaseSnapshot? {
        guard let collID = resolveCollectionID(rawID) else { return nil }
        let name = collectionNameByID[collID] ?? "Database"
        let dbPageID = collectionViewPageByCollectionID[collID]
        let properties = parseCollectionSchema(collectionSchemaByID[collID])

        let countSQL: String
        let rowSQL: String
        let countBinds: [String?]
        let rowBinds: [String?]
        if let userID {
            countSQL = "select count(*) as c from block where alive=1 and parent_id=? and meta_user_id=? and type='page'"
            rowSQL = "select \(blockColumns) from block where alive=1 and parent_id=? and meta_user_id=? and type='page' order by last_edited_time desc limit \(max(1, min(limit, 200)))"
            countBinds = [collID, userID]
            rowBinds = [collID, userID]
        } else {
            countSQL = "select count(*) as c from block where alive=1 and parent_id=? and type='page'"
            rowSQL = "select \(blockColumns) from block where alive=1 and parent_id=? and type='page' order by last_edited_time desc limit \(max(1, min(limit, 200)))"
            countBinds = [collID]
            rowBinds = [collID]
        }

        let total = (try? db.query(countSQL, countBinds) { $0.int("c") ?? 0 }.first) ?? 0
        let rawRows = (try? db.query(rowSQL, rowBinds, Self.decodeBlock)) ?? []

        // Pick up to 5 non-title properties that actually carry values in the rows.
        let valueProps = properties.filter { $0.key != "title" && !["created_time", "last_edited_time", "created_by", "last_edited_by", "formula", "rollup"].contains($0.type) }
        var propFrequency: [String: Int] = [:]
        var decodedRows: [DatabaseRow] = []
        decodedRows.reserveCapacity(rawRows.count)

        for row in rawRows {
            let title = titleText(of: row).trimmingCharacters(in: .whitespacesAndNewlines)
            var propsOut: [String: String] = [:]
            for prop in valueProps {
                let rawVal = plainText(of: row, key: prop.key)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawVal.isEmpty {
                    let clean = prop.type == "checkbox" ? (rawVal == "Yes" ? "✓" : "☐") : String(rawVal.prefix(80))
                    propsOut[prop.name] = clean
                    propFrequency[prop.name, default: 0] += 1
                }
            }
            decodedRows.append(DatabaseRow(
                pageID: row.id,
                title: title.isEmpty ? "Untitled" : title,
                lastEdited: row.lastEdited,
                properties: propsOut
            ))
        }

        let displayColumns = valueProps
            .filter { (propFrequency[$0.name] ?? 0) > 0 }
            .sorted { (propFrequency[$0.name] ?? 0) > (propFrequency[$1.name] ?? 0) }
            .prefix(5)
            .map(\.name)

        var lines: [String] = []
        lines.append("# \(name)")
        lines.append("- collectionID: \(collID)")
        lines.append("- dataSourceURL: collection://\(collID)")
        if let dbPageID { lines.append("- pageID: \(dbPageID)") }
        lines.append("- cachedRows: \(decodedRows.count) of \(total) (sorted by last edited)")
        if !properties.isEmpty {
            let schemaSummary = properties.prefix(12).map { "\($0.name) (\($0.type))" }.joined(separator: ", ")
            lines.append("- schema: \(schemaSummary)")
        }

        if !decodedRows.isEmpty {
            lines.append("")
            let headers = ["Title", "pageID"] + displayColumns
            lines.append("| " + headers.joined(separator: " | ") + " |")
            lines.append("| " + Array(repeating: "---", count: headers.count).joined(separator: " | ") + " |")
            var chars = lines.reduce(0) { $0 + $1.count + 1 }
            for row in decodedRows {
                let cells = [row.title, "`\(row.pageID)`"] + displayColumns.map { row.properties[$0] ?? "" }
                let escaped = cells.map { $0.replacingOccurrences(of: "|", with: "\\|") }
                let line = "| " + escaped.joined(separator: " | ") + " |"
                if chars + line.count + 1 > maxChars { break }
                lines.append(line)
                chars += line.count + 1
            }
        }

        return DatabaseSnapshot(
            collectionID: collID,
            pageID: dbPageID,
            name: name,
            totalRows: total,
            properties: properties,
            rows: decodedRows,
            markdown: lines.joined(separator: "\n")
        )
    }

    private func parseCollectionSchema(_ raw: String?) -> [CollectionProperty] {
        guard let raw, let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        var out: [CollectionProperty] = []
        for (key, value) in dict {
            guard let obj = value as? [String: Any],
                  let name = obj["name"] as? String, !name.isEmpty,
                  let type = obj["type"] as? String else { continue }
            out.append(CollectionProperty(key: key, name: name, type: type))
        }
        out.sort { a, b in
            if a.key == "title" { return true }
            if b.key == "title" { return false }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        return out
    }

    /// Fast local search across cached pages, databases, and content blocks.
    public func searchLocal(query: String, limit: Int = 20) -> [LocalSearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let lowered = needle.lowercased()
        let cap = max(1, min(limit, 50))
        var hits: [LocalSearchHit] = []
        var seenPages = Set<String>()

        // 1. Matching collections (databases).
        for (collID, name) in collectionNameByID where name.lowercased().contains(lowered) {
            let pid = collectionViewPageByCollectionID[collID] ?? collID
            if seenPages.insert("db:" + collID).inserted {
                hits.append(LocalSearchHit(pageID: pid, blockID: nil, pageTitle: name,
                                           snippet: "database (collection://\(collID))", kind: "database"))
            }
            if hits.count >= cap { return hits }
        }

        // 2. Matching page titles via SQLite (excluding orphan AI prompts, workflows, templates).
        let pageSQL: String
        let pageBinds: [String?]
        if let userID {
            pageSQL = "select \(blockColumns) from block where alive=1 and meta_user_id=? and type='page' and instr(lower(properties), ?)>0 order by last_edited_time desc limit \(cap * 4)"
            pageBinds = [userID, lowered]
        } else {
            pageSQL = "select \(blockColumns) from block where alive=1 and type='page' and instr(lower(properties), ?)>0 order by last_edited_time desc limit \(cap * 4)"
            pageBinds = [lowered]
        }
        for b in (try? db.query(pageSQL, pageBinds, Self.decodeBlock)) ?? [] {
            cacheBlock(b)
            guard isSearchablePage(b) else { continue }
            let title = displayTitle(of: b)
            guard !title.isEmpty, title.lowercased().contains(lowered) else { continue }
            if seenPages.insert(b.id).inserted {
                hits.append(LocalSearchHit(pageID: b.id, blockID: nil, pageTitle: title,
                                           snippet: title, kind: "page"))
            }
            if hits.count >= cap { return hits }
        }

        // 3. Matching content blocks via SQLite, mapped up to their owning page.
        let remaining = cap - hits.count
        guard remaining > 0 else { return hits }
        let blockSQL: String
        let blockBinds: [String?]
        if let userID {
            blockSQL = "select \(blockColumns) from block where alive=1 and meta_user_id=? and type not in ('page','collection_view_page') and instr(lower(properties), ?)>0 order by last_edited_time desc limit \(remaining * 4)"
            blockBinds = [userID, lowered]
        } else {
            blockSQL = "select \(blockColumns) from block where alive=1 and type not in ('page','collection_view_page') and instr(lower(properties), ?)>0 order by last_edited_time desc limit \(remaining * 4)"
            blockBinds = [lowered]
        }
        var seenBlocks = Set<String>()
        for b in (try? db.query(blockSQL, blockBinds, Self.decodeBlock)) ?? [] {
            cacheBlock(b)
            let text = plainText(of: b).replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.lowercased().contains(lowered), seenBlocks.insert(b.id).inserted else { continue }
            let owner = owningPage(of: b)
            if let owner, !isSearchablePage(owner) { continue }
            hits.append(LocalSearchHit(pageID: owner?.id ?? b.parentID ?? b.id,
                                       blockID: b.id,
                                       pageTitle: owner.map { displayTitle(of: $0) } ?? "Untitled",
                                       snippet: String(text.prefix(160)),
                                       kind: "block"))
            if hits.count >= cap { break }
        }
        return hits
    }

    /// Walks `parent_id` upward (at most 16 hops) to find the page owning `block`.
    public func owningPage(of block: Block) -> Block? {
        if block.type == "page" { return block }
        var current = block.parentID
        var hops = 0
        while let pid = current, hops < 16 {
            hops += 1
            guard let parent = self.block(pid) else { return nil }
            if parent.type == "page" { return parent }
            current = parent.parentID
        }
        return nil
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
