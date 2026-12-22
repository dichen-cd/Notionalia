import Foundation
import AppKit
import SidecarCore

// MARK: - Options

struct Options {
    var pid: pid_t?
    var title: String?
    var pageID: String?
    var databaseID: String?
    var searchQuery: String?
    var limit = 40
    var selectionText: String?
    var captureSelection = true
    var captureViewport = true
    var renderDocument = true
    var restoreClipboard = true
    var pretty = true
    var dumpAX = false
    var trustPrompt = false
    var activate = false
    var dictionary = false
}

func parseOptions() -> Options {
    var o = Options()
    let args = Array(CommandLine.arguments.dropFirst())
    var i = 0
    while i < args.count {
        let a = args[i]
        switch a {
        case "--pid":
            i += 1; if i < args.count { o.pid = pid_t(args[i]) }
        case "--title":
            i += 1; if i < args.count { o.title = args[i] }
        case "--page-id":
            i += 1; if i < args.count { o.pageID = args[i] }
        case "--database-id":
            i += 1; if i < args.count { o.databaseID = args[i] }
        case "--search":
            i += 1; if i < args.count { o.searchQuery = args[i] }
        case "--limit":
            i += 1; if i < args.count, let n = Int(args[i]) { o.limit = n }
        case "--selection-text":
            i += 1; if i < args.count { o.selectionText = args[i] }
        case "--no-selection": o.captureSelection = false
        case "--no-viewport": o.captureViewport = false
        case "--no-document": o.renderDocument = false
        case "--no-restore": o.restoreClipboard = false
        case "--compact": o.pretty = false
        case "--dump-ax": o.dumpAX = true
        case "--trust": o.trustPrompt = true
        case "--activate": o.activate = true
        case "--dictionary":
            o.dictionary = true
            o.renderDocument = false
            o.captureViewport = false
            o.captureSelection = false
        case "--help", "-h":
            print("""
            notionalia-probe — perception-layer probe

              --pid <n>          target process (default: Notion)
              --title <s>        override the AX window title
              --page-id <id>     override page identity
              --database-id <id> render a cached database schema and rows (JSON)
              --search <q>       search cached pages, databases, and blocks locally
              --limit <n>        max rows/hits for --database-id / --search (default: 40)
              --selection-text   resolve this text as if it were selected (offline test)
              --no-selection     skip clipboard capture
              --no-viewport      skip AX viewport extraction
              --no-document      skip document render
              --no-restore       leave the copied text on the clipboard
              --compact          single-line JSON
              --dump-ax          print the accessibility tree and exit
              --trust            prompt for Accessibility permission
              --activate         activate Notion before capture (test only)
              --dictionary       dump page titles from the cache and exit
            """)
            exit(0)
        default:
            FileHandle.standardError.write(Data("unknown argument: \(a)\n".utf8))
            exit(2)
        }
        i += 1
    }
    return o
}

// MARK: - Helpers

func findNotionApp(pid: pid_t?) -> NSRunningApplication? {
    let apps = NSWorkspace.shared.runningApplications
    if let pid {
        return apps.first { $0.processIdentifier == pid }
    }
    return apps.first { $0.bundleIdentifier == "notion.id" }
}

func jsonString<T: Encodable>(_ value: T, pretty: Bool) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                                     : [.withoutEscapingSlashes]
    guard let data = try? encoder.encode(value) else { return "{}" }
    return String(data: data, encoding: .utf8) ?? "{}"
}

// MARK: - Main

let opts = parseOptions()

if opts.trustPrompt {
    _ = AX.requestTrust()
}

if opts.dictionary {
    do {
        let virtual = VirtualState.load()
        let store = try BlockStore(userID: virtual?.userID)
        let pages = store.blocks.values.filter { $0.type == "page" }
            .map { ["id": $0.id, "title": store.titleText(of: $0)] }
            .sorted { ($0["title"] ?? "") < ($1["title"] ?? "") }
        print(jsonString(pages, pretty: opts.pretty))
    } catch {
        FileHandle.standardError.write(Data("dictionary failed: \(error)\n".utf8))
        exit(1)
    }
    exit(0)
}

if let dbID = opts.databaseID {
    do {
        let virtual = VirtualState.load()
        let store = try BlockStore(userID: virtual?.userID, preloadIndex: false)
        guard let snap = store.databaseSnapshot(collectionID: dbID, limit: opts.limit) else {
            FileHandle.standardError.write(Data("database \(dbID) not found in notion.db\n".utf8))
            exit(1)
        }
        print(jsonString(snap, pretty: opts.pretty))
    } catch {
        FileHandle.standardError.write(Data("database query failed: \(error)\n".utf8))
        exit(1)
    }
    exit(0)
}

if let query = opts.searchQuery {
    do {
        let virtual = VirtualState.load()
        let store = try BlockStore(userID: virtual?.userID, preloadIndex: false)
        let hits = store.searchLocal(query: query, limit: opts.limit)
        print(jsonString(hits, pretty: opts.pretty))
    } catch {
        FileHandle.standardError.write(Data("local search failed: \(error)\n".utf8))
        exit(1)
    }
    exit(0)
}

let app = findNotionApp(pid: opts.pid)
let needsNotionApp = opts.dumpAX || opts.activate || opts.captureViewport || opts.captureSelection || (opts.pageID == nil && opts.title == nil)
if app == nil && needsNotionApp {
    FileHandle.standardError.write(Data("Notion is not running\n".utf8))
    exit(1)
}

let pid = app?.processIdentifier
var errors: [String] = []

if let pid, AX.isTrusted {
    AX.enableAccessibility(pid: pid)
}

if opts.activate, let app {
    app.activate()
    usleep(900_000)
}

if opts.dumpAX, let pid {
    for line in AX.dumpTree(pid: pid) { print(line) }
    exit(0)
}

var timings: [String: Double] = [:]

let frontmost = NSWorkspace.shared.frontmostApplication
let isFrontmost = pid != nil && frontmost?.processIdentifier == pid
let screenLocked = ScreenState.isLocked
let target = TargetInfo(bundleID: app?.bundleIdentifier,
                        name: app?.localizedName,
                        pid: pid ?? 0,
                        frontmost: isFrontmost,
                        screenLocked: screenLocked)

if app != nil {
    if screenLocked {
        errors.append("screen is locked; AX panels are not rendered and the AX tree is degenerate")
    } else if !isFrontmost {
        errors.append("Notion is not frontmost; selection capture skipped")
    }
}

let axTrusted = AX.isTrusted
if app != nil && !axTrusted {
    errors.append("Accessibility permission not granted; AX title/viewport/selection unavailable")
}

// Window title and real-time AXWebArea URL.
var windowTitle: String? = opts.title
var windowURL: String? = nil
if windowTitle == nil, let pid, axTrusted {
    let t0 = Date()
    windowTitle = AX.windowTitle(pid: pid)
    timings["axTitle"] = Date().timeIntervalSince(t0) * 1000
}
if opts.title == nil, opts.pageID == nil, let pid, axTrusted, !screenLocked {
    let t0 = Date()
    windowURL = AX.webAreaURL(pid: pid)
    timings["axURL"] = Date().timeIntervalSince(t0) * 1000
}
if windowTitle == nil, opts.title == nil, opts.pageID == nil {
    errors.append("AX window title unavailable")
}

// Virtual state (user / space / URL cross-check).
let tVirtual = Date()
let virtual = VirtualState.load()
timings["virtualState"] = Date().timeIntervalSince(tVirtual) * 1000

// Block store (skip full page-title index when resolving by explicit --page-id or live AX URL).
let tStore = Date()
var store: BlockStore?
let needsTitleIndex = opts.pageID == nil && windowURL == nil
do {
    store = try BlockStore(userID: virtual?.userID, preloadIndex: needsTitleIndex)
    if let store { timings["blockStore"] = store.loadMS }
} catch {
    errors.append("block store failed: \(error)")
}
let storeLoadMS = Date().timeIntervalSince(tStore) * 1000
if store == nil { timings["blockStore"] = storeLoadMS }

let identity = store.map {
    IdentityResolver.resolve(windowTitle: windowTitle, windowURL: windowURL,
                             virtual: virtual, store: $0, overridePageID: opts.pageID)
}
if let identity {
    errors.append(contentsOf: identity.warnings)
}

// Document.
var document: DocumentSnapshot?
if opts.renderDocument, let identity, let pageID = identity.pageID,
   identity.collectionID == nil, let store {
    let t0 = Date()
    let renderer = MarkdownRenderer(store: store)
    let rendered = renderer.render(pageID: pageID)
    timings["document"] = Date().timeIntervalSince(t0) * 1000
    document = DocumentSnapshot(markdown: rendered.markdown, chars: rendered.chars,
                                blockCount: rendered.blockCount, truncated: rendered.truncated,
                                ms: timings["document"] ?? 0)
}

// Viewport.
var viewport: ViewportSnapshot?
if opts.captureViewport, let pid, axTrusted, !screenLocked {
    let t0 = Date()
    let result = AX.viewportText(pid: pid)
    let ms = Date().timeIntervalSince(t0) * 1000
    timings["viewport"] = ms
    viewport = ViewportSnapshot(text: result.text, source: result.source,
                                nodeCount: result.nodeCount, ms: ms)
}

// Selection. Must happen before any panel takes focus; the CLI has none.
var selection: SelectionSnapshot?
if let forced = opts.selectionText {
    selection = SelectionSnapshot(text: forced, kind: .selection, source: "argument", ms: 0)
} else if opts.captureSelection {
    if !axTrusted {
        selection = SelectionSnapshot(text: nil, kind: .none, source: "no-ax-permission", ms: 0)
    } else if screenLocked {
        selection = SelectionSnapshot(text: nil, kind: .none, source: "screen-locked", ms: 0)
    } else if !isFrontmost {
        selection = SelectionSnapshot(text: nil, kind: .none, source: "not-frontmost", ms: 0)
    } else if let pid {
        let result = SelectionCapture.capture(pid: pid, restore: opts.restoreClipboard)
        timings["selection"] = result.ms
        selection = SelectionSnapshot(text: result.text,
                                      kind: result.text == nil ? .none : .selection,
                                      source: "clipboard", ms: result.ms)
    }
}

// Block resolution.
var block: BlockMatch?
if let text = selection?.text, let store {
    let t0 = Date()
    let resolved = BlockResolver.resolve(selection: text, pageID: identity?.pageID, store: store)
    timings["blockResolver"] = Date().timeIntervalSince(t0) * 1000
    block = BlockMatch(blockID: resolved.blockID, confidence: resolved.confidence,
                       matchedBy: resolved.matchedBy, candidates: resolved.candidates)
    selection?.kind = resolved.kind
} else if let urlBlockID = identity?.urlBlockID {
    block = BlockMatch(blockID: urlBlockID, confidence: "high", matchedBy: "url-fragment")
}

let report = ProbeReport(ok: errors.isEmpty || identity?.pageID != nil,
                         generatedAt: ISO8601DateFormatter().string(from: Date()),
                         target: target, identity: identity, document: document,
                         viewport: viewport, selection: selection, block: block,
                         errors: errors, timings: timings)

print(jsonString(report, pretty: opts.pretty))
