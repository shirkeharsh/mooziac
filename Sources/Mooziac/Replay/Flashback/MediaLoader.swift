import Foundation
import AVFoundation
import AppKit
import ImageIO
import SQLite3
import simd

struct LoadedTrack: Identifiable {
    let id: Int
    let title: String
    let artist: String
    let album: String
    let fileURL: URL?
    let passClip: AVAudioPCMBuffer       // 5.5s high-energy chorus hook (48kHz stereo Float32)
    let heroClip: AVAudioPCMBuffer       // 16s chorus hook for #1 lock + chapter bed
    let hookStartSec: Double
    let durationSec: Double
    let coverImage: CGImage
    let accentColor: SIMD3<Float>
}

struct MonthChapter: Identifiable {
    let id: String
    let label: String
    let plays: Int
    let topTrack: String
    let artworkURL: String
    let ytVideoId: String
}

struct RankedEntry: Identifiable {
    let id: Int
    let name: String
    let subtitle: String
    let plays: Int
    let artworkURL: String
    let ytVideoId: String
}

struct SlideAudioClip {
    let key: String          // yt_video_id
    let title: String
    let buffer: AVAudioPCMBuffer
}

struct ListeningStats {
    let spanLabel: String
    let totalPlays: Int
    let totalMinutes: Int
    let totalHours: Int
    let activeDays: Int
    let streakDays: Int
    let uniqueTracks: Int
    let uniqueArtists: Int
    let discoveryPct: Int
    let hourlyPlays: [Int]               // 24 buckets
    let peakHour: Int
    let peakHourPlays: Int
    let afternoonPct: Int
    let lateNightPct: Int
    let morningPct: Int
    let busiestDayRaw: String            // e.g. "2026-11-22"
    let busiestDayLabel: String          // e.g. "November 22"
    let busiestDayPlays: Int
    let busiestDayTopLine: String        // e.g. "Led by SILENCE & Makhna"
    let busiestDayArtworkURL: String
    let busiestDayVideoId: String
    let busiestDaySongTitle: String
    let topArtistVideoId: String
    let topArtistSongTitle: String
    let topArtistAltVideoId: String
    let topArtistAltSongTitle: String
    let dayPlays: [String: Int]          // "YYYY-MM-DD" -> play count
    let topArtists: [RankedEntry]
    let topHistoryTracks: [RankedEntry]
    let months: [MonthChapter]
    let sourceLabel: String

    static func fallback(trackCount: Int) -> ListeningStats {
        ListeningStats(
            spanLabel: "SEP – DEC 2026",
            totalPlays: max(trackCount * 42, 336),
            totalMinutes: max(trackCount * 150, 1200),
            totalHours: max(trackCount * 3, 20),
            activeDays: 42,
            streakDays: 11,
            uniqueTracks: max(trackCount * 36, 288),
            uniqueArtists: max(trackCount * 18, 144),
            discoveryPct: 92,
            hourlyPlays: [8,6,12,7,3,1,1,0,1,2,2,4,9,18,22,26,34,44,24,25,20,18,14,12],
            peakHour: 17,
            peakHourPlays: 44,
            afternoonPct: 44,
            lateNightPct: 28,
            morningPct: 4,
            busiestDayRaw: "2026-11-22",
            busiestDayLabel: "November 22",
            busiestDayPlays: 48,
            busiestDayTopLine: "Your loudest day on repeat",
            busiestDayArtworkURL: "",
            busiestDayVideoId: "",
            busiestDaySongTitle: "",
            topArtistVideoId: "",
            topArtistSongTitle: "",
            topArtistAltVideoId: "",
            topArtistAltSongTitle: "",
            dayPlays: ["2026-11-22": 48],
            topArtists: [RankedEntry(id: 0, name: "Your Library", subtitle: "", plays: 42, artworkURL: "", ytVideoId: "")],
            topHistoryTracks: [],
            months: [],
            sourceLabel: "Library Demo"
        )
    }
}

enum MediaLoader {
    static let targetSampleRate: Double = 48000.0
    static let standardFormat = AVAudioFormat(standardFormatWithSampleRate: targetSampleRate, channels: 2)!

    static func defaultAudioFolder() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("Mooziac/Replay2026/clips", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func isSupportedAudio(_ url: URL) -> Bool {
        ["flac", "mp3", "m4a", "wav", "aac", "aiff", "aif", "caf"].contains(url.pathExtension.lowercased())
    }

    static func loadTracks(from folder: URL?, maxCount: Int = 8) -> (tracks: [LoadedTrack], extraCovers: [CGImage], folder: URL?) {
        let dir = folder ?? defaultAudioFolder()
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey])) ?? [])
            .filter { isSupportedAudio($0) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }

        let thumbURLs = loadCachedThumbnailURLs()
        var tracks: [LoadedTrack] = []

        for (idx, url) in files.prefix(maxCount).enumerated() {
            let meta = parseMetadata(from: url)
            let decoded = decodePeakClips(from: url)
            let cover = extractCoverArt(from: url)
                ?? (thumbURLs.isEmpty ? nil : loadImage(from: thumbURLs[idx % thumbURLs.count]))
                ?? makePlaceholderCover(index: idx)
            let accent = extractAccentColor(from: cover, fallbackIndex: idx)

            tracks.append(LoadedTrack(
                id: idx,
                title: meta.title,
                artist: meta.artist,
                album: meta.album,
                fileURL: url,
                passClip: decoded.passClip,
                heroClip: decoded.heroClip,
                hookStartSec: decoded.hookStartSec,
                durationSec: decoded.durationSec,
                coverImage: cover,
                accentColor: accent
            ))
        }

        if tracks.isEmpty {
            let titles = [
                ("Midnight Reel", "Mooziac Demo"), ("Gold Horizon", "Mooziac Demo"),
                ("Amber Drive", "Mooziac Demo"), ("Velvet Echo", "Mooziac Demo"),
                ("70mm Frame", "Mooziac Demo"), ("Night Pulse", "Mooziac Demo"),
                ("Silver Orbit", "Mooziac Demo"), ("Afterglow", "Mooziac Demo")
            ]
            for i in 0..<8 {
                let chord = makeDemoChordBuffer(index: i, seconds: 16.0)
                let cover = (thumbURLs.isEmpty ? nil : loadImage(from: thumbURLs[i % thumbURLs.count]))
                    ?? makePlaceholderCover(index: i)
                tracks.append(LoadedTrack(
                    id: i, title: titles[i].0, artist: titles[i].1, album: "Replay ’26",
                    fileURL: nil,
                    passClip: sliceBuffer(chord, startFrame: 0, frameCount: Int(5.5 * targetSampleRate)),
                    heroClip: chord, hookStartSec: 0, durationSec: 20,
                    coverImage: cover, accentColor: extractAccentColor(from: cover, fallbackIndex: i)
                ))
            }
            var fallbackExtras: [CGImage] = []
            for u in thumbURLs.prefix(12) {
                if let img = loadImage(from: u), img.width >= 180 {
                    fallbackExtras.append(img)
                    if fallbackExtras.count >= 8 { break }
                }
            }
            return (tracks, fallbackExtras, nil)
        }

        var ordered = tracks
        while ordered.count < maxCount {
            let src = tracks[ordered.count % tracks.count]
            ordered.append(LoadedTrack(
                id: ordered.count, title: src.title, artist: src.artist, album: src.album,
                fileURL: src.fileURL, passClip: src.passClip, heroClip: src.heroClip,
                hookStartSec: src.hookStartSec, durationSec: src.durationSec,
                coverImage: src.coverImage, accentColor: src.accentColor
            ))
        }

        // Load up to 8 extra cached thumbnails strictly for rich deep-tunnel plate variety (16 distinct plates total!)
        var extras: [CGImage] = []
        for u in thumbURLs.prefix(12) {
            if let img = loadImage(from: u), img.width >= 180 {
                extras.append(img)
                if extras.count >= 8 { break }
            }
        }
        return (ordered, extras, dir)
    }

    // MARK: - Audio Decoding + Peak-Energy Chorus/Hook Finder

    private static func decodePeakClips(from url: URL) -> (passClip: AVAudioPCMBuffer, heroClip: AVAudioPCMBuffer, hookStartSec: Double, durationSec: Double) {
        let passSec = 5.5, heroSec = 16.0
        guard let file = try? AVAudioFile(forReading: url) else {
            let demo = makeDemoChordBuffer(index: 0, seconds: heroSec)
            return (sliceBuffer(demo, startFrame: 0, frameCount: Int(passSec * targetSampleRate)), demo, 0, heroSec)
        }

        let srcFmt = file.processingFormat
        let srcRate = srcFmt.sampleRate
        let totalFrames = AVAudioFramePosition(file.length)
        let durationSec = srcRate > 0 ? Double(totalFrames) / srcRate : 0

        let windowSec = 0.65
        let scanStart = durationSec > 30 ? durationSec * 0.16 : 0.0
        let scanEnd = durationSec > 30 ? max(scanStart + 1.0, durationSec * 0.78 - heroSec) : max(0.0, durationSec - passSec)
        let steps = durationSec > 25 ? 16 : 4
        var bestStart = scanStart
        var bestScore: Float = -1

        let scanFrames = AVAudioFrameCount(max(512, min(srcRate * windowSec, Double(totalFrames))))
        if let probe = AVAudioPCMBuffer(pcmFormat: srcFmt, frameCapacity: scanFrames) {
            for i in 0..<steps {
                let frac = steps == 1 ? 0.5 : Double(i) / Double(steps - 1)
                let t = scanStart + (scanEnd - scanStart) * frac
                file.framePosition = AVAudioFramePosition(max(0, min(Double(totalFrames) - Double(scanFrames), t * srcRate)))
                probe.frameLength = 0
                if (try? file.read(into: probe, frameCount: scanFrames)) != nil, probe.frameLength > 0 {
                    let s = energyScore(probe)
                    if s > bestScore { bestScore = s; bestStart = t }
                }
            }
        }

        let heroReadStart = max(0.0, min(max(0.0, durationSec - heroSec), bestStart - 0.8))
        let heroClip = readAndConvert(file: file, startSec: heroReadStart, durationSec: heroSec)
            ?? makeDemoChordBuffer(index: 0, seconds: heroSec)
        let passOffsetFrames = min(max(0, Int(0.8 * targetSampleRate)), max(0, Int(heroClip.frameLength) - Int(passSec * targetSampleRate)))
        let passClip = sliceBuffer(heroClip, startFrame: passOffsetFrames, frameCount: Int(passSec * targetSampleRate))

        normalizePeak(passClip, targetPeak: 0.88)
        normalizePeak(heroClip, targetPeak: 0.90)
        return (passClip, heroClip, bestStart, durationSec)
    }

    private static func energyScore(_ buf: AVAudioPCMBuffer) -> Float {
        guard let ch = buf.floatChannelData else { return 0 }
        let n = Int(buf.frameLength)
        guard n > 0 else { return 0 }
        var sumSq: Float = 0, peak: Float = 0, count = 0
        for c in 0..<Int(buf.format.channelCount) {
            let ptr = ch[c]
            var i = 0
            while i < n {
                let v = ptr[i]; sumSq += v * v
                let av = abs(v); if av > peak { peak = av }
                count += 1; i += 4
            }
        }
        return sqrt(sumSq / max(1, Float(count))) * 0.85 + peak * 0.15
    }

    private static func readAndConvert(file: AVAudioFile, startSec: Double, durationSec: Double) -> AVAudioPCMBuffer? {
        let srcFmt = file.processingFormat, srcRate = srcFmt.sampleRate
        let total = AVAudioFramePosition(file.length)
        let startFrame = AVAudioFramePosition(max(0, min(Double(max(0, total - 1)), startSec * srcRate)))
        let wantFrames = AVAudioFrameCount(max(1024, min(Double(total - startFrame), durationSec * srcRate)))
        file.framePosition = startFrame
        guard let srcBuf = AVAudioPCMBuffer(pcmFormat: srcFmt, frameCapacity: wantFrames) else { return nil }
        guard (try? file.read(into: srcBuf, frameCount: wantFrames)) != nil, srcBuf.frameLength > 0 else { return nil }

        let targetFrames = AVAudioFrameCount(durationSec * targetSampleRate)
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: standardFormat, frameCapacity: targetFrames) else { return nil }

        if srcFmt.sampleRate == targetSampleRate && srcFmt.channelCount == 2 && srcFmt.commonFormat == .pcmFormatFloat32 && !srcFmt.isInterleaved {
            let copy = min(Int(srcBuf.frameLength), Int(targetFrames))
            for c in 0..<2 {
                memcpy(outBuf.floatChannelData![c], srcBuf.floatChannelData![c], copy * MemoryLayout<Float>.size)
            }
            outBuf.frameLength = AVAudioFrameCount(copy)
        } else if let conv = AVAudioConverter(from: srcFmt, to: standardFormat) {
            var consumed = false
            var err: NSError?
            let st = conv.convert(to: outBuf, error: &err) { _, status in
                if consumed { status.pointee = .endOfStream; return nil }
                consumed = true; status.pointee = .haveData; return srcBuf
            }
            if st == .error || outBuf.frameLength == 0 { return nil }
        } else {
            return nil
        }

        applyEdgeFades(outBuf, fadeInMs: 28, fadeOutMs: 140)
        return outBuf
    }

    private static func sliceBuffer(_ src: AVAudioPCMBuffer, startFrame: Int, frameCount: Int) -> AVAudioPCMBuffer {
        let out = AVAudioPCMBuffer(pcmFormat: standardFormat, frameCapacity: AVAudioFrameCount(frameCount))!
        let avail = max(0, min(frameCount, Int(src.frameLength) - startFrame))
        for c in 0..<2 {
            memset(out.floatChannelData![c], 0, frameCount * MemoryLayout<Float>.size)
            if avail > 0 {
                memcpy(out.floatChannelData![c], src.floatChannelData![c].advanced(by: startFrame), avail * MemoryLayout<Float>.size)
            }
        }
        out.frameLength = AVAudioFrameCount(frameCount)
        applyEdgeFades(out, fadeInMs: 22, fadeOutMs: 80)
        return out
    }

    private static func applyEdgeFades(_ buf: AVAudioPCMBuffer, fadeInMs: Double, fadeOutMs: Double) {
        let n = Int(buf.frameLength)
        guard n > 0, let ch = buf.floatChannelData else { return }
        let fi = min(n / 2, Int(targetSampleRate * fadeInMs / 1000.0))
        let fo = min(n / 2, Int(targetSampleRate * fadeOutMs / 1000.0))
        for i in 0..<fi { let g = Float(i) / max(1, Float(fi)); ch[0][i] *= g; ch[1][i] *= g }
        for i in 0..<fo { let g = Float(i) / max(1, Float(fo)); let k = n - 1 - i; ch[0][k] *= g; ch[1][k] *= g }
    }

    private static func normalizePeak(_ buf: AVAudioPCMBuffer, targetPeak: Float) {
        let n = Int(buf.frameLength)
        guard n > 0, let ch = buf.floatChannelData else { return }
        var peak: Float = 0.0001
        for c in 0..<2 {
            let ptr = ch[c]; var i = 0
            while i < n { let av = abs(ptr[i]); if av > peak { peak = av }; i += 2 }
        }
        let gain = min(3.5, targetPeak / peak)
        for c in 0..<2 {
            let ptr = ch[c]; for i in 0..<n { ptr[i] *= gain }
        }
    }

    private static func makeDemoChordBuffer(index: Int, seconds: Double) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(seconds * targetSampleRate)
        let buf = AVAudioPCMBuffer(pcmFormat: standardFormat, frameCapacity: frames)!
        buf.frameLength = frames
        let roots: [Double] = [130.81, 146.83, 164.81, 174.61, 196.00, 220.00, 246.94, 261.63]
        let root = roots[index % roots.count]
        let l = buf.floatChannelData![0], r = buf.floatChannelData![1]
        for i in 0..<Int(frames) {
            let t = Double(i) / targetSampleRate
            let pulse = 0.58 + 0.42 * pow(max(0, sin(t * 2 * .pi * 2.0)), 3.0)
            let s = sin(2 * .pi * root * t) * 0.30 + sin(2 * .pi * root * 1.5 * t) * 0.16 + sin(2 * .pi * root * 2.0 * t) * 0.10
            let v = Float(s * pulse * 0.72)
            l[i] = v; r[i] = v
        }
        applyEdgeFades(buf, fadeInMs: 40, fadeOutMs: 250)
        return buf
    }

    // MARK: - Metadata & Native FLAC Picture Block Parser

    private static func cleanMeta(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "\\s*,\\s*,+", with: ",", options: .regularExpression)
        out = out.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        out = out.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",|-")))
        return out
    }

    static func shortArtistLabel(_ raw: String, maxChars: Int = 34) -> String {
        let cleaned = cleanMeta(raw)
        if cleaned.count <= maxChars { return cleaned }
        let parts = cleaned.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if parts.count >= 2 {
            let pair = "\(parts[0]), \(parts[1])"
            if pair.count <= maxChars { return pair + " +" }
        }
        return parts.first ?? String(cleaned.prefix(maxChars))
    }

    private static func parseMetadata(from url: URL) -> (title: String, artist: String, album: String) {
        let base = url.deletingPathExtension().lastPathComponent
        let parts = base.components(separatedBy: " - ")
        var title = parts.first?.trimmingCharacters(in: .whitespaces) ?? base
        var artist = parts.count > 1 ? parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces) : "Local Track"
        var album = ""

        if let vorbis = readFLACVorbisTags(url) {
            if let t = vorbis["TITLE"], !t.isEmpty { title = t }
            if let a = vorbis["ARTIST"], !a.isEmpty { artist = a }
            if let al = vorbis["ALBUM"], !al.isEmpty { album = al }
        } else {
            let asset = AVURLAsset(url: url)
            for item in asset.commonMetadata {
                guard let key = item.commonKey else { continue }
                if key == .commonKeyTitle, let v = item.stringValue, !v.isEmpty { title = v }
                if key == .commonKeyArtist, let v = item.stringValue, !v.isEmpty { artist = v }
                if key == .commonKeyAlbumName, let v = item.stringValue, !v.isEmpty { album = v }
            }
        }
        return (cleanMeta(title), cleanMeta(artist), cleanMeta(album))
    }

    private static func extractCoverArt(from url: URL) -> CGImage? {
        if url.pathExtension.lowercased() == "flac", let data = readFLACPictureBlock(url) {
            return decodeCGImage(from: data)
        }
        let asset = AVURLAsset(url: url)
        for item in asset.commonMetadata where item.commonKey == .commonKeyArtwork {
            if let data = item.dataValue, let img = decodeCGImage(from: data) { return img }
        }
        return nil
    }

    private static func readFLACPictureBlock(_ url: URL) -> Data? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let magic = try? fh.read(upToCount: 4), magic == Data("fLaC".utf8) else { return nil }
        for _ in 0..<32 {
            guard let hdr = try? fh.read(upToCount: 4), hdr.count == 4 else { break }
            let isLast = (hdr[0] & 0x80) != 0, blockType = hdr[0] & 0x7F
            let length = (Int(hdr[1]) << 16) | (Int(hdr[2]) << 8) | Int(hdr[3])
            if blockType == 6, length > 32, length < 25_000_000 {
                guard let d = try? fh.read(upToCount: length), d.count == length else { break }
                var off = 4
                func be32(_ o: Int) -> Int {
                    guard o + 4 <= d.count else { return 0 }
                    return (Int(d[o]) << 24) | (Int(d[o + 1]) << 16) | (Int(d[o + 2]) << 8) | Int(d[o + 3])
                }
                off += 4 + be32(off)
                off += 4 + be32(off)
                off += 16
                let dataLen = be32(off); off += 4
                if dataLen > 0 && off + dataLen <= d.count { return d.subdata(in: off..<(off + dataLen)) }
            } else {
                try? fh.seek(toOffset: ((try? fh.offset()) ?? 0) + UInt64(length))
            }
            if isLast { break }
        }
        return nil
    }

    private static func readFLACVorbisTags(_ url: URL) -> [String: String]? {
        guard url.pathExtension.lowercased() == "flac",
              let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let magic = try? fh.read(upToCount: 4), magic == Data("fLaC".utf8) else { return nil }
        for _ in 0..<16 {
            guard let hdr = try? fh.read(upToCount: 4), hdr.count == 4 else { break }
            let isLast = (hdr[0] & 0x80) != 0, blockType = hdr[0] & 0x7F
            let length = (Int(hdr[1]) << 16) | (Int(hdr[2]) << 8) | Int(hdr[3])
            if blockType == 4, length > 8, length < 2_000_000 {
                guard let d = try? fh.read(upToCount: length), d.count == length else { break }
                func le32(_ o: Int) -> Int {
                    guard o + 4 <= d.count else { return 0 }
                    return Int(d[o]) | (Int(d[o + 1]) << 8) | (Int(d[o + 2]) << 16) | (Int(d[o + 3]) << 24)
                }
                var off = 0; off += 4 + le32(off)
                let count = min(128, le32(off)); off += 4
                var out: [String: String] = [:]
                for _ in 0..<count {
                    let len = le32(off); off += 4
                    if len <= 0 || off + len > d.count { break }
                    if let s = String(data: d.subdata(in: off..<(off + len)), encoding: .utf8),
                       let eq = s.firstIndex(of: "=") {
                        out[s[..<eq].uppercased()] = String(s[s.index(after: eq)...])
                    }
                    off += len
                }
                return out
            } else {
                try? fh.seek(toOffset: ((try? fh.offset()) ?? 0) + UInt64(length))
            }
            if isLast { break }
        }
        return nil
    }

    private static func decodeCGImage(from data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private static func loadImage(from url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private static func loadCachedThumbnailURLs() -> [URL] {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/Mooziac/Thumbnails")
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["jpg", "jpeg", "png", "webp"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func makePlaceholderCover(index: Int) -> CGImage {
        let s = 512
        let ctx = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let c1 = NSColor(hue: CGFloat(0.08 + Double(index) * 0.06).truncatingRemainder(dividingBy: 1.0), saturation: 0.55, brightness: 0.72, alpha: 1).cgColor
        let c2 = NSColor(red: 0.05, green: 0.08, blue: 0.14, alpha: 1).cgColor
        let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [c1, c2] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
        ctx.setStrokeColor(NSColor(red: 0.91, green: 0.77, blue: 0.53, alpha: 0.55).cgColor)
        ctx.setLineWidth(10)
        ctx.strokeEllipse(in: CGRect(x: 118, y: 118, width: 276, height: 276))
        return ctx.makeImage()!
    }

    private static func extractAccentColor(from image: CGImage, fallbackIndex: Int) -> SIMD3<Float> {
        let s = 16
        var pixels = [UInt8](repeating: 0, count: s * s * 4)
        guard let ctx = CGContext(data: &pixels, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return .init(0.91, 0.77, 0.53)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: s, height: s))
        var best = SIMD3<Float>(0.91, 0.77, 0.53), bestScore: Float = -1
        for i in 0..<(s * s) {
            let r = Float(pixels[i * 4]) / 255.0
            let g = Float(pixels[i * 4 + 1]) / 255.0
            let b = Float(pixels[i * 4 + 2]) / 255.0
            let mx = max(r, max(g, b)), mn = min(r, min(g, b))
            let sat = mx > 0.05 ? (mx - mn) / mx : 0
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let sc = sat * (1.0 - abs(lum - 0.56) * 1.4)
            if sc > bestScore { bestScore = sc; best = .init(r, g, b) }
        }
        let mx = max(best.x, max(best.y, best.z))
        if mx < 0.15 { return .init(0.91, 0.77, 0.53) }
        return simd_clamp(best * (0.95 / max(0.35, mx)), .init(repeating: 0.14), .init(repeating: 1.0))
    }

    // MARK: - Rich Read-Only Mooziac SQLite Stats (matches mooziac-flashback.html chapters 1:1)

    static func loadListeningStats(trackCount: Int) -> ListeningStats {
        let dbURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Mooziac/library.sqlite3")
        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return .fallback(trackCount: trackCount)
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return .fallback(trackCount: trackCount)
        }
        defer { sqlite3_close(db) }

        func scalarRow(_ sql: String) -> [Int64] {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW else { return [] }
            let cols = Int(sqlite3_column_count(stmt))
            return (0..<cols).map { sqlite3_column_int64(stmt, Int32($0)) }
        }

        let totals = scalarRow("""
            SELECT count(*),
                   CAST(round(sum(CASE WHEN duration > 0 AND duration <= 600 THEN duration ELSE 133 END) / 60.0) AS INTEGER),
                   count(DISTINCT date(played_at, 'unixepoch', 'localtime')),
                   count(DISTINCT title),
                   count(DISTINCT artist)
            FROM listening_history
            WHERE lower(title) NOT LIKE '%advertisement%';
        """)
        guard totals.count == 5, totals[0] > 0 else { return .fallback(trackCount: trackCount) }
        let totalPlays = Int(totals[0])
        let totalMinutes = Int(totals[1])
        let activeDays = Int(totals[2])
        let uniqueTracks = Int(totals[3])
        let uniqueArtists = Int(totals[4])
        let discoveryPct = min(100, max(1, Int(round(Double(uniqueTracks) / Double(max(1, totalPlays)) * 100.0))))

        // Date span + max consecutive day streak + full 12×31 day heatmap map!
        var days: [String] = []
        var dayPlaysMap: [String: Int] = [:]
        do {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = "SELECT date(played_at, 'unixepoch', 'localtime') d, count(*) c FROM listening_history GROUP BY d ORDER BY d;"
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let c = sqlite3_column_text(stmt, 0) {
                        let ds = String(cString: c)
                        days.append(ds)
                        dayPlaysMap[ds] = Int(sqlite3_column_int(stmt, 1))
                    }
                }
            }
        }
        let inDay = DateFormatter(); inDay.dateFormat = "yyyy-MM-dd"
        let spanFmt = DateFormatter(); spanFmt.dateFormat = "MMM dd"
        let spanLabel: String = {
            guard let f = days.first.flatMap(inDay.date(from:)),
                  let l = days.last.flatMap(inDay.date(from:)) else { return "SEP – DEC 2026" }
            return "\(spanFmt.string(from: f)) – \(spanFmt.string(from: l))".uppercased()
        }()
        var bestStreak = 1, curStreak = 1
        var prevDate: Date?
        for ds in days {
            if let d = inDay.date(from: ds) {
                if let p = prevDate, let diff = Calendar.current.dateComponents([.day], from: p, to: d).day, diff == 1 {
                    curStreak += 1
                    bestStreak = max(bestStreak, curStreak)
                } else {
                    curStreak = 1
                }
                prevDate = d
            }
        }

        // 24-hour distribution
        var hours = [Int](repeating: 0, count: 24)
        do {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = "SELECT CAST(strftime('%H', played_at, 'unixepoch', 'localtime') AS INTEGER), count(*) FROM listening_history GROUP BY 1;"
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let h = Int(sqlite3_column_int(stmt, 0))
                    if h >= 0 && h < 24 { hours[h] = Int(sqlite3_column_int(stmt, 1)) }
                }
            }
        }
        let sumH = max(1, hours.reduce(0, +))
        let peakHour = hours.enumerated().max(by: { $0.element < $1.element })?.offset ?? 17
        let peakHourPlays = hours[peakHour]
        let aft = hours[12...17].reduce(0, +)
        let night = hours[22...23].reduce(0, +) + hours[0...4].reduce(0, +)
        let morn = hours[5...11].reduce(0, +)

        // Busiest day + top 2 songs on that day
        var rawBusiest = "2026-11-22", busiestPlays = 0
        do {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = "SELECT date(played_at, 'unixepoch', 'localtime'), count(*) c FROM listening_history GROUP BY 1 ORDER BY c DESC LIMIT 1;"
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK && sqlite3_step(stmt) == SQLITE_ROW,
               let c = sqlite3_column_text(stmt, 0) {
                rawBusiest = String(cString: c)
                busiestPlays = Int(sqlite3_column_int(stmt, 1))
            }
        }
        let niceFmt = DateFormatter(); niceFmt.dateFormat = "MMMM d"
        let busiestLabel = inDay.date(from: rawBusiest).map { niceFmt.string(from: $0) } ?? rawBusiest
        var busiestTopTitles: [String] = []
        var busiestArtURL = ""
        var busiestVid = ""
        var busiestTitle = ""
        do {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = """
                SELECT title, count(*) c,
                       max(CASE WHEN artwork_url != '' THEN artwork_url ELSE NULL END),
                       max(CASE WHEN yt_video_id IS NOT NULL AND yt_video_id != '' THEN yt_video_id ELSE NULL END)
                FROM listening_history
                WHERE date(played_at, 'unixepoch', 'localtime') = ? AND lower(title) NOT LIKE '%advertisement%'
                GROUP BY title ORDER BY c DESC LIMIT 2;
            """
            let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, rawBusiest, -1, sqliteTransient)
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let t = sqlite3_column_text(stmt, 0).map { cleanMeta(String(cString: $0)) } ?? ""
                    if !t.isEmpty { busiestTopTitles.append(t) }
                    if busiestArtURL.isEmpty, let au = sqlite3_column_text(stmt, 2) { busiestArtURL = String(cString: au) }
                    if busiestVid.isEmpty, let vid = sqlite3_column_text(stmt, 3) {
                        busiestVid = String(cString: vid)
                        busiestTitle = t
                    }
                }
            }
        }
        let busiestTopLine = busiestTopTitles.isEmpty
            ? "Your biggest day of the year"
            : "Led by " + busiestTopTitles.joined(separator: " & ")

        // Top 5 clean artists (with real matching artwork URL!)
        var artists: [RankedEntry] = []
        do {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = """
                SELECT artist, count(*) c,
                       max(CASE WHEN artwork_url != '' THEN artwork_url ELSE NULL END),
                       max(CASE WHEN yt_video_id IS NOT NULL AND yt_video_id != '' THEN yt_video_id ELSE NULL END)
                FROM listening_history
                WHERE artist != ''
                  AND lower(artist) NOT LIKE '%advertisement%'
                  AND lower(artist) != 'local audio'
                  AND lower(artist) NOT LIKE '%playlist%'
                  AND lower(artist) != 't-series'
                GROUP BY artist ORDER BY c DESC LIMIT 5;
            """
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                var i = 0
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let c = sqlite3_column_text(stmt, 0) {
                        let au = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                        let vid = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
                        artists.append(RankedEntry(id: i, name: cleanMeta(String(cString: c)), subtitle: "", plays: Int(sqlite3_column_int(stmt, 1)), artworkURL: au, ytVideoId: vid))
                        i += 1
                    }
                }
            }
        }

        // Pull two distinct real songs from the #1 artist so Slides 5 & 6 play authentic tracks!
        var topArtistVid = "", topArtistSong = "", topArtistAltVid = "", topArtistAltSong = ""
        if let firstArtist = artists.first?.name {
            var stmt: OpaquePointer?
            let sql = """
                SELECT title, yt_video_id FROM listening_history
                WHERE artist = ? AND yt_video_id IS NOT NULL AND yt_video_id != ''
                GROUP BY yt_video_id ORDER BY count(*) DESC LIMIT 2;
            """
            let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, firstArtist, -1, sqliteTransient)
                var k = 0
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let t = sqlite3_column_text(stmt, 0).map { cleanMeta(String(cString: $0)) } ?? ""
                    let v = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                    if k == 0 { topArtistSong = t; topArtistVid = v }
                    else { topArtistAltSong = t; topArtistAltVid = v }
                    k += 1
                }
            }
            sqlite3_finalize(stmt)
        }

        // Top 5 clean history tracks (with real matching artwork URL + yt_video_id!)
        var topTracks: [RankedEntry] = []
        do {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = """
                SELECT title, artist, count(*) c,
                       max(CASE WHEN artwork_url != '' THEN artwork_url ELSE NULL END),
                       max(CASE WHEN yt_video_id IS NOT NULL AND yt_video_id != '' THEN yt_video_id ELSE NULL END)
                FROM listening_history
                WHERE title != ''
                  AND lower(title) NOT LIKE '%advertisement%'
                  AND lower(title) NOT LIKE '%playlist%'
                  AND lower(title) NOT LIKE '%top hits%'
                  AND lower(title) NOT LIKE '%mashup%'
                GROUP BY title ORDER BY c DESC LIMIT 5;
            """
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                var i = 0
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let t = sqlite3_column_text(stmt, 0).map { cleanMeta(String(cString: $0)) } ?? ""
                    let a = sqlite3_column_text(stmt, 1).map { cleanMeta(String(cString: $0)) } ?? ""
                    let au = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
                    let vid = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
                    topTracks.append(RankedEntry(id: i, name: t, subtitle: a, plays: Int(sqlite3_column_int(stmt, 2)), artworkURL: au, ytVideoId: vid))
                    i += 1
                }
            }
        }

        // Monthly chapters (latest 4 months with real matching top-song artwork URL + yt_video_id!)
        var months: [MonthChapter] = []
        let monthShort = ["01":"Jan","02":"Feb","03":"Mar","04":"Apr","05":"May","06":"Jun",
                          "07":"Jul","08":"Aug","09":"Sep","10":"Oct","11":"Nov","12":"Dec"]
        do {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = "SELECT strftime('%Y-%m', played_at, 'unixepoch', 'localtime') ym, count(*) c FROM listening_history GROUP BY ym ORDER BY ym DESC LIMIT 4;"
            var rawMonths: [(String, Int)] = []
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let c = sqlite3_column_text(stmt, 0) {
                        rawMonths.append((String(cString: c), Int(sqlite3_column_int(stmt, 1))))
                    }
                }
            }
            for (ym, cnt) in rawMonths.reversed() {
                var topTitle = "On Repeat"
                var artURL = ""
                var vid = ""
                var s2: OpaquePointer?
                let q = """
                    SELECT title, count(*) c,
                           max(CASE WHEN artwork_url != '' THEN artwork_url ELSE NULL END),
                           max(CASE WHEN yt_video_id IS NOT NULL AND yt_video_id != '' THEN yt_video_id ELSE NULL END)
                    FROM listening_history
                    WHERE strftime('%Y-%m', played_at, 'unixepoch', 'localtime') = ?
                      AND lower(title) NOT LIKE '%advertisement%'
                      AND lower(title) NOT LIKE '%playlist%'
                    GROUP BY title ORDER BY c DESC LIMIT 1;
                """
                let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                if sqlite3_prepare_v2(db, q, -1, &s2, nil) == SQLITE_OK {
                    sqlite3_bind_text(s2, 1, ym, -1, sqliteTransient)
                    if sqlite3_step(s2) == SQLITE_ROW {
                        if let ct = sqlite3_column_text(s2, 0) { topTitle = cleanMeta(String(cString: ct)) }
                        if let au = sqlite3_column_text(s2, 2) { artURL = String(cString: au) }
                        if let cv = sqlite3_column_text(s2, 3) { vid = String(cString: cv) }
                    }
                }
                sqlite3_finalize(s2)
                let mm = String(ym.suffix(2))
                months.append(MonthChapter(id: ym, label: monthShort[mm] ?? mm, plays: cnt, topTrack: topTitle, artworkURL: artURL, ytVideoId: vid))
            }
        }

        return ListeningStats(
            spanLabel: spanLabel,
            totalPlays: totalPlays,
            totalMinutes: totalMinutes,
            totalHours: totalMinutes / 60,
            activeDays: activeDays,
            streakDays: bestStreak,
            uniqueTracks: uniqueTracks,
            uniqueArtists: uniqueArtists,
            discoveryPct: discoveryPct,
            hourlyPlays: hours,
            peakHour: peakHour,
            peakHourPlays: peakHourPlays,
            afternoonPct: Int(round(Double(aft) / Double(sumH) * 100.0)),
            lateNightPct: Int(round(Double(night) / Double(sumH) * 100.0)),
            morningPct: Int(round(Double(morn) / Double(sumH) * 100.0)),
            busiestDayRaw: rawBusiest,
            busiestDayLabel: busiestLabel,
            busiestDayPlays: busiestPlays,
            busiestDayTopLine: busiestTopLine,
            busiestDayArtworkURL: busiestArtURL,
            busiestDayVideoId: busiestVid,
            busiestDaySongTitle: busiestTitle,
            topArtistVideoId: topArtistVid,
            topArtistSongTitle: topArtistSong,
            topArtistAltVideoId: topArtistAltVid,
            topArtistAltSongTitle: topArtistAltSong,
            dayPlays: dayPlaysMap,
            topArtists: artists.isEmpty ? [RankedEntry(id: 0, name: "Your Library", subtitle: "", plays: totalPlays, artworkURL: "", ytVideoId: "")] : artists,
            topHistoryTracks: topTracks,
            months: months,
            sourceLabel: "Mooziac History"
        )
    }

    static func loadTracksFromHistory(
        stats: ListeningStats,
        artCache: [String: CGImage],
        matchedClips: [String: SlideAudioClip],
        maxCount: Int = 8
    ) -> (tracks: [LoadedTrack], extraCovers: [CGImage]) {
        let thumbURLs = loadCachedThumbnailURLs()
        var candidates: [(title: String, artist: String, artworkURL: String, ytVideoId: String)] = []
        var seen = Set<String>()

        func appendCandidate(title: String, artist: String, art: String, vid: String) {
            let cleanT = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanT.isEmpty else { return }
            let key = !vid.isEmpty ? "vid:\(vid)" : "title:\(cleanT.lowercased())"
            guard seen.insert(key).inserted else { return }
            candidates.append((cleanT, artist.isEmpty ? "Mooziac" : artist, art, vid))
        }

        for t in stats.topHistoryTracks {
            appendCandidate(title: t.name, artist: t.subtitle, art: t.artworkURL, vid: t.ytVideoId)
        }
        for m in stats.months {
            appendCandidate(title: m.topTrack, artist: m.label, art: m.artworkURL, vid: m.ytVideoId)
        }
        if !stats.busiestDaySongTitle.isEmpty {
            appendCandidate(title: stats.busiestDaySongTitle, artist: stats.busiestDayLabel, art: stats.busiestDayArtworkURL, vid: stats.busiestDayVideoId)
        }
        for a in stats.topArtists {
            appendCandidate(title: a.name, artist: "Top Artist", art: a.artworkURL, vid: a.ytVideoId)
        }

        let orderedArtValues = Array(artCache.values)
        var cachedThumbImgs: [CGImage] = []
        for u in thumbURLs.prefix(16) {
            if let img = loadImage(from: u), img.width >= 120 {
                cachedThumbImgs.append(img)
            }
        }
        let allArtPool = orderedArtValues + cachedThumbImgs
        let clipPool = Array(matchedClips.values)

        var tracks: [LoadedTrack] = []
        for (idx, item) in candidates.prefix(maxCount).enumerated() {
            let cover = artCache[item.artworkURL]
                ?? (allArtPool.isEmpty ? nil : allArtPool[idx % allArtPool.count])
                ?? makePlaceholderCover(index: idx)

            let realClip = matchedClips[item.ytVideoId]?.buffer
                ?? (clipPool.isEmpty ? nil : clipPool[idx % clipPool.count].buffer)
            let heroClip = realClip ?? makeDemoChordBuffer(index: idx, seconds: 16.0)
            let passLen = min(Int(5.5 * targetSampleRate), Int(heroClip.frameLength))
            let passOffset = min(max(0, Int(0.8 * targetSampleRate)), max(0, Int(heroClip.frameLength) - passLen))
            let passClip = sliceBuffer(heroClip, startFrame: passOffset, frameCount: passLen)

            tracks.append(LoadedTrack(
                id: idx,
                title: item.title,
                artist: item.artist,
                album: "Replay ’26",
                fileURL: nil,
                passClip: passClip,
                heroClip: heroClip,
                hookStartSec: 0,
                durationSec: max(16.0, Double(heroClip.frameLength) / targetSampleRate),
                coverImage: cover,
                accentColor: extractAccentColor(from: cover, fallbackIndex: idx)
            ))
        }

        guard !tracks.isEmpty else {
            return ([], Array(allArtPool.prefix(8)))
        }

        var filled = tracks
        while filled.count < maxCount {
            let src = tracks[filled.count % tracks.count]
            let cover = (allArtPool.isEmpty ? src.coverImage : allArtPool[filled.count % allArtPool.count])
            filled.append(LoadedTrack(
                id: filled.count,
                title: src.title,
                artist: src.artist,
                album: src.album,
                fileURL: nil,
                passClip: src.passClip,
                heroClip: src.heroClip,
                hookStartSec: src.hookStartSec,
                durationSec: src.durationSec,
                coverImage: cover,
                accentColor: extractAccentColor(from: cover, fallbackIndex: filled.count)
            ))
        }

        let usedPtrs = Set(filled.prefix(maxCount).map { ObjectIdentifier($0.coverImage) })
        var extras: [CGImage] = []
        for img in allArtPool where !usedPtrs.contains(ObjectIdentifier(img)) {
            extras.append(img)
            if extras.count >= 8 { break }
        }
        if extras.isEmpty {
            extras = Array(allArtPool.prefix(8))
        }
        return (filled, extras)
    }

    // Load cached real matched chorus clips (48kHz stereo Float32) for every slide song!
    // Uses ~/Library/Caches/FlashbackEngine/clips/<yt_video_id>.m4a (instant offline load once cached!).
    static func loadMatchedSlideClips(for stats: ListeningStats) -> [String: SlideAudioClip] {
        let clipDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/FlashbackEngine/clips")
        let altClipDir = defaultAudioFolder()
        try? FileManager.default.createDirectory(at: clipDir, withIntermediateDirectories: true)

        var desired: [(id: String, title: String)] = []
        func add(_ id: String, _ title: String) {
            guard !id.isEmpty, !desired.contains(where: { $0.id == id }) else { return }
            desired.append((id, title))
        }
        add(stats.busiestDayVideoId, stats.busiestDaySongTitle)
        add(stats.topArtistVideoId, stats.topArtistSongTitle)
        add(stats.topArtistAltVideoId, stats.topArtistAltSongTitle)
        for t in stats.topHistoryTracks { add(t.ytVideoId, t.name) }
        for m in stats.months { add(m.ytVideoId, m.topTrack) }

        var out: [String: SlideAudioClip] = [:]
        let fm = FileManager.default
        let ytdlpCandidates: [String] = ([
            Bundle.main.url(forResource: "yt-dlp", withExtension: nil)?.path,
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Mooziac/bin/yt-dlp").path
        ] as [String?]).compactMap { $0 }
        let ytdlp = ytdlpCandidates.first(where: { fm.isExecutableFile(atPath: $0) })

        for item in desired {
            let candidates = [clipDir, altClipDir].flatMap { dir in
                ["m4a", "webm", "opus", "mp3"].map { dir.appendingPathComponent("\(item.id).\($0)") }
            }
            var found = candidates.first(where: { fm.fileExists(atPath: $0.path) })

            if found == nil, let bin = ytdlp {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: bin)
                proc.arguments = [
                    "--no-update", "--no-playlist", "-q",
                    "-f", "ba[ext=m4a]/ba",
                    "--download-sections", "*0:42-1:00",
                    "--force-keyframes-at-cuts",
                    "-o", clipDir.appendingPathComponent("\(item.id).%(ext)s").path,
                    "https://www.youtube.com/watch?v=\(item.id)"
                ]
                proc.standardOutput = Pipe(); proc.standardError = Pipe()
                try? proc.run()
                proc.waitUntilExit()
                found = candidates.first(where: { fm.fileExists(atPath: $0.path) })
            }

            guard let fileURL = found, let file = try? AVAudioFile(forReading: fileURL),
                  let buf = readAndConvert(file: file, startSec: 0, durationSec: 17.5) else { continue }
            normalizePeak(buf, targetPeak: 0.88)
            out[item.id] = SlideAudioClip(key: item.id, title: item.title, buffer: buf)
        }
        return out
    }

    // Download & cache exact matching album/artist covers (disk-cached, fast timeout, offline-safe).
    static func fetchRemoteArtworks(for stats: ListeningStats) -> [String: CGImage] {
        var urls = Set<String>()
        if !stats.busiestDayArtworkURL.isEmpty { urls.insert(stats.busiestDayArtworkURL) }
        for a in stats.topArtists where !a.artworkURL.isEmpty { urls.insert(a.artworkURL) }
        for t in stats.topHistoryTracks where !t.artworkURL.isEmpty { urls.insert(t.artworkURL) }
        for m in stats.months where !m.artworkURL.isEmpty { urls.insert(m.artworkURL) }

        guard !urls.isEmpty else { return [:] }
        let cacheDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/FlashbackEngine/art")
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let group = DispatchGroup()
        let mapLock = NSLock()
        var out: [String: CGImage] = [:]
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4.0
        cfg.timeoutIntervalForResource = 5.0
        let session = URLSession(configuration: cfg)

        for raw in urls {
            let keyFile = cacheDir.appendingPathComponent("\(stableHash(raw)).img")
            if let data = try? Data(contentsOf: keyFile), let img = decodeCGImage(from: data) {
                mapLock.lock(); out[raw] = img; mapLock.unlock()
                continue
            }
            guard let url = URL(string: raw) else { continue }
            group.enter()
            session.dataTask(with: url) { data, _, _ in
                defer { group.leave() }
                guard let data, data.count > 512, let img = decodeCGImage(from: data) else { return }
                try? data.write(to: keyFile, options: .atomic)
                mapLock.lock(); out[raw] = img; mapLock.unlock()
            }.resume()
        }
        _ = group.wait(timeout: .now() + 6.0)
        session.invalidateAndCancel()
        return out
    }

    private static func stableHash(_ s: String) -> String {
        var h: UInt64 = 14695981039346656037
        for b in s.utf8 { h ^= UInt64(b); h &*= 1099511628211 }
        return String(h, radix: 16)
    }
}
