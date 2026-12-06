import AppKit
import QuartzCore

// MARK: - Interactive Waveform Range Canvas

final class TrimmerWaveformRangeView: NSView {
    var peaks: [Float] = [] { didSet { needsDisplay = true } }
    var duration: Double = 1.0 { didSet { needsDisplay = true } }
    var startTime: Double = 0.0 { didSet { needsDisplay = true } }
    var endTime: Double = 1.0 { didSet { needsDisplay = true } }
    var playheadTime: Double = 0.0 { didSet { needsDisplay = true } }
    var showFades: Bool = true { didSet { needsDisplay = true } }
    var accentColor: NSColor = NSColor(red: 0.98, green: 0.25, blue: 0.35, alpha: 1.0) {
        didSet { needsDisplay = true }
    }

    var onRangeChanged: ((Double, Double, Bool) -> Void)?
    var onScrubRequested: ((Double) -> Void)?

    private enum DragTarget {
        case none
        case startHandle
        case endHandle
        case playhead
    }

    private var dragTarget: DragTarget = .none

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 0.05, alpha: 0.52).cgColor
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.20).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    private func xForTime(_ t: Double) -> CGFloat {
        let safeDur = max(0.5, duration)
        let pad: CGFloat = 10
        let usable = max(10, bounds.width - pad * 2)
        let ratio = max(0.0, min(1.0, t / safeDur))
        return pad + CGFloat(ratio) * usable
    }

    private func timeForX(_ x: CGFloat) -> Double {
        let safeDur = max(0.5, duration)
        let pad: CGFloat = 10
        let usable = max(10, bounds.width - pad * 2)
        let ratio = max(0.0, min(1.0, Double((x - pad) / usable)))
        return ratio * safeDur
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let startX = xForTime(startTime)
        let endX = xForTime(endTime)

        if abs(pt.x - startX) <= 13 {
            dragTarget = .startHandle
        } else if abs(pt.x - endX) <= 13 {
            dragTarget = .endHandle
        } else {
            dragTarget = .playhead
            onScrubRequested?(timeForX(pt.x))
        }

        guard let window = window else { return }
        while true {
            guard let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { continue }
            let p = convert(next.locationInWindow, from: nil)
            let t = timeForX(p.x)
            let isFinal = (next.type == .leftMouseUp)

            switch dragTarget {
            case .startHandle:
                startTime = min(t, max(0.0, endTime - 0.5))
                onRangeChanged?(startTime, endTime, isFinal)
            case .endHandle:
                endTime = max(t, min(duration, startTime + 0.5))
                onRangeChanged?(startTime, endTime, isFinal)
            case .playhead:
                onScrubRequested?(t)
            case .none:
                break
            }

            if isFinal {
                dragTarget = .none
                break
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let bars = peaks.isEmpty ? [Float](repeating: 0.35, count: 76) : peaks
        let pad: CGFloat = 10
        let usableW = max(10, bounds.width - pad * 2)
        let count = bars.count
        let spacing: CGFloat = 1.5
        let barW = max(1.5, (usableW - CGFloat(count - 1) * spacing) / CGFloat(count))
        let midY = bounds.height * 0.5
        let maxBarH = bounds.height - 10

        let startX = xForTime(startTime)
        let endX = xForTime(endTime)

        let selectionRect = CGRect(x: startX, y: 2, width: max(2, endX - startX), height: bounds.height - 4)
        ctx.setFillColor(accentColor.withAlphaComponent(0.18).cgColor)
        ctx.fill(selectionRect)

        for i in 0..<count {
            let amp = CGFloat(max(0.10, min(1.0, bars[i])))
            let barH = max(3.0, maxBarH * amp)
            let x = pad + CGFloat(i) * (barW + spacing)
            let y = midY - barH * 0.5
            let insideSelection = (x + barW * 0.5) >= startX && (x + barW * 0.5) <= endX
            let barColor = insideSelection
                ? accentColor.withAlphaComponent(0.95)
                : NSColor(white: 1.0, alpha: 0.28)
            ctx.setFillColor(barColor.cgColor)
            let path = CGPath(roundedRect: CGRect(x: x, y: y, width: barW, height: barH), cornerWidth: barW * 0.5, cornerHeight: barW * 0.5, transform: nil)
            ctx.addPath(path)
            ctx.fillPath()
        }

        if showFades && (endX - startX) > 26 {
            let fadeW: CGFloat = min(14.0, (endX - startX) * 0.14)
            ctx.setFillColor(NSColor(white: 1.0, alpha: 0.20).cgColor)
            ctx.move(to: CGPoint(x: startX, y: bounds.height - 2))
            ctx.addLine(to: CGPoint(x: startX + fadeW, y: bounds.height - 2))
            ctx.addLine(to: CGPoint(x: startX, y: 2))
            ctx.closePath()
            ctx.fillPath()

            ctx.move(to: CGPoint(x: endX, y: bounds.height - 2))
            ctx.addLine(to: CGPoint(x: endX - fadeW, y: bounds.height - 2))
            ctx.addLine(to: CGPoint(x: endX, y: 2))
            ctx.closePath()
            ctx.fillPath()
        }

        let playX = xForTime(playheadTime)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.95).cgColor)
        ctx.fill(CGRect(x: playX - 0.75, y: 2, width: 1.5, height: bounds.height - 4))

        drawHandle(ctx: ctx, x: startX)
        drawHandle(ctx: ctx, x: endX)
    }

    private func drawHandle(ctx: CGContext, x: CGFloat) {
        let handleW: CGFloat = 7
        let handleH: CGFloat = bounds.height - 4
        let rect = CGRect(x: max(1, min(bounds.width - handleW - 1, x - handleW * 0.5)), y: 2, width: handleW, height: handleH)
        let path = CGPath(roundedRect: rect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.addPath(path)
        ctx.fillPath()

        let gripRect = CGRect(x: rect.midX - 0.75, y: rect.midY - 6, width: 1.5, height: 12)
        ctx.setFillColor(accentColor.cgColor)
        ctx.fill(gripRect)
    }
}

// MARK: - Expanded Artwork Trimmer Overlay (Sits Inside heroVisualContainer)

final class HeroArtworkTrimmerOverlay: NSView {
    var onClose: (() -> Void)?
    var onStatusMessage: ((String) -> Void)?

    private let topScrimLayer = CAGradientLayer()
    private let bottomScrimLayer = CAGradientLayer()

    private let rangePillBtn = NSButton()
    private let bestPartBtn = NSButton()
    private let extractBtn = NSButton()
    private let closeButton = NSButton()
    private let waveformView = TrimmerWaveformRangeView()

    private var context: ActiveTrimContext?
    private var analysis: WaveformAnalysisResult?
    private var bestPartResult: YouTubeBestPartResult?

    private var startTime: Double = 0.0
    private var endTime: Double = 30.0
    private var lastSeekDispatchTime: CFTimeInterval = 0
    private var playheadTimer: Timer?
    private var trackChangeObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        trackChangeObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("Mooziac_PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshIfTrackChanged()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        playheadTimer?.invalidate()
        if let obs = trackChangeObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    override func layout() {
        super.layout()
        topScrimLayer.frame = CGRect(x: 0, y: max(0, bounds.height - 58), width: bounds.width, height: 58)
        bottomScrimLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 72)
    }

    // MARK: - Lifecycle

    func activate(with ctx: ActiveTrimContext) {
        self.context = ctx
        self.analysis = nil
        self.bestPartResult = nil

        let totalDur = max(1.0, ctx.duration)
        startTime = 0.0
        endTime = totalDur

        let npm = NowPlayingManager.shared
        let curTime = npm.engineMode == .offline ? NativeAudioPlayer.shared.getCurrentTime() : npm.currentState.currentTime

        waveformView.duration = totalDur
        waveformView.startTime = startTime
        waveformView.endTime = endTime
        waveformView.playheadTime = curTime
        waveformView.peaks = SmartTrimAnalyzer.hybridEnergyCurve(duration: totalDur)
        updateRangePillTitle()

        loadAnalysisAndBestPart(for: ctx)
        startPlayheadSync()
    }

    func refreshIfTrackChanged() {
        guard !isHidden, context != nil else { return }
        guard let latest = SmartTrimmerCoordinator.shared.currentMusicContext() else { return }
        if latest.mediaKey != context?.mediaKey {
            activate(with: latest)
        }
    }

    func deactivate() {
        playheadTimer?.invalidate()
        playheadTimer = nil
        context = nil
        SmartTrimmerCoordinator.shared.explicitMusicContext = nil
    }

    private func loadAnalysisAndBestPart(for ctx: ActiveTrimContext) {
        if let localURL = ctx.sourceURL {
            Task { [weak self] in
                let result = await SmartTrimAnalyzer.shared.analyzeLocalAsset(url: localURL, bucketCount: 120)
                await MainActor.run {
                    guard let self, self.context?.mediaKey == ctx.mediaKey, let result else { return }
                    self.analysis = result
                    self.waveformView.duration = result.duration
                    self.waveformView.peaks = result.peaks
                    if self.endTime > result.duration || abs(self.endTime - max(1.0, ctx.duration)) < 0.25 {
                        self.endTime = result.duration
                        self.waveformView.endTime = result.duration
                        self.updateRangePillTitle()
                    }
                }
            }
        }

        Task { [weak self] in
            let bp = await SmartTrimAnalyzer.shared.fetchYouTubeBestPart(
                videoId: ctx.videoId,
                title: ctx.title,
                artist: ctx.artist,
                duration: ctx.duration
            )
            await MainActor.run {
                guard let self, self.context?.mediaKey == ctx.mediaKey else { return }
                self.bestPartResult = bp
                if ctx.sourceURL == nil && !bp.markers.isEmpty {
                    self.waveformView.peaks = SmartTrimAnalyzer.hybridEnergyCurve(
                        duration: max(1.0, ctx.duration),
                        heatmapMarkers: bp.markers
                    )
                }
            }
        }
    }

    private func startPlayheadSync() {
        playheadTimer?.invalidate()
        playheadTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            guard let self, !self.isHidden else { return }
            let npm = NowPlayingManager.shared
            let liveDur = npm.engineMode == .offline ? NativeAudioPlayer.shared.getDuration() : npm.currentState.duration
            if liveDur > 1.0 && self.waveformView.duration <= 1.5 {
                let wasAtDefaultEnd = abs(self.endTime - self.waveformView.duration) < 0.2
                self.waveformView.duration = liveDur
                if wasAtDefaultEnd {
                    self.endTime = liveDur
                    self.waveformView.endTime = liveDur
                    self.updateRangePillTitle()
                }
            }
            let t = npm.engineMode == .offline ? NativeAudioPlayer.shared.getCurrentTime() : npm.currentState.currentTime
            self.waveformView.playheadTime = t
        }
    }

    // MARK: - Actions

    private func updateRangePillTitle(_ customText: String? = nil) {
        let label = customText ?? "\(Self.formatShortTime(startTime)) – \(Self.formatShortTime(endTime))"
        stylePill(rangePillBtn, title: label, bgColor: NSColor(white: 0.08, alpha: 0.68))
    }

    @objc private func resetPillTapped() {
        guard let ctx = context else { return }
        let dur = max(1.0, analysis?.duration ?? ctx.duration)
        startTime = 0.0
        endTime = dur
        waveformView.startTime = startTime
        waveformView.endTime = endTime
        updateRangePillTitle()
    }

    @objc private func bestPartTapped() {
        guard let ctx = context else { return }
        let dur = max(1.0, analysis?.duration ?? ctx.duration)

        if let bpRange = bestPartResult?.suggestedRange {
            applyRange(bpRange)
            return
        }

        updateRangePillTitle("Finding Best Part…")
        Task { [weak self] in
            let bp = await SmartTrimAnalyzer.shared.fetchYouTubeBestPart(
                videoId: ctx.videoId,
                title: ctx.title,
                artist: ctx.artist,
                duration: dur
            )
            await MainActor.run {
                guard let self, self.context?.mediaKey == ctx.mediaKey else { return }
                self.bestPartResult = bp
                if let bpRange = bp.suggestedRange {
                    self.applyRange(bpRange)
                } else {
                    let fallback = self.analysis?.suggestedChorusRange ?? SmartTrimAnalyzer.detectPeakEnergyWindow(
                        bucketEnergies: self.waveformView.peaks,
                        duration: dur,
                        windowDuration: min(dur, 30.0)
                    )
                    self.applyRange(fallback)
                }
            }
        }
    }

    private func applyRange(_ range: ClosedRange<Double>) {
        startTime = range.lowerBound
        endTime = range.upperBound
        waveformView.startTime = startTime
        waveformView.endTime = endTime
        updateRangePillTitle()
        seekActiveAudio(to: startTime)
        waveformView.playheadTime = startTime
    }

    @objc private func extractTapped(_ sender: NSButton) {
        let menu = NSMenu(title: "Extract Format")
        for fmt in [SmartExportFormat.m4a, .mp3, .wav] {
            let item = NSMenuItem(title: fmt.rawValue, action: #selector(didSelectExportFormat(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = fmt.rawValue
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func didSelectExportFormat(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let fmt = SmartExportFormat(rawValue: raw),
              let ctx = context else { return }

        let dest = SmartMediaExporter.defaultDestinationURL(title: ctx.title, format: fmt)
        let req = SmartExportRequest(
            title: ctx.title,
            artist: ctx.artist,
            sourceURL: ctx.sourceURL,
            videoId: ctx.videoId,
            startTime: startTime,
            endTime: endTime,
            fadeInDuration: 0.35,
            fadeOutDuration: 0.50,
            normalizeLoudness: true,
            format: fmt,
            destinationURL: dest
        )

        extractBtn.isEnabled = false
        updateRangePillTitle("Extracting \(fmt.fileExtension.uppercased())…")
        Task { [weak self] in
            do {
                let outputURL = try await SmartMediaExporter.shared.export(request: req) { progress, _ in
                    DispatchQueue.main.async {
                        self?.updateRangePillTitle("Extracting \(Int(progress * 100))%…")
                    }
                }
                await MainActor.run {
                    self?.extractBtn.isEnabled = true
                    self?.updateRangePillTitle()
                    self?.onStatusMessage?("✓ Extracted \(outputURL.lastPathComponent)")
                    NSWorkspace.shared.activateFileViewerSelecting([outputURL])
                }
            } catch {
                await MainActor.run {
                    self?.extractBtn.isEnabled = true
                    self?.updateRangePillTitle()
                    self?.onStatusMessage?(error.localizedDescription)
                }
            }
        }
    }

    @objc private func closeTapped() {
        deactivate()
        onClose?()
    }

    private func seekActiveAudio(to seconds: Double, throttled: Bool = false) {
        if throttled {
            let now = CACurrentMediaTime()
            if (now - lastSeekDispatchTime) < 0.14 { return }
            lastSeekDispatchTime = now
        }
        if NowPlayingManager.shared.engineMode == .offline {
            NativeAudioPlayer.shared.seek(to: seconds)
        } else {
            NowPlayingManager.shared.seek(to: seconds)
        }
    }

    // MARK: - UI Setup

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        topScrimLayer.colors = [
            NSColor(white: 0.0, alpha: 0.58).cgColor,
            NSColor(white: 0.0, alpha: 0.0).cgColor
        ]
        topScrimLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        topScrimLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        layer?.addSublayer(topScrimLayer)

        bottomScrimLayer.colors = [
            NSColor(white: 0.0, alpha: 0.68).cgColor,
            NSColor(white: 0.0, alpha: 0.0).cgColor
        ]
        bottomScrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        bottomScrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer?.addSublayer(bottomScrimLayer)

        configurePill(rangePillBtn, title: "0:00 – 0:30", bgColor: NSColor(white: 0.08, alpha: 0.68), action: #selector(resetPillTapped))
        rangePillBtn.toolTip = "Click to reset selection to full track"

        configurePill(bestPartBtn, title: "★ Best Part", bgColor: NSColor(white: 0.10, alpha: 0.72), action: #selector(bestPartTapped))
        configurePill(extractBtn, title: "Extract ▾", bgColor: NSColor(red: 0.98, green: 0.25, blue: 0.35, alpha: 0.90), action: #selector(extractTapped(_:)))

        closeButton.isBordered = false
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 11
        closeButton.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.68).cgColor
        let closeCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Trimmer")?.withSymbolConfiguration(closeCfg)
        closeButton.contentTintColor = .white
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        waveformView.translatesAutoresizingMaskIntoConstraints = false
        waveformView.onRangeChanged = { [weak self] newStart, newEnd, isFinal in
            guard let self else { return }
            let startMoved = abs(newStart - self.startTime) > 0.01
            self.startTime = newStart
            self.endTime = newEnd
            self.updateRangePillTitle()

            if startMoved {
                self.seekActiveAudio(to: newStart, throttled: !isFinal)
                self.waveformView.playheadTime = newStart
            }

            if isFinal, let localURL = self.context?.sourceURL {
                Task { [weak self] in
                    let snappedStart = await SmartTrimAnalyzer.shared.snapTimeToZeroCrossing(url: localURL, time: newStart)
                    let snappedEnd = await SmartTrimAnalyzer.shared.snapTimeToZeroCrossing(url: localURL, time: newEnd)
                    await MainActor.run {
                        guard let self, snappedEnd > snappedStart + 0.3 else { return }
                        self.startTime = snappedStart
                        self.endTime = snappedEnd
                        self.waveformView.startTime = snappedStart
                        self.waveformView.endTime = snappedEnd
                        self.updateRangePillTitle()
                    }
                }
            }
        }
        waveformView.onScrubRequested = { [weak self] t in
            self?.seekActiveAudio(to: t, throttled: true)
            self?.waveformView.playheadTime = t
        }

        [rangePillBtn, bestPartBtn, extractBtn, closeButton, waveformView].forEach { addSubview($0) }

        NSLayoutConstraint.activate([
            rangePillBtn.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            rangePillBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            rangePillBtn.heightAnchor.constraint(equalToConstant: 22),

            closeButton.centerYAnchor.constraint(equalTo: rangePillBtn.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),

            extractBtn.centerYAnchor.constraint(equalTo: rangePillBtn.centerYAnchor),
            extractBtn.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6),
            extractBtn.heightAnchor.constraint(equalToConstant: 22),

            bestPartBtn.centerYAnchor.constraint(equalTo: rangePillBtn.centerYAnchor),
            bestPartBtn.trailingAnchor.constraint(equalTo: extractBtn.leadingAnchor, constant: -6),
            bestPartBtn.heightAnchor.constraint(equalToConstant: 22),

            waveformView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            waveformView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            waveformView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            waveformView.heightAnchor.constraint(equalToConstant: 42)
        ])
    }

    private func configurePill(_ btn: NSButton, title: String, bgColor: NSColor, action: Selector) {
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 11
        btn.layer?.borderWidth = 0.5
        btn.layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.target = self
        btn.action = action
        stylePill(btn, title: title, bgColor: bgColor)
    }

    private func stylePill(_ btn: NSButton, title: String, bgColor: NSColor) {
        btn.layer?.backgroundColor = bgColor.cgColor
        btn.attributedTitle = NSAttributedString(
            string: "  \(title)  ",
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
    }

    private static func formatShortTime(_ sec: Double) -> String {
        guard sec.isFinite && sec >= 0 else { return "0:00" }
        let mins = Int(sec) / 60
        let s = Int(sec) % 60
        return String(format: "%d:%02d", mins, s)
    }
}
