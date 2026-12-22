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
    let result = PanelPlacement.placement(notion: notion, screen: screen,
                                          geometry: geometry, collapsed: true)
    check("collapsed flag", result.collapsed)
    close("capsule width", result.frame.width, PanelPlacement.collapsedSize.width)
    close("capsule height", result.frame.height, PanelPlacement.collapsedSize.height)
    close("capsule at top-right", result.frame.maxY, notion.maxY - 8)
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
            id TEXT, name TEXT, parent_id TEXT, alive INTEGER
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
            '015ff035-5c89-4d88-b6ff-9a2ac9a7fc2e', 1
        );
        INSERT INTO block VALUES (
            '41796060-b89b-81bf-85bb-d2f969c997f8', 'collection_view_page', 'sp1', 'u1',
            '{"title":[["Memories"]]}', NULL, NULL, 'sp1',
            '41796060-b89b-8103-b65b-000b5b510a6d', 1797823226000, 1
        );
        INSERT INTO collection VALUES (
            '40396060-b89b-8107-906e-000bfdbfd921', '[["Memories"]]',
            '40396060-b89b-817a-9d10-f2352c191831', 1
        );
        INSERT INTO collection VALUES (
            '41796060-b89b-8103-b65b-000b5b510a6d', '[["Memories"]]',
            '41796060-b89b-81bf-85bb-d2f969c997f8', 1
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
                              collectionID: "coll-1", blockID: "blk-9")
let dbPrompt = PromptBuilder.build(context: dbContext, userText: "list open")
check("database prompt carries pageID", dbPrompt.contains("pageID: db-page-1"))
check("database prompt carries collectionID", dbPrompt.contains("collectionID: coll-1"))
check("database prompt carries dataSourceURL", dbPrompt.contains("dataSourceURL: collection://coll-1"))
check("standalone blockID included in [page]", dbPrompt.contains("blockID: blk-9"))
check("database prompt hints query-data-sources", dbPrompt.contains("notion-query-data-sources"))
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

// MARK: - Summary

print("")
if failures == 0 {
    print("checks passed \(total), failed 0")
    exit(0)
} else {
    print("checks passed \(total - failures), failed \(failures)")
    exit(1)
}
