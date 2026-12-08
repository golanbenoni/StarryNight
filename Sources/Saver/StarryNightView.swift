import AppKit
import ScreenSaver

@objc(StarryNightView)
public final class StarryNightView: ScreenSaverView {
    private var canvas: NightMetalView?
    private var settingsSheet: NSWindow?
    private let presentationSession = NightSaverPresentationSession()

    public override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setup(preview: isPreview)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup(preview: true)
    }

    private func setup(preview: Bool) {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        // Metal owns the display timer; the host timer only refreshes preferences.
        animationTimeInterval = 2
        let canvas = NightMetalView(frame: bounds, preview: preview, screenSaver: true)
        canvas.autoresizingMask = [.width, .height]
        addSubview(canvas)
        self.canvas = canvas
        NSLog("Starry Night: saver initialized with scene %ld", canvas.preferences.scene)
    }

    public override var isOpaque: Bool { true }

    public override func startAnimation() {
        super.startAnimation()
        canvas?.preferences = .load()
        // macOS creates one independent view (and sometimes process) per display.
        // Thumbnails must not start or prolong the actual saver session.
        if bounds.width >= 640 && bounds.height >= 400 {
            canvas?.synchronizePresentation(at: presentationSession.start())
        }
        canvas?.startAnimating()
    }

    public override func stopAnimation() {
        super.stopAnimation()
        canvas?.stopAnimating()
        presentationSession.stop()
    }

    public override func animateOneFrame() {
        canvas?.preferences = .load()
        presentationSession.heartbeat()
    }

    public override var hasConfigureSheet: Bool { true }

    public override var configureSheet: NSWindow? {
        if let settingsSheet { return settingsSheet }
        NSLog("Starry Night: creating native options sheet")
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 350, height: 690),
                            styleMask: [.titled], backing: .buffered, defer: false)
        sheet.title = "Starry Night Options"
        sheet.appearance = NSAppearance(named: .darkAqua)
        sheet.isReleasedWhenClosed = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 690))
        sheet.contentView = host
        let settings = SettingsViewController(preferences: .load()) { [weak self] preferences in
            preferences.save()
            self?.canvas?.preferences = preferences
        }
        let settingsView = settings.makeScrollView()
        host.addSubview(settingsView)
        // Retain the view controller through the content controller hierarchy.
        let content = NSViewController()
        content.view = host
        content.addChild(settings)
        sheet.contentViewController = content
        let done = NSButton(title: "Done", target: self, action: #selector(closeSettings))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        done.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(done)
        NSLayoutConstraint.activate([
            settingsView.topAnchor.constraint(equalTo: host.topAnchor, constant: 20),
            settingsView.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 22),
            settingsView.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -22),
            settingsView.bottomAnchor.constraint(equalTo: done.topAnchor, constant: -12),
            done.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -20),
            done.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -16)
        ])
        settingsSheet = sheet
        return sheet
    }

    @objc private func closeSettings() {
        guard let sheet = settingsSheet else { return }
        sheet.sheetParent?.endSheet(sheet)
        if NSApp.modalWindow === sheet { NSApp.stopModal() }
        sheet.orderOut(nil)
        // Recreate controls from the shared preferences when options reopen.
        settingsSheet = nil
        // Options run in Apple's sandbox. Publish once on Done, rather than
        // launching the companion for every slider movement. It owns the canonical
        // snapshot and can save these settings without requesting host-container access.
        if NightSharedStorage.usesSandboxStorage,
           let url = (canvas?.preferences ?? .load()).bridgeURL {
            let installed = NightSharedStorage.userHomeURL.appendingPathComponent("Applications/Starry Night.app")
            let application = FileManager.default.fileExists(atPath: installed.path)
                ? installed : NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.benoni.starrynight.preview")
            if let application {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                configuration.arguments = ["--apply-preferences"]
                NSWorkspace.shared.open([url], withApplicationAt: application, configuration: configuration) { _, error in
                    if let error { NSLog("Starry Night: could not share options with companion: %@", error.localizedDescription) }
                }
            }
        }
    }
}
