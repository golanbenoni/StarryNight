import AppKit
import CoreLocation
import EventKit
import Foundation

// This file is shared with the saver so it can read the cache. Only the companion
// application creates a service; the saver never requests personal-data access.
enum NightInfoStatus: String, Codable {
    case permissionRequired, denied, unavailable, loading, ready, stale
}

struct NightWeatherSnapshot: Codable, Equatable {
    var status: NightInfoStatus = .permissionRequired
    var message: String? = "Allow location in Starry Night"
    var locationName: String?
    var temperatureCelsius: Double?
    var weatherCode: Int?
    var isDay: Bool?
    var observedAt: Date?
    var fetchedAt: Date?

    var conditionDescription: String {
        switch weatherCode {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61, 63: return "Rain"
        case 65: return "Heavy rain"
        case 66, 67: return "Freezing rain"
        case 71, 73, 77: return "Snow"
        case 75: return "Heavy snow"
        case 80, 81: return "Rain showers"
        case 82: return "Heavy showers"
        case 85, 86: return "Snow showers"
        case 95, 97: return "Thunderstorms"
        case 96, 99: return "Thunderstorms with hail"
        default: return "Current conditions"
        }
    }

    var symbolName: String {
        switch weatherCode {
        case 0, 1: return isDay == false ? "moon.stars.fill" : "sun.max.fill"
        case 2: return isDay == false ? "cloud.moon.fill" : "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67, 80, 81, 82: return "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 97, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    func isStale(at date: Date = Date()) -> Bool {
        guard let fetchedAt = fetchedAt, let observedAt = observedAt else { return true }
        return status == .stale || date.timeIntervalSince(fetchedAt) > 3600 ||
            date.timeIntervalSince(observedAt) > 5400 || fetchedAt.timeIntervalSince(date) > 300
    }
}

struct NightCalendarEvent: Codable, Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool

    // EventKit represents all-day event ends as exclusive local dates. Compare
    // instants without adding 24 hours, which also works across DST transitions.
    static func upcoming(_ events: [NightCalendarEvent], at date: Date = Date(),
                         calendar: Calendar = .current, limit: Int = 5) -> [NightCalendarEvent] {
        guard limit > 0 else { return [] }
        let horizon = calendar.date(byAdding: .day, value: 7, to: date) ?? date.addingTimeInterval(7 * 86400)
        var seenInstances = Set<String>()
        var seenAllDay = Set<String>()
        let candidates = events.sorted {
            if $0.id != $1.id { return $0.id < $1.id }
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.end < $1.end
        }.filter { event in
            guard event.end >= event.start, event.start < horizon,
                  (event.end > date || (event.end == event.start && event.start >= date)) else { return false }
            guard seenInstances.insert("\(event.id)|\(event.start.timeIntervalSince1970)").inserted else { return false }
            if event.isAllDay {
                // The same holiday can be subscribed through several calendars.
                // Compare only identical labels and covered local dates; wording
                // variants remain distinct events rather than guessed matches.
                let title = event.title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
                let firstDay = calendar.startOfDay(for: event.start).timeIntervalSince1970
                let lastInstant = event.end > event.start ? event.end.addingTimeInterval(-0.001) : event.end
                let lastDay = calendar.startOfDay(for: lastInstant).timeIntervalSince1970
                guard seenAllDay.insert("\(title)|\(firstDay)|\(lastDay)").inserted else { return false }
            }
            return true
        }
        func chronological(_ a: NightCalendarEvent, _ b: NightCalendarEvent) -> Bool {
            if a.start != b.start { return a.start < b.start }
            if a.end != b.end { return a.end < b.end }
            return a.id < b.id
        }
        func isContext(_ event: NightCalendarEvent) -> Bool {
            // Out-of-office entries are often timed events lasting many days.
            // Use a local calendar day so a 23-hour DST day is still a day.
            let nextDay = calendar.date(byAdding: .day, value: 1, to: event.start)
                ?? event.start.addingTimeInterval(86400)
            return event.isAllDay || event.end >= nextDay
        }
        let timed = candidates.filter { !isContext($0) }.sorted(by: chronological)
        let context = candidates.filter(isContext)
        let currentContext = context.filter { $0.start <= date && $0.end > date }.sorted {
            // Today's context takes precedence over a week-long entry that
            // started earlier; a single context row leaves room for meetings.
            if $0.start != $1.start { return $0.start > $1.start }
            return chronological($0, $1)
        }.first
        let futureContext = context.filter { $0.start > date }.sorted(by: chronological)
        let preferredTimedCount = min(2, limit)
        var selected = Array(timed.prefix(preferredTimedCount))
        if selected.count < limit, let currentContext { selected.append(currentContext) }
        if selected.count < limit { selected.append(contentsOf: timed.dropFirst(preferredTimedCount).prefix(limit - selected.count)) }
        if selected.count < limit { selected.append(contentsOf: futureContext.prefix(limit - selected.count)) }
        return selected
    }
}

struct NightCalendarSnapshot: Codable, Equatable {
    var status: NightInfoStatus = .permissionRequired
    var message: String? = "Connect Calendar in Starry Night"
    var events: [NightCalendarEvent] = []
    var fetchedAt: Date?

    func isStale(at date: Date = Date()) -> Bool {
        guard let fetchedAt = fetchedAt else { return true }
        return status == .stale || date.timeIntervalSince(fetchedAt) > 1800 || fetchedAt.timeIntervalSince(date) > 300
    }
}

struct NightInfoSnapshot: Codable, Equatable {
    static let refreshInterval: TimeInterval = 15 * 60
    var schemaVersion = 1
    var writtenAt = Date()
    var lastRefreshAttemptAt: Date?
    var weather = NightWeatherSnapshot()
    var calendar = NightCalendarSnapshot()
    static var empty: NightInfoSnapshot { NightInfoSnapshot() }

    func needsRefresh(at date: Date = Date()) -> Bool {
        guard let attempted = lastRefreshAttemptAt else { return true }
        return date.timeIntervalSince(attempted) >= Self.refreshInterval || attempted.timeIntervalSince(date) > 300
    }
}

struct NightInfoStore {
    let cacheURL: URL

    func load() -> NightInfoSnapshot? {
        guard let values = try? cacheURL.resourceValues(forKeys: [.fileSizeKey]),
              (values.fileSize ?? Int.max) <= 262_144,
              let data = try? Data(contentsOf: cacheURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(NightInfoSnapshot.self, from: data),
              snapshot.schemaVersion == 1 else { return nil }
        return snapshot
    }

    func save(_ snapshot: NightInfoSnapshot) throws {
        let directory = cacheURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        // Atomic replacement prevents partially decoded information in the
        // separately sandboxed screen-saver process. Event titles stay local.
        try data.write(to: cacheURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path)
    }
}

enum NightWeatherError: Error { case invalidResponse }

enum NightWeatherLocationPolicy {
    // City weather does not need a navigation-grade fix. A recent cached city
    // position is useful while macOS obtains a fresh Wi-Fi location.
    static func isUsable(latitude: Double, longitude: Double, horizontalAccuracy: Double,
                         timestamp: Date, at date: Date = Date()) -> Bool {
        let age = date.timeIntervalSince(timestamp)
        return latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180 &&
            horizontalAccuracy.isFinite && horizontalAccuracy >= 0 && age.isFinite && (-60...900).contains(age)
    }

    static func isUsable(_ location: CLLocation, at date: Date = Date()) -> Bool {
        isUsable(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                 horizontalAccuracy: location.horizontalAccuracy, timestamp: location.timestamp, at: date)
    }

    static func isTransient(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == kCLErrorDomain && value.code == CLError.Code.locationUnknown.rawValue
    }
}

enum NightWeatherAPI {
    // Roughly a kilometre: the weather provider never receives precise position.
    static func roundedCoordinate(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    static func url(latitude: Double, longitude: Double) -> URL? {
        guard latitude.isFinite, longitude.isFinite, abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(roundedCoordinate(latitude))),
            URLQueryItem(name: "longitude", value: String(roundedCoordinate(longitude))),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "temperature_unit", value: "celsius"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "forecast_days", value: "1")
        ]
        return components.url
    }

    static func decode(_ data: Data, fetchedAt: Date, locationName: String? = nil) throws -> NightWeatherSnapshot {
        struct Response: Decodable {
            struct Current: Decodable {
                let time: Double
                let temperature_2m: Double
                let weather_code: Int
                let is_day: Int
            }
            struct Units: Decodable { let temperature_2m: String }
            let current: Current
            let current_units: Units
        }
        let value = try JSONDecoder().decode(Response.self, from: data)
        let current = value.current
        guard current.temperature_2m.isFinite, (-100...70).contains(current.temperature_2m),
              current.time.isFinite, (0...1).contains(current.is_day),
              value.current_units.temperature_2m == "°C",
              abs(fetchedAt.timeIntervalSince1970 - current.time) < 86400 else { throw NightWeatherError.invalidResponse }
        let observedAt = Date(timeIntervalSince1970: current.time)
        let delayed = fetchedAt.timeIntervalSince(observedAt) > 5400 || observedAt.timeIntervalSince(fetchedAt) > 300
        return NightWeatherSnapshot(status: delayed ? .stale : .ready,
                                    message: delayed ? "Weather update delayed" : nil,
                                    locationName: locationName, temperatureCelsius: current.temperature_2m,
                                    weatherCode: current.weather_code, isDay: current.is_day == 1,
                                    observedAt: observedAt, fetchedAt: fetchedAt)
    }
}

final class NightInfoService: NSObject, CLLocationManagerDelegate {
    private let store: NightInfoStore
    private let locationManager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private let eventStore = EKEventStore()
    private let session: URLSession
    private var timer: Timer?
    private var calendarObserver: NSObjectProtocol?
    private var task: URLSessionDataTask?
    private var timeout: DispatchWorkItem?
    private var authorizationTimeout: DispatchWorkItem?
    private var isRefreshing = false
    private var awaitingLocation = false
    private var usingContinuousLocation = false
    private var awaitingAuthorization = false
    private var initialAuthorizationResolved = false
    private var lastAuthorizationStatus: CLAuthorizationStatus?
    private var transaction = UUID()
    private var completions: [() -> Void] = []
    private var locationPermissionCompletions: [() -> Void] = []
    private var requestingLocationPermission = false
    private var pendingWeather: NightWeatherSnapshot?
    private var pendingCity: String?
    private var weatherFinished = false
    private var geocodeFinished = false
    private(set) var snapshot: NightInfoSnapshot
    var onUpdate: ((NightInfoSnapshot) -> Void)?
    var allowsPermissionRequests = false

    var settingsStatusText: String {
        let weather: String
        switch snapshot.weather.status {
        case .ready: weather = snapshot.weather.isStale() ? "Weather: last saved update" : "Weather: \(snapshot.weather.locationName ?? "local conditions")"
        case .stale: weather = "Weather: last saved update"
        case .loading: weather = "Weather: finding your location…"
        case .permissionRequired: weather = "Weather: location permission needed"
        case .denied: weather = "Weather: location access is off"
        case .unavailable: weather = "Weather: temporarily unavailable"
        }
        let calendar: String
        switch snapshot.calendar.status {
        case .ready: calendar = snapshot.calendar.isStale() ? "Calendar: last saved update" : "Calendar: connected"
        case .stale: calendar = "Calendar: last saved update"
        case .loading: calendar = "Calendar: updating…"
        case .permissionRequired: calendar = "Calendar: permission needed"
        case .denied: calendar = "Calendar: access is off"
        case .unavailable: calendar = "Calendar: temporarily unavailable"
        }
        return "\(weather). \(calendar). Event titles can appear while your Mac is locked."
    }

    init(store: NightInfoStore, session: URLSession = .shared) {
        self.store = store
        self.session = session
        snapshot = store.load() ?? .empty
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
        lastAuthorizationStatus = locationManager.authorizationStatus
        initialAuthorizationResolved = lastAuthorizationStatus != .notDetermined
    }

    // All service methods and callbacks are confined to the application's main
    // thread. Core Location also delivers delegates on this thread.
    func start() {
        precondition(Thread.isMainThread)
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: NightInfoSnapshot.refreshInterval, repeats: true) { [weak self] _ in
            self?.refreshAuthorized()
        }
        calendarObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged,
                                                                  object: eventStore, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.refreshCalendar()
            self.publish()
        }
        refreshAuthorized()
    }

    func stop() {
        precondition(Thread.isMainThread)
        timer?.invalidate(); timer = nil
        if let observer = calendarObserver { NotificationCenter.default.removeObserver(observer) }
        calendarObserver = nil
        task?.cancel(); task = nil
        timeout?.cancel(); timeout = nil
        authorizationTimeout?.cancel(); authorizationTimeout = nil
        geocoder.cancelGeocode()
        locationManager.stopUpdatingLocation()
        transaction = UUID()
        awaitingLocation = false
        usingContinuousLocation = false
        awaitingAuthorization = false
        if isRefreshing { finish() }
    }

    func refreshAuthorized(completion: (() -> Void)? = nil) {
        precondition(Thread.isMainThread)
        if let completion = completion { completions.append(completion) }
        guard !isRefreshing else { return }
        isRefreshing = true
        snapshot.lastRefreshAttemptAt = Date()
        refreshCalendar()
        continueWeatherRefresh()
    }

    private func continueWeatherRefresh(authorization: CLAuthorizationStatus? = nil) {
        guard isRefreshing else { return }
        switch authorization ?? locationManager.authorizationStatus {
        case .notDetermined:
            // A newly constructed manager can briefly report notDetermined
            // before its initial authorization delegate callback arrives. Let
            // that callback settle before a hidden helper exits or overwrites
            // a cache that was created with an existing grant.
            if !initialAuthorizationResolved {
                guard !awaitingAuthorization else { return }
                awaitingAuthorization = true
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self, self.awaitingAuthorization, self.isRefreshing else { return }
                    self.awaitingAuthorization = false
                    self.authorizationTimeout = nil
                    self.initialAuthorizationResolved = true
                    self.continueWeatherRefresh()
                }
                authorizationTimeout = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
                return
            }
            snapshot.weather = NightWeatherSnapshot()
            finish()
        case .denied, .restricted:
            snapshot.weather = NightWeatherSnapshot(status: .denied, message: "Location access is off in System Settings")
            finish()
        case .authorizedAlways, .authorizedWhenInUse:
            guard CLLocationManager.locationServicesEnabled() else {
                weatherFailed("Location Services is unavailable")
                return
            }
            if snapshot.weather.temperatureCelsius == nil {
                snapshot.weather.status = .loading
                snapshot.weather.message = "Finding local weather…"
            }
            publish()
            awaitingLocation = true
            usingContinuousLocation = false
            locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.awaitingLocation else { return }
                self.awaitingLocation = false
                self.usingContinuousLocation = false
                self.locationManager.stopUpdatingLocation()
                self.weatherFailed("Current location is unavailable")
            }
            timeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
            locationManager.requestLocation()
        @unknown default:
            snapshot.weather = NightWeatherSnapshot(status: .unavailable, message: "Location is unavailable")
            finish()
        }
    }

    // These two methods are intentionally foreground-only. start() and the
    // --refresh-info helper use existing authorization and never call them.
    func requestLocationAccess(completion: (() -> Void)? = nil) {
        precondition(Thread.isMainThread)
        guard allowsPermissionRequests, NSApp?.activationPolicy() == .regular else { completion?(); return }
        if locationManager.authorizationStatus == .notDetermined {
            requestingLocationPermission = true
            if let completion = completion { locationPermissionCompletions.append(completion) }
            locationManager.requestWhenInUseAuthorization()
        } else {
            refreshAuthorized(completion: completion)
        }
    }

    func requestCalendarAccess(completion: (() -> Void)? = nil) {
        precondition(Thread.isMainThread)
        guard allowsPermissionRequests, NSApp?.activationPolicy() == .regular else { completion?(); return }
        let handler: (Bool, Error?) -> Void = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self = self else { completion?(); return }
                self.eventStore.reset()
                self.refreshCalendar()
                self.publish()
                completion?()
            }
        }
        if #available(macOS 14.0, *) { eventStore.requestFullAccessToEvents(completion: handler) }
        else { eventStore.requestAccess(to: .event, completion: handler) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        let previousStatus = lastAuthorizationStatus
        lastAuthorizationStatus = status
        guard status != .notDetermined else { return }
        initialAuthorizationResolved = true
        authorizationTimeout?.cancel(); authorizationTimeout = nil
        if status == .denied || status == .restricted {
            // Remove the last location/weather immediately if access is revoked
            // while the companion is running, rather than retaining it as stale.
            task?.cancel(); task = nil
            timeout?.cancel(); timeout = nil
            geocoder.cancelGeocode()
            locationManager.stopUpdatingLocation()
            transaction = UUID()
            awaitingLocation = false
            usingContinuousLocation = false
            awaitingAuthorization = false
            snapshot.weather = NightWeatherSnapshot(status: .denied, message: "Location access is off in System Settings")
            let callbacks = locationPermissionCompletions
            locationPermissionCompletions.removeAll()
            requestingLocationPermission = false
            if isRefreshing { finish() } else { publish() }
            callbacks.forEach { $0() }
            return
        }
        let wasRequestingPermission = requestingLocationPermission
        requestingLocationPermission = false
        let callbacks = locationPermissionCompletions
        locationPermissionCompletions.removeAll()
        if awaitingAuthorization, isRefreshing {
            awaitingAuthorization = false
            completions.append(contentsOf: callbacks)
            continueWeatherRefresh(authorization: status)
        } else if wasRequestingPermission {
            refreshAuthorized { callbacks.forEach { $0() } }
        } else if timer != nil, !isRefreshing, previousStatus != .authorizedAlways {
            // Also handle an initial/re-enabled grant when no permission button
            // was involved. An in-flight refresh already owns the one request.
            refreshAuthorized()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard awaitingLocation else { return }
        guard let location = locations.last(where: { NightWeatherLocationPolicy.isUsable($0) }) else {
            // The first callback can contain an older cached coarse fix. Keep
            // the original timeout budget while asking Wi-Fi for a fresh fix.
            beginFreshLocationUpdates()
            return
        }
        awaitingLocation = false
        usingContinuousLocation = false
        timeout?.cancel(); timeout = nil
        locationManager.stopUpdatingLocation()
        fetchWeather(at: location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard awaitingLocation else { return }
        if NightWeatherLocationPolicy.isTransient(error) {
            beginFreshLocationUpdates()
            return
        }
        awaitingLocation = false
        usingContinuousLocation = false
        timeout?.cancel(); timeout = nil
        locationManager.stopUpdatingLocation()
        weatherFailed("Current location is unavailable")
    }

    private func beginFreshLocationUpdates() {
        guard awaitingLocation, !usingContinuousLocation else { return }
        usingContinuousLocation = true
        locationManager.stopUpdatingLocation()
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        locationManager.startUpdatingLocation()
    }

    private func fetchWeather(at location: CLLocation) {
        transaction = UUID()
        let identifier = transaction
        pendingWeather = nil; pendingCity = nil
        weatherFinished = false; geocodeFinished = false
        let coarseLocation = CLLocation(latitude: NightWeatherAPI.roundedCoordinate(location.coordinate.latitude),
                                        longitude: NightWeatherAPI.roundedCoordinate(location.coordinate.longitude))
        guard let url = NightWeatherAPI.url(latitude: coarseLocation.coordinate.latitude,
                                           longitude: coarseLocation.coordinate.longitude) else {
            weatherFailed("Weather location is unavailable")
            return
        }
        // Only the coarsened location goes to Apple for a city name and to
        // Open-Meteo for weather. Calendar content never enters either request.
        geocoder.reverseGeocodeLocation(coarseLocation) { [weak self] placemarks, _ in
            DispatchQueue.main.async {
                guard let self = self, self.transaction == identifier, !self.geocodeFinished else { return }
                let placemark = placemarks?.first
                self.pendingCity = placemark?.locality ?? placemark?.subAdministrativeArea ?? placemark?.administrativeArea
                self.geocodeFinished = true
                self.completeWeatherIfReady()
            }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.transaction == identifier, !self.geocodeFinished else { return }
            self.geocodeFinished = true
            self.geocoder.cancelGeocode()
            self.completeWeatherIfReady()
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        task = session.dataTask(with: request) { [weak self] data, response, _ in
            DispatchQueue.main.async {
                guard let self = self, self.transaction == identifier else { return }
                if let response = response as? HTTPURLResponse, response.statusCode == 200, let data = data,
                   data.count <= 262_144 {
                    self.pendingWeather = try? NightWeatherAPI.decode(data, fetchedAt: Date())
                }
                self.weatherFinished = true
                self.completeWeatherIfReady()
            }
        }
        task?.resume()
    }

    private func completeWeatherIfReady() {
        guard weatherFinished, geocodeFinished else { return }
        timeout?.cancel(); timeout = nil
        task = nil
        if var weather = pendingWeather {
            weather.locationName = pendingCity ?? "Local weather"
            snapshot.weather = weather
            finish()
        } else {
            weatherFailed("Weather unavailable • check your connection")
        }
    }

    private func weatherFailed(_ message: String) {
        if snapshot.weather.temperatureCelsius != nil {
            snapshot.weather.status = .stale
            snapshot.weather.message = "Last update • \(message)"
        } else {
            snapshot.weather = NightWeatherSnapshot(status: .unavailable, message: message)
        }
        finish()
    }

    private func refreshCalendar() {
        let status = EKEventStore.authorizationStatus(for: .event)
        let authorized: Bool
        if #available(macOS 14.0, *) { authorized = status == .fullAccess }
        else { authorized = status == .authorized }
        guard authorized else {
            let requiresPermission = status == .notDetermined
            snapshot.calendar = NightCalendarSnapshot(status: requiresPermission ? .permissionRequired : .denied,
                message: requiresPermission ? "Connect Calendar in Starry Night" : "Calendar access is off in System Settings")
            return
        }
        let now = Date()
        let horizon = Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now.addingTimeInterval(7 * 86400)
        let predicate = eventStore.predicateForEvents(withStart: now, end: horizon, calendars: nil)
        let events = eventStore.events(matching: predicate).filter { event in
            event.status != .canceled && !(event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
        }.compactMap { event -> NightCalendarEvent? in
            guard let start = event.startDate, let end = event.endDate else { return nil }
            let title = (event.title ?? "Event").components(separatedBy: .controlCharacters).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return NightCalendarEvent(id: event.eventIdentifier ?? "\(start.timeIntervalSince1970)",
                                      title: title.isEmpty ? "Event" : String(title.prefix(180)),
                                      start: start, end: end, isAllDay: event.isAllDay)
        }
        snapshot.calendar = NightCalendarSnapshot(status: .ready, message: nil,
            events: NightCalendarEvent.upcoming(events, at: now), fetchedAt: now)
    }

    private func publish() {
        snapshot.writtenAt = Date()
        do { try store.save(snapshot) }
        catch {
            // Do not log locations or event titles. The companion UI can show
            // this message while keeping the last complete cache on disk.
            if snapshot.calendar.status == .ready { snapshot.calendar.message = "Unable to save information for the screen saver" }
        }
        onUpdate?(snapshot)
    }

    private func finish() {
        authorizationTimeout?.cancel(); authorizationTimeout = nil
        awaitingAuthorization = false
        publish()
        isRefreshing = false
        let callbacks = completions
        completions.removeAll()
        callbacks.forEach { $0() }
    }
}
