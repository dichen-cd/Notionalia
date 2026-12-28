import AppKit

/// AppKit side of the Notion-flat design system. Values mirror
/// `web/app.css`; see plan §13 (M2.5) for the rationale. No material blur and
/// no window border, so the panel has no glass edge highlight.
enum DesignTokens {
    static let cornerRadius: CGFloat = 12
    static let controlRadius: CGFloat = 8
    static let composerRadius: CGFloat = 16

    /// Typography scale matched to Notion Desktop and the web transcript
    /// (`--fs-body: 15px` in `web/app.css`).
    static let bodyFontSize: CGFloat = 15
    static let uiFontSize: CGFloat = 14
    static let secondaryFontSize: CGFloat = 13
    static let captionFontSize: CGFloat = 12

    static func bodyFont(weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: bodyFontSize, weight: weight)
    }

    static func uiFont(weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: uiFontSize, weight: weight)
    }

    static func secondaryFont(weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: secondaryFontSize, weight: weight)
    }

    static func captionFont(weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: captionFontSize, weight: weight)
    }

    static func monoFont(weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: captionFontSize, weight: weight)
    }

    static let background = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.098, green: 0.098, blue: 0.098, alpha: 1)
                           : .white
    }

    static let surface = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.125, green: 0.125, blue: 0.125, alpha: 1)
                           : NSColor(srgbRed: 0.984, green: 0.982, blue: 0.978, alpha: 1)
    }

    static let fieldBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.129, green: 0.129, blue: 0.129, alpha: 1)
                           : .white
    }

    static let composerBorder = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(white: 1, alpha: 0.11)
                           : NSColor(srgbRed: 0.890, green: 0.886, blue: 0.874, alpha: 1)
    }

    static let composerBorderFocused = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(white: 1, alpha: 0.22)
                           : NSColor(srgbRed: 0.780, green: 0.774, blue: 0.758, alpha: 1)
    }

    static let pillBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.173, green: 0.173, blue: 0.173, alpha: 1)
                           : NSColor(srgbRed: 0.945, green: 0.941, blue: 0.933, alpha: 1)
    }

    static let pillHoverBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.215, green: 0.215, blue: 0.215, alpha: 1)
                           : NSColor(srgbRed: 0.906, green: 0.902, blue: 0.890, alpha: 1)
    }

    static let hoverBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(white: 1, alpha: 0.075)
                           : NSColor(white: 0, alpha: 0.05)
    }

    /// Notion-style slate-blue status cap docked on top of the composer card.
    static let capActiveBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.114, green: 0.184, blue: 0.278, alpha: 1)
                           : NSColor(srgbRed: 0.929, green: 0.957, blue: 0.992, alpha: 1)
    }

    static let capNeutralBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.153, green: 0.153, blue: 0.153, alpha: 1)
                           : NSColor(srgbRed: 0.961, green: 0.957, blue: 0.949, alpha: 1)
    }

    static let capWarningBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.215, green: 0.165, blue: 0.090, alpha: 1)
                           : NSColor(srgbRed: 0.992, green: 0.961, blue: 0.902, alpha: 1)
    }

    /// OpenCode TUI-aligned mode colors: Plan = warm amber/yellow, Build = blue.
    static let planTint = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.910, green: 0.722, blue: 0.361, alpha: 1)
                           : NSColor(srgbRed: 0.659, green: 0.420, blue: 0.078, alpha: 1)
    }

    static let planPillBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.910, green: 0.722, blue: 0.361, alpha: 0.14)
                           : NSColor(srgbRed: 0.851, green: 0.549, blue: 0.102, alpha: 0.13)
    }

    static let planPillHover = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.910, green: 0.722, blue: 0.361, alpha: 0.22)
                           : NSColor(srgbRed: 0.851, green: 0.549, blue: 0.102, alpha: 0.20)
    }

    static let buildTint = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.353, green: 0.663, blue: 0.933, alpha: 1)
                           : NSColor(srgbRed: 0.118, green: 0.459, blue: 0.812, alpha: 1)
    }

    static let buildPillBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.290, green: 0.624, blue: 0.910, alpha: 0.15)
                           : NSColor(srgbRed: 0.137, green: 0.514, blue: 0.886, alpha: 0.11)
    }

    static let buildPillHover = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.290, green: 0.624, blue: 0.910, alpha: 0.24)
                           : NSColor(srgbRed: 0.137, green: 0.514, blue: 0.886, alpha: 0.18)
    }

    static let sendIdleBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.196, green: 0.196, blue: 0.196, alpha: 1)
                           : NSColor(srgbRed: 0.914, green: 0.910, blue: 0.898, alpha: 1)
    }

    static let border = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.188, green: 0.188, blue: 0.188, alpha: 1)
                           : NSColor(srgbRed: 0.902, green: 0.898, blue: 0.890, alpha: 1)
    }

    static let textPrimary = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.914, green: 0.914, blue: 0.906, alpha: 1)
                           : NSColor(srgbRed: 0.196, green: 0.188, blue: 0.173, alpha: 1)
    }

    static let textSecondary = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.647, green: 0.643, blue: 0.631, alpha: 1)
                           : NSColor(srgbRed: 0.373, green: 0.369, blue: 0.357, alpha: 1)
    }

    static let textTertiary = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.541, green: 0.537, blue: 0.525, alpha: 1)
                           : NSColor(srgbRed: 0.451, green: 0.447, blue: 0.431, alpha: 1)
    }

    static let accent = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.290, green: 0.624, blue: 0.910, alpha: 1)
                           : NSColor(srgbRed: 0.137, green: 0.514, blue: 0.886, alpha: 1)
    }

    static let danger = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.878, green: 0.424, blue: 0.400, alpha: 1)
                           : NSColor(srgbRed: 0.831, green: 0.298, blue: 0.278, alpha: 1)
    }

    static let success = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.373, green: 0.647, blue: 0.478, alpha: 1)
                           : NSColor(srgbRed: 0.267, green: 0.514, blue: 0.380, alpha: 1)
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
