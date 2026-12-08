import AppKit
import MetalKit

@main
enum VerifyNight {
    static func main() throws {
        let arguments = CommandLine.arguments
        func value(_ flag: String, _ fallback: String) -> String {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return fallback }
            return arguments[index + 1]
        }
        let directory = URL(fileURLWithPath: value("--output", "build/verification"), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let library = URL(fileURLWithPath: value("--library", "build/Starry Night.app/Contents/Resources/default.metallib"))
        let width = Int(value("--width", "3024")) ?? 3024
        let height = Int(value("--height", "1986")) ?? 1986
        let graphics = try NightGraphics(libraryURL: library)
        precondition(MemoryLayout<NightUniforms>.stride == 48, "Metal uniform layout changed")
        precondition(graphics.ponySignTexture.width == 1024 && graphics.ponySignTexture.height == 1024,
                     "Prancing Pony sign must be 1024 × 1024")
        precondition(graphics.ponySignTexture.mipmapLevelCount == 11, "Prancing Pony sign mip chain is incomplete")
        guard let treeURL = graphics.narniaTreesSourceURL,
              let treeData = try? Data(contentsOf: treeURL),
              let treeBitmap = NSBitmapImageRep(data: treeData), treeBitmap.hasAlpha else {
            fatalError("Narnia requires its transparent woodland atlas")
        }
        var treeCoverage: [[String: Any]] = []
        let tileWidth = treeBitmap.pixelsWide / 2
        let tileHeight = treeBitmap.pixelsHigh / 2
        for tile in 0..<4 {
            var empty = 0, solid = 0
            for y in 0..<32 { for x in 0..<32 {
                let px = (tile % 2) * tileWidth + (x * 2 + 1) * tileWidth / 64
                let py = (tile / 2) * tileHeight + (y * 2 + 1) * tileHeight / 64
                let alpha = treeBitmap.colorAt(x: px, y: py)?.alphaComponent ?? 0
                if alpha < 0.02 { empty += 1 }
                if alpha > 0.5 { solid += 1 }
            } }
            precondition(empty > 256 && solid > 4, "Each Narnia atlas cell must contain a visible tree on transparent space")
            treeCoverage.append(["cell": tile, "transparentSamples": empty, "treeSamples": solid])
        }
        precondition(graphics.narniaTreesTexture.mipmapLevelCount > 1, "Narnia woodland mip chain is missing")
        guard let materialURL = graphics.hillValleyMaterialsSourceURL,
              let materialBitmap = NSBitmapImageRep(data: try Data(contentsOf: materialURL)) else {
            fatalError("Hill Valley requires its photographic material atlas")
        }
        precondition(graphics.hillValleyMaterialsTexture.mipmapLevelCount > 1,
                     "Hill Valley materials need a complete filtered mip chain")
        var materialMeans: [[Double]] = []
        for tile in 0..<4 {
            var mean = [Double](repeating: 0, count: 3)
            for y in 0..<8 { for x in 0..<8 {
                let px = (tile % 2) * materialBitmap.pixelsWide / 2 + (x * 2 + 1) * materialBitmap.pixelsWide / 32
                let py = (tile / 2) * materialBitmap.pixelsHigh / 2 + (y * 2 + 1) * materialBitmap.pixelsHigh / 32
                let color = materialBitmap.colorAt(x: px, y: py)!.usingColorSpace(.sRGB)!
                mean[0] += Double(color.redComponent) / 64; mean[1] += Double(color.greenComponent) / 64; mean[2] += Double(color.blueComponent) / 64
            } }
            materialMeans.append(mean)
        }
        precondition(materialMeans[0][0] > materialMeans[0][2] * 1.5 && materialMeans[1][0] > 0.6
                     && abs(materialMeans[2][0] - materialMeans[2][2]) < 0.08 && materialMeans[3][0] < 0.4,
                     "Hill Valley atlas quadrants must remain brick, limestone, steel and asphalt")
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,
                                                                 width: width, height: height,
                                                                 mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        guard let texture = graphics.device.makeTexture(descriptor: descriptor) else { fatalError("No render texture") }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let size = CGSize(width: width, height: height)
        func render(_ preferences: NightPreferences, time: Float) throws -> Double {
            guard let buffer = graphics.queue.makeCommandBuffer() else { fatalError("No command buffer") }
            graphics.encode(into: buffer, pass: pass,
                            uniforms: NightUniforms(size: size, time: time, preferences: preferences))
            buffer.commit()
            buffer.waitUntilCompleted()
            if let error = buffer.error { throw error }
            return (buffer.gpuEndTime - buffer.gpuStartTime) * 1_000
        }
        func pixels() -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            texture.getBytes(&bytes, bytesPerRow: width * 4,
                             from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            return bytes
        }
        func savePNG(_ bytes: [UInt8], name: String) throws {
            let provider = CGDataProvider(data: Data(bytes) as CFData)!
            let info = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
            let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: info, provider: provider, decode: nil,
                                shouldInterpolate: false, intent: .defaultIntent)!
            let bitmap = NSBitmapImageRep(cgImage: image)
            try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
        }
        var results: [[String: Any]] = []
        let names = ["alpine-lake", "desert-dunes", "moonlit-coast", "legacy-starry-night", "starlight-city", "starship-tng", "prancing-pony", "narnia-lantern-waste", "back-to-the-future"]
        precondition(names.count == NightScene.allCases.count, "Render checks and scene choices disagree")
        let scenes: [Int]
        if arguments.contains("--scene") {
            guard let selected = Int(value("--scene", "")), names.indices.contains(selected) else {
                fatalError("--scene must be an existing scene identifier (0…\(names.count - 1))")
            }
            scenes = [selected]
        } else {
            scenes = Array(names.indices)
        }
        for scene in scenes {
            var preferences = NightPreferences()
            preferences.scene = scene
            _ = try render(preferences, time: 12)
            let first = pixels()
            try savePNG(first, name: "\(names[scene]).png")
            _ = try render(preferences, time: 22)
            let later = pixels()
            var difference: Double = 0
            var litPixels = 0
            var changedPixels = 0
            for i in stride(from: 0, to: first.count, by: 4) {
                let delta = abs(Int(first[i]) - Int(later[i])) + abs(Int(first[i+1]) - Int(later[i+1])) + abs(Int(first[i+2]) - Int(later[i+2]))
                difference += Double(delta)
                if delta > 3 { changedPixels += 1 }
                if Int(first[i]) + Int(first[i+1]) + Int(first[i+2]) > 12 { litPixels += 1 }
            }
            let visibleMinimum = scene == 3 ? width * height / 10_000 : (scene == 5 ? width * height / 40 : width * height / 2)
            let animatedMinimum = scene == 3 ? width * height / 100_000 : width * height / 1_000
            guard changedPixels > animatedMinimum, litPixels > visibleMinimum else {
                fatalError("Scene \(scene) did not render an animated visible image")
            }
            if scene == 3 {
                // The original has an exactly black field with isolated points of
                // light. Check late buildup too, rather than accepting an empty sky.
                _ = try render(preferences, time: 150)
                let mature = pixels()
                try savePNG(mature, name: "legacy-starry-night-mature.png")
                var blackPixels = 0, skyLights = 0, windowLights = 0
                for y in 0..<height {
                    for x in 0..<width {
                        let i = (y * width + x) * 4
                        let sum = Int(mature[i]) + Int(mature[i+1]) + Int(mature[i+2])
                        if sum == 0 { blackPixels += 1 }
                        if sum > 48 {
                            if y < height / 2 { skyLights += 1 }
                            if y > height * 2 / 3 { windowLights += 1 }
                        }
                    }
                }
                guard blackPixels > width * height * 8 / 10, skyLights > 30, windowLights > 30 else {
                    fatalError("Legacy scene must have a black sky, visible stars and illuminated windows")
                }
                var initialLights = 0, matureLights = 0
                for i in stride(from: 0, to: first.count, by: 4) {
                    if Int(first[i]) + Int(first[i+1]) + Int(first[i+2]) > 48 { initialLights += 1 }
                    if Int(mature[i]) + Int(mature[i+1]) + Int(mature[i+2]) > 48 { matureLights += 1 }
                }
                guard matureLights > initialLights else {
                    fatalError("Legacy night did not build up lights over time")
                }
            }
            if scene == 4 {
                _ = try render(preferences, time: 150)
                try savePNG(pixels(), name: "starlight-city-night.png")
            }
            if scene == 5 {
                // A broad, illuminated vessel should occupy the frame rather
                // than passing a render check as an almost empty star field.
                var hullPixels = 0
                for y in (height / 5)..<(height * 4 / 5) {
                    for x in (width / 6)..<(width * 5 / 6) {
                        let i = (y * width + x) * 4
                        if min(first[i], first[i+1], first[i+2]) > 45 { hullPixels += 1 }
                    }
                }
                guard hullPixels > width * height / 200 else {
                    fatalError("Starship scene did not show a visible illuminated vessel")
                }
                for time: Float in [0, 55, 110] {
                    _ = try render(preferences, time: time)
                    try savePNG(pixels(), name: "starship-tng-\(Int(time)).png")
                }
            }
            if scene == NightScene.narnia.rawValue {
                // Snowfall is a real scene control, independent of the camera.
                var sparse = preferences
                sparse.starDensity = 0.25
                _ = try render(sparse, time: 12)
                let sparseSnow = pixels()
                var dense = preferences
                dense.starDensity = 1
                _ = try render(dense, time: 12)
                let denseSnow = pixels()
                var snowChanged = 0
                for i in stride(from: 0, to: sparseSnow.count, by: 4) {
                    let delta = abs(Int(sparseSnow[i]) - Int(denseSnow[i]))
                        + abs(Int(sparseSnow[i+1]) - Int(denseSnow[i+1]))
                        + abs(Int(sparseSnow[i+2]) - Int(denseSnow[i+2]))
                    if delta > 3 { snowChanged += 1 }
                }
                guard snowChanged > width * height / 2000 else {
                    fatalError("Narnia's Snowfall control did not change the rendered snow")
                }
                try savePNG(sparseSnow, name: "narnia-light-snow.png")
                try savePNG(denseSnow, name: "narnia-heavy-snow.png")
                for time: Float in [0, 90, 300, 900, 3600] {
                    _ = try render(preferences, time: time)
                    try savePNG(pixels(), name: "narnia-lantern-waste-\(Int(time)).png")
                }
            }
            if scene == NightScene.backToTheFuture.rawValue {
                var sparse = preferences
                sparse.starDensity = 0.25
                _ = try render(sparse, time: 12)
                let lightRain = pixels()
                var dense = preferences
                dense.starDensity = 1
                _ = try render(dense, time: 12)
                let heavyRain = pixels()
                var changedRain = 0
                for i in stride(from: 0, to: lightRain.count, by: 4) {
                    let delta = abs(Int(lightRain[i]) - Int(heavyRain[i]))
                        + abs(Int(lightRain[i+1]) - Int(heavyRain[i+1]))
                        + abs(Int(lightRain[i+2]) - Int(heavyRain[i+2]))
                    if delta > 3 { changedRain += 1 }
                }
                precondition(changedRain > width * height / 2000,
                             "Hill Valley's Rain control must change visible precipitation")
                try savePNG(lightRain, name: "back-to-the-future-light-rain.png")
                try savePNG(heavyRain, name: "back-to-the-future-heavy-rain.png")
                // Inspect departure, residual trails, loop boundary, and long runs.
                // These are the actual production fragment, without the info overlay.
                for time: Float in [0, 42, 52, 55, 55.1, 56, 61, 67, 95.98, 96, 900, 3600] {
                    _ = try render(preferences, time: time)
                    try savePNG(pixels(), name: "back-to-the-future-\(time).png")
                }
            }
            var durations: [Double] = []
            for frame in 0..<24 {
                durations.append(try render(preferences, time: 24 + Float(frame) / 60))
            }
            let sorted = durations.sorted()
            let median = sorted[sorted.count / 2]
            let result: [String: Any] = [
                "scene": names[scene], "width": width, "height": height,
                "gpuMedianMilliseconds": median, "gpuMaximumMilliseconds": sorted.last!,
                "estimatedGPUFramesPerSecond": 1000 / max(0.001, median),
                "animatedPixelFraction": Double(changedPixels) / Double(width * height),
                "meanChannelChange": difference / Double(width * height * 3)
            ]
            results.append(result)
            print("\(names[scene]): \(width)×\(height), median GPU \(String(format: "%.2f", median)) ms, animated \(String(format: "%.1f", Double(changedPixels) * 100 / Double(width * height)))%")
        }
        let report: [String: Any] = ["device": graphics.device.name, "scenes": results,
                                     "hillValleyMaterials": ["width": graphics.hillValleyMaterialsTexture.width,
                                                             "height": graphics.hillValleyMaterialsTexture.height,
                                                             "mipLevels": graphics.hillValleyMaterialsTexture.mipmapLevelCount,
                                                             "quadrantMeansSRGB": materialMeans],
                                     "narniaTrees": ["width": graphics.narniaTreesTexture.width,
                                                     "height": graphics.narniaTreesTexture.height,
                                                     "mipLevels": graphics.narniaTreesTexture.mipmapLevelCount,
                                                     "coverage": treeCoverage],
                                     "ponySign": ["source": graphics.ponySignSourceURL?.path ?? "", "width": graphics.ponySignTexture.width,
                                                  "height": graphics.ponySignTexture.height, "mipLevels": graphics.ponySignTexture.mipmapLevelCount],
                                     "note": "Offscreen GPU timings, not a measurement of the screen saver host's presentation rate."]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: directory.appendingPathComponent("render-verification.json"))
    }
}
