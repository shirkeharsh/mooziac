import Accelerate
import AVFoundation
import Foundation
import MediaToolbox

/// Studio-grade double-precision (`vDSP_biquadD`) 10-band Graphic + Parametric/AutoEQ Equalizer.
/// Architecture inspired by FineTune (`ronitsingh10/FineTune`, GPL-3.0) and Robert Bristow-Johnson's
/// Audio EQ Cookbook (public domain) — clean native implementation using Apple Accelerate.
///
/// Key upgrades over naive peaking loops:
/// - True 64-bit SIMD `vDSP_biquadD` filtering (clean across 44.1 / 48 / 96 / 192 kHz Hi-Res FLAC).
/// - Low-shelf (31 Hz) + Peaking (62 Hz – 8 kHz) + High-shelf (16 kHz) for deep bass & airy highs.
/// - No sub-bass-killing 30 Hz high-pass filter.
/// - Nyquist guard (`f0 >= sr * 0.45` bypasses cleanly so high-frequency bands never go metallic).
/// - Transparent soft-knee limiter at -0.3 dBFS instead of forced -9 dB volume drop (optional Auto Headroom).
/// - Supports Float32, Int16, and Int32 PCM (interleaved & non-interleaved).
/// - Imports EqualizerAPO / AutoEQ `ParametricEQ.txt` headphone correction profiles.
public final class EqualizerEngine {
    public static let shared = EqualizerEngine()
    public static let didChangeNotification = Notification.Name("Mooziac_EqualizerDidChange")

    public static let bandCount = 10
    public static let maxDB: Float = 12.0
    public static let frequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let labels: [String] = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    public enum FilterType: String, Codable, Sendable {
        case peaking
        case lowShelf
        case highShelf
        case lowPass
        case highPass
    }

    public struct ParametricFilter: Codable, Equatable, Sendable {
        public let type: FilterType
        public let frequency: Float
        public let gainDB: Float
        public let q: Float

        public init(type: FilterType, frequency: Float, gainDB: Float, q: Float) {
            self.type = type
            self.frequency = max(10, min(24000, frequency))
            self.gainDB = max(-24, min(24, gainDB))
            self.q = max(0.1, min(18.0, q))
        }
    }

    public struct Preset {
        public let name: String
        public let gains: [Float]
    }

    /// Full user-saved audio preset persisted across app restarts (10-band EQ + all DSP effects).
    public struct SavedAudioPreset: Codable, Equatable, Identifiable {
        public var id: String
        public var name: String
        public var gains: [Float]
        public var preampDB: Float
        public var autoHeadroom: Bool
        public var bassBoostDB: Float
        public var reverbMix: Float
        public var spatialEnabled: Bool
        public var spatialWidth: Float
        public var muffleAmount: Float
        public var eightDEnabled: Bool
        public var eightDSpeed: Float
        public var playbackSpeed: Float
        public var linkPitchToSpeed: Bool
        public var pitchShiftSemitones: Float
    }

    public static let effectPresetNames: [String] = [
        "Slowed + Reverb",
        "Nightcore",
        "Muffled Lo-Fi",
        "8D Concert",
        "Spatial Wide",
        "Bass Boost",
        "Reset FX",
    ]

    public static let presets: [Preset] = [
        Preset(name: "Flat",         gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset(name: "Bass boost",   gains: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        Preset(name: "Treble boost", gains: [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]),
        Preset(name: "Vocal",        gains: [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]),
        Preset(name: "Rock",         gains: [5, 4, 2, -1, -2, -1, 2, 4, 5, 5]),
        Preset(name: "Pop",          gains: [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
        Preset(name: "Jazz",         gains: [3, 2, 0, 2, -2, -2, 0, 2, 3, 4]),
        Preset(name: "Classical",    gains: [4, 3, 2, 1, -1, -1, 0, 2, 3, 4]),
        Preset(name: "Dance",        gains: [6, 5, 3, 0, 0, -2, -3, -3, 0, 0]),
        Preset(name: "Electronic",   gains: [5, 4, 1, 0, -2, 2, 1, 1, 4, 5]),
        Preset(name: "Hip-hop",      gains: [5, 4, 1, 3, -1, -1, 1, -1, 2, 3]),
        Preset(name: "Acoustic",     gains: [4, 4, 3, 1, 2, 2, 3, 3, 3, 2]),
    ]

    private let lock = NSLock()
    private var _enabled: Bool
    private var _preampDB: Float
    private var _autoHeadroom: Bool
    private var _gains: [Float]
    private var _activePresetName: String?
    private var _parametricFilters: [ParametricFilter]
    private var _parametricName: String?
    private var _spatialEnabled: Bool
    private var _spatialWidth: Float
    private var _bassBoostDB: Float
    private var _reverbMix: Float
    private var _muffleAmount: Float
    private var _eightDEnabled: Bool
    private var _eightDSpeed: Float
    private var _playbackSpeed: Float
    private var _linkPitchToSpeed: Bool
    private var _pitchShiftSemitones: Float
    private var _savedPresets: [SavedAudioPreset]
    private var _liveTapSampleRateHz: Int = 0
    private var _liveTapChannels: Int = 0
    private var _liveTapBits: Int = 0
    private var _liveTapIsFloat: Bool = true
    private var _configVersion: UInt64 = 1

    private enum Keys {
        static let enabled = "Mooziac_EQ_Enabled"
        static let preamp = "Mooziac_EQ_Preamp"
        static let autoHeadroom = "Mooziac_EQ_AutoHeadroom"
        static let gains = "Mooziac_EQ_Gains"
        static let preset = "Mooziac_EQ_Preset"
        static let parametric = "Mooziac_EQ_Parametric"
        static let parametricName = "Mooziac_EQ_ParametricName"
        static let spatialEnabled = "Mooziac_EQ_SpatialEnabled"
        static let spatialWidth = "Mooziac_EQ_SpatialWidth"
        static let bassBoostDB = "Mooziac_EQ_BassBoostDB"
        static let reverbMix = "Mooziac_EQ_ReverbMix"
        static let muffleAmount = "Mooziac_EQ_MuffleAmount"
        static let eightDEnabled = "Mooziac_EQ_EightDEnabled"
        static let eightDSpeed = "Mooziac_EQ_EightDSpeed"
        static let playbackSpeed = "Mooziac_EQ_PlaybackSpeed"
        static let linkPitchToSpeed = "Mooziac_EQ_LinkPitchToSpeed"
        static let pitchShiftSemitones = "Mooziac_EQ_PitchShiftSemitones"
        static let savedPresets = "Mooziac_SavedAudioPresets"
    }

    private init() {
        let d = UserDefaults.standard
        _enabled = d.bool(forKey: Keys.enabled)
        _preampDB = d.object(forKey: Keys.preamp) as? Float ?? 0
        // Default OFF so boosts sound punchy and loud (soft-knee limiter guards against clipping).
        _autoHeadroom = d.bool(forKey: Keys.autoHeadroom)
        if let arr = d.array(forKey: Keys.gains) as? [NSNumber], arr.count == Self.bandCount {
            _gains = arr.map { max(-Self.maxDB, min(Self.maxDB, $0.floatValue)) }
        } else {
            _gains = Array(repeating: 0, count: Self.bandCount)
        }
        _activePresetName = d.string(forKey: Keys.preset)
        if let data = d.data(forKey: Keys.parametric),
           let decoded = try? JSONDecoder().decode([ParametricFilter].self, from: data) {
            _parametricFilters = decoded
        } else {
            _parametricFilters = []
        }
        _parametricName = d.string(forKey: Keys.parametricName)
        _spatialEnabled = d.bool(forKey: Keys.spatialEnabled)
        _spatialWidth = max(0, min(1, d.object(forKey: Keys.spatialWidth) as? Float ?? 0.45))
        _bassBoostDB = max(0, min(12, d.object(forKey: Keys.bassBoostDB) as? Float ?? 0))
        _reverbMix = max(0, min(1, d.object(forKey: Keys.reverbMix) as? Float ?? 0))
        _muffleAmount = max(0, min(1, d.object(forKey: Keys.muffleAmount) as? Float ?? 0))
        _eightDEnabled = d.bool(forKey: Keys.eightDEnabled)
        _eightDSpeed = max(0.05, min(0.5, d.object(forKey: Keys.eightDSpeed) as? Float ?? 0.14))
        _playbackSpeed = max(0.5, min(2.0, d.object(forKey: Keys.playbackSpeed) as? Float ?? 1.0))
        _linkPitchToSpeed = d.bool(forKey: Keys.linkPitchToSpeed)
        _pitchShiftSemitones = max(-12, min(12, d.object(forKey: Keys.pitchShiftSemitones) as? Float ?? 0))
        if let data = d.data(forKey: Keys.savedPresets),
           let decoded = try? JSONDecoder().decode([SavedAudioPreset].self, from: data) {
            _savedPresets = decoded
        } else {
            _savedPresets = []
        }
    }

    public var isEnabled: Bool {
        get { lock.withLock { _enabled } }
        set {
            lock.withLock { _enabled = newValue; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var preampDB: Float {
        get { lock.withLock { _preampDB } }
        set {
            let clamped = max(-Self.maxDB, min(Self.maxDB, newValue))
            lock.withLock { _preampDB = clamped; _activePresetName = nil; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    /// When true, automatically attenuates preamp by the combined peak boost (zero limiter work).
    /// When false (default), preserves full perceived loudness with a transparent soft-knee limiter.
    public var autoHeadroomEnabled: Bool {
        get { lock.withLock { _autoHeadroom } }
        set {
            lock.withLock { _autoHeadroom = newValue; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var gains: [Float] {
        get { lock.withLock { _gains } }
        set {
            var next = Array(repeating: Float(0), count: Self.bandCount)
            for i in 0..<min(newValue.count, Self.bandCount) {
                next[i] = max(-Self.maxDB, min(Self.maxDB, newValue[i]))
            }
            lock.withLock {
                _gains = next
                _activePresetName = nil
                _parametricFilters = []
                _parametricName = nil
                _configVersion &+= 1
            }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var activePresetName: String? {
        lock.withLock { _activePresetName }
    }

    public var activeParametricName: String? {
        lock.withLock { _parametricFilters.isEmpty ? nil : _parametricName }
    }

    public var parametricFilterCount: Int {
        lock.withLock { _parametricFilters.count }
    }

    public var spatialEnabled: Bool {
        get { lock.withLock { _spatialEnabled } }
        set {
            lock.withLock { _spatialEnabled = newValue; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var spatialWidth: Float {
        get { lock.withLock { _spatialWidth } }
        set {
            let clamped = max(0, min(1, newValue))
            lock.withLock { _spatialWidth = clamped; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var bassBoostDB: Float {
        get { lock.withLock { _bassBoostDB } }
        set {
            let clamped = max(0, min(12, newValue))
            lock.withLock { _bassBoostDB = clamped; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var reverbMix: Float {
        get { lock.withLock { _reverbMix } }
        set {
            let clamped = max(0, min(1, newValue))
            lock.withLock { _reverbMix = clamped; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var playbackSpeed: Float {
        get { lock.withLock { _playbackSpeed } }
        set {
            let clamped = max(0.5, min(2.0, newValue))
            lock.withLock { _playbackSpeed = clamped; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var linkPitchToSpeed: Bool {
        get { lock.withLock { _linkPitchToSpeed } }
        set {
            lock.withLock { _linkPitchToSpeed = newValue; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var muffleAmount: Float {
        get { lock.withLock { _muffleAmount } }
        set {
            let clamped = max(0, min(1, newValue))
            lock.withLock { _muffleAmount = clamped; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var eightDEnabled: Bool {
        get { lock.withLock { _eightDEnabled } }
        set {
            lock.withLock { _eightDEnabled = newValue; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var eightDSpeed: Float {
        get { lock.withLock { _eightDSpeed } }
        set {
            let clamped = max(0.05, min(0.5, newValue))
            lock.withLock { _eightDSpeed = clamped; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var pitchShiftSemitones: Float {
        get { lock.withLock { _pitchShiftSemitones } }
        set {
            let clamped = max(-12, min(12, newValue))
            lock.withLock { _pitchShiftSemitones = clamped; _configVersion &+= 1 }
            persist()
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public var savedPresets: [SavedAudioPreset] {
        lock.withLock { _savedPresets }
    }

    public var liveTapFormat: (sampleRateHz: Int, channels: Int, bitsPerChannel: Int, isFloat: Bool) {
        lock.withLock { (_liveTapSampleRateHz, _liveTapChannels, _liveTapBits, _liveTapIsFloat) }
    }

    fileprivate func updateLiveTapFormat(sampleRateHz: Int, channels: Int, bits: Int, isFloat: Bool) {
        lock.withLock {
            _liveTapSampleRateHz = sampleRateHz
            _liveTapChannels = channels
            _liveTapBits = bits
            _liveTapIsFloat = isFloat
        }
    }

    public func activeDspSummary() -> String {
        lock.withLock {
            var parts: [String] = []
            if _enabled || !_parametricFilters.isEmpty {
                if let pName = _parametricName, !_parametricFilters.isEmpty {
                    parts.append("AutoEQ (\(pName))")
                } else if let name = _activePresetName, name != "Flat" {
                    parts.append("EQ: \(name)")
                } else if _gains.contains(where: { abs($0) > 0.1 }) {
                    parts.append("10-Band EQ")
                }
            }
            if abs(_preampDB) > 0.1 { parts.append(String(format: "Preamp %+.1f dB", _preampDB)) }
            if _bassBoostDB > 0.1 { parts.append(String(format: "Bass +%.1f dB", _bassBoostDB)) }
            if _reverbMix > 0.01 { parts.append("Reverb \(Int((_reverbMix * 100).rounded()))%") }
            if _muffleAmount > 0.01 { parts.append("Muffle \(Int((_muffleAmount * 100).rounded()))%") }
            if _spatialEnabled { parts.append("Width \(Int((_spatialWidth * 100).rounded()))%") }
            if _eightDEnabled { parts.append(String(format: "8D %.2f Hz", _eightDSpeed)) }
            if abs(_playbackSpeed - 1.0) > 0.01 { parts.append(String(format: "Speed %.2fx", _playbackSpeed)) }
            if !_linkPitchToSpeed && abs(_pitchShiftSemitones) > 0.05 { parts.append(String(format: "Pitch %+.1f st", _pitchShiftSemitones)) }
            return parts.isEmpty ? "Flat / Bypass" : parts.joined(separator: " · ")
        }
    }

    @discardableResult
    public func saveCurrentPreset(name: String) -> SavedAudioPreset? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let preset = lock.withLock { () -> SavedAudioPreset in
            let p = SavedAudioPreset(
                id: UUID().uuidString,
                name: trimmed,
                gains: _gains,
                preampDB: _preampDB,
                autoHeadroom: _autoHeadroom,
                bassBoostDB: _bassBoostDB,
                reverbMix: _reverbMix,
                spatialEnabled: _spatialEnabled,
                spatialWidth: _spatialWidth,
                muffleAmount: _muffleAmount,
                eightDEnabled: _eightDEnabled,
                eightDSpeed: _eightDSpeed,
                playbackSpeed: _playbackSpeed,
                linkPitchToSpeed: _linkPitchToSpeed,
                pitchShiftSemitones: _pitchShiftSemitones
            )
            _savedPresets.removeAll { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
            _savedPresets.insert(p, at: 0)
            _activePresetName = trimmed
            return p
        }
        persist()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        return preset
    }

    public func applySavedPreset(_ preset: SavedAudioPreset) {
        lock.withLock {
            _gains = preset.gains.count == Self.bandCount ? preset.gains : Array(repeating: 0, count: Self.bandCount)
            _preampDB = max(-Self.maxDB, min(Self.maxDB, preset.preampDB))
            _autoHeadroom = preset.autoHeadroom
            _bassBoostDB = max(0, min(12, preset.bassBoostDB))
            _reverbMix = max(0, min(1, preset.reverbMix))
            _spatialEnabled = preset.spatialEnabled
            _spatialWidth = max(0, min(1, preset.spatialWidth))
            _muffleAmount = max(0, min(1, preset.muffleAmount))
            _eightDEnabled = preset.eightDEnabled
            _eightDSpeed = max(0.05, min(0.5, preset.eightDSpeed))
            _playbackSpeed = max(0.5, min(2.0, preset.playbackSpeed))
            _linkPitchToSpeed = preset.linkPitchToSpeed
            _pitchShiftSemitones = max(-12, min(12, preset.pitchShiftSemitones))
            _activePresetName = preset.name
            _parametricFilters = []
            _parametricName = nil
            _enabled = true
            _configVersion &+= 1
        }
        persist()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    public func deleteSavedPreset(id: String) {
        lock.withLock {
            _savedPresets.removeAll { $0.id == id }
        }
        persist()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    public func applyEffectPreset(name: String) {
        lock.withLock {
            switch name.lowercased() {
            case "slowed + reverb":
                _playbackSpeed = 0.85
                _linkPitchToSpeed = true
                _pitchShiftSemitones = 0
                _reverbMix = 0.38
                _muffleAmount = 0.0
                _spatialEnabled = true
                _spatialWidth = 0.65
                _eightDEnabled = false
                _bassBoostDB = 2.0
            case "nightcore":
                _playbackSpeed = 1.22
                _linkPitchToSpeed = true
                _pitchShiftSemitones = 0
                _reverbMix = 0.08
                _muffleAmount = 0.0
                _spatialEnabled = false
                _eightDEnabled = false
                _bassBoostDB = 0.0
            case "muffled lo-fi":
                _playbackSpeed = 0.92
                _linkPitchToSpeed = true
                _pitchShiftSemitones = 0
                _reverbMix = 0.28
                _muffleAmount = 0.68
                _spatialEnabled = true
                _spatialWidth = 0.55
                _eightDEnabled = false
                _bassBoostDB = 2.5
            case "8d concert":
                _playbackSpeed = 1.0
                _linkPitchToSpeed = false
                _pitchShiftSemitones = 0
                _reverbMix = 0.30
                _muffleAmount = 0.0
                _spatialEnabled = true
                _spatialWidth = 0.72
                _eightDEnabled = true
                _eightDSpeed = 0.14
                _bassBoostDB = 1.5
            case "spatial wide":
                _playbackSpeed = 1.0
                _linkPitchToSpeed = false
                _pitchShiftSemitones = 0
                _reverbMix = 0.14
                _muffleAmount = 0.0
                _spatialEnabled = true
                _spatialWidth = 0.80
                _eightDEnabled = false
                _bassBoostDB = 1.5
            case "bass boost":
                _playbackSpeed = 1.0
                _linkPitchToSpeed = false
                _pitchShiftSemitones = 0
                _reverbMix = 0.0
                _muffleAmount = 0.0
                _spatialEnabled = false
                _eightDEnabled = false
                _bassBoostDB = 6.5
            default:
                _playbackSpeed = 1.0
                _linkPitchToSpeed = false
                _pitchShiftSemitones = 0
                _reverbMix = 0.0
                _muffleAmount = 0.0
                _spatialEnabled = false
                _spatialWidth = 0.45
                _eightDEnabled = false
                _eightDSpeed = 0.14
                _bassBoostDB = 0.0
            }
            _configVersion &+= 1
        }
        persist()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    public func setBand(_ index: Int, gainDB: Float, notify: Bool = true) {
        guard index >= 0 && index < Self.bandCount else { return }
        let clamped = max(-Self.maxDB, min(Self.maxDB, gainDB))
        lock.withLock {
            _gains[index] = clamped
            _activePresetName = nil
            _parametricFilters = []
            _parametricName = nil
            _configVersion &+= 1
        }
        persist()
        if notify {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public func applyGains(_ newGains: [Float], presetName: String? = nil) {
        var next = Array(repeating: Float(0), count: Self.bandCount)
        for i in 0..<min(newGains.count, Self.bandCount) {
            next[i] = max(-Self.maxDB, min(Self.maxDB, newGains[i]))
        }
        lock.withLock {
            _gains = next
            _activePresetName = presetName
            _parametricFilters = []
            _parametricName = nil
            _configVersion &+= 1
        }
        persist()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    public func applyPreset(_ preset: Preset) {
        applyGains(preset.gains, presetName: preset.name)
    }

    /// Parses EqualizerAPO / AutoEQ `ParametricEQ.txt` format (`Preamp:`, `Filter N: ON PK/PEQ/LS/LSC/HS/HSC Fc ... Hz Gain ... dB Q ...`).
    /// Returns the number of active filters imported, or 0 if invalid.
    @discardableResult
    public func importParametricEQ(text: String, name: String) -> Int {
        var parsedPreamp: Float?
        var filters: [ParametricFilter] = []
        var approxGains = Array(repeating: Float(0), count: Self.bandCount)

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            if line.lowercased().hasPrefix("preamp:") {
                let rest = line.dropFirst("preamp:".count)
                    .replacingOccurrences(of: "db", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespaces)
                if let val = Float(rest) {
                    parsedPreamp = max(-Self.maxDB, min(Self.maxDB, val))
                }
                continue
            }

            if line.lowercased().hasPrefix("filter"),
               let parsed = Self.parseFilterLine(line) {
                filters.append(parsed)
                // Also mirror onto the nearest graphic band so the UI curve stays informative.
                if parsed.type != .lowPass && parsed.type != .highPass {
                    let logF = log10(max(20.0, parsed.frequency))
                    if let nearest = Self.frequencies.enumerated().min(by: { abs(log10($0.element) - logF) < abs(log10($1.element) - logF) })?.offset {
                        approxGains[nearest] = max(-Self.maxDB, min(Self.maxDB, approxGains[nearest] + parsed.gainDB))
                    }
                }
            }
        }

        guard !filters.isEmpty else { return 0 }
        let limited = Array(filters.prefix(20))
        lock.withLock {
            _parametricFilters = limited
            _parametricName = name
            _gains = approxGains
            _activePresetName = nil
            if let p = parsedPreamp { _preampDB = p }
            _enabled = true
            _configVersion &+= 1
        }
        persist()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        BridgeIssueLogger.shared.info("EQ", "Imported AutoEQ '\(name)': \(limited.count) filters, preamp=\(String(format: "%+.1f", parsedPreamp ?? _preampDB)) dB")
        return limited.count
    }

    private static func parseFilterLine(_ line: String) -> ParametricFilter? {
        // Examples:
        //   Filter 1: ON LSC Fc 105 Hz Gain 3.5 dB Q 0.70
        //   Filter 2: ON PK Fc 250 Hz Gain -1.8 dB Q 1.41
        let tokens = line.replacingOccurrences(of: ":", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard let onIdx = tokens.firstIndex(where: { $0.caseInsensitiveCompare("ON") == .orderedSame }),
              onIdx + 1 < tokens.count else { return nil }
        let typeTok = tokens[onIdx + 1].uppercased()
        let fType: FilterType
        switch typeTok {
        case "PK", "PEQ": fType = .peaking
        case "LS", "LSC": fType = .lowShelf
        case "HS", "HSC": fType = .highShelf
        case "LP", "LPQ": fType = .lowPass
        case "HP", "HPQ": fType = .highPass
        default: return nil
        }

        func value(after key: String) -> Float? {
            guard let i = tokens.firstIndex(where: { $0.caseInsensitiveCompare(key) == .orderedSame }),
                  i + 1 < tokens.count else { return nil }
            return Float(tokens[i + 1])
        }
        guard let fc = value(after: "Fc") else { return nil }
        let gain = value(after: "Gain") ?? 0
        let q = value(after: "Q") ?? (fType == .peaking ? 1.414 : 0.707)
        return ParametricFilter(type: fType, frequency: fc, gainDB: gain, q: q)
    }

    public func reset() {
        lock.withLock {
            _gains = Array(repeating: 0, count: Self.bandCount)
            _preampDB = 0
            _activePresetName = "Flat"
            _parametricFilters = []
            _parametricName = nil
            _configVersion &+= 1
        }
        persist()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    fileprivate struct ConfigSnapshot {
        let enabled: Bool
        let preampDB: Float
        let autoHeadroom: Bool
        let filters: [ParametricFilter]
        let spatialEnabled: Bool
        let spatialWidth: Float
        let reverbMix: Float
        let eightDEnabled: Bool
        let eightDSpeed: Float
        let pitchShiftSemitones: Float
        let version: UInt64
    }

    private func snapshot() -> ConfigSnapshot {
        lock.withLock {
            var filters: [ParametricFilter]
            if !_parametricFilters.isEmpty {
                filters = _parametricFilters
            } else {
                // Studio graphic topology: Low Shelf (31Hz) + Peaking (62–8kHz) + High Shelf (16kHz)
                filters = Self.frequencies.enumerated().map { idx, freq in
                    let type: FilterType = (idx == 0) ? .lowShelf : ((idx == Self.bandCount - 1) ? .highShelf : .peaking)
                    let q: Float = (type == .peaking) ? 1.414 : 0.707
                    return ParametricFilter(type: type, frequency: freq, gainDB: _gains[idx], q: q)
                }
            }
            if _bassBoostDB > 0.05 {
                filters.append(ParametricFilter(type: .lowShelf, frequency: 60, gainDB: _bassBoostDB, q: 0.707))
            }
            if _muffleAmount > 0.01 {
                let cutoff = Float(18_000.0 * pow(420.0 / 18_000.0, Double(_muffleAmount)))
                filters.append(ParametricFilter(type: .lowPass, frequency: cutoff, gainDB: 0, q: 0.707))
            }
            let activePitch = _linkPitchToSpeed ? Float(0) : _pitchShiftSemitones
            let anyActive = _enabled || _spatialEnabled || _bassBoostDB > 0.05 || _reverbMix > 0.005 || _muffleAmount > 0.01 || _eightDEnabled || abs(activePitch) > 0.05
            return ConfigSnapshot(
                enabled: anyActive,
                preampDB: _preampDB,
                autoHeadroom: _autoHeadroom,
                filters: filters,
                spatialEnabled: _spatialEnabled,
                spatialWidth: _spatialWidth,
                reverbMix: _reverbMix,
                eightDEnabled: _eightDEnabled,
                eightDSpeed: _eightDSpeed,
                pitchShiftSemitones: activePitch,
                version: _configVersion
            )
        }
    }

    private func persist() {
        let state = lock.withLock {
            (_enabled, _preampDB, _autoHeadroom, _gains, _activePresetName, _parametricFilters, _parametricName, _spatialEnabled, _spatialWidth, _bassBoostDB, _reverbMix, _muffleAmount, _eightDEnabled, _eightDSpeed, _playbackSpeed, _linkPitchToSpeed, _pitchShiftSemitones, _savedPresets)
        }
        let d = UserDefaults.standard
        d.set(state.0, forKey: Keys.enabled)
        d.set(state.1, forKey: Keys.preamp)
        d.set(state.2, forKey: Keys.autoHeadroom)
        d.set(state.3.map { NSNumber(value: $0) }, forKey: Keys.gains)
        if let preset = state.4 { d.set(preset, forKey: Keys.preset) } else { d.removeObject(forKey: Keys.preset) }
        if !state.5.isEmpty, let data = try? JSONEncoder().encode(state.5) {
            d.set(data, forKey: Keys.parametric)
            if let name = state.6 { d.set(name, forKey: Keys.parametricName) }
        } else {
            d.removeObject(forKey: Keys.parametric)
            d.removeObject(forKey: Keys.parametricName)
        }
        d.set(state.7, forKey: Keys.spatialEnabled)
        d.set(state.8, forKey: Keys.spatialWidth)
        d.set(state.9, forKey: Keys.bassBoostDB)
        d.set(state.10, forKey: Keys.reverbMix)
        d.set(state.11, forKey: Keys.muffleAmount)
        d.set(state.12, forKey: Keys.eightDEnabled)
        d.set(state.13, forKey: Keys.eightDSpeed)
        d.set(state.14, forKey: Keys.playbackSpeed)
        d.set(state.15, forKey: Keys.linkPitchToSpeed)
        d.set(state.16, forKey: Keys.pitchShiftSemitones)
        if let savedData = try? JSONEncoder().encode(state.17) {
            d.set(savedData, forKey: Keys.savedPresets)
        }
    }

    // MARK: - AVAudioMix / MTAudioProcessingTap Builder

    /// Builds an `AVAudioMix` applying the live double-precision `vDSP_biquadD` EQ to the audio track.
    public func attach(to item: AVPlayerItem) {
        let asset = item.asset
        if #available(macOS 13.0, *) {
            Task { [weak self, weak item] in
                guard let self, let item else { return }
                guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
                      let track = tracks.first else { return }
                if let mix = self.buildAudioMix(for: track) {
                    await MainActor.run {
                        item.audioMix = mix
                    }
                }
            }
        } else {
            if let track = asset.tracks(withMediaType: .audio).first,
               let mix = buildAudioMix(for: track) {
                item.audioMix = mix
            }
        }
    }

    private func buildAudioMix(for track: AVAssetTrack) -> AVAudioMix? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(TapState(engine: self)).toOpaque()),
            init: eqTapInit,
            finalize: eqTapFinalize,
            prepare: eqTapPrepare,
            unprepare: eqTapUnprepare,
            process: eqTapProcess
        )
        var tapOut: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapOut)
        guard status == noErr, let tap = tapOut else { return nil }

        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }

    // MARK: - Real-time Accelerate `vDSP_biquadD` DSP State

    fileprivate final class TapState {
        unowned let engine: EqualizerEngine
        var sampleRate: Double = 44100.0
        var channels: Int = 2
        var isNonInterleaved: Bool = false
        var isFloat: Bool = true
        var bitsPerChannel: Int = 32
        var loggedFormat = false

        private let maxChannels = 8
        private var appliedVersion: UInt64 = 0
        private var activeSectionCount = 0
        private var preampLinear: Double = 1.0
        private var biquadSetups: [vDSP_biquad_SetupD?] = Array(repeating: nil, count: 8)
        private var delayBuffers: [[Double]] = Array(repeating: [], count: 8)
        private var workIn: [Double] = []
        private var workOut: [Double] = []

        // Transparent soft-knee limiter (-0.3 dBFS ceiling, fast release for punchy dynamics).
        private let ceiling: Double = 0.966
        private let softThreshold: Double = 0.85
        private var limiterGain: Double = 1.0
        private var limiterRelease: Double = 0.999

        // Lightweight Freeverb-style stereo comb delays (allocated once on prepare).
        private var reverbRate: Double = 0
        private var combBufL: [[Double]] = []
        private var combBufR: [[Double]] = []
        private var combIdxL: [Int] = []
        private var combIdxR: [Int] = []
        private var combStateL: [Double] = []
        private var combStateR: [Double] = []
        private var stereoWorkL: [Double] = []
        private var stereoWorkR: [Double] = []
        private var eightDPhase: Double = 0.0

        // Lightweight dual-head Hann-windowed ring-buffer pitch shifter (used only when pitch != 0 & unlinked).
        private var pitchBufL: [Double] = []
        private var pitchBufR: [Double] = []
        private var pitchWriteIdx: Int = 0
        private var pitchPhase: Double = 0.0
        private var pitchRate: Double = 0.0

        private func ensurePitchBuffers() {
            let sr = max(8000.0, sampleRate)
            let desired = max(2048, Int(sr * 0.12))
            if pitchBufL.count != desired || abs(sr - pitchRate) > 1.0 {
                pitchRate = sr
                pitchBufL = [Double](repeating: 0, count: desired)
                pitchBufR = [Double](repeating: 0, count: desired)
                pitchWriteIdx = 0
                pitchPhase = 0.0
            }
        }

        private func applyPitchShiftStereo(count: Int, semitones: Double) {
            guard abs(semitones) > 0.05 else { return }
            ensurePitchBuffers()
            let bufLen = pitchBufL.count
            let winSamples = max(512.0, sampleRate * 0.045)
            let ratio = pow(2.0, semitones / 12.0)
            let phaseInc = (1.0 - ratio) / winSamples
            let maskLen = Double(bufLen)

            func readLinear(_ buf: [Double], pos: Double) -> Double {
                var p = pos.truncatingRemainder(dividingBy: maskLen)
                if p < 0 { p += maskLen }
                let i0 = Int(p)
                let i1 = (i0 + 1) % bufLen
                let frac = p - Double(i0)
                return buf[i0] * (1.0 - frac) + buf[i1] * frac
            }

            for i in 0..<count {
                pitchBufL[pitchWriteIdx] = stereoWorkL[i]
                pitchBufR[pitchWriteIdx] = stereoWorkR[i]

                let p0 = pitchPhase
                var p1 = pitchPhase + 0.5
                if p1 >= 1.0 { p1 -= 1.0 }
                let w0 = 0.5 - 0.5 * cos(2.0 * Double.pi * p0)
                let w1 = 0.5 - 0.5 * cos(2.0 * Double.pi * p1)
                let d0 = p0 * winSamples + 16.0
                let d1 = p1 * winSamples + 16.0
                let wPos = Double(pitchWriteIdx)

                stereoWorkL[i] = readLinear(pitchBufL, pos: wPos - d0) * w0 + readLinear(pitchBufL, pos: wPos - d1) * w1
                stereoWorkR[i] = readLinear(pitchBufR, pos: wPos - d0) * w0 + readLinear(pitchBufR, pos: wPos - d1) * w1

                pitchWriteIdx = (pitchWriteIdx + 1) % bufLen
                pitchPhase += phaseInc
                if pitchPhase >= 1.0 { pitchPhase -= 1.0 }
                if pitchPhase < 0.0 { pitchPhase += 1.0 }
            }
        }

        private func ensureReverbBuffers() {
            let sr = max(8000.0, sampleRate)
            guard abs(sr - reverbRate) > 1.0 else { return }
            reverbRate = sr
            let scale = sr / 44100.0
            let baseDelays = [1116, 1188, 1277, 1356]
            let spread = 23
            combBufL = baseDelays.map { [Double](repeating: 0, count: max(32, Int(Double($0) * scale))) }
            combBufR = baseDelays.map { [Double](repeating: 0, count: max(32, Int(Double($0 + spread) * scale))) }
            combIdxL = Array(repeating: 0, count: baseDelays.count)
            combIdxR = Array(repeating: 0, count: baseDelays.count)
            combStateL = Array(repeating: 0, count: baseDelays.count)
            combStateR = Array(repeating: 0, count: baseDelays.count)
        }

        private func applyStereoEffects(count: Int, spatialWidth: Double, reverbMix: Double, eightDEnabled: Bool, eightDSpeed: Double, pitchShiftSemitones: Double) {
            let useSpatial = spatialWidth > 0.005
            let useReverb = reverbMix > 0.005
            let usePitch = abs(pitchShiftSemitones) > 0.05
            guard useSpatial || useReverb || eightDEnabled || usePitch else { return }
            if usePitch { applyPitchShiftStereo(count: count, semitones: pitchShiftSemitones) }
            if useReverb { ensureReverbBuffers() }
            let sideGain = 1.0 + spatialWidth * 0.75
            let headroom = useSpatial ? 1.0 / (1.0 + spatialWidth * 0.22) : 1.0
            let dry = 1.0 - reverbMix * 0.35
            let wet = reverbMix * 0.42
            let feedback = 0.78
            let damp = 0.24
            let phaseStep = 2.0 * Double.pi * max(0.05, min(0.5, eightDSpeed)) / max(8000.0, sampleRate)

            for i in 0..<count {
                var l = stereoWorkL[i]
                var r = stereoWorkR[i]
                if useReverb && !combBufL.isEmpty {
                    let monoIn = (l + r) * 0.16
                    var accL = 0.0
                    var accR = 0.0
                    for c in 0..<combBufL.count {
                        let il = combIdxL[c]
                        let outL = combBufL[c][il]
                        combStateL[c] = outL * (1.0 - damp) + combStateL[c] * damp
                        combBufL[c][il] = monoIn + combStateL[c] * feedback
                        combIdxL[c] = (il + 1) % combBufL[c].count
                        accL += outL

                        let ir = combIdxR[c]
                        let outR = combBufR[c][ir]
                        combStateR[c] = outR * (1.0 - damp) + combStateR[c] * damp
                        combBufR[c][ir] = monoIn + combStateR[c] * feedback
                        combIdxR[c] = (ir + 1) % combBufR[c].count
                        accR += outR
                    }
                    l = l * dry + accL * wet
                    r = r * dry + accR * wet
                }
                if useSpatial {
                    let mid = (l + r) * 0.5
                    let side = (l - r) * 0.5 * sideGain
                    l = (mid + side) * headroom
                    r = (mid - side) * headroom
                }
                if eightDEnabled {
                    let pan = sin(eightDPhase)
                    let angle = (pan + 1.0) * (Double.pi * 0.25)
                    let gL = cos(angle) * 1.15
                    let gR = sin(angle) * 1.15
                    l *= gL
                    r *= gR
                    eightDPhase += phaseStep
                    if eightDPhase > 2.0 * Double.pi { eightDPhase -= 2.0 * Double.pi }
                }
                stereoWorkL[i] = softLimit(l)
                stereoWorkR[i] = softLimit(r)
            }
        }

        init(engine: EqualizerEngine) {
            self.engine = engine
        }

        deinit {
            destroySetups()
        }

        private func destroySetups() {
            for i in 0..<maxChannels {
                if let s = biquadSetups[i] {
                    vDSP_biquad_DestroySetupD(s)
                    biquadSetups[i] = nil
                }
            }
            activeSectionCount = 0
        }

        func resetFilters() {
            destroySetups()
            appliedVersion = 0
            limiterGain = 1.0
            limiterRelease = exp(-1.0 / (0.06 * max(8000.0, sampleRate)))
        }

        private func ensureWorkCapacity(_ frameCount: Int) {
            if workIn.count < frameCount {
                workIn = [Double](repeating: 0, count: frameCount)
                workOut = [Double](repeating: 0, count: frameCount)
            }
        }

        /// Robert Bristow-Johnson Audio EQ Cookbook coefficients in double precision.
        private static func biquadCoeffs(for f: ParametricFilter, sampleRate sr: Double) -> [Double]? {
            let nyquistLimit = sr * 0.45
            // Nyquist guard: bypass bands near/above Nyquist so high sample rates never distort.
            guard Double(f.frequency) < nyquistLimit else { return nil }
            if (f.type == .peaking || f.type == .lowShelf || f.type == .highShelf) && abs(f.gainDB) < 0.01 {
                return nil
            }
            let w0 = 2.0 * Double.pi * Double(f.frequency) / sr
            let cosw = cos(w0)
            let sinw = sin(w0)
            let q = Double(max(0.1, f.q))
            let a = pow(10.0, Double(f.gainDB) / 40.0)
            let alpha = sinw / (2.0 * q)

            var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
            switch f.type {
            case .peaking:
                b0 = 1.0 + alpha * a
                b1 = -2.0 * cosw
                b2 = 1.0 - alpha * a
                a0 = 1.0 + alpha / a
                a1 = -2.0 * cosw
                a2 = 1.0 - alpha / a
            case .lowShelf:
                let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha
                b0 = a * ((a + 1.0) - (a - 1.0) * cosw + twoSqrtAAlpha)
                b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosw)
                b2 = a * ((a + 1.0) - (a - 1.0) * cosw - twoSqrtAAlpha)
                a0 = (a + 1.0) + (a - 1.0) * cosw + twoSqrtAAlpha
                a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosw)
                a2 = (a + 1.0) + (a - 1.0) * cosw - twoSqrtAAlpha
            case .highShelf:
                let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha
                b0 = a * ((a + 1.0) + (a - 1.0) * cosw + twoSqrtAAlpha)
                b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosw)
                b2 = a * ((a + 1.0) + (a - 1.0) * cosw - twoSqrtAAlpha)
                a0 = (a + 1.0) - (a - 1.0) * cosw + twoSqrtAAlpha
                a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosw)
                a2 = (a + 1.0) - (a - 1.0) * cosw - twoSqrtAAlpha
            case .lowPass:
                b0 = (1.0 - cosw) * 0.5
                b1 = 1.0 - cosw
                b2 = (1.0 - cosw) * 0.5
                a0 = 1.0 + alpha
                a1 = -2.0 * cosw
                a2 = 1.0 - alpha
            case .highPass:
                b0 = (1.0 + cosw) * 0.5
                b1 = -(1.0 + cosw)
                b2 = (1.0 + cosw) * 0.5
                a0 = 1.0 + alpha
                a1 = -2.0 * cosw
                a2 = 1.0 - alpha
            }
            let invA0 = 1.0 / a0
            // Accelerate `vDSP_biquad_CreateSetupD` order: [b0, b1, b2, a1, a2]
            return [b0 * invA0, b1 * invA0, b2 * invA0, a1 * invA0, a2 * invA0]
        }

        private static func peakBoostDB(_ sections: [[Double]], sr: Double) -> Double {
            guard !sections.isEmpty else { return 0 }
            var peak = 0.0
            for step in 0..<64 {
                let f = 20.0 * pow(1000.0, Double(step) / 63.0)
                if f >= sr * 0.48 { break }
                let w = 2.0 * Double.pi * f / sr
                let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
                var total = 0.0
                for c in sections {
                    let nre = c[0] + c[1] * c1 + c[2] * c2
                    let nim = -(c[1] * s1 + c[2] * s2)
                    let dre = 1.0 + c[3] * c1 + c[4] * c2
                    let dim = -(c[3] * s1 + c[4] * s2)
                    total += 10.0 * log10(max(1e-12, (nre * nre + nim * nim) / max(1e-12, dre * dre + dim * dim)))
                }
                peak = max(peak, total)
            }
            return peak
        }

        private func rebuildIfNeeded(_ snap: ConfigSnapshot, chCount: Int) {
            guard snap.version != appliedVersion else { return }
            let sr = max(8000.0, sampleRate)
            var sections: [[Double]] = []
            for f in snap.filters {
                if let c = Self.biquadCoeffs(for: f, sampleRate: sr) {
                    sections.append(c)
                }
            }

            let effectivePreampDB: Double
            if snap.autoHeadroom {
                effectivePreampDB = Double(snap.preampDB) - Self.peakBoostDB(sections, sr: sr)
            } else {
                effectivePreampDB = Double(snap.preampDB)
            }
            preampLinear = pow(10.0, effectivePreampDB / 20.0)

            destroySetups()
            activeSectionCount = sections.count
            if activeSectionCount > 0 {
                let flat = sections.flatMap { $0 }
                let delayCount = 2 * activeSectionCount + 2
                for ch in 0..<chCount {
                    flat.withUnsafeBufferPointer { ptr in
                        guard let base = ptr.baseAddress else { return }
                        biquadSetups[ch] = vDSP_biquad_CreateSetupD(base, vDSP_Length(activeSectionCount))
                    }
                    delayBuffers[ch] = [Double](repeating: 0, count: delayCount)
                }
            }
            appliedVersion = snap.version
        }

        @inline(__always)
        private func softLimit(_ sample: Double) -> Double {
            let absS = abs(sample)
            if absS <= softThreshold {
                limiterGain = 1.0 - (1.0 - limiterGain) * limiterRelease
                return sample * limiterGain
            }
            // Smooth saturation above -1.4 dBFS so loud bass boosts never clip harshly.
            let needed = absS > ceiling ? ceiling / absS : 1.0
            let recovered = 1.0 - (1.0 - limiterGain) * limiterRelease
            limiterGain = min(needed, recovered)
            let y = sample * limiterGain
            let absY = abs(y)
            if absY > softThreshold {
                let knee = ceiling - softThreshold
                let over = absY - softThreshold
                let compressed = softThreshold + knee * tanh(over / max(1e-6, knee))
                return y >= 0 ? compressed : -compressed
            }
            return y
        }

        private func filterChannel(_ ch: Int, count: Int) {
            // Apply preamp gain via vectorized vDSP.
            var g = preampLinear
            if abs(g - 1.0) > 1e-5 {
                vDSP_vsmulD(workIn, 1, &g, &workIn, 1, vDSP_Length(count))
            }
            if activeSectionCount > 0, let setup = biquadSetups[ch] {
                vDSP_biquadD(setup, &delayBuffers[ch], workIn, 1, &workOut, 1, vDSP_Length(count))
            } else {
                workOut.replaceSubrange(0..<count, with: workIn[0..<count])
            }
            for i in 0..<count {
                workOut[i] = softLimit(workOut[i])
            }
        }

        func process(bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
            let snap = engine.snapshot()
            guard snap.enabled, frameCount > 0 else { return }

            let bufList = UnsafeMutableAudioBufferListPointer(bufferList)
            let numBufs = bufList.count
            let chCount = min(maxChannels, isNonInterleaved ? numBufs : channels)
            guard chCount > 0 else { return }

            ensureWorkCapacity(frameCount)
            rebuildIfNeeded(snap, chCount: chCount)

            let stride = isNonInterleaved ? 1 : max(1, channels)
            let spatialW = snap.spatialEnabled ? Double(max(0, min(1, snap.spatialWidth))) : 0.0
            let revMix = Double(max(0, min(1, snap.reverbMix)))
            let usePitch = abs(Double(snap.pitchShiftSemitones)) > 0.05
            let useStereoFX = chCount == 2 && (spatialW > 0.005 || revMix > 0.005 || snap.eightDEnabled || usePitch)
            if useStereoFX && stereoWorkL.count < frameCount {
                stereoWorkL = [Double](repeating: 0, count: frameCount)
                stereoWorkR = [Double](repeating: 0, count: frameCount)
            }

            if isFloat && bitsPerChannel == 32 {
                if useStereoFX,
                   let dL = isNonInterleaved ? bufList[0].mData : bufList.first?.mData,
                   let dR = isNonInterleaved ? bufList[1].mData : bufList.first?.mData {
                    let sL = dL.assumingMemoryBound(to: Float.self)
                    let sR = dR.assumingMemoryBound(to: Float.self)
                    let offL = 0
                    let offR = isNonInterleaved ? 0 : 1
                    for i in 0..<frameCount { workIn[i] = Double(sL[i * stride + offL]) }
                    filterChannel(0, count: frameCount)
                    for i in 0..<frameCount { stereoWorkL[i] = workOut[i] }
                    for i in 0..<frameCount { workIn[i] = Double(sR[i * stride + offR]) }
                    filterChannel(1, count: frameCount)
                    for i in 0..<frameCount { stereoWorkR[i] = workOut[i] }
                    applyStereoEffects(count: frameCount, spatialWidth: spatialW, reverbMix: revMix, eightDEnabled: snap.eightDEnabled, eightDSpeed: Double(snap.eightDSpeed), pitchShiftSemitones: Double(snap.pitchShiftSemitones))
                    for i in 0..<frameCount {
                        sL[i * stride + offL] = Float(stereoWorkL[i])
                        sR[i * stride + offR] = Float(stereoWorkR[i])
                    }
                    return
                }
                for ch in 0..<chCount {
                    guard let mData = isNonInterleaved ? bufList[ch].mData : bufList.first?.mData else { continue }
                    let samples = mData.assumingMemoryBound(to: Float.self)
                    let offset = isNonInterleaved ? 0 : ch
                    for i in 0..<frameCount { workIn[i] = Double(samples[i * stride + offset]) }
                    filterChannel(ch, count: frameCount)
                    for i in 0..<frameCount { samples[i * stride + offset] = Float(workOut[i]) }
                }
            } else if !isFloat && bitsPerChannel == 16 {
                let scale = 1.0 / 32768.0
                for ch in 0..<chCount {
                    guard let mData = isNonInterleaved ? bufList[ch].mData : bufList.first?.mData else { continue }
                    let samples = mData.assumingMemoryBound(to: Int16.self)
                    let offset = isNonInterleaved ? 0 : ch
                    for i in 0..<frameCount { workIn[i] = Double(samples[i * stride + offset]) * scale }
                    filterChannel(ch, count: frameCount)
                    for i in 0..<frameCount {
                        samples[i * stride + offset] = Int16(max(-32768.0, min(32767.0, workOut[i] * 32767.0)))
                    }
                }
            } else if !isFloat && bitsPerChannel == 32 {
                let scale = 1.0 / 2147483648.0
                for ch in 0..<chCount {
                    guard let mData = isNonInterleaved ? bufList[ch].mData : bufList.first?.mData else { continue }
                    let samples = mData.assumingMemoryBound(to: Int32.self)
                    let offset = isNonInterleaved ? 0 : ch
                    for i in 0..<frameCount { workIn[i] = Double(samples[i * stride + offset]) * scale }
                    filterChannel(ch, count: frameCount)
                    for i in 0..<frameCount {
                        samples[i * stride + offset] = Int32(max(-2147483648.0, min(2147483647.0, workOut[i] * 2147483647.0)))
                    }
                }
            }
        }
    }
}

private func eqTapInit(tap: MTAudioProcessingTap, clientInfo: UnsafeMutableRawPointer?, tapStorageOut: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
    tapStorageOut.pointee = clientInfo
}

private func eqTapFinalize(tap: MTAudioProcessingTap) {
    let raw = MTAudioProcessingTapGetStorage(tap)
    Unmanaged<EqualizerEngine.TapState>.fromOpaque(raw).release()
}

private func eqTapPrepare(tap: MTAudioProcessingTap, maxFrames: CMItemCount, processingFormat: UnsafePointer<AudioStreamBasicDescription>) {
    let state = Unmanaged<EqualizerEngine.TapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let fmt = processingFormat.pointee
    state.sampleRate = fmt.mSampleRate > 0 ? fmt.mSampleRate : 44100.0
    state.channels = Int(max(1, fmt.mChannelsPerFrame))
    state.isNonInterleaved = (fmt.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
    state.isFloat = (fmt.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    state.bitsPerChannel = Int(fmt.mBitsPerChannel)
    state.engine.updateLiveTapFormat(sampleRateHz: Int(state.sampleRate.rounded()), channels: state.channels, bits: state.bitsPerChannel, isFloat: state.isFloat)
    state.resetFilters()
    if !state.loggedFormat {
        state.loggedFormat = true
        BridgeIssueLogger.shared.info("EQ", "Tap prepared sr=\(Int(state.sampleRate))Hz ch=\(state.channels) float=\(state.isFloat) bits=\(state.bitsPerChannel) nonInterleaved=\(state.isNonInterleaved) engine=vDSP_biquadD")
    }
}

private func eqTapUnprepare(tap: MTAudioProcessingTap) {
    let state = Unmanaged<EqualizerEngine.TapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    state.resetFilters()
}

private func eqTapProcess(
    tap: MTAudioProcessingTap,
    numberFrames: CMItemCount,
    flags: MTAudioProcessingTapFlags,
    bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
    numberFramesOut: UnsafeMutablePointer<CMItemCount>,
    flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>
) {
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
    guard status == noErr else { return }
    let state = Unmanaged<EqualizerEngine.TapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    state.process(bufferList: bufferListInOut, frameCount: Int(numberFramesOut.pointee))
}
