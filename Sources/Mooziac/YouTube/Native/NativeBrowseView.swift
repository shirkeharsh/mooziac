import AppKit

// MARK: - Cards

/// Big featured card at the top of Home: artwork, title, play button, watch progress.
final class HeroCardView: NSView {
    private let thumb = ThumbnailView(cornerRadius: 28)
    private let shade = HeroShadeView()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let progress = ProgressBarView()
    private let playButton = GlassView(cornerRadius: 32, fill: NSColor(white: 1, alpha: 0.22))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 28
        layer?.borderWidth = 1
        layer?.borderColor = NativeTheme.glassBorder.cgColor

        [thumb, shade, titleLabel, subtitleLabel, progress, playButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        titleLabel.font = .systemFont(ofSize: 30, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.maximumNumberOfLines = 3
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        subtitleLabel.textColor = NSColor(white: 1, alpha: 0.78)
        subtitleLabel.lineBreakMode = .byTruncatingTail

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

            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: playButton.leadingAnchor, constant: -20),
            subtitleLabel.bottomAnchor.constraint(equalTo: progress.topAnchor, constant: -26),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: playButton.leadingAnchor, constant: -20),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.6),
            titleLabel.bottomAnchor.constraint(equalTo: subtitleLabel.topAnchor, constant: -6),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 24)
        ])
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        // Wrapping labels need an explicit width to report the right height
        titleLabel.preferredMaxLayoutWidth = max(120, min(bounds.width * 0.6, bounds.width - 180))
        super.layout()
    }

    func configure(_ video: NativeVideo) {
        let fallback = video.kind == .video ? URL(string: "https://i.ytimg.com/vi/\(video.id)/hqdefault.jpg") : nil
        thumb.setURL(video.thumbnailURL, fallbackURL: fallback, maxPixelSize: 1400)
        titleLabel.stringValue = video.title
        subtitleLabel.stringValue = [video.channel, video.meta].filter { !$0.isEmpty }.joined(separator: " · ")
        progress.progress = video.progress
        progress.isHidden = video.progress <= 0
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
            NSColor(red: 0.07, green: 0.04, blue: 0.16, alpha: 0.0).cgColor,
            NSColor(red: 0.07, green: 0.04, blue: 0.16, alpha: 0.78).cgColor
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

/// Regular grid card: rounded thumbnail, duration badge, title, channel + stats.
final class VideoCardView: NSView {
    private let thumb = ThumbnailView(cornerRadius: 18)
    private let progress = ProgressBarView()
    private let badge = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let metaLabel = NSTextField(wrappingLabelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        [thumb, titleLabel, metaLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        progress.translatesAutoresizingMaskIntoConstraints = false
        thumb.addSubview(progress)

        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 7
        badge.layer?.backgroundColor = NSColor(red: 0.07, green: 0.04, blue: 0.16, alpha: 0.78).cgColor
        thumb.addSubview(badge)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        badgeLabel.textColor = .white
        badge.addSubview(badgeLabel)

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = .systemFont(ofSize: 12.5)
        metaLabel.textColor = NativeTheme.textSecondary
        metaLabel.maximumNumberOfLines = 3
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

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            metaLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            metaLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        titleLabel.preferredMaxLayoutWidth = max(80, bounds.width - 8)
        metaLabel.preferredMaxLayoutWidth = max(80, bounds.width - 8)
        super.layout()
    }

    func configure(_ video: NativeVideo) {
        let fallback = video.kind == .video ? URL(string: "https://i.ytimg.com/vi/\(video.id)/hqdefault.jpg") : nil
        thumb.setURL(video.thumbnailURL, fallbackURL: fallback)
        titleLabel.stringValue = video.title

        var meta = video.channel
        if !video.meta.isEmpty { meta += meta.isEmpty ? video.meta : "\n" + video.meta }
        if video.kind == .playlist { meta = meta.isEmpty ? "Playlist" : meta + "\nPlaylist" }
        metaLabel.stringValue = meta

        progress.progress = video.progress
        progress.isHidden = video.progress <= 0

        badge.isHidden = video.duration.isEmpty
        badgeLabel.stringValue = video.duration
        badge.layer?.backgroundColor = (video.isLive
            ? NativeTheme.youtubeRed.cgColor
            : NSColor(red: 0.14, green: 0.05, blue: 0.09, alpha: 0.82).cgColor)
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
        thumb.layer?.borderColor = NSColor(white: 1, alpha: 0.45).cgColor
        titleLabel.textColor = NSColor(red: 1.0, green: 0.84, blue: 0.88, alpha: 1.0)
    }

    override func mouseExited(with event: NSEvent) {
        thumb.layer?.borderWidth = 0
        thumb.layer?.borderColor = nil
        titleLabel.textColor = .white
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

final class HeroCollectionItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("HeroCollectionItem")
    private let card = HeroCardView()

    override func loadView() { view = card }
    func configure(_ video: NativeVideo) { card.configure(video) }
}

final class VideoCollectionItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("VideoCollectionItem")
    private let card = VideoCardView()

    override func loadView() { view = card }
    func configure(_ video: NativeVideo) { card.configure(video) }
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
    var onRevealInFinder: ((NativeVideo) -> Void)?
    var onDeleteLocal: ((NativeVideo) -> Void)?
    var onRemoveFromHistory: ((NativeVideo) -> Void)?
    var onClearHistory: (() -> Void)?
    var onSelectChip: ((NativeChip) -> Void)?
    var onNeedMore: (() -> Void)?
    var onRetry: (() -> Void)?
    var isHistoryMode = false

    private let scrollView = NSScrollView()
    private let collectionView = BrowseCollectionView()
    private let flow = NSCollectionViewFlowLayout()
    private let spinner = NSProgressIndicator()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = NSButton(title: "Try again", target: nil, action: nil)

    private var hero: NativeVideo?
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

    func setContent(hero: NativeVideo?, videos: [NativeVideo], chips: [NativeChip], selectedChip: String?) {
        self.hero = hero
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

    func showMessage(_ text: String?, canRetry: Bool, preserveChips: Bool = false) {
        messageLabel.isHidden = (text == nil)
        messageLabel.stringValue = text ?? ""
        retryButton.isHidden = !(text != nil && canRetry)
        if text != nil {
            hero = nil
            videos = []
            if !preserveChips {
                chips = []
            }
            collectionView.reloadData()
        }
    }

    func clearForLoading() {
        hero = nil
        videos = []
        messageLabel.isHidden = true
        retryButton.isHidden = true
        collectionView.reloadData()
    }

    // MARK: Actions

    @objc private func retryTapped() { onRetry?() }

    @objc private func scrolled() {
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
        section == 0 ? (hero == nil ? 0 : 1) : videos.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        if indexPath.section == 0, let hero {
            let item = collectionView.makeItem(withIdentifier: HeroCollectionItem.identifier, for: indexPath)
            (item as? HeroCollectionItem)?.configure(hero)
            return item
        }
        let item = collectionView.makeItem(withIdentifier: VideoCollectionItem.identifier, for: indexPath)
        if indexPath.item < videos.count { (item as? VideoCollectionItem)?.configure(videos[indexPath.item]) }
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
        if path.section == 0 {
            if let hero { onOpen?(hero) }
        } else if path.item < videos.count {
            onOpen?(videos[path.item])
        }
    }

    private func contextMenu(for path: IndexPath) -> NSMenu? {
        guard path.section == 1, path.item < videos.count else { return nil }
        let video = videos[path.item]
        if video.localFileURL != nil {
            let menu = NSMenu()
            let play = menu.addItem(withTitle: "Play", action: #selector(ctxPlay(_:)), keyEquivalent: "")
            play.target = self
            play.representedObject = video
            let finder = menu.addItem(withTitle: "Reveal in Finder", action: #selector(ctxReveal(_:)), keyEquivalent: "")
            finder.target = self
            finder.representedObject = video
            menu.addItem(.separator())
            let del = menu.addItem(withTitle: "Move to Trash", action: #selector(ctxDelete(_:)), keyEquivalent: "")
            del.target = self
            del.representedObject = video
            return menu
        }
        if isHistoryMode {
            let menu = NSMenu()
            let play = menu.addItem(withTitle: "Play", action: #selector(ctxPlay(_:)), keyEquivalent: "")
            play.target = self
            play.representedObject = video
            let remove = menu.addItem(withTitle: "Remove from Watch History", action: #selector(ctxRemoveHistory(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = video
            menu.addItem(.separator())
            let clear = menu.addItem(withTitle: "Clear Watch History…", action: #selector(ctxClearHistory(_:)), keyEquivalent: "")
            clear.target = self
            return menu
        }
        return nil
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
}
