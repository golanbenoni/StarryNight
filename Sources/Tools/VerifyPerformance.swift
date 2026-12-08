import AppKit
import MetalKit
import QuartzCore
import CryptoKit

private struct PerformanceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct PerformanceUniforms {
    var resolution: SIMD2<Float>
    var time: Float
    var scene: UInt32
    var speed: Float = 1
    var starDensity: Float = 0.8
    var exposure: Float = 1
    var meteors: UInt32 = 1
    var aurora: Float = 0.8
    var reserved0: Float = 0
    var reserved1: Float = 0
    var reserved2: Float = 0
}

private struct PerformanceCase {
    let scene: Int
    let time: Float
    let width: Int
    let height: Int
    var key: String {
        let stamp = time == floor(time) ? String(Int(time))
            : String(format: "%.2f", time).replacingOccurrences(of: ".", with: "p")
        return "scene\(scene)-t\(stamp)-\(width)x\(height)"
    }
}

private final class PerformanceLibrary {
    let label: String
    let url: URL
    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    let sampler: MTLSamplerState
    let textures: [MTLTexture]
    let forceBase: Bool
    let sceneConstant: String?
    private var pipelines: [Int: MTLRenderPipelineState] = [:]
    private var targets: [String: MTLTexture] = [:]
    private(set) var specializedScenes = Set<Int>()

    init(label: String, url: URL, device: MTLDevice, forceBase: Bool, sceneConstant: String?, resources: URL) throws {
        self.label = label; self.url = url; self.device = device; self.forceBase = forceBase
        self.sceneConstant = sceneConstant
        guard let queue = device.makeCommandQueue() else { throw PerformanceError(message: "Metal command queue unavailable") }
        self.queue = queue
        self.library = try device.makeLibrary(URL: url)
        let loader = MTKTextureLoader(device: device)
        let directory = resources
        textures = try ["RegistryAtlas", "PrancingPonySign", "PonyMaterials", "NarniaTrees", "HillValleyMaterials"].enumerated().map { index, name in
            try loader.newTexture(URL: directory.appendingPathComponent(name + ".png"), options: [
                .SRGB: index >= 2, .origin: MTKTextureLoader.Origin.topLeft.rawValue,
                .generateMipmaps: true, .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
                .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)
            ])
        }
        let descriptor = MTLSamplerDescriptor()
        descriptor.normalizedCoordinates = true
        descriptor.minFilter = .linear; descriptor.magFilter = .linear; descriptor.mipFilter = .linear
        descriptor.sAddressMode = .clampToEdge; descriptor.tAddressMode = .clampToEdge
        descriptor.maxAnisotropy = 8
        guard let sampler = device.makeSamplerState(descriptor: descriptor) else { throw PerformanceError(message: "Metal sampler unavailable") }
        self.sampler = sampler
    }

    private func pipeline(scene: Int) throws -> MTLRenderPipelineState {
        if let pipeline = pipelines[scene] { return pipeline }
        guard let vertex = library.makeFunction(name: "nightVertex"),
              let base = library.makeFunction(name: "nightFragment") else { throw PerformanceError(message: "Missing scene functions in \(label)") }
        // makeFunction(name:) returns an unresolved template when constants
        // exist. Resolve even the generic path with an empty values set.
        var fragment = base.functionConstantsDictionary.isEmpty ? base
            : try library.makeFunction(name: "nightFragment", constantValues: MTLFunctionConstantValues())
        if !forceBase, [6, 7, 8].contains(scene), let name = sceneConstant, let constant = base.functionConstantsDictionary[name] {
            let values = MTLFunctionConstantValues()
            if constant.type == .bool {
                var enabled = true
                values.setConstantValue(&enabled, type: .bool, index: constant.index)
            } else if constant.type == .uint {
                var number = UInt32(scene)
                values.setConstantValue(&number, type: .uint, index: constant.index)
            } else if constant.type == .int {
                var number = Int32(scene)
                values.setConstantValue(&number, type: .int, index: constant.index)
            } else { throw PerformanceError(message: "Unsupported scene function constant type") }
            fragment = try library.makeFunction(name: "nightFragment", constantValues: values)
            specializedScenes.insert(scene)
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex; descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        let result = try device.makeRenderPipelineState(descriptor: descriptor)
        pipelines[scene] = result
        return result
    }

    private func target(_ item: PerformanceCase) throws -> MTLTexture {
        let key = "\(item.width)x\(item.height)"
        if let texture = targets[key] { return texture }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,
            width: item.width, height: item.height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw PerformanceError(message: "Render target unavailable") }
        targets[key] = texture
        return texture
    }

    func render(_ item: PerformanceCase, offset: Float = 0, pixels: Bool = false) throws -> (gpu: Double, wall: Double, pixels: [UInt8]) {
        try autoreleasepool { try renderFrame(item, offset: offset, pixels: pixels) }
    }

    private func renderFrame(_ item: PerformanceCase, offset: Float, pixels: Bool) throws -> (gpu: Double, wall: Double, pixels: [UInt8]) {
        let pipeline = try pipeline(scene: item.scene)
        let texture = try target(item)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        var uniforms = PerformanceUniforms(resolution: SIMD2(Float(item.width), Float(item.height)), time: item.time + offset, scene: UInt32(item.scene))
        let start = CACurrentMediaTime()
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw PerformanceError(message: "Command encoding unavailable")
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<PerformanceUniforms>.stride, index: 0)
        for (index, resource) in textures.enumerated() { encoder.setFragmentTexture(resource, index: index) }
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding(); buffer.commit(); buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        let wall = (CACurrentMediaTime() - start) * 1000
        let gpu = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
        var result: [UInt8] = []
        if pixels {
            result = [UInt8](repeating: 0, count: item.width * item.height * 4)
            texture.getBytes(&result, bytesPerRow: item.width * 4,
                from: MTLRegionMake2D(0, 0, item.width, item.height), mipmapLevel: 0)
        }
        return (gpu, wall, result)
    }
}

@main
enum VerifyPerformance {
    private static func percentile(_ samples: [Double], _ fraction: Double) -> Double {
        let ordered = samples.sorted(), index = Double(samples.count - 1) * fraction
        let lower = Int(index), upper = min(ordered.count - 1, Int(index.rounded(.up)))
        return ordered[lower] + (ordered[upper] - ordered[lower]) * (index - Double(lower))
    }

    private static func png(_ bytes: [UInt8], item: PerformanceCase, url: URL) throws {
        try autoreleasepool { try pngFrame(bytes, item: item, url: url) }
    }

    private static func pngFrame(_ bytes: [UInt8], item: PerformanceCase, url: URL) throws {
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let info = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
        let image = CGImage(width: item.width, height: item.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: item.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info,
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw PerformanceError(message: "Could not encode comparison frame")
        }
        try data.write(to: url)
    }

    static func main() throws {
        precondition(MemoryLayout<PerformanceUniforms>.stride == 48)
        let args = CommandLine.arguments
        if args.contains("--help") {
            print("""
            Usage: VerifyPerformance [--baseline library.metallib] [--candidate library.metallib]
              [--resources atlas-directory] [--sizes 3024x1986,3024x1964,3840x2160]
              [--samples 12] [--warmup 5] [--pony-only | --narnia-only | --bttf-only] [--capture] [--output directory]
              [--scene-constant specializedScene] [--baseline-force-base] [--candidate-force-base]
            --narnia-only renders scene 7 at 0/60/180/300/900 seconds for every size.
            --bttf-only renders scene 8 through its drive, lightning and fire-trail phases.
            In that mode, explicitly passing BOTH libraries compares two versions
            that support the scene; passing only one measures it independently.
            Never use a baseline predating the requested scene.
            Resources default to ./Resources; --resources overrides this directory.
            Samples and warmups are clamped to at least 12 and 5. Capture saves only
            native-size Pony camera 0/180/300 and BTTF story-phase PNGs. Reports save incrementally.
            Force-base resolves optional function constants without defining a value.
            GPU timings are not measurements of live display frame pacing.
            """)
            return
        }
        func value(_ flag: String, _ fallback: String) -> String {
            guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return fallback }
            return args[index + 1]
        }
        let narniaOnly = args.contains("--narnia-only")
        let bttfOnly = args.contains("--bttf-only")
        let newSceneOnly = narniaOnly || bttfOnly
        guard !newSceneOnly || args.contains("--candidate") || args.contains("--baseline") else {
            throw PerformanceError(message: "New-scene checks require a current scene-capable --candidate or --baseline library")
        }
        let output = URL(fileURLWithPath: value("--output", "build/verification/performance"), isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let samples = max(12, Int(value("--samples", "12")) ?? 12)
        let warmups = max(5, Int(value("--warmup", "5")) ?? 5)
        let sizes = try value("--sizes", "3024x1986,3024x1964,3840x2160").split(separator: ",").map { text -> (Int, Int) in
            let pair = text.split(separator: "x").compactMap { Int($0) }
            guard pair.count == 2, pair.allSatisfy({ (64...8192).contains($0) }) else { throw PerformanceError(message: "Invalid resolution") }
            return (pair[0], pair[1])
        }
        guard let device = MTLCreateSystemDefaultDevice() else { throw PerformanceError(message: "Metal unavailable") }
        let constant = value("--scene-constant", "specializedScene")
        let baselineURL = URL(fileURLWithPath: value("--baseline",
            "build/performance-before-v1.9.2/Starry Night.app/Contents/Resources/default.metallib"))
        let resources = URL(fileURLWithPath: value("--resources", "Resources"), isDirectory: true)
        var libraries: [PerformanceLibrary] = []
        // Older libraries render their fallback for new IDs. Do not label
        // that unrelated image as a baseline for a newly added renderer.
        if !newSceneOnly || !args.contains("--candidate") || args.contains("--baseline") {
            libraries.append(try PerformanceLibrary(label: "baseline", url: baselineURL,
                device: device, forceBase: args.contains("--baseline-force-base"), sceneConstant: constant, resources: resources))
        }
        if args.contains("--candidate") {
            libraries.append(try PerformanceLibrary(label: "candidate", url: URL(fileURLWithPath: value("--candidate", "")),
                device: device, forceBase: args.contains("--candidate-force-base"), sceneConstant: constant, resources: resources))
        }
        let scene = bttfOnly ? 8 : (narniaOnly ? 7 : 6)
        let times: [Float] = bttfOnly ? [0, 12, 42, 52, 54.90, 54.97, 55, 55.08, 56, 61, 67, 95, 900] : (narniaOnly ? [0, 60, 180, 300, 900] : [0, 60, 120, 180, 240, 300, 345])
        var cases = sizes.flatMap { width, height in
            times.map { PerformanceCase(scene: scene, time: $0, width: width, height: height) }
        }
        if !newSceneOnly, !args.contains("--pony-only"), let native = sizes.first {
            cases += (0..<6).map { PerformanceCase(scene: $0, time: 12, width: native.0, height: native.1) }
        }
        let process = Process(); let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid,pcpu,time,comm"]; process.standardOutput = pipe
        try process.run()
        let processData = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        let contenders = (String(data: processData, encoding: .utf8) ?? "").split(separator: "\n").filter {
            $0.contains("legacyScreenSaver") || $0.contains("StarryNightPreview") || $0.contains("WallpaperAgent") || $0.contains("WindowServer")
        }.map(String.init)
        let display = CGDisplayCopyDisplayMode(CGMainDisplayID())
        var report: [String: Any] = ["generatedAt": ISO8601DateFormatter().string(from: Date()), "gpu": device.name,
            "operatingSystem": ProcessInfo.processInfo.operatingSystemVersionString,
            "physicalMemoryGB": Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824,
            "thermalStateAtStart": ProcessInfo.processInfo.thermalState.rawValue,
            "lowPowerMode": ProcessInfo.processInfo.isLowPowerModeEnabled,
            "display": ["pixelWidth": display?.pixelWidth ?? 0, "pixelHeight": display?.pixelHeight ?? 0,
                         "refreshRateHz": display?.refreshRate ?? 0],
            "method": "5+ warmups and 12+ samples. " + (libraries.count == 2
                ? "Before/after alternate AB then BA each frame. " : "One selected library is measured without a before/after comparison. ")
                + "Same full-resolution triangle, uniforms, textures and sampler as production. GPU command durations exclude display synchronization and are not measured presentation FPS.",
            "mode": bttfOnly ? "bttf-only" : (narniaOnly ? "narnia-only" : (args.contains("--pony-only") ? "pony-only" : "pony-and-existing-scenes")),
            "competingProcessSnapshot": contenders, "sceneFunctionConstant": constant,
            "libraries": libraries.map { ["label": $0.label, "path": $0.url.path, "forceBase": $0.forceBase,
                "sha256": SHA256.hash(data: (try? Data(contentsOf: $0.url)) ?? Data()).map { String(format: "%02x", $0) }.joined()] as [String: Any] }, "cases": [[String: Any]]()]
        var rows: [[String: Any]] = []
        for item in cases {
            for frame in 0..<warmups {
                for index in (frame % 2 == 0 ? Array(libraries.indices) : Array(libraries.indices.reversed())) {
                    _ = try libraries[index].render(item, offset: Float(frame) / 60)
                }
            }
            var gpu = libraries.map { _ in [Double]() }, wall = libraries.map { _ in [Double]() }
            for frame in 0..<samples {
                for index in (frame % 2 == 0 ? Array(libraries.indices) : Array(libraries.indices.reversed())) {
                    let timing = try libraries[index].render(item, offset: Float(frame + warmups) / 60)
                    gpu[index].append(timing.gpu); wall[index].append(timing.wall)
                }
            }
            var row: [String: Any] = ["case": item.key, "scene": item.scene, "sceneTimeSeconds": item.time,
                "width": item.width, "height": item.height, "samples": samples, "warmup": warmups]
            for index in libraries.indices {
                let median = percentile(gpu[index], 0.5), p95 = percentile(gpu[index], 0.95)
                row[libraries[index].label] = ["gpuMedianMilliseconds": median, "gpuP95Milliseconds": p95,
                    "gpuMinimumMilliseconds": gpu[index].min()!, "gpuMaximumMilliseconds": gpu[index].max()!,
                    "submitToCompletionMedianMilliseconds": percentile(wall[index], 0.5),
                    "submitToCompletionP95Milliseconds": percentile(wall[index], 0.95),
                    "gpuOnlyEquivalentFPS": 1000 / max(0.001, median), "gpuSamplesMilliseconds": gpu[index],
                    "specialized": libraries[index].specializedScenes.contains(item.scene)] as [String: Any]
            }
            if libraries.count == 2 {
                row["medianGPUSpeedup"] = percentile(gpu[0], 0.5) / percentile(gpu[1], 0.5)
                let before = try libraries[0].render(item, pixels: true).pixels
                let after = try libraries[1].render(item, pixels: true).pixels
                var changed = 0, total = 0, maximum = 0
                for pixel in stride(from: 0, to: before.count, by: 4) {
                    var differs = false
                    for channel in 0..<3 {
                        let delta = abs(Int(before[pixel + channel]) - Int(after[pixel + channel]))
                        maximum = max(maximum, delta); total += delta; differs = differs || delta != 0
                    }
                    if differs { changed += 1 }
                }
                row["quality"] = ["identicalPixels": changed == 0, "maximumChannelError8Bit": maximum,
                    "meanAbsoluteChannelError8Bit": Double(total) / Double(item.width * item.height * 3),
                    "changedPixelFraction": Double(changed) / Double(item.width * item.height)]
                if args.contains("--capture"),
                   (item.scene == 6 && [Float(0), 180, 300].contains(item.time)
                    && item.width == sizes[0].0 && item.height == sizes[0].1) || item.scene == 8 {
                    try png(before, item: item, url: output.appendingPathComponent("\(item.key)-before.png"))
                    try png(after, item: item, url: output.appendingPathComponent("\(item.key)-after.png"))
                }
            }
            if libraries.count == 1, args.contains("--capture"), item.scene == 8 {
                let frame = try libraries[0].render(item, pixels: true).pixels
                try png(frame, item: item, url: output.appendingPathComponent("\(item.key)-\(libraries[0].label).png"))
            }
            rows.append(row)
            report["cases"] = rows
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent("performance.json"), options: .atomic)
            let summary = libraries.indices.map { "\(libraries[$0].label)=\(String(format: "%.2f", percentile(gpu[$0], 0.5)))ms p95=\(String(format: "%.2f", percentile(gpu[$0], 0.95)))" }.joined(separator: "; ")
            print("\(item.key): \(summary)")
            fflush(stdout)
        }
        report["finishedAt"] = ISO8601DateFormatter().string(from: Date())
        report["thermalStateAtEnd"] = ProcessInfo.processInfo.thermalState.rawValue
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("performance.json"))
        print("Report: \(output.appendingPathComponent("performance.json").path)")
    }
}
