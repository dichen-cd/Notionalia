import Foundation
import ApplicationServices
import AppKit

public enum AX {
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    @discardableResult
    public static func requestTrust() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    // MARK: Attribute helpers

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        guard let value = attribute(element, kAXChildrenAttribute as String) else { return [] }
        if let arr = value as? [AXUIElement] { return arr }
        if let arr = value as? [Any] {
            return arr.map { $0 as! AXUIElement }
        }
        return []
    }

    public static func frame(_ element: AXUIElement) -> CGRect? {
        guard let posValue = attribute(element, kAXPositionAttribute as String),
              let sizeValue = attribute(element, kAXSizeAttribute as String) else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    public static func role(_ element: AXUIElement) -> String {
        string(element, kAXRoleAttribute as String) ?? ""
    }

    /// Electron/Chromium only builds a full accessibility tree once a client
    /// asks for it. Setting AXManualAccessibility is the documented switch.
    /// Returns true when the attribute was accepted.
    @discardableResult
    public static func enableAccessibility(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        let rc = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return rc == .success
    }

    // MARK: Window

    public static func focusedWindow(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        for attributeName in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let value = attribute(app, attributeName as String) {
                let window = value as! AXUIElement
                if role(window) != "AXApplication" { return window }
            }
        }
        if let windows = attribute(app, kAXWindowsAttribute as String) as? [AXUIElement],
           let first = windows.first(where: { role($0) == "AXWindow" }) {
            return first
        }
        return nil
    }

    public static func windowTitle(pid: pid_t) -> String? {
        guard let window = focusedWindow(pid: pid) else { return nil }
        return string(window, kAXTitleAttribute as String)
    }

    public static func windowFrame(pid: pid_t) -> CGRect? {
        guard let window = focusedWindow(pid: pid) else { return nil }
        return frame(window)
    }

    /// Real-time URL of the Notion `AXWebArea` (e.g. `https://app.notion.com/p/...`).
    /// Takes ~2-3ms and reflects the active page, peek (`?p=`), and `#blockID`
    /// immediately without waiting for `virtual-state.json` to flush.
    public static func webAreaURL(pid: pid_t) -> String? {
        guard let window = focusedWindow(pid: pid),
              let webArea = findWebArea(in: window),
              let value = attribute(webArea, kAXURLAttribute as String) else {
            return nil
        }
        if let url = value as? URL { return url.absoluteString }
        if let str = value as? String, !str.isEmpty { return str }
        return nil
    }

    /// Returns Notion's main content pane in AX coordinates (top-left origin),
    /// excluding the native top tab bar and any docked left navigation sidebar.
    /// Bounded to a shallow walk (< 2ms); returns nil if the window is unavailable.
    public static func contentCanvasFrame(pid: pid_t) -> CGRect? {
        guard let window = focusedWindow(pid: pid),
              let windowFrame = frame(window),
              windowFrame.width > 80, windowFrame.height > 80 else {
            return nil
        }

        let webArea = findWebArea(in: window)
        let webFrame = webArea.flatMap(frame) ?? CGRect(
            x: windowFrame.minX,
            y: windowFrame.minY + 40,
            width: windowFrame.width,
            height: max(0, windowFrame.height - 40)
        )
        // Always keep Notion's top tab/title bar clear (~38pt minimum).
        let topY = max(webFrame.minY, windowFrame.minY + 38)
        let effectiveHeight = max(0, webFrame.maxY - topY)
        guard webFrame.width >= 320, effectiveHeight >= 240 else { return nil }

        var dockedSidebarMaxX: CGFloat?
        if let webArea {
            var stack: [(AXUIElement, Int)] = [(webArea, 0)]
            var visited = 0
            while let (element, depth) = stack.popLast() {
                if visited >= 400 { break }
                visited += 1
                if depth > 12 { continue }

                if depth > 0 {
                    let title = string(element, kAXTitleAttribute as String) ?? ""
                    let subrole = string(element, kAXSubroleAttribute as String) ?? ""
                    let roleDesc = (string(element, kAXRoleDescriptionAttribute as String) ?? "").lowercased()
                    let isSidebarCandidate = title == "Sidebar"
                        || subrole == "AXLandmarkNavigation"
                        || roleDesc == "navigation"
                    if isSidebarCandidate, let f = frame(element) {
                        // A docked sidebar sits flush with the web area's left
                        // edge and spans almost its full height (unlike a hover peek).
                        let flushLeft = abs(f.minX - webFrame.minX) <= 12
                        let sensibleWidth = f.width >= 120 && f.width <= min(480, webFrame.width * 0.45)
                        let fullHeight = f.height >= effectiveHeight * 0.80
                        if flushLeft && sensibleWidth && fullHeight {
                            if dockedSidebarMaxX == nil || f.maxX > dockedSidebarMaxX! {
                                dockedSidebarMaxX = f.maxX
                            }
                            continue
                        }
                    }
                }
                for child in children(element).reversed() {
                    stack.append((child, depth + 1))
                }
            }
        }

        let leftX = dockedSidebarMaxX ?? webFrame.minX
        let canvasWidth = webFrame.maxX - leftX
        if canvasWidth >= 320 {
            return CGRect(x: leftX, y: topY, width: canvasWidth, height: effectiveHeight)
        }
        return CGRect(x: webFrame.minX, y: topY, width: webFrame.width, height: effectiveHeight)
    }

    private static func isDialogElement(_ element: AXUIElement) -> Bool {
        let r = role(element)
        if r == "AXSheet" || r == "AXDialog" { return true }
        let sub = string(element, kAXSubroleAttribute as String) ?? ""
        if sub == "AXApplicationDialog" || sub == "AXDialog" { return true }
        let desc = (string(element, kAXRoleDescriptionAttribute as String) ?? "").lowercased()
        return desc.contains("dialog")
    }

    /// Detects whether Notion currently has a modal/hover overlay (such as
    /// Quick Find / "Search or ask" ⌘K, Settings, or Trash) open over `canvasFrame`
    /// (in AX top-left coordinates). Runs in < 1ms.
    public static func hasContentOverlay(pid: pid_t, canvasFrame: CGRect) -> Bool {
        guard canvasFrame.width > 0, canvasFrame.height > 0 else { return false }
        let app = AXUIElementCreateApplication(pid)

        // Signal 1: Focused element inside a dialog or focused input under our canvas.
        if let focusedRef = attribute(app, kAXFocusedUIElementAttribute as String) {
            let focused = focusedRef as! AXUIElement
            let focusedRole = role(focused)
            if ["AXTextField", "AXSearchField", "AXComboBox"].contains(focusedRole),
               let f = frame(focused), f.width > 40, f.height > 12,
               f.intersects(canvasFrame) {
                return true
            }
            var current: AXUIElement? = focused
            var steps = 0
            while let el = current, steps < 10 {
                steps += 1
                if isDialogElement(el) {
                    if let f = frame(el) {
                        if f.width >= 120 && f.height >= 60 && f.intersects(canvasFrame) {
                            return true
                        }
                    } else {
                        return true
                    }
                }
                if let parent = attribute(el, kAXParentAttribute as String) {
                    current = (parent as! AXUIElement)
                } else {
                    break
                }
            }
        }

        // Signal 2: Shallow check of trailing children of AXWebArea where
        // Notion mounts `.notion-overlay-container` for Settings, Trash, Search, etc.
        guard let window = focusedWindow(pid: pid),
              let webArea = findWebArea(in: window) else {
            return false
        }
        let topChildren = children(webArea)
        var stack: [(AXUIElement, Int)] = topChildren.suffix(4).reversed().map { ($0, 1) }
        var visited = 0
        while let (el, depth) = stack.popLast() {
            if visited >= 120 { break }
            visited += 1
            if isDialogElement(el), let f = frame(el),
               f.width >= 160, f.height >= 80, f.intersects(canvasFrame) {
                return true
            }
            if depth < 6 {
                for child in children(el).reversed() {
                    stack.append((child, depth + 1))
                }
            }
        }
        return false
    }

    /// Locates Notion's native bottom-right floating AI button (`AXPopUpButton`
    /// titled/described `"ai"`) in AX top-left screen coordinates.
    ///
    /// Notion shifts this button up/down when its bottom bar opens or closes,
    /// so anchoring Notionalia's minimized orb above it keeps clear spacing in
    /// both states. Prunes subtrees outside the bottom-right quadrant so the
    /// walk stays under ~1ms even on large pages.
    public static func notionAIButtonFrame(pid: pid_t) -> CGRect? {
        guard let window = focusedWindow(pid: pid),
              let winFrame = frame(window),
              winFrame.width >= 200, winFrame.height >= 200,
              let webArea = findWebArea(in: window) else {
            return nil
        }

        let minSearchX = winFrame.maxX - 220
        let minSearchY = winFrame.maxY - 240
        var stack: [(AXUIElement, Int)] = [(webArea, 0)]
        var visited = 0
        while let (el, depth) = stack.popLast(), visited < 350 {
            visited += 1
            let elFrame = frame(el)
            if let f = elFrame, f.width > 0, f.height > 0,
               (f.maxX < minSearchX || f.maxY < minSearchY) {
                continue
            }
            let r = role(el)
            if r == "AXPopUpButton" || r == "AXButton" {
                let title = (string(el, kAXTitleAttribute as String) ?? "").lowercased()
                let desc = (string(el, kAXDescriptionAttribute as String) ?? "").lowercased()
                if (title == "ai" || desc == "ai" || desc.contains("notion ai")),
                   let f = elFrame,
                   f.width >= 24, f.width <= 84,
                   f.height >= 24, f.height <= 84,
                   f.maxX >= winFrame.maxX - 180,
                   f.maxY >= winFrame.maxY - 220 {
                    return f
                }
            }
            if depth < 12 {
                for child in children(el).reversed() {
                    stack.append((child, depth + 1))
                }
            }
        }
        return nil
    }

    public struct FocusedBlockInfo: Sendable, Equatable {
        public let selectedText: String?
        public let blockText: String?
    }

    /// Passive, read-only AX probe of the active selection or focused Notion
    /// block. Never posts ⌘C or touches the clipboard.
    public static func focusedBlockInfo(pid: pid_t) -> FocusedBlockInfo? {
        let app = AXUIElementCreateApplication(pid)
        var selectedText: String?
        var blockText: String?

        let maxContainerHeight = (windowFrame(pid: pid)?.height ?? 1200) * 0.7

        if let focusedRef = attribute(app, kAXFocusedUIElementAttribute as String) {
            let focused = focusedRef as! AXUIElement
            if let sel = string(focused, kAXSelectedTextAttribute as String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !sel.isEmpty, sel.count < 20_000 {
                selectedText = sel
            }
            // Walk up at most 4 levels to find the enclosing block AXTextArea.
            var current: AXUIElement? = focused
            var steps = 0
            while let el = current, steps < 4 {
                steps += 1
                if role(el) == "AXTextArea" {
                    let roleDesc = string(el, kAXRoleDescriptionAttribute as String) ?? ""
                    let title = string(el, kAXTitleAttribute as String) ?? ""
                    let desc = string(el, kAXDescriptionAttribute as String) ?? ""
                    let isIgnored = roleDesc == "page title"
                        || roleDesc == "editor"
                        || title.contains("comment")
                        || desc.contains("comment")
                    let f = frame(el)
                    let sizeOK = f.map { $0.height <= maxContainerHeight && $0.width >= 60 } ?? true
                    if !isIgnored, sizeOK,
                       let val = string(el, kAXValueAttribute as String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                       !val.isEmpty, val.count < 20_000 {
                        blockText = val
                    }
                    break
                }
                if let parent = attribute(el, kAXParentAttribute as String) {
                    current = (parent as! AXUIElement)
                } else {
                    break
                }
            }
        }

        // Cross-block selections can live on AXWebArea even when the focused
        // element is the outer editor container.
        if selectedText == nil,
           let window = focusedWindow(pid: pid),
           let webArea = findWebArea(in: window),
           let sel = string(webArea, kAXSelectedTextAttribute as String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !sel.isEmpty, sel.count < 20_000 {
            selectedText = sel
        }

        if selectedText == nil && blockText == nil { return nil }
        return FocusedBlockInfo(selectedText: selectedText, blockText: blockText)
    }

    /// All window elements of a process, used to subscribe to move/resize.
    public static func windowElements(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        let windows = attribute(app, kAXWindowsAttribute as String) as? [AXUIElement] ?? []
        return windows.filter { role($0) == "AXWindow" }
    }

    // MARK: Viewport

    public struct ViewportResult {
        public let text: String
        public let nodeCount: Int
        public let source: String
    }

    private struct TextNode {
        let text: String
        let frame: CGRect
        let role: String
    }

    /// Walks the accessibility tree and returns the text that is actually inside
    /// the focused window. Notion virtualises its list, so the tree only contains
    /// materialised (visible) blocks.
    ///
    /// Notion exposes each block twice: an `AXTextArea` whose value is the whole
    /// block (inline formatting included) and child `AXStaticText` nodes that
    /// split it at every inline mark. The text areas are the better viewport
    /// source, so they win whenever present.
    public static func viewportText(pid: pid_t, maxChars: Int = 8000) -> ViewportResult {
        guard let window = focusedWindow(pid: pid) else {
            return ViewportResult(text: "", nodeCount: 0, source: "no-window")
        }
        guard let windowFrame = frame(window), windowFrame.width > 0 else {
            return ViewportResult(text: "", nodeCount: 0, source: "no-frame")
        }

        let contentRect = CGRect(x: windowFrame.minX,
                                 y: windowFrame.minY + 44,
                                 width: windowFrame.width,
                                 height: max(0, windowFrame.height - 44))
        let root = findWebArea(in: window) ?? window
        let maxContainerHeight = windowFrame.height * 0.7

        var textAreas: [TextNode] = []
        var staticTexts: [TextNode] = []
        var visited = 0
        let limit = 30_000
        var stack: [(AXUIElement, Int)] = [(root, 0)]

        while let (element, depth) = stack.popLast() {
            if visited >= limit { break }
            visited += 1
            if depth > 80 { continue }

            let title = string(element, kAXTitleAttribute as String)
            // The sidebar duplicates page titles and is not part of the page.
            if title == "Sidebar" { continue }

            let role = role(element)
            let f = frame(element)

            if let f, f.width > 0, f.height > 0,
               f.intersects(contentRect),
               f.minY >= contentRect.minY - 2, f.minY <= contentRect.maxY {

                if role == "AXTextArea" {
                    if let value = string(element, kAXValueAttribute as String) {
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        // Skip the editor container (it covers most of the window
                        // and repeats the whole document) and empty inputs.
                        if !trimmed.isEmpty, trimmed.count < 20_000,
                           f.width >= 120, f.height <= maxContainerHeight {
                            textAreas.append(TextNode(text: trimmed, frame: f, role: role))
                        }
                    }
                } else if ["AXStaticText", "AXHeading", "AXLink"].contains(role) {
                    var text = string(element, kAXValueAttribute as String)
                    if text == nil || text!.isEmpty {
                        text = string(element, kAXTitleAttribute as String)
                    }
                    if text == nil || text!.isEmpty {
                        text = string(element, kAXDescriptionAttribute as String)
                    }
                    if let text {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty, trimmed.count < 4000, !trimmed.hasPrefix("http") {
                            staticTexts.append(TextNode(text: trimmed, frame: f, role: role))
                        }
                    }
                }
            }

            for child in children(element).reversed() {
                stack.append((child, depth + 1))
            }
        }

        let usingTextAreas = !textAreas.isEmpty
        var nodes = usingTextAreas ? textAreas : staticTexts
        nodes = dominantColumn(nodes)
        nodes.sort { a, b in
            let ay = (a.frame.minY * 2).rounded() / 2
            let by = (b.frame.minY * 2).rounded() / 2
            if abs(ay - by) > 3 { return ay < by }
            return a.frame.minX < b.frame.minX
        }

        var text = ""
        var previous: TextNode?
        for node in nodes {
            if let previous, previous.text == node.text, previous.frame.intersects(node.frame) {
                continue
            }
            let separator: String
            if text.isEmpty {
                separator = ""
            } else if usingTextAreas {
                separator = "\n"
            } else if let previous, abs(previous.frame.minY - node.frame.minY) <= 3 {
                separator = " "
            } else {
                separator = "\n"
            }
            text += separator + node.text
            previous = node
            if text.count >= maxChars { break }
        }

        if text.count > maxChars {
            text = String(text.prefix(maxChars))
        }

        return ViewportResult(text: text, nodeCount: nodes.count,
                              source: usingTextAreas ? "ax-textarea" : "ax-static")
    }

    /// Keeps the densest left-edge cluster. This drops side panels (comments,
    /// backlinks) that share the window but not the editor column.
    private static func dominantColumn(_ nodes: [TextNode]) -> [TextNode] {
        guard nodes.count >= 5 else { return nodes }
        var buckets: [Int: Int] = [:]
        for n in nodes {
            buckets[Int((n.frame.minX / 20).rounded()), default: 0] += 1
        }
        guard let best = buckets.max(by: { $0.value < $1.value }) else { return nodes }
        let center = CGFloat(best.key) * 20
        let filtered = nodes.filter { abs($0.frame.minX - center) <= 200 }
        return filtered.count >= 3 ? filtered : nodes
    }

    static func findWebArea(in root: AXUIElement) -> AXUIElement? {
        var stack: [AXUIElement] = [root]
        var visited = 0
        while let element = stack.popLast() {
            visited += 1
            if visited > 500 { break }
            if role(element) == "AXWebArea" { return element }
            stack.append(contentsOf: children(element))
        }
        return nil
    }

    /// Debug aid: flattened role/value tree (bounded) for probing what Notion exposes.
    public static func dumpTree(pid: pid_t, maxNodes: Int = 2000) -> [String] {
        guard let window = focusedWindow(pid: pid) else { return [] }
        var out: [String] = []
        var stack: [(AXUIElement, Int)] = [(window, 0)]
        while let (element, depth) = stack.popLast() {
            if out.count >= maxNodes { break }
            let r = role(element)
            let title = string(element, kAXTitleAttribute as String) ?? ""
            let value = string(element, kAXValueAttribute as String) ?? ""
            let f = frame(element)
            let rect = f.map { "@\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? ""
            out.append("\(String(repeating: "  ", count: min(depth, 20)))\(r) \(rect) \(title.isEmpty ? "" : "title=\(title.prefix(60))") \(value.isEmpty ? "" : "value=\(value.prefix(80))")")
            for child in children(element).reversed() {
                stack.append((child, depth + 1))
            }
        }
        return out
    }
}
