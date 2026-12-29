import AppKit

// Finder draws both icons. Leave room for names and the Applications alias badge.
func render(scale: Int) throws {
    let width = 560, height = 242
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    let arrow = NSBezierPath()
    let y = CGFloat(height - 105)
    arrow.move(to: NSPoint(x: 233, y: y))
    arrow.line(to: NSPoint(x: 327, y: y))
    arrow.move(to: NSPoint(x: 311, y: y - 16))
    arrow.line(to: NSPoint(x: 327, y: y))
    arrow.line(to: NSPoint(x: 311, y: y + 16))
    arrow.lineWidth = 4
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(srgbRed: 0.83, green: 0.13, blue: 0.23, alpha: 1).setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 1 ? "" : "@2x"
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/installer\(suffix).png"))
}
try render(scale: 1)
try render(scale: 2)
