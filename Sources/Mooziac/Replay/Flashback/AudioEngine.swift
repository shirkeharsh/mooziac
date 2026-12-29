import Foundation
import AVFoundation
import AudioToolbox
import os

// Thread-safe live audio telemetry fed straight into Metal at 120 Hz.
final class AudioTelemetry: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private var _waveform = [Float](repeating: 0, count: 64)
    private var _bass: Float = 0
    private var _mid: Float = 0
    private var _high: Float = 0
    private var _rms: Float = 0

    func update(samples: UnsafePointer<Float>, count: Int) {
        guard count >= 64 else { return }
        var bins = [Float](repeating: 0, count: 64)
        let step = max(1, count / 64)
        var sumSq: Float = 0, lowE: Float = 0, midE: Float = 0, highE: Float = 0
        for i in 0..<64 {
            var peak: Float = 0
            let s = i * step, e = min(count, s + step)
            for j in s..<e {
                let v = samples[j]; sumSq += v * v
                let av = abs(v); if av > peak { peak = av }
            }
            bins[i] = peak
        }
        var prev = samples[0], smooth: Float = 0
        for i in 0..<count {
            let x = samples[i]
            smooth += 0.045 * (x - smooth)
            let mid = x - smooth, hi = x - prev
            lowE += smooth * smooth; midE += mid * mid; highE += hi * hi
            prev = x
        }
        let inv = 1.0 / Float(count)
        let snap = bins
        let rms = min(1.0, sqrt(sumSq * inv) * 2.4)
        let bass = min(1.0, sqrt(lowE * inv) * 3.8)
        let mid = min(1.0, sqrt(midE * inv) * 2.8)
        let high = min(1.0, sqrt(highE * inv) * 2.2)

        lock.withLock {
            for i in 0..<64 { _waveform[i] = _waveform[i] * 0.56 + snap[i] * 0.44 }
            _rms = _rms * 0.65 + rms * 0.35
            _bass = _bass * 0.52 + bass * 0.48
            _mid = _mid * 0.62 + mid * 0.38
            _high = _high * 0.65 + high * 0.35
        }
    }

    func decay() {
        lock.withLock {
            for i in 0..<64 { _waveform[i] *= 0.85 }
            _rms *= 0.85; _bass *= 0.82; _mid *= 0.85; _high *= 0.85
        }
    }

    func snapshot() -> (waveform: [Float], bass: Float, mid: Float, high: Float, rms: Float) {
        lock.withLock { (_waveform, _bass, _mid, _high, _rms) }
    }
}

// Clean Dual-Deck Passing-By Audio Engine:
//   - Slide 0 (0 -> tunnelDurationMs): Deck A + Deck B overlap songs sweeping L <-> R with pure Doppler EQ & subtle pitch bend.
//   - Breath gap (180 ms): total silence so the #1 drop lands like lightning.
//   - Lock (heroLockTimeMs): pure warm sine sub-bass thump (ZERO white noise / hiss / whoosh!) + #1 chorus wide & sharp.
//   - Slides 02..10: clean, softly ducked chorus music per slide, switching seamlessly!
final class PassingByAudioEngine {
    final class Deck {
        let player = AVAudioPlayerNode()
        let varispeed = AVAudioUnitVarispeed()
        let eq = AVAudioUnitEQ(numberOfBands: 2)
        let mixer = AVAudioMixerNode()
        var activeEventId: String?

        init() {
            eq.bands[0].filterType = .lowPass
            eq.bands[0].frequency = 1400
            eq.bands[0].bandwidth = 0.72
            eq.bands[0].bypass = false

            eq.bands[1].filterType = .parametric
            eq.bands[1].frequency = 3200
            eq.bands[1].bandwidth = 1.4
            eq.bands[1].gain = 0
            eq.bands[1].bypass = false

            varispeed.rate = 1.0
            mixer.outputVolume = 0
            mixer.pan = 0
        }
    }

    let telemetry = AudioTelemetry()
    private let engine = AVAudioEngine()
    private let format = MediaLoader.standardFormat
    private let subMaster = AVAudioMixerNode()
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    ))

    private let deckA = Deck()
    private let deckB = Deck()
    private let bedPlayer = AVAudioPlayerNode()
    private let bedEQ = AVAudioUnitEQ(numberOfBands: 1)
    private let bedMixer = AVAudioMixerNode()
    private let sfxPlayer = AVAudioPlayerNode()

    private var subDropBuf: AVAudioPCMBuffer!
    private var cdPopBuf: AVAudioPCMBuffer!
    private var script: FlashbackScript
    private var tracks: [LoadedTrack] = []
    private var matchedClips: [String: SlideAudioClip] = [:]
    private var activeBedKey: String = ""
    private var isShutDown = false
    private var firedSub = false
    private var firedPopForSlide: Int = -1
    private var activeBedSlide: Int = -1
    private var isSetup = false

    var isMuted: Bool = false {
        didSet { subMaster.outputVolume = isMuted ? 0.0 : 0.86 }
    }

    init(script: FlashbackScript) {
        self.script = script
        generatePureTones()
        buildGraph()
    }

    func updateTracks(_ tracks: [LoadedTrack], matchedClips: [String: SlideAudioClip], script: FlashbackScript) {
        self.script = script
        self.tracks = tracks
        self.matchedClips = matchedClips
        resetPlaybackState()
    }

    private func buildGraph() {
        engine.attach(subMaster)
        engine.attach(limiter)
        subMaster.outputVolume = 0.86
        engine.connect(subMaster, to: limiter, format: format)
        engine.connect(limiter, to: engine.mainMixerNode, format: format)

        for d in [deckA, deckB] {
            engine.attach(d.player); engine.attach(d.varispeed); engine.attach(d.eq); engine.attach(d.mixer)
            engine.connect(d.player, to: d.varispeed, format: format)
            engine.connect(d.varispeed, to: d.eq, format: format)
            engine.connect(d.eq, to: d.mixer, format: format)
            engine.connect(d.mixer, to: subMaster, format: format)
        }

        bedEQ.bands[0].filterType = .lowShelf
        bedEQ.bands[0].frequency = 95
        bedEQ.bands[0].gain = 2.0
        bedEQ.bands[0].bypass = false
        engine.attach(bedPlayer); engine.attach(bedEQ); engine.attach(bedMixer)
        engine.connect(bedPlayer, to: bedEQ, format: format)
        engine.connect(bedEQ, to: bedMixer, format: format)
        engine.connect(bedMixer, to: subMaster, format: format)

        engine.attach(sfxPlayer)
        engine.connect(sfxPlayer, to: subMaster, format: format)

        subMaster.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
            guard let self, let ch = buf.floatChannelData else { return }
            self.telemetry.update(samples: ch[0], count: Int(buf.frameLength))
        }
        engine.prepare()
        isSetup = true
    }

    func ensureStarted() {
        guard isSetup, !isShutDown, !engine.isRunning else { return }
        try? engine.start()
    }

    func pause() {
        if engine.isRunning { engine.pause() }
    }

    func resume() {
        ensureStarted()
    }

    func shutdown() {
        isShutDown = true
        stopAll()
        if engine.isRunning { engine.stop() }
        engine.reset()
    }

    func stopAll() {
        deckA.player.stop(); deckB.player.stop(); bedPlayer.stop(); sfxPlayer.stop()
        deckA.mixer.outputVolume = 0; deckB.mixer.outputVolume = 0; bedMixer.outputVolume = 0
        deckA.activeEventId = nil; deckB.activeEventId = nil; activeBedSlide = -1; activeBedKey = ""
        telemetry.decay()
    }

    func resetPlaybackState() {
        stopAll()
        firedSub = false
        firedPopForSlide = -1
    }

    func update(slideIndex: Int, slideElapsedMs: Double, slideDurationMs: Double,
                desiredClipKey: String?, isPlaying: Bool) {
        guard !isShutDown, isPlaying, !tracks.isEmpty else {
            telemetry.decay()
            return
        }
        ensureStarted()

        // ── SLIDE 0: Marvel 3D Tunnel (Dual-Deck Passing-By -> Silence Breath -> Pure Sub Drop + #1 Lock) ──
        if slideIndex == 0 {
            let inSilence = script.isSilenceGap(atMs: slideElapsedMs)
            let lockMs = script.meta.heroLockTimeMs

            if slideElapsedMs < script.meta.tunnelDurationMs {
                var sA: PassSample?, sB: PassSample?
                for e in script.passEvents {
                    guard let s = script.evaluatePass(e, atMs: slideElapsedMs) else { continue }
                    if e.deck == "B" { sB = s } else { sA = s }
                }
                driveDeck(deckA, sample: sA, inSilence: inSilence)
                driveDeck(deckB, sample: sB, inSilence: inSilence)
                bedMixer.outputVolume = 0
                if activeBedSlide != -1 { bedPlayer.stop(); activeBedSlide = -1; activeBedKey = "" }
                firedSub = false
            } else if inSilence {
                deckA.mixer.outputVolume = 0; deckB.mixer.outputVolume = 0
                bedMixer.outputVolume = 0; sfxPlayer.volume = 0
            } else {
                if deckA.activeEventId != nil { deckA.player.stop(); deckA.activeEventId = nil; deckA.mixer.outputVolume = 0 }
                if deckB.activeEventId != nil { deckB.player.stop(); deckB.activeEventId = nil; deckB.mixer.outputVolume = 0 }

                if !firedSub && slideElapsedMs < lockMs + 220 {
                    firedSub = true
                    if let sub = script.sfxCues.first(where: { $0.type == "sub_drop" }) {
                        sfxPlayer.volume = sub.gain
                        scheduleBuffer(sfxPlayer, buffer: subDropBuf, startOffsetSec: 0, loop: false)
                    }
                }
                let track = tracks[0]
                if activeBedSlide != 0 {
                    activeBedSlide = 0; activeBedKey = "local:\(track.title)"
                    let offset = max(0, (slideElapsedMs - lockMs) / 1000.0)
                    scheduleBuffer(bedPlayer, buffer: track.heroClip, startOffsetSec: offset, loop: true)
                }
                let fadeIn = Float(min(1.0, max(0.0, (slideElapsedMs - lockMs) / 45.0)))
                let tailFade = slideElapsedMs > slideDurationMs - 450
                    ? Float(max(0.0, (slideDurationMs - slideElapsedMs) / 450.0))
                    : 1.0
                bedMixer.outputVolume = 0.92 * fadeIn * tailFade
                bedMixer.pan = 0
            }
            return
        }

        // ── SLIDES 02..11: Play the EXACT song shown on screen (cached matched yt_video_id clip, else local FLAC)! ──
        if deckA.activeEventId != nil { deckA.player.stop(); deckA.activeEventId = nil; deckA.mixer.outputVolume = 0 }
        if deckB.activeEventId != nil { deckB.player.stop(); deckB.activeEventId = nil; deckB.mixer.outputVolume = 0 }

        guard slideIndex < script.slides.count else { return }
        let spec = script.slides[slideIndex]

        let targetKey: String
        let targetBuffer: AVAudioPCMBuffer
        if let cid = desiredClipKey, !cid.isEmpty, let clip = matchedClips[cid] {
            targetKey = "clip:\(cid)"
            targetBuffer = clip.buffer
        } else {
            let t = tracks[spec.trackIndex % tracks.count]
            targetKey = "local:\(t.id)"
            targetBuffer = t.heroClip
        }

        if activeBedKey != targetKey {
            activeBedSlide = slideIndex
            activeBedKey = targetKey
            let startOff = (spec.id == "months") ? 0.0 : max(0, slideElapsedMs / 1000.0)
            scheduleBuffer(bedPlayer, buffer: targetBuffer, startOffsetSec: startOff, loop: true)
        }
        let fi = Float(min(1.0, slideElapsedMs / 280.0))
        let fo = (slideIndex < script.slides.count - 1 && slideElapsedMs > slideDurationMs - 380)
            ? Float(max(0.0, (slideDurationMs - slideElapsedMs) / 380.0))
            : (slideIndex == script.slides.count - 1 && slideElapsedMs > slideDurationMs - 1400
               ? Float(max(0.0, (slideDurationMs - slideElapsedMs) / 1400.0))
               : 1.0)
        let targetVol: Float = slideIndex == script.slides.count - 1 ? 0.72 : 0.56
        bedMixer.outputVolume = targetVol * fi * fo
        bedMixer.pan = 0

        // Clean pure-tone tactile pops: Artist #1 slam (Slide 5 @ 2520ms), CD crack/pop (Slide 7 @ 1950ms), Piñata burst (Slide 11 @ 1050ms)
        if spec.id == "artistReveal" && slideElapsedMs >= 2520 && slideElapsedMs < 2750 && firedPopForSlide != slideIndex {
            firedPopForSlide = slideIndex
            sfxPlayer.volume = 0.62
            scheduleBuffer(sfxPlayer, buffer: cdPopBuf, startOffsetSec: 0, loop: false)
        } else if spec.id == "songReveal" && slideElapsedMs >= 1950 && slideElapsedMs < 2180 && firedPopForSlide != slideIndex {
            firedPopForSlide = slideIndex
            sfxPlayer.volume = 0.82
            scheduleBuffer(sfxPlayer, buffer: cdPopBuf, startOffsetSec: 0, loop: false)
        } else if spec.id == "summary" && slideElapsedMs >= 1050 && slideElapsedMs < 1280 && firedPopForSlide != slideIndex {
            firedPopForSlide = slideIndex
            sfxPlayer.volume = 0.72
            scheduleBuffer(sfxPlayer, buffer: cdPopBuf, startOffsetSec: 0, loop: false)
        } else if slideElapsedMs < 150 && firedPopForSlide == slideIndex {
            firedPopForSlide = -1
        }
    }

    private func driveDeck(_ deck: Deck, sample: PassSample?, inSilence: Bool) {
        guard let sample else {
            deck.mixer.outputVolume *= 0.80
            if deck.mixer.outputVolume < 0.004 && deck.activeEventId != nil {
                deck.player.stop(); deck.activeEventId = nil; deck.mixer.outputVolume = 0
            }
            return
        }
        if deck.activeEventId != sample.event.id {
            deck.activeEventId = sample.event.id
            let t = tracks[sample.event.slotIndex % tracks.count]
            scheduleBuffer(deck.player, buffer: t.passClip, startOffsetSec: max(0, Double(sample.progress) * 1.4), loop: true)
        }
        if inSilence { deck.mixer.outputVolume = 0; return }
        deck.mixer.outputVolume = sample.gain * 0.92
        deck.mixer.pan = sample.pan
        deck.varispeed.rate = sample.dopplerRate
        deck.eq.bands[0].frequency = sample.cutoffHz
        let prox = max(0, 1.0 - abs(sample.phase) * 2.1)
        deck.eq.bands[1].gain = prox * 3.2
    }

    private func scheduleBuffer(_ player: AVAudioPlayerNode, buffer: AVAudioPCMBuffer, startOffsetSec: Double, loop: Bool) {
        player.stop()
        let startFrame = AVAudioFrameCount(max(0, min(Double(buffer.frameLength - 1), startOffsetSec * format.sampleRate)))
        if startFrame > 0 {
            let rem = buffer.frameLength - startFrame
            if rem > 256, let slice = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: rem) {
                for c in 0..<2 {
                    memcpy(slice.floatChannelData![c], buffer.floatChannelData![c].advanced(by: Int(startFrame)), Int(rem) * MemoryLayout<Float>.size)
                }
                slice.frameLength = rem
                player.scheduleBuffer(slice, at: nil, options: [], completionHandler: nil)
                if loop { player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil) }
                player.play()
                return
            }
        }
        player.scheduleBuffer(buffer, at: nil, options: loop ? .loops : [], completionHandler: nil)
        player.play()
    }

    // Pure tonal SFX only — ZERO white noise / hiss / "shsh"!
    private func generatePureTones() {
        let sr = format.sampleRate

        // 1. Warm sine sub-bass drop (68 Hz -> 32 Hz) for #1 Lock
        let n = Int(sr * 2.2)
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        let l = b.floatChannelData![0], r = b.floatChannelData![1]
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / sr
            let freq = 32.0 + 36.0 * exp(-t * 9.0)
            phase += 2 * .pi * freq / sr
            let env = Float(min(1.0, t / 0.012) * exp(-t * 2.15))
            let raw = Float(sin(phase) * 0.85 + sin(phase * 2.0) * 0.14 * exp(-t * 6.5))
            let v = tanh(raw * 1.15) * env
            l[i] = v; r[i] = v
        }
        subDropBuf = b

        // 2. Clean acoustic tactile "pop" (crisp pure-tone pitched bubble/latch snap, zero noise!)
        let pn = Int(sr * 0.18)
        let pb = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(pn))!
        pb.frameLength = AVAudioFrameCount(pn)
        let pl = pb.floatChannelData![0], pr = pb.floatChannelData![1]
        var p1 = 0.0, p2 = 0.0
        for i in 0..<pn {
            let t = Double(i) / sr
            // Quick resonant cork/CD-case pop rising then snapping down cleanly
            let f1 = 105.0 + 420.0 * exp(-t * 58.0)
            let f2 = 980.0 + 520.0 * exp(-t * 90.0)
            p1 += 2 * .pi * f1 / sr
            p2 += 2 * .pi * f2 / sr
            let attack = min(1.0, t / 0.002)
            let body = sin(p1) * exp(-t * 34.0) * 0.86
            let ping = sin(p2) * exp(-t * 145.0) * 0.36
            let v = Float(tanh((body + ping) * 1.25) * attack)
            pl[i] = v; pr[i] = v
        }
        cdPopBuf = pb
    }
}
