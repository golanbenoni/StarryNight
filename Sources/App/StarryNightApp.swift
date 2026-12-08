import AppKit
import QuartzCore

@main
enum StarryNightMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = StarryNightAppDelegate()
        app.delegate = delegate
        let background = CommandLine.arguments.contains("--refresh-info") || CommandLine.arguments.contains("--apply-preferences")
        app.setActivationPolicy(background ? .accessory : .regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

private final class NightWindow: NSWindow {
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, styleMask.contains(.fullScreen) { toggleFullScreen(nil); return }
        super.keyDown(with: event)
    }
}

private final class NightDisplayWindow: NSWindow {
    var onEscape: (() -> Void)?
    var displayID: CGDirectDisplayID?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?(); return }
        super.keyDown(with: event)
    }
}

final class StarryNightAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private var window: NSWindow!
    private var metalView: NightMetalView!
    private var settings: SettingsViewController!
    private var sidebar: NSVisualEffectView!
    private var sidebarWidth: NSLayoutConstraint!
    private var previewLeading: NSLayoutConstraint!
    private var overlays: [NSView] = []
    private var sceneTitle: NSTextField!
    private var sceneSubtitle: NSTextField!
    private var sceneActionButton: NSButton!
    private var sceneInfoOverlay: NSView?
    private var isTransitioningFullScreen = false
    private var isFullScreenPreview = false
    private var infoService: NightInfoService!
    private var refreshOnly = false
    private var applyOnly = false
    private var didFinishLaunching = false
    private var pendingConnection: String?
    private var displayWindows: [NightDisplayWindow] = []
    private var displayViews: [NightMetalView] = []
    private var allDisplaysEpoch: TimeInterval?
    private var previousPresentationOptions: NSApplication.PresentationOptions = []
    private var screenObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        didFinishLaunching = true
        applyOnly = CommandLine.arguments.contains("--apply-preferences") && pendingConnection == nil
        if applyOnly {
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                if self?.applyOnly == true { NSApplication.shared.terminate(nil) }
            }
            return
        }
        refreshOnly = CommandLine.arguments.contains("--refresh-info") && pendingConnection == nil
        infoService = NightInfoService(store: NightInfoStore(cacheURL: NightSharedStorage.infoSnapshotURL))
        if refreshOnly {
            NSApplication.shared.setActivationPolicy(.accessory)
            let finish: () -> Void = { [weak self] in
                if self?.refreshOnly == true { NSApplication.shared.terminate(nil) }
            }
            infoService.refreshAuthorized(completion: finish)
            DispatchQueue.main.asyncAfter(deadline: .now() + 35, execute: finish)
            return
        }
        showMainWindow()
    }

    private func showMainWindow() {
        guard window == nil else { return }
        refreshOnly = false
        applyOnly = false
        NSApplication.shared.setActivationPolicy(.regular)
        if infoService == nil { infoService = NightInfoService(store: NightInfoStore(cacheURL: NightSharedStorage.infoSnapshotURL)) }
        infoService.allowsPermissionRequests = true
        // Publish the migrated settings for the sandboxed macOS screen saver host.
        NightPreferences.load().save()
        makeMenu()
        let frame = NSRect(x: 0, y: 0, width: 1280, height: 820)
        window = NightWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Starry Night"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(calibratedWhite: 0.055, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 940, height: 800)
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        makeContent()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in self?.rebuildDisplayWindows() }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        metalView.startAnimating()
        infoService.onUpdate = { [weak self] _ in self?.updateInformationStatus() }
        infoService.start()
        updateInformationStatus()
        drainPendingConnection()
        DispatchQueue.main.async { [weak self] in self?.updatePreviewAnimation() }
        if CommandLine.arguments.contains("--all-displays") { toggleAllDisplays() }
        else if CommandLine.arguments.contains("--fullscreen") { window.toggleFullScreen(nil) }
        if CommandLine.arguments.contains("--smoke-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                if let error = self.metalView.graphicsError {
                    fputs("Starry Night smoke test failed: \(error)\n", stderr)
                    exit(1)
                }
                guard self.metalView.bounds.width > 0, self.metalView.bounds.height > 0, self.window.isVisible else {
                    fputs("Starry Night smoke test failed: preview is not visible\n", stderr)
                    exit(1)
                }
                print("Starry Night app opened successfully; Metal initialized; preview \(Int(self.metalView.bounds.width))×\(Int(self.metalView.bounds.height)) points")
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private func makeContent() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        window.contentView = root
        sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .withinWindow
        sidebar.state = .active
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebar)
        sidebarWidth = sidebar.widthAnchor.constraint(equalToConstant: 300)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor), sidebarWidth
        ])
        metalView = NightMetalView(frame: .zero, preview: false)
        metalView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(metalView)
        previewLeading = metalView.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor)
        NSLayoutConstraint.activate([
            previewLeading,
            metalView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            metalView.topAnchor.constraint(equalTo: root.topAnchor),
            metalView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        let title = NSTextField(labelWithString: "Starry Night")
        title.font = .systemFont(ofSize: 24, weight: .medium)
        title.textColor = NSColor(calibratedWhite: 0.96, alpha: 1)
        let tagline = NSTextField(labelWithString: "A LITTLE CLOSER TO THE STARS")
        tagline.font = .systemFont(ofSize: 8.5, weight: .medium)
        tagline.textColor = .secondaryLabelColor
        let heading = NSStackView(views: [title, tagline])
        heading.orientation = .vertical
        heading.alignment = .leading
        heading.spacing = 6
        heading.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(heading)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 23),
            heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 55)
        ])
        settings = SettingsViewController(preferences: NightPreferences.load()) { [weak self] preferences in
            self?.metalView.preferences = preferences
            self?.displayViews.forEach { $0.preferences = preferences }
            self?.updateSceneLabels(preferences)
        }
        settings.onRequestLocation = { [weak self] in self?.requestConnection("/location") }
        settings.onRequestCalendar = { [weak self] in self?.requestConnection("/calendar") }
        let settingsScroll = settings.makeScrollView()
        sidebar.addSubview(settingsScroll)
        NSLayoutConstraint.activate([
            settingsScroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 22),
            settingsScroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -22),
            settingsScroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 28)
        ])
        let install = NSButton(title: "Install Screen Saver", target: self, action: #selector(installScreenSaver))
        install.bezelStyle = .rounded
        install.controlSize = .large
        install.font = .systemFont(ofSize: 12, weight: .medium)
        install.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(install)
        let settingsButton = NSButton(title: "Open Screen Saver Settings ↗", target: self, action: #selector(openScreenSaverSettings))
        settingsButton.bezelStyle = .inline
        settingsButton.font = .systemFont(ofSize: 10.5)
        settingsButton.contentTintColor = .secondaryLabelColor
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(settingsButton)
        NSLayoutConstraint.activate([
            install.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 22),
            install.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -22),
            settingsScroll.bottomAnchor.constraint(equalTo: install.topAnchor, constant: -19),
            settingsButton.centerXAnchor.constraint(equalTo: sidebar.centerXAnchor),
            settingsButton.topAnchor.constraint(equalTo: install.bottomAnchor, constant: 10),
            settingsButton.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -22)
        ])
        let fullScreen = NSButton(image: NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Enter Full Screen")!, target: self, action: #selector(toggleFullScreen))
        fullScreen.bezelStyle = .recessed
        fullScreen.isBordered = false
        fullScreen.contentTintColor = NSColor.white.withAlphaComponent(0.85)
        fullScreen.toolTip = "Full Screen (⌘F). Press Esc to return."
        fullScreen.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(fullScreen)
        NSLayoutConstraint.activate([
            fullScreen.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            fullScreen.topAnchor.constraint(equalTo: root.topAnchor, constant: 44),
            fullScreen.widthAnchor.constraint(equalToConstant: 32),
            fullScreen.heightAnchor.constraint(equalToConstant: 32)
        ])
        overlays.append(fullScreen)
        sceneActionButton = NSButton(title: "Jump to Warp", target: self, action: #selector(previewSceneAction))
        sceneActionButton.bezelStyle = .rounded
        sceneActionButton.controlSize = .large
        sceneActionButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sceneActionButton)
        NSLayoutConstraint.activate([
            sceneActionButton.trailingAnchor.constraint(equalTo: fullScreen.leadingAnchor, constant: -14),
            sceneActionButton.centerYAnchor.constraint(equalTo: fullScreen.centerYAnchor)
        ])
        overlays.append(sceneActionButton)
        let sceneInfo = NSStackView()
        sceneInfo.orientation = .vertical
        sceneInfo.alignment = .leading
        sceneInfo.spacing = 7
        sceneInfo.translatesAutoresizingMaskIntoConstraints = false
        let live = NSTextField(labelWithString: "●  LIVE SCENE")
        live.font = .systemFont(ofSize: 9, weight: .medium)
        live.textColor = NSColor(calibratedRed: 0.75, green: 0.87, blue: 0.91, alpha: 0.8)
        sceneTitle = NSTextField(labelWithString: "")
        sceneTitle.font = .systemFont(ofSize: 29, weight: .light)
        sceneTitle.textColor = NSColor.white.withAlphaComponent(0.94)
        sceneSubtitle = NSTextField(labelWithString: "")
        sceneSubtitle.font = .systemFont(ofSize: 12)
        sceneSubtitle.textColor = NSColor.white.withAlphaComponent(0.58)
        sceneInfo.addArrangedSubview(live)
        sceneInfo.addArrangedSubview(sceneTitle)
        sceneInfo.addArrangedSubview(sceneSubtitle)
        root.addSubview(sceneInfo)
        NSLayoutConstraint.activate([
            sceneInfo.leadingAnchor.constraint(equalTo: metalView.leadingAnchor, constant: 36),
            sceneInfo.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -36)
        ])
        overlays.append(sceneInfo)
        sceneInfoOverlay = sceneInfo
        updateSceneLabels(NightPreferences.load())
    }

    private func updateSceneLabels(_ preferences: NightPreferences) {
        let scene = NightScene(rawValue: preferences.scene) ?? .alpine
        sceneTitle?.stringValue = scene.title
        sceneSubtitle?.stringValue = scene.subtitle
        sceneActionButton?.title = scene == .modernCity ? "Advance Time" : "Jump to Warp"
        sceneActionButton?.toolTip = scene == .modernCity ? "Advance the city by six hours (⌘T)" : "Start the next warp jump (⌘G)"
        sceneActionButton?.isHidden = isFullScreenPreview || isTransitioningFullScreen || (scene != .modernCity && scene != .starship)
        // Live information can move into either lower corner. The selected scene
        // already has a labeled sidebar card, so keep its decorative caption out
        // of that same space whenever the information overlay is enabled.
        sceneInfoOverlay?.isHidden = isFullScreenPreview || isTransitioningFullScreen ||
            preferences.showClock || preferences.showWeather || preferences.showCalendar
    }
    private func makeMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu(title: "Starry Night")
        appMenu.addItem(withTitle: "About Starry Night", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Install Screen Saver", action: #selector(installScreenSaver), keyEquivalent: "i")
        appMenu.addItem(withTitle: "Open Screen Saver Settings", action: #selector(openScreenSaverSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Starry Night", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Starry Night", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let viewItem = NSMenuItem()
        main.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Toggle Full Screen", action: #selector(toggleFullScreen), keyEquivalent: "f")
        let allDisplays = viewMenu.addItem(withTitle: "Full Screen on All Displays", action: #selector(toggleAllDisplays), keyEquivalent: "f")
        allDisplays.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Jump to Warp", action: #selector(jumpToWarp), keyEquivalent: "g")
        viewMenu.addItem(withTitle: "Advance City Time", action: #selector(advanceCityTime), keyEquivalent: "t")
        viewItem.submenu = viewMenu
        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        NSApplication.shared.mainMenu = main
        NSApplication.shared.windowsMenu = windowMenu
    }
    @objc private func toggleFullScreen() {
        if allDisplaysEpoch != nil { endAllDisplays(); return }
        window.toggleFullScreen(nil)
    }

    @objc private func toggleAllDisplays() {
        if allDisplaysEpoch != nil { endAllDisplays(); return }
        if isFullScreenPreview || isTransitioningFullScreen {
            // Native full-screen is its own Space. Finish that transition before
            // creating a regular presentation surface on every desktop display.
            pendingAllDisplays = true
            window.toggleFullScreen(nil)
            return
        }
        allDisplaysEpoch = CACurrentMediaTime()
        previousPresentationOptions = NSApplication.shared.presentationOptions
        NSApplication.shared.presentationOptions = [.autoHideDock, .autoHideMenuBar]
        metalView.stopAnimating()
        window.orderOut(nil)
        rebuildDisplayWindows()
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    private var pendingAllDisplays = false

    private func rebuildDisplayWindows() {
        guard let epoch = allDisplaysEpoch else { return }
        let preferences = metalView.preferences
        let oldWindows = displayWindows
        let oldViews = displayViews
        displayWindows = []
        displayViews = []
        for screen in NightDisplayTopology.independentScreens {
            let displayID = NightDisplayTopology.displayID(for: screen)
            if let index = oldWindows.firstIndex(where: { $0.displayID == displayID }), index < oldViews.count {
                let existing = oldWindows[index]
                existing.setFrame(screen.frame, display: true)
                displayWindows.append(existing)
                displayViews.append(oldViews[index])
                continue
            }
            let surface = NightDisplayWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
            surface.displayID = displayID
            surface.title = "Starry Night — \(screen.localizedName)"
            surface.isReleasedWhenClosed = false
            surface.backgroundColor = .black
            surface.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            surface.hidesOnDeactivate = true
            surface.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            surface.onEscape = { [weak self] in self?.endAllDisplays() }
            let view = NightMetalView(frame: NSRect(origin: .zero, size: screen.frame.size), screen: screen)
            view.preferences = preferences
            view.fullScreenPreview = true
            surface.contentView = view
            surface.setFrame(screen.frame, display: false)
            view.synchronizePresentation(at: epoch)
            displayWindows.append(surface)
            displayViews.append(view)
            surface.orderFrontRegardless()
            view.startAnimating()
        }
        for (index, old) in oldWindows.enumerated() where !displayWindows.contains(where: { $0 === old }) {
            oldViews[index].stopAnimating()
            old.orderOut(nil)
            old.close()
        }
        // Escape and the standard View menu work on any display.
        displayWindows.first?.makeKey()
        if displayWindows.isEmpty { endAllDisplays() }
    }

    private func endAllDisplays(restoreFocus: Bool = true) {
        guard allDisplaysEpoch != nil else { return }
        allDisplaysEpoch = nil
        displayViews.forEach { $0.stopAnimating() }
        displayWindows.forEach { $0.orderOut(nil); $0.close() }
        displayViews = []
        displayWindows = []
        NSApplication.shared.presentationOptions = previousPresentationOptions
        if restoreFocus { window.makeKeyAndOrderFront(nil) }
        else { window.orderBack(nil) }
        updatePreviewAnimation()
    }
    @objc private func previewSceneAction() {
        if metalView.preferences.scene == NightScene.modernCity.rawValue { advanceCityTime() }
        else if metalView.preferences.scene == NightScene.starship.rawValue { jumpToWarp() }
    }
    @objc private func jumpToWarp() {
        metalView.jumpToWarp()
        displayViews.forEach { $0.jumpToWarp() }
    }
    @objc private func advanceCityTime() {
        metalView.advanceCityTime()
        displayViews.forEach { $0.advanceCityTime() }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(jumpToWarp) { return metalView?.preferences.scene == NightScene.starship.rawValue }
        if menuItem.action == #selector(advanceCityTime) { return metalView?.preferences.scene == NightScene.modernCity.rawValue }
        if menuItem.action == #selector(toggleAllDisplays) {
            menuItem.state = allDisplaysEpoch == nil ? .off : .on
            return !isTransitioningFullScreen
        }
        return true
    }
    @objc private func showAbout() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: "Starry Night",
            .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.12.0",
            .credits: NSAttributedString(string: "Animated scenery, rendered at your display’s full resolution.\n\nAlpine Lake · Desert Dunes · Moonlit Coast\nLegacy Starry Night · Starlight City · Starship TNG\nThe Prancing Pony · Narnia: Lantern Waste\nBack to the Future", attributes: [.font: NSFont.systemFont(ofSize: 11)])
        ])
    }
    @objc private func openScreenSaverSettings() {
        let candidates = ["x-apple.systempreferences:com.apple.Wallpaper-Settings.extension", "x-apple.systempreferences:com.apple.preference.desktopscreeneffect?ScreenSaverPref"]
        for candidate in candidates { if let url = URL(string: candidate), NSWorkspace.shared.open(url) { return } }
    }
    @objc private func installScreenSaver() {
        let manager = FileManager.default
        guard let resource = Bundle.main.resourceURL else { return }
        let embedded = resource.appendingPathComponent("Starry Night.saver")
        let sibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Starry Night.saver")
        let source = manager.fileExists(atPath: embedded.path) ? embedded : sibling
        do {
            guard manager.fileExists(atPath: source.path) else { throw NSError(domain: "StarryNight", code: 1, userInfo: [NSLocalizedDescriptionKey: "The screen saver bundle is missing. Rebuild the app or install the Starry Night.saver file directly."]) }
            let library = manager.homeDirectoryForCurrentUser.appendingPathComponent("Library")
            let destinationFolder = library.appendingPathComponent("Screen Savers")
            try manager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
            let destination = destinationFolder.appendingPathComponent("Starry Night.saver")
            let staging = destinationFolder.appendingPathComponent(".StarryNight-\(UUID().uuidString).saver")
            try manager.copyItem(at: source, to: staging)
            defer { try? manager.removeItem(at: staging) }
            var backup: URL?
            if manager.fileExists(atPath: destination.path) {
                let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                let backupFolder = library.appendingPathComponent("Application Support/Starry Night/Backups/\(date)-\(UUID().uuidString.prefix(6))")
                try manager.createDirectory(at: backupFolder, withIntermediateDirectories: true)
                let backupURL = backupFolder.appendingPathComponent("Starry Night.saver")
                try manager.moveItem(at: destination, to: backupURL)
                backup = backupURL
            }
            do { try manager.moveItem(at: staging, to: destination) }
            catch {
                if let backup { try? manager.moveItem(at: backup, to: destination) }
                throw error
            }
            let alert = NSAlert()
            alert.messageText = "Starry Night is installed"
            alert.informativeText = "Choose Starry Night in Screen Saver settings to make it your screen saver. Your scene and animation settings are shared with this app."
            alert.addButton(withTitle: "Open Screen Saver Settings")
            alert.addButton(withTitle: "Done")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.openScreenSaverSettings() }
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.beginSheetModal(for: window)
        }
    }
    /// Apply the complete target state at both ends of the native transition.
    /// Reapplying on completion keeps Escape from leaving transition chrome behind.
    private func applyFullscreenChrome(_ fullscreen: Bool) {
        isFullScreenPreview = fullscreen
        metalView.fullScreenPreview = fullscreen
        sidebar.isHidden = fullscreen
        previewLeading.constant = fullscreen ? -sidebarWidth.constant : 0
        overlays.forEach { $0.isHidden = fullscreen }
        updateSceneLabels(metalView.preferences)
        window.contentView?.needsLayout = true
        window.contentView?.layoutSubtreeIfNeeded()
    }
    func windowWillEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
        applyFullscreenChrome(true)
        NSCursor.setHiddenUntilMouseMoves(true)
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
        applyFullscreenChrome(false)
    }
    // The preview should use no animation power when its window cannot be seen.
    // ScreenSaverView retains its own host-controlled start/stop behavior.
    private func updatePreviewAnimation() {
        guard let window, let metalView else { return }
        let canBeSeen = allDisplaysEpoch == nil && window.isVisible && !window.isMiniaturized && !NSApplication.shared.isHidden
        if canBeSeen && (isTransitioningFullScreen || window.occlusionState.contains(.visible)) {
            metalView.startAnimating()
        } else {
            metalView.stopAnimating()
        }
    }
    func windowDidChangeOcclusionState(_ notification: Notification) { updatePreviewAnimation() }
    func windowDidMiniaturize(_ notification: Notification) { updatePreviewAnimation() }
    func windowDidDeminiaturize(_ notification: Notification) {
        updatePreviewAnimation()
        DispatchQueue.main.async { [weak self] in self?.updatePreviewAnimation() }
    }
    func applicationDidHide(_ notification: Notification) {
        metalView?.stopAnimating()
        displayViews.forEach { $0.stopAnimating() }
    }
    func applicationDidResignActive(_ notification: Notification) {
        // A presentation above the menu bar must never cover the app selected
        // with Command-Tab. Restore the editor behind that app without focus.
        if allDisplaysEpoch != nil { endAllDisplays(restoreFocus: false) }
    }
    func applicationDidUnhide(_ notification: Notification) {
        updatePreviewAnimation()
        DispatchQueue.main.async { [weak self] in self?.updatePreviewAnimation() }
        displayViews.forEach { $0.startAnimating() }
    }
    func windowDidEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        applyFullscreenChrome(true)
        updatePreviewAnimation()
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        applyFullscreenChrome(false)
        updatePreviewAnimation()
        if pendingAllDisplays { pendingAllDisplays = false; toggleAllDisplays() }
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        isTransitioningFullScreen = false
        applyFullscreenChrome(false)
        updatePreviewAnimation()
    }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        pendingAllDisplays = false
        isTransitioningFullScreen = false
        applyFullscreenChrome(true)
        updatePreviewAnimation()
    }
    private func updateInformationStatus() {
        // The service supplies short, truthful permission and refresh states.
        guard let service = infoService else { return }
        settings?.setInformationStatus(service.settingsStatusText)
    }
    private func drainPendingConnection() {
        guard didFinishLaunching, window != nil,
              let action = pendingConnection else { return }
        pendingConnection = nil
        if action == "/location" { infoService.requestLocationAccess() }
        if action == "/calendar" { infoService.requestCalendarAccess() }
    }
    private func requestConnection(_ action: String) {
        pendingConnection = action
        guard didFinishLaunching else { return }
        showMainWindow()
        NSApplication.shared.unhide(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        drainPendingConnection()
    }
    func applicationDidBecomeActive(_ notification: Notification) { drainPendingConnection() }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "starrynight" {
            if let preferences = NightPreferences.fromBridgeURL(url) {
                preferences.save()
                metalView?.preferences = preferences
                displayViews.forEach { $0.preferences = preferences }
                settings?.applyPreferences(preferences)
                if sceneTitle != nil { updateSceneLabels(preferences) }
                if applyOnly || (!didFinishLaunching && CommandLine.arguments.contains("--apply-preferences")) {
                    DispatchQueue.main.async { [weak self] in
                        if self?.window == nil, self?.pendingConnection == nil { application.terminate(nil) }
                    }
                }
            } else if url.host == "connect", ["/location", "/calendar"].contains(url.path) {
                requestConnection(url.path)
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !refreshOnly && !applyOnly }
    func applicationWillTerminate(_ notification: Notification) {
        metalView?.stopAnimating()
        displayViews.forEach { $0.stopAnimating() }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        infoService?.stop()
    }
}
