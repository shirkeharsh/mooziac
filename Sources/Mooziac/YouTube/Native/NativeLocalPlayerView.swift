import AppKit
import AVFoundation
import AVKit
import MediaPlayer
import WebKit

/// Native macOS 4K hardware-accelerated player for downloaded YouTube videos.
/// Features a liquid-glass floating HUD, live scrub thumbnail preview, trackpad gestures,
/// speed/loop/audio/subtitle controls, Picture-in-Picture, frame export, and Now Playing integration.
final class NativeLocalPlayerView: NSView, AVPictureInPictureControllerDelegate {
    var onClose: (() -> Void)?
    var onPlayNext: (() -> Void)?
    var onPlayPrevious: (() -> Void)?
    var onProgressUpdated: ((URL, Double) -> Void)?

    private let player = AVPlayer()
    private let playerLayer = AVPlayerLayer()
    private let mpvLayer = MPVVideoLayer()
    private var pipController: AVPictureInPictureController?
    private var fallbackWebView: WKWebView?
    private var usingWebFallback = false
    private var usingMPV = false
    private var mpvPaused = false
    private var mpvTime: Double = 0
    private var mpvDuration: Double = 0
    private var mpvHasSubtitles = false
    private var mpvHasMultipleAudio = false

    // Floating glass top header (title + Back + Save Frame)
    private let topOverlay = NSVisualEffectView()
    private let backButton = NSButton()
    private let titleLabel = NSTextField(labelWithString: "")
    private let resolutionBadge = NSTextField(labelWithString: "")
    private let finderButton = NSButton()

    // Floating glass bottom control dock
    private let bottomDock = NSVisualEffectView()
    private let timeLabel = NSTextField(labelWithString: "0:00")
    private let durationLabel = NSTextField(labelWithString: "0:00")
    private let timelineSlider = NSSlider()
    private let prevButton = NSButton()
    private let back10Button = NSButton()
    private let playPauseButton = NSButton()
    private let forward10Button = NSButton()
    private let nextButton = NSButton()
    private let muteButton = NSButton()
    private let volumeSlider = NSSlider()
    private let speedButton = NSButton()
    private let loopButton = NSButton()
    private let tracksButton = NSButton()
    private let pipButton = NSButton()
    private let fullscreenButton = NSButton()

    // Live scrub thumbnail preview
    private let previewCard = GlassView(cornerRadius: 12, fill: NSColor(white: 0.08, alpha: 0.92))
    private let previewImageView = NSImageView()
    private let previewTimeLabel = NSTextField(labelWithString: "")
    private var previewGenerator: AVAssetImageGenerator?
    private var previewCenterX: NSLayoutConstraint!
    private var lastPreviewSecond: Int = -1

    // Transcode progress overlay for non-Apple codecs (AV1/VP9/Opus)
    private let transcodeOverlay = NSView()
    private let transcodeSpinner = NSProgressIndicator()
    private let transcodeBar = NSProgressIndicator()
    private let transcodeLabel = NSTextField(labelWithString: "Preparing video for native playback…")
    private var transcodeProcess: Process?

    // State
    private var currentURL: URL?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var rateObserver: NSKeyValueObservation?
    private var hideTimer: Timer?
    private var isScrubbing = false
    private var isLooping = false
    private var playbackRate: Float = 1.0
    private var isPlaying: Bool {
        usingMPV ? !mpvPaused : (player.rate > 0)
    }
    private var keyMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        appearance = NSAppearance(named: .darkAqua)

        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)

        mpvLayer.isHidden = true
        pipButton.isHidden = (pipController == nil)
        layer?.addSublayer(mpvLayer)
        setupMPVCallbacks()

        if AVPictureInPictureController.isPictureInPictureSupported() {
            pipController = AVPictureInPictureController(playerLayer: playerLayer)
            pipController?.delegate = self
        }

        setupTopOverlay()
        setupBottomDock()
        setupPreviewCard()
        setupTranscodeOverlay()
        setupObservers()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        stop()
        mpvLayer.shutdown()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    // MARK: - Public API

    func play(url: URL, title: String, hasNext: Bool, hasPrevious: Bool, useWebFallback: Bool = false, useMPV: Bool = false) {
        stopCurrentItem()
        currentURL = url
        usingWebFallback = useWebFallback
        usingMPV = useMPV
        titleLabel.stringValue = title
        prevButton.isEnabled = hasPrevious
        nextButton.isEnabled = hasNext
        prevButton.alphaValue = hasPrevious ? 1.0 : 0.35
        nextButton.alphaValue = hasNext ? 1.0 : 0.35

        if useMPV {
            transcodeOverlay.isHidden = true
            transcodeSpinner.stopAnimation(nil)
            fallbackWebView?.isHidden = true
            playerLayer.isHidden = true
            mpvLayer.isHidden = false
            bottomDock.isHidden = false
            pipButton.isHidden = true
            mpvHasSubtitles = false
            mpvHasMultipleAudio = false
            updateTracksButtonAvailability(available: false)
            mpvTime = 0
            mpvDuration = 0
            mpvPaused = false
            playPauseButton.image = nativeSymbol(["pause.fill"], pointSize: 18)
            mpvLayer.loadFile(url)
            mpvLayer.setVolume(Double(player.volume) * 100.0)
            mpvLayer.setMuted(player.isMuted)
            mpvLayer.setSpeed(Double(playbackRate))
            mpvLayer.setLoop(isLooping)
            showControlsTemporarily()
            installKeyMonitor()
            return
        }

        mpvLayer.isHidden = true
        pipButton.isHidden = (pipController == nil)

        if useWebFallback {
            prepareAndPlayTranscoded(url: url, title: title, hasNext: hasNext, hasPrevious: hasPrevious)
            return
        }

        transcodeOverlay.isHidden = true
        transcodeSpinner.stopAnimation(nil)
        fallbackWebView?.isHidden = true
        playerLayer.isHidden = false
        bottomDock.isHidden = false

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)

        // Prepare live scrub preview generator
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 240, height: 135)
        previewGenerator = gen

        // Restore saved resume position if < 95%
        let saved = Self.savedProgress(for: url)
        Task { [weak self] in
            guard let self else { return }
            let durationTime = try? await asset.load(.duration)
            let tracks = try? await asset.loadTracks(withMediaType: .video)
            let naturalSize = try? await tracks?.first?.load(.naturalSize)
            let seconds = durationTime.map { CMTimeGetSeconds($0) } ?? 0

            await MainActor.run {
                guard self.currentURL == url else { return }
                if let size = naturalSize {
                    let h = Int(max(size.width, size.height) > 0 ? min(size.width, size.height) : 0)
                    if h >= 2160 { self.resolutionBadge.stringValue = "4K" }
                    else if h >= 1440 { self.resolutionBadge.stringValue = "1440p" }
                    else if h >= 1080 { self.resolutionBadge.stringValue = "1080p" }
                    else if h >= 720 { self.resolutionBadge.stringValue = "720p" }
                    else if h > 0 { self.resolutionBadge.stringValue = "\(h)p" }
                    else { self.resolutionBadge.stringValue = "" }
                    self.resolutionBadge.isHidden = self.resolutionBadge.stringValue.isEmpty
                }
                if seconds.isFinite && seconds > 0 {
                    self.timelineSlider.maxValue = seconds
                    self.durationLabel.stringValue = Self.formatTime(seconds)
                    if saved > 0.02 && saved < 0.95 {
                        let target = CMTime(seconds: seconds * saved, preferredTimescale: 600)
                        self.player.seek(to: target)
                    }
                }
                self.player.play()
                self.player.rate = self.playbackRate
                self.updateNowPlaying(title: title, duration: seconds)
                self.showControlsTemporarily()
            }
        }
        installKeyMonitor()
    }

    func stop() {
        saveCurrentProgress()
        stopCurrentItem()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func setupTranscodeOverlay() {
        transcodeOverlay.translatesAutoresizingMaskIntoConstraints = false
        transcodeOverlay.isHidden = true
        addSubview(transcodeOverlay, positioned: .below, relativeTo: topOverlay)

        transcodeSpinner.translatesAutoresizingMaskIntoConstraints = false
        transcodeSpinner.style = .spinning
        transcodeSpinner.controlSize = .regular
        transcodeSpinner.appearance = NSAppearance(named: .darkAqua)

        transcodeLabel.translatesAutoresizingMaskIntoConstraints = false
        transcodeLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        transcodeLabel.textColor = NativeTheme.textSecondary
        transcodeLabel.alignment = .center

        transcodeBar.translatesAutoresizingMaskIntoConstraints = false
        transcodeBar.style = .bar
        transcodeBar.isIndeterminate = false
        transcodeBar.minValue = 0
        transcodeBar.maxValue = 100
        transcodeBar.doubleValue = 0
        transcodeBar.isHidden = true

        transcodeOverlay.addSubview(transcodeSpinner)
        transcodeOverlay.addSubview(transcodeLabel)
        transcodeOverlay.addSubview(transcodeBar)

        NSLayoutConstraint.activate([
            transcodeOverlay.topAnchor.constraint(equalTo: topAnchor),
            transcodeOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            transcodeOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            transcodeOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),

            transcodeSpinner.centerXAnchor.constraint(equalTo: transcodeOverlay.centerXAnchor),
            transcodeSpinner.centerYAnchor.constraint(equalTo: transcodeOverlay.centerYAnchor, constant: -24),
            transcodeLabel.topAnchor.constraint(equalTo: transcodeSpinner.bottomAnchor, constant: 12),
            transcodeLabel.centerXAnchor.constraint(equalTo: transcodeOverlay.centerXAnchor),
            transcodeBar.topAnchor.constraint(equalTo: transcodeLabel.bottomAnchor, constant: 12),
            transcodeBar.centerXAnchor.constraint(equalTo: transcodeOverlay.centerXAnchor),
            transcodeBar.widthAnchor.constraint(equalToConstant: 240)
        ])
    }

    private func prepareAndPlayTranscoded(url: URL, title: String, hasNext: Bool, hasPrevious: Bool) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Mooziac/Transcoded", isDirectory: true)
        try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        let key = url.lastPathComponent.replacingOccurrences(of: "/", with: "_")
        let outURL = caches.appendingPathComponent(key).deletingPathExtension().appendingPathExtension("mp4")

        if FileManager.default.fileExists(atPath: outURL.path) {
            play(url: outURL, title: title, hasNext: hasNext, hasPrevious: hasPrevious, useWebFallback: false)
            return
        }

        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        guard let ffmpeg = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            playerLayer.isHidden = true
            bottomDock.isHidden = true
            showWebFallback(url: url)
            topOverlay.alphaValue = 1.0
            return
        }

        playerLayer.isHidden = true
        bottomDock.isHidden = true
        topOverlay.alphaValue = 1.0
        transcodeLabel.stringValue = "Converting for native playback (first time only)… 0%"
        transcodeBar.doubleValue = 0
        transcodeBar.isHidden = false
        transcodeOverlay.isHidden = false
        transcodeSpinner.startAnimation(nil)

        let totalSeconds = CMTimeGetSeconds(AVURLAsset(url: url).duration)
        let tmpURL = caches.appendingPathComponent(UUID().uuidString + ".mp4")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ffmpeg)
            proc.arguments = [
                "-y", "-i", url.path,
                "-c:v", "h264_videotoolbox", "-b:v", "8M", "-allow_sw", "1",
                "-c:a", "aac", "-b:a", "192k",
                "-movflags", "+faststart",
                "-progress", "pipe:1", "-nostats",
                tmpURL.path
            ]
            let outPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = FileHandle.nullDevice

            var ok = false
            do {
                try proc.run()
                DispatchQueue.main.async { self?.transcodeProcess = proc }
                let reader = outPipe.fileHandleForReading
                var lineBuffer = ""
                while true {
                    let data = reader.availableData
                    if data.isEmpty { break }
                    guard let chunk = String(data: data, encoding: .utf8) else { continue }
                    lineBuffer += chunk
                    let lines = lineBuffer.components(separatedBy: .newlines)
                    lineBuffer = lines.last ?? ""
                    for rawLine in lines.dropLast() {
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        if line.hasPrefix("out_time_us="),
                           let us = Double(line.dropFirst("out_time_us=".count)) {
                            let curSec = max(0, us / 1_000_000.0)
                            DispatchQueue.main.async {
                                guard let self, self.currentURL == url else { return }
                                if totalSeconds.isFinite, totalSeconds > 0 {
                                    let pct = min(max((curSec / totalSeconds) * 100.0, 0), 99)
                                    self.transcodeBar.doubleValue = pct
                                    self.transcodeLabel.stringValue = "Converting for native playback… \(Int(pct))% (\(Self.formatTime(curSec)) / \(Self.formatTime(totalSeconds)))"
                                } else {
                                    self.transcodeLabel.stringValue = "Converting for native playback… \(Self.formatTime(curSec))"
                                }
                            }
                        }
                    }
                }
                proc.waitUntilExit()
                ok = (proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: tmpURL.path))
            } catch {
                ok = false
            }
            if ok {
                try? FileManager.default.removeItem(at: outURL)
                try? FileManager.default.moveItem(at: tmpURL, to: outURL)
            } else {
                try? FileManager.default.removeItem(at: tmpURL)
            }
            DispatchQueue.main.async {
                guard let self, self.currentURL == url else { return }
                self.transcodeProcess = nil
                self.transcodeSpinner.stopAnimation(nil)
                self.transcodeBar.isHidden = true
                self.transcodeOverlay.isHidden = true
                if ok {
                    self.play(url: outURL, title: title, hasNext: hasNext, hasPrevious: hasPrevious, useWebFallback: false)
                } else {
                    self.showWebFallback(url: url)
                }
            }
        }
    }

    private func showWebFallback(url: URL) {
        let wv: WKWebView
        if let existing = fallbackWebView {
            wv = existing
        } else {
            let config = WKWebViewConfiguration()
            config.mediaTypesRequiringUserActionForPlayback = []
            let created = WKWebView(frame: bounds, configuration: config)
            created.translatesAutoresizingMaskIntoConstraints = false
            created.wantsLayer = true
            created.layer?.backgroundColor = NSColor.black.cgColor
            addSubview(created, positioned: .below, relativeTo: topOverlay)
            NSLayoutConstraint.activate([
                created.topAnchor.constraint(equalTo: topAnchor),
                created.bottomAnchor.constraint(equalTo: bottomAnchor),
                created.leadingAnchor.constraint(equalTo: leadingAnchor),
                created.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            fallbackWebView = created
            wv = created
        }
        wv.isHidden = false
        let escapedSrc = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let html = """
        <!doctype html>
        <html>
        <head><meta charset="utf-8"><style>
        html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; display: flex; align-items: center; justify-content: center; }
        video { width: 100%; height: 100%; object-fit: contain; outline: none; }
        </style></head>
        <body><video controls autoplay playsinline src="\(escapedSrc)"></video></body>
        </html>
        """
        let tempHTML = url.deletingLastPathComponent().appendingPathComponent(".mooziac_player.html")
        try? html.write(to: tempHTML, atomically: true, encoding: .utf8)
        wv.loadFileURL(tempHTML, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    private func stopCurrentItem() {
        hideTimer?.invalidate()
        hideTimer = nil
        if let proc = transcodeProcess, proc.isRunning {
            proc.terminate()
        }
        transcodeProcess = nil
        transcodeSpinner.stopAnimation(nil)
        transcodeOverlay.isHidden = true
        player.pause()
        player.replaceCurrentItem(with: nil)
        if usingMPV {
            mpvLayer.stopPlayback()
        }
        usingMPV = false
        if let wv = fallbackWebView {
            wv.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){m.pause();m.src='';});", completionHandler: nil)
            wv.loadHTMLString("", baseURL: nil)
            wv.isHidden = true
        }
        previewGenerator?.cancelAllCGImageGeneration()
        previewGenerator = nil
        previewCard.isHidden = true
    }

    // MARK: - Layout & Tracking

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        mpvLayer.frame = bounds
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseMoved(with event: NSEvent) {
        showControlsTemporarily()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.toggleFullScreen(nil)
        } else {
            showControlsTemporarily()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        showControlsTemporarily()
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.4 {
            // Horizontal two-finger swipe to scrub
            let delta = Double(-event.scrollingDeltaX) * 0.25
            seekBy(delta)
        } else if abs(event.scrollingDeltaY) > 0.5 {
            // Vertical scroll to adjust volume
            let newVol = min(max(player.volume + Float(event.scrollingDeltaY) * 0.015, 0), 1)
            player.volume = newVol
            player.isMuted = (newVol <= 0.001)
            volumeSlider.doubleValue = Double(newVol)
            updateMuteIcon()
        }
    }

    // MARK: - Setup UI

    private func setupTopOverlay() {
        topOverlay.translatesAutoresizingMaskIntoConstraints = false
        topOverlay.material = .hudWindow
        topOverlay.blendingMode = .withinWindow
        topOverlay.state = .active
        topOverlay.wantsLayer = true
        topOverlay.layer?.cornerRadius = 16
        topOverlay.layer?.masksToBounds = true
        topOverlay.layer?.borderWidth = 1
        topOverlay.layer?.borderColor = NativeTheme.glassBorder.cgColor
        addSubview(topOverlay)

        configureIconButton(backButton, symbols: ["chevron.left"], size: 14, action: #selector(backTapped))
        backButton.toolTip = "Back to Downloads"

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingMiddle

        resolutionBadge.translatesAutoresizingMaskIntoConstraints = false
        resolutionBadge.font = .systemFont(ofSize: 10.5, weight: .bold)
        resolutionBadge.textColor = .white
        resolutionBadge.wantsLayer = true
        resolutionBadge.layer?.backgroundColor = NSColor(white: 1, alpha: 0.16).cgColor
        resolutionBadge.layer?.cornerRadius = 6
        resolutionBadge.alignment = .center
        resolutionBadge.isHidden = true

        configureIconButton(finderButton, symbols: ["folder.fill", "folder"], size: 13.5, action: #selector(finderTapped))
        finderButton.toolTip = "Reveal in Finder"

        [backButton, titleLabel, resolutionBadge, finderButton].forEach { topOverlay.addSubview($0) }

        NSLayoutConstraint.activate([
            topOverlay.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            topOverlay.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            topOverlay.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            topOverlay.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topOverlay.leadingAnchor, constant: 10),
            backButton.centerYAnchor.constraint(equalTo: topOverlay.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 30),
            backButton.heightAnchor.constraint(equalToConstant: 30),

            titleLabel.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: topOverlay.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: resolutionBadge.leadingAnchor, constant: -10),

            resolutionBadge.trailingAnchor.constraint(equalTo: finderButton.leadingAnchor, constant: -10),
            resolutionBadge.centerYAnchor.constraint(equalTo: topOverlay.centerYAnchor),
            resolutionBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 38),

            finderButton.trailingAnchor.constraint(equalTo: topOverlay.trailingAnchor, constant: -10),
            finderButton.centerYAnchor.constraint(equalTo: topOverlay.centerYAnchor),
            finderButton.widthAnchor.constraint(equalToConstant: 30),
            finderButton.heightAnchor.constraint(equalToConstant: 30)
        ])
    }

    private func setupBottomDock() {
        bottomDock.translatesAutoresizingMaskIntoConstraints = false
        bottomDock.material = .hudWindow
        bottomDock.blendingMode = .withinWindow
        bottomDock.state = .active
        bottomDock.wantsLayer = true
        bottomDock.layer?.cornerRadius = 20
        bottomDock.layer?.masksToBounds = true
        bottomDock.layer?.borderWidth = 1
        bottomDock.layer?.borderColor = NativeTheme.glassBorder.cgColor
        addSubview(bottomDock)

        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        timeLabel.textColor = NativeTheme.textSecondary

        durationLabel.translatesAutoresizingMaskIntoConstraints = false
        durationLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        durationLabel.textColor = NativeTheme.textSecondary

        timelineSlider.translatesAutoresizingMaskIntoConstraints = false
        timelineSlider.minValue = 0
        timelineSlider.maxValue = 1
        timelineSlider.target = self
        timelineSlider.action = #selector(sliderChanged(_:))
        timelineSlider.isContinuous = true

        configureIconButton(prevButton, symbols: ["backward.end.fill"], size: 14, action: #selector(prevTapped))
        configureIconButton(back10Button, symbols: ["gobackward.10"], size: 15, action: #selector(back10Tapped))
        configureIconButton(playPauseButton, symbols: ["play.fill"], size: 18, action: #selector(playPauseTapped))
        configureIconButton(forward10Button, symbols: ["goforward.10"], size: 15, action: #selector(forward10Tapped))
        configureIconButton(nextButton, symbols: ["forward.end.fill"], size: 14, action: #selector(nextTapped))

        configureIconButton(muteButton, symbols: ["speaker.wave.2.fill"], size: 14, action: #selector(muteTapped))
        volumeSlider.translatesAutoresizingMaskIntoConstraints = false
        volumeSlider.minValue = 0
        volumeSlider.maxValue = 1
        volumeSlider.doubleValue = 1.0
        volumeSlider.target = self
        volumeSlider.action = #selector(volumeChanged(_:))

        speedButton.translatesAutoresizingMaskIntoConstraints = false
        speedButton.isBordered = false
        speedButton.title = "1×"
        speedButton.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        speedButton.contentTintColor = .white
        speedButton.target = self
        speedButton.action = #selector(speedTapped)
        speedButton.toolTip = "Playback Speed"

        configureIconButton(loopButton, symbols: ["repeat"], size: 13.5, action: #selector(loopTapped))
        loopButton.toolTip = "Loop Video"
        loopButton.contentTintColor = NSColor(white: 1, alpha: 0.6)

        configureIconButton(tracksButton, symbols: ["captions.bubble"], size: 14, action: #selector(tracksTapped))
        tracksButton.toolTip = "Audio & Subtitles"

        configureIconButton(pipButton, symbols: ["pip.enter"], size: 14, action: #selector(pipTapped))
        pipButton.toolTip = "Picture in Picture"
        pipButton.isHidden = (pipController == nil)

        configureIconButton(fullscreenButton, symbols: ["arrow.up.left.and.arrow.down.right"], size: 13.5, action: #selector(fullscreenTapped))
        fullscreenButton.toolTip = "Toggle Full Screen"

        let leftGroup = NSStackView(views: [muteButton, volumeSlider])
        leftGroup.orientation = .horizontal
        leftGroup.spacing = 6
        leftGroup.translatesAutoresizingMaskIntoConstraints = false

        let centerGroup = NSStackView(views: [prevButton, back10Button, playPauseButton, forward10Button, nextButton])
        centerGroup.orientation = .horizontal
        centerGroup.spacing = 12
        centerGroup.translatesAutoresizingMaskIntoConstraints = false

        let rightGroup = NSStackView(views: [speedButton, loopButton, tracksButton, pipButton, fullscreenButton])
        rightGroup.orientation = .horizontal
        rightGroup.spacing = 8
        rightGroup.translatesAutoresizingMaskIntoConstraints = false

        [timeLabel, timelineSlider, durationLabel, leftGroup, centerGroup, rightGroup].forEach { bottomDock.addSubview($0) }

        NSLayoutConstraint.activate([
            bottomDock.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            bottomDock.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            bottomDock.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            bottomDock.heightAnchor.constraint(equalToConstant: 82),

            timeLabel.leadingAnchor.constraint(equalTo: bottomDock.leadingAnchor, constant: 18),
            timeLabel.topAnchor.constraint(equalTo: bottomDock.topAnchor, constant: 14),

            durationLabel.trailingAnchor.constraint(equalTo: bottomDock.trailingAnchor, constant: -18),
            durationLabel.centerYAnchor.constraint(equalTo: timeLabel.centerYAnchor),

            timelineSlider.leadingAnchor.constraint(equalTo: timeLabel.trailingAnchor, constant: 10),
            timelineSlider.trailingAnchor.constraint(equalTo: durationLabel.leadingAnchor, constant: -10),
            timelineSlider.centerYAnchor.constraint(equalTo: timeLabel.centerYAnchor),

            volumeSlider.widthAnchor.constraint(equalToConstant: 72),
            leftGroup.leadingAnchor.constraint(equalTo: bottomDock.leadingAnchor, constant: 16),
            leftGroup.bottomAnchor.constraint(equalTo: bottomDock.bottomAnchor, constant: -12),

            centerGroup.centerXAnchor.constraint(equalTo: bottomDock.centerXAnchor),
            centerGroup.centerYAnchor.constraint(equalTo: leftGroup.centerYAnchor),

            rightGroup.trailingAnchor.constraint(equalTo: bottomDock.trailingAnchor, constant: -16),
            rightGroup.centerYAnchor.constraint(equalTo: leftGroup.centerYAnchor)
        ])
    }

    private func setupPreviewCard() {
        previewCard.translatesAutoresizingMaskIntoConstraints = false
        previewCard.isHidden = true
        addSubview(previewCard)

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.wantsLayer = true
        previewImageView.layer?.cornerRadius = 8
        previewImageView.layer?.masksToBounds = true
        previewCard.addSubview(previewImageView)

        previewTimeLabel.translatesAutoresizingMaskIntoConstraints = false
        previewTimeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        previewTimeLabel.textColor = .white
        previewTimeLabel.alignment = .center
        previewCard.addSubview(previewTimeLabel)

        previewCenterX = previewCard.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 120)
        NSLayoutConstraint.activate([
            previewCenterX,
            previewCard.bottomAnchor.constraint(equalTo: bottomDock.topAnchor, constant: -10),
            previewCard.widthAnchor.constraint(equalToConstant: 168),
            previewCard.heightAnchor.constraint(equalToConstant: 116),

            previewImageView.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 6),
            previewImageView.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 6),
            previewImageView.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -6),
            previewImageView.heightAnchor.constraint(equalToConstant: 86),

            previewTimeLabel.topAnchor.constraint(equalTo: previewImageView.bottomAnchor, constant: 2),
            previewTimeLabel.centerXAnchor.constraint(equalTo: previewCard.centerXAnchor)
        ])
    }

    private func configureIconButton(_ btn: NSButton, symbols: [String], size: CGFloat, action: Selector) {
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.isBordered = false
        btn.imagePosition = .imageOnly
        btn.image = nativeSymbol(symbols, pointSize: size)
        btn.contentTintColor = .white
        btn.focusRingType = .none
        btn.target = self
        btn.action = action
    }

    // MARK: - Observers & Shortcuts

    private func setupMPVCallbacks() {
        mpvLayer.onTimeUpdate = { [weak self] sec in
            guard let self, self.usingMPV, !self.isScrubbing, sec.isFinite else { return }
            self.mpvTime = sec
            self.timelineSlider.doubleValue = sec
            self.timeLabel.stringValue = Self.formatTime(sec)
        }
        mpvLayer.onDurationUpdate = { [weak self] dur in
            guard let self, self.usingMPV, dur.isFinite, dur > 0 else { return }
            self.mpvDuration = dur
            self.timelineSlider.maxValue = dur
            self.durationLabel.stringValue = Self.formatTime(dur)
            self.updateNowPlaying(title: self.titleLabel.stringValue, duration: dur)
            if let url = self.currentURL {
                let saved = Self.savedProgress(for: url)
                if saved > 0.02 && saved < 0.95 {
                    self.mpvLayer.seek(to: dur * saved)
                }
            }
        }
        mpvLayer.onPauseChange = { [weak self] paused in
            guard let self, self.usingMPV else { return }
            self.mpvPaused = paused
            self.playPauseButton.image = nativeSymbol([paused ? "play.fill" : "pause.fill"], pointSize: 18)
        }
        mpvLayer.onTracksInfo = { [weak self] hasSubs, hasMultiAudio in
            guard let self, self.usingMPV else { return }
            self.mpvHasSubtitles = hasSubs
            self.mpvHasMultipleAudio = hasMultiAudio
            self.updateTracksButtonAvailability(available: hasSubs || hasMultiAudio)
        }
        mpvLayer.onFileLoaded = { [weak self] in
            guard let self, self.usingMPV else { return }
            self.mpvPaused = false
            self.mpvLayer.setPaused(false)
            self.playPauseButton.image = nativeSymbol(["pause.fill"], pointSize: 18)
        }
        mpvLayer.onEndReached = { [weak self] in
            guard let self, self.usingMPV else { return }
            if !self.isLooping {
                if let url = self.currentURL {
                    Self.saveProgress(0, for: url)
                    self.onProgressUpdated?(url, 0)
                }
                self.onPlayNext?()
            }
        }
    }

    private func setupObservers() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self, !self.isScrubbing else { return }
            let sec = CMTimeGetSeconds(time)
            guard sec.isFinite else { return }
            self.timelineSlider.doubleValue = sec
            self.timeLabel.stringValue = Self.formatTime(sec)
        }

        rateObserver = player.observe(\.rate, options: [.new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let playing = p.rate > 0
                self.playPauseButton.image = nativeSymbol([playing ? "pause.fill" : "play.fill"], pointSize: 18)
                self.updateNowPlayingPlaybackState()
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
            if self.isLooping {
                self.player.seek(to: .zero)
                self.player.play()
                self.player.rate = self.playbackRate
            } else {
                if let url = self.currentURL {
                    Self.saveProgress(0, for: url)
                    self.onProgressUpdated?(url, 0)
                }
                self.onPlayNext?()
            }
        }
    }

    private func installKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.isHidden, self.window?.isKeyWindow == true else { return event }
            if let resp = self.window?.firstResponder, resp is NSTextView || resp is NSTextField { return event }
            switch event.keyCode {
            case 49: // Space
                self.togglePlayPause()
                return nil
            case 123: // Left arrow
                self.seekBy(-5)
                return nil
            case 124: // Right arrow
                self.seekBy(5)
                return nil
            case 38: // J
                self.seekBy(-10)
                return nil
            case 37: // L
                self.seekBy(10)
                return nil
            case 46: // M
                self.muteTapped()
                return nil
            case 3: // F
                self.window?.toggleFullScreen(nil)
                return nil
            default:
                return event
            }
        }
    }

    func setFullscreenUI(_ fullscreen: Bool) {
        topOverlay.isHidden = fullscreen
        let iconName = fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        fullscreenButton.image = nativeSymbol([iconName], pointSize: 13.5)
        showControlsTemporarily()
    }

    // MARK: - Actions

    func togglePlayPause() {
        if usingMPV {
            let nextPaused = !mpvPaused
            mpvPaused = nextPaused
            mpvLayer.setPaused(nextPaused)
            playPauseButton.image = nativeSymbol([nextPaused ? "play.fill" : "pause.fill"], pointSize: 18)
        } else if isPlaying {
            player.pause()
        } else {
            player.play()
            player.rate = playbackRate
        }
        showControlsTemporarily()
    }

    private func seekBy(_ seconds: Double) {
        if usingMPV {
            mpvLayer.seekRelative(seconds)
            let target = min(max(mpvTime + seconds, 0), max(mpvDuration, 1))
            mpvTime = target
            timelineSlider.doubleValue = target
            timeLabel.stringValue = Self.formatTime(target)
            showControlsTemporarily()
            return
        }
        let current = CMTimeGetSeconds(player.currentTime())
        let maxVal = timelineSlider.maxValue
        let target = min(max(current + seconds, 0), maxVal)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        timelineSlider.doubleValue = target
        timeLabel.stringValue = Self.formatTime(target)
        showControlsTemporarily()
    }

    @objc private func backTapped() {
        stop()
        onClose?()
    }

    @objc private func prevTapped() { saveCurrentProgress(); onPlayPrevious?() }
    @objc private func nextTapped() { saveCurrentProgress(); onPlayNext?() }
    @objc private func back10Tapped() { seekBy(-10) }
    @objc private func forward10Tapped() { seekBy(10) }
    @objc private func playPauseTapped() { togglePlayPause() }

    @objc private func muteTapped() {
        player.isMuted.toggle()
        if usingMPV { mpvLayer.setMuted(player.isMuted) }
        updateMuteIcon()
    }

    private func updateMuteIcon() {
        let name = (player.isMuted || player.volume <= 0.001) ? "speaker.slash.fill" : "speaker.wave.2.fill"
        muteButton.image = nativeSymbol([name], pointSize: 14)
    }

    @objc private func volumeChanged(_ sender: NSSlider) {
        player.volume = Float(sender.doubleValue)
        player.isMuted = (sender.doubleValue <= 0.001)
        if usingMPV {
            mpvLayer.setVolume(sender.doubleValue * 100.0)
            mpvLayer.setMuted(player.isMuted)
        }
        updateMuteIcon()
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        let sec = sender.doubleValue
        timeLabel.stringValue = Self.formatTime(sec)
        let eventType = NSApp.currentEvent?.type
        switch eventType {
        case .leftMouseDown, .leftMouseDragged:
            isScrubbing = true
            showPreview(at: sec)
        case .leftMouseUp:
            isScrubbing = false
            previewCard.isHidden = true
            if usingMPV {
                mpvTime = sec
                mpvLayer.seek(to: sec)
            } else {
                player.seek(to: CMTime(seconds: sec, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
        default:
            isScrubbing = false
            previewCard.isHidden = true
            if usingMPV {
                mpvTime = sec
                mpvLayer.seek(to: sec)
            } else {
                player.seek(to: CMTime(seconds: sec, preferredTimescale: 600))
            }
        }
        showControlsTemporarily()
    }

    private func showPreview(at seconds: Double) {
        let maxVal = max(timelineSlider.maxValue, 1)
        let ratio = CGFloat(seconds / maxVal)
        let sliderFrame = timelineSlider.convert(timelineSlider.bounds, to: self)
        let clampedX = min(max(sliderFrame.minX + sliderFrame.width * ratio, 96), bounds.width - 96)
        previewCenterX.constant = clampedX
        previewTimeLabel.stringValue = Self.formatTime(seconds)
        previewCard.isHidden = false

        let wholeSec = Int(seconds)
        guard wholeSec != lastPreviewSecond, let gen = previewGenerator else { return }
        lastPreviewSecond = wholeSec
        let cmTime = CMTime(seconds: seconds, preferredTimescale: 600)
        gen.generateCGImagesAsynchronously(forTimes: [NSValue(time: cmTime)]) { [weak self] _, image, _, _, _ in
            guard let self, let image else { return }
            let nsImg = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            DispatchQueue.main.async {
                self.previewImageView.image = nsImg
            }
        }
    }

    @objc private func speedTapped() {
        let menu = NSMenu()
        for rate: Float in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0] {
            let label = rate == 1.0 ? "1.0× (Normal)" : "\(rate)×"
            let item = menu.addItem(withTitle: label, action: #selector(selectSpeed(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = rate
            item.state = abs(playbackRate - rate) < 0.01 ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: speedButton.bounds.height + 6), in: speedButton)
    }

    @objc private func selectSpeed(_ sender: NSMenuItem) {
        guard let rate = sender.representedObject as? Float else { return }
        playbackRate = rate
        speedButton.title = rate == 1.0 ? "1×" : "\(rate)×"
        if usingMPV {
            mpvLayer.setSpeed(Double(rate))
        } else if isPlaying {
            player.rate = rate
        }
    }

    @objc private func loopTapped() {
        isLooping.toggle()
        if usingMPV { mpvLayer.setLoop(isLooping) }
        loopButton.contentTintColor = isLooping ? NSColor(red: 1.0, green: 0.72, blue: 0.78, alpha: 1.0) : NSColor(white: 1, alpha: 0.6)
    }

    private func updateTracksButtonAvailability(available: Bool) {
        tracksButton.isEnabled = available
        tracksButton.alphaValue = available ? 1.0 : 0.30
        tracksButton.toolTip = available ? "Subtitles & Audio" : "No Subtitles Available"
    }

    @objc private func tracksTapped() {
        if usingMPV {
            let menu = NSMenu()
            if mpvHasSubtitles {
                let sub = menu.addItem(withTitle: "Cycle Subtitle Track", action: #selector(mpvCycleSub), keyEquivalent: "")
                sub.target = self
            }
            if mpvHasMultipleAudio {
                let audio = menu.addItem(withTitle: "Cycle Audio Track", action: #selector(mpvCycleAudio), keyEquivalent: "")
                audio.target = self
            }
            if menu.numberOfItems == 0 { return }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: tracksButton.bounds.height + 6), in: tracksButton)
            return
        }
        guard let item = player.currentItem else { return }
        let asset = item.asset
        let menu = NSMenu()
        Task { @MainActor in
            if let audioGroup = try? await asset.loadMediaSelectionGroup(for: .audible), !audioGroup.options.isEmpty {
                let header = NSMenuItem(title: "Audio", action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
                let selected = item.currentMediaSelection.selectedMediaOption(in: audioGroup)
                for opt in audioGroup.options {
                    let mi = menu.addItem(withTitle: opt.displayName, action: #selector(selectMediaOption(_:)), keyEquivalent: "")
                    mi.target = self
                    mi.representedObject = (audioGroup, opt as AVMediaSelectionOption?)
                    mi.state = (opt == selected) ? .on : .off
                }
            }
            if let subGroup = try? await asset.loadMediaSelectionGroup(for: .legible), !subGroup.options.isEmpty {
                if menu.numberOfItems > 0 { menu.addItem(.separator()) }
                let header = NSMenuItem(title: "Subtitles", action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
                let selected = item.currentMediaSelection.selectedMediaOption(in: subGroup)
                let offItem = menu.addItem(withTitle: "Off", action: #selector(selectMediaOption(_:)), keyEquivalent: "")
                offItem.target = self
                offItem.representedObject = (subGroup, nil as AVMediaSelectionOption?)
                offItem.state = (selected == nil) ? .on : .off
                for opt in subGroup.options {
                    let mi = menu.addItem(withTitle: opt.displayName, action: #selector(selectMediaOption(_:)), keyEquivalent: "")
                    mi.target = self
                    mi.representedObject = (subGroup, opt as AVMediaSelectionOption?)
                    mi.state = (opt == selected) ? .on : .off
                }
            }
            if menu.numberOfItems == 0 {
                let empty = NSMenuItem(title: "No alternate audio/subtitles", action: nil, keyEquivalent: "")
                empty.isEnabled = false
                menu.addItem(empty)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: self.tracksButton.bounds.height + 6), in: self.tracksButton)
        }
    }

    @objc private func mpvCycleAudio() { mpvLayer.cycleAudio() }
    @objc private func mpvCycleSub() { mpvLayer.cycleSub() }

    @objc private func selectMediaOption(_ sender: NSMenuItem) {
        guard let item = player.currentItem,
              let pair = sender.representedObject as? (AVMediaSelectionGroup, AVMediaSelectionOption?) else { return }
        item.select(pair.1, in: pair.0)
    }

    @objc private func pipTapped() {
        guard let pip = pipController else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
    }

    @objc private func fullscreenTapped() {
        window?.toggleFullScreen(nil)
    }

    @objc private func finderTapped() {
        guard let url = currentURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Controls Visibility

    private func showControlsTemporarily() {
        hideTimer?.invalidate()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            topOverlay.animator().alphaValue = 1.0
            bottomDock.animator().alphaValue = 1.0
        }
        hideTimer = Timer.scheduledTimer(withTimeInterval: 2.8, repeats: false) { [weak self] _ in
            guard let self, self.isPlaying, !self.isScrubbing else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                self.topOverlay.animator().alphaValue = 0.0
                self.bottomDock.animator().alphaValue = 0.0
            }
        }
    }

    // MARK: - Resume Progress & Now Playing

    private func saveCurrentProgress() {
        guard let url = currentURL else { return }
        let total = usingMPV ? mpvDuration : timelineSlider.maxValue
        let cur = usingMPV ? mpvTime : CMTimeGetSeconds(player.currentTime())
        guard total > 0, cur.isFinite else { return }
        let ratio = min(max(cur / total, 0), 1)
        Self.saveProgress(ratio, for: url)
        onProgressUpdated?(url, ratio)
    }

    static func savedProgress(for url: URL) -> Double {
        UserDefaults.standard.double(forKey: "app.mooziac.localPlayer.progress.\(url.lastPathComponent)")
    }

    static func saveProgress(_ ratio: Double, for url: URL) {
        UserDefaults.standard.set(ratio, forKey: "app.mooziac.localPlayer.progress.\(url.lastPathComponent)")
    }

    private func updateNowPlaying(title: String, duration: Double) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: CMTimeGetSeconds(player.currentTime()),
            MPNowPlayingInfoPropertyPlaybackRate: Double(player.rate)
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func updateNowPlayingPlaybackState() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = CMTimeGetSeconds(player.currentTime())
        info[MPNowPlayingInfoPropertyPlaybackRate] = Double(player.rate)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - Smart Trimmer Support

    func activeTrimContext() -> ActiveTrimContext? {
        guard let url = currentURL else { return nil }
        let dur = usingMPV ? mpvDuration : timelineSlider.maxValue
        let key = TrimCutRecord.makeMediaKey(fileURL: url, title: titleLabel.stringValue)
        return ActiveTrimContext(
            mediaKey: key,
            mediaKind: .localVideo,
            title: titleLabel.stringValue.isEmpty ? url.deletingPathExtension().lastPathComponent : titleLabel.stringValue,
            artist: "",
            duration: max(0.0, dur),
            sourceURL: url,
            videoId: nil
        )
    }

    func seekToTrimSeconds(_ seconds: Double) {
        let clamped = max(0.0, seconds)
        if usingMPV {
            mpvLayer.seek(to: clamped)
        } else {
            player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func currentTrimPlayheadTime() -> Double {
        if usingMPV { return mpvTime }
        let sec = CMTimeGetSeconds(player.currentTime())
        return sec.isFinite ? sec : 0.0
    }

    func setTrimmerPlaybackPaused(_ paused: Bool) {
        if usingMPV {
            mpvLayer.setPaused(paused)
        } else if paused {
            player.pause()
        } else {
            player.play()
            player.rate = playbackRate
        }
    }
}
