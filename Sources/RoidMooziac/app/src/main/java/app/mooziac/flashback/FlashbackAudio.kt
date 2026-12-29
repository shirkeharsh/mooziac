package app.mooziac.flashback

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp

@OptIn(UnstableApi::class)
class DopplerPanFilterProcessor : BaseAudioProcessor() {
    @Volatile var pan: Float = 0f
    @Volatile var cutoffHz: Float = 18000f
    @Volatile var gain: Float = 0f

    private var sampleRate = 44100f
    private var lpL = 0f
    private var lpR = 0f

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.channelCount != 2 ||
            (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT)
        ) return AudioProcessor.AudioFormat.NOT_SET
        sampleRate = inputAudioFormat.sampleRate.toFloat().coerceAtLeast(8000f)
        return inputAudioFormat
    }

    override fun onFlush() { lpL = 0f; lpR = 0f }
    override fun onReset() { lpL = 0f; lpR = 0f }

    override fun queueInput(inputBuffer: ByteBuffer) {
        if (!inputBuffer.hasRemaining()) return
        val size = inputBuffer.remaining()
        val out = replaceOutputBuffer(size)
        val g = gain
        if (g <= 0.002f) {
            repeat(size) { out.put(0) }
            inputBuffer.position(inputBuffer.limit())
            out.flip()
            return
        }
        val p = pan.coerceIn(-1f, 1f)
        val gL = g * (1f - p.coerceAtLeast(0f) * 0.92f)
        val gR = g * (1f - (-p).coerceAtLeast(0f) * 0.92f)
        val fc = cutoffHz.coerceIn(300f, sampleRate * 0.45f)
        val alpha = (1f - exp(-2f * PI.toFloat() * fc / sampleRate)).coerceIn(0.02f, 1f)

        if (inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT) {
            for (i in 0 until size / 8) {
                val l = inputBuffer.getFloat()
                val r = inputBuffer.getFloat()
                lpL += alpha * (l - lpL)
                lpR += alpha * (r - lpR)
                out.putFloat((lpL * gL).coerceIn(-1f, 1f))
                out.putFloat((lpR * gR).coerceIn(-1f, 1f))
            }
        } else {
            for (i in 0 until size / 4) {
                val l = inputBuffer.getShort() / 32768f
                val r = inputBuffer.getShort() / 32768f
                lpL += alpha * (l - lpL)
                lpR += alpha * (r - lpR)
                out.putShort((lpL * gL * 32767f).toInt().coerceIn(-32768, 32767).toShort())
                out.putShort((lpR * gR * 32767f).toInt().coerceIn(-32768, 32767).toShort())
            }
        }
        out.flip()
    }
}

/**
 * Pure music-only Flashback audio engine (ZERO synthesized sound effects):
 *  - Isolated ExoPlayers (never touches main queue, history, or scrobbling).
 *  - Plays real InnerTube-resolved song streams directly for every slide with smooth fade curves.
 *  - Slide 1 uses Deck A & Deck B Doppler stereo pan + low-pass sweep into the #1 song.
 *  - Slides 2..10 play the exact matched song shown on that slide (fallback to next resolved song).
 */
@OptIn(UnstableApi::class)
class FlashbackAudio(
    private val appContext: Context,
    private val script: FlashbackScript,
    private val stats: RealListeningStats,
) {
    private val procA = DopplerPanFilterProcessor()
    private val procB = DopplerPanFilterProcessor()

    private fun buildMediaSourceFactory(url: String): DefaultMediaSourceFactory {
        val headers = stats.streamHeadersByUrl[url].orEmpty()
        val http = DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(10_000)
            .setReadTimeoutMs(15_000)
            .apply {
                val ua = headers["User-Agent"] ?: headers["user-agent"]
                if (!ua.isNullOrBlank()) setUserAgent(ua)
                if (headers.isNotEmpty()) setDefaultRequestProperties(headers)
            }
        return DefaultMediaSourceFactory(DefaultDataSource.Factory(appContext, http))
    }

    private fun buildDeck(proc: DopplerPanFilterProcessor?, label: String): ExoPlayer {
        val rf = if (proc != null) {
            object : DefaultRenderersFactory(appContext) {
                override fun buildAudioSink(ctx: Context, enableFloatOutput: Boolean, enableAudioTrackPlaybackParams: Boolean): AudioSink =
                    DefaultAudioSink.Builder(ctx).setAudioProcessors(arrayOf(proc)).build()
            }
        } else DefaultRenderersFactory(appContext)

        return ExoPlayer.Builder(appContext, rf).build().apply {
            setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                    .build(),
                false,
            )
            repeatMode = Player.REPEAT_MODE_ALL
            addListener(object : Player.Listener {
                override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                    android.util.Log.e("MooziacReplay", "player[$label] error=${error.errorCodeName} msg=${error.message}")
                }
                override fun onPlaybackStateChanged(playbackState: Int) {
                    if (playbackState == Player.STATE_READY) {
                        android.util.Log.i("MooziacReplay", "player[$label] READY")
                    }
                }
            })
        }
    }

    private val deckA: ExoPlayer = buildDeck(procA, "deckA")
    private val deckB: ExoPlayer = buildDeck(procB, "deckB")
    private val bed: ExoPlayer = buildDeck(null, "bed").apply { volume = 0f }

    private var activeDeckAEvent = ""
    private var activeDeckBEvent = ""
    private var activeBedKey = ""
    @Volatile var muted = false

    private fun resolveTrackUrl(videoIdOrKey: String?, fallbackSlot: Int): String? {
        if (!videoIdOrKey.isNullOrBlank()) {
            stats.resolvedStreamUrls[videoIdOrKey]?.takeIf { it.isNotBlank() }?.let { return it }
        }
        val b = stats.bundleTracks
        if (b.isEmpty()) return null
        return b[((fallbackSlot % b.size) + b.size) % b.size].audioAsset.takeIf { it.isNotBlank() }
    }

    private fun loadInto(player: ExoPlayer, url: String, startOffsetMs: Long) {
        val uri = if (url.startsWith("/")) Uri.parse("file://$url") else Uri.parse(url)
        val source = if (url.startsWith("http")) {
            buildMediaSourceFactory(url).createMediaSource(MediaItem.fromUri(uri))
        } else {
            DefaultMediaSourceFactory(appContext).createMediaSource(MediaItem.fromUri(uri))
        }
        android.util.Log.i("MooziacReplay", "loadInto startMs=$startOffsetMs host=${uri.host}")
        player.playWhenReady = true
        player.setMediaSource(source, startOffsetMs)
        player.prepare()
    }

    fun setPlaying(playing: Boolean) {
        if (playing) {
            if (!deckA.isPlaying) deckA.play()
            if (!deckB.isPlaying) deckB.play()
            if (!bed.isPlaying) bed.play()
        } else {
            deckA.pause(); deckB.pause(); bed.pause()
        }
    }

    fun resetTunnelFlags() {
        // Pure music engine — no SFX flags to reset
    }

    private fun ensureBedUrl(key: String, url: String?, startOffsetMs: Long = 35_000L) {
        if (url.isNullOrBlank()) { bed.volume = 0f; return }
        if (activeBedKey == key) return
        activeBedKey = key
        runCatching { loadInto(bed, url, startOffsetMs) }
    }

    fun updateFrame(slideIdx: Int, slideMs: Double, slideDurationMs: Double, isPaused: Boolean) {
        if (muted || isPaused) {
            procA.gain = 0f; procB.gain = 0f; bed.volume = 0f
            return
        }

        val spec = script.slides.getOrNull(slideIdx) ?: return

        if (slideIdx == 0) {
            val inSilence = script.isSilenceGap(slideMs)
            val lockMs = script.meta.heroLockTimeMs

            // Pre-buffer the #1 song silently inside `bed` right from frame 0 so it hits instantly at lockMs!
            val heroVid = stats.topTracks.firstOrNull()?.ytVideoId
            ensureBedUrl("hero:$heroVid", resolveTrackUrl(heroVid, 0), startOffsetMs = 35_000L)

            if (slideMs < script.meta.tunnelDurationMs) {
                var sA: FlashbackScript.PassSample? = null
                var sB: FlashbackScript.PassSample? = null
                for (ev in script.passEvents) {
                    val s = script.evaluatePass(ev, slideMs) ?: continue
                    if (ev.deck == "B") sB = s else sA = s
                }
                driveDeck(deckA, procA, sA, inSilence, true)
                driveDeck(deckB, procB, sB, inSilence, false)
                bed.volume = 0f
            } else if (inSilence) {
                procA.gain = 0f; procB.gain = 0f; bed.volume = 0f
            } else {
                procA.gain = 0f; procB.gain = 0f
                val fi = ((slideMs - lockMs) / 90.0).toFloat().coerceIn(0f, 1f)
                val fo = if (slideMs > slideDurationMs - 450.0) ((slideDurationMs - slideMs) / 450.0).toFloat().coerceIn(0f, 1f) else 1f
                bed.volume = 0.90f * fi * fo
            }
            return
        }

        // Slides 2..10: play exact matched song shown on screen (with clean fallback to resolved top track)
        procA.gain = 0f; procB.gain = 0f
        val desired = stats.desiredClip(spec.id, slideMs)
        val url = resolveTrackUrl(desired?.first, spec.trackIndex)
        val key = if (desired != null && stats.resolvedStreamUrls.containsKey(desired.first)) {
            "clip:${desired.first}"
        } else {
            "slot:${spec.trackIndex}:$url"
        }
        ensureBedUrl(key, url, startOffsetMs = 35_000L)

        val fi = (slideMs / 280.0).toFloat().coerceIn(0f, 1f)
        val fo = if (slideIdx < script.slides.lastIndex && slideMs > slideDurationMs - 380.0) {
            ((slideDurationMs - slideMs) / 380.0).toFloat().coerceIn(0f, 1f)
        } else if (slideIdx == script.slides.lastIndex && slideMs > slideDurationMs - 1400.0) {
            ((slideDurationMs - slideMs) / 1400.0).toFloat().coerceIn(0f, 1f)
        } else 1f
        val targetVol = if (slideIdx == script.slides.lastIndex) 0.78f else 0.68f
        bed.volume = targetVol * fi * fo
    }

    private fun driveDeck(deck: ExoPlayer, proc: DopplerPanFilterProcessor, sample: FlashbackScript.PassSample?, inSilence: Boolean, isA: Boolean) {
        if (sample == null || inSilence) {
            proc.gain *= 0.80f
            return
        }
        val active = if (isA) activeDeckAEvent else activeDeckBEvent
        if (active != sample.event.id) {
            val url = resolveTrackUrl(null, sample.event.slotIndex) ?: run { proc.gain = 0f; return }
            if (isA) activeDeckAEvent = sample.event.id else activeDeckBEvent = sample.event.id
            runCatching { loadInto(deck, url, 35_000L) }
        }
        proc.gain = sample.gain * 0.90f
        proc.pan = sample.pan
        proc.cutoffHz = sample.cutoffHz
        val rate = sample.dopplerRate.coerceIn(0.88f, 1.14f)
        if (abs(deck.playbackParameters.pitch - rate) > 0.015f) {
            deck.playbackParameters = PlaybackParameters(1.0f, rate)
        }
    }

    fun release() {
        runCatching { deckA.release() }
        runCatching { deckB.release() }
        runCatching { bed.release() }
    }
}
