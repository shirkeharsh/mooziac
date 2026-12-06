import Foundation
import AVFoundation
import Accelerate

/// Waveform peaks and DSP-suggested smart trim bounds for a media track or video.
public struct WaveformAnalysisResult: Sendable {
    public let peaks: [Float]
    public let duration: Double
    public let suggestedCleanRange: ClosedRange<Double>
    public let suggestedChorusRange: ClosedRange<Double>
    public let suggestedRingtoneRange: ClosedRange<Double>
}

/// Result from querying YouTube's Most Replayed Heatmap or SponsorBlock POI for a track's Best Part.
public struct YouTubeBestPartResult: Sendable {
    public let markers: [(time: Double, intensity: Double)]
    public let peakTime: Double?
    public let suggestedRange: ClosedRange<Double>?
    public let sourceLabel: String
}

/// Pure DSP + AVAssetReader + Lyric/Heatmap analyzer for Smart Trimmer Mode.
public final class SmartTrimAnalyzer {
    public static let shared = SmartTrimAnalyzer()

    private var cache: [String: WaveformAnalysisResult] = [:]
    private var bestPartCache: [String: YouTubeBestPartResult] = [:]
    private let cacheLock = NSLock()

    private init() {}

    // MARK: - Original YouTube Song Best Part (Heatmap + SponsorBlock POI)

    /// Fetches YouTube's Most Replayed heatmap curve and peak Best Part for `videoId`
    /// (or falls back to finding the original YouTube music video by `title` + `artist`).
    public func fetchYouTubeBestPart(
        videoId: String?,
        title: String,
        artist: String,
        duration: Double
    ) async -> YouTubeBestPartResult {
        let cleanTitle = LyricsManager.cleanSongInfo(title)
        let cleanArtist = LyricsManager.cleanSongInfo(artist)
        let cacheKey = "\(videoId ?? "")|\(cleanTitle.lowercased())|\(cleanArtist.lowercased())"

        cacheLock.lock()
        if let cached = bestPartCache[cacheKey] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        var candidateIds: [String] = []
        if let vid = videoId?.trimmingCharacters(in: .whitespacesAndNewlines), !vid.isEmpty {
            candidateIds.append(vid)
        }

        // 1. Check direct videoId heatmap first
        for vid in candidateIds {
            if let heat = await fetchHeatmapFromWatchPage(videoId: vid, duration: duration) {
                cacheLock.lock()
                bestPartCache[cacheKey] = heat
                cacheLock.unlock()
                return heat
            }
        }

        // 2. If YTM track had no heatmap (Topic audio tracks often lack heatmaps), check top YouTube music video match
        if !cleanTitle.isEmpty {
            let query = cleanArtist.isEmpty ? cleanTitle : "\(cleanTitle) \(cleanArtist)"
            if let officialVid = await searchTopYouTubeVideoId(query: query),
               !candidateIds.contains(officialVid),
               let heat = await fetchHeatmapFromWatchPage(videoId: officialVid, duration: duration) {
                cacheLock.lock()
                bestPartCache[cacheKey] = heat
                cacheLock.unlock()
                return heat
            }
        }

        // 3. SponsorBlock POI highlight fallback
        for vid in candidateIds {
            if let poi = await fetchSponsorBlockPOI(videoId: vid, duration: duration) {
                cacheLock.lock()
                bestPartCache[cacheKey] = poi
                cacheLock.unlock()
                return poi
            }
        }

        let empty = YouTubeBestPartResult(markers: [], peakTime: nil, suggestedRange: nil, sourceLabel: "")
        return empty
    }

    private func fetchHeatmapFromWatchPage(videoId: String, duration: Double) async -> YouTubeBestPartResult? {
        guard let url = URL(string: "https://www.youtube.com/watch?v=\(videoId)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8.0)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("CONSENT=YES+cb.20210328-17-p0.en+FX+999", forHTTPHeaderField: "Cookie")

        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let html = String(data: data, encoding: .utf8) else { return nil }

        let markers = Self.extractHeatmapMarkers(fromWatchHTML: html)
        guard !markers.isEmpty else { return nil }

        guard let peak = markers.max(by: { $0.intensity < $1.intensity }), peak.intensity > 0.1 else {
            return nil
        }

        let safeDur = max(duration, (markers.last?.time ?? 0) + 10.0, 30.0)
        let windowLen = min(safeDur, 30.0)
        let start = max(0.0, min(safeDur - windowLen, peak.time - 6.0))
        let end = min(safeDur, start + windowLen)
        return YouTubeBestPartResult(
            markers: markers,
            peakTime: peak.time,
            suggestedRange: start...end,
            sourceLabel: "Most Replayed 30s"
        )
    }

    private func searchTopYouTubeVideoId(query: String) async -> String? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://www.youtube.com/results?search_query=\(encoded)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 6.0)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("CONSENT=YES+cb.20210328-17-p0.en+FX+999", forHTTPHeaderField: "Cookie")

        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let html = String(data: data, encoding: .utf8) else { return nil }

        let pattern = #"\"videoId\":\"([A-Za-z0-9_-]{11})\""#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)),
              match.numberOfRanges >= 2 else { return nil }
        return (html as NSString).substring(with: match.range(at: 1))
    }

    private func fetchSponsorBlockPOI(videoId: String, duration: Double) async -> YouTubeBestPartResult? {
        guard let url = URL(string: "https://sponsor.ajay.app/api/skipSegments?videoID=\(videoId)&categories=%5B%22poi_highlight%22%5D") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 5.0)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = arr.first,
              let seg = first["segment"] as? [Double],
              let t = seg.first, t > 0.5 else { return nil }

        let safeDur = max(duration, t + 30.0)
        let windowLen = min(safeDur, 30.0)
        let start = max(0.0, min(safeDur - windowLen, t - 4.0))
        let end = min(safeDur, start + windowLen)
        return YouTubeBestPartResult(
            markers: [],
            peakTime: t,
            suggestedRange: start...end,
            sourceLabel: "Most Replayed 30s"
        )
    }

    /// Parses YouTube's `heatMarkers` / `macroMarkersListEntity` markers from watch HTML.
    public static func extractHeatmapMarkers(fromWatchHTML html: String) -> [(time: Double, intensity: Double)] {
        let pattern = #"\"timeRangeStartMillis\":\s*\"?(\d+)\"?[^\}]{0,160}?\"intensityScoreNormalized\":\s*([0-9.]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var results: [(time: Double, intensity: Double)] = []
        results.reserveCapacity(matches.count)
        for m in matches {
            guard m.numberOfRanges >= 3 else { continue }
            let msStr = ns.substring(with: m.range(at: 1))
            let scoreStr = ns.substring(with: m.range(at: 2))
            if let ms = Double(msStr), let score = Double(scoreStr) {
                results.append((time: ms / 1000.0, intensity: score))
            }
        }
        return results
    }

    // MARK: - Local Asset Analysis

    /// Extracts normalized RMS waveform buckets and smart preset ranges from a local audio/video file.
    public func analyzeLocalAsset(url: URL, bucketCount: Int = 180) async -> WaveformAnalysisResult? {
        let cacheKey = "\(url.path)#\(bucketCount)"
        cacheLock.lock()
        if let cached = cache[cacheKey] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        return await Task.detached(priority: .userInitiated) { [weak self] in
            let asset = AVURLAsset(url: url)
            guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first else {
                return nil
            }
            let durationCM = (try? await asset.load(.duration)) ?? .zero
            let duration = CMTimeGetSeconds(durationCM)
            guard duration.isFinite, duration > 0.2 else { return nil }

            guard let reader = try? AVAssetReader(asset: asset) else { return nil }
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 22050
            ]
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            guard reader.startReading() else { return nil }

            var samples: [Float] = []
            samples.reserveCapacity(Int(duration * 22050))

            while reader.status == .reading {
                guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
                if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
                    let length = CMBlockBufferGetDataLength(blockBuffer)
                    let floatCount = length / MemoryLayout<Float>.size
                    if floatCount > 0 {
                        var chunk = [Float](repeating: 0, count: floatCount)
                        chunk.withUnsafeMutableBytes { ptr in
                            if let base = ptr.baseAddress {
                                CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length, destination: base)
                            }
                        }
                        samples.append(contentsOf: chunk)
                    }
                }
                CMSampleBufferInvalidate(sampleBuffer)
            }

            guard !samples.isEmpty else { return nil }

            let peaks = Self.computePeaks(samples: samples, bucketCount: bucketCount)
            let cleanRange = Self.detectCleanBounds(bucketEnergies: peaks, duration: duration)
            let chorusLen = min(duration, 30.0)
            let chorusRange = Self.detectPeakEnergyWindow(bucketEnergies: peaks, duration: duration, windowDuration: chorusLen)
            let ringtoneLen = min(duration, 30.0)
            let ringtoneRange = Self.detectPeakEnergyWindow(bucketEnergies: peaks, duration: duration, windowDuration: ringtoneLen)

            let result = WaveformAnalysisResult(
                peaks: peaks,
                duration: duration,
                suggestedCleanRange: cleanRange,
                suggestedChorusRange: chorusRange,
                suggestedRingtoneRange: ringtoneRange
            )

            self?.cacheLock.lock()
            self?.cache[cacheKey] = result
            self?.cacheLock.unlock()
            return result
        }.value
    }

    /// Refines a boundary timestamp to the nearest low-amplitude / zero-crossing sample within ±25ms.
    public func snapTimeToZeroCrossing(url: URL, time: Double) async -> Double {
        return await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first else {
                return time
            }
            let sampleRate: Double = 44100
            let windowStart = max(0.0, time - 0.030)
            let windowDur = 0.060
            guard let reader = try? AVAssetReader(asset: asset) else { return time }
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: windowStart, preferredTimescale: 600),
                duration: CMTime(seconds: windowDur, preferredTimescale: 600)
            )
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: sampleRate
            ]
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
            guard reader.canAdd(output) else { return time }
            reader.add(output)
            guard reader.startReading() else { return time }

            var samples: [Float] = []
            while reader.status == .reading {
                guard let sb = output.copyNextSampleBuffer(),
                      let bb = CMSampleBufferGetDataBuffer(sb) else { break }
                let len = CMBlockBufferGetDataLength(bb)
                let count = len / MemoryLayout<Float>.size
                if count > 0 {
                    var chunk = [Float](repeating: 0, count: count)
                    chunk.withUnsafeMutableBytes { ptr in
                        if let base = ptr.baseAddress {
                            CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: base)
                        }
                    }
                    samples.append(contentsOf: chunk)
                }
                CMSampleBufferInvalidate(sb)
            }
            guard !samples.isEmpty else { return time }
            let targetIndex = Int((time - windowStart) * sampleRate)
            let bestIndex = Self.findZeroCrossingOffset(samples: samples, targetIndex: targetIndex, searchRadius: Int(0.025 * sampleRate))
            return max(0.0, windowStart + (Double(bestIndex) / sampleRate))
        }.value
    }

    // MARK: - Pure DSP Helpers (Directly Unit-Testable)

    /// Downsamples PCM samples into `bucketCount` normalized [0...1] RMS amplitude peaks via `vDSP_rmsqv`.
    public static func computePeaks(samples: [Float], bucketCount: Int) -> [Float] {
        guard !samples.isEmpty, bucketCount > 0 else { return [] }
        let count = samples.count
        let buckets = min(bucketCount, count)
        let samplesPerBucket = max(1, count / buckets)
        var rawRMS = [Float](repeating: 0, count: buckets)

        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for i in 0..<buckets {
                let start = i * samplesPerBucket
                let length = min(samplesPerBucket, count - start)
                guard length > 0 else { continue }
                var rms: Float = 0
                vDSP_rmsqv(base.advanced(by: start), 1, &rms, vDSP_Length(length))
                rawRMS[i] = rms
            }
        }

        let maxVal = rawRMS.max() ?? 0
        guard maxVal > 0.00001 else {
            return [Float](repeating: 0.05, count: buckets)
        }
        return rawRMS.map { min(1.0, max(0.04, $0 / maxVal)) }
    }

    /// Finds leading/trailing non-silent bounds from normalized bucket energies.
    public static func detectCleanBounds(
        bucketEnergies: [Float],
        duration: Double,
        silenceThreshold: Float = 0.08
    ) -> ClosedRange<Double> {
        guard !bucketEnergies.isEmpty, duration > 0.5 else {
            return 0.0...max(0.2, duration)
        }
        let n = bucketEnergies.count
        let firstActive = bucketEnergies.firstIndex(where: { $0 >= silenceThreshold }) ?? 0
        let lastActive = bucketEnergies.lastIndex(where: { $0 >= silenceThreshold }) ?? (n - 1)

        guard firstActive < lastActive else {
            return 0.0...duration
        }

        let start = max(0.0, (Double(firstActive) / Double(n)) * duration - 0.12)
        let end = min(duration, (Double(lastActive + 1) / Double(n)) * duration + 0.18)
        return end > start + 0.3 ? (start...end) : (0.0...duration)
    }

    /// Finds the highest-average-energy sliding window of length `windowDuration`.
    public static func detectPeakEnergyWindow(
        bucketEnergies: [Float],
        duration: Double,
        windowDuration: Double
    ) -> ClosedRange<Double> {
        guard !bucketEnergies.isEmpty, duration > 0.5 else {
            return 0.0...max(0.2, duration)
        }
        let clampedWindow = min(duration, max(1.0, windowDuration))
        if clampedWindow >= duration - 0.2 {
            return 0.0...duration
        }

        let n = bucketEnergies.count
        let windowBuckets = max(1, min(n, Int(round((clampedWindow / duration) * Double(n)))))
        var prefix = [Double](repeating: 0.0, count: n + 1)
        for i in 0..<n {
            prefix[i + 1] = prefix[i] + Double(bucketEnergies[i])
        }

        var bestStartBucket = 0
        var bestSum = -1.0
        for startIdx in 0...(n - windowBuckets) {
            let sum = prefix[startIdx + windowBuckets] - prefix[startIdx]
            if sum > bestSum {
                bestSum = sum
                bestStartBucket = startIdx
            }
        }

        let start = max(0.0, (Double(bestStartBucket) / Double(n)) * duration)
        let end = max(start, min(duration, start + clampedWindow))
        return start...end
    }

    /// Locates the sample index nearest to `targetIndex` within `searchRadius` that crosses zero (or has minimal magnitude).
    public static func findZeroCrossingOffset(samples: [Float], targetIndex: Int, searchRadius: Int) -> Int {
        guard !samples.isEmpty else { return 0 }
        let clampedTarget = max(0, min(samples.count - 1, targetIndex))
        let lo = max(1, clampedTarget - max(0, searchRadius))
        let hi = min(samples.count - 1, clampedTarget + max(0, searchRadius))
        guard lo <= hi else { return clampedTarget }

        var bestCrossingIdx: Int?
        var bestCrossingDist = Int.max
        var minAmpIdx = clampedTarget
        var minAmp = abs(samples[clampedTarget])

        for i in lo...hi {
            let prev = samples[i - 1]
            let curr = samples[i]
            let absCurr = abs(curr)
            if absCurr < minAmp {
                minAmp = absCurr
                minAmpIdx = i
            }
            if (prev <= 0 && curr >= 0) || (prev >= 0 && curr <= 0) {
                let dist = abs(i - clampedTarget)
                if dist < bestCrossingDist {
                    bestCrossingDist = dist
                    bestCrossingIdx = i
                }
            }
        }
        return bestCrossingIdx ?? minAmpIdx
    }

    // MARK: - Lyric-Guided & Hybrid Online Curves

    /// Computes exact start/end times for a selected slice of `LRCLine` entries with natural vocal cushions.
    public static func rangeForLyricLines(
        lines: [LRCLine],
        startIndex: Int,
        endIndex: Int,
        totalDuration: Double
    ) -> ClosedRange<Double> {
        guard !lines.isEmpty else { return 0.0...max(0.2, totalDuration) }
        let lo = max(0, min(lines.count - 1, min(startIndex, endIndex)))
        let hi = max(0, min(lines.count - 1, max(startIndex, endIndex)))

        let rawStart = lines[lo].timestamp
        let lineEnd: Double
        if hi + 1 < lines.count {
            lineEnd = lines[hi + 1].timestamp
        } else if let lastWordEnd = lines[hi].words.last?.endTime {
            lineEnd = lastWordEnd
        } else {
            lineEnd = rawStart + 4.0
        }

        let safeLineEnd = max(rawStart + 0.5, lineEnd)
        let upperBound = max(totalDuration, safeLineEnd + 0.5)
        let start = max(0.0, min(rawStart - 0.15, upperBound - 0.5))
        let end = min(upperBound, max(start + 0.5, safeLineEnd + 0.20))
        return start...max(start + 0.2, end)
    }

    /// Generates an energy curve for online streams using heatmap markers and/or synced lyrics.
    public static func hybridEnergyCurve(
        duration: Double,
        lyrics: [LRCLine] = [],
        heatmapMarkers: [(time: Double, intensity: Double)] = [],
        bucketCount: Int = 180
    ) -> [Float] {
        guard bucketCount > 0 else { return [] }
        let safeDuration = max(1.0, duration)

        if !heatmapMarkers.isEmpty {
            var buckets = [Float](repeating: 0.12, count: bucketCount)
            for i in 0..<bucketCount {
                let t = (Double(i) / Double(bucketCount)) * safeDuration
                if let nearest = heatmapMarkers.min(by: { abs($0.time - t) < abs($1.time - t) }) {
                    buckets[i] = Float(min(1.0, max(0.08, nearest.intensity)))
                }
            }
            return buckets
        }

        if !lyrics.isEmpty {
            var buckets = [Float](repeating: 0.16, count: bucketCount)
            for i in 0..<bucketCount {
                let t = (Double(i) / Double(bucketCount)) * safeDuration
                let active = lyrics.contains { line in
                    let endT = line.words.last?.endTime ?? (line.timestamp + 3.2)
                    return t >= line.timestamp && t <= endT
                }
                let ripple = Float(0.08 * sin(Double(i) * 0.45))
                buckets[i] = active ? min(1.0, 0.72 + ripple) : max(0.08, 0.22 + ripple * 0.5)
            }
            return buckets
        }

        return (0..<bucketCount).map { i in
            let wave = 0.45 + 0.30 * sin(Double(i) * 0.28) + 0.15 * cos(Double(i) * 0.71)
            return Float(min(0.95, max(0.14, wave)))
        }
    }
}
