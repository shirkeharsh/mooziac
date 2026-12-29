import Foundation
import simd

// Cross-platform v2 movie script schema (1:1 with flashback_script.json).
// Single source of truth for macOS (Metal+AVAudioEngine), Android (AGSL+ExoPlayer), and Windows (Win2D+NAudio).

struct FlashbackScript: Codable {
    struct Meta: Codable {
        let version: String
        let id: String
        let title: String
        let edition: String
        let tunnelDurationMs: Double
        let breathDurationMs: Double
        let heroLockTimeMs: Double
        let masterDurationMs: Double
        let fpsHint: Int
        let defaultAspect: String
        let sampleRate: Double
        let notes: String?
    }

    struct Palette: Codable {
        let voidHex: String
        let inkHex: String
        let goldHex: String
        let accentHex: String
        let iceHex: String
        let flashHex: String
    }

    struct SlideSpec: Codable, Identifiable {
        let id: String
        let label: String
        let kicker: String
        let durationMs: Double
        let washCenterHex: String
        let washMidHex: String
        let washEdgeHex: String
        let washX: Float
        let washY: Float
        let trackIndex: Int
    }

    struct PassEvent: Codable, Identifiable {
        let id: String
        let slotIndex: Int
        let deck: String            // "A" or "B" overlapping dual-deck
        let startMs: Double
        let peakMs: Double
        let endMs: Double
        let panFrom: Float          // -1 (left ear) ... +1 (right ear)
        let panTo: Float
        let minCutoffHz: Float
        let peakCutoffHz: Float
        let endCutoffHz: Float
        let peakGain: Float
        let dopplerSemitones: Float
        let tx: Float               // Marvel tunnel plate X offset (px at 394pt width)
        let ty: Float               // Marvel tunnel plate Y offset (px)
        let rotYDeg: Float          // 3D perspective Y flipbook tilt
        let rotZDeg: Float          // subtle Z roll
    }

    struct SfxCue: Codable, Identifiable {
        let id: String
        let type: String
        let startMs: Double
        let endMs: Double
        let gain: Float
    }

    let meta: Meta
    let palette: Palette
    let slides: [SlideSpec]
    let passEvents: [PassEvent]
    let sfxCues: [SfxCue]

    static func load(from url: URL) throws -> FlashbackScript {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(FlashbackScript.self, from: data)
    }

    func isSilenceGap(atMs ms: Double) -> Bool {
        sfxCues.contains { $0.type == "silence_gate" && ms >= $0.startMs && ms < $0.endMs }
    }

    func evaluatePass(_ e: PassEvent, atMs ms: Double) -> PassSample? {
        guard ms >= e.startMs && ms <= e.endMs else { return nil }
        let isApproaching = ms <= e.peakMs
        let norm: Float
        let gain: Float
        let cutoffHz: Float
        let pan: Float
        let dopplerSemi: Float
        let progress = Float((ms - e.startMs) / max(1.0, e.endMs - e.startMs))

        if isApproaching {
            let u = Float((ms - e.startMs) / max(1.0, e.peakMs - e.startMs))
            let eased = pow(u, 1.55)
            norm = -1.0 + u
            gain = e.peakGain * eased
            cutoffHz = expMix(e.minCutoffHz, e.peakCutoffHz, pow(u, 1.2))
            pan = mix(e.panFrom, 0.0, pow(u, 1.15))
            dopplerSemi = e.dopplerSemitones * (1.0 - pow(u, 2.0) * 0.65)
        } else {
            let u = Float((ms - e.peakMs) / max(1.0, e.endMs - e.peakMs))
            let eased = pow(1.0 - u, 1.35)
            norm = u
            gain = e.peakGain * eased
            cutoffHz = expMix(e.peakCutoffHz, e.endCutoffHz, pow(u, 0.85))
            pan = mix(0.0, e.panTo, pow(u, 0.85))
            dopplerSemi = -e.dopplerSemitones * (0.35 + u * 0.65)
        }

        let finalPan = (abs(e.panTo) < 0.05 && !isApproaching)
            ? mix(e.panFrom * 0.25, 0.0, Float((ms - e.peakMs) / max(1.0, e.endMs - e.peakMs)))
            : pan

        return PassSample(
            event: e,
            progress: progress,
            phase: norm,
            gain: gain,
            pan: max(-1, min(1, finalPan)),
            cutoffHz: max(300, min(20000, cutoffHz)),
            dopplerRate: pow(2.0, dopplerSemi / 12.0)
        )
    }
}

struct PassSample {
    let event: FlashbackScript.PassEvent
    let progress: Float
    let phase: Float       // -1 (far) -> 0 (front) -> +1 (behind camera)
    let gain: Float
    let pan: Float
    let cutoffHz: Float
    let dopplerRate: Float
}

@inline(__always) func mix(_ a: Float, _ b: Float, _ t: Float) -> Float {
    a + (b - a) * t
}

@inline(__always) func expMix(_ a: Float, _ b: Float, _ t: Float) -> Float {
    let la = log(max(20.0, a))
    let lb = log(max(20.0, b))
    return exp(la + (lb - la) * t)
}

func colorFromHex(_ hex: String) -> SIMD3<Float> {
    var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("#") { s.removeFirst() }
    guard s.count == 6, let v = UInt32(s, radix: 16) else { return .init(1, 1, 1) }
    return .init(Float((v >> 16) & 0xFF) / 255.0, Float((v >> 8) & 0xFF) / 255.0, Float(v & 0xFF) / 255.0)
}
