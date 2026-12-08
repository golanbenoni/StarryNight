import AppKit
import MetalKit
import Darwin

private struct PhaseVerificationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct PhaseOptions {
    var library = URL(fileURLWithPath: "build/Starry Night.app/Contents/Resources/default.metallib")
    var diagnosticLibrary = URL(fileURLWithPath: "build/PhaseVerification.metallib")
    var output = URL(fileURLWithPath: "build/verification/phases", isDirectory: true)
    var width = 1920
    var height = 1080
    var movies = false

    static func parse() throws -> PhaseOptions {
        var options = PhaseOptions()
        let arguments = Array(CommandLine.arguments.dropFirst())
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--movies" { options.movies = true; index += 1; continue }
            if argument == "--help" || argument == "-h" {
                print("Usage: VerifyPhases [--library app.metallib] [--diagnostic-library diagnostics.metallib] [--output directory] [--width 1920] [--height 1080] [--movies]")
                exit(0)
            }
            guard index + 1 < arguments.count else { throw PhaseVerificationError(message: "Missing value for \(argument)") }
            let value = arguments[index + 1]
            switch argument {
            case "--library": options.library = URL(fileURLWithPath: value)
            case "--diagnostic-library": options.diagnosticLibrary = URL(fileURLWithPath: value)
            case "--output": options.output = URL(fileURLWithPath: value, isDirectory: true)
            case "--width":
                guard let width = Int(value), (64...16_384).contains(width) else { throw PhaseVerificationError(message: "Width must be an integer from 64 through 16384") }
                options.width = width
            case "--height":
                guard let height = Int(value), (64...16_384).contains(height) else { throw PhaseVerificationError(message: "Height must be an integer from 64 through 16384") }
                options.height = height
            default: throw PhaseVerificationError(message: "Unknown argument: \(argument)")
            }
            index += 2
        }
        return options
    }
}

private struct PhaseImage {
    let width: Int
    let height: Int
    let bytes: [UInt8] // Native BGRA, already encoded by the sRGB render target.
    let gpuMilliseconds: Double

    var statistics: [String: Any] {
        var luma = 0.0
        var neutralBright = 0
        var bright = 0
        let xLow = width / 4, xHigh = width * 4 / 5
        let yLow = height / 5, yHigh = height * 4 / 5
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                let blue = Int(bytes[index]), green = Int(bytes[index + 1]), red = Int(bytes[index + 2])
                luma += (0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue)) / 255
                if min(red, green, blue) > 50 && max(red, green, blue) - min(red, green, blue) < 65,
                   x >= xLow, x < xHigh, y >= yLow, y < yHigh {
                    neutralBright += 1
                }
                if max(red, green, blue) > 150 { bright += 1 }
            }
        }
        return ["meanDisplayLuminance": luma / Double(width * height),
                "neutralBrightHullPixels": neutralBright,
                "brightPixels": bright,
                "gpuMilliseconds": gpuMilliseconds]
    }

    func savePNG(to url: URL) throws {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: colorSpace,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw PhaseVerificationError(message: "Could not encode PNG: \(url.lastPathComponent)")
        }
        try data.write(to: url)
    }

    func meanChannelDifference(from other: PhaseImage) -> Double {
        guard bytes.count == other.bytes.count else { return .infinity }
        var sum: UInt64 = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            for channel in 0..<3 { sum += UInt64(abs(Int(bytes[index + channel]) - Int(other.bytes[index + channel]))) }
        }
        return Double(sum) / Double(width * height * 3 * 255)
    }
}

private final class PhaseRenderer {
    let graphics: NightGraphics
    let width: Int
    let height: Int
    private let texture: MTLTexture
    private let pass = MTLRenderPassDescriptor()

    init(graphics: NightGraphics, width: Int, height: Int) throws {
        self.graphics = graphics
        self.width = width
        self.height = height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,
                                                                 width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        guard let texture = graphics.device.makeTexture(descriptor: descriptor) else { throw PhaseVerificationError(message: "Could not allocate \(width)×\(height) render target") }
        self.texture = texture
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
    }

    func render(scene: Int, time: Float) throws -> PhaseImage {
        guard let buffer = graphics.queue.makeCommandBuffer() else { throw PhaseVerificationError(message: "Could not allocate Metal command buffer") }
        var preferences = NightPreferences()
        preferences.scene = scene
        preferences.speed = 1
        graphics.encode(into: buffer, pass: pass,
                        uniforms: NightUniforms(size: CGSize(width: width, height: height), time: time, preferences: preferences))
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        guard buffer.status == .completed else { throw PhaseVerificationError(message: "Metal frame did not complete at scene \(scene), time \(time)") }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4,
                         from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return PhaseImage(width: width, height: height, bytes: bytes,
                          gpuMilliseconds: max(0, buffer.gpuEndTime - buffer.gpuStartTime) * 1000)
    }
}

private struct RoomCounts {
    var homesOn = 0
    var homesOff = 0
    var officesOn = 0
    var officesOff = 0
    var transitioning = 0
    var exteriorMean = 0.0

    init(_ image: PhaseImage) {
        for index in stride(from: 0, to: image.bytes.count, by: 4) {
            let home = image.bytes[index + 2], office = image.bytes[index + 1]
            if home <= 5 { homesOff += 1 } else if home >= 250 { homesOn += 1 } else { transitioning += 1 }
            if office <= 5 { officesOff += 1 } else if office >= 250 { officesOn += 1 } else { transitioning += 1 }
            exteriorMean += Double(image.bytes[index]) / 255
        }
        exteriorMean /= Double(image.width * image.height)
    }

    var json: [String: Any] {
        ["homesOn": homesOn, "homesOff": homesOff, "officesOn": officesOn,
         "officesOff": officesOff, "transitioningRoomSamples": transitioning,
         "exteriorLightMean": exteriorMean]
    }
}

private final class PhaseMovieEncoder {
    private let process: Process
    private let input: FileHandle
    private let log: FileHandle
    private let logURL: URL
    let encoder: String

    init(output: URL, width: Int, height: Int, fps: Int, encoder: String) throws {
        self.encoder = encoder
        logURL = output.deletingPathExtension().appendingPathExtension("ffmpeg.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        log = try FileHandle(forWritingTo: logURL)
        process = Process()
        process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        var arguments = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-f", "rawvideo",
                         "-pixel_format", "bgra", "-video_size", "\(width)x\(height)", "-framerate", "\(fps)", "-i", "pipe:0",
                         "-an", "-c:v", encoder]
        if encoder == "libx264" { arguments += ["-preset", "veryfast", "-crf", "19"] }
        else { arguments += ["-b:v", "10M", "-allow_sw", "1"] }
        arguments += ["-pix_fmt", "yuv420p", "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", "-movflags", "+faststart", output.path]
        process.arguments = arguments
        let pipe = Pipe()
        input = pipe.fileHandleForWriting
        process.standardInput = pipe
        process.standardOutput = log
        process.standardError = log
        try process.run()
    }

    func append(_ image: PhaseImage) throws { try input.write(contentsOf: Data(image.bytes)) }

    func finish() throws {
        try input.close()
        process.waitUntilExit()
        try log.close()
        guard process.terminationStatus == 0 else {
            let detail = (try? String(contentsOf: logURL, encoding: .utf8)) ?? "No encoder error text"
            throw PhaseVerificationError(message: "ffmpeg \(encoder) failed: \(detail.suffix(2000))")
        }
    }

    func cancel() {
        try? input.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
        try? log.close()
    }
}

@main
enum VerifyPhases {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        do { try run(PhaseOptions.parse()) }
        catch {
            FileHandle.standardError.write(Data("Phase verification failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func run(_ options: PhaseOptions) throws {
        try FileManager.default.createDirectory(at: options.output, withIntermediateDirectories: true)
        let graphics = try NightGraphics(libraryURL: options.library)
        let diagnostics = try NightGraphics(libraryURL: options.diagnosticLibrary, fragmentName: "verifyCityRoomStates")
        let renderer = try PhaseRenderer(graphics: graphics, width: options.width, height: options.height)
        let roomRenderer = try PhaseRenderer(graphics: diagnostics, width: 64, height: 64)
        var failures: [String] = []
        var checks: [[String: Any]] = []
        func check(_ condition: Bool, _ name: String) {
            checks.append(["name": name, "passed": condition])
            if !condition { failures.append(name) }
            print("\(condition ? "PASS" : "FAIL"): \(name)")
        }

        let cityPhases: [(String, Float, Double)] = [("evening", 0, 19), ("midnight", 100, 0),
            ("predawn", 180, 4), ("dawn", 220, 6), ("noon", 340, 12), ("dusk", 460, 18), ("next-evening", 480, 19)]
        var cityImages: [String: PhaseImage] = [:]
        var cityReport: [[String: Any]] = []
        for (name, time, hour) in cityPhases {
            let image = try renderer.render(scene: 4, time: time)
            let file = "city-\(name).png"
            try image.savePNG(to: options.output.appendingPathComponent(file))
            cityImages[name] = image
            cityReport.append(["phase": name, "sceneTimeSeconds": time, "simulatedHour": hour, "image": file, "statistics": image.statistics])
        }
        let midnightLuma = cityImages["midnight"]!.statistics["meanDisplayLuminance"] as! Double
        let noonLuma = cityImages["noon"]!.statistics["meanDisplayLuminance"] as! Double
        check(noonLuma > midnightLuma * 1.5 && noonLuma > midnightLuma + 0.10, "City noon is visibly brighter than midnight")
        let beforeMidnight = try renderer.render(scene: 4, time: 99.99)
        let afterMidnight = try renderer.render(scene: 4, time: 100.01)
        let midnightDifference = beforeMidnight.meanChannelDifference(from: afterMidnight)
        check(midnightDifference < 0.015, "City lighting stays continuous across midnight")

        let probeTimes: [Float] = [0, 20, 60, 60.5, 80, 100, 180, 220, 340, 460, 480]
        var probes: [Float: PhaseImage] = [:]
        var roomCounts: [Float: RoomCounts] = [:]
        var roomReport: [[String: Any]] = []
        for time in probeTimes {
            let image = try roomRenderer.render(scene: 4, time: time)
            let counts = RoomCounts(image)
            probes[time] = image
            roomCounts[time] = counts
            roomReport.append(["sceneTimeSeconds": time, "counts": counts.json])
        }
        let totalRooms = 64 * 64 * 2
        check(roomCounts.values.allSatisfy { $0.transitioning < totalRooms / 20 }, "More than 95% of room samples hold a binary ON/OFF state")
        check(roomCounts[20]!.homesOn > roomCounts[180]!.homesOn * 2, "Homes peak in the evening and decline before dawn")
        check(roomCounts[340]!.officesOn > roomCounts[100]!.officesOn * 2, "Office lights are more active at noon than midnight")
        check(roomCounts[340]!.exteriorMean < 0.05 && roomCounts[100]!.exteriorMean > 0.95, "Exterior lights follow dusk and dawn")

        func transitions(_ earlier: PhaseImage, _ later: PhaseImage) -> (on: Int, off: Int, unchanged: Int) {
            var on = 0, off = 0, unchanged = 0
            for index in stride(from: 0, to: earlier.bytes.count, by: 4) {
                for channel in [1, 2] {
                    let a = earlier.bytes[index + channel], b = later.bytes[index + channel]
                    if a <= 5 && b >= 250 { on += 1 }
                    if a >= 250 && b <= 5 { off += 1 }
                    if abs(Int(a) - Int(b)) <= 3 { unchanged += 1 }
                }
            }
            return (on, off, unchanged)
        }
        let nightTransitions = transitions(probes[60]!, probes[80]!)
        let shortHold = transitions(probes[60]!, probes[60.5]!)
        check(nightTransitions.on > 10 && nightTransitions.off > 10, "Nighttime rooms genuinely switch both OFF to ON and ON to OFF")
        check(Double(shortHold.unchanged) / Double(totalRooms) > 0.95, "More than 95% of rooms keep their state over half a second")

        let shipPhases: [(String, Float)] = [("cruise", 12), ("charge", 63), ("stretch", 64.45),
            ("flash", 64.85), ("departure", 65.6), ("warp", 72), ("return", 87), ("reestablished", 91)]
        var shipReport: [[String: Any]] = []
        var hullCounts: [String: Int] = [:]
        for (name, time) in shipPhases {
            let image = try renderer.render(scene: 5, time: time)
            let file = "starship-\(name).png"
            try image.savePNG(to: options.output.appendingPathComponent(file))
            let stats = image.statistics
            hullCounts[name] = stats["neutralBrightHullPixels"] as? Int
            shipReport.append(["phase": name, "sceneTimeSeconds": time, "image": file, "statistics": stats])
        }
        let cruiseHull = hullCounts["cruise"] ?? 0
        check(cruiseHull > options.width * options.height / 1000, "Starship cruise shows a substantial illuminated hull")
        check(Double(hullCounts["departure"] ?? 0) < Double(cruiseHull) * 0.65, "Warp departure removes most of the nearby hull")
        check(Double(hullCounts["warp"] ?? 0) < Double(cruiseHull) * 0.35, "Warp travel leaves much less nearby hull than cruise")
        check(Double(hullCounts["reestablished"] ?? 0) > Double(cruiseHull) * 0.35,
              "The vessel is visible again after the warp sequence")

        var hillValleyReport: [[String: Any]] = []
        var hillValleyImages: [String: PhaseImage] = [:]
        let hillValleyPhases: [(String, Float)] = [("waiting", 12), ("accelerating", 52),
                                             ("lightning", 55), ("after-flash", 56),
                                             ("fire-trails", 61), ("quiet", 75),
                                             ("loop-end", 95.98), ("loop-start", 96)]
        for (name, time) in hillValleyPhases {
            let image = try renderer.render(scene: NightScene.backToTheFuture.rawValue, time: time)
            let file = "hill-valley-\(name).png"
            try image.savePNG(to: options.output.appendingPathComponent(file))
            hillValleyImages[name] = image
            hillValleyReport.append(["phase": name, "sceneTimeSeconds": time,
                                    "image": file, "statistics": image.statistics])
        }
        let flashLuma = hillValleyImages["lightning"]!.statistics["meanDisplayLuminance"] as! Double
        let waitingLuma = hillValleyImages["waiting"]!.statistics["meanDisplayLuminance"] as! Double
        let recoveredLuma = hillValleyImages["after-flash"]!.statistics["meanDisplayLuminance"] as! Double
        check(flashLuma > waitingLuma * 1.1, "Hill Valley lightning visibly illuminates the town")
        check(recoveredLuma < flashLuma * 0.9, "The lightning flash subsides within one second")
        let hillValleySeam = hillValleyImages["loop-end"]!.meanChannelDifference(from: hillValleyImages["loop-start"]!)
        check(hillValleySeam < 0.02, "Hill Valley resets its departure loop without a visible cut")

        var movieReport: [[String: Any]] = []
        if options.movies {
            let movieRenderer = try PhaseRenderer(graphics: graphics, width: 1920, height: 1080)
            let scenes: [(String, Int, Int, Float, Float)] = [("city-day-night-cycle", 4, 480, 0, 480),
                                                            ("starship-warp-sequence", 5, 990, 58, 91)]
            for (name, scene, frames, start, end) in scenes {
                let output = options.output.appendingPathComponent(name + ".mp4")
                var selectedEncoder = "h264_videotoolbox"
                var completed = false
                for encoder in ["h264_videotoolbox", "libx264"] {
                    let writer = try PhaseMovieEncoder(output: output, width: 1920, height: 1080, fps: 30, encoder: encoder)
                    do {
                        for frame in 0..<frames {
                            try autoreleasepool {
                                let time = scene == 4 ? start + Float(frame) / Float(frames - 1) * (end - start)
                                                      : start + Float(frame) / 30
                                try writer.append(movieRenderer.render(scene: scene, time: time))
                            }
                            if frame % 150 == 0 { print("Encoding \(name): \(frame)/\(frames) frames") }
                        }
                        try writer.finish()
                        selectedEncoder = encoder
                        completed = true
                        break
                    } catch {
                        writer.cancel()
                        if encoder == "libx264" { throw error }
                        print("Hardware video encoder unavailable; retrying \(name) with libx264")
                    }
                }
                guard completed else { throw PhaseVerificationError(message: "Could not export \(name)") }
                movieReport.append(["file": output.lastPathComponent, "encoder": selectedEncoder,
                                    "width": 1920, "height": 1080, "framesPerSecond": 30, "frameCount": frames,
                                    "playbackSeconds": Double(frames) / 30,
                                    "sceneTimeStart": start, "sceneTimeEnd": end])
                print("Saved \(output.path)")
            }
        }
        let report: [String: Any] = ["device": graphics.device.name,
            "width": options.width, "height": options.height, "passed": failures.isEmpty,
            "cityCycleSeconds": 480, "cityStartHour": 19, "starshipCycleSeconds": 90,
            "cityPhases": cityReport, "cityMidnightMeanChannelDifference": midnightDifference,
            "roomProbes": roomReport,
            "nightRoomTransitions": ["offToOn": nightTransitions.on, "onToOff": nightTransitions.off],
            "halfSecondUnchangedRoomFraction": Double(shortHold.unchanged) / Double(totalRooms),
            "starshipPhases": shipReport, "hillValleyPhases": hillValleyReport,
            "hillValleyLoopMeanChannelDifference": hillValleySeam,
            "movies": movieReport, "checks": checks,
            "failures": failures,
            "note": "Diagnostic room probes isolate actual state changes from sky and water. Image luminance uses encoded sRGB pixels. Hull counts are broad visual heuristics; inspect the phase images and movies. GPU timings are offscreen samples, not host presentation rates."]
        let reportURL = options.output.appendingPathComponent("phase-verification.json")
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: reportURL)
        print("Saved \(reportURL.path)")
        if !failures.isEmpty { throw PhaseVerificationError(message: failures.joined(separator: "; ")) }
        print("Phase verification passed (\(checks.count) checks).")
    }
}
