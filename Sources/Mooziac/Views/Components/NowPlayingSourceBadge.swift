import AppKit
import AVFoundation

/// What is actually producing sound right now.
struct NowPlayingSourceInfo {
    let short: String
    let details: [(String, String)]

    static func current() -> NowPlayingSourceInfo? {
        let offline = NativeAudioPlayer.shared
        let web = NowPlayingManager.shared.currentState
        if offline.isPlaying, let track = offline.currentTrack { return local(track) }

        let bridge = BridgePlayerEngine.shared
        if let stream = bridge.activeStream { return online(stream, query: bridge.activeQuery) }
        if !web.isPlaying, let track = offline.currentTrack { return local(track) }

        guard web.isPlaying else { return nil }
        return NowPlayingSourceInfo(short: "WEB · YouTube", details: [
            ("Source", "Web player (YouTube Music)"),
            ("Song", "\(web.title) — \(web.artist)"),
            ("Quality", "Chosen by YouTube"),
            ("Equalizer", "Not applied to the web player"),
        ])
    }

    private static func online(_ s: ResolvedStream, query: StreamQuery?) -> NowPlayingSourceInfo {
        let name: String
        switch s.provider {
        case .addon: name = "ADDON · " + (s.detail.components(separatedBy: " · ").first ?? "Custom")
        case .jioSaavn: name = "JioSaavn"
        case .innerTube: name = "YouTube"
        case .webView: name = "WEB · YouTube"
        }
        let format = audioFormat(BridgePlayerEngine.shared.activeItem)
        let codec = format.codec ?? s.mimeType.replacingOccurrences(of: "audio/", with: "").uppercased()

        var quality = [codec]
        if s.bitDepth > 0 { quality.append("\(s.bitDepth)-bit") }
        let rate = format.sampleRate > 0 ? format.sampleRate : Double(s.sampleRateHz)
        if rate > 0 { quality.append(String(format: "%g kHz", rate / 1000)) }
        if s.bitrateKbps > 0 { quality.append("\(s.bitrateKbps) kbps") }

        let title = s.matchedTitle.isEmpty ? (query?.title ?? "") : s.matchedTitle
        let artist = s.matchedArtist.isEmpty ? (query?.artist ?? "") : s.matchedArtist
        var details = [
            ("Source", name),
            ("Song", "\(title) — \(artist)"),
            ("Quality", quality.joined(separator: " · ")),
            ("Server", s.url.host ?? "-"),
        ]
        let addons = AddonStreamProvider.shared
        if s.provider != .addon, addons.isEnabled, !addons.lastStatus.isEmpty {
            details.append(("Why not addon", addons.lastStatus))
        }
        return NowPlayingSourceInfo(short: ([name] + quality).joined(separator: " · "), details: details)
    }

    private static func local(_ track: LocalTrack) -> NowPlayingSourceInfo {
        let format = audioFormat(NativeAudioPlayer.shared.activeItem)
        var quality = [format.codec ?? track.fileURL.pathExtension.uppercased()]
        if format.sampleRate > 0 { quality.append(String(format: "%g kHz", format.sampleRate / 1000)) }
        let bytes = (try? track.fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if bytes > 0, track.duration > 1 {
            quality.append("~\(Int(Double(bytes) * 8 / track.duration / 1000)) kbps")
        }
        return NowPlayingSourceInfo(short: (["OFFLINE"] + quality).joined(separator: " · "), details: [
            ("Source", "Downloaded file"),
            ("Song", "\(track.title) — \(track.artist)"),
            ("Quality", quality.joined(separator: " · ")),
            ("File", track.fileURL.lastPathComponent),
        ])
    }

    /// Codec and sample rate read from the track AVPlayer is decoding (empty until loaded).
    private static func audioFormat(_ item: AVPlayerItem?) -> (codec: String?, sampleRate: Double) {
        guard let track = item?.tracks.compactMap({ $0.assetTrack }).first(where: { $0.mediaType == .audio }),
              let first = track.formatDescriptions.first else { return (nil, 0) }
        let description = first as! CMFormatDescription
        guard let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else { return (nil, 0) }
        let names: [AudioFormatID: String] = [
            kAudioFormatMPEG4AAC: "AAC", kAudioFormatMPEG4AAC_HE: "HE-AAC", kAudioFormatOpus: "OPUS",
            kAudioFormatFLAC: "FLAC", kAudioFormatAppleLossless: "ALAC",
            kAudioFormatMPEGLayer3: "MP3", kAudioFormatLinearPCM: "PCM",
        ]
        return (names[asbd.mFormatID], asbd.mSampleRate)
    }
}

/// Header pill showing the live source. Click for full details.
final class SourceBadgeButton: NSButton {
    private var info: NowPlayingSourceInfo?
    private let popover = NSPopover()
    private var textColor = NSColor.labelColor

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(attributedTitle.size().width) + 24, height: 28)
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        cell?.lineBreakMode = .byTruncatingTail
        setContentHuggingPriority(.required, for: .horizontal)
        // Shrinks before the page title does, and never widens the window.
        setContentCompressionResistancePriority(NSLayoutConstraint.Priority(400), for: .horizontal)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 28).isActive = true
        widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true
        target = self
        action = #selector(showDetails)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyColors(text: NSColor, fill: NSColor) {
        textColor = text
        layer?.backgroundColor = fill.cgColor
        render()
    }

    func refresh() {
        info = NowPlayingSourceInfo.current()
        render()
    }

    private func render() {
        isHidden = info == nil
        guard let info else { popover.close(); return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        let next = NSAttributedString(string: info.short, attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: textColor,
            .paragraphStyle: style,
        ])
        guard next != attributedTitle else { return }
        attributedTitle = next
        toolTip = info.details.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        invalidateIntrinsicContentSize()
    }

    @objc private func showDetails() {
        guard let info else { return }
        let text = info.details.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: 12)
        label.preferredMaxLayoutWidth = 280
        label.isSelectable = false
        let size = label.sizeThatFits(NSSize(width: 280, height: 400))
        label.frame = NSRect(x: 14, y: 12, width: 280, height: size.height)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 308, height: size.height + 24))
        box.addSubview(label)
        let controller = NSViewController()
        controller.view = box
        popover.contentViewController = controller
        popover.contentSize = box.frame.size
        popover.behavior = .transient
        popover.show(relativeTo: bounds, of: self, preferredEdge: .minY)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
