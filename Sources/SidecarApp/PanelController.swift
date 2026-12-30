import AppKit
import SidecarCore

/// Owns the panel: placement, following, visibility and the read-only switch.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private let store: ConfigStore
    private let tracker = NotionTracker()
    private let memory: PanelMemoryStore
    private let window: PanelWindow
    private let root: PanelRootView
    private let orbWindow: PanelWindow
    private let orbView = FloatingOrbView()

    var onOpenSettings: (() -> Void)?

    private var observer: AXWindowObserver?
    private var followTimer: Timer?
    private var localMonitor: Any?

    private var lastNotionRect: CGRect = .zero
    private var currentScreen: CGRect = .zero
    private var screenVisibleFrame: CGRect = .zero
    private var isProgrammaticFrame = false
    /// True from the first mouse-down on a resize strip until the release.
    /// Follow placement must never run during that window: it re-anchors the
    /// panel to the Notion edge, which turns every width change into a jump.
    private var isResizing = false
    private var lastRepositionTime: TimeInterval = 0
    private var lastTitleTime: TimeInterval = 0

    private var collapsed = false
    private var canvasMode = false
    private var canvasTriggeredByAIChat = false
    private var canvasEntryURL: String?
    private var canvasEntryTitle: String?
    private var canvasDismissedForAIChat = false
    private var isOnAIChatRoute = false
    private var lastCanvasAXRect: CGRect = .zero
    private var lastOverlayCheckTime: TimeInterval = 0
    private var cachedNotionAIButtonAX: CGRect?
    private var lastAIButtonCheckTime: TimeInterval = 0
    private var pinned: Bool
    private var readOnly: Bool { root.selectedAgent == "plan" }
    private var userHidden = false
    private var overlay = false

    private var memoryKey: String?
    private var entry: PanelMemoryEntry

    private let chat = ChatSession()
    private let registry: SessionRegistry
    private let notion = NotionContext()
    private var pendingSelection: String?
    /// pageID → page `lastEdited` at the moment the document was injected.
    private var injectedPages: [String: Double] = [:]
    private var compactedPages = Set<String>()
    /// Pages the user explicitly excluded from automatic injection.
    private var suppressedPages = Set<String>()
    /// One-shot switch for the very next message (the chip toggle).
    private var injectionOptOut = false
    /// Armed by manual Re-inject to force full `[document]` even on long pages.
    private var forceFullDocumentNextTurn = false
    /// Raw AX viewport last sent per page/view ID so unchanged viewports are never repeated.
    private var lastSentViewportByPage: [String: String] = [:]
    private var turnCount = 0
    private var injectionRecords: [String: InjectionRecord] = [:]

    struct InjectionRecord {
        var chars: Int
        var turn: Int
        var at: Date
        var lastEdited: Double?
    }
    private var lastPageTitle: String?
    private var lastWindowURL: String?
    private var lastPageID: String?
    private var lastCollectionID: String?
    private var lastIsCollection = false
    private var activeBlockID: String?
    private var lastFocusedBlockText: String?
    private var lastFocusedBlockPageID: String?
    private var lastPassiveBlockText: String?
    private var warnedTitles = Set<String>()
    private var lastUserText: String?
    private var schemaWarned = false

    private struct AttachmentItem {
        let id: String
        let title: String
        let markdown: String
        let truncated: Bool
        var chars: Int { markdown.count }
    }
    private var attachments: [AttachmentItem] = []
    private var identityCache: [String: NotionContext.IdentitySummary] = [:]
    private var identityTask: Task<Void, Never>?
    private var lastMCPCheck = Date.distantPast
    private var mcpWarningShown = false
    private var modelsLoaded = false
    private var modelOverride: ModelRef?
    private var resolvedModel: ModelRef?
    private var activePageID: String?
    private var pageSessionIDs: [String: String] = [:]
    private var workspaceSessionID: String?
    private var lastVisitedPage: (id: String, title: String)?
    private var pageSwitchTask: Task<Void, Never>?
    private let trace = ProcessInfo.processInfo.environment["NOTIONALIA_TRACE"] == "1"

    init(store: ConfigStore) {
        self.store = store
        let registry = SessionRegistry(directory: store.directory)
        self.registry = registry
        for record in registry.sorted {
            if let page = record.pageID, pageSessionIDs[page] == nil {
                pageSessionIDs[page] = record.id
            } else if record.pageID == nil, workspaceSessionID == nil {
                workspaceSessionID = record.id
            }
        }
        memory = PanelMemoryStore(directory: store.directory)
        pinned = store.config.panel.pinned
        entry = PanelMemoryEntry(width: store.config.panel.width)

        let initial = NSRect(x: 0, y: 0, width: store.config.panel.width, height: 600)
        window = PanelWindow(contentRect: initial)
        root = PanelRootView(config: store.config)
        orbWindow = PanelWindow(contentRect: NSRect(origin: .zero, size: PanelPlacement.collapsedSize))
        orbWindow.hasShadow = false
        orbWindow.contentView = orbView
        super.init()

        // The window owns the width; the panel must fit it.
        //
        // With the root view as the content view directly, its own width was a
        // free variable in Auto Layout. Any full-width control whose intrinsic
        // width refused to shrink (the hidden collapsed capsule carries the
        // page title, so a long title meant 575pt + 16pt margins) widened the
        // content view instead of being compressed. The content then overflowed
        // the window to the right, which clipped the header and moved the right
        // resize strip outside the window where it cannot be grabbed. Pinning
        // the panel to a passive host makes the window width required, so the
        // labels compress and truncate as they are supposed to.
        let host = NSView(frame: NSRect(x: 0, y: 0,
                                        width: initial.width, height: initial.height))
        host.autoresizingMask = [.width, .height]
        window.contentView = host
        root.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            root.topAnchor.constraint(equalTo: host.topAnchor),
            root.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        window.delegate = self
        root.onResizeBegan = { [weak self] in self?.isResizing = true }
        root.onResizeEnded = { [weak self] in
            guard let self else { return }
            self.isResizing = false
            // Persist the frame the user actually ended on. Placement only
            // recomputes the offset after this, so a resize always lands where
            // it was dropped instead of snapping back to the old width/anchor.
            self.recordFrame()
        }
        root.setResizeLimits(minWidth: store.config.panel.minWidth,
                             maxWidth: store.config.panel.maxWidth,
                             minHeight: store.config.panel.minHeight)
        root.setPinned(pinned)
        let initialAgent = store.config.agent.default == "build" ? "build" : "plan"
        root.setAgent(initialAgent)
        wireCallbacks()
        wireChat()
        chat.isReadOnly = (initialAgent == "plan")
        chat.mcpServer = store.config.mcpServer
        wireGuard()
        notion.warmUp()
        loadModelsIfNeeded()
        cleanupSessions()
        installKeyMonitor()
    }

    deinit {
        observer?.stop()
        followTimer?.invalidate()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    }

    // MARK: - Wiring

    private func wireCallbacks() {
        root.onAgentChange = { [weak self] agent in
            self?.applyAgentMode(agent)
        }
        root.onTogglePin = { [weak self] in self?.togglePin() }
        root.onToggleCanvas = { [weak self] in self?.toggleCanvas() }
        root.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
        root.onAttachRecentPage = { [weak self] in
            guard let self, let recent = self.lastVisitedPage else { return }
            self.addAttachment(PagePickerViewController.Page(id: recent.id, title: recent.title))
        }
        root.onNewChat = { [weak self] in
            self?.startNewChat()
        }
        root.onCollapse = { [weak self] in self?.collapse() }
        root.onClose = { [weak self] in self?.hide(userInitiated: true) }
        root.onExpand = { [weak self] in self?.expand() }
        orbView.onExpand = { [weak self] in self?.expand() }
        orbView.onOpenCanvas = { [weak self] in
            guard let self else { return }
            self.expand()
            self.enterCanvas(triggeredByAIChat: self.isOnAIChatRoute)
        }
        orbView.onHide = { [weak self] in self?.hide(userInitiated: true) }
        orbView.onDragBegan = { [weak self] in self?.isResizing = true }
        orbView.onDragEnded = { [weak self] origin in
            guard let self else { return }
            self.isResizing = false
            self.recordOrbOrigin(origin)
        }
        orbView.onResetPosition = { [weak self] in
            guard let self else { return }
            self.entry.orbOffsetX = nil
            self.entry.orbOffsetY = nil
            if let key = self.memoryKey {
                self.memory.save(self.entry, for: key)
            }
            self.applyPlacement(force: true)
            Log.write("panel: orb position reset")
        }
        root.onHistory = { [weak self] in
            guard let self else { return }
            if self.canvasMode && self.root.canShowHistorySidebar {
                self.root.toggleHistorySidebar()
                self.refreshHistorySidebar()
                return
            }
            let records = self.registry.sorted
            Log.write("history: \(records.count) record(s), active page \(self.activePageID ?? "nil")")
            self.root.showHistory(records, currentID: self.chat.sessionID)
        }
        root.onHistoryPick = { [weak self] id in
            self?.openHistory(id)
        }
        root.onHistorySidebarWidthChange = { [weak self] width in
            guard let self else { return }
            self.store.config.panel.historySidebarWidth = Double(width)
            self.store.save()
        }
        root.onHistoryRemove = { [weak self] id in
            guard let self else { return }
            self.registry.remove(id: id)
            if self.workspaceSessionID == id {
                self.workspaceSessionID = self.registry.sorted.first(where: { $0.pageID == nil })?.id
            }
            if self.chat.sessionID == id {
                // The session itself stays on the server; just stop pointing at it.
                self.chat.reset()
                self.activePageID = nil
                self.root.clearTranscript()
                if self.isOnAIChatRoute {
                    self.root.setWorkspaceMode(true, recentPageTitle: self.lastVisitedPage?.title)
                } else {
                    self.root.setContextState(self.lastPageTitle == nil ? .notInContext : .willInject)
                }
            }
            self.pageSessionIDs = self.pageSessionIDs.filter { $0.value != id }
            self.refreshHistorySidebar()
            Log.write("history: removed \(id) from the panel list")
        }
        root.onClearSelection = { [weak self] in
            guard let self else { return }
            self.pendingSelection = nil
            self.root.setSelection(nil)
            self.activeBlockID = self.lastWindowURL.flatMap(VirtualState.blockID(fromURL:))
            self.root.setFooter(pageID: self.lastPageID ?? self.lastCollectionID,
                                blockID: self.activeBlockID)
        }
        root.onOpenAccessibility = { PanelController.openAccessibilitySettings() }
        root.onSend = { [weak self] text in
            self?.send(text)
        }
        root.onStop = { [weak self] in
            self?.chat.stop()
        }
        root.onPermissionReply = { [weak self] decision in
            self?.chat.respondPermission(decision)
        }
        root.onRetry = { [weak self] in
            self?.retryLast()
        }
        root.onMention = { [weak self] in
            self?.showPagePicker()
        }
        root.onSlashCommand = { [weak self] in
            self?.showQuickActionPicker()
        }
        root.onQuickAction = { [weak self] action in
            self?.runQuickAction(action)
        }
        root.onAttachmentRemove = { [weak self] id in
            self?.removeAttachment(id)
        }
        root.onContextClick = { [weak self] in
            self?.handleContextClick()
        }
        root.onStartNewSession = { [weak self] in
            self?.startNewSessionFromPopover()
        }
        root.onModelChange = { [weak self] model in
            self?.modelOverride = model
            Log.write("model: selected \(model?.display ?? "default")")
        }
        root.onReinject = { [weak self] in
            guard let self else { return }
            if let keyID = self.lastPageID ?? self.lastCollectionID {
                self.injectedPages.removeValue(forKey: keyID)
                self.compactedPages.remove(keyID)
                self.suppressedPages.remove(keyID)
                self.injectionRecords.removeValue(forKey: keyID)
                self.lastSentViewportByPage.removeValue(forKey: keyID)
            }
            self.injectionOptOut = false
            self.forceFullDocumentNextTurn = true
            self.root.setContextState(.willInject)
            self.root.appendAssistantNotice(L10n.t("context.will_reinject"))
            Log.write("context: manual re-inject armed for \(self.lastPageID ?? self.lastCollectionID ?? "nil")")
        }
        root.onResize = { [weak self] width in
            guard let self else { return }
            entry.width = width
            if let key = memoryKey { memory.save(entry, for: key) }
        }
        root.onResizeHeight = { [weak self] height in
            guard let self else { return }
            entry.height = height
            if let key = memoryKey { memory.save(entry, for: key) }
        }
    }

    /// One path for the New button and Cmd+N: stop the server
    /// turn first, then reset the session and every piece of context state.
    private func startNewChat() {
        if chat.streaming { chat.stop() }
        attachments.removeAll()
        root.clearAttachments()
        lastUserText = nil
        if isOnAIChatRoute {
            workspaceSessionID = nil
        } else if let active = activePageID {
            pageSessionIDs[active] = nil
        }
        activePageID = nil
        mcpWarningShown = false
        lastMCPCheck = .distantPast
        pageSwitchTask?.cancel()
        chat.reset()
        injectedPages.removeAll()
        compactedPages.removeAll()
        suppressedPages.removeAll()
        injectionRecords.removeAll()
        lastSentViewportByPage.removeAll()
        injectionOptOut = false
        forceFullDocumentNextTurn = false
        turnCount = 0
        warnedTitles.removeAll()
        pendingSelection = nil
        activeBlockID = lastWindowURL.flatMap(VirtualState.blockID(fromURL:))
        root.closeContextPopover()
        root.clearTranscript()
        root.setSelection(nil)
        if isOnAIChatRoute {
            root.setFooter(pageID: nil, blockID: nil)
            root.setWorkspaceMode(true, recentPageTitle: lastVisitedPage?.title)
        } else {
            root.setFooter(pageID: lastPageID ?? lastCollectionID, blockID: activeBlockID)
            root.setContextState((lastPageTitle == nil || lastIsCollection) ? .notInContext : .willInject)
        }
        refreshHistorySidebar()
        Log.write("panel: new chat")
    }

    private func refreshHistorySidebar() {
        guard canvasMode else { return }
        root.updateHistorySidebar(registry.sorted, currentID: chat.sessionID)
    }

    private func installKeyMonitor() {
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, window.isKeyWindow else { return event }
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            // ⌘⇧F toggles full-content Canvas mode.
            if mods == [.command, .shift], event.keyCode == 3 {
                toggleCanvas()
                return nil
            }
            // In Canvas mode, forward Notion's Search / Quick Find shortcuts
            // (⌘K = 40, ⌘P = 35) by exiting Canvas back to sidebar first.
            if canvasMode, mods == [.command], (event.keyCode == 40 || event.keyCode == 35) {
                exitCanvas(userDismissed: true)
                tracker.activateAndSendCommandKey(keyCode: CGKeyCode(event.keyCode))
                return nil
            }
            if event.keyCode == 53 {
                if root.hasMarkedText || root.hasOpenPopover {
                    // Let the input method or popover cancel first.
                    return event
                }
                if canvasMode {
                    exitCanvas(userDismissed: true)
                    return nil
                }
                if !collapsed {
                    collapse()
                    return nil
                }
            }
            if mods == [.command], event.keyCode == 45 {
                startNewChat()
                root.focusInput()
                return nil
            }
            return event
        }
    }

    // MARK: - Visibility

    func show(focusInput: Bool) {
        loadModelsIfNeeded()
        guard tracker.isRunning else {
            if collapsed {
                collapsed = false
                orbWindow.orderOut(nil)
            }
            root.appendNotice("notice.no_notion")
            showDetached(focusInput: focusInput)
            Log.write("panel: Notion not running; showing detached panel")
            return
        }
        userHidden = false
        if focusInput && collapsed {
            collapsed = false
            if orbView.activity == .unread { orbView.activity = .idle }
            if let key = memoryKey {
                entry.collapsed = false
                memory.save(entry, for: key)
            }
            orbWindow.orderOut(nil)
        }
        attachObserver()
        applyPlacement(force: true)
        if collapsed {
            window.orderOut(nil)
            orbWindow.alphaValue = 1
            orbWindow.orderFrontRegardless()
        } else {
            orbWindow.orderOut(nil)
            window.alphaValue = overlay ? 0.97 : 1
            window.orderFrontRegardless()
            if focusInput {
                window.makeKey()
                root.focusInput()
                Log.write("panel: focus requested key=\(window.isKeyWindow) appActive=\(NSApp.isActive) responder=\(String(describing: window.firstResponder.map { type(of: $0) }))")
            }
        }
        startFollowTimer()
        updateTrustBanner()
        updateGuardBanner()
        Log.write("panel: shown (focus=\(focusInput) collapsed=\(collapsed))")
    }

    /// Shows at the right edge of the main screen when Notion is not running,
    /// so the "Notion is not running" notice is actually visible.
    private func showDetached(focusInput: Bool) {
        stopFollowTimer()
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let width = store.config.panel.width
            let height = min(600, screen.visibleFrame.height - 40)
            let frame = NSRect(x: screen.visibleFrame.maxX - width - 12,
                               y: screen.visibleFrame.midY - height / 2,
                               width: width,
                               height: height)
            isProgrammaticFrame = true
            window.setFrame(frame, display: false)
            isProgrammaticFrame = false
        }
        window.alphaValue = overlay ? 0.97 : 1
        window.orderFrontRegardless()
        if focusInput {
            window.makeKey()
            root.focusInput()
        }
    }

    func hide(userInitiated: Bool) {
        root.closeContextPopover()
        root.closeHistory()
        if userInitiated { userHidden = true }
        stopFollowTimer()
        if orbWindow.isVisible {
            orbWindow.orderOut(nil)
            Log.write("panel: orb hidden")
        }
        guard window.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self else { return }
            // A show() during the fade wins.
            guard window.alphaValue < 0.05 else { return }
            window.orderOut(nil)
            window.alphaValue = overlay ? 0.97 : 1
            Log.write("panel: hidden")
        })
    }

    /// Hotkey path: capture the selection *before* the panel takes focus, then
    /// toggle. Works both when the panel is hidden and when it is already
    /// visible alongside Notion (just not key). Never activates Notion, so it
    /// is safe while Chrome is frontmost.
    func hotkeyPressed() {
        if window.isVisible, window.isKeyWindow {
            hide(userInitiated: true)
            return
        }
        if !window.isKeyWindow, tracker.isFrontmost, AX.isTrusted, let pid = tracker.pid {
            let axInfo = tracker.focusedBlockInfo()
            let capturedText: String?
            if let axSelected = axInfo?.selectedText, !axSelected.isEmpty {
                capturedText = axSelected
                Log.write("panel: hotkey captured AX selection \(axSelected.count) chars")
            } else {
                let capture = SelectionCapture.capture(pid: pid, restore: true)
                capturedText = capture.text
                if let text = capture.text, !text.isEmpty {
                    Log.write("panel: hotkey captured selection \(text.count) chars in \(Int(capture.ms)) ms")
                }
            }
            if let text = capturedText, !text.isEmpty {
                pendingSelection = text
                root.setSelection(text)
                if let resolved = notion.resolveBlockID(text: text, pageID: lastPageID, refreshIfMissing: true),
                   let bid = resolved.blockID {
                    activeBlockID = bid
                    root.setFooter(pageID: lastPageID ?? lastCollectionID, blockID: bid)
                }
            } else if let blockText = axInfo?.blockText, !blockText.isEmpty {
                lastFocusedBlockText = blockText
                lastFocusedBlockPageID = lastPageID
                if let resolved = notion.resolveBlockID(text: blockText, pageID: lastPageID, refreshIfMissing: true),
                   let bid = resolved.blockID {
                    activeBlockID = bid
                    root.setFooter(pageID: lastPageID ?? lastCollectionID, blockID: bid)
                }
            }
        }
        toggle()
    }

    func toggle() {
        if collapsed {
            show(focusInput: true)
        } else if window.isVisible, window.isKeyWindow {
            hide(userInitiated: true)
        } else if window.isVisible {
            window.makeKey()
            root.focusInput()
        } else {
            show(focusInput: true)
        }
    }

    func notionActivated() {
        Log.write("activate: Notion visible=\(isVisible) collapsed=\(collapsed) pinned=\(pinned) input=\(root.isInputFocused) hidden=\(userHidden) appActive=\(NSApp.isActive)")
        guard !userHidden else { return }
        if !isVisible {
            show(focusInput: false)
        } else if root.isInputFocused, !window.isKeyWindow {
            // Drop the stale field editor so a later switch is judged fresh.
            window.makeFirstResponder(nil)
            Log.write("panel: Notion activated; cleared input focus")
        }
    }

    func otherAppActivated(bundleID: String?) {
        Log.write("activate: \(bundleID ?? "nil") visible=\(isVisible) collapsed=\(collapsed) pinned=\(pinned) canvas=\(canvasMode) input=\(root.isInputFocused) key=\(window.isKeyWindow) appActive=\(NSApp.isActive)")
        guard bundleID != Bundle.main.bundleIdentifier else { return }
        let decision = VisibilityPolicy.onOtherAppActivated(
            pinned: pinned,
            visible: isVisible,
            isKeyWindow: window.isKeyWindow,
            inputFocused: root.isInputFocused,
            isCanvas: canvasMode)
        switch decision {
        case .stayHidden, .stayPinned:
            return
        case .stayTyping:
            Log.write("panel: typing in the input; staying visible for this switch")
        case .hide:
            hide(userInitiated: false)
        }
    }

    func notionTerminated() {
        stopFollowTimer()
        observer?.stop()
        observer = nil
        if isVisible { hide(userInitiated: false) }
    }

    /// Headless composer check (`sidecar --self-check`): the text must wrap
    /// inside the box, grow it to 132pt, and keep scrolling past the cap.
    func selfCheckComposer() {
        for n in [10, 40, 80, 120, 200, 320] {
            root.setInputTextForSelfCheck(String(repeating: "word ", count: n / 5))
            window.contentView?.layoutSubtreeIfNeeded()
            root.layoutSubtreeIfNeeded()
            print("  composer debug chars=\(n) h=\(Int(root.inputHeightForSelfCheck))")
        }
        root.setInputTextForSelfCheck("")
        window.contentView?.layoutSubtreeIfNeeded()
        root.layoutSubtreeIfNeeded()
        let base = root.inputHeightForSelfCheck
        root.setInputTextForSelfCheck("Qwen系列的模型，包括qwen3.8-next和最新的qwen4-35B，设计之初的目标就是为了个人用户在设备本地部署。对于本地部署来说，SSD offloading， 各种精度的量化这些几乎都是必做的。对于把目标设为让个人用户自己部署的千问团队来说，他们为什么不自己下场做模型量化和offloading，反而是让社区来做这件事？")
        window.contentView?.layoutSubtreeIfNeeded()
        root.layoutSubtreeIfNeeded()
        print("composer self-check: cjk=\(Int(root.inputHeightForSelfCheck))")
        root.setInputTextForSelfCheck(String(repeating: "A long prompt line ", count: 30))
        window.contentView?.layoutSubtreeIfNeeded()
        root.layoutSubtreeIfNeeded()
        let grown = root.inputHeightForSelfCheck
        print("composer self-check: base=\(Int(base)) grown=\(Int(grown))")
        root.setInputTextForSelfCheck(String(repeating: "line\n", count: 40))
        window.contentView?.layoutSubtreeIfNeeded()
        root.layoutSubtreeIfNeeded()
        let capped = root.inputHeightForSelfCheck
        print("composer self-check: capped=\(Int(capped))")
        let geometry = root.composerGeometry
        print("composer self-check: box=\(Int(geometry.boxWidth))x\(Int(geometry.boxHeight)) doc=\(Int(geometry.docWidth))x\(Int(geometry.docHeight)) used=\(Int(geometry.used))")
        root.setInputTextForSelfCheck("")
        window.contentView?.layoutSubtreeIfNeeded()
        root.layoutSubtreeIfNeeded()
        if grown <= base + 1 { exit(8) }
        if capped > 152.5 { exit(9) }
        // A text view wider than the clip view wraps off-screen and the caret
        // scrolls the line into an empty region.
        if abs(geometry.docWidth - geometry.boxWidth) > 1 { exit(10) }
        // Wrapped text must fit inside the document view; a document view
        // pinned at the 132pt box height clips every line past the cap.
        if geometry.docHeight + 1 < geometry.used { exit(11) }
        // Past the cap the box stops growing, but the document must keep
        // growing so the scroller can reach the overflow.
        if geometry.used > geometry.boxHeight + 1,
           geometry.docHeight <= geometry.boxHeight + 1 { exit(12) }
    }

    /// Headless layout smoke test (`sidecar --self-check`): builds the panel,
    /// lays it out expanded and collapsed, and reports ambiguous views.
    func selfCheck() {
        let expanded = NSRect(x: 100, y: 100, width: store.config.panel.width, height: 700)
        window.setFrame(expanded, display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        let report = root.layoutReport()
        print("panel self-check: subviews=\(report.subviews) ambiguous=\(report.ambiguous.count) size=\(Int(window.frame.width))x\(Int(window.frame.height))")
        // The content view must match the window. A wider content view (the
        // hidden guard banner used to do this) clips the header and pushes the
        // right resize strip outside the window.
        let contentOK = abs(root.frame.width - window.frame.width) < 0.5
        print("panel self-check: content width \(contentOK ? "matches" : "overflows") \(Int(root.frame.width))")
        if !contentOK { exit(17) }
        // All four edges must be grabbable. The window is borderless and not
        // movable by background drag, so a missing strip means the user's drag
        // does nothing.
        let w = window.frame.width, h = window.frame.height
        let edgePoints: [(String, NSPoint)] = [
            ("left", NSPoint(x: 3, y: h / 2)),
            ("right", NSPoint(x: w - 4, y: h / 2)),
            ("top", NSPoint(x: w / 2, y: h - 4)),
            ("bottom", NSPoint(x: w / 2, y: 3)),
        ]
        for (name, point) in edgePoints {
            let isHandle = root.hitTest(point) is ResizeHandleView
            print("  resize hit \(name) \(Int(point.x)),\(Int(point.y)) -> \(isHandle ? "handle" : "missing")")
            if !isHandle { exit(15) }
        }
        // A left drag widens with the right edge anchored; a right drag widens
        // with the left edge anchored; the top/bottom drags grow the height
        // while the opposite edge stays put. All clamp to the limits.
        let start = NSRect(x: 300, y: 100, width: 440, height: 700)
        let limits = (minW: CGFloat(360), maxW: CGFloat(720), minH: CGFloat(400), maxH: CGFloat(1100))
        func resized(_ dx: CGFloat, _ dy: CGFloat, _ edge: ResizeHandleView.Edge) -> NSRect {
            ResizeHandleView.resizedFrame(start: start, mouseDX: dx, mouseDY: dy,
                                          minWidth: limits.minW, maxWidth: limits.maxW,
                                          minHeight: limits.minH, maxHeight: limits.maxH,
                                          edge: edge)
        }
        let widenLeft = resized(-60, 0, .left)
        let widenRight = resized(60, 0, .right)
        let maxedRight = resized(1000, 0, .right)
        let tallerTop = resized(0, 60, .top)
        let shorterTop = resized(0, -60, .top)
        let tallerBottom = resized(0, -60, .bottom)
        let minTop = resized(0, -1000, .top)
        let maxBottom = resized(0, -1000, .bottom)
        // The moving edge stops at the screen instead of hanging off it.
        let screen = NSRect(x: 0, y: 100, width: 2560, height: 900)
        let topAtScreenTop = ResizeHandleView.resizedFrame(
            start: start, mouseDX: 0, mouseDY: 1000, minWidth: 360, maxWidth: 720,
            minHeight: 400, maxHeight: 1100, edge: .top, screenBounds: screen)
        let bottomAtScreenBottom = ResizeHandleView.resizedFrame(
            start: start, mouseDX: 0, mouseDY: -1000, minWidth: 360, maxWidth: 720,
            minHeight: 400, maxHeight: 1100, edge: .bottom, screenBounds: screen)
        let geometryOK = abs(widenLeft.width - 500) < 0.5
            && abs(widenLeft.maxX - 740) < 0.5
            && abs(widenRight.width - 500) < 0.5
            && abs(widenRight.minX - 300) < 0.5
            && abs(maxedRight.width - 720) < 0.5
            && abs(tallerTop.height - 760) < 0.5
            && abs(tallerTop.minY - 100) < 0.5
            && abs(shorterTop.height - 640) < 0.5
            && abs(shorterTop.minY - 100) < 0.5
            && abs(tallerBottom.height - 760) < 0.5
            && abs(tallerBottom.maxY - 800) < 0.5
            && abs(minTop.height - 400) < 0.5
            && abs(maxBottom.height - 1100) < 0.5
            && abs(maxBottom.maxY - 800) < 0.5
            && abs(topAtScreenTop.maxY - 1000) < 0.5
            && abs(topAtScreenTop.minY - 100) < 0.5
            && abs(bottomAtScreenBottom.minY - 100) < 0.5
            && abs(bottomAtScreenBottom.maxY - 800) < 0.5
        print("panel self-check: resize geometry \(geometryOK ? "ok" : "unexpected")")
        if !geometryOK { exit(16) }
        for name in report.ambiguous { print("  ambiguous: \(name)") }

        orbWindow.setFrame(NSRect(origin: NSPoint(x: 100, y: 100),
                                  size: PanelPlacement.collapsedSize), display: false)
        orbView.layoutSubtreeIfNeeded()
        let orbSizeOK = abs(orbWindow.frame.width - PanelPlacement.collapsedSize.width) < 0.5
            && abs(orbWindow.frame.height - PanelPlacement.collapsedSize.height) < 0.5
            && !orbView.hasAmbiguousLayout
            && orbView.acceptsFirstMouse(for: nil)
            && orbView.hitTest(NSPoint(x: 28, y: 28)) === orbView
        print("panel self-check: floating orb \(Int(orbWindow.frame.width))x\(Int(orbWindow.frame.height)) firstMouse=\(orbView.acceptsFirstMouse(for: nil)) \(orbSizeOK ? "ok" : "unexpected")")
        if !orbSizeOK { exit(20) }

        // A long page title, selection and footer must not widen the panel.
        // The hidden collapsed capsule used to take the page title as its own
        // title: at 12pt medium a long title measured 575pt and, with the
        // 8pt margins, forced the content view to 591pt inside a 440pt window.
        // The right edge (including its resize strip) was then outside the
        // window, so dragging the right edge did nothing except let follow
        // placement move the panel. The content view must stay window-width at
        // every allowed size.
        root.setPage(title: String(repeating: "How should a panel size itself when the page title is very long? ",
                                   count: 6), inContext: true)
        root.setSelection(String(repeating: "A long selection line that must not set a minimum width. ",
                                 count: 4))
        root.setFooter(pageID: "42696060-b89b-81a6-9d1c-e85cf358426e",
                       blockID: "c47e9d02-1a6b-4f58-9e30-7b2d5c8a1f64")
        root.showPermission(action: "notion-update-page",
                            preview: WritePreview(headline: "Update page · 42696060 (update_content)",
                                                  detailLines: ["- Old line that is fairly long to verify wrapping and compression inside 360pt width",
                                                                "+ New line with replacement content for the Notion block"],
                                                  isNotionWrite: true))
        var longContentOK = true
        for width in [360, 440, 720] as [CGFloat] {
            window.setFrame(NSRect(x: 100, y: 100, width: width, height: 700), display: false)
            window.contentView?.layoutSubtreeIfNeeded()
            root.layoutSubtreeIfNeeded()
            let matches = abs(root.frame.width - window.frame.width) < 0.5
            if !matches { longContentOK = false }
            print("  long title width \(Int(width)) -> content \(Int(root.frame.width)) \(matches ? "ok" : "overflows")")
        }
        root.hidePermission()
        print("panel self-check: long content fits \(longContentOK ? "ok" : "unexpected")")
        if !longContentOK { exit(18) }

        // Exercise full-content Canvas mode at medium and wide desktop
        // dimensions (both empty centered Hero and active conversation layout),
        // verifying the responsive composer width (72% proportional up to 780pt)
        // and resizable history sidebar (220..420pt, default 280pt).
        root.clearTranscript()
        root.setCanvasMode(true)
        root.setWorkspaceMode(true, recentPageTitle: "Conspiracy of Sisyphus")
        root.setHistorySidebarWidthForSelfCheck(PanelRootView.defaultHistorySidebarWidth)
        window.setFrame(NSRect(x: 100, y: 100, width: 1120, height: 800), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        root.layoutSubtreeIfNeeded()
        let heroReport = root.layoutReport()
        let expectedMedSidebar = PanelRootView.clampedHistorySidebarWidth(
            PanelRootView.defaultHistorySidebarWidth, totalWidth: 1120)
        let expectedMedW = PanelRootView.canvasComposerWidth(forStageWidth: 1120 - expectedMedSidebar)
        let medComposerW = root.composerWidthForSelfCheck
        let medWidthOK = abs(medComposerW - expectedMedW) < 1.0
            && abs(root.historySidebarWidthForSelfCheck - expectedMedSidebar) < 1.0
        let heroFits = abs(root.frame.width - window.frame.width) < 0.5 && heroReport.ambiguous.isEmpty && medWidthOK
        print("panel self-check: canvas hero subviews=\(heroReport.subviews) ambiguous=\(heroReport.ambiguous.count) root=\(Int(root.frame.width)) win=\(Int(window.frame.width)) sidebar=\(Int(root.historySidebarWidthForSelfCheck)) composer=\(Int(medComposerW))/\(Int(expectedMedW)) \(heroFits ? "ok" : "unexpected")")
        for name in heroReport.ambiguous { print("  hero ambiguous: \(name)") }

        window.setFrame(NSRect(x: 100, y: 100, width: 1440, height: 860), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        root.layoutSubtreeIfNeeded()
        let wideReport = root.layoutReport()
        let expectedWideW = PanelRootView.canvasComposerWidth(forStageWidth: 1440 - expectedMedSidebar)
        let wideComposerW = root.composerWidthForSelfCheck
        let wideWidthOK = abs(wideComposerW - expectedWideW) < 1.0 && abs(wideComposerW - 780) < 1.0
        let wideFits = abs(root.frame.width - window.frame.width) < 0.5 && wideReport.ambiguous.isEmpty && wideWidthOK
        print("panel self-check: canvas wide subviews=\(wideReport.subviews) ambiguous=\(wideReport.ambiguous.count) root=\(Int(root.frame.width)) win=\(Int(window.frame.width)) composer=\(Int(wideComposerW))/\(Int(expectedWideW)) \(wideFits ? "ok" : "unexpected")")
        for name in wideReport.ambiguous { print("  wide ambiguous: \(name)") }

        // Verify resizable history sidebar clamping (min 220, max 420) and live
        // composer recalculation without layout ambiguity.
        var sidebarResizeOK = true
        for (requested, expected) in [(120 as CGFloat, 220 as CGFloat), (360, 360), (900, 420)] {
            root.setHistorySidebarWidthForSelfCheck(requested)
            window.contentView?.layoutSubtreeIfNeeded()
            root.layoutSubtreeIfNeeded()
            let rep = root.layoutReport()
            let actualSidebar = root.historySidebarWidthForSelfCheck
            let expectedComposer = PanelRootView.canvasComposerWidth(forStageWidth: 1440 - expected)
            let actualComposer = root.composerWidthForSelfCheck
            let ok = abs(actualSidebar - expected) < 1.0
                && abs(actualComposer - expectedComposer) < 1.0
                && rep.ambiguous.isEmpty
            if !ok { sidebarResizeOK = false }
            print("  canvas sidebar \(Int(requested))->\(Int(actualSidebar))/\(Int(expected)) composer=\(Int(actualComposer))/\(Int(expectedComposer)) ambiguous=\(rep.ambiguous.count) \(ok ? "ok" : "unexpected")")
        }
        root.setHistorySidebarWidthForSelfCheck(CGFloat(store.config.panel.historySidebarWidth))

        root.appendUserMessage("Self-check conversation layout")
        window.contentView?.layoutSubtreeIfNeeded()
        root.layoutSubtreeIfNeeded()
        let canvasReport = root.layoutReport()
        let chatComposerW = root.composerWidthForSelfCheck
        let expectedChatW = PanelRootView.canvasComposerWidth(
            forStageWidth: 1440 - root.historySidebarWidthForSelfCheck)
        let canvasFits = heroFits && wideFits && sidebarResizeOK
            && abs(root.frame.width - window.frame.width) < 0.5
            && canvasReport.ambiguous.isEmpty && abs(chatComposerW - expectedChatW) < 1.0
        print("panel self-check: canvas chat subviews=\(canvasReport.subviews) ambiguous=\(canvasReport.ambiguous.count) root=\(Int(root.frame.width)) win=\(Int(window.frame.width)) composer=\(Int(chatComposerW))/\(Int(expectedChatW)) \(canvasFits ? "ok" : "unexpected")")
        for name in canvasReport.ambiguous { print("  canvas ambiguous: \(name)") }
        root.clearTranscript()
        root.setWorkspaceMode(false)
        root.setCanvasMode(false)
        if !canvasFits { exit(19) }

        if !report.ambiguous.isEmpty {
            exit(2)
        }
    }

    var isPinned: Bool { pinned }
    var isVisible: Bool { window.isVisible || orbWindow.isVisible }

    func togglePin() {
        pinned.toggle()
        store.config.panel.pinned = pinned
        store.save()
        root.setPinned(pinned)
        if pinned {
            if !isVisible { show(focusInput: false) }
        } else if VisibilityPolicy.onUnpin(visible: isVisible,
                                           notionFrontmost: tracker.isFrontmost,
                                           isKeyWindow: window.isKeyWindow) == .hide {
            // Unpinning while another app is frontmost should take effect now,
            // not at the next app switch.
            Log.write("panel: unpinned while another app is frontmost; hiding")
            hide(userInitiated: false)
        }
        Log.write("panel: pinned = \(pinned)")
    }

    // MARK: - Collapse & Canvas

    func toggleCanvas() {
        if canvasMode {
            exitCanvas(userDismissed: true)
        } else {
            canvasDismissedForAIChat = false
            enterCanvas(triggeredByAIChat: isOnAIChatRoute)
        }
    }

    func enterCanvas(triggeredByAIChat: Bool) {
        guard !canvasMode else { return }
        Log.write("panel: enter canvas (aiChat=\(triggeredByAIChat))")
        if collapsed {
            collapsed = false
            if orbView.activity == .unread { orbView.activity = .idle }
            orbWindow.orderOut(nil)
            if let key = memoryKey {
                entry.collapsed = false
                memory.save(entry, for: key)
            }
        }
        canvasMode = true
        canvasTriggeredByAIChat = triggeredByAIChat
        canvasEntryURL = lastWindowURL
        canvasEntryTitle = lastPageTitle
        root.closeContextPopover()
        root.closeHistory()
        window.hasShadow = false
        window.alphaValue = 1
        root.setCanvasMode(true)
        if triggeredByAIChat {
            switchToWorkspaceSession()
            root.setWorkspaceMode(true, recentPageTitle: lastVisitedPage?.title)
            root.setFooter(pageID: nil, blockID: nil)
        }
        refreshHistorySidebar()
        applyPlacement(force: true)
        if !window.isVisible {
            userHidden = false
            window.orderFrontRegardless()
            startFollowTimer()
        }
        if !triggeredByAIChat {
            window.makeKey()
            root.focusInput()
        }
    }

    func exitCanvas(userDismissed: Bool) {
        guard canvasMode else { return }
        Log.write("panel: exit canvas (userDismissed=\(userDismissed) aiChat=\(isOnAIChatRoute))")
        canvasMode = false
        if userDismissed && isOnAIChatRoute {
            canvasDismissedForAIChat = true
        }
        canvasTriggeredByAIChat = false
        canvasEntryURL = nil
        canvasEntryTitle = nil
        lastCanvasAXRect = .zero
        window.hasShadow = true
        root.setCanvasMode(false)
        if !isOnAIChatRoute {
            root.setWorkspaceMode(false)
        }
        applyPlacement(force: true)
        window.alphaValue = overlay ? 0.97 : 1
    }

    func collapse() {
        if canvasMode {
            exitCanvas(userDismissed: true)
        }
        guard !collapsed else { return }
        Log.write("panel: collapse to floating orb")
        collapsed = true
        root.closeContextPopover()
        root.closeHistory()
        window.makeFirstResponder(nil)
        if let key = memoryKey {
            entry.collapsed = true
            memory.save(entry, for: key)
        }
        applyPlacement(force: true)
        window.orderOut(nil)
        orbWindow.alphaValue = 1
        orbWindow.orderFrontRegardless()
    }

    func expand() {
        guard collapsed else { return }
        Log.write("panel: expand from floating orb")
        collapsed = false
        if orbView.activity == .unread { orbView.activity = .idle }
        if let key = memoryKey {
            entry.collapsed = false
            memory.save(entry, for: key)
        }
        orbWindow.orderOut(nil)
        applyPlacement(force: true)
        window.alphaValue = overlay ? 0.97 : 1
        window.orderFrontRegardless()
        window.makeKey()
        root.focusInput()
    }

    // MARK: - Follow

    private func attachObserver() {
        guard let pid = tracker.pid else { return }
        tracker.ensureAccessibilityEnabled()
        if observer == nil {
            observer = AXWindowObserver(pid: pid) { [weak self] in
                self?.scheduleReposition()
            }
            observer?.start()
            Log.write("panel: AX observer attached to pid \(pid)")
        } else {
            observer?.refreshWindows()
        }
    }

    private func startFollowTimer() {
        guard followTimer == nil else { return }
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        followTimer = timer
    }

    private func stopFollowTimer() {
        followTimer?.invalidate()
        followTimer = nil
    }

    private func tick() {
        guard tracker.isRunning else {
            notionTerminated()
            return
        }
        if observer == nil { attachObserver() }
        applyPlacement(force: false)
        updateTitleIfNeeded()
        checkNotionOverlayIfNeeded()
        updateTrustBanner()
        enforceVisibility()
    }

    /// Exits full-content Canvas back to sidebar immediately whenever Notion
    /// opens a modal/hover overlay (Quick Find `⌘K`/`⌘P`, Settings, Trash, etc.)
    /// over our covered content region.
    private func checkNotionOverlayIfNeeded() {
        guard canvasMode, window.isVisible, !lastCanvasAXRect.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastOverlayCheckTime >= 0.12 else { return }
        lastOverlayCheckTime = now
        if tracker.hasContentOverlay(canvasFrame: lastCanvasAXRect) {
            Log.write("canvas: Notion overlay detected over content area; returning to sidebar")
            exitCanvas(userDismissed: true)
        }
    }

    /// Belt and braces for the fade-out. App-activation notifications are the
    /// primary signal, but they only arrive on a *change* of frontmost app:
    /// click inside the app that is already frontmost and nothing is posted.
    /// The panel would then stay on screen with its one-switch typing
    /// exception. Checking the real frontmost app on every follow tick (and
    /// requiring that the panel is not key, so a hotkey-opened panel over
    /// Chrome is not dismissed) makes the fade unconditional.
    private func enforceVisibility() {
        guard isVisible, !userHidden else { return }
        if !canvasMode {
            guard !pinned, !window.isKeyWindow else { return }
        }
        // A popover (history, context, model picker) takes key from the panel
        // while it is open. Do not treat that as "the user left".
        guard !NSApp.windows.contains(where: { $0 !== window && $0 !== orbWindow && $0.isVisible }) else { return }
        guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        guard front != NotionTracker.bundleID, front != Bundle.main.bundleIdentifier else { return }
        Log.write("panel: frontmost is \(front); hiding without an activation notification")
        hide(userInitiated: false)
    }

    private func scheduleReposition() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastRepositionTime >= 1.0 / 60.0 else { return }
        lastRepositionTime = now
        applyPlacement(force: false)
    }

    private func updateTitleIfNeeded() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTitleTime >= 0.4 else { return }
        lastTitleTime = now
        let windowTitle = tracker.focusedWindowTitle()
        let windowURL = tracker.focusedWindowURL()
        let isAIChat = windowURL.map(VirtualState.isAIChatURL) ?? false

        if isAIChat {
            let enteredNow = !isOnAIChatRoute
            isOnAIChatRoute = true
            lastWindowURL = windowURL
            lastPageTitle = L10n.t("context.workspace")
            lastPageID = nil
            lastCollectionID = nil
            lastIsCollection = false
            activeBlockID = nil
            root.setWorkspaceMode(true, recentPageTitle: lastVisitedPage?.title)
            root.setFooter(pageID: nil, blockID: nil)
            if store.config.panel.takeoverAIChat,
               !canvasMode,
               !canvasDismissedForAIChat,
               !userHidden {
                enterCanvas(triggeredByAIChat: true)
            } else if enteredNow, !canvasMode {
                switchToWorkspaceSession()
            }
            return
        }

        if isOnAIChatRoute {
            isOnAIChatRoute = false
            canvasDismissedForAIChat = false
            root.setWorkspaceMode(false)
            if canvasMode {
                exitCanvas(userDismissed: false)
            }
        }

        let title = IdentityResolver.pageTitle(fromWindowTitle: windowTitle)
        if title != lastPageTitle || windowURL != lastWindowURL {
            // If the user clicked another tab or sidebar page while manually
            // in Canvas mode, they want to read that page — return to sidebar.
            if canvasMode {
                let urlChanged = windowURL != nil && canvasEntryURL != nil && windowURL != canvasEntryURL
                let titleChangedWithoutURL = windowURL == nil && title != canvasEntryTitle
                if urlChanged || titleChangedWithoutURL {
                    Log.write("canvas: navigated to another page; returning to sidebar")
                    exitCanvas(userDismissed: false)
                }
            }
            let titleChanged = title != lastPageTitle
            lastPageTitle = title
            lastWindowURL = windowURL
            lastPageID = nil
            lastCollectionID = nil
            lastIsCollection = false
            activeBlockID = windowURL.flatMap(VirtualState.blockID(fromURL:))
            lastFocusedBlockText = nil
            lastFocusedBlockPageID = nil
            lastPassiveBlockText = nil
            root.setWorkspaceMode(false)
            root.setPageTitle(title)
            // A new window title or URL means a different page view until
            // identity says otherwise; never leave the old page's context state behind.
            root.setFooter(pageID: nil, blockID: activeBlockID)
            root.setContextState(.notInContext)
            if titleChanged, store.config.session.scope == "global", let title = title, !title.isEmpty {
                root.appendAssistantNotice(L10n.t("context.switched", title))
            }
            resolveIdentity(windowTitle: windowTitle, title: title, windowURL: windowURL)
            return
        }
        updateFocusedBlockIfNeeded()
    }

    /// Passively resolves the currently focused/selected block while Notion is
    /// frontmost using read-only AX attributes (no ⌘C, no clipboard noise).
    private func updateFocusedBlockIfNeeded() {
        guard tracker.isFrontmost, AX.isTrusted, pendingSelection == nil else { return }
        guard let info = tracker.focusedBlockInfo() else { return }
        let candidate = info.selectedText ?? info.blockText
        guard let candidate, !candidate.isEmpty, candidate != lastPassiveBlockText else { return }
        lastPassiveBlockText = candidate
        lastFocusedBlockText = candidate
        lastFocusedBlockPageID = lastPageID
        if let resolved = notion.resolveBlockID(text: candidate, pageID: lastPageID),
           let bid = resolved.blockID, bid != activeBlockID {
            activeBlockID = bid
            root.setFooter(pageID: lastPageID ?? lastCollectionID, blockID: bid)
        }
    }

    private func resolveIdentity(windowTitle: String?, title: String?, windowURL: String?) {
        identityTask?.cancel()
        guard title != nil || windowURL != nil else { return }
        let cacheKey: String?
        if let windowURL, !windowURL.isEmpty {
            cacheKey = windowURL
        } else if let title, !title.hasPrefix("@") {
            cacheKey = "title:" + title
        } else {
            cacheKey = nil
        }
        if let cacheKey, let cached = identityCache[cacheKey] {
            applyIdentity(cached)
            return
        }
        if let warm = notion.identity(windowTitle: windowTitle, windowURL: windowURL),
           warm.cachedInStore || warm.isCollection {
            if let cacheKey, warm.pageID != nil || warm.collectionID != nil {
                identityCache[cacheKey] = warm
            }
            applyIdentity(warm)
            Log.write("identity: warm store title=\(title ?? "nil") page=\(warm.pageID ?? "nil") collection=\(warm.collectionID ?? "nil")")
            return
        }
        // If AX URL already gave us a pageID that isn't in the warm store yet
        // (e.g. a brand-new page), surface it right away while refreshing from disk.
        if let windowURL, let parsed = VirtualState.parseURL(windowURL), let pid = parsed.pageID {
            root.setFooter(pageID: pid, blockID: parsed.blockID ?? activeBlockID)
        }
        let expectedTitle = title
        let expectedURL = windowURL
        identityTask = Task { [weak self] in
            let summary = await Task.detached(priority: .utility) {
                NotionContext.resolveIdentity(windowTitle: windowTitle, windowURL: windowURL)
            }.value
            guard !Task.isCancelled, let self,
                  self.lastPageTitle == expectedTitle,
                  self.lastWindowURL == expectedURL,
                  let summary else { return }
            if let cacheKey, (summary.pageID != nil || summary.collectionID != nil), summary.cachedInStore {
                self.identityCache[cacheKey] = summary
            }
            self.applyIdentity(summary)
        }
    }

    private func applyIdentity(_ summary: NotionContext.IdentitySummary) {
        lastPageID = summary.pageID
        lastCollectionID = summary.collectionID
        lastIsCollection = summary.isCollection
        if let pid = summary.pageID {
            let label = summary.title ?? lastPageTitle ?? ""
            if !label.isEmpty { lastVisitedPage = (pid, label) }
        }
        if let resolvedTitle = summary.title, !resolvedTitle.isEmpty,
           resolvedTitle != lastPageTitle {
            root.setPageTitle(resolvedTitle)
        }
        if let urlBlock = summary.urlBlockID {
            activeBlockID = urlBlock
        }
        let footerID = summary.pageID ?? summary.collectionID
        if store.config.session.scope == "page" {
            switchToPage(footerID, isCollection: summary.isCollection)
            checkNotionMCPIfNeeded()
            Log.write("identity: title=\(summary.title ?? lastPageTitle ?? "nil") page=\(summary.pageID ?? "nil") collection=\(summary.collectionID ?? "nil")")
            return
        }
        checkNotionMCPIfNeeded()
        root.setFooter(pageID: footerID, blockID: activeBlockID)
        switch root.currentContextState {
        case .inContext, .compacted, .suppressed:
            break
        case .willInject, .notInContext:
            guard let keyID = footerID else {
                root.setContextState(.notInContext)
                break
            }
            // Coming back to a page or database that this session already carries
            // must not look like a fresh injection (and must not re-send it).
            if injectionOptOut || suppressedPages.contains(keyID) {
                root.setContextState(.suppressed)
            } else if let injectedAt = injectedPages[keyID],
                      !(summary.lastEdited.map { $0 > injectedAt + 0.5 } ?? false) {
                root.setContextState(compactedPages.contains(keyID) ? .compacted : .inContext)
            } else {
                root.setContextState(.willInject)
            }
        }
        Log.write("identity: title=\(summary.title ?? lastPageTitle ?? "nil") page=\(summary.pageID ?? "nil") collection=\(summary.collectionID ?? "nil")")
    }

    private func updateTrustBanner() {
        root.showTrustBanner(!AX.isTrusted)
    }

    // MARK: - Workspace guard

    private func wireGuard() {
        root.onRepairGuard = { [weak self] in
            guard let self else { return }
            let remaining = WorkspaceGuard.repair(server: self.store.config.mcpServer)
            self.root.showGuardBanner(!remaining.isEmpty)
            if remaining.isEmpty {
                self.root.appendAssistantNotice(L10n.t("guard.fixed"))
                Log.write("guard: repaired from the panel")
            } else {
                for issue in remaining { Log.write("guard: still broken: \(issue)") }
            }
        }
    }

    /// The write lock depends on the guard file, so surface drift instead of
    /// degrading silently.
    private func updateGuardBanner() {
        let issues = WorkspaceGuard.issues(server: store.config.mcpServer)
        if !issues.isEmpty {
            Log.write("guard: \(issues.joined(separator: "; "))")
        }
        root.showGuardBanner(!issues.isEmpty)
    }

    // MARK: - Placement

    private func applyPlacement(force: Bool) {
        // Never fight the user mid-drag. `pressedMouseButtons` alone is not
        // enough: a synthetic or slow drag can report 0 between events, and a
        // placement tick then re-anchors the panel mid-gesture.
        if !force, isResizing || NSEvent.pressedMouseButtons != 0 { return }
        guard let axFrame = tracker.focusedWindowFrame() else { return }

        let notion = PanelPlacement.appKitFrame(fromAX: axFrame, primaryHeight: primaryHeight)
        if let host = screen(containing: notion) {
            currentScreen = host.frame
            screenVisibleFrame = host.visibleFrame
        } else if screenVisibleFrame.isEmpty {
            return
        }
        lastNotionRect = notion

        if canvasMode {
            let canvasAX = tracker.contentCanvasFrame()
            lastCanvasAXRect = canvasAX ?? CGRect(
                x: axFrame.minX,
                y: axFrame.minY + 40,
                width: axFrame.width,
                height: max(240, axFrame.height - 40)
            )
            let canvasAppKit = canvasAX.map {
                PanelPlacement.appKitFrame(fromAX: $0, primaryHeight: primaryHeight)
            }
            let result = PanelPlacement.canvasPlacement(notionWindow: notion,
                                                        contentCanvas: canvasAppKit,
                                                        screen: screenVisibleFrame)
            let target = result.frame
            guard target.width > 0, target.height > 0 else { return }
            let current = window.frame
            if !force,
               abs(target.minX - current.minX) < 0.5,
               abs(target.minY - current.minY) < 0.5,
               abs(target.width - current.width) < 0.5,
               abs(target.height - current.height) < 0.5 {
                return
            }
            isProgrammaticFrame = true
            window.setFrame(target, display: false)
            isProgrammaticFrame = false
            return
        }

        let key = PanelMemoryStore.bucketKey(bundleID: NotionTracker.bundleID,
                                             windowSize: notion.size)
        if memoryKey != key {
            memoryKey = key
            let saved = memory.entry(for: key)
            entry = saved ?? PanelMemoryEntry(width: store.config.panel.width,
                                              collapsed: collapsed)
            entry.width = min(max(entry.width, store.config.panel.minWidth),
                              store.config.panel.maxWidth)
            if collapsed != entry.collapsed {
                collapsed = entry.collapsed
                if isVisible {
                    if collapsed {
                        window.orderOut(nil)
                        orbWindow.alphaValue = 1
                        orbWindow.orderFrontRegardless()
                    } else {
                        orbWindow.orderOut(nil)
                        window.alphaValue = overlay ? 0.97 : 1
                        window.orderFrontRegardless()
                    }
                }
            }
            Log.write("panel: layout bucket \(key) width=\(Int(entry.width)) height=\(entry.height.map { String(Int($0)) } ?? "ratio") collapsed=\(collapsed)")
        }

        let geometry = currentGeometry()
        var aiButtonAppKit: CGRect?
        if collapsed {
            let now = ProcessInfo.processInfo.systemUptime
            if force || now - lastAIButtonCheckTime >= 0.35 {
                lastAIButtonCheckTime = now
                cachedNotionAIButtonAX = tracker.notionAIButtonFrame()
            }
            if let axAI = cachedNotionAIButtonAX {
                aiButtonAppKit = PanelPlacement.appKitFrame(fromAX: axAI, primaryHeight: primaryHeight)
            }
        }
        let result = PanelPlacement.placement(notion: notion,
                                              screen: screenVisibleFrame,
                                              geometry: geometry,
                                              offset: entry.offset,
                                              collapsed: collapsed,
                                              notionAIButton: aiButtonAppKit,
                                              orbOffset: entry.orbOffset)

        if collapsed {
            let target = result.frame
            let current = orbWindow.frame
            if force
                || abs(target.minX - current.minX) >= 0.5
                || abs(target.minY - current.minY) >= 0.5
                || abs(target.width - current.width) >= 0.5
                || abs(target.height - current.height) >= 0.5 {
                isProgrammaticFrame = true
                orbWindow.setFrame(target, display: false)
                isProgrammaticFrame = false
            }
            return
        }

        if result.overlays != overlay {
            overlay = result.overlays
            if window.isVisible { window.alphaValue = overlay ? 0.97 : 1 }
        }

        let target = result.frame
        let current = window.frame
        if !force,
           abs(target.minX - current.minX) < 0.5,
           abs(target.minY - current.minY) < 0.5,
           abs(target.width - current.width) < 0.5,
           abs(target.height - current.height) < 0.5 {
            return
        }

        isProgrammaticFrame = true
        window.setFrame(target, display: false)
        isProgrammaticFrame = false
        if trace {
            let dx = target.minX - notion.maxX
            Log.write("trace place notion=\(fmt(notion)) panel=\(fmt(target)) dx=\(String(format: "%.1f", dx)) overlay=\(overlay) collapsed=\(collapsed)")
        }
    }

    private func fmt(_ r: CGRect) -> String {
        String(format: "%.1f,%.1f %.1fx%.1f", r.minX, r.minY, r.width, r.height)
    }

    private var primaryHeight: CGFloat {
        let primary = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        return primary?.frame.height ?? 1440
    }

    private func screen(containing rect: CGRect) -> NSScreen? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return match
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    // MARK: - Remembered frame

    private func recordOrbOrigin(_ origin: NSPoint) {
        guard let axRect = tracker.focusedWindowFrame() else { return }
        let notion = PanelPlacement.appKitFrame(fromAX: axRect, primaryHeight: primaryHeight)
        let aiButtonAppKit = cachedNotionAIButtonAX.map {
            PanelPlacement.appKitFrame(fromAX: $0, primaryHeight: primaryHeight)
        }
        let base = PanelPlacement.collapsedDefaultOrigin(notion: notion,
                                                         notionAIButton: aiButtonAppKit)
        entry.orbOffsetX = Double(origin.x - base.x)
        entry.orbOffsetY = Double(origin.y - base.y)
        let key = PanelMemoryStore.bucketKey(bundleID: NotionTracker.bundleID,
                                             windowSize: notion.size)
        memoryKey = key
        memory.save(entry, for: key)
        Log.write("panel: remembered orb offset=(\(Int(entry.orbOffsetX ?? 0)),\(Int(entry.orbOffsetY ?? 0)))")
    }

    /// Placement and `recordFrame` must build the same geometry, otherwise the
    /// offset is measured against a different height than the one placement
    /// applies and the panel drifts on every tick.
    private func currentGeometry() -> PanelGeometry {
        PanelGeometry(width: entry.width,
                      height: entry.height.map { CGFloat($0) },
                      minWidth: store.config.panel.minWidth,
                      maxWidth: store.config.panel.maxWidth,
                      heightRatio: store.config.panel.heightRatio,
                      gap: store.config.panel.gap,
                      minHeight: store.config.panel.minHeight)
    }

    private func recordFrame() {
        guard !isProgrammaticFrame, !collapsed, !canvasMode else { return }
        // Size intermediates are skipped: one authoritative record happens
        // when the resize strip is released.
        guard !isResizing else { return }
        guard lastNotionRect.width > 0, !screenVisibleFrame.isEmpty,
              let key = memoryKey else { return }
        // Placement will use `entry.width`, so measure the offset against that
        // same width. Measuring against the previous width is what let a
        // rejected width turn into a large bogus offset and a visible jump.
        entry.width = Double(window.frame.width)
        let geometry = currentGeometry()
        let base = PanelPlacement.placement(notion: lastNotionRect,
                                            screen: screenVisibleFrame,
                                            geometry: geometry,
                                            offset: .zero,
                                            collapsed: false)
        entry.offsetX = Double(window.frame.minX - base.frame.minX)
        entry.offsetY = Double(window.frame.minY - base.frame.minY)
        entry.collapsed = false
        memory.save(entry, for: key)
    }

    func windowDidMove(_ notification: Notification) {
        recordFrame()
    }

    func windowDidResize(_ notification: Notification) {
        recordFrame()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // Any explicit focus means the panel should stay until dismissed.
        userHidden = false
        Log.write("panel: became key appActive=\(NSApp.isActive)")
    }

    func windowDidResignKey(_ notification: Notification) {
        Log.write("panel: resigned key")
    }

    // MARK: - Accessibility prompt

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}


// MARK: - Chat

extension PanelController {
    private func wireChat() {
        chat.onSessionCreated = { [weak self] id, title, agent in
            guard let self else { return }
            // `title` is the page-name fallback; OpenCode replaces it with an
            // LLM summary through `session.renamed` after the first prompt.
            let isWorkspace = self.isOnAIChatRoute
            let pageID = isWorkspace ? nil : self.lastPageID
            let pageTitle = isWorkspace ? L10n.t("context.workspace") : (self.lastPageTitle ?? title)
            self.registry.upsert(PanelSessionRecord(
                id: id, title: title, pageTitle: pageTitle,
                pageID: pageID, agent: agent,
                model: self.root.selectedModel?.display, updated: Date().timeIntervalSince1970,
                injected: false, compacted: false, preview: nil,
                modelID: nil, modelProvider: nil))
            if let page = pageID {
                self.pageSessionIDs[page] = id
            } else {
                self.workspaceSessionID = id
            }
            self.refreshHistorySidebar()
        }
        chat.onSessionRenamed = { [weak self] id, title in
            guard let self else { return }
            self.registry.update(id: id) { $0.title = title }
            self.refreshHistorySidebar()
            Log.write("history: session \(id) title -> \(title)")
        }
        chat.onAssistantStart = { [weak self] in
            self?.root.beginAssistantMessage()
        }
        chat.onAssistantDiscard = { [weak self] in
            self?.root.discardAssistantMessage()
        }
        chat.onDelta = { [weak self] delta in
            guard let self else { return }
            if self.orbView.activity == .thinking {
                self.orbView.activity = .streaming
            }
            self.root.appendAssistantDelta(delta)
        }
        chat.onRender = { [weak self] markdown, final in
            self?.root.renderAssistantMessage(markdown, final: final)
        }
        chat.onUsage = { [weak self] usage in
            self?.root.setUsage(usage)
        }
        chat.onStreamingChanged = { [weak self] streaming in
            guard let self else { return }
            self.root.setStreaming(streaming)
            if streaming {
                self.orbView.activity = .thinking
            } else if self.collapsed,
                      self.orbView.activity == .thinking || self.orbView.activity == .streaming {
                self.orbView.activity = .unread
            } else {
                self.orbView.activity = .idle
            }
        }
        chat.onAgentModel = { [weak self] agent, modelText in
            guard let self else { return }
            self.root.setAgent(agent)
            self.chat.isReadOnly = (agent == "plan")
            // `modelText` is the display form; the full ref comes from the
            // session's event model below.
        }
        chat.onModelResolved = { [weak self] model in
            guard let self else { return }
            self.resolvedModel = model
            self.root.showActualModel(model)
            // The first turn's step event arrives after the send returns, so
            // fill the model into the record here rather than at send time.
            if let id = self.chat.sessionID {
                self.registry.update(id: id) {
                    $0.modelID = model.id
                    $0.modelProvider = model.providerID
                    $0.model = model.display
                }
            }
        }
        chat.onNotice = { [weak self] text in
            self?.root.appendAssistantNotice(text)
        }
        chat.onError = { [weak self] text in
            self?.root.appendAssistantNotice(text, error: true, retry: true)
        }
        chat.onPermission = { [weak self] request in
            guard let self else { return }
            if self.collapsed {
                self.expand()
            } else if !self.window.isVisible {
                self.show(focusInput: false)
            }
            self.root.showPermission(action: request.action, preview: request.preview)
            Log.write("permission: asked for \(request.action)")
        }
        chat.onPermissionResolved = { [weak self] in
            self?.root.hidePermission()
        }
        chat.onToolActivity = { [weak self] name in
            guard let name else { return }
            Log.write("tool: using \(name)")
            self?.root.showTool(name)
        }
        chat.onToolEnded = { [weak self] in
            self?.root.hideTool()
        }
        chat.onToolCard = { [weak self] name, status, ms in
            self?.root.appendToolCard(name, status: status, ms: ms)
        }
        chat.onReasoningStart = { [weak self] in self?.root.beginReasoning() }
        chat.onReasoningDelta = { [weak self] delta in self?.root.appendReasoning(delta) }
        chat.onReasoningEnd = { [weak self] in self?.root.endReasoning() }
        chat.onCompaction = { [weak self] in
            guard let self else { return }
            if let pageID = self.lastPageID { self.compactedPages.insert(pageID) }
            if self.lastPageID != nil { self.root.setContextState(.compacted) }
        }
    }



























    private func retryLast() {
        guard !chat.streaming, let text = lastUserText else { return }
        Log.write("chat: retry last prompt")
        root.appendAssistantNotice(L10n.t("notice.retrying"))
        send(text, appendUser: false)
    }

    private func send(_ text: String, appendUser: Bool = true) {
        guard !chat.streaming else { return }
        lastUserText = text
        checkNotionMCPIfNeeded()
        if appendUser { root.appendUserMessage(text) }
        Log.write("panel: send \(text.count) chars")

        let windowTitle = tracker.focusedWindowTitle()
        let windowURL = tracker.focusedWindowURL()
        let inWorkspaceMode = isOnAIChatRoute || (windowURL.map(VirtualState.isAIChatURL) ?? false)

        if inWorkspaceMode {
            let attachmentContexts = attachments.map {
                AttachmentContext(title: $0.title, pageID: $0.id,
                                  markdown: $0.markdown, isPartial: $0.truncated)
            }
            let context = PromptContext(attachments: attachmentContexts, workspaceMode: true)
            let prompt = PromptBuilder.build(context: context, userText: text)
            let agent = root.selectedAgent
            let title = L10n.t("context.workspace")
            let turn = turnCount + 1

            pendingSelection = nil
            root.setSelection(nil)
            if !attachments.isEmpty {
                Log.write("attachments: sending \(attachments.count) page(s) in workspace mode")
                attachments.removeAll()
                root.clearAttachments()
            }

            Task { [weak self] in
                guard let self else { return }
                do {
                    try await chat.send(prompt: prompt, agent: agent, model: self.modelOverride, title: title)
                    self.turnCount = turn
                    if let id = self.chat.sessionID {
                        self.workspaceSessionID = id
                        let existing = self.registry.record(id: id)
                        self.registry.upsert(PanelSessionRecord(
                            id: id,
                            title: existing?.title ?? title,
                            pageTitle: L10n.t("context.workspace"),
                            pageID: nil,
                            agent: agent,
                            model: self.root.selectedModel?.display,
                            updated: Date().timeIntervalSince1970,
                            injected: false,
                            compacted: false,
                            preview: text,
                            modelID: (self.modelOverride ?? self.resolvedModel)?.id,
                            modelProvider: (self.modelOverride ?? self.resolvedModel)?.providerID))
                        self.refreshHistorySidebar()
                    }
                    Log.write("chat: sent workspace prompt \(prompt.count) chars")
                } catch {
                    self.root.appendAssistantNotice(self.message(for: error), error: true, retry: true)
                    self.root.setStreaming(false)
                }
            }
            return
        }

        // The viewport is only materialised for the visible list, so it is the
        // one layer that still works for database windows and long pages.
        let viewport = tracker.pid.flatMap { pid -> String? in
            guard AX.isTrusted else { return nil }
            tracker.ensureAccessibilityEnabled()
            let result = AX.viewportText(pid: pid, maxChars: 4_000)
            return result.text.isEmpty ? nil : result.text
        }
        let focusedText = lastFocusedBlockPageID == lastPageID ? lastFocusedBlockText : nil
        let snapshot = notion.snapshot(windowTitle: windowTitle,
                                       windowURL: windowURL,
                                       selection: pendingSelection,
                                       focusedBlockText: focusedText,
                                       viewport: viewport,
                                       maxDocumentChars: store.config.context.maxDocChars)
        if let title = snapshot.title {
            lastPageTitle = title
            root.setPageTitle(title)
        }
        let effectiveID = snapshot.pageID ?? snapshot.collectionID
        if store.config.session.scope == "page", let active = activePageID,
           let current = effectiveID, active != current {
            root.appendAssistantNotice(L10n.t("history.switch_page", lastPageTitle ?? "this page"))
            Log.write("page: send blocked; viewing \(active) while Notion is on \(current)")
            return
        }
        if activePageID == nil { activePageID = effectiveID }
        let previousPage = lastPageID
        lastPageID = snapshot.pageID
        lastCollectionID = snapshot.collectionID
        lastIsCollection = snapshot.isCollection
        activeBlockID = snapshot.blockID
        root.setFooter(pageID: effectiveID, blockID: snapshot.blockID)
        let turn = turnCount + 1

        // Context deduplication + lazy long-page policy:
        // - Short/medium pages (<= inlineDocChars) inline `[document]` on turn 1 and
        //   omit redundant `[viewport]` when covered; follow-up turns omit `[outline]`
        //   and unchanged `[viewport]`.
        // - Long pages (> inlineDocChars) send `[outline]` + compact `[viewport]` on
        //   turn 1 and let the agent fetch full text via `notionalia_read_page` on demand
        //   (unless the user explicitly clicked Re-inject).
        let declined = injectionOptOut || (effectiveID.map { suppressedPages.contains($0) } ?? false)
        let viewKey = effectiveID ?? "__no_page__"
        let decision = ContextBudget.decide(
            isCollection: snapshot.isCollection,
            document: snapshot.document,
            documentTruncated: snapshot.truncated,
            database: snapshot.database,
            outline: snapshot.outline,
            viewport: viewport,
            lastEdited: snapshot.lastEdited,
            previousInjectedEditedAt: effectiveID.flatMap { injectedPages[$0] },
            lastSentViewport: lastSentViewportByPage[viewKey],
            declined: declined,
            forceFullDocument: forceFullDocumentNextTurn,
            inlineDocChars: store.config.context.inlineDocChars
        )
        let includeDocument = decision.includeDocument
        let includeDatabase = decision.includeDatabase
        let includeOutline = decision.includeOutline
        let sentViewport = decision.includeViewport
            ? ContextBudget.clippedViewport(viewport, maxChars: decision.viewportMaxChars)
            : nil
        if declined {
            Log.write("context: user suppressed page text for this message")
        }

        if snapshot.schemaMismatch && !schemaWarned {
            schemaWarned = true
            root.appendAssistantNotice(L10n.t("notice.schema"))
            Log.write("context: notion.db schema mismatch; document/outline skipped")
        }
        if snapshot.document == nil && snapshot.database == nil && (snapshot.pageID == nil || snapshot.isCollection) {
            // Warn once per view instead of on every turn.
            let key = snapshot.title ?? "\u{0}"
            if warnedTitles.insert(key).inserted {
                let messageKey = snapshot.isCollection ? "notice.database_view"
                    : (snapshot.title == nil ? "notice.no_page_context" : "notice.page_not_indexed")
                root.appendAssistantNotice(L10n.t(messageKey))
            }
        } else if decision.isPageUpdated {
            root.appendAssistantNotice(L10n.t("notice.page_updated"))
        }

        let attachmentContexts = attachments.map {
            AttachmentContext(title: $0.title, pageID: $0.id,
                              markdown: $0.markdown, isPartial: $0.truncated)
        }
        let context = PromptContext(pageTitle: snapshot.title,
                                    pageID: snapshot.pageID,
                                    collectionID: snapshot.collectionID,
                                    blockID: snapshot.blockID,
                                    lastEdited: snapshot.lastEdited.map { Int($0 / 1000) },
                                    outline: includeOutline ? snapshot.outline : nil,
                                    document: includeDocument ? snapshot.document : nil,
                                    database: includeDatabase ? snapshot.database : nil,
                                    viewport: sentViewport,
                                    selection: snapshot.selection,
                                    attachments: attachmentContexts,
                                    documentIsPartial: snapshot.truncated,
                                    omittedLongDocumentChars: decision.omittedLongDocumentChars)
        let prompt = PromptBuilder.build(context: context, userText: text)
        let agent = root.selectedAgent
        let title = snapshot.title ?? "Notionalia"

        // Selection and attachments are one-shot: they belong to this prompt.
        pendingSelection = nil
        root.setSelection(nil)
        if !attachments.isEmpty {
            Log.write("attachments: sending \(attachments.count) page(s), \(attachments.reduce(0) { $0 + $1.chars }) chars")
            attachments.removeAll()
            root.clearAttachments()
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                try await chat.send(prompt: prompt, agent: agent, model: self.modelOverride, title: title)
                self.turnCount = turn
                self.injectionOptOut = false
                self.forceFullDocumentNextTurn = false
                if sentViewport != nil, let rawViewport = viewport {
                    self.lastSentViewportByPage[viewKey] = rawViewport
                }
                let sentContext = includeDocument || includeDatabase || includeOutline || decision.omittedLongDocumentChars != nil
                if let keyID = effectiveID {
                    if declined {
                        self.suppressedPages.insert(keyID)
                    } else if sentContext {
                        self.injectedPages[keyID] = snapshot.lastEdited ?? 0
                        let sentChars = (includeDocument ? snapshot.document?.count ?? 0 : 0)
                            + (includeDatabase ? snapshot.database?.count ?? 0 : 0)
                            + (includeOutline ? snapshot.outline?.count ?? 0 : 0)
                            + (sentViewport?.count ?? 0)
                        self.injectionRecords[keyID] = InjectionRecord(
                            chars: sentChars,
                            turn: turn,
                            at: Date(),
                            lastEdited: snapshot.lastEdited)
                        self.compactedPages.remove(keyID)
                    }
                    if declined {
                        self.root.setContextState(.suppressed)
                    } else if self.compactedPages.contains(keyID) {
                        self.root.setContextState(.compacted)
                    } else if previousPage != keyID || sentContext {
                        self.root.setContextState(.inContext)
                    }
                }
                if let id = self.chat.sessionID {
                    if let page = effectiveID { self.pageSessionIDs[page] = id }
                    // Keep a title the server already renamed (the event can
                    // beat this bookkeeping step) and stay on the page label.
                    let existing = self.registry.record(id: id)
                    self.registry.upsert(PanelSessionRecord(
                        id: id,
                        title: existing?.title ?? title,
                        pageTitle: existing?.pageTitle ?? self.lastPageTitle ?? title,
                        pageID: effectiveID,
                        agent: agent,
                        model: self.root.selectedModel?.display,
                        updated: Date().timeIntervalSince1970,
                        injected: effectiveID.map { self.injectedPages[$0] != nil } ?? false,
                        compacted: effectiveID.map { self.compactedPages.contains($0) } ?? false,
                        preview: text,
                        modelID: (self.modelOverride ?? self.resolvedModel)?.id,
                        modelProvider: (self.modelOverride ?? self.resolvedModel)?.providerID))
                    self.refreshHistorySidebar()
                }
                Log.write("chat: sent prompt \(prompt.count) chars (pageID=\(snapshot.pageID ?? "nil"), collectionID=\(snapshot.collectionID ?? "nil"), blockID=\(snapshot.blockID ?? "nil"), doc=\(includeDocument ? (snapshot.document?.count ?? 0) : 0), db=\(includeDatabase ? (snapshot.database?.count ?? 0) : 0), outline=\(includeOutline ? (snapshot.outline?.count ?? 0) : 0), viewport=\(sentViewport?.count ?? 0), lazyChars=\(decision.omittedLongDocumentChars ?? 0))")
            } catch {
                self.root.appendAssistantNotice(self.message(for: error), error: true, retry: true)
                self.root.setStreaming(false)
            }
        }
    }

    // MARK: - Models

    private func loadModelsIfNeeded() {
        guard !CommandLine.arguments.contains("--self-check") else { return }
        guard !modelsLoaded else { return }
        modelsLoaded = true
        Task { [weak self] in
            do {
                let client = try OpenCodeClient()
                let directory = FileManager.default.homeDirectoryForCurrentUser.path
                async let modelsTask = client.models(directory: directory)
                async let providersTask = client.providers(directory: directory)
                let models = try await modelsTask
                let providers = try await providersTask
                let sessions = (try? await client.sessions()) ?? []
                let known = Set(models.map(\.key))
                let last = sessions.sorted { $0.updated > $1.updated }
                    .compactMap(\.model)
                    .first { known.contains("\($0.providerID)/\($0.id)") }
                guard let self else { return }
                let names = Dictionary(uniqueKeysWithValues: providers.map { ($0.id, $0.name) })
                // "default" stays selected and carries the last-used model as a
                // hint; the server keeps choosing, so we never pin a model the
                // user did not pick.
                self.root.configureModelMenu(models: models, providerNames: names,
                                             selected: nil, defaultHint: last)
                self.modelOverride = nil
                Log.write("models: loaded \(models.count) models from \(providers.count) providers, last=\(last?.display ?? "nil")")
            } catch {
                Log.write("models: load failed: \(error.localizedDescription)")
                guard let self else { return }
                self.modelsLoaded = false
            }
        }
    }

    // MARK: - Attachments

    private func showPagePicker() {
        root.showPagePicker(
            onQuery: { [weak self] query in
                (self?.notion.searchPages(query) ?? []).map {
                    PagePickerViewController.Page(id: $0.id, title: $0.title, isDatabase: $0.isDatabase)
                }
            },
            onPick: { [weak self] page in
                self?.addAttachment(page)
            })
    }

    private func addAttachment(_ page: PagePickerViewController.Page) {
        guard !attachments.contains(where: { $0.id == page.id }) else { return }
        guard let document = notion.attachment(pageID: page.id,
                                               maxChars: store.config.context.maxDocChars) else {
            root.appendAssistantNotice(L10n.t("attachments.unavailable"))
            return
        }
        attachments.append(AttachmentItem(id: page.id,
                                          title: document.title.isEmpty ? page.title : document.title,
                                          markdown: document.markdown,
                                          truncated: document.truncated))
        let title = document.title.isEmpty ? page.title : document.title
        root.addAttachment(id: page.id, title: title)
        root.insertMention(title)
        updateAttachmentTokens()
        Log.write("attachments: added \(page.title) (\(document.markdown.count) chars, partial=\(document.truncated))")
    }

    private func removeAttachment(_ id: String) {
        attachments.removeAll { $0.id == id }
        root.removeAttachment(id: id)
        updateAttachmentTokens()
    }

    private func updateAttachmentTokens() {
        guard !attachments.isEmpty else {
            root.setAttachmentTokens("")
            return
        }
        let tokens = max(1, attachments.reduce(0) { $0 + $1.chars } / 4)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let text = formatter.string(from: NSNumber(value: tokens)) ?? "\(tokens)"
        root.setAttachmentTokens(L10n.t("attachments.tokens", text))
    }

    // MARK: - Quick actions

    private func showQuickActionPicker() {
        let isBuild = root.selectedAgent == "build"
        root.showQuickActionPicker(
            onQuery: { query in QuickAction.matching(query, isBuildMode: isBuild) },
            onPick: { [weak self] action in self?.runQuickAction(action) }
        )
    }

    private func runQuickAction(_ action: QuickAction) {
        guard !chat.streaming else { return }
        let hasSelection = !(pendingSelection?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let prompt = action.buildPrompt(hasSelection: hasSelection, isBuildMode: root.selectedAgent == "build")
        Log.write("quick: \(action.command) hasSelection=\(hasSelection) agent=\(root.selectedAgent)")
        send(prompt)
    }

    // MARK: - Settings & mode

    private func applyAgentMode(_ agent: String) {
        let isPlan = agent == "plan"
        chat.setReadOnly(isPlan)
        if isPlan { chat.rejectPendingPermission() }
        Log.write("panel: mode = \(agent) (\(isPlan ? "read-only" : "read & write"))")
    }

    func applySettings(agent: String, takeoverAIChat: Bool? = nil) {
        root.setAgent(agent)
        applyAgentMode(agent)
        if let takeoverAIChat {
            if !takeoverAIChat && canvasMode && canvasTriggeredByAIChat {
                exitCanvas(userDismissed: false)
            } else if takeoverAIChat && isOnAIChatRoute && !canvasMode {
                canvasDismissedForAIChat = false
                enterCanvas(triggeredByAIChat: true)
            }
        }
    }

    // MARK: - Session cleanup

    /// Deletes panel-workspace sessions that are old and not in the registry.
    /// Conservative: registry sessions are never touched, and only sessions
    /// older than a week are considered.
    private func cleanupSessions() {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/notionalia/workspace", isDirectory: true).path
        let keep = Set(registry.records.map(\.id))
        Task { [weak self] in
            do {
                let client = try OpenCodeClient()
                let sessions = try await client.sessions(directory: directory)
                let stale = OpenCodeClient.SessionCleanup.staleIDs(sessions, keeping: keep,
                                                                   olderThanDays: 7)
                guard !stale.isEmpty else { return }
                for id in stale { try? await client.deleteSession(id) }
                Log.write("cleanup: deleted \(stale.count) stale sidecar session(s) from \(sessions.count)")
                _ = self
            } catch {
                Log.write("cleanup: skipped (\(error.localizedDescription))")
            }
        }
    }

    // MARK: - MCP health

    private func checkNotionMCPIfNeeded() {
        let now = Date()
        guard now.timeIntervalSince(lastMCPCheck) > 60 else { return }
        lastMCPCheck = now
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/notionalia/workspace", isDirectory: true).path
        Task { [weak self] in
            do {
                let client = try OpenCodeClient()
                let rows = try await client.mcpStatus(directory: directory)
                guard let self else { return }
                let serverName = self.store.config.mcpServer
                let notion = rows.first { $0.name == serverName }
                let healthy = notion?.status == "connected"
                if healthy {
                    self.mcpWarningShown = false
                    return
                }
                if !self.mcpWarningShown {
                    self.mcpWarningShown = true
                    self.root.appendAssistantNotice(L10n.t("notice.mcp_offline"))
                }
                Log.write("mcp: notion status=\(notion?.status ?? "missing") \(notion?.error ?? "")")
            } catch {
                Log.write("mcp: status check failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Page & Workspace scope

    /// Switches the panel to the most recent Workspace-scoped session (`pageID == nil`),
    /// used when entering Notion's `/chat` AI tab.
    private func switchToWorkspaceSession() {
        if activePageID == nil,
           let wsID = workspaceSessionID,
           chat.sessionID == wsID {
            refreshHistorySidebar()
            return
        }
        if chat.streaming { chat.stop() }
        pageSwitchTask?.cancel()
        chat.reset()
        activePageID = nil
        lastPageID = nil
        lastCollectionID = nil
        lastIsCollection = false
        lastSentViewportByPage.removeAll()
        forceFullDocumentNextTurn = false
        attachments.removeAll()
        root.clearAttachments()
        pendingSelection = nil
        root.setSelection(nil)
        root.closeHistory()
        root.setFooter(pageID: nil, blockID: nil)
        root.setWorkspaceMode(true, recentPageTitle: lastVisitedPage?.title)
        root.clearTranscript()

        guard let sessionID = workspaceSessionID,
              let record = registry.record(id: sessionID) else {
            refreshHistorySidebar()
            return
        }
        pageSwitchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let messages = try await self.chat.fetchMessages(sessionID: sessionID)
                guard !Task.isCancelled, self.isOnAIChatRoute else { return }
                self.chat.adopt(sessionID: sessionID)
                self.root.setAgent(record.agent)
                self.chat.setReadOnly(record.agent == "plan")
                if let modelID = record.modelID, let provider = record.modelProvider,
                   self.root.applyModel(ModelRef(id: modelID, providerID: provider)) {
                    self.modelOverride = ModelRef(id: modelID, providerID: provider)
                }
                self.root.replayMessages(messages)
                self.refreshHistorySidebar()
                Log.write("workspace: restored \(sessionID) (\(messages.count) messages)")
            } catch {
                guard !Task.isCancelled else { return }
                self.registry.remove(id: sessionID)
                self.workspaceSessionID = self.registry.sorted.first(where: { $0.pageID == nil })?.id
                self.chat.reset()
                self.root.clearTranscript()
                self.refreshHistorySidebar()
                Log.write("workspace: \(sessionID) unavailable; starting fresh")
            }
        }
    }

    /// scope=page: each page keeps its own session. Switching pages stops the
    /// current turn, replays the target page's latest session (if any) and
    /// starts a fresh one otherwise.
    private func switchToPage(_ pageID: String?, isCollection: Bool = false) {
        guard store.config.session.scope == "page" else { return }
        if pageID == activePageID {
            // Title-only change: keep the transcript, refresh the bar.
            if let pageID {
                root.setFooter(pageID: pageID, blockID: activeBlockID)
                if suppressedPages.contains(pageID) {
                    root.setContextState(.suppressed)
                } else if compactedPages.contains(pageID) {
                    root.setContextState(.compacted)
                } else if injectedPages[pageID] != nil {
                    root.setContextState(.inContext)
                } else {
                    root.setContextState(.willInject)
                }
            }
            return
        }
        if chat.streaming { chat.stop() }
        pageSwitchTask?.cancel()
        chat.reset()
        activePageID = pageID
        lastSentViewportByPage.removeAll()
        forceFullDocumentNextTurn = false
        attachments.removeAll()
        root.clearAttachments()
        pendingSelection = nil
        root.setSelection(nil)
        root.closeHistory()

        mcpWarningShown = false
        lastMCPCheck = .distantPast
        guard let pageID else {
            root.clearTranscript()
            root.setFooter(pageID: nil, blockID: activeBlockID)
            root.setContextState(.notInContext)
            return
        }
        root.setFooter(pageID: pageID, blockID: activeBlockID)
        guard let sessionID = pageSessionIDs[pageID], let record = registry.record(id: sessionID) else {
            root.clearTranscript()
            root.setContextState(.willInject)
            Log.write("page: \(pageID) has no session yet")
            return
        }
        // The body may or may not still be in that session; keep it gray and
        // require an explicit Re-inject instead of silently resending it.
        if record.injected {
            suppressedPages.insert(pageID)
            compactedPages.insert(pageID)
            root.setContextState(.compacted)
        } else {
            root.setContextState(.notInContext)
        }
        root.clearTranscript()
        pageSwitchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let messages = try await self.chat.fetchMessages(sessionID: sessionID)
                guard !Task.isCancelled, self.activePageID == pageID else { return }
                self.chat.adopt(sessionID: sessionID)
                self.root.setAgent(record.agent)
                self.chat.setReadOnly(record.agent == "plan")
                if let modelID = record.modelID, let provider = record.modelProvider,
                   self.root.applyModel(ModelRef(id: modelID, providerID: provider)) {
                    self.modelOverride = ModelRef(id: modelID, providerID: provider)
                }
                self.root.replayMessages(messages)
                Log.write("page: restored \(sessionID) (\(messages.count) messages) for \(pageID) agent=\(record.agent)")
            } catch {
                guard !Task.isCancelled, self.activePageID == pageID else { return }
                self.registry.remove(id: sessionID)
                self.pageSessionIDs[pageID] = nil
                self.chat.reset()
                self.root.clearTranscript()
                self.root.setContextState(.willInject)
                Log.write("page: \(sessionID) unavailable; starting fresh")
            }
        }
    }

    // MARK: - History

    private func openHistory(_ id: String) {
        guard let record = registry.record(id: id) else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                let messages = try await self.chat.fetchMessages(sessionID: id)
                self.lastUserText = nil
                self.attachments.removeAll()
                self.root.clearAttachments()
                self.lastSentViewportByPage.removeAll()
                self.forceFullDocumentNextTurn = false
                self.pageSwitchTask?.cancel()
                self.activePageID = record.pageID
                self.lastPageID = record.pageID
                if let page = record.pageID {
                    self.pageSessionIDs[page] = id
                } else {
                    self.workspaceSessionID = id
                }
                self.chat.adopt(sessionID: id)
                self.root.setAgent(record.agent)
                self.chat.setReadOnly(record.agent == "plan")
                if let modelID = record.modelID, let provider = record.modelProvider,
                   self.root.applyModel(ModelRef(id: modelID, providerID: provider)) {
                    self.modelOverride = ModelRef(id: modelID, providerID: provider)
                }
                self.root.replayMessages(messages)
                self.root.appendAssistantNotice(L10n.t("history.replayed"))
                if let pageID = record.pageID {
                    self.lastPageID = pageID
                    self.root.setWorkspaceMode(false)
                    self.root.setFooterPageID(pageID)
                    // The page body may or may not still be in that session;
                    // stay gray and let Re-inject be explicit.
                    if record.injected {
                        self.suppressedPages.insert(pageID)
                        self.compactedPages.insert(pageID)
                        self.root.setContextState(.compacted)
                    } else {
                        self.root.setContextState(.notInContext)
                    }
                } else {
                    self.root.setWorkspaceMode(true, recentPageTitle: self.lastVisitedPage?.title)
                    self.root.setFooter(pageID: nil, blockID: nil)
                }
                if record.preview == nil,
                   let first = messages.first(where: { $0.role == .user }) {
                    let visible = PromptBuilder.visibleUserText(first.text)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !visible.isEmpty {
                        self.registry.update(id: id) { $0.preview = visible }
                    }
                }
                self.refreshHistorySidebar()
                Log.write("history: adopted \(id) with \(messages.count) messages")
            } catch {
                self.registry.remove(id: id)
                self.refreshHistorySidebar()
                self.root.appendAssistantNotice(L10n.t("history.unavailable"), error: true)
                Log.write("history: open failed for \(id): \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Context chip

    private func handleContextClick() {
        if isOnAIChatRoute { return }
        switch root.currentContextState {
        case .willInject:
            injectionOptOut = true
            root.setContextState(.suppressed)
            Log.write("context: next message will not include the document")
        case .suppressed:
            injectionOptOut = false
            if let pageID = lastPageID { suppressedPages.remove(pageID) }
            root.setContextState(.willInject)
            Log.write("context: next message will include the document")
        case .notInContext:
            injectionOptOut = false
            root.setContextState(.willInject)
            Log.write("context: injection armed")
        case .inContext, .compacted:
            showContextPopover()
        }
    }

    private func showContextPopover() {
        let pageID = lastPageID
        var subtitle: String
        if let pageID, let record = injectionRecords[pageID] {
            let number = NumberFormatter()
            number.numberStyle = .decimal
            let chars = number.string(from: NSNumber(value: record.chars)) ?? "\(record.chars)"
            subtitle = L10n.t("context.meta", chars, record.turn)
            if let edited = record.lastEdited {
                let formatter = RelativeDateTimeFormatter()
                formatter.unitsStyle = .full
                let when = formatter.localizedString(for: Date(timeIntervalSince1970: edited / 1000),
                                                     relativeTo: Date())
                subtitle += "\n" + L10n.t("context.meta_edited", when)
            }
        } else {
            subtitle = L10n.t("context.meta_unknown")
        }
        if root.currentContextState == .compacted {
            subtitle += "\n" + L10n.t("context.meta_compacted_line")
        }
        root.showContextMenu(title: lastPageTitle ?? L10n.t("context.no_page"), subtitle: subtitle)
    }

    private func startNewSessionFromPopover() {
        if chat.streaming { chat.stop() }
        chat.reset()
        injectedPages.removeAll()
        compactedPages.removeAll()
        suppressedPages.removeAll()
        injectionRecords.removeAll()
        lastSentViewportByPage.removeAll()
        injectionOptOut = false
        forceFullDocumentNextTurn = false
        turnCount = 0
        root.appendAssistantNotice(L10n.t("context.new_session_started"))
        root.setContextState(lastPageTitle == nil ? .notInContext : .willInject)
        Log.write("context: new session started from the chip popover")
    }

    private func message(for error: Error) -> String {
        guard let error = error as? OpenCodeError else {
            return L10n.t("notice.send_failed", "\(error)")
        }
        switch error {
        case .credentialsMissing: return L10n.t("notice.server_missing")
        case .unauthorized: return L10n.t("notice.unauthorized")
        case .unreachable: return L10n.t("notice.server_unreachable")
        case .http, .malformed: return L10n.t("notice.send_failed", error.localizedDescription)
        }
    }
}
