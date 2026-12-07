import AppKit
import MetalKit
import Darwin

private struct ModelVerificationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct ModelOptions {
    var library = URL(fileURLWithPath: "build/PhaseVerification.metallib")
    var registry = URL(fileURLWithPath: "Resources/RegistryAtlas.png")
    var ponySign = URL(fileURLWithPath: "Resources/PrancingPonySign.png")
    var output = URL(fileURLWithPath: "build/verification/model", isDirectory: true)
    var size = 2048
    var beauty = false

    static func parse() throws -> ModelOptions {
        var value = ModelOptions()
        let arguments = Array(CommandLine.arguments.dropFirst())
        var index = 0
        while index < arguments.count {
            let flag = arguments[index]
            if flag == "--beauty" { value.beauty = true; index += 1; continue }
            if flag == "--help" || flag == "-h" {
                print("Usage: VerifyModel [--library PhaseVerification.metallib] [--registry RegistryAtlas.png] [--pony-sign PrancingPonySign.png] [--output directory] [--size 2048] [--beauty]")
                exit(0)
            }
            guard index + 1 < arguments.count else { throw ModelVerificationError(message: "Missing value for \(flag)") }
            switch flag {
            case "--library": value.library = URL(fileURLWithPath: arguments[index + 1])
            case "--registry": value.registry = URL(fileURLWithPath: arguments[index + 1])
            case "--pony-sign": value.ponySign = URL(fileURLWithPath: arguments[index + 1])
            case "--output": value.output = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
            case "--size":
                guard let size = Int(arguments[index + 1]), (256...8192).contains(size) else {
                    throw ModelVerificationError(message: "Size must be an integer from 256 through 8192")
                }
                value.size = size
            default: throw ModelVerificationError(message: "Unknown argument: \(flag)")
            }
            index += 2
        }
        return value
    }
}

private enum InspectionView: String, CaseIterable {
    case dorsal, ventral, side, front
    static let worldSpan = 4.8
    static let beamReference = 3.0
    var index: Int { Self.allCases.firstIndex(of: self)! }
    var fragmentName: String { "verifyShip" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var horizontalAxis: String { self == .side ? "z" : "x" }
    var verticalAxis: String { self == .dorsal || self == .ventral ? "z" : "y" }
    var horizontalSign: Double { self == .ventral || self == .front ? -1 : 1 }
    var verticalSign: Double { self == .side || self == .front ? -1 : 1 }
    var horizontalCenter: Double { self == .side ? 0.2 : 0 }
    var verticalCenter: Double { self == .dorsal || self == .ventral ? 0.2 : -0.1 }
    var camera: String {
        switch self {
        case .dorsal: return "+y looking toward -y; bow at image-top"
        case .ventral: return "-y looking toward +y; bow at image-top"
        case .side: return "port -x looking toward +x; bow at image-left"
        case .front: return "bow -z looking toward +z; dorsal at image-top"
        }
    }
}

private struct PixelBounds {
    var minX: Int, minY: Int, maxX: Int, maxY: Int
    init(x: Int, y: Int) { minX = x; maxX = x; minY = y; maxY = y }
    mutating func include(x: Int, y: Int) {
        minX = min(minX, x); minY = min(minY, y)
        maxX = max(maxX, x); maxY = max(maxY, y)
    }
    var width: Int { maxX - minX + 1 }
    var height: Int { maxY - minY + 1 }
    func worldWidth(size: Int) -> Double { Double(width) * InspectionView.worldSpan / Double(size) }
    func worldHeight(size: Int) -> Double { Double(height) * InspectionView.worldSpan / Double(size) }
    func json(view: InspectionView, size: Int) -> [String: Any] {
        let unit = InspectionView.worldSpan / Double(size)
        func range(_ low: Int, _ high: Int, sign: Double, center: Double) -> [Double] {
            [(Double(low) - Double(size) / 2) * unit * sign + center,
             (Double(high + 1) - Double(size) / 2) * unit * sign + center].sorted()
        }
        return ["pixelMinimum": [minX, minY], "pixelMaximumInclusive": [maxX, maxY],
                "pixelSize": [width, height],
                "worldBounds": [view.horizontalAxis: range(minX, maxX, sign: view.horizontalSign, center: view.horizontalCenter),
                                view.verticalAxis: range(minY, maxY, sign: view.verticalSign, center: view.verticalCenter)],
                "worldSpans": [view.horizontalAxis: worldWidth(size: size), view.verticalAxis: worldHeight(size: size)]]
    }
}

private struct GeometryStatistics {
    static let groupNames = ["silhouette", "saucerAndUpperDecks", "stardriveAndNeck",
                             "nacellesAndCollectors", "pylons", "deflector", "impulse", "other"]
    var bounds = [PixelBounds?](repeating: nil, count: 8)
    var counts = [Int](repeating: 0, count: 8)
    var leftCounts = [Int](repeating: 0, count: 8)
    var rightCounts = [Int](repeating: 0, count: 8)

    init(frame: ModelFrame) {
        for y in 0..<frame.height {
            for x in 0..<frame.width {
                let offset = (y * frame.width + x) * 4
                let code = (frame.bytes[offset + 2] > 127 ? 1 : 0)
                         | (frame.bytes[offset + 1] > 127 ? 2 : 0)
                         | (frame.bytes[offset] > 127 ? 4 : 0)
                if code == 0 { continue }
                for group in [0, code] {
                    if bounds[group] == nil { bounds[group] = PixelBounds(x: x, y: y) }
                    else { bounds[group]!.include(x: x, y: y) }
                    counts[group] += 1
                    if x < frame.width / 2 { leftCounts[group] += 1 }
                    else { rightCounts[group] += 1 }
                }
            }
        }
    }
    func json(view: InspectionView, size: Int) -> [String: Any] {
        var groups: [String: Any] = [:]
        for index in 0..<Self.groupNames.count {
            var item: [String: Any] = ["visiblePixels": counts[index],
                                       "leftHalfPixels": leftCounts[index], "rightHalfPixels": rightCounts[index]]
            if let bounds = bounds[index] { item["bounds"] = bounds.json(view: view, size: size) }
            groups[Self.groupNames[index]] = item
        }
        return ["view": view.rawValue, "camera": view.camera,
                "screenRightWorldAxis": view.horizontalAxis, "screenRightSign": view.horizontalSign,
                "screenDownWorldAxis": view.verticalAxis, "screenDownSign": view.verticalSign,
                "worldUnitsPerPixel": InspectionView.worldSpan / Double(size), "groups": groups]
    }
}

private struct ModelFrame {
    let bytes: [UInt8]
    let width: Int
    let height: Int
    let gpuMilliseconds: Double

    var visiblePixels: Int {
        stride(from: 0, to: bytes.count, by: 4).reduce(0) { count, index in
            count + (max(bytes[index], bytes[index + 1], bytes[index + 2]) > 12 ? 1 : 0)
        }
    }

    func save(to url: URL) throws {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: colorSpace,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw ModelVerificationError(message: "Could not encode \(url.lastPathComponent)")
        }
        try png.write(to: url)
    }
}

@main
enum VerifyModel {
    static func main() {
        do { try run(ModelOptions.parse()) }
        catch {
            FileHandle.standardError.write(Data("Model verification failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func render(graphics: NightGraphics, size: Int, time: Float,
                               inspectionView: InspectionView = .dorsal) throws -> ModelFrame {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,
                                                                 width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .renderTarget
        guard let texture = graphics.device.makeTexture(descriptor: descriptor),
              let command = graphics.queue.makeCommandBuffer() else {
            throw ModelVerificationError(message: "Could not allocate orthographic render resources")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        var preferences = NightPreferences()
        preferences.scene = NightScene.starship.rawValue
        preferences.speed = 1
        preferences.brightness = 1
        var uniforms = NightUniforms(size: CGSize(width: size, height: size), time: time, preferences: preferences)
        uniforms.reserved0 = Float(inspectionView.index)
        graphics.encode(into: command, pass: pass, uniforms: uniforms)
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        guard command.status == .completed else { throw ModelVerificationError(message: "Metal inspection frame did not complete") }
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        texture.getBytes(&bytes, bytesPerRow: size * 4,
                         from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return ModelFrame(bytes: bytes, width: size, height: size,
                          gpuMilliseconds: max(0, command.gpuEndTime - command.gpuStartTime) * 1000)
    }

    private static func atlasInkPixels(_ graphics: NightGraphics) throws -> Int {
        let texture = graphics.registryTexture
        let supported: [MTLPixelFormat] = [.rgba8Unorm, .rgba8Unorm_srgb, .bgra8Unorm, .bgra8Unorm_srgb]
        guard supported.contains(texture.pixelFormat) else {
            throw ModelVerificationError(message: "Atlas inspection requires an RGBA8/BGRA8 texture; got pixel format \(texture.pixelFormat.rawValue)")
        }
        let bytesPerRow = ((texture.width * 4 + 255) / 256) * 256
        guard let buffer = graphics.device.makeBuffer(length: bytesPerRow * texture.height, options: .storageModeShared),
              let command = graphics.queue.makeCommandBuffer(),
              let blit = command.makeBlitCommandEncoder() else {
            throw ModelVerificationError(message: "Could not allocate registry texture readback")
        }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow,
                  destinationBytesPerImage: bytesPerRow * texture.height)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        let bytes = buffer.contents().bindMemory(to: UInt8.self, capacity: buffer.length)
        var occupied = 0
        for y in 0..<texture.height {
            for x in 0..<texture.width {
                let index = y * bytesPerRow + x * 4
                if max(bytes[index], bytes[index + 1], bytes[index + 2]) > 0 { occupied += 1 }
            }
        }
        return occupied
    }

    private static func run(_ options: ModelOptions) throws {
        try FileManager.default.createDirectory(at: options.output, withIntermediateDirectories: true)
        let dorsal = try NightGraphics(libraryURL: options.library, fragmentName: "verifyShipDorsal", registryURL: options.registry, ponySignURL: options.ponySign)
        let ventral = try NightGraphics(libraryURL: options.library, fragmentName: "verifyShipVentral", registryURL: options.registry, ponySignURL: options.ponySign)
        let side = try NightGraphics(libraryURL: options.library, fragmentName: "verifyShipSide", registryURL: options.registry, ponySignURL: options.ponySign)
        let front = try NightGraphics(libraryURL: options.library, fragmentName: "verifyShipFront", registryURL: options.registry, ponySignURL: options.ponySign)
        let geometry = try NightGraphics(libraryURL: options.library, fragmentName: "verifyShipGeometry", registryURL: options.registry, ponySignURL: options.ponySign)
        let atlas = dorsal.registryTexture
        let inkPixels = try atlasInkPixels(dorsal)
        var checks: [[String: Any]] = []
        var failures: [String] = []
        func check(_ passed: Bool, _ name: String) {
            checks.append(["name": name, "passed": passed])
            if !passed { failures.append(name) }
            print("\(passed ? "PASS" : "FAIL"): \(name)")
        }
        check(dorsal.registrySourceURL != nil, "Loaded an explicit registry atlas")
        check(atlas.width == 2048 && atlas.height == 1024, "Registry atlas is 2048 × 1024")
        check(atlas.mipmapLevelCount == 12, "Registry atlas has 12 mip levels")
        check(inkPixels > 100, "Uploaded registry texture contains ink coverage")

        let inspections: [(String, NightGraphics, Float)] = [("model-dorsal", dorsal, 12),
            ("model-ventral", ventral, 12), ("model-dorsal-lights-out", dorsal, 70),
            ("model-ventral-lights-out", ventral, 70), ("model-side", side, 12), ("model-front", front, 12)]
        var frames: [[String: Any]] = []
        for (name, graphics, time) in inspections {
            let frame = try render(graphics: graphics, size: options.size, time: time)
            let filename = name + ".png"
            try frame.save(to: options.output.appendingPathComponent(filename))
            let visible = frame.visiblePixels
            let minimum = name == "model-side" || name == "model-front" ? options.size * options.size / 500 : options.size * options.size / 20
            check(visible > minimum, "\(name) contains a visible model")
            frames.append(["file": filename, "sceneTimeSeconds": time,
                           "visiblePixels": visible,
                           "visiblePixelFraction": Double(visible) / Double(options.size * options.size),
                           "gpuMilliseconds": frame.gpuMilliseconds])
            print("Saved \(options.output.appendingPathComponent(filename).path)")
        }
        var measured: [InspectionView: GeometryStatistics] = [:]
        var geometryReports: [[String: Any]] = []
        for view in InspectionView.allCases {
            let frame = try render(graphics: geometry, size: options.size, time: 12, inspectionView: view)
            let filename = "model-\(view.rawValue)-geometry.png"
            try frame.save(to: options.output.appendingPathComponent(filename))
            let statistics = GeometryStatistics(frame: frame)
            measured[view] = statistics
            check(statistics.counts[0] > options.size * options.size / 1000, "\(view.rawValue) geometry mask is nonempty")
            let bounds = statistics.bounds[0]
            check(bounds.map { $0.minX > 0 && $0.minY > 0 && $0.maxX < options.size - 1 && $0.maxY < options.size - 1 } ?? false,
                  "\(view.rawValue) geometry fits the fixed inspection frame")
            var item = statistics.json(view: view, size: options.size)
            item["file"] = filename
            item["gpuMilliseconds"] = frame.gpuMilliseconds
            geometryReports.append(item)
            print("Saved \(options.output.appendingPathComponent(filename).path)")
        }
        var dimensions: [String: Any] = [:]
        if let dorsalBounds = measured[.dorsal]?.bounds[0], let sideBounds = measured[.side]?.bounds[0],
           let frontBounds = measured[.front]?.bounds[0] {
            let beam = dorsalBounds.worldWidth(size: options.size)
            let length = dorsalBounds.worldHeight(size: options.size)
            let height = frontBounds.worldHeight(size: options.size)
            let tolerance = max(0.03, 4 * InspectionView.worldSpan / Double(options.size))
            check(abs(beam - frontBounds.worldWidth(size: options.size)) <= tolerance,
                  "Dorsal and front beam measurements share one scale")
            check(abs(length - sideBounds.worldWidth(size: options.size)) <= tolerance,
                  "Dorsal and side length measurements share one scale")
            check(abs(height - sideBounds.worldHeight(size: options.size)) <= tolerance,
                  "Front and side height measurements share one scale")
            dimensions = ["beamWorld": beam, "lengthWorld": length, "heightWorld": height,
                          "lengthToBeam": length / max(beam, 0.0001), "heightToBeam": height / max(beam, 0.0001),
                          "crossViewToleranceWorld": tolerance]
            print("Measured silhouette: beam \(String(format: "%.4f", beam)), length \(String(format: "%.4f", length)), height \(String(format: "%.4f", height)) world units")
        }
        let allLandmarks = measured.values
        check(allLandmarks.contains { $0.counts[1] > 0 } && allLandmarks.contains { $0.counts[2] > 0 },
              "Geometry masks identify both saucer and stardrive")
        check(measured[.dorsal].map { $0.leftCounts[3] > 0 && $0.rightCounts[3] > 0 } ?? false,
              "Dorsal geometry identifies a nacelle on each side")
        if options.beauty {
            let beauty = try NightGraphics(libraryURL: options.library, fragmentName: "nightFragment", registryURL: options.registry, ponySignURL: options.ponySign)
            let frame = try render(graphics: beauty, size: options.size, time: 12)
            let filename = "model-beauty.png"
            try frame.save(to: options.output.appendingPathComponent(filename))
            frames.append(["file": filename, "sceneTimeSeconds": 12, "visiblePixels": frame.visiblePixels,
                           "gpuMilliseconds": frame.gpuMilliseconds])
        }

        let report: [String: Any] = ["passed": failures.isEmpty, "device": dorsal.device.name,
            "size": options.size,
            "atlas": ["source": dorsal.registrySourceURL?.path ?? "", "width": atlas.width,
                      "height": atlas.height, "mipLevels": atlas.mipmapLevelCount,
                      "pixelFormat": atlas.pixelFormat.rawValue, "inkCoveragePixels": inkPixels],
            "projection": ["type": "orthographic parallel rays, equal world-units per pixel",
                           "commonSquareWorldSpan": InspectionView.worldSpan,
                           "worldUnitsPerPixel": InspectionView.worldSpan / Double(options.size),
                           "referenceSaucerBeamWorld": InspectionView.beamReference,
                           "dorsalVentralCenterWorldZ": 0.2, "sideFrontCenterWorldY": -0.1,
                           "padding": "one fixed scale for all projections; no per-view silhouette fitting"],
            "frames": frames, "geometryViews": geometryReports, "measuredDimensions": dimensions,
            "checks": checks, "failures": failures,
            "note": "Test-only views call the product ssTrace and ssSurface functions with its uploaded registry atlas and sampler. Geometry PNGs encode visible component groups as RGB bits, independent of lighting. Bounds describe visible projected geometry, including occlusion, rather than hidden component volumes. Dimensions use pixel-edge estimates and a common world scale; no canonical target proportions are asserted. Lights-out frames use time 70 without the product camera/warp transform. No OCR, spelling, exact likeness, or nonemissive-lettering correctness is claimed by the automatic checks."]
        let reportURL = options.output.appendingPathComponent("model-verification.json")
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: reportURL)
        print("Saved \(reportURL.path)")
        if !failures.isEmpty { throw ModelVerificationError(message: failures.joined(separator: "; ")) }
        print("Model capture verification passed (\(checks.count) checks). Inspect the PNGs for graphics orientation and appearance.")
    }
}
