import Foundation
import AVFoundation
import AppKit

/// Output formats supported by Mooziac's Smart Trimmer exporter.
public enum SmartExportFormat: String, CaseIterable, Sendable {
    case m4a = "M4A Audio"
    case m4r = "iPhone Ringtone (.m4r)"
    case mp3 = "MP3 Audio"
    case wav = "WAV Lossless"
    case mp4 = "MP4 Video"

    public var fileExtension: String {
        switch self {
        case .m4a: return "m4a"
        case .m4r: return "m4r"
        case .mp3: return "mp3"
        case .wav: return "wav"
        case .mp4: return "mp4"
        }
    }

    public var isAudioOnly: Bool {
        self != .mp4
    }
}

public struct SmartExportRequest: Sendable {
    public let title: String
    public let artist: String
    public let sourceURL: URL?
    public let videoId: String?
    public let startTime: Double
    public let endTime: Double
    public let fadeInDuration: Double
    public let fadeOutDuration: Double
    public let normalizeLoudness: Bool
    public let format: SmartExportFormat
    public let cropRect: NormalizedCropRect?
    public let destinationURL: URL

    public init(
        title: String,
        artist: String = "",
        sourceURL: URL? = nil,
        videoId: String? = nil,
        startTime: Double,
        endTime: Double,
        fadeInDuration: Double = 0.35,
        fadeOutDuration: Double = 0.50,
        normalizeLoudness: Bool = true,
        format: SmartExportFormat,
        cropRect: NormalizedCropRect? = nil,
        destinationURL: URL
    ) {
        self.title = title
        self.artist = artist
        self.sourceURL = sourceURL
        self.videoId = videoId
        self.startTime = max(0.0, startTime)
        self.endTime = format == .m4r ? min(max(startTime + 0.5, endTime), startTime + 40.0) : max(startTime + 0.2, endTime)
        self.fadeInDuration = max(0.0, fadeInDuration)
        self.fadeOutDuration = max(0.0, fadeOutDuration)
        self.normalizeLoudness = normalizeLoudness
        self.format = format
        self.cropRect = cropRect
        self.destinationURL = destinationURL
    }
}

public enum SmartExportError: LocalizedError {
    case missingSource
    case unsupportedFormat(String)
    case missingDependency(String)
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingSource:
            return "No playable local file or YouTube ID found for this item."
        case .unsupportedFormat(let msg), .missingDependency(let msg), .exportFailed(let msg):
            return msg
        }
    }
}

/// Unified clip exporter using AVAssetExportSession for local Apple-native media
/// and yt-dlp + ffmpeg for online YouTube clips, MP3 encoding, and non-Apple codecs.
public final class SmartMediaExporter {
    public static let shared = SmartMediaExporter()

    public static let defaultClipsDirectory: URL = {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
            .appendingPathComponent("MooziacClips", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private init() {}

    public static func sanitizedFilename(_ raw: String, fallback: String = "Mooziac Clip") -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let clean = raw
            .components(separatedBy: invalid)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? fallback : String(clean.prefix(80))
    }

    public static func defaultDestinationURL(title: String, format: SmartExportFormat) -> URL {
        let base = sanitizedFilename(title)
        var candidate = defaultClipsDirectory.appendingPathComponent("\(base) (Trimmed).\(format.fileExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = defaultClipsDirectory.appendingPathComponent("\(base) (Trimmed \(counter)).\(format.fileExtension)")
            counter += 1
        }
        return candidate
    }

    public func export(
        request: SmartExportRequest,
        onProgress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> URL {
        try FileManager.default.createDirectory(
            at: request.destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if FileManager.default.fileExists(atPath: request.destinationURL.path) {
            try? FileManager.default.removeItem(at: request.destinationURL)
        }

        if let localURL = request.sourceURL, FileManager.default.fileExists(atPath: localURL.path) {
            return try await exportLocalAsset(localURL: localURL, request: request, onProgress: onProgress)
        }

        if let vid = request.videoId, !vid.isEmpty {
            return try await exportOnlineYouTubeClip(videoId: vid, request: request, onProgress: onProgress)
        }

        throw SmartExportError.missingSource
    }

    // MARK: - Local Asset Export

    private func exportLocalAsset(
        localURL: URL,
        request: SmartExportRequest,
        onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws -> URL {
        onProgress?(0.1, "Preparing local clip…")

        // Use ffmpeg when MP3 requested, or when local source is a non-Apple container/codec (webm/opus/mkv/flac)
        let ext = localURL.pathExtension.lowercased()
        let needsFFmpeg = (request.format == .mp3)
            || ["webm", "mkv", "ogg", "opus"].contains(ext)
            || (request.format == .wav && ext == "flac")

        if needsFFmpeg, let ffmpegBin = resolveFFmpegBinary() {
            return try await exportWithFFmpeg(ffmpegBin: ffmpegBin, inputURL: localURL, request: request, onProgress: onProgress)
        }

        if request.format == .wav {
            return try await exportLocalWAV(inputURL: localURL, request: request, onProgress: onProgress)
        }

        if request.format == .mp3 {
            throw SmartExportError.missingDependency("FFmpeg is required for MP3 export (brew install ffmpeg), or choose M4A / WAV.")
        }

        return try await exportWithAVAsset(inputURL: localURL, request: request, onProgress: onProgress)
    }

    private func exportWithAVAsset(
        inputURL: URL,
        request: SmartExportRequest,
        onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws -> URL {
        let asset = AVURLAsset(url: inputURL)
        let durationCM = try await asset.load(.duration)
        let totalDuration = max(0.2, CMTimeGetSeconds(durationCM))
        let start = min(max(0.0, request.startTime), max(0.0, totalDuration - 0.2))
        let end = min(totalDuration, max(start + 0.2, request.endTime))
        let timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            end: CMTime(seconds: end, preferredTimescale: 600)
        )

        let composition = AVMutableComposition()
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTracks = request.format.isAudioOnly ? [] : (try await asset.loadTracks(withMediaType: .video))

        var audioMixParams: [AVMutableAudioMixInputParameters] = []
        if let srcAudio = audioTracks.first,
           let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try compAudio.insertTimeRange(timeRange, of: srcAudio, at: .zero)
            let params = AVMutableAudioMixInputParameters(track: compAudio)
            let clipDur = end - start
            if request.fadeInDuration > 0.02 && clipDur > request.fadeInDuration + 0.1 {
                params.setVolumeRamp(
                    fromStartVolume: 0.0,
                    toEndVolume: 1.0,
                    timeRange: CMTimeRange(
                        start: .zero,
                        duration: CMTime(seconds: request.fadeInDuration, preferredTimescale: 600)
                    )
                )
            }
            if request.fadeOutDuration > 0.02 && clipDur > request.fadeOutDuration + 0.1 {
                let fadeStart = CMTime(seconds: max(0.0, clipDur - request.fadeOutDuration), preferredTimescale: 600)
                params.setVolumeRamp(
                    fromStartVolume: 1.0,
                    toEndVolume: 0.0,
                    timeRange: CMTimeRange(
                        start: fadeStart,
                        duration: CMTime(seconds: request.fadeOutDuration, preferredTimescale: 600)
                    )
                )
            }
            audioMixParams.append(params)
        }

        var videoComposition: AVMutableVideoComposition?
        if let srcVideo = videoTracks.first,
           let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try compVideo.insertTimeRange(timeRange, of: srcVideo, at: .zero)
            let naturalSize = try await srcVideo.load(.naturalSize)
            let preferredTransform = try await srcVideo.load(.preferredTransform)
            let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
            let orientedSize = CGSize(width: abs(transformedRect.width), height: abs(transformedRect.height))

            if let crop = request.cropRect {
                let cropW = max(16.0, round(orientedSize.width * crop.width))
                let cropH = max(16.0, round(orientedSize.height * crop.height))
                let cropX = round(orientedSize.width * crop.x)
                let cropY = round(orientedSize.height * crop.y)

                let vComp = AVMutableVideoComposition()
                vComp.renderSize = CGSize(width: cropW, height: cropH)
                vComp.frameDuration = CMTime(value: 1, timescale: 30)

                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = CMTimeRange(start: .zero, duration: timeRange.duration)
                let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideo)

                var finalTransform = preferredTransform
                finalTransform = finalTransform.concatenating(CGAffineTransform(translationX: -transformedRect.minX - cropX, y: -transformedRect.minY - cropY))
                layerInstruction.setTransform(finalTransform, at: .zero)
                instruction.layerInstructions = [layerInstruction]
                vComp.instructions = [instruction]
                videoComposition = vComp
            } else {
                compVideo.preferredTransform = preferredTransform
            }
        }

        let preset: String
        let outputFileType: AVFileType
        let tempExportURL: URL
        if request.format == .mp4 {
            preset = AVAssetExportPresetHighestQuality
            outputFileType = .mp4
            tempExportURL = request.destinationURL
        } else {
            preset = AVAssetExportPresetAppleM4A
            outputFileType = .m4a
            tempExportURL = request.format == .m4r
                ? request.destinationURL.deletingPathExtension().appendingPathExtension("m4a")
                : request.destinationURL
        }

        if FileManager.default.fileExists(atPath: tempExportURL.path) {
            try? FileManager.default.removeItem(at: tempExportURL)
        }

        guard let exportSession = AVAssetExportSession(asset: composition, presetName: preset) else {
            if let ffmpegBin = resolveFFmpegBinary() {
                return try await exportWithFFmpeg(ffmpegBin: ffmpegBin, inputURL: inputURL, request: request, onProgress: onProgress)
            }
            throw SmartExportError.exportFailed("Unable to initialize native AVAssetExportSession.")
        }

        exportSession.outputURL = tempExportURL
        exportSession.outputFileType = outputFileType
        exportSession.shouldOptimizeForNetworkUse = true
        if !audioMixParams.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = audioMixParams
            exportSession.audioMix = mix
        }
        if let vComp = videoComposition {
            exportSession.videoComposition = vComp
        }

        var metadataItems: [AVMetadataItem] = []
        if !request.title.isEmpty {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierTitle
            item.value = request.title as NSString
            metadataItems.append(item)
        }
        if !request.artist.isEmpty {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierArtist
            item.value = request.artist as NSString
            metadataItems.append(item)
        }
        if !metadataItems.isEmpty {
            exportSession.metadata = metadataItems
        }

        onProgress?(0.35, "Rendering trimmed clip…")

        let pollTask = Task {
            while !Task.isCancelled && exportSession.status == .exporting {
                onProgress?(0.35 + Double(exportSession.progress) * 0.60, "Rendering trimmed clip…")
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }

        await exportSession.export()
        pollTask.cancel()

        guard exportSession.status == .completed else {
            let errMsg = exportSession.error?.localizedDescription ?? "Unknown export error"
            if let ffmpegBin = resolveFFmpegBinary() {
                return try await exportWithFFmpeg(ffmpegBin: ffmpegBin, inputURL: inputURL, request: request, onProgress: onProgress)
            }
            if !audioMixParams.isEmpty,
               let fallbackSession = AVAssetExportSession(asset: composition, presetName: preset) {
                fallbackSession.outputURL = tempExportURL
                fallbackSession.outputFileType = outputFileType
                await fallbackSession.export()
                if fallbackSession.status == .completed {
                    if request.format == .m4r && tempExportURL != request.destinationURL {
                        if FileManager.default.fileExists(atPath: request.destinationURL.path) {
                            try? FileManager.default.removeItem(at: request.destinationURL)
                        }
                        try FileManager.default.moveItem(at: tempExportURL, to: request.destinationURL)
                    }
                    onProgress?(1.0, "Export complete")
                    return request.destinationURL
                }
            }
            throw SmartExportError.exportFailed(errMsg)
        }

        if request.format == .m4r && tempExportURL != request.destinationURL {
            if FileManager.default.fileExists(atPath: request.destinationURL.path) {
                try? FileManager.default.removeItem(at: request.destinationURL)
            }
            try FileManager.default.moveItem(at: tempExportURL, to: request.destinationURL)
        }

        onProgress?(1.0, "Export complete")
        return request.destinationURL
    }

    private func exportLocalWAV(
        inputURL: URL,
        request: SmartExportRequest,
        onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws -> URL {
        return try await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: inputURL)
            guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw SmartExportError.exportFailed("Source file has no audio track.")
            }
            let durationCM = try await asset.load(.duration)
            let totalDuration = max(0.2, CMTimeGetSeconds(durationCM))
            let start = min(max(0.0, request.startTime), max(0.0, totalDuration - 0.2))
            let end = min(totalDuration, max(start + 0.2, request.endTime))

            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                end: CMTime(seconds: end, preferredTimescale: 600)
            )
            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 2
            ]
            let readerOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
            guard reader.canAdd(readerOutput) else {
                throw SmartExportError.exportFailed("Could not configure PCM reader for WAV export.")
            }
            reader.add(readerOutput)

            let writer = try AVAssetWriter(outputURL: request.destinationURL, fileType: .wav)
            let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: pcmSettings)
            writerInput.expectsMediaDataInRealTime = false
            guard writer.canAdd(writerInput) else {
                throw SmartExportError.exportFailed("Could not configure WAV writer.")
            }
            writer.add(writerInput)

            guard reader.startReading(), writer.startWriting() else {
                throw SmartExportError.exportFailed(reader.error?.localizedDescription ?? writer.error?.localizedDescription ?? "Failed to start WAV export.")
            }
            writer.startSession(atSourceTime: CMTime(seconds: start, preferredTimescale: 600))
            onProgress?(0.4, "Writing lossless WAV…")

            while reader.status == .reading {
                while !writerInput.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                if let sampleBuffer = readerOutput.copyNextSampleBuffer() {
                    writerInput.append(sampleBuffer)
                    CMSampleBufferInvalidate(sampleBuffer)
                } else {
                    break
                }
            }
            writerInput.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else {
                throw SmartExportError.exportFailed(writer.error?.localizedDescription ?? "WAV export failed.")
            }
            onProgress?(1.0, "Export complete")
            return request.destinationURL
        }.value
    }

    // MARK: - Online YouTube & FFmpeg Path

    private func exportOnlineYouTubeClip(
        videoId: String,
        request: SmartExportRequest,
        onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws -> URL {
        let ytdlpPath = await MainActor.run { YouTubeDownloadService.shared.ytdlpPath }
        guard let ytdlp = ytdlpPath else {
            throw SmartExportError.missingDependency("yt-dlp is required to trim online streams. Open Downloads or run: brew install yt-dlp")
        }

        let ffmpegDir = DownloadManager.resolveFFmpegLocation()
        guard let ffmpegDir else {
            throw SmartExportError.missingDependency("FFmpeg is required for fast online clip trimming. Install via: brew install ffmpeg")
        }

        let startStr = Self.formatFFmpegTimestamp(request.startTime)
        let endStr = Self.formatFFmpegTimestamp(request.endTime)
        let sectionArg = "*\(startStr)-\(endStr)"

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mooziac-trim-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tempTemplate = tempDir.appendingPathComponent("raw.%(ext)s").path
        var args = [
            "--no-playlist",
            "--no-mtime",
            "--ffmpeg-location", ffmpegDir,
            "--download-sections", sectionArg,
            "--force-keyframes-at-cuts"
        ]
        if request.format.isAudioOnly {
            args.append(contentsOf: ["-f", "ba[ext=m4a]/ba/b"])
        } else {
            args.append(contentsOf: ["-f", "bv*[height<=1080][ext=mp4]+ba[ext=m4a]/b[height<=1080][ext=mp4]/b", "--merge-output-format", "mp4"])
        }
        args.append(contentsOf: ["-o", tempTemplate, "https://www.youtube.com/watch?v=\(videoId)"])

        onProgress?(0.20, "Fetching trimmed section…")
        try await runProcess(executable: ytdlp, arguments: args)

        let downloadedFiles = (try? FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)) ?? []
        guard let rawFile = downloadedFiles.first(where: { !$0.lastPathComponent.hasPrefix(".") }) else {
            throw SmartExportError.exportFailed("yt-dlp did not produce an output clip.")
        }

        let ffmpegBin = "\(ffmpegDir)/ffmpeg"
        onProgress?(0.65, "Polishing fades & format…")
        let normalizedRequest = SmartExportRequest(
            title: request.title,
            artist: request.artist,
            sourceURL: rawFile,
            videoId: nil,
            startTime: 0.0,
            endTime: max(0.5, request.endTime - request.startTime),
            fadeInDuration: request.fadeInDuration,
            fadeOutDuration: request.fadeOutDuration,
            normalizeLoudness: request.normalizeLoudness,
            format: request.format,
            cropRect: request.cropRect,
            destinationURL: request.destinationURL
        )
        return try await exportWithFFmpeg(ffmpegBin: ffmpegBin, inputURL: rawFile, request: normalizedRequest, onProgress: onProgress)
    }

    private func exportWithFFmpeg(
        ffmpegBin: String,
        inputURL: URL,
        request: SmartExportRequest,
        onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws -> URL {
        let clipDuration = max(0.2, request.endTime - request.startTime)
        var args: [String] = [
            "-nostdin",
            "-y",
            "-ss", String(format: "%.3f", request.startTime),
            "-t", String(format: "%.3f", clipDuration),
            "-i", inputURL.path
        ]

        var audioFilters: [String] = []
        if request.fadeInDuration > 0.02 && clipDuration > request.fadeInDuration + 0.1 {
            audioFilters.append(String(format: "afade=t=in:st=0:d=%.3f", request.fadeInDuration))
        }
        if request.fadeOutDuration > 0.02 && clipDuration > request.fadeOutDuration + 0.1 {
            let fadeStart = max(0.0, clipDuration - request.fadeOutDuration)
            audioFilters.append(String(format: "afade=t=out:st=%.3f:d=%.3f", fadeStart, request.fadeOutDuration))
        }
        if request.normalizeLoudness {
            audioFilters.append("loudnorm=I=-14:TP=-1.5:LRA=11")
        }
        if !audioFilters.isEmpty {
            args.append(contentsOf: ["-af", audioFilters.joined(separator: ",")])
        }

        if request.format.isAudioOnly {
            args.append("-vn")
            switch request.format {
            case .m4a, .m4r:
                args.append(contentsOf: ["-c:a", "aac", "-b:a", "256k", "-f", "mp4"])
            case .mp3:
                args.append(contentsOf: ["-c:a", "libmp3lame", "-q:a", "0"])
            case .wav:
                args.append(contentsOf: ["-c:a", "pcm_s16le"])
            case .mp4:
                break
            }
        } else {
            if let crop = request.cropRect {
                let vf = String(format: "crop=iw*%.4f:ih*%.4f:iw*%.4f:ih*%.4f,scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920", crop.width, crop.height, crop.x, crop.y)
                args.append(contentsOf: ["-vf", vf])
            }
            args.append(contentsOf: ["-c:v", "libx264", "-preset", "veryfast", "-crf", "18", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart"])
        }

        if !request.title.isEmpty {
            args.append(contentsOf: ["-metadata", "title=\(request.title)"])
        }
        if !request.artist.isEmpty {
            args.append(contentsOf: ["-metadata", "artist=\(request.artist)"])
        }
        args.append(request.destinationURL.path)

        onProgress?(0.75, "Encoding \(request.format.fileExtension.uppercased())…")
        try await runProcess(executable: ffmpegBin, arguments: args)
        onProgress?(1.0, "Export complete")
        return request.destinationURL
    }

    private func resolveFFmpegBinary() -> String? {
        guard let dir = DownloadManager.resolveFFmpegLocation() else { return nil }
        let path = "\(dir)/ffmpeg"
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    private func runProcess(executable: String, arguments: [String]) async throws {
        try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: executable)
            proc.arguments = arguments
            proc.environment = DownloadManager.makeProcessEnvironment()
            proc.standardInput = FileHandle.nullDevice
            let combinedPipe = Pipe()
            proc.standardOutput = combinedPipe
            proc.standardError = combinedPipe
            try proc.run()
            let outputData = combinedPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if proc.terminationStatus != 0 {
                let msg = String(data: outputData, encoding: .utf8)?
                    .components(separatedBy: .newlines)
                    .last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "Process exited with status \(proc.terminationStatus)"
                throw SmartExportError.exportFailed(msg)
            }
        }.value
    }

    private static func formatFFmpegTimestamp(_ seconds: Double) -> String {
        let clamped = max(0.0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%02d:%06.3f", mins, secs)
    }
}
