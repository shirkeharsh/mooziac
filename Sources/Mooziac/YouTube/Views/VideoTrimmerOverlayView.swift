import AppKit
import AVFoundation
import QuartzCore

// MARK: - 9:16 Vertical Crop Guide Overlay

final class VerticalCropGuideView: NSView {
    var normalizedRect: NormalizedCropRect = .centeredVertical9x16() {
        didSet { needsDisplay = true }
    }
    var onCropChanged: ((NormalizedCropRect) -> Void)?

    private var dragStartPoint: NSPoint = .zero
    private var dragStartRect: NormalizedCropRect = .centeredVertical9x16()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let cropFrame = frameInBounds()
        return cropFrame.contains(point) ? self : nil
    }

    private func frameInBounds() -> CGRect {
        let w = bounds.width * CGFloat(normalizedRect.width)
        let h = bounds.height * CGFloat(normalizedRect.height)
        let x = bounds.width * CGFloat(normalizedRect.x)
        let y = bounds.height * CGFloat(1.0 - normalizedRect.y - normalizedRect.height)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartPoint = convert(event.locationInWindow, from: nil)
        dragStartRect = normalizedRect
        guard let window = window else { return }
        while true {
            guard let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { continue }
            let p = convert(next.locationInWindow, from: nil)
            let dx = Double((p.x - dragStartPoint.x) / max(1.0, bounds.width))
            let dy = Double(-(p.y - dragStartPoint.y) / max(1.0, bounds.height))
            let newX = max(0.0, min(1.0 - dragStartRect.width, dragStartRect.x + dx))
            let newY = max(0.0, min(1.0 - dragStartRect.height, dragStartRect.y + dy))
            normalizedRect = NormalizedCropRect(x: newX, y: newY, width: dragStartRect.width, height: dragStartRect.height)
            onCropChanged?(normalizedRect)
            if next.type == .leftMouseUp { break }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let cropFrame = frameInBounds()

        // Dim outside 9:16 area
        ctx.setFillColor(NSColor(white: 0.0, alpha: 0.48).cgColor)
        ctx.addRect(bounds)
        ctx.addRect(cropFrame)
        ctx.fillPath(using: .evenOdd)

        // Glowing border
        ctx.setStrokeColor(NSColor(red: 0.0, green: 0.80, blue: 1.0, alpha: 0.95).cgColor)
        ctx.setLineWidth(2.0)
        ctx.stroke(cropFrame)

        // Label badge
        let badgeText = "9:16 Vertical Crop (Drag)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let sz = badgeText.size(withAttributes: attrs)
        let pillRect = CGRect(x: cropFrame.midX - (sz.width + 14) * 0.5, y: cropFrame.maxY - 26, width: sz.width + 14, height: 18)
        ctx.setFillColor(NSColor(white: 0.08, alpha: 0.85).cgColor)
        ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.fillPath()
        badgeText.draw(at: NSPoint(x: pillRect.minX + 7, y: pillRect.minY + 2), withAttributes: attrs)
    }
}

// MARK: - Video Timeline Ribbon (Heatmap + SponsorBlock + Waveform)

final class VideoTrimmerTimelineView: NSView {
    var energyCurve: [Float] = [] { didSet { needsDisplay = true } }
    var sponsorSegments: [(start: Double, end: Double, category: String)] = [] { didSet { needsDisplay = true } }
    var duration: Double = 1.0 { didSet { needsDisplay = true } }
    var startTime: Double = 0.0 { didSet { needsDisplay = true } }
    var endTime: Double = 1.0 { didSet { needsDisplay = true } }
    var playheadTime: Double = 0.0 { didSet { needsDisplay = true } }

    var onRangeChanged: ((Double, Double, Bool) -> Void)?
    var onScrubRequested: ((Double) -> Void)?
    var onHoverPreviewRequested: ((Double?) -> Void)?

    private enum DragMode { case none, start, end, scrub }
    private var dragMode: DragMode = .none

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.07).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func xForTime(_ t: Double) -> CGFloat {
        let pad: CGFloat = 10
        let usable = max(10, bounds.width - pad * 2)
        let ratio = max(0.0, min(1.0, t / max(0.5, duration)))
        return pad + CGFloat(ratio) * usable
    }

    private func timeForX(_ x: CGFloat) -> Double {
        let pad: CGFloat = 10
        let usable = max(10, bounds.width - pad * 2)
        let ratio = max(0.0, min(1.0, Double((x - pad) / usable)))
        return ratio * max(0.5, duration)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let sX = xForTime(startTime)
        let eX = xForTime(endTime)

        if abs(pt.x - sX) <= 12 {
            dragMode = .start
        } else if abs(pt.x - eX) <= 12 {
            dragMode = .end
        } else {
            dragMode = .scrub
            let t = timeForX(pt.x)
            onScrubRequested?(t)
            onHoverPreviewRequested?(t)
        }

        guard let window = window else { return }
        while true {
            guard let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { continue }
            let p = convert(next.locationInWindow, from: nil)
            let t = timeForX(p.x)
            let isFinal = (next.type == .leftMouseUp)

            switch dragMode {
            case .start:
                startTime = min(t, max(0.0, endTime - 0.5))
                onRangeChanged?(startTime, endTime, isFinal)
                onHoverPreviewRequested?(isFinal ? nil : startTime)
            case .end:
                endTime = max(t, min(duration, startTime + 0.5))
                onRangeChanged?(startTime, endTime, isFinal)
                onHoverPreviewRequested?(isFinal ? nil : endTime)
            case .scrub:
                onScrubRequested?(t)
                onHoverPreviewRequested?(isFinal ? nil : t)
            case .none:
                break
            }
            if isFinal {
                dragMode = .none
                onHoverPreviewRequested?(nil)
                break
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let pad: CGFloat = 10
        let usableW = max(10, bounds.width - pad * 2)
        let startX = xForTime(startTime)
        let endX = xForTime(endTime)

        // SponsorBlock bands
        for seg in sponsorSegments {
            let x1 = xForTime(seg.start)
            let x2 = xForTime(seg.end)
            if x2 > x1 {
                ctx.setFillColor(NSColor(red: 1.0, green: 0.72, blue: 0.18, alpha: 0.28).cgColor)
                ctx.fill(CGRect(x: x1, y: 2, width: x2 - x1, height: bounds.height - 4))
            }
        }

        // Active trim range highlight
        ctx.setFillColor(NSColor(red: 0.0, green: 0.78, blue: 1.0, alpha: 0.16).cgColor)
        ctx.fill(CGRect(x: startX, y: 2, width: max(2, endX - startX), height: bounds.height - 4))

        // Heatmap / waveform curve bars
        let bars = energyCurve.isEmpty ? [Float](repeating: 0.3, count: 90) : energyCurve
        let spacing: CGFloat = 1.5
        let barW = max(1.5, (usableW - CGFloat(bars.count - 1) * spacing) / CGFloat(bars.count))
        let maxH = bounds.height - 14

        for (i, ampVal) in bars.enumerated() {
            let amp = CGFloat(max(0.08, min(1.0, ampVal)))
            let barH = max(3.0, maxH * amp)
            let x = pad + CGFloat(i) * (barW + spacing)
            let y = (bounds.height - barH) * 0.5
            let inRange = (x + barW * 0.5) >= startX && (x + barW * 0.5) <= endX
            let color = inRange
                ? NSColor(red: 0.0, green: 0.80, blue: 1.0, alpha: 0.92)
                : NSColor(white: 1.0, alpha: 0.24)
            ctx.setFillColor(color.cgColor)
            let p = CGPath(roundedRect: CGRect(x: x, y: y, width: barW, height: barH), cornerWidth: barW * 0.5, cornerHeight: barW * 0.5, transform: nil)
            ctx.addPath(p)
            ctx.fillPath()
        }

        // Playhead
        let playX = xForTime(playheadTime)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: playX - 0.75, y: 2, width: 1.5, height: bounds.height - 4))

        // Handles
        for x in [startX, endX] {
            let handleRect = CGRect(x: max(1, min(bounds.width - 8, x - 3.5)), y: 2, width: 7, height: bounds.height - 4)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.addPath(CGPath(roundedRect: handleRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
            ctx.fillPath()
        }
    }
}

// MARK: - Floating Liquid-Glass Video Trimmer Dock

final class VideoTrimmerOverlayView: NSVisualEffectView {
    var onClose: (() -> Void)?
    var onSeek: ((Double) -> Void)?

    private let cropOverlay = VerticalCropGuideView()
    private let titleLabel = NSTextField(labelWithString: "SMART VIDEO TRIMMER")
    private let timeRangeLabel = NSTextField(labelWithString: "0:00.0 → 0:30.0 (30.0s)")
    private let closeBtn = NSButton()
    private let timelineView = VideoTrimmerTimelineView()

    private let previewThumbView = NSImageView()
    private var previewGenerator: AVAssetImageGenerator?
    private var lastPreviewSec: Int = -1

    private let bestMomentBtn = NSButton()
    private let skipSponsorsBtn = NSButton()
    private let verticalCropBtn = NSButton()
    private let loopBtn = NSButton()
    private let exportBtn = NSButton()
    private let statusLabel = NSTextField(labelWithString: "")

    private var context: ActiveTrimContext?
    private var heatmapMarkers: [(time: Double, intensity: Double)] = []
    private var sponsorSegments: [(start: Double, end: Double, category: String)] = []
    private var bestPartTime: Double?

    private var startTime: Double = 0.0
    private var endTime: Double = 30.0
    private var isLoopEnabled: Bool = false
    private var lastLoopJumpTime: CFTimeInterval = 0
    private var isVerticalCropOn: Bool = false
    private var cropRect: NormalizedCropRect = .centeredVertical9x16()
    private var playheadTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        playheadTimer?.invalidate()
    }

    func attachCropOverlay(to hostView: NSView) {
        if cropOverlay.superview !== hostView {
            cropOverlay.removeFromSuperview()
            cropOverlay.translatesAutoresizingMaskIntoConstraints = false
            cropOverlay.isHidden = true
            hostView.addSubview(cropOverlay, positioned: .below, relativeTo: self)
            NSLayoutConstraint.activate([
                cropOverlay.topAnchor.constraint(equalTo: hostView.topAnchor),
                cropOverlay.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
                cropOverlay.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
                cropOverlay.bottomAnchor.constraint(equalTo: hostView.bottomAnchor)
            ])
        }
    }

    func activate(
        with ctx: ActiveTrimContext,
        heatmapMarkers: [(time: Double, intensity: Double)],
        sponsorSegments: [(start: Double, end: Double, category: String)],
        bestPartTime: Double?
    ) {
        self.context = ctx
        self.heatmapMarkers = heatmapMarkers
        self.sponsorSegments = sponsorSegments
        self.bestPartTime = bestPartTime
        self.isLoopEnabled = false
        self.lastLoopJumpTime = 0
        self.statusLabel.stringValue = ""
        self.previewThumbView.isHidden = true

        let totalDur = max(1.0, ctx.duration)
        startTime = 0.0
        endTime = totalDur
        isVerticalCropOn = false
        cropRect = .centeredVertical9x16()

        titleLabel.stringValue = "SMART TRIMMER · \(ctx.title)"
        timelineView.duration = totalDur
        timelineView.startTime = startTime
        timelineView.endTime = endTime
        timelineView.sponsorSegments = sponsorSegments
        timelineView.energyCurve = SmartTrimAnalyzer.hybridEnergyCurve(duration: totalDur, heatmapMarkers: heatmapMarkers)

        cropOverlay.normalizedRect = cropRect
        cropOverlay.isHidden = true
        cropOverlay.onCropChanged = { [weak self] newRect in
            self?.cropRect = newRect
        }

        updateReadout()
        updateToggleStates()

        if let url = ctx.sourceURL {
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 200, height: 112)
            previewGenerator = gen
            Task { [weak self] in
                if let res = await SmartTrimAnalyzer.shared.analyzeLocalAsset(url: url, bucketCount: 140) {
                    await MainActor.run {
                        guard let self, self.context?.mediaKey == ctx.mediaKey else { return }
                        self.timelineView.energyCurve = res.peaks
                    }
                }
            }
        } else {
            previewGenerator = nil
        }

        playheadTimer?.invalidate()
        playheadTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            guard let self, let ctx = self.context else { return }
            let cur: Double
            if ctx.mediaKind == .onlineYouTube {
                cur = VideoPlayerCoordinator.shared.currentState.currentTime
            } else if ctx.mediaKind == .localVideo {
                cur = MainVideoWindowController.shared.localVideoCurrentTime()
            } else {
                cur = 0.0
            }
            self.timelineView.playheadTime = cur
            if self.isLoopEnabled && cur >= (self.endTime - 0.15) {
                let now = CACurrentMediaTime()
                if (now - self.lastLoopJumpTime) > 0.8 {
                    self.lastLoopJumpTime = now
                    self.onSeek?(self.startTime)
                }
            }
        }
    }

    func updatePlayhead(_ seconds: Double) {
        timelineView.playheadTime = seconds
    }

    func deactivate() {
        isLoopEnabled = false
        playheadTimer?.invalidate()
        playheadTimer = nil
        cropOverlay.isHidden = true
        previewThumbView.isHidden = true
    }

    private func updateReadout() {
        let dur = max(0.0, endTime - startTime)
        timeRangeLabel.stringValue = "\(Self.fmt(startTime)) → \(Self.fmt(endTime)) (\(String(format: "%.1fs", dur)))"
    }

    private func updateToggleStates() {
        styleChip(verticalCropBtn, title: isVerticalCropOn ? "9:16 Crop: On" : "9:16 Vertical", active: isVerticalCropOn)
        styleChip(loopBtn, title: isLoopEnabled ? "Loop: On" : "Loop", active: isLoopEnabled)
        skipSponsorsBtn.isEnabled = !sponsorSegments.isEmpty
        skipSponsorsBtn.alphaValue = sponsorSegments.isEmpty ? 0.45 : 1.0
    }

    // MARK: - Actions

    @objc private func closeTapped() {
        deactivate()
        onClose?()
    }

    @objc private func bestMomentTapped() {
        guard let ctx = context else { return }
        let dur = max(1.0, ctx.duration)
        let windowLen = min(dur, 30.0)
        if let peak = bestPartTime, peak > 0.5 {
            let s = max(0.0, min(dur - windowLen, peak - 6.0))
            applyRange(s...min(dur, s + windowLen), status: "★ Most Replayed 30s selected")
        } else {
            let r = SmartTrimAnalyzer.detectPeakEnergyWindow(bucketEnergies: timelineView.energyCurve, duration: dur, windowDuration: windowLen)
            applyRange(r, status: "★ Best Part (30s) selected")
        }
    }

    @objc private func skipSponsorsTapped() {
        guard let ctx = context, !sponsorSegments.isEmpty else { return }
        let dur = max(1.0, ctx.duration)
        var s = 0.0
        var e = dur
        let sorted = sponsorSegments.sorted { $0.start < $1.start }
        if let first = sorted.first, first.start < 15.0 {
            s = min(dur - 1.0, first.end)
        }
        if let last = sorted.last, last.end > dur - 20.0 && last.start > s + 2.0 {
            e = last.start
        }
        applyRange(s...max(s + 1.0, e), status: "Excluded SponsorBlock intro/outro")
    }

    @objc private func verticalCropTapped() {
        isVerticalCropOn.toggle()
        cropOverlay.isHidden = !isVerticalCropOn
        updateToggleStates()
    }

    @objc private func loopTapped() {
        isLoopEnabled.toggle()
        updateToggleStates()
        if isLoopEnabled {
            onSeek?(startTime)
        }
    }

    @objc private func exportTapped(_ sender: NSButton) {
        let menu = NSMenu(title: "Export Video Clip")
        let items: [(String, SmartExportFormat)] = [
            ("MP4 Video Clip" + (isVerticalCropOn ? " (9:16)" : ""), .mp4),
            ("Audio Snippet (.m4a)", .m4a),
            ("MP3 Audio", .mp3)
        ]
        for (title, fmt) in items {
            let item = NSMenuItem(title: title, action: #selector(didPickExportFormat(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = fmt.rawValue
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func didPickExportFormat(_ sender: NSMenuItem) {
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
            fadeInDuration: 0.25,
            fadeOutDuration: 0.35,
            normalizeLoudness: true,
            format: fmt,
            cropRect: (!fmt.isAudioOnly && isVerticalCropOn) ? cropRect : nil,
            destinationURL: dest
        )

        exportBtn.isEnabled = false
        statusLabel.stringValue = "Exporting clip…"
        Task { [weak self] in
            do {
                let url = try await SmartMediaExporter.shared.export(request: req) { pct, msg in
                    DispatchQueue.main.async {
                        self?.statusLabel.stringValue = "\(msg) \(Int(pct * 100))%"
                    }
                }
                await MainActor.run {
                    self?.exportBtn.isEnabled = true
                    self?.statusLabel.stringValue = "✓ Saved \(url.lastPathComponent)"
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } catch {
                await MainActor.run {
                    self?.exportBtn.isEnabled = true
                    self?.statusLabel.stringValue = error.localizedDescription
                }
            }
        }
    }

    private func applyRange(_ range: ClosedRange<Double>, status: String) {
        startTime = range.lowerBound
        endTime = range.upperBound
        timelineView.startTime = startTime
        timelineView.endTime = endTime
        updateReadout()
        onSeek?(startTime)
        statusLabel.stringValue = status
    }

    private func requestPreviewThumb(at seconds: Double?) {
        guard let seconds, let gen = previewGenerator else {
            previewThumbView.isHidden = true
            return
        }
        let secInt = Int(seconds)
        guard secInt != lastPreviewSec else { return }
        lastPreviewSec = secInt
        let cm = CMTime(seconds: seconds, preferredTimescale: 600)
        gen.generateCGImageAsynchronously(for: cm) { [weak self] img, _, _ in
            guard let self, let img else { return }
            DispatchQueue.main.async {
                self.previewThumbView.image = NSImage(cgImage: img, size: NSSize(width: 140, height: 78))
                self.previewThumbView.isHidden = false
            }
        }
    }

    // MARK: - UI Setup

    private func setupUI() {
        wantsLayer = true
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        layer?.borderWidth = 1.0
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor

        titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        timeRangeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        timeRangeLabel.textColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0)
        timeRangeLabel.translatesAutoresizingMaskIntoConstraints = false

        closeBtn.isBordered = false
        closeBtn.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")
        closeBtn.contentTintColor = NSColor(white: 0.78, alpha: 1.0)
        closeBtn.target = self
        closeBtn.action = #selector(closeTapped)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false

        previewThumbView.translatesAutoresizingMaskIntoConstraints = false
        previewThumbView.wantsLayer = true
        previewThumbView.layer?.cornerRadius = 8
        previewThumbView.layer?.masksToBounds = true
        previewThumbView.isHidden = true

        timelineView.translatesAutoresizingMaskIntoConstraints = false
        timelineView.onRangeChanged = { [weak self] s, e, isFinal in
            guard let self else { return }
            let startMoved = abs(s - self.startTime) > 0.01
            self.startTime = s
            self.endTime = e
            self.updateReadout()
            if startMoved && isFinal {
                self.onSeek?(s)
            }
        }
        timelineView.onScrubRequested = { [weak self] t in
            self?.onSeek?(t)
        }
        timelineView.onHoverPreviewRequested = { [weak self] t in
            self?.requestPreviewThumb(at: t)
        }

        setupChip(bestMomentBtn, title: "★ Best Part", action: #selector(bestMomentTapped))
        setupChip(skipSponsorsBtn, title: "Skip Sponsors", action: #selector(skipSponsorsTapped))
        setupChip(verticalCropBtn, title: "9:16 Vertical", action: #selector(verticalCropTapped))
        setupChip(loopBtn, title: "Loop", action: #selector(loopTapped))
        setupChip(exportBtn, title: "Extract Clip ▾", action: #selector(exportTapped(_:)))
        styleChip(exportBtn, title: "Extract Clip ▾", active: true)

        let controlsStack = NSStackView(views: [bestMomentBtn, skipSponsorsBtn, verticalCropBtn, loopBtn, exportBtn])
        controlsStack.orientation = .horizontal
        controlsStack.spacing = 6
        controlsStack.alignment = .centerY
        controlsStack.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        statusLabel.textColor = NSColor(white: 0.76, alpha: 1.0)
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        [titleLabel, timeRangeLabel, closeBtn, previewThumbView, timelineView, controlsStack, statusLabel].forEach {
            addSubview($0)
        }

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: timeRangeLabel.leadingAnchor, constant: -10),

            closeBtn.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            closeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            closeBtn.widthAnchor.constraint(equalToConstant: 20),
            closeBtn.heightAnchor.constraint(equalToConstant: 20),

            timeRangeLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            timeRangeLabel.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -10),

            timelineView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            timelineView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            timelineView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            timelineView.heightAnchor.constraint(equalToConstant: 46),

            previewThumbView.bottomAnchor.constraint(equalTo: timelineView.topAnchor, constant: -6),
            previewThumbView.centerXAnchor.constraint(equalTo: centerXAnchor),
            previewThumbView.widthAnchor.constraint(equalToConstant: 120),
            previewThumbView.heightAnchor.constraint(equalToConstant: 68),

            controlsStack.topAnchor.constraint(equalTo: timelineView.bottomAnchor, constant: 8),
            controlsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            controlsStack.heightAnchor.constraint(equalToConstant: 26),

            statusLabel.centerYAnchor.constraint(equalTo: controlsStack.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: controlsStack.trailingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            controlsStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])
    }

    private func setupChip(_ btn: NSButton, title: String, action: Selector) {
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 7
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
        btn.widthAnchor.constraint(greaterThanOrEqualToConstant: 78).isActive = true
        styleChip(btn, title: title, active: false)
    }

    private func styleChip(_ btn: NSButton, title: String, active: Bool) {
        btn.layer?.backgroundColor = active
            ? NSColor(red: 0.0, green: 0.72, blue: 0.96, alpha: 0.85).cgColor
            : NSColor(white: 1.0, alpha: 0.12).cgColor
        btn.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
    }

    private static func fmt(_ sec: Double) -> String {
        guard sec.isFinite && sec >= 0 else { return "0:00.0" }
        let m = Int(sec) / 60
        let rem = sec - Double(m * 60)
        return String(format: "%d:%04.1f", m, rem)
    }
}
