import AppKit
import SidecarCore

/// `notionalia --demo-shot <file>` renders the real panel with canned content.
///
/// README screenshots used to be taken by hand, which meant the panel had to be
/// pointed at someone's Notion page. This composes the same views with demo
/// copy: no Notion access, no model calls, no screen-recording permission, and
/// nothing personal in the image.
@MainActor
enum DemoShot {
    static let size = NSSize(width: 440, height: 700)

    private static let pageTitle = "Local-first writing notes"
    private static let selection = "The best assistant is the one that already knows what you are looking at."
    private static let question = "Tighten this paragraph and list the trade-offs."
    private static let answer = """
    > Local-first tools win because the context is already there — no pasting, no uploading, no second tab.

    The trade-offs:

    1. **Access.** Reading `notion.db` needs Accessibility permission.
    2. **A gate.** Edits go through the Notion MCP server; read-only denies them server-side.
    3. **Scope.** Each page keeps its own conversation.

    Unlock the header and I can apply it with `notion-update-page`.
    """

    static func render(to url: URL) async -> Bool {
        // Resolve dynamic colors (layer backgrounds are CGColors, baked at
        // construction) in light mode so the image matches the README.
        NSApplication.shared.appearance = NSAppearance(named: .aqua)

        let panel = PanelRootView(config: SidecarConfig())
        panel.appearance = NSAppearance(named: .aqua)
        panel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            panel.widthAnchor.constraint(equalToConstant: size.width),
            panel.heightAnchor.constraint(equalToConstant: size.height),
        ])
        panel.setReadOnly(true)
        panel.setPinned(true)
        panel.setAgent("build")
        panel.configureModelMenu(
            models: [ModelInfo(id: "deepseek-v4.1", providerID: "deepseek",
                               name: "DeepSeek V4.1")],
            providerNames: ["deepseek": "DeepSeek"],
            selected: ModelRef(id: "deepseek-v4.1", providerID: "deepseek"),
            defaultHint: nil)
        panel.setPage(title: pageTitle, inContext: true)
        panel.setSelection(selection)
        panel.setFooter(pageID: "5f3c2a1b-9d4e-4c7a-8b1f-2e6d0a9c4f83",
                        blockID: "c47e9d02-1a6b-4f58-9e30-7b2d5c8a1f64")

        panel.frame = NSRect(origin: .zero, size: size)
        panel.layoutSubtreeIfNeeded()

        let window = PanelWindow(contentRect: NSRect(origin: .zero, size: size))
        window.contentView = panel
        // An explicit frame wins over the header's fitting width, exactly as it
        // does in PanelController.
        window.setFrame(NSRect(origin: NSPoint(x: 80, y: 120), size: size), display: false)
        window.orderFrontRegardless()
        panel.layoutSubtreeIfNeeded()

        panel.clearTranscript()
        panel.appendUserMessage(question)
        panel.beginAssistantMessage()
        panel.renderAssistantMessage(answer, final: true)

        // WebKit loads the page asynchronously, then markdown-it, highlight.js
        // and KaTeX render. Wait for the bridge, then let the render settle.
        let deadline = Date().addingTimeInterval(8)
        while !panel.isTranscriptReady, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard panel.isTranscriptReady else {
            Log.write("demo-shot: transcript never became ready")
            window.orderOut(nil)
            return false
        }
        try? await Task.sleep(nanoseconds: 900_000_000)

        let image: NSImage? = await withCheckedContinuation { continuation in
            panel.demoSnapshot { continuation.resume(returning: $0) }
        }
        window.orderOut(nil)

        guard let image,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            Log.write("demo-shot: could not encode PNG")
            return false
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try png.write(to: url)
        } catch {
            Log.write("demo-shot: write failed: \(error.localizedDescription)")
            return false
        }
        print("demo shot: \(url.path) (\(rep.pixelsWide)×\(rep.pixelsHigh))")
        return true
    }
}
