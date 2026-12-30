import Foundation

/// Curated AutoEQ-style headphone correction presets, loudness leveling math,
/// equal-power crossfade curves, and Smart Shuffle (unplayed-priority) state.
public struct AutoEqPreset: Identifiable, Codable, Equatable {
    public let id: String
    public let name: String
    public let gainsDb10Band: [Float] // 32, 64, 125, 250, 500, 1k, 2k, 4k, 8k, 16k Hz

    public static let builtIn: [AutoEqPreset] = [
        AutoEqPreset(id: "flat", name: "Reference Flat", gainsDb10Band: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        AutoEqPreset(id: "airpods_pro_2", name: "AirPods Pro 2 (Harman)", gainsDb10Band: [1.5, 1.0, 0.0, -1.0, -0.5, 0.5, 1.5, 1.0, 0.0, -0.5]),
        AutoEqPreset(id: "sony_xm5", name: "Sony WH-1000XM5 (Balanced)", gainsDb10Band: [-2.5, -3.0, -2.0, 0.0, 1.0, 1.5, 2.0, 1.5, 0.5, 0.0]),
        AutoEqPreset(id: "sony_xm4", name: "Sony WH-1000XM4 (Balanced)", gainsDb10Band: [-3.0, -3.5, -2.5, 0.0, 1.2, 1.8, 2.2, 1.8, 0.8, 0.0]),
        AutoEqPreset(id: "vocal_clarity", name: "Vocal Clarity", gainsDb10Band: [-1.5, -1.0, -0.5, 0.5, 1.5, 2.5, 3.0, 2.0, 1.0, 0.5]),
        AutoEqPreset(id: "late_night", name: "Late Night Warm", gainsDb10Band: [2.0, 1.5, 0.8, 0.2, 0.0, -0.5, -1.2, -1.8, -2.0, -2.2]),
    ]
}

public enum AudioDspMath {
    /// Converts InnerTube / ReplayGain loudnessDb into a safe linear gain factor clamped to [0.25, 1.75].
    public static func linearGain(fromLoudnessDb db: Double?, targetDb: Double = -14.0) -> Float {
        guard let db = db, db.isFinite else { return 1.0 }
        let delta = max(-12.0, min(5.0, targetDb - db))
        let gain = pow(10.0, delta / 20.0)
        return Float(max(0.25, min(1.75, gain)))
    }

    /// Equal-power crossfade pair (outgoing, incoming) for normalized progress t in [0, 1].
    public static func equalPowerFade(progress t: Double) -> (outgoing: Float, incoming: Float) {
        let clamped = max(0.0, min(1.0, t))
        let angle = clamped * (.pi / 2.0)
        return (Float(cos(angle)), Float(sin(angle)))
    }
}

/// Session tracker ensuring Shuffle plays every item in a queue before repeating any track.
public final class SmartShuffleTracker {
    private var playedIds: Set<String> = []
    private let lock = NSLock()

    public init() {}

    public func markPlayed(_ trackId: String) {
        lock.lock(); defer { lock.unlock() }
        playedIds.insert(trackId)
    }

    public func reset() {
        lock.lock(); defer { lock.unlock() }
        playedIds.removeAll()
    }

    public func pickNextIndex(from trackIds: [String], excludingCurrent currentIndex: Int) -> Int? {
        guard !trackIds.isEmpty else { return nil }
        if trackIds.count == 1 { return 0 }
        lock.lock(); defer { lock.unlock() }

        let unplayed = trackIds.indices.filter { $0 != currentIndex && !playedIds.contains(trackIds[$0]) }
        if let pick = unplayed.randomElement() {
            playedIds.insert(trackIds[pick])
            return pick
        }
        playedIds.removeAll()
        if currentIndex >= 0 && currentIndex < trackIds.count {
            playedIds.insert(trackIds[currentIndex])
        }
        let pool = trackIds.indices.filter { $0 != currentIndex }
        if let pick = pool.randomElement() {
            playedIds.insert(trackIds[pick])
            return pick
        }
        return nil
    }
}
