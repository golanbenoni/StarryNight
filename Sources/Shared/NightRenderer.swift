import AppKit
import MetalKit
import QuartzCore

// Keep this layout in step with NightScene.metal (48 bytes).
struct NightUniforms {
    var resolution: SIMD2<Float>
    var time: Float
    var scene: UInt32
    var speed: Float
    var starDensity: Float
    var exposure: Float
    var meteors: UInt32
    var aurora: Float
    // The live renderer sets these from its real presentation clock. Raw scene
    // checks leave care disabled; diagnostic fragments may reuse the fields.
    var reserved0: Float = 0 // Unscaled active-presentation seconds.
    var reserved1: Float = 0
    var reserved2: Float = 0

    init(size: CGSize, time: Float, preferences: NightPreferences) {
        resolution = SIMD2(Float(size.width), Float(size.height))
        self.time = time
        scene = UInt32(max(0, min(NightScene.allCases.count - 1, preferences.scene)))
        speed = max(0.1, min(3, preferences.speed))
        starDensity = max(0, min(1, preferences.starDensity))
        exposure = max(0.4, min(1.8, preferences.brightness))
        meteors = preferences.meteors ? 1 : 0
        aurora = max(0, min(1, preferences.aurora))
    }
}

enum NightMetalError: LocalizedError {
    case unavailable, missingLibrary, missingFunctions, missingRegistry, missingPonySign, missingPonyMaterials, missingNarniaTrees, missingHillValleyMaterials
    case invalidRegistry(String), invalidPonySign(String), invalidPonyMaterials(String), invalidNarniaTrees(String), invalidHillValleyMaterials(String)
    var errorDescription: String? {
        switch self {
        case .unavailable: return "This Mac could not start Metal graphics."
        case .missingLibrary: return "The Starry Night graphics library is missing. Reinstall the complete app or screensaver."
        case .missingFunctions: return "The Starry Night graphics library is incomplete."
        case .missingRegistry: return "The Starry Night ship markings are missing (RegistryAtlas.png). Reinstall the complete app or screensaver."
        case .invalidRegistry(let detail): return "Starry Night could not load the ship markings. \(detail)"
        case .missingPonySign: return "The Prancing Pony sign is missing (PrancingPonySign.png). Reinstall the complete app or screensaver."
        case .invalidPonySign(let detail): return "Starry Night could not load the Prancing Pony sign. \(detail)"
        case .missingPonyMaterials: return "The Prancing Pony materials are missing (PonyMaterials.png). Reinstall the complete app or screensaver."
        case .invalidPonyMaterials(let detail): return "Starry Night could not load the Prancing Pony materials. \(detail)"
        case .missingNarniaTrees: return "The Narnia woodland textures are missing (NarniaTrees.png). Reinstall the complete app or screensaver."
        case .invalidNarniaTrees(let detail): return "Starry Night could not load the Narnia woodland textures. \(detail)"
        case .missingHillValleyMaterials: return "The Hill Valley materials are missing (HillValleyMaterials.png). Reinstall the complete app or screensaver."
        case .invalidHillValleyMaterials(let detail): return "Starry Night could not load the Hill Valley materials. \(detail)"
        }
    }
}

/// Shared by the live view and the deterministic image/performance checks.
final class NightGraphics {
    private static var liveGraphics: [UInt64: NightGraphics] = [:]
    private static let liveGraphicsLock = NSLock()

    /// Textures and pipelines are immutable and reusable by every display on a GPU.
    static func shared(for screen: NSScreen?) throws -> NightGraphics {
        let preferred = screen.flatMap { NightDisplayTopology.displayID(for: $0) }
            .flatMap { CGDirectDisplayCopyCurrentMetalDevice($0) } ?? MTLCreateSystemDefaultDevice()
        guard let preferred else { throw NightMetalError.unavailable }
        liveGraphicsLock.lock()
        defer { liveGraphicsLock.unlock() }
        if let existing = liveGraphics[preferred.registryID] { return existing }
        let created = try NightGraphics(device: preferred)
        liveGraphics[preferred.registryID] = created
        return created
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    private let scenePipelines: [UInt32: MTLRenderPipelineState]
    let registryTexture: MTLTexture
    let registrySampler: MTLSamplerState
    let registrySourceURL: URL?
    let ponySignTexture: MTLTexture
    let ponySignSourceURL: URL?
    let ponyMaterialsTexture: MTLTexture
    let ponyMaterialsSourceURL: URL?
    let narniaTreesTexture: MTLTexture
    let narniaTreesSourceURL: URL?
    let hillValleyMaterialsTexture: MTLTexture
    let hillValleyMaterialsSourceURL: URL?

    init(bundle: Bundle = Bundle(for: NightMetalView.self), libraryURL: URL? = nil,
         fragmentName: String = "nightFragment", registryURL: URL? = nil,
         ponySignURL: URL? = nil, ponyMaterialsURL: URL? = nil, narniaTreesURL: URL? = nil,
         hillValleyMaterialsURL: URL? = nil, device requestedDevice: MTLDevice? = nil) throws {
        guard let device = requestedDevice ?? MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { throw NightMetalError.unavailable }
        self.device = device
        self.queue = queue
        let library: MTLLibrary
        if let url = libraryURL ?? bundle.url(forResource: "default", withExtension: "metallib") {
            library = try device.makeLibrary(URL: url)
        } else if let bundled = try? device.makeDefaultLibrary(bundle: bundle) {
            library = bundled
        } else {
            throw NightMetalError.missingLibrary
        }
        guard let vertex = library.makeFunction(name: "nightVertex"),
              let unconfiguredFragment = library.makeFunction(name: fragmentName) else {
            throw NightMetalError.missingFunctions
        }
        let supportsSceneSpecialization = unconfiguredFragment.functionConstantsDictionary["specializedScene"] != nil
        let genericConstants = MTLFunctionConstantValues()
        if fragmentName == "nightFragment", unconfiguredFragment.functionConstantsDictionary["omitComplexScenes"] != nil {
            // These worlds always use their own specialized pipeline below.
            // Prune them from the landscape pipeline to keep its startup and
            // register requirements independent of detailed vehicle geometry.
            var omit = true
            genericConstants.setConstantValue(&omit, type: .bool, index: 1)
        }
        let fragment = try supportsSceneSpecialization
            ? library.makeFunction(name: fragmentName, constantValues: genericConstants)
            : unconfiguredFragment
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "Starry Night • full resolution scenery"
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        var specializedPipelines: [UInt32: MTLRenderPipelineState] = [:]
        if fragmentName == "nightFragment", supportsSceneSpecialization {
            for choice in [NightScene.prancingPony, .narnia, .backToTheFuture] {
                var scene = UInt32(choice.rawValue)
                let constants = MTLFunctionConstantValues()
                constants.setConstantValue(&scene, type: .uint, index: 0)
                let specialized = try library.makeFunction(name: fragmentName, constantValues: constants)
                descriptor.fragmentFunction = specialized
                descriptor.label = "Starry Night • " + choice.title
                specializedPipelines[scene] = try device.makeRenderPipelineState(descriptor: descriptor)
            }
        }
        scenePipelines = specializedPipelines

        // An explicit library's neighboring atlas keeps offline checks on the
        // same resources as the app. Diagnostic libraries live in build/.
        registrySourceURL = Self.resourceURL(named: "RegistryAtlas", explicit: registryURL, libraryURL: libraryURL, bundle: bundle)
        registryTexture = try Self.loadTexture(device: device, url: registrySourceURL, label: "registry ink coverage",
                                                 diagnostic: fragmentName != "nightFragment", missing: .missingRegistry,
                                                 invalid: NightMetalError.invalidRegistry)
        ponySignSourceURL = Self.resourceURL(named: "PrancingPonySign", explicit: ponySignURL, libraryURL: libraryURL, bundle: bundle)
        ponySignTexture = try Self.loadTexture(device: device, url: ponySignSourceURL, label: "Prancing Pony sign coverage",
                                                diagnostic: fragmentName != "nightFragment", missing: .missingPonySign,
                                                invalid: NightMetalError.invalidPonySign)
        ponyMaterialsSourceURL = Self.resourceURL(named: "PonyMaterials", explicit: ponyMaterialsURL, libraryURL: libraryURL, bundle: bundle)
        ponyMaterialsTexture = try Self.loadTexture(device: device, url: ponyMaterialsSourceURL, label: "Prancing Pony material colors",
                                                   diagnostic: fragmentName != "nightFragment", missing: .missingPonyMaterials,
                                                   invalid: NightMetalError.invalidPonyMaterials, sRGB: true)
        if ponyMaterialsSourceURL != nil && (ponyMaterialsTexture.width < 2 || ponyMaterialsTexture.height < 2
            || ponyMaterialsTexture.width % 2 != 0 || ponyMaterialsTexture.height % 2 != 0) {
            throw NightMetalError.invalidPonyMaterials("PonyMaterials.png must contain an evenly divided 2 × 2 atlas.")
        }
        narniaTreesSourceURL = Self.resourceURL(named: "NarniaTrees", explicit: narniaTreesURL, libraryURL: libraryURL, bundle: bundle)
        narniaTreesTexture = try Self.loadTexture(device: device, url: narniaTreesSourceURL, label: "snow-covered woodland trees",
                                                diagnostic: fragmentName != "nightFragment", missing: .missingNarniaTrees,
                                                invalid: NightMetalError.invalidNarniaTrees, sRGB: true, diagnosticAlpha: 0)
        if narniaTreesSourceURL != nil && (narniaTreesTexture.width < 1024 || narniaTreesTexture.height < 1024
            || narniaTreesTexture.width % 2 != 0 || narniaTreesTexture.height % 2 != 0) {
            throw NightMetalError.invalidNarniaTrees("NarniaTrees.png must contain an evenly divided 2 × 2 atlas of at least 1024 × 1024 pixels.")
        }
        hillValleyMaterialsSourceURL = Self.resourceURL(named: "HillValleyMaterials", explicit: hillValleyMaterialsURL, libraryURL: libraryURL, bundle: bundle)
        hillValleyMaterialsTexture = try Self.loadTexture(device: device, url: hillValleyMaterialsSourceURL, label: "Hill Valley brick, limestone, steel and asphalt",
                                                        diagnostic: fragmentName != "nightFragment", missing: .missingHillValleyMaterials,
                                                        invalid: NightMetalError.invalidHillValleyMaterials, sRGB: true)
        if hillValleyMaterialsSourceURL != nil && (hillValleyMaterialsTexture.width < 1024 || hillValleyMaterialsTexture.height < 1024
            || hillValleyMaterialsTexture.width % 2 != 0 || hillValleyMaterialsTexture.height % 2 != 0) {
            throw NightMetalError.invalidHillValleyMaterials("HillValleyMaterials.png must be an evenly divided 2 × 2 atlas of at least 1024 × 1024 pixels.")
        }
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.label = "Starry Night • filtered scenery atlases"
        samplerDescriptor.normalizedCoordinates = true
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.mipFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        samplerDescriptor.maxAnisotropy = 8
        guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else { throw NightMetalError.unavailable }
        registrySampler = sampler
    }

    private static func resourceURL(named name: String, explicit: URL?, libraryURL: URL?, bundle: Bundle) -> URL? {
        let adjacent = libraryURL?.deletingLastPathComponent().appendingPathComponent(name + ".png")
        let availableAdjacent = adjacent.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        return explicit ?? availableAdjacent ?? bundle.url(forResource: name, withExtension: "png")
    }

    private static func loadTexture(device: MTLDevice, url: URL?, label: String, diagnostic: Bool,
                                    missing: NightMetalError, invalid: (String) -> NightMetalError,
                                    sRGB: Bool = false, diagnosticAlpha: UInt8 = 255) throws -> MTLTexture {
        if let url {
            do {
                let texture = try MTKTextureLoader(device: device).newTexture(URL: url, options: [
                    .SRGB: sRGB, // Ink masks are linear coverage; material colors are encoded sRGB.
                    .origin: MTKTextureLoader.Origin.topLeft.rawValue,
                    .generateMipmaps: true,
                    .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
                    .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)
                ])
                texture.label = "Starry Night • " + label
                return texture
            } catch {
                throw invalid("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        guard diagnostic else { throw missing }
        // Diagnostics receive zero ink coverage or neutral gray material color.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: sRGB ? .rgba8Unorm_srgb : .rgba8Unorm,
                                                                 width: 1, height: 1, mipmapped: false)
        descriptor.usage = .shaderRead
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw NightMetalError.unavailable }
        let neutral: UInt8 = sRGB ? 128 : 0
        let pixel: [UInt8] = [neutral, neutral, neutral, diagnosticAlpha]
        pixel.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: 4)
        }
        texture.label = "Starry Night • empty diagnostic " + label
        return texture
    }

    func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor,
                uniforms: NightUniforms) {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "Night sky, landscape and atmosphere"
        encoder.setRenderPipelineState(scenePipelines[uniforms.scene] ?? pipeline)
        var value = uniforms
        encoder.setFragmentBytes(&value, length: MemoryLayout<NightUniforms>.stride, index: 0)
        encoder.setFragmentTexture(registryTexture, index: 0)
        encoder.setFragmentTexture(ponySignTexture, index: 1)
        encoder.setFragmentTexture(ponyMaterialsTexture, index: 2)
        encoder.setFragmentTexture(narniaTreesTexture, index: 3)
        encoder.setFragmentTexture(hillValleyMaterialsTexture, index: 4)
        encoder.setFragmentSamplerState(registrySampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}

final class NightMetalView: NSView {
    private var metalView: MTKView?
    private var renderer: NightViewRenderer?
    private var informationOverlay: NightInfoOverlayView?
    private var informationTimer: Timer?
    private var informationSnapshot: NightInfoSnapshot?
    private var lastInformationRead = Date.distantPast
    private static var lastCompanionRefresh = Date.distantPast
    private let isSmallPreview: Bool
    private let isScreenSaverPresentation: Bool
    private var wantsAnimation = true
    private var screenObservers: [NSObjectProtocol] = []
    private let initialScreen: NSScreen?
    var fullScreenPreview = false {
        didSet {
            guard oldValue != fullScreenPreview else { return }
            renderer?.setDisplayCareContext(isScreenSaverPresentation || fullScreenPreview)
            renderer?.publishInformationPresentation()
            updateFramePacing()
        }
    }
    private(set) var graphicsError: String?
    var preferences: NightPreferences = .load() {
        didSet {
            guard oldValue != preferences else { return }
            renderer?.preferences = preferences
            renderer?.resetDisplayCareClock()
            if preferences.scene == NightScene.starship.rawValue && oldValue.scene != preferences.scene {
                renderer?.restartStarshipCruise()
            }
            updateFramePacing()
            updateInformation(forceRead: false)
            updateInformationTimer()
            metalView?.draw()
        }
    }

    init(frame: NSRect, preview: Bool = false, screenSaver: Bool = false, screen: NSScreen? = nil) {
        isSmallPreview = preview
        isScreenSaverPresentation = screenSaver
        initialScreen = screen
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        isSmallPreview = false
        isScreenSaverPresentation = false
        initialScreen = nil
        super.init(coder: coder)
        setup()
    }

    override var isOpaque: Bool { true }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        do {
            let graphics = try NightGraphics.shared(for: window?.screen ?? initialScreen)
            let canvas = MTKView(frame: bounds, device: graphics.device)
            canvas.autoresizingMask = [.width, .height]
            canvas.colorPixelFormat = .bgra8Unorm_srgb
            canvas.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            canvas.clearColor = MTLClearColorMake(0.005, 0.01, 0.025, 1)
            canvas.framebufferOnly = true
            canvas.autoResizeDrawable = false
            canvas.enableSetNeedsDisplay = false
            canvas.preferredFramesPerSecond = Self.targetFrameRate(preferred: preferences.preferredFPS,
                preview: isSmallPreview, screenSaver: isScreenSaverPresentation, size: bounds.size,
                fullScreen: fullScreenPreview)
            let renderer = NightViewRenderer(graphics: graphics, preferences: preferences,
                                             displayCareContext: isScreenSaverPresentation || fullScreenPreview)
            canvas.delegate = renderer
            self.renderer = renderer
            self.metalView = canvas
            addSubview(canvas)
            // The preview flag is unreliable in recent legacy saver hosts.
            // Use actual geometry for privacy in that host's small thumbnails.
            let overlay = NightInfoOverlayView(frame: bounds, smallPreview: isSmallPreview && !isScreenSaverPresentation)
            overlay.autoresizingMask = [.width, .height]
            informationOverlay = overlay
            addSubview(overlay)
            renderer.informationPresentation = { [weak self] elapsed, context in
                let update = { [weak self] in
                    guard let self, self.wantsAnimation else { return }
                    self.informationOverlay?.setPresentation(elapsed: elapsed, displayCareContext: context)
                }
                if Thread.isMainThread { update() }
                else { DispatchQueue.main.async(execute: update) }
            }
            updateInformation(forceRead: true)
            updateDrawableSize()
        } catch {
            graphicsError = error.localizedDescription
            let label = NSTextField(wrappingLabelWithString: "Starry Night\n\n\(error.localizedDescription)")
            label.textColor = .white
            label.alignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: centerXAnchor),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
                label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.8)
            ])
            NSLog("Starry Night: %@", error.localizedDescription)
        }
    }

    override func layout() {
        super.layout()
        updateDrawableSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        screenObservers.forEach { NotificationCenter.default.removeObserver($0) }
        screenObservers = []
        if let window {
            for name in [NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification] {
                screenObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.updateDisplay()
                })
            }
            screenObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.updateDisplay()
            })
        }
        updateDisplay()
        updateDrawableSize()
        updateInformationTimer()
        metalView?.isPaused = !wantsAnimation || window == nil
        renderer?.setAnimating(wantsAnimation && window != nil)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        guard let metalView else { return }
        updateFramePacing()
        let scale = window?.backingScaleFactor ?? initialScreen?.backingScaleFactor ?? 1
        let backing = window == nil ? NightDisplayTopology.drawableSize(points: bounds.size, scale: scale) : convertToBacking(bounds).size
        let size = NightDisplayTopology.drawableSize(points: backing, scale: 1)
        if metalView.drawableSize != size { metalView.drawableSize = size }
        metalView.layer?.contentsScale = scale
    }

    private func updateDisplay() {
        guard let metalView, let renderer else { return }
        do {
            let graphics = try NightGraphics.shared(for: window?.screen ?? initialScreen)
            if metalView.device?.registryID != graphics.device.registryID {
                metalView.isPaused = true
                metalView.releaseDrawables()
                metalView.device = graphics.device
                renderer.graphics = graphics
                metalView.isPaused = !wantsAnimation || window == nil
            }
        } catch { NSLog("Starry Night display change: %@", error.localizedDescription) }
        updateDrawableSize()
    }

    /// One epoch aligns automatic scene choreography across all display instances.
    func synchronizePresentation(at epoch: TimeInterval) {
        renderer?.synchronizePresentation(at: epoch)
    }

    /// Local verification metadata; no weather, location or calendar content.
    @objc var displayDiagnostics: NSDictionary {
        ["displayID": window?.screen.flatMap { NightDisplayTopology.displayID(for: $0) } ?? 0,
         "drawableWidth": metalView?.drawableSize.width ?? 0,
         "drawableHeight": metalView?.drawableSize.height ?? 0,
         "deviceRegistryID": metalView?.device?.registryID ?? 0,
         "sessionEpoch": renderer?.presentationEpoch ?? 0,
         "animationTime": renderer?.animationTime ?? 0,
         "displayCareTime": renderer?.careTime ?? 0,
         "scene": preferences.scene,
         "paused": metalView?.isPaused ?? true]
    }

    /// Modern legacy hosts can report isPreview=true for the actual saver.
    /// Only genuinely small host surfaces receive the thumbnail frame-rate cap.
    static func targetFrameRate(preferred: Int, preview: Bool, screenSaver: Bool,
                                size: CGSize, fullScreen: Bool = false) -> Int {
        let thumbnail = !fullScreen && (screenSaver
            ? size.width < 640 || size.height < 400
            : preview)
        return thumbnail ? min(30, preferred) : preferred
    }

    private func updateFramePacing() {
        guard let metalView else { return }
        let requested = Self.targetFrameRate(preferred: preferences.preferredFPS,
            preview: isSmallPreview, screenSaver: isScreenSaverPresentation,
            size: bounds.size, fullScreen: fullScreenPreview)
        if metalView.preferredFramesPerSecond != requested { metalView.preferredFramesPerSecond = requested }
    }

    func startAnimating() {
        wantsAnimation = true
        renderer?.setAnimating(true)
        metalView?.isPaused = false
        updateInformationTimer()
    }

    func stopAnimating() {
        wantsAnimation = false
        renderer?.setAnimating(false)
        metalView?.isPaused = true
        metalView?.releaseDrawables()
        informationTimer?.invalidate()
        informationTimer = nil
    }

    func jumpToWarp() {
        renderer?.jumpToWarp()
        metalView?.draw()
    }

    func advanceCityTime() {
        renderer?.advanceCityTime()
        metalView?.draw()
    }

    deinit {
        informationTimer?.invalidate()
        screenObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func updateInformationTimer() {
        guard wantsAnimation, window != nil,
              preferences.showClock || preferences.showWeather || preferences.showCalendar else {
            informationTimer?.invalidate()
            informationTimer = nil
            return
        }
        guard informationTimer == nil else { return }
        updateInformation(forceRead: true)
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.updateInformation(forceRead: false)
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        informationTimer = timer
    }

    private func updateInformation(forceRead: Bool) {
        let now = Date()
        if forceRead || now.timeIntervalSince(lastInformationRead) >= 15 {
            informationSnapshot = NightInfoStore(cacheURL: NightSharedStorage.infoSnapshotURL).load()
            lastInformationRead = now
            refreshCompanionIfNeeded(at: now)
        }
        informationOverlay?.setContent(snapshot: informationSnapshot, preferences: preferences, date: now)
        renderer?.publishInformationPresentation()
    }

    private func refreshCompanionIfNeeded(at now: Date) {
        // The plug-in never requests personal-data permissions. Only the
        // companion can refresh data for which access was already granted.
        // One shared latch also covers multi-display saver instances.
        guard isScreenSaverPresentation, wantsAnimation, window != nil,
              bounds.width >= 640, bounds.height >= 400,
              preferences.showWeather || preferences.showCalendar,
              now.timeIntervalSince(Self.lastCompanionRefresh) >= 15 * 60,
              informationSnapshot?.needsRefresh(at: now) ?? true else { return }
        let installed = NightSharedStorage.userHomeURL.appendingPathComponent("Applications/Starry Night.app", isDirectory: true)
        let application = FileManager.default.fileExists(atPath: installed.path) ? installed :
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.benoni.starrynight.preview")
        guard let application else { return }
        Self.lastCompanionRefresh = now
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.arguments = ["--refresh-info"]
        NSWorkspace.shared.openApplication(at: application, configuration: configuration) { _, error in
            if let error { NSLog("Starry Night information refresh: %@", error.localizedDescription) }
        }
    }
}

private final class NightViewRenderer: NSObject, MTKViewDelegate {
    var graphics: NightGraphics
    var preferences: NightPreferences
    private var startedAt = CACurrentMediaTime()
    private var synchronizedEpoch: TimeInterval?
    private var cityTimeShift: Float = 0
    private var starshipTimeShift: Float = 0
    private var displayCareClock = NightDisplayCareClock()
    private var displayCareContext: Bool
    private var isAnimating = true
    var informationPresentation: ((Float, Bool) -> Void)?
    // Bounded GPU work prevents a slow display or a second monitor building a queue.
    private let framesInFlight = DispatchSemaphore(value: 2)

    init(graphics: NightGraphics, preferences: NightPreferences, displayCareContext: Bool) {
        self.graphics = graphics
        self.preferences = preferences
        self.displayCareContext = displayCareContext
        super.init()
        displayCareClock.resume(at: CACurrentMediaTime())
    }

    func setDisplayCareContext(_ active: Bool) {
        guard displayCareContext != active else { return }
        displayCareContext = active
        resetDisplayCareClock()
    }

    func resetDisplayCareClock() {
        displayCareClock.reset(at: CACurrentMediaTime(), running: isAnimating)
        publishInformationPresentation()
    }

    func synchronizePresentation(at epoch: TimeInterval) {
        guard epoch.isFinite, epoch <= CACurrentMediaTime(), synchronizedEpoch != epoch else { return }
        synchronizedEpoch = epoch
        startedAt = epoch
        cityTimeShift = 0
        starshipTimeShift = 0
        displayCareClock.reset(at: epoch, running: true)
        if !isAnimating { displayCareClock.pause(at: CACurrentMediaTime()) }
        publishInformationPresentation()
    }

    func publishInformationPresentation() {
        informationPresentation?(displayCareClock.elapsed(at: CACurrentMediaTime()), displayCareContext)
    }

    func setAnimating(_ active: Bool) {
        guard active != isAnimating else { return }
        isAnimating = active
        if active { displayCareClock.resume(at: CACurrentMediaTime()) }
        else { displayCareClock.pause(at: CACurrentMediaTime()) }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private var elapsed: Float { Float(CACurrentMediaTime() - startedAt) + 12 }
    var presentationEpoch: TimeInterval { synchronizedEpoch ?? startedAt }
    var animationTime: Float { elapsed }
    var careTime: Float { displayCareClock.elapsed(at: CACurrentMediaTime()) }

    func restartStarshipCruise() {
        let speed = max(0.1, min(3, preferences.speed))
        // Selecting the ship should reveal the vessel, even if another scene
        // has been running while the automatic sequence was at warp.
        starshipTimeShift = 12 / speed - elapsed
    }

    func jumpToWarp() {
        resetDisplayCareClock()
        let speed = max(0.1, min(3, preferences.speed))
        let now = (elapsed + starshipTimeShift) * speed
        let chargeStart = floor(now / 90) * 90 + 60
        starshipTimeShift += (chargeStart - now) / speed
    }

    func advanceCityTime() {
        resetDisplayCareClock()
        let speed = max(0.1, min(3, preferences.speed))
        // Six simulated hours, independent of the selected Motion speed.
        cityTimeShift += 120 / speed
    }

    func draw(in view: MTKView) {
        guard framesInFlight.wait(timeout: .now()) == .success else { return }
        guard let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let buffer = graphics.queue.makeCommandBuffer() else {
            framesInFlight.signal()
            return
        }
        let careTime = displayCareClock.elapsed(at: CACurrentMediaTime())
        informationPresentation?(careTime, displayCareContext)
        let scene = NightDisplayCare.scene(selected: preferences.scene, elapsed: careTime,
                                          enabled: preferences.displayCare && displayCareContext,
                                          rotate: preferences.rotateScenes)
        let shift = scene == NightScene.starship.rawValue ? starshipTimeShift
                  : scene == NightScene.modernCity.rawValue ? cityTimeShift : 0
        var uniforms = NightUniforms(size: view.drawableSize,
                                     time: elapsed + shift,
                                     preferences: preferences)
        NightDisplayCare.apply(to: &uniforms, preferences: preferences,
                               presentation: displayCareContext, elapsed: careTime)
        graphics.encode(into: buffer, pass: pass, uniforms: uniforms)
        let semaphore = framesInFlight
        buffer.addCompletedHandler { _ in semaphore.signal() }
        buffer.present(drawable)
        buffer.commit()
    }
}
