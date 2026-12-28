import AppKit
import SidecarCore
import WebKit

/// The transcript surface. Markdown, code highlighting and KaTeX run inside a
/// local `WKWebView`; Swift only forwards text. Streaming deltas touch a plain
/// text node, and the full render happens when the caller says the block ended.
final class TranscriptWebView: NSView, WKScriptMessageHandler {
    private let webView: WKWebView
    private let trace = ProcessInfo.processInfo.environment["NOTIONALIA_TRACE"] == "1"
    private var ready = false
    private var pending: [[String: Any]] = []

    var onOpenURL: ((URL) -> Void)?
    var onCopy: ((String) -> Void)?
    var onRetry: (() -> Void)?

    override init(frame frameRect: NSRect) {
        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        configuration.userContentController = controller
        configuration.suppressesIncrementalRendering = false
        webView = WKWebView(frame: .zero, configuration: configuration)

        super.init(frame: frameRect)
        controller.add(self, name: "sidecar")

        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsBackForwardNavigationGestures = false
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityIdentifier("sidecar.transcript")
        load()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: - Loading

    static func webDirectory() -> URL? {
        if let override = ProcessInfo.processInfo.environment["NOTIONALIA_WEB_DIR"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let candidates: [URL?] = [
            Bundle.module.resourceURL?.appendingPathComponent("Resources/web", isDirectory: true),
            Bundle.module.resourceURL?.appendingPathComponent("web", isDirectory: true),
            Bundle.module.url(forResource: "Resources", withExtension: nil)?
                .appendingPathComponent("web", isDirectory: true),
        ]
        return candidates.compactMap { $0 }.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("index.html").path)
        }
    }

    private func load() {
        guard let directory = Self.webDirectory() else {
            Log.write("transcript: web assets missing from bundle")
            return
        }
        let index = directory.appendingPathComponent("index.html")
        webView.loadFileURL(index, allowingReadAccessTo: directory)
    }

    // MARK: - Script bridge

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let payload = message.body as? [String: Any],
              let type = payload["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            flushPending()
        case "openURL":
            if let raw = payload["url"] as? String, let url = URL(string: raw) {
                onOpenURL?(url)
            }
        case "copy":
            if let text = payload["text"] as? String { onCopy?(text) }
        case "retry":
            onRetry?()
        case "renderSkipped":
            guard trace else { break }
            Log.write("web: idle render skipped len=\(payload["length"] as? Int ?? 0) tail=\((payload["tail"] as? String ?? "").debugDescription)")
        case "renderDebug":
            guard trace else { break }
            let length = payload["length"] as? Int ?? 0
            let final = payload["final"] as? Bool ?? false
            Log.write("web: render len=\(length) final=\(final)")
        default:
            break
        }
    }

    private func perform(_ op: [String: Any]) {
        guard ready else {
            pending.append(op)
            return
        }
        webView.callAsyncJavaScript("window.sidecar.handle(op)",
                                    arguments: ["op": op],
                                    in: nil,
                                    in: .page) { result in
            if case .failure(let error) = result {
                Log.write("transcript: JS failed: \(error.localizedDescription)")
            }
        }
    }

    private func flushPending() {
        let queued = pending
        pending.removeAll()
        queued.forEach(perform)
    }

    // MARK: - Commands

    func configure(emptyTitle: String, emptySubtitle: String, copy: String,
                   copied: String, thinking: String) {
        perform(["op": "configure", "config": [
            "emptyTitle": emptyTitle,
            "emptySubtitle": emptySubtitle,
            "copy": copy,
            "copied": copied,
            "thinking": thinking,
            "thinkingLive": L10n.t("transcript.thinking_live"),
            "tools": L10n.t("transcript.tools"),
            "image": L10n.t("transcript.image"),
            "jump": L10n.t("transcript.jump"),
            "retry": L10n.t("transcript.retry"),
            "retrying": L10n.t("transcript.retrying"),
            "toolDone": L10n.t("tool.done"),
            "toolFailed": L10n.t("tool.failed"),
        ]])
    }

    func clear() { perform(["op": "clear"]) }

    func setEmptyState(title: String, subtitle: String, showLogo: Bool = false) {
        perform(["op": "emptyState", "title": title, "subtitle": subtitle, "showLogo": showLogo])
    }

    func appendUser(_ text: String) { perform(["op": "user", "text": text]) }

    func discardAssistant() { perform(["op": "discardAssistant"]) }

    /// Renders a stored conversation in one pass; no streaming or animation.
    func replay(_ messages: [ChatMessage]) {
        var items: [[String: Any]] = []
        for message in messages {
            let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let reasoning = message.reasoning?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            switch message.role {
            case .user:
                let visible = PromptBuilder.visibleUserText(text)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !visible.isEmpty else { continue }
                items.append(["role": "user", "text": visible])
            case .assistant:
                // Tool-heavy turns can end with reasoning-only steps; showing
                // the folded thinking and tool list beats dropping them.
                guard !text.isEmpty || !reasoning.isEmpty || !message.tools.isEmpty else { continue }
                var item: [String: Any] = ["role": "assistant", "text": text]
                if !reasoning.isEmpty { item["reasoning"] = reasoning }
                if !message.tools.isEmpty {
                    item["tools"] = message.tools.map {
                        ["name": $0.name, "status": $0.status,
                         "summary": $0.summary, "output": $0.output ?? ""]
                    }
                }
                items.append(item)
            default: continue
            }
        }
        perform(["op": "replay", "items": items])
    }

    func beginAssistant() { perform(["op": "assistantStart"]) }

    func appendDelta(_ text: String) { perform(["op": "delta", "text": text]) }

    func beginReasoning() { perform(["op": "reasoningStart"]) }
    func appendReasoning(_ delta: String) { perform(["op": "reasoningDelta", "text": delta]) }
    func endReasoning() { perform(["op": "reasoningEnd"]) }

    func appendToolCard(_ name: String, status: String, ms: Int) {
        perform(["op": "tool", "name": name, "status": status, "ms": ms])
    }

    /// Markdown render of the current assistant block. `final` relaxes the
    /// stability guard that keeps half-written fences and math out of the DOM.
    func renderAssistant(_ text: String, final: Bool) {
        perform(["op": "render", "text": text, "final": final])
    }

    func notice(_ text: String, error: Bool = false, retry: Bool = false) {
        perform(["op": "notice", "text": text, "error": error, "retry": retry])
    }

    func setUsage(_ text: String) { perform(["op": "usage", "text": text]) }

    func setStreaming(_ streaming: Bool) { perform(["op": "streaming", "on": streaming]) }

    /// Synchronizes the WebView's centered reading column width with the
    /// native Canvas composer width (`nil` restores full-width sidebar mode).
    func setColumnWidth(_ width: CGFloat?) {
        if let width {
            perform(["op": "columnWidth", "width": Int(round(width))])
        } else {
            perform(["op": "columnWidth", "width": NSNull()])
        }
    }

    func clickMessageCopy() {
        let script = "var b=document.querySelector('.msg-copy'); if(!b) 'missing'; else { b.click(); 'clicked' }"
        webView.evaluateJavaScript(script) { result, error in
            Log.write("web: copy click result=\(String(describing: result)) error=\(error?.localizedDescription ?? "")")
        }
    }


    /// `true` once the page has run and queued commands were flushed. Used by
    /// `--demo-shot` so a headless render waits for real content.
    var isReady: Bool { ready }

    /// A PNG-ready snapshot of the visible transcript. Web content lives in
    /// another process, so a view-hierarchy capture would only get the frame.
    func snapshot(_ completion: @escaping (NSImage?) -> Void) {
        let configuration = WKSnapshotConfiguration()
        configuration.rect = webView.bounds
        webView.takeSnapshot(with: configuration) { image, error in
            if let error {
                Log.write("transcript: snapshot failed: \(error.localizedDescription)")
            }
            completion(image)
        }
    }

    /// Headless asset check used by `--self-check`.
    static func assetReport() -> (files: Int, missing: [String]) {
        guard let directory = webDirectory() else { return (0, ["web directory"]) }
        let required = [
            "index.html", "app.css", "app.js", "opencode.svg", "notionalia.svg",
            "vendor/markdown-it.min.js", "vendor/highlight.min.js",
            "vendor/katex.min.js", "vendor/katex.min.css",
            "vendor/fonts/KaTeX_Main-Regular.woff2",
        ]
        var count = 0
        var missing: [String] = []
        for path in required {
            let url = directory.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path),
               (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)??.intValue ?? 0 > 0 {
                count += 1
            } else {
                missing.append(path)
            }
        }
        return (count, missing)
    }
}
