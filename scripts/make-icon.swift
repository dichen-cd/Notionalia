import AppKit

// Renders the app icon from the vector source (scripts/icon.svg): a white
// three-dimensional page with a serif N, on a warm off-white rounded plate.
// Keeping the artwork in SVG means the mark can be edited without touching
// code; this script only adds the macOS plate, inset and shadow.
//
// Usage: swift scripts/make-icon.swift [output.png] [source.svg]
let canvas: CGFloat = 1024
let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/AppIcon-1024.png"
let sourcePath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "scripts/icon.svg"

guard let source = NSImage(contentsOfFile: sourcePath) else {
    FileHandle.standardError.write(Data("icon: cannot read \(sourcePath)\n".utf8))
    exit(1)
}

let image = NSImage(size: NSSize(width: canvas, height: canvas))
image.lockFocus()

// macOS icon grid: the plate is the canvas with a 184pt corner radius.
let plate = NSColor(srgbRed: 0.972, green: 0.969, blue: 0.960, alpha: 1)
plate.setFill()
NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: canvas, height: canvas),
             xRadius: 184, yRadius: 184).fill()

let inset: CGFloat = 0.075
let available = canvas * (1 - inset * 2)
let scale = min(available / source.size.width, available / source.size.height)
let width = source.size.width * scale
let height = source.size.height * scale
let rect = NSRect(x: (canvas - width) / 2, y: (canvas - height) / 2,
                  width: width, height: height)

NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowBlurRadius = 26
shadow.shadowOffset = NSSize(width: 0, height: -9)
shadow.shadowColor = NSColor.black.withAlphaComponent(0.16)
shadow.set()
source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
NSGraphicsContext.restoreGraphicsState()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("icon: render failed\n".utf8))
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outputPath))
print(outputPath)
