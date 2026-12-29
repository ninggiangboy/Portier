// Draws the background of the disk image window: a soft light panel with an arrow
// from the app to the Applications folder. Finder writes the icon names in black
// over a background picture, so it has to stay light.
// Usage: swift draw-dmg-background.swift <output.tiff> <width> <height>
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 4, let width = Int(arguments[2]), let height = Int(arguments[3]) else {
    fatalError("usage: draw-dmg-background.swift <output.tiff> <width> <height>")
}
let size = NSSize(width: width, height: height)

func draw() {
    NSGradient(
        starting: NSColor(srgbRed: 0.99, green: 0.98, blue: 0.95, alpha: 1),
        ending: NSColor(srgbRed: 0.90, green: 0.88, blue: 0.80, alpha: 1)
    )!.draw(in: NSRect(origin: .zero, size: size), angle: -90)

    // Sits level with the middle of the icons, which Finder measures from the top.
    let middle = NSPoint(x: size.width / 2, y: size.height - 180)
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: middle.x - 32, y: middle.y))
    arrow.line(to: NSPoint(x: middle.x + 32, y: middle.y))
    arrow.move(to: NSPoint(x: middle.x + 12, y: middle.y + 20))
    arrow.line(to: NSPoint(x: middle.x + 32, y: middle.y))
    arrow.line(to: NSPoint(x: middle.x + 12, y: middle.y - 20))
    arrow.lineWidth = 7
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(srgbRed: 0.11, green: 0.33, blue: 0.27, alpha: 1).setStroke()
    arrow.stroke()
}

// One picture for normal screens and one for Retina, in the same file.
let pictures = [1, 2].map { scale in
    let picture = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!.retagging(with: .sRGB)!
    picture.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return picture
}
try NSBitmapImageRep.representationOfImageReps(in: pictures, using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
    .write(to: URL(fileURLWithPath: arguments[1]))
