import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Original, code-drawn hull lettering, referenced to the production miniature's
// wide rounded-square glyphs. No third-party font or photograph is packaged.
// RGB stores disjoint coverage: navy fill / red hairline / pale separator.
// Texture coordinates begin at the top left; each of the four tiles is 2048×256.
let atlasWidth = 2048, atlasHeight = 1024
guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make-registry.swift output.png [paint-preview.png]\n", stderr)
    exit(2)
}

func polygon(_ points: [(CGFloat, CGFloat)], radius: CGFloat = 0.025) -> CGPath {
    let path = CGMutablePath()
    for i in points.indices {
        let p = CGPoint(x: points[i].0, y: points[i].1)
        let a = CGPoint(x: points[(i + points.count - 1) % points.count].0,
                        y: points[(i + points.count - 1) % points.count].1)
        let b = CGPoint(x: points[(i + 1) % points.count].0,
                        y: points[(i + 1) % points.count].1)
        func inset(_ v: CGPoint) -> CGPoint {
            let d = hypot(v.x - p.x, v.y - p.y)
            let f = min(0.23, radius / max(d, 0.001))
            return CGPoint(x: p.x + (v.x - p.x) * f, y: p.y + (v.y - p.y) * f)
        }
        let before = inset(a), after = inset(b)
        if i == 0 { path.move(to: before) } else { path.addLine(to: before) }
        path.addQuadCurve(to: after, control: p)
    }
    path.closeSubpath()
    return path
}

func glyph(_ character: Character) -> (CGPath, CGFloat) {
    let p = CGMutablePath()
    let w: CGFloat = character == "I" ? 0.28 : character == "1" ? 0.49 : 0.94
    func poly(_ points: [(CGFloat, CGFloat)]) { p.addPath(polygon(points)) }
    func round(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ r: CGFloat) {
        p.addRoundedRect(in: CGRect(x: x, y: y, width: width, height: height), cornerWidth: r, cornerHeight: r)
    }
    switch character {
    case "N": poly([(0,0),(0.19,0),(0.19,0.70),(0.75,0),(0.94,0),(0.94,1),(0.75,1),(0.75,0.30),(0.19,1),(0,1)])
    case "C":
        p.move(to: CGPoint(x:0.94,y:0.76)); p.addLine(to: CGPoint(x:0.94,y:0.88))
        p.addQuadCurve(to: CGPoint(x:0.82,y:1), control: CGPoint(x:0.94,y:1))
        p.addLine(to: CGPoint(x:0.12,y:1))
        p.addQuadCurve(to: CGPoint(x:0,y:0.88), control: CGPoint(x:0,y:1))
        p.addLine(to: CGPoint(x:0,y:0.12))
        p.addQuadCurve(to: CGPoint(x:0.12,y:0), control: CGPoint(x:0,y:0))
        p.addLine(to: CGPoint(x:0.82,y:0))
        p.addQuadCurve(to: CGPoint(x:0.94,y:0.12), control: CGPoint(x:0.94,y:0))
        for point in [CGPoint(x:0.94,y:0.24),CGPoint(x:0.74,y:0.24),CGPoint(x:0.74,y:0.19),CGPoint(x:0.20,y:0.19),CGPoint(x:0.20,y:0.81),CGPoint(x:0.74,y:0.81),CGPoint(x:0.74,y:0.76)] { p.addLine(to: point) }
        p.closeSubpath()
    case "0", "O": round(0,0,0.94,1,0.12); round(0.20,0.19,0.54,0.62,0.045)
    case "D":
        p.move(to: .zero); p.addLine(to: CGPoint(x:0.76,y:0))
        p.addQuadCurve(to: CGPoint(x:0.94,y:0.18), control: CGPoint(x:0.94,y:0))
        p.addLine(to: CGPoint(x:0.94,y:0.82))
        p.addQuadCurve(to: CGPoint(x:0.76,y:1), control: CGPoint(x:0.94,y:1))
        p.addLine(to: CGPoint(x:0,y:1)); p.closeSubpath()
        p.move(to: CGPoint(x:0.20,y:0.19)); p.addLine(to: CGPoint(x:0.64,y:0.19))
        p.addQuadCurve(to: CGPoint(x:0.74,y:0.29), control: CGPoint(x:0.74,y:0.19))
        p.addLine(to: CGPoint(x:0.74,y:0.71))
        p.addQuadCurve(to: CGPoint(x:0.64,y:0.81), control: CGPoint(x:0.74,y:0.81))
        p.addLine(to: CGPoint(x:0.20,y:0.81)); p.closeSubpath()
    case "1": poly([(0,0.76),(0.21,1),(0.49,1),(0.49,0),(0.27,0),(0.27,0.76)])
    case "7": poly([(0,1),(0.94,1),(0.94,0.82),(0.43,0),(0.17,0),(0.69,0.80),(0,0.80)])
    case "-": round(0,0.41,0.53,0.18,0.015); return (p,0.53)
    case ".": round(0,0,0.15,0.16,0.018); return (p,0.15)
    case " ": return (p,0.38)
    case "U": poly([(0,1),(0.20,1),(0.20,0.19),(0.74,0.19),(0.74,1),(0.94,1),(0.94,0.11),(0.84,0),(0.10,0),(0,0.11)])
    case "S": poly([(0.94,0.78),(0.74,0.78),(0.74,0.81),(0.20,0.81),(0.20,0.60),(0.84,0.60),(0.94,0.50),(0.94,0.11),(0.84,0),(0.10,0),(0,0.11),(0,0.23),(0.20,0.23),(0.20,0.19),(0.74,0.19),(0.74,0.40),(0.10,0.40),(0,0.50),(0,0.89),(0.10,1),(0.84,1),(0.94,0.89)])
    case "E": poly([(0,0),(0.94,0),(0.94,0.19),(0.20,0.19),(0.20,0.41),(0.80,0.41),(0.80,0.60),(0.20,0.60),(0.20,0.81),(0.94,0.81),(0.94,1),(0,1)])
    case "T": poly([(0,1),(0.94,1),(0.94,0.80),(0.57,0.80),(0.57,0),(0.37,0),(0.37,0.80),(0,0.80)])
    case "R", "P":
        if character == "R" {
            poly([(0,0),(0.20,0),(0.20,0.40),(0.46,0.40),(0.73,0),(0.98,0),(0.70,0.42),(0.84,0.42),(0.94,0.53),(0.94,0.89),(0.84,1),(0,1)])
        } else {
            poly([(0,0),(0.20,0),(0.20,0.40),(0.74,0.40),(0.94,0.53),(0.94,0.89),(0.84,1),(0,1)])
        }
        round(0.20,0.59,0.54,0.22,0.035)
    case "I": round(0,0,0.28,1,0.01)
    default: break
    }
    return (p,w)
}

func lettering(_ text: String, in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    var cursor: CGFloat = 0
    for c in text {
        let (g,w) = glyph(c)
        let shift = CGAffineTransform(translationX: cursor, y: 0)
        path.addPath(g, transform: shift)
        cursor += w + 0.19
    }
    cursor -= 0.19
    var transform = CGAffineTransform(a: rect.width / cursor, b: 0, c: 0, d: rect.height,
                                     tx: rect.minX, ty: rect.minY)
    return path.copy(using: &transform)!
}

let markings = CGMutablePath()
// CG drawing is bottom-up. The exported PNG and Metal loader both use top-left.
markings.addPath(lettering("NCC-1701-D", in: CGRect(x: 42, y: 804, width: 1964, height: 180)))
markings.addPath(lettering("U.S.S. ENTERPRISE", in: CGRect(x: 58, y: 556, width: 1932, height: 164)))
markings.addPath(lettering("NCC-1701-D", in: CGRect(x: 62, y: 302, width: 1924, height: 164)))
// A smaller name treatment is available for later hull-detail views; the shader
// positions the nacelle pinstriping independently.
markings.addPath(lettering("U.S.S. ENTERPRISE", in: CGRect(x: 330, y: 80, width: 1648, height: 112)))

func mask(_ stroke: CGFloat) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: atlasWidth * atlasHeight)
    pixels.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: atlasWidth, height: atlasHeight,
                                bitsPerComponent: 8, bytesPerRow: atlasWidth,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setFillColor(gray: 1, alpha: 1)
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setLineJoin(.round)
        if stroke > 0 {
            context.setLineWidth(stroke)
            context.addPath(markings)
            context.strokePath()
        }
        context.addPath(markings)
        context.fillPath(using: .evenOdd)
    }
    return pixels
}

let fill = mask(0), separator = mask(4.2), outline = mask(7.0)
var rgba = [UInt8](repeating: 0, count: atlasWidth * atlasHeight * 4)
var preview = rgba
for i in fill.indices {
    let r = Int(fill[i]), b = max(0, Int(separator[i]) - r)
    let g = max(0, Int(outline[i]) - max(Int(separator[i]),r))
    rgba[i*4] = UInt8(r); rgba[i*4+1] = UInt8(g); rgba[i*4+2] = UInt8(b); rgba[i*4+3] = 255
    let background = max(0,255-r-g-b)
    // The preview is only for developer inspection. Runtime colors are linear
    // material reflectances in the shader, so all markings receive hull light.
    for c in 0..<3 {
        let navy = [24,26,48][c], red = [151,51,45][c], pale = [218,221,211][c], hull = [174,194,199][c]
        preview[i*4+c] = UInt8((navy*r + red*g + pale*b + hull*background)/255)
    }
    preview[i*4+3] = 255
}

func save(_ bytes: [UInt8], _ path: String) {
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let image = CGImage(width: atlasWidth, height: atlasHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                        bytesPerRow: atlasWidth*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    let url = URL(fileURLWithPath: path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Could not write registry atlas") }
}
save(rgba,CommandLine.arguments[1])
if CommandLine.arguments.count >= 3 { save(preview,CommandLine.arguments[2]) }
print("Created original 2048×1024 registry coverage atlas")
