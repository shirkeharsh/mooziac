package app.mooziac.ui.player

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeDown
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Usb
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.core.graphics.ColorUtils
import app.mooziac.R
import app.mooziac.core.connect.MooziacConnectClient
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.ButtonAnimation
import app.mooziac.ui.theme.LocalButtonAnimation
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.theme.AppTextFontFamily
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.allowHardware
import coil3.toBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.floor
import kotlin.math.roundToInt
import kotlin.random.Random

private const val MESH_GRID = 6
private const val MESH_TEX = 32
private const val MESH_PX = 120
private const val MESH_BLUR_RADIUS = 1
private const val MESH_BLUR_PASSES = 3
private const val MESH_VIBRANCE = 1.12f
private const val MESH_FLOOR = 0.045f
private const val MESH_FADE_MS = 900
private const val MESH_CACHE_LIMIT = 64

private class ArtworkMeshTexture(val image: ImageBitmap, val pixels: IntArray)

private val meshTextureCache = object : LinkedHashMap<String, ArtworkMeshTexture>(0, 0.75f, true) {
    override fun removeEldestEntry(eldest: Map.Entry<String, ArtworkMeshTexture>) = size > MESH_CACHE_LIMIT
}

private fun argbInt(r: Int, g: Int, b: Int): Int =
    (0xFF shl 24) or (r shl 16) or (g shl 8) or b

private fun lerpArgb(from: Int, to: Int, t: Float): Int {
    if (t <= 0f) return from
    if (t >= 1f) return to
    fun ch(shift: Int): Int {
        val a = (from shr shift) and 0xFF
        val b = (to shr shift) and 0xFF
        return (a + (b - a) * t).roundToInt().coerceIn(0, 255)
    }
    return argbInt(ch(16), ch(8), ch(0))
}

private fun smoothstep(t: Float): Float {
    val x = t.coerceIn(0f, 1f)
    return x * x * (3f - 2f * x)
}

private fun liftColor(color: Int): Int {
    val hsl = FloatArray(3)
    ColorUtils.colorToHSL(color, hsl)
    hsl[1] = (hsl[1] * MESH_VIBRANCE).coerceAtMost(1f)
    hsl[2] = hsl[2].coerceAtLeast(MESH_FLOOR)
    return ColorUtils.HSLToColor(hsl)
}

private fun boxBlurPass(
    source: IntArray,
    target: IntArray,
    size: Int,
    radius: Int,
    horizontal: Boolean,
) {
    val window = radius * 2 + 1
    for (fixed in 0 until size) {
        var r = 0
        var g = 0
        var b = 0
        fun px(at: Int): Int {
            val pos = at.coerceIn(0, size - 1)
            return if (horizontal) source[fixed * size + pos] else source[pos * size + fixed]
        }
        for (offset in -radius..radius) {
            val c = px(offset)
            r += (c shr 16) and 0xFF
            g += (c shr 8) and 0xFF
            b += c and 0xFF
        }
        for (moving in 0 until size) {
            val idx = if (horizontal) fixed * size + moving else moving * size + fixed
            target[idx] = argbInt((r + window / 2) / window, (g + window / 2) / window, (b + window / 2) / window)
            val leaving = px(moving - radius)
            val entering = px(moving + radius + 1)
            r += ((entering shr 16) and 0xFF) - ((leaving shr 16) and 0xFF)
            g += ((entering shr 8) and 0xFF) - ((leaving shr 8) and 0xFF)
            b += (entering and 0xFF) - (leaving and 0xFF)
        }
    }
}

private fun buildArtworkMesh(bitmap: Bitmap, seed: Int): ArtworkMeshTexture? {
    val w = bitmap.width
    val h = bitmap.height
    if (w < 1 || h < 1) return null
    val cols = MESH_GRID.coerceAtMost(w)
    val rows = MESH_GRID.coerceAtMost(h)
    val cells = cols * rows
    val red = LongArray(cells)
    val green = LongArray(cells)
    val blue = LongArray(cells)
    val count = IntArray(cells)
    val rowBuf = IntArray(w)
    val rowStep = (h / 128).coerceAtLeast(1)
    val colStep = (w / 128).coerceAtLeast(1)

    var y = 0
    while (y < h) {
        bitmap.getPixels(rowBuf, 0, w, 0, y, w, 1)
        val rowBase = ((h - 1 - y) * rows / h) * cols
        var x = 0
        while (x < w) {
            val cell = rowBase + x * cols / w
            val p = rowBuf[x]
            red[cell] += (p shr 16) and 0xFF
            green[cell] += (p shr 8) and 0xFF
            blue[cell] += p and 0xFF
            count[cell]++
            x += colStep
        }
        y += rowStep
    }

    val grid = IntArray(cells) { cell ->
        val n = count[cell].coerceAtLeast(1)
        liftColor(argbInt((red[cell] / n).toInt(), (green[cell] / n).toInt(), (blue[cell] / n).toInt()))
    }

    // Shift rows below the seam cyclically to keep neighbor gradients smooth without mirror artifacts.
    val shifted = grid.copyOf()
    if (rows > 1) {
        val random = Random(seed)
        val mirror = random.nextBoolean()
        val shift = random.nextInt(cols)
        for (row in 1 until rows) {
            val base = row * cols
            for (x in 0 until cols) {
                val src = if (mirror) cols - 1 - x else x
                shifted[base + x] = grid[base + (src + shift) % cols]
            }
        }
    }

    val texels = IntArray(MESH_TEX * MESH_TEX)
    for (ty in 0 until MESH_TEX) {
        val fy = (ty + 0.5f) / MESH_TEX * rows - 0.5f
        val y0 = floor(fy).toInt().coerceIn(0, rows - 1)
        val y1 = (y0 + 1).coerceAtMost(rows - 1)
        val wy = smoothstep(fy - y0)
        for (tx in 0 until MESH_TEX) {
            val fx = (tx + 0.5f) / MESH_TEX * cols - 0.5f
            val x0 = floor(fx).toInt().coerceIn(0, cols - 1)
            val x1 = (x0 + 1).coerceAtMost(cols - 1)
            val wx = smoothstep(fx - x0)
            val top = lerpArgb(shifted[y0 * cols + x0], shifted[y0 * cols + x1], wx)
            val bottom = lerpArgb(shifted[y1 * cols + x0], shifted[y1 * cols + x1], wx)
            texels[ty * MESH_TEX + tx] = lerpArgb(top, bottom, wy)
        }
    }

    val scratch = IntArray(texels.size)
    repeat(MESH_BLUR_PASSES) {
        boxBlurPass(texels, scratch, MESH_TEX, MESH_BLUR_RADIUS, horizontal = true)
        boxBlurPass(scratch, texels, MESH_TEX, MESH_BLUR_RADIUS, horizontal = false)
    }

    val outBitmap = Bitmap.createBitmap(texels, MESH_TEX, MESH_TEX, Bitmap.Config.ARGB_8888)
    return ArtworkMeshTexture(outBitmap.asImageBitmap(), texels)
}

private fun blendMeshTextures(from: ArtworkMeshTexture, to: ArtworkMeshTexture, amount: Float): ArtworkMeshTexture {
    val t = amount.coerceIn(0f, 1f)
    if (t <= 0f) return from
    if (t >= 1f) return to
    val out = IntArray(from.pixels.size) { i -> lerpArgb(from.pixels[i], to.pixels[i], t) }
    return ArtworkMeshTexture(Bitmap.createBitmap(out, MESH_TEX, MESH_TEX, Bitmap.Config.ARGB_8888).asImageBitmap(), out)
}

@Composable
internal fun AppleMusicArtworkMeshBackdrop(
    artworkUrl: String,
    trackId: String,
    pureOledBlack: Boolean,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val lowPower = LocalLowPower.current
    val resolvedUrl = remember(artworkUrl, trackId) { ArtworkUrl.preview(artworkUrl, trackId) }
    var target by remember { mutableStateOf(meshTextureCache[resolvedUrl]) }

    LaunchedEffect(resolvedUrl) {
        val cached = meshTextureCache[resolvedUrl]
        if (cached != null) {
            target = cached
            return@LaunchedEffect
        }
        val built = withContext(Dispatchers.Default) {
            val req = ImageRequest.Builder(context)
                .data(resolvedUrl)
                .size(MESH_PX, MESH_PX)
                .allowHardware(false)
                .build()
            val bmp = runCatching {
                SingletonImageLoader.get(context).execute(req).image?.toBitmap()
            }.getOrNull() ?: return@withContext null
            buildArtworkMesh(bmp, resolvedUrl.hashCode())
        }
        if (built != null) {
            meshTextureCache[resolvedUrl] = built
            target = built
        }
    }

    var shown by remember { mutableStateOf(target) }
    var incoming by remember { mutableStateOf<ArtworkMeshTexture?>(null) }
    val fade = remember { Animatable(0f) }

    LaunchedEffect(target) {
        val next = target ?: return@LaunchedEffect
        incoming?.let { pending ->
            val base = shown
            shown = if (base != null) blendMeshTextures(base, pending, fade.value) else pending
        }
        incoming = null
        if (next === shown) return@LaunchedEffect
        if (shown == null) {
            shown = next
            return@LaunchedEffect
        }
        incoming = next
        fade.snapTo(0f)
        fade.animateTo(1f, tween(MESH_FADE_MS, easing = FastOutSlowInEasing))
        shown = next
        incoming = null
    }

    Canvas(
        modifier = modifier
            .fillMaxSize()
            .background(if (pureOledBlack) Color.Black else Color(0xFF121212)),
    ) {
        val dst = IntSize(size.width.roundToInt().coerceAtLeast(1), size.height.roundToInt().coerceAtLeast(1))
        shown?.let {
            drawImage(
                image = it.image,
                srcOffset = IntOffset.Zero,
                srcSize = IntSize(it.image.width, it.image.height),
                dstOffset = IntOffset.Zero,
                dstSize = dst,
                alpha = 1f,
                filterQuality = FilterQuality.Low,
            )
        }
        incoming?.let {
            drawImage(
                image = it.image,
                srcOffset = IntOffset.Zero,
                srcSize = IntSize(it.image.width, it.image.height),
                dstOffset = IntOffset.Zero,
                dstSize = dst,
                alpha = fade.value,
                filterQuality = FilterQuality.Low,
            )
        }
        drawRect(
            brush = Brush.verticalGradient(
                colors = listOf(
                    Color.Black.copy(alpha = if (pureOledBlack) 0.16f else 0.06f),
                    Color.Black.copy(alpha = if (pureOledBlack) 0.42f else 0.28f),
                ),
            ),
        )
    }
}

@Composable
internal fun ThinCapsuleSlider(
    value: Float,
    onValueChange: (Float) -> Unit,
    modifier: Modifier = Modifier,
    onValueChangeFinished: (() -> Unit)? = null,
    upgrading: Boolean = false,
    idleHeight: Dp = 7.dp,
    activeHeight: Dp = 12.dp,
    activeColor: Color = Color.White.copy(alpha = 0.92f),
    inactiveColor: Color = Color.White.copy(alpha = 0.26f),
) {
    var dragging by remember { mutableStateOf(false) }
    val latestOnChange by rememberUpdatedState(onValueChange)
    val latestOnFinish by rememberUpdatedState(onValueChangeFinished)
    val barHeight by animateDpAsState(
        targetValue = if (dragging) activeHeight else idleHeight,
        animationSpec = spring(
            dampingRatio = Spring.DampingRatioMediumBouncy,
            stiffness = Spring.StiffnessMediumLow,
        ),
        label = "capsuleBarHeight",
    )

    val sheenProgress = if (upgrading) {
        val transition = rememberInfiniteTransition(label = "sliderUpgradeSheen")
        val p by transition.animateFloat(
            initialValue = -0.35f,
            targetValue = 1.35f,
            animationSpec = infiniteRepeatable(tween(1100, easing = LinearEasing), RepeatMode.Restart),
            label = "sliderSheenOffset",
        )
        p
    } else null

    Box(
        modifier = modifier
            .fillMaxWidth()
            .height(activeHeight + 22.dp)
            .pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    dragging = true
                    latestOnChange((down.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f))
                    while (true) {
                        val event = awaitPointerEvent()
                        val pointer = event.changes.firstOrNull { it.id == down.id } ?: break
                        if (!pointer.pressed) {
                            pointer.consume()
                            break
                        }
                        if (pointer.positionChanged()) {
                            latestOnChange((pointer.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f))
                            pointer.consume()
                        }
                    }
                    dragging = false
                    latestOnFinish?.invoke()
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .height(barHeight),
        ) {
            val radius = CornerRadius(size.height / 2f)
            drawRoundRect(color = inactiveColor, cornerRadius = radius)
            val clamped = value.coerceIn(0f, 1f)
            val filledW = size.width * clamped
            if (filledW > 0f) {
                drawRoundRect(
                    color = activeColor,
                    size = Size(filledW.coerceAtLeast(size.height.coerceAtMost(size.width)), size.height),
                    cornerRadius = radius,
                )
            }
            if (sheenProgress != null) {
                val bandW = size.width * 0.35f
                val startX = (sheenProgress * size.width) - bandW / 2f
                drawRoundRect(
                    brush = Brush.horizontalGradient(
                        colors = listOf(Color.Transparent, Color.White.copy(alpha = 0.55f), Color.Transparent),
                        startX = startX,
                        endX = startX + bandW,
                    ),
                    cornerRadius = radius,
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun AppleMusicLosslessLabel(
    track: MooziacTrack,
    format: String?,
    bitrateKbps: Int? = null,
    isUpgrading: Boolean = false,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptics = rememberMooziacHaptics()
    val raw = format?.trim()?.takeIf { it.isNotEmpty() }
    if (raw == null && !isUpgrading && bitrateKbps == null) return

    val upper = (raw ?: "").uppercase()
    val isLossless = upper.contains("LOSSLESS") || upper.contains("FLAC") || upper.contains("ALAC") ||
        upper.contains("WAV") || upper.contains("AIFF")
    val isHiRes = isLossless && (
        upper.contains("24-BIT") || upper.contains("32-BIT") ||
            upper.contains("88.2 KHZ") || upper.contains("96 KHZ") ||
            upper.contains("176.4 KHZ") || upper.contains("192 KHZ")
        )
    val isAtmos = upper.contains("DOLBY ATMOS")

    val containerJunk = setOf("MP4", "M4A", "WEBM", "MKV", "MPEG", "OGG", "OCTET-STREAM", "X-M4A", "X-WAV", "UNKNOWN", "AUDIO")
    val cleanedParts = (raw ?: "").split("·")
        .map { it.trim() }
        .filter { part -> part.isNotEmpty() && part.uppercase() !in containerJunk }
    val kbpsLabel = bitrateKbps?.takeIf { it > 0 }?.let { "$it kbps" }
        ?: cleanedParts.firstOrNull { it.contains("kbps", true) }
    val khzLabel = cleanedParts.firstOrNull { it.contains("kHz", true) }

    val label = when {
        isUpgrading -> "Upgrading…"
        isAtmos -> "Dolby Atmos"
        isHiRes -> "Hi-Res Lossless"
        isLossless -> "Lossless"
        kbpsLabel != null -> kbpsLabel
        khzLabel != null -> khzLabel
        else -> cleanedParts.firstOrNull().orEmpty().ifBlank { return }
    }

    val pulseAlpha = if (isUpgrading) {
        val transition = rememberInfiniteTransition(label = "appleLosslessPulse")
        val a by transition.animateFloat(
            initialValue = 0.42f,
            targetValue = 0.95f,
            animationSpec = infiniteRepeatable(tween(750), RepeatMode.Reverse),
            label = "appleLosslessAlpha",
        )
        a
    } else 1f

    Row(
        modifier = modifier
            .alpha(pulseAlpha)
            .combinedClickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = {
                    haptics.click()
                    onClick()
                },
                onLongClick = {
                    if (!track.isLocal) {
                        haptics.longPress()
                        onLongClick()
                    }
                },
            ),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (isLossless) {
            Icon(
                painter = painterResource(R.drawable.ic_lossless),
                contentDescription = null,
                tint = Color.White.copy(alpha = 0.88f),
                modifier = Modifier.size(width = 14.dp, height = 8.dp),
            )
        }
        Text(
            text = label,
            color = Color.White.copy(alpha = 0.86f),
            fontFamily = AppTextFontFamily,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.SemiBold,
            letterSpacing = 0.25.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun AppleMusicTransportRow(
    isPlaying: Boolean,
    isLoading: Boolean,
    onPrevious: () -> Unit,
    onPlayPause: () -> Unit,
    onNext: () -> Unit,
    compact: Boolean = false,
) {
    val playSize = if (compact) 56.dp else 68.dp
    val playTouch = if (compact) 74.dp else 88.dp
    val skipSize = if (compact) 42.dp else 50.dp
    val skipTouch = if (compact) 50.dp else 58.dp
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceAround,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AppleTransportIconButton(
            iconRes = R.drawable.ic_player_previous,
            contentDescription = "Previous",
            size = skipSize,
            touchSize = skipTouch,
            heightScale = 0.85f,
            forward = false,
            onClick = onPrevious,
        )
        if (isLoading) {
            Box(Modifier.size(playTouch), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(
                    color = Color.White,
                    strokeWidth = 3.dp,
                    modifier = Modifier.size(if (compact) 30.dp else 36.dp),
                )
            }
        } else {
            AppleTransportIconButton(
                iconRes = if (isPlaying) R.drawable.ic_player_pause else R.drawable.ic_player_play,
                contentDescription = if (isPlaying) "Pause" else "Play",
                size = playSize,
                touchSize = playTouch,
                heightScale = 1f,
                forward = true,
                onClick = onPlayPause,
            )
        }
        AppleTransportIconButton(
            iconRes = R.drawable.ic_player_next,
            contentDescription = "Next",
            size = skipSize,
            touchSize = skipTouch,
            heightScale = 0.85f,
            forward = true,
            onClick = onNext,
        )
    }
}

@Composable
private fun AppleTransportIconButton(
    iconRes: Int,
    contentDescription: String,
    size: Dp,
    touchSize: Dp,
    heightScale: Float,
    forward: Boolean = true,
    onClick: () -> Unit,
) {
    val haptics = rememberMooziacHaptics()
    val style = LocalButtonAnimation.current
    val interaction = remember { MutableInteractionSource() }
    var tapTick by remember { mutableStateOf(0) }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.90f else 1f,
        animationSpec = spring(dampingRatio = 0.86f, stiffness = 560f),
        label = "appleTransportScale",
    )
    val travel by animateFloatAsState(
        targetValue = tapTick.toFloat(),
        animationSpec = tween(250),
        label = "appleTransportAnim",
    )
    Box(
        modifier = Modifier
            .size(touchSize)
            .clickable(interactionSource = interaction, indication = null) {
                tapTick++
                haptics.click()
                onClick()
            },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            painter = painterResource(iconRes),
            contentDescription = contentDescription,
            tint = Color.White,
            modifier = Modifier
                .size(size)
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale * heightScale
                }
                .buttonMotion(style, forward) { travel % 1f },
        )
    }
}

@Composable
internal fun AppleMusicVolumeRow(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val audio = remember(context) { context.getSystemService(AudioManager::class.java) }
    val maxVolume = remember(audio) { (audio?.getStreamMaxVolume(AudioManager.STREAM_MUSIC) ?: 15).coerceAtLeast(1) }
    var dragging by remember { mutableStateOf(false) }
    var level by remember(audio, maxVolume) {
        mutableFloatStateOf((audio?.getStreamVolume(AudioManager.STREAM_MUSIC) ?: 0) / maxVolume.toFloat())
    }

    DisposableEffect(context, audio, maxVolume) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                if (!dragging && audio != null) {
                    level = audio.getStreamVolume(AudioManager.STREAM_MUSIC) / maxVolume.toFloat()
                }
            }
        }
        val filter = IntentFilter("android.media.VOLUME_CHANGED_ACTION")
        runCatching {
            ContextCompat.registerReceiver(context, receiver, filter, ContextCompat.RECEIVER_EXPORTED)
        }
        onDispose { runCatching { context.unregisterReceiver(receiver) } }
    }

    val tint = Color.White.copy(alpha = 0.55f)
    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            imageVector = Icons.AutoMirrored.Rounded.VolumeDown,
            contentDescription = null,
            tint = tint,
            modifier = Modifier.size(20.dp),
        )
        Spacer(Modifier.width(10.dp))
        ThinCapsuleSlider(
            value = level,
            onValueChange = { next ->
                dragging = true
                level = next
                runCatching {
                    audio?.setStreamVolume(AudioManager.STREAM_MUSIC, (next * maxVolume).roundToInt(), 0)
                }
            },
            onValueChangeFinished = { dragging = false },
            idleHeight = 6.dp,
            activeHeight = 10.dp,
            modifier = Modifier.weight(1f),
        )
        Spacer(Modifier.width(10.dp))
        Icon(
            imageVector = Icons.AutoMirrored.Rounded.VolumeUp,
            contentDescription = null,
            tint = tint,
            modifier = Modifier.size(20.dp),
        )
    }
}

@Composable
internal fun AppleMusicBottomRow(
    player: MooziacPlayerCoordinator,
    lyricsOpen: Boolean,
    onLyrics: () -> Unit,
    onQueue: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    val audio = remember(context) { context.getSystemService(AudioManager::class.java) }
    var activeType by remember { mutableStateOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) }
    var activeName by remember { mutableStateOf("") }
    var activeLabel by remember { mutableStateOf("This phone") }
    val preferred by player.preferredOutput.collectAsState()
    val casting by player.casting.collectAsState()
    val remoteState by MooziacConnectClient.state.collectAsState()
    var showOutputSheet by remember { mutableStateOf(false) }

    LaunchedEffect(context) { MooziacConnectClient.startDiscovery(context) }

    fun refreshOutput() {
        val outs = audio?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
        val picked = preferred?.let { pref -> outs.firstOrNull { it.id == pref.id } }
            ?: outs.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_BLE_SPEAKER ||
                    it.type == AudioDeviceInfo.TYPE_HEARING_AID
            } ?: outs.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_USB_HEADSET || it.type == AudioDeviceInfo.TYPE_USB_DEVICE
            } ?: outs.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET || it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES
            } ?: outs.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            }
        if (picked != null) {
            activeType = picked.type
            activeName = picked.productName.toString()
            activeLabel = picked.outputLabel() ?: "Audio output"
        }
    }

    DisposableEffect(audio, preferred) {
        refreshOutput()
        val cb = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) = refreshOutput()
            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) = refreshOutput()
        }
        audio?.registerAudioDeviceCallback(cb, null)
        onDispose { audio?.unregisterAudioDeviceCallback(cb) }
    }

    val isExternal = activeType == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
        activeType == AudioDeviceInfo.TYPE_BLE_HEADSET ||
        activeType == AudioDeviceInfo.TYPE_BLE_SPEAKER ||
        activeType == AudioDeviceInfo.TYPE_HEARING_AID ||
        activeType == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
        activeType == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
        activeType == AudioDeviceInfo.TYPE_USB_HEADSET ||
        activeType == AudioDeviceInfo.TYPE_USB_DEVICE

    val isCasting = casting && remoteState.connected
    val glyphTint = Color.White.copy(alpha = 0.78f)
    val outputTint = if (isCasting) tokens.accent else glyphTint

    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceAround,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val lyricsInteraction = remember { MutableInteractionSource() }
        var lyricsTap by remember { mutableStateOf(0) }
        val outputInteraction = remember { MutableInteractionSource() }
        var outputTap by remember { mutableStateOf(0) }
        val queueInteraction = remember { MutableInteractionSource() }
        var queueTap by remember { mutableStateOf(0) }

        // Left: Lyrics
        Box(
            modifier = Modifier
                .size(46.dp)
                .softPressCircle(
                    interactionSource = lyricsInteraction,
                    trigger = lyricsTap,
                    alpha = 0.16f,
                    diameter = 46.dp,
                )
                .background(if (lyricsOpen) Color.White.copy(alpha = 0.62f) else Color.Transparent, RoundedCornerShape(8.dp))
                .clickable(interactionSource = lyricsInteraction, indication = null) {
                    lyricsTap++
                    haptics.click()
                    onLyrics()
                },
            contentAlignment = Alignment.Center,
        ) {
            AppleLyricsGlyph(
                color = if (lyricsOpen) Color.Black else glyphTint,
                modifier = Modifier.size(24.dp),
            )
        }

        // Middle: Audio output selector (uses earbuds vector for Bluetooth earbuds)
        Box(
            modifier = Modifier
                .size(46.dp)
                .softPressCircle(
                    interactionSource = outputInteraction,
                    trigger = outputTap,
                    alpha = 0.16f,
                    diameter = 46.dp,
                )
                .clickable(interactionSource = outputInteraction, indication = null) {
                    outputTap++
                    haptics.click()
                    showOutputSheet = true
                },
            contentAlignment = Alignment.Center,
        ) {
            when {
                isCasting -> Icon(
                    imageVector = Icons.Rounded.Laptop,
                    contentDescription = remoteState.deviceName.ifBlank { "Audio output" },
                    tint = outputTint,
                    modifier = Modifier.size(23.dp),
                )
                !isExternal -> AppleAirPlayGlyph(
                    color = outputTint,
                    modifier = Modifier.size(21.dp),
                )
                isLikelyEarbuds(activeName, activeType) -> Icon(
                    painter = painterResource(R.drawable.ic_output_buds),
                    contentDescription = activeLabel,
                    tint = outputTint,
                    modifier = Modifier.size(30.dp),
                )
                isLikelySpeaker(activeName, activeType) -> Icon(
                    painter = painterResource(R.drawable.ic_output_speaker),
                    contentDescription = activeLabel,
                    tint = outputTint,
                    modifier = Modifier.size(23.dp),
                )
                activeType == AudioDeviceInfo.TYPE_USB_HEADSET || activeType == AudioDeviceInfo.TYPE_USB_DEVICE -> Icon(
                    imageVector = Icons.Rounded.Usb,
                    contentDescription = activeLabel,
                    tint = outputTint,
                    modifier = Modifier.size(23.dp),
                )
                else -> Icon(
                    imageVector = Icons.Rounded.Headphones,
                    contentDescription = activeLabel,
                    tint = outputTint,
                    modifier = Modifier.size(23.dp),
                )
            }
        }

        // Right: Queue
        Box(
            modifier = Modifier
                .size(46.dp)
                .softPressCircle(
                    interactionSource = queueInteraction,
                    trigger = queueTap,
                    alpha = 0.16f,
                    diameter = 46.dp,
                )
                .clickable(interactionSource = queueInteraction, indication = null) {
                    queueTap++
                    haptics.click()
                    onQueue()
                },
            contentAlignment = Alignment.Center,
        ) {
            AppleQueueGlyph(
                color = glyphTint,
                modifier = Modifier.size(24.dp),
            )
        }
    }

    if (showOutputSheet) {
        AudioOutputSheet(
            player = player,
            onDismiss = { showOutputSheet = false },
        )
    }
}

@Composable
private fun AppleLyricsGlyph(color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val w = size.width
        val h = size.height
        val stroke = Stroke(width = 1.6.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round)
        val l = w * 0.12f
        val r = w * 0.88f
        val t = h * 0.14f
        val b = h * 0.72f
        val rad = w * 0.20f
        val bubble = Path().apply {
            moveTo(l + rad, t)
            lineTo(r - rad, t)
            quadraticTo(r, t, r, t + rad)
            lineTo(r, b - rad)
            quadraticTo(r, b, r - rad, b)
            lineTo(w * 0.44f, b)
            lineTo(w * 0.24f, h * 0.89f)
            lineTo(w * 0.27f, b)
            lineTo(l + rad, b)
            quadraticTo(l, b, l, b - rad)
            lineTo(l, t + rad)
            quadraticTo(l, t, l + rad, t)
            close()
        }
        drawPath(bubble, color = color, style = stroke)
        // Quote marks inside bubble
        val dotR = w * 0.055f
        drawCircle(color, radius = dotR, center = Offset(w * 0.39f, h * 0.40f))
        drawLine(color, Offset(w * 0.43f, h * 0.42f), Offset(w * 0.36f, h * 0.52f), strokeWidth = 1.4.dp.toPx(), cap = StrokeCap.Round)
        drawCircle(color, radius = dotR, center = Offset(w * 0.61f, h * 0.40f))
        drawLine(color, Offset(w * 0.65f, h * 0.42f), Offset(w * 0.58f, h * 0.52f), strokeWidth = 1.4.dp.toPx(), cap = StrokeCap.Round)
    }
}

@Composable
private fun AppleAirPlayGlyph(color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val w = size.width
        val h = size.height
        val cx = w * 0.5f
        val cy = h * 0.46f
        val stroke = Stroke(width = 1.6.dp.toPx(), cap = StrokeCap.Round)
        // Concentric audio broadcast arcs
        listOf(0.42f, 0.29f, 0.16f).forEach { frac ->
            val r = w * frac
            drawArc(
                color = color,
                startAngle = 128f,
                sweepAngle = 284f,
                useCenter = false,
                topLeft = Offset(cx - r, cy - r),
                size = Size(r * 2f, r * 2f),
                style = stroke,
            )
        }
        // Bottom triangle pointing up into center
        val tri = Path().apply {
            moveTo(cx, h * 0.56f)
            lineTo(w * 0.72f, h * 0.88f)
            lineTo(w * 0.28f, h * 0.88f)
            close()
        }
        drawPath(tri, color = color)
    }
}

@Composable
private fun AppleQueueGlyph(color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val w = size.width
        val h = size.height
        val strokeW = 1.7.dp.toPx()
        // Top rounded square indicator + three clean queue bars
        drawRoundRect(
            color = color,
            topLeft = Offset(w * 0.10f, h * 0.20f),
            size = Size(w * 0.18f, w * 0.18f),
            cornerRadius = CornerRadius(w * 0.045f),
        )
        drawLine(color, Offset(w * 0.37f, h * 0.29f), Offset(w * 0.90f, h * 0.29f), strokeWidth = strokeW, cap = StrokeCap.Round)
        drawLine(color, Offset(w * 0.12f, h * 0.53f), Offset(w * 0.90f, h * 0.53f), strokeWidth = strokeW, cap = StrokeCap.Round)
        drawLine(color, Offset(w * 0.12f, h * 0.77f), Offset(w * 0.90f, h * 0.77f), strokeWidth = strokeW, cap = StrokeCap.Round)
    }
}
