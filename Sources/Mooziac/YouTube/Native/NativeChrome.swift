import AppKit

// MARK: - Icon button

final class NativeIconButton: NSButton {
    init(symbols: [String], pointSize: CGFloat = 17, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        wantsLayer = true
        layer?.masksToBounds = false
        image = nativeSymbol(symbols, pointSize: pointSize)
        contentTintColor = .white
        focusRingType = .none
        setButtonType(.momentaryChange)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Logo

final class YouTubeLogoView: NSView {
    var onClick: (() -> Void)?
    var isPremium: Bool = false {
        didSet {
            guard isPremium != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    override var intrinsicContentSize: NSSize { NSSize(width: isPremium ? 122 : 112, height: 30) }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        let badge = NSRect(x: 0, y: (bounds.height - 22) / 2, width: 32, height: 22)
        NativeTheme.youtubeRed.setFill()
        NSBezierPath(roundedRect: badge, xRadius: 6.5, yRadius: 6.5).fill()

        let triangle = NSBezierPath()
        triangle.move(to: NSPoint(x: badge.minX + 12.5, y: badge.minY + 6))
        triangle.line(to: NSPoint(x: badge.minX + 12.5, y: badge.maxY - 6))
        triangle.line(to: NSPoint(x: badge.minX + 21, y: badge.midY))
        triangle.close()
        NSColor.white.setFill()
        triangle.fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 19, weight: .bold),
            .foregroundColor: NSColor.white,
            .kern: -0.8
        ]
        let label = NSAttributedString(string: isPremium ? "Premium" : "YouTube", attributes: attrs)
        let size = label.size()
        label.draw(at: NSPoint(x: badge.maxX + 6, y: (bounds.height - size.height) / 2))
    }
}

// MARK: - Sidebar

private final class SidebarRow: NSView {
    let destination: NativeDestination
    var onClick: (() -> Void)?

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var isHovered = false { didSet { refresh() } }
    var isSelected = false { didSet { refresh() } }

    private var iconLeadingConstraint: NSLayoutConstraint!
    private var labelLeadingConstraint: NSLayoutConstraint!
    private var labelTrailingConstraint: NSLayoutConstraint!

    init(destination: NativeDestination) {
        self.destination = destination
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.borderWidth = 1
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false

        icon.image = nativeSymbol(destination.symbolCandidates, pointSize: 18)
        icon.contentTintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = destination.title
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(icon)
        addSubview(label)
        iconLeadingConstraint = icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18)
        labelLeadingConstraint = label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 16)
        labelTrailingConstraint = label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),
            iconLeadingConstraint,
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            labelLeadingConstraint,
            labelTrailingConstraint,
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setCollapsed(_ collapsed: Bool) {
        label.isHidden = collapsed
        // Deactivate label horizontal constraints while collapsed so 76pt width never conflicts with label width.
        labelLeadingConstraint.isActive = !collapsed
        labelTrailingConstraint.isActive = !collapsed
        iconLeadingConstraint.constant = collapsed ? 14 : 18
    }

    private func refresh() {
        let fill: NSColor
        if isSelected { fill = NSColor(white: 1, alpha: 0.14) }
        else if isHovered { fill = NSColor(white: 1, alpha: 0.07) }
        else { fill = .clear }
        layer?.backgroundColor = fill.cgColor
        layer?.borderColor = (isSelected ? NativeTheme.glassBorder : NSColor.clear).cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class NativeSidebarView: GlassView {
    var onSelect: ((NativeDestination) -> Void)?

    var onSelectFilter: ((String?) -> Void)?

    private let stack = NSStackView()
    private let filterStack = NSStackView()
    private var rows: [SidebarRow] = []
    private var isCollapsed = false

    init() {
        super.init(cornerRadius: 24)
        translatesAutoresizingMaskIntoConstraints = false
        layer?.masksToBounds = true

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        for destination in NativeDestination.allCases {
            let row = SidebarRow(destination: destination)
            row.onClick = { [weak self] in self?.onSelect?(destination) }
            rows.append(row)
            stack.addArrangedSubview(row)
            row.leadingAnchor.constraint(equalTo: stack.leadingAnchor).isActive = true
            row.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        }

        filterStack.orientation = .vertical
        filterStack.alignment = .leading
        filterStack.spacing = 6
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterStack.isHidden = true
        addSubview(filterStack)

        NSLayoutConstraint.activate([
            filterStack.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 18),
            filterStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            filterStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setSelected(_ destination: NativeDestination?) {
        rows.forEach { $0.isSelected = ($0.destination == destination) }
    }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        rows.forEach { $0.setCollapsed(collapsed) }
        filterStack.isHidden = collapsed || filterStack.arrangedSubviews.isEmpty
    }

    func setFilters(_ groups: [NativeSearchFilterGroup], isFiltering: Bool) {
        filterStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        if !groups.isEmpty {
            let heading = NSTextField(labelWithString: "Filters")
            heading.font = .systemFont(ofSize: 13, weight: .bold)
            heading.textColor = .white
            filterStack.addArrangedSubview(heading)
        }

        for group in groups {
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.controlSize = .regular
            popup.target = self
            popup.action = #selector(filterChanged(_:))
            popup.translatesAutoresizingMaskIntoConstraints = false

            var selectedIndex = 0
            let hasSelection = group.filters.contains { $0.isSelected }
            if !hasSelection {
                popup.menu?.addItem(NSMenuItem(title: group.title, action: nil, keyEquivalent: ""))
            }
            for filter in group.filters {
                let item = NSMenuItem(title: filter.title, action: nil, keyEquivalent: "")
                // The selected option's params would switch it off, so picking it again does nothing.
                item.representedObject = filter.isSelected ? nil : filter.params
                popup.menu?.addItem(item)
                if filter.isSelected { selectedIndex = popup.numberOfItems - 1 }
            }
            popup.selectItem(at: selectedIndex)
            popup.toolTip = group.title
            filterStack.addArrangedSubview(popup)
            popup.widthAnchor.constraint(equalTo: filterStack.widthAnchor).isActive = true
        }

        if isFiltering && !groups.isEmpty {
            let clear = NSButton(title: "Clear filters", target: self, action: #selector(clearFilters))
            clear.bezelStyle = .rounded
            filterStack.addArrangedSubview(clear)
        }
        filterStack.isHidden = isCollapsed || filterStack.arrangedSubviews.isEmpty
    }

    @objc private func filterChanged(_ sender: NSPopUpButton) {
        guard let params = sender.selectedItem?.representedObject as? String else { return }
        onSelectFilter?(params)
    }

    @objc private func clearFilters() {
        onSelectFilter?(nil)
    }
}

// MARK: - Top bar

final class NativeTopBarView: NSView, NSTextFieldDelegate {
    var onToggleSidebar: (() -> Void)?
    var onLogoTap: (() -> Void)?
    var onSearch: ((String) -> Void)?
    var onAvatarTap: ((NSView) -> Void)?

    let searchField = NSTextField()
    private let logo = YouTubeLogoView()
    private let pill = GlassView(pill: true, fill: NSColor(white: 1, alpha: 0.09))
    private let avatar = NSButton()
    private let suggestionsView = SearchSuggestionsView()
    private var suggestWorkItem: DispatchWorkItem?
    private var suggestTask: URLSessionDataTask?
    private var suggestions: [String] = []
    private var selectedSuggestionIndex: Int = -1

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let menuButton = NativeIconButton(symbols: ["line.3.horizontal"], pointSize: 19,
                                          target: self, action: #selector(menuTapped))
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.onClick = { [weak self] in self?.onLogoTap?() }

        // Search pill
        pill.translatesAutoresizingMaskIntoConstraints = false

        let magnifier = NativeIconButton(symbols: ["magnifyingglass"], pointSize: 15,
                                         target: self, action: #selector(submitTapped))
        magnifier.contentTintColor = NativeTheme.textSecondary

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 14.5)
        searchField.textColor = .white
        searchField.lineBreakMode = .byClipping
        searchField.usesSingleLineMode = true
        searchField.cell?.isScrollable = true
        searchField.placeholderAttributedString = NSAttributedString(
            string: "Search",
            attributes: [.foregroundColor: NSColor(white: 1, alpha: 0.5), .font: NSFont.systemFont(ofSize: 14.5)]
        )
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(submitTapped)

        pill.addSubview(searchField)
        pill.addSubview(magnifier)

        // Avatar
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.isBordered = false
        avatar.imagePosition = .imageOnly
        avatar.image = nativeSymbol(["person.fill"], pointSize: 15)
        avatar.contentTintColor = NSColor(white: 1, alpha: 0.85)
        avatar.wantsLayer = true
        avatar.layer?.backgroundColor = NSColor.black.cgColor
        avatar.layer?.cornerRadius = 20
        avatar.layer?.masksToBounds = true
        avatar.layer?.borderWidth = 1
        avatar.layer?.borderColor = NativeTheme.glassBorder.cgColor
        avatar.target = self
        avatar.action = #selector(avatarTapped)

        [menuButton, logo, pill, avatar].forEach { addSubview($0) }

        let centered = pill.centerXAnchor.constraint(equalTo: centerXAnchor)
        centered.priority = .defaultHigh
        let preferredWidth = pill.widthAnchor.constraint(equalToConstant: 640)
        preferredWidth.priority = NSLayoutConstraint.Priority(700)

        NSLayoutConstraint.activate([
            menuButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            menuButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: 36),
            menuButton.heightAnchor.constraint(equalToConstant: 36),

            logo.leadingAnchor.constraint(equalTo: menuButton.trailingAnchor, constant: 18),
            logo.centerYAnchor.constraint(equalTo: centerYAnchor),
            logo.widthAnchor.constraint(equalToConstant: 112),
            logo.heightAnchor.constraint(equalToConstant: 30),

            avatar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            avatar.centerYAnchor.constraint(equalTo: centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 40),
            avatar.heightAnchor.constraint(equalToConstant: 40),

            pill.centerYAnchor.constraint(equalTo: centerYAnchor),
            pill.heightAnchor.constraint(equalToConstant: 42),
            pill.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            pill.leadingAnchor.constraint(greaterThanOrEqualTo: logo.trailingAnchor, constant: 24),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: avatar.leadingAnchor, constant: -24),
            centered,
            preferredWidth,

            searchField.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 20),
            searchField.trailingAnchor.constraint(equalTo: magnifier.leadingAnchor, constant: -8),
            searchField.centerYAnchor.constraint(equalTo: pill.centerYAnchor),

            magnifier.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -14),
            magnifier.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            magnifier.widthAnchor.constraint(equalToConstant: 28),
            magnifier.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var suggestionsQuery: String = ""
    var isSearchFieldFocused: Bool { searchField.currentEditor() != nil }

    func setQuery(_ text: String) {
        suggestWorkItem?.cancel()
        suggestTask?.cancel()
        if searchField.stringValue != text {
            suggestions = []
        }
        searchField.stringValue = text
        hideSuggestions()
    }

    func setPremium(_ isPremium: Bool) {
        logo.isPremium = isPremium
    }

    func setAvatarImage(_ image: NSImage?) {
        if let image {
            avatar.imageScaling = .scaleProportionallyUpOrDown
            avatar.contentTintColor = nil
            avatar.image = image
        } else {
            avatar.imageScaling = .scaleProportionallyDown
            avatar.contentTintColor = NSColor(white: 1, alpha: 0.85)
            avatar.image = nativeSymbol(["person.fill"], pointSize: 15)
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        mountSuggestionsViewIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        mountSuggestionsViewIfNeeded()
    }

    private func mountSuggestionsViewIfNeeded() {
        // Mount in window.contentView when available so suggestions float above both
        // NativeShellView (browse/local player) and the sibling YouTubeWebView.
        guard let targetHost = window?.contentView ?? superview else { return }
        if suggestionsView.superview === targetHost {
            bringSuggestionsToFront()
            return
        }
        suggestionsView.removeFromSuperview()
        suggestionsView.translatesAutoresizingMaskIntoConstraints = false
        suggestionsView.isHidden = true
        suggestionsView.wantsLayer = true
        suggestionsView.layer?.zPosition = 999
        suggestionsView.onSelect = { [weak self] query in
            guard let self else { return }
            self.suggestWorkItem?.cancel()
            self.suggestTask?.cancel()
            self.searchField.stringValue = query
            self.hideSuggestions()
            self.window?.makeFirstResponder(self.superview)
            self.onSearch?(query)
        }
        if let header = targetHost.subviews.first(where: { $0 is MooziacHeaderBarView }) {
            targetHost.addSubview(suggestionsView, positioned: .below, relativeTo: header)
        } else {
            targetHost.addSubview(suggestionsView)
        }
        NSLayoutConstraint.activate([
            suggestionsView.topAnchor.constraint(equalTo: pill.bottomAnchor, constant: 8),
            suggestionsView.leadingAnchor.constraint(equalTo: pill.leadingAnchor),
            suggestionsView.trailingAnchor.constraint(equalTo: pill.trailingAnchor)
        ])
    }

    private func bringSuggestionsToFront() {
        guard let host = suggestionsView.superview else { return }
        // Keep suggestions above NativeShellView and YouTubeWebView, below MooziacHeaderBarView.
        host.sortSubviews({ viewA, viewB, ctx in
            let suggestions = Unmanaged<NSView>.fromOpaque(ctx!).takeUnretainedValue()
            let aIsHeader = viewA is MooziacHeaderBarView
            let bIsHeader = viewB is MooziacHeaderBarView
            if aIsHeader != bIsHeader { return aIsHeader ? .orderedDescending : .orderedAscending }
            if viewA === suggestions { return .orderedDescending }
            if viewB === suggestions { return .orderedAscending }
            return .orderedSame
        }, context: Unmanaged.passUnretained(suggestionsView).toOpaque())
    }

    private func showSuggestions() {
        mountSuggestionsViewIfNeeded()
        guard !isHidden, window != nil else { return }
        bringSuggestionsToFront()
        suggestionsView.isHidden = false
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        (obj.userInfo?["NSFieldEditor"] as? NSTextView)?.insertionPointColor = .white
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if !suggestions.isEmpty && suggestionsQuery == q {
            showSuggestions()
        } else {
            fetchSuggestions(for: q)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        suggestWorkItem?.cancel()
        suggestTask?.cancel()
        selectedSuggestionIndex = -1
        guard !query.isEmpty else {
            suggestions = []
            suggestionsQuery = ""
            hideSuggestions()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.fetchSuggestions(for: query)
        }
        suggestWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.searchField.currentEditor() == nil else { return }
            self.hideSuggestions()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            guard !suggestions.isEmpty else { return false }
            showSuggestions()
            selectedSuggestionIndex = min(suggestions.count - 1, selectedSuggestionIndex + 1)
            suggestionsView.setHighlighted(index: selectedSuggestionIndex)
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            guard !suggestions.isEmpty else { return false }
            selectedSuggestionIndex = max(-1, selectedSuggestionIndex - 1)
            suggestionsView.setHighlighted(index: selectedSuggestionIndex)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if !suggestionsView.isHidden {
                hideSuggestions()
                return true
            }
            return false
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if selectedSuggestionIndex >= 0 && selectedSuggestionIndex < suggestions.count {
                let picked = suggestions[selectedSuggestionIndex]
                suggestWorkItem?.cancel()
                suggestTask?.cancel()
                searchField.stringValue = picked
                hideSuggestions()
                window?.makeFirstResponder(superview)
                onSearch?(picked)
                return true
            }
            hideSuggestions()
            submitTapped()
            return true
        }
        return false
    }

    private func fetchSuggestions(for query: String) {
        var comps = URLComponents(string: "https://suggestqueries.google.com/complete/search")
        comps?.queryItems = [
            URLQueryItem(name: "client", value: "firefox"),
            URLQueryItem(name: "ds", value: "yt"),
            URLQueryItem(name: "ie", value: "utf-8"),
            URLQueryItem(name: "oe", value: "utf-8"),
            URLQueryItem(name: "q", value: query)
        ]
        guard let url = comps?.url else { return }
        suggestTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data,
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  arr.count >= 2,
                  let list = arr[1] as? [String] else { return }
            let trimmed = Array(list.prefix(8))
            DispatchQueue.main.async {
                guard let self, !self.isHidden, self.window != nil,
                      self.searchField.currentEditor() != nil else { return }
                let current = self.searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !current.isEmpty, current == query else {
                    if current.isEmpty { self.hideSuggestions() }
                    return
                }
                self.suggestions = trimmed
                self.suggestionsQuery = query
                self.selectedSuggestionIndex = -1
                if trimmed.isEmpty {
                    self.hideSuggestions()
                } else {
                    self.suggestionsView.configure(items: trimmed)
                    self.showSuggestions()
                }
            }
        }
        suggestTask?.resume()
    }

    func hideSuggestions() {
        suggestionsView.isHidden = true
        selectedSuggestionIndex = -1
    }

    @objc private func menuTapped() { onToggleSidebar?() }
    @objc private func avatarTapped() { onAvatarTap?(avatar) }

    @objc private func submitTapped() {
        suggestWorkItem?.cancel()
        suggestTask?.cancel()
        hideSuggestions()
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        window?.makeFirstResponder(superview)
        onSearch?(query)
    }
}

// MARK: - Search suggestions dropdown

private final class SearchSuggestionRow: NSView {
    var onClick: (() -> Void)?
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    var isHighlighted = false { didSet { refresh() } }
    private var isHovered = false { didSet { refresh() } }

    init(text: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        translatesAutoresizingMaskIntoConstraints = false

        icon.image = nativeSymbol(["magnifyingglass"], pointSize: 13)
        icon.contentTintColor = NativeTheme.textSecondary
        icon.translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = text
        label.font = .systemFont(ofSize: 13.5, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(icon)
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func refresh() {
        let active = isHighlighted || isHovered
        layer?.backgroundColor = (active ? NSColor(white: 1, alpha: 0.14) : NSColor.clear).cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class SearchSuggestionsView: GlassView {
    var onSelect: ((String) -> Void)?
    private let stack = NSStackView()
    private var rows: [SearchSuggestionRow] = []

    init() {
        super.init(cornerRadius: 18, fill: NSColor(white: 0.12, alpha: 0.94))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(items: [String]) {
        rows.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        for item in items {
            let row = SearchSuggestionRow(text: item)
            row.onClick = { [weak self] in self?.onSelect?(item) }
            rows.append(row)
            stack.addArrangedSubview(row)
            row.leadingAnchor.constraint(equalTo: stack.leadingAnchor).isActive = true
            row.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        }
    }

    func setHighlighted(index: Int) {
        for (i, row) in rows.enumerated() {
            row.isHighlighted = (i == index)
        }
    }
}

// MARK: - Filter chips

final class ChipView: NSView {
    let chip: NativeChip
    var onClick: (() -> Void)?
    var isActive = false { didSet { refresh() } }

    private let label = NSTextField(labelWithString: "")
    private var isHovered = false { didSet { refresh() } }

    init(chip: NativeChip) {
        self.chip = chip
        super.init(frame: .zero)
        wantsLayer = true
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = chip.title
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 40),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    private func refresh() {
        if isActive {
            layer?.backgroundColor = NativeTheme.textPrimary.cgColor
            layer?.borderColor = NativeTheme.textPrimary.cgColor
            label.textColor = (NativeTheme.textPrimary == .white) ? NSColor(white: 0.08, alpha: 1) : .white
        } else {
            layer?.backgroundColor = (isHovered ? NativeTheme.glassStrongFill : NativeTheme.glassFill).cgColor
            layer?.borderColor = NativeTheme.glassBorder.cgColor
            label.textColor = NativeTheme.textPrimary
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// Horizontally scrolling row of chips; used as the collection view's section header.
final class ChipHeaderView: NSView, NSCollectionViewElement {
    static let identifier = NSUserInterfaceItemIdentifier("ChipHeaderView")

    var onSelect: ((NativeChip) -> Void)?

    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private var chipViews: [ChipView] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.contentView.drawsBackground = false

        stack.orientation = .horizontal
        stack.spacing = 12
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        scroll.documentView = stack
        addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.centerYAnchor.constraint(equalTo: centerYAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 44),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.heightAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(chips: [NativeChip], selectedTitle: String?) {
        chipViews.forEach { $0.removeFromSuperview() }
        chipViews.removeAll()

        let active = selectedTitle ?? chips.first?.title
        for chip in chips {
            let view = ChipView(chip: chip)
            view.isActive = (chip.title == active)
            view.onClick = { [weak self] in self?.onSelect?(chip) }
            chipViews.append(view)
            stack.addArrangedSubview(view)
        }
    }
}
