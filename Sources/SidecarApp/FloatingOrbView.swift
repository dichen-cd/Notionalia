import AppKit
import QuartzCore

/// Draggable Notion AI-style circular floating orb shown above Notion's native
/// AI button when the side panel is minimized (`Esc`).
///
/// Style V3 (macOS frosted glass): real `NSVisualEffectView` behind-window blur
/// inside a 46×46pt circle (within a 56×56pt transparent frame so drop shadow,
/// hover scale, spinning activity ring, and unread badge never clip).
/// Accepts first mouse so a single click expands immediately while Notion is active.
final class FloatingOrbView: NSView {
    enum Activity: Equatable {
        case idle
        case thinking
        case streaming
        case unread
    }

    var onExpand: (() -> Void)?
    var onOpenCanvas: (() -> Void)?
    var onHide: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: ((NSPoint) -> Void)?
    var onResetPosition: (() -> Void)?

    var activity: Activity = .idle {
        didSet {
            guard activity != oldValue else { return }
            refreshState()
        }
    }

    private let orbSize: CGFloat = 46
    private let orbShadowHost = NSView()
    private let glassView = NSVisualEffectView()
    private let tintOverlay = NSView()
    private let iconView = NSImageView()
    private let ringLayer = CAShapeLayer()
    private let unreadDot = NSView()

    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { refreshAppearance(animated: true) } }
    private var pressed = false { didSet { refreshAppearance(animated: true) } }

    // Click vs drag state
    private var mouseDownScreenPoint: NSPoint = .zero
    private var windowStartOrigin: NSPoint = .zero
    private var isDragging = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setAccessibilityIdentifier("sidecar.orb")
        build()
        refreshState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    private func build() {
        // Outer shadow & hover-scale host (masksToBounds = false so drop shadow renders cleanly).
        orbShadowHost.wantsLayer = true
        orbShadowHost.layer?.masksToBounds = false
        orbShadowHost.layer?.cornerRadius = orbSize / 2
        orbShadowHost.translatesAutoresizingMaskIntoConstraints = false
        addSubview(orbShadowHost)

        // Real macOS behind-window frosted glass clipped to a crisp circle.
        glassView.blendingMode = .behindWindow
        glassView.state = .active
        glassView.material = .hudWindow
        glassView.wantsLayer = true
        glassView.layer?.cornerRadius = orbSize / 2
        glassView.layer?.masksToBounds = true
        glassView.translatesAutoresizingMaskIntoConstraints = false
        orbShadowHost.addSubview(glassView)

        // Frosted luminosity tint + crisp rim highlight matching Style V3.
        tintOverlay.wantsLayer = true
        tintOverlay.layer?.cornerRadius = orbSize / 2
        tintOverlay.layer?.borderWidth = 1.25
        tintOverlay.translatesAutoresizingMaskIntoConstraints = false
        orbShadowHost.addSubview(tintOverlay)

        // Branded Notionalia 3D cube mark (falls back to menu-bar template icon).
        if let logoURL = TranscriptWebView.webDirectory()?.appendingPathComponent("notionalia.svg"),
           let logo = NSImage(contentsOf: logoURL) {
            iconView.image = logo
        } else if let template = StatusIcon.image() {
            iconView.image = template
            iconView.contentTintColor = DesignTokens.textPrimary
        } else {
            iconView.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            iconView.contentTintColor = DesignTokens.textPrimary
        }
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        orbShadowHost.addSubview(iconView)

        // Unread reply indicator dot at top-right of the 46pt circle.
        unreadDot.wantsLayer = true
        unreadDot.layer?.cornerRadius = 5.5
        unreadDot.layer?.borderWidth = 1.5
        unreadDot.isHidden = true
        unreadDot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(unreadDot)

        NSLayoutConstraint.activate([
            orbShadowHost.centerXAnchor.constraint(equalTo: centerXAnchor),
            orbShadowHost.centerYAnchor.constraint(equalTo: centerYAnchor),
            orbShadowHost.widthAnchor.constraint(equalToConstant: orbSize),
            orbShadowHost.heightAnchor.constraint(equalToConstant: orbSize),

            glassView.leadingAnchor.constraint(equalTo: orbShadowHost.leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: orbShadowHost.trailingAnchor),
            glassView.topAnchor.constraint(equalTo: orbShadowHost.topAnchor),
            glassView.bottomAnchor.constraint(equalTo: orbShadowHost.bottomAnchor),

            tintOverlay.leadingAnchor.constraint(equalTo: orbShadowHost.leadingAnchor),
            tintOverlay.trailingAnchor.constraint(equalTo: orbShadowHost.trailingAnchor),
            tintOverlay.topAnchor.constraint(equalTo: orbShadowHost.topAnchor),
            tintOverlay.bottomAnchor.constraint(equalTo: orbShadowHost.bottomAnchor),

            iconView.centerXAnchor.constraint(equalTo: orbShadowHost.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: orbShadowHost.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),

            unreadDot.widthAnchor.constraint(equalToConstant: 11),
            unreadDot.heightAnchor.constraint(equalToConstant: 11),
            unreadDot.trailingAnchor.constraint(equalTo: orbShadowHost.trailingAnchor, constant: 1),
            unreadDot.topAnchor.constraint(equalTo: orbShadowHost.topAnchor, constant: -1),
        ])

        // Outer rotating arc shown while the agent is thinking/streaming.
        ringLayer.fillColor = NSColor.clear.cgColor
        ringLayer.lineWidth = 2.5
        ringLayer.lineCap = .round
        ringLayer.strokeStart = 0.0
        ringLayer.strokeEnd = 0.30
        ringLayer.isHidden = true
        layer?.addSublayer(ringLayer)
    }

    override func layout() {
        super.layout()
        let diameter: CGFloat = orbSize + 6
        let rect = CGRect(x: (bounds.width - diameter) / 2,
                          y: (bounds.height - diameter) / 2,
                          width: diameter,
                          height: diameter)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.bounds = CGRect(origin: .zero, size: rect.size)
        ringLayer.position = CGPoint(x: rect.midX, y: rect.midY)
        ringLayer.path = CGPath(ellipseIn: CGRect(origin: .zero, size: rect.size).insetBy(dx: 1.25, dy: 1.25),
                                transform: nil)
        orbShadowHost.layer?.shadowPath = CGPath(
            ellipseIn: CGRect(x: 0, y: 0, width: orbSize, height: orbSize),
            transform: nil)
        CATransaction.commit()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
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
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        if !isDragging { pressed = false }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        pressed = true
        isDragging = false
        mouseDownScreenPoint = NSEvent.mouseLocation
        windowStartOrigin = window.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - mouseDownScreenPoint.x
        let dy = now.y - mouseDownScreenPoint.y
        if !isDragging {
            guard hypot(dx, dy) >= 4.0 else { return }
            isDragging = true
            NSCursor.closedHand.set()
            onDragBegan?()
        }
        var nextOrigin = NSPoint(x: windowStartOrigin.x + dx, y: windowStartOrigin.y + dy)
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            nextOrigin.x = min(max(nextOrigin.x, visible.minX), max(visible.minX, visible.maxX - window.frame.width))
            nextOrigin.y = min(max(nextOrigin.y, visible.minY), max(visible.minY, visible.maxY - window.frame.height))
        }
        window.setFrameOrigin(nextOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        let wasDragging = isDragging
        isDragging = false
        pressed = false
        if wasDragging {
            NSCursor.pointingHand.set()
            if let origin = window?.frame.origin {
                onDragEnded?(origin)
            }
            return
        }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onExpand?()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let expand = NSMenuItem(title: L10n.t("capsule.tooltip"),
                                action: #selector(expandTapped), keyEquivalent: "")
        expand.target = self
        menu.addItem(expand)

        let canvas = NSMenuItem(title: L10n.t("capsule.open_canvas"),
                                action: #selector(openCanvasTapped), keyEquivalent: "")
        canvas.target = self
        menu.addItem(canvas)

        let reset = NSMenuItem(title: L10n.t("capsule.reset_position"),
                               action: #selector(resetPositionTapped), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)

        menu.addItem(.separator())

        let hide = NSMenuItem(title: L10n.t("header.close.tooltip"),
                              action: #selector(hideTapped), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        return menu
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance(animated: false)
    }

    private func refreshState() {
        let busy = activity == .thinking || activity == .streaming
        ringLayer.isHidden = !busy
        if busy {
            if ringLayer.animation(forKey: "spin") == nil {
                let anim = CABasicAnimation(keyPath: "transform.rotation.z")
                anim.fromValue = 0
                anim.toValue = -CGFloat.pi * 2
                anim.duration = 1.05
                anim.repeatCount = .infinity
                anim.isRemovedOnCompletion = false
                ringLayer.add(anim, forKey: "spin")
            }
        } else {
            ringLayer.removeAnimation(forKey: "spin")
        }

        unreadDot.isHidden = (activity != .unread)

        switch activity {
        case .idle:
            toolTip = L10n.t("capsule.tooltip")
        case .thinking:
            toolTip = [L10n.t("capsule.title"), L10n.t("capsule.thinking")].joined(separator: " · ")
        case .streaming:
            toolTip = [L10n.t("capsule.title"), L10n.t("capsule.streaming")].joined(separator: " · ")
        case .unread:
            toolTip = [L10n.t("capsule.title"), L10n.t("capsule.unread")].joined(separator: " · ")
        }
        refreshAppearance(animated: false)
    }

    /// Style V3: Native macOS frosted glass (`NSVisualEffectView`) + subtle
    /// translucent sheen and crisp rim highlight in both Light and Dark modes.
    private func refreshAppearance(animated: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = DesignTokens.isDark(self.effectiveAppearance)
            self.glassView.material = dark ? .hudWindow : .popover

            let overlayFill: NSColor
            let borderColor: NSColor
            let dotCutout: NSColor
            if dark {
                overlayFill = NSColor.white.withAlphaComponent(self.hovered ? 0.20 : 0.14)
                borderColor = NSColor.white.withAlphaComponent(self.hovered ? 0.48 : 0.34)
                dotCutout = NSColor(srgbRed: 0.23, green: 0.23, blue: 0.23, alpha: 1)
            } else {
                overlayFill = NSColor(srgbRed: 0.98, green: 0.975, blue: 0.97,
                                      alpha: self.hovered ? 0.90 : 0.78)
                borderColor = NSColor(srgbRed: 0.20, green: 0.19, blue: 0.17,
                                      alpha: self.hovered ? 0.34 : 0.22)
                dotCutout = NSColor(srgbRed: 0.98, green: 0.975, blue: 0.97, alpha: 1)
            }

            self.tintOverlay.layer?.backgroundColor = overlayFill.cgColor
            self.tintOverlay.layer?.borderColor = borderColor.cgColor

            if let hostLayer = self.orbShadowHost.layer {
                hostLayer.shadowColor = NSColor.black.cgColor
                hostLayer.shadowOpacity = dark ? (self.hovered ? 0.52 : 0.42) : (self.hovered ? 0.22 : 0.15)
                hostLayer.shadowOffset = CGSize(width: 0, height: -2)
                hostLayer.shadowRadius = self.hovered ? 9 : 6
                hostLayer.shadowPath = CGPath(
                    ellipseIn: CGRect(x: 0, y: 0, width: self.orbSize, height: self.orbSize),
                    transform: nil)
            }

            self.ringLayer.strokeColor = DesignTokens.accent.cgColor
            self.unreadDot.layer?.backgroundColor = DesignTokens.accent.cgColor
            self.unreadDot.layer?.borderColor = dotCutout.cgColor

            let scale: CGFloat = self.pressed && !self.isDragging ? 0.94 : (self.hovered ? 1.06 : 1.0)

            let applyTransform = {
                self.alphaValue = 1.0
                if let hostLayer = self.orbShadowHost.layer {
                    let b = hostLayer.bounds
                    var t = CATransform3DIdentity
                    t = CATransform3DTranslate(t, b.midX, b.midY, 0)
                    t = CATransform3DScale(t, scale, scale, 1)
                    t = CATransform3DTranslate(t, -b.midX, -b.midY, 0)
                    hostLayer.transform = t
                }
            }
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    ctx.allowsImplicitAnimation = true
                    applyTransform()
                }
            } else {
                applyTransform()
            }
        }
    }

    @objc private func expandTapped() { onExpand?() }
    @objc private func openCanvasTapped() { onOpenCanvas?() }
    @objc private func resetPositionTapped() { onResetPosition?() }
    @objc private func hideTapped() { onHide?() }
}
