package app.mooziac.core.playback

import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import androidx.compose.ui.graphics.Color
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.palette.graphics.Palette
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacDatabase
import app.mooziac.core.data.MooziacPreferences
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.discord.DiscordPresenceClient
import app.mooziac.core.jam.JamEvent
import app.mooziac.core.jam.JamRoomSnapshot
import app.mooziac.core.jam.MooziacJamClient
import app.mooziac.core.lyrics.LyricsResult
import app.mooziac.core.lyrics.UnifiedLyricsEngine
import app.mooziac.core.scrobble.ScrobbleManager
import app.mooziac.core.stream.StreamResolver
import app.mooziac.core.sync.AccountSync
import app.mooziac.core.youtube.YouTubeTasteStore
import app.mooziac.core.video.SponsorBlockClient
import app.mooziac.core.video.SponsorSegment
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.BrowseEndpoint
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.WatchEndpoint
import app.mooziac.core.data.toMooziacTrack
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.allowHardware
import coil3.toBitmap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.guava.await
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.supervisorScope
import kotlin.math.abs

enum class MooziacRepeatMode(val label: String) {
    OFF("Repeat Off"),
    ALL("Repeat All"),
    ONE("Repeat One"),
}

data class PlayerUiState(
    val currentTrack: MooziacTrack? = null,
    val queue: List<MooziacTrack> = emptyList(),
    val queueIndex: Int = -1,
    val isPlaying: Boolean = false,
    val isLoading: Boolean = false,
    val playWhenReady: Boolean = false,
    val isBuffering: Boolean = false,
    val isVideoMode: Boolean = false,
    // Audio-only playback still belongs to the YouTube watch queue.
    val isYouTubePlayback: Boolean = isVideoMode,
    val isMiniPlayerDocked: Boolean = false,
    val videoQualityHeight: Int = 1080,
    val availableVideoHeights: List<Int> = emptyList(),
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val speed: Float = 1f,
    val repeatMode: MooziacRepeatMode = MooziacRepeatMode.OFF,
    val isShuffleEnabled: Boolean = false,
    val autoplayEnabled: Boolean = true,
    val isRadioActive: Boolean = false,
    val radioTitle: String? = null,
    val sleepTimerRemainingSec: Int? = null,
    val sleepAtEndOfTrack: Boolean = false,
    val lyrics: LyricsResult? = null,
    val isLyricsLoading: Boolean = false,
    val sponsorSegments: List<SponsorSegment> = emptyList(),
    val meshColors: List<Color> = DefaultMeshColors,
    val isUpgradingQuality: Boolean = false,
    val activeQualitySource: String? = null,
    val activeAddonId: String? = null,
    val activeQualityReason: String? = null,
    val activeQualityLatencyMs: Int = 0,
    val error: String? = null,
) {
    /** Icon state for play/pause buttons: stays on "pause" while the next song loads or buffers. */
    val showsPause: Boolean get() = isPlaying || (playWhenReady && (isLoading || isBuffering))
    val showsLoadingRing: Boolean
        get() = currentTrack != null && error == null && !isPlaying && (isLoading || isBuffering)
    companion object {
        val DefaultMeshColors = listOf(
            Color(0xFF2D142C),
            Color(0xFF510A32),
            Color(0xFF1A1428),
            Color(0xFF0A0A0E),
        )
    }
}

// The incoming track owns the UI while Media3 is empty and its stream is being resolved.
internal fun PlayerUiState.loadingTrack(
    queue: List<MooziacTrack>, index: Int, startMs: Long, playWhenReady: Boolean,
    videoMode: Boolean, isYouTubePlayback: Boolean, miniPlayerDocked: Boolean, videoQualityHeight: Int,
): PlayerUiState {
    val track = queue[index]
    return copy(
        currentTrack = track,
        queue = queue,
        queueIndex = index,
        isYouTubePlayback = isYouTubePlayback,
        videoQualityHeight = videoQualityHeight,
        availableVideoHeights = emptyList(),
        isMiniPlayerDocked = miniPlayerDocked,
        isVideoMode = videoMode,
        positionMs = startMs,
        durationMs = track.durationSec * 1000L,
        isPlaying = false,
        isBuffering = false,
        isLoading = true,
        playWhenReady = playWhenReady,
        error = null,
        lyrics = null,
        isLyricsLoading = !isYouTubePlayback,
        sponsorSegments = emptyList(),
    )
}

internal fun <T> List<T>.moved(from: Int, to: Int): List<T> =
    toMutableList().apply { add(to, removeAt(from)) }

internal fun PlayerUiState.movingQueueItem(from: Int, to: Int): PlayerUiState {
    if (from !in queue.indices || to !in queue.indices || from == to) return this
    val current = when {
        queueIndex == from -> to
        from < queueIndex && queueIndex <= to -> queueIndex - 1
        to <= queueIndex && queueIndex < from -> queueIndex + 1
        else -> queueIndex
    }
    return copy(queue = queue.moved(from, to), queueIndex = current)
}

// Manual Next can extend a station or an online queue, even at its last entry.
internal val PlayerUiState.canSkipNext: Boolean
    get() = queue.isNotEmpty() && (queueIndex < queue.lastIndex || repeatMode == MooziacRepeatMode.ALL ||
        isRadioActive || (autoplayEnabled && !queue.last().isLocal))

// Keep the playing track, history and manual additions when leaving a station.
internal fun PlayerUiState.withoutRadio(recommendations: Set<String>, savedUpcoming: List<MooziacTrack>): PlayerUiState {
    val kept = queue.filterIndexed { index, track -> index <= queueIndex || track.id !in recommendations }
    val alreadyQueued = kept.mapTo(mutableSetOf()) { it.id }
    return copy(
        queue = kept + savedUpcoming.filterNot { it.id in alreadyQueued },
        isRadioActive = false,
        radioTitle = null,
    )
}

class MooziacPlayerCoordinator(
    private val context: Context,
    private val prefs: MooziacPreferences,
    private val db: MooziacDatabase,
    private val accountSync: AccountSync,
    private val streamResolver: StreamResolver,
    private val lyricsEngine: UnifiedLyricsEngine,
    private val sponsorBlock: SponsorBlockClient,
    private val jamClient: MooziacJamClient,
    private val scrobbleManager: ScrobbleManager,
    private val discordClient: DiscordPresenceClient,
    private val ytTaste: YouTubeTasteStore? = null,
    private val videoHeight: () -> Int = { 1080 },
    private val resumeVideo: (String) -> Long = { 0L },
    private val privateVideo: () -> Boolean = { false },
    private val videoFeedback: (String, Boolean) -> Unit = { _, _ -> },
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val _state = MutableStateFlow(PlayerUiState())
    val state: StateFlow<PlayerUiState> = _state.asStateFlow()
    internal val preferredOutput = MutableStateFlow<android.media.AudioDeviceInfo?>(null)

    var controller: MediaController? = null
        private set

    /** True while the desktop is the speaker and this phone is only the remote. */
    internal val casting = MutableStateFlow(false)
    private class PendingCast(val id: String, val startMs: Long, val deadline: Long)
    private var pendingCast: PendingCast? = null
    private var castHoldUntil = 0L
    private var castEndArmedFor: String? = null

    private var connectionJob: Job? = null
    private var positionJob: Job? = null
    private var resolveJob: Job? = null
    private var losslessUpgradeJob: Job? = null
    private var preloadNextJob: Job? = null
    private var volumeFadeJob: Job? = null
    private var preloadedTrackId: String? = null
    private var preloadedLoudnessGain: Float = 1f
    private var sleepTimerJob: Job? = null
    private var autoplayJob: Job? = null
    private var prefetchJob: Job? = null
    private var extrasJob: Job? = null
    private var tasteMixJob: Job? = null
    private var privateSessionEnabled = false
    private class RadioCursor(
        var endpoint: WatchEndpoint? = null,
        var continuation: String? = null,
        var related: BrowseEndpoint? = null,
        var savedUpcoming: List<MooziacTrack> = emptyList(),
        val recommendations: MutableSet<String> = mutableSetOf(),
    )
    private var radio = RadioCursor()

    private data class ParkedSession(
        val state: PlayerUiState,
        val originalQueue: List<MooziacTrack>,
        val radio: RadioCursor,
        val tracker: PlaybackTracker,
    )
    // Exactly one session owns Media3. The inactive one only retains its queue and position.
    private var parked: ParkedSession? = null
    // Only time-sensitive surfaces should collect the full playback clock.
    val displayState = state.map { it.copy(positionMs = 0L) }
        .stateIn(scope, SharingStarted.WhileSubscribed(5_000), _state.value)
    private var sponsorEnabled = false
    private val meshCache = android.util.LruCache<String, List<Color>>(24)

    private val _youtubeMode = MutableStateFlow(false)
    val youtubeMode = _youtubeMode.asStateFlow()
    private var modeChosen = false
    private var consecutivePlaybackErrors: Int = 0
    private var userJustSelectedTrack: Boolean = false
    private var originalQueue: List<MooziacTrack> = emptyList()
    private var applyingJamState = false
    private val musicRoom: JamRoomSnapshot?
        get() = jamClient.snapshot.value.takeIf { it.joined && !_youtubeMode.value }

    private fun guestLocked(): Boolean {
        if (musicRoom?.canControl != false) return false
        android.widget.Toast.makeText(context, "Only the host controls playback", android.widget.Toast.LENGTH_SHORT).show()
        return true
    }
    private var tracker = PlaybackTracker()
    private var autoRetriedTrackId: String? = null
    private var prematureRecoveredTrackId: String? = null
    private var lastObservedTrackId: String? = null
    private var lastObservedPosMs: Long = 0L
    private var lastObservedDurMs: Long = 0L
    private var lastObservedSourceName: String? = null
    private var lastObservedIsExternal: Boolean = false
    private var lastSkippedSponsorKey: String? = null

    private fun resetObservedStream() {
        lastObservedTrackId = null
        lastObservedPosMs = 0L
        lastObservedDurMs = 0L
        lastObservedSourceName = null
        lastObservedIsExternal = false
        lastSkippedSponsorKey = null
    }

    init {
        connectController()
        observeRemote()
        observeJamEvents()
        observePlaybackPrefs()
        observeLikes()
        scope.launch {
            val initial = prefs.youtubeModeFlow.first()
            if (!modeChosen) _youtubeMode.value = initial
        }
    }

    private fun stopActiveMedia() {
        positionJob?.cancel()
        volumeFadeJob?.cancel()
        resolveJob?.cancel()
        losslessUpgradeJob?.cancel()
        preloadNextJob?.cancel()
        preloadedTrackId = null
        preloadedLoudnessGain = 1f
        resetObservedStream()
        AudioPipelineState.resetTrack()
        (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.media?.playingFormat?.value = null
        _state.value = _state.value.copy(
            isUpgradingQuality = false,
            activeQualitySource = null,
            activeAddonId = null,
            activeQualityReason = null,
            activeQualityLatencyMs = 0,
        )
        autoplayJob?.cancel()
        prefetchJob?.cancel()
        extrasJob?.cancel()
        tasteMixJob?.cancel()
        sleepTimerJob?.cancel()
        controller?.apply {
            pause()
            stop()
            clearMediaItems()
            volume = 1f
        }
    }

    fun switchMode(youTube: Boolean) {
        modeChosen = true
        if (_youtubeMode.value == youTube) return
        if (casting.value) endCasting()
        val previous = _state.value
        val position = controller?.takeIf {
            previous.currentTrack != null && it.currentMediaItem?.mediaId == previous.currentTrack.id
        }?.currentPosition?.coerceAtLeast(0L) ?: previous.positionMs
        if (previous.isYouTubePlayback && previous.currentTrack != null && !previous.isLoading) {
            ytTaste?.checkpoint(previous.currentTrack.id, position, previous.durationMs, force = true)
        }
        val incoming = parked
        parked = ParkedSession(
            previous.copy(positionMs = position, isPlaying = false, isLoading = false,
                playWhenReady = false, isBuffering = false, error = null),
            originalQueue, radio, tracker,
        )
        stopActiveMedia()
        val restored = incoming?.state?.copy(autoplayEnabled = previous.autoplayEnabled)
            ?: PlayerUiState(autoplayEnabled = previous.autoplayEnabled)
        originalQueue = incoming?.originalQueue.orEmpty()
        radio = incoming?.radio ?: RadioCursor()
        tracker = incoming?.tracker ?: PlaybackTracker()
        consecutivePlaybackErrors = 0
        autoRetriedTrackId = null
        userJustSelectedTrack = true
        _state.value = restored
        _youtubeMode.value = youTube
        scope.launch { prefs.setYouTubeMode(youTube) }
        controller?.apply {
            repeatMode = if (restored.repeatMode == MooziacRepeatMode.ONE) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            playbackParameters = PlaybackParameters(restored.speed, 1f)
        }
        restored.sleepTimerRemainingSec?.takeIf { it > 0 }?.let { startSleepCountdown(it) }
        restored.currentTrack?.let { track ->
            resolveAndStart(track, restored.isVideoMode, restored.positionMs, playWhenReady = false)
            loadExtras(track, restored.isYouTubePlayback)
        }
    }

    private fun observePlaybackPrefs() {
        scope.launch {
            prefs.playbackFlow.collect { p ->
                sponsorEnabled = p.sponsorBlockEnabled
                crossfadeDurationSec = p.crossfadeSec
                fadeBetweenSongs = p.crossfadeSec > 0
                normalizeLoudness = p.volumeNormalization
                privateSessionEnabled = p.privateSession
                _state.value = _state.value.copy(autoplayEnabled = p.autoplayEnabled)
            }
        }
    }

    // The connection belongs to the coordinator. Skipping a pending song must not cancel it.
    private fun connectController(): Job {
        connectionJob?.takeIf { it.isActive }?.let { return it }
        return scope.launch {
            val token = SessionToken(context, ComponentName(context, MooziacPlaybackService::class.java))
            val mc = runCatching {
                MediaController.Builder(context, token)
                    .setListener(object : MediaController.Listener {
                        override fun onDisconnected(controller: MediaController) {
                            if (this@MooziacPlayerCoordinator.controller !== controller) return
                            this@MooziacPlayerCoordinator.controller = null
                            positionJob?.cancel()
                            _state.value = _state.value.copy(isPlaying = false, isBuffering = false)
                        }
                    })
                    .buildAsync().await()
            }.onFailure { timber.log.Timber.w(it, "Failed to connect to playback service") }
                .getOrNull()?.takeIf { it.isConnected } ?: return@launch
            controller = mc
            mc.addListener(object : Player.Listener {
                private var bufferingWatchdogJob: Job? = null
                private var lastRetriedTrackId: String? = null

                override fun onEvents(player: Player, events: Player.Events) {
                    // While paused, Media3 supplies seeks, timeline changes and the final position.
                    val trackId = _state.value.currentTrack?.id
                    val buffering = player.playbackState == Player.STATE_BUFFERING
                    if (!casting.value && player.currentMediaItem?.mediaId == trackId) {
                        _state.value = _state.value.copy(
                            playWhenReady = player.playWhenReady,
                            isBuffering = buffering,
                        )
                    }
                    if (buffering && player.playWhenReady && trackId != null) {
                        if (bufferingWatchdogJob?.isActive != true) {
                            bufferingWatchdogJob = scope.launch {
                                delay(15_000L)
                                val st = _state.value
                                val stillBuffering = mc.playbackState == Player.STATE_BUFFERING &&
                                    mc.playWhenReady &&
                                    st.currentTrack?.id == trackId &&
                                    !st.isLoading
                                if (stillBuffering) {
                                    if (lastRetriedTrackId != trackId) {
                                        lastRetriedTrackId = trackId
                                        timber.log.Timber.w("Buffering stalled 15s on %s, retrying stream", trackId)
                                        playAt(st.queue, st.queueIndex)
                                    } else {
                                        timber.log.Timber.w("Buffering stalled twice on %s, skipping next", trackId)
                                        skipNext()
                                    }
                                }
                            }
                        }
                    } else {
                        bufferingWatchdogJob?.cancel()
                        bufferingWatchdogJob = null
                    }
                    if (!player.isPlaying) {
                        positionJob?.cancel()
                        updatePosition(player)
                    }
                }

                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    if (casting.value) {
                        // Play from the notification or a headset button: keep the phone silent and control the desktop.
                        if (isPlaying) {
                            mc.pause()
                            togglePlayPause()
                        }
                        return
                    }
                    if (_state.value.currentTrack == null || mc.currentMediaItem?.mediaId != _state.value.currentTrack?.id) return
                    _state.value = _state.value.copy(isPlaying = isPlaying)
                    if (isPlaying) startPositionLoop()
                    else if (_state.value.isYouTubePlayback && mc.playbackState == Player.STATE_READY) {
                        ytTaste?.checkpoint(mc.currentMediaItem?.mediaId.orEmpty(), mc.currentPosition, mc.duration, force = true)
                    }
                    val cur = _state.value.currentTrack
                    if (cur != null && !(_state.value.isYouTubePlayback && privateVideo())) {
                        scope.launch {
                            val flags = prefs.integrationFlagsFlow.first()
                            if (flags.discordEnabled) {
                                discordClient.updatePresence(cur.title, cur.artist, isPlaying, mc.currentPosition, mc.duration)
                            }
                        }
                    }
                }

                // Buffering, audio focus and remote state changes must never pause the whole room.
                override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                    val room = musicRoom ?: return
                    if (reason != Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST || applyingJamState ||
                        !room.canControl || room.currentTrack == null || room.isPlaying == playWhenReady || _state.value.isLoading ||
                        room.currentTrack.id != mc.currentMediaItem?.mediaId) return
                    val seconds = mc.currentPosition.coerceAtLeast(0L) / 1000.0
                    if (playWhenReady) jamClient.publishPlay(seconds) else jamClient.publishPause(seconds)
                }

                override fun onPositionDiscontinuity(
                    oldPosition: Player.PositionInfo,
                    newPosition: Player.PositionInfo,
                    reason: Int,
                ) {
                    if (reason == Player.DISCONTINUITY_REASON_AUTO_TRANSITION && oldPosition.mediaItem != null) {
                        val oldId = oldPosition.mediaItem?.mediaId
                        if (oldId != null && oldId == lastObservedTrackId) {
                            lastObservedPosMs = maxOf(lastObservedPosMs, oldPosition.positionMs.coerceAtLeast(0L))
                        }
                    }
                }

                override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                    val nextId = mediaItem?.mediaId ?: return
                    if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_SEEK &&
                        nextId == _state.value.currentTrack?.id &&
                        mc.currentMediaItemIndex > 0
                    ) {
                        // Trim finished item after async seekToNextMediaItem() completes over Binder IPC.
                        mc.removeMediaItems(0, mc.currentMediaItemIndex)
                        return
                    }
                    if (reason != Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) return
                    if (_state.value.currentTrack?.id == nextId) return
                    val active = _state.value.currentTrack
                    if (active != null && tryRecoverPrematureAddonEnd(active, lastObservedPosMs, lastObservedDurMs)) {
                        return
                    }
                    handleAutoTransition(nextId)
                }

                override fun onPlaybackStateChanged(playbackState: Int) {
                    val active = _state.value.currentTrack ?: return
                    if (mc.currentMediaItem?.mediaId != active.id) return
                    if (playbackState == Player.STATE_READY) {
                        consecutivePlaybackErrors = 0
                        userJustSelectedTrack = false
                    } else if (playbackState == Player.STATE_ENDED && mc.playWhenReady) {
                        if (_state.value.isYouTubePlayback) ytTaste?.checkpoint(active.id, mc.currentPosition, mc.duration, force = true)
                        val endPosMs = maxOf(mc.currentPosition.coerceAtLeast(0L), lastObservedPosMs)
                        val durMs = mc.duration.takeIf { it > 0L } ?: lastObservedDurMs.takeIf { it > 0L } ?: (active.durationSec * 1000L)
                        if (tryRecoverPrematureAddonEnd(active, endPosMs, durMs)) return
                        handleTrackEnded()
                    }
                }

                override fun onPlayerError(error: PlaybackException) {
                    if (casting.value) return
                    timber.log.Timber.e(error, "ExoPlayer playback error: %s", error.errorCodeName)
                    val failing = _state.value.currentTrack ?: return
                    if (mc.currentMediaItem?.mediaId != failing.id) return
                    // Detect servers/workers that cap responses (e.g., 4 MiB Range-ignored):
                    // stop looping on the broken addon, mark it truncated, and fail over cleanly!
                    var cause: Throwable? = error.cause
                    var rangeIgnoredMsg: String? = null
                    while (cause != null) {
                        if (cause is RangeIgnoredException || cause.message?.contains("Content-Range mismatch") == true) {
                            rangeIgnoredMsg = cause.message ?: "Server ignored Range header"
                            break
                        }
                        cause = cause.cause
                    }
                    if (rangeIgnoredMsg != null && !failing.isLocal && !_state.value.isVideoMode) {
                        val failedAddonId = _state.value.activeAddonId
                        val failedSrcName = _state.value.activeQualitySource ?: "Addon"
                        val failedHost = mc.currentMediaItem?.localConfiguration?.uri?.host.orEmpty()
                        val resumeMs = maxOf(mc.currentPosition.coerceAtLeast(0L), lastObservedPosMs)
                        app.mooziac.core.stream.ExternalAudioProvider.markStreamTruncated(
                            addonId = failedAddonId,
                            videoId = failing.id,
                            host = failedHost,
                            reason = "Server only served first 4 MB (Range ignored)",
                        )
                        failoverFromBrokenAddon(failing, resumeMs, "$failedSrcName only served first 4 MB")
                        return
                    }
                    // Changing songs cannot fix a player or audio output failure.
                    val playerFailure = when (error.errorCode) {
                        PlaybackException.ERROR_CODE_UNSPECIFIED,
                        PlaybackException.ERROR_CODE_FAILED_RUNTIME_CHECK,
                        PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED,
                        PlaybackException.ERROR_CODE_AUDIO_TRACK_WRITE_FAILED -> true
                        else -> false
                    }
                    if (!mc.playWhenReady || playerFailure) {
                        _state.value = _state.value.copy(isPlaying = false, isLoading = false, error = error.errorCodeName)
                        return
                    }
                    if (!failing.isLocal && autoRetriedTrackId != failing.id) {
                        // Stream URLs expire / get rejected by the CDN: re-resolve once before giving up.
                        autoRetriedTrackId = failing.id
                        streamResolver.invalidate(failing.id)
                        resolveAndStart(
                            failing,
                            videoMode = _state.value.isVideoMode,
                            seekMs = mc.currentPosition.coerceAtLeast(0L),
                        )
                        return
                    }
                    if (shouldRecoverWithSkip()) {
                        skipNext()
                    } else {
                        _state.value = _state.value.copy(
                            isLoading = false,
                            error = error.localizedMessage ?: error.errorCodeName,
                        )
                    }
                }
            })
            if (mc.isPlaying) startPositionLoop() else updatePosition(mc)
        }.also { connectionJob = it }
    }

    private fun updatePosition(player: Player) {
        // The desktop owns the clock while casting; the paused local player must not overwrite it.
        if (casting.value) return
        val state = _state.value
        val track = state.currentTrack ?: return
        if (player.currentMediaItem?.mediaId != track.id) return
        val pos = player.currentPosition.coerceAtLeast(0L)
        val dur = player.duration.takeIf { it > 0 } ?: track.durationSec * 1000L
        if (state.positionMs != pos || state.durationMs != dur) {
            _state.value = state.copy(positionMs = pos, durationMs = dur)
        }
        if (lastObservedTrackId != track.id) {
            lastObservedTrackId = track.id
            lastObservedPosMs = pos
            lastObservedDurMs = dur
        } else {
            lastObservedPosMs = pos
            if (dur > 0L) lastObservedDurMs = dur
        }
        lastObservedSourceName = state.activeQualitySource
        lastObservedIsExternal = !track.isLocal && !state.isVideoMode &&
            (state.activeAddonId != null || (!state.activeQualitySource.isNullOrBlank() && state.activeQualitySource != "YouTube Music"))
        if (!player.isPlaying) return
        if (state.isYouTubePlayback && !state.isLoading) ytTaste?.checkpoint(track.id, pos, dur)

        if (volumeFadeJob?.isActive != true && (state.sleepTimerRemainingSec ?: 5) > 4) {
            val fadeSec = crossfadeDurationSec.coerceIn(0, 12)
            val fadeMs = fadeSec * 1000L
            val edge = if (fadeBetweenSongs && fadeSec > 0 && dur > fadeMs * 2L) {
                val t = (minOf(pos, dur - pos) / fadeMs.toFloat()).coerceIn(0.02f, 1f)
                // Equal-power sin curve avoids the perceived volume dip of linear fades.
                kotlin.math.sin(t * (kotlin.math.PI.toFloat() / 2f)).coerceIn(0.02f, 1f)
            } else 1f
            val target = (if (normalizeLoudness) loudnessGain else 1f) * edge
            if (kotlin.math.abs(player.volume - target) > 0.004f) player.volume = target
        }
        if (sponsorEnabled && dur > 0L) {
            state.sponsorSegments.firstOrNull { pos >= it.startMs && pos < minOf(it.endMs, dur) - 250L }
                ?.let { seg ->
                    val segKey = "${track.id}:${seg.startMs}:${seg.endMs}"
                    if (lastSkippedSponsorKey != segKey) {
                        lastSkippedSponsorKey = segKey
                        val targetMs = seg.endMs.coerceAtMost((dur - 250L).coerceAtLeast(0L))
                        if (targetMs > pos) player.seekTo(targetMs)
                    }
                }
        }
        if (state.isVideoMode && !track.isLocal && tracker.takeEngagement(pos, dur)) {
            ytTaste?.markEngaged(track.id)
        }
        if (!privateSessionEnabled && !(state.isYouTubePlayback && privateVideo()) && tracker.takeScrobble(pos, dur)) {
            val started = tracker.startedAtSec
            scope.launch(Dispatchers.IO) {
                val flags = prefs.integrationFlagsFlow.first()
                scrobbleManager.scrobbleTrack(track, started, flags.lastFmEnabled, flags.listenBrainzEnabled)
            }
        }
    }

    private fun startPositionLoop() {
        positionJob?.cancel()
        val player = controller ?: return
        positionJob = scope.launch {
            while (isActive && player.isPlaying) {
                updatePosition(player)
                val st = _state.value
                val fadeMs = crossfadeDurationSec.coerceIn(0, 12) * 1000L
                val inFadeWindow = fadeBetweenSongs && fadeMs > 0L && st.durationMs > fadeMs * 2L &&
                    (st.positionMs < fadeMs || (st.durationMs - st.positionMs) < fadeMs)
                delay(if (inFadeWindow) 50L else if (prefs.lowPower.value) 500L else 250L)
            }
        }
    }

    fun playTrack(track: MooziacTrack, queue: List<MooziacTrack> = listOf(track), videoMode: Boolean = false) {
        playSelection(track, queue, videoMode, if (videoMode) resumeVideo(track.id) else 0L)
    }

    /** Plays [track] and seeds an algorithm-based radio queue from it (used for Search results). */
    fun playTrackWithRadio(track: MooziacTrack) {
        if (track.isLocal) {
            playTrack(track, listOf(track))
            return
        }
        if (jamClient.snapshot.value.joined && !jamClient.snapshot.value.canControl) {
            jamClient.enqueue(track)
            android.widget.Toast.makeText(context, "Added to the Lounge queue", android.widget.Toast.LENGTH_SHORT).show()
            return
        }
        tasteMixJob?.cancel()
        startRadio(track)
    }

    internal fun playAsMusic(track: MooziacTrack, ms: Long) {
        playSelection(track, listOf(track), false, ms)
    }

    internal fun watchInLounge(track: MooziacTrack, ms: Long) {
        val room = jamClient.snapshot.value
        if (!room.canControl) return
        switchMode(false)
        originalQueue = listOf(track)
        radio = RadioCursor()
        startTrack(originalQueue, 0, videoMode = true, isYouTubePlayback = false, startMs = ms)
    }

    fun playHomeVideo(track: MooziacTrack, queue: List<MooziacTrack>, resumeMs: Long) {
        playSelection(track, queue, true, resumeMs.coerceAtLeast(0L))
    }

    private fun playSelection(track: MooziacTrack, queue: List<MooziacTrack>, videoMode: Boolean, resumeMs: Long) {
        if (!videoMode && jamClient.snapshot.value.joined && !jamClient.snapshot.value.canControl) {
            if (!track.isLocal) jamClient.enqueue(track)
            android.widget.Toast.makeText(context, if (track.isLocal) "Only the host controls playback"
                else "Added to the Lounge queue", android.widget.Toast.LENGTH_SHORT).show()
            return
        }
        switchMode(videoMode)
        consecutivePlaybackErrors = 0
        autoRetriedTrackId = null
        userJustSelectedTrack = true
        tasteMixJob?.cancel()
        radio = RadioCursor()
        _state.value = _state.value.copy(isRadioActive = false, radioTitle = null)
        val baseQueue = queue.ifEmpty { listOf(track) }
        originalQueue = baseQueue
        val activeQueue = if (_state.value.isShuffleEnabled) {
            listOf(track) + baseQueue.filter { it.id != track.id }.shuffled()
        } else {
            baseQueue
        }
        val index = activeQueue.indexOfFirst { it.id == track.id }.let { if (it >= 0) it else 0 }
        startTrack(activeQueue, index, videoMode = videoMode, startMs = resumeMs)
    }

    /** Changes target resolution for active YouTube video stream without losing playback position. */
    fun setVideoQuality(height: Int) {
        val cur = _state.value.currentTrack ?: return
        val pos = controller?.takeIf { it.currentMediaItem?.mediaId == cur.id }?.currentPosition ?: _state.value.positionMs
        userJustSelectedTrack = true
        _state.value = _state.value.copy(videoQualityHeight = height)
        if (_state.value.isVideoMode) {
            resolveAndStart(cur, videoMode = true, seekMs = pos, playWhenReady = controller?.playWhenReady == true)
        }
    }

    fun toggleVideoMode() {
        val cur = _state.value.currentTrack ?: return
        val nextVideo = !_state.value.isVideoMode
        val pos = controller?.takeIf { it.currentMediaItem?.mediaId == cur.id }?.currentPosition ?: _state.value.positionMs
        userJustSelectedTrack = true
        resolveAndStart(cur, videoMode = nextVideo, seekMs = pos, playWhenReady = controller?.playWhenReady == true)
    }

    fun retryCurrent() {
        val cur = _state.value.currentTrack ?: return
        consecutivePlaybackErrors = 0
        userJustSelectedTrack = true
        streamResolver.invalidate(cur.id)
        resolveAndStart(cur, videoMode = _state.value.isVideoMode, seekMs = _state.value.positionMs)
    }

    /** Starts an infinite YouTube Music Radio queue seeded by [seed] (without restarting if [seed] is already playing). */
    fun toggleRadio(seed: MooziacTrack? = _state.value.currentTrack) {
        val state = _state.value
        if (state.isRadioActive && seed?.id == state.currentTrack?.id) {
            stopRadio()
        } else if (seed != null) {
            tasteMixJob?.cancel()
            startRadio(seed)
        }
    }

    private fun stopRadio() {
        val state = _state.value
        val waitingForNext = autoplayJob?.isActive == true
        tasteMixJob?.cancel()
        prefetchJob?.cancel()
        autoplayJob?.cancel()
        val restored = state.withoutRadio(radio.recommendations, radio.savedUpcoming)
        radio = RadioCursor()
        originalQueue = restored.queue
        _state.value = if (waitingForNext) restored.copy(isLoading = false) else restored
    }

    private fun startRadio(seed: MooziacTrack) {
        switchMode(false)
        consecutivePlaybackErrors = 0
        userJustSelectedTrack = true
        val current = _state.value.currentTrack
        val sameCurrent = current != null && current.id == seed.id
        radio = RadioCursor(WatchEndpoint(videoId = seed.id, playlistId = "RDAMVM${seed.id}"))
        prefetchJob?.cancel()
        autoplayJob?.cancel()

        val radioLabel = "${seed.title} Radio"
        if (sameCurrent) {
            radio.savedUpcoming = _state.value.queue.drop(_state.value.queueIndex + 1)
            val curQ = _state.value.queue.take((_state.value.queueIndex + 1).coerceAtLeast(1)).ifEmpty { listOf(seed) }
            originalQueue = curQ
            _state.value = _state.value.copy(
                queue = curQ,
                queueIndex = curQ.lastIndex,
                isMiniPlayerDocked = false,
                isRadioActive = true,
                radioTitle = radioLabel,
            )
            prefetchJob = scope.launch {
                val recs = fetchTasteRecommendations(seed, curQ.map { it.id }.toSet())
                if (isActive && recs.isNotEmpty() && _state.value.currentTrack?.id == seed.id) {
                    appendUpNext(recs)
                }
            }
        } else {
            originalQueue = listOf(seed)
            _state.value = _state.value.copy(isRadioActive = true, radioTitle = radioLabel)
            playAt(listOf(seed), 0, videoMode = false)
        }
    }

    /** Launches a taste-matched radio station seeded by recent/liked history or YouTube home picks. */
    fun toggleTasteMix() {
        if (_state.value.isRadioActive) return stopRadio()
        tasteMixJob?.cancel()
        tasteMixJob = scope.launch {
            val seed = withContext(Dispatchers.IO) {
                db.fetchRecentTracks(10).firstOrNull { !it.isLocal }
                    ?: db.fetchLikedTracks().firstOrNull { !it.isLocal }
                    ?: YouTube.home().getOrNull()?.sections
                        ?.flatMap { it.items }
                        ?.filterIsInstance<SongItem>()
                        ?.firstOrNull()
                        ?.toMooziacTrack()
            }
            if (isActive && seed != null) {
                startRadio(seed)
            }
        }
    }

    internal fun addMusicToVideoQueue(track: MooziacTrack): Boolean {
        val song = track.copy(queueAudioOnly = true)
        if (_state.value.isYouTubePlayback) {
            addToQueue(song)
            return true
        }
        val old = parked?.takeIf { it.state.isYouTubePlayback && it.state.queue.isNotEmpty() } ?: return false
        parked = old.copy(state = old.state.copy(queue = old.state.queue + song), originalQueue = old.originalQueue + song)
        return true
    }

    fun playNext(track: MooziacTrack) = insertInQueue(track, next = true)

    fun addToQueue(track: MooziacTrack) = insertInQueue(track, next = false)

    private fun insertInQueue(track: MooziacTrack, next: Boolean) {
        if (musicRoom != null && !track.isLocal) {
            jamClient.enqueue(track, next)
            return
        }
        val st = _state.value
        if (st.queue.isEmpty()) return playTrack(track, videoMode = _youtubeMode.value)
        val q = st.queue.toMutableList()
        q.add(if (next) (st.queueIndex + 1).coerceIn(0, q.size) else q.size, track)
        originalQueue = originalQueue + track
        _state.value = st.copy(queue = q)
        if (next || preloadedTrackId == null) {
            if (next) clearPreloadedNext()
            preloadNextInExoPlayer()
        }
    }

    private val smartShuffle = SmartShuffleTracker()

    fun playList(tracks: List<MooziacTrack>, shuffle: Boolean = false) {
        if (tracks.isEmpty()) return
        switchMode(false)
        _state.value = _state.value.copy(isShuffleEnabled = shuffle)
        val firstTrack = if (shuffle) {
            val pickIdx = smartShuffle.pickNextIndex(tracks.map { it.id }, -1) ?: 0
            tracks[pickIdx]
        } else {
            smartShuffle.markPlayed(tracks.first().id)
            tracks.first()
        }
        playTrack(firstTrack, tracks)
    }

    fun appendTracks(tracks: List<MooziacTrack>) {
        if (tracks.isEmpty()) return
        if (_state.value.queue.isEmpty()) return playList(tracks)
        originalQueue = originalQueue + tracks
        _state.value = _state.value.copy(queue = _state.value.queue + tracks)
    }

    fun clearUpcoming() {
        val state = _state.value
        if (state.queueIndex !in state.queue.indices) return
        prefetchJob?.cancel()
        autoplayJob?.cancel()
        radio = RadioCursor()
        val retained = state.queue.take(state.queueIndex + 1)
        originalQueue = retained
        _state.value = state.copy(queue = retained, isRadioActive = false, radioTitle = null)
        clearPreloadedNext()
    }

    fun localFileDeleted(track: MooziacTrack) {
        if (!track.isLocal) return
        fun List<MooziacTrack>.remaining() = filterNot { it.isLocal && it.id == track.id }
        fun PlayerUiState.pruned(): PlayerUiState {
            val left = queue.remaining()
            val idx = queue.take(queueIndex.coerceAtLeast(0)).remaining().size
            if (currentTrack?.id != track.id) return copy(queue = left, queueIndex = if (currentTrack == null) -1 else idx)
            val next = left.getOrNull(idx) ?: return PlayerUiState(autoplayEnabled = autoplayEnabled)
            return copy(queue = left, queueIndex = idx, currentTrack = next, positionMs = 0,
                durationMs = next.durationSec * 1000L, lyrics = null, sponsorSegments = emptyList(), error = null)
        }
        parked = parked?.let { old ->
            old.copy(state = old.state.pruned(), originalQueue = old.originalQueue.remaining(),
                tracker = if (old.state.currentTrack?.id == track.id) PlaybackTracker() else old.tracker)
        }
        radio.savedUpcoming = radio.savedUpcoming.remaining()
        parked?.radio?.let { it.savedUpcoming = it.savedUpcoming.remaining() }
        val current = _state.value
        val updated = current.pruned()
        originalQueue = originalQueue.remaining()
        if (current.currentTrack?.id == track.id) {
            val resume = controller?.playWhenReady == true
            stopActiveMedia()
            _state.value = updated
            if (updated.currentTrack != null) {
                startTrack(updated.queue, updated.queueIndex, videoMode = false, playWhenReady = resume)
            } else originalQueue = emptyList()
        } else _state.value = updated
    }

    fun removeFromQueue(index: Int) {
        val st = _state.value
        if (index == st.queueIndex || index !in st.queue.indices) return
        originalQueue = originalQueue - st.queue[index]
        _state.value = st.copy(
            queue = st.queue.filterIndexed { i, _ -> i != index },
            queueIndex = if (index < st.queueIndex) st.queueIndex - 1 else st.queueIndex,
        )
        if (index == st.queueIndex + 1) {
            clearPreloadedNext()
            preloadNextInExoPlayer()
        }
    }

    // Publish one complete move. A stale drag must not move a different song after a queue change.
    internal fun moveInQueue(from: Int, to: Int, expectedQueue: List<MooziacTrack>): Boolean {
        val current = _state.value
        if (current.queue != expectedQueue) return false
        val moved = current.movingQueueItem(from, to)
        if (moved === current) return false
        _state.value = moved
        if (moved.queue.getOrNull(moved.queueIndex + 1)?.id != preloadedTrackId) {
            clearPreloadedNext()
            preloadNextInExoPlayer()
        }
        return true
    }

    fun setMiniPlayerDocked(docked: Boolean) {
        val current = _state.value
        if (current.currentTrack != null && !current.isYouTubePlayback) {
            _state.value = current.copy(isMiniPlayerDocked = docked)
        }
    }

    fun playAt(queue: List<MooziacTrack>, index: Int, videoMode: Boolean = false) {
        switchMode(videoMode)
        startTrack(queue, index, videoMode = videoMode && queue.getOrNull(index)?.queueAudioOnly != true, isYouTubePlayback = videoMode)
    }

    /** Use the live queue so a delayed tap cannot start a different song after a reorder. */
    fun selectQueuedTrack(index: Int, trackId: String) {
        val current = _state.value
        if (current.isYouTubePlayback || current.queue.getOrNull(index)?.id != trackId) return
        userJustSelectedTrack = true
        consecutivePlaybackErrors = 0
        advanceInQueue(current.queue, index)
    }

    /** "Play on desktop": move the current song and position there and silence the phone. */
    fun startCasting() {
        if (casting.value || !app.mooziac.core.connect.MooziacConnectClient.state.value.connected) return
        val st = _state.value
        val track = st.currentTrack ?: return
        if (track.isLocal || st.isVideoMode || musicRoom != null) {
            android.widget.Toast.makeText(context, "Only online songs outside a Lounge can play on the computer", android.widget.Toast.LENGTH_SHORT).show()
            return
        }
        val position = controller?.takeIf { it.currentMediaItem?.mediaId == track.id }?.currentPosition ?: st.positionMs
        val found = st.queue.indexOfFirst { it.id == track.id }
        casting.value = true
        if (found >= 0) castTrack(st.queue, found, position, st.isMiniPlayerDocked)
        else castTrack(listOf(track), 0, position, st.isMiniPlayerDocked)
    }

    /** "This phone": pause the desktop and resume here from the same position. */
    fun stopCasting() {
        if (!casting.value) return
        val st = _state.value
        endCasting()
        startTrack(st.queue, st.queueIndex, videoMode = false, playWhenReady = st.isPlaying, startMs = st.positionMs)
    }

    private fun endCasting() {
        casting.value = false
        pendingCast = null
        app.mooziac.core.connect.MooziacConnectClient.sendCommand("pause")
    }

    private fun castTrack(queue: List<MooziacTrack>, index: Int, startMs: Long, miniPlayerDocked: Boolean) {
        val track = queue.getOrNull(index) ?: return
        positionJob?.cancel()
        volumeFadeJob?.cancel()
        resolveJob?.cancel()
        losslessUpgradeJob?.cancel()
        preloadNextJob?.cancel()
        preloadedTrackId = null
        controller?.let {
            it.pause()
            it.volume = 1f
            if (it.mediaItemCount > 1) it.removeMediaItems(1, it.mediaItemCount)
        }
        if (originalQueue.none { it.id == track.id }) originalQueue = queue
        pendingCast = PendingCast(track.id, startMs, android.os.SystemClock.elapsedRealtime() + 8_000L)
        castEndArmedFor = null
        _state.value = _state.value.loadingTrack(
            queue, index, startMs, true, false, false, miniPlayerDocked,
            videoQualityHeight = _state.value.videoQualityHeight,
        ).copy(isLoading = false, isPlaying = true)
        app.mooziac.core.connect.MooziacConnectClient.transferPlayback(
            videoId = track.id,
            title = track.title,
            artist = track.artist,
            artworkUrl = track.artworkUrl,
            positionMs = startMs,
            isPlaying = true,
        )
        loadExtras(track, false)
        maybePrefetchUpNext(queue, index)
    }

    // Ignore state the desktop sent before it received our last command.
    private fun holdRemoteClock() {
        castHoldUntil = android.os.SystemClock.elapsedRealtime() + 1_500L
    }

    private fun observeRemote() {
        scope.launch {
            app.mooziac.core.connect.MooziacConnectClient.state.collect { remote ->
                if (!casting.value) return@collect
                if (!remote.connected) {
                    casting.value = false
                    pendingCast = null
                    val st = _state.value
                    startTrack(st.queue, st.queueIndex, videoMode = false, playWhenReady = false, startMs = st.positionMs)
                    android.widget.Toast.makeText(context, "Computer disconnected. Paused on this phone.", android.widget.Toast.LENGTH_SHORT).show()
                    return@collect
                }
                if (remote.videoId.isBlank()) return@collect
                val now = android.os.SystemClock.elapsedRealtime()
                pendingCast?.let { p ->
                    val arrived = remote.videoId == p.id && remote.positionMs >= p.startMs - 3_000L
                    if (!arrived && now < p.deadline) return@collect
                    pendingCast = null
                }
                if (remote.videoId != _state.value.currentTrack?.id) adoptRemoteTrack(remote)
                val st = _state.value
                val held = now < castHoldUntil
                val duration = remote.durationMs.takeIf { it > 0 } ?: st.durationMs
                val playing = if (held) st.isPlaying else remote.isPlaying
                // Keep Android's AudioPipelineState & badge synced to the remote PC stream specs instead of stale phone 48 kHz.
                val remoteCodec = when {
                    remote.mimeType.contains("flac", true) -> "FLAC"
                    remote.mimeType.contains("alac", true) -> "ALAC"
                    remote.mimeType.contains("wav", true) -> "WAV"
                    remote.mimeType.contains("opus", true) -> "Opus"
                    remote.mimeType.contains("mp4", true) || remote.mimeType.contains("aac", true) -> "AAC"
                    remote.mimeType.contains("mpeg", true) || remote.mimeType.contains("mp3", true) -> "MP3"
                    else -> ""
                }
                if (remote.activeSource.isNotBlank() || remote.sampleRateHz > 0 || remote.bitrateKbps > 0 || remoteCodec.isNotBlank()) {
                    AudioPipelineState.inputSampleRateHz = remote.sampleRateHz
                    AudioPipelineState.inputBitDepth = remote.bitDepth
                    AudioPipelineState.inputBitrateKbps = remote.bitrateKbps
                    AudioPipelineState.inputCodec = remoteCodec
                    AudioPipelineState.inputFileSizeBytes = 0L
                }
                val remoteFmt = buildList {
                    if (remote.isLossless && remote.bitDepth >= 24) add("${remote.bitDepth}-bit")
                    else if (remote.isLossless && remote.bitDepth > 0) add("${remote.bitDepth}-bit")
                    if (remote.sampleRateHz > 0) {
                        val khz = remote.sampleRateHz / 1000.0
                        add(if (khz % 1.0 == 0.0) "${khz.toInt()} kHz" else String.format(java.util.Locale.US, "%.1f kHz", khz))
                    }
                    if (remoteCodec.isNotBlank()) add(remoteCodec)
                    else if (remote.qualityLabel.isNotBlank()) add(remote.qualityLabel)
                    if (remote.bitrateKbps > 0 && !remote.isLossless) add("${remote.bitrateKbps} kbps")
                }.joinToString(" · ")
                if (remoteFmt.isNotBlank()) {
                    (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.media?.playingFormat?.value = remoteFmt
                }
                _state.value = st.copy(
                    positionMs = if (held) st.positionMs else remote.positionMs,
                    durationMs = duration,
                    isPlaying = playing,
                    playWhenReady = playing,
                    isLoading = false,
                    isBuffering = false,
                    activeQualitySource = remote.activeSource.ifBlank { st.activeQualitySource },
                    activeAddonId = if (remote.activeSource.isNotBlank()) remote.activeAddonId else st.activeAddonId,
                )
                if (held || duration < 10_000L) return@collect
                // Move to the phone's next song just before the desktop picks one of its own.
                val expected = (st.currentTrack?.durationSec ?: 0) * 1000L
                if (expected > 0 && kotlin.math.abs(duration - expected) > 5_000L) return@collect
                if (remote.positionMs < duration - 5_000L) {
                    castEndArmedFor = remote.videoId
                } else if (remote.isPlaying && remote.positionMs >= duration - 1_500L && castEndArmedFor == remote.videoId) {
                    castEndArmedFor = null
                    when {
                        st.sleepAtEndOfTrack -> {
                            _state.value = _state.value.copy(sleepAtEndOfTrack = false, sleepTimerRemainingSec = null)
                            togglePlayPause()
                        }
                        st.repeatMode == MooziacRepeatMode.ONE -> seekTo(0L)
                        else -> skipNext()
                    }
                }
            }
        }
    }

    /** Someone changed the song on the desktop: show it on the phone too. */
    private fun adoptRemoteTrack(remote: app.mooziac.core.connect.RemotePlaybackState) {
        val st = _state.value
        var queue = st.queue
        var index = queue.indexOfFirst { it.id == remote.videoId }
        if (index < 0) {
            index = (st.queueIndex + 1).coerceIn(0, queue.size)
            val added = MooziacTrack(
                id = remote.videoId,
                title = remote.title,
                artist = remote.artist,
                artworkUrl = remote.artworkUrl,
                durationSec = (remote.durationMs / 1000L).toInt(),
            )
            queue = queue.toMutableList().apply { add(index, added) }
            originalQueue = originalQueue + added
        }
        _state.value = st.copy(currentTrack = queue[index], queue = queue, queueIndex = index, lyrics = null)
        loadExtras(queue[index], false)
    }

    // Skips and autoplay keep the queue's origin and the player's placement.
    private fun advanceInQueue(queue: List<MooziacTrack>, index: Int) {
        val current = _state.value
        startTrack(
            queue, index, videoMode = when {
                !current.isYouTubePlayback -> current.isVideoMode
                queue.getOrNull(index)?.queueAudioOnly == true -> false
                current.currentTrack?.queueAudioOnly == true -> true
                else -> current.isVideoMode
            },
            isYouTubePlayback = current.isYouTubePlayback,
            miniPlayerDocked = current.isMiniPlayerDocked,
        )
    }

    private fun startTrack(
        queue: List<MooziacTrack>,
        index: Int,
        videoMode: Boolean,
        isYouTubePlayback: Boolean = videoMode,
        miniPlayerDocked: Boolean = false,
        playWhenReady: Boolean = true,
        startMs: Long = 0L,
    ) {
        val track = queue.getOrNull(index) ?: return
        if (!applyingJamState && !isYouTubePlayback && guestLocked()) return
        if (casting.value) {
            if (!videoMode && !isYouTubePlayback && !track.isLocal && app.mooziac.core.connect.MooziacConnectClient.state.value.connected) {
                castTrack(queue, index, startMs, miniPlayerDocked)
                return
            }
            // Device files and videos cannot be sent to the desktop.
            endCasting()
        }
        positionJob?.cancel()
        volumeFadeJob?.cancel()
        prefetchJob?.cancel()
        autoplayJob?.cancel()
        if (originalQueue.isEmpty() || originalQueue.none { it.id == track.id }) {
            originalQueue = queue
        }

        // Fast-path: if the next track is already preloaded in ExoPlayer, skip instantly with zero prepare() gap.
        val mc = controller?.takeIf { it.isConnected }
        val hasPreloadedTarget = !videoMode && !isYouTubePlayback && musicRoom == null &&
            startMs == 0L && playWhenReady &&
            mc != null && mc.currentMediaItemIndex == 0 && mc.mediaItemCount > 1 &&
            mc.getMediaItemAt(1).mediaId == track.id && preloadedTrackId == track.id
        if (hasPreloadedTarget && mc != null) {
            resolveJob?.cancel()
            losslessUpgradeJob?.cancel()
            preloadNextJob?.cancel()
            resetObservedStream()
            val targetGain = preloadedLoudnessGain
            preloadedTrackId = null
            preloadedLoudnessGain = 1f
            loudnessGain = targetGain
            tracker = PlaybackTracker()
            if (autoRetriedTrackId != track.id) autoRetriedTrackId = null
            val targetVol = if (normalizeLoudness) loudnessGain else 1f
            _state.value = _state.value.loadingTrack(
                queue, index, 0L, true, false, false, miniPlayerDocked,
                videoQualityHeight = _state.value.videoQualityHeight,
            ).copy(
                isLoading = false,
                isBuffering = false,
                isPlaying = true,
                isUpgradingQuality = false,
                activeQualitySource = null,
            )
            mc.seekToNextMediaItem()
            // seekToNextMediaItem() is async over Binder IPC; onMediaItemTransition trims index 0 when ready.
            if (mc.currentMediaItemIndex > 0 && mc.currentMediaItem?.mediaId == track.id) {
                mc.removeMediaItems(0, mc.currentMediaItemIndex)
            }
            mc.volume = targetVol
            mc.playWhenReady = true
            mc.play()
            if (!applyingJamState && musicRoom?.canControl == true) {
                jamClient.publishTrack(track, 0.0, true)
            }
            val artUri = ArtworkUrl.highRes(track.artworkUrl, track.id, 1080)
                .takeIf { it.isNotBlank() }
                ?.let { runCatching { Uri.parse(it) }.getOrNull() }
            if (!track.isLocal) tryUpgradeToExternalLossless(track, artUri)
            recordStartedTrack(track, fromYouTube = false, seekMs = 0L)
            loadExtras(track, false)
            maybePrefetchUpNext(queue, index)
            preloadNextInExoPlayer()
            return
        }

        clearPreloadedNext(mc)
        _state.value = _state.value.loadingTrack(
            queue, index, startMs, playWhenReady, videoMode, isYouTubePlayback, miniPlayerDocked,
            videoQualityHeight = if (isYouTubePlayback) {
                val chosen = if ((context.applicationContext as? app.mooziac.MooziacApp)?.graph?.let { g ->
                    if (g.media.homeNetwork().wifi) g.videos.options.wifi else g.videos.options.mobile
                } == 0) 0 else videoHeight()
                chosen
            } else _state.value.videoQualityHeight,
        )
        // A slow or failed lookup must never leave the last song audible under the new artwork.
        mc?.takeIf { it.mediaItemCount > 0 }?.apply {
            stop()
            clearMediaItems()
        }
        tracker = PlaybackTracker()
        if (autoRetriedTrackId != track.id) autoRetriedTrackId = null
        if (prematureRecoveredTrackId != track.id) prematureRecoveredTrackId = null
        resetObservedStream()

        if (!applyingJamState && musicRoom?.canControl == true) {
            jamClient.publishTrack(track, startMs / 1000.0, playWhenReady)
        }

        resolveAndStart(track, videoMode = videoMode, seekMs = startMs, playWhenReady = playWhenReady)
        loadExtras(track, isYouTubePlayback)
        maybePrefetchUpNext(queue, index)
    }

    fun toggleVideoModeUnused() = Unit

    private fun shouldRecoverWithSkip(): Boolean {
        if (musicRoom?.isHost == false) return false
        if (userJustSelectedTrack) return false
        val st = _state.value
        if (!st.canSkipNext || consecutivePlaybackErrors >= 3) return false
        consecutivePlaybackErrors += 1
        return true
    }

    private fun failoverFromBrokenAddon(track: MooziacTrack, resumePosMs: Long, reason: String) {
        if (prematureRecoveredTrackId == track.id) {
            resolveAndStart(
                track = track,
                videoMode = false,
                seekMs = resumePosMs,
                playWhenReady = true,
                skipExternalUpgrade = true,
                fallbackReasonNote = "$reason — resumed on YouTube",
            )
            return
        }
        prematureRecoveredTrackId = track.id
        losslessUpgradeJob?.cancel()
        losslessUpgradeJob = scope.launch {
            val httpClient = (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.httpClient
                ?: okhttp3.OkHttpClient()
            // Try any remaining healthy addon first (truncated one was just skipped via truncatedCache).
            val altOutcome = app.mooziac.core.stream.ExternalAudioProvider.resolveWithOutcome(
                context = context,
                httpClient = httpClient,
                videoId = track.id,
                title = track.title,
                artist = track.artist,
                durationSec = track.durationSec,
                preferredAddonId = null,
            )
            val alt = altOutcome.result
                ?: app.mooziac.core.stream.JioSaavnProvider.takeIf { it.isEnabled(context) }?.resolve(
                    context = context,
                    httpClient = httpClient,
                    videoId = track.id,
                    title = track.title,
                    artist = track.artist,
                    durationSec = track.durationSec,
                )?.takeIf { (it.bitrateKbps ?: 0) >= 256 }
            ensureActive()
            if (_state.value.currentTrack?.id != track.id || _state.value.isVideoMode) return@launch
            val mc = controller?.takeIf { it.isConnected }
            if (alt != null && mc != null) {
                streamResolver.registerExternalHeaders(alt.url, alt.headers)
                val badge = alt.badgeLabel()
                val extras = Bundle().apply {
                    putString("external_lossless_badge", badge)
                    putBoolean("bypass_cache", true)
                }
                val item = MediaItem.Builder()
                    .setMediaId(track.id)
                    .setUri(alt.url)
                    .setMimeType(alt.mimeType)
                    .setMediaMetadata(
                        MediaMetadata.Builder()
                            .setTitle(track.title)
                            .setArtist(track.artist)
                            .setAlbumTitle(track.album)
                            .setExtras(extras)
                            .build(),
                    )
                    .build()
                clearPreloadedNext(mc)
                AudioPipelineState.resetTrack()
                mc.setMediaItem(item, resumePosMs)
                mc.playWhenReady = true
                mc.prepare()
                lastObservedTrackId = track.id
                lastObservedSourceName = alt.addonName.ifBlank { "External Addon" }
                lastObservedIsExternal = true
                (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.media?.playingFormat?.value = badge
                AudioPipelineState.sourceHost = runCatching { Uri.parse(alt.url).host.orEmpty() }.getOrDefault("")
                if (alt.sampleRateHz != null && alt.sampleRateHz > 0) AudioPipelineState.inputSampleRateHz = alt.sampleRateHz
                if (alt.bitDepth != null && alt.bitDepth > 0) AudioPipelineState.inputBitDepth = alt.bitDepth
                if (alt.bitrateKbps != null && alt.bitrateKbps > 0) AudioPipelineState.inputBitrateKbps = alt.bitrateKbps
                _state.value = _state.value.copy(
                    activeQualitySource = alt.addonName.ifBlank { "External Addon" },
                    activeAddonId = alt.addonId.takeIf { it.isNotBlank() },
                    activeQualityReason = "$reason — switched to ${alt.addonName}",
                    activeQualityLatencyMs = alt.latencyMs,
                    error = null,
                )
            } else {
                resetObservedStream()
                resolveAndStart(
                    track = track,
                    videoMode = false,
                    seekMs = resumePosMs,
                    playWhenReady = true,
                    skipExternalUpgrade = true,
                    fallbackReasonNote = "$reason — resumed on YouTube",
                )
            }
        }
    }

    private fun tryRecoverPrematureAddonEnd(track: MooziacTrack, endPosMs: Long, durMs: Long): Boolean {
        if (!lastObservedIsExternal || lastObservedTrackId != track.id) return false
        if (track.isLocal || _state.value.isVideoMode) return false
        if (durMs < 45_000L || endPosMs !in 5_000L..(durMs - 20_000L)) return false
        if (prematureRecoveredTrackId == track.id) return false

        val srcLabel = lastObservedSourceName ?: "Addon"
        val host = controller?.currentMediaItem?.localConfiguration?.uri?.host.orEmpty()
        app.mooziac.core.stream.ExternalAudioProvider.markStreamTruncated(
            addonId = _state.value.activeAddonId,
            videoId = track.id,
            host = host,
            reason = "Stream ended early at ${endPosMs / 1000}s",
        )
        android.util.Log.w(
            "MooziacAudio",
            "premature-end track=${track.id} pos=${endPosMs}ms dur=${durMs}ms source=$srcLabel — failing over",
        )
        failoverFromBrokenAddon(track, endPosMs, "$srcLabel ended early at ${endPosMs / 1000}s")
        return true
    }

    private fun resolveAndStart(
        track: MooziacTrack,
        videoMode: Boolean,
        seekMs: Long,
        playWhenReady: Boolean = true,
        skipExternalUpgrade: Boolean = false,
        fallbackReasonNote: String? = null,
    ) {
        if (casting.value) endCasting()
        resolveJob?.cancel()
        losslessUpgradeJob?.cancel()
        AudioPipelineState.resetTrack()
        (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.media?.playingFormat?.value = null
        _state.value = _state.value.copy(
            isUpgradingQuality = false,
            activeQualitySource = if (skipExternalUpgrade) "YouTube Music" else null,
            activeAddonId = null,
            activeQualityReason = fallbackReasonNote,
            activeQualityLatencyMs = 0,
        )
        resolveJob = scope.launch {
            _state.value = _state.value.copy(
                isLoading = true, playWhenReady = playWhenReady, isVideoMode = videoMode, error = null,
            )
            loudnessGain = 1f
            var audioMuxUrl: String? = null
            val uri = if (track.isLocal && !track.localUri.isNullOrBlank()) {
                track.localUri
            } else {
                val resolved = streamResolver.resolve(
                    videoId = track.id,
                    preferVideo = videoMode,
                    maxVideoHeight = if (_state.value.videoQualityHeight > 0) _state.value.videoQualityHeight else videoHeight(),
                )
                ensureActive()
                if (_state.value.currentTrack?.id != track.id) return@launch
                if (resolved == null) {
                    if (playWhenReady && shouldRecoverWithSkip()) {
                        skipNext()
                    } else {
                        _state.value = _state.value.copy(isLoading = false, error = "Stream unavailable")
                    }
                    return@launch
                }
                // Only turn loud songs down; never boost, which would clip
                loudnessGain = resolved.loudnessDb?.let { Math.pow(10.0, -it / 20.0).toFloat().coerceIn(0.2f, 1f) } ?: 1f
                audioMuxUrl = if (videoMode) resolved.audioMuxUrl else null
                if (resolved.availableHeights.isNotEmpty()) {
                    _state.value = _state.value.copy(availableVideoHeights = resolved.availableHeights)
                }
                if (videoMode) (resolved.videoUrl ?: resolved.url) else resolved.url
            }

            val artUri = ArtworkUrl.highRes(track.artworkUrl, track.id, 1080)
                .takeIf { it.isNotBlank() }
                ?.let { runCatching { Uri.parse(it) }.getOrNull() }
            val item = buildMediaItem(track, uri, audioMuxUrl, artUri)

            if (controller?.isConnected != true) connectController().join()
            ensureActive()
            if (_state.value.currentTrack?.id != track.id) return@launch
            val mc = controller?.takeIf { it.isConnected }
            if (mc == null) {
                _state.value = _state.value.copy(isPlaying = false, isBuffering = false,
                    isLoading = false, playWhenReady = false, error = "Player not ready")
                return@launch
            }
            // A guest may have joined or received a pause/seek while the stream was resolving.
            val room = musicRoom?.takeIf { it.currentTrack?.id == track.id }
            val startPlaying = room?.isPlaying ?: playWhenReady
            mc.volume = if (normalizeLoudness) loudnessGain else 1f
            mc.setMediaItem(item, room?.estimatedPositionMs() ?: seekMs.coerceAtLeast(0L))
            mc.playWhenReady = startPlaying
            mc.prepare()
            // Hand over from "loading" to "buffering" in one update, so the icon never flashes "play".
            _state.value = _state.value.copy(
                isLoading = false,
                playWhenReady = startPlaying,
                isBuffering = mc.playbackState == Player.STATE_BUFFERING,
            )

            // Dual-engine seamless upgrade: start fast on YouTube Music, swap to external lossless FLAC/ALAC when matched.
            if (!track.isLocal && !videoMode) {
                if (!skipExternalUpgrade) tryUpgradeToExternalLossless(track, artUri)
                preloadNextInExoPlayer()
            }
            if (!startPlaying) return@launch
            val fromYouTube = _state.value.isYouTubePlayback
            recordStartedTrack(track, fromYouTube, seekMs)
        }
    }

    private fun buildMediaItem(
        track: MooziacTrack,
        uri: String,
        audioMuxUrl: String? = null,
        artUri: Uri? = ArtworkUrl.highRes(track.artworkUrl, track.id, 1080)
            .takeIf { it.isNotBlank() }
            ?.let { runCatching { Uri.parse(it) }.getOrNull() },
    ): MediaItem {
        val extras = Bundle().apply {
            if (!audioMuxUrl.isNullOrBlank()) putString("mux_audio_url", audioMuxUrl)
        }
        return MediaItem.Builder()
            .setMediaId(track.id)
            .setUri(uri)
            .apply {
                if (track.isLocal && (track.cueStartMs > 0L || track.cueEndMs > 0L)) {
                    val clipping = MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs(track.cueStartMs.coerceAtLeast(0L))
                        .apply {
                            if (track.cueEndMs > track.cueStartMs) setEndPositionMs(track.cueEndMs)
                        }
                        .build()
                    setClippingConfiguration(clipping)
                }
            }
            .setMediaMetadata(
                MediaMetadata.Builder()
                    .setTitle(track.title)
                    .setArtist(track.artist)
                    .setAlbumTitle(track.album)
                    .setExtras(extras)
                    .apply { artUri?.let { setArtworkUri(it) } }
                    .build(),
            )
            .build()
    }

    private fun recordStartedTrack(track: MooziacTrack, fromYouTube: Boolean, seekMs: Long) {
        if (privateSessionEnabled || (fromYouTube && privateVideo())) return
        scope.launch {
            if (fromYouTube) ytTaste?.recordWatch(track)
            if (!fromYouTube || ytTaste?.recording?.invoke() != false) {
                withContext(Dispatchers.IO) { db.recordPlay(track, isVideo = fromYouTube) }
            }
            val flags = prefs.integrationFlagsFlow.first()
            scrobbleManager.sendNowPlaying(track, flags.lastFmEnabled, flags.listenBrainzEnabled)
            if (flags.discordEnabled) {
                discordClient.updatePresence(track.title, track.artist, true, seekMs, track.durationSec * 1000L)
            }
        }
    }

    private fun clearPreloadedNext(mc: MediaController? = controller) {
        preloadNextJob?.cancel()
        preloadNextJob = null
        preloadedTrackId = null
        preloadedLoudnessGain = 1f
        if (mc != null && mc.isConnected && mc.currentMediaItemIndex == 0 && mc.mediaItemCount > 1) {
            mc.removeMediaItems(1, mc.mediaItemCount)
        }
    }

    private fun nextQueuedIndexAndTrack(st: PlayerUiState = _state.value): Pair<Int, MooziacTrack>? {
        if (st.repeatMode == MooziacRepeatMode.ONE || st.queue.isEmpty()) return null
        val nextIdx = when {
            st.queueIndex in 0 until st.queue.lastIndex -> st.queueIndex + 1
            st.repeatMode == MooziacRepeatMode.ALL && st.queue.size > 1 -> 0
            else -> return null
        }
        val next = st.queue.getOrNull(nextIdx) ?: return null
        return nextIdx to next
    }

    private fun preloadNextInExoPlayer() {
        preloadNextJob?.cancel()
        val startState = _state.value
        if (startState.isVideoMode || startState.isYouTubePlayback || musicRoom != null || lastObservedIsExternal) return
        val anchorId = startState.currentTrack?.id ?: return
        val (_, nextTrack) = nextQueuedIndexAndTrack(startState) ?: return
        if (nextTrack.id == anchorId || nextTrack.id == preloadedTrackId) return

        preloadNextJob = scope.launch {
            // Let the active track start buffering first so preload never slows initial playback.
            delay(1_500L)
            ensureActive()
            val live = _state.value
            if (live.currentTrack?.id != anchorId || live.isVideoMode || musicRoom != null) return@launch
            val (_, currentNext) = nextQueuedIndexAndTrack(live) ?: return@launch
            if (currentNext.id != nextTrack.id) return@launch

            var nextGain = 1f
            val uri = if (nextTrack.isLocal && !nextTrack.localUri.isNullOrBlank()) {
                nextTrack.localUri
            } else {
                val resolved = streamResolver.resolve(
                    videoId = nextTrack.id,
                    preferVideo = false,
                    maxVideoHeight = if (live.videoQualityHeight > 0) live.videoQualityHeight else videoHeight(),
                ) ?: return@launch
                nextGain = resolved.loudnessDb?.let { Math.pow(10.0, -it / 20.0).toFloat().coerceIn(0.2f, 1f) } ?: 1f
                resolved.url
            }

            ensureActive()
            val after = _state.value
            if (after.currentTrack?.id != anchorId || after.isVideoMode || musicRoom != null) return@launch
            val (_, stillNext) = nextQueuedIndexAndTrack(after) ?: return@launch
            if (stillNext.id != nextTrack.id) return@launch
            val mc = controller?.takeIf { it.isConnected } ?: return@launch
            if (mc.currentMediaItem?.mediaId != anchorId) return@launch
            if (mc.currentMediaItemIndex > 0) {
                mc.removeMediaItems(0, mc.currentMediaItemIndex)
            }

            val nextItem = buildMediaItem(nextTrack, uri)
            if (mc.mediaItemCount > 1) mc.removeMediaItems(1, mc.mediaItemCount)
            mc.addMediaItem(nextItem)
            preloadedTrackId = nextTrack.id
            preloadedLoudnessGain = nextGain
        }
    }

    private fun handleAutoTransition(targetTrackId: String) {
        val st = _state.value
        val matchIdx = st.queue.indexOfFirst { it.id == targetTrackId }
        val nextTrack = st.queue.getOrNull(matchIdx) ?: return
        val mc = controller?.takeIf { it.isConnected } ?: return
        if (musicRoom?.isHost == false) return

        // Trim the finished track so the active track stays at index 0.
        if (mc.currentMediaItemIndex > 0) {
            mc.removeMediaItems(0, mc.currentMediaItemIndex)
        }
        losslessUpgradeJob?.cancel()
        preloadNextJob?.cancel()
        resetObservedStream()
        loudnessGain = preloadedLoudnessGain
        preloadedTrackId = null
        preloadedLoudnessGain = 1f
        tracker = PlaybackTracker()
        autoRetriedTrackId = null
        mc.volume = if (normalizeLoudness) loudnessGain else 1f

        _state.value = st.loadingTrack(
            st.queue, matchIdx, 0L, true, false, false, st.isMiniPlayerDocked,
            videoQualityHeight = st.videoQualityHeight,
        ).copy(
            isLoading = false,
            isBuffering = false,
            isPlaying = mc.isPlaying,
            isUpgradingQuality = false,
            activeQualitySource = null,
        )

        val artUri = ArtworkUrl.highRes(nextTrack.artworkUrl, nextTrack.id, 1080)
            .takeIf { it.isNotBlank() }
            ?.let { runCatching { Uri.parse(it) }.getOrNull() }
        if (!nextTrack.isLocal) tryUpgradeToExternalLossless(nextTrack, artUri)
        recordStartedTrack(nextTrack, fromYouTube = false, seekMs = 0L)
        loadExtras(nextTrack, false)
        maybePrefetchUpNext(st.queue, matchIdx)
        preloadNextInExoPlayer()
    }

    /** Re-runs external lossless / JioSaavn upgrade on demand for the currently playing track. */
    fun upgradeCurrentTrackQuality() {
        if (casting.value) {
            app.mooziac.core.connect.MooziacConnectClient.switchSource("auto")
            return
        }
        val track = _state.value.currentTrack ?: return
        if (track.isLocal || _state.value.isVideoMode) return
        val artUri = track.artworkUrl.takeIf { it.isNotBlank() }?.let { Uri.parse(it) }
        tryUpgradeToExternalLossless(track, artUri)
    }

    /** Switches the live stream instantly at the current playback position between auto, addon:<id>, addon, saavn, and ytm. */
    fun switchCurrentStreamSource(targetSource: String) {
        if (casting.value) {
            app.mooziac.core.connect.MooziacConnectClient.switchSource(targetSource)
            return
        }
        val track = _state.value.currentTrack ?: return
        if (track.isLocal || _state.value.isVideoMode) return
        losslessUpgradeJob?.cancel()
        losslessUpgradeJob = scope.launch {
            _state.value = _state.value.copy(isUpgradingQuality = true, activeQualityReason = null)
            try {
                val httpClient = (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.httpClient
                    ?: okhttp3.OkHttpClient()
                val mc = controller?.takeIf { it.isConnected } ?: return@launch
                val artUri = track.artworkUrl.takeIf { it.isNotBlank() }?.let { Uri.parse(it) }

                val swap: StreamSwap = when {
                    targetSource == "auto" -> {
                        // Best verified addon first; if enabled in Settings and better than YouTube, JioSaavn 320 kbps next; else YouTube.
                        app.mooziac.core.stream.ExternalAudioProvider.setPreferredAddonId(context, null)
                        val outcome = app.mooziac.core.stream.ExternalAudioProvider.resolveWithOutcome(
                            context = context, httpClient = httpClient,
                            videoId = track.id, title = track.title, artist = track.artist, durationSec = track.durationSec,
                        )
                        val ar = outcome.result
                        if (ar != null) {
                            StreamSwap(ar.url, ar.mimeType, ar.badgeLabel(), ar.addonName.ifBlank { "Lossless Addon" }, ar.headers, ar.addonId, ar.fallbackReason ?: "Auto best quality", ar.latencyMs, ar.sampleRateHz, ar.bitDepth, ar.bitrateKbps)
                        } else {
                            val saavn = if (app.mooziac.core.stream.JioSaavnProvider.isEnabled(context)) {
                                app.mooziac.core.stream.JioSaavnProvider.resolve(
                                    context = context, httpClient = httpClient,
                                    videoId = track.id, title = track.title, artist = track.artist, durationSec = track.durationSec,
                                )?.takeIf { (it.bitrateKbps ?: 0) >= 256 }
                            } else null
                            if (saavn != null) {
                                val note = listOfNotNull(outcome.fallbackReason, "using JioSaavn (${saavn.badgeLabel()})").joinToString(" — ")
                                StreamSwap(saavn.url, saavn.mimeType, saavn.badgeLabel(), saavn.addonName.ifBlank { "JioSaavn" }, saavn.headers, null, note, saavn.latencyMs, saavn.sampleRateHz, saavn.bitDepth, saavn.bitrateKbps)
                            } else {
                                val r = streamResolver.resolve(track.id, preferVideo = false) ?: return@launch
                                val fmt = if (r.mimeType.contains("opus", true)) "Opus" else "AAC"
                                StreamSwap(r.url, r.mimeType, fmt, "YouTube Music", r.headers, null, outcome.fallbackReason ?: "Fallback to YouTube", 0)
                            }
                        }
                    }
                    targetSource.startsWith("addon:") || targetSource == "addon" -> {
                        val targetId = targetSource.removePrefix("addon:").takeIf { targetSource.startsWith("addon:") && it.isNotBlank() }
                        if (targetId != null) app.mooziac.core.stream.ExternalAudioProvider.setPreferredAddonId(context, targetId)
                        val outcome = app.mooziac.core.stream.ExternalAudioProvider.resolveWithOutcome(
                            context = context, httpClient = httpClient,
                            videoId = track.id, title = track.title, artist = track.artist, durationSec = track.durationSec,
                            preferredAddonId = targetId,
                        )
                        val ar = outcome.result
                        if (ar != null) {
                            StreamSwap(
                                ar.url, ar.mimeType, ar.badgeLabel(), ar.addonName.ifBlank { "Lossless Addon" },
                                ar.headers, ar.addonId, ar.fallbackReason ?: "Selected addon", ar.latencyMs, ar.sampleRateHz, ar.bitDepth, ar.bitrateKbps,
                            )
                        } else {
                            // Try JioSaavn (only when enabled & >= 256 kbps), otherwise YouTube.
                            val saavn = if (app.mooziac.core.stream.JioSaavnProvider.isEnabled(context)) {
                                app.mooziac.core.stream.JioSaavnProvider.resolve(
                                    context = context, httpClient = httpClient,
                                    videoId = track.id, title = track.title, artist = track.artist, durationSec = track.durationSec,
                                )?.takeIf { (it.bitrateKbps ?: 0) >= 256 }
                            } else null
                            if (saavn != null) {
                                val note = "Fallback: ${outcome.fallbackReason ?: "addon unavailable"} — using JioSaavn (${saavn.badgeLabel()})"
                                StreamSwap(saavn.url, saavn.mimeType, saavn.badgeLabel(), saavn.addonName.ifBlank { "JioSaavn" }, saavn.headers, null, note, saavn.latencyMs, saavn.sampleRateHz, saavn.bitDepth, saavn.bitrateKbps)
                            } else {
                                val fbReason = "Fallback: ${outcome.fallbackReason ?: "addon unavailable"}"
                                val r = streamResolver.resolve(track.id, preferVideo = false) ?: run {
                                    _state.value = _state.value.copy(activeQualityReason = fbReason)
                                    return@launch
                                }
                                val fmt = if (r.mimeType.contains("opus", true)) "Opus" else "AAC"
                                StreamSwap(r.url, r.mimeType, fmt, "YouTube Music", r.headers, null, fbReason, 0)
                            }
                        }
                    }
                    targetSource == "saavn" -> {
                        val r = app.mooziac.core.stream.JioSaavnProvider.resolve(
                            context = context, httpClient = httpClient,
                            videoId = track.id, title = track.title, artist = track.artist, durationSec = track.durationSec,
                        ) ?: run {
                            _state.value = _state.value.copy(activeQualityReason = "JioSaavn: no confident match")
                            return@launch
                        }
                        StreamSwap(r.url, r.mimeType, r.badgeLabel(), r.addonName.ifBlank { "JioSaavn" }, r.headers, null, "Selected manually", r.latencyMs, r.sampleRateHz, r.bitDepth, r.bitrateKbps)
                    }
                    else -> {
                        val r = streamResolver.resolve(track.id, preferVideo = false) ?: return@launch
                        val fmt = if (r.mimeType.contains("opus", true)) "Opus" else "AAC"
                        StreamSwap(r.url, r.mimeType, fmt, "YouTube Music", r.headers, null, "Selected manually", 0)
                    }
                }

                ensureActive()
                if (_state.value.currentTrack?.id != track.id || _state.value.isVideoMode) return@launch
                val isExternalSource = swap.sourceName != "YouTube Music"
                AudioPipelineState.resetTrack()
                if (mc.currentMediaItem?.localConfiguration?.uri?.toString() != swap.url) {
                    streamResolver.registerExternalHeaders(swap.url, swap.headers)
                    val extras = Bundle().apply {
                        if (isExternalSource) putString("external_lossless_badge", swap.badge)
                        putBoolean("bypass_cache", isExternalSource)
                    }
                    val swapped = MediaItem.Builder()
                        .setMediaId(track.id)
                        .setUri(swap.url)
                        .setMimeType(swap.mime)
                        .setMediaMetadata(
                            MediaMetadata.Builder()
                                .setTitle(track.title)
                                .setArtist(track.artist)
                                .setAlbumTitle(track.album)
                                .setExtras(extras)
                                .apply { artUri?.let { setArtworkUri(it) } }
                                .build(),
                        )
                        .build()

                    val pos = mc.currentPosition.coerceAtLeast(0L)
                    val keepPlaying = mc.playWhenReady
                    clearPreloadedNext(mc)
                    loudnessGain = 1f
                    mc.setMediaItem(swapped, pos)
                    mc.playWhenReady = keepPlaying
                    mc.prepare()
                    if (!isExternalSource) preloadNextInExoPlayer()
                }
                lastObservedTrackId = track.id
                lastObservedSourceName = swap.sourceName
                lastObservedIsExternal = isExternalSource

                (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.media?.playingFormat?.value =
                    if (isExternalSource) swap.badge else null
                AudioPipelineState.sourceHost = runCatching { Uri.parse(swap.url).host.orEmpty() }.getOrDefault("")
                if (isExternalSource) {
                    if (swap.sampleRateHz != null && swap.sampleRateHz > 0) AudioPipelineState.inputSampleRateHz = swap.sampleRateHz
                    if (swap.bitDepth != null && swap.bitDepth > 0) AudioPipelineState.inputBitDepth = swap.bitDepth
                    if (swap.bitrateKbps != null && swap.bitrateKbps > 0) AudioPipelineState.inputBitrateKbps = swap.bitrateKbps
                }
                _state.value = _state.value.copy(
                    isUpgradingQuality = false,
                    activeQualitySource = swap.sourceName,
                    activeAddonId = swap.addonId,
                    activeQualityReason = swap.reason,
                    activeQualityLatencyMs = swap.latencyMs,
                )
            } finally {
                if (_state.value.currentTrack?.id == track.id) {
                    _state.value = _state.value.copy(isUpgradingQuality = false)
                }
            }
        }
    }

    private data class StreamSwap(
        val url: String,
        val mime: String,
        val badge: String,
        val sourceName: String,
        val headers: Map<String, String>,
        val addonId: String? = null,
        val reason: String? = null,
        val latencyMs: Int = 0,
        val sampleRateHz: Int? = null,
        val bitDepth: Int? = null,
        val bitrateKbps: Int? = null,
    )

    private fun tryUpgradeToExternalLossless(track: MooziacTrack, artUri: Uri?) {
        // Best verified addon first; if addons fail and JioSaavn is enabled in Settings with >= 256 kbps, use JioSaavn over YouTube.
        val hasAddon = app.mooziac.core.stream.ExternalAudioProvider.hasAvailableAddon(context)
        val hasSaavn = app.mooziac.core.stream.JioSaavnProvider.isEnabled(context)
        if (!hasAddon && !hasSaavn) return
        if (hasAddon && !hasSaavn && app.mooziac.core.stream.ExternalAudioProvider.isWifiOnly(context) &&
            !app.mooziac.core.stream.ExternalAudioProvider.isOnUnmeteredNetwork(context)
        ) return
        losslessUpgradeJob?.cancel()
        losslessUpgradeJob = scope.launch {
            _state.value = _state.value.copy(isUpgradingQuality = true)
            val httpClient = (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.httpClient
                ?: okhttp3.OkHttpClient()
            var fallbackReason: String? = null
            val result = try {
                val addonResult = if (hasAddon) {
                    val addonOutcome = app.mooziac.core.stream.ExternalAudioProvider.resolveWithOutcome(
                        context = context,
                        httpClient = httpClient,
                        videoId = track.id,
                        title = track.title,
                        artist = track.artist,
                        durationSec = track.durationSec,
                    )
                    fallbackReason = addonOutcome.fallbackReason
                    addonOutcome.result
                } else null
                if (addonResult != null) {
                    addonResult
                } else if (hasSaavn) {
                    val saavn = app.mooziac.core.stream.JioSaavnProvider.resolve(
                        context = context,
                        httpClient = httpClient,
                        videoId = track.id,
                        title = track.title,
                        artist = track.artist,
                        durationSec = track.durationSec,
                    )?.takeIf { (it.bitrateKbps ?: 0) >= 256 }
                    if (saavn != null) {
                        val note = listOfNotNull(fallbackReason, "using JioSaavn (${saavn.badgeLabel()})").joinToString(" — ")
                        fallbackReason = note
                        saavn.copy(fallbackReason = note)
                    } else null
                } else null
            } finally {
                if (_state.value.currentTrack?.id == track.id) {
                    _state.value = _state.value.copy(
                        isUpgradingQuality = false,
                        activeQualityReason = _state.value.activeQualityReason ?: fallbackReason,
                    )
                }
            } ?: return@launch

            ensureActive()
            if (_state.value.currentTrack?.id != track.id || _state.value.isVideoMode) return@launch
            val mc = controller?.takeIf { it.isConnected } ?: return@launch
            if (mc.currentMediaItem?.localConfiguration?.uri?.toString() == result.url) return@launch

            streamResolver.registerExternalHeaders(result.url, result.headers)
            val badge = result.badgeLabel()
            val extras = Bundle().apply {
                putString("external_lossless_badge", badge)
                putBoolean("bypass_cache", true)
            }
            val upgradedItem = MediaItem.Builder()
                .setMediaId(track.id)
                .setUri(result.url)
                .setMimeType(result.mimeType)
                .setMediaMetadata(
                    MediaMetadata.Builder()
                        .setTitle(track.title)
                        .setArtist(track.artist)
                        .setAlbumTitle(track.album)
                        .setExtras(extras)
                        .apply { artUri?.let { setArtworkUri(it) } }
                        .build(),
                )
                .build()

            val pos = mc.currentPosition.coerceAtLeast(0L)
            val keepPlaying = mc.playWhenReady
            clearPreloadedNext(mc)
            AudioPipelineState.resetTrack()
            loudnessGain = 1f
            mc.setMediaItem(upgradedItem, pos)
            mc.playWhenReady = keepPlaying
            mc.prepare()
            lastObservedTrackId = track.id
            lastObservedSourceName = result.addonName.ifBlank { "External Addon" }
            lastObservedIsExternal = true

            (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.media?.playingFormat?.value = badge
            AudioPipelineState.sourceHost = runCatching { Uri.parse(result.url).host.orEmpty() }.getOrDefault("")
            if (result.sampleRateHz != null && result.sampleRateHz > 0) AudioPipelineState.inputSampleRateHz = result.sampleRateHz
            if (result.bitDepth != null && result.bitDepth > 0) AudioPipelineState.inputBitDepth = result.bitDepth
            if (result.bitrateKbps != null && result.bitrateKbps > 0) AudioPipelineState.inputBitrateKbps = result.bitrateKbps
            _state.value = _state.value.copy(
                isUpgradingQuality = false,
                activeQualitySource = result.addonName.ifBlank { "External Addon" },
                activeAddonId = result.addonId.takeIf { it.isNotBlank() },
                activeQualityReason = result.fallbackReason ?: fallbackReason,
                activeQualityLatencyMs = result.latencyMs,
            )
        }
    }

    fun reloadCurrentLyrics() {
        val track = _state.value.currentTrack ?: return
        if (_state.value.isYouTubePlayback) return
        _state.value = _state.value.copy(isLyricsLoading = true)
        scope.launch {
            val lyrics = lyricsEngine.fetchLyrics(track.id, track.title, track.artist, track.album, track.durationSec)
            if (_state.value.currentTrack?.id == track.id) {
                _state.value = _state.value.copy(lyrics = lyrics, isLyricsLoading = false)
            }
        }
    }

    private fun loadExtras(track: MooziacTrack, fromYouTube: Boolean) {
        extrasJob?.cancel()
        extrasJob = scope.launch {
            supervisorScope {
                launch {
                    val colors = extractArtworkMesh(ArtworkUrl.preview(track.artworkUrl, track.id))
                    if (isActive && colors != null) _state.value = _state.value.copy(meshColors = colors)
                }
                if (!fromYouTube) launch {
                    val lyrics = lyricsEngine.fetchLyrics(track.id, track.title, track.artist, track.album, track.durationSec)
                    if (isActive) _state.value = _state.value.copy(lyrics = lyrics, isLyricsLoading = false)
                }
                if (!track.isLocal) launch {
                    val segments = sponsorBlock.fetchSegments(track.id)
                    if (isActive) _state.value = _state.value.copy(sponsorSegments = segments)
                }
            }
        }
    }

    private suspend fun extractArtworkMesh(url: String): List<Color>? = withContext(Dispatchers.IO) {
        if (url.isBlank()) return@withContext null
        meshCache.get(url)?.let { return@withContext it }
        val bitmap: Bitmap = runCatching {
            val req = ImageRequest.Builder(context).data(url).size(192, 192).allowHardware(false).build()
            SingletonImageLoader.get(context).execute(req).image?.toBitmap()
        }.getOrNull() ?: return@withContext null

        val palette = Palette.from(bitmap).generate()
        // Prioritize vivid rich swatches over pale lightVibrant so adaptive UI stays legible and vibrant
        val colors = listOfNotNull(
            palette.vibrantSwatch?.rgb?.let { Color(it) },
            palette.darkVibrantSwatch?.rgb?.let { Color(it) },
            palette.dominantSwatch?.rgb?.let { Color(it) },
            palette.mutedSwatch?.rgb?.let { Color(it) },
            palette.lightVibrantSwatch?.rgb?.let { Color(it) },
            palette.darkMutedSwatch?.rgb?.let { Color(it) },
        ).distinct()
        if (colors.size >= 2) (colors + PlayerUiState.DefaultMeshColors).take(4).also { meshCache.put(url, it) } else null
    }

    /** Close the floating video, including a stream or autoplay request still in progress. */
    fun dismissVideo() {
        if (!_state.value.isYouTubePlayback) return
        stopActiveMedia()
        radio = RadioCursor()
        originalQueue = emptyList()
        val previous = _state.value
        _state.value = PlayerUiState(
            autoplayEnabled = previous.autoplayEnabled,
            repeatMode = previous.repeatMode,
            isShuffleEnabled = previous.isShuffleEnabled,
            videoQualityHeight = previous.videoQualityHeight,
            speed = previous.speed,
        )
    }

    fun togglePlayPause() {
        if (guestLocked()) return
        if (casting.value) {
            val play = !_state.value.isPlaying
            app.mooziac.core.connect.MooziacConnectClient.sendCommand(if (play) "play" else "pause")
            _state.value = _state.value.copy(isPlaying = play, playWhenReady = play)
            holdRemoteClock()
            return
        }
        musicRoom?.takeIf { it.currentTrack != null && _state.value.error == null }?.let { room ->
            val position = room.estimatedPositionMs() / 1000.0
            if (room.isPlaying) jamClient.publishPause(position) else jamClient.publishPlay(position)
            return
        }
        val state = _state.value
        if (state.currentTrack == null || state.isLoading) return
        val mc = controller
        if (state.error != null || mc?.isConnected != true || mc.currentMediaItem?.mediaId != state.currentTrack.id) {
            retryCurrent()
        } else if (mc.playWhenReady) {
            fadeVolumeAndPause(mc)
        } else {
            resumeWithFadeIn(mc)
        }
    }

    private fun fadeVolumeAndPause(mc: MediaController) {
        volumeFadeJob?.cancel()
        val startVol = mc.volume.coerceIn(0f, 1f)
        volumeFadeJob = scope.launch {
            val steps = 7
            for (i in 1..steps) {
                val t = 1f - (i / steps.toFloat())
                mc.volume = startVol * t * t
                delay(16L)
            }
            mc.pause()
            mc.volume = if (normalizeLoudness) loudnessGain else 1f
        }
    }

    private fun resumeWithFadeIn(mc: MediaController) {
        volumeFadeJob?.cancel()
        val targetVol = if (normalizeLoudness) loudnessGain else 1f
        mc.volume = 0f
        mc.play()
        volumeFadeJob = scope.launch {
            val steps = 7
            for (i in 1..steps) {
                val t = i / steps.toFloat()
                mc.volume = targetVol * kotlin.math.sin(t * (kotlin.math.PI.toFloat() / 2f))
                delay(16L)
            }
            mc.volume = targetVol
        }
    }

    fun seekTo(ms: Long) {
        if (guestLocked()) return
        val target = ms.coerceAtLeast(0L)
        if (casting.value) {
            app.mooziac.core.connect.MooziacConnectClient.sendCommand("seek", value = target / 1000.0)
            _state.value = _state.value.copy(positionMs = target)
            holdRemoteClock()
            return
        }
        controller?.seekTo(target)
        _state.value = _state.value.copy(positionMs = target)
        if (!applyingJamState && musicRoom?.canControl == true) {
            jamClient.publishSeek(target / 1000.0)
        }
    }

    fun skipNext() {
        if (guestLocked()) return
        val room = musicRoom
        if (room != null && (!room.isHost || room.queue.isNotEmpty())) {
            jamClient.skip(next = true)
            return
        }
        val current = _state.value
        if (!current.canSkipNext) return
        userJustSelectedTrack = false
        when {
            current.queueIndex < current.queue.lastIndex -> advanceInQueue(current.queue, current.queueIndex + 1)
            current.repeatMode == MooziacRepeatMode.ALL -> advanceInQueue(current.queue, 0)
            else -> fetchAutoplayAndAdvance()
        }
    }

    private fun handleTrackEnded() {
        // Only one device advances on natural completion.
        if (musicRoom?.isHost == false) return
        if (_state.value.sleepAtEndOfTrack) {
            _state.value = _state.value.copy(sleepAtEndOfTrack = false, sleepTimerRemainingSec = null)
            controller?.pause()
            controller?.seekTo(0L)
            return
        }
        if (_state.value.repeatMode == MooziacRepeatMode.ONE) {
            controller?.seekTo(0L)
            controller?.play()
            return
        }
        skipNext()
    }

    private fun maybePrefetchUpNext(queue: List<MooziacTrack>, index: Int) {
        val st = _state.value
        if (st.repeatMode == MooziacRepeatMode.ONE) return
        if (!st.autoplayEnabled && !st.isRadioActive) return
        val remainingAfterCurrent = queue.size - 1 - index
        if (remainingAfterCurrent > 2) return
        val tail = queue.lastOrNull() ?: return
        if (tail.isLocal && !st.isRadioActive) return
        val anchorId = st.currentTrack?.id ?: return

        prefetchJob?.cancel()
        prefetchJob = scope.launch {
            val exclude = (queue.takeLast(30).map { it.id }).toSet()
            val recs = fetchTasteRecommendations(tail, exclude)
            if (isActive && recs.isNotEmpty() && _state.value.currentTrack?.id == anchorId) {
                appendUpNext(recs)
            }
        }
    }

    private fun appendUpNext(tracks: List<MooziacTrack>) {
        if (tracks.isEmpty()) return
        val st = _state.value
        val existingIds = st.queue.map { it.id }.toSet()
        val fresh = tracks.filter { it.id !in existingIds }
        if (fresh.isEmpty()) return
        if (st.isRadioActive) fresh.mapTo(radio.recommendations) { it.id }
        val merged = st.queue + fresh
        originalQueue = originalQueue + fresh
        _state.value = st.copy(queue = merged)
        if (preloadedTrackId == null) preloadNextInExoPlayer()
    }

    private fun fetchAutoplayAndAdvance() {
        val cur = _state.value.currentTrack ?: return
        autoplayJob?.cancel()
        autoplayJob = scope.launch {
            _state.value = _state.value.copy(isLoading = true)
            val tail = _state.value.queue.lastOrNull() ?: cur
            val exclude = _state.value.queue.takeLast(30).map { it.id }.toSet()
            var nextTracks = fetchTasteRecommendations(tail, exclude)
            if (nextTracks.isEmpty()) {
                // Ultimate safety net: relax window to exclude only the current track so music never stops
                nextTracks = fetchTasteRecommendations(cur, setOf(cur.id))
            }
            if (!isActive || _state.value.currentTrack?.id != cur.id) return@launch
            if (nextTracks.isNotEmpty()) {
                val startIdx = _state.value.queue.size
                if (_state.value.isRadioActive) nextTracks.mapTo(radio.recommendations) { it.id }
                val merged = _state.value.queue + nextTracks
                originalQueue = originalQueue + nextTracks
                advanceInQueue(merged, startIdx)
            } else if (_state.value.repeatMode == MooziacRepeatMode.ALL && _state.value.queue.isNotEmpty()) {
                advanceInQueue(_state.value.queue, 0)
            } else {
                _state.value = _state.value.copy(isLoading = false)
            }
        }
    }

    /**
     * Builds continuous taste-matched recommendations using a multi-step fallback chain:
     * 1) Active Radio continuation pagination if available
     * 2) Song Radio (`RDAMVM<id>`) personalized mix
     * 3) Plain watch `next` fallback
     * 4) Related songs tab (`YouTube.related`)
     * 5) Multi-seed taste mix using user's recent/liked history
     * 6) Song search fallback ("artist + title") so continuous playback never stalls
     */
    private suspend fun fetchTasteRecommendations(
        seed: MooziacTrack,
        excludeIds: Set<String>,
        cursor: RadioCursor = radio,
        videoQueue: Boolean = _state.value.isYouTubePlayback,
    ): List<MooziacTrack> = withContext(Dispatchers.IO) {
        if (videoQueue) {
            return@withContext YouTube.ytWatch(seed.id).getOrNull()?.related.orEmpty()
                .filter { it.id != seed.id && it.id !in excludeIds }
                .distinctBy { it.id }.take(18).map { it.toMooziacTrack() }
        }
        val collected = LinkedHashMap<String, MooziacTrack>()
        fun collect(items: List<MooziacTrack>) {
            for (t in items) {
                if (t.id !in excludeIds && t.id != seed.id) {
                    collected.putIfAbsent(t.id, t)
                }
            }
        }

        val seedId = if (seed.isLocal) null else seed.id

        // 1) Continue active Radio stream first so upcoming songs never repeat from the top
        val ep = cursor.endpoint
        val cont = cursor.continuation
        if (ep != null && !cont.isNullOrBlank()) {
            YouTube.next(ep, cont).getOrNull()?.let { res ->
                cursor.continuation = res.continuation
                if (res.relatedEndpoint != null) cursor.related = res.relatedEndpoint
                collect(res.items.map { it.toMooziacTrack() })
            }
        }

        // 2) YouTube Music Radio Mix (RDAMVM) seeded by current/tail track
        if (collected.size < 8 && seedId != null) {
            val radioEp = WatchEndpoint(videoId = seedId, playlistId = "RDAMVM$seedId")
            YouTube.next(radioEp).getOrNull()?.let { res ->
                cursor.endpoint = res.endpoint
                cursor.continuation = res.continuation
                if (res.relatedEndpoint != null) cursor.related = res.relatedEndpoint
                collect(res.items.map { it.toMooziacTrack() })
            }
        }

        // 3) Plain Next / Automix fallback
        if (collected.size < 6 && seedId != null) {
            YouTube.next(WatchEndpoint(videoId = seedId)).getOrNull()?.let { res ->
                if (res.relatedEndpoint != null && cursor.related == null) cursor.related = res.relatedEndpoint
                if (cursor.endpoint == null) {
                    cursor.endpoint = res.endpoint
                    cursor.continuation = res.continuation
                }
                collect(res.items.map { it.toMooziacTrack() })
            }
        }

        // 4) Related Browse endpoint ("You might also like" / similar tracks)
        val relEp = cursor.related
        if (collected.size < 6 && relEp != null) {
            YouTube.related(relEp).getOrNull()?.songs?.let { relSongs ->
                collect(relSongs.map { it.toMooziacTrack() })
            }
        }

        // 5) Multi-seed taste mix across user's recent + liked songs (breaks out of repeated Heard loops)
        if (collected.size < 6) {
            val tasteSeeds = (db.fetchLikedTracks() + db.fetchRecentTracks(20))
                .asSequence()
                .filter { !it.isLocal && it.id != seed.id }
                .distinctBy { it.id }
                .take(4)
                .toList()
                .shuffled()
                .take(2)
            for (alt in tasteSeeds) {
                YouTube.next(WatchEndpoint(videoId = alt.id, playlistId = "RDAMVM${alt.id}")).getOrNull()?.let { res ->
                    collect(res.items.map { it.toMooziacTrack() })
                }
                if (collected.size >= 10) break
            }
        }

        // 6) Final search fallback (handles local seed tracks or sparse InnerTube responses)
        if (collected.size < 5) {
            val q = seed.artist.takeIf { it.isNotBlank() && !it.equals("Unknown", ignoreCase = true) }
                ?: seed.title
            if (q.isNotBlank()) {
                YouTube.search(q, YouTube.SearchFilter.FILTER_SONG).getOrNull()?.items
                    ?.filterIsInstance<SongItem>()
                    ?.map { it.toMooziacTrack() }
                    ?.let(::collect)
            }
        }

        collected.values.take(18)
    }

    fun skipPrevious() {
        val pos = if (casting.value) _state.value.positionMs else controller?.currentPosition ?: 0L
        if (pos > 3_500L) {
            seekTo(0L)
            return
        }
        if (!skipToPreviousTrack()) seekTo(0L)
    }

    // A horizontal swipe means change tracks, even several minutes into a song.
    fun skipToPreviousTrack(): Boolean {
        if (guestLocked()) return true
        if (musicRoom?.isHost == false) {
            jamClient.skip(next = false)
            return true
        }
        val q = _state.value.queue
        val prev = _state.value.queueIndex - 1
        when {
            prev in q.indices -> advanceInQueue(q, prev)
            _state.value.repeatMode == MooziacRepeatMode.ALL && q.isNotEmpty() -> advanceInQueue(q, q.lastIndex)
            else -> return false
        }
        return true
    }

    fun setSpeed(speed: Float) {
        val clamped = speed.coerceIn(0.5f, 2.0f)
        val pitch = if (app.mooziac.core.playback.EqSettings.linkPitchToSpeed) clamped else 1f
        controller?.playbackParameters = PlaybackParameters(clamped, pitch)
        _state.value = _state.value.copy(speed = clamped)
    }

    fun setSpeedAndPitch(
        speed: Float,
        linkPitch: Boolean,
        pitchSemitones: Float = app.mooziac.core.playback.EqSettings.pitchShiftSemitones,
    ) {
        val clamped = speed.coerceIn(0.5f, 2.0f)
        val clampedSt = pitchSemitones.coerceIn(-12f, 12f)
        val pitch = if (linkPitch) {
            clamped
        } else {
            Math.pow(2.0, clampedSt / 12.0).toFloat().coerceIn(0.5f, 2.0f)
        }
        app.mooziac.core.playback.EqSettings.playbackSpeed = clamped
        app.mooziac.core.playback.EqSettings.linkPitchToSpeed = linkPitch
        app.mooziac.core.playback.EqSettings.pitchShiftSemitones = clampedSt
        app.mooziac.core.playback.EqSettings.save(context)
        controller?.playbackParameters = PlaybackParameters(clamped, pitch)
        _state.value = _state.value.copy(speed = clamped)
    }

    fun toggleVideoLoop() {
        val next = if (_state.value.repeatMode == MooziacRepeatMode.ONE) MooziacRepeatMode.OFF else MooziacRepeatMode.ONE
        controller?.repeatMode = if (next == MooziacRepeatMode.ONE) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        _state.value = _state.value.copy(repeatMode = next)
    }

    fun cycleRepeatMode() {
        val next = when (_state.value.repeatMode) {
            MooziacRepeatMode.OFF -> MooziacRepeatMode.ALL
            MooziacRepeatMode.ALL -> MooziacRepeatMode.ONE
            MooziacRepeatMode.ONE -> MooziacRepeatMode.OFF
        }
        controller?.repeatMode = if (next == MooziacRepeatMode.ONE) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        _state.value = _state.value.copy(repeatMode = next)
        if (next == MooziacRepeatMode.ONE) {
            clearPreloadedNext()
        } else if (nextQueuedIndexAndTrack()?.second?.id != preloadedTrackId) {
            clearPreloadedNext()
            preloadNextInExoPlayer()
        }
    }

    fun toggleShuffle() {
        val cur = _state.value.currentTrack
        val q = _state.value.queue
        if (q.isEmpty() || cur == null) {
            _state.value = _state.value.copy(isShuffleEnabled = !_state.value.isShuffleEnabled)
            return
        }
        val enable = !_state.value.isShuffleEnabled
        if (enable) {
            if (originalQueue.isEmpty()) originalQueue = q
            val rest = q.filter { it.id != cur.id }.shuffled()
            val newQ = listOf(cur) + rest
            _state.value = _state.value.copy(isShuffleEnabled = true, queue = newQ, queueIndex = 0)
        } else {
            val restored = if (originalQueue.isNotEmpty()) originalQueue else q
            val idx = restored.indexOfFirst { it.id == cur.id }.let { if (it >= 0) it else 0 }
            _state.value = _state.value.copy(isShuffleEnabled = false, queue = restored, queueIndex = idx)
        }
        clearPreloadedNext()
        preloadNextInExoPlayer()
    }

    fun toggleAutoplay() {
        val next = !_state.value.autoplayEnabled
        _state.value = _state.value.copy(autoplayEnabled = next)
        scope.launch { prefs.setAutoplayEnabled(next) }
        if (next) {
            maybePrefetchUpNext(_state.value.queue, _state.value.queueIndex)
        }
    }

    fun setSleepTimerMinutes(minutes: Int) {
        sleepTimerJob?.cancel()
        controller?.volume = 1f
        if (minutes <= 0) {
            _state.value = _state.value.copy(sleepTimerRemainingSec = null, sleepAtEndOfTrack = false)
            return
        }
        startSleepCountdown(minutes * 60)
    }

    private fun startSleepCountdown(totalSec: Int) {
        _state.value = _state.value.copy(sleepTimerRemainingSec = totalSec, sleepAtEndOfTrack = false)
        sleepTimerJob = scope.launch {
            var remaining = totalSec
            while (remaining > 0 && isActive) {
                delay(1_000L)
                remaining -= 1
                _state.value = _state.value.copy(sleepTimerRemainingSec = remaining)
                if (remaining in 1..3) {
                    controller?.volume = remaining / 4f
                }
            }
            if (isActive && remaining <= 0) {
                controller?.pause()
                controller?.volume = 1f
                if (casting.value && _state.value.isPlaying) togglePlayPause()
                _state.value = _state.value.copy(sleepTimerRemainingSec = null)
            }
        }
    }

    fun setSleepAtEndOfTrack(enabled: Boolean) {
        sleepTimerJob?.cancel()
        controller?.volume = 1f
        _state.value = _state.value.copy(sleepTimerRemainingSec = null, sleepAtEndOfTrack = enabled)
    }

    fun cancelSleepTimer() {
        sleepTimerJob?.cancel()
        controller?.volume = 1f
        _state.value = _state.value.copy(sleepTimerRemainingSec = null, sleepAtEndOfTrack = false)
    }

    private fun observeLikes() {
        scope.launch {
            val selection = state.map { it.currentTrack?.id to it.isYouTubePlayback }.distinctUntilChanged()
            val library = accountSync.state.map { it.revision to it.groups }.distinctUntilChanged()
            combine(selection, library) { selected, _ -> selected }.collectLatest { (id, video) ->
                val track = state.value.currentTrack ?: return@collectLatest
                if (track.id != id) return@collectLatest
                val liked = withContext(Dispatchers.IO) { accountSync.isLiked(track, video) }
                // A tap or track change during the lookup supersedes this result.
                if (state.value.currentTrack === track && track.isLiked != liked) updateHeart(track.id, liked)
            }
        }
    }

    fun rateVideo(track: MooziacTrack, liked: Boolean, disliked: Boolean) {
        videoFeedback(track.id, disliked)
        ytTaste?.markLiked(track.id, liked)
        ytTaste?.markDisliked(track.id, disliked)
        updateHeart(track.id, liked)
        accountSync.setLiked(track, liked, video = true, dislike = disliked)
    }

    fun toggleLikeCurrent() {
        val cur = _state.value.currentTrack ?: return
        if (_state.value.isYouTubePlayback) return rateVideo(cur, !cur.isLiked, false)
        setLiked(cur, !cur.isLiked)
    }

    fun setLiked(track: MooziacTrack, liked: Boolean) {
        val video = state.value.isYouTubePlayback && state.value.currentTrack?.id == track.id
        updateHeart(track.id, liked)
        accountSync.setLiked(track, liked, video)
    }

    private fun updateHeart(trackId: String, liked: Boolean) {
        fun MooziacTrack.updated() = if (id == trackId) copy(isLiked = liked) else this
        fun PlayerUiState.updated() = copy(currentTrack = currentTrack?.updated(), queue = queue.map { it.updated() })
        _state.value = _state.value.updated()
        originalQueue = originalQueue.map { it.updated() }
        parked = parked?.let { p -> p.copy(state = p.state.updated(), originalQueue = p.originalQueue.map { it.updated() }) }
    }

    private fun observeJamEvents() {
        scope.launch {
            jamClient.events.collect { ev ->
                val room = musicRoom ?: return@collect
                if (ev is JamEvent.PeerSkip && room.isHost && ev.code == room.code) {
                    if (ev.next) skipNext() else if (!skipToPreviousTrack()) seekTo(0L)
                }
                if (ev !is JamEvent.ApplyRemoteState || ev.snapshot.code != room.code) return@collect
                // Read the latest room above even if a newer membership update arrived first.
                val track = room.currentTrack ?: return@collect
                val target = room.estimatedPositionMs()
                val local = _state.value
                applyingJamState = true
                try {
                    val needsReload = ev.force && !local.isLoading &&
                        (local.error != null || controller?.currentMediaItem?.mediaId != track.id)
                    if (local.currentTrack?.id != track.id || needsReload) {
                        startTrack(listOf(track) + room.queue, 0, videoMode = local.isVideoMode && !local.isYouTubePlayback,
                            isYouTubePlayback = false,
                            miniPlayerDocked = local.isMiniPlayerDocked, startMs = target, playWhenReady = room.isPlaying)
                    } else {
                        if (!room.isHost && local.queue.drop(local.queueIndex + 1) != room.queue) {
                            _state.value = local.copy(queue = listOf(track) + room.queue, queueIndex = 0)
                        }
                        val mc = controller ?: return@collect
                        if (local.isLoading || mc.currentMediaItem?.mediaId != track.id) return@collect
                        if (ev.force || abs(mc.currentPosition - target) > 700L) mc.seekTo(target)
                        if (room.isPlaying != mc.playWhenReady) mc.playWhenReady = room.isPlaying
                    }
                } finally {
                    applyingJamState = false
                }
            }
        }
    }
}

private var loudnessGain = 1f
var normalizeLoudness by androidx.compose.runtime.mutableStateOf(true)
var fadeBetweenSongs by androidx.compose.runtime.mutableStateOf(false)
var crossfadeDurationSec by androidx.compose.runtime.mutableIntStateOf(3)
