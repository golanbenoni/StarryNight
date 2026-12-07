import AppKit
import Foundation

@main
struct VerifyFramePacing {
    static func main() {
        _ = NSApplication.shared
        var checks = 0
        func require(_ condition: @autoclosure () -> Bool, _ message: String) {
            guard condition() else { fputs("FAIL: \(message)\n", stderr); exit(1) }
            checks += 1
        }
        let large = CGSize(width: 1920, height: 1080)
        let small = CGSize(width: 320, height: 180)
        require(NightMetalView.targetFrameRate(preferred: 60, preview: true, screenSaver: true, size: large) == 60,
                "A full-size legacy host reporting preview still requests 60fps")
        require(NightMetalView.targetFrameRate(preferred: 60, preview: false, screenSaver: true, size: small) == 30,
                "An actual thumbnail stays capped even when the preview flag is wrong")
        require(NightMetalView.targetFrameRate(preferred: 60, preview: true, screenSaver: true, size: small) == 30,
                "A genuine preview thumbnail requests at most 30fps")
        require(NightMetalView.targetFrameRate(preferred: 30, preview: true, screenSaver: true, size: large) == 30,
                "The user's explicit 30fps choice is respected")
        require(NightMetalView.targetFrameRate(preferred: 60, preview: false, screenSaver: false, size: small) == 60,
                "An ordinary companion window keeps the selected frame rate")
        require(NightMetalView.targetFrameRate(preferred: 60, preview: true, screenSaver: false, size: small, fullScreen: true) == 60,
                "Fullscreen preview overrides thumbnail pacing")
        require(NightMetalView.targetFrameRate(preferred: 60, preview: true, screenSaver: true, size: CGSize(width: 640, height: 400)) == 60,
                "The compact-size boundary switches back to 60fps")

        let overlay = NightInfoOverlayView(frame: NSRect(origin: .zero, size: CGSize(width: 1600, height: 1000)))
        let date = Date(timeIntervalSinceReferenceDate: 818000010)
        var preferences = NightPreferences()
        preferences.displayCare = false
        overlay.setContent(snapshot: nil, preferences: preferences, date: date)
        overlay.layoutSubtreeIfNeeded()
        for group in overlay.subviews { group.needsDisplay = false }
        overlay.setContent(snapshot: nil, preferences: preferences, date: date.addingTimeInterval(1))
        require(overlay.subviews.allSatisfy { !$0.needsDisplay }, "An unchanged second reuses the existing native text")
        let oldClock = overlay.diagnostics.clockText
        overlay.setContent(snapshot: nil, preferences: preferences, date: date.addingTimeInterval(60))
        require(overlay.diagnostics.clockText != oldClock, "The minute rollover updates the clock")

        var moves = 0
        let observers = overlay.subviews.map { group -> NSObjectProtocol in
            group.postsFrameChangedNotifications = true
            return NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: group, queue: nil) { _ in moves += 1 }
        }
        for frame in 0..<600 { overlay.setPresentation(elapsed: Float(frame) / 60, displayCareContext: true) }
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        require(moves < 60, "Ten seconds of slow drift avoids hundreds of redundant geometry changes")
        require(overlay.diagnostics.contentFits, "Quantized drift stays inside the screen")

        preferences.displayCare = true
        overlay.setContent(snapshot: nil, preferences: preferences, date: date)
        overlay.setPresentation(elapsed: 1199, displayCareContext: true)
        require(overlay.diagnostics.opacity > 0, "Final fade still progresses before the black deadline")
        overlay.setPresentation(elapsed: 1200, displayCareContext: true)
        require(overlay.diagnostics.opacity == 0, "Frame-level updates hide the overlay at the exact black deadline")
        overlay.setPresentation(elapsed: 600, displayCareContext: true)
        require(overlay.diagnostics.opacity == 0, "Scene-rotation fade remains synchronized")

        var snapshot = NightInfoSnapshot.empty
        snapshot.calendar = NightCalendarSnapshot(status: .ready, message: nil,
            events: [NightCalendarEvent(id: "ends-between-minutes", title: "Short event", start: date.addingTimeInterval(-10),
                                        end: date.addingTimeInterval(10), isAllDay: false)], fetchedAt: date)
        overlay.setContent(snapshot: snapshot, preferences: preferences, date: date)
        require(overlay.diagnostics.eventCount == 1, "A current event is initially visible")
        overlay.setContent(snapshot: snapshot, preferences: preferences, date: date.addingTimeInterval(11))
        require(overlay.diagnostics.eventCount == 0, "An event ending between clock minutes disappears immediately")
        print("Passed \(checks) frame-pacing and overlay-cache checks; \(moves) geometry changes over 600 simulated presentation updates.")
    }
}
