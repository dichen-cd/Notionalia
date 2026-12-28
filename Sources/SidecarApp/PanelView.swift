import AppKit
import SidecarCore

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Header that drags the panel when the empty area is dragged. Buttons are
/// subviews, so their clicks never reach this handler.
final class HeaderView: NSView {
    var allowsDrag = true

    override func mouseDown(with event: NSEvent) {
        guard allowsDrag else { return }
        window?.performDrag(with: event)
    }
}

/// Multi-line composer: Return sends, Shift/Option+Return inserts a newline,
/// and the parent grows the container with the text height.
final class GrowingTextView: NSTextView {
    var onSend: (() -> Void)?
    var onFocusChange: ((Bool) -> Void)?

    /// Insert `@Title ` at the caret, tinting the mention like Notion does.
    func insertMention(_ title: String) {
        guard let storage = textStorage else { return }
        let range = selectedRange()
        let text = "@\(title) "
        let font = self.font ?? DesignTokens.bodyFont()
        let base: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: DesignTokens.textPrimary,
        ]
        let attributed = NSMutableAttributedString(string: text, attributes: base)
        let mentionRange = NSRange(location: 0, length: ("@\(title)" as NSString).length)
        attributed.addAttributes([
            .foregroundColor: DesignTokens.accent,
            .font: DesignTokens.bodyFont(weight: .medium),
        ], range: mentionRange)
        storage.replaceCharacters(in: range, with: attributed)
        let end = range.location + (text as NSString).length
        setSelectedRange(NSRange(location: end, length: 0))
        typingAttributes = base
        didChangeText()
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChange?(false) }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            let modifiers = event.modifierFlags.intersection([.shift, .option, .command, .control])
            if modifiers.isEmpty {
                onSend?()
                return
            }
            if modifiers == [.shift] || modifiers == [.option] {
                insertNewlineIgnoringFieldEditor(nil)
                return
            }
        }
        super.keyDown(with: event)
    }
}

/// A removable page reference inside the composer card.
final class AttachmentChip: ThemedView {
    let id: String
    var onRemove: ((String) -> Void)?

    init(id: String, title: String) {
        self.id = id
        super.init(frame: .zero)
        fillColor = DesignTokens.pillBackground
        strokeColor = DesignTokens.composerBorder
        strokeWidth = 0.5
        radius = 8
        translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: title)
        label.font = DesignTokens.secondaryFont()
        label.textColor = DesignTokens.textSecondary
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false

        let close = NSButton(title: "", target: self, action: #selector(removeTapped))
        close.bezelStyle = .inline
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .semibold))
        close.contentTintColor = DesignTokens.textTertiary
        close.toolTip = L10n.t("attachments.remove")
        close.translatesAutoresizingMaskIntoConstraints = false

        [label, close].forEach(addSubview)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 180),
            close.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4),
            close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 12),
            close.heightAnchor.constraint(equalToConstant: 12),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func removeTapped() { onRemove?(id) }
}

/// Grab strip on a window edge. Dragging changes one dimension while the
/// opposite edge stays anchored, like a normal window resize. All four edges
/// get one: left/right change the width, top/bottom the height. The top strip
/// is inset past the side strips so a corner always resizes the width.
final class ResizeHandleView: NSView {
    enum Edge { case left, right, top, bottom }

    let edge: Edge
    var minWidth: CGFloat = 360
    var maxWidth: CGFloat = 720
    var minHeight: CGFloat = 400
    var onResizeBegan: (() -> Void)?
    var onResize: ((CGFloat) -> Void)?
    var onResizeHeight: ((CGFloat) -> Void)?
    var onResizeEnded: (() -> Void)?

    private var dragStartMouse: NSPoint = .zero
    private var dragStartFrame: NSRect = .zero

    init(edge: Edge) {
        self.edge = edge
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var resizeCursor: NSCursor {
        switch edge {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: resizeCursor)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        dragStartMouse = NSEvent.mouseLocation
        dragStartFrame = window.frame
        onResizeBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - dragStartMouse.x
        let dy = now.y - dragStartMouse.y
        let screenBounds = (window.screen ?? NSScreen.main)?.visibleFrame
        let maxHeight = screenBounds.map { max(minHeight, $0.height - 24) } ?? 1200
        let frame = Self.resizedFrame(start: dragStartFrame,
                                      mouseDX: dx, mouseDY: dy,
                                      minWidth: minWidth, maxWidth: maxWidth,
                                      minHeight: minHeight, maxHeight: maxHeight,
                                      edge: edge,
                                      screenBounds: screenBounds)
        window.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) {
        guard let window else { return }
        switch edge {
        case .left, .right: onResize?(window.frame.width)
        case .top, .bottom: onResizeHeight?(window.frame.height)
        }
        onResizeEnded?()
    }

    static func resizedFrame(start: NSRect, mouseDX dx: CGFloat, mouseDY dy: CGFloat,
                             minWidth: CGFloat, maxWidth: CGFloat,
                             minHeight: CGFloat, maxHeight: CGFloat,
                             edge: Edge, screenBounds: NSRect? = nil) -> NSRect {
        switch edge {
        case .left, .right:
            let dragged = edge == .left ? start.width - dx : start.width + dx
            let width = min(max(dragged, minWidth), maxWidth)
            let x = edge == .left ? start.maxX - width : start.minX
            return NSRect(x: x, y: start.minY, width: width, height: start.height)
        case .top:
            var top = start.maxY + dy
            if let bounds = screenBounds { top = min(top, bounds.maxY) }
            let height = min(max(top - start.minY, minHeight), maxHeight)
            return NSRect(x: start.minX, y: start.minY, width: start.width, height: height)
        case .bottom:
            var bottom = start.minY + dy
            if let bounds = screenBounds { bottom = max(bottom, bounds.minY) }
            let height = min(max(start.maxY - bottom, minHeight), maxHeight)
            return NSRect(x: start.minX, y: start.maxY - height, width: start.width, height: height)
        }
    }
}

final class PanelRootView: NSView, NSTextViewDelegate {
    // Callbacks
    var onTogglePin: (() -> Void)?
    var onToggleCanvas: (() -> Void)?
    var onAttachRecentPage: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onNewChat: (() -> Void)?
    var onCollapse: (() -> Void)?
    var onClose: (() -> Void)?
    var onExpand: (() -> Void)?
    var onHistory: (() -> Void)?
    var onHistoryPick: ((String) -> Void)?
    var onHistoryRemove: ((String) -> Void)?
    var onHistorySidebarWidthChange: ((CGFloat) -> Void)?
    var onReinject: (() -> Void)?
    var onStartNewSession: (() -> Void)?
    var onContextClick: (() -> Void)?
    var onPermissionReply: ((String) -> Void)?
    var onRetry: (() -> Void)?
    var onClearSelection: (() -> Void)?
    var onOpenAccessibility: (() -> Void)?
    var onRepairGuard: (() -> Void)?
    var onSend: ((String) -> Void)?
    var onStop: (() -> Void)?
    var onAgentChange: ((String) -> Void)?
    var onModelChange: ((ModelRef?) -> Void)?
    var onQuickAction: ((QuickAction) -> Void)?
    var onMention: (() -> Void)?
    var onSlashCommand: (() -> Void)?
    var onAttachmentRemove: ((String) -> Void)?

    // Header (minimal, uniform 28×28 HoverIconButtons; no divider line)
    private var header: HeaderView!
    private var sidebarToggleButton: HoverIconButton!
    private var newButton: HoverIconButton!
    private var historyButton: HoverIconButton!
    private var pinnedIndicatorButton: HoverIconButton!
    private var canvasButton: HoverIconButton!
    private var moreButton: HoverIconButton!
    private var closeButton: HoverIconButton!
    private var isPinnedState = false

    // Main containers
    private let mainArea = NSView()
    private let stageArea = NSView()

    // Left History Sidebar (Canvas mode)
    static let defaultHistorySidebarWidth: CGFloat = 280
    static let minHistorySidebarWidth: CGFloat = 220
    static let maxHistorySidebarWidth: CGFloat = 420
    static let minCanvasStageWidth: CGFloat = 560

    private(set) var isCanvasMode = false
    private var historySidebarPreferredOpen = true
    private var preferredHistorySidebarWidth: CGFloat = PanelRootView.defaultHistorySidebarWidth
    private let canvasLeftBorder = ThemedView()
    private let canvasTopBorder = ThemedView()
    private let historySidebar = ThemedView()
    private let historySidebarScroll = NSScrollView()
    private let historySidebarStack = NSStackView()
    private var historySidebarWidth: NSLayoutConstraint!
    private var historySidebarInnerWidth: NSLayoutConstraint!
    private let historyDividerHandle = SidebarDividerHandle()
    private var historySidebarDragStartWidth: CGFloat = PanelRootView.defaultHistorySidebarWidth
    private var sidebarRecords: [PanelSessionRecord] = []
    private var lastSyncedColumnWidth: CGFloat? = -1

    // Centered Hero (shown when Canvas mode has no messages yet)
    private let heroHeader = NSStackView()
    private let heroLogoView = NSImageView()
    private let heroTitleLabel = NSTextField(labelWithString: "")
    private let heroSubtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let heroSuggestions = NSStackView()
    private var hasMessages = false

    // Transcript
    private let transcriptWeb = TranscriptWebView()
    private var transcriptView: NSView!
    private var streaming = false

    // Unified Composer Dock (tool bar + permission card + two-layer Composer Shell)
    private let composerDock = NSView()
    private let composerShell = ThemedView()
    private let inputCard = ThemedView()
    private var narrowComposerConstraints: [NSLayoutConstraint] = []
    private var wideComposerConstraints: [NSLayoutConstraint] = []
    private var wideComposerWidthConstraint: NSLayoutConstraint!
    private var composerBottomConstraint: NSLayoutConstraint!
    private var composerCenterYConstraint: NSLayoutConstraint!
    private var composerMaxHeight: CGFloat = 152
    private var modelPillMaxWidth: NSLayoutConstraint!

    // Top-docked Context Status Cap inside composerShell
    private let contextCap = NSView()
    private let pageDot = NSView()
    private let pageIcon = NSImageView()
    private let pageLabel = NSTextField(labelWithString: "")
    private let attachRecentButton = HoverPillButton(
        title: "",
        font: DesignTokens.captionFont(weight: .medium),
        height: 22,
        horizontalPadding: 8,
        cornerRadius: 11
    )
    private let contextChip = NSButton()
    private var isWorkspaceMode = false
    private let selectionRow = NSView()
    private let selectionLabel = NSTextField(labelWithString: "")
    private let clearSelectionButton = NSButton()
    private let selectionActionsStack = NSStackView()
    private var selectionActionButtons: [(action: QuickAction, button: NSButton)] = []
    private var selectionHeight: NSLayoutConstraint!

    // Composer internals: attachments, multi-line text, bottom controls
    private let attachmentBar = NSView()
    private let attachmentStack = NSStackView()
    private let attachmentTokens = NSTextField(labelWithString: "")
    private var attachmentHeight: NSLayoutConstraint!
    private let inputTextView = GrowingTextView()
    private let inputScroll = NSScrollView()
    private let inputPlaceholder = NSTextField(labelWithString: L10n.t("input.placeholder"))
    private var inputTextHeight: NSLayoutConstraint!
    private var attachButton: HoverIconButton!
    private var modePill: HoverPillButton!
    private var modelPill: HoverPillButton!
    private var sendButton: SendCircleButton!
    private var currentAgent = "plan"

    // Models
    private var modelsByKey: [String: ModelInfo] = [:]
    private var allModelEntries: [ModelPickerViewController.Entry] = []
    private let pinnedModelKeys: [String]
    private var defaultModelHintName: String?
    private(set) var selectedModel: ModelRef?
    private var modelPickerPopover: NSPopover?
    private var pagePicker: NSPopover?
    private var quickActionPicker: NSPopover?
    private var contextPopover: NSPopover?
    private var historyPopover: NSPopover?
    private var historyRecords: [PanelSessionRecord] = []
    private var previousInputText = ""

    // Tool & Permission bars (stacked cleanly above composerShell)
    private let toolBar = ThemedView()
    private let toolLabel = NSTextField(labelWithString: "")
    private let toolSpinner = NSProgressIndicator()
    private var toolHeight: NSLayoutConstraint!

    private let permissionBar = ThemedView()
    private let permissionTitle = NSTextField(labelWithString: "")
    private let permissionTool = NSTextField(labelWithString: "")
    private let permissionPreviewLabel = NSTextField(wrappingLabelWithString: "")
    private let permissionPreviewBox = ThemedView()
    private let permissionAllowButton = NSButton()
    private let permissionAlwaysButton = NSButton()
    private let permissionDenyButton = NSButton()
    private var permissionIsNotionWrite = false
    private var permissionHeight: NSLayoutConstraint!

    // Stored page/block IDs (surfaced in Context Popover with 1-click copy)
    private var footerPageID: String?
    private var footerBlockID: String?

    // Banners (only visible when needed)
    private let trustBar = ThemedView()
    private let trustLabel = NSTextField(labelWithString: "")
    private let trustButton = NSButton()
    private var trustHeight: NSLayoutConstraint!

    private let guardBar = ThemedView()
    private let guardLabel = NSTextField(labelWithString: "")
    private let guardButton = NSButton()
    private var guardHeight: NSLayoutConstraint!
    private let mcpServer: String

    // Capsule (collapsed state)
    private let capsuleButton = NSButton()
    private var pageTitleText: String?
    private enum CapsuleActivity { case idle, thinking, streaming }
    private var capsuleActivity: CapsuleActivity = .idle

    private let resizeHandles = [ResizeHandleView(edge: .left),
                                 ResizeHandleView(edge: .right),
                                 ResizeHandleView(edge: .top),
                                 ResizeHandleView(edge: .bottom)]

    enum ContextState: String {
        case willInject, suppressed, inContext, notInContext, compacted
    }
    private(set) var currentContextState: ContextState = .notInContext

    init(config: SidecarConfig) {
        mcpServer = config.mcpServer
        pinnedModelKeys = config.model.pinnedModels
        preferredHistorySidebarWidth = Self.clampedHistorySidebarWidth(
            CGFloat(config.panel.historySidebarWidth), totalWidth: 1440)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = DesignTokens.cornerRadius
        layer?.masksToBounds = true
        refreshRootBackground()

        buildHeader()
        buildHistorySidebar()
        buildTrustBar()
        buildGuardBar()
        buildTranscript()
        buildHero()
        buildComposerDock()
        buildCapsule()
        buildCanvasBorders()
        buildResizeHandles()
        layoutChrome()

        setPinned(config.panel.pinned)
        setAgent(config.agent.default)
        setPage(title: nil, inContext: false)
        setFooter(pageID: nil, blockID: nil)
        setSelection(nil)
        showTrustBanner(false)
        setCollapsed(false)
        updateModelPillTitle()
        updateHeroLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshRootBackground()
        updateComposerCardShadow()
        updateAgentAppearance(currentAgent)
        if isWorkspaceMode {
            composerShell.fillColor = DesignTokens.capActiveBackground
        } else {
            refreshContextCapTint(for: currentContextState)
        }
    }

    private func refreshRootBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = DesignTokens.background.cgColor
        }
    }

    // MARK: - Header

    private func buildHeader() {
        sidebarToggleButton = HoverIconButton(
            symbol: "sidebar.left",
            tooltip: L10n.t("header.sidebar.tooltip"),
            identifier: "sidecar.sidebar_toggle",
            target: self, action: #selector(historyTapped))
        sidebarToggleButton.isHidden = true

        newButton = HoverIconButton(
            symbol: "square.and.pencil",
            tooltip: L10n.t("header.new.tooltip"),
            identifier: "sidecar.new",
            target: self, action: #selector(newTapped))

        historyButton = HoverIconButton(
            symbol: "clock.arrow.circlepath",
            tooltip: L10n.t("header.history.tooltip"),
            identifier: "sidecar.history",
            target: self, action: #selector(historyTapped))

        pinnedIndicatorButton = HoverIconButton(
            symbol: "pin.fill",
            pointSize: 12.5,
            tooltip: L10n.t("header.pin.on"),
            identifier: "sidecar.pin",
            target: self, action: #selector(pinTapped))
        pinnedIndicatorButton.activeTint = DesignTokens.accent
        pinnedIndicatorButton.isActiveState = true
        pinnedIndicatorButton.isHidden = true

        canvasButton = HoverIconButton(
            symbol: "arrow.up.left.and.arrow.down.right",
            tooltip: L10n.t("header.canvas.enter"),
            identifier: "sidecar.canvas",
            target: self, action: #selector(canvasTapped))

        moreButton = HoverIconButton(
            symbol: "ellipsis",
            tooltip: L10n.t("header.more.tooltip"),
            identifier: "sidecar.more",
            target: self, action: #selector(moreTapped))

        closeButton = HoverIconButton(
            symbol: "xmark",
            pointSize: 12.5,
            tooltip: L10n.t("header.close.tooltip"),
            identifier: "sidecar.close",
            target: self, action: #selector(closeTapped))

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let stack = NSStackView(views: [
            sidebarToggleButton, newButton, historyButton,
            spacer,
            pinnedIndicatorButton, canvasButton, moreButton, closeButton,
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false

        let headerView = HeaderView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.setAccessibilityIdentifier("sidecar.header")
        headerView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 40),
        ])
        addSubview(headerView)
        header = headerView
    }

    // MARK: - History Sidebar (Canvas)

    private func buildHistorySidebar() {
        historySidebar.fillColor = DesignTokens.surface
        historySidebar.layer?.masksToBounds = true
        historySidebar.translatesAutoresizingMaskIntoConstraints = false
        historySidebar.isHidden = true

        // Inner container tracks the open sidebar width (220..420pt) and is
        // clipped by historySidebar when collapsed to 0, avoiding constraint
        // conflicts while staying fully resizable when open.
        let inner = NSView()
        inner.translatesAutoresizingMaskIntoConstraints = false

        let newChatPill = HoverPillButton(
            title: L10n.t("header.new"),
            symbol: "square.and.pencil",
            font: DesignTokens.uiFont(weight: .medium),
            height: 34,
            horizontalPadding: 10,
            cornerRadius: 8)
        newChatPill.idleFill = .clear
        newChatPill.hoverFill = DesignTokens.hoverBackground
        newChatPill.tintColor = DesignTokens.textPrimary
        newChatPill.onClick = { [weak self] in self?.onNewChat?() }

        let heading = NSTextField(labelWithString: L10n.t("history.title"))
        heading.font = DesignTokens.captionFont(weight: .medium)
        heading.textColor = DesignTokens.textTertiary
        heading.translatesAutoresizingMaskIntoConstraints = false

        historySidebarStack.orientation = .vertical
        historySidebarStack.alignment = .leading
        historySidebarStack.spacing = 2
        historySidebarStack.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(historySidebarStack)

        let scroll = historySidebarScroll
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false

        [newChatPill, heading, scroll].forEach(inner.addSubview)
        historySidebar.addSubview(inner)
        addSubview(historySidebar)

        historySidebarWidth = historySidebar.widthAnchor.constraint(equalToConstant: 0)
        historySidebarInnerWidth = inner.widthAnchor.constraint(equalToConstant: preferredHistorySidebarWidth)
        NSLayoutConstraint.activate([
            historySidebarWidth,
            inner.leadingAnchor.constraint(equalTo: historySidebar.leadingAnchor),
            inner.topAnchor.constraint(equalTo: historySidebar.topAnchor),
            inner.bottomAnchor.constraint(equalTo: historySidebar.bottomAnchor),
            historySidebarInnerWidth,

            newChatPill.leadingAnchor.constraint(equalTo: inner.leadingAnchor, constant: 10),
            newChatPill.trailingAnchor.constraint(equalTo: inner.trailingAnchor, constant: -10),
            newChatPill.topAnchor.constraint(equalTo: inner.topAnchor, constant: 6),

            heading.leadingAnchor.constraint(equalTo: inner.leadingAnchor, constant: 16),
            heading.trailingAnchor.constraint(equalTo: inner.trailingAnchor, constant: -12),
            heading.topAnchor.constraint(equalTo: newChatPill.bottomAnchor, constant: 12),

            scroll.leadingAnchor.constraint(equalTo: inner.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: inner.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 6),
            scroll.bottomAnchor.constraint(equalTo: inner.bottomAnchor, constant: -10),

            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            historySidebarStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 10),
            historySidebarStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -10),
            historySidebarStack.topAnchor.constraint(equalTo: doc.topAnchor),
            historySidebarStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
        ])

        historyDividerHandle.isHidden = true
        historyDividerHandle.onDragBegan = { [weak self] in
            guard let self else { return }
            self.historySidebarDragStartWidth = self.historySidebarWidth.constant
        }
        historyDividerHandle.onDragDelta = { [weak self] dx in
            guard let self else { return }
            let total = self.bounds.width > 0 ? self.bounds.width : 1440
            self.preferredHistorySidebarWidth = Self.clampedHistorySidebarWidth(
                self.historySidebarDragStartWidth + dx, totalWidth: total)
            self.updateHistorySidebarWidthForBounds()
            self.updateWideComposerWidthForBounds()
            self.needsLayout = true
        }
        historyDividerHandle.onDragEnded = { [weak self] in
            guard let self else { return }
            self.onHistorySidebarWidthChange?(self.preferredHistorySidebarWidth)
        }
        historyDividerHandle.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.preferredHistorySidebarWidth = Self.defaultHistorySidebarWidth
            self.updateHistorySidebarWidthForBounds()
            self.updateWideComposerWidthForBounds()
            self.onHistorySidebarWidthChange?(self.preferredHistorySidebarWidth)
            self.needsLayout = true
        }
    }

    // MARK: - Transcript

    private func buildTranscript() {
        transcriptWeb.translatesAutoresizingMaskIntoConstraints = false
        transcriptWeb.configure(emptyTitle: L10n.t("empty.title"),
                                emptySubtitle: L10n.t("empty.subtitle"),
                                copy: L10n.t("transcript.copy"),
                                copied: L10n.t("transcript.copied"),
                                thinking: L10n.t("transcript.thinking"))
        transcriptWeb.onOpenURL = { url in NSWorkspace.shared.open(url) }
        transcriptWeb.onCopy = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        transcriptWeb.onRetry = { [weak self] in self?.onRetry?() }

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(transcriptWeb)
        NSLayoutConstraint.activate([
            transcriptWeb.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            transcriptWeb.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            transcriptWeb.topAnchor.constraint(equalTo: container.topAnchor),
            transcriptWeb.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        stageArea.addSubview(container)
        transcriptView = container
    }

    // MARK: - Canvas Centered Hero

    private func buildHero() {
        if let logoURL = TranscriptWebView.webDirectory()?.appendingPathComponent("notionalia.svg"),
           let image = NSImage(contentsOf: logoURL) {
            heroLogoView.image = image
        } else {
            heroLogoView.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        }
        heroLogoView.imageScaling = .scaleProportionallyUpOrDown
        heroLogoView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            heroLogoView.widthAnchor.constraint(equalToConstant: 64),
            heroLogoView.heightAnchor.constraint(equalToConstant: 64),
        ])

        heroTitleLabel.font = .systemFont(ofSize: 24, weight: .semibold)
        heroTitleLabel.textColor = DesignTokens.textPrimary
        heroTitleLabel.alignment = .center
        heroTitleLabel.lineBreakMode = .byTruncatingTail
        heroTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        heroSubtitleLabel.font = DesignTokens.uiFont()
        heroSubtitleLabel.textColor = DesignTokens.textTertiary
        heroSubtitleLabel.alignment = .center
        heroSubtitleLabel.maximumNumberOfLines = 2
        heroSubtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        heroHeader.orientation = .vertical
        heroHeader.alignment = .centerX
        heroHeader.spacing = 10
        heroHeader.translatesAutoresizingMaskIntoConstraints = false
        [heroLogoView, heroTitleLabel, heroSubtitleLabel].forEach(heroHeader.addArrangedSubview)
        heroHeader.setCustomSpacing(18, after: heroLogoView)
        heroHeader.isHidden = true
        stageArea.addSubview(heroHeader)

        // Calm ghost quick-start pills below the centered Composer card.
        let quickSuggestions: [(symbol: String, titleKey: String, action: () -> Void)] = [
            ("magnifyingglass", "hero.suggest.search", { [weak self] in
                self?.prefillPrompt(L10n.t("hero.suggest.search.prompt"))
            }),
            ("doc.text.magnifyingglass", "hero.suggest.recent", { [weak self] in
                self?.prefillPrompt(L10n.t("hero.suggest.recent.prompt"))
            }),
            ("plus.circle", "hero.suggest.attach", { [weak self] in
                self?.onMention?()
            }),
        ]
        heroSuggestions.orientation = .horizontal
        heroSuggestions.alignment = .centerY
        heroSuggestions.spacing = 8
        heroSuggestions.translatesAutoresizingMaskIntoConstraints = false
        for item in quickSuggestions {
            let pill = HoverPillButton(
                title: L10n.t(item.titleKey),
                symbol: item.symbol,
                font: DesignTokens.uiFont(),
                height: 32,
                horizontalPadding: 12,
                cornerRadius: 8)
            pill.idleFill = .clear
            pill.hoverFill = DesignTokens.hoverBackground
            pill.tintColor = DesignTokens.textSecondary
            pill.hoverTintColor = DesignTokens.textPrimary
            pill.onClick = item.action
            heroSuggestions.addArrangedSubview(pill)
        }
        heroSuggestions.isHidden = true
        stageArea.addSubview(heroSuggestions)
    }

    private func prefillPrompt(_ text: String) {
        inputTextView.string = text
        previousInputText = text
        updateInputAppearance()
        window?.makeFirstResponder(inputTextView)
        let end = (text as NSString).length
        inputTextView.setSelectedRange(NSRange(location: end, length: 0))
    }

    // MARK: - Unified Two-Layer Composer Dock

    private func buildComposerDock() {
        composerDock.translatesAutoresizingMaskIntoConstraints = false
        stageArea.addSubview(composerDock)

        buildToolBar()
        buildPermissionBar()

        // Outer shell carries the docked Context Status Cap tint on top and
        // wraps the elevated inputCard beneath it (matching Notion AI's card).
        composerShell.fillColor = DesignTokens.capNeutralBackground
        composerShell.strokeColor = DesignTokens.composerBorder
        composerShell.strokeWidth = 0.75
        composerShell.radius = DesignTokens.composerRadius
        composerShell.translatesAutoresizingMaskIntoConstraints = false
        updateComposerCardShadow()
        composerDock.addSubview(composerShell)

        buildContextCap()
        buildInputCard()

        NSLayoutConstraint.activate([
            toolBar.leadingAnchor.constraint(equalTo: composerDock.leadingAnchor),
            toolBar.trailingAnchor.constraint(equalTo: composerDock.trailingAnchor),
            toolBar.topAnchor.constraint(equalTo: composerDock.topAnchor),

            permissionBar.leadingAnchor.constraint(equalTo: composerDock.leadingAnchor),
            permissionBar.trailingAnchor.constraint(equalTo: composerDock.trailingAnchor),
            permissionBar.topAnchor.constraint(equalTo: toolBar.bottomAnchor),

            composerShell.leadingAnchor.constraint(equalTo: composerDock.leadingAnchor),
            composerShell.trailingAnchor.constraint(equalTo: composerDock.trailingAnchor),
            composerShell.topAnchor.constraint(equalTo: permissionBar.bottomAnchor),
            composerShell.bottomAnchor.constraint(equalTo: composerDock.bottomAnchor),

            contextCap.leadingAnchor.constraint(equalTo: composerShell.leadingAnchor),
            contextCap.trailingAnchor.constraint(equalTo: composerShell.trailingAnchor),
            contextCap.topAnchor.constraint(equalTo: composerShell.topAnchor),

            selectionRow.leadingAnchor.constraint(equalTo: composerShell.leadingAnchor),
            selectionRow.trailingAnchor.constraint(equalTo: composerShell.trailingAnchor),
            selectionRow.topAnchor.constraint(equalTo: contextCap.bottomAnchor),

            inputCard.leadingAnchor.constraint(equalTo: composerShell.leadingAnchor),
            inputCard.trailingAnchor.constraint(equalTo: composerShell.trailingAnchor),
            inputCard.topAnchor.constraint(equalTo: selectionRow.bottomAnchor),
            inputCard.bottomAnchor.constraint(equalTo: composerShell.bottomAnchor),
        ])
    }

    private func updateComposerCardShadow() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = DesignTokens.isDark(self.effectiveAppearance)
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -3)
            shadow.shadowBlurRadius = dark ? 18 : 14
            shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.30 : 0.07)
            self.composerShell.shadow = shadow
        }
    }

    private func buildContextCap() {
        contextCap.translatesAutoresizingMaskIntoConstraints = false

        pageDot.wantsLayer = true
        pageDot.layer?.cornerRadius = 4
        pageDot.layer?.backgroundColor = NSColor.tertiaryLabelColor.cgColor
        pageDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pageDot.widthAnchor.constraint(equalToConstant: 8),
            pageDot.heightAnchor.constraint(equalToConstant: 8),
        ])

        pageIcon.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        pageIcon.contentTintColor = DesignTokens.textTertiary
        pageIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pageIcon.widthAnchor.constraint(equalToConstant: 13),
            pageIcon.heightAnchor.constraint(equalToConstant: 13),
        ])

        pageLabel.stringValue = L10n.t("context.no_page")
        pageLabel.font = DesignTokens.secondaryFont(weight: .medium)
        pageLabel.textColor = DesignTokens.textSecondary
        pageLabel.lineBreakMode = .byTruncatingTail
        pageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pageLabel.translatesAutoresizingMaskIntoConstraints = false

        attachRecentButton.idleFill = DesignTokens.hoverBackground
        attachRecentButton.hoverFill = DesignTokens.pillHoverBackground
        attachRecentButton.tintColor = DesignTokens.accent
        attachRecentButton.isHidden = true
        attachRecentButton.onClick = { [weak self] in self?.onAttachRecentPage?() }
        attachRecentButton.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true

        let titleGroup = NSStackView(views: [pageLabel, attachRecentButton])
        titleGroup.orientation = .horizontal
        titleGroup.alignment = .centerY
        titleGroup.spacing = 8
        titleGroup.translatesAutoresizingMaskIntoConstraints = false

        contextChip.bezelStyle = .inline
        contextChip.isBordered = false
        contextChip.alignment = .right
        contextChip.target = self
        contextChip.action = #selector(contextChipTapped)
        contextChip.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        contextChip.translatesAutoresizingMaskIntoConstraints = false
        contextChip.setAccessibilityIdentifier("sidecar.context")
        setChipTitle(L10n.t("context.not_in_context"), color: DesignTokens.textTertiary)

        [pageDot, pageIcon, titleGroup, contextChip].forEach(contextCap.addSubview)
        NSLayoutConstraint.activate([
            contextCap.heightAnchor.constraint(equalToConstant: 34),
            pageDot.leadingAnchor.constraint(equalTo: contextCap.leadingAnchor, constant: 14),
            pageDot.centerYAnchor.constraint(equalTo: contextCap.centerYAnchor),
            pageIcon.leadingAnchor.constraint(equalTo: pageDot.trailingAnchor, constant: 6),
            pageIcon.centerYAnchor.constraint(equalTo: contextCap.centerYAnchor),
            titleGroup.leadingAnchor.constraint(equalTo: pageIcon.trailingAnchor, constant: 6),
            titleGroup.centerYAnchor.constraint(equalTo: contextCap.centerYAnchor),
            contextChip.trailingAnchor.constraint(equalTo: contextCap.trailingAnchor, constant: -14),
            contextChip.centerYAnchor.constraint(equalTo: contextCap.centerYAnchor),
            titleGroup.trailingAnchor.constraint(lessThanOrEqualTo: contextChip.leadingAnchor, constant: -8),
        ])
        composerShell.addSubview(contextCap)

        // Selection row (expands inside the top cap when text is selected in Notion)
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)
        icon.contentTintColor = DesignTokens.textTertiary
        icon.translatesAutoresizingMaskIntoConstraints = false

        selectionLabel.font = DesignTokens.secondaryFont()
        selectionLabel.textColor = DesignTokens.textSecondary
        selectionLabel.lineBreakMode = .byTruncatingTail
        selectionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        selectionLabel.translatesAutoresizingMaskIntoConstraints = false

        clearSelectionButton.bezelStyle = .inline
        clearSelectionButton.isBordered = false
        clearSelectionButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        clearSelectionButton.imagePosition = .imageOnly
        clearSelectionButton.contentTintColor = DesignTokens.textTertiary
        clearSelectionButton.toolTip = L10n.t("context.clear_selection")
        clearSelectionButton.target = self
        clearSelectionButton.action = #selector(clearSelectionTapped)
        clearSelectionButton.translatesAutoresizingMaskIntoConstraints = false
        clearSelectionButton.setAccessibilityIdentifier("sidecar.selection.clear")

        selectionActionsStack.orientation = .horizontal
        selectionActionsStack.alignment = .centerY
        selectionActionsStack.spacing = 6
        selectionActionsStack.translatesAutoresizingMaskIntoConstraints = false
        for (index, action) in QuickAction.all.filter(\.showInSelectionBar).enumerated() {
            let pill = NSButton(title: action.title, target: self,
                                action: #selector(selectionQuickActionTapped(_:)))
            pill.tag = index
            pill.bezelStyle = .inline
            pill.isBordered = false
            pill.font = DesignTokens.captionFont(weight: .medium)
            pill.contentTintColor = action.buildOnly ? DesignTokens.buildTint : DesignTokens.accent
            pill.wantsLayer = true
            pill.layer?.backgroundColor = DesignTokens.pillBackground.cgColor
            pill.layer?.cornerRadius = 6
            pill.toolTip = action.subtitle
            pill.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            pill.translatesAutoresizingMaskIntoConstraints = false
            pill.heightAnchor.constraint(equalToConstant: 23).isActive = true
            selectionActionsStack.addArrangedSubview(pill)
            selectionActionButtons.append((action, pill))
        }

        [icon, selectionLabel, clearSelectionButton, selectionActionsStack].forEach(selectionRow.addSubview)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 12),
            icon.heightAnchor.constraint(equalToConstant: 12),
            icon.leadingAnchor.constraint(equalTo: selectionRow.leadingAnchor, constant: 14),
            icon.topAnchor.constraint(equalTo: selectionRow.topAnchor, constant: 4),
            selectionLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            selectionLabel.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            selectionLabel.trailingAnchor.constraint(lessThanOrEqualTo: clearSelectionButton.leadingAnchor, constant: -4),
            clearSelectionButton.trailingAnchor.constraint(equalTo: selectionRow.trailingAnchor, constant: -12),
            clearSelectionButton.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            clearSelectionButton.widthAnchor.constraint(equalToConstant: 16),
            clearSelectionButton.heightAnchor.constraint(equalToConstant: 16),
            selectionActionsStack.leadingAnchor.constraint(equalTo: selectionRow.leadingAnchor, constant: 14),
            selectionActionsStack.trailingAnchor.constraint(lessThanOrEqualTo: selectionRow.trailingAnchor, constant: -12),
            selectionActionsStack.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 6),
        ])
        selectionRow.translatesAutoresizingMaskIntoConstraints = false
        selectionRow.setAccessibilityIdentifier("sidecar.selection")
        composerShell.addSubview(selectionRow)
        selectionHeight = selectionRow.heightAnchor.constraint(equalToConstant: 0)
        selectionHeight.isActive = true
        selectionRow.isHidden = true
    }

    private func buildInputCard() {
        inputCard.fillColor = DesignTokens.fieldBackground
        inputCard.strokeColor = DesignTokens.composerBorder
        inputCard.strokeWidth = 0.75
        inputCard.radius = DesignTokens.composerRadius - 1
        inputCard.translatesAutoresizingMaskIntoConstraints = false
        composerShell.addSubview(inputCard)

        // Attachment bar (inside the composer card above the text input)
        attachmentBar.isHidden = true
        attachmentBar.translatesAutoresizingMaskIntoConstraints = false

        attachmentStack.orientation = .horizontal
        attachmentStack.alignment = .centerY
        attachmentStack.spacing = 6
        attachmentStack.translatesAutoresizingMaskIntoConstraints = false

        attachmentTokens.font = DesignTokens.captionFont()
        attachmentTokens.textColor = DesignTokens.textTertiary
        attachmentTokens.alignment = .right
        attachmentTokens.setContentHuggingPriority(.required, for: .horizontal)
        attachmentTokens.setContentCompressionResistancePriority(.required, for: .horizontal)
        attachmentTokens.translatesAutoresizingMaskIntoConstraints = false

        let attScroll = NSScrollView()
        attScroll.drawsBackground = false
        attScroll.hasHorizontalScroller = false
        attScroll.hasVerticalScroller = false
        attScroll.documentView = attachmentStack
        attScroll.translatesAutoresizingMaskIntoConstraints = false

        [attScroll, attachmentTokens].forEach(attachmentBar.addSubview)
        NSLayoutConstraint.activate([
            attScroll.leadingAnchor.constraint(equalTo: attachmentBar.leadingAnchor, constant: 12),
            attScroll.topAnchor.constraint(equalTo: attachmentBar.topAnchor, constant: 6),
            attScroll.bottomAnchor.constraint(equalTo: attachmentBar.bottomAnchor, constant: -2),
            attScroll.trailingAnchor.constraint(equalTo: attachmentTokens.leadingAnchor, constant: -8),
            attachmentStack.leadingAnchor.constraint(equalTo: attScroll.contentView.leadingAnchor),
            attachmentStack.topAnchor.constraint(equalTo: attScroll.contentView.topAnchor),
            attachmentStack.bottomAnchor.constraint(equalTo: attScroll.contentView.bottomAnchor),
            attachmentStack.trailingAnchor.constraint(greaterThanOrEqualTo: attScroll.contentView.trailingAnchor),
            attachmentTokens.trailingAnchor.constraint(equalTo: attachmentBar.trailingAnchor, constant: -14),
            attachmentTokens.centerYAnchor.constraint(equalTo: attachmentBar.centerYAnchor),
        ])
        attachmentHeight = attachmentBar.heightAnchor.constraint(equalToConstant: 0)
        attachmentHeight.isActive = true

        // Multi-line composer text view
        inputTextView.isRichText = false
        inputTextView.drawsBackground = false
        inputTextView.font = DesignTokens.bodyFont()
        inputTextView.textColor = DesignTokens.textPrimary
        inputTextView.insertionPointColor = DesignTokens.accent
        inputTextView.textContainerInset = .zero
        inputTextView.textContainer?.lineFragmentPadding = 0
        inputTextView.textContainer?.widthTracksTextView = true
        inputTextView.isVerticallyResizable = true
        inputTextView.isHorizontallyResizable = false
        inputTextView.minSize = NSSize(width: 0, height: 0)
        inputTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                       height: CGFloat.greatestFiniteMagnitude)
        inputTextView.autoresizingMask = [.width]
        inputTextView.isAutomaticQuoteSubstitutionEnabled = false
        inputTextView.isAutomaticDashSubstitutionEnabled = false
        inputTextView.isAutomaticTextReplacementEnabled = false
        inputTextView.delegate = self
        inputTextView.onSend = { [weak self] in self?.sendTapped() }
        inputTextView.onFocusChange = { [weak self] focused in
            guard let self else { return }
            self.inputCard.strokeColor = focused
                ? DesignTokens.composerBorderFocused
                : DesignTokens.composerBorder
        }
        inputTextView.setAccessibilityIdentifier("sidecar.input")

        inputScroll.drawsBackground = false
        inputScroll.hasHorizontalScroller = false
        inputScroll.autohidesScrollers = true
        inputScroll.scrollerStyle = .overlay
        inputTextView.frame = NSRect(x: 0, y: 0, width: 0, height: 44)
        inputScroll.documentView = inputTextView
        inputScroll.translatesAutoresizingMaskIntoConstraints = false

        inputPlaceholder.font = DesignTokens.bodyFont()
        inputPlaceholder.textColor = DesignTokens.textTertiary
        inputPlaceholder.lineBreakMode = .byTruncatingTail
        inputPlaceholder.isEnabled = false
        inputPlaceholder.translatesAutoresizingMaskIntoConstraints = false

        inputTextHeight = inputScroll.heightAnchor.constraint(equalToConstant: 44)
        inputTextHeight.isActive = true

        // Bottom integrated controls row: [+] [Plan/Build]  ...  [Auto (Model)] [↑]
        attachButton = HoverIconButton(
            symbol: "plus",
            pointSize: 14,
            weight: .medium,
            tooltip: L10n.t("composer.attach.tooltip"),
            identifier: "sidecar.attach",
            target: self, action: #selector(attachButtonTapped))

        modePill = HoverPillButton(
            title: L10n.t("mode.plan"),
            symbol: "eye",
            showsChevron: false,
            font: DesignTokens.secondaryFont(weight: .medium),
            height: 28,
            horizontalPadding: 10,
            identifier: "sidecar.agent")
        modePill.onClick = { [weak self] in self?.toggleAgentMode() }

        modelPill = HoverPillButton(
            title: L10n.t("model.auto"),
            symbol: nil,
            showsChevron: true,
            font: DesignTokens.secondaryFont(weight: .medium),
            height: 28,
            horizontalPadding: 11,
            identifier: "sidecar.model")
        modelPill.idleFill = DesignTokens.pillBackground
        modelPill.hoverFill = DesignTokens.pillHoverBackground
        modelPill.tintColor = DesignTokens.textSecondary
        modelPill.hoverTintColor = DesignTokens.textPrimary
        modelPill.toolTip = L10n.t("header.model.tooltip")
        modelPill.onClick = { [weak self] in self?.showModelPicker() }
        modelPillMaxWidth = modelPill.widthAnchor.constraint(lessThanOrEqualToConstant: 190)
        modelPillMaxWidth.isActive = true

        sendButton = SendCircleButton(identifier: "sidecar.send")
        sendButton.toolTip = L10n.t("input.send.tooltip")
        sendButton.onClick = { [weak self] in self?.sendTapped() }

        let controlsSpacer = NSView()
        controlsSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        controlsSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let controlsRow = NSStackView(views: [
            attachButton, modePill, controlsSpacer, modelPill, sendButton,
        ])
        controlsRow.orientation = .horizontal
        controlsRow.alignment = .centerY
        controlsRow.spacing = 6
        controlsRow.translatesAutoresizingMaskIntoConstraints = false

        [attachmentBar, inputPlaceholder, inputScroll, controlsRow].forEach(inputCard.addSubview)
        NSLayoutConstraint.activate([
            attachmentBar.leadingAnchor.constraint(equalTo: inputCard.leadingAnchor),
            attachmentBar.trailingAnchor.constraint(equalTo: inputCard.trailingAnchor),
            attachmentBar.topAnchor.constraint(equalTo: inputCard.topAnchor),

            inputScroll.leadingAnchor.constraint(equalTo: inputCard.leadingAnchor, constant: 14),
            inputScroll.trailingAnchor.constraint(equalTo: inputCard.trailingAnchor, constant: -14),
            inputScroll.topAnchor.constraint(equalTo: attachmentBar.bottomAnchor, constant: 12),

            inputPlaceholder.leadingAnchor.constraint(equalTo: inputScroll.leadingAnchor),
            inputPlaceholder.topAnchor.constraint(equalTo: inputScroll.topAnchor, constant: 1),
            inputPlaceholder.trailingAnchor.constraint(lessThanOrEqualTo: inputScroll.trailingAnchor),

            controlsRow.leadingAnchor.constraint(equalTo: inputCard.leadingAnchor, constant: 10),
            controlsRow.trailingAnchor.constraint(equalTo: inputCard.trailingAnchor, constant: -10),
            controlsRow.topAnchor.constraint(equalTo: inputScroll.bottomAnchor, constant: 8),
            controlsRow.bottomAnchor.constraint(equalTo: inputCard.bottomAnchor, constant: -10),
            controlsRow.heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    private func buildToolBar() {
        toolBar.fillColor = DesignTokens.surface
        toolBar.radius = 8
        toolBar.isHidden = true
        toolBar.translatesAutoresizingMaskIntoConstraints = false

        toolSpinner.style = .spinning
        toolSpinner.controlSize = .small
        toolSpinner.isDisplayedWhenStopped = false
        toolSpinner.translatesAutoresizingMaskIntoConstraints = false

        toolLabel.font = DesignTokens.secondaryFont()
        toolLabel.textColor = DesignTokens.textSecondary
        toolLabel.lineBreakMode = .byTruncatingTail
        toolLabel.translatesAutoresizingMaskIntoConstraints = false

        [toolSpinner, toolLabel].forEach(toolBar.addSubview)
        NSLayoutConstraint.activate([
            toolSpinner.leadingAnchor.constraint(equalTo: toolBar.leadingAnchor, constant: 12),
            toolSpinner.centerYAnchor.constraint(equalTo: toolBar.centerYAnchor),
            toolSpinner.widthAnchor.constraint(equalToConstant: 12),
            toolSpinner.heightAnchor.constraint(equalToConstant: 12),
            toolLabel.leadingAnchor.constraint(equalTo: toolSpinner.trailingAnchor, constant: 7),
            toolLabel.trailingAnchor.constraint(lessThanOrEqualTo: toolBar.trailingAnchor, constant: -12),
            toolLabel.centerYAnchor.constraint(equalTo: toolBar.centerYAnchor),
        ])
        composerDock.addSubview(toolBar)
        toolHeight = toolBar.heightAnchor.constraint(equalToConstant: 0)
        toolHeight.isActive = true
    }

    private func buildPermissionBar() {
        permissionBar.fillColor = DesignTokens.surface
        permissionBar.strokeColor = DesignTokens.composerBorder
        permissionBar.strokeWidth = 0.75
        permissionBar.radius = 12
        permissionBar.isHidden = true
        permissionBar.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        icon.contentTintColor = DesignTokens.accent
        icon.translatesAutoresizingMaskIntoConstraints = false

        permissionTitle.stringValue = L10n.t("permission.title")
        permissionTitle.font = DesignTokens.uiFont(weight: .semibold)
        permissionTitle.textColor = DesignTokens.textPrimary
        permissionTitle.lineBreakMode = .byTruncatingTail
        permissionTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        permissionTool.font = DesignTokens.monoFont()
        permissionTool.textColor = DesignTokens.textSecondary
        permissionTool.lineBreakMode = .byTruncatingTail
        permissionTool.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let labels = NSStackView(views: [permissionTitle, permissionTool])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        permissionAllowButton.title = L10n.t("permission.allow")
        permissionAllowButton.target = self
        permissionAllowButton.action = #selector(permissionAllowTapped)
        permissionAlwaysButton.title = L10n.t("permission.always")
        permissionAlwaysButton.target = self
        permissionAlwaysButton.action = #selector(permissionAlwaysTapped)
        permissionDenyButton.title = L10n.t("permission.deny")
        permissionDenyButton.target = self
        permissionDenyButton.action = #selector(permissionDenyTapped)
        for button in [permissionAllowButton, permissionAlwaysButton, permissionDenyButton] {
            button.bezelStyle = .inline
            button.isBordered = false
            button.font = DesignTokens.secondaryFont(weight: .medium)
            button.translatesAutoresizingMaskIntoConstraints = false
        }
        permissionAllowButton.contentTintColor = DesignTokens.accent
        permissionAlwaysButton.contentTintColor = DesignTokens.textSecondary
        permissionDenyButton.contentTintColor = DesignTokens.danger
        permissionAllowButton.setAccessibilityIdentifier("sidecar.permission.allow")
        permissionAlwaysButton.setAccessibilityIdentifier("sidecar.permission.always")
        permissionDenyButton.setAccessibilityIdentifier("sidecar.permission.deny")

        let buttons = NSStackView(views: [permissionAllowButton, permissionAlwaysButton, permissionDenyButton])
        buttons.orientation = .horizontal
        buttons.spacing = 12
        buttons.translatesAutoresizingMaskIntoConstraints = false

        permissionPreviewBox.fillColor = DesignTokens.fieldBackground
        permissionPreviewBox.strokeColor = DesignTokens.border
        permissionPreviewBox.strokeWidth = 0.5
        permissionPreviewBox.radius = 6
        permissionPreviewBox.isHidden = true
        permissionPreviewBox.translatesAutoresizingMaskIntoConstraints = false

        permissionPreviewLabel.font = DesignTokens.monoFont()
        permissionPreviewLabel.textColor = DesignTokens.textSecondary
        permissionPreviewLabel.maximumNumberOfLines = 8
        permissionPreviewLabel.lineBreakMode = .byWordWrapping
        permissionPreviewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        permissionPreviewLabel.translatesAutoresizingMaskIntoConstraints = false
        permissionPreviewBox.addSubview(permissionPreviewLabel)

        [icon, labels, permissionPreviewBox, buttons].forEach(permissionBar.addSubview)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: permissionBar.leadingAnchor, constant: 12),
            icon.topAnchor.constraint(equalTo: permissionBar.topAnchor, constant: 11),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            labels.trailingAnchor.constraint(equalTo: permissionBar.trailingAnchor, constant: -12),
            labels.topAnchor.constraint(equalTo: permissionBar.topAnchor, constant: 8),
            permissionPreviewBox.leadingAnchor.constraint(equalTo: permissionBar.leadingAnchor, constant: 12),
            permissionPreviewBox.trailingAnchor.constraint(equalTo: permissionBar.trailingAnchor, constant: -12),
            permissionPreviewBox.topAnchor.constraint(equalTo: labels.bottomAnchor, constant: 6),
            permissionPreviewLabel.leadingAnchor.constraint(equalTo: permissionPreviewBox.leadingAnchor, constant: 8),
            permissionPreviewLabel.trailingAnchor.constraint(equalTo: permissionPreviewBox.trailingAnchor, constant: -8),
            permissionPreviewLabel.topAnchor.constraint(equalTo: permissionPreviewBox.topAnchor, constant: 6),
            permissionPreviewLabel.bottomAnchor.constraint(equalTo: permissionPreviewBox.bottomAnchor, constant: -6),
            buttons.leadingAnchor.constraint(equalTo: labels.leadingAnchor),
            buttons.bottomAnchor.constraint(equalTo: permissionBar.bottomAnchor, constant: -8),
        ])
        composerDock.addSubview(permissionBar)
        permissionHeight = permissionBar.heightAnchor.constraint(equalToConstant: 0)
        permissionHeight.isActive = true
    }

    // MARK: - Banners

    private func buildTrustBar() {
        trustBar.fillColor = NSColor.systemOrange.withAlphaComponent(0.12)
        trustBar.translatesAutoresizingMaskIntoConstraints = false

        trustLabel.stringValue = L10n.t("onboarding.accessibility")
        trustLabel.font = DesignTokens.secondaryFont()
        trustLabel.textColor = .labelColor
        trustLabel.lineBreakMode = .byWordWrapping
        trustLabel.maximumNumberOfLines = 2
        trustLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        trustLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        trustLabel.translatesAutoresizingMaskIntoConstraints = false

        trustButton.title = L10n.t("onboarding.open_settings")
        trustButton.bezelStyle = .inline
        trustButton.isBordered = false
        trustButton.font = DesignTokens.secondaryFont(weight: .medium)
        trustButton.contentTintColor = DesignTokens.accent
        trustButton.target = self
        trustButton.action = #selector(openAccessibilityTapped)
        trustButton.translatesAutoresizingMaskIntoConstraints = false

        [trustLabel, trustButton].forEach(trustBar.addSubview)
        NSLayoutConstraint.activate([
            trustLabel.leadingAnchor.constraint(equalTo: trustBar.leadingAnchor, constant: 12),
            trustLabel.topAnchor.constraint(equalTo: trustBar.topAnchor, constant: 6),
            trustLabel.trailingAnchor.constraint(lessThanOrEqualTo: trustButton.leadingAnchor, constant: -8),
            trustButton.trailingAnchor.constraint(equalTo: trustBar.trailingAnchor, constant: -12),
            trustButton.centerYAnchor.constraint(equalTo: trustBar.centerYAnchor),
        ])
        mainArea.addSubview(trustBar)
        trustHeight = trustBar.heightAnchor.constraint(equalToConstant: 0)
        trustHeight.isActive = true
        trustBar.isHidden = true
    }

    private func buildGuardBar() {
        guardBar.fillColor = NSColor.systemRed.withAlphaComponent(0.10)
        guardBar.translatesAutoresizingMaskIntoConstraints = false

        guardLabel.stringValue = L10n.t("guard.warning")
        guardLabel.font = DesignTokens.secondaryFont()
        guardLabel.textColor = .labelColor
        guardLabel.lineBreakMode = .byWordWrapping
        guardLabel.maximumNumberOfLines = 3
        guardLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        guardLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        guardLabel.translatesAutoresizingMaskIntoConstraints = false

        guardButton.title = L10n.t("guard.fix")
        guardButton.bezelStyle = .inline
        guardButton.isBordered = false
        guardButton.font = DesignTokens.secondaryFont(weight: .medium)
        guardButton.contentTintColor = DesignTokens.accent
        guardButton.target = self
        guardButton.action = #selector(repairGuardTapped)
        guardButton.translatesAutoresizingMaskIntoConstraints = false

        [guardLabel, guardButton].forEach(guardBar.addSubview)
        NSLayoutConstraint.activate([
            guardLabel.leadingAnchor.constraint(equalTo: guardBar.leadingAnchor, constant: 12),
            guardLabel.topAnchor.constraint(equalTo: guardBar.topAnchor, constant: 6),
            guardLabel.trailingAnchor.constraint(lessThanOrEqualTo: guardButton.leadingAnchor, constant: -8),
            guardButton.trailingAnchor.constraint(equalTo: guardBar.trailingAnchor, constant: -12),
            guardButton.centerYAnchor.constraint(equalTo: guardBar.centerYAnchor),
        ])
        mainArea.addSubview(guardBar)
        guardHeight = guardBar.heightAnchor.constraint(equalToConstant: 0)
        guardHeight.isActive = true
        guardBar.isHidden = true
    }

    // MARK: - Capsule & Chrome helpers

    private func buildCapsule() {
        capsuleButton.title = L10n.t("capsule.title")
        capsuleButton.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: nil)
        capsuleButton.imagePosition = .imageLeading
        capsuleButton.bezelStyle = .inline
        capsuleButton.isBordered = false
        capsuleButton.font = DesignTokens.uiFont(weight: .medium)
        capsuleButton.contentTintColor = .labelColor
        capsuleButton.toolTip = L10n.t("capsule.tooltip")
        capsuleButton.cell?.lineBreakMode = .byTruncatingTail
        capsuleButton.alignment = .left
        capsuleButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        capsuleButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        capsuleButton.target = self
        capsuleButton.action = #selector(expandTapped)
        capsuleButton.translatesAutoresizingMaskIntoConstraints = false
        capsuleButton.setAccessibilityIdentifier("sidecar.capsule")
        addSubview(capsuleButton)
        NSLayoutConstraint.activate([
            capsuleButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            capsuleButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            capsuleButton.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            capsuleButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        capsuleButton.isHidden = true
    }

    private func buildCanvasBorders() {
        for border in [canvasLeftBorder, canvasTopBorder] {
            border.fillColor = DesignTokens.border
            border.translatesAutoresizingMaskIntoConstraints = false
            border.isHidden = true
            addSubview(border)
        }
        NSLayoutConstraint.activate([
            canvasLeftBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvasLeftBorder.topAnchor.constraint(equalTo: topAnchor),
            canvasLeftBorder.bottomAnchor.constraint(equalTo: bottomAnchor),
            canvasLeftBorder.widthAnchor.constraint(equalToConstant: 1),

            canvasTopBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvasTopBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvasTopBorder.topAnchor.constraint(equalTo: topAnchor),
            canvasTopBorder.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    private func buildResizeHandles() {
        let strip: CGFloat = 8
        for handle in resizeHandles {
            handle.translatesAutoresizingMaskIntoConstraints = false
            addSubview(handle)
            switch handle.edge {
            case .left, .right:
                NSLayoutConstraint.activate([
                    handle.topAnchor.constraint(equalTo: topAnchor),
                    handle.bottomAnchor.constraint(equalTo: bottomAnchor),
                    handle.widthAnchor.constraint(equalToConstant: strip),
                    handle.edge == .left
                        ? handle.leadingAnchor.constraint(equalTo: leadingAnchor)
                        : handle.trailingAnchor.constraint(equalTo: trailingAnchor),
                ])
            case .top, .bottom:
                NSLayoutConstraint.activate([
                    handle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: strip),
                    handle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -strip),
                    handle.heightAnchor.constraint(equalToConstant: strip),
                    handle.edge == .top
                        ? handle.topAnchor.constraint(equalTo: topAnchor)
                        : handle.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            }
        }
    }

    // MARK: - Chrome layout

    private func layoutChrome() {
        mainArea.translatesAutoresizingMaskIntoConstraints = false
        stageArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainArea, positioned: .below, relativeTo: canvasLeftBorder)
        addSubview(historyDividerHandle, positioned: .above, relativeTo: mainArea)
        mainArea.addSubview(stageArea)

        narrowComposerConstraints = [
            composerDock.leadingAnchor.constraint(equalTo: stageArea.leadingAnchor, constant: 10),
            composerDock.trailingAnchor.constraint(equalTo: stageArea.trailingAnchor, constant: -10),
        ]
        wideComposerWidthConstraint = composerDock.widthAnchor.constraint(equalToConstant: 640)
        // Strictly above AppKit view content-hugging (250-251) so the composer
        // reaches its responsive target width, and strictly below
        // windowSizeStayPut (500) so it never shrinks or resizes the window.
        wideComposerWidthConstraint.priority = .init(490)
        wideComposerConstraints = [
            composerDock.centerXAnchor.constraint(equalTo: stageArea.centerXAnchor),
            wideComposerWidthConstraint,
            composerDock.widthAnchor.constraint(lessThanOrEqualToConstant: 780),
            composerDock.leadingAnchor.constraint(greaterThanOrEqualTo: stageArea.leadingAnchor, constant: 16),
        ]

        composerBottomConstraint = composerDock.bottomAnchor.constraint(equalTo: stageArea.bottomAnchor, constant: -12)
        composerCenterYConstraint = composerDock.centerYAnchor.constraint(equalTo: stageArea.centerYAnchor, constant: 24)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),

            historySidebar.leadingAnchor.constraint(equalTo: leadingAnchor),
            historySidebar.topAnchor.constraint(equalTo: header.bottomAnchor),
            historySidebar.bottomAnchor.constraint(equalTo: bottomAnchor),

            historyDividerHandle.centerXAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            historyDividerHandle.topAnchor.constraint(equalTo: header.bottomAnchor),
            historyDividerHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
            historyDividerHandle.widthAnchor.constraint(equalToConstant: 6),

            mainArea.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            mainArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            mainArea.topAnchor.constraint(equalTo: header.bottomAnchor),
            mainArea.bottomAnchor.constraint(equalTo: bottomAnchor),

            trustBar.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor),
            trustBar.trailingAnchor.constraint(equalTo: mainArea.trailingAnchor),
            trustBar.topAnchor.constraint(equalTo: mainArea.topAnchor),

            guardBar.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor),
            guardBar.trailingAnchor.constraint(equalTo: mainArea.trailingAnchor),
            guardBar.topAnchor.constraint(equalTo: trustBar.bottomAnchor),

            stageArea.leadingAnchor.constraint(equalTo: mainArea.leadingAnchor),
            stageArea.trailingAnchor.constraint(equalTo: mainArea.trailingAnchor),
            stageArea.topAnchor.constraint(equalTo: guardBar.bottomAnchor),
            stageArea.bottomAnchor.constraint(equalTo: mainArea.bottomAnchor),

            transcriptView.leadingAnchor.constraint(equalTo: stageArea.leadingAnchor),
            transcriptView.trailingAnchor.constraint(equalTo: stageArea.trailingAnchor),
            transcriptView.topAnchor.constraint(equalTo: stageArea.topAnchor),
            transcriptView.bottomAnchor.constraint(equalTo: composerDock.topAnchor, constant: -6),

            heroHeader.centerXAnchor.constraint(equalTo: stageArea.centerXAnchor),
            heroHeader.bottomAnchor.constraint(equalTo: composerDock.topAnchor, constant: -38),
            heroHeader.widthAnchor.constraint(lessThanOrEqualToConstant: 600),
            heroHeader.leadingAnchor.constraint(greaterThanOrEqualTo: stageArea.leadingAnchor, constant: 24),

            heroSuggestions.centerXAnchor.constraint(equalTo: stageArea.centerXAnchor),
            heroSuggestions.topAnchor.constraint(equalTo: composerDock.bottomAnchor, constant: 20),

            composerBottomConstraint,
        ])
        NSLayoutConstraint.activate(narrowComposerConstraints)
    }

    // MARK: - Layout & composer sizing

    override func layout() {
        updateHistorySidebarWidthForBounds()
        updateWideComposerWidthForBounds()
        super.layout()
        updateInputHeight()
    }

    /// Responsive composer width for full-content Canvas mode: scales
    /// proportionally with the stage area (72%), floored at 520pt (with side
    /// margins on narrow panes) and capped at 780pt to align with the
    /// centered transcript reading column.
    static func canvasComposerWidth(forStageWidth stageWidth: CGFloat) -> CGFloat {
        guard stageWidth > 0 else { return 520 }
        let maxAllowed = max(240, stageWidth - 32)
        let floorWidth = min(max(240, stageWidth - 40), 520)
        let proportional = floor(stageWidth * 0.72)
        return min(maxAllowed, min(780, max(floorWidth, proportional)))
    }

    static func clampedHistorySidebarWidth(_ desired: CGFloat, totalWidth: CGFloat) -> CGFloat {
        let maxForWindow = max(minHistorySidebarWidth, totalWidth - minCanvasStageWidth)
        let upper = min(maxHistorySidebarWidth, maxForWindow)
        return min(max(round(desired), minHistorySidebarWidth), upper)
    }

    private func updateWideComposerWidthForBounds() {
        guard isCanvasMode else {
            if lastSyncedColumnWidth != nil {
                lastSyncedColumnWidth = nil
                transcriptWeb.setColumnWidth(nil)
            }
            return
        }
        guard bounds.width > 0 else { return }
        let stageWidth = max(0, bounds.width - historySidebarWidth.constant)
        let target = Self.canvasComposerWidth(forStageWidth: stageWidth)
        if abs(wideComposerWidthConstraint.constant - target) > 0.5 {
            wideComposerWidthConstraint.constant = target
        }
        if lastSyncedColumnWidth != target {
            lastSyncedColumnWidth = target
            transcriptWeb.setColumnWidth(target)
        }
    }

    private var baseInputHeight: CGFloat { isCanvasMode ? 52 : 44 }

    private func updateInputHeight() {
        guard let container = inputTextView.textContainer,
              let layout = inputTextView.layoutManager else { return }
        let width = max(20, inputScroll.contentSize.width)
        let line = inputTextView.font?.boundingRectForFont.height ?? 19
        let minHeight = baseInputHeight
        let docHeight = max(inputTextView.frame.height, line)
        if abs(inputTextView.frame.width - width) > 0.5 ||
            abs(inputTextView.frame.height - docHeight) > 0.5 {
            inputTextView.frame = NSRect(x: 0, y: 0, width: width, height: docHeight)
        }
        if abs(container.containerSize.width - width) > 0.5 {
            container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height
        let full = max(used + 4, line)
        if abs(inputTextView.frame.height - full) > 0.5 {
            inputTextView.frame = NSRect(x: 0, y: 0, width: width, height: full)
        }
        let target = min(max(full, minHeight), composerMaxHeight)
        guard abs(inputTextHeight.constant - target) > 0.5 else { return }
        inputTextHeight.constant = target
        inputScroll.hasVerticalScroller = full > composerMaxHeight
    }

    private func updateInputAppearance() {
        let empty = inputTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        inputPlaceholder.isHidden = !inputTextView.string.isEmpty
        if streaming {
            sendButton.buttonState = .streaming
        } else {
            sendButton.buttonState = empty ? .idle : .ready
        }
        updateInputHeight()
    }

    func textDidChange(_ notification: Notification) {
        guard notification.object as? NSTextView === inputTextView else { return }
        let new = inputTextView.string
        if previousInputText.isEmpty && new == "/" {
            inputTextView.string = ""
            previousInputText = ""
            updateInputAppearance()
            onSlashCommand?()
            return
        }
        if let location = mentionInsertion(from: previousInputText, to: new) {
            inputTextView.string = previousInputText
            inputTextView.setSelectedRange(NSRange(location: location, length: 0))
            updateInputAppearance()
            onMention?()
        }
        previousInputText = inputTextView.string
        updateInputAppearance()
    }

    private func mentionInsertion(from old: String, to new: String) -> Int? {
        guard new.count == old.count + 1 else { return nil }
        var i = new.startIndex
        var j = old.startIndex
        while i < new.endIndex, j < old.endIndex, new[i] == old[j] {
            i = new.index(after: i)
            j = old.index(after: j)
        }
        guard i < new.endIndex, new[i] == "@" else { return nil }
        if i > new.startIndex {
            let previous = new[new.index(before: i)]
            guard previous.isWhitespace || previous == "\n" else { return nil }
        }
        return new[..<i].utf16.count
    }

    // MARK: - Attachments & Pickers

    func insertMention(_ title: String) {
        inputTextView.insertMention(title)
        previousInputText = inputTextView.string
        updateInputAppearance()
        window?.makeFirstResponder(inputTextView)
    }

    func addAttachment(id: String, title: String) {
        guard !attachmentStack.arrangedSubviews.contains(where: {
            ($0 as? AttachmentChip)?.id == id
        }) else { return }
        let chip = AttachmentChip(id: id, title: title)
        chip.onRemove = { [weak self] id in self?.onAttachmentRemove?(id) }
        attachmentStack.addArrangedSubview(chip)
        attachmentHeight.constant = 36
        attachmentBar.isHidden = false
    }

    func removeAttachment(id: String) {
        guard let chip = attachmentStack.arrangedSubviews.first(where: {
            ($0 as? AttachmentChip)?.id == id
        }) else { return }
        attachmentStack.removeArrangedSubview(chip)
        chip.removeFromSuperview()
        if attachmentStack.arrangedSubviews.isEmpty {
            attachmentHeight.constant = 0
            attachmentBar.isHidden = true
        }
    }

    func clearAttachments() {
        for view in attachmentStack.arrangedSubviews {
            attachmentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        attachmentHeight.constant = 0
        attachmentBar.isHidden = true
        attachmentTokens.stringValue = ""
    }

    func setAttachmentTokens(_ text: String) {
        attachmentTokens.stringValue = text
    }

    func showPagePicker(onQuery: @escaping (String) -> [PagePickerViewController.Page],
                        onPick: @escaping (PagePickerViewController.Page) -> Void) {
        pagePicker?.performClose(nil)
        let controller = PagePickerViewController()
        controller.onQuery = onQuery
        controller.onPick = { [weak self] page in
            self?.pagePicker?.performClose(nil)
            self?.pagePicker = nil
            onPick(page)
        }
        controller.onCancel = { [weak self] in
            self?.pagePicker?.performClose(nil)
            self?.pagePicker = nil
        }
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.show(relativeTo: attachButton.bounds, of: attachButton, preferredEdge: .maxY)
        pagePicker = popover
    }

    func showQuickActionPicker(onQuery: @escaping (String) -> [QuickAction],
                               onPick: @escaping (QuickAction) -> Void) {
        quickActionPicker?.performClose(nil)
        let controller = QuickActionPickerViewController()
        controller.onQuery = onQuery
        controller.onPick = { [weak self] action in
            self?.quickActionPicker?.performClose(nil)
            self?.quickActionPicker = nil
            onPick(action)
        }
        controller.onCancel = { [weak self] in
            self?.quickActionPicker?.performClose(nil)
            self?.quickActionPicker = nil
        }
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.show(relativeTo: inputTextView.bounds, of: inputTextView, preferredEdge: .maxY)
        quickActionPicker = popover
    }

    private func showModelPicker() {
        modelPickerPopover?.performClose(nil)
        let selectedKey = selectedModel.map { "\($0.providerID)/\($0.id)" }
        let controller = ModelPickerViewController(
            entries: allModelEntries,
            selectedKey: selectedKey,
            defaultTitle: defaultModelTitleString,
            defaultModelHint: defaultModelHintName,
            pinnedKeys: pinnedModelKeys)
        controller.onCancel = { [weak self] in
            self?.modelPickerPopover?.performClose(nil)
            self?.modelPickerPopover = nil
        }
        controller.onPick = { [weak self] key in
            guard let self else { return }
            self.modelPickerPopover?.performClose(nil)
            self.modelPickerPopover = nil
            let chosen = key.isEmpty ? nil : self.modelsByKey[key]?.ref
            self.selectedModel = chosen
            self.updateModelPillTitle()
            self.onModelChange?(chosen)
        }
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.show(relativeTo: modelPill.bounds, of: modelPill, preferredEdge: .minY)
        modelPickerPopover = popover
    }

    // MARK: - Tool & Permission activity

    func showTool(_ name: String?) {
        let display = name.map { value -> String in
            let prefix = "\(mcpServer)_"
            return value.lowercased().hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : value
        }
        toolLabel.stringValue = display.map { L10n.t("tool.using", $0) } ?? L10n.t("tool.running")
        toolHeight.constant = 26
        toolBar.isHidden = false
        toolSpinner.startAnimation(nil)
    }

    func hideTool() {
        toolSpinner.stopAnimation(nil)
        toolHeight.constant = 0
        toolBar.isHidden = true
    }

    func showPermission(action: String, preview: WritePreview? = nil) {
        let isWrite = preview?.isNotionWrite ?? false
        permissionIsNotionWrite = isWrite
        permissionTitle.stringValue = L10n.t(isWrite ? "permission.write_title" : "permission.title")
        permissionTool.stringValue = preview?.headline ?? L10n.t("permission.tool", action)
        permissionAllowButton.title = L10n.t(isWrite ? "permission.apply" : "permission.allow")
        permissionAlwaysButton.title = L10n.t(isWrite ? "permission.allow_session" : "permission.always")
        permissionDenyButton.title = L10n.t(isWrite ? "permission.reject" : "permission.deny")

        let detailLines = preview?.detailLines ?? []
        if detailLines.isEmpty {
            permissionPreviewBox.isHidden = true
            permissionHeight.constant = 74
        } else {
            permissionPreviewLabel.attributedStringValue = Self.styledPreview(detailLines)
            permissionPreviewBox.isHidden = false
            let lineCount = min(detailLines.count, 8)
            permissionHeight.constant = CGFloat(84 + lineCount * 16 + 14)
        }
        permissionBar.isHidden = false
    }

    private static func styledPreview(_ lines: [String]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let font = DesignTokens.monoFont()
        for (i, line) in lines.prefix(8).enumerated() {
            let color: NSColor
            if line.hasPrefix("+ ") {
                color = DesignTokens.success
            } else if line.hasPrefix("- ") {
                color = DesignTokens.danger
            } else {
                color = DesignTokens.textSecondary
            }
            let suffix = i + 1 < min(lines.count, 8) ? "\n" : ""
            out.append(NSAttributedString(string: line + suffix, attributes: [
                .font: font,
                .foregroundColor: color,
            ]))
        }
        return out
    }

    func hidePermission() {
        permissionHeight.constant = 0
        permissionBar.isHidden = true
        permissionPreviewBox.isHidden = true
    }

    // MARK: - Public state

    func setPinned(_ pinned: Bool) {
        isPinnedState = pinned
        pinnedIndicatorButton.isHidden = !pinned || isCanvasMode
    }

    func setAgent(_ agent: String) {
        currentAgent = agent == "build" ? "build" : "plan"
        updateAgentAppearance(currentAgent)
    }

    var selectedAgent: String { currentAgent }

    private func toggleAgentMode() {
        let next = currentAgent == "build" ? "plan" : "build"
        setAgent(next)
        onAgentChange?(next)
    }

    /// OpenCode TUI-aligned mode styling: Plan = warm yellow/amber, Build = blue.
    private func updateAgentAppearance(_ agent: String) {
        let isBuild = agent == "build"
        modePill.title = L10n.t(isBuild ? "mode.build" : "mode.plan")
        modePill.setSymbol(isBuild ? "hammer" : "eye", pointSize: 11.5, weight: .medium)
        modePill.tintColor = isBuild ? DesignTokens.buildTint : DesignTokens.planTint
        modePill.idleFill = isBuild ? DesignTokens.buildPillBackground : DesignTokens.planPillBackground
        modePill.hoverFill = isBuild ? DesignTokens.buildPillHover : DesignTokens.planPillHover
        modePill.toolTip = L10n.t(isBuild ? "header.agent.build_tooltip" : "header.agent.plan_tooltip")
        for pair in selectionActionButtons where pair.action.buildOnly {
            pair.button.isHidden = !isBuild
        }
    }

    // MARK: - Models

    private var defaultModelTitleString: String {
        if let hint = defaultModelHintName, !hint.isEmpty {
            return L10n.t("model.auto_with", hint)
        }
        return L10n.t("model.auto")
    }

    private func updateModelPillTitle() {
        let label: String
        if let selectedModel {
            let key = "\(selectedModel.providerID)/\(selectedModel.id)"
            label = modelsByKey[key]?.name ?? selectedModel.display
        } else {
            label = defaultModelTitleString
        }
        modelPill.title = label
        modelPill.toolTip = label
    }

    func configureModelMenu(models: [ModelInfo], providerNames: [String: String],
                            selected: ModelRef?, defaultHint: ModelRef?) {
        var byKey: [String: ModelInfo] = [:]
        for model in models { byKey[model.key] = model }
        modelsByKey = byKey
        allModelEntries = models
            .sorted { lhs, rhs in
                let lp = providerNames[lhs.providerID] ?? lhs.providerID
                let rp = providerNames[rhs.providerID] ?? rhs.providerID
                if lp != rp { return lp.localizedCaseInsensitiveCompare(rp) == .orderedAscending }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            .map {
                ModelPickerViewController.Entry(
                    title: $0.name,
                    provider: providerNames[$0.providerID] ?? $0.providerID,
                    key: $0.key)
            }
        let key = selected.flatMap { modelsByKey["\($0.providerID)/\($0.id)"]?.key }
        selectedModel = key.flatMap { modelsByKey[$0]?.ref }
        defaultModelHintName = defaultHint.flatMap { hint in
            modelsByKey["\(hint.providerID)/\(hint.id)"]?.name ?? hint.display
        }
        updateModelPillTitle()
    }

    @discardableResult
    func applyModel(_ model: ModelRef) -> Bool {
        let key = "\(model.providerID)/\(model.id)"
        guard let info = modelsByKey[key] else { return false }
        selectedModel = info.ref
        updateModelPillTitle()
        onModelChange?(info.ref)
        return true
    }

    func showActualModel(_ model: ModelRef) {
        let key = "\(model.providerID)/\(model.id)"
        let name = modelsByKey[key]?.name ?? model.display
        if selectedModel == nil {
            defaultModelHintName = name
        } else if modelsByKey[key] != nil {
            selectedModel = model
        }
        updateModelPillTitle()
    }

    // MARK: - Context Cap & Popover

    func setPageTitle(_ title: String?) {
        pageTitleText = title
        updateCapsuleTitle()
        if let title, !title.isEmpty {
            pageLabel.stringValue = title
            pageLabel.textColor = DesignTokens.textPrimary
        } else {
            pageLabel.stringValue = L10n.t("context.no_page")
            pageLabel.textColor = DesignTokens.textTertiary
        }
    }

    private func setChipTitle(_ text: String, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        contextChip.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: DesignTokens.captionFont(weight: .medium),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
    }

    private func refreshContextCapTint(for state: ContextState) {
        switch state {
        case .willInject, .inContext:
            composerShell.fillColor = DesignTokens.capActiveBackground
        case .compacted:
            composerShell.fillColor = DesignTokens.capWarningBackground
        case .suppressed, .notInContext:
            composerShell.fillColor = DesignTokens.capNeutralBackground
        }
    }

    func setContextState(_ state: ContextState) {
        let key: String
        let color: NSColor
        let dot: NSColor
        let tip: String
        switch state {
        case .willInject:
            key = "context.will_inject"
            color = DesignTokens.accent
            dot = DesignTokens.accent
            tip = L10n.t("context.tip.will_inject")
        case .suppressed:
            key = "context.wont_inject"
            color = DesignTokens.textTertiary
            dot = DesignTokens.textTertiary
            tip = L10n.t("context.tip.suppressed")
        case .inContext:
            key = "context.in_context"
            color = DesignTokens.textPrimary
            dot = DesignTokens.success
            tip = L10n.t("context.tip.in_context")
        case .notInContext:
            key = "context.not_in_context"
            color = DesignTokens.textTertiary
            dot = DesignTokens.textTertiary
            tip = L10n.t("context.tip.not_in_context")
        case .compacted:
            key = "context.compacted"
            color = DesignTokens.planTint
            dot = DesignTokens.planTint
            tip = L10n.t("context.tip.compacted")
        }
        currentContextState = state
        setChipTitle(L10n.t(key), color: color)
        contextChip.toolTip = tip
        pageDot.layer?.backgroundColor = dot.cgColor
        if !isWorkspaceMode {
            refreshContextCapTint(for: state)
        }
    }

    func showContextMenu(title: String, subtitle: String) {
        contextPopover?.performClose(nil)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = DesignTokens.uiFont(weight: .semibold)
        titleLabel.textColor = DesignTokens.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1

        let subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
        subtitleLabel.font = DesignTokens.secondaryFont()
        subtitleLabel.textColor = DesignTokens.textSecondary
        subtitleLabel.maximumNumberOfLines = 3

        var items: [NSView] = [titleLabel, subtitleLabel]

        // Page / Block IDs moved cleanly from the always-visible bottom bar
        // into this detail popover with one-click copy buttons.
        if footerPageID != nil || footerBlockID != nil {
            let idBox = ThemedView()
            idBox.fillColor = DesignTokens.surface
            idBox.strokeColor = DesignTokens.border
            idBox.strokeWidth = 0.5
            idBox.radius = 7
            idBox.translatesAutoresizingMaskIntoConstraints = false

            let idStack = NSStackView()
            idStack.orientation = .vertical
            idStack.alignment = .leading
            idStack.spacing = 4
            idStack.translatesAutoresizingMaskIntoConstraints = false

            if let pid = footerPageID {
                idStack.addArrangedSubview(makeIDCopyRow(
                    prefix: L10n.t("footer.page"),
                    value: pid,
                    action: #selector(copyPageIDTapped)))
            }
            if let bid = footerBlockID {
                idStack.addArrangedSubview(makeIDCopyRow(
                    prefix: L10n.t("footer.block"),
                    value: bid,
                    action: #selector(copyBlockIDTapped)))
            }
            idBox.addSubview(idStack)
            NSLayoutConstraint.activate([
                idStack.leadingAnchor.constraint(equalTo: idBox.leadingAnchor, constant: 8),
                idStack.trailingAnchor.constraint(equalTo: idBox.trailingAnchor, constant: -8),
                idStack.topAnchor.constraint(equalTo: idBox.topAnchor, constant: 6),
                idStack.bottomAnchor.constraint(equalTo: idBox.bottomAnchor, constant: -6),
                idBox.widthAnchor.constraint(equalToConstant: 268),
            ])
            items.append(idBox)
        }

        let reinject = NSButton(title: L10n.t("context.reinject"), target: self,
                                action: #selector(popoverReinjectTapped))
        let fresh = NSButton(title: L10n.t("context.new_session"), target: self,
                             action: #selector(popoverNewSessionTapped))
        for button in [reinject, fresh] {
            button.bezelStyle = .inline
            button.isBordered = false
            button.font = DesignTokens.secondaryFont(weight: .medium)
            button.contentTintColor = DesignTokens.accent
        }

        let row = NSStackView(views: [reinject, fresh])
        row.orientation = .horizontal
        row.spacing = 12
        row.alignment = .centerY
        items.append(row)

        let stack = NSStackView(views: items)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = ThemedView()
        container.fillColor = DesignTokens.background
        container.radius = 10
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 296),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
        ])

        let controller = NSViewController()
        controller.view = container
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.show(relativeTo: contextChip.bounds, of: contextChip, preferredEdge: .maxY)
        contextPopover = popover
    }

    private func makeIDCopyRow(prefix: String, value: String, action: Selector) -> NSView {
        let short = String(value.prefix(8)) + "…"
        let idText = [prefix, short].joined(separator: "  ")
        let label = NSTextField(labelWithString: idText)
        label.font = DesignTokens.monoFont()
        label.textColor = DesignTokens.textSecondary
        label.toolTip = value

        let copy = NSButton(title: L10n.t("transcript.copy"), target: self, action: action)
        copy.bezelStyle = .inline
        copy.isBordered = false
        copy.font = DesignTokens.captionFont(weight: .medium)
        copy.contentTintColor = DesignTokens.accent

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let row = NSStackView(views: [label, spacer, copy])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: 252).isActive = true
        return row
    }

    func setPage(title: String?, inContext: Bool) {
        setPageTitle(title)
        setContextState(inContext ? .inContext : .notInContext)
    }

    func setSelection(_ text: String?) {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            selectionLabel.stringValue = ""
            selectionRow.isHidden = true
            selectionHeight.constant = 0
        } else {
            selectionLabel.stringValue = trimmed.replacingOccurrences(of: "\n", with: " ")
            selectionRow.isHidden = false
            selectionHeight.constant = 56
        }
    }

    func showTrustBanner(_ visible: Bool) {
        trustBar.isHidden = !visible
        trustHeight.constant = visible ? 50 : 0
    }

    func showGuardBanner(_ visible: Bool) {
        guardBar.isHidden = !visible
        guardHeight.constant = visible ? 58 : 0
    }

    // MARK: - Collapse, Canvas & Hero transitions

    func setCollapsed(_ collapsed: Bool) {
        capsuleButton.isHidden = !collapsed
        header.isHidden = collapsed
        mainArea.isHidden = collapsed
        let showSidebar = !collapsed && shouldShowHistorySidebar
        historySidebar.isHidden = !showSidebar
        historyDividerHandle.isHidden = !showSidebar
        for handle in resizeHandles { handle.isHidden = collapsed || isCanvasMode }
        canvasLeftBorder.isHidden = collapsed || !isCanvasMode
        canvasTopBorder.isHidden = collapsed || !isCanvasMode
        if collapsed {
            window?.makeFirstResponder(nil)
        } else {
            updateHeroLayout()
        }
    }

    var hasOpenPopover: Bool {
        pagePicker?.isShown == true
            || quickActionPicker?.isShown == true
            || contextPopover?.isShown == true
            || historyPopover?.isShown == true
            || modelPickerPopover?.isShown == true
    }

    var canShowHistorySidebar: Bool {
        isCanvasMode && bounds.width >= 860
    }

    private var shouldShowHistorySidebar: Bool {
        canShowHistorySidebar && historySidebarPreferredOpen
    }

    private var isHeroCentered: Bool {
        isCanvasMode && !hasMessages && capsuleButton.isHidden
    }

    func setCanvasMode(_ active: Bool) {
        isCanvasMode = active
        header.allowsDrag = !active
        layer?.cornerRadius = active ? 0 : DesignTokens.cornerRadius
        canvasLeftBorder.isHidden = !active || !capsuleButton.isHidden
        canvasTopBorder.isHidden = !active || !capsuleButton.isHidden

        // Adapt minimal top bar for Canvas vs Sidebar.
        sidebarToggleButton.isHidden = !active
        historyButton.isHidden = active
        moreButton.isHidden = active
        closeButton.isHidden = active
        pinnedIndicatorButton.isHidden = active || !isPinnedState

        canvasButton.setSymbol(active ? "arrow.down.right.and.arrow.up.left"
                                      : "arrow.up.left.and.arrow.down.right")
        canvasButton.toolTip = L10n.t(active ? "header.canvas.exit" : "header.canvas.enter")
        modelPillMaxWidth.constant = active ? 250 : 185

        for handle in resizeHandles { handle.isHidden = active || !capsuleButton.isHidden }
        if active {
            NSLayoutConstraint.deactivate(narrowComposerConstraints)
            NSLayoutConstraint.activate(wideComposerConstraints)
        } else {
            NSLayoutConstraint.deactivate(wideComposerConstraints)
            NSLayoutConstraint.activate(narrowComposerConstraints)
        }
        updateHistorySidebarWidthForBounds()
        updateWideComposerWidthForBounds()
        updateHeroLayout()
        updateInputHeight()
        needsLayout = true
    }

    func toggleHistorySidebar() {
        historySidebarPreferredOpen.toggle()
        updateHistorySidebarWidthForBounds()
        updateWideComposerWidthForBounds()
    }

    private func updateHistorySidebarWidthForBounds() {
        let show = shouldShowHistorySidebar && capsuleButton.isHidden
        let total = bounds.width > 0 ? bounds.width : 1440
        let clamped = Self.clampedHistorySidebarWidth(preferredHistorySidebarWidth, totalWidth: total)
        let target: CGFloat = show ? clamped : 0
        if historySidebar.isHidden == show {
            historySidebar.isHidden = !show
        }
        if historyDividerHandle.isHidden == show {
            historyDividerHandle.isHidden = !show
        }
        if abs(historySidebarInnerWidth.constant - clamped) > 0.5 {
            historySidebarInnerWidth.constant = clamped
        }
        if abs(historySidebarWidth.constant - target) > 0.5 {
            historySidebarWidth.constant = target
        }
        // Hide top-left newButton when the sidebar already shows its own "+ New" row.
        newButton.isHidden = show
    }

    func setWorkspaceMode(_ active: Bool, recentPageTitle: String? = nil) {
        isWorkspaceMode = active
        if active {
            pageIcon.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            pageIcon.contentTintColor = DesignTokens.accent
            pageDot.layer?.backgroundColor = DesignTokens.accent.cgColor
            pageLabel.stringValue = L10n.t("context.workspace")
            pageLabel.textColor = DesignTokens.textPrimary
            setChipTitle(L10n.t("context.workspace_ondemand"), color: DesignTokens.accent)
            contextChip.toolTip = L10n.t("context.tip.workspace")
            composerShell.fillColor = DesignTokens.capActiveBackground
            inputPlaceholder.stringValue = L10n.t("input.workspace.placeholder")
            if let recent = recentPageTitle, !recent.isEmpty {
                attachRecentButton.title = L10n.t("context.attach_recent", recent)
                attachRecentButton.toolTip = L10n.t("context.attach_recent.tooltip", recent)
                attachRecentButton.isHidden = false
            } else {
                attachRecentButton.isHidden = true
            }
        } else {
            pageIcon.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
            pageIcon.contentTintColor = DesignTokens.textTertiary
            attachRecentButton.isHidden = true
            inputPlaceholder.stringValue = L10n.t("input.placeholder")
            refreshContextCapTint(for: currentContextState)
        }
        updateHeroLayout()
    }

    private func updateHeroLayout() {
        let hero = isHeroCentered
        heroHeader.isHidden = !hero
        heroSuggestions.isHidden = !hero
        transcriptView.isHidden = hero || !capsuleButton.isHidden

        if hero {
            composerBottomConstraint.isActive = false
            composerCenterYConstraint.isActive = true
        } else {
            composerCenterYConstraint.isActive = false
            composerBottomConstraint.isActive = true
        }

        let titleKey: String
        let subtitleKey: String
        if isWorkspaceMode && isCanvasMode {
            titleKey = "empty.workspace.canvas.title"
            subtitleKey = "empty.workspace.canvas.subtitle"
        } else if isWorkspaceMode {
            titleKey = "empty.workspace.title"
            subtitleKey = "empty.workspace.subtitle"
        } else if isCanvasMode {
            titleKey = "empty.canvas.title"
            subtitleKey = "empty.canvas.subtitle"
        } else {
            titleKey = "empty.title"
            subtitleKey = "empty.subtitle"
        }
        heroTitleLabel.stringValue = L10n.t(titleKey)
        heroSubtitleLabel.stringValue = L10n.t(subtitleKey)
        // Web empty state is only shown in Sidebar mode (Canvas uses native Hero).
        transcriptWeb.setEmptyState(title: L10n.t(titleKey),
                                    subtitle: L10n.t(subtitleKey),
                                    showLogo: false)
    }

    // MARK: - History sidebar & popover

    func updateHistorySidebar(_ records: [PanelSessionRecord], currentID: String?) {
        let previousTopID = sidebarRecords.first?.id
        let savedOrigin = historySidebarScroll.contentView.bounds.origin
        for view in historySidebarStack.arrangedSubviews {
            historySidebarStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        sidebarRecords = records
        if records.isEmpty {
            let empty = NSTextField(labelWithString: L10n.t("history.empty"))
            empty.font = DesignTokens.secondaryFont()
            empty.textColor = DesignTokens.textTertiary
            historySidebarStack.addArrangedSubview(empty)
            return
        }
        for record in records.prefix(40) {
            let isCurrent = record.id == currentID
            let pageName = (record.pageTitle ?? "").isEmpty ? L10n.t("context.workspace") : (record.pageTitle ?? "")
            let label: String
            if record.title != pageName, !record.title.isEmpty {
                label = record.title
            } else if let preview = record.preview, !preview.isEmpty {
                label = preview
            } else {
                label = pageName
            }
            let subtitleText = [pageName, relativeTime(record.updated)].joined(separator: " · ")
            let row = HistorySidebarRowView(title: label, subtitle: subtitleText, isCurrent: isCurrent)
            row.onSelect = { [weak self] in self?.onHistoryPick?(record.id) }
            row.onRemove = { [weak self] in self?.onHistoryRemove?(record.id) }
            historySidebarStack.addArrangedSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: historySidebarStack.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: historySidebarStack.trailingAnchor),
            ])
        }
        historySidebarScroll.documentView?.layoutSubtreeIfNeeded()
        // If a prompt bumped a session to the top, reveal the top; otherwise
        // preserve the user's scroll position when browsing older history.
        let bumpedToTop = records.first?.id != previousTopID && records.first?.id == currentID
        let targetOrigin = bumpedToTop ? .zero : savedOrigin
        historySidebarScroll.contentView.scroll(to: targetOrigin)
        historySidebarScroll.reflectScrolledClipView(historySidebarScroll.contentView)
    }

    func focusInput() {
        window?.makeFirstResponder(inputTextView)
    }

    func closeHistory() {
        guard historyPopover != nil else { return }
        historyPopover?.performClose(nil)
        historyPopover = nil
    }

    func closeContextPopover() {
        guard contextPopover != nil else { return }
        contextPopover?.performClose(nil)
        contextPopover = nil
    }

    func showHistory(_ records: [PanelSessionRecord], currentID: String?) {
        closeHistory()
        closeContextPopover()
        func pageLabel(_ record: PanelSessionRecord) -> String {
            let page = record.pageTitle ?? record.title
            return page.isEmpty ? L10n.t("history.untitled") : page
        }
        var order: [String] = []
        var grouped: [String: [PanelSessionRecord]] = [:]
        for record in records {
            let key = pageLabel(record)
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(record)
        }
        let groupedRecords = order.flatMap { grouped[$0] ?? [] }
        historyRecords = groupedRecords

        let titleLabel = NSTextField(labelWithString: L10n.t("history.title"))
        titleLabel.font = DesignTokens.uiFont(weight: .semibold)
        titleLabel.textColor = DesignTokens.textPrimary

        var rows: [NSView] = [titleLabel]
        var groupCount = 0
        if groupedRecords.isEmpty {
            let empty = NSTextField(labelWithString: L10n.t("history.empty"))
            empty.font = DesignTokens.secondaryFont()
            empty.textColor = DesignTokens.textTertiary
            rows.append(empty)
        } else {
            var lastGroupTitle: String?
            for record in groupedRecords {
                let pageName = pageLabel(record)
                if pageName != lastGroupTitle {
                    let header = NSTextField(labelWithString: pageName)
                    header.font = DesignTokens.captionFont(weight: .medium)
                    header.textColor = DesignTokens.textTertiary
                    header.lineBreakMode = .byTruncatingTail
                    header.translatesAutoresizingMaskIntoConstraints = false
                    header.widthAnchor.constraint(equalToConstant: 276).isActive = true
                    header.heightAnchor.constraint(equalToConstant: 24).isActive = true
                    rows.append(header)
                    lastGroupTitle = pageName
                    groupCount += 1
                }
                let isCurrent = record.id == currentID
                let label: String
                if record.title != pageName, !record.title.isEmpty {
                    label = record.title
                } else if let preview = record.preview, !preview.isEmpty {
                    label = preview
                } else {
                    label = L10n.t("history.untitled")
                }
                let model = record.modelProvider.flatMap { provider in
                    record.modelID.flatMap { id in modelsByKey["\(provider)/\(id)"]?.name }
                }
                let metaText = [record.agent, model, relativeTime(record.updated)]
                    .compactMap { $0 }.joined(separator: " · ")
                let row = HistorySidebarRowView(title: label, subtitle: metaText,
                                                isCurrent: isCurrent, width: 276)
                row.onSelect = { [weak self] in
                    self?.closeHistory()
                    self?.onHistoryPick?(record.id)
                }
                row.onRemove = { [weak self] in
                    self?.closeHistory()
                    self?.onHistoryRemove?(record.id)
                }
                rows.append(row)
            }
        }

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setHuggingPriority(.defaultHigh, for: .vertical)

        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -10),
        ])

        let scroll = historySidebarScroll
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = groupedRecords.count > 8
        scroll.autohidesScrollers = true
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            scroll.widthAnchor.constraint(equalToConstant: 304),
            scroll.heightAnchor.constraint(equalToConstant:
                min(CGFloat(groupedRecords.count) * 48 + CGFloat(groupCount) * 26 + 56, 460)),
        ])

        let container = ThemedView()
        container.fillColor = DesignTokens.background
        container.radius = 12
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        let controller = NSViewController()
        controller.view = container
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.show(relativeTo: historyButton.bounds, of: historyButton, preferredEdge: .maxY)
        historyPopover = popover
    }

    // MARK: - Transcript & streaming API

    func replayMessages(_ messages: [ChatMessage]) {
        hasMessages = !messages.isEmpty
        updateHeroLayout()
        transcriptWeb.replay(messages)
    }

    func discardAssistantMessage() {
        transcriptWeb.discardAssistant()
    }

    func setInputTextForSelfCheck(_ text: String) {
        inputTextView.string = text
        previousInputText = text
        updateInputAppearance()
    }

    var inputHeightForSelfCheck: CGFloat { inputTextHeight.constant }

    var isInputFocused: Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder === inputTextView
    }

    var composerGeometry: (boxWidth: CGFloat, boxHeight: CGFloat, docWidth: CGFloat, docHeight: CGFloat, used: CGFloat) {
        let used = inputTextView.textContainer.flatMap {
            inputTextView.layoutManager?.usedRect(for: $0).height
        } ?? 0
        return (inputScroll.contentSize.width, inputScroll.frame.height,
                inputTextView.frame.width, inputTextView.frame.height, used)
    }

    var hasMarkedText: Bool { inputTextView.hasMarkedText() }

    func appendSystemLine(_ text: String) {
        hasMessages = true
        updateHeroLayout()
        transcriptWeb.notice(text)
    }

    func appendNotice(_ key: String) {
        appendSystemLine(L10n.t(key))
    }

    func appendUserMessage(_ text: String) {
        hasMessages = true
        updateHeroLayout()
        transcriptWeb.appendUser(text)
    }

    func clearTranscript() {
        hasMessages = false
        updateHeroLayout()
        transcriptWeb.clear()
        transcriptWeb.setUsage("")
    }

    func beginAssistantMessage() {
        hasMessages = true
        updateHeroLayout()
        transcriptWeb.beginAssistant()
    }

    func beginReasoning() { transcriptWeb.beginReasoning() }
    func appendReasoning(_ delta: String) { transcriptWeb.appendReasoning(delta) }
    func endReasoning() { transcriptWeb.endReasoning() }

    func appendToolCard(_ name: String, status: String, ms: Int) {
        transcriptWeb.appendToolCard(name, status: status, ms: ms)
    }

    func appendAssistantDelta(_ delta: String) {
        if capsuleActivity == .thinking {
            capsuleActivity = .streaming
            updateCapsuleTitle()
        }
        transcriptWeb.appendDelta(delta)
    }

    func renderAssistantMessage(_ markdown: String, final: Bool) {
        transcriptWeb.renderAssistant(markdown, final: final)
    }

    func appendAssistantNotice(_ text: String, error: Bool = false, retry: Bool = false) {
        hasMessages = true
        updateHeroLayout()
        transcriptWeb.notice(text, error: error, retry: retry)
    }

    func setUsage(_ text: String) { transcriptWeb.setUsage(text) }

    func setStreaming(_ streaming: Bool) {
        self.streaming = streaming
        capsuleActivity = streaming ? .thinking : .idle
        updateCapsuleTitle()
        sendButton.toolTip = L10n.t(streaming ? "input.stop.tooltip" : "input.send.tooltip")
        sendButton.setAccessibilityIdentifier(streaming ? "sidecar.stop" : "sidecar.send")
        inputTextView.isEditable = !streaming
        if !streaming {
            window?.makeFirstResponder(inputTextView)
        }
        updateInputAppearance()
    }

    var isStreaming: Bool { streaming }
    var isTranscriptReady: Bool { transcriptWeb.isReady }

    func demoSnapshot(_ completion: @escaping (NSImage?) -> Void) {
        transcriptWeb.snapshot { [weak self] webImage in
            guard let self else { return completion(nil) }
            var overlay: NSImageView?
            if let webImage, !self.transcriptView.isHidden {
                let imageView = NSImageView(image: webImage)
                imageView.imageScaling = .scaleAxesIndependently
                imageView.frame = self.convert(self.transcriptWeb.bounds, from: self.transcriptWeb)
                self.addSubview(imageView)
                overlay = imageView
            }
            self.layoutSubtreeIfNeeded()
            guard let rep = self.bitmapImageRepForCachingDisplay(in: self.bounds) else {
                overlay?.removeFromSuperview()
                return completion(nil)
            }
            self.cacheDisplay(in: self.bounds, to: rep)
            overlay?.removeFromSuperview()

            let image = NSImage(size: self.bounds.size)
            if let rounded = Self.roundedBitmap(rep, size: self.bounds.size) {
                image.addRepresentation(rounded)
            } else {
                image.addRepresentation(rep)
            }
            completion(image)
        }
    }

    private static func roundedBitmap(_ source: NSBitmapImageRep,
                                      size: NSSize) -> NSBitmapImageRep? {
        guard let output = NSBitmapImageRep(bitmapDataPlanes: nil,
                                            pixelsWide: source.pixelsWide,
                                            pixelsHigh: source.pixelsHigh,
                                            bitsPerSample: 8,
                                            samplesPerPixel: 4,
                                            hasAlpha: true,
                                            isPlanar: false,
                                            colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0,
                                            bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: output) else { return nil }
        let scale = size.width > 0 ? CGFloat(source.pixelsWide) / size.width : 1
        let rect = NSRect(x: 0, y: 0,
                          width: CGFloat(source.pixelsWide),
                          height: CGFloat(source.pixelsHigh))
        let radius = DesignTokens.cornerRadius * scale

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
        source.draw(in: rect)
        NSColor.black.withAlphaComponent(0.10).setStroke()
        let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                                  xRadius: radius, yRadius: radius)
        border.lineWidth = 1
        border.stroke()
        NSGraphicsContext.restoreGraphicsState()
        return output
    }

    var composerWidthForSelfCheck: CGFloat { composerDock.frame.width }
    var historySidebarWidthForSelfCheck: CGFloat { historySidebar.frame.width }

    func setHistorySidebarWidthForSelfCheck(_ width: CGFloat) {
        preferredHistorySidebarWidth = min(max(round(width), Self.minHistorySidebarWidth),
                                           Self.maxHistorySidebarWidth)
        updateHistorySidebarWidthForBounds()
        updateWideComposerWidthForBounds()
    }

    func layoutReport() -> (subviews: Int, ambiguous: [String]) {
        var stack: [NSView] = [self]
        var count = 0
        var ambiguous: [String] = []
        while let view = stack.popLast() {
            count += 1
            let typeName = String(describing: type(of: view))
            if !typeName.hasPrefix("_"), !typeName.hasPrefix("WK"), view.hasAmbiguousLayout {
                let identifier = view.accessibilityIdentifier()
                ambiguous.append("\(typeName)[\(identifier.isEmpty ? "-" : identifier)]")
            }
            stack.append(contentsOf: view.subviews)
        }
        return (count, ambiguous)
    }

    func setFooter(pageID: String?, blockID: String?) {
        footerPageID = pageID
        footerBlockID = blockID
    }

    func setFooterPageID(_ pageID: String?) {
        footerPageID = pageID
    }

    private func relativeTime(_ updated: Double) -> String {
        let seconds = max(0, Date().timeIntervalSince1970 - updated)
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))h ago" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter.string(from: Date(timeIntervalSince1970: updated))
    }

    private func updateCapsuleTitle() {
        let base = pageTitleText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (base?.isEmpty == false ? base! : L10n.t("capsule.title"))
        let suffix: String
        switch capsuleActivity {
        case .idle: suffix = ""
        case .thinking: suffix = " · " + L10n.t("capsule.thinking")
        case .streaming: suffix = " · " + L10n.t("capsule.streaming")
        }
        capsuleButton.title = title + suffix
        capsuleButton.toolTip = suffix.isEmpty ? title : title + suffix
    }

    func setResizeLimits(minWidth: CGFloat, maxWidth: CGFloat, minHeight: CGFloat) {
        for handle in resizeHandles {
            handle.minWidth = minWidth
            handle.maxWidth = maxWidth
            handle.minHeight = minHeight
        }
    }

    var onResize: ((CGFloat) -> Void)? {
        get { resizeHandles.first { $0.edge.resizesWidth }?.onResize }
        set {
            for handle in resizeHandles where handle.edge.resizesWidth {
                handle.onResize = newValue
            }
        }
    }

    var onResizeHeight: ((CGFloat) -> Void)? {
        get { resizeHandles.first { !$0.edge.resizesWidth }?.onResizeHeight }
        set {
            for handle in resizeHandles where !handle.edge.resizesWidth {
                handle.onResizeHeight = newValue
            }
        }
    }

    var onResizeBegan: (() -> Void)? {
        didSet { for handle in resizeHandles { handle.onResizeBegan = onResizeBegan } }
    }

    var onResizeEnded: (() -> Void)? {
        didSet { for handle in resizeHandles { handle.onResizeEnded = onResizeEnded } }
    }

    // MARK: - Actions

    @objc private func pinTapped() { onTogglePin?() }
    @objc private func canvasTapped() { onToggleCanvas?() }
    @objc private func newTapped() { onNewChat?() }
    @objc private func attachButtonTapped() { onMention?() }
    @objc private func collapseTapped() { onCollapse?() }
    @objc private func closeTapped() { onClose?() }
    @objc private func expandTapped() { onExpand?() }
    @objc private func historyTapped() { onHistory?() }
    @objc private func openSettingsTapped() { onOpenSettings?() }

    @objc private func moreTapped() {
        let menu = NSMenu()

        let pin = NSMenuItem(
            title: L10n.t(isPinnedState ? "header.pin.on" : "header.pin.off"),
            action: #selector(pinTapped), keyEquivalent: "")
        pin.target = self
        pin.state = isPinnedState ? .on : .off
        menu.addItem(pin)

        let collapse = NSMenuItem(
            title: L10n.t("header.collapse.tooltip"),
            action: #selector(collapseTapped), keyEquivalent: "")
        collapse.target = self
        menu.addItem(collapse)

        if onOpenSettings != nil {
            menu.addItem(.separator())
            let settings = NSMenuItem(
                title: L10n.t("status.settings"),
                action: #selector(openSettingsTapped), keyEquivalent: "")
            settings.target = self
            menu.addItem(settings)
        }

        let origin = NSPoint(x: 0, y: moreButton.bounds.maxY + 4)
        menu.popUp(positioning: nil, at: origin, in: moreButton)
    }

    @objc private func selectionQuickActionTapped(_ sender: NSButton) {
        guard selectionActionButtons.indices.contains(sender.tag) else { return }
        onQuickAction?(selectionActionButtons[sender.tag].action)
    }

    @objc private func contextChipTapped() { onContextClick?() }

    @objc private func popoverReinjectTapped() {
        contextPopover?.performClose(nil)
        onReinject?()
    }

    @objc private func popoverNewSessionTapped() {
        contextPopover?.performClose(nil)
        onStartNewSession?()
    }

    @objc private func copyPageIDTapped() {
        guard let pid = footerPageID else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pid, forType: .string)
    }

    @objc private func copyBlockIDTapped() {
        guard let bid = footerBlockID else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(bid, forType: .string)
    }

    @objc private func clearSelectionTapped() { onClearSelection?() }
    @objc private func openAccessibilityTapped() { onOpenAccessibility?() }
    @objc private func repairGuardTapped() { onRepairGuard?() }
    @objc private func permissionAllowTapped() { replyPermission("once") }
    @objc private func permissionAlwaysTapped() {
        replyPermission(permissionIsNotionWrite ? "session" : "always")
    }
    @objc private func permissionDenyTapped() { replyPermission("reject") }

    private func replyPermission(_ decision: String) {
        hidePermission()
        onPermissionReply?(decision)
    }

    @objc private func sendTapped() {
        if streaming {
            onStop?()
            return
        }
        let text = inputTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        inputTextView.string = ""
        previousInputText = ""
        updateInputAppearance()
        onSend?(text)
    }
}

private extension ResizeHandleView.Edge {
    var resizesWidth: Bool { self == .left || self == .right }
}
