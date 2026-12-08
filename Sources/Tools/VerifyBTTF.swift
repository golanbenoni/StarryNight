import AppKit
import MetalKit
import Darwin

private struct BTTFError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
private struct Bounds {
    var x0: Int, y0: Int, x1: Int, y1: Int
    init(_ x: Int, _ y: Int) { x0=x; x1=x; y0=y; y1=y }
    mutating func add(_ x: Int, _ y: Int) { x0=min(x0,x); x1=max(x1,x); y0=min(y0,y); y1=max(y1,y) }
    var width: Int { x1-x0+1 }
    var height: Int { y1-y0+1 }
    var json: [String: Any] { ["minimum":[x0,y0], "maximumInclusive":[x1,y1], "size":[width,height]] }
}
private struct BTTFFrame {
    let bytes: [UInt8], size: Int, gpuMs: Double
    func code(_ x: Int, _ y: Int) -> Int {
        let i=(y*size+x)*4
        return (bytes[i+2]>127 ? 1:0) | (bytes[i+1]>127 ? 2:0) | (bytes[i]>127 ? 4:0)
    }
    func bounds(_ predicate: (Int,Int,Int)->Bool) -> Bounds? {
        var result: Bounds?
        for y in 0..<size { for x in 0..<size where predicate(code(x,y),x,y) {
            if result == nil { result=Bounds(x,y) } else { result!.add(x,y) }
        } }
        return result
    }
    func save(_ url: URL) throws {
        guard let provider=CGDataProvider(data:Data(bytes) as CFData), let space=CGColorSpace(name:CGColorSpace.sRGB),
              let image=CGImage(width:size,height:size,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:size*4,space:space,
                bitmapInfo:CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)),
                provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent),
              let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {
            throw BTTFError(message:"Cannot encode \(url.lastPathComponent)")
        }
        try png.write(to:url)
    }
}

@main enum VerifyBTTF {
    static func main() {
        do { try run() } catch { fputs("BTTF verification failed: \(error.localizedDescription)\n",stderr); exit(1) }
    }
    private static func render(_ graphics: NightGraphics, size: Int, view: Int) throws -> BTTFFrame {
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm_srgb,width:size,height:size,mipmapped:false)
        d.storageMode = .shared; d.usage = .renderTarget
        guard let target=graphics.device.makeTexture(descriptor:d), let command=graphics.queue.makeCommandBuffer() else {
            throw BTTFError(message:"Cannot allocate inspection target")
        }
        let pass=MTLRenderPassDescriptor(); pass.colorAttachments[0].texture=target
        pass.colorAttachments[0].loadAction = .dontCare; pass.colorAttachments[0].storeAction = .store
        var p=NightPreferences(); p.scene=NightScene.backToTheFuture.rawValue
        var u=NightUniforms(size:CGSize(width:size,height:size),time:22,preferences:p); u.reserved0=Float(view)
        graphics.encode(into:command,pass:pass,uniforms:u); command.commit(); command.waitUntilCompleted()
        if let error=command.error { throw error }
        guard command.status == .completed else { throw BTTFError(message:"Inspection GPU command did not complete") }
        var bytes=[UInt8](repeating:0,count:size*size*4)
        target.getBytes(&bytes,bytesPerRow:size*4,from:MTLRegionMake2D(0,0,size,size),mipmapLevel:0)
        return BTTFFrame(bytes:bytes,size:size,gpuMs:max(0,command.gpuEndTime-command.gpuStartTime)*1000)
    }
    private static func run() throws {
        var library=URL(fileURLWithPath:"build/PhaseVerification.metallib")
        var output=URL(fileURLWithPath:"build/verification/bttf-model",isDirectory:true), size=1200
        let args=Array(CommandLine.arguments.dropFirst()); var i=0
        while i<args.count {
            if args[i]=="--help" { print("VerifyBTTF [--library path] [--output directory] [--size 1200]"); return }
            guard i+1<args.count else { throw BTTFError(message:"Missing value for \(args[i])") }
            switch args[i] {
            case "--library": library=URL(fileURLWithPath:args[i+1])
            case "--output": output=URL(fileURLWithPath:args[i+1],isDirectory:true)
            case "--size":
                guard let n=Int(args[i+1]),(512...4096).contains(n) else { throw BTTFError(message:"Size must be 512...4096") }; size=n
            default: throw BTTFError(message:"Unknown option \(args[i])")
            }; i+=2
        }
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let atlas=URL(fileURLWithPath:"Resources/HillValleyMaterials.png")
        guard FileManager.default.fileExists(atPath:atlas.path) else { throw BTTFError(message:"Actual Hill Valley atlas is required") }
        let shaded=try NightGraphics(libraryURL:library,fragmentName:"verifyBTTFModel",hillValleyMaterialsURL:atlas)
        let masks=try NightGraphics(libraryURL:library,fragmentName:"verifyBTTFModelMask",hillValleyMaterialsURL:atlas)
        var checks=[[String:Any]](), failures=[String](), views=[[String:Any]](), frames=[Int:BTTFFrame]()
        func check(_ name: String,_ pass: Bool,_ evidence: [String:Any]=[:]) {
            checks.append(["name":name,"passed":pass,"evidence":evidence]); if !pass { failures.append(name) }
        }
        check("Inspection loads the production material atlas",shaded.hillValleyMaterialsTexture.width>=1024 && shaded.hillValleyMaterialsSourceURL==atlas)
        let names=["car-front","car-rear","car-side","car-above","car-front-quarter","courthouse-front"]
        for view in 0..<names.count {
            let color=try render(shaded,size:size,view:view); try color.save(output.appendingPathComponent(names[view]+".png"))
            let mask=try render(masks,size:size,view:view); try mask.save(output.appendingPathComponent(names[view]+"-materials.png")); frames[view]=mask
            let hit=mask.bounds { c,_,_ in c>0 && c<7 }, bad=mask.bounds { c,_,_ in c==7 }
            check(names[view]+" has visible, finite geometry and material shading",hit != nil && bad == nil)
            if let b=hit {
                check(names[view]+" fits completely inside its inspection frame",b.x0>2 && b.y0>2 && b.x1<size-3 && b.y1<size-3)
                views.append(["view":names[view],"bounds":b.json,"projection":view==4 ? "perspective":"parallel",
                    "worldSpan":view==4 ? NSNull():NSNumber(value:view==5 ? 32.0:6.0),"gpuMilliseconds":color.gpuMs])
            }
        }
        // Independent factory dimensions apply to the STOCK body, excluding
        // wheels, flux bands, hook and rear equipment. Never fit each view.
        let unit=6.0/Double(size)
        if let side=frames[2],let front=frames[0],
           let sb=side.bounds({c,_,_ in c==1}),let fb=front.bounds({c,_,_ in c==1}) {
            let length=Double(sb.width)*unit,width=Double(fb.width)*unit
            let roof=1.5+(Double(size)/2-Double(sb.y0))*unit
            check("Stock body length follows the 4.213 m handbook reference",abs(length-4.213)<0.13,["meters":length,"referenceMeters":4.213])
            check("Stock body beam follows the 1.856 m handbook reference",abs(width-1.856)<0.08,["meters":width,"referenceMeters":1.856])
            check("Closed roof height follows the 1.140 m handbook reference",abs(roof-1.140)<0.075,["meters":roof,"referenceMeters":1.140])
            check("Body length to width retains the factory wedge proportions",abs(length/width-4.213/1.856)<0.12,["ratio":length/width])
            let left=side.bounds { c,x,_ in (c==3 || c==4) && x<size/2 }
            let right=side.bounds { c,x,_ in (c==3 || c==4) && x>=size/2 }
            if let a=left,let b=right {
                let diameters=[Double(a.height)*unit,Double(b.height)*unit].sorted()
                let centers=[Double(a.x0+a.x1)*0.5,Double(b.x0+b.x1)*0.5]
                let wheelbase=abs(centers[1]-centers[0])*unit,ratio=diameters[1]/diameters[0]
                check("Actual visible axles retain the 2.410 m wheelbase",abs(wheelbase-2.410)<0.08,["meters":wheelbase])
                check("Rear tire is larger than front as on the documented hero car",ratio>1.09 && ratio<1.20,["measuredRatio":ratio,"nominalRatio":(15*25.4+2*245*0.6)/(14*25.4+2*195*0.6)])
                check("Tire diameters agree with documented 195/60R14 and 245/60R15",abs(diameters[0]-0.5896)<0.04 && abs(diameters[1]-0.675)<0.04,["meters":diameters])
                var clear=0
                for wheel in [a,b] { for angle in [Double.pi/4,Double.pi/2,Double.pi*3/4] {
                    let radius=Double(wheel.height)*0.5+0.016/unit
                    let x=Int(Double(wheel.x0+wheel.x1)*0.5+cos(angle)*radius)
                    let y=Int(Double(wheel.y0+wheel.y1)*0.5-sin(angle)*radius)
                    if (0..<size).contains(x) && (0..<size).contains(y) && side.code(x,y) != 1 { clear+=1 }
                } }
                check("Steel arch cutouts leave clearance above both curved tires",clear>=4 && a.height>a.width/2 && b.height>b.width/2,["clearUpperArcProbes":clear,"probes":6])
            } else { check("Two separate axles are visible through the body arches",false) }
        } else { check("Stock body material is visible in front and side projections",false) }
        if let court=frames[5] {
            let row=Int((0.5-(4.8-6.4)/32.0)*Double(size))
            var runs=0,inside=false
            for x in 0..<size { let shaft=court.code(x,row)==1; if shaft && !inside { runs+=1 }; inside=shaft }
            check("Courthouse front exposes four distinct column shafts",runs==4,["runsAtWorldHeight4_8":runs])
            check("Courthouse clock is above the entry",{ ()->Bool in
                guard let clock=court.bounds({c,_,_ in c==6}),let door=court.bounds({c,_,_ in c==5}) else { return false }
                return clock.y1<door.y0
            }())
        }
        let report:[String:Any]=["checks":checks,"failures":failures,"views":views,"size":size,
            "method":"Actual production btfCar/btfCourthouse rays and btfSurface; equal 6 m car projections; stock body masked separately from film equipment.",
            "maskCodes":["background":0,"invalidGeometryOrMaterial":7,
                "car":["stockBody":1,"glass":2,"tires":3,"wheelParts":4,"filmEquipmentAndTrim":5],
                "courthouse":["columnShafts":1,"stoneAndOtherTrim":2,"brick":3,"glass":4,"entryDoors":5,"clockFace":6]],
            "references":["https://europartsinc.com/dmc/DMC-12_Owners_Manual.pdf#page=40","https://www.driversfoundation.org/registry/1981-de-lorean-dmc-12"],
            "limits":"Geometry and shader invariants, not a surveyed replica or a displayed frame-rate measurement. Beauty and material PNGs require visual review."]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("report.json"))
        print("BTTF model: \(checks.count-failures.count)/\(checks.count) checks passed; \(output.path)")
        if !failures.isEmpty { throw BTTFError(message:failures.joined(separator:"; ")) }
    }
}
