package app.mooziac.flashback

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import androidx.activity.compose.BackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.IosShare
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.io.FileOutputStream

/**
 * Full 120 Hz Flashback cinema experience embedded directly inside RoidMooziac.
 * Driven by `assets/flashback_script.json` v5.0.0 with live MooziacDatabase stats.
 */
@Composable
fun FlashbackOverlayScreen(
    stats: RealListeningStats,
    onClose: () -> Unit,
) {
    BackHandler(onBack = onClose)
    val context = LocalContext.current
    val rawScript = remember { FlashbackScript.loadFromAssets(context) }
    val script = remember(rawScript) {
        val filtered = rawScript.slides.filter { it.id != "discovery" }
        val relabeled = filtered.mapIndexed { idx, s ->
            val dur = if (s.id == "busiest") 3900.0 else s.durationMs
            s.copy(label = "%02d / %02d".format(idx + 1, filtered.size), durationMs = dur)
        }
        rawScript.copy(slides = relabeled)
    }

    val haptics = remember { FlashbackHaptics(context) }
    val audio = remember { FlashbackAudio(context, script, stats) }
    val scope = rememberCoroutineScope()
    val shareLayer = rememberGraphicsLayer()
    var sharing by remember { mutableStateOf(false) }
    val dismissDragY = remember { Animatable(0f) }

    var slideIdx by remember { mutableIntStateOf(0) }
    var slideMs by remember { mutableDoubleStateOf(0.0) }
    var isHolding by remember { mutableStateOf(false) }
    var isMuted by remember { mutableStateOf(false) }
    var transitionDir by remember { mutableIntStateOf(1) }

    val beats = remember { HapticBeats() }
    var lastBeatMs by remember { mutableDoubleStateOf(-1.0) }
    var pinataBurstMs by remember { mutableStateOf<Double?>(null) }
    var popClockSec by remember { mutableDoubleStateOf(0.0) }

    fun resetSlideCues() {
        lastBeatMs = -1.0
        pinataBurstMs = null
        val spec = script.slides[slideIdx]
        val heroTitleLen = stats.topTracks.firstOrNull()?.title?.length ?: 12
        beats.populateForSlide(spec, script, heroTitleLen)
        audio.resetTunnelFlags()
    }

    LaunchedEffect(Unit) { resetSlideCues() }

    fun jumpTo(target: Int) {
        val clamped = target.coerceIn(0, script.slides.lastIndex)
        transitionDir = if (clamped >= slideIdx) 1 else -1
        slideIdx = clamped
        slideMs = 0.0
        resetSlideCues()
        haptics.play(if (transitionDir >= 0) Haptic.SkipNext else Haptic.SkipPrevious)
    }

    DisposableEffect(Unit) {
        audio.setPlaying(true)
        onDispose {
            haptics.cancel()
            audio.release()
        }
    }

    LaunchedEffect(isMuted) { audio.muted = isMuted }

    LaunchedEffect(Unit) {
        var lastNs = 0L
        while (true) {
            withFrameNanos { frameNs ->
                if (lastNs != 0L && !isHolding) {
                    slideMs += ((frameNs - lastNs) / 1_000_000.0).coerceIn(0.0, 50.0)
                }
                if (lastNs != 0L) {
                    popClockSec += ((frameNs - lastNs) / 1_000_000_000.0).coerceIn(0.0, 0.05)
                }
                lastNs = frameNs

                val spec = script.slides[slideIdx]
                audio.updateFrame(slideIdx, slideMs, spec.durationMs, isHolding)

                if (!isHolding) {
                    val hit = beats.strongestBetween(lastBeatMs.toFloat(), slideMs.toFloat())
                    lastBeatMs = slideMs
                    if (hit != null) haptics.play(hit)
                }

                val effectiveDur = if (spec.id == "tunnel") script.meta.heroLockTimeMs else spec.durationMs
                if (!isHolding && !sharing && slideMs >= effectiveDur) {
                    if (slideIdx < script.slides.lastIndex) {
                        slideIdx++
                        slideMs = 0.0
                        resetSlideCues()
                        if (slideIdx == 1) haptics.play(Haptic.Slam)
                    } else {
                        slideMs = effectiveDur
                    }
                }
            }
        }
    }

    val spec = script.slides[slideIdx]
    val washCenter by animateColorAsState(spec.washCenter, tween(760), label = "washC")
    val washMid by animateColorAsState(spec.washMid, tween(760), label = "washM")
    val washEdge by animateColorAsState(spec.washEdge, tween(760), label = "washE")

    val cutP = easeOutCubic((slideMs / 520.0).toFloat().coerceIn(0f, 1f))
    val cutScale = if (slideIdx == 0) 1f else lerp(0.95f, 1f, cutP)
    val cutX = if (slideIdx == 0 || slideIdx % 3 != 2) 0f else transitionDir * 64f * (1f - cutP)
    val cutY = if (slideIdx == 0 || slideIdx % 3 != 1) 0f else transitionDir * 52f * (1f - cutP)
    val cutAlpha = if (slideIdx == 0) 1f else cutP
    val cutKick = (1f - ((slideMs / 540.0).toFloat())).coerceIn(0f, 1f)
    val totalTimeSec = ((slideIdx * 6.0) + (slideMs / 1000.0)).toFloat()

    Box(
        modifier = Modifier
            .fillMaxSize()
            .graphicsLayer {
                val dy = dismissDragY.value.coerceAtLeast(0f)
                translationY = dy
                val p = (dy / 900f).coerceIn(0f, 1f)
                alpha = 1f - p * 0.35f
                val s = 1f - p * 0.06f
                scaleX = s
                scaleY = s
            }
            .background(
                Brush.radialGradient(
                    colors = listOf(washCenter, washMid, washEdge),
                    center = Offset(spec.washX * 1080f, spec.washY * 2200f),
                    radius = 2000f,
                ),
            )
            .pointerInput(Unit) {
                var lastDrag = 0f
                detectVerticalDragGestures(
                    onDragStart = { lastDrag = 0f },
                    onVerticalDrag = { _, delta ->
                        lastDrag = delta
                        val next = (dismissDragY.value + delta).coerceAtLeast(0f)
                        scope.launch { dismissDragY.snapTo(next) }
                    },
                    onDragCancel = {
                        scope.launch { dismissDragY.animateTo(0f, tween(220)) }
                    },
                    onDragEnd = {
                        if (dismissDragY.value > 220f || lastDrag > 32f) {
                            scope.launch {
                                dismissDragY.animateTo(2200f, tween(220))
                                onClose()
                            }
                        } else {
                            scope.launch { dismissDragY.animateTo(0f, tween(220)) }
                        }
                    },
                )
            }
            .pointerInput(script.slides.size) {
                detectTapGestures(
                    onPress = {
                        var held = false
                        try {
                            val releasedEarly = withTimeoutOrNull(180L) { tryAwaitRelease() }
                            if (releasedEarly == null) {
                                held = true
                                isHolding = true
                                haptics.play(Haptic.Pause)
                                tryAwaitRelease()
                            }
                        } finally {
                            if (held) {
                                isHolding = false
                                haptics.play(Haptic.Resume)
                            }
                        }
                    },
                    onTap = { offset ->
                        if (spec.id == "summary" && pinataBurstMs == null && slideMs < 1050.0) {
                            pinataBurstMs = slideMs
                            haptics.play(Haptic.Slam)
                            return@detectTapGestures
                        }
                        if (offset.x < size.width * 0.34f) jumpTo(slideIdx - 1) else jumpTo(slideIdx + 1)
                    },
                )
            },
    ) {
        if (spec.id == "summary") {
            OxbloodAuroraBackdrop(timeSec = totalTimeSec)
        } else {
            AmbientGoldenSkyLayer(timeSec = totalTimeSec, cutKick = cutKick, accent = spec.washCenter)
        }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .drawWithContent {
                    shareLayer.record { this@drawWithContent.drawContent() }
                    drawLayer(shareLayer)
                }
                .graphicsLayer {
                    scaleX = cutScale
                    scaleY = cutScale
                    translationX = cutX * density
                    translationY = cutY * density
                    alpha = cutAlpha
                },
        ) {
            when (spec.id) {
                "tunnel" -> SlideTunnel(script, stats, slideMs)
                "minutes" -> SlideMinutes(stats, slideMs)
                "busiest" -> SlideBusiest(script, stats, slideMs)
                "clock" -> SlideClock(stats, slideMs)
                "artistReveal" -> SlideArtistReveal(stats, slideMs)
                "topArtists" -> SlideTopArtists(stats, slideMs)
                "songReveal" -> SlideSongReveal(stats, slideMs)
                "topSongs" -> SlideTopSongs(stats, slideMs)
                "months" -> SlideMonths(stats, slideMs)
                "summary" -> SlideSummary(stats, slideMs, pinataBurstMs)
            }
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                script.slides.forEachIndexed { idx, s ->
                    val fill = when {
                        idx < slideIdx -> 1f
                        idx == slideIdx -> (slideMs / (if (s.id == "tunnel") script.meta.heroLockTimeMs else s.durationMs)).toFloat().coerceIn(0f, 1f)
                        else -> 0f
                    }
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .height(2.5.dp)
                            .clip(RoundedCornerShape(2.dp))
                            .background(Color.White.copy(alpha = 0.24f)),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxHeight()
                                .fillMaxWidth(fill)
                                .background(Color.White),
                        )
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Column {
                    Text(
                        "${spec.label} · ${spec.kicker.uppercase()}",
                        color = Color.White.copy(alpha = 0.72f),
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 1.4.sp,
                    )
                    if (isHolding) {
                        Text("PAUSED", color = Color(0xFFE8C488), fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.8.sp)
                    }
                }
                Row {
                    IconButton(
                        enabled = !sharing,
                        onClick = {
                            sharing = true
                            scope.launch {
                                runCatching {
                                    val bmp = shareLayer.toImageBitmap().asAndroidBitmap()
                                        .copy(Bitmap.Config.ARGB_8888, false)
                                    shareFlashbackCard(context, bmp)
                                }
                                sharing = false
                            }
                        },
                        modifier = Modifier.size(34.dp),
                    ) {
                        Icon(
                            Icons.Rounded.IosShare,
                            contentDescription = "Share",
                            tint = Color.White.copy(alpha = 0.88f),
                            modifier = Modifier.size(18.dp),
                        )
                    }
                    IconButton(onClick = { isMuted = !isMuted }, modifier = Modifier.size(34.dp)) {
                        Icon(
                            if (isMuted) Icons.Rounded.VolumeOff else Icons.Rounded.VolumeUp,
                            contentDescription = "Mute",
                            tint = Color.White.copy(alpha = 0.85f),
                            modifier = Modifier.size(18.dp),
                        )
                    }
                    IconButton(onClick = { jumpTo(0) }, modifier = Modifier.size(34.dp)) {
                        Icon(
                            Icons.Rounded.Refresh,
                            contentDescription = "Replay",
                            tint = Color.White.copy(alpha = 0.85f),
                            modifier = Modifier.size(18.dp),
                        )
                    }
                    IconButton(onClick = onClose, modifier = Modifier.size(34.dp)) {
                        Icon(
                            Icons.Rounded.Close,
                            contentDescription = "Close",
                            tint = Color.White.copy(alpha = 0.85f),
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }
            }
        }

        if (spec.id == "minutes" || spec.id == "artistReveal") {
            AmbientMusicParticles(timeSec = popClockSec.toFloat(), intensity = if (isHolding) 0.25f else 0.72f)
        }
    }
}

private suspend fun shareFlashbackCard(context: Context, bitmap: Bitmap) {
    val file = withContext(Dispatchers.IO) {
        val dir = File(context.cacheDir, "shared_replay").apply { mkdirs() }
        val out = File(dir, "mooziac-replay-2026.png")
        FileOutputStream(out).use { bitmap.compress(Bitmap.CompressFormat.PNG, 95, it) }
        out
    }
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = "image/png"
        putExtra(Intent.EXTRA_STREAM, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(intent, "Share Replay '26"))
}
