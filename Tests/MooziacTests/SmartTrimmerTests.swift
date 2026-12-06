import XCTest
import AVFoundation
@testable import Mooziac

final class SmartTrimmerTests: XCTestCase {

    func testLocalAndYouTubeCutSQLiteRoundTrip() {
        let localKey = "TEST_TRACK_\(UUID().uuidString)"
        let localCut = TrimCutRecord(
            mediaKey: localKey,
            mediaKind: .localAudio,
            title: "Test Song",
            startTime: 12.5,
            endTime: 42.5,
            fadeInDuration: 0.4,
            fadeOutDuration: 0.6,
            isLoopEnabled: true,
            isPlaybackActive: true,
            presetName: SmartTrimPreset.ringtone30s.rawValue
        )

        XCTAssertTrue(LocalDatabaseManager.shared.upsertTrackCut(localCut))
        let fetchedLocal = LocalDatabaseManager.shared.fetchTrackCut(mediaKey: localKey)
        XCTAssertEqual(fetchedLocal?.mediaKey, localKey)
        XCTAssertEqual(fetchedLocal?.startTime ?? -1, 12.5, accuracy: 0.001)
        XCTAssertEqual(fetchedLocal?.endTime ?? -1, 42.5, accuracy: 0.001)
        XCTAssertEqual(fetchedLocal?.isLoopEnabled, true)
        XCTAssertTrue(LocalDatabaseManager.shared.deleteTrackCut(mediaKey: localKey))
        XCTAssertNil(LocalDatabaseManager.shared.fetchTrackCut(mediaKey: localKey))

        let ytKey = "VID_TEST_\(UUID().uuidString)"
        let crop = NormalizedCropRect.centeredVertical9x16()
        let ytCut = TrimCutRecord(
            mediaKey: ytKey,
            mediaKind: .onlineYouTube,
            title: "Test Video",
            startTime: 18.0,
            endTime: 43.0,
            isLoopEnabled: false,
            isPlaybackActive: true,
            presetName: SmartTrimPreset.vertical9x16.rawValue,
            cropRect: crop
        )

        XCTAssertTrue(YouTubeDatabaseManager.shared.upsertVideoCut(ytCut))
        let fetchedYT = YouTubeDatabaseManager.shared.fetchVideoCut(mediaKey: ytKey)
        XCTAssertEqual(fetchedYT?.mediaKey, ytKey)
        XCTAssertEqual(fetchedYT?.cropRect?.width ?? 0, crop.width, accuracy: 0.001)
        XCTAssertTrue(YouTubeDatabaseManager.shared.deleteVideoCut(mediaKey: ytKey))
        XCTAssertNil(YouTubeDatabaseManager.shared.fetchVideoCut(mediaKey: ytKey))
    }

    func testDSPWaveformSilenceAndChorusWindow() {
        // 100 buckets over 100s: quiet intro [0..15), loud chorus [45..70), quiet outro [85..100)
        var samples: [Float] = []
        let sr = 1000
        for sec in 0..<100 {
            let amp: Float
            if sec < 15 || sec >= 85 {
                amp = 0.005
            } else if sec >= 45 && sec < 70 {
                amp = 0.95
            } else {
                amp = 0.30
            }
            for n in 0..<sr {
                samples.append(amp * sin(Float(n) * 0.2))
            }
        }

        let peaks = SmartTrimAnalyzer.computePeaks(samples: samples, bucketCount: 100)
        XCTAssertEqual(peaks.count, 100)

        let clean = SmartTrimAnalyzer.detectCleanBounds(bucketEnergies: peaks, duration: 100.0)
        XCTAssertGreaterThanOrEqual(clean.lowerBound, 13.0)
        XCTAssertLessThanOrEqual(clean.upperBound, 87.0)

        let chorus = SmartTrimAnalyzer.detectPeakEnergyWindow(bucketEnergies: peaks, duration: 100.0, windowDuration: 20.0)
        XCTAssertGreaterThanOrEqual(chorus.lowerBound, 43.0)
        XCTAssertLessThanOrEqual(chorus.upperBound, 72.0)
    }

    func testZeroCrossingFinder() {
        // Sine-like signal crossing 0 near index 25
        let samples: [Float] = (0..<60).map { i in
            sin(Float(i - 25) * 0.25)
        }
        let snapped = SmartTrimAnalyzer.findZeroCrossingOffset(samples: samples, targetIndex: 27, searchRadius: 10)
        XCTAssertTrue(abs(snapped - 25) <= 1, "Expected snap near zero crossing 25, got \(snapped)")
    }

    func testYouTubeWatchHeatmapExtraction() {
        let sampleHTML = """
        {"heatMarkers":[{"heatMarkerRenderer":{"timeRangeStartMillis":10000,"markerDurationMillis":2000,"intensityScoreNormalized":0.22}},{"heatMarkerRenderer":{"timeRangeStartMillis":48000,"markerDurationMillis":2000,"intensityScoreNormalized":0.97}}]}
        """
        let markers = SmartTrimAnalyzer.extractHeatmapMarkers(fromWatchHTML: sampleHTML)
        XCTAssertEqual(markers.count, 2)
        XCTAssertEqual(markers[0].time, 10.0, accuracy: 0.01)
        XCTAssertEqual(markers[1].time, 48.0, accuracy: 0.01)
        XCTAssertEqual(markers[1].intensity, 0.97, accuracy: 0.01)
    }

    func testLyricGuidedRangeResolution() {
        let lrc = """
        [00:10.00]Line one
        [00:14.50]Line two
        [00:19.00]Line three
        [00:24.00]Line four
        """
        let lines = SyncedLyricsParser.parse(lrcText: lrc)
        let range = SmartTrimAnalyzer.rangeForLyricLines(lines: lines, startIndex: 1, endIndex: 2, totalDuration: 60.0)
        XCTAssertEqual(range.lowerBound, 14.35, accuracy: 0.05)
        XCTAssertEqual(range.upperBound, 24.20, accuracy: 0.05)

        // Regression: duration not yet known (0 or 1.0s) must never crash with lowerBound > upperBound
        let zeroDurRange = SmartTrimAnalyzer.rangeForLyricLines(lines: lines, startIndex: 2, endIndex: 3, totalDuration: 1.0)
        XCTAssertLessThan(zeroDurRange.lowerBound, zeroDurRange.upperBound)
        XCTAssertEqual(zeroDurRange.lowerBound, 18.85, accuracy: 0.05)
    }

    func testCoordinatorBoundaryAndFadeEnvelope() {
        let key = "BOUNDARY_TEST_\(UUID().uuidString)"
        let cut = TrimCutRecord(
            mediaKey: key,
            mediaKind: .localAudio,
            title: "Boundary",
            startTime: 10.0,
            endTime: 25.0,
            fadeInDuration: 1.0,
            fadeOutDuration: 1.0,
            isLoopEnabled: true,
            isPlaybackActive: true
        )
        SmartTrimmerCoordinator.shared.saveCut(cut)
        defer { SmartTrimmerCoordinator.shared.deleteCut(mediaKey: key, kind: .localAudio) }

        let jumpStart = SmartTrimmerCoordinator.shared.evaluatePlaybackBoundary(
            mediaKey: key,
            kind: .localAudio,
            currentTime: 0.0,
            duration: 60.0,
            isPlaying: true,
            trackJustChanged: true
        )
        XCTAssertEqual(jumpStart, .seek(to: 10.0))

        XCTAssertEqual(SmartTrimmerCoordinator.shared.playbackFadeMultiplier(for: cut, at: 10.5), 0.5, accuracy: 0.05)
        XCTAssertEqual(SmartTrimmerCoordinator.shared.playbackFadeMultiplier(for: cut, at: 15.0), 1.0, accuracy: 0.01)
        XCTAssertEqual(SmartTrimmerCoordinator.shared.playbackFadeMultiplier(for: cut, at: 24.5), 0.5, accuracy: 0.05)
    }

    func testLocalAudioExportM4AAndM4R() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mooziac-export-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Synthesize a 4.0s mono WAV test tone
        let sourceURL = tempDir.appendingPathComponent("tone.wav")
        let sampleRate: Double = 44100
        let frameCount = AVAudioFrameCount(sampleRate * 4.0)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        if let ch = buffer.floatChannelData?[0] {
            for i in 0..<Int(frameCount) {
                ch[i] = 0.25 * sin(2.0 * .pi * 440.0 * Float(i) / Float(sampleRate))
            }
        }
        let audioFile = try AVAudioFile(forWriting: sourceURL, settings: format.settings)
        try audioFile.write(from: buffer)

        let outM4A = tempDir.appendingPathComponent("clip.m4a")
        let req = SmartExportRequest(
            title: "Test Tone",
            artist: "Mooziac",
            sourceURL: sourceURL,
            startTime: 1.0,
            endTime: 2.5,
            fadeInDuration: 0.2,
            fadeOutDuration: 0.2,
            normalizeLoudness: false,
            format: .m4a,
            destinationURL: outM4A
        )

        let exportedURL = try await SmartMediaExporter.shared.export(request: req)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportedURL.path))

        let exportedAsset = AVURLAsset(url: exportedURL)
        let dur = try await exportedAsset.load(.duration)
        XCTAssertEqual(CMTimeGetSeconds(dur), 1.5, accuracy: 0.25)

        let outM4R = tempDir.appendingPathComponent("ringtone.m4r")
        let ringReq = SmartExportRequest(
            title: "Ringtone",
            sourceURL: sourceURL,
            startTime: 0.5,
            endTime: 2.5,
            format: .m4r,
            destinationURL: outM4R
        )
        let ringURL = try await SmartMediaExporter.shared.export(request: ringReq)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ringURL.path))
    }

    func testMenuBarDropValidationAndQueueIsolation() {
        XCTAssertTrue(AudioDropValidator.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/song.mp3")))
        XCTAssertTrue(AudioDropValidator.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/clip.m4a")))
        XCTAssertTrue(AudioDropValidator.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/lossless.flac")))
        XCTAssertFalse(AudioDropValidator.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/notes.txt")))
        XCTAssertFalse(AudioDropValidator.isSupportedAudioURL(URL(fileURLWithPath: "/tmp/image.png")))

        let q1 = LocalTrack(id: "Q1", title: "Queue One", artist: "Artist", duration: 180, fileURL: URL(fileURLWithPath: "/tmp/q1.mp3"))
        let q2 = LocalTrack(id: "Q2", title: "Queue Two", artist: "Artist", duration: 200, fileURL: URL(fileURLWithPath: "/tmp/q2.mp3"))
        let dropped = LocalTrack(id: "DROP_1", title: "Dropped Song", artist: "Local Audio", duration: 40, fileURL: URL(fileURLWithPath: "/tmp/drop.mp3"))

        let player = NativeAudioPlayer.shared
        player.play(track: q1, in: [q1, q2])
        player.pause()
        let savedQueue = player.currentQueue
        let savedIndex = player.currentIndex

        player.playEphemeralTrack(dropped)
        XCTAssertTrue(player.isPlayingEphemeralTrack)
        XCTAssertEqual(player.activeDisplayTrack?.id, dropped.id)
        XCTAssertEqual(player.currentQueue, savedQueue)
        XCTAssertEqual(player.currentIndex, savedIndex)

        player.finishEphemeralPlaybackPaused()
        XCTAssertFalse(player.isPlayingEphemeralTrack)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.currentTrack?.id, q1.id)
        XCTAssertEqual(player.currentQueue, savedQueue)
        XCTAssertEqual(player.currentIndex, savedIndex)
    }
}
