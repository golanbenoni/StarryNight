import AppKit
import Darwin
import QuartzCore

enum NightDisplayTopology {
    /// Backing pixels belong to the target view's screen, never the main screen.
    static func drawableSize(points: CGSize, scale: CGFloat) -> CGSize {
        let factor = scale.isFinite && scale > 0 ? scale : 1
        return CGSize(width: max(1, (max(0, points.width) * factor).rounded()),
                      height: max(1, (max(0, points.height) * factor).rounded()))
    }

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Mirrored displays share one desktop surface. Do not cover it twice.
    static var independentScreens: [NSScreen] {
        var seen = Set<CGDirectDisplayID>()
        return NSScreen.screens.filter { screen in
            guard let id = displayID(for: screen) else { return true }
            let mirror = CGDisplayMirrorsDisplay(id)
            return seen.insert(mirror == kCGNullDirectDisplay ? id : mirror).inserted
        }
    }
}

/// Native screen-saver hosts can use a separate process for each monitor.
/// A lease shares only an uptime epoch and random participant IDs, no user data.
/// flock keeps simultaneous starts atomic; no file operations occur in draw().
struct NightPresentationLeaseStore {
    let url: URL
    let timeout: TimeInterval

    init(url: URL, timeout: TimeInterval = 8) { self.url = url; self.timeout = timeout }

    private struct State: Codable {
        var epoch: TimeInterval
        var participants: [String: TimeInterval]
    }

    func join(id: String, at now: TimeInterval) throws -> TimeInterval {
        try update(at: now) { state in
            state.participants[id] = max(state.participants[id] ?? now, now)
            return state.epoch
        }
    }

    func heartbeat(id: String, at now: TimeInterval) throws {
        _ = try update(at: now) { state in state.participants[id] = max(state.participants[id] ?? now, now) }
    }

    func leave(id: String, at now: TimeInterval) throws {
        _ = try update(at: now) { state in state.participants.removeValue(forKey: id) }
    }

    private func update<T>(at now: TimeInterval, _ change: (inout State) -> T) throws -> T {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { flock(descriptor, LOCK_UN) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        let data = try handle.readToEnd() ?? Data()
        var state = (try? JSONDecoder().decode(State.self, from: data)) ?? State(epoch: now, participants: [:])
        state.participants = state.participants.filter { id, seen in
            // A process samples uptime before waiting for the lock; another
            // process can publish a slightly newer sample before it gets here.
            guard abs(now - seen) < timeout else { return false }
            // A crashed host must not lend a previous session's dim/black clock
            // to a fresh launch, even within the short heartbeat grace period.
            if let separator = id.firstIndex(of: ":"), let pid = pid_t(id[..<separator]) {
                return kill(pid, 0) == 0 || errno == EPERM
            }
            return true
        }
        if state.participants.isEmpty || !state.epoch.isFinite || now + timeout < state.epoch {
            state = State(epoch: now, participants: [:])
        }
        let result = change(&state)
        let encoded = try JSONEncoder().encode(state)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: encoded)
        try handle.truncate(atOffset: UInt64(encoded.count))
        return result
    }
}

final class NightSaverPresentationSession {
    private let participant = "\(getpid()):\(UUID().uuidString)"
    private var active = false
    private var epoch: TimeInterval?
    private let store: NightPresentationLeaseStore = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return NightPresentationLeaseStore(url: support.appendingPathComponent("Starry Night/PresentationSession.json"))
    }()

    func start(at now: TimeInterval = CACurrentMediaTime()) -> TimeInterval {
        if active, let epoch { return epoch }
        active = true
        let value = (try? store.join(id: participant, at: now)) ?? now
        epoch = value
        return value
    }

    func heartbeat(at now: TimeInterval = CACurrentMediaTime()) {
        guard active else { return }
        try? store.heartbeat(id: participant, at: now)
    }

    func stop(at now: TimeInterval = CACurrentMediaTime()) {
        guard active else { return }
        active = false
        epoch = nil
        try? store.leave(id: participant, at: now)
    }

    deinit { stop() }
}
