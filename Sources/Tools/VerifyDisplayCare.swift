import AppKit
import MetalKit

private struct CareVerificationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct CareOptions {
    var library = URL(fileURLWithPath: "build/Starry Night.app/Contents/Resources/default.metallib")
    var diagnosticLibrary = URL(fileURLWithPath: "build/PhaseVerification.metallib")
    var output = URL(fileURLWithPath: "build/verification/display-care", isDirectory: true)
    var width = 1280, height = 720
    static func parse() throws -> CareOptions {
        var value = CareOptions(), index = 1
        let arguments = CommandLine.arguments
        while index < arguments.count {
            let flag = arguments[index]
            if flag == "--movies" { index += 1; continue }
            if flag == "--help" || flag == "-h" {
                print("Usage: VerifyDisplayCare [--library app.metallib] [--diagnostic-library PhaseVerification.metallib] [--output directory] [--width 1280] [--height 720]")
                exit(0)
            }
            guard index + 1 < arguments.count else { throw CareVerificationError(message: "Missing value for \(flag)") }
            let argument = arguments[index + 1]
            switch flag {
            case "--library": value.library = URL(fileURLWithPath: argument)
            case "--diagnostic-library": value.diagnosticLibrary = URL(fileURLWithPath: argument)
            case "--output": value.output = URL(fileURLWithPath: argument, isDirectory: true)
            case "--width", "--height":
                guard let size = Int(argument), (64...16_384).contains(size) else {
                    throw CareVerificationError(message: "Dimensions must be integers from 64 through 16384")
                }
                if flag == "--width" { value.width = size } else { value.height = size }
            default: throw CareVerificationError(message: "Unknown argument: \(flag)")
            }
            index += 2
        }
        return value
    }
}

private struct CareFrame {
    let bytes: [UInt8]
    let width: Int, height: Int
    private static let linear = (0...255).map { byte -> Double in
        let encoded = Double(byte) / 255
        return encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
    }
    var maximumLinearChannel: Double {
        var maximum: UInt8 = 0
        for i in stride(from: 0, to: bytes.count, by: 4) { maximum = max(maximum, bytes[i], bytes[i+1], bytes[i+2]) }
        return Self.linear[Int(maximum)]
    }
    var isBlack: Bool { maximumLinearChannel == 0 }
    var firstLinearChannel: Double { Self.linear[Int(bytes[0])] }
    var firstLinearRGB: [Double] { [2, 1, 0].map { Self.linear[Int(bytes[$0])] } }
    func integerAlignment(to other: CareFrame) -> (dx: Int, dy: Int, matchedFraction: Double) {
        let margin = 32
        var points: [(Int, Int)] = []
        for y in margin..<(height-margin) { for x in margin..<(width-margin) {
            let i = (y * width + x) * 4
            if max(bytes[i], bytes[i+1], bytes[i+2]) > 8 { points.append((x, y)) }
        } }
        guard !points.isEmpty else { return (0, 0, 0) }
        let step = max(1, points.count / 512)
        points = stride(from: 0, to: points.count, by: step).map { points[$0] }
        var best = (dx: 0, dy: 0, score: -1)
        for dy in -24...24 { for dx in -28...28 {
            var score = 0
            for (x, y) in points {
                let a = (y * width + x) * 4, b = ((y+dy) * width + x+dx) * 4
                if abs(Int(bytes[a]) - Int(other.bytes[b])) <= 1 && abs(Int(bytes[a+1]) - Int(other.bytes[b+1])) <= 1
                    && abs(Int(bytes[a+2]) - Int(other.bytes[b+2])) <= 1 { score += 1 }
            }
            if score > best.score { best = (dx, dy, score) }
        } }
        return (best.dx, best.dy, Double(best.score) / Double(points.count))
    }
    func differences(from other: CareFrame) -> (mean: Double, changedTiles: Int, tiles: Int) {
        var sum: UInt64 = 0
        var tileChange = [UInt64](repeating: 0, count: 48)
        var tileSamples = [Int](repeating: 0, count: 48)
        for y in 0..<height { for x in 0..<width {
            let i = (y * width + x) * 4
            let delta = UInt64(abs(Int(bytes[i]) - Int(other.bytes[i])) + abs(Int(bytes[i+1]) - Int(other.bytes[i+1])) + abs(Int(bytes[i+2]) - Int(other.bytes[i+2])))
            let tile = min(5, y * 6 / height) * 8 + min(7, x * 8 / width)
            sum += delta; tileChange[tile] += delta; tileSamples[tile] += 1
        } }
        let changed = zip(tileChange, tileSamples).filter { Double($0.0) / Double(max(1, $0.1) * 3) > 0.10 }.count
        return (Double(sum) / Double(width * height * 3 * 255), changed, 48)
    }
    func save(_ url: URL) throws {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CareVerificationError(message: "Could not encode \(url.lastPathComponent)")
        }
        try png.write(to: url)
    }
}

private final class CareRenderer {
    let graphics: NightGraphics
    let width: Int, height: Int
    private let texture: MTLTexture
    private let pass = MTLRenderPassDescriptor()
    init(graphics: NightGraphics, width: Int, height: Int) throws {
        self.graphics = graphics; self.width = width; self.height = height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = .renderTarget
        guard let texture = graphics.device.makeTexture(descriptor: descriptor) else { throw CareVerificationError(message: "Could not allocate display-care render target") }
        self.texture = texture
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
    }
    func render(scene: Int = 6, sceneTime: Float = 12, elapsed: Double,
                enabled: Bool = true, rotate: Bool = false, black: Bool = false,
                speed: Float = 1, fps: Int = 60, brightness: Float = 1, presentation: Bool = true) throws -> CareFrame {
        guard let buffer = graphics.queue.makeCommandBuffer() else { throw CareVerificationError(message: "No display-care command buffer") }
        var preferences = NightPreferences()
        preferences.scene = scene; preferences.speed = speed; preferences.preferredFPS = fps
        preferences.starDensity = 0; preferences.meteors = false; preferences.brightness = brightness
        preferences.displayCare = enabled; preferences.rotateScenes = rotate; preferences.fadeToBlack = black
        var uniforms = NightUniforms(size: CGSize(width: width, height: height), time: sceneTime, preferences: preferences)
        NightDisplayCare.apply(to: &uniforms, preferences: preferences, presentation: presentation, elapsed: Float(elapsed))
        graphics.encode(into: buffer, pass: pass, uniforms: uniforms)
        buffer.commit(); buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        guard buffer.status == .completed else { throw CareVerificationError(message: "Display-care frame did not complete") }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return CareFrame(bytes: bytes, width: width, height: height)
    }
}

@main
enum VerifyDisplayCare {
    static func main() {
        do { try run(CareOptions.parse()) }
        catch { FileHandle.standardError.write(Data("Display-care verification failed: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    private static func run(_ options: CareOptions) throws {
        try FileManager.default.createDirectory(at: options.output, withIntermediateDirectories: true)
        let graphics = try NightGraphics(libraryURL: options.library)
        let main = try CareRenderer(graphics: graphics, width: options.width, height: options.height)
        let gain = try CareRenderer(graphics: NightGraphics(libraryURL: options.diagnosticLibrary, fragmentName: "verifyDisplayCareGain"), width: 1, height: 1)
        let coordinates = try CareRenderer(graphics: NightGraphics(libraryURL: options.diagnosticLibrary, fragmentName: "verifyDisplayCareCoordinates"), width: 640, height: 360)
        let color = try CareRenderer(graphics: NightGraphics(libraryURL: options.diagnosticLibrary, fragmentName: "verifyDisplayCareOutput"), width: 1, height: 1)
        let boundsGraphics = try NightGraphics(libraryURL: options.diagnosticLibrary, fragmentName: "verifyDisplayCareBounds")
        var checks: [[String: Any]] = [], failures: [String] = []
        func check(_ condition: Bool, _ name: String) {
            checks.append(["name": name, "passed": condition]); if !condition { failures.append(name) }
            print("\(condition ? "PASS" : "FAIL"): \(name)")
        }
        var scenes: [[String: Any]] = []
        var disabledStable = true, allVary = true, allCapped = true, allBlack = true
        var capExercised = false
        for scene in NightScene.allCases {
            let rawA = try main.render(scene: scene.rawValue, elapsed: 180, enabled: false)
            let rawB = try main.render(scene: scene.rawValue, elapsed: 311, enabled: false)
            let caredA = try main.render(scene: scene.rawValue, elapsed: 180)
            let caredB = try main.render(scene: scene.rawValue, elapsed: 311)
            let capped = try main.render(scene: scene.rawValue, elapsed: 0, brightness: 1.5)
            let uncapped = try main.render(scene: scene.rawValue, elapsed: 0, enabled: false, brightness: 1.5)
            let black = try main.render(scene: scene.rawValue, elapsed: 1200, black: true)
            let motion = caredA.differences(from: caredB)
            disabledStable = disabledStable && rawA.bytes == rawB.bytes
            allVary = allVary && motion.mean > 0.000001
            allCapped = allCapped && capped.maximumLinearChannel <= 0.756
            allBlack = allBlack && black.isBlack
            capExercised = capExercised || uncapped.maximumLinearChannel > capped.maximumLinearChannel + 0.01
            scenes.append(["scene": scene.title, "disabledFrozenFramesIdentical": rawA.bytes == rawB.bytes,
                           "frozenSceneCareMeanChannelChange": motion.mean, "changedTiles": motion.changedTiles, "totalTiles": motion.tiles,
                           "maximumLinearChannelWithCare": capped.maximumLinearChannel,
                           "maximumLinearChannelWithoutCare": uncapped.maximumLinearChannel, "blackAfter20Minutes": black.isBlack])
            if scene == .prancingPony {
                try caredA.save(options.output.appendingPathComponent("pony-frozen-care-180.png"))
                try caredB.save(options.output.appendingPathComponent("pony-frozen-care-311.png"))
                try rawA.save(options.output.appendingPathComponent("pony-frozen-care-disabled.png"))
                check(motion.changedTiles >= 32, "Frozen dry Pony image changes across at least two thirds of the frame tiles")
            }
        }
        check(disabledStable, "All eight frozen scenes stay byte-identical when Display Care is disabled")
        check(allVary, "All eight scenes change from Display Care with scene animation frozen")
        check(allCapped && capExercised, "Display Care caps actual scene highlights at 0.75 linear while its disabled control remains uncapped")
        check(allBlack, "All eight scenes become fully black after 20 idle minutes when enabled")
        let windowed = try main.render(elapsed: 1200, rotate: true, black: true, presentation: false)
        let rawWindowed = try main.render(elapsed: 0, enabled: false)
        check(windowed.bytes == rawWindowed.bytes, "The product presentation gate leaves the windowed preview on the raw selected scene")
        let retained = try main.render(elapsed: 1200, black: false)
        check(!retained.isBlack, "Disabling the 20-minute fade keeps the scene visible")
        let gridA = try coordinates.render(elapsed: 180), gridB = try coordinates.render(elapsed: 311)
        let gridChange = gridA.differences(from: gridB)
        try gridA.save(options.output.appendingPathComponent("static-grid-care-180.png"))
        try gridB.save(options.output.appendingPathComponent("static-grid-care-311.png"))
        check(gridChange.changedTiles == gridChange.tiles, "The product coordinate transform moves a static input throughout the image")
        var bounded = true
        for size in [(64, 36), (36, 64)] {
            let probe = try CareRenderer(graphics: boundsGraphics, width: size.0, height: size.1)
            for time: Double in [0, 45, 180, 311, 600, 1200, 3600, 100000] {
                let frame = try probe.render(elapsed: time)
                bounded = bounded && frame.bytes[0] == 255 && frame.bytes[1] == 255 && frame.bytes[2] == 255
            }
        }
        check(bounded, "Global drift and subtle zoom stay bounded within the image at wide and narrow aspects")
        let legacy = try CareRenderer(graphics: graphics, width: 640, height: 360)
        let legacyA = try legacy.render(scene: 3, sceneTime: 150, elapsed: 180)
        let legacyB = try legacy.render(scene: 3, sceneTime: 150, elapsed: 311)
        let alignment = legacyA.integerAlignment(to: legacyB)
        try legacyA.save(options.output.appendingPathComponent("legacy-frozen-care-180.png"))
        try legacyB.save(options.output.appendingPathComponent("legacy-frozen-care-311.png"))
        check((alignment.dx != 0 || alignment.dy != 0) && alignment.matchedFraction > 0.99,
              "Legacy lights move by whole pixels while preserving their crisp grid and color")
        let cappedColor = try color.render(elapsed: 0).firstLinearRGB
        check(abs(cappedColor[0] - 0.75) < 0.006 && abs(cappedColor[0] / cappedColor[1] - 2) < 0.05
              && abs(cappedColor[1] / cappedColor[2] - 2) < 0.05,
              "The product highlight cap preserves the ratios between color channels")
        let dimTimes: [Double] = [0, 45, 112.5, 180, 311]
        var dimValues: [Double] = []
        for time in dimTimes { dimValues.append(try gain.render(elapsed: time).firstLinearChannel) }
        check(abs(dimValues[0] - 1) < 0.01 && abs(dimValues[1] - 1) < 0.01
              && abs(dimValues[2] - 0.8) < 0.01 && abs(dimValues[3] - 0.6) < 0.01
              && abs(dimValues[4] - 0.6) < 0.01, "Product dimming follows real idle seconds from 45 through 180 and then holds 60 percent")
        let fadeTimes: [Double] = [1140, 1170, 1200, 1800]
        var fadeValues: [Double] = []
        for time in fadeTimes { fadeValues.append(try gain.render(elapsed: time, black: true).firstLinearChannel) }
        check(abs(fadeValues[0] - 0.6) < 0.01 && abs(fadeValues[1] - 0.3) < 0.01
              && fadeValues[2] == 0 && fadeValues[3] == 0, "Optional final dim fades smoothly over the last minute and remains black")
        var gainSpeedIndependent = true
        for time: Double in [30, 112.5, 598.5, 601.5, 1170] {
            let slow = try gain.render(elapsed: time, rotate: true, black: true, speed: 0.25, fps: 30)
            let fast = try gain.render(elapsed: time, rotate: true, black: true, speed: 2, fps: 60)
            gainSpeedIndependent = gainSpeedIndependent && slow.bytes == fast.bytes
        }
        check(gainSpeedIndependent, "Display-care timing is independent of scene animation speed and frame-rate settings")
        let rotationTimes: [Double] = [597, 598.5, 599.75, 600, 600.25, 601.5, 603]
        var rotationGains: [Double] = []
        for time in rotationTimes { rotationGains.append(try gain.render(elapsed: time, rotate: true).firstLinearChannel) }
        check(rotationGains[0] > 0.59 && rotationGains[1] > 0 && rotationGains[1] < 0.59
              && rotationGains[2] == 0 && rotationGains[3] == 0 && rotationGains[4] == 0
              && rotationGains[5] > 0 && rotationGains[5] < 0.59 && rotationGains[6] > 0.59,
              "Scene rotation fades out and in around a black 10-minute boundary")
        let selected = NightScene.prancingPony.rawValue
        let rotation = (0...NightScene.allCases.count).map {
            NightDisplayCare.scene(selected: selected, elapsed: Float($0) * 600, enabled: true, rotate: true)
        }
        check(rotation.first == selected && rotation.last == selected
              && Set(rotation.dropLast()).count == NightScene.allCases.count
              && NightDisplayCare.scene(selected: selected, elapsed: 599.99, enabled: true, rotate: true) == selected,
              "Rotation retains each scene for 10 minutes and visits every scene before repeating")
        check(NightDisplayCare.scene(selected: selected, elapsed: 1800, enabled: true, rotate: false) == selected
              && NightDisplayCare.scene(selected: selected, elapsed: 1800, enabled: false, rotate: true) == selected,
              "Turning off rotation or Display Care preserves the selected scene")
        let rotationBefore = try main.render(elapsed: 599.75, rotate: true)
        let rotationAfter = try main.render(elapsed: 600.25, rotate: true)
        let rotationResumed = try main.render(elapsed: 603, rotate: true)
        try rotationResumed.save(options.output.appendingPathComponent("rotation-resumed.png"))
        check(rotationBefore.isBlack && rotationAfter.isBlack && !rotationResumed.isBlack,
              "Actual scene output conceals the rotation switch in black and then returns")
        var clock = NightDisplayCareClock()
        clock.resume(at: 10); clock.resume(at: 20)
        let runningSeconds = clock.elapsed(at: 70)
        clock.pause(at: 70)
        let pausedSeconds = clock.elapsed(at: 700)
        clock.resume(at: 1000)
        let resumedSeconds = clock.elapsed(at: 1015)
        clock.reset(at: 2000, running: true)
        let resetRunningSeconds = clock.elapsed(at: 2007)
        clock.reset(at: 3000, running: false)
        let resetStoppedSeconds = clock.elapsed(at: 5000)
        check(runningSeconds == 60 && pausedSeconds == 60 && resumedSeconds == 75
              && resetRunningSeconds == 7 && resetStoppedSeconds == 0,
              "The real active-display clock ignores pauses, avoids duplicate starts, resumes and resets correctly")
        var thirty = NightDisplayCareClock(), sixty = NightDisplayCareClock()
        thirty.resume(at: 0); sixty.resume(at: 0)
        for frame in 0...300 { _ = thirty.elapsed(at: Double(frame) / 30) }
        for frame in 0...600 { _ = sixty.elapsed(at: Double(frame) / 60) }
        check(thirty.elapsed(at: 10) == 10 && sixty.elapsed(at: 10) == 10,
              "Active-display seconds are independent of how many frames are drawn")
        let report: [String: Any] = ["passed": failures.isEmpty, "device": graphics.device.name,
            "width": options.width, "height": options.height, "checks": checks, "failures": failures,
            "frozenSceneTime": 12, "rainDensity": 0, "scenes": scenes,
            "dimming": ["seconds": dimTimes, "linearGain": dimValues],
            "finalFade": ["seconds": fadeTimes, "linearGain": fadeValues],
            "rotation": ["seconds": rotationTimes, "linearGain": rotationGains, "sceneSequence": rotation],
            "legacyIntegerShift": ["dx": alignment.dx, "dy": alignment.dy, "matchedLightFraction": alignment.matchedFraction],
            "highlightProbeLinearRGB": cappedColor,
            "activeClock": ["runningSeconds": runningSeconds, "pausedSeconds": pausedSeconds, "resumedSeconds": resumedSeconds,
                            "resetRunningSeconds": resetRunningSeconds, "resetStoppedSeconds": resetStoppedSeconds],
            "note": "These checks verify actual renderer output and product helper behavior with frozen scene animation. They establish image variation and brightness behavior, not hardware burn-in prevention or physical display luminance. Display sleep remains a hardware/OS setting and is not changed."]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: options.output.appendingPathComponent("display-care-verification.json"))
        if !failures.isEmpty { throw CareVerificationError(message: failures.joined(separator: "; ")) }
        print("Display-care verification passed (\(checks.count) checks).")
    }
}
