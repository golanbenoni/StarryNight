import Foundation
import ScreenSaver
import Darwin

enum NightScene: Int, CaseIterable {
    case alpine = 0, dunes = 1, coast = 2, legacy = 3, modernCity = 4, starship = 5, prancingPony = 6, narnia = 7, backToTheFuture = 8
    var title: String {
        switch self { case .alpine: return "Alpine Lake"; case .dunes: return "Desert Dunes"; case .coast: return "Moonlit Coast"; case .legacy: return "Legacy Starry Night"; case .modernCity: return "Starlight City"; case .starship: return "Starship · TNG"; case .prancingPony: return "The Prancing Pony"; case .narnia: return "Narnia · Lantern Waste"; case .backToTheFuture: return "Back to the Future" }
    }
    var subtitle: String {
        switch self { case .alpine: return "Aurora over still water"; case .dunes: return "An ocean of sand and stars"; case .coast: return "Silver light on the open sea"; case .legacy: return "The original city of lights"; case .modernCity: return "From sunrise to city lights"; case .starship: return "A Galaxy-class warp voyage"; case .prancingPony: return "A cinematic journey through Bree"; case .narnia: return "Snowfall beneath the lamppost"; case .backToTheFuture: return "Lightning over Hill Valley" }
    }
    var symbol: String {
        switch self { case .alpine: return "mountain.2.fill"; case .dunes: return "sun.haze.fill"; case .coast: return "water.waves"; case .legacy: return "building.2.fill"; case .modernCity: return "building.2.crop.circle"; case .starship: return "sparkles"; case .prancingPony: return "cloud.rain.fill"; case .narnia: return "snowflake"; case .backToTheFuture: return "bolt.fill" }
    }

    var densityControlTitle: String {
        switch self {
        case .prancingPony, .backToTheFuture: return "Rain"
        case .narnia: return "Snowfall"
        default: return "Stars"
        }
    }

    var densityControlHelp: String {
        switch self {
        case .prancingPony, .backToTheFuture: return "Adjust the rainfall"
        case .narnia: return "Adjust the snowfall"
        default: return "Adjust the star field"
        }
    }

    var supportsAurora: Bool { self == .alpine }
    var supportsMeteors: Bool { self != .legacy && self != .starship && self != .prancingPony && self != .narnia && self != .backToTheFuture }
}

// The companion and macOS's legacy saver run in different preference sandboxes.
// The host permits read-only access to the user's files, so the companion publishes
// snapshots there. Options publish to the host’s own writable container.
// The host reads the newest complete snapshot; Done also sends changes to the
// companion through its registered URL, avoiding access to other apps’ containers.
enum NightSharedStorage {
    static let userHomeURL: URL = {
        if let path = getpwuid(getuid())?.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }()

    static var userApplicationSupportURL: URL {
        userHomeURL.appendingPathComponent("Library/Application Support/Starry Night", isDirectory: true)
    }

    static var infoSnapshotURL: URL {
        userApplicationSupportURL.appendingPathComponent("Information.json")
    }

    private static var localApplicationSupportURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Starry Night", isDirectory: true)
    }

    static var usesSandboxStorage: Bool {
        localApplicationSupportURL.standardizedFileURL != userApplicationSupportURL.standardizedFileURL
    }

    static var writablePreferencesURL: URL {
        localApplicationSupportURL.appendingPathComponent("Preferences.plist")
    }

    static var preferenceSnapshotURLs: [URL] {
        let urls = [userApplicationSupportURL.appendingPathComponent("Preferences.plist"),
                    writablePreferencesURL]
        return Array(Set(urls))
    }

    static var legacyPreferenceURLs: [URL] {
        let directory = userHomeURL.appendingPathComponent("Library/Preferences/ByHost", isDirectory: true)
        let prefix = NightPreferences.domain + "."
        return ((try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter {
            // Only this module's ByHost plist, never review/test suites.
            $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "plist" &&
                UUID(uuidString: String($0.deletingPathExtension().lastPathComponent.dropFirst(prefix.count))) != nil
        }
    }
}

struct NightPreferences: Equatable {
    var scene: Int = 0
    var speed: Float = 1
    var starDensity: Float = 0.8
    var brightness: Float = 1
    var meteors: Bool = true
    var aurora: Float = 0.8
    var preferredFPS: Int = 60
    var displayCare: Bool = true
    var rotateScenes: Bool = true
    var fadeToBlack: Bool = true
    var showClock: Bool = true
    var showWeather: Bool = true
    var showCalendar: Bool = true

    static let domain = "com.benoni.starrynight"

    private static var defaults: UserDefaults? {
        ScreenSaverDefaults(forModuleWithName: domain) ?? UserDefaults(suiteName: domain)
    }

    private static func finite(_ number: Float, fallback: Float, lower: Float, upper: Float) -> Float {
        number.isFinite ? min(upper, max(lower, number)) : fallback
    }

    private static func decode(_ values: [String: Any]) -> NightPreferences {
        var value = NightPreferences()
        if let number = values["scene"] as? NSNumber { value.scene = min(NightScene.allCases.count - 1, max(0, number.intValue)) }
        if let number = values["speed"] as? NSNumber { value.speed = finite(number.floatValue, fallback: value.speed, lower: 0.25, upper: 2) }
        if let number = values["starDensity"] as? NSNumber { value.starDensity = finite(number.floatValue, fallback: value.starDensity, lower: 0.25, upper: 1) }
        if let number = values["brightness"] as? NSNumber { value.brightness = finite(number.floatValue, fallback: value.brightness, lower: 0.5, upper: 1.5) }
        if let flag = values["meteors"] as? Bool { value.meteors = flag }
        if let number = values["aurora"] as? NSNumber { value.aurora = finite(number.floatValue, fallback: value.aurora, lower: 0, upper: 1) }
        if let number = values["preferredFPS"] as? NSNumber { value.preferredFPS = number.intValue == 30 ? 30 : 60 }
        if let flag = values["displayCare"] as? Bool { value.displayCare = flag }
        if let flag = values["rotateScenes"] as? Bool { value.rotateScenes = flag }
        if let flag = values["fadeToBlack"] as? Bool { value.fadeToBlack = flag }
        if let flag = values["showClock"] as? Bool { value.showClock = flag }
        if let flag = values["showWeather"] as? Bool { value.showWeather = flag }
        if let flag = values["showCalendar"] as? Bool { value.showCalendar = flag }
        return value
    }

    private var values: [String: Any] {
        ["scene": scene, "speed": speed, "starDensity": starDensity,
         "brightness": brightness, "meteors": meteors, "aurora": aurora,
         "preferredFPS": preferredFPS, "displayCare": displayCare,
         "rotateScenes": rotateScenes, "fadeToBlack": fadeToBlack,
         "showClock": showClock, "showWeather": showWeather, "showCalendar": showCalendar]
    }

    static func load() -> NightPreferences {
        load(defaults: defaults, snapshotURLs: NightSharedStorage.preferenceSnapshotURLs,
             legacyURLs: NightSharedStorage.legacyPreferenceURLs)
    }

    // Explicit stores also let verification exercise sandbox sharing without touching
    // the user's preferences or changing the scene selected in System Settings.
    static func load(defaults: UserDefaults?, snapshotURLs: [URL], legacyURLs: [URL] = []) -> NightPreferences {
        let snapshots: [(Date, [String: Any])] = snapshotURLs.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let envelope = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  envelope["format"] as? Int == 1,
                  let savedAt = envelope["savedAt"] as? Date,
                  let values = envelope["values"] as? [String: Any],
                  values["scene"] is NSNumber else { return nil }
            return (savedAt, values)
        }
        if let newest = snapshots.max(by: { $0.0 < $1.0 }) { return decode(newest.1) }

        // Import settings made by earlier companion versions. Reading the real user's
        // ByHost file avoids the host's separate, initially empty ScreenSaverDefaults.
        let legacy: [(Date, [String: Any])] = legacyURLs.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  values["scene"] is NSNumber else { return nil }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (modified, values)
        }
        if let newest = legacy.max(by: { $0.0 < $1.0 }) { return decode(newest.1) }
        return decode(defaults?.dictionaryRepresentation() ?? [:])
    }

    var bridgeURL: URL? {
        var components = URLComponents()
        components.scheme = "starrynight"
        components.host = "preferences"
        components.queryItems = values.keys.sorted().map { key in
            URLQueryItem(name: key, value: (values[key] as? NSNumber)?.stringValue)
        }
        return components.url
    }

    static func fromBridgeURL(_ url: URL) -> NightPreferences? {
        guard url.absoluteString.count < 8192,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "starrynight",
              components.host?.lowercased() == "preferences",
              components.path.isEmpty || components.path == "/" else { return nil }
        var values: [String: Any] = [:]
        let booleans: Set<String> = ["meteors", "displayCare", "rotateScenes", "fadeToBlack",
                                     "showClock", "showWeather", "showCalendar"]
        let numbers: Set<String> = ["scene", "speed", "starDensity", "brightness", "aurora", "preferredFPS"]
        for item in components.queryItems ?? [] {
            guard values[item.name] == nil, let text = item.value else { return nil }
            if booleans.contains(item.name) {
                guard text == "0" || text == "1" else { return nil }
                values[item.name] = (text == "1")
            } else if numbers.contains(item.name) {
                guard let number = Double(text), number.isFinite else { return nil }
                values[item.name] = NSNumber(value: number)
            }
        }
        guard values["scene"] != nil else { return nil }
        return decode(values)
    }

    func save() {
        save(defaults: Self.defaults, snapshotURL: NightSharedStorage.writablePreferencesURL)
    }

    func save(defaults: UserDefaults?, snapshotURL: URL) {
        // Keep ScreenSaverDefaults for older hosts and migrate seamlessly forward.
        for (key, value) in values { defaults?.set(value, forKey: key) }
        defaults?.synchronize()
        do {
            let directory = snapshotURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let data = try PropertyListSerialization.data(fromPropertyList:
                ["format": 1, "savedAt": Date(), "values": values], format: .binary, options: 0)
            try data.write(to: snapshotURL, options: .atomic)
        } catch {
            NSLog("Starry Night: could not publish settings snapshot: %@", error.localizedDescription)
        }
    }
}
