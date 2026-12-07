import AppKit
import Foundation

/// Isolated, deterministic AppKit rendering. These fixtures are never published
/// to the personal-information cache or read by the installed app/saver.
@main
struct VerifyInfoOverlay {
    static func main() throws {
        _ = NSApplication.shared
        let destination = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/info-overlay-check", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let date = ISO8601DateFormatter().date(from: "2026-12-08T01:42:00Z")!
        var snapshot = NightInfoSnapshot.empty
        snapshot.writtenAt = date
        snapshot.lastRefreshAttemptAt = date
        snapshot.weather = NightWeatherSnapshot(status: .ready, message: nil, locationName: "Cupertino",
                                                temperatureCelsius: 12, weatherCode: 61, isDay: false,
                                                observedAt: date, fetchedAt: date)
        snapshot.calendar = NightCalendarSnapshot(status: .ready, message: nil, events: [
            NightCalendarEvent(id: "one", title: "Evening walk", start: date.addingTimeInterval(1800), end: date.addingTimeInterval(3600), isAllDay: false),
            NightCalendarEvent(id: "two", title: "A longer calendar event title that must stay inside its safe corner", start: date.addingTimeInterval(7200), end: date.addingTimeInterval(10800), isAllDay: false),
            NightCalendarEvent(id: "three", title: "Planning tomorrow", start: date.addingTimeInterval(46800), end: date.addingTimeInterval(50400), isAllDay: false),
            NightCalendarEvent(id: "four", title: "Fourth event must be omitted", start: date.addingTimeInterval(54000), end: date.addingTimeInterval(57600), isAllDay: false)
        ], fetchedAt: date)
        var preferences = NightPreferences()
        preferences.scene = NightScene.prancingPony.rawValue
        var checks = 0
        func require(_ condition: @autoclosure () -> Bool, _ name: String) {
            guard condition() else { fputs("FAIL: \(name)\n", stderr); exit(1) }
            checks += 1
        }
        func view(_ size: NSSize, time: Float = 15, small: Bool = false, prefs: NightPreferences? = nil) -> NightInfoOverlayView {
            let overlay = NightInfoOverlayView(frame: NSRect(origin: .zero, size: size), smallPreview: small)
            overlay.setContent(snapshot: snapshot, preferences: prefs ?? preferences, date: date)
            overlay.setPresentation(elapsed: time, displayCareContext: true)
            overlay.layoutSubtreeIfNeeded()
            return overlay
        }
        let native = view(NSSize(width: 1600, height: 1000))
        require(native.diagnostics.eventCount == 3, "Only three upcoming events are visible")
        require(native.diagnostics.showsCalendarTitles, "Full view shows upcoming titles")
        require(native.diagnostics.contentFits, "Native content fits")
        let previousClock = native.diagnostics.clockText
        native.setContent(snapshot: snapshot, preferences: preferences, date: date.addingTimeInterval(60))
        require(native.diagnostics.clockText != previousClock, "Clock changes with the actual date")
        for size in [NSSize(width: 3840, height: 2160), NSSize(width: 768, height: 1366), NSSize(width: 3440, height: 1440), NSSize(width: 640, height: 400), NSSize(width: 320, height: 180)] {
            for elapsed: Float in [0, 97, 181, 359, 541] {
                require(view(size, time: elapsed).diagnostics.contentFits, "Corner content stays inside \(size) at \(elapsed)")
            }
        }
        let preview = view(NSSize(width: 320, height: 180), small: true)
        require(!preview.diagnostics.showsCalendarTitles && preview.diagnostics.eventCount == 0, "Small Settings previews hide calendar titles")
        for elapsed: Float in [599.75, 600, 1200, 1800] {
            require(view(NSSize(width: 1600, height: 1000), time: elapsed).diagnostics.opacity == 0, "Overlay honors scene/final black at \(elapsed)")
        }
        require(view(NSSize(width: 1600, height: 1000), time: 180).diagnostics.opacity == 0, "Corner relocation happens while invisible")
        var uncared = preferences
        uncared.displayCare = false
        require(view(NSSize(width: 1600, height: 1000), time: 1200, prefs: uncared).diagnostics.opacity > 0, "Disabled care preserves overlay")
        var hidden = preferences
        hidden.showClock = false; hidden.showWeather = false; hidden.showCalendar = false
        require(view(NSSize(width: 1600, height: 1000), prefs: hidden).diagnostics.eventCount == 0, "Calendar toggle hides events")

        func rendered(_ size: CGSize, time: Float = 15, prefs: NightPreferences? = nil, small: Bool = false) -> NSImage {
            NightInfoOverlayView.renderDiagnostic(size: size, snapshot: snapshot, preferences: prefs ?? preferences,
                                                 elapsed: time, presentation: true, date: date, smallPreview: small)
        }
        func alphaSum(_ image: NSImage) -> Int {
            guard let bitmap = image.representations.first as? NSBitmapImageRep, let data = bitmap.bitmapData else { return -1 }
            var result = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide { result += Int(data[y * bitmap.bytesPerRow + x * 4 + 3]) }
            }
            return result
        }
        require(alphaSum(rendered(CGSize(width: 1600, height: 1000))) > 0, "Native text actually rasterizes")
        for (name, size, small) in [("native", CGSize(width: 1600, height: 1000), false),
                                    ("4k", CGSize(width: 3840, height: 2160), false),
                                    ("portrait", CGSize(width: 768, height: 1366), false),
                                    ("compact-private", CGSize(width: 320, height: 180), true)] {
            let image = rendered(size, small: small)
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSColor(calibratedRed: 0.025, green: 0.045, blue: 0.065, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            image.draw(in: NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
            try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(name + ".png"))
        }
        require(alphaSum(rendered(CGSize(width: 1600, height: 1000), time: 1200)) == 0, "Final-black raster has no bright pixels")
        require(alphaSum(rendered(CGSize(width: 1600, height: 1000), prefs: hidden)) == 0, "All switches off rasterizes no content")
        let report = "Passed \(checks) native overlay checks.\nClock, three-event limit, portrait/ultrawide/4K safe corners, compact privacy, motion, Display Care scene fades, final black, and switches verified.\n"
        try report.write(to: destination.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        print(report)
    }
}
