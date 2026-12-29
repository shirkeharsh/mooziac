import AppKit

// MARK: - Cards

/// Clickable channel name label with subtle hover underline and pointing-hand cursor.
private final class ChannelLinkButton: NSButton {
    private var baseTitle: String = ""
    private var baseColor: NSColor = NativeTheme.textSecondary
    private var baseFont: NSFont = .systemFont(ofSize: 12.5, weight: .medium)
    private var isHovered = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        bezelStyle = .inline
        alignment = .left
        lineBreakMode = .byTruncatingTail
        setButtonType(.momentaryChange)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(name: String, font: NSFont, color: NSColor) {
        baseTitle = name
        baseFont = font
        baseColor = color
        isHovered = false
        isHidden = name.isEmpty
        applyAttributedTitle()
    }

    private func applyAttributedTitle() {
        var attrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: isHovered ? NativeTheme.textPrimary : baseColor
        ]
        if isHovered {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        attributedTitle = NSAttributedString(string: baseTitle, attributes: attrs)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyAttributedTitle()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAttributedTitle()
    }

    override func resetCursorRects() {
        if !isHidden {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }
}

/// Big featured card at the top of Home: artwork, title, play button, watch progress.
final class HeroCardView: NSView {
    var onChannelTap: (() -> Void)?

    private let thumb = ThumbnailView(cornerRadius: 28)
    private let shade = HeroShadeView()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let subtitleStack = NSStackView()
    private let channelButton = ChannelLinkButton()
    private let subtitleMetaLabel = NSTextField(labelWithString: "")
    private let progress = ProgressBarView()
    private let playButton = GlassView(cornerRadius: 32, fill: NSColor(white: 1, alpha: 0.22))
    private var currentVideo: NativeVideo?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 28
        layer?.borderWidth = 1
        layer?.borderColor = NativeTheme.glassBorder.cgColor

        [thumb, shade, titleLabel, subtitleStack, progress, playButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        titleLabel.font = .systemFont(ofSize: 30, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.maximumNumberOfLines = 3
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleStack.orientation = .horizontal
        subtitleStack.alignment = .centerY
        subtitleStack.spacing = 4
        subtitleStack.addArrangedSubview(channelButton)
        subtitleStack.addArrangedSubview(subtitleMetaLabel)

        channelButton.target = self
        channelButton.action = #selector(channelTapped)

        subtitleMetaLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        subtitleMetaLabel.textColor = NSColor(white: 1, alpha: 0.78)
        subtitleMetaLabel.lineBreakMode = .byTruncatingTail

        let playIcon = NSImageView()
        playIcon.image = nativeSymbol(["play.fill"], pointSize: 24)
        playIcon.contentTintColor = .white
        playIcon.translatesAutoresizingMaskIntoConstraints = false
        playButton.addSubview(playIcon)

        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor),
            thumb.bottomAnchor.constraint(equalTo: bottomAnchor),
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor),
            thumb.trailingAnchor.constraint(equalTo: trailingAnchor),
            shade.topAnchor.constraint(equalTo: topAnchor),
            shade.bottomAnchor.constraint(equalTo: bottomAnchor),
            shade.leadingAnchor.constraint(equalTo: leadingAnchor),
            shade.trailingAnchor.constraint(equalTo: trailingAnchor),

            progress.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            progress.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -36),
            progress.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -26),
            progress.heightAnchor.constraint(equalToConstant: 6),

            playButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -36),
            playButton.bottomAnchor.constraint(equalTo: progress.topAnchor, constant: -22),
            playButton.widthAnchor.constraint(equalToConstant: 64),
            playButton.heightAnchor.constraint(equalToConstant: 64),
            playIcon.centerXAnchor.constraint(equalTo: playButton.centerXAnchor, constant: 2),
            playIcon.centerYAnchor.constraint(equalTo: playButton.centerYAnchor),

            subtitleStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            subtitleStack.trailingAnchor.constraint(lessThanOrEqualTo: playButton.leadingAnchor, constant: -20),
            subtitleStack.bottomAnchor.constraint(equalTo: progress.topAnchor, constant: -26),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: playButton.leadingAnchor, constant: -20),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.6),
            titleLabel.bottomAnchor.constraint(equalTo: subtitleStack.topAnchor, constant: -6),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 24)
        ])
        thumb.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            if hovering, let video = self.currentVideo, video.kind == .video, video.localFileURL == nil {
                HoverPreviewManager.shared.schedulePreview(videoId: video.id, in: self.thumb, below: nil)
            } else {
                HoverPreviewManager.shared.cancelPreview(for: self.thumb)
            }
        }
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func channelTapped() { onChannelTap?() }

    override func layout() {
        // Wrapping labels need an explicit width to report the right height
        titleLabel.preferredMaxLayoutWidth = max(120, min(bounds.width * 0.6, bounds.width - 180))
        super.layout()
    }

    func configure(_ video: NativeVideo) {
        currentVideo = video
        HoverPreviewManager.shared.cancelPreview(for: thumb)
        let fallback = video.kind == .video ? URL(string: "https://i.ytimg.com/vi/\(video.id)/hqdefault.jpg") : nil
        thumb.setURL(video.thumbnailURL, fallbackURL: fallback, maxPixelSize: 1400)
        titleLabel.stringValue = video.title
        channelButton.configure(
            name: video.channel,
            font: .systemFont(ofSize: 13.5, weight: .semibold),
            color: NSColor(white: 1, alpha: 0.90)
        )
        if !video.channel.isEmpty && !video.meta.isEmpty {
            subtitleMetaLabel.stringValue = "· \(video.meta)"
            subtitleMetaLabel.isHidden = false
        } else if !video.meta.isEmpty {
            subtitleMetaLabel.stringValue = video.meta
            subtitleMetaLabel.isHidden = false
        } else {
            subtitleMetaLabel.stringValue = ""
            subtitleMetaLabel.isHidden = true
        }
        progress.progress = video.progress
        progress.isHidden = video.progress <= 0
    }

    func cancelHoverPreview() {
        HoverPreviewManager.shared.cancelPreview(for: thumb)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.borderColor = NSColor(white: 1, alpha: 0.42).cgColor
        playButton.setFill(NSColor(white: 1, alpha: 0.34))
    }

    override func mouseExited(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) { return }
        layer?.borderColor = NativeTheme.glassBorder.cgColor
        playButton.setFill(NSColor(white: 1, alpha: 0.22))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// Dark-to-clear gradient so white text stays readable on any artwork.
private final class HeroShadeView: NSView {
    private let gradient = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gradient.colors = [
            NSColor.black.withAlphaComponent(0.0).cgColor,
            NSColor.black.withAlphaComponent(0.74).cgColor
        ]
        gradient.locations = [0.25, 1.0]
        gradient.startPoint = CGPoint(x: 0.5, y: 1)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        layer?.addSublayer(gradient)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Regular grid card: rounded thumbnail, duration badge, title, clickable channel + stats.
final class VideoCardView: NSView {
    var onChannelTap: (() -> Void)?

    private let thumb = ThumbnailView(cornerRadius: 18)
    private let progress = ProgressBarView()
    private let badge = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let infoStack = NSStackView()
    private let channelButton = ChannelLinkButton()
    private let metaLabel = NSTextField(wrappingLabelWithString: "")
    private var currentVideo: NativeVideo?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        [thumb, titleLabel, infoStack].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        progress.translatesAutoresizingMaskIntoConstraints = false
        thumb.addSubview(progress)

        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 7
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.76).cgColor
        thumb.addSubview(badge)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        badgeLabel.textColor = .white
        badge.addSubview(badgeLabel)

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = NativeTheme.textPrimary
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 2
        infoStack.addArrangedSubview(channelButton)
        infoStack.addArrangedSubview(metaLabel)

        channelButton.target = self
        channelButton.action = #selector(channelTapped)

        metaLabel.font = .systemFont(ofSize: 12.5)
        metaLabel.textColor = NativeTheme.textSecondary
        metaLabel.maximumNumberOfLines = 2
        metaLabel.lineBreakMode = .byTruncatingTail

        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor),
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor),
            thumb.trailingAnchor.constraint(equalTo: trailingAnchor),
            thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor, multiplier: 9.0 / 16.0),

            progress.leadingAnchor.constraint(equalTo: thumb.leadingAnchor, constant: 10),
            progress.trailingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: -10),
            progress.bottomAnchor.constraint(equalTo: thumb.bottomAnchor, constant: -8),
            progress.heightAnchor.constraint(equalToConstant: 4),

            badge.trailingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: -10),
            badge.bottomAnchor.constraint(equalTo: thumb.bottomAnchor, constant: -16),
            badgeLabel.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: 7),
            badgeLabel.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -7),
            badgeLabel.topAnchor.constraint(equalTo: badge.topAnchor, constant: 3),
            badgeLabel.bottomAnchor.constraint(equalTo: badge.bottomAnchor, constant: -3),

            titleLabel.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

            infoStack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            infoStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            infoStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            channelButton.widthAnchor.constraint(lessThanOrEqualTo: infoStack.widthAnchor)
        ])

        thumb.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            if hovering, let video = self.currentVideo, video.kind == .video, video.localFileURL == nil {
                HoverPreviewManager.shared.schedulePreview(videoId: video.id, in: self.thumb, below: self.progress)
            } else {
                HoverPreviewManager.shared.cancelPreview(for: self.thumb)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func channelTapped() { onChannelTap?() }

    override func layout() {
        titleLabel.preferredMaxLayoutWidth = max(80, bounds.width - 8)
        metaLabel.preferredMaxLayoutWidth = max(80, bounds.width - 8)
        super.layout()
    }

    func configure(_ video: NativeVideo) {
        currentVideo = video
        HoverPreviewManager.shared.cancelPreview(for: thumb)
        let fallback = video.kind == .video ? URL(string: "https://i.ytimg.com/vi/\(video.id)/hqdefault.jpg") : nil
        thumb.setURL(video.thumbnailURL, fallbackURL: fallback)
        titleLabel.stringValue = video.title
        titleLabel.textColor = NativeTheme.textPrimary

        channelButton.configure(
            name: video.channel,
            font: .systemFont(ofSize: 12.5, weight: .medium),
            color: NativeTheme.textSecondary
        )

        var meta = video.meta
        if video.kind == .playlist { meta = meta.isEmpty ? "Playlist" : meta + " · Playlist" }
        metaLabel.stringValue = meta
        metaLabel.textColor = NativeTheme.textSecondary
        metaLabel.isHidden = meta.isEmpty

        progress.progress = video.progress
        progress.isHidden = video.progress <= 0

        badge.isHidden = video.duration.isEmpty
        badgeLabel.stringValue = video.duration
        badge.layer?.backgroundColor = (video.isLive
            ? NativeTheme.youtubeRed.cgColor
            : NSColor.black.withAlphaComponent(0.76).cgColor)
    }

    func cancelHoverPreview() {
        HoverPreviewManager.shared.cancelPreview(for: thumb)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        thumb.layer?.borderWidth = 1.5
        thumb.layer?.borderColor = NativeTheme.glassBorder.cgColor
        titleLabel.textColor = NativeTheme.youtubeRed
    }

    override func mouseExited(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) { return }
        thumb.layer?.borderWidth = 0
        thumb.layer?.borderColor = nil
        titleLabel.textColor = NativeTheme.textPrimary
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

final class HeroCollectionItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("HeroCollectionItem")
    private let card = HeroCardView()

    override func loadView() { view = card }
    func configure(_ video: NativeVideo, onChannelTap: (() -> Void)? = nil) {
        card.onChannelTap = onChannelTap
        card.configure(video)
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        card.onChannelTap = nil
        card.cancelHoverPreview()
    }
}

final class VideoCollectionItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("VideoCollectionItem")
    private let card = VideoCardView()

    override func loadView() { view = card }
    func configure(_ video: NativeVideo, onChannelTap: (() -> Void)? = nil) {
        card.onChannelTap = onChannelTap
        card.configure(video)
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        card.onChannelTap = nil
        card.cancelHoverPreview()
    }
}

/// Native channel page header: banner, avatar, handle, subscriber/video counts, description,
/// Subscribe button, and channel tabs (Home, Videos, Live, Playlists, ...).
final class ChannelHeaderView: NSView {
    var onToggleSubscribe: (() -> Void)?
    var onOpenWeb: (() -> Void)?
    var onSelectTab: ((NativeChannelTab) -> Void)?

    private let banner = ThumbnailView(cornerRadius: 18)
    private let avatar = ThumbnailView(cornerRadius: 36)
    private let titleRow = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let verifiedBadge = NSImageView()
    private let statsLabel = NSTextField(labelWithString: "")
    private let descRow = NSStackView()
    private let descLabel = NSTextField(labelWithString: "")
    private let moreDescButton = NSButton()
    private let subscribeButton = NSButton()
    private let webButton = NSButton()
    private let tabsScroll = NSScrollView()
    private let tabsStack = NSStackView()

    private var bannerHeightConstraint: NSLayoutConstraint!
    private var headerTopToBanner: NSLayoutConstraint!
    private var headerTopToSuperview: NSLayoutConstraint!

    private var currentHeader: NativeChannelHeader?
    private var currentTabs: [NativeChannelTab] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        [banner, avatar, titleRow, statsLabel, descRow, subscribeButton, webButton, tabsScroll].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = NativeTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail

        verifiedBadge.image = nativeSymbol(["checkmark.seal.fill"], pointSize: 15)
        verifiedBadge.contentTintColor = NativeTheme.textPrimary.withAlphaComponent(0.85)
        verifiedBadge.isHidden = true

        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 6
        titleRow.addArrangedSubview(titleLabel)
        titleRow.addArrangedSubview(verifiedBadge)

        statsLabel.font = .systemFont(ofSize: 13, weight: .medium)
        statsLabel.textColor = NativeTheme.textSecondary
        statsLabel.lineBreakMode = .byTruncatingTail

        descLabel.font = .systemFont(ofSize: 12.5)
        descLabel.textColor = NativeTheme.textSecondary
        descLabel.lineBreakMode = .byTruncatingTail
        descLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        moreDescButton.title = "more"
        moreDescButton.isBordered = false
        moreDescButton.bezelStyle = .inline
        moreDescButton.font = .systemFont(ofSize: 12.5, weight: .semibold)
        moreDescButton.contentTintColor = NativeTheme.textPrimary
        moreDescButton.target = self
        moreDescButton.action = #selector(moreDescTapped)

        descRow.orientation = .horizontal
        descRow.alignment = .centerY
        descRow.spacing = 6
        descRow.addArrangedSubview(descLabel)
        descRow.addArrangedSubview(moreDescButton)

        subscribeButton.bezelStyle = .inline
        subscribeButton.isBordered = false
        subscribeButton.wantsLayer = true
        subscribeButton.layer?.cornerRadius = 16
        subscribeButton.font = .systemFont(ofSize: 13, weight: .semibold)
        subscribeButton.target = self
        subscribeButton.action = #selector(subscribeTapped)

        webButton.bezelStyle = .inline
        webButton.isBordered = false
        webButton.wantsLayer = true
        webButton.layer?.cornerRadius = 16
        webButton.layer?.backgroundColor = NativeTheme.glassStrongFill.cgColor
        webButton.image = nativeSymbol(["safari", "arrow.up.right.square"], pointSize: 14)
        webButton.contentTintColor = NativeTheme.textPrimary
        webButton.toolTip = "Open Channel in Browser View"
        webButton.target = self
        webButton.action = #selector(webTapped)

        tabsStack.orientation = .horizontal
        tabsStack.spacing = 8
        tabsStack.translatesAutoresizingMaskIntoConstraints = false
        tabsScroll.documentView = tabsStack
        tabsScroll.drawsBackground = false
        tabsScroll.hasHorizontalScroller = false
        tabsScroll.hasVerticalScroller = false

        bannerHeightConstraint = banner.heightAnchor.constraint(equalToConstant: 136)
        headerTopToBanner = avatar.topAnchor.constraint(equalTo: banner.bottomAnchor, constant: 16)
        headerTopToSuperview = avatar.topAnchor.constraint(equalTo: topAnchor, constant: 8)

        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            banner.leadingAnchor.constraint(equalTo: leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: trailingAnchor),
            bannerHeightConstraint,

            headerTopToBanner,
            avatar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            avatar.widthAnchor.constraint(equalToConstant: 72),
            avatar.heightAnchor.constraint(equalToConstant: 72),

            webButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            webButton.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            webButton.widthAnchor.constraint(equalToConstant: 32),
            webButton.heightAnchor.constraint(equalToConstant: 32),

            subscribeButton.trailingAnchor.constraint(equalTo: webButton.leadingAnchor, constant: -8),
            subscribeButton.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            subscribeButton.heightAnchor.constraint(equalToConstant: 32),
            subscribeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),

            titleRow.topAnchor.constraint(equalTo: avatar.topAnchor, constant: 2),
            titleRow.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 16),
            titleRow.trailingAnchor.constraint(lessThanOrEqualTo: subscribeButton.leadingAnchor, constant: -14),

            statsLabel.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 4),
            statsLabel.leadingAnchor.constraint(equalTo: titleRow.leadingAnchor),
            statsLabel.trailingAnchor.constraint(lessThanOrEqualTo: subscribeButton.leadingAnchor, constant: -14),

            descRow.topAnchor.constraint(equalTo: statsLabel.bottomAnchor, constant: 4),
            descRow.leadingAnchor.constraint(equalTo: titleRow.leadingAnchor),
            descRow.trailingAnchor.constraint(lessThanOrEqualTo: subscribeButton.leadingAnchor, constant: -14),

            tabsScroll.topAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 16),
            tabsScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabsScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabsScroll.heightAnchor.constraint(equalToConstant: 36),

            tabsStack.topAnchor.constraint(equalTo: tabsScroll.topAnchor),
            tabsStack.bottomAnchor.constraint(equalTo: tabsScroll.bottomAnchor),
            tabsStack.leadingAnchor.constraint(equalTo: tabsScroll.leadingAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(header: NativeChannelHeader, tabs: [NativeChannelTab]) {
        currentHeader = header
        currentTabs = tabs

        let hasBanner = header.bannerURL != nil
        banner.isHidden = !hasBanner
        bannerHeightConstraint.constant = hasBanner ? 136 : 0
        headerTopToBanner.isActive = hasBanner
        headerTopToSuperview.isActive = !hasBanner
        banner.setURL(header.bannerURL, maxPixelSize: 1600)

        avatar.setURL(header.avatarURL, maxPixelSize: 320)
        titleLabel.stringValue = header.title
        verifiedBadge.isHidden = !header.isVerified

        let stats = [header.handle, header.subscriberText, header.videoCountText]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        statsLabel.stringValue = stats
        statsLabel.isHidden = stats.isEmpty

        descLabel.stringValue = header.description.replacingOccurrences(of: "\n", with: " ")
        descRow.isHidden = header.description.isEmpty

        applySubscribeAppearance(isSubscribed: header.isSubscribed)
        rebuildTabs(tabs)
    }

    private func applySubscribeAppearance(isSubscribed: Bool) {
        let title = isSubscribed ? "Subscribed ✓" : "Subscribe"
        let fg: NSColor = isSubscribed ? NativeTheme.textPrimary : .white
        let bg: NSColor = isSubscribed ? NativeTheme.glassStrongFill : NativeTheme.youtubeRed
        subscribeButton.layer?.backgroundColor = bg.cgColor
        subscribeButton.attributedTitle = NSAttributedString(
            string: "  \(title)  ",
            attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: fg]
        )
    }

    private func rebuildTabs(_ tabs: [NativeChannelTab]) {
        tabsStack.arrangedSubviews.forEach {
            tabsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        tabsScroll.isHidden = tabs.isEmpty
        for (idx, tab) in tabs.enumerated() {
            let btn = NSButton()
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.bezelStyle = .inline
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 15
            btn.layer?.backgroundColor = tab.isSelected
                ? NativeTheme.textPrimary.cgColor
                : NativeTheme.glassFill.cgColor
            let fg: NSColor = tab.isSelected
                ? (NativeTheme.textPrimary == .white ? NSColor(white: 0.08, alpha: 1) : .white)
                : NativeTheme.textPrimary
            btn.attributedTitle = NSAttributedString(
                string: "   \(tab.title)   ",
                attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: fg]
            )
            btn.tag = idx
            btn.target = self
            btn.action = #selector(tabTapped(_:))
            btn.heightAnchor.constraint(equalToConstant: 30).isActive = true
            tabsStack.addArrangedSubview(btn)
        }
    }

    @objc private func subscribeTapped() { onToggleSubscribe?() }
    @objc private func webTapped() { onOpenWeb?() }
    @objc private func tabTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < currentTabs.count else { return }
        onSelectTab?(currentTabs[sender.tag])
    }

    @objc private func moreDescTapped() {
        guard let header = currentHeader, !header.description.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = header.title
        alert.informativeText = header.description
        alert.addButton(withTitle: "Done")
        alert.runModal()
    }
}

final class ChannelHeaderCollectionItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("ChannelHeaderCollectionItem")
    private let headerView = ChannelHeaderView()

    override func loadView() { view = headerView }

    func configure(
        header: NativeChannelHeader,
        tabs: [NativeChannelTab],
        onToggleSubscribe: (() -> Void)?,
        onOpenWeb: (() -> Void)?,
        onSelectTab: ((NativeChannelTab) -> Void)?
    ) {
        headerView.onToggleSubscribe = onToggleSubscribe
        headerView.onOpenWeb = onOpenWeb
        headerView.onSelectTab = onSelectTab
        headerView.configure(header: header, tabs: tabs)
    }

    func updateHeader(_ header: NativeChannelHeader, tabs: [NativeChannelTab]) {
        headerView.configure(header: header, tabs: tabs)
    }
}

private final class BrowseCollectionView: NSCollectionView {
    var contextMenuProvider: ((IndexPath) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        if let path = indexPathForItem(at: pt), let menu = contextMenuProvider?(path) {
            return menu
        }
        return super.menu(for: event)
    }
}

// MARK: - Browse view

/// Scrolling content area: hero card, chip row, then the video grid.
final class NativeBrowseView: NSView, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
    var onOpen: ((NativeVideo) -> Void)?
    var onOpenChannel: ((NativeVideo) -> Void)?
    var onSelectChannelTab: ((NativeChannelTab) -> Void)?
    var onToggleSubscribe: ((NativeChannelHeader) -> Void)?
    var onOpenChannelWeb: ((NativeChannelHeader) -> Void)?
    var onRevealInFinder: ((NativeVideo) -> Void)?
    var onDeleteLocal: ((NativeVideo) -> Void)?
    var onRemoveFromHistory: ((NativeVideo) -> Void)?
    var onClearHistory: (() -> Void)?
    var onAddToPlaylist: ((NativeVideo, String) -> Void)?
    var onCreatePlaylistAndAdd: ((NativeVideo) -> Void)?
    var onRemoveFromPlaylist: ((NativeVideo, String) -> Void)?
    var onSelectChip: ((NativeChip) -> Void)?
    var onNeedMore: (() -> Void)?
    var onRetry: (() -> Void)?
    var isHistoryMode = false
    var activeLibraryPlaylistId: String?

    private let scrollView = NSScrollView()
    private let collectionView = BrowseCollectionView()
    private let flow = NSCollectionViewFlowLayout()
    private let spinner = NSProgressIndicator()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = NSButton(title: "Try again", target: nil, action: nil)

    private var hero: NativeVideo?
    private var channelHeader: NativeChannelHeader?
    private var channelTabs: [NativeChannelTab] = []
    private var videos: [NativeVideo] = []
    private var chips: [NativeChip] = []
    private var selectedChip: String?
    private var lastWidth: CGFloat = 0

    private let sidePadding: CGFloat = 20

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        flow.minimumInteritemSpacing = 20
        flow.minimumLineSpacing = 22

        collectionView.collectionViewLayout = flow
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.contextMenuProvider = { [weak self] path in
            self?.contextMenu(for: path)
        }
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = false
        collectionView.backgroundColors = [.clear]
        collectionView.register(HeroCollectionItem.self, forItemWithIdentifier: HeroCollectionItem.identifier)
        collectionView.register(ChannelHeaderCollectionItem.self, forItemWithIdentifier: ChannelHeaderCollectionItem.identifier)
        collectionView.register(VideoCollectionItem.self, forItemWithIdentifier: VideoCollectionItem.identifier)
        collectionView.register(ChipHeaderView.self,
                                forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
                                withIdentifier: ChipHeaderView.identifier)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = collectionView
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.contentView.postsBoundsChangedNotifications = true
        collectionView.postsFrameChangedNotifications = true
        addSubview(scrollView)

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        spinner.appearance = NSAppearance(named: .darkAqua)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)

        messageLabel.alignment = .center
        messageLabel.font = .systemFont(ofSize: 15, weight: .medium)
        messageLabel.textColor = NativeTheme.textSecondary
        messageLabel.isHidden = true
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(messageLabel)

        retryButton.target = self
        retryButton.action = #selector(retryTapped)
        retryButton.bezelStyle = .rounded
        retryButton.isHidden = true
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(retryButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),

            messageLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -16),
            messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            retryButton.centerXAnchor.constraint(equalTo: centerXAnchor),
            retryButton.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 14)
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(collectionFrameChanged),
                                               name: NSView.frameDidChangeNotification,
                                               object: collectionView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { NotificationCenter.default.removeObserver(self) }

    // MARK: Public API

    func setContent(
        hero: NativeVideo?,
        channelHeader: NativeChannelHeader? = nil,
        channelTabs: [NativeChannelTab] = [],
        videos: [NativeVideo],
        chips: [NativeChip],
        selectedChip: String?
    ) {
        HoverPreviewManager.shared.stopImmediately()
        self.hero = hero
        self.channelHeader = channelHeader
        self.channelTabs = channelTabs
        self.videos = videos
        self.chips = chips
        self.selectedChip = selectedChip
        showMessage(nil, canRetry: false)
        collectionView.reloadData()
        flow.invalidateLayout()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        DispatchQueue.main.async { [weak self] in
            self?.flow.invalidateLayout()
        }
    }

    func updateChannelHeader(_ header: NativeChannelHeader, tabs: [NativeChannelTab]) {
        self.channelHeader = header
        self.channelTabs = tabs
        if let item = collectionView.item(at: IndexPath(item: 0, section: 0)) as? ChannelHeaderCollectionItem {
            item.updateHeader(header, tabs: tabs)
        }
    }

    func append(videos more: [NativeVideo]) {
        guard !more.isEmpty else { return }
        let start = videos.count
        videos.append(contentsOf: more)
        let paths = Set((start..<videos.count).map { IndexPath(item: $0, section: 1) })
        collectionView.performBatchUpdates({
            collectionView.insertItems(at: paths)
        }, completionHandler: { [weak self] _ in
            self?.checkNeedMore()
        })
    }

    func checkNeedMore() {
        let clip = scrollView.contentView
        guard collectionView.frame.height > 0 else { return }
        let remaining = collectionView.frame.height - clip.bounds.maxY
        if remaining < 700 { onNeedMore?() }
    }

    func setLoading(_ loading: Bool) {
        if loading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    func refreshTheme(isLight: Bool) {
        layer?.backgroundColor = NSColor.clear.cgColor
        spinner.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        retryButton.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        messageLabel.textColor = NativeTheme.textSecondary
        collectionView.backgroundColors = [.clear]
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        collectionView.reloadData()
        needsDisplay = true
    }

    func showMessage(_ text: String?, canRetry: Bool, preserveChips: Bool = false) {
        messageLabel.isHidden = (text == nil)
        messageLabel.stringValue = text ?? ""
        retryButton.isHidden = !(text != nil && canRetry)
        if text != nil {
            hero = nil
            channelHeader = nil
            channelTabs = []
            videos = []
            if !preserveChips {
                chips = []
            }
            collectionView.reloadData()
        }
    }

    func clearForLoading() {
        HoverPreviewManager.shared.stopImmediately()
        hero = nil
        channelHeader = nil
        channelTabs = []
        videos = []
        messageLabel.isHidden = true
        retryButton.isHidden = true
        collectionView.reloadData()
    }

    // MARK: Actions

    @objc private func retryTapped() { onRetry?() }

    @objc private func scrolled() {
        HoverPreviewManager.shared.stopImmediately()
        checkNeedMore()
    }

    @objc private func collectionFrameChanged() {
        invalidateLayoutForWidthIfNeeded()
    }

    override func layout() {
        super.layout()
        invalidateLayoutForWidthIfNeeded()
    }

    private func invalidateLayoutForWidthIfNeeded() {
        let w = collectionView.bounds.width > 0 ? collectionView.bounds.width : bounds.width
        if abs(w - lastWidth) > 0.5 {
            lastWidth = w
            flow.invalidateLayout()
        }
    }

    // MARK: NSCollectionViewDataSource

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 2 }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        section == 0 ? ((hero != nil || channelHeader != nil) ? 1 : 0) : videos.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        if indexPath.section == 0 {
            if let header = channelHeader {
                let item = collectionView.makeItem(withIdentifier: ChannelHeaderCollectionItem.identifier, for: indexPath)
                (item as? ChannelHeaderCollectionItem)?.configure(
                    header: header,
                    tabs: channelTabs,
                    onToggleSubscribe: { [weak self] in self?.onToggleSubscribe?(header) },
                    onOpenWeb: { [weak self] in self?.onOpenChannelWeb?(header) },
                    onSelectTab: { [weak self] tab in self?.onSelectChannelTab?(tab) }
                )
                return item
            }
            if let hero {
                let item = collectionView.makeItem(withIdentifier: HeroCollectionItem.identifier, for: indexPath)
                (item as? HeroCollectionItem)?.configure(hero) { [weak self] in
                    HoverPreviewManager.shared.stopImmediately()
                    self?.onOpenChannel?(hero)
                }
                return item
            }
        }
        let item = collectionView.makeItem(withIdentifier: VideoCollectionItem.identifier, for: indexPath)
        if indexPath.item < videos.count {
            let video = videos[indexPath.item]
            (item as? VideoCollectionItem)?.configure(video) { [weak self] in
                HoverPreviewManager.shared.stopImmediately()
                self?.onOpenChannel?(video)
            }
        }
        return item
    }

    func collectionView(_ collectionView: NSCollectionView,
                        viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                        at indexPath: IndexPath) -> NSView {
        let view = collectionView.makeSupplementaryView(ofKind: kind,
                                                        withIdentifier: ChipHeaderView.identifier,
                                                        for: indexPath)
        if let header = view as? ChipHeaderView {
            header.configure(chips: chips, selectedTitle: selectedChip)
            header.onSelect = { [weak self] chip in
                guard let self else { return }
                self.selectedChip = chip.title
                self.onSelectChip?(chip)
            }
        }
        return view
    }

    // MARK: NSCollectionViewDelegateFlowLayout

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> NSSize {
        let available = collectionView.bounds.width - sidePadding * 2
        guard available > 1 else { return NSSize(width: 1, height: 1) }
        if indexPath.section == 0 {
            if let header = channelHeader {
                let bannerH: CGFloat = header.bannerURL != nil ? 152 : 8
                let tabsH: CGFloat = channelTabs.isEmpty ? 8 : 52
                return NSSize(width: available, height: bannerH + 92 + tabsH)
            }
            return NSSize(width: available, height: min(340, max(220, available * 0.36)))
        }
        let spacing = flow.minimumInteritemSpacing
        let columns = max(1, Int((available + spacing) / (280 + spacing)))
        let width = floor((available - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        return NSSize(width: width, height: width * 9.0 / 16.0 + 108)
    }

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                        referenceSizeForHeaderInSection section: Int) -> NSSize {
        guard section == 1, !chips.isEmpty else { return .zero }
        return NSSize(width: collectionView.bounds.width, height: 68)
    }

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                        insetForSectionAt section: Int) -> NSEdgeInsets {
        section == 0
            ? NSEdgeInsets(top: 6, left: sidePadding, bottom: 0, right: sidePadding)
            : NSEdgeInsets(top: 0, left: sidePadding, bottom: 28, right: sidePadding)
    }

    // MARK: NSCollectionViewDelegate

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let path = indexPaths.first else { return }
        collectionView.deselectItems(at: indexPaths)
        HoverPreviewManager.shared.stopImmediately()
        if path.section == 0 {
            if channelHeader != nil { return }
            if let hero { onOpen?(hero) }
        } else if path.item < videos.count {
            onOpen?(videos[path.item])
        }
    }

    private func contextMenu(for path: IndexPath) -> NSMenu? {
        guard path.section == 1, path.item < videos.count else { return nil }
        let video = videos[path.item]
        let menu = NSMenu()
        let play = menu.addItem(withTitle: "Play", action: #selector(ctxPlay(_:)), keyEquivalent: "")
        play.target = self
        play.representedObject = video

        if video.localFileURL != nil {
            let finder = menu.addItem(withTitle: "Reveal in Finder", action: #selector(ctxReveal(_:)), keyEquivalent: "")
            finder.target = self
            finder.representedObject = video
            menu.addItem(.separator())
            let del = menu.addItem(withTitle: "Move to Trash", action: #selector(ctxDelete(_:)), keyEquivalent: "")
            del.target = self
            del.representedObject = video
            return menu
        }

        // Save to Library / Playlist submenu for any YouTube video card
        let saveItem = menu.addItem(withTitle: "Save to Library / Playlist", action: nil, keyEquivalent: "")
        let saveSub = NSMenu(title: "Save to Library / Playlist")
        let playlists = YouTubeDatabaseManager.shared.fetchPlaylists()
        for pl in playlists {
            let item = NSMenuItem(title: pl.name, action: #selector(ctxAddToPlaylist(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = (video, pl.id)
            saveSub.addItem(item)
        }
        if !playlists.isEmpty { saveSub.addItem(.separator()) }
        let newPl = NSMenuItem(title: "+ New Playlist…", action: #selector(ctxCreatePlaylistAndAdd(_:)), keyEquivalent: "")
        newPl.target = self
        newPl.representedObject = video
        saveSub.addItem(newPl)
        saveItem.submenu = saveSub

        if let pid = activeLibraryPlaylistId {
            let removePl = menu.addItem(withTitle: "Remove from Playlist", action: #selector(ctxRemoveFromPlaylist(_:)), keyEquivalent: "")
            removePl.target = self
            removePl.representedObject = (video, pid)
        }

        if video.channelBrowseId != nil || !video.channel.isEmpty {
            let chan = menu.addItem(withTitle: "Open Channel", action: #selector(ctxOpenChannel(_:)), keyEquivalent: "")
            chan.target = self
            chan.representedObject = video
        }
        if video.watchURL != nil {
            let copy = menu.addItem(withTitle: "Copy Video Link", action: #selector(ctxCopyLink(_:)), keyEquivalent: "")
            copy.target = self
            copy.representedObject = video
        }

        if isHistoryMode {
            menu.addItem(.separator())
            let remove = menu.addItem(withTitle: "Remove from Watch History", action: #selector(ctxRemoveHistory(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = video
            let clear = menu.addItem(withTitle: "Clear Watch History…", action: #selector(ctxClearHistory(_:)), keyEquivalent: "")
            clear.target = self
        }
        return menu
    }

    @objc private func ctxPlay(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? NativeVideo { onOpen?(v) }
    }
    @objc private func ctxReveal(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? NativeVideo { onRevealInFinder?(v) }
    }
    @objc private func ctxDelete(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? NativeVideo { onDeleteLocal?(v) }
    }
    @objc private func ctxRemoveHistory(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? NativeVideo { onRemoveFromHistory?(v) }
    }
    @objc private func ctxClearHistory(_ sender: NSMenuItem) {
        onClearHistory?()
    }
    @objc private func ctxAddToPlaylist(_ sender: NSMenuItem) {
        if let pair = sender.representedObject as? (NativeVideo, String) {
            onAddToPlaylist?(pair.0, pair.1)
        }
    }
    @objc private func ctxCreatePlaylistAndAdd(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? NativeVideo {
            onCreatePlaylistAndAdd?(v)
        }
    }
    @objc private func ctxRemoveFromPlaylist(_ sender: NSMenuItem) {
        if let pair = sender.representedObject as? (NativeVideo, String) {
            onRemoveFromPlaylist?(pair.0, pair.1)
        }
    }
    @objc private func ctxOpenChannel(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? NativeVideo { onOpenChannel?(v) }
    }
    @objc private func ctxCopyLink(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? NativeVideo, let url = v.watchURL {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
        }
    }
}
