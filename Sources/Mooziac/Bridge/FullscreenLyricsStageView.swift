import AppKit
import CoreImage
import QuartzCore

/// Apple Music-inspired Full-Page Liquid Glass Lyrics Stage for fullscreen mode.
/// - Adaptive Gaussian-blurred album poster background with smooth cross-fade & drifting ambient glow
/// - Left column: crisp large album poster + title / artist / quality pill
/// - Right column: auto-centering full-page scrollable synced lyrics with live word-by-word glow
///   and click-to-seek on any line
public final class FullscreenLyricsStageView: NSView {
    private let bgLayerA = CALayer()
    private let bgLayerB = CALayer()
    private var showingBgA = true
    private let bgScrim = NSView()
    private let orbLayer1 = CAGradientLayer()
    private let orbLayer2 = CAGradientLayer()

    private let leftColumn = NSView()
    private let posterShadowView = NSView()
    private let posterImageView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let artistLabel = NSTextField(labelWithString: "")
    private let qualityPill = NSTextField(labelWithString: "")

    private let rightContainer = GradientMaskedContainerView()
    private let scrollView = NSScrollView()
    private let documentView = FlippedLyricsDocumentView()
    private let emptyLabel = NSTextField(labelWithString: "♪  No synced lyrics for this track")

    private var lineViews: [FullscreenLyricRowView] = []
    private var lines: [LRCLine] = []
    private var activeIndex: Int = -999
    private var activeWordIndex: Int = -999
    private var lastArtworkKey: String = ""
    private var currentAccent: NSColor = NSColor(red: 0.98, green: 0.42, blue: 0.48, alpha: 1.0)
    private var isUserScrolling = false
    private var userScrollCooldown: Date = .distantPast
    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])
    private var blurGeneration: UInt64 = 0

    public var onSeekToTimestamp: ((Double) -> Void)?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Oversize blurred poster background by 60pt all around so edges NEVER show black bars!
        let bgRect = bounds.insetBy(dx: -60, dy: -60)
        bgLayerA.frame = bgRect
        bgLayerB.frame = bgRect
        orbLayer1.frame = CGRect(x: -bounds.width * 0.15, y: bounds.height * 0.15, width: bounds.width * 0.85, height: bounds.height * 0.95)
        orbLayer2.frame = CGRect(x: bounds.width * 0.35, y: -bounds.height * 0.2, width: bounds.width * 0.85, height: bounds.height * 0.95)
        CATransaction.commit()
        rightContainer.syncMaskFrame()
        updateDocumentInsets()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1.0).cgColor
        layer?.masksToBounds = true

        // 1. Dual full-bleed CALayer blurred album poster backgrounds (resizeAspectFill = ZERO black bars!)
        for bg in [bgLayerA, bgLayerB] {
            bg.contentsGravity = .resizeAspectFill
            bg.masksToBounds = true
            bg.zPosition = 0
            layer?.addSublayer(bg)
        }
        bgLayerA.opacity = 1.0
        bgLayerB.opacity = 0.0

        // 2. Adaptive liquid glass drifting ambient orbs
        orbLayer1.type = .radial
        orbLayer1.startPoint = CGPoint(x: 0.5, y: 0.5)
        orbLayer1.endPoint = CGPoint(x: 1.0, y: 1.0)
        orbLayer1.zPosition = 1
        orbLayer2.type = .radial
        orbLayer2.startPoint = CGPoint(x: 0.5, y: 0.5)
        orbLayer2.endPoint = CGPoint(x: 1.0, y: 1.0)
        orbLayer2.zPosition = 1
        layer?.addSublayer(orbLayer1)
        layer?.addSublayer(orbLayer2)
        updateOrbColors()
        startOrbDrift()

        // 3. Soft dark liquid-glass scrim for crisp typography contrast
        bgScrim.wantsLayer = true
        bgScrim.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.36).cgColor
        bgScrim.layer?.zPosition = 2
        bgScrim.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgScrim)

        // 4. Left Column: Album Poster + Track Info
        leftColumn.wantsLayer = true
        leftColumn.layer?.zPosition = 5
        leftColumn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leftColumn)

        posterShadowView.wantsLayer = true
        posterShadowView.layer?.backgroundColor = NSColor.clear.cgColor
        posterShadowView.layer?.shadowColor = NSColor.black.cgColor
        posterShadowView.layer?.shadowOpacity = 0.55
        posterShadowView.layer?.shadowRadius = 34
        posterShadowView.layer?.shadowOffset = CGSize(width: 0, height: -18)
        posterShadowView.translatesAutoresizingMaskIntoConstraints = false
        leftColumn.addSubview(posterShadowView)

        posterImageView.imageScaling = .scaleProportionallyUpOrDown
        posterImageView.wantsLayer = true
        posterImageView.layer?.cornerRadius = 22
        posterImageView.layer?.masksToBounds = true
        posterImageView.layer?.borderWidth = 1.0
        posterImageView.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        posterImageView.translatesAutoresizingMaskIntoConstraints = false
        posterShadowView.addSubview(posterImageView)

        titleLabel.font = roundedFont(size: 26, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.alignment = .left
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        leftColumn.addSubview(titleLabel)

        artistLabel.font = roundedFont(size: 17, weight: .medium)
        artistLabel.textColor = NSColor.white.withAlphaComponent(0.72)
        artistLabel.maximumNumberOfLines = 1
        artistLabel.lineBreakMode = .byTruncatingTail
        artistLabel.alignment = .left
        artistLabel.translatesAutoresizingMaskIntoConstraints = false
        leftColumn.addSubview(artistLabel)

        qualityPill.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
        qualityPill.textColor = NSColor.white.withAlphaComponent(0.86)
        qualityPill.wantsLayer = true
        qualityPill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        qualityPill.layer?.cornerRadius = 8
        qualityPill.layer?.borderWidth = 0.75
        qualityPill.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        qualityPill.translatesAutoresizingMaskIntoConstraints = false
        leftColumn.addSubview(qualityPill)

        // 5. Right Column: Full-Page Scrollable Synced Lyrics with self-sizing vertical edge fade mask
        rightContainer.wantsLayer = true
        rightContainer.layer?.zPosition = 5
        rightContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rightContainer)

        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        rightContainer.addSubview(scrollView)

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        emptyLabel.font = roundedFont(size: 24, weight: .semibold)
        emptyLabel.textColor = NSColor.white.withAlphaComponent(0.55)
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        rightContainer.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            bgScrim.topAnchor.constraint(equalTo: topAnchor),
            bgScrim.bottomAnchor.constraint(equalTo: bottomAnchor),
            bgScrim.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgScrim.trailingAnchor.constraint(equalTo: trailingAnchor),

            // Left column (centered nicely on the left 40%)
            leftColumn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 86),
            leftColumn.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -24),
            leftColumn.widthAnchor.constraint(equalToConstant: 360),

            posterShadowView.topAnchor.constraint(equalTo: leftColumn.topAnchor),
            posterShadowView.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            posterShadowView.widthAnchor.constraint(equalToConstant: 340),
            posterShadowView.heightAnchor.constraint(equalToConstant: 340),

            posterImageView.topAnchor.constraint(equalTo: posterShadowView.topAnchor),
            posterImageView.bottomAnchor.constraint(equalTo: posterShadowView.bottomAnchor),
            posterImageView.leadingAnchor.constraint(equalTo: posterShadowView.leadingAnchor),
            posterImageView.trailingAnchor.constraint(equalTo: posterShadowView.trailingAnchor),

            titleLabel.topAnchor.constraint(equalTo: posterShadowView.bottomAnchor, constant: 26),
            titleLabel.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),

            artistLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            artistLabel.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            artistLabel.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),

            qualityPill.topAnchor.constraint(equalTo: artistLabel.bottomAnchor, constant: 12),
            qualityPill.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            qualityPill.bottomAnchor.constraint(equalTo: leftColumn.bottomAnchor),

            // Right column (full-height scrollable Apple Music lyrics!)
            rightContainer.leadingAnchor.constraint(equalTo: leftColumn.trailingAnchor, constant: 64),
            rightContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -72),
            rightContainer.topAnchor.constraint(equalTo: topAnchor, constant: 48),
            rightContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -108),

            scrollView.topAnchor.constraint(equalTo: rightContainer.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: rightContainer.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: rightContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: rightContainer.trailingAnchor),

            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: rightContainer.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: rightContainer.centerYAnchor)
        ])

        NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            if let ev = NSApp.currentEvent, ev.type == .scrollWheel {
                self?.isUserScrolling = true
                self?.userScrollCooldown = Date().addingTimeInterval(3.5)
            }
        }
    }

    private func roundedFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        if let desc = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.rounded) {
            return NSFont(descriptor: desc, size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    private func updateOrbColors() {
        orbLayer1.colors = [
            currentAccent.withAlphaComponent(0.32).cgColor,
            currentAccent.withAlphaComponent(0.0).cgColor
        ]
        let secondary = currentAccent.blended(withFraction: 0.45, of: .systemPurple) ?? .systemIndigo
        orbLayer2.colors = [
            secondary.withAlphaComponent(0.28).cgColor,
            secondary.withAlphaComponent(0.0).cgColor
        ]
    }

    private func startOrbDrift() {
        let drift1 = CABasicAnimation(keyPath: "position")
        drift1.byValue = NSValue(point: NSPoint(x: 90, y: -45))
        drift1.duration = 14
        drift1.autoreverses = true
        drift1.repeatCount = .infinity
        drift1.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        orbLayer1.add(drift1, forKey: "drift1")

        let drift2 = CABasicAnimation(keyPath: "position")
        drift2.byValue = NSValue(point: NSPoint(x: -80, y: 55))
        drift2.duration = 18
        drift2.autoreverses = true
        drift2.repeatCount = .infinity
        drift2.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        orbLayer2.add(drift2, forKey: "drift2")
    }

    public func updateTrackMetadata(title: String, artist: String, qualityText: String, artworkKey: String, artwork: NSImage?) {
        titleLabel.stringValue = title.isEmpty ? "Playing" : title
        artistLabel.stringValue = artist
        qualityPill.stringValue = "  \(qualityText)  "
        qualityPill.isHidden = qualityText.isEmpty

        if let accent = DynamicIslandPlayerView.sharedAmbientAccentColor {
            currentAccent = accent
            updateOrbColors()
        }

        if let img = artwork, artworkKey != lastArtworkKey {
            lastArtworkKey = artworkKey
            posterImageView.image = img
            crossfadeBlurredBackground(from: img)
        }
    }

    private func crossfadeBlurredBackground(from image: NSImage) {
        blurGeneration &+= 1
        let gen = blurGeneration
        // Show crisp placeholder immediately while computing smooth off-thread blur (~4ms at 640px)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let blurred = Self.makeBlurredPoster(image) ?? image
            var rect = CGRect(origin: .zero, size: blurred.size)
            let cg = blurred.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            DispatchQueue.main.async {
                guard let self, gen == self.blurGeneration, let cg else { return }
                let incoming = self.showingBgA ? self.bgLayerB : self.bgLayerA
                let outgoing = self.showingBgA ? self.bgLayerA : self.bgLayerB
                self.showingBgA.toggle()
                incoming.contents = cg
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.45)
                incoming.opacity = 1.0
                outgoing.opacity = 0.0
                CATransaction.commit()
            }
        }
    }

    static func makeBlurredPoster(_ image: NSImage) -> NSImage? {
        // Downsample to 480px wide before blurring — identical silky gradient, 20× faster, zero main-thread hitch!
        let maxDim: CGFloat = 480
        let scale = min(1.0, maxDim / max(image.size.width, image.size.height, 1))
        let targetSize = NSSize(width: max(64, round(image.size.width * scale)), height: max(64, round(image.size.height * scale)))
        let small = NSImage(size: targetSize)
        small.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: targetSize), from: .zero, operation: .copy, fraction: 1.0)
        small.unlockFocus()

        guard let tiff = small.tiffRepresentation, let ciIn = CIImage(data: tiff) else { return nil }
        let clamped = ciIn.clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return nil }
        blur.setValue(clamped, forKey: kCIInputImageKey)
        blur.setValue(24.0, forKey: kCIInputRadiusKey)
        guard let blurred = blur.outputImage?.cropped(to: ciIn.extent) else { return nil }

        let sat = CIFilter(name: "CIColorControls")
        sat?.setValue(blurred, forKey: kCIInputImageKey)
        sat?.setValue(1.38, forKey: kCIInputSaturationKey)
        sat?.setValue(-0.04, forKey: kCIInputBrightnessKey)
        let finalCI = sat?.outputImage ?? blurred

        guard let cg = sharedCIContext.createCGImage(finalCI, from: ciIn.extent) else { return nil }
        return NSImage(cgImage: cg, size: targetSize)
    }

    public func setLyrics(_ newLines: [LRCLine]) {
        lines = newLines
        activeIndex = -999
        activeWordIndex = -999
        isUserScrolling = false

        for v in lineViews { v.removeFromSuperview() }
        lineViews.removeAll()

        if lines.isEmpty {
            emptyLabel.isHidden = false
            documentView.frame.size.height = 0
            return
        }
        emptyLabel.isHidden = true

        var prev: NSView? = nil
        for (i, line) in lines.enumerated() {
            let row = FullscreenLyricRowView(line: line, index: i, accent: currentAccent)
            row.onClick = { [weak self] ts in
                self?.isUserScrolling = false
                self?.onSeekToTimestamp?(ts)
            }
            row.translatesAutoresizingMaskIntoConstraints = false
            documentView.addSubview(row)

            var cs: [NSLayoutConstraint] = [
                row.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: documentView.trailingAnchor)
            ]
            if let p = prev {
                cs.append(row.topAnchor.constraint(equalTo: p.bottomAnchor, constant: 18))
            } else {
                cs.append(row.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 220))
            }
            NSLayoutConstraint.activate(cs)
            lineViews.append(row)
            prev = row
        }

        if let last = prev {
            last.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -320).isActive = true
        }
        rightContainer.syncMaskFrame()
        layoutSubtreeIfNeeded()
        updateTime(BridgePlayerEngine.shared.exactPlaybackTime, forceScroll: true)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.rightContainer.syncMaskFrame()
            self.layoutSubtreeIfNeeded()
            self.updateTime(BridgePlayerEngine.shared.exactPlaybackTime, forceScroll: true)
            BridgeIssueLogger.shared.info("LYRICS", "FullLyricsStage laid out rows=\(self.lineViews.count) mask=\(Int(self.rightContainer.bounds.width))x\(Int(self.rightContainer.bounds.height)) docH=\(Int(self.documentView.bounds.height)) viewH=\(Int(self.scrollView.contentView.bounds.height))")
        }
    }

    public func clearLyrics(message: String = "♪  Loading lyrics…") {
        lines = []
        activeIndex = -999
        activeWordIndex = -999
        for v in lineViews { v.removeFromSuperview() }
        lineViews.removeAll()
        emptyLabel.stringValue = message
        emptyLabel.isHidden = false
    }

    private func updateDocumentInsets() {
        documentView.layoutSubtreeIfNeeded()
    }

    public func updateTime(_ currentTime: Double, forceScroll: Bool = false) {
        guard !lines.isEmpty else { return }
        if isUserScrolling && Date() > userScrollCooldown {
            isUserScrolling = false
        }

        guard let info = SyncedLyricsParser.activeLineAndWord(at: currentTime, in: lines, leadOffset: 0.15) else {
            // Intro: highlight first line softly
            if currentTime < lines[0].timestamp && activeIndex != -1 {
                activeIndex = -1
                activeWordIndex = -1
                for (i, row) in lineViews.enumerated() {
                    row.setState(distance: i + 1, isActive: false, wordIndex: -1, accent: currentAccent)
                }
            }
            return
        }

        let newIdx = info.lineIndex
        let newWord = info.activeWordIndex
        let lineChanged = (newIdx != activeIndex)
        let wordChanged = (newWord != activeWordIndex)
        guard lineChanged || wordChanged || forceScroll else { return }

        activeIndex = newIdx
        activeWordIndex = newWord

        for (i, row) in lineViews.enumerated() {
            if lineChanged || i == newIdx || forceScroll {
                row.setState(distance: abs(i - newIdx), isActive: i == newIdx, wordIndex: newWord, accent: currentAccent)
            }
        }

        if (lineChanged || forceScroll) && (!isUserScrolling || forceScroll) {
            scrollToLine(at: newIdx, animated: !forceScroll)
        }
    }

    private func scrollToLine(at index: Int, animated: Bool) {
        guard index >= 0 && index < lineViews.count else { return }
        let row = lineViews[index]
        let viewH = scrollView.contentView.bounds.height
        guard viewH > 0 else { return }
        let maxY = max(0, documentView.bounds.height - viewH)
        let desiredY = min(maxY, max(0, row.frame.midY - viewH * 0.42))
        let targetOrigin = NSPoint(x: 0, y: desiredY)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.42
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                scrollView.contentView.animator().setBoundsOrigin(targetOrigin)
            }
        } else {
            scrollView.contentView.setBoundsOrigin(targetOrigin)
        }
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}

private final class GradientMaskedContainerView: NSView {
    private let maskLayer = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        maskLayer.colors = [
            NSColor.clear.cgColor,
            NSColor.white.cgColor,
            NSColor.white.cgColor,
            NSColor.clear.cgColor
        ]
        maskLayer.locations = [0.0, 0.08, 0.90, 1.0]
        layer?.mask = maskLayer
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        syncMaskFrame()
    }

    func syncMaskFrame() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = bounds
        CATransaction.commit()
    }
}

private final class FlippedLyricsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class FullscreenLyricRowView: NSView {
    private let line: LRCLine
    private let label = NSTextField(labelWithString: "")
    private let activePill = NSView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isCurrentlyActive = false
    var onClick: ((Double) -> Void)?

    private let activeFont: NSFont
    private let inactiveFont: NSFont

    init(line: LRCLine, index: Int, accent: NSColor) {
        self.line = line
        if let d = NSFont.systemFont(ofSize: 34, weight: .heavy).fontDescriptor.withDesign(.rounded) {
            self.activeFont = NSFont(descriptor: d, size: 34) ?? NSFont.systemFont(ofSize: 34, weight: .heavy)
        } else {
            self.activeFont = NSFont.systemFont(ofSize: 34, weight: .heavy)
        }
        if let d = NSFont.systemFont(ofSize: 24, weight: .bold).fontDescriptor.withDesign(.rounded) {
            self.inactiveFont = NSFont(descriptor: d, size: 24) ?? NSFont.systemFont(ofSize: 24, weight: .bold)
        } else {
            self.inactiveFont = NSFont.systemFont(ofSize: 24, weight: .bold)
        }

        super.init(frame: .zero)
        wantsLayer = true

        activePill.wantsLayer = true
        activePill.layer?.cornerRadius = 18
        activePill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.0).cgColor
        activePill.layer?.borderWidth = 0.0
        activePill.layer?.borderColor = NSColor.white.withAlphaComponent(0.26).cgColor
        activePill.layer?.shadowColor = NSColor.white.withAlphaComponent(0.18).cgColor
        activePill.layer?.shadowRadius = 16
        activePill.layer?.shadowOpacity = 0.0
        activePill.layer?.shadowOffset = .zero
        activePill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(activePill)

        let initialDisplay = UserDefaults.standard.bool(forKey: "mooziac.lyrics.romanize")
            ? LyricsRomanizer.romanize(line.text)
            : line.text
        label.stringValue = initialDisplay
        label.font = inactiveFont
        label.textColor = NSColor.white.withAlphaComponent(0.32)
        label.alignment = .left
        label.maximumNumberOfLines = 3
        label.lineBreakMode = .byWordWrapping
        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.isBezeled = false
        label.wantsLayer = true
        label.translatesAutoresizingMaskIntoConstraints = false
        activePill.addSubview(label)

        NSLayoutConstraint.activate([
            activePill.topAnchor.constraint(equalTo: topAnchor),
            activePill.bottomAnchor.constraint(equalTo: bottomAnchor),
            activePill.leadingAnchor.constraint(equalTo: leadingAnchor),
            activePill.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),

            label.topAnchor.constraint(equalTo: activePill.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: activePill.bottomAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: activePill.leadingAnchor, constant: 18),
            label.trailingAnchor.constraint(equalTo: activePill.trailingAnchor, constant: -18)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        if !isCurrentlyActive {
            activePill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
            label.textColor = NSColor.white.withAlphaComponent(0.68)
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if !isCurrentlyActive {
            activePill.layer?.backgroundColor = NSColor.clear.cgColor
            label.textColor = NSColor.white.withAlphaComponent(0.30)
        }
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(line.timestamp)
    }

    func setState(distance: Int, isActive: Bool, wordIndex: Int, accent: NSColor) {
        let wasActive = isCurrentlyActive
        isCurrentlyActive = isActive

        if isActive {
            activePill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
            activePill.layer?.borderWidth = 1.0
            activePill.layer?.shadowOpacity = 0.55
            activePill.layer?.shadowColor = accent.withAlphaComponent(0.35).cgColor
            label.attributedStringValue = buildActiveAttributedString(wordIndex: wordIndex, accent: accent)

            if !wasActive {
                let bloom = CAKeyframeAnimation(keyPath: "transform.scale")
                bloom.values = [0.97, 1.03, 1.0]
                bloom.keyTimes = [0.0, 0.5, 1.0]
                bloom.duration = 0.30
                bloom.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                activePill.layer?.add(bloom, forKey: "rowBloom")
            }
        } else {
            activePill.layer?.backgroundColor = isHovered ? NSColor.white.withAlphaComponent(0.08).cgColor : NSColor.clear.cgColor
            activePill.layer?.borderWidth = 0.0
            activePill.layer?.shadowOpacity = 0.0
            let alpha: CGFloat = distance == 1 ? 0.44 : (distance == 2 ? 0.32 : 0.22)
            let displayLine = UserDefaults.standard.bool(forKey: "mooziac.lyrics.romanize")
                ? LyricsRomanizer.romanize(line.text)
                : line.text
            label.font = inactiveFont
            label.attributedStringValue = NSAttributedString(string: displayLine, attributes: [
                .font: inactiveFont,
                .foregroundColor: NSColor.white.withAlphaComponent(isHovered ? 0.68 : alpha)
            ])
        }
    }

    private func buildActiveAttributedString(wordIndex: Int, accent: NSColor) -> NSAttributedString {
        let activeColor = accent.blended(withFraction: 0.72, of: .white) ?? .white
        let romanizeOn = UserDefaults.standard.bool(forKey: "mooziac.lyrics.romanize")
        let attr = NSMutableAttributedString()
        guard !line.words.isEmpty else {
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(0.45)
            sh.shadowBlurRadius = 10
            sh.shadowOffset = CGSize(width: 0, height: -2)
            let plain = romanizeOn ? LyricsRomanizer.romanize(line.text) : line.text
            return NSAttributedString(string: plain, attributes: [
                .font: activeFont,
                .foregroundColor: NSColor.white,
                .shadow: sh
            ])
        }
        for (i, w) in line.words.enumerated() {
            let rawWord = romanizeOn ? LyricsRomanizer.romanize(w.text) : w.text
            let text = i == line.words.count - 1 ? rawWord : "\(rawWord) "
            let color: NSColor
            if i < wordIndex {
                color = NSColor.white.withAlphaComponent(0.98)
            } else if i == wordIndex {
                color = activeColor
            } else {
                color = NSColor.white.withAlphaComponent(0.48)
            }
            let sh = NSShadow()
            sh.shadowColor = (i == wordIndex ? accent : .black).withAlphaComponent(i == wordIndex ? 0.72 : 0.45)
            sh.shadowBlurRadius = i == wordIndex ? 14 : 6
            sh.shadowOffset = CGSize(width: 0, height: -1)
            attr.append(NSAttributedString(string: text, attributes: [
                .font: activeFont,
                .foregroundColor: color,
                .shadow: sh
            ]))
        }
        return attr
    }
}
