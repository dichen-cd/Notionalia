import AppKit

/// AppKit side of the Notion-flat design system. Values mirror
/// `web/app.css`; see plan §13 (M2.5) for the rationale. No material blur and
/// no window border, so the panel has no glass edge highlight.
enum DesignTokens {
    static let cornerRadius: CGFloat = 10
    static let controlRadius: CGFloat = 7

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
        isDark(appearance) ? NSColor(srgbRed: 0.137, green: 0.137, blue: 0.137, alpha: 1)
                           : NSColor(srgbRed: 0.976, green: 0.973, blue: 0.969, alpha: 1)
    }

    static let fieldBackground = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(srgbRed: 0.145, green: 0.145, blue: 0.145, alpha: 1)
                           : NSColor(srgbRed: 0.976, green: 0.973, blue: 0.969, alpha: 1)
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
