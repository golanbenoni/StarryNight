import AppKit

// Draw the original app icon at every macOS icon size. No external assets needed.
guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: make-icon.swift output.iconset")
}
let outputURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func polygon(_ points: [CGPoint], fill: NSColor) {
    let path = NSBezierPath()
    path.move(to: points[0])
    for point in points.dropFirst() { path.line(to: point) }
    path.close()
    fill.setFill()
    path.fill()
}

func drawIcon(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    let shape = NSBezierPath(roundedRect: CGRect(x: 48, y: 48, width: 928, height: 928), xRadius: 208, yRadius: 208)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowBlurRadius = 22
    shadow.set()
    color(0.02, 0.04, 0.10).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    shape.addClip()
    NSGradient(colors: [color(0.015, 0.025, 0.09), color(0.07, 0.19, 0.26), color(0.17, 0.34, 0.36)])!
        .draw(in: CGRect(x: 48, y: 48, width: 928, height: 928), angle: -90)

    // A soft ribbon of northern light.
    for index in (0..<24).reversed() {
        let ribbon = NSBezierPath()
        ribbon.move(to: CGPoint(x: 150, y: 540))
        ribbon.curve(to: CGPoint(x: 950, y: 845), controlPoint1: CGPoint(x: 360, y: 970), controlPoint2: CGPoint(x: 620, y: 590))
        ribbon.lineWidth = CGFloat(index) * 5 + 8
        ribbon.lineCapStyle = .round
        color(0.20, 0.91, 0.70, 0.012 + CGFloat(24 - index) * 0.0006).setStroke()
        ribbon.stroke()
    }

    var randomState: UInt64 = 42
    func random() -> CGFloat {
        randomState = 2862933555777941757 &* randomState &+ 3037000493
        return CGFloat((randomState >> 33) & 0xffff) / CGFloat(0xffff)
    }
    for _ in 0..<100 {
        let x = 90 + random() * 840
        let y = 420 + random() * 480
        let radius = 0.9 + random() * 2.3
        color(0.80, 0.90, 1, 0.35 + random() * 0.60).setFill()
        NSBezierPath(ovalIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)).fill()
    }
    // Moon and the cool glow around it.
    for index in (1...20).reversed() {
        let growth = CGFloat(index) * 4
        color(0.60, 0.83, 1, 0.012).setFill()
        NSBezierPath(ovalIn: CGRect(x: 675 - growth, y: 674 - growth, width: 108 + growth * 2, height: 108 + growth * 2)).fill()
    }
    color(0.91, 0.96, 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: 675, y: 674, width: 108, height: 108)).fill()
    color(0.055, 0.13, 0.21).setFill()
    NSBezierPath(ovalIn: CGRect(x: 701, y: 698, width: 98, height: 98)).fill()

    polygon([CGPoint(x: 30, y: 360), CGPoint(x: 236, y: 615), CGPoint(x: 340, y: 470), CGPoint(x: 465, y: 626), CGPoint(x: 700, y: 325), CGPoint(x: 1024, y: 492), CGPoint(x: 1024, y: 190), CGPoint(x: 30, y: 190)], fill: color(0.09, 0.18, 0.25))
    polygon([CGPoint(x: 174, y: 534), CGPoint(x: 236, y: 615), CGPoint(x: 286, y: 545), CGPoint(x: 246, y: 560), CGPoint(x: 219, y: 547)], fill: color(0.51, 0.67, 0.72))
    polygon([CGPoint(x: 410, y: 554), CGPoint(x: 465, y: 626), CGPoint(x: 539, y: 532), CGPoint(x: 472, y: 566), CGPoint(x: 450, y: 550)], fill: color(0.45, 0.62, 0.69))
    polygon([CGPoint(x: 20, y: 335), CGPoint(x: 183, y: 446), CGPoint(x: 365, y: 296), CGPoint(x: 600, y: 427), CGPoint(x: 790, y: 284), CGPoint(x: 1024, y: 397), CGPoint(x: 1024, y: 70), CGPoint(x: 20, y: 70)], fill: color(0.025, 0.08, 0.14))
    NSGradient(colors: [color(0.04, 0.14, 0.20), color(0.015, 0.04, 0.09)])!
        .draw(in: CGRect(x: 48, y: 48, width: 928, height: 205), angle: -90)
    for index in 0..<9 {
        let y = CGFloat(77 + index * 19)
        let width = CGFloat(240 - index * 17)
        let line = NSBezierPath()
        line.move(to: CGPoint(x: 633 - width / 2, y: y))
        line.line(to: CGPoint(x: 633 + width / 2, y: y))
        line.lineWidth = 3
        color(0.32, 0.63, 0.67, CGFloat(index + 2) * 0.025).setStroke()
        line.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try drawIcon(pixels: size).write(to: outputURL.appendingPathComponent("icon_\(size)x\(size).png"))
    try drawIcon(pixels: size * 2).write(to: outputURL.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
