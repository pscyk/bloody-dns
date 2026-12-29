import AppKit

// Draw directly at each icon size. No image assets or additional dependencies.
func draw(_ side: Int, _ output: String) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
    let scale = CGFloat(side) / 1024
    NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
    let shape = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 196, yRadius: 196)
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -16 * scale)
    shadow.shadowBlurRadius = 26 * scale
    shadow.shadowColor = .black.withAlphaComponent(0.28)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [
        NSColor(srgbRed: 1.0, green: 0.37, blue: 0.35, alpha: 1),
        NSColor(srgbRed: 0.85, green: 0.11, blue: 0.22, alpha: 1),
        NSColor(srgbRed: 0.43, green: 0.04, blue: 0.18, alpha: 1)
    ])!.draw(in: shape, angle: -65)
    NSColor.white.withAlphaComponent(0.26).setStroke()
    shape.lineWidth = 5
    shape.stroke()
    let center = NSPoint(x: 512, y: 510)
    for (index, radius) in [268.0, 158.0].enumerated() {
        let angle: CGFloat = index == 0 ? 43 : 223
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: angle + 30, endAngle: angle + 330)
        arc.lineWidth = 54
        arc.lineCapStyle = .round
        NSColor.white.setStroke()
        arc.stroke()
        NSColor(srgbRed: 1, green: 0.78, blue: 0.67, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x + radius * cos(angle * .pi/180) - 45,
            y: center.y + radius * sin(angle * .pi/180) - 45, width: 90, height: 90)).fill()
    }
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: 454, y: 452, width: 116, height: 116)).fill()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
}
for n in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let suffix = factor == 1 ? "" : "@2x"
        try draw(n * factor, ".build/AppIcon.iconset/icon_\(n)x\(n)\(suffix).png")
    }
}
