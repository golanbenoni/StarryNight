import Foundation
import CoreLocation

private struct InfoVerificationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@main
enum VerifyInfoData {
    static func main() throws {
        var assertions = 0
        func check(_ condition: @autoclosure () -> Bool, _ description: String) throws {
            guard condition() else { throw InfoVerificationError(message: description) }
            assertions += 1
        }
        let now = Date(timeIntervalSince1970: 1_791_333_000)
        let json = """
        {"latitude":37.77,"longitude":-122.42,"current_units":{"time":"unixtime","temperature_2m":"°C","is_day":"","weather_code":"wmo code"},"current":{"time":1791333000,"temperature_2m":14.2,"is_day":0,"weather_code":2}}
        """
        let weather = try NightWeatherAPI.decode(Data(json.utf8), fetchedAt: now, locationName: "San Francisco")
        try check(weather.status == .ready && weather.temperatureCelsius == 14.2, "Open-Meteo current payload must decode Celsius")
        try check(weather.observedAt == now && weather.fetchedAt == now, "Unix timestamps must be independent of local timezone")
        try check(weather.symbolName == "cloud.moon.fill" && weather.conditionDescription == "Partly cloudy", "Night conditions must use a night symbol")
        try check(!weather.isStale(at: now.addingTimeInterval(300)), "Recent weather should be fresh")
        try check(weather.isStale(at: now.addingTimeInterval(3601)), "Weather must expire even when the companion is closed")
        let delayed = try NightWeatherAPI.decode(Data(json.utf8), fetchedAt: now.addingTimeInterval(5500))
        try check(delayed.status == .stale, "A delayed current payload must be visibly stale")
        for invalid in [json.replacingOccurrences(of: "°C", with: "°F"),
                        json.replacingOccurrences(of: "14.2", with: "999"),
                        json.replacingOccurrences(of: "\"is_day\":0", with: "\"is_day\":3"),
                        "{\"error\":true,\"reason\":\"Bad request\"}"] {
            do {
                _ = try NightWeatherAPI.decode(Data(invalid.utf8), fetchedAt: now)
                throw InfoVerificationError(message: "Malformed or incompatible weather was accepted")
            } catch is InfoVerificationError { throw InfoVerificationError(message: "Malformed or incompatible weather was accepted") }
            catch { assertions += 1 }
        }
        let requestURL = NightWeatherAPI.url(latitude: 37.774929, longitude: -122.419416)!
        let query = Dictionary(uniqueKeysWithValues: URLComponents(url: requestURL, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") })
        try check(query["latitude"] == "37.77" && query["longitude"] == "-122.42", "Weather requests must coarsen exact coordinates")
        try check(query["timeformat"] == "unixtime" && requestURL.scheme == "https", "Weather requests must avoid local-time parsing and use HTTPS")
        try check(NightWeatherAPI.url(latitude: .nan, longitude: 0) == nil, "Invalid locations must not form network requests")

        func usableLocation(age: TimeInterval, accuracy: Double = 1000, latitude: Double = 37.77, longitude: Double = -122.42) -> Bool {
            NightWeatherLocationPolicy.isUsable(latitude: latitude, longitude: longitude, horizontalAccuracy: accuracy,
                                               timestamp: now.addingTimeInterval(-age), at: now)
        }
        try check(usableLocation(age: 300), "A five-minute cached city fix must not be discarded as unavailable")
        try check(usableLocation(age: 900) && !usableLocation(age: 901), "Weather location must allow up to15 minutes and reject older positions")
        try check(!usableLocation(age: -61) && usableLocation(age: -30), "Location timestamp must reject future fixes beyond clock tolerance")
        try check(!usableLocation(age: 0, accuracy: -1) && !usableLocation(age: 0, accuracy: .infinity), "Invalid or nonfinite location accuracy must be rejected")
        try check(!usableLocation(age: 0, latitude: .nan) && !usableLocation(age: 0, longitude: .infinity), "Nonfinite coordinates must never enter weather requests")
        try check(!usableLocation(age: 0, latitude: 91) && !usableLocation(age: 0, longitude: -181), "Out-of-range coordinates must be rejected")
        try check(NightWeatherLocationPolicy.isTransient(NSError(domain: kCLErrorDomain, code: CLError.Code.locationUnknown.rawValue)), "A temporary locationUnknown error must retain its retry budget")
        try check(!NightWeatherLocationPolicy.isTransient(NSError(domain: kCLErrorDomain, code: CLError.Code.denied.rawValue)), "Denied access must not enter a location retry loop")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
        }
        let beforeDST = date(2026, 3, 7, 23, 30)
        let nextMidnight = date(2026, 3, 8)
        let afterDST = date(2026, 3, 9)
        try check(afterDST.timeIntervalSince(nextMidnight) == 23 * 3600, "DST test fixture must cover a 23-hour all-day event")
        let ended = NightCalendarEvent(id: "ended", title: "Already ended", start: date(2026, 3, 6), end: date(2026, 3, 7), isAllDay: true)
        let allDay = NightCalendarEvent(id: "all-day", title: "All day", start: nextMidnight, end: afterDST, isAllDay: true)
        let timed = NightCalendarEvent(id: "timed", title: "Meeting", start: date(2026, 3, 8, 9), end: date(2026, 3, 8, 10), isAllDay: false)
        let ongoing = NightCalendarEvent(id: "ongoing", title: "In progress", start: date(2026, 3, 7, 23), end: nextMidnight, isAllDay: false)
        let outside = NightCalendarEvent(id: "outside", title: "Later", start: date(2026, 3, 15), end: date(2026, 3, 16), isAllDay: true)
        let invalid = NightCalendarEvent(id: "invalid", title: "Invalid", start: afterDST, end: nextMidnight, isAllDay: false)
        let upcoming = NightCalendarEvent.upcoming([timed, allDay, ongoing, allDay, ended, outside, invalid], at: beforeDST, calendar: calendar)
        try check(upcoming.map(\.id) == ["ongoing", "timed", "all-day"], "Calendar must prioritize ordinary timed events, retain all-day context, deduplicate, and remove ended/outside/invalid items")
        try check(NightCalendarEvent.upcoming([allDay], at: afterDST, calendar: calendar).isEmpty, "An all-day event must disappear at its exclusive local end, including DST")
        try check(NightCalendarEvent.upcoming([allDay, timed], at: beforeDST, calendar: calendar, limit: 1).count == 1, "Calendar must respect its display limit")
        let calendarSnapshot = NightCalendarSnapshot(status: .ready, message: nil, events: upcoming, fetchedAt: now)
        try check(calendarSnapshot.isStale(at: now.addingTimeInterval(1801)), "Calendar freshness must expire independently of weather")

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("StarryNightInfoVerification-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = NightInfoStore(cacheURL: temporary.appendingPathComponent("Information.json"))
        try check(store.load() == nil, "Missing cache must not synthesize live information")
        let snapshot = NightInfoSnapshot(schemaVersion: 1, writtenAt: now, lastRefreshAttemptAt: now, weather: weather, calendar: calendarSnapshot)
        try store.save(snapshot)
        try check(store.load() == snapshot, "Snapshot must round-trip without losing timestamps/all-day dates or event titles")
        let attributes = try FileManager.default.attributesOfItem(atPath: store.cacheURL.path)
        try check((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600, "Cached calendar titles must be readable only by their owner")
        try check(!snapshot.needsRefresh(at: now.addingTimeInterval(899)) && snapshot.needsRefresh(at: now.addingTimeInterval(900)), "Hidden refresh must throttle attempts to 15 minutes")
        try check(snapshot.needsRefresh(at: now.addingTimeInterval(-600)), "Clock changes must not suppress refresh indefinitely")
        let badVersion = NightInfoSnapshot(schemaVersion: 999, writtenAt: now, lastRefreshAttemptAt: nil, weather: weather, calendar: calendarSnapshot)
        try store.save(badVersion)
        try check(store.load() == nil, "Unknown cache versions must fail safely")
        try Data("{partial".utf8).write(to: store.cacheURL)
        try check(store.load() == nil, "Corrupt cache must fail safely")
        print("Information data verification passed: \(assertions) assertions (weather parsing, privacy, freshness, calendar/DST boundaries, atomic cache).")
    }
}
