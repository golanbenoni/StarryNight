import Foundation

/// Output variation reduces prolonged fixed content; it cannot certify a panel
/// against burn-in. These intervals are product choices, not vendor guarantees.
enum NightDisplayCare {
    static let sceneInterval: Float = 600
    static let dimStarts: Float = 45
    static let dimEnds: Float = 180
    static let blackFadeStarts: Float = 1140
    static let blackAt: Float = 1200

    static func scene(selected: Int, elapsed: Float, enabled: Bool, rotate: Bool) -> Int {
        let count = NightScene.allCases.count
        let initial = min(count - 1, max(0, selected))
        guard enabled && rotate && elapsed.isFinite else { return initial }
        // Reduce before converting to Int so very long runs remain bounded.
        let step = Int(floor(max(0, elapsed) / sceneInterval).truncatingRemainder(dividingBy: Float(count)))
        return (initial + step) % count
    }

    static func flags(enabled: Bool, fadeToBlack: Bool) -> Float {
        enabled ? (fadeToBlack ? 3 : 1) : 0
    }

    static func apply(to uniforms: inout NightUniforms, preferences: NightPreferences,
                      presentation: Bool, elapsed: Float) {
        let enabled = preferences.displayCare && presentation
        let time = elapsed.isFinite ? max(0, elapsed) : 0
        uniforms.scene = UInt32(scene(selected: preferences.scene, elapsed: time,
                                      enabled: enabled, rotate: preferences.rotateScenes))
        uniforms.reserved0 = time
        uniforms.reserved1 = flags(enabled: enabled, fadeToBlack: preferences.fadeToBlack)
        uniforms.reserved2 = enabled && preferences.rotateScenes ? 1 : 0
    }
}

/// A monotonic active-presentation clock, separate from animation speed, frame
/// count, warp/time jumps and the city clock. Callers provide monotonic seconds.
struct NightDisplayCareClock {
    private var startedAt: Double?
    private var accumulated: Double = 0

    mutating func resume(at now: Double) {
        guard startedAt == nil, now.isFinite else { return }
        startedAt = now
    }

    mutating func pause(at now: Double) {
        guard let start = startedAt, now.isFinite else { return }
        accumulated += max(0, now - start)
        startedAt = nil
    }

    mutating func reset(at now: Double, running: Bool) {
        accumulated = 0
        startedAt = running && now.isFinite ? now : nil
    }

    func elapsed(at now: Double) -> Float {
        let running = startedAt.map { now.isFinite ? max(0, now - $0) : 0 } ?? 0
        return Float(min(Double(Float.greatestFiniteMagnitude), accumulated + running))
    }
}
