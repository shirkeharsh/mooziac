import Foundation
import AVFoundation
import SwiftUI
import Metal
import AppKit
import CoreVideo
import CoreGraphics

// Offline Deterministic MP4 Exporter (`1080×1920`, H.264 + AAC 48kHz Stereo!)
//   1. Mixes the exact 71.2s soundtrack sample-accurately in RAM (< 0.5s):
//        - Slide 01: Dual-deck Doppler passing-by 8 local FLAC hooks + 180ms silence + pure sub drop + #1 FLAC
//        - Slides 02..11: Exact matched song clips (including live 3D spiral month swaps!)
//        - Pure tactile pops on Slide 5 (Artist #1), Slide 7 (CD Crack/Pop), Slide 11 (Piñata Burst)
//   2. Renders each video frame deterministically at exact tMs:
//        - Metal GPU offscreen render (`MetalFlashbackRenderer.renderOffscreenBGRA`)
//        - SwiftUI overlay composited via `ImageRenderer` cleanly over Metal BGRA buffer
//   3. Encodes hardware-accelerated H.264 + AAC directly via AVAssetWriter (zero FFmpeg bloat!).
enum MP4Exporter {
    static let sampleRate: Double = 48000.0
    static let videoWidth: Int = 1080
    static let videoHeight: Int = 1920
    static let fps: Int = 30

    // Lightweight 2-pole RBJ biquad low-pass filter for offline Doppler sweeps
    private struct BiquadLP {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
        var z1L: Float = 0, z2L: Float = 0, z1R: Float = 0, z2R: Float = 0

        mutating func update(cutoffHz: Float, sr: Double) {
            let f = max(120.0, min(Float(sr) * 0.44, cutoffHz))
            let w0 = 2.0 * Float.pi * f / Float(sr)
            let cosW = cos(w0), sinW = sin(w0)
            let alpha = sinW / (2.0 * 0.7071)
            let a0 = 1.0 + alpha
            b0 = ((1.0 - cosW) * 0.5) / a0
            b1 = (1.0 - cosW) / a0
            b2 = b0
            a1 = (-2.0 * cosW) / a0
            a2 = (1.0 - alpha) / a0
        }

        mutating func process(_ l: Float, _ r: Float) -> (Float, Float) {
            let yL = b0 * l + z1L
            z1L = b1 * l - a1 * yL + z2L
            z2L = b2 * l - a2 * yL

            let yR = b0 * r + z1R
            z1R = b1 * r - a1 * yR + z2R
            z2R = b2 * r - a2 * yR
            return (yL, yR)
        }
    }

    static func renderOfflineAudio(controller: FlashbackController) -> AVAudioPCMBuffer {
        let script = controller.script
        let totalMs = script.slides.reduce(0.0) { $0 + $1.durationMs }
        let totalFrames = Int(ceil(totalMs / 1000.0 * sampleRate))
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalFrames))!
        out.frameLength = AVAudioFrameCount(totalFrames)
        let outL = out.floatChannelData![0], outR = out.floatChannelData![1]
        memset(outL, 0, totalFrames * MemoryLayout<Float>.size)
        memset(outR, 0, totalFrames * MemoryLayout<Float>.size)

        let tracks = controller.tracks
        guard !tracks.isEmpty else { return out }

        func mixOneShot(_ buf: [Float], atFrame start: Int, gain: Float) {
            for i in 0..<buf.count {
                let idx = start + i
                if idx < 0 || idx >= totalFrames { break }
                outL[idx] += buf[i] * gain
                outR[idx] += buf[i] * gain
            }
        }

        // Pure sine sub-drop (Slide 01 @ heroLockTimeMs)
        let subLen = Int(sampleRate * 2.2)
        var subSamples = [Float](repeating: 0, count: subLen)
        var subPhase = 0.0
        for i in 0..<subLen {
            let t = Double(i) / sampleRate
            let f = 32.0 + 36.0 * exp(-t * 9.0)
            subPhase += 2 * .pi * f / sampleRate
            subSamples[i] = Float(tanh((sin(subPhase) * 0.85 + sin(subPhase * 2) * 0.14 * exp(-t * 6.5)) * 1.15) * min(1, t / 0.012) * exp(-t * 2.15))
        }

        // Pure tactile pop (Slides 5, 7, 11)
        let popLen = Int(sampleRate * 0.18)
        var popSamples = [Float](repeating: 0, count: popLen)
        var p1 = 0.0, p2 = 0.0
        for i in 0..<popLen {
            let t = Double(i) / sampleRate
            p1 += 2 * .pi * (105.0 + 420.0 * exp(-t * 58.0)) / sampleRate
            p2 += 2 * .pi * (980.0 + 520.0 * exp(-t * 90.0)) / sampleRate
            popSamples[i] = Float(tanh((sin(p1) * exp(-t * 34.0) * 0.86 + sin(p2) * exp(-t * 145.0) * 0.36) * 1.25) * min(1, t / 0.002))
        }

        var cursorFrame = 0
        for (slideIdx, spec) in script.slides.enumerated() {
            let slideFrames = Int(round(spec.durationMs / 1000.0 * sampleRate))

            if slideIdx == 0 {
                // Dual-deck Doppler passing-by events
                let lockFrame = Int(round(script.meta.heroLockTimeMs / 1000.0 * sampleRate))
                for e in script.passEvents {
                    let tr = tracks[e.slotIndex % tracks.count]
                    let src = tr.passClip
                    let srcLen = Int(src.frameLength)
                    let srcL = src.floatChannelData![0], srcR = src.floatChannelData![1]
                    var lp = BiquadLP()
                    var readPos: Double = 0
                    let fStart = max(0, Int(e.startMs / 1000.0 * sampleRate))
                    let fEnd = min(slideFrames, Int(e.endMs / 1000.0 * sampleRate))
                    for f in fStart..<fEnd {
                        let ms = Double(f) / sampleRate * 1000.0
                        guard let ps = script.evaluatePass(e, atMs: ms), !script.isSilenceGap(atMs: ms) else { continue }
                        if (f - fStart) % 64 == 0 { lp.update(cutoffHz: ps.cutoffHz, sr: sampleRate) }
                        let i0 = Int(readPos) % max(1, srcLen)
                        let sL = srcL[i0], sR = srcR[i0]
                        readPos += Double(ps.dopplerRate)
                        let (flL, flR) = lp.process(sL, sR)
                        let panAngle = (ps.pan + 1.0) * 0.25 * Float.pi
                        let g = ps.gain * 0.86
                        let outIdx = cursorFrame + f
                        if outIdx < totalFrames {
                            outL[outIdx] += flL * cos(panAngle) * g
                            outR[outIdx] += flR * sin(panAngle) * g
                        }
                    }
                }
                // Sub drop + #1 local FLAC
                mixOneShot(subSamples, atFrame: cursorFrame + lockFrame, gain: 0.72)
                let hero = tracks[0].heroClip
                let hLen = Int(hero.frameLength)
                let hL = hero.floatChannelData![0], hR = hero.floatChannelData![1]
                for f in lockFrame..<slideFrames {
                    let ms = Double(f) / sampleRate * 1000.0
                    let fadeIn = Float(min(1.0, (ms - script.meta.heroLockTimeMs) / 45.0))
                    let tail = ms > spec.durationMs - 450 ? Float(max(0, (spec.durationMs - ms) / 450.0)) : 1.0
                    let si = (f - lockFrame) % max(1, hLen)
                    let outIdx = cursorFrame + f
                    if outIdx < totalFrames {
                        outL[outIdx] += hL[si] * 0.84 * fadeIn * tail
                        outR[outIdx] += hR[si] * 0.84 * fadeIn * tail
                    }
                }
            } else {
                // Slides 02..11: exact matched song clip (including live 3D spiral month swaps!)
                var lastKey = ""
                var clipStartLocalFrame = 0
                for f in 0..<slideFrames {
                    let ms = Double(f) / sampleRate * 1000.0
                    let desired = controller.desiredClip(for: slideIdx, ms: ms)?.key
                    let buf: AVAudioPCMBuffer
                    let key: String
                    if let cid = desired, let clip = controller.matchedClips[cid] {
                        buf = clip.buffer; key = cid
                    } else {
                        let tr = tracks[spec.trackIndex % tracks.count]
                        buf = tr.heroClip; key = "local:\(tr.id)"
                    }
                    if key != lastKey {
                        lastKey = key
                        clipStartLocalFrame = f
                    }
                    let bLen = max(1, Int(buf.frameLength))
                    let si = (f - clipStartLocalFrame) % bLen
                    let fi = Float(min(1.0, ms / 280.0))
                    let fo: Float = (slideIdx < script.slides.count - 1 && ms > spec.durationMs - 380)
                        ? Float(max(0, (spec.durationMs - ms) / 380.0))
                        : (slideIdx == script.slides.count - 1 && ms > spec.durationMs - 1400
                           ? Float(max(0, (spec.durationMs - ms) / 1400.0)) : 1.0)
                    let swapFade = Float(min(1.0, Double(f - clipStartLocalFrame) / (sampleRate * 0.08)))
                    let g: Float = (slideIdx == script.slides.count - 1 ? 0.72 : 0.56) * fi * fo * swapFade
                    let outIdx = cursorFrame + f
                    if outIdx < totalFrames {
                        outL[outIdx] += buf.floatChannelData![0][si] * g
                        outR[outIdx] += buf.floatChannelData![1][si] * g
                    }
                }
                if spec.id == "artistReveal" { mixOneShot(popSamples, atFrame: cursorFrame + Int(2.52 * sampleRate), gain: 0.62) }
                if spec.id == "songReveal"   { mixOneShot(popSamples, atFrame: cursorFrame + Int(1.95 * sampleRate), gain: 0.80) }
                if spec.id == "summary"      { mixOneShot(popSamples, atFrame: cursorFrame + Int(1.05 * sampleRate), gain: 0.72) }
            }
            cursorFrame += slideFrames
        }

        // Gentle soft-clip limiter so output never distorts
        for i in 0..<totalFrames {
            outL[i] = tanh(outL[i] * 0.92)
            outR[i] = tanh(outR[i] * 0.92)
        }
        return out
    }

    @MainActor
    static func exportMP4(controller: FlashbackController, to outputURL: URL,
                          onProgress: @escaping (String) -> Void) async -> Bool {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory
        let stamp = UUID().uuidString.prefix(8)
        let videoOnlyURL = tmpDir.appendingPathComponent("fb_vid_\(stamp).mp4")
        let audioOnlyURL = tmpDir.appendingPathComponent("fb_aud_\(stamp).m4a")
        defer {
            try? fm.removeItem(at: videoOnlyURL)
            try? fm.removeItem(at: audioOnlyURL)
        }
        try? fm.removeItem(at: outputURL)

        guard let device = MTLCreateSystemDefaultDevice(),
              let writer = try? AVAssetWriter(outputURL: videoOnlyURL, fileType: .mp4) else {
            return false
        }

        // 1. Mix exact offline audio buffer & write AAC directly via AVAudioFile (< 0.8s, zero deadlock!)
        onProgress("Mixing audio…")
        let audioBuf = renderOfflineAudio(controller: controller)
        let aacSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000
        ]
        do {
            let audioFile = try AVAudioFile(
                forWriting: audioOnlyURL,
                settings: aacSettings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
            try audioFile.write(from: audioBuf)
        } catch {
            print("MP4_AUDIO_FILE_ERR: \(error)")
            fflush(stdout)
            return false
        }

        // 2. Setup video-only H.264 writer (NO audio track -> zero AVAssetWriter interleaving stall!)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: videoWidth,
            AVVideoHeightKey: videoHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 8_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: fps * 2
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: videoWidth,
            kCVPixelBufferHeightKey as String: videoHeight
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: adaptorAttrs)
        guard writer.canAdd(videoInput) else { return false }
        writer.add(videoInput)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        let metal = MetalFlashbackRenderer(
            device: device, script: controller.script, audioTelemetry: AudioTelemetry(),
            getState: { (0, 0, true, false, 1.0) }
        )
        metal.uploadMedia(tracks: controller.tracks, extraCovers: controller.extraCovers, generation: 1)
        metal.uploadGraph(dayPlays: controller.stats.dayPlays, busiestRaw: controller.stats.busiestDayRaw, peakHour: controller.stats.peakHour)

        let totalMs = controller.script.slides.reduce(0.0) { $0 + $1.durationMs }
        let totalFrames = Int(round(totalMs / 1000.0 * Double(fps)))
        let overlayScale = CGFloat(videoWidth) / 405.0
        let rootViewHelper = FlashbackRootView(controller: controller)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        var lastPct = -1

        for frameIdx in 0..<totalFrames {
            if writer.status != .writing {
                print("MP4_WRITER_ABORT frame=\(frameIdx) status=\(writer.status.rawValue) err=\(String(describing: writer.error))")
                fflush(stdout)
                return false
            }
            let globalMs = Double(frameIdx) / Double(fps) * 1000.0
            let (sIdx, sMs) = resolveSlide(script: controller.script, globalMs: globalMs)

            let pct = Int(Double(frameIdx + 1) / Double(max(1, totalFrames)) * 100.0)
            if pct / 10 != lastPct / 10 || frameIdx == totalFrames - 1 {
                lastPct = pct
                onProgress("Exporting \(pct)%")
            }

            while !videoInput.isReadyForMoreMediaData && writer.status == .writing {
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
            guard writer.status == .writing, let pool = adaptor.pixelBufferPool else { continue }
            var pbOpt: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOpt)
            guard let pb = pbOpt else { continue }

            autoreleasepool {
                CVPixelBufferLockBaseAddress(pb, [])
                if let base = CVPixelBufferGetBaseAddress(pb) {
                    let bpr = CVPixelBufferGetBytesPerRow(pb)
                    metal.renderOffscreenBGRA(slideIdx: sIdx, slideMs: sMs, navDir: 1.0,
                                              width: videoWidth, height: videoHeight,
                                              into: base, bytesPerRow: bpr)

                    let ovView = rootViewHelper.exportOverlay(slideIdx: sIdx, ms: sMs)
                        .frame(width: 405, height: 720)
                    let renderer = ImageRenderer(content: ovView)
                    renderer.scale = overlayScale
                    renderer.isOpaque = false
                    if let ovImg = renderer.cgImage,
                       let ctx = CGContext(data: base, width: videoWidth, height: videoHeight,
                                           bitsPerComponent: 8, bytesPerRow: bpr,
                                           space: colorSpace, bitmapInfo: bitmapInfo) {
                        ctx.draw(ovImg, in: CGRect(x: 0, y: 0, width: videoWidth, height: videoHeight))
                    }
                }
                CVPixelBufferUnlockBaseAddress(pb, [])
            }

            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))
            if !adaptor.append(pb, withPresentationTime: pts) {
                print("MP4_VIDEO_APPEND_FAIL frame=\(frameIdx) err=\(String(describing: writer.error))")
                fflush(stdout)
                return false
            }
        }
        onProgress("Finalizing video…")
        videoInput.markAsFinished()
        await withCheckedContinuation { cont in
            writer.finishWriting { cont.resume() }
        }
        guard writer.status == .completed else {
            print("MP4_VIDEO_FINISH_FAIL status=\(writer.status.rawValue) err=\(String(describing: writer.error))")
            fflush(stdout)
            return false
        }

        // 3. Lossless passthrough mux: H.264 video + AAC 48kHz stereo -> final MP4 (< 0.2s!)
        onProgress("Muxing MP4…")
        let comp = AVMutableComposition()
        let vAsset = AVURLAsset(url: videoOnlyURL)
        let aAsset = AVURLAsset(url: audioOnlyURL)
        guard let srcV = try? await vAsset.loadTracks(withMediaType: .video).first,
              let srcA = try? await aAsset.loadTracks(withMediaType: .audio).first,
              let dstV = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let dstA = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            print("MP4_MUX_TRACK_ERR")
            fflush(stdout)
            return false
        }
        let vDur = (try? await vAsset.load(.duration)) ?? .zero
        let aDur = (try? await aAsset.load(.duration)) ?? vDur
        let minDur = CMTimeMinimum(vDur, aDur)
        do {
            try dstV.insertTimeRange(CMTimeRange(start: .zero, duration: minDur), of: srcV, at: .zero)
            try dstA.insertTimeRange(CMTimeRange(start: .zero, duration: minDur), of: srcA, at: .zero)
        } catch {
            print("MP4_MUX_INSERT_ERR: \(error)")
            fflush(stdout)
            return false
        }

        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            return false
        }
        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        await session.export()
        if session.status != .completed {
            print("MP4_EXPORT_SESSION_FAIL status=\(session.status.rawValue) err=\(String(describing: session.error))")
            fflush(stdout)
            return false
        }
        return true
    }

    private static func resolveSlide(script: FlashbackScript, globalMs: Double) -> (Int, Double) {
        var acc = 0.0
        for (i, s) in script.slides.enumerated() {
            if globalMs < acc + s.durationMs {
                return (i, globalMs - acc)
            }
            acc += s.durationMs
        }
        let last = script.slides.count - 1
        return (last, script.slides[last].durationMs)
    }
}
