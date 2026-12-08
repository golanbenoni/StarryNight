import AppKit
import Foundation

/// Explicit diagnostics using temporary state. Never changes saved preferences.
@main
enum VerifyMultiDisplay {
    static func main() throws {
        let args = CommandLine.arguments
        if args.count == 5, args[1] == "--join" {
            let store = NightPresentationLeaseStore(url: URL(fileURLWithPath: args[2]))
            let participant = args[3] == "process" ? "\(ProcessInfo.processInfo.processIdentifier):test" : args[3]
            print(try store.join(id: participant, at: Double(args[4]) ?? ProcessInfo.processInfo.systemUptime))
            return
        }
        var checks = 0
        func require(_ condition: @autoclosure () -> Bool, _ message: String) {
            guard condition() else { fputs("FAIL: \(message)\n", stderr); exit(1) }
            checks += 1
        }
        let sizes: [(CGSize, CGFloat, CGSize)] = [
            (CGSize(width: 1512, height: 993), 2, CGSize(width: 3024, height: 1986)),
            (CGSize(width: 1920, height: 1080), 2, CGSize(width: 3840, height: 2160)),
            (CGSize(width: 5120, height: 1440), 1, CGSize(width: 5120, height: 1440)),
            (CGSize(width: 1080, height: 1920), 1, CGSize(width: 1080, height: 1920)),
            (CGSize(width: 1536, height: 864), 1.25, CGSize(width: 1920, height: 1080))
        ]
        for (points, scale, pixels) in sizes {
            require(NightDisplayTopology.drawableSize(points: points, scale: scale) == pixels,
                    "Each landscape, portrait and mixed-scale display retains its own pixel size")
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("StarryNight-MultiDisplay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let url = temporary.appendingPathComponent("session.json")
        let a = NightPresentationLeaseStore(url: url)
        let b = NightPresentationLeaseStore(url: url)
        let first = try a.join(id: "display-A", at: 100)
        let second = try b.join(id: "display-B", at: 102)
        require(first == second, "Staggered display starts share the same story epoch")
        try a.heartbeat(id: "display-A", at: 106)
        try b.leave(id: "display-B", at: 107)
        let replacement = try b.join(id: "replacement-display", at: 110)
        require(replacement == first,
                "Hot-plugged display joins the still-active session")
        try a.leave(id: "display-A", at: 111)
        try b.leave(id: "replacement-display", at: 111)
        let next = try a.join(id: "new-session", at: 112)
        require(next == 112,
                "Leaving every display resets the next session")
        let recovered = try b.join(id: "after-crash", at: 130)
        require(recovered == 130,
                "Expired processes cannot resume an old session")
        let rebooted = try a.join(id: "after-reboot", at: 2)
        require(rebooted == 2,
                "A monotonic clock reset discards leases from the previous boot")

        // Race separate processes against one file. A per-process static lock
        // would pass sequential tests while splitting actual saver hosts.
        let raceURL = temporary.appendingPathComponent("concurrent-session.json")
        var children: [(Process, Pipe)] = []
        for index in 0..<8 {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: args[0]).standardizedFileURL
            process.arguments = ["--join", raceURL.path, "screen-\(index)", "current"]
            process.standardOutput = pipe
            try process.run()
            children.append((process, pipe))
        }
        var epochs = Set<Double>()
        for (process, pipe) in children {
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            require(process.terminationStatus == 0, "Concurrent host process joins successfully")
            if let value = Double((String(data: output, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) {
                epochs.insert(value)
            }
        }
        require(epochs.count == 1, "Concurrent processes agree on one session epoch")

        let crashURL = temporary.appendingPathComponent("crashed-host.json")
        let crashed = Process(), crashOutput = Pipe()
        crashed.executableURL = URL(fileURLWithPath: args[0]).standardizedFileURL
        crashed.arguments = ["--join", crashURL.path, "process", "400"]
        crashed.standardOutput = crashOutput
        try crashed.run()
        _ = crashOutput.fileHandleForReading.readDataToEndOfFile()
        crashed.waitUntilExit()
        let crashRecovery = try NightPresentationLeaseStore(url: crashURL).join(id: "replacement", at: 401)
        require(crashed.terminationStatus == 0 && crashRecovery == 401,
                "A host exiting without cleanup cannot lend its dimming clock to the next launch")
        print("Passed \(checks) multi-display pixel, lifecycle, hot-plug and cross-process synchronization checks.")
    }
}
