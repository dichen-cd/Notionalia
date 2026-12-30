import Foundation
import Darwin
import CoreGraphics
import SQLite3
import SidecarCore

// A dependency-free check runner: the Command Line Tools toolchain ships
// neither XCTest nor the Swift Testing macro plugin, so M2's pure logic is
// verified here and wired into scripts/verify.sh.

var total = 0
var failures = 0

func check(_ name: String, _ condition: @autoclosure () -> Bool) {
    total += 1
    if condition() {
        print("  PASS \(name)")
    } else {
        failures += 1
        print("  FAIL \(name)")
    }
}

func equal<T: Equatable>(_ name: String, _ actual: T, _ expected: T) {
    total += 1
    if actual == expected {
        print("  PASS \(name)")
    } else {
        failures += 1
        print("  FAIL \(name) — got \(actual), expected \(expected)")
    }
}

func close(_ name: String, _ actual: CGFloat, _ expected: CGFloat, tolerance: CGFloat = 0.001) {
    total += 1
    if abs(actual - expected) <= tolerance {
        print("  PASS \(name)")
    } else {
        failures += 1
        print("  FAIL \(name) — got \(actual), expected \(expected)")
    }
}

// MARK: - Geometry

print("== geometry ==")
let screen = CGRect(x: 0, y: 0, width: 2560, height: 1410)
let geometry = PanelGeometry()

do {
    let notion = CGRect(x: 0, y: 100, width: 1200, height: 800)
    let result = PanelPlacement.placement(notion: notion, screen: screen, geometry: geometry)
    check("places outside the right edge", !result.overlays)
    close("gap is 12pt", result.frame.minX, notion.maxX + 12)
    close("default width 440", result.frame.width, 440)
    close("height is 75% of window", result.frame.height, 600)
    close("vertically centred", result.frame.midY, notion.midY)
}

do {
    let notion = CGRect(x: 1200, y: 0, width: 1300, height: 1410)
    let result = PanelPlacement.placement(notion: notion, screen: screen, geometry: geometry)
    check("overlays when the right side is full", result.overlays)
    close("sits inside the right edge", result.frame.maxX, notion.maxX - 8)
    check("never wider than the window", result.frame.width <= notion.width)
}

do {
    // A height the user dragged to replaces the 75% ratio.
    var chosen = geometry
    chosen.height = 520
    let result = PanelPlacement.placement(notion: CGRect(x: 0, y: 100, width: 1200, height: 800),
                                          screen: screen, geometry: chosen)
    close("chosen height is used", result.frame.height, 520)
    var tiny = chosen
    tiny.height = 120
    close("chosen height is clamped up",
          PanelPlacement.placement(notion: CGRect(x: 0, y: 100, width: 1200, height: 800),
                                   screen: screen, geometry: tiny).frame.height, 400)
    var huge = chosen
    huge.height = 5000
    close("chosen height is clamped to the screen",
          PanelPlacement.placement(notion: CGRect(x: 0, y: 100, width: 1200, height: 800),
                                   screen: screen, geometry: huge).frame.height, screen.height - 24)
}

do {
    var narrow = geometry
    narrow.width = 120
    let frame = PanelPlacement.placement(notion: CGRect(x: 0, y: 0, width: 900, height: 700),
                                         screen: screen, geometry: narrow).frame
    close("clamps width to 360", frame.width, 360)

    var wide = geometry
    wide.width = 2000
    let wideFrame = PanelPlacement.placement(notion: CGRect(x: 0, y: 0, width: 900, height: 700),
                                             screen: screen, geometry: wide).frame
    close("clamps width to 720", wideFrame.width, 720)
}

do {
    let notion = CGRect(x: 100, y: 100, width: 900, height: 800)
    let base = PanelPlacement.placement(notion: notion, screen: screen, geometry: geometry)
    let moved = PanelPlacement.placement(notion: notion, screen: screen, geometry: geometry,
                                         offset: CGSize(width: -40, height: 25))
    close("drag offset x", moved.frame.minX, base.frame.minX - 40)
    close("drag offset y", moved.frame.minY, base.frame.minY + 25)
}

do {
    let notion = CGRect(x: 0, y: 100, width: 1200, height: 800)
    // Fallback anchor (no Notion AI button detected): ignores expanded panel drag offset.
    let fallback = PanelPlacement.placement(notion: notion, screen: screen,
                                            geometry: geometry,
                                            offset: CGSize(width: -120, height: 80),
                                            collapsed: true)
    check("collapsed flag", fallback.collapsed)
    close("orb width", fallback.frame.width, PanelPlacement.collapsedSize.width)
    close("orb height", fallback.frame.height, PanelPlacement.collapsedSize.height)
    close("orb fallback x", fallback.frame.maxX, notion.maxX - PanelPlacement.collapsedInsetX)
    close("orb fallback y", fallback.frame.minY, notion.minY + PanelPlacement.collapsedFallbackBottomInset)

    // Dynamic anchor directly above Notion's native AI button (with bottom bar on vs off).
    let aiBarOn = CGRect(x: 1138, y: 148, width: 45, height: 44)
    let aiBarOff = CGRect(x: 1138, y: 116, width: 45, height: 44)
    let aboveOn = PanelPlacement.placement(notion: notion, screen: screen,
                                           geometry: geometry, collapsed: true,
                                           notionAIButton: aiBarOn)
    let aboveOff = PanelPlacement.placement(notion: notion, screen: screen,
                                            geometry: geometry, collapsed: true,
                                            notionAIButton: aiBarOff)
    close("orb aligned above AI button x", aboveOn.frame.midX, aiBarOn.midX, tolerance: 1)
    close("orb above AI button (bar on)", aboveOn.frame.minY, aiBarOn.maxY + PanelPlacement.collapsedGapAboveAIButton)
    close("orb tracks AI button (bar off)", aboveOff.frame.minY, aiBarOff.maxY + PanelPlacement.collapsedGapAboveAIButton)

    // Custom orb drag offset shifts relative to dynamic anchor.
    let dragged = PanelPlacement.placement(notion: notion, screen: screen,
                                           geometry: geometry, collapsed: true,
                                           notionAIButton: aiBarOn,
                                           orbOffset: CGSize(width: -60, height: 40))
    close("orb custom drag x", dragged.frame.minX, aboveOn.frame.minX - 60)
    close("orb custom drag y", dragged.frame.minY, aboveOn.frame.minY + 40)
}

do {
    let notion = CGRect(x: -500, y: -200, width: 900, height: 600)
    let result = PanelPlacement.placement(notion: notion, screen: screen, geometry: geometry)
    check("clamped to screen x", result.frame.minX >= screen.minX)
    check("clamped to screen y", result.frame.minY >= screen.minY)
    check("clamped to screen top", result.frame.maxY <= screen.maxY)
}

do {
    let ax = CGRect(x: 10, y: 100, width: 1200, height: 800)
    let appKit = PanelPlacement.appKitFrame(fromAX: ax, primaryHeight: 1440)
    close("AX → AppKit x", appKit.minX, 10)
    close("AX → AppKit y", appKit.minY, 540)
    close("AX → AppKit height", appKit.height, 800)
}

do {
    let result = PanelPlacement.placement(notion: .zero, screen: screen, geometry: geometry)
    check("degenerate input returns zero", result.frame == .zero)
}

// MARK: - Panel memory

print("== panel memory ==")
equal("bucket rounds to hundreds (1449x901)",
      PanelMemoryStore.bucketKey(bundleID: "notion.id", windowSize: CGSize(width: 1449, height: 901)),
      "notion.id:1400x900")
equal("bucket rounds to hundreds (1451x949)",
      PanelMemoryStore.bucketKey(bundleID: "notion.id", windowSize: CGSize(width: 1451, height: 949)),
      "notion.id:1500x900")

do {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PanelMemoryStore(directory: dir)
    let key = "notion.id:1400x900"
    check("missing entry is nil", store.entry(for: key) == nil)
    let saved = PanelMemoryEntry(offsetX: -12, offsetY: 30, width: 512,
                                 height: 611, collapsed: true)
    store.save(saved, for: key)
    equal("entry survives reload", PanelMemoryStore(directory: dir).entry(for: key), saved)
}

do {
    // Files written before the height was resizable have no `height` key; they
    // must still load, with the ratio-driven height.
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let legacy = #"{"notion.id:1400x900":{"offsetX":0,"offsetY":0,"width":500,"collapsed":false}}"#
    try? legacy.write(to: dir.appendingPathComponent("panel-memory.json"),
                      atomically: true, encoding: .utf8)
    let store = PanelMemoryStore(directory: dir)
    let entry = store.entry(for: "notion.id:1400x900")
    equal("legacy width still loads", entry?.width, 500)
    equal("legacy entry has no height", entry?.height, nil)
}

// MARK: - Hotkey

print("== hotkey ==")
do {
    let spec = HotKeySpec.parse("alt+space")
    equal("default keyCode", spec?.keyCode, 49)
    equal("default modifiers", spec?.modifiers, 0x0800)
    equal("default display", spec?.display, "⌥Space")

    let shift = HotKeySpec.parse("shift+alt+space")
    equal("shift+alt modifiers", shift?.modifiers, 0x0800 | 0x0200)
    equal("shift+alt display", shift?.display, "⌥⇧Space")

    let command = HotKeySpec.parse("cmd+shift+p")
    equal("cmd+shift keyCode", command?.keyCode, 35)
    equal("cmd+shift modifiers", command?.modifiers, 0x0100 | 0x0200)
    equal("cmd+shift display", command?.display, "⇧⌘P")

    check("rejects unknown key", HotKeySpec.parse("alt+hyper") == nil)
    check("rejects unknown modifier", HotKeySpec.parse("hyper+space") == nil)
    check("rejects two keys", HotKeySpec.parse("alt+space+p") == nil)
    check("rejects empty", HotKeySpec.parse("") == nil)
    check("case insensitive", HotKeySpec.parse("OPTION+Space")?.keyCode == 49)
}

// MARK: - Write-guard classification

print("== notion tool policy ==")
for name in ["notion_notion-search", "notion_notion-fetch", "notion_notion-get-users",
             "notion_notion-list-users", "notion_notion-query-database-view",
             "notion_notion-retrieve-page", "notion_search", "notion_get_users"] {
    check("read: \(name)", NotionToolPolicy.isRead(name) && !NotionToolPolicy.isWrite(name))
}
for name in ["notion_notion-update-page", "notion_notion-create-pages",
             "notion_notion-move-pages", "notion_notion-create-comment",
             "notion_notion-update-page-favorites", "notion_authenticate",
             "notion_notion-trash-page", "notion_", "notion_notion-"] {
    check("write: \(name)", NotionToolPolicy.isWrite(name) && !NotionToolPolicy.isRead(name))
}
equal("verb strips double prefix", NotionToolPolicy.verb(of: "notion_notion-update-page"), "update")
equal("verb strips single prefix", NotionToolPolicy.verb(of: "notion_notion-search"), "search")

// A renamed MCP server moves every tool id; the guard must follow it.
let alias = "notion_work"
for name in ["\(alias)_notion-fetch", "\(alias)_notion-search",
             "\(alias)_notion-get-users", "\(alias)_notion-retrieve-page"] {
    check("alias read: \(name)", NotionToolPolicy.isRead(name, server: alias))
}
for name in ["\(alias)_notion-update-page", "\(alias)_notion-create-pages",
             "\(alias)_notion-trash-page"] {
    check("alias write: \(name)", NotionToolPolicy.isWrite(name, server: alias))
}
check("alias tool recognised", NotionToolPolicy.isNotionTool("\(alias)_notion-fetch", server: alias))
check("other server is not Notion",
      !NotionToolPolicy.isNotionTool("other_search", server: alias))
check("unknown verb is a write",
      NotionToolPolicy.isWrite("\(alias)_notion-frobnicate", server: alias))
check("server name is stripped once for display",
      NotionToolPolicy.displayName("\(alias)_notion-fetch", server: alias) == "notion-fetch")

// MARK: - Workspace guard

print("== workspace guard ==")
let guardNotion = WorkspaceGuardRules.content(server: "notion")
check("guard template is intact", WorkspaceGuardRules.issues(in: guardNotion, server: "notion").isEmpty)
check("guard template keeps codemode off", guardNotion.contains("\"codemode\": false"))
check("guard exposes read tools",
      WorkspaceGuardRules.readTools.allSatisfy { guardNotion.contains("notion_\($0)\": \"allow\"") })
check("guard exposes local read tools",
      WorkspaceGuardRules.localReadTools.allSatisfy { guardNotion.contains("\"\($0)\": \"allow\"") })
let agentsMD = WorkspaceGuardRules.workspaceAgentsMarkdown(server: "notion")
check("workspace AGENTS.md has managed marker", agentsMD.contains(WorkspaceGuardRules.managedAgentsMarker))
check("workspace AGENTS.md documents local tools", agentsMD.contains("notionalia_read_page") && agentsMD.contains("notionalia_query_database"))
check("local read tools recognised by policy",
      NotionToolPolicy.isLocalReadTool("notionalia_read_page") && !NotionToolPolicy.isNotionTool("notionalia_read_page"))

let guardAlias = WorkspaceGuardRules.content(server: alias)
check("alias guard is intact", WorkspaceGuardRules.issues(in: guardAlias, server: alias).isEmpty)
check("alias guard names the server", guardAlias.contains("\"\(alias)\": {"))
check("alias guard is not valid for notion",
      !WorkspaceGuardRules.issues(in: guardAlias, server: "notion").isEmpty)

let codemodeOn = guardNotion.replacingOccurrences(of: "\"codemode\": false",
                                                  with: "\"codemode\": true")
check("codemode drift is reported",
      WorkspaceGuardRules.issues(in: codemodeOn, server: "notion").contains { $0.contains("codemode") })
check("empty guard is reported",
      !WorkspaceGuardRules.issues(in: "{}", server: "notion").isEmpty)
check("broken JSON is reported",
      WorkspaceGuardRules.issues(in: "{ not json", server: "notion").contains { $0.contains("valid JSON") })
check("comments do not hide the rules",
      WorkspaceGuardRules.issues(in: "// guard\n" + guardNotion, server: "notion").isEmpty)
check("double slash inside strings survives stripping",
      WorkspaceGuardRules.stripComments(guardNotion).contains("https://mcp.notion.com/mcp"))

// MARK: - Identity title parsing

print("== identity ==")
equal("title before separator",
      IdentityResolver.pageTitle(fromWindowTitle: "Reading list | Example Workspace - you@example.com"),
      "Reading list")
equal("title without separator",
      IdentityResolver.pageTitle(fromWindowTitle: "Cloudflare"),
      "Cloudflare")
check("empty title is nil", IdentityResolver.pageTitle(fromWindowTitle: " | workspace") == nil)
check("nil title is nil", IdentityResolver.pageTitle(fromWindowTitle: nil) == nil)

print("== notion URL parsing ==")
equal("bare /p/ workspace URL",
      VirtualState.pageID(fromURL: "https://app.notion.com/p/dichen/43d96060b89b80cd8b27e70d0e75d142"),
      "43d96060-b89b-80cd-8b27-e70d0e75d142")
equal("slugged URL",
      VirtualState.pageID(fromURL: "https://app.notion.com/p/dichen/F-ma-bf0743c716b0411bbc3fce027ec638c8"),
      "bf0743c7-16b0-411b-bc3f-ce027ec638c8")
equal("long slugged URL",
      VirtualState.pageID(fromURL: "https://app.notion.com/p/dichen/Asymptotic-analyses-43c96060b89b81309ef6efda058c9615"),
      "43c96060-b89b-8130-9ef6-efda058c9615")
equal("database view URL with ?v=",
      VirtualState.pageID(fromURL: "https://app.notion.com/p/dichen/35296060b89b8051bb9ede794ee64144?v=35296060b89b80368889000c5106df28"),
      "35296060-b89b-8051-bb9e-de794ee64144")
equal("peek URL prefers ?p=",
      VirtualState.pageID(fromURL: "https://app.notion.com/p/dichen/35296060b89b8051bb9ede794ee64144?v=35296060b89b80368889000c5106df28&p=43d96060b89b80cd8b27e70d0e75d142&pm=s"),
      "43d96060-b89b-80cd-8b27-e70d0e75d142")
equal("block fragment extracted",
      VirtualState.blockID(fromURL: "https://app.notion.com/p/dichen/43d96060b89b80cd8b27e70d0e75d142#c47e9d021a6b4f589e307b2d5c8a1f64"),
      "c47e9d02-1a6b-4f58-9e30-7b2d5c8a1f64")
check("chat URL is ignored",
      VirtualState.pageID(fromURL: "https://app.notion.com/chat?t=3f396060b89b807092c200a97128ecad&spaceId=67b8149f-309b-4c81-8f8e-6d4c37b7bb12") == nil)

print("== identity & block resolver (synthetic notion.db) ==")
do {
    let dbURL = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("notionalia-check-\(UUID().uuidString).db")
    defer { try? FileManager.default.removeItem(at: dbURL) }

    var handle: OpaquePointer?
    let opened = sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK
    check("synthetic sqlite db created", opened)
    if opened, let handle {
        let schema = """
        PRAGMA user_version = 134;
        CREATE TABLE block (
            id TEXT, type TEXT, space_id TEXT, meta_user_id TEXT,
            properties TEXT, format TEXT, content TEXT, parent_id TEXT,
            collection_id TEXT, last_edited_time REAL, alive INTEGER
        );
        CREATE TABLE collection (
            id TEXT, name TEXT, parent_id TEXT, schema TEXT, alive INTEGER
        );
        INSERT INTO block VALUES (
            '43d96060-b89b-80cd-8b27-e70d0e75d142', 'page', 'sp1', 'u1',
            '{"title":[["‣",[["d",{"type":"date","start_date":"2026-12-21","date_format":"relative"}]]],[" "]]}',
            NULL, '["b1111111-1111-1111-1111-111111111111","b2222222-2222-2222-2222-222222222222"]',
            '35296060-b89b-8057-acd5-000baba92a1f', NULL, 1797823226000, 1
        );
        INSERT INTO block VALUES (
            'b1111111-1111-1111-1111-111111111111', 'text', 'sp1', 'u1',
            '{"title":[["Shared line on page one"]]}', NULL, NULL,
            '43d96060-b89b-80cd-8b27-e70d0e75d142', NULL, 1797823226000, 1
        );
        INSERT INTO block VALUES (
            'b2222222-2222-2222-2222-222222222222', 'text', 'sp1', 'u1',
            '{"title":[["Second paragraph on yesterday page"]]}', NULL, NULL,
            '43d96060-b89b-80cd-8b27-e70d0e75d142', NULL, 1797823226000, 1
        );
        INSERT INTO block VALUES (
            '99999999-9999-9999-9999-999999999999', 'page', 'sp1', 'u1',
            '{"title":[["Other Page"]]}', NULL, '["b3333333-3333-3333-3333-333333333333"]',
            'sp1', NULL, 1797823226000, 1
        );
        INSERT INTO block VALUES (
            'b3333333-3333-3333-3333-333333333333', 'text', 'sp1', 'u1',
            '{"title":[["Shared line on page one"]]}', NULL, NULL,
            '99999999-9999-9999-9999-999999999999', NULL, 1797823226000, 1
        );
        INSERT INTO block VALUES (
            '015ff035-5c89-4d88-b6ff-9a2ac9a7fc2e', 'collection_view_page', 'sp1', 'u1',
            '{"title":[["Conspiracy of Sisyphus"]]}', NULL, NULL, 'sp1',
            '33f8f6ca-1c15-4c15-b133-c58d64bcfc4c', 1797823226000, 1
        );
        INSERT INTO collection VALUES (
            '33f8f6ca-1c15-4c15-b133-c58d64bcfc4c', '[["Conspiracy of Sisyphus"]]',
            '015ff035-5c89-4d88-b6ff-9a2ac9a7fc2e',
            '{"title":{"name":"Name","type":"title"},"st01":{"name":"Status","type":"status"}}', 1
        );
        INSERT INTO block VALUES (
            'row11111-1111-1111-1111-111111111111', 'page', 'sp1', 'u1',
            '{"title":[["Ship v0.2"]],"st01":[["In progress"]]}', NULL, NULL,
            '33f8f6ca-1c15-4c15-b133-c58d64bcfc4c', NULL, 1797823229000, 1
        );
        INSERT INTO block VALUES (
            '41796060-b89b-81bf-85bb-d2f969c997f8', 'collection_view_page', 'sp1', 'u1',
            '{"title":[["Memories"]]}', NULL, NULL, 'sp1',
            '41796060-b89b-8103-b65b-000b5b510a6d', 1797823226000, 1
        );
        INSERT INTO collection VALUES (
            '40396060-b89b-8107-906e-000bfdbfd921', '[["Memories"]]',
            '40396060-b89b-817a-9d10-f2352c191831', NULL, 1
        );
        INSERT INTO collection VALUES (
            '41796060-b89b-8103-b65b-000b5b510a6d', '[["Memories"]]',
            '41796060-b89b-81bf-85bb-d2f969c997f8', NULL, 1
        );
        """
        sqlite3_exec(handle, schema, nil, nil, nil)
        sqlite3_close(handle)

        if let store = try? BlockStore(databasePath: dbURL.path, userID: "u1") {
            let tab = VirtualTab(id: "t1",
                                 url: "https://app.notion.com/p/dichen/43d96060b89b80cd8b27e70d0e75d142",
                                 title: "@Yesterday ", isLoaded: true)
            let virtual = VirtualState(spaceID: "sp1", userID: "u1", activeTabID: "t1", tabs: [tab])

            // 1. AX URL resolves @Yesterday immediately with high confidence.
            let axRes = IdentityResolver.resolve(
                windowTitle: "@Yesterday  | Di - Personal",
                windowURL: "https://app.notion.com/p/dichen/43d96060b89b80cd8b27e70d0e75d142#b1111111111111111111111111111111",
                virtual: virtual, store: store)
            equal("ax-url resolves @Yesterday pageID", axRes.pageID, "43d96060-b89b-80cd-8b27-e70d0e75d142")
            equal("ax-url extracts urlBlockID", axRes.urlBlockID, "b1111111-1111-1111-1111-111111111111")
            equal("ax-url source", axRes.source, "ax-url")

            // 2. Virtual state tab title matches @Yesterday even without AX URL.
            let vsRes = IdentityResolver.resolve(
                windowTitle: "@Yesterday  | Di - Personal",
                windowURL: nil, virtual: virtual, store: store)
            equal("virtual-state tab resolves @Yesterday", vsRes.pageID, "43d96060-b89b-80cd-8b27-e70d0e75d142")

            // 3. Relative date fallback works when neither AX URL nor virtual state is available.
            var comps = DateComponents(); comps.year = 2026; comps.month = 12; comps.day = 22; comps.hour = 12
            let dec22 = Calendar.current.date(from: comps)!
            let dateRes = IdentityResolver.resolve(
                windowTitle: "@Yesterday | Di - Personal",
                windowURL: nil, virtual: nil, store: store, now: dec22)
            equal("relative-date fallback resolves @Yesterday", dateRes.pageID, "43d96060-b89b-80cd-8b27-e70d0e75d142")

            // 4. Side/center peek URL resolves peeked page over database.
            let peekRes = IdentityResolver.resolve(
                windowTitle: "Conspiracy of Sisyphus | Di - Personal",
                windowURL: "https://app.notion.com/p/dichen/015ff0355c894d88b6ff9a2ac9a7fc2e?v=abc&p=43d96060b89b80cd8b27e70d0e75d142&pm=s",
                virtual: nil, store: store)
            equal("peek resolves peek pageID", peekRes.pageID, "43d96060-b89b-80cd-8b27-e70d0e75d142")
            equal("peek source", peekRes.source, "ax-url-peek")
            check("peek is not marked as collection", peekRes.collectionID == nil)

            // 5. Full-page database preserves BOTH collection_view_page pageID and collectionID.
            let dbRes = IdentityResolver.resolve(
                windowTitle: "Conspiracy of Sisyphus | Di - Personal",
                windowURL: "https://app.notion.com/p/dichen/015ff0355c894d88b6ff9a2ac9a7fc2e?v=abc",
                virtual: nil, store: store)
            equal("database pageID preserved", dbRes.pageID, "015ff035-5c89-4d88-b6ff-9a2ac9a7fc2e")
            equal("database collectionID preserved", dbRes.collectionID, "33f8f6ca-1c15-4c15-b133-c58d64bcfc4c")

            // 6. Duplicate collection name ("Memories") still resolves full-page database.
            let dupColl = IdentityResolver.resolve(
                windowTitle: "Memories | Di - Personal",
                windowURL: nil, virtual: nil, store: store)
            equal("duplicate collection picks full-page db", dupColl.pageID, "41796060-b89b-81bf-85bb-d2f969c997f8")
            equal("duplicate collection ID", dupColl.collectionID, "41796060-b89b-8103-b65b-000b5b510a6d")

            // 7. Page-scoped BlockResolver disambiguates duplicate text across pages.
            let scoped = BlockResolver.resolve(
                selection: "Shared line on page one",
                pageID: "43d96060-b89b-80cd-8b27-e70d0e75d142",
                store: store)
            equal("page-scoped block match picks current page", scoped.blockID, "b1111111-1111-1111-1111-111111111111")
            equal("page-scoped block match confidence", scoped.confidence, "high")

            // 8. Multi-block selection resolves first block and flags spansMultipleBlocks.
            let multi = BlockResolver.resolve(
                selection: "Shared line on page one\nSecond paragraph on yesterday page",
                pageID: "43d96060-b89b-80cd-8b27-e70d0e75d142",
                store: store)
            equal("multi-block selection finds start block", multi.blockID, "b1111111-1111-1111-1111-111111111111")
            check("multi-block sets spansMultipleBlocks", multi.spansMultipleBlocks)

            // 9. On-demand lazy BlockStore (preloadIndex: false) renders page, database, and local search.
            if let lazy = try? BlockStore(databasePath: dbURL.path, userID: "u1", preloadIndex: false) {
                let doc = MarkdownRenderer(store: lazy).render(pageID: "43d96060-b89b-80cd-8b27-e70d0e75d142")
                check("lazy render includes child blocks", doc.markdown.contains("Second paragraph on yesterday page"))

                let dbSnap = lazy.databaseSnapshot(collectionID: "015ff035-5c89-4d88-b6ff-9a2ac9a7fc2e")
                equal("database snapshot resolves via collection_view_page ID", dbSnap?.collectionID, "33f8f6ca-1c15-4c15-b133-c58d64bcfc4c")
                equal("database snapshot row count", dbSnap?.rows.count, 1)
                check("database markdown includes row title, status, and pageID",
                      (dbSnap?.markdown.contains("Ship v0.2") ?? false)
                      && (dbSnap?.markdown.contains("In progress") ?? false)
                      && (dbSnap?.markdown.contains("row11111-1111-1111-1111-111111111111") ?? false))

                let hits = lazy.searchLocal(query: "Second paragraph")
                equal("local search finds matching block", hits.first?.blockID, "b2222222-2222-2222-2222-222222222222")
                equal("local search maps block to owning page", hits.first?.pageID, "43d96060-b89b-80cd-8b27-e70d0e75d142")
            } else {
                check("lazy BlockStore opened", false)
            }
        } else {
            check("synthetic BlockStore opened", false)
        }
    }
}

// MARK: - Panel visibility

print("== panel visibility ==")
equal("hidden panel stays hidden",
      VisibilityPolicy.onOtherAppActivated(pinned: false, visible: false,
                                           isKeyWindow: false, inputFocused: false),
      VisibilityPolicy.Decision.stayHidden)
equal("pinned panel stays",
      VisibilityPolicy.onOtherAppActivated(pinned: true, visible: true,
                                           isKeyWindow: false, inputFocused: false),
      VisibilityPolicy.Decision.stayPinned)
equal("typing in key window stays",
      VisibilityPolicy.onOtherAppActivated(pinned: false, visible: true,
                                           isKeyWindow: true, inputFocused: true),
      VisibilityPolicy.Decision.stayTyping)
// The regression that shipped in the first M2 build: a stale field editor kept
// inputFocused true forever, so the panel never faded again.
equal("stale focus after resign hides",
      VisibilityPolicy.onOtherAppActivated(pinned: false, visible: true,
                                           isKeyWindow: false, inputFocused: true),
      VisibilityPolicy.Decision.hide)
equal("plain switch hides",
      VisibilityPolicy.onOtherAppActivated(pinned: false, visible: true,
                                           isKeyWindow: false, inputFocused: false),
      VisibilityPolicy.Decision.hide)
equal("unpin while Chrome is front hides",
      VisibilityPolicy.onUnpin(visible: true, notionFrontmost: false, isKeyWindow: false),
      VisibilityPolicy.Decision.hide)
equal("unpin while Notion is front stays",
      VisibilityPolicy.onUnpin(visible: true, notionFrontmost: true, isKeyWindow: false),
      VisibilityPolicy.Decision.stayPinned)
equal("unpin while typing stays",
      VisibilityPolicy.onUnpin(visible: true, notionFrontmost: false, isKeyWindow: true),
      VisibilityPolicy.Decision.stayPinned)

// MARK: - Streaming transport

print("== sse parser ==")
var parser = SSEParser()
var out = parser.feed("data: {\"a\":1}\n\ndata: {\"a\":2}\n\n")
equal("two events in one chunk", out.count, 2)
equal("first payload", out.first?.data, "{\"a\":1}")
equal("second payload", out.last?.data, "{\"a\":2}")

var split = SSEParser()
check("partial event yields nothing", split.feed("data: {\"a\"").isEmpty)
out = split.feed(":1}\n\n")
equal("event completes across chunks", out.count, 1)
equal("joined payload", out.first?.data, "{\"a\":1}")

var crlf = SSEParser()
out = crlf.feed("event: delta\r\ndata: hello\r\n\r\n: heartbeat\n\n")
equal("CRLF framing", out.count, 1)
equal("event name parsed", out.first?.event, "delta")
equal("comment ignored", out.first?.data, "hello")

var multiline = SSEParser()
out = multiline.feed("data: line1\ndata: line2\n\n")
equal("multi-line data joined", out.first?.data, "line1\nline2")

print("== event decode ==")
func decode(_ json: String) -> ChatEvent? { ChatEvent.decode(Data(json.utf8)) }
let deltaJSON = #"{"id":"evt_1","type":"session.text.delta","data":{"sessionID":"ses_1","assistantMessageID":"msg_1","delta":"你好"}}"#
if let event = decode(deltaJSON) {
    equal("delta type", event.type, "session.text.delta")
    equal("delta session", event.sessionID, "ses_1")
    equal("delta text", event.delta, "你好")
    check("delta flagged", event.isTextDelta)
} else {
    check("delta decodes", false)
}
let endedJSON = #"{"type":"session.text.ended","data":{"sessionID":"ses_1","text":"full answer"}}"#
equal("ended carries full text", decode(endedJSON)?.text, "full answer")
let stepJSON = #"{"type":"session.step.started","data":{"sessionID":"ses_1","agent":"build","model":{"id":"m","providerID":"p","variant":"high"}}}"#
let step = decode(stepJSON)
equal("step agent", step?.agent, "build")
equal("step model variant", step?.model?.variant, "high")
let usageJSON = #"{"type":"session.usage.updated","data":{"sessionID":"ses_1","cost":0.0123,"tokens":{"input":10,"output":20,"reasoning":0,"cache":{"read":0,"write":0}}}}"#
equal("usage input", decode(usageJSON)?.tokens?.input, 10)
let askJSON = #"{"type":"permission.asked","data":{"sessionID":"ses_1","id":"per_1","action":"notion_notion-update-page"}}"#
equal("permission id", decode(askJSON)?.permissionID, "per_1")
equal("permission action", decode(askJSON)?.permissionAction, "notion_notion-update-page")

let renamedJSON = #"{"type":"session.renamed","data":{"sessionID":"ses_1","title":"Local-first writing tools"}}"#
equal("rename session", decode(renamedJSON)?.sessionID, "ses_1")
equal("rename title", decode(renamedJSON)?.title, "Local-first writing tools")
check("rename flagged", decode(renamedJSON)?.isRenamed == true)

let failedJSON = #"{"type":"session.execution.failed","data":{"sessionID":"ses_1","error":{"type":"provider.free-limit","message":"Free usage limit reached.","status":429,"retryAfterMs":72390000}}}"#
if let event = decode(failedJSON) {
    equal("error type", event.errorType, "provider.free-limit")
    equal("error status", event.errorStatus, 429)
    equal("error message", event.errorMessage, "Free usage limit reached.")
    equal("retry window", event.errorRetryAfterMs, 72390000)
} else {
    check("failure event decodes", false)
}

print("== stream accumulator ==")
var acc = StreamAccumulator()
acc.appendDelta("he", at: 1.0)
acc.appendDelta("llo", at: 1.1)
equal("deltas accumulate", acc.text, "hello")
check("not final before 300ms idle", !acc.shouldFinalize(at: 1.3))
check("final at 300ms idle", acc.shouldFinalize(at: 1.41))
acc.end(fullText: "hello world", at: 1.5)
equal("ended text wins", acc.text, "hello world")
check("ended always final", acc.shouldFinalize(at: 1.5))

print("== prompt builder ==")
var context = PromptContext(pageTitle: "Cloudflare", pageID: "page-1", lastEdited: 42,
                            document: "# doc", selection: SelectionContext(text: "quote", blockID: "b-1", confidence: "high"))
var prompt = PromptBuilder.build(context: context, userText: "translate")
check("page layer", prompt.contains("[page]") && prompt.contains("title: Cloudflare"))
check("page id layer", prompt.contains("pageID: page-1"))
check("selection layer", prompt.contains("[selection]") && prompt.contains("blockID: b-1"))
check("document layer", prompt.contains("[document]") && prompt.contains("# doc"))
check("user layer last", prompt.hasSuffix("[user]\ntranslate"))
context.document = nil
prompt = PromptBuilder.build(context: context, userText: "again")
check("no document when nil", !prompt.contains("[document]"))
var partial = PromptContext(document: "half")
partial.documentIsPartial = true
check("partial note", PromptBuilder.build(context: partial, userText: "q").contains("only part of it is included"))

var layered = PromptContext(pageTitle: "P", pageID: "pg", lastEdited: 1782978155,
                            outline: "H1 Title · b1", viewport: "visible lines",
                            selection: nil, documentIsPartial: false)
let layeredPrompt = PromptBuilder.build(context: layered, userText: "q")
check("outline layer", layeredPrompt.contains("[outline]\nH1 Title · b1"))
check("viewport layer", layeredPrompt.contains("[viewport]\nvisible lines"))
check("last edited seconds", layeredPrompt.contains("lastEdited: 1782978155"))
check("no document layer", !layeredPrompt.contains("[document]"))
check("fetch hint when document omitted", layeredPrompt.contains("notion-fetch with pageID"))

let dbContext = PromptContext(pageTitle: "Tasks", pageID: "db-page-1",
                              collectionID: "coll-1", blockID: "blk-9",
                              database: "# Tasks\n| Title | pageID |\n| --- | --- |\n| Ship | `row-1` |")
let dbPrompt = PromptBuilder.build(context: dbContext, userText: "list open")
check("database prompt carries pageID", dbPrompt.contains("pageID: db-page-1"))
check("database prompt carries collectionID", dbPrompt.contains("collectionID: coll-1"))
check("database prompt carries dataSourceURL", dbPrompt.contains("dataSourceURL: collection://coll-1"))
check("database prompt carries [database] layer", dbPrompt.contains("[database]\n# Tasks"))
check("standalone blockID included in [page]", dbPrompt.contains("blockID: blk-9"))
check("database prompt hints query-data-sources", dbPrompt.contains("notion-query-data-sources"))

print("== write preview & quick actions ==")
let askWithInputJSON = #"{"type":"permission.asked","data":{"sessionID":"ses_1","id":"per_2","action":"notion_notion-update-page","metadata":{"input":{"page_id":"43d96060-b89b-80cd-8b27-e70d0e75d142","command":"update_content","content_updates":[{"old_str":"Before line","new_str":"After line"}]}}}}"#
if let ev = decode(askWithInputJSON), let preview = ev.permissionPreview {
    check("write preview flagged as notion write", preview.isNotionWrite)
    check("write preview headline includes page prefix", preview.headline.contains("43d96060"))
    check("write preview includes old diff line", preview.detailLines.contains("- Before line"))
    check("write preview includes new diff line", preview.detailLines.contains("+ After line"))
} else {
    check("permission.asked decodes write preview", false)
}
check("plan mode hides build-only quick actions",
      !QuickAction.matching("", isBuildMode: false).contains(where: { $0.id == "apply" }))
check("build mode includes apply quick action",
      QuickAction.matching("app", isBuildMode: true).contains(where: { $0.id == "apply" }))
check("quick action prompt targets selection when present",
      QuickAction.all[0].buildPrompt(hasSelection: true, isBuildMode: false).contains("selected text"))

print("== context budget & deduplication ==")
do {
    let shortDoc = "# Daily Note\nFirst paragraph with details about planning.\nSecond paragraph with conclusion."
    let sameViewport = "Daily Note\nFirst paragraph with details about planning.\nSecond paragraph with conclusion."

    // 1. Short page turn 1: inline [document] + [outline], omit overlapping [viewport].
    let t1 = ContextBudget.decide(
        isCollection: false, document: shortDoc, documentTruncated: false,
        database: nil, outline: "H1 Daily Note · b1", viewport: sameViewport,
        lastEdited: 1000, previousInjectedEditedAt: nil, lastSentViewport: nil,
        declined: false, forceFullDocument: false)
    check("short page turn 1 includes document", t1.includeDocument)
    check("short page turn 1 includes outline", t1.includeOutline)
    check("short page turn 1 omits redundant viewport", !t1.includeViewport)
    check("short page turn 1 has no omittedLongDocumentChars", t1.omittedLongDocumentChars == nil)

    // 2. Short page turn 2 (unchanged): omit document, outline, and viewport.
    let t2 = ContextBudget.decide(
        isCollection: false, document: shortDoc, documentTruncated: false,
        database: nil, outline: "H1 Daily Note · b1", viewport: sameViewport,
        lastEdited: 1000, previousInjectedEditedAt: 1000, lastSentViewport: nil,
        declined: false, forceFullDocument: false)
    check("short page turn 2 omits document", !t2.includeDocument)
    check("short page turn 2 omits outline", !t2.includeOutline)
    check("short page turn 2 omits covered viewport", !t2.includeViewport)

    // 3. Short page turn 2 with fresh unsaved AX typing not yet in notion.db -> includes viewport!
    let freshViewport = "Brand new unsaved paragraph typed just now\nAnother brand new unsaved line"
    let t2Unsaved = ContextBudget.decide(
        isCollection: false, document: shortDoc, documentTruncated: false,
        database: nil, outline: "H1 Daily Note · b1", viewport: freshViewport,
        lastEdited: 1000, previousInjectedEditedAt: 1000, lastSentViewport: nil,
        declined: false, forceFullDocument: false)
    check("unsaved AX edit triggers viewport", t2Unsaved.includeViewport)

    // 4. Long page (> 8,000 chars) turn 1: lazy mode omits [document], sends [outline] + compact [viewport].
    let longDoc = String(repeating: "Long section content with technical details.\n", count: 250)
    let vpTop = "Top section visible on screen right now."
    let longT1 = ContextBudget.decide(
        isCollection: false, document: longDoc, documentTruncated: false,
        database: nil, outline: "H1 Intro · b1", viewport: vpTop,
        lastEdited: 2000, previousInjectedEditedAt: nil, lastSentViewport: nil,
        declined: false, forceFullDocument: false)
    check("long page turn 1 omits full document", !longT1.includeDocument)
    equal("long page turn 1 records omitted char count", longT1.omittedLongDocumentChars, longDoc.count)
    check("long page turn 1 includes outline", longT1.includeOutline)
    check("long page turn 1 includes compact viewport", longT1.includeViewport && longT1.viewportMaxChars == ContextBudget.compactViewportChars)

    // 5. Long page turn 2 without scrolling -> omits document, outline, and unchanged viewport.
    let longT2Same = ContextBudget.decide(
        isCollection: false, document: longDoc, documentTruncated: false,
        database: nil, outline: "H1 Intro · b1", viewport: vpTop,
        lastEdited: 2000, previousInjectedEditedAt: 2000, lastSentViewport: vpTop,
        declined: false, forceFullDocument: false)
    check("long page turn 2 unchanged omits outline", !longT2Same.includeOutline)
    check("long page turn 2 unchanged omits viewport", !longT2Same.includeViewport)

    // 6. Long page turn 3 after scrolling -> includes ONLY the new compact viewport.
    let vpBottom = "Bottom section after user scrolled down."
    let longT3Scrolled = ContextBudget.decide(
        isCollection: false, document: longDoc, documentTruncated: false,
        database: nil, outline: "H1 Intro · b1", viewport: vpBottom,
        lastEdited: 2000, previousInjectedEditedAt: 2000, lastSentViewport: vpTop,
        declined: false, forceFullDocument: false)
    check("long page turn 3 scrolled includes new viewport", longT3Scrolled.includeViewport)
    check("long page turn 3 scrolled still omits outline", !longT3Scrolled.includeOutline)

    // 7. Manual Re-inject on long page forces full [document].
    let forced = ContextBudget.decide(
        isCollection: false, document: longDoc, documentTruncated: false,
        database: nil, outline: "H1 Intro · b1", viewport: vpTop,
        lastEdited: 2000, previousInjectedEditedAt: nil, lastSentViewport: nil,
        declined: false, forceFullDocument: true)
    check("manual re-inject forces full document on long page", forced.includeDocument)
    check("manual re-inject clears omittedLongDocumentChars", forced.omittedLongDocumentChars == nil)

    // 8. PromptBuilder includes documentChars + lazy hint when omittedLongDocumentChars is set.
    let lazyPrompt = PromptBuilder.build(
        context: PromptContext(pageTitle: "Big Doc", pageID: "pg-big", outline: "H1 Intro · b1",
                               viewport: vpTop, omittedLongDocumentChars: 12_500),
        userText: "summarize")
    check("lazy prompt carries documentChars", lazyPrompt.contains("documentChars: 12500"))
    check("lazy prompt hints notionalia_read_page", lazyPrompt.contains("notionalia_read_page"))
}
equal("history strips context layers",
      PromptBuilder.visibleUserText("[page]\ntitle: X\n\n[user]\nhello"), "hello")
equal("history leaves plain text alone",
      PromptBuilder.visibleUserText("just text"), "just text")

print("== session cleanup ==")
let now = Date(timeIntervalSince1970: 1_800_000_000)
func summary(_ id: String, daysAgo: Double) -> SessionSummary {
    SessionSummary(id: id, title: "t", agent: nil, model: nil,
                   updated: Int((now.timeIntervalSince1970 - daysAgo * 86_400) * 1000),
                   directory: nil)
}
let cleanup = OpenCodeClient.SessionCleanup.staleIDs(
    [summary("keep", daysAgo: 30), summary("old", daysAgo: 10), summary("fresh", daysAgo: 1)],
    keeping: ["keep"], olderThanDays: 7, now: now)
equal("cleanup keeps registry sessions", cleanup.contains("keep"), false)
equal("cleanup selects old", cleanup.contains("old"), true)
equal("cleanup ignores fresh", cleanup.contains("fresh"), false)

print("== turn completion ==")
equal("empty turn is discarded",
       TurnCompletion.action(hasText: false, hasContent: false), .discard)
equal("stopped while reasoning is finalized",
       TurnCompletion.action(hasText: false, hasContent: true), .render)
equal("answer text is finalized",
       TurnCompletion.action(hasText: true, hasContent: false), .render)
equal("answer plus tools is finalized",
       TurnCompletion.action(hasText: true, hasContent: true), .render)

print("== attachments ==")
var attached = PromptContext()
attached.attachments = [AttachmentContext(title: "Cloudflare", pageID: "pg-2",
                                          markdown: "# Extra", isPartial: true)]
let attachedPrompt = PromptBuilder.build(context: attached, userText: "q")
check("attached layer", attachedPrompt.contains("[attached]"))
check("attached page id", attachedPrompt.contains("--- 1. Cloudflare (pg-2) (partial)"))
check("attached markdown", attachedPrompt.contains("# Extra"))
check("attached before user", attachedPrompt.range(of: "[attached]")!.lowerBound < attachedPrompt.range(of: "[user]")!.lowerBound)

print("== page picker search & filtering ==")
do {
    let dbURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("notionalia-page-search-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: dbURL) }

    var handle: OpaquePointer?
    let opened = sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK
    check("page search synthetic sqlite db created", opened)
    if opened, let handle {
        var sql = """
        PRAGMA user_version = 134;
        CREATE TABLE block (
            id TEXT, type TEXT, space_id TEXT, meta_user_id TEXT,
            properties TEXT, format TEXT, content TEXT, parent_id TEXT,
            parent_table TEXT, collection_id TEXT, last_edited_time REAL,
            is_template INTEGER, archived_time INTEGER, moved_to_trash_time INTEGER,
            alive INTEGER
        );
        CREATE TABLE collection (
            id TEXT, name TEXT, parent_id TEXT, schema TEXT, alive INTEGER
        );
        -- Orphan Notion AI chat prompt (must be excluded)
        INSERT INTO block VALUES (
            'ai-prompt-1', 'page', 'sp1', 'u1',
            '{"title":[["请帮我检查一下 Project Alpha 的路由器设置为什么不行"]]}',
            NULL, NULL, '00000000-0000-0000-0000-000000000000', 'block', NULL,
            9000000000000, 0, NULL, NULL, 1
        );
        -- Workflow instruction page (must be excluded)
        INSERT INTO block VALUES (
            'wf-page-1', 'page', 'sp1', 'u1',
            '{"title":[["Project Workflow Instructions"]]}',
            NULL, NULL, 'wf-parent-1', 'workflow', NULL,
            8900000000000, 0, NULL, NULL, 1
        );
        -- Database template page (must be excluded)
        INSERT INTO block VALUES (
            'tpl-page-1', 'page', 'sp1', 'u1',
            '{"title":[["Project Template"]]}',
            NULL, NULL, 'coll-1', 'collection', NULL,
            8800000000000, 1, NULL, NULL, 1
        );
        -- Archived and trashed pages (must be excluded)
        INSERT INTO block VALUES (
            'arch-page-1', 'page', 'sp1', 'u1',
            '{"title":[["Project Archived"]]}',
            NULL, NULL, 'sp1', 'space', NULL,
            8700000000000, 0, 1790000000000, NULL, 1
        );
        INSERT INTO block VALUES (
            'trash-page-1', 'page', 'sp1', 'u1',
            '{"title":[["Project Trashed"]]}',
            NULL, NULL, 'sp1', 'space', NULL,
            8600000000000, 0, NULL, 1790000000000, 1
        );
        -- Linked-view-only shell without collection_id (must be excluded)
        INSERT INTO block VALUES (
            'shell-cvp-1', 'collection_view_page', 'sp1', 'u1',
            '{"title":[["Project Home Views"]]}',
            NULL, NULL, 'sp1', 'space', NULL,
            8500000000000, 0, NULL, NULL, 1
        );
        -- Full-page database whose live collection.name supersedes stale block.properties.title
        INSERT INTO block VALUES (
            'cvp-real-1', 'collection_view_page', 'sp1', 'u1',
            '{"title":[["Old DB Title"]]}',
            NULL, NULL, 'sp1', 'space', 'coll-db-1',
            5000000000000, 0, NULL, NULL, 1
        );
        INSERT INTO collection VALUES (
            'coll-db-1', '[["揪心的玩笑与漫长的白日梦"]]', 'cvp-real-1',
            '{"title":{"name":"Name","type":"title"}}', 1
        );
        -- Real pages for ranking tests
        INSERT INTO block VALUES (
            'pg-exact', 'page', 'sp1', 'u1',
            '{"title":[["Project"]]}',
            NULL, NULL, 'sp1', 'space', NULL,
            1000000000000, 0, NULL, NULL, 1
        );
        INSERT INTO block VALUES (
            'pg-prefix-new', 'page', 'sp1', 'u1',
            '{"title":[["Project Alpha: Spec"]]}',
            NULL, NULL, 'sp1', 'space', NULL,
            4000000000000, 0, NULL, NULL, 1
        );
        INSERT INTO block VALUES (
            'pg-multiline', 'page', 'sp1', 'u1',
            '{"title":[["Line One\\nLine Two"]]}',
            NULL, NULL, 'coll-db-1', 'collection', NULL,
            3000000000000, 0, NULL, NULL, 1
        );
        """
        // Add 25 older pages containing "project" to verify we never drop exact/prefix matches via premature limit break.
        for i in 1...25 {
            sql += """
            INSERT INTO block VALUES (
                'pg-filler-\(i)', 'page', 'sp1', 'u1',
                '{"title":[["Misc note about project #\(i)"]]}',
                NULL, NULL, 'sp1', 'space', NULL,
                \(2000000000000 + i * 1000), 0, NULL, NULL, 1
            );
            """
        }
        sqlite3_exec(handle, sql, nil, nil, nil)
        sqlite3_close(handle)

        if let store = try? BlockStore(databasePath: dbURL.path, userID: "u1") {
            let allIDs = Set(store.searchablePages.map(\.id))
            check("excludes null-UUID Notion AI prompt", !allIDs.contains("ai-prompt-1"))
            check("excludes workflow page", !allIDs.contains("wf-page-1"))
            check("excludes template page", !allIDs.contains("tpl-page-1"))
            check("excludes archived page", !allIDs.contains("arch-page-1"))
            check("excludes trashed page", !allIDs.contains("trash-page-1"))
            check("excludes collection_view_page without collection_id", !allIDs.contains("shell-cvp-1"))
            check("includes full-page database with collection_id", allIDs.contains("cvp-real-1"))

            // Empty query returns most recently edited real pages/databases first.
            let recent = store.searchPages(query: "", limit: 3)
            equal("empty query top-1 is newest database", recent.first?.id, "cvp-real-1")
            equal("database prefers live collection.name", recent.first?.title, "揪心的玩笑与漫长的白日梦")
            equal("database flag set on collection_view_page", recent.first?.isDatabase, true)
            equal("empty query top-2 is next newest page", recent.dropFirst().first?.id, "pg-prefix-new")
            equal("multiline page title flattened", recent.dropFirst(2).first?.title, "Line One Line Two")

            // Search ranking evaluates all >25 matches before slicing: exact > prefix > substring.
            let ranked = store.searchPages(query: "project", limit: 10)
            equal("exact match ranked first despite 25+ matches", ranked.first?.id, "pg-exact")
            equal("prefix match ranked second", ranked.dropFirst().first?.id, "pg-prefix-new")
            check("no excluded rows in search results",
                  ranked.allSatisfy { !["ai-prompt-1", "wf-page-1", "tpl-page-1", "arch-page-1", "trash-page-1", "shell-cvp-1"].contains($0.id) })

            // Multi-token search matches across separated words.
            let multi = store.searchPages(query: "alpha spec", limit: 10)
            equal("multi-token query matches page", multi.first?.id, "pg-prefix-new")

            // Full-page database searchable by Chinese title.
            let zh = store.searchPages(query: "揪心", limit: 10)
            equal("database searchable by title", zh.first?.id, "cvp-real-1")

            // searchLocal also excludes orphan AI prompts and workflow rows.
            let localHits = store.searchLocal(query: "project", limit: 20)
            check("searchLocal excludes AI prompt", !localHits.contains(where: { $0.pageID == "ai-prompt-1" }))
            check("searchLocal excludes workflow", !localHits.contains(where: { $0.pageID == "wf-page-1" }))
        } else {
            check("page search synthetic store loaded", false)
        }
    }
}

print("== full-content canvas mode ==")
do {
    // 1. AI chat URL detection (/chat, /ai)
    equal("detects /chat URL", VirtualState.isAIChatURL("https://app.notion.com/chat"), true)
    equal("detects /chat with query", VirtualState.isAIChatURL("https://app.notion.com/chat?t=1"), true)
    equal("detects /ai subpath", VirtualState.isAIChatURL("https://www.notion.so/ai/thread"), true)
    equal("ignores normal page URL", VirtualState.isAIChatURL("https://app.notion.com/p/dichen/43d96060b89b80cd8b27e70d0e75d142"), false)
    equal("ignores /home URL", VirtualState.isAIChatURL("https://app.notion.com/home"), false)

    // 2. Canvas geometry: respects content pane (excluding top tab bar + left sidebar)
    let screen = CGRect(x: 0, y: 0, width: 2560, height: 1415)
    let notionWin = CGRect(x: 100, y: 100, width: 1400, height: 1000)
    let contentPane = CGRect(x: 340, y: 100, width: 1160, height: 960)
    let anchored = PanelPlacement.canvasPlacement(notionWindow: notionWin,
                                                  contentCanvas: contentPane,
                                                  screen: screen)
    equal("canvas preserves left sidebar margin", anchored.frame.minX, 340)
    equal("canvas preserves top tab bar margin", anchored.frame.maxY, 1060)
    equal("canvas width matches content pane", anchored.frame.width, 1160)
    equal("canvas height matches content pane", anchored.frame.height, 960)

    // Fallback when AX content canvas is unavailable still leaves top tab bar uncovered.
    let fallback = PanelPlacement.canvasPlacement(notionWindow: notionWin,
                                                  contentCanvas: nil,
                                                  screen: screen,
                                                  tabBarInset: 40)
    equal("canvas fallback leaves top 40pt tab bar", fallback.frame.maxY, 1060)
    equal("canvas fallback matches notion width", fallback.frame.width, 1400)

    // Clamps to screen bounds if Notion extends off-screen.
    let offscreenNotion = CGRect(x: 1800, y: 100, width: 1200, height: 1000)
    let clipped = PanelPlacement.canvasPlacement(notionWindow: offscreenNotion,
                                                 contentCanvas: nil,
                                                 screen: screen)
    check("canvas clipped to screen right edge", clipped.frame.maxX <= screen.maxX + 0.5)

    // 3. VisibilityPolicy: Canvas always hides when another app activates (even if pinned or typing).
    equal("canvas hides on other app even when pinned",
          VisibilityPolicy.onOtherAppActivated(pinned: true, visible: true,
                                               isKeyWindow: true, inputFocused: true,
                                               isCanvas: true),
          .hide)
    equal("hidden canvas stays hidden",
          VisibilityPolicy.onOtherAppActivated(pinned: true, visible: false,
                                               isKeyWindow: false, inputFocused: false,
                                               isCanvas: true),
          .stayHidden)

    // 4. PromptBuilder emits [workspace] header in workspace mode with attachments.
    let wsPrompt = PromptBuilder.build(
        context: PromptContext(
            attachments: [AttachmentContext(title: "Notionalia", pageID: "pg-1", markdown: "# Spec")],
            workspaceMode: true
        ),
        userText: "summarize across workspace"
    )
    check("workspace prompt includes [workspace]", wsPrompt.contains("[workspace]"))
    check("workspace prompt omits empty [page]", !wsPrompt.contains("[page]"))
    check("workspace prompt keeps [attached]", wsPrompt.contains("[attached]"))
    check("workspace prompt hints local search", wsPrompt.contains("notionalia_search_local"))
}

// MARK: - Summary

print("")
if failures == 0 {
    print("checks passed \(total), failed 0")
    exit(0)
} else {
    print("checks passed \(total - failures), failed \(failures)")
    exit(1)
}
