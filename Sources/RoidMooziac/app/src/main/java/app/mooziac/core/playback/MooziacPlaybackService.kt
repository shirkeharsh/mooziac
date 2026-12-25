package app.mooziac.core.playback

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.audiofx.AudioEffect
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.SilenceSkippingAudioProcessor
import androidx.media3.exoplayer.drm.DrmSessionManagerProvider
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import app.mooziac.MainActivity
import app.mooziac.MooziacApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

@UnstableApi
class MooziacPlaybackService : MediaSessionService() {

    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var player: ExoPlayer? = null
    private var mediaSession: MediaSession? = null
    @Volatile private var resumeOnBtEnabled: Boolean = false

    override fun onCreate() {
        super.onCreate()
        val graph = (application as MooziacApp).graph

        EqSettings.load(this)
        SpatialAudioSupport.warmUp(this)
        val silenceProcessor = SilenceSkippingAudioProcessor()
        val sonicProcessor = SonicAudioProcessor()

        val renderersFactory = object : DefaultRenderersFactory(this) {
            init {
                // If the first hardware decoder for a video format fails to init, try the next one instead of erroring out.
                setEnableDecoderFallback(true)
            }

            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean,
            ): AudioSink = DefaultAudioSink.Builder(this@MooziacPlaybackService)
                .setEnableFloatOutput(enableFloatOutput)
                .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                .setAudioProcessorChain(
                    DefaultAudioSink.DefaultAudioProcessorChain(
                        arrayOf<AudioProcessor>(EqualizerProcessor()),
                        silenceProcessor,
                        sonicProcessor,
                    ),
                )
                .build()
        }

        val streamHttp = graph.httpClient.newBuilder()
            .addInterceptor { chain ->
                val req = chain.request()
                val headers = graph.streamResolver.headersForUrl(req.url.toString())
                if (headers.isEmpty()) {
                    chain.proceed(req)
                } else {
                    val b = req.newBuilder()
                    headers.forEach { (k, v) -> b.header(k, v) }
                    chain.proceed(b.build())
                }
            }
            .build()

        val cache = graph.streamCache.cache

        val httpFactory = ChunkedDataSource.Factory(
            upstream = OkHttpDataSource.Factory(streamHttp),
            // Upper bound only; StreamResolver.rangeBytesFor() picks the real size per client
            // (512 KiB for PoToken/web clients, 4 MiB for native clients -> far fewer round trips).
            chunkBytes = 8L * 1024L * 1024L,
            rangeLimitForUrl = { url -> graph.streamResolver.rangeBytesFor(url) },
        )
        val upstreamFactory = DefaultDataSource.Factory(this, httpFactory)
        val cacheFactory = CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(upstreamFactory)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)

        val baseMediaSourceFactory = DefaultMediaSourceFactory(cacheFactory)
        val localMediaSourceFactory = DefaultMediaSourceFactory(upstreamFactory)
        val mergingMediaSourceFactory = object : MediaSource.Factory {
            override fun setDrmSessionManagerProvider(drmSessionManagerProvider: DrmSessionManagerProvider): MediaSource.Factory {
                baseMediaSourceFactory.setDrmSessionManagerProvider(drmSessionManagerProvider)
                return this
            }

            override fun setLoadErrorHandlingPolicy(loadErrorHandlingPolicy: LoadErrorHandlingPolicy): MediaSource.Factory {
                baseMediaSourceFactory.setLoadErrorHandlingPolicy(loadErrorHandlingPolicy)
                return this
            }

            override fun getSupportedTypes(): IntArray = baseMediaSourceFactory.supportedTypes

            override fun createMediaSource(mediaItem: MediaItem): MediaSource {
                // MediaStore files already live on disk and can change independently of the stream cache.
                if (mediaItem.localConfiguration?.uri?.scheme == "content") {
                    return localMediaSourceFactory.createMediaSource(mediaItem)
                }
                val audioMuxUri = mediaItem.mediaMetadata.extras?.getString("mux_audio_url")
                val primary = baseMediaSourceFactory.createMediaSource(mediaItem)
                return if (!audioMuxUri.isNullOrBlank()) {
                    val audio = baseMediaSourceFactory.createMediaSource(MediaItem.fromUri(audioMuxUri))
                    MergingMediaSource(true, primary, audio)
                } else {
                    primary
                }
            }
        }

        // Start playing as soon as ~0.8s is buffered (default is 2.5s) and keep a comfortable cushion afterwards.
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                /* minBufferMs = */ 25_000,
                /* maxBufferMs = */ 75_000,
                /* bufferForPlaybackMs = */ 1_000,
                /* bufferForPlaybackAfterRebufferMs = */ 2_500,
            )
            .setPrioritizeTimeOverSizeThresholds(true)
            .build()

        val exoPlayer = ExoPlayer.Builder(this, renderersFactory)
            .setLoadControl(loadControl)
            .setMediaSourceFactory(mergingMediaSourceFactory)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                    .setSpatializationBehavior(C.SPATIALIZATION_BEHAVIOR_AUTO)
                    .build(),
                /* handleAudioFocus = */ true,
            )
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()

        val launchIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        exoPlayer.addListener(object : Player.Listener {
            override fun onAudioSessionIdChanged(audioSessionId: Int) {
                updateAudioEffectSession(audioSessionId)
            }

            override fun onTracksChanged(tracks: androidx.media3.common.Tracks) {
                val audio = tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_AUDIO && it.isSelected }
                val selected = audio?.let { group ->
                    (0 until group.length).firstOrNull { group.isTrackSelected(it) }?.let(group::getTrackFormat)
                }
                val extBadge = exoPlayer.currentMediaItem?.mediaMetadata?.extras?.getString("external_lossless_badge")
                graph.media.playingFormat.value = extBadge ?: selected?.let { format ->
                    val codec = SpatialAudioSupport.formatCodecLabel(format.sampleMimeType)
                    listOfNotNull(
                        codec,
                        format.bitrate.takeIf { it > 0 }?.let { "${it / 1000} kbps" },
                        format.sampleRate.takeIf { it > 0 }?.let { "${it / 1000f} kHz" },
                        format.channelCount.takeIf { it > 2 }?.let { "${it}ch" },
                    ).joinToString(" · ").ifBlank { null }
                }
            }
        })
        serviceScope.launch {
            val pm = getSystemService(android.os.PowerManager::class.java)
            val wm = applicationContext.getSystemService(android.net.wifi.WifiManager::class.java)
            val wakeLock = pm?.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "Mooziac::PlaybackWakeLock")?.apply {
                setReferenceCounted(false)
            }
            @Suppress("DEPRECATION")
            val wifiMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                android.net.wifi.WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            } else {
                android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF
            }
            val wifiLock = wm?.createWifiLock(wifiMode, "Mooziac::WifiLock")?.apply {
                setReferenceCounted(false)
            }
            try {
                graph.player.state.collect { st ->
                    val needLock = st.isPlaying || st.isLoading || st.isBuffering
                    if (needLock) {
                        if (wakeLock?.isHeld == false) wakeLock.acquire(15 * 60 * 1000L)
                        if (wifiLock?.isHeld == false) wifiLock.acquire()
                    } else {
                        if (wakeLock?.isHeld == true) wakeLock.release()
                        if (wifiLock?.isHeld == true) wifiLock.release()
                    }
                }
            } finally {
                if (wakeLock?.isHeld == true) wakeLock.release()
                if (wifiLock?.isHeld == true) wifiLock.release()
            }
        }
        // The fallback picker requests a media output for this player only.
        serviceScope.launch {
            val audio = getSystemService(AudioManager::class.java) ?: return@launch
            val preference = graph.player.preferredOutput
            val callback = object : AudioDeviceCallback() {
                override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) {
                    if (!resumeOnBtEnabled) return
                    val hasHeadset = added.any { d ->
                        d.isSink && (
                            d.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                                d.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                                d.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                                d.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                                d.type == AudioDeviceInfo.TYPE_USB_HEADSET
                            )
                    }
                    if (hasHeadset && !exoPlayer.isPlaying && exoPlayer.currentMediaItem != null) {
                        exoPlayer.play()
                    }
                }

                override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
                    if (removed.any { it.id == preference.value?.id }) preference.value = null
                }
            }
            audio.registerAudioDeviceCallback(callback, null)
            try {
                preference.collect { device ->
                    if (device == null || audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.id == device.id }) {
                        exoPlayer.setPreferredAudioDevice(device)
                    } else {
                        preference.value = null
                    }
                }
            } finally {
                audio.unregisterAudioDeviceCallback(callback)
            }
        }
        player = exoPlayer
        updateAudioEffectSession(exoPlayer.audioSessionId)
        serviceScope.launch {
            graph.prefs.playbackFlow.collect { prefs ->
                exoPlayer.skipSilenceEnabled = prefs.skipSilence
                exoPlayer.setHandleAudioBecomingNoisy(prefs.pauseOnDisconnect)
                exoPlayer.pauseAtEndOfMediaItems = !prefs.gaplessPlayback
                resumeOnBtEnabled = prefs.resumeOnBluetooth
            }
        }
        // The session player only holds the current item; Mooziac owns the real queue in AppGraph.
        // Wrap ExoPlayer in a ForwardingPlayer so Previous/Next always appear and route to AppGraph.
        val sessionPlayer = object : ForwardingPlayer(exoPlayer) {
            override fun getAvailableCommands(): Player.Commands =
                super.getAvailableCommands().buildUpon()
                    .addAll(
                        COMMAND_SEEK_TO_PREVIOUS,
                        COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                        COMMAND_SEEK_TO_NEXT,
                        COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                    )
                    .build()

            override fun isCommandAvailable(command: Int): Boolean = when (command) {
                COMMAND_SEEK_TO_PREVIOUS,
                COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                COMMAND_SEEK_TO_NEXT,
                COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                -> true
                else -> super.isCommandAvailable(command)
            }

            override fun seekToPrevious() {
                graph.player.skipPrevious()
            }

            override fun seekToPreviousMediaItem() {
                graph.player.skipPrevious()
            }

            override fun seekToNext() {
                graph.player.skipNext()
            }

            override fun seekToNextMediaItem() {
                graph.player.skipNext()
            }
        }

        val session = MediaSession.Builder(this, sessionPlayer)
            .setSessionActivity(launchIntent)
            .build()
        mediaSession = session
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = mediaSession

    override fun onTaskRemoved(rootIntent: Intent?) {
        val graph = (application as MooziacApp).graph
        if (!graph.prefs.backgroundPlaybackCache) {
            mediaSession?.player?.run {
                pause()
                stop()
                clearMediaItems()
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            stopSelf()
            graph.appCloseSignal.tryEmit(Unit)
            return
        }
        super.onTaskRemoved(rootIntent)
    }

    private fun updateAudioEffectSession(newSessionId: Int) {
        if (newSessionId == mooziacAudioSessionId) return
        if (mooziacAudioSessionId != 0 && mooziacAudioSessionId != C.AUDIO_SESSION_ID_UNSET) {
            closeAudioEffectSession()
        }
        mooziacAudioSessionId = if (newSessionId != C.AUDIO_SESSION_ID_UNSET) newSessionId else 0
        if (mooziacAudioSessionId != 0) {
            sendBroadcast(
                Intent(AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION)
                    .putExtra(AudioEffect.EXTRA_AUDIO_SESSION, mooziacAudioSessionId)
                    .putExtra(AudioEffect.EXTRA_PACKAGE_NAME, packageName)
                    .putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC),
            )
            app.mooziac.ui.player.reapplySystemEqualizerIfEnabled(this)
        }
    }

    private fun closeAudioEffectSession() {
        val oldId = mooziacAudioSessionId
        app.mooziac.ui.player.releasePlayerAudioEffects()
        if (oldId != 0 && oldId != C.AUDIO_SESSION_ID_UNSET) {
            sendBroadcast(
                Intent(AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION)
                    .putExtra(AudioEffect.EXTRA_AUDIO_SESSION, oldId)
                    .putExtra(AudioEffect.EXTRA_PACKAGE_NAME, packageName)
                    .putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC),
            )
        }
        mooziacAudioSessionId = 0
    }

    override fun onDestroy() {
        serviceScope.cancel()
        closeAudioEffectSession()
        mediaSession?.run {
            player.release()
            release()
        }
        (application as MooziacApp).graph.media.playingFormat.value = null
        mediaSession = null
        player = null
        super.onDestroy()
    }
}

@Volatile var mooziacAudioSessionId = 0
