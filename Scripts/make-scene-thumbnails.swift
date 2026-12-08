import AppKit

// Use reviewed renders of our own Metal scenes, never third-party artwork.
// swift Scripts/make-scene-thumbnails.swift build/verification Resources
let args = CommandLine.arguments
guard args.count == 3 else { fatalError("Pass the verified render directory and resource directory") }
let source = URL(fileURLWithPath: args[1])
let output = URL(fileURLWithPath: args[2])
let names = ["alpine-lake", "desert-dunes", "moonlit-coast", "legacy-starry-night-mature", "starlight-city-night", "starship-tng", "pony-night-rain", "narnia-lantern-waste", "back-to-the-future"]
let images = names.map { name -> NSImage in
    guard let image = NSImage(contentsOf: source.appendingPathComponent(name + ".png")) else { fatalError("Missing render: \(name)") }
    return image
}
func save(width: Int, height: Int, name: String, draw: (NSRect) -> Void) {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { fatalError("Bitmap") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    draw(NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    try! bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name), options: .atomic)
}
for (index, image) in images.enumerated() {
    save(width: 256, height: 176, name: "Scene-\(index).png") { frame in image.draw(in: frame) }
}
// The native grid uses thumbnail.png (90×58) and thumbnail@2x.png (180×116).
for scale in [1, 2] {
    save(width: 90 * scale, height: 58 * scale, name: scale == 1 ? "thumbnail.png" : "thumbnail@2x.png") { frame in
        NSColor.black.setFill(); frame.fill()
        let halfW = frame.width / 2, halfH = frame.height / 2
        for (slot, scene) in [0, 5, 4, 6].enumerated() {
            let rect = NSRect(x: CGFloat(slot % 2) * halfW, y: CGFloat(slot / 2) * halfH, width: halfW, height: halfH)
            images[scene].draw(in: rect)
        }
    }
}
print("Created \(images.count) scene previews and Retina screen saver thumbnails")
