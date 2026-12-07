import AppKit

private final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class SceneCard: NSButton {
    let scene: NightScene
    init(scene: NightScene) {
        self.scene = scene
        super.init(frame: .zero)
        setButtonType(.pushOnPushOff)
        isBordered = false
        title = scene.title
        toolTip = scene.subtitle
        setAccessibilityLabel("\(scene.title). \(scene.subtitle)")
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 62).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 11, yRadius: 11)
        (selected ? NSColor(calibratedRed: 0.23, green: 0.43, blue: 0.62, alpha: 0.23) : NSColor.white.withAlphaComponent(0.035)).setFill()
        path.fill()
        (selected ? NSColor(calibratedRed: 0.44, green: 0.69, blue: 0.9, alpha: 0.65) : NSColor.white.withAlphaComponent(0.06)).setStroke()
        path.lineWidth = 1
        path.stroke()
        let symbolColor = selected ? NSColor(calibratedRed: 0.65, green: 0.84, blue: 0.98, alpha: 1) : NSColor.secondaryLabelColor
        let config = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular).applying(.init(paletteColors: [symbolColor]))
        if let url = Bundle(for: SettingsViewController.self).url(forResource: "Scene-\(scene.rawValue)", withExtension: "png"), let image = NSImage(contentsOf: url) {
            NSGraphicsContext.saveGraphicsState()
            let frame = NSRect(x: 9, y: 9, width: 64, height: 44)
            NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).addClip()
            image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            NSGraphicsContext.restoreGraphicsState()
        } else {
            NSImage(systemSymbolName: scene.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)?.draw(in: NSRect(x: 26, y: 20, width: 24, height: 23))
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (scene.title as NSString).draw(in: NSRect(x: 83, y: 14, width: bounds.width - 91, height: 19), withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
        (scene.subtitle as NSString).draw(in: NSRect(x: 83, y: 34, width: bounds.width - 91, height: 16), withAttributes: [.font: NSFont.systemFont(ofSize: 9.5), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
    }
}

final class SettingsViewController: NSViewController {
    private var preferences: NightPreferences
    private let onChange: (NightPreferences) -> Void
    private var sceneButtons: [SceneCard] = []
    private var sliders: [String: NSSlider] = [:]
    private var values: [String: NSTextField] = [:]
    private var sliderLabels: [String: NSTextField] = [:]
    private var meteorButton: NSButton!
    private var framePicker: NSPopUpButton!
    private var careButton: NSButton!
    private var rotateButton: NSButton!
    private var blackButton: NSButton!
    private var infoButtons: [String: NSButton] = [:]
    private var infoStatus: NSTextField?
    var onRequestLocation: (() -> Void)?
    var onRequestCalendar: (() -> Void)?

    init(preferences: NightPreferences, onChange: @escaping (NightPreferences) -> Void) {
        self.preferences = preferences
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Keep every scene and control reachable in the app and in the system sheet.
    func makeScrollView() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        let document = SettingsDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        view.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(view)
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            view.topAnchor.constraint(equalTo: document.topAnchor),
            view.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])
        return scroll
    }

    override func loadView() {
        view = NSView()
        view.appearance = NSAppearance(named: .darkAqua)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        func addFull(_ child: NSView) {
            stack.addArrangedSubview(child)
            child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        addFull(eyebrow("CHOOSE YOUR NIGHT"))
        for scene in NightScene.allCases {
            let card = SceneCard(scene: scene)
            card.target = self
            card.action = #selector(changeScene(_:))
            card.state = scene.rawValue == preferences.scene ? .on : .off
            sceneButtons.append(card)
            addFull(card)
        }
        stack.setCustomSpacing(19, after: sceneButtons.last!)
        addFull(eyebrow("MAKE IT YOURS"))
        addFull(sliderRow("Motion", key: "speed", value: preferences.speed, range: 0.25...2))
        addFull(sliderRow("Stars", key: "starDensity", value: preferences.starDensity, range: 0.25...1))
        addFull(sliderRow("Brightness", key: "brightness", value: preferences.brightness, range: 0.5...1.5))
        addFull(sliderRow("Aurora", key: "aurora", value: preferences.aurora, range: 0...1))
        meteorButton = NSButton(checkboxWithTitle: "Shooting stars", target: self, action: #selector(changeMeteors(_:)))
        meteorButton.font = .systemFont(ofSize: 12)
        meteorButton.state = preferences.meteors ? .on : .off
        addFull(meteorButton)
        let rateRow = NSStackView()
        rateRow.orientation = .horizontal
        let rateTitle = NSTextField(labelWithString: "Animation")
        rateTitle.font = .systemFont(ofSize: 12)
        framePicker = NSPopUpButton(frame: .zero, pullsDown: false)
        framePicker.addItems(withTitles: ["Smooth · 60 fps", "Gentle · 30 fps"])
        framePicker.selectItem(at: preferences.preferredFPS == 30 ? 1 : 0)
        framePicker.font = .systemFont(ofSize: 11)
        framePicker.target = self
        framePicker.action = #selector(changeFrameRate(_:))
        rateRow.addArrangedSubview(rateTitle)
        rateRow.addArrangedSubview(NSView())
        rateRow.addArrangedSubview(framePicker)
        addFull(rateRow)
        stack.setCustomSpacing(18, after: rateRow)
        addFull(eyebrow("DISPLAY CARE"))
        func careCheckbox(_ title: String, key: String, on: Bool) -> NSButton {
            let button = NSButton(checkboxWithTitle: title, target: self, action: #selector(changeDisplayCare(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(key)
            button.font = .systemFont(ofSize: 11.5)
            button.state = on ? .on : .off
            return button
        }
        careButton = careCheckbox("Enable Display Care", key: "displayCare", on: preferences.displayCare)
        careButton.toolTip = "Slow image movement, a brightness limit, and gradual dimming reduce fixed bright content."
        rotateButton = careCheckbox("Rotate scenes every 10 minutes", key: "rotateScenes", on: preferences.rotateScenes)
        rotateButton.toolTip = "A gentle fade through black changes the scene. Your selected scene starts each session."
        blackButton = careCheckbox("Fade to black after 20 minutes", key: "fadeToBlack", on: preferences.fadeToBlack)
        blackButton.toolTip = "Fade the rendered scene to black after twenty active minutes. Start a new preview or screensaver session to restart."
        addFull(careButton)
        addFull(rotateButton)
        addFull(blackButton)
        let careNote = NSTextField(wrappingLabelWithString: "Applies in the screen saver and full-screen preview. Display sleep is the safest idle choice; software cannot guarantee against burn-in.")
        careNote.font = .systemFont(ofSize: 10)
        careNote.textColor = .secondaryLabelColor
        careNote.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addFull(careNote)
        addFull(eyebrow("AT A GLANCE"))
        for (key, title, enabled) in [("showClock", "Date and time", preferences.showClock), ("showWeather", "Local weather", preferences.showWeather), ("showCalendar", "Upcoming calendar events", preferences.showCalendar)] {
            let button = NSButton(checkboxWithTitle: title, target: self, action: #selector(changeInformation(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(key)
            button.font = .systemFont(ofSize: 11.5)
            button.state = enabled ? .on : .off
            infoButtons[key] = button
            addFull(button)
        }
        let location = NSButton(title: "Use Current Location", target: self, action: #selector(requestLocation))
        let calendar = NSButton(title: "Connect Calendars", target: self, action: #selector(requestCalendar))
        for button in [location, calendar] { button.bezelStyle = .rounded; button.controlSize = .small; addFull(button) }
        let status = NSTextField(wrappingLabelWithString: "Allow location and calendar access in Starry Night to show live information. Event titles are visible while the screen saver runs.")
        status.font = .systemFont(ofSize: 10)
        status.textColor = .secondaryLabelColor
        infoStatus = status
        addFull(status)
        let reset = NSButton(title: "Reset to defaults", target: self, action: #selector(resetPreferences))
        reset.bezelStyle = .inline
        reset.font = .systemFont(ofSize: 11)
        reset.contentTintColor = .secondaryLabelColor
        stack.addArrangedSubview(reset)
        updateLabels()
    }
    private func eyebrow(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 9, weight: .semibold)
        label.textColor = .tertiaryLabelColor
        label.heightAnchor.constraint(equalToConstant: 17).isActive = true
        return label
    }
    private func sliderRow(_ title: String, key: String, value: Float, range: ClosedRange<Double>) -> NSView {
        let row = NSStackView()
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 1
        let labels = NSStackView()
        labels.orientation = .horizontal
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11.5)
        let number = NSTextField(labelWithString: "")
        number.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        number.textColor = .secondaryLabelColor
        labels.addArrangedSubview(label)
        labels.addArrangedSubview(NSView())
        labels.addArrangedSubview(number)
        let slider = NSSlider(value: Double(value), minValue: range.lowerBound, maxValue: range.upperBound, target: self, action: #selector(changeSlider(_:)))
        slider.identifier = NSUserInterfaceItemIdentifier(key)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.setAccessibilityLabel(title)
        row.addArrangedSubview(labels)
        row.addArrangedSubview(slider)
        labels.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        slider.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        sliders[key] = slider
        values[key] = number
        sliderLabels[key] = label
        return row
    }
    @objc private func changeScene(_ sender: SceneCard) {
        preferences.scene = sender.scene.rawValue
        for button in sceneButtons { button.state = button === sender ? .on : .off; button.needsDisplay = true }
        publish()
    }
    @objc private func changeSlider(_ sender: NSSlider) {
        switch sender.identifier?.rawValue {
        case "speed": preferences.speed = sender.floatValue
        case "starDensity": preferences.starDensity = sender.floatValue
        case "brightness": preferences.brightness = sender.floatValue
        case "aurora": preferences.aurora = sender.floatValue
        default: break
        }
        publish()
    }
    @objc private func changeMeteors(_ sender: NSButton) { preferences.meteors = sender.state == .on; publish() }
    @objc private func changeInformation(_ sender: NSButton) {
        switch sender.identifier?.rawValue {
        case "showClock": preferences.showClock = sender.state == .on
        case "showWeather": preferences.showWeather = sender.state == .on
        case "showCalendar": preferences.showCalendar = sender.state == .on
        default: return
        }
        publish()
    }
    @objc private func requestLocation() {
        if let onRequestLocation { onRequestLocation() } else { openCompanion(action: "location") }
    }
    @objc private func requestCalendar() {
        if let onRequestCalendar { onRequestCalendar() } else { openCompanion(action: "calendar") }
    }
    private func openCompanion(action: String) {
        if let url = URL(string: "starrynight://connect/\(action)") { NSWorkspace.shared.open(url) }
    }
    func setInformationStatus(_ text: String) { _ = view; infoStatus?.stringValue = text }
    func applyPreferences(_ updated: NightPreferences) {
        preferences = updated
        guard isViewLoaded else { return }
        sliders["speed"]?.floatValue = updated.speed
        sliders["starDensity"]?.floatValue = updated.starDensity
        sliders["brightness"]?.floatValue = updated.brightness
        sliders["aurora"]?.floatValue = updated.aurora
        meteorButton.state = updated.meteors ? .on : .off
        framePicker.selectItem(at: updated.preferredFPS == 30 ? 1 : 0)
        careButton.state = updated.displayCare ? .on : .off
        rotateButton.state = updated.rotateScenes ? .on : .off
        blackButton.state = updated.fadeToBlack ? .on : .off
        infoButtons["showClock"]?.state = updated.showClock ? .on : .off
        infoButtons["showWeather"]?.state = updated.showWeather ? .on : .off
        infoButtons["showCalendar"]?.state = updated.showCalendar ? .on : .off
        for button in sceneButtons { button.state = button.scene.rawValue == updated.scene ? .on : .off; button.needsDisplay = true }
        updateLabels()
    }
    @objc private func changeFrameRate(_ sender: NSPopUpButton) { preferences.preferredFPS = sender.indexOfSelectedItem == 1 ? 30 : 60; publish() }
    @objc private func changeDisplayCare(_ sender: NSButton) {
        let enabled = sender.state == .on
        switch sender.identifier?.rawValue {
        case "displayCare": preferences.displayCare = enabled
        case "rotateScenes": preferences.rotateScenes = enabled
        case "fadeToBlack": preferences.fadeToBlack = enabled
        default: return
        }
        publish()
    }
    @objc private func resetPreferences() {
        preferences = NightPreferences()
        sliders["speed"]?.floatValue = preferences.speed
        sliders["starDensity"]?.floatValue = preferences.starDensity
        sliders["brightness"]?.floatValue = preferences.brightness
        sliders["aurora"]?.floatValue = preferences.aurora
        meteorButton.state = preferences.meteors ? .on : .off
        framePicker.selectItem(at: 0)
        careButton.state = preferences.displayCare ? .on : .off
        rotateButton.state = preferences.rotateScenes ? .on : .off
        blackButton.state = preferences.fadeToBlack ? .on : .off
        infoButtons["showClock"]?.state = preferences.showClock ? .on : .off
        infoButtons["showWeather"]?.state = preferences.showWeather ? .on : .off
        infoButtons["showCalendar"]?.state = preferences.showCalendar ? .on : .off
        for button in sceneButtons { button.state = button.scene.rawValue == preferences.scene ? .on : .off; button.needsDisplay = true }
        publish()
    }
    private func updateLabels() {
        rotateButton?.isEnabled = preferences.displayCare
        blackButton?.isEnabled = preferences.displayCare
        let densityTitle = preferences.scene == NightScene.prancingPony.rawValue ? "Rain" : "Stars"
        sliderLabels["starDensity"]?.stringValue = densityTitle
        sliders["starDensity"]?.setAccessibilityLabel(densityTitle)
        sliders["starDensity"]?.toolTip = densityTitle == "Rain" ? "Adjust the rainfall" : "Adjust the star field"
        values["speed"]?.stringValue = String(format: "%.2g×", preferences.speed)
        values["starDensity"]?.stringValue = String(format: "%.0f%%", preferences.starDensity * 100)
        values["brightness"]?.stringValue = String(format: "%.0f%%", preferences.brightness * 100)
        let hasAurora = preferences.scene == NightScene.alpine.rawValue
        sliders["aurora"]?.isEnabled = hasAurora
        values["aurora"]?.stringValue = hasAurora ? (preferences.aurora < 0.01 ? "Off" : String(format: "%.0f%%", preferences.aurora * 100)) : "Alpine Lake only"
        let hasMeteors = (NightScene(rawValue: preferences.scene) ?? .alpine).supportsMeteors
        meteorButton?.isEnabled = hasMeteors
        meteorButton?.toolTip = hasMeteors ? nil : "Available in the landscapes and Starlight City"
    }
    private func publish() { updateLabels(); preferences.save(); onChange(preferences) }
}
