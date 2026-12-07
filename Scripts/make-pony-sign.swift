import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Original vector artwork, rasterized as linear ink coverage, not a photograph
// of the film prop. R = white pony, G = serif lettering, B = ornament.
// PNG/Metal UV origin is top left. The shader supplies wood, paint and lighting.
guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make-pony-sign.swift output.png [paint-preview.png]\n", stderr)
    exit(2)
}
let size = 1024
let pony = CGMutablePath()
func move(_ x: CGFloat, _ y: CGFloat) { pony.move(to: CGPoint(x:x,y:y)) }
func line(_ x: CGFloat, _ y: CGFloat) { pony.addLine(to: CGPoint(x:x,y:y)) }
func curve(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) {
    pony.addCurve(to: CGPoint(x:x,y:y), control1: CGPoint(x:a,y:b), control2: CGPoint(x:c,y:d))
}
// An original right-facing pony: curved crest, small ears, long cheek, bent
// forelegs and articulated hocks. The film artists' sign is the visual guide;
// these paths are newly drawn, with no scan or traced prop graphic included.
move(607,783)
line(624,815); curve(640,778,634,806,633,789)
curve(668,759,650,777,659,768)
curve(701,725,682,746,691,734)
curve(710,703,710,717,715,711)
curve(699,686,710,694,705,689)
curve(681,690,693,682,685,685)
line(663,705)
curve(655,690,661,697,659,693)
curve(637,678,650,687,640,687)
curve(629,641,627,672,627,652)
curve(642,603,631,626,634,613)
// Near foreleg reaches forward, then folds at the carpus.
curve(671,612,651,604,663,609)
line(707,634); curve(728,637,714,638,722,640)
line(756,618); curve(766,581,766,606,768,591)
line(745,570); line(734,578); line(738,604); line(723,613)
line(686,578); curve(655,561,674,568,663,564)
curve(635,523,651,548,643,536)
curve(602,482,624,506,616,493)
// Near hind leg: broad thigh, narrow hock, a distinct flat hoof.
curve(573,445,590,471,587,455)
line(532,428); line(536,401); line(565,384); line(558,366)
line(519,366); curve(496,392,509,373,502,382)
line(488,437); line(501,477)
curve(438,481,477,466,456,473)
curve(405,502,426,485,416,494)
curve(373,496,392,501,381,502)
// Far hind leg folds beneath the belly.
line(362,454); line(400,415); line(424,402); line(417,383)
line(381,385); line(340,425)
curve(326,467,327,440,323,451)
curve(333,521,322,489,328,505)
curve(326,560,328,534,323,547)
curve(367,622,326,587,345,613)
curve(421,638,384,631,405,632)
curve(455,678,436,647,447,663)
curve(482,727,464,696,471,713)
curve(524,770,496,748,510,764)
curve(565,782,538,778,551,784)
curve(591,775,576,784,586,780)
line(588,803); line(607,783)
pony.closeSubpath()
// Far foreleg, lower and foreshortened behind the near leg.
move(618,568); curve(675,558,641,553,659,551)
line(706,581); line(732,573); line(738,544); line(714,534)
line(704,548); line(680,535); line(620,526); pony.closeSubpath()
// Tail and mane have flowing locks rather than a geometric sawtooth outline.
move(339,588)
curve(282,600,319,607,294,609)
curve(252,563,263,593,254,582)
curve(244,518,254,545,253,535)
curve(222,476,236,498,231,487)
curve(250,493,233,478,242,483)
curve(236,451,248,476,241,463)
curve(275,485,254,459,266,472)
curve(267,466,277,479,270,472)
curve(302,519,294,480,302,503)
curve(338,550,298,542,324,537)
line(339,588); pony.closeSubpath()
move(592,775)
curve(543,793,576,791,558,798)
curve(494,770,521,791,506,782)
curve(472,730,487,758,488,743)
curve(447,693,454,723,450,708)
curve(420,651,452,678,424,667)
curve(449,655,431,654,439,656)
curve(437,640,448,648,440,645)
curve(482,673,454,644,469,658)
curve(504,726,481,692,502,706)
curve(548,771,507,753,530,776)
curve(592,775,566,766,575,775); pony.closeSubpath()

// Fit the pony into top-left UV x.19–.81, y.08–.63.
var ponyTransform = CGAffineTransform(a:1.05,b:0,c:0,d:1.17,tx:-7,ty:-26)
let fittedPony = pony.copy(using:&ponyTransform)!

func lettering(_ text: String, in rect: CGRect, tracking: CGFloat = 5, arc: CGFloat = 0) -> CGPath {
    let font = CTFontCreateWithName("Cochin-BoldItalic" as CFString, 100, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTKernAttributeName as String): tracking
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:attributes))
    let halfWidth = CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil)) * 0.5
    let path = CGMutablePath()
    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating:0,count:count)
        var positions = [CGPoint](repeating:.zero,count:count)
        CTRunGetGlyphs(run,CFRange(location:0,length:0),&glyphs)
        CTRunGetPositions(run,CFRange(location:0,length:0),&positions)
        for i in 0..<count {
            if let glyph = CTFontCreatePathForGlyph(font,glyphs[i],nil) {
                let x = positions[i].x, n = (x-halfWidth)/max(halfWidth,1)
                let rotation = atan(-2*arc*n/max(halfWidth,1))
                let transform = CGAffineTransform(translationX:x,y:positions[i].y+arc*(1-n*n)).rotated(by:rotation)
                path.addPath(glyph,transform:transform)
            }
        }
    }
    let bounds = path.boundingBoxOfPath
    let scale = min(rect.width/bounds.width,rect.height/bounds.height)
    var fit = CGAffineTransform(a:scale,b:0,c:0,d:scale,
                              tx:rect.midX-bounds.midX*scale,ty:rect.midY-bounds.midY*scale)
    return path.copy(using:&fit)!
}
let words = CGMutablePath()
words.addPath(lettering("The",in:CGRect(x:369,y:297,width:286,height:60),tracking:5))
words.addPath(lettering("PRANCING",in:CGRect(x:128,y:190,width:768,height:92),tracking:0,arc:16))
words.addPath(lettering("PONY",in:CGRect(x:332,y:100,width:360,height:76),tracking:9,arc:-8))

let ornament = CGMutablePath()
func frame(_ inset: CGFloat) -> CGPath {
    let p=CGMutablePath(), l=88+inset, r=936-inset, b=160+inset, top=864-inset
    let a=258+inset*0.25, z=766-inset*0.25
    p.move(to:CGPoint(x:l+14,y:b)); p.addLine(to:CGPoint(x:a,y:b))
    p.addCurve(to:CGPoint(x:z,y:b),control1:CGPoint(x:360,y:10+inset),control2:CGPoint(x:664,y:10+inset))
    p.addLine(to:CGPoint(x:r-14,y:b)); p.addQuadCurve(to:CGPoint(x:r,y:b+14),control:CGPoint(x:r,y:b))
    p.addLine(to:CGPoint(x:r,y:top-14)); p.addQuadCurve(to:CGPoint(x:r-14,y:top),control:CGPoint(x:r,y:top))
    p.addLine(to:CGPoint(x:z,y:top))
    p.addCurve(to:CGPoint(x:a,y:top),control1:CGPoint(x:664,y:1014-inset),control2:CGPoint(x:360,y:1014-inset))
    p.addLine(to:CGPoint(x:l+14,y:top)); p.addQuadCurve(to:CGPoint(x:l,y:top-14),control:CGPoint(x:l,y:top))
    p.addLine(to:CGPoint(x:l,y:b+14)); p.addQuadCurve(to:CGPoint(x:l+14,y:b),control:CGPoint(x:l,y:b)); p.closeSubpath()
    return p
}
ornament.addPath(frame(0)); ornament.addPath(frame(10))
ornament.addPath(frame(20)); ornament.addPath(frame(23))
func mask(_ path: CGPath, eye: Bool = false) -> [UInt8] {
    var bytes = [UInt8](repeating:0,count:size*size)
    bytes.withUnsafeMutableBytes { data in
        let c = CGContext(data:data.baseAddress,width:size,height:size,bitsPerComponent:8,bytesPerRow:size,
                          space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
        c.setAllowsAntialiasing(true); c.setShouldAntialias(true)
        c.setFillColor(gray:1,alpha:1); c.addPath(path); c.fillPath(using: eye ? .winding : .evenOdd)
        if eye {
            c.setFillColor(gray:0,alpha:1)
            let eye = CGRect(x:662*1.05-7,y:741*1.17-26,width:7,height:6)
            c.fillEllipse(in:eye)
            c.fillEllipse(in:CGRect(x:696*1.05-7,y:706*1.17-26,width:5,height:6))
            let details=CGMutablePath()
            details.move(to:CGPoint(x:579,y:750)); details.addCurve(to:CGPoint(x:519,y:697),control1:CGPoint(x:522,y:786),control2:CGPoint(x:545,y:714))
            details.move(to:CGPoint(x:529,y:741)); details.addCurve(to:CGPoint(x:486,y:669),control1:CGPoint(x:493,y:755),control2:CGPoint(x:514,y:690))
            details.move(to:CGPoint(x:594,y:623)); details.addCurve(to:CGPoint(x:616,y:573),control1:CGPoint(x:565,y:601),control2:CGPoint(x:594,y:570))
            details.move(to:CGPoint(x:445,y:513)); details.addCurve(to:CGPoint(x:520,y:493),control1:CGPoint(x:466,y:488),control2:CGPoint(x:494,y:488))
            details.move(to:CGPoint(x:355,y:580)); details.addCurve(to:CGPoint(x:373,y:526),control1:CGPoint(x:397,y:589),control2:CGPoint(x:389,y:548))
            details.move(to:CGPoint(x:319,y:570)); details.addCurve(to:CGPoint(x:271,y:495),control1:CGPoint(x:262,y:593),control2:CGPoint(x:295,y:524))
            c.setLineWidth(3.4); c.setLineCap(.round); c.setStrokeColor(gray:0,alpha:1)
            c.addPath(details.copy(using:&ponyTransform)!); c.strokePath()
        }
    }
    return bytes
}
let r = mask(fittedPony,eye:true), g = mask(words), b = mask(ornament)
var rgba = [UInt8](repeating:255,count:size*size*4), preview = rgba
for i in 0..<size*size {
    rgba[i*4]=r[i]; rgba[i*4+1]=g[i]; rgba[i*4+2]=b[i]
    let white = max(Int(r[i]),Int(g[i]))
    for c in 0..<3 {
        let wood = [46,35,27][c], paint = [230,218,183][c], brass = [147,119,65][c]
        let base = (wood*(255-white)+paint*white)/255
        preview[i*4+c] = UInt8((base*(255-Int(b[i]))+brass*Int(b[i]))/255)
    }
}
func save(_ bytes:[UInt8],_ path:String) {
    let image = CGImage(width:size,height:size,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:size*4,
                        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                        provider:CGDataProvider(data:Data(bytes) as CFData)!,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
    let url = URL(fileURLWithPath:path)
    try! FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
    let destination = CGImageDestinationCreateWithURL(url as CFURL,UTType.png.identifier as CFString,1,nil)!
    CGImageDestinationAddImage(destination,image,nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Could not write Prancing Pony sign") }
}
save(rgba,CommandLine.arguments[1])
if CommandLine.arguments.count > 2 { save(preview,CommandLine.arguments[2]) }
print("Created original 1024×1024 Prancing Pony sign coverage atlas")
