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

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.shift) || flags.contains(.option) {
                insertNewline(nil)
                return
            }
            onSend?()
            return
        }
        super.keyDown(with: event)
    }
}

/// A removable page reference in the composer.
final class AttachmentChip: NSView {
    let id: String
    var onRemove: ((String) -> Void)?

    init(id: String, title: String) {
        self.id = id
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = DesignTokens.surface.cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = DesignTokens.border.cgColor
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
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 170),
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
/// is inset past the side strips so a corner always resizes the width, which is
/// the one people reach for next to the Notion window.
final class ResizeHandleView: NSView {
    enum Edge {
        case left, right, top, bottom

        var resizesWidth: Bool { self == .left || self == .right }
    }

    let edge: Edge
    var minWidth: CGFloat = 360
    var maxWidth: CGFloat = 720
    var minHeight: CGFloat = 400
    var maxHeight: CGFloat = .greatestFiniteMagnitude
    var onResize: ((CGFloat) -> Void)?
    var onResizeHeight: ((CGFloat) -> Void)?
    /// Fired once on mouse-down and once on mouse-up, so follow placement can
    /// stand aside for the whole gesture instead of guessing from the button
    /// state (which can read 0 between events).
    var onResizeBegan: (() -> Void)?
    var onResizeEnded: (() -> Void)?

    private var startMouse: NSPoint = .zero
    private var startFrame: NSRect = .zero

    init(edge: Edge) {
        self.edge = edge
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: edge.resizesWidth ? .resizeLeftRight : .resizeUpDown)
    }

    /// Resizing should work on the first click even when the panel is not the
    /// key window (Notion may still hold focus).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startFrame = window?.frame ?? .zero
        onResizeBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, startFrame.width > 0 else { return }
        // Never taller than the screen the panel is on. The window itself does
        // not refuse an off-screen height, but placement would clamp it on the
        // next tick, which reads as the panel shrinking after the drop.
        let screenMax = (window.screen?.visibleFrame.height ?? 2000) - 24
        let frame = Self.resizedFrame(start: startFrame,
                                      mouseDX: NSEvent.mouseLocation.x - startMouse.x,
                                      mouseDY: NSEvent.mouseLocation.y - startMouse.y,
                                      minWidth: minWidth, maxWidth: maxWidth,
                                      minHeight: minHeight,
                                      maxHeight: min(maxHeight, max(minHeight, screenMax)),
                                      edge: edge,
                                      screenBounds: window.screen?.visibleFrame)
        if edge.resizesWidth { onResize?(frame.width) } else { onResizeHeight?(frame.height) }
        window.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) {
        onResizeEnded?()
    }

    /// Pure geometry, also exercised by `--self-check`. AppKit y grows upward:
    /// dragging the top edge up or the bottom edge down makes the panel taller.
    /// The moving edge stops at `screenBounds` instead of running off-screen
    /// and being snapped back by placement on release.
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
    var onNewChat: (() -> Void)?
    var onCollapse: (() -> Void)?
    var onClose: (() -> Void)?
    var onExpand: (() -> Void)?
    var onHistory: (() -> Void)?
    var onHistoryPick: ((String) -> Void)?
    var onHistoryRemove: ((String) -> Void)?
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

    // Header
    private let agentMenu = FlatMenuButton(identifier: "sidecar.agent")
    private let modelMenu = FlatMenuButton(identifier: "sidecar.model")
    private var modelsByKey: [String: ModelInfo] = [:]
    private var defaultModelTitle = ""
    private(set) var selectedModel: ModelRef?
    private let pinButton = NSButton()
    private let historyButton = NSButton()
    private let newButton = NSButton()
    private let canvasButton = NSButton()
    private let collapseButton = NSButton()
    private let closeButton = NSButton()

    // Context
    private let pageDot = NSView()
    private let pageIcon = NSImageView()
    private let pageLabel = NSTextField(labelWithString: "")
    private let attachRecentButton = NSButton()
    private let contextChip = NSButton()
    private var isWorkspaceMode = false
    private let selectionRow = NSView()
    private let selectionLabel = NSTextField(labelWithString: "")
    private let clearSelectionButton = NSButton()
    private let selectionActionsStack = NSStackView()
    private var selectionActionButtons: [(action: QuickAction, button: NSButton)] = []

    // Transcript (local web view: markdown + highlight.js + KaTeX)
    private let transcriptWeb = TranscriptWebView()
    private var streaming = false

    // Input
    private let toolBar = NSView()
    private let toolLabel = NSTextField(labelWithString: "")
    private let toolSpinner = NSProgressIndicator()
    private var toolHeight: NSLayoutConstraint!
    private let attachmentBar = NSView()
    private let attachmentStack = NSStackView()
    private let attachmentTokens = NSTextField(labelWithString: "")
    private var attachmentHeight: NSLayoutConstraint!
    private var pagePicker: NSPopover?
    private var quickActionPicker: NSPopover?
    private var previousInputText = ""
    var onMention: (() -> Void)?
    var onSlashCommand: (() -> Void)?
    var onAttachmentRemove: ((String) -> Void)?

    private let permissionBar = NSView()
    private let permissionTitle = NSTextField(labelWithString: "")
    private let permissionTool = NSTextField(labelWithString: "")
    private let permissionPreviewLabel = NSTextField(wrappingLabelWithString: "")
    private let permissionPreviewBox = NSView()
    private let permissionAllowButton = NSButton()
    private let permissionAlwaysButton = NSButton()
    private let permissionDenyButton = NSButton()
    private var permissionIsNotionWrite = false
    private var permissionHeight: NSLayoutConstraint!
    private let inputTextView = GrowingTextView()
    private let inputScroll = NSScrollView()
    private let inputPlaceholder = NSTextField(labelWithString: L10n.t("input.placeholder"))
    private var inputTextHeight: NSLayoutConstraint!
    private let sendButton = NSButton()

    // Footer
    private let footerButton = NSButton()
    private var footerPageID: String?
    private var footerBlockID: String?

    // Trust banner
    private let trustBar = NSView()
    private let trustLabel = NSTextField(labelWithString: "")
    private let trustButton = NSButton()

    // Workspace guard banner (shown when the guard file drifted)
    private let guardBar = NSView()
    private let guardLabel = NSTextField(labelWithString: "")
    private let guardButton = NSButton()
    private var guardHeight: NSLayoutConstraint!
    private let mcpServer: String

    // Capsule
    private let capsuleButton = NSButton()
    private var pageTitleText: String?
    private enum CapsuleActivity { case idle, thinking, streaming }
    private var capsuleActivity: CapsuleActivity = .idle

    private let resizeHandles = [ResizeHandleView(edge: .left),
                                 ResizeHandleView(edge: .right),
                                 ResizeHandleView(edge: .top),
                                 ResizeHandleView(edge: .bottom)]
    private var contextHeight: NSLayoutConstraint!
    private var selectionHeight: NSLayoutConstraint!
    private var trustHeight: NSLayoutConstraint!
    private var expandedViews: [NSView] = []

    private var header: NSView!
    private var headerLine: NSView!
    private var contextBar: NSView!
    private var transcriptView: NSView!
    private var transcriptSeparator: NSView!
    private var inputBar: NSView!
    private var narrowInputConstraints: [NSLayoutConstraint] = []
    private var wideInputConstraints: [NSLayoutConstraint] = []

    // Canvas mode chrome: subtle flush borders + collapsible left history sidebar.
    private(set) var isCanvasMode = false
    private var historySidebarPreferredOpen = true
    private let canvasLeftBorder = NSView()
    private let canvasTopBorder = NSView()
    private let historySidebar = NSView()
    private let historySidebarStack = NSStackView()
    private var historySidebarWidth: NSLayoutConstraint!
    private var sidebarRecords: [PanelSessionRecord] = []

    init(config: SidecarConfig) {
        mcpServer = config.mcpServer
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = DesignTokens.cornerRadius
        layer?.masksToBounds = true
        layer?.backgroundColor = DesignTokens.background.cgColor

        buildHeader()
        buildHistorySidebar()
        buildContextBar()
        buildTranscript()
        buildInput()
        buildAttachmentBar()
        buildToolBar()
        buildPermissionBar()
        buildFooter()
        buildTrustBar()
        buildGuardBar()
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
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: - Construction helpers

    private func configureIconButton(_ button: NSButton, symbol: String,
                                     tooltip: String, identifier: String,
                                     action: Selector) {
        button.bezelStyle = .inline
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.imagePosition = .imageOnly
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.setAccessibilityIdentifier(identifier)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 22),
            button.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    // MARK: - Header

    private func buildHeader() {
        configureIconButton(pinButton, symbol: "pin",
                            tooltip: L10n.t("header.pin.off"),
                            identifier: "sidecar.pin", action: #selector(pinTapped))
        configureIconButton(historyButton, symbol: "clock.arrow.circlepath",
                            tooltip: L10n.t("header.history.tooltip"),
                            identifier: "sidecar.history", action: #selector(historyTapped))
        configureIconButton(canvasButton, symbol: "arrow.up.left.and.arrow.down.right",
                            tooltip: L10n.t("header.canvas.enter"),
                            identifier: "sidecar.canvas", action: #selector(canvasTapped))
        configureIconButton(collapseButton, symbol: "minus",
                            tooltip: L10n.t("header.collapse.tooltip"),
                            identifier: "sidecar.collapse", action: #selector(collapseTapped))
        configureIconButton(closeButton, symbol: "xmark",
                            tooltip: L10n.t("header.close.tooltip"),
                            identifier: "sidecar.close", action: #selector(closeTapped))

        agentMenu.setItems(["plan", "build"])
        agentMenu.customToolTip = L10n.t("header.agent.plan_tooltip")
        agentMenu.translatesAutoresizingMaskIntoConstraints = false
        agentMenu.widthAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        agentMenu.onSelect = { [weak self] _ in
            guard let self else { return }
            let agent = self.selectedAgent
            self.updateAgentAppearance(agent)
            self.onAgentChange?(agent)
        }

        modelMenu.setItems([L10n.t("model.default")])
        modelMenu.toolTip = L10n.t("header.model.tooltip")
        modelMenu.usesSearchPicker = true
        modelMenu.onPickKey = { [weak self] key in
            guard let self else { return }
            let chosen = key.isEmpty ? nil : self.modelsByKey[key]?.ref
            self.selectedModel = chosen
            self.onModelChange?(chosen)
        }
        modelMenu.translatesAutoresizingMaskIntoConstraints = false

        newButton.title = L10n.t("header.new")
        newButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        newButton.imagePosition = .imageLeading
        newButton.bezelStyle = .inline
        newButton.isBordered = false
        newButton.font = DesignTokens.uiFont()
        newButton.contentTintColor = .secondaryLabelColor
        newButton.toolTip = L10n.t("header.new.tooltip")
        newButton.target = self
        newButton.action = #selector(newTapped)
        newButton.setAccessibilityIdentifier("sidecar.new")
        newButton.translatesAutoresizingMaskIntoConstraints = false

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let stack = NSStackView(views: [agentMenu, modelMenu, spacer,
                                        pinButton, historyButton, newButton,
                                        canvasButton, collapseButton, closeButton])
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
            stack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 44),
        ])
        addSubview(headerView)

        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = DesignTokens.border.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)

        expandedViews.append(contentsOf: [headerView, line])
        header = headerView
        headerLine = line
    }

    // MARK: - Context bar

    private func buildContextBar() {
        pageDot.wantsLayer = true
        pageDot.layer?.cornerRadius = 4
        pageDot.layer?.backgroundColor = NSColor.tertiaryLabelColor.cgColor
        pageDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pageDot.widthAnchor.constraint(equalToConstant: 8),
            pageDot.heightAnchor.constraint(equalToConstant: 8),
        ])

        pageIcon.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        pageIcon.contentTintColor = .tertiaryLabelColor
        pageIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pageIcon.widthAnchor.constraint(equalToConstant: 12),
            pageIcon.heightAnchor.constraint(equalToConstant: 12),
        ])

        pageLabel.stringValue = L10n.t("context.no_page")
        pageLabel.font = DesignTokens.uiFont()
        pageLabel.textColor = .tertiaryLabelColor
        pageLabel.lineBreakMode = .byTruncatingTail
        pageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pageLabel.translatesAutoresizingMaskIntoConstraints = false

        attachRecentButton.bezelStyle = .inline
        attachRecentButton.isBordered = false
        attachRecentButton.font = DesignTokens.captionFont(weight: .medium)
        attachRecentButton.contentTintColor = DesignTokens.accent
        attachRecentButton.wantsLayer = true
        attachRecentButton.layer?.backgroundColor = DesignTokens.surface.cgColor
        attachRecentButton.layer?.cornerRadius = 5
        attachRecentButton.layer?.borderWidth = 0.5
        attachRecentButton.layer?.borderColor = DesignTokens.border.cgColor
        attachRecentButton.lineBreakMode = .byTruncatingTail
        attachRecentButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        attachRecentButton.target = self
        attachRecentButton.action = #selector(attachRecentTapped)
        attachRecentButton.isHidden = true
        attachRecentButton.translatesAutoresizingMaskIntoConstraints = false
        attachRecentButton.heightAnchor.constraint(equalToConstant: 23).isActive = true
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

        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        [pageDot, pageIcon, titleGroup, contextChip].forEach(bar.addSubview)
        NSLayoutConstraint.activate([
            bar.heightAnchor.constraint(equalToConstant: 34),
            pageDot.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            pageDot.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            pageIcon.leadingAnchor.constraint(equalTo: pageDot.trailingAnchor, constant: 6),
            pageIcon.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            titleGroup.leadingAnchor.constraint(equalTo: pageIcon.trailingAnchor, constant: 5),
            titleGroup.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            contextChip.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            contextChip.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            titleGroup.trailingAnchor.constraint(lessThanOrEqualTo: contextChip.leadingAnchor, constant: -8),
        ])
        addSubview(bar)
        expandedViews.append(bar)
        contextBar = bar
        contextHeight = bar.heightAnchor.constraint(equalToConstant: 34)
        contextHeight.isActive = true

        // Selection row
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)
        icon.contentTintColor = .tertiaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        selectionLabel.font = DesignTokens.uiFont()
        selectionLabel.textColor = .secondaryLabelColor
        selectionLabel.lineBreakMode = .byTruncatingTail
        selectionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        selectionLabel.translatesAutoresizingMaskIntoConstraints = false

        clearSelectionButton.bezelStyle = .inline
        clearSelectionButton.isBordered = false
        clearSelectionButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        clearSelectionButton.imagePosition = .imageOnly
        clearSelectionButton.contentTintColor = .tertiaryLabelColor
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
            pill.contentTintColor = action.buildOnly ? .systemOrange : DesignTokens.accent
            pill.wantsLayer = true
            pill.layer?.backgroundColor = DesignTokens.surface.cgColor
            pill.layer?.cornerRadius = 5
            pill.layer?.borderWidth = 0.5
            pill.layer?.borderColor = DesignTokens.border.cgColor
            pill.toolTip = action.subtitle
            pill.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            pill.translatesAutoresizingMaskIntoConstraints = false
            pill.heightAnchor.constraint(equalToConstant: 23).isActive = true
            selectionActionsStack.addArrangedSubview(pill)
            selectionActionButtons.append((action, pill))
        }

        [icon, selectionLabel, clearSelectionButton, selectionActionsStack].forEach(selectionRow.addSubview)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 11),
            icon.heightAnchor.constraint(equalToConstant: 11),
            icon.leadingAnchor.constraint(equalTo: selectionRow.leadingAnchor, constant: 12),
            icon.topAnchor.constraint(equalTo: selectionRow.topAnchor, constant: 7),
            selectionLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            selectionLabel.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            selectionLabel.trailingAnchor.constraint(lessThanOrEqualTo: clearSelectionButton.leadingAnchor, constant: -4),
            clearSelectionButton.trailingAnchor.constraint(equalTo: selectionRow.trailingAnchor, constant: -10),
            clearSelectionButton.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            clearSelectionButton.widthAnchor.constraint(equalToConstant: 16),
            clearSelectionButton.heightAnchor.constraint(equalToConstant: 16),
            selectionActionsStack.leadingAnchor.constraint(equalTo: selectionRow.leadingAnchor, constant: 12),
            selectionActionsStack.trailingAnchor.constraint(lessThanOrEqualTo: selectionRow.trailingAnchor, constant: -10),
            selectionActionsStack.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 5),
        ])
        selectionRow.translatesAutoresizingMaskIntoConstraints = false
        selectionRow.setAccessibilityIdentifier("sidecar.selection")
        addSubview(selectionRow)
        selectionHeight = selectionRow.heightAnchor.constraint(equalToConstant: 0)
        selectionHeight.isActive = true
        selectionRow.isHidden = true
    }

    // MARK: - Transcript

    private func buildTranscript() {
        transcriptWeb.translatesAutoresizingMaskIntoConstraints = false
        transcriptWeb.configure(emptyTitle: L10n.t("empty.title"),
                                emptySubtitle: L10n.t("empty.subtitle"),
                                copy: L10n.t("transcript.copy"),
                                copied: L10n.t("transcript.copied"),
                                thinking: L10n.t("transcript.thinking"))
        transcriptWeb.onOpenURL = { url in
            NSWorkspace.shared.open(url)
        }
        transcriptWeb.onCopy = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        transcriptWeb.onRetry = { [weak self] in self?.onRetry?() }

        let transcript = NSView()
        transcript.translatesAutoresizingMaskIntoConstraints = false
        transcript.addSubview(transcriptWeb)
        NSLayoutConstraint.activate([
            transcriptWeb.leadingAnchor.constraint(equalTo: transcript.leadingAnchor),
            transcriptWeb.trailingAnchor.constraint(equalTo: transcript.trailingAnchor),
            transcriptWeb.topAnchor.constraint(equalTo: transcript.topAnchor),
            transcriptWeb.bottomAnchor.constraint(equalTo: transcript.bottomAnchor),
        ])
        addSubview(transcript)
        expandedViews.append(transcript)
        transcriptView = transcript

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = DesignTokens.border.cgColor
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)
        expandedViews.append(separator)
        NSLayoutConstraint.activate([
            separator.heightAnchor.constraint(equalToConstant: 1),
        ])
        transcriptSeparator = separator
    }

    // MARK: - Input

    private func buildInput() {
        let fieldContainer = NSView()
        fieldContainer.wantsLayer = true
        fieldContainer.layer?.cornerRadius = 8
        fieldContainer.layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.55).cgColor
        fieldContainer.layer?.borderWidth = 0.5
        fieldContainer.layer?.borderColor = DesignTokens.border.cgColor
        fieldContainer.translatesAutoresizingMaskIntoConstraints = false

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
        inputTextView.setAccessibilityIdentifier("sidecar.input")

        inputScroll.drawsBackground = false
        inputScroll.hasHorizontalScroller = false
        inputScroll.autohidesScrollers = true
        // Overlay scrollers do not steal width from the clip view, so showing
        // the vertical scroller cannot rewrap the text or clip its right edge.
        inputScroll.scrollerStyle = .overlay
        inputTextView.frame = NSRect(x: 0, y: 0, width: 0, height: 20)
        inputScroll.documentView = inputTextView
        inputScroll.translatesAutoresizingMaskIntoConstraints = false

        inputPlaceholder.font = DesignTokens.bodyFont()
        inputPlaceholder.textColor = DesignTokens.textTertiary
        inputPlaceholder.lineBreakMode = .byTruncatingTail
        inputPlaceholder.isEnabled = false
        inputPlaceholder.translatesAutoresizingMaskIntoConstraints = false

        sendButton.bezelStyle = .inline
        sendButton.isBordered = false
        sendButton.image = NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: nil)
        sendButton.imagePosition = .imageOnly
        sendButton.contentTintColor = .controlAccentColor
        sendButton.toolTip = L10n.t("input.send.tooltip")
        sendButton.target = self
        sendButton.action = #selector(sendTapped)
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.setAccessibilityIdentifier("sidecar.send")

        [inputPlaceholder, inputScroll, sendButton].forEach(fieldContainer.addSubview)
        NSLayoutConstraint.activate([
            inputScroll.leadingAnchor.constraint(equalTo: fieldContainer.leadingAnchor, constant: 9),
            inputScroll.topAnchor.constraint(equalTo: fieldContainer.topAnchor, constant: 7),
            inputScroll.bottomAnchor.constraint(equalTo: fieldContainer.bottomAnchor, constant: -7),
            inputScroll.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -6),
            inputPlaceholder.leadingAnchor.constraint(equalTo: inputScroll.leadingAnchor),
            inputPlaceholder.topAnchor.constraint(equalTo: inputScroll.topAnchor, constant: 1),
            inputPlaceholder.trailingAnchor.constraint(lessThanOrEqualTo: inputScroll.trailingAnchor),
            sendButton.trailingAnchor.constraint(equalTo: fieldContainer.trailingAnchor, constant: -6),
            sendButton.bottomAnchor.constraint(equalTo: fieldContainer.bottomAnchor, constant: -7),
            sendButton.widthAnchor.constraint(equalToConstant: 20),
            sendButton.heightAnchor.constraint(equalToConstant: 20),
        ])
        inputTextHeight = inputScroll.heightAnchor.constraint(equalToConstant: 20)
        inputTextHeight.isActive = true

        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(fieldContainer)
        NSLayoutConstraint.activate([
            fieldContainer.topAnchor.constraint(equalTo: bar.topAnchor, constant: 8),
            fieldContainer.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -8),
        ])
        narrowInputConstraints = [
            fieldContainer.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            fieldContainer.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
        ]
        let fillWidth = fieldContainer.widthAnchor.constraint(equalTo: bar.widthAnchor, constant: -64)
        // Must stay below windowSizeStayPut (500) so the composer stretches
        // toward 780pt without shrinking the window's root view to 780 + 64.
        fillWidth.priority = .init(250)
        wideInputConstraints = [
            fieldContainer.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            fieldContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 780),
            fillWidth,
            fieldContainer.leadingAnchor.constraint(greaterThanOrEqualTo: bar.leadingAnchor, constant: 16),
        ]
        NSLayoutConstraint.activate(narrowInputConstraints)
        addSubview(bar)
        expandedViews.append(bar)
        inputBar = bar
    }

    override func layout() {
        super.layout()
        updateInputHeight()
        updateHistorySidebarWidthForBounds()
    }

    private func updateInputHeight() {
        guard let container = inputTextView.textContainer,
              let layout = inputTextView.layoutManager else { return }
        let width = max(20, inputScroll.contentSize.width)
        let line = inputTextView.font?.boundingRectForFont.height ?? 17
        // The text view's frame drives both wrapping (width) and scrolling
        // (height). Autoresizing can leave it wider than the clip view by the
        // initial 300pt seed frame, and then text wraps off-screen. Pin it to
        // the visible width and let it grow to the full used height; the scroll
        // view alone is capped at 132.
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
        let target = min(full, 132)
        if ProcessInfo.processInfo.environment["NOTIONALIA_TRACE"] != nil {
            Log.write("composer: content=\(inputScroll.contentSize.width)x\(inputScroll.contentSize.height) container=\(container.containerSize.width) textWidth=\(inputTextView.frame.width) docWidth=\(inputScroll.documentView?.frame.width ?? 0) used=\(used) line=\(line) target=\(target) current=\(inputTextHeight.constant)")
        }
        guard abs(inputTextHeight.constant - target) > 0.5 else { return }
        inputTextHeight.constant = target
        inputScroll.hasVerticalScroller = used + 4 > 132
    }

    private func updateInputAppearance() {
        inputPlaceholder.isHidden = !inputTextView.string.isEmpty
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

    /// The index (UTF-16) of an `@` inserted after whitespace, or nil.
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

    // MARK: - Attachments

    private func buildAttachmentBar() {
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

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.documentView = attachmentStack
        scroll.translatesAutoresizingMaskIntoConstraints = false

        [scroll, attachmentTokens].forEach(attachmentBar.addSubview)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: attachmentBar.leadingAnchor, constant: 12),
            scroll.topAnchor.constraint(equalTo: attachmentBar.topAnchor, constant: 2),
            scroll.bottomAnchor.constraint(equalTo: attachmentBar.bottomAnchor, constant: -2),
            scroll.trailingAnchor.constraint(equalTo: attachmentTokens.leadingAnchor, constant: -8),
            attachmentStack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            attachmentStack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            attachmentStack.bottomAnchor.constraint(equalTo: scroll.contentView.bottomAnchor),
            attachmentStack.trailingAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.trailingAnchor),
            attachmentTokens.trailingAnchor.constraint(equalTo: attachmentBar.trailingAnchor, constant: -14),
            attachmentTokens.centerYAnchor.constraint(equalTo: attachmentBar.centerYAnchor),
        ])
        addSubview(attachmentBar)
        expandedViews.append(attachmentBar)
        attachmentHeight = attachmentBar.heightAnchor.constraint(equalToConstant: 0)
        attachmentHeight.isActive = true
    }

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
        attachmentHeight.constant = 34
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
        popover.show(relativeTo: inputTextView.bounds, of: inputTextView,
                     preferredEdge: .maxY)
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
        popover.show(relativeTo: inputTextView.bounds, of: inputTextView,
                     preferredEdge: .maxY)
        quickActionPicker = popover
    }


    // MARK: - Tool activity

    private func buildToolBar() {
        toolBar.wantsLayer = true
        toolBar.layer?.backgroundColor = DesignTokens.surface.cgColor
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
            toolSpinner.leadingAnchor.constraint(equalTo: toolBar.leadingAnchor, constant: 14),
            toolSpinner.centerYAnchor.constraint(equalTo: toolBar.centerYAnchor),
            toolSpinner.widthAnchor.constraint(equalToConstant: 12),
            toolSpinner.heightAnchor.constraint(equalToConstant: 12),
            toolLabel.leadingAnchor.constraint(equalTo: toolSpinner.trailingAnchor, constant: 7),
            toolLabel.trailingAnchor.constraint(lessThanOrEqualTo: toolBar.trailingAnchor, constant: -14),
            toolLabel.centerYAnchor.constraint(equalTo: toolBar.centerYAnchor),
        ])
        addSubview(toolBar)
        expandedViews.append(toolBar)
        toolHeight = toolBar.heightAnchor.constraint(equalToConstant: 0)
        toolHeight.isActive = true
    }

    func showTool(_ name: String?) {
        let display = name.map { value -> String in
            let prefix = "\(mcpServer)_"
            return value.lowercased().hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : value
        }
        toolLabel.stringValue = display.map { L10n.t("tool.using", $0) } ?? L10n.t("tool.running")
        toolHeight.constant = 22
        toolBar.isHidden = false
        toolSpinner.startAnimation(nil)
    }

    func hideTool() {
        toolSpinner.stopAnimation(nil)
        toolHeight.constant = 0
        toolBar.isHidden = true
    }

    // MARK: - Permission

    private func buildPermissionBar() {
        permissionBar.wantsLayer = true
        permissionBar.layer?.backgroundColor = DesignTokens.surface.cgColor
        permissionBar.isHidden = true
        permissionBar.translatesAutoresizingMaskIntoConstraints = false

        let topLine = NSView()
        topLine.wantsLayer = true
        topLine.layer?.backgroundColor = DesignTokens.border.cgColor
        topLine.translatesAutoresizingMaskIntoConstraints = false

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
        buttons.spacing = 10
        buttons.alignment = .centerY
        buttons.translatesAutoresizingMaskIntoConstraints = false

        permissionPreviewBox.wantsLayer = true
        permissionPreviewBox.layer?.backgroundColor = DesignTokens.background.cgColor
        permissionPreviewBox.layer?.cornerRadius = 6
        permissionPreviewBox.layer?.borderWidth = 0.5
        permissionPreviewBox.layer?.borderColor = DesignTokens.border.cgColor
        permissionPreviewBox.isHidden = true
        permissionPreviewBox.translatesAutoresizingMaskIntoConstraints = false

        permissionPreviewLabel.font = DesignTokens.monoFont()
        permissionPreviewLabel.textColor = DesignTokens.textSecondary
        permissionPreviewLabel.maximumNumberOfLines = 8
        permissionPreviewLabel.lineBreakMode = .byTruncatingTail
        permissionPreviewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        permissionPreviewLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        permissionPreviewLabel.translatesAutoresizingMaskIntoConstraints = false
        permissionPreviewBox.addSubview(permissionPreviewLabel)
        NSLayoutConstraint.activate([
            permissionPreviewLabel.leadingAnchor.constraint(equalTo: permissionPreviewBox.leadingAnchor, constant: 8),
            permissionPreviewLabel.trailingAnchor.constraint(equalTo: permissionPreviewBox.trailingAnchor, constant: -8),
            permissionPreviewLabel.topAnchor.constraint(equalTo: permissionPreviewBox.topAnchor, constant: 6),
            permissionPreviewLabel.bottomAnchor.constraint(equalTo: permissionPreviewBox.bottomAnchor, constant: -6),
        ])

        [topLine, icon, labels, buttons, permissionPreviewBox].forEach(permissionBar.addSubview)
        NSLayoutConstraint.activate([
            topLine.leadingAnchor.constraint(equalTo: permissionBar.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: permissionBar.trailingAnchor),
            topLine.topAnchor.constraint(equalTo: permissionBar.topAnchor),
            topLine.heightAnchor.constraint(equalToConstant: 1),
            icon.leadingAnchor.constraint(equalTo: permissionBar.leadingAnchor, constant: 14),
            icon.topAnchor.constraint(equalTo: permissionBar.topAnchor, constant: 14),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            labels.topAnchor.constraint(equalTo: permissionBar.topAnchor, constant: 8),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: buttons.leadingAnchor, constant: -10),
            buttons.trailingAnchor.constraint(equalTo: permissionBar.trailingAnchor, constant: -14),
            buttons.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            permissionPreviewBox.leadingAnchor.constraint(equalTo: permissionBar.leadingAnchor, constant: 14),
            permissionPreviewBox.trailingAnchor.constraint(equalTo: permissionBar.trailingAnchor, constant: -14),
            permissionPreviewBox.topAnchor.constraint(equalTo: labels.bottomAnchor, constant: 8),
        ])
        addSubview(permissionBar)
        expandedViews.append(permissionBar)
        permissionHeight = permissionBar.heightAnchor.constraint(equalToConstant: 0)
        permissionHeight.isActive = true
    }

    func showPermission(action: String, preview: WritePreview? = nil) {
        let isWrite = preview?.isNotionWrite == true
        permissionIsNotionWrite = isWrite
        permissionTitle.stringValue = isWrite
            ? L10n.t("permission.write_title")
            : L10n.t("permission.title")
        permissionTool.stringValue = preview?.headline ?? L10n.t("permission.tool", action)
        permissionAllowButton.title = isWrite ? L10n.t("permission.apply") : L10n.t("permission.allow")
        permissionAlwaysButton.title = isWrite ? L10n.t("permission.allow_session") : L10n.t("permission.always")
        permissionDenyButton.title = isWrite ? L10n.t("permission.reject") : L10n.t("permission.deny")

        let lines = preview?.detailLines ?? []
        if lines.isEmpty {
            permissionPreviewBox.isHidden = true
            permissionPreviewLabel.stringValue = ""
            permissionHeight.constant = 52
        } else {
            permissionPreviewLabel.attributedStringValue = Self.formatDiffPreview(lines)
            permissionPreviewBox.isHidden = false
            let shown = min(lines.count, 8)
            permissionHeight.constant = CGFloat(66 + shown * 15)
        }
        permissionBar.isHidden = false
        Log.write("permission: card shown for \(action) (previewLines=\(lines.count))")
    }

    private static func formatDiffPreview(_ lines: [String]) -> NSAttributedString {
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

    @objc private func permissionAllowTapped() { replyPermission("once") }
    @objc private func permissionAlwaysTapped() {
        replyPermission(permissionIsNotionWrite ? "session" : "always")
    }
    @objc private func permissionDenyTapped() { replyPermission("reject") }

    private func replyPermission(_ decision: String) {
        hidePermission()
        onPermissionReply?(decision)
    }

    // MARK: - Footer

    private func buildFooter() {
        footerButton.bezelStyle = .inline
        footerButton.isBordered = false
        footerButton.alignment = .left
        footerButton.font = DesignTokens.monoFont()
        footerButton.contentTintColor = .tertiaryLabelColor
        footerButton.target = self
        footerButton.action = #selector(copyFooter)
        footerButton.toolTip = L10n.t("footer.copy.tooltip")
        footerButton.translatesAutoresizingMaskIntoConstraints = false
        footerButton.setAccessibilityIdentifier("sidecar.footer")

        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(footerButton)
        NSLayoutConstraint.activate([
            bar.heightAnchor.constraint(equalToConstant: 26),
            footerButton.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            footerButton.trailingAnchor.constraint(lessThanOrEqualTo: bar.trailingAnchor, constant: -12),
            footerButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        addSubview(bar)
        expandedViews.append(bar)
    }

    // MARK: - Trust banner

    private func buildTrustBar() {
        trustBar.wantsLayer = true
        trustBar.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.12).cgColor
        trustBar.translatesAutoresizingMaskIntoConstraints = false

        trustLabel.stringValue = L10n.t("onboarding.accessibility")
        trustLabel.font = DesignTokens.secondaryFont()
        trustLabel.textColor = .labelColor
        trustLabel.lineBreakMode = .byWordWrapping
        trustLabel.maximumNumberOfLines = 2
        // The label's one-line intrinsic width is wider than a 440pt panel.
        // Let it wrap/compress instead of forcing the whole content view
        // (and the header's close button) past the window edge.
        trustLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        trustLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        trustLabel.translatesAutoresizingMaskIntoConstraints = false

        trustButton.title = L10n.t("onboarding.open_settings")
        trustButton.bezelStyle = .inline
        trustButton.isBordered = false
        trustButton.font = DesignTokens.secondaryFont(weight: .medium)
        trustButton.contentTintColor = .controlAccentColor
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
        addSubview(trustBar)
        trustHeight = trustBar.heightAnchor.constraint(equalToConstant: 0)
        trustHeight.isActive = true
        trustBar.isHidden = true
    }

    // MARK: - Workspace guard banner

    private func buildGuardBar() {
        guardBar.wantsLayer = true
        guardBar.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.10).cgColor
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
        guardButton.contentTintColor = .controlAccentColor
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
        addSubview(guardBar)
        guardHeight = guardBar.heightAnchor.constraint(equalToConstant: 0)
        guardHeight.isActive = true
        guardBar.isHidden = true
    }

    // MARK: - Capsule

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
        // The capsule spans the whole width and its title is the page title.
        // At the default resistance it sets a hard minimum for the panel width
        // (a long title made the content view 591pt wide inside a 440pt
        // window), so let it compress and truncate instead.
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

    private func buildHistorySidebar() {
        historySidebar.wantsLayer = true
        historySidebar.layer?.backgroundColor = DesignTokens.surface.cgColor
        historySidebar.layer?.masksToBounds = true
        historySidebar.translatesAutoresizingMaskIntoConstraints = false
        historySidebar.isHidden = true

        // Fixed-width inner container (230pt) clipped by historySidebar so
        // toggling width between 0 and 230 never produces constraint conflicts.
        let inner = NSView()
        inner.translatesAutoresizingMaskIntoConstraints = false

        let heading = NSTextField(labelWithString: L10n.t("history.title"))
        heading.font = DesignTokens.secondaryFont(weight: .semibold)
        heading.textColor = DesignTokens.textSecondary
        heading.translatesAutoresizingMaskIntoConstraints = false

        historySidebarStack.orientation = .vertical
        historySidebarStack.alignment = .leading
        historySidebarStack.spacing = 2
        historySidebarStack.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(historySidebarStack)

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = DesignTokens.border.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        [heading, scroll, divider].forEach(inner.addSubview)
        historySidebar.addSubview(inner)
        addSubview(historySidebar)

        historySidebarWidth = historySidebar.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            historySidebarWidth,
            inner.leadingAnchor.constraint(equalTo: historySidebar.leadingAnchor),
            inner.topAnchor.constraint(equalTo: historySidebar.topAnchor),
            inner.bottomAnchor.constraint(equalTo: historySidebar.bottomAnchor),
            inner.widthAnchor.constraint(equalToConstant: 230),

            heading.leadingAnchor.constraint(equalTo: inner.leadingAnchor, constant: 12),
            heading.trailingAnchor.constraint(equalTo: inner.trailingAnchor, constant: -12),
            heading.topAnchor.constraint(equalTo: inner.topAnchor, constant: 10),

            scroll.leadingAnchor.constraint(equalTo: inner.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: divider.leadingAnchor),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: inner.bottomAnchor, constant: -8),

            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            historySidebarStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 8),
            historySidebarStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -8),
            historySidebarStack.topAnchor.constraint(equalTo: doc.topAnchor),
            historySidebarStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),

            divider.trailingAnchor.constraint(equalTo: inner.trailingAnchor),
            divider.topAnchor.constraint(equalTo: inner.topAnchor),
            divider.bottomAnchor.constraint(equalTo: inner.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
        ])
    }

    private func buildCanvasBorders() {
        for border in [canvasLeftBorder, canvasTopBorder] {
            border.wantsLayer = true
            border.layer?.backgroundColor = DesignTokens.border.cgColor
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
        // 8pt is well clear of the header buttons and the send button (both
        // inset 10pt) but much easier to grab than the old 6pt strip. The
        // horizontal strips stop at the vertical ones so the corners have a
        // single owner.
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
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),

            headerLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerLine.topAnchor.constraint(equalTo: header.bottomAnchor),
            headerLine.heightAnchor.constraint(equalToConstant: 1),

            historySidebar.leadingAnchor.constraint(equalTo: leadingAnchor),
            historySidebar.topAnchor.constraint(equalTo: headerLine.bottomAnchor),
            historySidebar.bottomAnchor.constraint(equalTo: bottomAnchor),

            trustBar.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            trustBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            trustBar.topAnchor.constraint(equalTo: headerLine.bottomAnchor),

            guardBar.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            guardBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            guardBar.topAnchor.constraint(equalTo: trustBar.bottomAnchor),

            contextBar.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            contextBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            contextBar.topAnchor.constraint(equalTo: guardBar.bottomAnchor),

            selectionRow.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            selectionRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            selectionRow.topAnchor.constraint(equalTo: contextBar.bottomAnchor),

            transcriptSeparator.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            transcriptSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),
            transcriptSeparator.topAnchor.constraint(equalTo: selectionRow.bottomAnchor),

            transcriptView.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            transcriptView.trailingAnchor.constraint(equalTo: trailingAnchor),
            transcriptView.topAnchor.constraint(equalTo: transcriptSeparator.bottomAnchor),
            transcriptView.bottomAnchor.constraint(equalTo: toolBar.topAnchor),

            toolBar.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            toolBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolBar.bottomAnchor.constraint(equalTo: permissionBar.topAnchor),

            permissionBar.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            permissionBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            permissionBar.bottomAnchor.constraint(equalTo: attachmentBar.topAnchor),

            attachmentBar.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            attachmentBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            attachmentBar.bottomAnchor.constraint(equalTo: inputBar.topAnchor),

            inputBar.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            inputBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            inputBar.bottomAnchor.constraint(equalTo: footerButton.superview!.topAnchor),

            footerButton.superview!.leadingAnchor.constraint(equalTo: historySidebar.trailingAnchor),
            footerButton.superview!.trailingAnchor.constraint(equalTo: trailingAnchor),
            footerButton.superview!.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: - Public state

    func setPinned(_ pinned: Bool) {
        pinButton.image = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin",
                                  accessibilityDescription: nil)
        pinButton.toolTip = L10n.t(pinned ? "header.pin.on" : "header.pin.off")
        pinButton.contentTintColor = pinned ? .controlAccentColor : .secondaryLabelColor
    }

    func setAgent(_ agent: String) {
        agentMenu.select(title: agent)
        updateAgentAppearance(agentMenu.selectedTitle ?? agent)
    }

    private func updateAgentAppearance(_ agent: String) {
        let isBuild = agent == "build"
        agentMenu.contentTintColor = isBuild ? .systemOrange : DesignTokens.textSecondary
        agentMenu.customToolTip = L10n.t(isBuild ? "header.agent.build_tooltip" : "header.agent.plan_tooltip")
        for pair in selectionActionButtons where pair.action.buildOnly {
            pair.button.isHidden = !isBuild
        }
    }

    var selectedAgent: String {
        agentMenu.selectedTitle ?? "plan"
    }

    /// Grouped by provider so 600+ models stay navigable. The first item is
    /// "default", which leaves the choice to the server.
    func configureModelMenu(models: [ModelInfo], providerNames: [String: String],
                             selected: ModelRef?, defaultHint: ModelRef?) {
        var byKey: [String: ModelInfo] = [:]
        for model in models { byKey[model.key] = model }
        modelsByKey = byKey
        let grouped = Dictionary(grouping: models, by: { $0.providerID })
        let sections = grouped.keys
            .sorted { (providerNames[$0] ?? $0).localizedCaseInsensitiveCompare(providerNames[$1] ?? $1) == .orderedAscending }
            .map { provider -> FlatMenuButton.Section in
                let entries = grouped[provider, default: []]
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                    .map { FlatMenuButton.Entry(title: $0.name, key: $0.key) }
                return FlatMenuButton.Section(title: providerNames[provider] ?? provider,
                                              entries: entries)
            }
        let key = selected.flatMap { modelsByKey["\($0.providerID)/\($0.id)"]?.key }
        selectedModel = key.flatMap { modelsByKey[$0]?.ref }
        let hintName = defaultHint.flatMap { hint in
            modelsByKey["\(hint.providerID)/\(hint.id)"]?.name ?? hint.display
        }
        defaultModelTitle = hintName.map { L10n.t("model.default_with", $0) } ?? L10n.t("model.default")
        modelMenu.setSections(sections, selectedKey: key, defaultTitle: defaultModelTitle)
        // Ignore a stale selection that is not in the current list; the menu
        // still shows the full grouped list, just on "default".
        if selected != nil, key == nil {
            selectedModel = nil
        }
    }

    /// Reflects the model the server actually used (e.g. the config default
    /// before the user picks anything) without collapsing the list.
    /// Used when restoring a session from history: only selects models that are
    /// still in the server's list.
    @discardableResult
    func applyModel(_ model: ModelRef) -> Bool {
        let key = "\(model.providerID)/\(model.id)"
        guard let info = modelsByKey[key] else { return false }
        selectedModel = info.ref
        modelMenu.selectKey(key)
        onModelChange?(info.ref)
        return true
    }

    func showActualModel(_ model: ModelRef) {
        let key = "\(model.providerID)/\(model.id)"
        let name = modelsByKey[key]?.name ?? model.display
        if selectedModel == nil {
            // "default" stays selected; only its explanation changes.
            defaultModelTitle = L10n.t("model.default_with", name)
            modelMenu.setDefaultTitle(defaultModelTitle)
        } else if modelsByKey[key] != nil {
            selectedModel = model
            modelMenu.selectKey(key)
        } else if modelsByKey.isEmpty {
            modelMenu.setItems([model.display])
        }
    }

    func setPageTitle(_ title: String?) {
        pageTitleText = title
        updateCapsuleTitle()
        if let title, !title.isEmpty {
            pageLabel.stringValue = title
            pageLabel.textColor = DesignTokens.textSecondary
        } else {
            pageLabel.stringValue = L10n.t("context.no_page")
            pageLabel.textColor = DesignTokens.textTertiary
        }
    }

    enum ContextState: String {
        case willInject, suppressed, inContext, notInContext, compacted
    }

    private(set) var currentContextState: ContextState = .notInContext

    private var contextPopover: NSPopover?
    private var historyPopover: NSPopover?
    private var historyRecords: [PanelSessionRecord] = []

    private func setChipTitle(_ text: String, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        contextChip.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: DesignTokens.captionFont(weight: .medium),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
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
            color = DesignTokens.textSecondary
            dot = DesignTokens.success
            tip = L10n.t("context.tip.in_context")
        case .notInContext:
            key = "context.not_in_context"
            color = DesignTokens.textTertiary
            dot = DesignTokens.textTertiary
            tip = L10n.t("context.tip.not_in_context")
        case .compacted:
            key = "context.compacted"
            color = DesignTokens.textTertiary
            dot = DesignTokens.textTertiary
            tip = L10n.t("context.tip.compacted")
        }
        currentContextState = state
        setChipTitle(L10n.t(key), color: color)
        contextChip.toolTip = tip
        pageDot.layer?.backgroundColor = dot.cgColor
    }

    /// Anchored menu of facts + the only two honest actions: send the page
    /// again, or start a new session (the only way to actually drop it).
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
        row.spacing = 10
        row.alignment = .centerY

        let stack = NSStackView(views: [titleLabel, subtitleLabel, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = DesignTokens.background.cgColor
        container.layer?.cornerRadius = 8
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 280),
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
            selectionHeight.constant = 58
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

    func setCollapsed(_ collapsed: Bool) {
        capsuleButton.isHidden = !collapsed
        for handle in resizeHandles { handle.isHidden = collapsed || isCanvasMode }
        expandedViews.forEach { $0.isHidden = collapsed }
        historySidebar.isHidden = collapsed || !shouldShowHistorySidebar
        canvasLeftBorder.isHidden = collapsed || !isCanvasMode
        canvasTopBorder.isHidden = collapsed || !isCanvasMode
        toolBar.isHidden = collapsed || toolHeight.constant == 0
        permissionBar.isHidden = collapsed || permissionHeight.constant == 0
        attachmentBar.isHidden = collapsed || attachmentHeight.constant == 0
        // Rows with dynamic visibility keep their own state when expanded.
        selectionRow.isHidden = collapsed || selectionLabel.stringValue.isEmpty
        trustBar.isHidden = collapsed || trustHeight.constant == 0
        guardBar.isHidden = collapsed || guardHeight.constant == 0
        if collapsed {
            window?.makeFirstResponder(nil)
        }
    }

    var hasOpenPopover: Bool {
        pagePicker?.isShown == true
            || quickActionPicker?.isShown == true
            || contextPopover?.isShown == true
            || historyPopover?.isShown == true
    }

    var canShowHistorySidebar: Bool {
        isCanvasMode && bounds.width >= 860
    }

    private var shouldShowHistorySidebar: Bool {
        canShowHistorySidebar && historySidebarPreferredOpen
    }

    func setCanvasMode(_ active: Bool) {
        isCanvasMode = active
        (header as? HeaderView)?.allowsDrag = !active
        layer?.cornerRadius = active ? 0 : DesignTokens.cornerRadius
        canvasLeftBorder.isHidden = !active
        canvasTopBorder.isHidden = !active
        pinButton.isHidden = active
        canvasButton.image = NSImage(
            systemSymbolName: active ? "arrow.down.right.and.arrow.up.left"
                                     : "arrow.up.left.and.arrow.down.right",
            accessibilityDescription: nil)
        canvasButton.toolTip = L10n.t(active ? "header.canvas.exit" : "header.canvas.enter")
        for handle in resizeHandles { handle.isHidden = active || !capsuleButton.isHidden }
        if active {
            NSLayoutConstraint.deactivate(narrowInputConstraints)
            NSLayoutConstraint.activate(wideInputConstraints)
        } else {
            NSLayoutConstraint.deactivate(wideInputConstraints)
            NSLayoutConstraint.activate(narrowInputConstraints)
        }
        updateHistorySidebarWidthForBounds()
        updateEmptyState()
        needsLayout = true
    }

    func toggleHistorySidebar() {
        historySidebarPreferredOpen.toggle()
        updateHistorySidebarWidthForBounds()
    }

    private func updateHistorySidebarWidthForBounds() {
        let show = shouldShowHistorySidebar && capsuleButton.isHidden
        let target: CGFloat = show ? 230 : 0
        if historySidebar.isHidden == show {
            historySidebar.isHidden = !show
        }
        if abs(historySidebarWidth.constant - target) > 0.5 {
            historySidebarWidth.constant = target
        }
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
            inputPlaceholder.stringValue = L10n.t("input.workspace.placeholder")
            if let recent = recentPageTitle, !recent.isEmpty {
                attachRecentButton.title = "  " + L10n.t("context.attach_recent", recent) + "  "
                attachRecentButton.toolTip = L10n.t("context.attach_recent.tooltip", recent)
                attachRecentButton.isHidden = false
            } else {
                attachRecentButton.isHidden = true
            }
        } else {
            pageIcon.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
            pageIcon.contentTintColor = .tertiaryLabelColor
            attachRecentButton.isHidden = true
            inputPlaceholder.stringValue = L10n.t("input.placeholder")
        }
        updateEmptyState()
    }

    private func updateEmptyState() {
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
        transcriptWeb.setEmptyState(title: L10n.t(titleKey),
                                    subtitle: L10n.t(subtitleKey),
                                    showLogo: isCanvasMode)
    }

    func updateHistorySidebar(_ records: [PanelSessionRecord], currentID: String?) {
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
        for (index, record) in records.prefix(40).enumerated() {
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

            let row = NSView()
            row.wantsLayer = true
            row.layer?.cornerRadius = 6
            row.layer?.backgroundColor = isCurrent
                ? DesignTokens.accent.withAlphaComponent(0.12).cgColor
                : NSColor.clear.cgColor
            row.translatesAutoresizingMaskIntoConstraints = false

            let title = NSTextField(labelWithString: label)
            title.font = DesignTokens.uiFont(weight: isCurrent ? .semibold : .regular)
            title.textColor = isCurrent ? DesignTokens.accent : DesignTokens.textPrimary
            title.lineBreakMode = .byTruncatingTail
            title.translatesAutoresizingMaskIntoConstraints = false

            let subtitleText = [pageName, relativeTime(record.updated)].joined(separator: " · ")
            let subtitle = NSTextField(labelWithString: subtitleText)
            subtitle.font = DesignTokens.captionFont()
            subtitle.textColor = DesignTokens.textTertiary
            subtitle.lineBreakMode = .byTruncatingTail
            subtitle.translatesAutoresizingMaskIntoConstraints = false

            let hit = NSButton(title: "", target: self, action: #selector(sidebarHistoryRowTapped(_:)))
            hit.tag = index
            hit.isBordered = false
            hit.bezelStyle = .inline
            hit.translatesAutoresizingMaskIntoConstraints = false

            let remove = NSButton(title: "", target: self, action: #selector(sidebarHistoryRemoveTapped(_:)))
            remove.tag = index
            remove.isBordered = false
            remove.bezelStyle = .inline
            remove.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .medium))
            remove.contentTintColor = DesignTokens.textTertiary
            remove.toolTip = L10n.t("history.remove")
            remove.alphaValue = 0.7
            remove.translatesAutoresizingMaskIntoConstraints = false

            [title, subtitle, hit, remove].forEach(row.addSubview)
            NSLayoutConstraint.activate([
                row.widthAnchor.constraint(equalToConstant: 210),
                row.heightAnchor.constraint(equalToConstant: 44),
                title.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 6),
                title.trailingAnchor.constraint(equalTo: remove.leadingAnchor, constant: -4),
                title.topAnchor.constraint(equalTo: row.topAnchor, constant: 4),
                subtitle.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 6),
                subtitle.trailingAnchor.constraint(equalTo: remove.leadingAnchor, constant: -4),
                subtitle.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -4),
                remove.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -6),
                remove.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                remove.widthAnchor.constraint(equalToConstant: 14),
                remove.heightAnchor.constraint(equalToConstant: 14),
                hit.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                hit.trailingAnchor.constraint(equalTo: remove.leadingAnchor, constant: -2),
                hit.topAnchor.constraint(equalTo: row.topAnchor),
                hit.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            ])
            historySidebarStack.addArrangedSubview(row)
        }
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
        Log.write("popover: closed")
    }

    func showHistory(_ records: [PanelSessionRecord], currentID: String?) {
        closeHistory()
        closeContextPopover()
        // Group by page title, group order by most recent activity. The
        // session's LLM name is the row label; the page name stays the header,
        // so both are visible. Records from before session naming have
        // `title == pageTitle` and keep the preview as the row label.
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
            for (index, record) in groupedRecords.enumerated() {
                let pageName = pageLabel(record)
                if pageName != lastGroupTitle {
                    let header = NSTextField(labelWithString: pageName)
                    header.font = DesignTokens.captionFont(weight: .medium)
                    header.textColor = DesignTokens.textTertiary
                    header.lineBreakMode = .byTruncatingTail
                    header.translatesAutoresizingMaskIntoConstraints = false
                    header.widthAnchor.constraint(equalToConstant: 272).isActive = true
                    header.heightAnchor.constraint(equalToConstant: 24).isActive = true
                    rows.append(header)
                    lastGroupTitle = pageName
                    groupCount += 1
                }
                let isCurrent = record.id == currentID
                let row = NSView()
                row.translatesAutoresizingMaskIntoConstraints = false

                let label: String
                if record.title != pageName, !record.title.isEmpty {
                    // OpenCode's LLM title wins once the session is renamed.
                    label = record.title
                } else if let preview = record.preview, !preview.isEmpty {
                    label = preview
                } else {
                    label = L10n.t("history.untitled")
                }
                let title = NSTextField(labelWithString: (isCurrent ? "● " : "") + label)
                title.font = DesignTokens.uiFont(weight: isCurrent ? .semibold : .regular)
                title.textColor = isCurrent ? DesignTokens.accent : DesignTokens.textPrimary
                title.lineBreakMode = .byTruncatingTail
                title.translatesAutoresizingMaskIntoConstraints = false

                let model = record.modelProvider.flatMap { provider in
                    record.modelID.flatMap { id in modelsByKey["\(provider)/\(id)"]?.name }
                }
                let metaText = [record.agent, model, relativeTime(record.updated)]
                    .compactMap { $0 }.joined(separator: " · ")
                let meta = NSTextField(labelWithString: metaText)
                meta.font = DesignTokens.captionFont()
                meta.textColor = DesignTokens.textTertiary
                meta.lineBreakMode = .byTruncatingTail
                meta.translatesAutoresizingMaskIntoConstraints = false

                let hit = NSButton(title: "", target: self, action: #selector(historyRowTapped(_:)))
                hit.tag = index
                hit.isBordered = false
                hit.bezelStyle = .inline
                hit.translatesAutoresizingMaskIntoConstraints = false

                let remove = NSButton(title: "", target: self, action: #selector(historyRemoveTapped(_:)))
                remove.tag = index
                remove.isBordered = false
                remove.bezelStyle = .inline
                remove.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .medium))
                remove.contentTintColor = DesignTokens.textTertiary
                remove.toolTip = L10n.t("history.remove")
                remove.alphaValue = 0.75
                remove.translatesAutoresizingMaskIntoConstraints = false

                [title, meta, hit, remove].forEach(row.addSubview)
                NSLayoutConstraint.activate([
                    row.widthAnchor.constraint(equalToConstant: 272),
                    row.heightAnchor.constraint(equalToConstant: 46),
                    title.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                    title.trailingAnchor.constraint(equalTo: remove.leadingAnchor, constant: -4),
                    title.topAnchor.constraint(equalTo: row.topAnchor, constant: 2),
                    meta.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                    meta.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                    meta.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -2),
                    remove.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                    remove.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                    remove.widthAnchor.constraint(equalToConstant: 14),
                    remove.heightAnchor.constraint(equalToConstant: 14),
                    hit.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                    hit.trailingAnchor.constraint(equalTo: remove.leadingAnchor, constant: -2),
                    hit.topAnchor.constraint(equalTo: row.topAnchor),
                    hit.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                ])
                rows.append(row)
            }
        }

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setHuggingPriority(.defaultHigh, for: .vertical)

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -10),
        ])

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = groupedRecords.count > 9
        scroll.autohidesScrollers = true
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        ])
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: 300),
            scroll.heightAnchor.constraint(equalToConstant:
            min(CGFloat(groupedRecords.count) * 42 + CGFloat(groupCount) * 24 + 56, 460)),
        ])

        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = DesignTokens.background.cgColor
        container.layer?.cornerRadius = 8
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

    func replayMessages(_ messages: [ChatMessage]) {
        transcriptWeb.replay(messages)
    }

    func discardAssistantMessage() {
        transcriptWeb.discardAssistant()
    }





    /// Self-check hooks: type into the composer without a window server.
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

    /// Headless composer geometry (`--self-check`). A text view wider than the
    /// clip view wraps off-screen; a text view pinned at its one-line height
    /// clips wrapped text even when the box grows.
    var composerGeometry: (boxWidth: CGFloat, boxHeight: CGFloat, docWidth: CGFloat, docHeight: CGFloat, used: CGFloat) {
        let used = inputTextView.textContainer.flatMap {
            inputTextView.layoutManager?.usedRect(for: $0).height
        } ?? 0
        return (inputScroll.contentSize.width, inputScroll.frame.height,
                inputTextView.frame.width, inputTextView.frame.height, used)
    }

    /// True while an IME candidate window is composing text. Esc must cancel
    /// the composition before it can collapse the panel.
    var hasMarkedText: Bool {
        inputTextView.hasMarkedText()
    }

    func appendSystemLine(_ text: String) {
        transcriptWeb.notice(text)
    }

    func appendNotice(_ key: String) {
        appendSystemLine(L10n.t(key))
    }

    func appendUserMessage(_ text: String) {
        transcriptWeb.appendUser(text)
    }

    func clearTranscript() {
        transcriptWeb.clear()
        transcriptWeb.setUsage("")
    }

    // Streaming API used by ChatSession callbacks.

    func beginAssistantMessage() { transcriptWeb.beginAssistant() }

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
        transcriptWeb.notice(text, error: error, retry: retry)
    }


    func setUsage(_ text: String) { transcriptWeb.setUsage(text) }

    func setStreaming(_ streaming: Bool) {
        self.streaming = streaming
        capsuleActivity = streaming ? .thinking : .idle
        updateCapsuleTitle()
        sendButton.image = NSImage(systemSymbolName: streaming ? "stop.circle.fill" : "arrow.up.circle.fill",
                                   accessibilityDescription: nil)
        sendButton.toolTip = L10n.t(streaming ? "input.stop.tooltip" : "input.send.tooltip")
        sendButton.setAccessibilityIdentifier(streaming ? "sidecar.stop" : "sidecar.send")
        inputTextView.isEditable = !streaming
        if !streaming {
            window?.makeFirstResponder(inputTextView)
            updateInputAppearance()
        }
    }

    var isStreaming: Bool { streaming }

    /// `true` when the transcript page is live; `--demo-shot` waits on this.
    var isTranscriptReady: Bool { transcriptWeb.isReady }

    /// Renders the panel and the WebKit transcript into one image. Used by
    /// `--demo-shot` for README screenshots: chrome comes from the view tree,
    /// the transcript from `takeSnapshot` (it is a separate process).
    func demoSnapshot(_ completion: @escaping (NSImage?) -> Void) {
        transcriptWeb.snapshot { [weak self] webImage in
            guard let self else { return completion(nil) }
            var overlay: NSImageView?
            if let webImage {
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

            // cacheDisplay ignores the layer's corner radius and shadow, so the
            // exported image gets a rounded clip and a hairline edge (the
            // screenshot needs contrast against a white README).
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

    /// Counts the view tree and reports views whose layout is ambiguous. Used
    /// by `sidecar --self-check` so layout regressions fail CI without a screen.
    func layoutReport() -> (subviews: Int, ambiguous: [String]) {
        var stack: [NSView] = [self]
        var count = 0
        var ambiguous: [String] = []
        while let view = stack.popLast() {
            count += 1
            let typeName = String(describing: type(of: view))
            // AppKit/WebKit internals report ambiguous layout by design.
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
        refreshFooter()
    }

    func setFooterPageID(_ pageID: String?) {
        footerPageID = pageID
        refreshFooter()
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

    private func refreshFooter() {
        let page = footerPageID.map { String($0.prefix(8)) } ?? L10n.t("footer.none")
        let block = footerBlockID.map { String($0.prefix(8)) } ?? L10n.t("footer.none")
        footerButton.title = "\(L10n.t("footer.page")): \(page)   \(L10n.t("footer.block")): \(block)"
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
    @objc private func attachRecentTapped() { onAttachRecentPage?() }
    @objc private func newTapped() { onNewChat?() }
    @objc private func selectionQuickActionTapped(_ sender: NSButton) {
        guard selectionActionButtons.indices.contains(sender.tag) else { return }
        onQuickAction?(selectionActionButtons[sender.tag].action)
    }
    @objc private func collapseTapped() { onCollapse?() }
    @objc private func closeTapped() { onClose?() }
    @objc private func expandTapped() { onExpand?() }
    @objc private func historyTapped() { onHistory?() }

    @objc private func sidebarHistoryRowTapped(_ sender: NSButton) {
        guard sidebarRecords.indices.contains(sender.tag) else { return }
        onHistoryPick?(sidebarRecords[sender.tag].id)
    }

    @objc private func sidebarHistoryRemoveTapped(_ sender: NSButton) {
        guard sidebarRecords.indices.contains(sender.tag) else { return }
        onHistoryRemove?(sidebarRecords[sender.tag].id)
    }

    @objc private func historyRemoveTapped(_ sender: NSButton) {
        guard historyRecords.indices.contains(sender.tag) else { return }
        let id = historyRecords[sender.tag].id
        closeHistory()
        onHistoryRemove?(id)
    }

    @objc private func historyRowTapped(_ sender: NSButton) {
        guard historyRecords.indices.contains(sender.tag) else { return }
        let id = historyRecords[sender.tag].id
        closeHistory()
        onHistoryPick?(id)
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
    @objc private func clearSelectionTapped() { onClearSelection?() }
    @objc private func openAccessibilityTapped() { onOpenAccessibility?() }
    @objc private func repairGuardTapped() { onRepairGuard?() }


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

    @objc private func copyFooter() {
        guard let value = footerPageID ?? footerBlockID else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}
