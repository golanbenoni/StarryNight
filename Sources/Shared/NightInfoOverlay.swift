import AppKit

/// A transparent, native-resolution companion to the scenery. Its presentation
/// time always comes from the renderer's active Display Care clock.
final class NightInfoOverlayView: NSView {
    struct Diagnostics {
        let clockFrame: NSRect
        let calendarFrame: NSRect
        let opacity: CGFloat
        let showsCalendarTitles: Bool
        let eventCount: Int
        let clockText: String
        let contentFits: Bool
    }

    private let clockGroup = NightInfoTextGroup()
    private let calendarGroup = NightInfoTextGroup()
    private let requestedSmallPreview: Bool
    private var preferences = NightPreferences()
    private var snapshot: NightInfoSnapshot?
    private var date = Date()
    private var presentationElapsed: Float = 0
    private var presentationContext = false
    private var scale: CGFloat = 1
    private var compact = false
    private var visibleEvents = 0
    private var formattedClock = ""
    private var lastContentSize = NSSize.zero

    private let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter
    }()
    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEE MMMM d")
        return formatter
    }()
    private let eventFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()
    private let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter
    }()
    private let temperatureFormatter: MeasurementFormatter = {
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .naturalScale
        formatter.unitStyle = .short
        formatter.numberFormatter.maximumFractionDigits = 0
        return formatter
    }()

    init(frame: NSRect, smallPreview: Bool = false) {
        requestedSmallPreview = smallPreview
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(clockGroup)
        addSubview(calendarGroup)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        requestedSmallPreview = false
        super.init(coder: coder)
        wantsLayer = true
        addSubview(clockGroup)
        addSubview(calendarGroup)
        setAccessibilityElement(false)
    }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setContent(snapshot: NightInfoSnapshot?, preferences: NightPreferences, date: Date = Date()) {
        let minuteChanged = floor(self.date.timeIntervalSinceReferenceDate / 60) != floor(date.timeIntervalSinceReferenceDate / 60)
        let snapshotChanged = self.snapshot != snapshot
        let earlier = min(self.date, date)
        let later = max(self.date, date)
        let eventBoundary = snapshot?.calendar.events.contains {
            ($0.start > earlier && $0.start <= later) || ($0.end > earlier && $0.end <= later)
        } ?? false
        let staleChanged = self.snapshot?.weather.isStale(at: self.date) != snapshot?.weather.isStale(at: date) ||
                           self.snapshot?.calendar.isStale(at: self.date) != snapshot?.calendar.isStale(at: date)
        let rebuild = snapshotChanged || self.preferences != preferences || minuteChanged || eventBoundary || staleChanged || lastContentSize != bounds.size
        self.snapshot = snapshot
        self.preferences = preferences
        self.date = date
        // Clock text has minute precision. Keep its cached native text layers
        // until their content, geometry or an event/status boundary changes.
        if rebuild { rebuildContent() }
        positionGroups()
    }

    /// Called with the very same elapsed value used for the Metal uniforms.
    /// Corner changes occur while faded out; the text never crosses the scene.
    func setPresentation(elapsed: Float, displayCareContext: Bool) {
        presentationElapsed = elapsed.isFinite ? max(0, elapsed) : 0
        presentationContext = displayCareContext
        positionGroups()
    }

    override func layout() {
        super.layout()
        if lastContentSize != bounds.size { rebuildContent() }
        positionGroups()
    }

    private func rebuildContent() {
        lastContentSize = bounds.size
        compact = requestedSmallPreview || bounds.width < 640 || bounds.height < 400
        scale = compact ? max(0.38, min(0.72, min(bounds.width / 620, bounds.height / 360)))
                        : max(0.68, min(1.35, min(bounds.width / 1600, bounds.height / 1000)))
        let inset = safeInset
        let maxWidth = max(1, bounds.width - inset * 2 - 20 * scale)
        let width = min(maxWidth, (compact ? 370 : 410) * scale)
        var lines: [NightInfoTextGroup.Line] = []
        var y: CGFloat = 0

        if preferences.showClock {
            let dateFont = NSFont.systemFont(ofSize: 15 * scale, weight: .regular)
            lines.append(.text(dateFormatter.string(from: date), frame: NSRect(x: 0, y: y, width: width, height: 23 * scale),
                               font: dateFont, secondary: true))
            y += 23 * scale
            formattedClock = clockFormatter.string(from: date)
            lines.append(.text(formattedClock, frame: NSRect(x: -2 * scale, y: y, width: width, height: 79 * scale),
                               font: .monospacedDigitSystemFont(ofSize: 62 * scale, weight: .ultraLight)))
            y += 82 * scale
        } else { formattedClock = "" }

        if preferences.showWeather, let weather = snapshot?.weather,
           let temperature = weather.temperatureCelsius, temperature.isFinite,
           weather.status == .ready || weather.status == .stale {
            let value = temperatureFormatter.string(from: Measurement(value: temperature, unit: UnitTemperature.celsius))
            let label = value + "  " + weather.conditionDescription
            lines.append(.symbol(weather.symbolName, frame: NSRect(x: 0, y: y + 2 * scale, width: 22 * scale, height: 24 * scale)))
            lines.append(.text(label, frame: NSRect(x: 31 * scale, y: y, width: max(1, width - 31 * scale), height: 29 * scale),
                               font: .systemFont(ofSize: 20 * scale, weight: .light)))
            y += 30 * scale
            if !compact {
                var details = weather.locationName ?? "Local weather"
                if weather.isStale(at: date) { details += " · Last available weather" }
                lines.append(.text(details, frame: NSRect(x: 31 * scale, y: y, width: max(1, width - 31 * scale), height: 22 * scale),
                                   font: .systemFont(ofSize: 12 * scale, weight: .regular), secondary: true))
                y += 23 * scale
            }
        }
        clockGroup.setLines(lines, size: NSSize(width: width, height: max(1, y)))
        clockGroup.isHidden = lines.isEmpty

        var events: [NightCalendarEvent] = []
        if !compact, preferences.showCalendar, let calendar = snapshot?.calendar,
           calendar.status == .ready || calendar.status == .stale {
            events = NightCalendarEvent.upcoming(calendar.events, at: date, limit: 3)
        }
        visibleEvents = events.count
        var eventLines: [NightInfoTextGroup.Line] = []
        y = 0
        if !events.isEmpty {
            let calendarWidth = min(width, max(1, bounds.width * 0.36))
            eventLines.append(.symbol("calendar", frame: NSRect(x: 0, y: 1 * scale, width: 15 * scale, height: 18 * scale), secondary: true))
            let heading = snapshot?.calendar.isStale(at: date) == true ? "UPCOMING · LAST SYNCED" : "UPCOMING"
            eventLines.append(.text(heading, frame: NSRect(x: 23 * scale, y: 0, width: max(1, calendarWidth - 23 * scale), height: 22 * scale),
                                    font: .systemFont(ofSize: 11 * scale, weight: .medium), secondary: true))
            y += 30 * scale
            for event in events {
                eventLines.append(.text(eventTime(event), frame: NSRect(x: 0, y: y, width: calendarWidth, height: 21 * scale),
                                        font: .systemFont(ofSize: 12 * scale, weight: .regular), secondary: true))
                y += 21 * scale
                let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
                eventLines.append(.text(title.isEmpty ? "Calendar event" : title, frame: NSRect(x: 0, y: y, width: calendarWidth, height: 29 * scale),
                                        font: .systemFont(ofSize: 19 * scale, weight: .light)))
                y += 39 * scale
            }
            calendarGroup.setLines(eventLines, size: NSSize(width: calendarWidth, height: max(1, y - 10 * scale)))
        } else { calendarGroup.setLines([], size: .zero) }
        calendarGroup.isHidden = eventLines.isEmpty
    }

    private func eventTime(_ event: NightCalendarEvent) -> String {
        let calendar = Calendar.current
        let day: String
        if calendar.isDateInToday(event.start) { day = "Today" }
        else if calendar.isDateInTomorrow(event.start) { day = "Tomorrow" }
        else { day = dayFormatter.string(from: event.start) }
        if event.isAllDay { return day + " · All day" }
        if event.start <= date && event.end > date { return "Now · Until " + eventFormatter.string(from: event.end) }
        return day + " · " + eventFormatter.string(from: event.start)
    }

    private var safeInset: CGFloat {
        max(compact ? 12 : 28, min(bounds.width, bounds.height) * 0.045)
    }

    private func positionGroups() {
        guard !clockGroup.isHidden || !calendarGroup.isHidden else {
            if alphaValue != 0 { alphaValue = 0 }
            return
        }
        let time = Double(presentationElapsed)
        let period = 180.0
        let phase = time.truncatingRemainder(dividingBy: period)
        let corner = Int((time / period).rounded(.down).truncatingRemainder(dividingBy: 4))
        // Fade to zero for every move, including in an ordinary window and when
        // Display Care is off. Gentle drift changes the pixels between moves.
        let fadeIn: Double = time < period ? 1 : Self.smoothstep(0, 3, phase)
        let fadeOut = 1 - Self.smoothstep(176, 179, phase)
        let gain = Self.displayCareGain(elapsed: presentationElapsed, preferences: preferences, presentation: presentationContext)
        let opacity = CGFloat(0.84 * fadeIn * fadeOut) * gain
        if alphaValue != opacity { alphaValue = opacity }
        let drift = NSPoint(x: CGFloat(sin(time / 43)) * 8 * scale,
                            y: CGFloat(cos(time / 57)) * 6 * scale)
        move(clockGroup, to: origin(corner: corner, size: clockGroup.frame.size, drift: drift))
        move(calendarGroup, to: origin(corner: (corner + 2) % 4, size: calendarGroup.frame.size,
                                       drift: NSPoint(x: -drift.x, y: -drift.y)))
    }

    private func move(_ group: NSView, to point: NSPoint) {
        // Drift is much slower than a pixel per second. Updating the AppKit
        // geometry for every Metal frame adds layout/compositing work without
        // a visible benefit. Quarter-pixel steps stay below visible precision.
        let backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let units = max(1, backingScale) * 4
        let aligned = NSPoint(x: (point.x * units).rounded() / units,
                              y: (point.y * units).rounded() / units)
        if group.frame.origin != aligned { group.frame.origin = aligned }
    }

    private func origin(corner: Int, size: NSSize, drift: NSPoint) -> NSPoint {
        let inset = safeInset
        let onRight = corner == 1 || corner == 2
        let onTop = corner == 0 || corner == 1
        let x = (onRight ? bounds.width - inset - size.width : inset) + drift.x
        let y = (onTop ? bounds.height - inset - size.height : inset) + drift.y
        return NSPoint(x: min(max(0, x), max(0, bounds.width - size.width)),
                       y: min(max(0, y), max(0, bounds.height - size.height)))
    }

    /// Mirrors DisplayCare.metalinc, including the scene-change and final black
    /// fades. It receives the renderer's clock, rather than starting a timer.
    static func displayCareGain(elapsed: Float, preferences: NightPreferences, presentation: Bool) -> CGFloat {
        guard presentation && preferences.displayCare else { return 1 }
        let t = Double(elapsed.isFinite ? max(0, elapsed) : 0)
        var gain = 1 - 0.4 * smoothstep(Double(NightDisplayCare.dimStarts), Double(NightDisplayCare.dimEnds), t)
        if preferences.rotateScenes {
            let phase = t.truncatingRemainder(dividingBy: Double(NightDisplayCare.sceneInterval))
            gain *= 1 - smoothstep(597.5, 599.5, phase)
            if t >= Double(NightDisplayCare.sceneInterval) { gain *= smoothstep(0.5, 2.5, phase) }
        }
        if preferences.fadeToBlack {
            gain *= 1 - smoothstep(Double(NightDisplayCare.blackFadeStarts), Double(NightDisplayCare.blackAt), t)
        }
        return CGFloat(gain)
    }

    private static func smoothstep(_ a: Double, _ b: Double, _ value: Double) -> Double {
        let t = min(1, max(0, (value - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    var diagnostics: Diagnostics {
        Diagnostics(clockFrame: clockGroup.frame, calendarFrame: calendarGroup.frame, opacity: alphaValue,
                    showsCalendarTitles: !compact && visibleEvents > 0, eventCount: visibleEvents, clockText: formattedClock,
                    contentFits: (clockGroup.isHidden || bounds.contains(clockGroup.frame)) &&
                                 (calendarGroup.isHidden || bounds.contains(calendarGroup.frame)))
    }

    /// Deterministic injection is used only by verification tools. Live views
    /// always receive the local information store; no demo data enters the saver.
    static func renderDiagnostic(size: CGSize, snapshot: NightInfoSnapshot?, preferences: NightPreferences,
                                 elapsed: Float, presentation: Bool, date: Date,
                                 smallPreview: Bool = false) -> NSImage {
        let view = NightInfoOverlayView(frame: NSRect(origin: .zero, size: size), smallPreview: smallPreview)
        view.setContent(snapshot: snapshot, preferences: preferences, date: date)
        view.setPresentation(elapsed: elapsed, displayCareContext: presentation)
        view.layoutSubtreeIfNeeded()
        let image = NSImage(size: size)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: max(1, Int(size.width)),
                                           pixelsHigh: max(1, Int(size.height)), bitsPerSample: 8,
                                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.clear(NSRect(origin: .zero, size: size))
        do {
            context.cgContext.setAlpha(view.alphaValue)
            // AppKit's symbol drawing sets its own alpha. A transparency group
            // applies the view opacity after every text/symbol/shadow is drawn.
            context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            for group in [view.clockGroup, view.calendarGroup] where !group.isHidden {
                NSGraphicsContext.saveGraphicsState()
                context.cgContext.translateBy(x: group.frame.minX, y: group.frame.minY)
                // Text groups are flipped AppKit views; draw into their local
                // coordinate system just as the live layer-backed view does.
                context.cgContext.translateBy(x: 0, y: group.bounds.height)
                context.cgContext.scaleBy(x: 1, y: -1)
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
                group.draw(group.bounds)
                NSGraphicsContext.restoreGraphicsState()
            }
            context.cgContext.endTransparencyLayer()
        }
        NSGraphicsContext.restoreGraphicsState()
        image.addRepresentation(bitmap)
        return image
    }
}

private final class NightInfoTextGroup: NSView {
    struct Line {
        var text: String?
        var symbol: String?
        var frame: NSRect
        var font: NSFont
        var secondary: Bool
        static func text(_ value: String, frame: NSRect, font: NSFont, secondary: Bool = false) -> Line {
            Line(text: value, frame: frame, font: font, secondary: secondary)
        }
        static func symbol(_ value: String, frame: NSRect, secondary: Bool = false) -> Line {
            Line(symbol: value, frame: frame, font: .systemFont(ofSize: frame.height * 0.8, weight: .light), secondary: secondary)
        }
    }
    private var lines: [Line] = []
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }

    func setLines(_ lines: [Line], size: NSSize) {
        self.lines = lines
        frame.size = size
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.75)
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        for line in lines {
            let color = NSColor(calibratedWhite: line.secondary ? 0.71 : 0.85, alpha: 1)
            if let text = line.text {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                let value = NSAttributedString(string: text, attributes: [
                    .font: line.font, .foregroundColor: color, .paragraphStyle: paragraph, .shadow: shadow
                ])
                value.draw(with: line.frame, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            } else if let symbol = line.symbol,
                      let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: line.font.pointSize, weight: .light)
                            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))) {
                image.draw(in: line.frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
    }
}
