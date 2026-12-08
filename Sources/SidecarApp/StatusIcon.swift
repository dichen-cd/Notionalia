import AppKit

/// The menu bar mark. It is the app icon's front panel (rounded square + N)
/// as a monochrome template image, so macOS tints it for light, dark and
/// highlighted menu bars. The vector lives in `Resources/menubar.svg`.
///
/// The SVG is rasterised into a bitmap: an SVG-backed `NSImage` keeps its own
/// dark pixels and does not get the menu bar's template tint, which makes the
/// item invisible on a dark bar.
enum StatusIcon {
    static let pointSize: CGFloat = 18
    private static let scale = 3

    static func image() -> NSImage? {
        let candidates: [URL?] = [
            Bundle.module.url(forResource: "menubar", withExtension: "svg",
                              subdirectory: "Resources"),
            Bundle.module.url(forResource: "menubar", withExtension: "svg"),
        ]
        guard let url = candidates.compactMap({ $0 }).first,
              let svg = NSImage(contentsOf: url) else { return nil }

        let pixels = Int(pointSize) * scale
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                                            pixelsWide: pixels, pixelsHigh: pixels,
                                            bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0) else {
            return nil
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: pixels, height: pixels).fill(using: .copy)
        svg.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()

        bitmap.size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize))
        image.addRepresentation(bitmap)
        image.isTemplate = true
        return image
    }
}
