import Foundation

// Exercises real file exchange between separate processes without reading or
// writing the user's defaults, settings snapshots, or selected screen saver.
@main
enum VerifyPreferences {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fputs("FAIL: \(message)\n", stderr); exit(1) }
    }

    static func quoted(_ path: String) -> String {
        "\"" + path.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func main() throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--host" {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            let app = directory.appendingPathComponent("app/Preferences.plist")
            let host = directory.appendingPathComponent("host/Preferences.plist")
            var value = NightPreferences.load(defaults: nil, snapshotURLs: [app, host])
            require(value.scene == 6 && !value.showCalendar, "restricted host reads companion settings")
            require(!FileManager.default.isWritableFile(atPath: app.path), "host cannot write companion snapshot")
            value.scene = NightScene.backToTheFuture.rawValue
            value.showWeather = false
            value.save(defaults: nil, snapshotURL: host)
            require(NightPreferences.load(defaults: nil, snapshotURLs: [app, host]) == value,
                    "host Options persist in writable sandbox")
            print("PASS restricted host reads companion and writes local settings")
            return
        }

        let directory = URL(fileURLWithPath: "/private/tmp/StarryNightPreferences-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stableScenes: [NightScene] = [.alpine, .dunes, .coast, .legacy, .modernCity, .starship, .prancingPony, .narnia, .backToTheFuture]
        require(NightScene.allCases == stableScenes && stableScenes.map(\.rawValue) == Array(0...8),
                "adding Back to the Future preserves every existing scene identifier and appends scene 8")
        require(NightScene.backToTheFuture.title == "Back to the Future" && !NightScene.backToTheFuture.subtitle.isEmpty && !NightScene.backToTheFuture.symbol.isEmpty,
                "the ninth scene has complete picker metadata")
        require(NightScene.narnia.densityControlTitle == "Snowfall" && NightScene.prancingPony.densityControlTitle == "Rain"
                && NightScene.backToTheFuture.densityControlTitle == "Rain"
                && NightScene.alpine.densityControlTitle == "Stars", "density control names reflect the scene")
        require(!NightScene.narnia.supportsAurora && !NightScene.narnia.supportsMeteors && NightScene.alpine.supportsAurora,
                "Narnia disables unsupported aurora and meteor controls")
        require(!NightScene.backToTheFuture.supportsAurora && !NightScene.backToTheFuture.supportsMeteors,
                "Back to the Future disables unsupported aurora and meteor controls")
        for scene in stableScenes {
            var preference = NightPreferences()
            preference.scene = scene.rawValue
            require(preference.bridgeURL.flatMap(NightPreferences.fromBridgeURL) == preference,
                    "every old and new scene survives the companion URL bridge")
        }
        let high = NightPreferences.fromBridgeURL(URL(string: "starrynight://preferences?scene=999&starDensity=99")!)
        let low = NightPreferences.fromBridgeURL(URL(string: "starrynight://preferences?scene=-1&starDensity=-99")!)
        require(high?.scene == 8 && high?.starDensity == 1 && low?.scene == 0 && low?.starDensity == 0.25,
                "unknown scene IDs and precipitation density clamp to supported limits")
        let app = directory.appendingPathComponent("app/Preferences.plist")
        let host = directory.appendingPathComponent("host/Preferences.plist")
        try FileManager.default.createDirectory(at: host.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacy = directory.appendingPathComponent("legacy.plist")
        let old: [String: Any] = ["scene": 6, "speed": 99, "displayCare": true]
        try PropertyListSerialization.data(fromPropertyList: old, format: .binary, options: 0).write(to: legacy)
        let migrated = NightPreferences.load(defaults: nil, snapshotURLs: [], legacyURLs: [legacy])
        require(migrated.scene == 6 && migrated.speed == 2, "legacy Pony migration and range clamp")
        require(migrated.showClock && migrated.showWeather && migrated.showCalendar,
                "old settings enable new information defaults")
        var value = migrated
        value.showCalendar = false
        value.save(defaults: nil, snapshotURL: app)
        require(NightPreferences.load(defaults: nil, snapshotURLs: [app]) == value, "snapshot round trip")
        let damaged = directory.appendingPathComponent("damaged.plist")
        try Data("interrupted write".utf8).write(to: damaged)
        require(NightPreferences.load(defaults: nil, snapshotURLs: [damaged, app]) == value,
                "incomplete snapshot does not discard good copy")
        require(value.bridgeURL.flatMap(NightPreferences.fromBridgeURL) == value, "URL bridge round trip")
        require(NightPreferences.fromBridgeURL(URL(string: "https://preferences?scene=0")!) == nil,
                "reject unrelated URL scheme")
        require(NightPreferences.fromBridgeURL(URL(string: "starrynight://preferences?scene=0&showClock=maybe")!) == nil,
                "reject invalid URL flags")
        print("PASS legacy migration, defaults, limits, atomic snapshots, corrupt-file fallback, URL bridge")

        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        // Foundation shortens /private/var to /var; sandbox profiles need the
        // filesystem path used by atomic writes in TemporaryItems.
        let temporaryPath = temporary.hasPrefix("/var/") ? "/private" + temporary : temporary
        let profile = """
        (version 1)(deny default)
        (allow process*)(allow sysctl-read)(allow system-info)
        (allow file-read*)(allow mach-lookup)(allow ipc-posix-shm-read-data)
        (allow file-write* (subpath \(quoted(host.deletingLastPathComponent().path)))
                          (subpath \(quoted(temporaryPath))))
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-p", profile, URL(fileURLWithPath: CommandLine.arguments[0]).path, "--host", directory.path]
        try process.run()
        process.waitUntilExit()
        require(process.terminationStatus == 0, "restricted host subprocess succeeds")
        let latest = NightPreferences.load(defaults: nil, snapshotURLs: [app, host])
        require(latest.scene == NightScene.backToTheFuture.rawValue && !latest.showWeather && !latest.showCalendar,
                "newer host settings preserve information choices")
        let bridged = latest.bridgeURL.flatMap(NightPreferences.fromBridgeURL)
        require(bridged == latest, "Done URL carries the complete new host settings")
        bridged?.save(defaults: nil, snapshotURL: app)
        require(NightPreferences.load(defaults: nil, snapshotURLs: [app]) == latest,
                "companion saves bridged options without accessing host container")
        print("PASS Done bridge publishes host settings back to the companion")
    }
}
