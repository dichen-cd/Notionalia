import AppKit

/// Layer-backed container whose semantic `NSColor`s re-resolve cleanly whenever
/// macOS switches between Light and Dark appearance.
class ThemedView: NSView {
    var fillColor: NSColor? { didSet { refreshColors() } }
    var strokeColor: NSColor? { didSet { refreshColors() } }
    var strokeWidth: CGFloat = 0 { didSet { layer?.borderWidth = strokeWidth } }
    var radius: CGFloat = 0 { didSet { layer?.cornerRadius = radius } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = self.fillColor?.cgColor
            self.layer?.borderColor = self.strokeColor?.cgColor
            self.layer?.borderWidth = self.strokeWidth
            self.layer?.cornerRadius = self.radius
        }
    }
}

/// Uniform 28×28pt rounded icon button with tactile Notion-style hover highlight.
final class HoverIconButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { refreshAppearance() } }

    var idleTint: NSColor = DesignTokens.textSecondary { didSet { refreshAppearance() } }
    var hoverTint: NSColor = DesignTokens.textPrimary { didSet { refreshAppearance() } }
    var activeTint: NSColor? { didSet { refreshAppearance() } }
    var isActiveState = false { didSet { refreshAppearance() } }

    init(symbol: String, pointSize: CGFloat = 13.5, weight: NSFont.Weight = .regular,
         tooltip: String, identifier: String, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        bezelStyle = .inline
        isBordered = false
        imagePosition = .imageOnly
        setSymbol(symbol, pointSize: pointSize, weight: weight)
        toolTip = tooltip
        self.target = target
        self.action = action
        setAccessibilityIdentifier(identifier)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28),
            heightAnchor.constraint(equalToConstant: 28),
        ])
        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func setSymbol(_ symbol: String, pointSize: CGFloat = 13.5, weight: NSFont.Weight = .regular) {
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(cfg)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = self.hovered
                ? DesignTokens.hoverBackground.cgColor
                : NSColor.clear.cgColor
            if self.isActiveState, let activeTint = self.activeTint {
                self.contentTintColor = activeTint
            } else {
                self.contentTintColor = self.hovered ? self.hoverTint : self.idleTint
            }
        }
    }
}

/// Tactile rounded pill button with optional leading SF Symbol and trailing chevron.
/// Used for Plan/Build one-click toggle, Model selector pill, and hero quick chips.
final class HoverPillButton: NSControl {
    var onClick: (() -> Void)?

    private let stack = NSStackView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()
    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { refreshAppearance() } }
    private var pressed = false { didSet { refreshAppearance() } }

    var idleFill: NSColor = DesignTokens.pillBackground { didSet { refreshAppearance() } }
    var hoverFill: NSColor = DesignTokens.pillHoverBackground { didSet { refreshAppearance() } }
    var tintColor: NSColor = DesignTokens.textSecondary { didSet { refreshAppearance() } }
    var hoverTintColor: NSColor? { didSet { refreshAppearance() } }
    var borderColor: NSColor? { didSet { refreshAppearance() } }

    var title: String {
        get { titleLabel.stringValue }
        set { titleLabel.stringValue = newValue }
    }

    init(title: String = "",
         symbol: String? = nil,
         showsChevron: Bool = false,
         font: NSFont = DesignTokens.secondaryFont(weight: .medium),
         height: CGFloat = 28,
         horizontalPadding: CGFloat = 10,
         cornerRadius: CGFloat? = nil,
         identifier: String? = nil) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius ?? (height / 2)
        translatesAutoresizingMaskIntoConstraints = false
        if let identifier { setAccessibilityIdentifier(identifier) }

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.stringValue = title
        titleLabel.font = font
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        let chevCfg = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        chevronView.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(chevCfg)
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevronView.isHidden = !showsChevron

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        [iconView, titleLabel, chevronView].forEach(stack.addArrangedSubview)
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setSymbol(symbol)
        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func setSymbol(_ symbol: String?, pointSize: CGFloat = 12, weight: NSFont.Weight = .medium) {
        if let symbol {
            let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            iconView.isHidden = false
        } else {
            iconView.image = nil
            iconView.isHidden = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false; pressed = false }

    override func mouseDown(with event: NSEvent) {
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside {
            onClick?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let bg = (self.hovered || self.pressed) ? self.hoverFill : self.idleFill
            self.layer?.backgroundColor = bg.cgColor
            self.layer?.borderWidth = self.borderColor == nil ? 0 : 0.75
            self.layer?.borderColor = self.borderColor?.cgColor
            let fg = (self.hovered ? self.hoverTintColor : nil) ?? self.tintColor
            self.titleLabel.textColor = fg
            self.iconView.contentTintColor = fg
            self.chevronView.contentTintColor = fg.withAlphaComponent(0.75)
            self.alphaValue = self.pressed ? 0.85 : 1.0
        }
    }
}

/// 30×30pt circular send/stop button inside the composer card.
final class SendCircleButton: NSControl {
    enum State { case idle, ready, streaming }

    var onClick: (() -> Void)?
    var buttonState: State = .idle { didSet { refreshAppearance() } }

    private let iconView = NSImageView()
    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { refreshAppearance() } }

    init(identifier: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 15
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityIdentifier(identifier)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 30),
            heightAnchor.constraint(equalToConstant: 30),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            switch self.buttonState {
            case .idle:
                let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                self.iconView.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)?
                    .withSymbolConfiguration(cfg)
                self.iconView.contentTintColor = DesignTokens.textTertiary
                self.layer?.backgroundColor = DesignTokens.sendIdleBackground.cgColor
            case .ready:
                let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
                self.iconView.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)?
                    .withSymbolConfiguration(cfg)
                self.iconView.contentTintColor = .white
                let accent = self.hovered
                    ? DesignTokens.accent.blended(withFraction: 0.12, of: .white) ?? DesignTokens.accent
                    : DesignTokens.accent
                self.layer?.backgroundColor = accent.cgColor
            case .streaming:
                let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
                self.iconView.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: nil)?
                    .withSymbolConfiguration(cfg)
                self.iconView.contentTintColor = DesignTokens.textPrimary
                self.layer?.backgroundColor = self.hovered
                    ? DesignTokens.pillHoverBackground.cgColor
                    : DesignTokens.pillBackground.cgColor
            }
        }
    }
}

/// Draggable vertical divider handle along the right edge of the Canvas
/// history sidebar. Renders a subtle 1pt rule that softly highlights on hover
/// or drag, supports double-click to reset to default width.
final class SidebarDividerHandle: NSView {
    var onDragBegan: (() -> Void)?
    var onDragDelta: ((CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    private let hairline = ThemedView()
    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { refreshAppearance() } }
    private var dragging = false { didSet { refreshAppearance() } }
    private var dragStartMouseX: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        hairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)
        NSLayoutConstraint.activate([
            hairline.centerXAnchor.constraint(equalTo: centerXAnchor),
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.widthAnchor.constraint(equalToConstant: 1),
        ])
        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        NSCursor.resizeLeftRight.set()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        if !dragging { NSCursor.arrow.set() }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        dragging = true
        dragStartMouseX = NSEvent.mouseLocation.x
        NSCursor.resizeLeftRight.set()
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let dx = NSEvent.mouseLocation.x - dragStartMouseX
        onDragDelta?(dx)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        if !hovered { NSCursor.arrow.set() }
        onDragEnded?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        if dragging || hovered {
            hairline.fillColor = DesignTokens.accent.withAlphaComponent(dragging ? 0.80 : 0.45)
        } else {
            hairline.fillColor = DesignTokens.border
        }
    }
}

/// History sidebar row with subtle hover fill and hover-only delete `×` button.
/// Stretches dynamically to match the resizable history sidebar width, and
/// reclaims the delete-button space when not hovered so titles stay readable.
final class HistorySidebarRowView: NSView {
    var onSelect: (() -> Void)?
    var onRemove: (() -> Void)?

    private let isCurrent: Bool
    private let removeButton = NSButton()
    private var titleTrailing: NSLayoutConstraint!
    private var subTrailing: NSLayoutConstraint!
    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { refreshAppearance() } }

    init(title: String, subtitle: String, isCurrent: Bool, width: CGFloat? = nil) {
        self.isCurrent = isCurrent
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = title
        if let width {
            widthAnchor.constraint(equalToConstant: width).isActive = true
        }

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = DesignTokens.uiFont(weight: isCurrent ? .semibold : .regular)
        titleLabel.textColor = isCurrent ? DesignTokens.accent : DesignTokens.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let subLabel = NSTextField(labelWithString: subtitle)
        subLabel.font = DesignTokens.captionFont()
        subLabel.textColor = DesignTokens.textTertiary
        subLabel.lineBreakMode = .byTruncatingTail
        subLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subLabel.translatesAutoresizingMaskIntoConstraints = false

        let hit = NSButton(title: "", target: self, action: #selector(selectTapped))
        hit.isBordered = false
        hit.bezelStyle = .inline
        hit.translatesAutoresizingMaskIntoConstraints = false

        removeButton.title = ""
        removeButton.target = self
        removeButton.action = #selector(removeTapped)
        removeButton.isBordered = false
        removeButton.bezelStyle = .inline
        removeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        removeButton.contentTintColor = DesignTokens.textTertiary
        removeButton.toolTip = L10n.t("history.remove")
        removeButton.isHidden = true
        removeButton.translatesAutoresizingMaskIntoConstraints = false

        [titleLabel, subLabel, hit, removeButton].forEach(addSubview)
        titleTrailing = titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9)
        subTrailing = subLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 46),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            titleTrailing,
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            subLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            subTrailing,
            subLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: 18),
            removeButton.heightAnchor.constraint(equalToConstant: 18),
            hit.leadingAnchor.constraint(equalTo: leadingAnchor),
            hit.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -2),
            hit.topAnchor.constraint(equalTo: topAnchor),
            hit.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if self.isCurrent {
                self.layer?.backgroundColor = DesignTokens.accent.withAlphaComponent(0.12).cgColor
            } else if self.hovered {
                self.layer?.backgroundColor = DesignTokens.hoverBackground.cgColor
            } else {
                self.layer?.backgroundColor = NSColor.clear.cgColor
            }
            self.removeButton.isHidden = !self.hovered
            let trailingOffset: CGFloat = self.hovered ? -28 : -9
            self.titleTrailing.constant = trailingOffset
            self.subTrailing.constant = trailingOffset
        }
    }

    @objc private func selectTapped() { onSelect?() }
    @objc private func removeTapped() { onRemove?() }
}
