import AppKit
import Foundation

/// An explicit local check; never part of CI and never requests permissions.
@main
struct VerifyLiveInfo {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let now = Date()
        let preferences = NightPreferences.load()
        guard let snapshot = NightInfoStore(cacheURL: NightSharedStorage.infoSnapshotURL).load(),
              snapshot.weather.status == .ready, !snapshot.weather.isStale(at: now),
              snapshot.calendar.status == .ready, !snapshot.calendar.isStale(at: now) else {
            fatalError("Both live information sources must be ready and current")
        }
        let events = NightCalendarEvent.upcoming(snapshot.calendar.events, at: now, limit: 3)
        precondition(!events.isEmpty, "No live events are available to verify")
        precondition(preferences.showClock && preferences.showWeather && preferences.showCalendar)
        var layouts = 0
        for size in [NSSize(width: 980, height: 820), NSSize(width: 3024, height: 1964), NSSize(width: 3840, height: 2160), NSSize(width: 768, height: 1366)] {
            for elapsed: Float in [15, 195, 375, 555] {
                let overlay = NightInfoOverlayView(frame: NSRect(origin: .zero, size: size))
                overlay.setContent(snapshot: snapshot, preferences: preferences, date: now)
                overlay.setPresentation(elapsed: elapsed, displayCareContext: true)
                overlay.layoutSubtreeIfNeeded()
                let d = overlay.diagnostics
                precondition(d.eventCount == events.count && d.showsCalendarTitles && d.contentFits)
                precondition(!d.clockFrame.intersects(d.calendarFrame), "Live clock/weather and calendar overlap")
                layouts += 1
            }
        }
        let result: [String: Any] = [
            "checkedAt": ISO8601DateFormatter().string(from: now),
            "weatherReadyAndFresh": true, "calendarReadyAndFresh": true,
            "displayedEvents": events.count, "nonoverlappingLiveLayouts": layouts,
            "selectedScene": preferences.scene,
            "weatherObservedAt": snapshot.weather.observedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "",
            "calendarFetchedAt": snapshot.calendar.fetchedAt.map { ISO8601DateFormatter().string(from: $0) } ?? ""
        ]
        let destination = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/live-info-verification-v1.9.1.json")
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: destination, options: .atomic)
        print("PASS: current weather, \(events.count) live calendar events, and \(layouts) nonoverlapping native/4K/portrait layouts")
    }
}
