import AppKit

// MARK: - Model

/// One row of the "Up Next" library tab.
/// `sourceIndex` is the position in the engine's own list (YouTube Music queue,
/// autoplay suggestions, or the native offline queue) and is what playback actions use.
struct UpNextEntry: Equatable {
    enum Kind { case queue, bridge, bridgeQueued, autoplay, offline, jam }

    var id: String
    var kind: Kind
    var sourceIndex: Int
    var title: String
    var artist: String
    var duration: String
    var videoId: String
    var isCurrent: Bool
    var track: LocalTrack?
    var addedBy: String? = nil

    /// Only upcoming queue / offline / jam songs can be removed or reordered.
    var canModify: Bool { kind != .autoplay && !isCurrent }
}

// MARK: - Loading & Refresh

extension DynamicIslandPlayerView {

    var isUpNextVisible: Bool {
        return isSettingsExpanded
            && activeSettingsMode == .playlist
            && activeLibraryTab == .upNext
            && playlistDetailMode == nil
    }

    var isListenAlongVisible: Bool {
        return isSettingsExpanded
            && activeSettingsMode == .playlist
            && activeLibraryTab == .listenAlong
            && playlistDetailMode == nil
    }

    /// Fetches the current queue from whichever engine is active and refreshes the tab if it changed.
    /// - Parameters:
    ///   - force: rebuild the rows even if nothing changed.
    ///   - preserveScroll: keep the scroll position (used for background refreshes).
    ///   - delay: wait before reading (lets YouTube Music finish a queue edit).
    ///   - completion: called with whatever was read, even if a newer refresh superseded the UI update.
    func reloadUpNext(force: Bool = false,
                      preserveScroll: Bool = true,
                      delay: TimeInterval = 0,
                      completion: (([UpNextEntry]) -> Void)? = nil) {
        upNextLoadToken += 1
        let token = upNextLoadToken
        let run: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.loadUpNextEntries { entries in
                if token == self.upNextLoadToken, self.isUpNextVisible {
                    self.applyUpNext(entries: entries, force: force, preserveScroll: preserveScroll)
                }
                completion?(entries)
            }
        }
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: run)
        } else {
            run()
        }
    }

    private func loadUpNextEntries(completion: @escaping ([UpNextEntry]) -> Void) {
        if NowPlayingManager.shared.engineMode == .offline {
            let entries = offlineUpNextEntries()
            DispatchQueue.main.async { completion(entries) }
            return
        }
        let bridge = BridgePlayerEngine.shared
        if bridge.activeStream != nil || bridge.nextUpTrack != nil {
            let entries = Self.bridgeUpNextEntries()
            DispatchQueue.main.async { completion(entries) }
            return
        }
        NowPlayingManager.shared.fetchUpNextSnapshot { snapshot in
            var entries = DynamicIslandPlayerView.makeUpNextEntries(from: snapshot)
            if entries.isEmpty {
                NSLog("[UpNext] YouTube Music returned no queue items; showing the playing song only")
                entries = DynamicIslandPlayerView.playingSongOnlyEntries()
            }
            completion(entries)
        }
    }

    private static func bridgeUpNextEntries() -> [UpNextEntry] {
        let bridge = BridgePlayerEngine.shared
        var result: [UpNextEntry] = []
        let state = NowPlayingManager.shared.currentState
        let curTitle = (bridge.activeStream?.matchedTitle.isEmpty == false ? bridge.activeStream!.matchedTitle : (bridge.activeQuery?.title ?? state.title))
        let curArtist = (bridge.activeStream?.matchedArtist.isEmpty == false ? bridge.activeStream!.matchedArtist : (bridge.activeQuery?.artist ?? state.artist))
        let curVid = bridge.activeQuery?.videoId ?? state.videoId
        if !curTitle.isEmpty && curTitle != "Not Playing" {
            let curDur = bridge.duration > 0 ? formatUpNextDuration(bridge.duration) : ""
            result.append(UpNextEntry(
                id: "bc-\(curVid)",
                kind: .bridge,
                sourceIndex: -1,
                title: curTitle,
                artist: curArtist,
                duration: curDur,
                videoId: curVid,
                isCurrent: true,
                track: nil
            ))
        }
        let userItems = bridge.userQueue
        for (idx, q) in userItems.enumerated() {
            result.append(UpNextEntry(
                id: "bu-\(idx)-\(q.videoId)-\(q.title)",
                kind: .bridgeQueued,
                sourceIndex: idx,
                title: q.title,
                artist: q.artist,
                duration: q.durationSec > 0 ? formatUpNextDuration(q.durationSec) : "",
                videoId: q.videoId,
                isCurrent: false,
                track: nil
            ))
        }
        let radioOffset = userItems.count
        for (idx, q) in bridge.upNextQueue.enumerated() {
            result.append(UpNextEntry(
                id: "br-\(idx)-\(q.videoId)",
                kind: .bridge,
                sourceIndex: radioOffset + idx,
                title: q.title,
                artist: q.artist,
                duration: q.durationSec > 0 ? formatUpNextDuration(q.durationSec) : "",
                videoId: q.videoId,
                isCurrent: false,
                track: nil
            ))
        }
        return result
    }

    private func jamUpNextEntries() -> [UpNextEntry] {
        var result: [UpNextEntry] = []
        if let queue = ListenTogetherManager.shared.roomState?.queue {
            for (idx, q) in queue.enumerated() {
                result.append(UpNextEntry(
                    id: "jq-\(idx)-\(q.videoId)",
                    kind: .jam,
                    sourceIndex: idx,
                    title: q.title,
                    artist: q.artist,
                    duration: DynamicIslandPlayerView.formatUpNextDuration(q.duration),
                    videoId: q.videoId,
                    isCurrent: false,
                    track: nil,
                    addedBy: q.addedBy
                ))
            }
        }
        return result
    }

    /// Used when the queue can't be read yet, so the tab is never blank while a song is playing.
    private static func playingSongOnlyEntries() -> [UpNextEntry] {
        let state = NowPlayingManager.shared.currentState
        guard !state.title.isEmpty, state.title != "Not Playing" else { return [] }
        return [UpNextEntry(id: "c0", kind: .queue, sourceIndex: 0, title: state.title, artist: state.artist,
                            duration: "", videoId: "", isCurrent: true, track: nil)]
    }

    private static func makeUpNextEntries(from snapshot: NowPlayingManager.UpNextSnapshot) -> [UpNextEntry] {
        var result: [UpNextEntry] = []
        let items = snapshot.items
        var currentPos = items.firstIndex(where: { $0.isSelected })
        if currentPos == nil {
            // The page didn't mark a selected row: match the playing song by title instead.
            let playing = NowPlayingManager.shared.currentState.title.lowercased()
            if !playing.isEmpty {
                currentPos = items.firstIndex(where: { $0.title.lowercased() == playing })
            }
        }
        let startPos = currentPos ?? 0

        if !items.isEmpty {
            for pos in startPos..<items.count {
                let item = items[pos]
                result.append(UpNextEntry(
                    id: "q\(item.index)",
                    kind: .queue,
                    sourceIndex: item.index,
                    title: item.title,
                    artist: item.artist,
                    duration: item.duration,
                    videoId: item.videoId,
                    isCurrent: (pos == currentPos),
                    track: nil
                ))
            }
        }

        // Nothing queued after the current song: show YouTube Music's autoplay suggestions instead.
        let upcomingCount = result.filter { !$0.isCurrent }.count
        if upcomingCount == 0 {
            for item in snapshot.automixItems {
                result.append(UpNextEntry(
                    id: "a\(item.index)",
                    kind: .autoplay,
                    sourceIndex: item.index,
                    title: item.title,
                    artist: item.artist,
                    duration: "",
                    videoId: "",
                    isCurrent: false,
                    track: nil
                ))
            }
        }
        return result
    }

    private func offlineUpNextEntries() -> [UpNextEntry] {
        let player = NativeAudioPlayer.shared
        let list = player.isShuffleActive ? player.shuffledQueue : player.currentQueue
        guard !list.isEmpty else { return [] }
        let current = player.currentIndex
        let start = (current >= 0 && current < list.count) ? current : 0
        var result: [UpNextEntry] = []
        for idx in start..<list.count {
            let t = list[idx]
            result.append(UpNextEntry(
                id: "o\(idx)",
                kind: .offline,
                sourceIndex: idx,
                title: t.title,
                artist: t.artist,
                duration: DynamicIslandPlayerView.formatUpNextDuration(t.duration),
                videoId: t.ytVideoId ?? "",
                isCurrent: (idx == current),
                track: t
            ))
        }
        return result
    }

    private static func formatUpNextDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func applyUpNext(entries: [UpNextEntry], force: Bool, preserveScroll: Bool) {
        let signature = entries.map { "\($0.id)|\($0.videoId)|\($0.title)|\($0.isCurrent)" }.joined(separator: "§")
        // Never rebuild the list under the user's finger while they are dragging a row.
        if playlistIsReordering { return }
        if !force && signature == upNextRenderedSignature { return }
        upNextRenderedSignature = signature
        upNextEntries = entries

        let savedY = playlistScrollView?.contentView.bounds.origin.y ?? 0
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
        if preserveScroll, savedY > 0, let scroll = playlistScrollView {
            let estimatedHeight = CGFloat(entries.count) * 49 + 46
            let maxY = max(0, estimatedHeight - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(savedY, maxY)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    // MARK: Polling

    func startUpNextPolling() {
        stopUpNextPolling()
        let timer = Timer(timeInterval: 3.0, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            if self.isUpNextVisible {
                if !self.isJamSetupExpanded && !self.isJamCreatingRoom {
                    self.reloadUpNext()
                }
            } else {
                self.stopUpNextPolling()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        upNextTimer = timer
    }

    func stopUpNextPolling() {
        upNextTimer?.invalidate()
        upNextTimer = nil
    }

    /// Called whenever the tab is drawn: makes sure the list is live (polling) while it is on screen.
    func ensureUpNextLive() {
        guard isUpNextVisible, upNextTimer == nil else { return }
        startUpNextPolling()
        reloadUpNext(force: false)
    }

    // MARK: Row building (used by refreshPlaylistsSection)

    func upNextRowBuilders(query: String, tone: SettingsTone) -> (builders: [() -> NSView], ids: [String], empty: String?) {
        var entries = upNextEntries
        if !query.isEmpty {
            entries = entries.filter { $0.title.lowercased().contains(query) || $0.artist.lowercased().contains(query) }
        }
        if entries.isEmpty {
            if !query.isEmpty { return ([], [], "No matching songs in Up Next") }
            let offline = NowPlayingManager.shared.engineMode == .offline
            let text = offline
                ? "Nothing queued. Play a downloaded song and the songs after it show here."
                : "Nothing in Up Next yet. Play a song and what plays next shows here."
            return ([], [], text)
        }
        let ids = entries.map { "upnext-\($0.id)" }
        let builders: [() -> NSView] = entries.map { entry in
            { [weak self] in self?.makeUpNextRow(entry: entry, tone: tone) ?? NSView() }
        }
        return (builders, ids, nil)
    }

    func upNextHeaderText(query: String) -> String {
        if !query.isEmpty { return "SEARCH RESULTS" }
        let upcoming = upNextEntries.filter { !$0.isCurrent }
        if upNextEntries.contains(where: { $0.kind == .autoplay }) { return "UP NEXT · AUTOPLAY SUGGESTIONS" }
        if upcoming.isEmpty {
            return upNextEntries.first?.id == "c0" ? "UP NEXT · QUEUE NOT LOADED YET" : "UP NEXT"
        }
        return "UP NEXT · \(upcoming.count) SONG\(upcoming.count == 1 ? "" : "S")"
    }

    func rebuildLoungePinnedHeader(tone: SettingsTone) {
        let wasEditingSearch = (jamQueueSearchField?.currentEditor() != nil)
        let savedCursor = jamQueueSearchField?.currentEditor()?.selectedRange
        loungePinnedHeaderStack.arrangedSubviews.forEach { view in
            loungePinnedHeaderStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let manager = ListenTogetherManager.shared
        var pinned: [NSView] = []
        if manager.isInRoom {
            pinned.append(makeJamRoomBannerView(tone: tone))
            if manager.isHost, let pending = manager.roomState?.pendingRequests, !pending.isEmpty {
                for req in pending {
                    pinned.append(makeJamPendingRequestRow(req: req, tone: tone))
                }
            }
            if manager.roomState != nil {
                let participants = manager.roomState?.participants ?? []
                if !participants.isEmpty {
                    pinned.append(makeJamListenerChipsRow(participants: participants, tone: tone))
                }
                pinned.append(makeJamQueueSearchBar(tone: tone))
            }
        } else if isJamCreatingRoom {
            pinned.append(makeJamLoadingBannerView(tone: tone))
        } else if !manager.hasAcceptedPrivacyNotice {
            pinned.append(makeJamPrivacyNoticeCardView(tone: tone))
        } else {
            pinned.append(makeJamSetupCardView(tone: tone))
        }
        for v in pinned {
            loungePinnedHeaderStack.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: loungePinnedHeaderStack.widthAnchor).isActive = true
        }
        if wasEditingSearch, let field = jamQueueSearchField {
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field else { return }
                self.window?.makeFirstResponder(field)
                if let range = savedCursor {
                    field.currentEditor()?.selectedRange = range
                }
            }
        }
    }

    func listenAlongRowBuilders(query: String, tone: SettingsTone) -> (builders: [() -> NSView], ids: [String], empty: String?) {
        let manager = ListenTogetherManager.shared
        let inJam = manager.isInRoom
        var ids: [String] = []
        var builders: [() -> NSView] = []
        if inJam {
            if manager.roomState != nil {
                let trimmedSearch = jamQueueSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedSearch.isEmpty && !jamQueueSearchResults.isEmpty {
                    let topResults = Array(jamQueueSearchResults.prefix(6))
                    for track in topResults {
                        ids.append("jam-sr-\(track.videoId)")
                        builders.append { [weak self] in self?.makeJamSearchQueueResultRow(track: track, tone: tone) ?? NSView() }
                    }
                }
            }
            var entries = jamUpNextEntries()
            if !query.isEmpty {
                entries = entries.filter { $0.title.lowercased().contains(query) || $0.artist.lowercased().contains(query) }
            }
            if entries.isEmpty {
                if manager.roomState != nil {
                    ids.append("jam-empty")
                    builders.append { [weak self] in self?.makeJamEmptyQueueCard(query: query, tone: tone) ?? NSView() }
                }
                return (builders, ids, nil)
            }
            ids.append(contentsOf: entries.map { "jam-\($0.id)" })
            builders.append(contentsOf: entries.enumerated().map { idx, entry in
                { [weak self] in self?.makeJamQueuedNameRow(index: idx + 1, entry: entry, tone: tone) ?? NSView() }
            })
            return (builders, ids, nil)
        }
        return ([], [], nil)
    }

    func listenAlongHeaderText(query: String) -> String {
        if !query.isEmpty { return "SEARCH RESULTS" }
        if ListenTogetherManager.shared.isInRoom {
            let count = jamUpNextEntries().filter { !$0.isCurrent }.count
            return count > 0 ? "LISTEN ALONG · \(count) QUEUED" : "LISTEN ALONG"
        }
        return "LISTEN ALONG"
    }

    private func makeJamRoomBannerView(tone: SettingsTone) -> NSView {
        let manager = ListenTogetherManager.shared
        let code = manager.connectionState.activeCode ?? manager.roomState?.code ?? "------"
        let participants = manager.roomState?.participants ?? []
        let listenerCount = max(1, participants.count)
        let accent = settingsAccentColor(tone: tone)

        let card = NSView()
        card.identifier = NSUserInterfaceItemIdentifier("jam-banner")
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = accent.withAlphaComponent(0.45).cgColor
        card.layer?.backgroundColor = accent.withAlphaComponent(tone == .light ? 0.12 : 0.14).cgColor

        let titleText = "Room \(code) · \(listenerCount) listening"
        let titleLbl = NSTextField(labelWithString: titleText)
        titleLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .bold)
        titleLbl.textColor = accent
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isEditable = false
        titleLbl.isSelectable = false
        titleLbl.toolTip = "Click to copy room code \(code)"
        titleLbl.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(handleJamCopyCodeTapped)))

        let names = participants.map { $0.displayName }.filter { !$0.isEmpty }
        let subtitleText: String
        switch manager.connectionState {
        case .connecting:
            subtitleText = (manager.roomState == nil) ? "Waiting for host approval…" : "Connecting to Jam Room…"
        case .reconnecting:
            subtitleText = "Reconnecting…"
        case .failed(let msg):
            subtitleText = msg
        default:
            if names.isEmpty {
                subtitleText = "Anyone in the room can control & queue"
            } else if names.count > 3 {
                subtitleText = "\(names.prefix(3).joined(separator: ", ")) +\(names.count - 3) more · View all"
            } else {
                subtitleText = names.joined(separator: ", ")
            }
        }

        let subLbl = NSTextField(labelWithString: subtitleText)
        subLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        subLbl.textColor = tone.secondaryText
        subLbl.lineBreakMode = .byTruncatingTail
        subLbl.isEditable = false
        subLbl.isSelectable = false
        if !participants.isEmpty && (names.count > 3 || manager.isHost) {
            let click = NSClickGestureRecognizer(target: self, action: #selector(handleJamParticipantsViewAllTapped(_:)))
            subLbl.addGestureRecognizer(click)
            subLbl.toolTip = manager.isHost ? "Click to manage listeners" : "Click to view all \(names.count) listeners"
        }

        let textCol = NSStackView(views: [titleLbl, subLbl])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1
        textCol.translatesAutoresizingMaskIntoConstraints = false

        func makeCleanIconBtn(symbol: String, tint: NSColor, toolTip: String, action: Selector, pointSize: CGFloat = 12.5) -> NSButton {
            let btn = NSButton()
            let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?.withSymbolConfiguration(cfg)
            btn.imagePosition = .imageOnly
            btn.bezelStyle = .inline
            btn.isBordered = false
            btn.contentTintColor = tint
            btn.toolTip = toolTip
            btn.target = self
            btn.action = action
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.setContentHuggingPriority(.required, for: .horizontal)
            return btn
        }

        let isQueueOnly = manager.isQueueOnlyMode
        let queueOnlyTint = isQueueOnly ? NSColor.systemOrange : accent
        let queueOnlyBtn = makeCleanIconBtn(
            symbol: isQueueOnly ? "list.bullet.circle.fill" : "list.bullet.circle",
            tint: queueOnlyTint,
            toolTip: isQueueOnly ? "Queue-Only ON (only Host controls playback)" : "Queue-Only OFF (anyone can control playback)",
            action: #selector(handleJamQueueOnlyTapped)
        )

        let isLocked = manager.roomState?.isLocked ?? false
        let lockTint = isLocked ? NSColor.systemOrange : accent
        let lockBtn = makeCleanIconBtn(
            symbol: isLocked ? "lock.fill" : "lock.open.fill",
            tint: lockTint,
            toolTip: isLocked ? "Unlock Room (allow new joins)" : "Lock Room (block new joins)",
            action: #selector(handleJamLockTapped)
        )

        let syncBtn = makeCleanIconBtn(
            symbol: "arrow.triangle.2.circlepath",
            tint: accent,
            toolTip: "Re-sync playback with room",
            action: #selector(handleJamSyncTapped)
        )

        let shareBtn = makeCleanIconBtn(
            symbol: "square.and.arrow.up",
            tint: accent,
            toolTip: "Share room invite link",
            action: #selector(handleJamShareInviteTapped(_:))
        )

        let leaveBtn = makeCleanIconBtn(
            symbol: "rectangle.portrait.and.arrow.right",
            tint: NSColor.systemRed,
            toolTip: "Leave Jam Room",
            action: #selector(handleJamLeaveTapped)
        )

        var actionBtns: [NSButton] = []
        if manager.isHost {
            actionBtns.append(queueOnlyBtn)
            actionBtns.append(lockBtn)
        }
        actionBtns.append(syncBtn)
        actionBtns.append(shareBtn)
        actionBtns.append(leaveBtn)

        let actionsStack = NSStackView(views: actionBtns)
        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 8
        actionsStack.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(textCol)
        card.addSubview(actionsStack)

        NSLayoutConstraint.activate([
            card.heightAnchor.constraint(equalToConstant: 48),

            textCol.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            textCol.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            textCol.trailingAnchor.constraint(lessThanOrEqualTo: actionsStack.leadingAnchor, constant: -10),

            actionsStack.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            actionsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12)
        ])

        for btn in actionBtns {
            NSLayoutConstraint.activate([
                btn.widthAnchor.constraint(equalToConstant: 20),
                btn.heightAnchor.constraint(equalToConstant: 20)
            ])
        }
        return card
    }

    func setupLoungeFooterBar(in subView: NSView) {
        loungeFooterBar.translatesAutoresizingMaskIntoConstraints = false
        loungeFooterBar.wantsLayer = true
        loungeFooterBar.layer?.cornerRadius = 11
        loungeFooterBar.layer?.borderWidth = 0.75
        loungeFooterBar.isHidden = true

        loungeFooterStack.orientation = .horizontal
        loungeFooterStack.alignment = .centerY
        loungeFooterStack.distribution = .fillEqually
        loungeFooterStack.spacing = 2
        loungeFooterStack.translatesAutoresizingMaskIntoConstraints = false

        let emojis = ["👍", "👎", "❤️", "✨", "🔥", "💃", "🙈", "😢"]
        for emoji in emojis {
            let btn = NSButton(title: emoji, target: self, action: #selector(handleJamReactionTapped(_:)))
            btn.identifier = NSUserInterfaceItemIdentifier("emoji:\(emoji)")
            btn.bezelStyle = .inline
            btn.isBordered = false
            btn.font = NSFont.systemFont(ofSize: 13.5)
            btn.toolTip = "Send \(emoji)"
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
            loungeFooterStack.addArrangedSubview(btn)
        }

        let skipBtn = NSButton(title: "⏭ 0/1", target: self, action: #selector(handleJamVoteSkipTapped))
        skipBtn.bezelStyle = .inline
        skipBtn.isBordered = false
        skipBtn.wantsLayer = true
        skipBtn.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        skipBtn.layer?.cornerRadius = 8
        skipBtn.translatesAutoresizingMaskIntoConstraints = false
        loungeFooterSkipButton = skipBtn

        loungeFooterBar.addSubview(loungeFooterStack)
        loungeFooterBar.addSubview(skipBtn)
        subView.addSubview(loungeFooterBar)

        NSLayoutConstraint.activate([
            loungeFooterBar.leadingAnchor.constraint(equalTo: subView.leadingAnchor),
            loungeFooterBar.trailingAnchor.constraint(equalTo: subView.trailingAnchor),
            loungeFooterBar.bottomAnchor.constraint(equalTo: subView.bottomAnchor, constant: -2),
            loungeFooterBar.heightAnchor.constraint(equalToConstant: 34),

            loungeFooterStack.leadingAnchor.constraint(equalTo: loungeFooterBar.leadingAnchor, constant: 6),
            loungeFooterStack.trailingAnchor.constraint(equalTo: skipBtn.leadingAnchor, constant: -6),
            loungeFooterStack.centerYAnchor.constraint(equalTo: loungeFooterBar.centerYAnchor),

            skipBtn.trailingAnchor.constraint(equalTo: loungeFooterBar.trailingAnchor, constant: -8),
            skipBtn.centerYAnchor.constraint(equalTo: loungeFooterBar.centerYAnchor),
            skipBtn.heightAnchor.constraint(equalToConstant: 22),
            skipBtn.widthAnchor.constraint(equalToConstant: 52)
        ])

        let lobbyUtility = makeUtilityLinksBar()
        let lobbyBar = lobbyUtility.container
        lobbyBar.isHidden = true
        loungeLobbyUtilityBar = lobbyBar
        loungeRateButton = lobbyUtility.rateButton
        loungeVersionLabel = lobbyUtility.versionLabel
        loungeSupportButton = lobbyUtility.supportButton
        subView.addSubview(lobbyBar)

        NSLayoutConstraint.activate([
            lobbyBar.leadingAnchor.constraint(equalTo: subView.leadingAnchor, constant: 8),
            lobbyBar.trailingAnchor.constraint(equalTo: subView.trailingAnchor, constant: -8),
            lobbyBar.bottomAnchor.constraint(equalTo: subView.bottomAnchor, constant: -2)
        ])
    }

    func updateLoungeFooterBarState() {
        loungeFooterBar.isHidden = true
        playlistScrollBottomToFooter?.isActive = false
        playlistScrollBottomToSubView?.isActive = true
        let manager = ListenTogetherManager.shared
        let showLobbyLinks = (activeLibraryTab == .listenAlong)
            && (playlistDetailMode == nil)
            && !playlistAddMode
            && !manager.isInRoom
            && !isJamCreatingRoom
            && manager.hasAcceptedPrivacyNotice
        loungeLobbyUtilityBar?.isHidden = !showLobbyLinks
    }

    private func styleLoungeInputField(_ field: NSTextField, placeholder: String, tone: SettingsTone) {
        let isLight = (tone == .light)
        field.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        field.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        field.textColor = isLight ? NSColor(red: 0.082, green: 0.082, blue: 0.082, alpha: 1.0) : tone.primaryText
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: isLight ? NSColor(white: 0.35, alpha: 0.90) : tone.secondaryText,
                .font: NSFont.systemFont(ofSize: 11, weight: .medium)
            ]
        )
    }

    private func makeJamQueueSearchBar(tone: SettingsTone) -> NSView {
        let accent = settingsAccentColor(tone: tone)
        let wrap = NSView()
        wrap.identifier = NSUserInterfaceItemIdentifier("jam-queue-search")
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.wantsLayer = true
        wrap.layer?.cornerRadius = 10
        wrap.layer?.borderWidth = 0.75
        wrap.layer?.borderColor = (tone == .light ? NSColor.black : NSColor.white).withAlphaComponent(0.14).cgColor
        wrap.layer?.backgroundColor = (tone == .light ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.24)).cgColor

        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = accent.withAlphaComponent(0.85)
        icon.translatesAutoresizingMaskIntoConstraints = false

        let field = NSTextField()
        field.stringValue = jamQueueSearchQuery
        styleLoungeInputField(field, placeholder: "Search songs or / for video…", tone: tone)
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        self.jamQueueSearchField = field

        let clearBtn = NSButton()
        let clearCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        clearBtn.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear")?.withSymbolConfiguration(clearCfg)
        clearBtn.imagePosition = .imageOnly
        clearBtn.bezelStyle = .inline
        clearBtn.isBordered = false
        clearBtn.contentTintColor = tone.secondaryText
        clearBtn.target = self
        clearBtn.action = #selector(handleJamQueueSearchClearTapped)
        clearBtn.isHidden = jamQueueSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        clearBtn.translatesAutoresizingMaskIntoConstraints = false

        wrap.addSubview(icon)
        wrap.addSubview(field)
        wrap.addSubview(clearBtn)

        NSLayoutConstraint.activate([
            wrap.heightAnchor.constraint(equalToConstant: 30),

            icon.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 9),
            icon.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 14),
            icon.heightAnchor.constraint(equalToConstant: 14),

            field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            field.trailingAnchor.constraint(equalTo: clearBtn.leadingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),

            clearBtn.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -7),
            clearBtn.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
            clearBtn.widthAnchor.constraint(equalToConstant: 16),
            clearBtn.heightAnchor.constraint(equalToConstant: 16)
        ])
        return wrap
    }

    private func makeJamSearchQueueResultRow(track: YTMClient.Track, tone: SettingsTone) -> NSView {
        let accent = settingsAccentColor(tone: tone)
        let row = NSView()
        row.identifier = NSUserInterfaceItemIdentifier("jam-sr-\(track.videoId)")
        row.translatesAutoresizingMaskIntoConstraints = false
        row.wantsLayer = true
        row.layer?.cornerRadius = 11
        row.layer?.borderWidth = 0.75
        row.layer?.borderColor = accent.withAlphaComponent(0.28).cgColor
        row.layer?.backgroundColor = accent.withAlphaComponent(tone == .light ? 0.08 : 0.10).cgColor

        let titleLbl = NSTextField(labelWithString: track.title)
        titleLbl.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        titleLbl.textColor = tone.primaryText
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isEditable = false
        titleLbl.isSelectable = false

        let artistLbl = NSTextField(labelWithString: track.artist.isEmpty ? "YouTube Music" : track.artist)
        artistLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        artistLbl.textColor = tone.secondaryText
        artistLbl.lineBreakMode = .byTruncatingTail
        artistLbl.isEditable = false
        artistLbl.isSelectable = false

        let textCol = NSStackView(views: [titleLbl, artistLbl])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1
        textCol.translatesAutoresizingMaskIntoConstraints = false

        let addBtn = NSButton()
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        addBtn.image = NSImage(systemSymbolName: "plus.circle.fill", accessibilityDescription: "Add to Queue")?.withSymbolConfiguration(cfg)
        addBtn.imagePosition = .imageOnly
        addBtn.bezelStyle = .inline
        addBtn.isBordered = false
        addBtn.contentTintColor = accent
        addBtn.toolTip = "Add to Lounge Queue"
        addBtn.target = self
        addBtn.action = #selector(handleJamQuickAddResultTapped(_:))
        addBtn.identifier = NSUserInterfaceItemIdentifier(track.videoId)
        addBtn.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(textCol)
        row.addSubview(addBtn)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 40),
            textCol.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 10),
            textCol.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            textCol.trailingAnchor.constraint(lessThanOrEqualTo: addBtn.leadingAnchor, constant: -8),

            addBtn.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -10),
            addBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            addBtn.widthAnchor.constraint(equalToConstant: 20),
            addBtn.heightAnchor.constraint(equalToConstant: 20)
        ])
        return row
    }

    func handleJamQueueSearchTextChanged(_ text: String) {
        jamQueueSearchQuery = text
        jamQueueSearchDebounce?.cancel()
        jamQueueSearchRequest?.cancel()
        let rawTrimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isVideoSearch = rawTrimmed.hasPrefix("/")
        let cleanQuery: String = {
            if rawTrimmed.hasPrefix("/video ") {
                return String(rawTrimmed.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if rawTrimmed.hasPrefix("/v ") {
                return String(rawTrimmed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if rawTrimmed.hasPrefix("/ ") {
                return String(rawTrimmed.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if rawTrimmed.hasPrefix("/") {
                return String(rawTrimmed.dropFirst(1)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return rawTrimmed
        }()
        guard !cleanQuery.isEmpty else {
            jamQueueSearchResults = []
            refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
            return
        }
        jamQueueSearchToken += 1
        let token = jamQueueSearchToken
        let filter: YTMClient.SearchFilter = isVideoSearch ? .videos : .songs
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.jamQueueSearchRequest = YTMClient.shared.searchTracks(query: cleanQuery, filter: filter) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, token == self.jamQueueSearchToken else { return }
                    self.jamQueueSearchRequest = nil
                    if case .success(let tracks) = result {
                        self.jamQueueSearchResults = tracks
                        if self.isListenAlongVisible {
                            let wasEditing = (self.jamQueueSearchField?.currentEditor() != nil)
                            self.refreshPlaylistsSection(filterQuery: self.playlistSearchField?.stringValue ?? "")
                            if wasEditing {
                                DispatchQueue.main.async { [weak self] in
                                    guard let self, let field = self.jamQueueSearchField else { return }
                                    self.window?.makeFirstResponder(field)
                                    let len = (field.stringValue as NSString).length
                                    field.currentEditor()?.selectedRange = NSRange(location: len, length: 0)
                                }
                            }
                        }
                    }
                }
            }
        }
        jamQueueSearchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
    }

    @objc func handleJamQueueSearchClearTapped() {
        jamQueueSearchQuery = ""
        jamQueueSearchResults = []
        jamQueueSearchField?.stringValue = ""
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
    }

    @objc func handleJamQuickAddResultTapped(_ sender: NSButton) {
        guard let vid = sender.identifier?.rawValue,
              let track = jamQueueSearchResults.first(where: { $0.videoId == vid }) else { return }
        let jamTrack = JamTrackInfo(
            videoId: track.videoId,
            title: track.title,
            artist: track.artist,
            artworkUrl: track.artworkUrl,
            duration: 0,
            addedBy: ListenTogetherManager.shared.preferredDisplayName
        )
        ListenTogetherManager.shared.enqueueTrack(jamTrack)
        showToastBanner(message: "🎧 Added \"\(track.title)\" to queue")
        jamQueueSearchQuery = ""
        jamQueueSearchResults = []
        jamQueueSearchField?.stringValue = ""
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
    }

    private func makeJamQueuedNameRow(index: Int, entry: UpNextEntry, tone: SettingsTone) -> NSView {
        let accent = settingsAccentColor(tone: tone)
        let row = NSView()
        row.identifier = NSUserInterfaceItemIdentifier("jam-\(entry.id)")
        row.translatesAutoresizingMaskIntoConstraints = false

        let numLbl = NSTextField(labelWithString: "\(index).")
        numLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        numLbl.textColor = accent
        numLbl.isEditable = false
        numLbl.isSelectable = false
        numLbl.translatesAutoresizingMaskIntoConstraints = false

        let metaParts = [entry.artist, entry.addedBy.map { "Added by \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }
        let lineText = metaParts.isEmpty ? entry.title : "\(entry.title) · \(metaParts.joined(separator: " · "))"
        let titleLbl = NSTextField(labelWithString: lineText)
        titleLbl.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        titleLbl.textColor = tone.primaryText
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isEditable = false
        titleLbl.isSelectable = false
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(numLbl)
        row.addSubview(titleLbl)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 24),
            numLbl.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 8),
            numLbl.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            numLbl.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),

            titleLbl.leadingAnchor.constraint(equalTo: numLbl.trailingAnchor, constant: 4),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -8),
            titleLbl.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        return row
    }

    private func makeJamListenerChipsRow(participants: [JamParticipant], tone: SettingsTone) -> NSView {
        let manager = ListenTogetherManager.shared
        let accent = settingsAccentColor(tone: tone)
        let container = NSView()
        container.identifier = NSUserInterfaceItemIdentifier("jam-chips")
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        let maxVisible = 2
        let visible = Array(participants.prefix(maxVisible))
        for person in visible {
            let prefix = person.isHost ? "★ " : ""
            let titleStr = " \(prefix)\(person.displayName) "
            let chipFont = NSFont.systemFont(ofSize: 10, weight: person.isHost ? .semibold : .medium)
            let chipFg = person.isHost ? accent : tone.primaryText
            let chip = NSButton(title: titleStr, target: self, action: #selector(handleJamChipTapped(_:)))
            chip.bezelStyle = .inline
            chip.isBordered = false
            chip.wantsLayer = true
            chip.font = chipFont
            chip.contentTintColor = chipFg
            chip.attributedTitle = NSAttributedString(
                string: titleStr,
                attributes: [.foregroundColor: chipFg, .font: chipFont]
            )
            chip.layer?.cornerRadius = 9
            chip.layer?.borderWidth = 0.75
            chip.layer?.borderColor = (person.isHost ? accent.withAlphaComponent(0.5) : (tone == .light ? NSColor.black : NSColor.white).withAlphaComponent(0.12)).cgColor
            chip.layer?.backgroundColor = (person.isHost ? accent.withAlphaComponent(0.12) : (tone == .light ? NSColor.black.withAlphaComponent(0.04) : NSColor.white.withAlphaComponent(0.06))).cgColor
            chip.translatesAutoresizingMaskIntoConstraints = false
            chip.heightAnchor.constraint(equalToConstant: 20).isActive = true
            stack.addArrangedSubview(chip)
        }
        if participants.count > maxVisible {
            let moreTitle = " +\(participants.count - maxVisible) "
            let moreFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
            let moreChip = NSButton(title: moreTitle, target: self, action: #selector(handleJamChipTapped(_:)))
            moreChip.bezelStyle = .inline
            moreChip.isBordered = false
            moreChip.wantsLayer = true
            moreChip.font = moreFont
            moreChip.contentTintColor = accent
            moreChip.attributedTitle = NSAttributedString(
                string: moreTitle,
                attributes: [.foregroundColor: accent, .font: moreFont]
            )
            moreChip.layer?.cornerRadius = 9
            moreChip.layer?.backgroundColor = accent.withAlphaComponent(0.14).cgColor
            moreChip.translatesAutoresizingMaskIntoConstraints = false
            moreChip.heightAnchor.constraint(equalToConstant: 20).isActive = true
            stack.addArrangedSubview(moreChip)
        }

        let reactBtn = NSButton(title: "🔥", target: self, action: #selector(handleJamEmojiPickerTapped(_:)))
        reactBtn.bezelStyle = .inline
        reactBtn.isBordered = false
        reactBtn.wantsLayer = true
        reactBtn.font = NSFont.systemFont(ofSize: 11.5)
        reactBtn.toolTip = "React with an emoji"
        reactBtn.layer?.cornerRadius = 9
        reactBtn.layer?.borderWidth = 0.75
        reactBtn.layer?.borderColor = accent.withAlphaComponent(0.4).cgColor
        reactBtn.layer?.backgroundColor = accent.withAlphaComponent(0.12).cgColor
        reactBtn.translatesAutoresizingMaskIntoConstraints = false

        let count = max(1, participants.count)
        let needed = count <= 1 ? 1 : (count / 2) + 1
        let votes = manager.roomState?.skipVotes ?? []
        let voted = votes.contains(manager.clientId)

        let skipTitle = "⏭ \(votes.count)/\(needed)"
        let skipFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
        let skipFg: NSColor = voted ? (tone == .light ? .white : .black) : tone.primaryText
        let skipBtn = NSButton(title: skipTitle, target: self, action: #selector(handleJamVoteSkipTapped))
        skipBtn.bezelStyle = .inline
        skipBtn.isBordered = false
        skipBtn.wantsLayer = true
        skipBtn.font = skipFont
        skipBtn.contentTintColor = skipFg
        skipBtn.attributedTitle = NSAttributedString(
            string: skipTitle,
            attributes: [.foregroundColor: skipFg, .font: skipFont]
        )
        skipBtn.layer?.cornerRadius = 9
        skipBtn.layer?.backgroundColor = voted ? accent.cgColor : (tone == .light ? NSColor.black.withAlphaComponent(0.08) : NSColor.white.withAlphaComponent(0.10)).cgColor
        skipBtn.toolTip = voted ? "Remove skip vote" : "Vote to skip current song"
        skipBtn.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(stack)
        container.addSubview(reactBtn)
        container.addSubview(skipBtn)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 24),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: reactBtn.leadingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            reactBtn.trailingAnchor.constraint(equalTo: skipBtn.leadingAnchor, constant: -5),
            reactBtn.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            reactBtn.widthAnchor.constraint(equalToConstant: 24),
            reactBtn.heightAnchor.constraint(equalToConstant: 20),

            skipBtn.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -2),
            skipBtn.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            skipBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 46),
            skipBtn.heightAnchor.constraint(equalToConstant: 20)
        ])
        return container
    }

    @objc func handleJamEmojiPickerTapped(_ sender: NSButton) {
        let menu = NSMenu(title: "React")
        let emojis = ["👍", "👎", "❤️", "✨", "🔥", "💃", "🙈", "😢"]
        for emoji in emojis {
            let item = NSMenuItem(title: emoji, action: #selector(handleJamEmojiMenuItemTapped(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = emoji
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc func handleJamEmojiMenuItemTapped(_ sender: NSMenuItem) {
        guard let emoji = sender.representedObject as? String, !emoji.isEmpty else { return }
        ListenTogetherManager.shared.sendReaction(emoji: emoji, kind: "emoji")
    }

    private func makeJamEmptyQueueCard(query: String, tone: SettingsTone) -> NSView {
        let accent = settingsAccentColor(tone: tone)
        let card = NSView()
        card.identifier = NSUserInterfaceItemIdentifier("jam-empty")
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        card.layer?.borderWidth = 0.75
        card.layer?.borderColor = (tone == .light ? NSColor.black : NSColor.white).withAlphaComponent(0.08).cgColor
        card.layer?.backgroundColor = (tone == .light ? NSColor.black.withAlphaComponent(0.03) : NSColor.white.withAlphaComponent(0.04)).cgColor

        let lbl = NSTextField(labelWithString: query.isEmpty ? "No songs queued yet — search or tap below to queue." : "No matching songs in Listen Along")
        lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        lbl.textColor = tone.secondaryText
        lbl.lineBreakMode = .byTruncatingTail
        lbl.isEditable = false
        lbl.isSelectable = false
        lbl.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(lbl)

        let state = NowPlayingManager.shared.currentState
        let vid = state.videoId.isEmpty ? NowPlayingManager.shared.currentVideoId : state.videoId
        if query.isEmpty && !vid.isEmpty && state.title != "Not Playing" {
            let addBtn = NSButton(title: "+ Queue Current Song", target: self, action: #selector(handleJamAddCurrentSongTapped))
            addBtn.bezelStyle = .inline
            addBtn.isBordered = false
            addBtn.wantsLayer = true
            addBtn.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
            addBtn.contentTintColor = accent
            addBtn.layer?.cornerRadius = 8
            addBtn.layer?.backgroundColor = accent.withAlphaComponent(0.14).cgColor
            addBtn.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(addBtn)
            NSLayoutConstraint.activate([
                card.heightAnchor.constraint(equalToConstant: 58),
                lbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
                lbl.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12),
                lbl.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
                addBtn.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
                addBtn.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
                addBtn.heightAnchor.constraint(equalToConstant: 22),
                addBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 128)
            ])
        } else {
            NSLayoutConstraint.activate([
                card.heightAnchor.constraint(equalToConstant: 36),
                lbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
                lbl.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12),
                lbl.centerYAnchor.constraint(equalTo: card.centerYAnchor)
            ])
        }
        return card
    }

    private func makeJamPendingRequestRow(req: JamParticipant, tone: SettingsTone) -> NSView {
        let accent = settingsAccentColor(tone: tone)
        let row = NSView()
        row.identifier = NSUserInterfaceItemIdentifier("jam-req-\(req.clientId)")
        row.translatesAutoresizingMaskIntoConstraints = false
        row.wantsLayer = true
        row.layer?.cornerRadius = 11
        row.layer?.borderWidth = 0.75
        row.layer?.borderColor = (tone == .light ? NSColor.black : NSColor.white).withAlphaComponent(0.10).cgColor
        row.layer?.backgroundColor = (tone == .light ? NSColor.black.withAlphaComponent(0.04) : NSColor.white.withAlphaComponent(0.06)).cgColor

        let badgeIcon = NSImageView()
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        badgeIcon.image = NSImage(systemSymbolName: "person.badge.plus", accessibilityDescription: nil)?.withSymbolConfiguration(iconCfg)
        badgeIcon.contentTintColor = accent
        badgeIcon.translatesAutoresizingMaskIntoConstraints = false

        let nameLbl = NSTextField(labelWithString: req.displayName)
        nameLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        nameLbl.textColor = tone.primaryText
        nameLbl.lineBreakMode = .byTruncatingTail
        nameLbl.isEditable = false
        nameLbl.isSelectable = false

        let subLbl = NSTextField(labelWithString: "Wants to join Listen Together")
        subLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        subLbl.textColor = tone.secondaryText
        subLbl.lineBreakMode = .byTruncatingTail
        subLbl.isEditable = false
        subLbl.isSelectable = false

        let textCol = NSStackView(views: [nameLbl, subLbl])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1
        textCol.translatesAutoresizingMaskIntoConstraints = false

        func makeActionBtn(symbol: String, tint: NSColor, toolTip: String, action: Selector) -> NSButton {
            let btn = NSButton()
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?.withSymbolConfiguration(cfg)
            btn.imagePosition = .imageOnly
            btn.bezelStyle = .inline
            btn.isBordered = false
            btn.contentTintColor = tint
            btn.toolTip = toolTip
            btn.target = self
            btn.action = action
            btn.identifier = NSUserInterfaceItemIdentifier(req.clientId)
            btn.translatesAutoresizingMaskIntoConstraints = false
            return btn
        }

        let acceptBtn = makeActionBtn(
            symbol: "checkmark.circle.fill",
            tint: accent,
            toolTip: "Accept \(req.displayName)",
            action: #selector(handleJamApproveTapped(_:))
        )
        let denyBtn = makeActionBtn(
            symbol: "xmark.circle.fill",
            tint: NSColor.systemRed,
            toolTip: "Decline \(req.displayName)",
            action: #selector(handleJamDenyTapped(_:))
        )

        row.addSubview(badgeIcon)
        row.addSubview(textCol)
        row.addSubview(acceptBtn)
        row.addSubview(denyBtn)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 44),

            badgeIcon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
            badgeIcon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            badgeIcon.widthAnchor.constraint(equalToConstant: 18),
            badgeIcon.heightAnchor.constraint(equalToConstant: 18),

            textCol.leadingAnchor.constraint(equalTo: badgeIcon.trailingAnchor, constant: 9),
            textCol.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            textCol.trailingAnchor.constraint(lessThanOrEqualTo: acceptBtn.leadingAnchor, constant: -10),

            acceptBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            acceptBtn.trailingAnchor.constraint(equalTo: denyBtn.leadingAnchor, constant: -8),
            acceptBtn.widthAnchor.constraint(equalToConstant: 20),
            acceptBtn.heightAnchor.constraint(equalToConstant: 20),

            denyBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            denyBtn.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            denyBtn.widthAnchor.constraint(equalToConstant: 20),
            denyBtn.heightAnchor.constraint(equalToConstant: 20)
        ])
        return row
    }

    @objc func handleJamApproveTapped(_ sender: NSButton) {
        guard let targetId = sender.identifier?.rawValue, !targetId.isEmpty else { return }
        ListenTogetherManager.shared.approveJoin(clientId: targetId)
    }

    @objc func handleJamDenyTapped(_ sender: NSButton) {
        guard let targetId = sender.identifier?.rawValue, !targetId.isEmpty else { return }
        ListenTogetherManager.shared.denyJoin(clientId: targetId)
    }

    @objc func handleJamSyncTapped() {
        ListenTogetherManager.shared.forceResyncNow()
        showToastBanner(message: "🎧 Synced with room")
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
    }

    @objc func handleJamShareInviteTapped(_ sender: NSButton) {
        guard let link = ListenTogetherManager.shared.inviteWebURL() ?? ListenTogetherManager.shared.inviteDeepLink() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        showToastBanner(message: "🔗 Link copied")
        let items: [Any] = URL(string: link).map { [$0] } ?? [link]
        let picker = NSSharingServicePicker(items: items)
        picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    @objc func handleJamLeaveTapped() {
        ListenTogetherManager.shared.leaveRoom()
        showToastBanner(message: "Left Listen Together room")
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
    }

    private func makeJamLoadingBannerView(tone: SettingsTone) -> NSView {
        let accent = settingsAccentColor(tone: tone)

        let card = NSView()
        card.identifier = NSUserInterfaceItemIdentifier("jam-loading")
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = accent.withAlphaComponent(0.45).cgColor
        card.layer?.backgroundColor = accent.withAlphaComponent(tone == .light ? 0.12 : 0.14).cgColor

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimation(nil)

        let titleLbl = NSTextField(labelWithString: "Creating Jam Room…")
        titleLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .bold)
        titleLbl.textColor = accent
        titleLbl.isEditable = false
        titleLbl.isSelectable = false

        let subLbl = NSTextField(labelWithString: "Generating room key…")
        subLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        subLbl.textColor = tone.secondaryText
        subLbl.isEditable = false
        subLbl.isSelectable = false

        let textCol = NSStackView(views: [titleLbl, subLbl])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1
        textCol.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(spinner)
        card.addSubview(textCol)

        NSLayoutConstraint.activate([
            card.heightAnchor.constraint(equalToConstant: 48),

            spinner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            spinner.centerYAnchor.constraint(equalTo: card.centerYAnchor),

            textCol.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 10),
            textCol.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            textCol.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12)
        ])
        return card
    }

    private func makeJamPrivacyNoticeCardView(tone: SettingsTone) -> NSView {
        let accent = settingsAccentColor(tone: tone)

        let card = NSView()
        card.identifier = NSUserInterfaceItemIdentifier("jam-privacy-notice")
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = accent.withAlphaComponent(0.4).cgColor
        card.layer?.backgroundColor = accent.withAlphaComponent(tone == .light ? 0.10 : 0.12).cgColor

        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        icon.image = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = accent
        icon.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = NSTextField(labelWithString: "About Listen Along")
        titleLbl.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        titleLbl.textColor = tone.primaryText
        titleLbl.isEditable = false
        titleLbl.isSelectable = false
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        let bodyLbl = NSTextField(wrappingLabelWithString: "When you join or host a room, your display name, active track, queue, and reactions are shared with room participants over Mooziac’s Cloudflare relay. No analytics or accounts are used, and room data is deleted automatically when everyone leaves.")
        bodyLbl.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        bodyLbl.textColor = tone.secondaryText
        bodyLbl.isEditable = false
        bodyLbl.isSelectable = false
        bodyLbl.lineBreakMode = .byWordWrapping
        bodyLbl.maximumNumberOfLines = 0
        bodyLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bodyLbl.translatesAutoresizingMaskIntoConstraints = false

        let continueBtn = NSButton(title: "Continue", target: self, action: #selector(handleJamPrivacyContinueTapped))
        continueBtn.bezelStyle = .inline
        continueBtn.isBordered = false
        continueBtn.wantsLayer = true
        continueBtn.attributedTitle = NSAttributedString(
            string: "Continue",
            attributes: [
                .foregroundColor: tone == .light ? NSColor.white : NSColor.black,
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold)
            ]
        )
        continueBtn.layer?.cornerRadius = 9
        continueBtn.layer?.backgroundColor = accent.cgColor
        continueBtn.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(icon)
        card.addSubview(titleLbl)
        card.addSubview(bodyLbl)
        card.addSubview(continueBtn)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            icon.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),

            titleLbl.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12),
            titleLbl.centerYAnchor.constraint(equalTo: icon.centerYAnchor),

            bodyLbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            bodyLbl.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            bodyLbl.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 7),

            continueBtn.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            continueBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            continueBtn.topAnchor.constraint(equalTo: bodyLbl.bottomAnchor, constant: 10),
            continueBtn.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11),
            continueBtn.heightAnchor.constraint(equalToConstant: 26)
        ])
        return card
    }

    @objc func handleJamPrivacyContinueTapped() {
        ListenTogetherManager.shared.hasAcceptedPrivacyNotice = true
    }

    private func makeJamSetupCardView(tone: SettingsTone) -> NSView {
        let accent = settingsAccentColor(tone: tone)

        let card = NSView()
        card.identifier = NSUserInterfaceItemIdentifier("jam-setup")
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = accent.withAlphaComponent(0.4).cgColor
        card.layer?.backgroundColor = accent.withAlphaComponent(tone == .light ? 0.10 : 0.12).cgColor

        let nameWrap = NSView()
        nameWrap.translatesAutoresizingMaskIntoConstraints = false
        nameWrap.wantsLayer = true
        nameWrap.layer?.cornerRadius = 9
        nameWrap.layer?.borderWidth = 0.75
        nameWrap.layer?.borderColor = (tone == .light ? NSColor.black : NSColor.white).withAlphaComponent(0.14).cgColor
        nameWrap.layer?.backgroundColor = (tone == .light ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.28)).cgColor

        let nameField = NSTextField()
        nameField.stringValue = ListenTogetherManager.shared.preferredDisplayName
        styleLoungeInputField(nameField, placeholder: "Enter your name…", tone: tone)
        nameField.delegate = self
        nameField.translatesAutoresizingMaskIntoConstraints = false
        self.jamNameInputField = nameField
        nameWrap.addSubview(nameField)

        let joinWrap = NSView()
        joinWrap.translatesAutoresizingMaskIntoConstraints = false
        joinWrap.wantsLayer = true
        joinWrap.layer?.cornerRadius = 9
        joinWrap.layer?.borderWidth = 0.75
        joinWrap.layer?.borderColor = (tone == .light ? NSColor.black : NSColor.white).withAlphaComponent(0.14).cgColor
        joinWrap.layer?.backgroundColor = (tone == .light ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.28)).cgColor

        let joinField = NSTextField()
        styleLoungeInputField(joinField, placeholder: "Code or link…", tone: tone)
        joinField.target = self
        joinField.action = #selector(handleUpNextJamJoinTapped)
        joinField.delegate = self
        joinField.translatesAutoresizingMaskIntoConstraints = false
        let pasteBtn = NSButton()
        let pasteCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        pasteBtn.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Paste Code")?.withSymbolConfiguration(pasteCfg)
        pasteBtn.imagePosition = .imageOnly
        pasteBtn.bezelStyle = .inline
        pasteBtn.isBordered = false
        pasteBtn.contentTintColor = tone.secondaryText
        pasteBtn.toolTip = "Paste room code or link"
        pasteBtn.target = self
        pasteBtn.action = #selector(handleJamPasteTapped)
        pasteBtn.translatesAutoresizingMaskIntoConstraints = false

        self.jamJoinInputField = joinField
        joinWrap.addSubview(joinField)
        joinWrap.addSubview(pasteBtn)

        let btnFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        let joinBtn = NSButton(title: "Join", target: self, action: #selector(handleUpNextJamJoinTapped))
        joinBtn.bezelStyle = .inline
        joinBtn.isBordered = false
        joinBtn.wantsLayer = true
        joinBtn.font = btnFont
        joinBtn.contentTintColor = accent
        joinBtn.attributedTitle = NSAttributedString(
            string: "Join",
            attributes: [.foregroundColor: accent, .font: btnFont]
        )
        joinBtn.layer?.cornerRadius = 9
        joinBtn.layer?.borderWidth = 0.75
        joinBtn.layer?.borderColor = accent.withAlphaComponent(0.45).cgColor
        joinBtn.layer?.backgroundColor = accent.withAlphaComponent(0.14).cgColor
        joinBtn.translatesAutoresizingMaskIntoConstraints = false
        joinBtn.setContentHuggingPriority(.required, for: .horizontal)

        let createFg: NSColor = tone == .light ? .white : .black
        let createBtn = NSButton(title: "Create", target: self, action: #selector(handleUpNextJamCreateTapped))
        createBtn.bezelStyle = .inline
        createBtn.isBordered = false
        createBtn.wantsLayer = true
        createBtn.font = btnFont
        createBtn.contentTintColor = createFg
        createBtn.attributedTitle = NSAttributedString(
            string: "Create",
            attributes: [.foregroundColor: createFg, .font: btnFont]
        )
        createBtn.layer?.cornerRadius = 9
        createBtn.layer?.backgroundColor = accent.cgColor
        createBtn.translatesAutoresizingMaskIntoConstraints = false
        createBtn.setContentHuggingPriority(.required, for: .horizontal)

        card.addSubview(nameWrap)
        card.addSubview(joinWrap)
        card.addSubview(joinBtn)
        card.addSubview(createBtn)

        let hasErr = !(jamSetupErrorText?.isEmpty ?? true)
        var constraints: [NSLayoutConstraint] = [
            card.heightAnchor.constraint(equalToConstant: hasErr ? 96 : 78),

            nameWrap.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            nameWrap.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            nameWrap.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            nameWrap.heightAnchor.constraint(equalToConstant: 24),

            nameField.leadingAnchor.constraint(equalTo: nameWrap.leadingAnchor, constant: 8),
            nameField.trailingAnchor.constraint(equalTo: nameWrap.trailingAnchor, constant: -8),
            nameField.centerYAnchor.constraint(equalTo: nameWrap.centerYAnchor),

            joinWrap.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            joinWrap.topAnchor.constraint(equalTo: nameWrap.bottomAnchor, constant: 8),
            joinWrap.trailingAnchor.constraint(equalTo: joinBtn.leadingAnchor, constant: -6),
            joinWrap.heightAnchor.constraint(equalToConstant: 24),

            joinField.leadingAnchor.constraint(equalTo: joinWrap.leadingAnchor, constant: 8),
            joinField.trailingAnchor.constraint(equalTo: pasteBtn.leadingAnchor, constant: -4),
            joinField.centerYAnchor.constraint(equalTo: joinWrap.centerYAnchor),

            pasteBtn.trailingAnchor.constraint(equalTo: joinWrap.trailingAnchor, constant: -6),
            pasteBtn.centerYAnchor.constraint(equalTo: joinWrap.centerYAnchor),
            pasteBtn.widthAnchor.constraint(equalToConstant: 16),
            pasteBtn.heightAnchor.constraint(equalToConstant: 16),

            joinBtn.trailingAnchor.constraint(equalTo: createBtn.leadingAnchor, constant: -5),
            joinBtn.centerYAnchor.constraint(equalTo: joinWrap.centerYAnchor),
            joinBtn.heightAnchor.constraint(equalToConstant: 24),
            joinBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),

            createBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            createBtn.centerYAnchor.constraint(equalTo: joinWrap.centerYAnchor),
            createBtn.heightAnchor.constraint(equalToConstant: 24),
            createBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 56)
        ]

        if let errText = jamSetupErrorText, !errText.isEmpty {
            let errLbl = NSTextField(labelWithString: errText)
            errLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .medium)
            errLbl.textColor = NSColor.systemRed
            errLbl.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(errLbl)
            constraints.append(contentsOf: [
                errLbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
                errLbl.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12),
                errLbl.topAnchor.constraint(equalTo: joinWrap.bottomAnchor, constant: 4)
            ])
        }

        NSLayoutConstraint.activate(constraints)
        return card
    }

    @objc func handleJamPasteTapped() {
        if let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            if let extracted = ListenTogetherManager.extractRoomCode(from: str) {
                jamJoinInputField?.stringValue = extracted
            } else {
                jamJoinInputField?.stringValue = str
            }
        }
    }

    @objc func handleJamQueueOnlyTapped() {
        let current = ListenTogetherManager.shared.isQueueOnlyMode
        ListenTogetherManager.shared.setQueueOnly(!current)
        showToastBanner(message: !current ? "Queue-Only ON · Host controls playback" : "Queue-Only OFF · Anyone can control")
    }

    @objc func handleJamReactionTapped(_ sender: NSButton) {
        let raw = sender.identifier?.rawValue ?? "emoji:❤️"
        if raw.hasPrefix("nudge:") {
            ListenTogetherManager.shared.sendReaction(emoji: "👋", kind: "nudge")
        } else {
            let emoji = raw.replacingOccurrences(of: "emoji:", with: "")
            ListenTogetherManager.shared.sendReaction(emoji: emoji, kind: "emoji")
        }
    }

    @objc func handleJamVoteSkipTapped() {
        ListenTogetherManager.shared.toggleVoteSkip()
    }

    @objc func handleJamChipTapped(_ sender: NSButton) {
        showJamParticipantsMenu(from: sender)
    }

    @objc func handleJamAddCurrentSongTapped() {
        let s = NowPlayingManager.shared.currentState
        let vid = s.videoId.isEmpty ? NowPlayingManager.shared.currentVideoId : s.videoId
        guard !vid.isEmpty else { return }
        let track = JamTrackInfo(
            videoId: vid,
            title: s.title,
            artist: s.artist,
            artworkUrl: s.artworkUrl,
            duration: s.duration,
            addedBy: ListenTogetherManager.shared.preferredDisplayName
        )
        ListenTogetherManager.shared.enqueueTrack(track)
        showToastBanner(message: "🎧 Added to Lounge queue")
    }

    @objc func handleJamCopyCodeTapped() {
        guard let code = ListenTogetherManager.shared.connectionState.activeCode ?? ListenTogetherManager.shared.roomState?.code, !code.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        showToastBanner(message: "📋 Code \(code) copied")
    }

    @objc func handleJamLockTapped() {
        let current = ListenTogetherManager.shared.roomState?.isLocked ?? false
        ListenTogetherManager.shared.setRoomLocked(!current)
        showToastBanner(message: !current ? "🔒 Room locked" : "🔓 Room unlocked")
    }

    @objc func handleJamParticipantsViewAllTapped(_ sender: NSClickGestureRecognizer) {
        guard let view = sender.view else { return }
        showJamParticipantsMenu(from: view)
    }

    private func showJamParticipantsMenu(from view: NSView) {
        let manager = ListenTogetherManager.shared
        let participants = manager.roomState?.participants ?? []
        guard !participants.isEmpty else { return }
        let menu = NSMenu(title: "Listeners")
        let header = NSMenuItem(title: "\(participants.count) Listening", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        for person in participants {
            let label = person.isHost ? "\(person.displayName) (Host)" : person.displayName
            let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            if manager.isHost && !person.isHost {
                let sub = NSMenu()
                let kickItem = NSMenuItem(title: "Kick from Room", action: #selector(handleJamKickListenerTapped(_:)), keyEquivalent: "")
                kickItem.target = self
                kickItem.representedObject = person.clientId
                sub.addItem(kickItem)
                item.submenu = sub
            } else {
                item.isEnabled = false
            }
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    @objc func handleJamKickListenerTapped(_ sender: NSMenuItem) {
        guard let targetId = sender.representedObject as? String, !targetId.isEmpty else { return }
        ListenTogetherManager.shared.kickParticipant(clientId: targetId)
        showToastBanner(message: "Removed listener from room")
    }

    @objc func handleUpNextJamTapped() {
        jamTopButtonTapped()
    }

    @objc func handleUpNextJamCloseTapped() {
        jamJoinInputField?.stringValue = ""
        jamSetupErrorText = nil
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
    }

    @objc func handleUpNextJamCreateTapped() {
        guard !isJamCreatingRoom else { return }
        let chosenName = jamNameInputField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !chosenName.isEmpty else {
            jamSetupErrorText = "Enter your name first."
            refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
            return
        }
        isJamCreatingRoom = true
        isJamSetupExpanded = false
        jamSetupErrorText = nil
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")

        Task { @MainActor [weak self] in
            do {
                let code = try await ListenTogetherManager.shared.createRoom(displayName: chosenName)
                guard let self else { return }
                self.isJamCreatingRoom = false
                let invite = ListenTogetherManager.shared.inviteWebURL(for: code, sharedBy: chosenName) ?? "https://mooziac.pages.dev/\(code)"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(invite, forType: .string)
                self.showToastBanner(message: "🔗 Room \(code) copied")
                self.refreshPlaylistsSection(filterQuery: self.playlistSearchField?.stringValue ?? "")
            } catch {
                guard let self else { return }
                self.isJamCreatingRoom = false
                self.isJamSetupExpanded = true
                self.jamSetupErrorText = "Could not connect to Jam server."
                self.refreshPlaylistsSection(filterQuery: self.playlistSearchField?.stringValue ?? "")
            }
        }
    }

    @objc func handleUpNextJamJoinTapped() {
        let chosenName = jamNameInputField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !chosenName.isEmpty else {
            jamSetupErrorText = "Enter your name first."
            refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
            return
        }
        let raw = jamJoinInputField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let code = ListenTogetherManager.extractRoomCode(from: raw) else {
            jamSetupErrorText = "Enter a valid room code or link."
            refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
            return
        }
        isJamSetupExpanded = false
        jamSetupErrorText = nil
        ListenTogetherManager.shared.joinRoom(code: code, displayName: chosenName)
        showToastBanner(message: "🎧 Joining \(code)…")
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
    }

    private func makeUpNextRow(entry: UpNextEntry, tone: SettingsTone, allowSwipe: Bool = true) -> NSView {
        if !allowSwipe {
            let card = NSView()
            card.translatesAutoresizingMaskIntoConstraints = false
            card.wantsLayer = true
            card.layer?.cornerRadius = 14
            card.layer?.masksToBounds = true
            card.identifier = NSUserInterfaceItemIdentifier("jam-\(entry.id)")
            let rowView = UpNextRowView(entry: entry, tone: tone, delegate: self)
            rowView.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(rowView)
            NSLayoutConstraint.activate([
                rowView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                rowView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                rowView.topAnchor.constraint(equalTo: card.topAnchor),
                rowView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                card.heightAnchor.constraint(equalToConstant: 40)
            ])
            return card
        }
        let swipeContainer = SwipeToDeleteContainerView()
        swipeContainer.translatesAutoresizingMaskIntoConstraints = false
        swipeContainer.deleteButtonTitle = "Remove"
        swipeContainer.layer?.cornerRadius = 14
        swipeContainer.layer?.masksToBounds = true
        swipeContainer.identifier = NSUserInterfaceItemIdentifier("upnext-\(entry.id)")

        let rowView = UpNextRowView(entry: entry, tone: tone, delegate: self)
        rowView.translatesAutoresizingMaskIntoConstraints = false
        swipeContainer.contentCardView.addSubview(rowView)
        NSLayoutConstraint.activate([
            rowView.leadingAnchor.constraint(equalTo: swipeContainer.contentCardView.leadingAnchor),
            rowView.trailingAnchor.constraint(equalTo: swipeContainer.contentCardView.trailingAnchor),
            rowView.topAnchor.constraint(equalTo: swipeContainer.contentCardView.topAnchor),
            rowView.bottomAnchor.constraint(equalTo: swipeContainer.contentCardView.bottomAnchor),
            swipeContainer.heightAnchor.constraint(equalToConstant: 40)
        ])

        swipeContainer.onDelete = { [weak self] in
            self?.removeUpNextEntry(entry)
        }
        swipeContainer.onRightSwipePlay = { [weak self] in
            self?.playUpNextEntry(entry)
            return true
        }
        swipeContainer.onRowClicked = { [weak self] in
            self?.playUpNextEntry(entry)
        }
        return swipeContainer
    }

    // MARK: Actions

    @objc func handlePlayUpNextEntry(_ sender: ReactiveIconButton) {
        guard let entry = sender.representedObject as? UpNextEntry else { return }
        playUpNextEntry(entry)
    }

    func playUpNextEntry(_ entry: UpNextEntry) {
        if ListenTogetherManager.shared.isGuestControlLocked {
            showToastBanner(message: "🎧 Locked in Lounge · Only voting skips")
            return
        }
        if entry.isCurrent {
            NowPlayingManager.shared.togglePlayPause()
            return
        }
        switch entry.kind {
        case .queue:
            NowPlayingManager.shared.playQueueTarget(index: entry.sourceIndex, videoId: entry.videoId)
            ensureQueueSongStarted(entry)
        case .bridge, .bridgeQueued:
            BridgePlayerEngine.shared.playFromCombinedQueue(at: entry.sourceIndex)
        case .autoplay:
            NowPlayingManager.shared.playAutomixItem(at: entry.sourceIndex)
        case .offline:
            if let track = entry.track {
                NativeAudioPlayer.shared.play(track: track)
            }
        case .jam:
            if entry.sourceIndex >= 0 {
                ListenTogetherManager.shared.playQueuedTrack(at: entry.sourceIndex)
            }
        }
        // Playback notifications refresh the list too; this is a safety net for slow page updates.
        reloadUpNext(force: true, preserveScroll: false, delay: 0.8)
    }

    /// If the tap on the queue row didn't start the song, start it by video id instead.
    private func ensureQueueSongStarted(_ entry: UpNextEntry) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let playing = NowPlayingManager.shared.currentState.title.lowercased()
            guard playing != entry.title.lowercased() else { return }
            guard let container = StatusItemManager.shared?.mainViewController.webViewContainer else {
                return
            }
            if !entry.videoId.isEmpty {
                if StreamBridgeResolver.shared.isHookEnabled {
                    PlaylistManager.shared.playOnlineVideo(videoId: entry.videoId, overrideTitle: entry.title, overrideArtist: entry.artist)
                } else {
                    container.navigateToVideo(videoId: entry.videoId)
                }
            } else if !entry.title.isEmpty {
                let query = entry.artist.isEmpty ? entry.title : "\(entry.title) \(entry.artist)"
                StatusItemManager.shared?.mainViewController.playSearchQuery(query)
            }
        }
    }

    func removeUpNextEntry(_ entry: UpNextEntry) {
        guard entry.canModify else {
            showToastBanner(message: entry.isCurrent ? "⚠️ Can't remove the song that's playing" : "⚠️ Autoplay suggestions can't be removed", isWarning: true)
            refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
            return
        }

        switch entry.kind {
        case .queue:
            NowPlayingManager.shared.removeQueueItem(at: entry.sourceIndex)
        case .bridge, .bridgeQueued:
            BridgePlayerEngine.shared.removeFromCombinedQueue(at: entry.sourceIndex)
        case .offline:
            if let track = entry.track {
                NativeAudioPlayer.shared.removeFromQueue(trackID: track.id)
            }
        case .jam:
            if entry.sourceIndex >= 0 {
                ListenTogetherManager.shared.removeQueuedTrack(index: entry.sourceIndex, videoId: entry.videoId)
            }
        case .autoplay:
            return
        }

        // Update immediately; the follow-up read below confirms what the player really did.
        var updated = upNextEntries
        updated.removeAll { $0.id == entry.id }
        upNextEntries = reindexed(updated, slots: upNextEntries.map { $0.sourceIndex })
        upNextRenderedSignature = ""
        refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
        showToastBanner(message: "🗑 Removed from Up Next")

        let removedVideoId = entry.videoId
        reloadUpNext(force: true, preserveScroll: true, delay: 0.8) { [weak self] fresh in
            guard let self = self, !removedVideoId.isEmpty, entry.kind == .queue else { return }
            let upcomingIDs = fresh.filter { !$0.isCurrent }.map { $0.videoId }
            if upcomingIDs.contains(removedVideoId) {
                self.showToastBanner(message: "⚠️ YouTube Music didn't remove it — list refreshed", isWarning: true)
            }
        }
    }

    /// Called when a drag ends. `newOrderIDs` is the full list of row ids (without the "upnext-" prefix) in display order.
    func applyUpNextReorder(newOrderIDs rawOrderIDs: [String]) {
        let newOrderIDs = rawOrderIDs.filter { $0 != "jam-banner" && $0 != "jam-empty" }
        let old = upNextEntries
        let oldIDs = old.map { $0.id }
        guard newOrderIDs.count == oldIDs.count, Set(newOrderIDs) == Set(oldIDs), newOrderIDs != oldIDs else { return }

        // A drag moves exactly one row: find it from the first and last positions that differ.
        var first = -1
        var last = -1
        for i in 0..<oldIDs.count where oldIDs[i] != newOrderIDs[i] {
            if first < 0 { first = i }
            last = i
        }
        guard first >= 0 else { return }

        let movedID: String
        if newOrderIDs[first] == oldIDs[last] {
            movedID = oldIDs[last]      // moved up
        } else {
            movedID = oldIDs[first]     // moved down
        }
        guard let fromPos = oldIDs.firstIndex(of: movedID),
              let toPos = newOrderIDs.firstIndex(of: movedID) else { return }

        let moved = old[fromPos]
        let destination = old[toPos]

        // The playing song stays on top and suggestions can't move: put things back.
        let bothBridge = (moved.kind == .bridge || moved.kind == .bridgeQueued) && (destination.kind == .bridge || destination.kind == .bridgeQueued)
        guard moved.canModify, (destination.kind == moved.kind || bothBridge), !destination.isCurrent else {
            showToastBanner(message: "⚠️ Songs can only be moved below the playing song", isWarning: true)
            upNextRenderedSignature = ""
            refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
            return
        }

        switch moved.kind {
        case .queue:
            NowPlayingManager.shared.moveQueueItem(from: moved.sourceIndex, to: destination.sourceIndex)
        case .bridge, .bridgeQueued:
            BridgePlayerEngine.shared.moveInCombinedQueue(from: moved.sourceIndex, to: destination.sourceIndex)
        case .offline:
            NativeAudioPlayer.shared.moveInQueue(from: moved.sourceIndex, to: destination.sourceIndex)
        case .jam:
            if moved.sourceIndex >= 0 && destination.sourceIndex >= 0 {
                ListenTogetherManager.shared.reorderQueuedTrack(from: moved.sourceIndex, to: destination.sourceIndex)
            }
        case .autoplay:
            return
        }

        // Keep the new order on screen, then confirm against the player.
        let byID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let reordered = newOrderIDs.compactMap { byID[$0] }
        upNextEntries = reindexed(reordered, slots: old.map { $0.sourceIndex })
        upNextRenderedSignature = ""

        let expected = reordered.map { $0.videoId }
        let canVerify = moved.kind == .queue && !expected.contains(where: { $0.isEmpty })
        reloadUpNext(force: true, preserveScroll: true, delay: 0.8) { [weak self] fresh in
            guard let self = self, canVerify else { return }
            let actual = fresh.filter { $0.kind == .queue }.map { $0.videoId }
            if actual != expected {
                self.showToastBanner(message: "⚠️ YouTube Music kept its own order — list refreshed", isWarning: true)
            }
        }
    }

    /// Gives each entry the engine position that its slot used to have, so repeated edits stay correct before the next refresh.
    private func reindexed(_ entries: [UpNextEntry], slots: [Int]) -> [UpNextEntry] {
        let sortedSlots = slots.sorted()
        var out = entries
        for i in out.indices {
            if i < sortedSlots.count, out[i].kind != .autoplay {
                out[i].sourceIndex = sortedSlots[i]
            }
        }
        return out
    }

    @objc func handleUpNextRadioTapped() {
        guard NowPlayingManager.shared.engineMode != .offline else {
            showToastBanner(message: "⚠️ Autoplay radio needs online playback", isWarning: true)
            return
        }
        NowPlayingManager.shared.triggerAutoplayRadio()
        showToastBanner(message: "📻 Autoplay radio on")
        reloadUpNext(force: true, preserveScroll: false, delay: 1.2)
    }

    @objc func handleUpNextSaveTapped() {
        guard NowPlayingManager.shared.engineMode != .offline else {
            showToastBanner(message: "⚠️ Saving the queue works for online playback", isWarning: true)
            return
        }
        guard upNextEntries.contains(where: { $0.kind == .queue }) else {
            showToastBanner(message: "⚠️ No songs in Up Next to save", isWarning: true)
            return
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM, HH:mm"

        let alert = NSAlert()
        alert.window.level = .statusBar + 1
        alert.messageText = "Save Queue as Playlist"
        alert.informativeText = "Give the new playlist a name."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = "Queue \(formatter.string(from: Date()))"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        PlaylistManager.shared.createPlaylistFromCurrentQueue(name: name) { [weak self] playlistID, count in
            DispatchQueue.main.async {
                if playlistID != nil, count > 0 {
                    self?.showToastBanner(message: "✓ Saved \(count) song\(count == 1 ? "" : "s") to \"\(name)\"")
                } else {
                    self?.showToastBanner(message: "⚠️ Couldn't save the queue", isWarning: true)
                }
            }
        }
    }
}

// MARK: - Row View

final class UpNextRowView: NSView {
    let entry: UpNextEntry
    weak var delegate: DynamicIslandPlayerView?
    private var currentTone: SettingsTone

    let playBtn = ReactiveIconButton()
    let titleLbl = NSTextField(labelWithString: "")
    let metaLbl = NSTextField(labelWithString: "")
    let durationLbl = NSTextField(labelWithString: "")

    init(entry: UpNextEntry, tone: SettingsTone, delegate: DynamicIslandPlayerView) {
        self.entry = entry
        self.delegate = delegate
        self.currentTone = tone
        super.init(frame: .zero)
        setupUI(tone: tone)
        updatePlayingAppearance(tone: tone)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updatePlayingAppearance(tone: SettingsTone) {
        self.currentTone = tone
        let accent = settingsAccentColor(tone: tone)
        let isGlass = (PlayerDesign.current == .glassMode)
        let playConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)

        if entry.isCurrent {
            let isPlaybackActive: Bool
            if NowPlayingManager.shared.engineMode == .offline {
                isPlaybackActive = NativeAudioPlayer.shared.isPlaying
            } else {
                isPlaybackActive = NowPlayingManager.shared.currentState.isPlaying
            }
            layer?.borderColor = accent.withAlphaComponent(0.65).cgColor
            layer?.borderWidth = 1.2
            layer?.backgroundColor = accent.withAlphaComponent(isGlass ? 0.12 : 0.14).cgColor
            titleLbl.textColor = accent
            titleLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .bold)
            let symbol = isPlaybackActive ? "speaker.wave.2.fill" : "pause.fill"
            playBtn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Now playing")?.withSymbolConfiguration(playConfig)
            playBtn.contentTintColor = accent
            playBtn.toolTip = isPlaybackActive ? "Pause" : "Resume"
        } else {
            let isLiquidDark = (PlayerDesign.current == .liquidFluid && SystemAppearanceHelper.isDarkSystemAppearance)
            layer?.borderColor = isLiquidDark ? NSColor(white: 1.0, alpha: 0.20).cgColor : tone.dividerColor.cgColor
            layer?.borderWidth = 1.0
            layer?.backgroundColor = isLiquidDark
                ? NSColor(white: 1.0, alpha: 0.16).cgColor
                : (tone == .light ? NSColor(white: 0.0, alpha: 0.04) : NSColor(white: 1.0, alpha: 0.06)).cgColor
            titleLbl.textColor = tone.primaryText
            titleLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            playBtn.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play")?.withSymbolConfiguration(playConfig)
            playBtn.contentTintColor = rowPlayIconColor(tone: tone)
            playBtn.toolTip = "Play now"
        }
    }

    private func setupUI(tone: SettingsTone) {
        wantsLayer = true
        layer?.cornerRadius = 14
        translatesAutoresizingMaskIntoConstraints = false

        playBtn.translatesAutoresizingMaskIntoConstraints = false
        playBtn.isBordered = false
        playBtn.representedObject = entry
        playBtn.target = delegate
        playBtn.action = #selector(DynamicIslandPlayerView.handlePlayUpNextEntry(_:))
        playBtn.widthAnchor.constraint(equalToConstant: 20).isActive = true
        playBtn.heightAnchor.constraint(equalToConstant: 20).isActive = true
        addSubview(playBtn)

        titleLbl.stringValue = entry.title
        titleLbl.maximumNumberOfLines = 1
        titleLbl.usesSingleLineMode = true
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isEditable = false
        titleLbl.isSelectable = false
        titleLbl.refusesFirstResponder = true

        let artistText: String
        switch entry.kind {
        case .autoplay: artistText = entry.artist.isEmpty ? "Autoplay suggestion" : "\(entry.artist) • Autoplay"
        case .offline: artistText = entry.artist.isEmpty ? "Offline Audio" : entry.artist
        case .queue: artistText = entry.artist.isEmpty ? "YouTube Music" : entry.artist
        case .bridgeQueued: artistText = entry.artist.isEmpty ? "Queued" : "\(entry.artist) • Queued"
        case .bridge: artistText = entry.artist.isEmpty ? "Up Next" : entry.artist
        case .jam:
            let base = entry.artist.isEmpty ? "YouTube Music" : entry.artist
            if let by = entry.addedBy, !by.isEmpty {
                artistText = "\(base) • Added by \(by)"
            } else {
                artistText = base
            }
        }
        metaLbl.stringValue = entry.isCurrent ? "Now playing • \(artistText)" : artistText
        metaLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        metaLbl.textColor = tone.secondaryText
        metaLbl.maximumNumberOfLines = 1
        metaLbl.usesSingleLineMode = true
        metaLbl.lineBreakMode = .byTruncatingTail
        metaLbl.isEditable = false
        metaLbl.isSelectable = false
        metaLbl.refusesFirstResponder = true

        let textCol = NSStackView(views: [titleLbl, metaLbl])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 0
        textCol.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textCol)

        durationLbl.translatesAutoresizingMaskIntoConstraints = false
        durationLbl.stringValue = entry.duration
        durationLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        durationLbl.textColor = tone.secondaryText
        durationLbl.alignment = .right
        durationLbl.isEditable = false
        durationLbl.isSelectable = false
        durationLbl.refusesFirstResponder = true
        durationLbl.setContentHuggingPriority(.required, for: .horizontal)
        durationLbl.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(durationLbl)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 40),

            playBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            playBtn.centerYAnchor.constraint(equalTo: centerYAnchor),

            textCol.leadingAnchor.constraint(equalTo: playBtn.trailingAnchor, constant: 8),
            textCol.centerYAnchor.constraint(equalTo: centerYAnchor),
            textCol.trailingAnchor.constraint(lessThanOrEqualTo: durationLbl.leadingAnchor, constant: -6),

            durationLbl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            durationLbl.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        // Single-click anywhere on the row to play it.
        let singleClick = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(singleClick)

        // Double-click anywhere on the row to play it.
        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(handleDoubleClick))
        doubleClick.numberOfClicksRequired = 2
        addGestureRecognizer(doubleClick)

        // Drag to reorder: upcoming songs only, and not while a search filter is active.
        if let delegate, !delegate.isLibrarySearchActive, entry.canModify {
            let pan = VerticalPanGestureRecognizer(target: self, action: #selector(handleReorderPan(_:)))
            addGestureRecognizer(pan)
        }
    }

    @objc private func handleClick() {
        delegate?.playUpNextEntry(entry)
    }

    @objc private func handleDoubleClick() {
        delegate?.playUpNextEntry(entry)
    }

    @objc private func handleReorderPan(_ gesture: NSPanGestureRecognizer) {
        guard let delegate = delegate else { return }
        delegate.handleLibraryRowReorderPan(gesture, keyPrefix: "upnext-", storageKey: nil, playlistID: nil)
    }
}
