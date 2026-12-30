import Foundation
import CoreGraphics

/// Panel placement rules, kept pure so they can be tested without AppKit.
///
/// All rectangles use AppKit screen coordinates (origin bottom-left, y up).
public struct PanelGeometry: Equatable {
    public var width: CGFloat
    /// A height the user dragged to. `nil` keeps the window-relative ratio.
    public var height: CGFloat?
    public var minWidth: CGFloat
    public var maxWidth: CGFloat
    public var heightRatio: CGFloat
    public var gap: CGFloat
    public var minHeight: CGFloat

    public init(width: CGFloat = 440,
                height: CGFloat? = nil,
                minWidth: CGFloat = 360,
                maxWidth: CGFloat = 720,
                heightRatio: CGFloat = 0.75,
                gap: CGFloat = 12,
                minHeight: CGFloat = 400) {
        self.width = width
        self.height = height
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.heightRatio = heightRatio
        self.gap = gap
        self.minHeight = minHeight
    }
}

/// Where the panel goes and how it got there.
public struct PanelPlacementResult: Equatable {
    public let frame: CGRect
    /// True when the screen had no room beside the window, so the panel
    /// overlaps the window's right edge instead.
    public let overlays: Bool
    public let collapsed: Bool
}

public enum PanelPlacement {
    /// Floating circular orb window size when minimized (46×46pt visible circle
    /// + 5pt halo on each side for shadow, hover scale, activity ring, and
    /// unread badge).
    public static let collapsedSize = CGSize(width: 56, height: 56)
    public static let collapsedInsetX: CGFloat = 14
    /// Fallback distance above Notion's bottom edge when Notion's native AI
    /// button isn't detected in the Accessibility tree.
    public static let collapsedFallbackBottomInset: CGFloat = 104
    /// Clear gap between the top of Notion's native AI button frame and the
    /// bottom of our 56×56 orb window (clears Notion AI's cat ears cleanly).
    public static let collapsedGapAboveAIButton: CGFloat = 20

    /// Frame for the panel next to `notion` inside `screen` (usually the
    /// screen's `visibleFrame`). `offset` is the user's remembered drag offset
    /// for the expanded panel; `orbOffset` and `notionAIButton` (AppKit coords)
    /// position the minimized floating orb.
    public static func placement(notion: CGRect,
                                 screen: CGRect,
                                 geometry: PanelGeometry,
                                 offset: CGSize = .zero,
                                 collapsed: Bool = false,
                                 notionAIButton: CGRect? = nil,
                                 orbOffset: CGSize = .zero) -> PanelPlacementResult {
        guard notion.width > 0, notion.height > 0, screen.width > 0, screen.height > 0 else {
            return PanelPlacementResult(frame: .zero, overlays: false, collapsed: collapsed)
        }

        if collapsed {
            return collapsedPlacement(notion: notion, screen: screen,
                                      notionAIButton: notionAIButton,
                                      orbOffset: orbOffset)
        }

        let width = min(max(geometry.width, geometry.minWidth), geometry.maxWidth)
        let maxHeight = max(geometry.minHeight, screen.height - 24)
        let requested = geometry.height ?? notion.height * geometry.heightRatio
        let height = min(max(requested, geometry.minHeight), maxHeight)

        // Flush to the right edge, outside the window when the screen allows it.
        let outsideX = notion.maxX + geometry.gap
        let overlays = outsideX + width > screen.maxX

        var panelWidth = width
        var x: CGFloat
        if overlays {
            // The plan asks for the panel to sit just inside the right edge.
            panelWidth = min(width, max(geometry.minWidth, notion.width - 16))
            x = notion.maxX - panelWidth - 8
        } else {
            x = outsideX
        }
        x += offset.width

        var y = notion.midY - height / 2 + offset.height

        x = min(max(x, screen.minX), max(screen.minX, screen.maxX - panelWidth))
        y = min(max(y, screen.minY), max(screen.minY, screen.maxY - height))

        let frame = CGRect(x: x, y: y, width: panelWidth, height: height)
        return PanelPlacementResult(frame: frame, overlays: overlays, collapsed: false)
    }

    public static func frame(notion: CGRect,
                             screen: CGRect,
                             geometry: PanelGeometry,
                             offset: CGSize = .zero,
                             collapsed: Bool = false) -> CGRect {
        placement(notion: notion, screen: screen, geometry: geometry,
                  offset: offset, collapsed: collapsed).frame
    }

    /// Frame for full-content Canvas mode, anchored precisely to Notion's main
    /// content pane (`contentCanvas`, already in AppKit coords). Falls back to
    /// `notionWindow` inset from the top by `tabBarInset` so Notion's top tab
    /// bar always stays exposed and clickable.
    public static func canvasPlacement(notionWindow: CGRect,
                                       contentCanvas: CGRect?,
                                       screen: CGRect,
                                       tabBarInset: CGFloat = 40) -> PanelPlacementResult {
        guard notionWindow.width > 0, notionWindow.height > 0,
              screen.width > 0, screen.height > 0 else {
            return PanelPlacementResult(frame: .zero, overlays: true, collapsed: false)
        }

        let raw: CGRect
        if let contentCanvas, contentCanvas.width >= 320, contentCanvas.height >= 240 {
            raw = contentCanvas
        } else {
            let h = max(240, notionWindow.height - tabBarInset)
            raw = CGRect(x: notionWindow.minX, y: notionWindow.minY,
                         width: notionWindow.width, height: h)
        }

        let clipped = raw.intersection(screen)
        let target = (!clipped.isNull && clipped.width >= 320 && clipped.height >= 240)
            ? clipped
            : clamped(raw, to: screen)
        return PanelPlacementResult(frame: target, overlays: true, collapsed: false)
    }

    /// Converts an Accessibility (top-left origin, y down) rectangle into
    /// AppKit screen coordinates. The primary display defines the origin.
    public static func appKitFrame(fromAX rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX,
               y: primaryHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    /// Default anchor origin for the minimized floating orb (before applying
    /// the user's custom drag offset). Positioned directly above Notion's native
    /// AI button when detected so it tracks Notion's bottom bar dynamically.
    public static func collapsedDefaultOrigin(notion: CGRect,
                                              notionAIButton: CGRect? = nil) -> CGPoint {
        let size = collapsedSize
        if let ai = notionAIButton, ai.width > 0, ai.height > 0 {
            let x = (ai.midX - size.width / 2).rounded()
            let y = (ai.maxY + collapsedGapAboveAIButton).rounded()
            return CGPoint(x: x, y: y)
        }
        return CGPoint(x: notion.maxX - size.width - collapsedInsetX,
                       y: notion.minY + collapsedFallbackBottomInset)
    }

    private static func collapsedPlacement(notion: CGRect,
                                           screen: CGRect,
                                           notionAIButton: CGRect?,
                                           orbOffset: CGSize) -> PanelPlacementResult {
        let size = collapsedSize
        let base = collapsedDefaultOrigin(notion: notion, notionAIButton: notionAIButton)
        let rect = CGRect(x: base.x + orbOffset.width,
                          y: base.y + orbOffset.height,
                          width: size.width,
                          height: size.height)
        return PanelPlacementResult(frame: clamped(rect, to: screen),
                                    overlays: true,
                                    collapsed: true)
    }

    private static func clamped(_ rect: CGRect, to screen: CGRect) -> CGRect {
        var r = rect
        r.origin.x = min(max(r.minX, screen.minX), max(screen.minX, screen.maxX - r.width))
        r.origin.y = min(max(r.minY, screen.minY), max(screen.minY, screen.maxY - r.height))
        return r
    }
}
