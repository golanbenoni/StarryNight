import AppKit
import MetalKit
import Darwin
import simd

private struct PonyVerificationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct PonyOptions {
    var library = URL(fileURLWithPath: "build/Starry Night.app/Contents/Resources/default.metallib")
    var diagnostics = URL(fileURLWithPath: "build/PhaseVerification.metallib")
    var registry: URL?
    var sign: URL?
    var materials: URL?
    var output = URL(fileURLWithPath: "build/verification/pony", isDirectory: true)
    var width = 1920, height = 1080
    var movies = false
    static func parse() throws -> PonyOptions {
        var value = PonyOptions()
        let arguments = Array(CommandLine.arguments.dropFirst())
        var index = 0
        while index < arguments.count {
            let flag = arguments[index]
            if flag == "--movies" { value.movies = true; index += 1; continue }
            if flag == "--help" || flag == "-h" {
                print("Usage: VerifyPony [--library app.metallib] [--diagnostic-library PhaseVerification.metallib] [--registry RegistryAtlas.png] [--pony-sign PrancingPonySign.png] [--pony-materials PonyMaterials.png] [--output directory] [--width 1920] [--height 1080] [--movies]")
                exit(0)
            }
            guard index + 1 < arguments.count else { throw PonyVerificationError(message: "Missing value for \(flag)") }
            let argument = arguments[index + 1]
            switch flag {
            case "--library": value.library = URL(fileURLWithPath: argument)
            case "--diagnostic-library": value.diagnostics = URL(fileURLWithPath: argument)
            case "--registry": value.registry = URL(fileURLWithPath: argument)
            case "--pony-sign": value.sign = URL(fileURLWithPath: argument)
            case "--pony-materials": value.materials = URL(fileURLWithPath: argument)
            case "--output": value.output = URL(fileURLWithPath: argument, isDirectory: true)
            case "--width", "--height":
                guard let size = Int(argument), (64...16_384).contains(size) else { throw PonyVerificationError(message: "Dimensions must be integers from 64 through 16384") }
                if flag == "--width" { value.width = size } else { value.height = size }
            default: throw PonyVerificationError(message: "Unknown argument: \(flag)")
            }
            index += 2
        }
        return value
    }
}

private struct PonyFrame {
    let bytes: [UInt8]
    let width: Int, height: Int
    let gpuMilliseconds: Double
    var statistics: [String: Any] {
        var visible = 0, warm = 0
        var luminance = 0.0, skyRed = 0.0, skyBlue = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let b = Double(bytes[i]), g = Double(bytes[i+1]), r = Double(bytes[i+2])
                if max(r, g, b) > 12 { visible += 1 }
                if r > 60 && r > g * 1.1 && g > b * 1.1 { warm += 1 }
                luminance += (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
                if y < height / 4 { skyRed += r; skyBlue += b }
            }
        }
        let skySamples = Double(width * max(1, height / 4))
        return ["visiblePixels": visible, "warmPixels": warm,
                "meanDisplayLuminance": luminance / Double(width * height),
                "upperQuarterMeanRed": skyRed / skySamples / 255,
                "upperQuarterMeanBlue": skyBlue / skySamples / 255,
                "gpuMilliseconds": gpuMilliseconds]
    }
    func difference(from other: PonyFrame) -> Double {
        guard bytes.count == other.bytes.count else { return .infinity }
        var difference: UInt64 = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            for channel in 0..<3 { difference += UInt64(abs(Int(bytes[i+channel]) - Int(other.bytes[i+channel]))) }
        }
        return Double(difference) / Double(width * height * 3 * 255)
    }
    var rainStatistics: (nonzeroPixels: Int, encodedRGBSum: UInt64) {
        var nonzero = 0, sum: UInt64 = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let value = UInt64(bytes[i]) + UInt64(bytes[i+1]) + UInt64(bytes[i+2])
            if value > 0 { nonzero += 1 }
            sum += value
        }
        return (nonzero, sum)
    }
    func save(_ url: URL) throws {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw PonyVerificationError(message: "Could not encode \(url.lastPathComponent)")
        }
        try png.write(to: url)
    }
}

private final class PonyRenderer {
    let graphics: NightGraphics
    let width: Int, height: Int
    private let texture: MTLTexture
    private let pass = MTLRenderPassDescriptor()
    init(graphics: NightGraphics, width: Int, height: Int) throws {
        self.graphics = graphics; self.width = width; self.height = height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = .renderTarget
        guard let texture = graphics.device.makeTexture(descriptor: descriptor) else { throw PonyVerificationError(message: "Could not allocate Pony render target") }
        self.texture = texture
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
    }
    func render(time: Float, rain: Bool = true, visibleDistance: Float = 100) throws -> PonyFrame {
        guard let buffer = graphics.queue.makeCommandBuffer() else { throw PonyVerificationError(message: "No Metal command buffer") }
        var preferences = NightPreferences()
        preferences.scene = 6; preferences.speed = 1; preferences.starDensity = rain ? 0.8 : 0
        var uniforms = NightUniforms(size: CGSize(width: width, height: height), time: time, preferences: preferences)
        uniforms.reserved0 = visibleDistance // Test-only volume limit; the product fragment ignores this field.
        graphics.encode(into: buffer, pass: pass, uniforms: uniforms)
        buffer.commit(); buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        guard buffer.status == .completed else { throw PonyVerificationError(message: "Pony frame did not complete") }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return PonyFrame(bytes: bytes, width: width, height: height,
                         gpuMilliseconds: max(0, buffer.gpuEndTime - buffer.gpuStartTime) * 1000)
    }
}

private final class PonyMovie {
    let process = Process()
    private let input: FileHandle
    private let log: FileHandle
    private let logURL: URL
    init(output: URL, encoder: String) throws {
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        guard let executable = paths.map({ URL(fileURLWithPath: $0).appendingPathComponent("ffmpeg") })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw PonyVerificationError(message: "Movie export needs ffmpeg in PATH")
        }
        logURL = output.deletingPathExtension().appendingPathExtension("ffmpeg.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        log = try FileHandle(forWritingTo: logURL)
        let pipe = Pipe(); input = pipe.fileHandleForWriting
        process.executableURL = executable
        var arguments = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-f", "rawvideo", "-pixel_format", "bgra",
                         "-video_size", "1920x1080", "-framerate", "30", "-i", "pipe:0", "-an", "-c:v", encoder]
        arguments += encoder == "libx264" ? ["-preset", "veryfast", "-crf", "19"] : ["-b:v", "10M", "-allow_sw", "1"]
        arguments += ["-pix_fmt", "yuv420p", "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", "-movflags", "+faststart", output.path]
        process.arguments = arguments; process.standardInput = pipe
        process.standardOutput = log; process.standardError = log
        try process.run()
    }
    func append(_ frame: PonyFrame) throws { try input.write(contentsOf: Data(frame.bytes)) }
    func finish() throws {
        try input.close(); process.waitUntilExit(); try log.close()
        if process.terminationStatus != 0 {
            throw PonyVerificationError(message: "Movie encoder failed: \((try? String(contentsOf: logURL, encoding: .utf8))?.suffix(1000) ?? "No encoder detail")")
        }
    }
    func cancel() {
        try? input.close(); if process.isRunning { process.terminate() }
        process.waitUntilExit(); try? log.close()
    }
}

private struct PonyCameraSample {
    let values: [SIMD4<Float>]
    var origin: SIMD3<Float> { SIMD3(values[0].x, values[0].y, values[0].z) }
    var target: SIMD3<Float> { SIMD3(values[1].x, values[1].y, values[1].z) }
    var forward: SIMD3<Float> { SIMD3(values[2].x, values[2].y, values[2].z) }
    var right: SIMD3<Float> { SIMD3(values[3].x, values[3].y, values[3].z) }
    var up: SIMD3<Float> { SIMD3(values[4].x, values[4].y, values[4].z) }
    var centerRay: SIMD3<Float> { SIMD3(values[5].x, values[5].y, values[5].z) }
    var json: [String: Any] {
        ["origin": [origin.x,origin.y,origin.z], "target": [target.x,target.y,target.z],
         "lensMultiplier": values[0].w, "nearestRadialHit": values[1].w,
         "nearestCenteredSegmentCrossing": values[2].w, "cottageBoundsDistance": values[3].w,
         "groundClearance": values[4].w, "innBoundsDistance": values[5].w,
         "windowScreenUV": [values[6].x,values[6].y], "signAnchorScreenUV": [values[6].z,values[6].w],
         "visibleInnGridRays": values[7].x, "visibleNeighborGridRays": values[7].y]
    }
}

/// Read the real Metal camera helpers without 8-bit color quantization.
private func samplePonyCamera(graphics: NightGraphics, libraryURL: URL) throws -> [PonyCameraSample] {
    let library = try graphics.device.makeLibrary(URL: libraryURL)
    guard let kernel = library.makeFunction(name: "verifyPonyCameraSamples"),
          let buffer = graphics.device.makeBuffer(length: 1441 * 8 * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared),
          let command = graphics.queue.makeCommandBuffer(), let encoder = command.makeComputeCommandEncoder() else {
        throw PonyVerificationError(message: "Could not allocate exact-float camera diagnostics")
    }
    let pipeline = try graphics.device.makeComputePipelineState(function: kernel)
    encoder.setComputePipelineState(pipeline)
    encoder.setBuffer(buffer, offset: 0, index: 0)
    encoder.dispatchThreads(MTLSize(width: 1441, height: 1, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: min(128,pipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
    encoder.endEncoding(); command.commit(); command.waitUntilCompleted()
    if let error = command.error { throw error }
    guard command.status == .completed else { throw PonyVerificationError(message: "Camera diagnostics did not complete") }
    let values = buffer.contents().bindMemory(to: SIMD4<Float>.self, capacity: 1441 * 8)
    return (0..<1441).map { sample in PonyCameraSample(values: (0..<8).map { values[sample * 8 + $0] }) }
}

private struct PonyTownEnvironmentSample {
    let sceneSeconds: Int
    let rays: [SIMD4<Float>]
    let surfaces: [SIMD4<Float>]
    private func isGradedTerrain(_ i:Int) -> Bool {
        rays[i].y == 3 && surfaces[i].x > 0.05 && surfaces[i].y < 0.9995
    }
    private func isContext(_ i:Int) -> Bool {
        rays[i].x > 0 && rays[i].x < 600 && rays[i].y != 0 && (rays[i].y != 3 || isGradedTerrain(i))
    }
    var realGeometryHits: Int { rays.indices.filter(isContext).count }
    var addedTownHits: Int { rays.filter { $0.x > 0 && $0.x < 600 && $0.y >= 2000 && $0.y < 2300 }.count }
    var landscapeHits: Int { rays.filter { $0.x > 0 && $0.x < 600 && ($0.y == 1800 || $0.y == 1801 || $0.y == 1802) }.count }
    var gradedTerrainHits: Int { rays.indices.filter { isContext($0) && isGradedTerrain($0) }.count }
    var plainGroundHits: Int { rays.indices.filter { rays[$0].x>0 && rays[$0].x<600 && rays[$0].y==3 && !isGradedTerrain($0) }.count }
    var lowerHorizonGeometryFraction: Double {
        Double((0..<74).filter(isContext).count)/74
    }
    var valid: Bool { rays.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w == 1 } }
    var geometryFraction: Double { Double(realGeometryHits)/Double(rays.count) }
    var json: [String: Any] {
        ["sceneSeconds":sceneSeconds,"rayCount":rays.count,"builtOrScenicHits":realGeometryHits,
         "builtOrScenicFraction":geometryFraction,"addedTownHits":addedTownHits,
         "landscapeHits":landscapeHits,"gradedTerrainHits":gradedTerrainHits,"genericFlatGroundHits":plainGroundHits,
         "lowerHorizonBuiltOrScenicFraction":lowerHorizonGeometryFraction,
         "noGeometryHits":rays.count-realGeometryHits-plainGroundHits,"finite":valid]
    }
}

private func samplePonyTownEnvironment(graphics: NightGraphics, libraryURL: URL, aspect: Float) throws -> [PonyTownEnvironmentSample] {
    let library=try graphics.device.makeLibrary(URL:libraryURL)
    let rayCount=73*37*5
    guard let kernel=library.makeFunction(name:"verifyPonyTownEnvironmentSamples"),
          let buffer=graphics.device.makeBuffer(length:rayCount*2*MemoryLayout<SIMD4<Float>>.stride,options:.storageModeShared),
          let command=graphics.queue.makeCommandBuffer(),let encoder=command.makeComputeCommandEncoder() else {
        throw PonyVerificationError(message:"Could not allocate town environment diagnostics")
    }
    let pipeline=try graphics.device.makeComputePipelineState(function:kernel)
    var aspectValue=aspect
    encoder.setComputePipelineState(pipeline);encoder.setBuffer(buffer,offset:0,index:0)
    encoder.setBytes(&aspectValue,length:MemoryLayout<Float>.stride,index:1)
    encoder.dispatchThreads(MTLSize(width:rayCount,height:1,depth:1),
                            threadsPerThreadgroup:MTLSize(width:min(128,pipeline.maxTotalThreadsPerThreadgroup),height:1,depth:1))
    encoder.endEncoding();command.commit();command.waitUntilCompleted()
    if let error=command.error { throw error }
    guard command.status == .completed else { throw PonyVerificationError(message:"Town environment diagnostics did not complete") }
    let values=buffer.contents().bindMemory(to:SIMD4<Float>.self,capacity:rayCount*2)
    return (0..<73).map { view in
        PonyTownEnvironmentSample(sceneSeconds:view*5,rays:(0..<(37*5)).map { values[(view*37*5+$0)*2] },
                                  surfaces:(0..<(37*5)).map { values[(view*37*5+$0)*2+1] })
    }
}

private func samplePonyTownMetadata(graphics: NightGraphics, libraryURL: URL) throws -> [[SIMD4<Float>]] {
    let library=try graphics.device.makeLibrary(URL:libraryURL)
    let capacity=1+3*256
    guard let kernel=library.makeFunction(name:"verifyPonyTownMetadata"),
          let buffer=graphics.device.makeBuffer(length:capacity*MemoryLayout<SIMD4<Float>>.stride,options:.storageModeShared),
          let command=graphics.queue.makeCommandBuffer(),let encoder=command.makeComputeCommandEncoder() else {
        throw PonyVerificationError(message:"Could not allocate expanded town metadata")
    }
    let pipeline=try graphics.device.makeComputePipelineState(function:kernel)
    encoder.setComputePipelineState(pipeline);encoder.setBuffer(buffer,offset:0,index:0)
    encoder.dispatchThreads(MTLSize(width:1,height:1,depth:1),threadsPerThreadgroup:MTLSize(width:1,height:1,depth:1))
    encoder.endEncoding();command.commit();command.waitUntilCompleted()
    if let error=command.error { throw error }
    guard command.status == .completed else { throw PonyVerificationError(message:"Expanded town metadata did not complete") }
    let values=buffer.contents().bindMemory(to:SIMD4<Float>.self,capacity:capacity)
    guard values[0].x.isFinite && values[0].x>=1 && values[0].x<=256 else {
        throw PonyVerificationError(message:"Expanded town count is outside metadata capacity")
    }
    return (0..<Int(values[0].x)).map { house in (0..<3).map { values[1+house*3+$0] } }
}

@main
enum VerifyPony {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        do { try run(PonyOptions.parse()) }
        catch { FileHandle.standardError.write(Data("Pony verification failed: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    private static func run(_ options: PonyOptions) throws {
        try FileManager.default.createDirectory(at: options.output, withIntermediateDirectories: true)
        func graphics(_ fragment: String, diagnostic: Bool = true) throws -> NightGraphics {
            try NightGraphics(libraryURL: diagnostic ? options.diagnostics : options.library,
                              fragmentName: fragment, registryURL: options.registry, ponySignURL: options.sign,
                              ponyMaterialsURL: options.materials)
        }
        let mainGraphics = try graphics("nightFragment", diagnostic: false)
        let main = try PonyRenderer(graphics: mainGraphics, width: options.width, height: options.height)
        let face = try PonyRenderer(graphics: graphics("verifyPonySignFace"), width: 1024, height: 1024)
        let rain = try PonyRenderer(graphics: graphics("verifyPonyRain"), width: options.width, height: options.height)
        let motion = try PonyRenderer(graphics: graphics("verifyPonySignMotion"), width: 1, height: 1)
        let street = try PonyRenderer(graphics: graphics("verifyPonyStreetClosure"), width: 14, height: 7)
        let streetGrounding=try PonyRenderer(graphics:graphics("verifyPonyStreetGrounding"),width:14,height:4)
        let townMetadata=try samplePonyTownMetadata(graphics:mainGraphics,libraryURL:options.diagnostics)
        let townHouseCount=townMetadata.count
        let townClosure=try PonyRenderer(graphics:graphics("verifyPonyTownClosure"),width:townHouseCount,height:9)
        let townCulling=try PonyRenderer(graphics:graphics("verifyPonyTownCulling"),width:townHouseCount,height:9)
        var checks: [[String: Any]] = [], failures: [String] = []
        func check(_ condition: Bool, _ name: String) {
            checks.append(["name": name, "passed": condition]); if !condition { failures.append(name) }
            print("\(condition ? "PASS" : "FAIL"): \(name)")
        }
        let atlas = mainGraphics.ponySignTexture
        check(mainGraphics.ponySignSourceURL != nil && atlas.width == 1024 && atlas.height == 1024, "Loaded the explicit 1024-square Pony sign")
        check(atlas.mipmapLevelCount == 11, "Pony sign has a complete mip chain")
        let materials = mainGraphics.ponyMaterialsTexture
        let isSRGB = materials.pixelFormat == .rgba8Unorm_srgb || materials.pixelFormat == .bgra8Unorm_srgb
        check(mainGraphics.ponyMaterialsSourceURL != nil && materials.width == 1254 && materials.height == 1254 && isSRGB,
              "Loaded the actual 1254-square material atlas with sRGB color decoding")
        check(materials.mipmapLevelCount == 11, "Pony material atlas has a complete mip chain")
        let wet = try main.render(time: 12), dry = try main.render(time: 12, rain: false), later = try main.render(time: 22)
        try wet.save(options.output.appendingPathComponent("pony-night-rain.png"))
        try dry.save(options.output.appendingPathComponent("pony-night-dry.png"))
        try later.save(options.output.appendingPathComponent("pony-night-later.png"))
        let statistics = wet.statistics
        check((statistics["visiblePixels"] as! Int) > options.width * options.height / 5, "Pony night scene is visibly rendered")
        check((statistics["meanDisplayLuminance"] as! Double) < 0.60 && (statistics["upperQuarterMeanBlue"] as! Double) >= (statistics["upperQuarterMeanRed"] as! Double), "Pony sky keeps a cold night palette")
        check((statistics["warmPixels"] as! Int) > max(20, options.width * options.height / 50_000), "Warm illuminated areas contrast with the night")
        let sceneMotion = wet.difference(from: later), rainDifference = wet.difference(from: dry)
        check(sceneMotion > 0.0001, "Pony scene visibly animates as time advances")
        check(rainDifference > 0.00001, "Rain control changes the actual scene")
        let sign = try face.render(time: 12)
        try sign.save(options.output.appendingPathComponent("pony-sign-closeup.png"))
        check((sign.statistics["visiblePixels"] as! Int) > 1024 * 1024 / 20, "Localized sign appearance is visible")
        let wetRain = try rain.render(time: 12), dryRain = try rain.render(time: 12, rain: false), laterRain = try rain.render(time: 13)
        try wetRain.save(options.output.appendingPathComponent("pony-rain-mask.png"))
        let wetRainStats = wetRain.rainStatistics, dryRainStats = dryRain.rainStatistics
        let wetRainPixels = wetRainStats.nonzeroPixels, dryRainPixels = dryRainStats.nonzeroPixels
        check(dryRainPixels == 0 && wetRainPixels > 10, "Product rain volume is exactly dry when disabled and nonempty when enabled")
        check(wetRain.difference(from: laterRain) > 0, "Rain coverage moves over time")
        let blockedRain = try rain.render(time: 12, visibleDistance: 1)
        let nearRain = try rain.render(time: 12, visibleDistance: 6)
        let blockedRainStats = blockedRain.rainStatistics, nearRainStats = nearRain.rainStatistics
        try nearRain.save(options.output.appendingPathComponent("pony-rain-near-volume.png"))
        check(blockedRainStats.nonzeroPixels == 0, "Rain behind a fully blocked view segment contributes no light")
        check(nearRainStats.encodedRGBSum > 0 && wetRainStats.encodedRGBSum > nearRainStats.encodedRGBSum,
              "A longer unobstructed view segment includes additional depth layers of rain")
        var movingCameraRain:[[String:Any]]=[]
        var movingCameraRainValid=true
        for time:Float in [0,90,180,270] {
            let enabled=try rain.render(time:time),disabled=try rain.render(time:time,rain:false)
            let blocked=try rain.render(time:time,visibleDistance:1)
            let nonzero=enabled.rainStatistics.nonzeroPixels
            movingCameraRainValid = movingCameraRainValid && nonzero>10
                && disabled.rainStatistics.nonzeroPixels==0 && blocked.rainStatistics.nonzeroPixels==0
            let filename=String(format:"pony-camera-rain-t%03d.png",Int(time))
            try enabled.save(options.output.appendingPathComponent(filename))
            movingCameraRain.append(["sceneSeconds":time,"rainPixels":nonzero,"file":filename])
        }
        check(movingCameraRainValid, "Rain follows four widely separated moving-camera viewpoints while disabled and occluded volumes stay exactly dry")
        var positive = 0, negative = 0, moving = 0
        for step in 0...120 {
            let frame = try motion.render(time: Float(step) / 2)
            if frame.bytes[2] > 127 { positive += 1 }
            if frame.bytes[1] > 127 { negative += 1 }
            if frame.bytes[0] > 127 { moving += 1 }
        }
        check(positive > 0 && negative > 0 && moving > 0, "Actual sign angle swings in both directions beyond 0.005 radians")
        let closure = try street.render(time: 12)
        var openFaces: [[String: Int]] = [], invalidSurfaces: [[String: Int]] = []
        for face in 0..<7 { for house in 0..<14 {
            let i = (face * 14 + house) * 4
            if closure.bytes[i+2] != 255 { openFaces.append(["house": house, "probe": face]) }
            if closure.bytes[i+1] != 255 { invalidSurfaces.append(["house": house, "probe": face]) }
        } }
        check(openFaces.isEmpty, "All 14 neighboring houses close their four walls, both gable ends and roof")
        check(invalidSurfaces.isEmpty, "All 98 neighboring-house intersections have finite points and unit surface normals")
        let streetGroundFrame=try streetGrounding.render(time:12)
        var ungroundedStreetCorners:[[String:Int]]=[]
        for corner in 0..<4 { for house in 0..<14 {
            let i=(corner*14+house)*4
            if streetGroundFrame.bytes[i+2] != 255 || streetGroundFrame.bytes[i+1] != 255 {
                ungroundedStreetCorners.append(["house":house,"corner":corner])
            }
        } }
        check(ungroundedStreetCorners.isEmpty,
              "All four base corners of each original neighboring house meet the actual shared terrain without a floating gap")
        let townClosureFrame=try townClosure.render(time:12)
        var townOpenFaces:[[String:Int]]=[],townInvalidSurfaces:[[String:Int]]=[]
        for face in 0..<9 { for house in 0..<townHouseCount {
            let i=(face*townHouseCount+house)*4
            if townClosureFrame.bytes[i+2] != 255 { townOpenFaces.append(["house":house,"probe":face]) }
            if townClosureFrame.bytes[i+1] != 255 { townInvalidSurfaces.append(["house":house,"probe":face]) }
        } }
        let townMetadataFinite=townMetadata.allSatisfy { $0.allSatisfy { v in
            v.x.isFinite && v.y.isFinite && v.z.isFinite && v.w.isFinite
        } }
        let minimumFoundationMargin=townMetadata.map { $0[2].w }.min()!
        let maximumSiteGroundError=townMetadata.map { abs($0[2].z) }.max()!
        let styleCount=Set(townMetadata.map { Int($0[0].w) }).count
        check(townHouseCount>=50 && townMetadataFinite && styleCount>=4,
              "The expanded town contains at least 50 complete rotated buildings with varied roof and timber styles")
        check(townOpenFaces.isEmpty,
              "Every added town house closes four walls, both gables, the roof and both outer roof edges")
        check(townInvalidSurfaces.isEmpty,
              "All expanded-town house probes have finite world points and unit normals after rotation")
        let townCullingFrame=try townCulling.render(time:12)
        var townCullingMismatches:[[String:Int]]=[]
        for face in 0..<9 { for house in 0..<townHouseCount {
            let i=(face*townHouseCount+house)*4
            if townCullingFrame.bytes[i+2] != 255 || townCullingFrame.bytes[i+1] != 255 {
                townCullingMismatches.append(["house":house,"probe":face])
            }
        } }
        check(townCullingMismatches.isEmpty,
              "Optimized neighborhood culling preserves the same nearest surfaces as tracing every town house individually")
        check(minimumFoundationMargin>=0 && maximumSiteGroundError<0.001,
              "Every added house is placed on the shared terrain and its foundation embeds below all four footprint corners")
        let cameraSamples = try samplePonyCamera(graphics: mainGraphics, libraryURL: options.diagnostics)
        let finiteCamera = cameraSamples.allSatisfy { $0.values.allSatisfy { value in
            value.x.isFinite && value.y.isFinite && value.z.isFinite && value.w.isFinite
        } }
        check(finiteCamera, "All 1441 exact-float camera poses and geometry observations are finite over the complete six-minute loop")
        let basisValid = cameraSamples.allSatisfy { sample in
            abs(simd_length(sample.forward)-1)<0.0001 && abs(simd_length(sample.right)-1)<0.0001
                && abs(simd_length(sample.up)-1)<0.0001 && abs(simd_dot(sample.forward,sample.right))<0.0001
                && abs(simd_dot(sample.forward,sample.up))<0.0001 && abs(simd_dot(sample.right,sample.up))<0.0001
                && abs(sample.right.y)<0.0001 && sample.up.y>0.9
                && simd_length(sample.centerRay-sample.forward)<0.0001
        }
        check(basisValid, "Camera rays retain an orthonormal horizon with no roll or center-ray discontinuity")
        let cottageClearance = cameraSamples.map { $0.values[3].w }.min()!
        let innClearance = cameraSamples.map { $0.values[5].w }.min()!
        let nearestSurface = cameraSamples.map { $0.values[1].w }.min()!
        let centeredCrossing = cameraSamples.map { $0.values[2].w }.min()!
        let groundClearance = cameraSamples.map { $0.values[4].w }.min()!
        check(cottageClearance>0.35 && innClearance>0.35,
              "The complete camera path stays outside all original and added neighboring-house and inn volumes with at least 0.35 metres clearance")
        check(nearestSurface>0.35 && centeredCrossing>0.35 && groundClearance>1.2,
              "Actual scene intersections keep the eye clear of terrain, roofs, walls and props throughout the loop")
        let dt: Float = 0.25
        let velocities = (1..<cameraSamples.count).map { (cameraSamples[$0].origin-cameraSamples[$0-1].origin)/dt }
        let angularRates = (1..<cameraSamples.count).map { simd_length(cameraSamples[$0].forward-cameraSamples[$0-1].forward)/dt }
        let maxSpeed = velocities.map(simd_length).max()!
        let maxAngularRate = angularRates.max()!
        let maxAcceleration = (1..<velocities.count).map { simd_length(velocities[$0]-velocities[$0-1])/dt }.max()!
        let maxLensRate = (1..<cameraSamples.count).map { abs(cameraSamples[$0].values[0].w-cameraSamples[$0-1].values[0].w)/dt }.max()!
        check(maxSpeed<0.5 && maxAcceleration<0.12 && maxAngularRate<0.07 && maxLensRate<0.02,
              "Camera translation, turns and lens changes stay slow without abrupt quarter-second steps")
        let firstCamera = cameraSamples.first!, lastCamera = cameraSamples.last!
        let loopPositionGap = simd_length(firstCamera.origin-lastCamera.origin)
        let loopDirectionGap = simd_length(firstCamera.forward-lastCamera.forward)
        // A shorter interval separates a seam discontinuity from the ordinary
        // curvature accumulated by the quarter-second path samples.
        let loopVelocityGap = firstCamera.values[7].w
        check(loopPositionGap<0.0001 && loopDirectionGap<0.0001 && loopVelocityGap<0.005
                && abs(firstCamera.values[0].w-lastCamera.values[0].w)<0.0001,
              "The six-minute camera loop closes continuously in position, heading, lens and velocity")
        let travelSpan = cameraSamples.map { simd_length($0.origin-firstCamera.origin) }.max()!
        let initialBearing = simd_normalize(SIMD3<Float>(firstCamera.origin.x,0,firstCamera.origin.z-4))
        let bearingChange = cameraSamples.map { sample -> Float in
            let bearing = simd_normalize(SIMD3<Float>(sample.origin.x,0,sample.origin.z-4))
            return acos(min(1,max(-1,simd_dot(initialBearing,bearing))))
        }.max()!
        check(travelSpan>10 && bearingChange>0.6, "The camera enters Bree's lane and shows substantially different angles of the inn")
        func anchorExtent(_ sign: Bool) -> [String: Any] {
            let points: [SIMD2<Float>] = cameraSamples.compactMap { sample in
                let v=sample.values[6], p=sign ? SIMD2(v.z,v.w) : SIMD2(v.x,v.y)
                return p.x>=0 && p.x<=1 && p.y>=0 && p.y<=1 ? p : nil
            }
            let low=SIMD2(points.map(\.x).min() ?? 0,points.map(\.y).min() ?? 0)
            let high=SIMD2(points.map(\.x).max() ?? 0,points.map(\.y).max() ?? 0)
            return ["visibleSamples":points.count,"minUV":[low.x,low.y],"maxUV":[high.x,high.y],
                    "screenTravelDiagonal":simd_length(high-low)]
        }
        let windowExtent=anchorExtent(false), signExtent=anchorExtent(true)
        check((windowExtent["visibleSamples"] as! Int)>25 && (signExtent["visibleSamples"] as! Int)>25
                && (windowExtent["screenTravelDiagonal"] as! Float)>0.25 && (signExtent["screenTravelDiagonal"] as! Float)>0.25,
              "Fixed lit-window and sign anchors move substantially across the screen independently of rain and sign animation")
        let innViewSamples=cameraSamples.filter { $0.values[7].x>0 }.count
        let neighborViewSamples=cameraSamples.filter { $0.values[7].y>0 }.count
        check(innViewSamples>cameraSamples.count/5 && neighborViewSamples>cameraSamples.count/5,
              "Actual camera-ray grids see both the inn and neighboring architecture during substantial portions of the journey")
        let environmentSamples=try samplePonyTownEnvironment(graphics:mainGraphics,libraryURL:options.diagnostics,
                                                            aspect:Float(options.width)/Float(options.height))
        let knownVoidSamples=environmentSamples.filter { $0.sceneSeconds>=180 && $0.sceneSeconds<=300 }
        let lowerHorizonMinimum=environmentSamples.map(\.lowerHorizonGeometryFraction).min()!
        let knownVoidLowerMinimum=knownVoidSamples.map(\.lowerHorizonGeometryFraction).min()!
        let addedTownViews=knownVoidSamples.filter { $0.addedTownHits>0 }.count
        let landscapeViews=environmentSamples.filter { $0.landscapeHits>0 }.count
        check(environmentSamples.allSatisfy(\.valid),
              "All 13505 timed town-continuation rays have finite geometry observations")
        check(lowerHorizonMinimum>=0.90 && knownVoidLowerMinimum>=0.95,
              "Real buildings, terrain or trees close the lower-horizon gaps throughout the route, including the former lane and return voids")
        check(addedTownViews>=knownVoidSamples.count/2 && landscapeViews>0,
              "The formerly empty lane and return views now reveal added three-dimensional town buildings and distant landscape")
        let environmentReport:[String:Any]=[
            "cameraViewCount":73,"sampleIntervalSeconds":5,"horizontalRaysPerElevation":37,
            "worldDirectionElevations":[-0.02,0,0.04,0.08,0.16],"aspectRatio":Float(options.width)/Float(options.height),
            "productGeometryDistanceLimit":600,
            "minimumLowerHorizonGeometryFraction":lowerHorizonMinimum,
            "formerVoidMinimumLowerHorizonGeometryFraction":knownVoidLowerMinimum,
            "formerVoidViewsWithAddedTown":addedTownViews,"landscapeVisibleViews":landscapeViews,
            "views":environmentSamples.map(\.json),
            "note":"This observes actual product trace intersections across the camera's horizontal field of view; flat generic ground material 3 does not count as town/scenery. Actual elevated, sloped terrain (world height >0.05 and normal.y<0.9995) counts because the product now shades that grade out to600units. Tall silhouette rows at0.04/0.08/0.16 observe distant roofs/hills above the rising street. The lower-horizon criterion uses the -0.02 and 0 elevation rows, leaving legitimate sky above the skyline. A separate frozen-v1.7 negative control records the previous gaps. Discrete ray coverage complements rendered frame and movie review; it is not a proof of every pixel or hardware burn-in safety."]
        try JSONSerialization.data(withJSONObject:environmentReport,options:[.prettyPrinted,.sortedKeys])
            .write(to:options.output.appendingPathComponent("pony-town-environment.json"))
        var cameraKeyframes: [[String: Any]]=[]
        var cameraKeyframeTimings:[(time:Float,gpu:Double)]=[]
        for time in stride(from: 0, to: 360, by: 15) {
            let filename=String(format:"pony-camera-t%03d.png",time)
            let frame=try main.render(time:Float(time))
            try frame.save(options.output.appendingPathComponent(filename))
            cameraKeyframes.append(["sceneSeconds":time,"file":filename,"statistics":frame.statistics])
            cameraKeyframeTimings.append((Float(time),frame.gpuMilliseconds))
        }
        var warmCameraPerformance:[[String:Any]]=[]
        for candidate in cameraKeyframeTimings.sorted(by:{$0.gpu>$1.gpu}).prefix(3) {
            for warmup in 0..<3 { _=try main.render(time:candidate.time+Float(warmup)/60) }
            var measured:[Double]=[]
            for step in 3..<10 { measured.append(try main.render(time:candidate.time+Float(step)/60).gpuMilliseconds) }
            let ordered=measured.sorted()
            warmCameraPerformance.append(["sceneStartSeconds":candidate.time,"initialKeyframeGPUms":candidate.gpu,
                                          "warmupFrames":3,"measuredFrames":7,"gpuMilliseconds":measured,
                                          "medianGPUms":ordered[ordered.count/2],"maximumGPUms":ordered.last!])
        }
        try main.render(time:359.75).save(options.output.appendingPathComponent("pony-camera-before-loop.png"))
        let cameraReport: [String: Any] = [
            "loopSceneSeconds":360,"sampleIntervalSeconds":dt,"sampleCount":cameraSamples.count,
            "sampling":"Exact product Metal pose/ray helpers at quarter-second intervals, including both loop endpoints",
            "minimumConservativeCottageClearanceMetres":cottageClearance,"minimumConservativeInnClearanceMetres":innClearance,
            "minimum26DirectionSurfaceDistanceMetres":nearestSurface,"minimumCenteredSegmentCrossingDistanceMetres":centeredCrossing,
            "minimumGroundClearanceMetres":groundClearance,"maxSpeedMetresPerSceneSecond":maxSpeed,
            "maxAccelerationMetresPerSceneSecondSquared":maxAcceleration,"maxDirectionChangePerSceneSecond":maxAngularRate,
            "maxLensMultiplierChangePerSceneSecond":maxLensRate,"loopPositionGapMetres":loopPositionGap,
            "loopDirectionGap":loopDirectionGap,"loopVelocityGapMetresPerSceneSecond":loopVelocityGap,
            "loopVelocityObservationIntervalSeconds":0.1,
            "maximumTravelFromStartMetres":travelSpan,"maximumInnBearingChangeRadians":bearingChange,
            "fixedWindowProjection":windowExtent,"fixedSignAnchorProjection":signExtent,
            "anchorProjectionAndVisibilityAspectRatio":16.0/9.0,"visibilityRayGridColumns":9,"visibilityRayGridRows":5,
            "innVisibleRayGridSamples":innViewSamples,"neighborVisibleRayGridSamples":neighborViewSamples,
            "keyframes":cameraKeyframes,
            "worstKeyframeWarmPerformance":warmCameraPerformance,
            "performanceNote":"Three slowest single keyframes receive three warmup frames followed by seven measured frames advancing at60Hz. Offscreen GPU command durations are not a measurement or guarantee of live screensaver presentation rate.",
            "note":"Clearance combines actual 26-direction scene intersections, centred short segments and conservative building containment tests; discrete sampling is not a formal continuous-geometry proof. Fixed-anchor projections establish changing screen positions, not a hardware burn-in guarantee. Cinematic speed follows the user's Motion setting; these measurements use Motion 1.0."]
        try JSONSerialization.data(withJSONObject:["summary":cameraReport,"samples":cameraSamples.enumerated().map { ["sceneSeconds":Float($0.offset)*dt,"pose":$0.element.json] }],
                                   options:[.prettyPrinted,.sortedKeys]).write(to:options.output.appendingPathComponent("pony-camera-path.json"))
        var movie: [String: Any] = [:]
        if options.movies && failures.isEmpty {
            let movieRenderer = try PonyRenderer(graphics: mainGraphics, width: 1920, height: 1080)
            func encodeMovie(filename:String, frames:Int, start:Float, sceneRate:Float) throws -> [String:Any] {
                let url=options.output.appendingPathComponent(filename)
                for encoder in ["h264_videotoolbox", "libx264"] {
                    let writer = try PonyMovie(output: url, encoder: encoder)
                    do {
                        for frame in 0..<frames {
                            try autoreleasepool { try writer.append(movieRenderer.render(time:start+Float(frame)/30*sceneRate)) }
                            if frame % 150 == 0 { print("Encoding \(filename): \(frame)/\(frames) frames") }
                        }
                        try writer.finish()
                        print("Saved \(url.path)")
                        return ["file":filename,"width":1920,"height":1080,"framesPerSecond":30,"frames":frames,
                                "durationSeconds":Double(frames)/30,"sceneStartSeconds":start,"sceneTimeRate":sceneRate,
                                "acceleratedForReview":sceneRate != 1,"encoder":encoder]
                    } catch {
                        writer.cancel(); if encoder == "libx264" { throw error }
                        print("Retrying Pony movie with the software encoder")
                    }
                }
                throw PonyVerificationError(message:"No Pony movie encoder completed")
            }
            movie=try encodeMovie(filename:"PrancingPony-preview.mp4",frames:900,start:75,sceneRate:1)
            movie["fullLoopOverview"]=try encodeMovie(filename:"PrancingPony-camera-overview-6x.mp4",frames:1800,start:0,sceneRate:6)
        }
        let report: [String: Any] = ["passed": failures.isEmpty, "device": mainGraphics.device.name,
            "width": options.width, "height": options.height, "checks": checks, "failures": failures,
            "nightStatistics": statistics, "sceneMeanChannelChange": sceneMotion,
            "rainControlMeanChannelChange": rainDifference, "wetRainPixels": wetRainPixels, "dryRainPixels": dryRainPixels,
            "rainDepth": ["blockedDistance": 1, "nearDistance": 6, "farDistance": 100,
                          "blockedPixels": blockedRainStats.nonzeroPixels, "nearPixels": nearRainStats.nonzeroPixels,
                          "farPixels": wetRainPixels, "nearEncodedRGBSum": nearRainStats.encodedRGBSum,
                          "farEncodedRGBSum": wetRainStats.encodedRGBSum],
            "movingCameraRain":movingCameraRain,
            "signMotion": ["positiveSamples": positive, "negativeSamples": negative, "movingSamples": moving, "sampleCount": 121, "sampledSeconds": 60],
            "streetscape": ["houses": 14, "probesPerHouse": 7, "openFaces": openFaces, "invalidSurfaces": invalidSurfaces,
                            "ungroundedCorners":ungroundedStreetCorners,"groundingProbesPerHouse":4,
                            "probeNames": ["front wall", "back wall", "left wall", "right wall", "first upper gable", "second upper gable", "roof"]],
            "expandedTown":["houses":townHouseCount,"styles":styleCount,"probesPerHouse":9,
                            "openFaces":townOpenFaces,"invalidSurfaces":townInvalidSurfaces,
                            "neighborhoodCullingMismatches":townCullingMismatches,
                            "minimumFoundationCornerEmbedding":minimumFoundationMargin,
                            "maximumSiteGroundHeightError":maximumSiteGroundError,
                            "buildings":townMetadata.enumerated().map { index,v in
                                ["id":index,"origin":[v[0].x,v[0].y,v[0].z],"style":Int(v[0].w),
                                 "halfSize":[v[1].x,v[1].y],"eave":v[1].z,"ridge":v[1].w,
                                 "rotation":[v[2].x,v[2].y]] as [String:Any]
                            },
                            "probeNames":["front wall","back wall","left wall","right wall","first gable","second gable","roof center","first outer roof edge","second outer roof edge"]],
            "cameraJourney":cameraReport,
            "townEnvironment":environmentReport,
            "signAtlas": ["source": mainGraphics.ponySignSourceURL?.path ?? "", "width": atlas.width, "height": atlas.height, "mipLevels": atlas.mipmapLevelCount],
            "materialAtlas": ["source": mainGraphics.ponyMaterialsSourceURL?.path ?? "", "width": mainGraphics.ponyMaterialsTexture.width,
                              "height": mainGraphics.ponyMaterialsTexture.height, "mipLevels": mainGraphics.ponyMaterialsTexture.mipmapLevelCount,
                              "pixelFormat": mainGraphics.ponyMaterialsTexture.pixelFormat.rawValue],
            "movie": movie,
            "note": "Diagnostic entries call the product sign-angle, sign-face, camera and volumetric-rain helpers. The test-only distance limit checks occlusion without altering the product scene. Night color checks are broad sanity checks; inspect the actual PNGs and optional movies for natural rain, scenery depth, practical lighting, sign artwork, 3D motion, and likeness. The 30-second preview uses normal scene speed from scene second 75. The separately labelled 60-second 6x overview covers the complete six-minute camera loop; weather also advances six times faster in that review clip. Both movies use the unmodified product fragment."]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: options.output.appendingPathComponent("pony-verification.json"))
        if !failures.isEmpty { throw PonyVerificationError(message: failures.joined(separator: "; ")) }
        print("Pony verification passed (\(checks.count) checks).")
    }
}
