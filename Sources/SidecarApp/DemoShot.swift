import AppKit
import SidecarCore

/// `notionalia --demo-shot <file>` renders the real panel views with canned
/// content for README screenshots.
///
/// No Notion access, no model calls, no screen-recording permission, and
/// nothing personal in the rendered images.
@MainActor
enum DemoShot {
    enum Mode {
        case panel
        case canvasHero
        case canvasChat
    }

    static let panelSize = NSSize(width: 440, height: 760)
    static let canvasSize = NSSize(width: 1180, height: 740)

    private static let pageTitle = "Local-first writing notes"
    private static let selection = "The best assistant is the one that already knows what you are looking at."
    private static let question = "Tighten this paragraph and list the trade-offs."
    private static let answer = """
    > Local-first tools win because the context is already there — no pasting, no uploading, no second tab.

    The trade-offs:

    1. **Local context.** `notion.db` is read-only on your Mac.
    2. **Explicit gate.** Plan denies writes; Build previews diffs via MCP.
    3. **Two modes.** Side panel per page, or full-content Canvas.

    Switch to **Build** to apply this with `notion-update-page`.
    """

    private static let canvasQuestion = "Compare the rollout notes in @Q2 Architecture Notes with our open risks."
    private static let canvasAnswer = """
    Here is how the rollout notes line up against the open risks across your workspace:

    1. **Context budget** — Short pages inline the full body on turn 1; long pages send `[outline]` + `[viewport]` and fetch blocks on demand via `notionalia_read_page`.
    2. **Write safety** — **Plan** blocks all Notion MCP writes at the OpenCode server; **Build** renders a diff preview before `notion-update-page` runs.
    3. **Canvas takeover** — Opening Notion's `/chat` tab hands the content pane to Notionalia while keeping Notion's tab bar and sidebar intact.

    ```bash
    notionalia --doctor   # verify guard, OpenCode, MCP and Accessibility
    ```

    Want me to draft a checklist block in **Q2 Architecture Notes**?
    """

    private static func demoHistoryRecords() -> [PanelSessionRecord] {
        let now = Date().timeIntervalSince1970
        return [
            PanelSessionRecord(
                id: "demo-canvas-1",
                title: "Compare Q2 rollout notes and open risks",
                pageTitle: "Workspace",
                pageID: nil,
                agent: "build",
                model: "DeepSeek V4.1",
                updated: now - 180,
                injected: false,
                compacted: false,
                preview: canvasQuestion,
                modelID: "deepseek-v4.1",
                modelProvider: "deepseek"),
            PanelSessionRecord(
                id: "demo-page-1",
                title: "Tighten local-first writing notes",
                pageTitle: "Local-first writing notes",
                pageID: "5f3c2a1b-9d4e-4c7a-8b1f-2e6d0a9c4f83",
                agent: "plan",
                model: "DeepSeek V4.1",
                updated: now - 3_600 * 2,
                injected: true,
                compacted: false,
                preview: question,
                modelID: "deepseek-v4.1",
                modelProvider: "deepseek"),
            PanelSessionRecord(
                id: "demo-page-2",
                title: "Draft MCP permission rules & diff previews",
                pageTitle: "Q2 Architecture Notes",
                pageID: "9c8d7e6f-1a2b-3c4d-5e6f-7a8b9c0d1e2f",
                agent: "build",
                model: "DeepSeek V4.1",
                updated: now - 3_600 * 18,
                injected: true,
                compacted: false,
                preview: "Summarize the write-preview flow",
                modelID: "deepseek-v4.1",
                modelProvider: "deepseek"),
            PanelSessionRecord(
                id: "demo-page-3",
                title: "Reading list synthesis: local-first software",
                pageTitle: "Reading Notes",
                pageID: "1a2b3c4d-5e6f-7a8b-9c0d-1e2f3a4b5c6d",
                agent: "plan",
                model: "DeepSeek V4.1",
                updated: now - 86_400 * 2,
                injected: true,
                compacted: true,
                preview: "Pull key quotes on CRDTs",
                modelID: "deepseek-v4.1",
                modelProvider: "deepseek"),
            PanelSessionRecord(
                id: "demo-page-4",
                title: "Weekly review action items",
                pageTitle: "Weekly Planning",
                pageID: "2b3c4d5e-6f7a-8b9c-0d1e-2f3a4b5c6d7e",
                agent: "build",
                model: "DeepSeek V4.1",
                updated: now - 86_400 * 5,
                injected: true,
                compacted: false,
                preview: "Group unfinished tasks by project",
                modelID: "deepseek-v4.1",
                modelProvider: "deepseek"),
        ]
    }

    static func render(to url: URL, mode: Mode = .panel) async -> Bool {
        // Resolve dynamic colors (layer backgrounds are CGColors, baked at
        // construction) in light mode so screenshots stay crisp in the README.
        NSApplication.shared.appearance = NSAppearance(named: .aqua)

        let size = mode == .panel ? panelSize : canvasSize
        let panel = PanelRootView(config: SidecarConfig())
        panel.appearance = NSAppearance(named: .aqua)
        panel.translatesAutoresizingMaskIntoConstraints = false

        let host = NSView(frame: NSRect(origin: .zero, size: size))
        host.autoresizingMask = [.width, .height]
        host.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            panel.topAnchor.constraint(equalTo: host.topAnchor),
            panel.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])

        panel.configureModelMenu(
            models: [ModelInfo(id: "deepseek-v4.1", providerID: "deepseek",
                               name: "DeepSeek V4.1")],
            providerNames: ["deepseek": "DeepSeek"],
            selected: nil,
            defaultHint: ModelRef(id: "deepseek-v4.1", providerID: "deepseek"))

        let window = PanelWindow(contentRect: NSRect(origin: .zero, size: size))
        window.contentView = host
        window.setFrame(NSRect(origin: NSPoint(x: 80, y: 120), size: size), display: false)
        window.orderFrontRegardless()

        switch mode {
        case .panel:
            panel.setCanvasMode(false)
            panel.setPinned(true)
            panel.setAgent("plan")
            panel.setPage(title: pageTitle, inContext: true)
            panel.setSelection(selection)
            panel.setFooter(pageID: "5f3c2a1b-9d4e-4c7a-8b1f-2e6d0a9c4f83",
                            blockID: "c47e9d02-1a6b-4f58-9e30-7b2d5c8a1f64")
            panel.clearTranscript()
            panel.appendUserMessage(question)
            panel.beginAssistantMessage()
            panel.renderAssistantMessage(answer, final: true)

        case .canvasHero:
            panel.setCanvasMode(true)
            panel.setAgent("build")
            panel.setWorkspaceMode(true, recentPageTitle: "Q2 Architecture Notes")
            panel.updateHistorySidebar(demoHistoryRecords(), currentID: nil)
            panel.clearTranscript()

        case .canvasChat:
            panel.setCanvasMode(true)
            panel.setAgent("build")
            panel.setWorkspaceMode(true, recentPageTitle: "Q2 Architecture Notes")
            panel.updateHistorySidebar(demoHistoryRecords(), currentID: "demo-canvas-1")
            panel.clearTranscript()
            panel.appendUserMessage(canvasQuestion)
            panel.beginAssistantMessage()
            panel.renderAssistantMessage(canvasAnswer, final: true)
            panel.setUsage("2.4k in · 410 out · $0.002")
        }

        host.layoutSubtreeIfNeeded()
        panel.layoutSubtreeIfNeeded()

        // WebKit loads asynchronously, then markdown-it, highlight.js and KaTeX
        // render and CSS custom properties (--column-width) apply.
        let deadline = Date().addingTimeInterval(8)
        while !panel.isTranscriptReady, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard panel.isTranscriptReady else {
            Log.write("demo-shot: transcript never became ready")
            window.orderOut(nil)
            return false
        }
        host.layoutSubtreeIfNeeded()
        panel.layoutSubtreeIfNeeded()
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
