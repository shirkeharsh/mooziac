package app.mooziac.ui.player

import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import app.mooziac.ui.theme.LocalButtonAnimation
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Lyrics
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Repeat
import androidx.compose.material.icons.rounded.RepeatOne
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material.icons.rounded.Usb
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.R
import app.mooziac.core.connect.MooziacConnectClient
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.core.playback.MooziacRepeatMode
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.AppTextFontFamily
import app.mooziac.ui.theme.MooziacTimecodeStyle

internal val SpotifyGreen = Color(0xFF1DB954)
internal val SpotifyMuted = Color(0xFFB3B3B3)
internal val SpotifyBaseDark = Color(0xFF121212)

@Composable
internal fun SpotifyBackdrop(
    topColor: Color,
    pureOledBlack: Boolean,
    modifier: Modifier = Modifier,
) {
    val bottom = if (pureOledBlack) Color.Black else SpotifyBaseDark
    val mid = androidx.compose.ui.graphics.lerp(topColor, bottom, 0.58f)
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    0.0f to topColor,
                    0.46f to mid,
                    0.82f to bottom,
                    1.0f to bottom,
                ),
            ),
    )
}

@Composable
internal fun SpotifyHeaderBar(
    subtitle: String,
    onCollapse: () -> Unit,
    onOpenMenu: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptics = rememberMooziacHaptics()
    val collapseInteraction = remember { MutableInteractionSource() }
    var collapseTap by remember { mutableStateOf(0) }
    val menuInteraction = remember { MutableInteractionSource() }
    var menuTap by remember { mutableStateOf(0) }
    Row(
        modifier = modifier.fillMaxWidth().height(48.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(40.dp)
                .softPressCircle(collapseInteraction, collapseTap, alpha = 0.14f, diameter = 40.dp)
                .clickable(interactionSource = collapseInteraction, indication = null) {
                    collapseTap++
                    haptics.click()
                    onCollapse()
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = Icons.Rounded.ExpandMore,
                contentDescription = "Collapse",
                tint = Color.White,
                modifier = Modifier.size(30.dp),
            )
        }
        Column(
            modifier = Modifier.weight(1f).padding(horizontal = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                text = "PLAYING FROM",
                color = Color.White.copy(alpha = 0.72f),
                fontFamily = AppTextFontFamily,
                fontSize = 9.5.sp,
                fontWeight = FontWeight.Medium,
                letterSpacing = 1.1.sp,
                maxLines = 1,
            )
            Text(
                text = subtitle.ifBlank { "Now Playing" },
                color = Color.White,
                fontFamily = AppDisplayFontFamily,
                fontSize = 12.5.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Box(
            modifier = Modifier
                .size(40.dp)
                .softPressCircle(menuInteraction, menuTap, alpha = 0.14f, diameter = 40.dp)
                .clickable(interactionSource = menuInteraction, indication = null) {
                    menuTap++
                    haptics.click()
                    onOpenMenu()
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = Icons.Rounded.MoreVert,
                contentDescription = "More options",
                tint = Color.White,
                modifier = Modifier.size(23.dp),
            )
        }
    }
}

@Composable
internal fun SpotifySquareArtwork(
    painter: Painter,
    hasArtwork: Boolean,
    title: String,
    modifier: Modifier = Modifier,
) {
    val shape = RoundedCornerShape(8.dp)
    Box(
        modifier = modifier
            .clip(shape)
            .background(Color(0xFF282828), shape),
        contentAlignment = Alignment.Center,
    ) {
        if (hasArtwork) {
            Image(
                painter = painter,
                contentDescription = title,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            Icon(
                imageVector = Icons.Rounded.MusicNote,
                contentDescription = null,
                tint = SpotifyMuted,
                modifier = Modifier.size(64.dp),
            )
        }
    }
}

@Composable
internal fun SpotifySaveButton(
    isLiked: Boolean,
    onToggle: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptics = rememberMooziacHaptics()
    val interaction = remember { MutableInteractionSource() }
    var tapTick by remember { mutableStateOf(0) }
    Box(
        modifier = modifier
            .size(38.dp)
            .softPressCircle(interaction, tapTick, alpha = 0.14f, diameter = 38.dp)
            .clickable(
                interactionSource = interaction,
                indication = null,
            ) {
                tapTick++
                haptics.click()
                onToggle()
            },
        contentAlignment = Alignment.Center,
    ) {
        if (isLiked) {
            Box(
                modifier = Modifier
                    .size(26.dp)
                    .background(SpotifyGreen, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Rounded.Check,
                    contentDescription = "Saved",
                    tint = Color.Black,
                    modifier = Modifier.size(17.dp),
                )
            }
        } else {
            Box(
                modifier = Modifier
                    .size(26.dp)
                    .border(1.8.dp, Color.White.copy(alpha = 0.85f), CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Rounded.Add,
                    contentDescription = "Save track",
                    tint = Color.White,
                    modifier = Modifier.size(17.dp),
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun SpotifyProgressBar(
    fraction: Float,
    positionMs: Long,
    durationMs: Long,
    onScrub: (Float) -> Unit,
    onScrubFinished: () -> Unit,
    modifier: Modifier = Modifier,
    qualityLabel: String? = null,
    onQualityClick: (() -> Unit)? = null,
    onQualityLongClick: (() -> Unit)? = null,
) {
    val haptics = rememberMooziacHaptics()
    var dragging by remember { mutableStateOf(false) }
    val latestOnScrub by rememberUpdatedState(onScrub)
    val latestOnFinish by rememberUpdatedState(onScrubFinished)
    val thumbRadius by animateDpAsState(
        targetValue = if (dragging) 7.5.dp else 5.5.dp,
        animationSpec = spring(dampingRatio = 0.7f, stiffness = 500f),
        label = "spotifyThumbRadius",
    )

    Column(modifier = modifier.fillMaxWidth()) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(28.dp)
                .pointerInput(Unit) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        dragging = true
                        latestOnScrub((down.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f))
                        while (true) {
                            val event = awaitPointerEvent()
                            val pointer = event.changes.firstOrNull { it.id == down.id } ?: break
                            if (!pointer.pressed) {
                                pointer.consume()
                                break
                            }
                            if (pointer.positionChanged()) {
                                latestOnScrub((pointer.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f))
                                pointer.consume()
                            }
                        }
                        dragging = false
                        latestOnFinish()
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Canvas(modifier = Modifier.fillMaxWidth().height(18.dp)) {
                val trackY = size.height / 2f
                val strokeW = 3.5.dp.toPx()
                val clamped = fraction.coerceIn(0f, 1f)
                val endX = size.width * clamped
                drawLine(
                    color = Color.White.copy(alpha = 0.24f),
                    start = Offset(0f, trackY),
                    end = Offset(size.width, trackY),
                    strokeWidth = strokeW,
                    cap = StrokeCap.Round,
                )
                if (endX > 0f) {
                    drawLine(
                        color = Color.White,
                        start = Offset(0f, trackY),
                        end = Offset(endX, trackY),
                        strokeWidth = strokeW,
                        cap = StrokeCap.Round,
                    )
                }
                val thumbX = endX.coerceIn(thumbRadius.toPx(), (size.width - thumbRadius.toPx()).coerceAtLeast(thumbRadius.toPx()))
                drawCircle(
                    color = Color.White,
                    radius = thumbRadius.toPx(),
                    center = Offset(thumbX, trackY),
                )
            }
        }
        Box(modifier = Modifier.fillMaxWidth()) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = formatTime(positionMs),
                    style = MooziacTimecodeStyle,
                    color = SpotifyMuted,
                    fontSize = 11.5.sp,
                )
                Text(
                    text = formatTime(durationMs),
                    style = MooziacTimecodeStyle,
                    color = SpotifyMuted,
                    fontSize = 11.5.sp,
                )
            }
            if (!qualityLabel.isNullOrBlank()) {
                Text(
                    text = qualityLabel,
                    color = SpotifyMuted.copy(alpha = 0.85f),
                    fontFamily = AppTextFontFamily,
                    fontSize = 10.5.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    modifier = Modifier
                        .align(Alignment.Center)
                        .then(
                            if (onQualityClick != null || onQualityLongClick != null) {
                                Modifier
                                    .combinedClickable(
                                        interactionSource = remember { MutableInteractionSource() },
                                        indication = null,
                                        onClick = {
                                            haptics.click()
                                            onQualityClick?.invoke()
                                        },
                                        onLongClick = {
                                            if (onQualityLongClick != null) {
                                                haptics.longPress()
                                                onQualityLongClick()
                                            }
                                        },
                                    )
                                    .padding(horizontal = 8.dp, vertical = 2.dp)
                            } else Modifier,
                        ),
                )
            }
        }
    }
}

@Composable
internal fun SpotifyTransportRow(
    isPlaying: Boolean,
    isLoading: Boolean,
    isShuffle: Boolean,
    repeatMode: MooziacRepeatMode,
    onShuffle: () -> Unit,
    onPrevious: () -> Unit,
    onPlayPause: () -> Unit,
    onNext: () -> Unit,
    onRepeat: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptics = rememberMooziacHaptics()
    val buttonStyle = LocalButtonAnimation.current
    val repeatActive = repeatMode != MooziacRepeatMode.OFF
    val shuffleInteraction = remember { MutableInteractionSource() }
    var shuffleTap by remember { mutableStateOf(0) }
    val prevInteraction = remember { MutableInteractionSource() }
    var prevTap by remember { mutableStateOf(0) }
    val prevTravel by animateFloatAsState(prevTap.toFloat(), tween(250), label = "spotifyPrevAnim")
    val playInteraction = remember { MutableInteractionSource() }
    var playTap by remember { mutableStateOf(0) }
    val playTravel by animateFloatAsState(playTap.toFloat(), tween(240), label = "spotifyPlayAnim")
    val playPressed by playInteraction.collectIsPressedAsState()
    val playScale by animateFloatAsState(
        targetValue = if (playPressed) 0.92f else 1f,
        animationSpec = spring(dampingRatio = 0.85f, stiffness = 560f),
        label = "spotifyPlayScale",
    )
    val nextInteraction = remember { MutableInteractionSource() }
    var nextTap by remember { mutableStateOf(0) }
    val nextTravel by animateFloatAsState(nextTap.toFloat(), tween(250), label = "spotifyNextAnim")
    val repeatInteraction = remember { MutableInteractionSource() }
    var repeatTap by remember { mutableStateOf(0) }

    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Shuffle
        Column(
            modifier = Modifier
                .size(44.dp)
                .softPressCircle(shuffleInteraction, shuffleTap, alpha = 0.14f, diameter = 44.dp)
                .clickable(interactionSource = shuffleInteraction, indication = null) {
                    shuffleTap++
                    haptics.click()
                    onShuffle()
                },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Icon(
                imageVector = Icons.Rounded.Shuffle,
                contentDescription = "Shuffle",
                tint = if (isShuffle) SpotifyGreen else Color.White.copy(alpha = 0.85f),
                modifier = Modifier.size(23.dp),
            )
            if (isShuffle) {
                Spacer(Modifier.height(2.dp))
                Box(Modifier.size(4.dp).background(SpotifyGreen, CircleShape))
            }
        }

        // Previous |<
        Box(
            modifier = Modifier
                .size(48.dp)
                .softPressCircle(prevInteraction, prevTap, alpha = 0.14f, diameter = 52.dp)
                .clickable(interactionSource = prevInteraction, indication = null) {
                    prevTap++
                    haptics.click()
                    onPrevious()
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = Icons.Rounded.SkipPrevious,
                contentDescription = "Previous",
                tint = Color.White,
                modifier = Modifier
                    .size(38.dp)
                    .buttonMotion(buttonStyle, false) { prevTravel % 1f },
            )
        }

        // Hero solid white circle Play/Pause
        Box(
            modifier = Modifier
                .size(64.dp)
                .graphicsLayer {
                    scaleX = playScale
                    scaleY = playScale
                }
                .clip(CircleShape)
                .background(Color.White)
                .clickable(interactionSource = playInteraction, indication = null, enabled = !isLoading) {
                    playTap++
                    haptics.click()
                    onPlayPause()
                },
            contentAlignment = Alignment.Center,
        ) {
            if (isLoading) {
                CircularProgressIndicator(
                    color = Color.Black,
                    strokeWidth = 2.8.dp,
                    modifier = Modifier.size(28.dp),
                )
            } else {
                Icon(
                    imageVector = if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                    contentDescription = if (isPlaying) "Pause" else "Play",
                    tint = Color.Black,
                    modifier = Modifier
                        .size(34.dp)
                        .buttonMotion(buttonStyle, true) { playTravel % 1f },
                )
            }
        }

        // Next >|
        Box(
            modifier = Modifier
                .size(48.dp)
                .softPressCircle(nextInteraction, nextTap, alpha = 0.14f, diameter = 52.dp)
                .clickable(interactionSource = nextInteraction, indication = null) {
                    nextTap++
                    haptics.click()
                    onNext()
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = Icons.Rounded.SkipNext,
                contentDescription = "Next",
                tint = Color.White,
                modifier = Modifier
                    .size(38.dp)
                    .buttonMotion(buttonStyle, true) { nextTravel % 1f },
            )
        }

        // Repeat
        Column(
            modifier = Modifier
                .size(44.dp)
                .softPressCircle(repeatInteraction, repeatTap, alpha = 0.14f, diameter = 44.dp)
                .clickable(interactionSource = repeatInteraction, indication = null) {
                    repeatTap++
                    haptics.click()
                    onRepeat()
                },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Icon(
                imageVector = if (repeatMode == MooziacRepeatMode.ONE) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat,
                contentDescription = "Repeat",
                tint = if (repeatActive) SpotifyGreen else Color.White.copy(alpha = 0.85f),
                modifier = Modifier.size(23.dp),
            )
            if (repeatActive) {
                Spacer(Modifier.height(2.dp))
                Box(Modifier.size(4.dp).background(SpotifyGreen, CircleShape))
            }
        }
    }
}

@Composable
internal fun SpotifyBottomRow(
    player: MooziacPlayerCoordinator,
    onLyrics: () -> Unit,
    onShare: () -> Unit,
    onQueue: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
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
    val outputTint = if (isCasting || isExternal) SpotifyGreen else Color.White.copy(alpha = 0.85f)

    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Left: Device / Connect selector
        val outputInteraction = remember { MutableInteractionSource() }
        var outputTap by remember { mutableStateOf(0) }
        Row(
            modifier = Modifier
                .softPressCircle(outputInteraction, outputTap, alpha = 0.14f, diameter = 42.dp)
                .clickable(interactionSource = outputInteraction, indication = null) {
                    outputTap++
                    haptics.click()
                    showOutputSheet = true
                }
                .padding(horizontal = 6.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            when {
                isCasting -> Icon(
                    imageVector = Icons.Rounded.Laptop,
                    contentDescription = remoteState.deviceName.ifBlank { "Device" },
                    tint = outputTint,
                    modifier = Modifier.size(20.dp),
                )
                !isExternal -> Icon(
                    imageVector = Icons.Rounded.Devices,
                    contentDescription = "Audio output",
                    tint = outputTint,
                    modifier = Modifier.size(20.dp),
                )
                isLikelyEarbuds(activeName, activeType) -> Icon(
                    painter = painterResource(R.drawable.ic_output_buds),
                    contentDescription = activeLabel,
                    tint = outputTint,
                    modifier = Modifier.size(24.dp),
                )
                isLikelySpeaker(activeName, activeType) -> Icon(
                    painter = painterResource(R.drawable.ic_output_speaker),
                    contentDescription = activeLabel,
                    tint = outputTint,
                    modifier = Modifier.size(20.dp),
                )
                activeType == AudioDeviceInfo.TYPE_USB_HEADSET || activeType == AudioDeviceInfo.TYPE_USB_DEVICE -> Icon(
                    imageVector = Icons.Rounded.Usb,
                    contentDescription = activeLabel,
                    tint = outputTint,
                    modifier = Modifier.size(20.dp),
                )
                else -> Icon(
                    imageVector = Icons.Rounded.Headphones,
                    contentDescription = activeLabel,
                    tint = outputTint,
                    modifier = Modifier.size(20.dp),
                )
            }
            if (isCasting || isExternal) {
                Text(
                    text = if (isCasting) remoteState.deviceName.ifBlank { "Desktop" } else activeLabel,
                    color = SpotifyGreen,
                    fontFamily = AppTextFontFamily,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        // Right: Lyrics | Share | Queue
        val lyricsInteraction = remember { MutableInteractionSource() }
        var lyricsTap by remember { mutableStateOf(0) }
        val shareInteraction = remember { MutableInteractionSource() }
        var shareTap by remember { mutableStateOf(0) }
        val queueInteraction = remember { MutableInteractionSource() }
        var queueTap by remember { mutableStateOf(0) }
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .softPressCircle(lyricsInteraction, lyricsTap, alpha = 0.14f, diameter = 40.dp)
                    .clickable(interactionSource = lyricsInteraction, indication = null) {
                        lyricsTap++
                        haptics.click()
                        onLyrics()
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Rounded.Lyrics,
                    contentDescription = "Lyrics",
                    tint = Color.White.copy(alpha = 0.85f),
                    modifier = Modifier.size(20.dp),
                )
            }
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .softPressCircle(shareInteraction, shareTap, alpha = 0.14f, diameter = 40.dp)
                    .clickable(interactionSource = shareInteraction, indication = null) {
                        shareTap++
                        haptics.click()
                        onShare()
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Rounded.Share,
                    contentDescription = "Share",
                    tint = Color.White.copy(alpha = 0.85f),
                    modifier = Modifier.size(19.dp),
                )
            }
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .softPressCircle(queueInteraction, queueTap, alpha = 0.14f, diameter = 40.dp)
                    .clickable(interactionSource = queueInteraction, indication = null) {
                        queueTap++
                        haptics.click()
                        onQueue()
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.AutoMirrored.Rounded.QueueMusic,
                    contentDescription = "Queue",
                    tint = Color.White.copy(alpha = 0.85f),
                    modifier = Modifier.size(22.dp),
                )
            }
        }
    }

    if (showOutputSheet) {
        AudioOutputSheet(
            player = player,
            onDismiss = { showOutputSheet = false },
        )
    }
}
