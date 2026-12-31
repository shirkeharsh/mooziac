package app.mooziac.ui.player

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.util.lerp
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLowPower
import coil3.SingletonImageLoader
import coil3.compose.AsyncImagePainter
import coil3.compose.rememberAsyncImagePainter
import coil3.memory.MemoryCache
import coil3.request.CachePolicy
import coil3.request.ImageRequest
import coil3.request.crossfade
import coil3.size.Precision
import coil3.toBitmap
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlin.math.abs

private const val PRESS_IN_MS = 45
private const val PRESS_HOLD_MS = 95
private const val PRESS_OUT_MS = 120
private const val PRESS_FEATHER_START = 0.88f

/**
 * Draw-only feathered translucent white press disc behind player icons.
 * Never changes layout, hit targets, or shadows and eliminates harsh clip ripples.
 */
@Composable
internal fun Modifier.softPressCircle(
    interactionSource: MutableInteractionSource,
    trigger: Int = 0,
    tint: Color = Color.White,
    alpha: Float = 0.16f,
    diameter: Dp = 56.dp,
    enabled: Boolean = true,
): Modifier {
    val lowPower = LocalLowPower.current
    val pressed by interactionSource.collectIsPressedAsState()
    val opacity = remember { Animatable(0f) }
    val hold = remember { Animatable(0f) }
    var consumedTrigger by remember { mutableIntStateOf(trigger) }

    LaunchedEffect(pressed, trigger, enabled) {
        val clicked = trigger != consumedTrigger
        consumedTrigger = trigger
        if (!enabled) {
            opacity.snapTo(0f)
        } else if (pressed || clicked) {
            opacity.animateTo(1f, tween(PRESS_IN_MS, easing = LinearOutSlowInEasing))
            if (!pressed) {
                hold.snapTo(0f)
                hold.animateTo(1f, tween(PRESS_HOLD_MS))
                opacity.animateTo(0f, tween(PRESS_OUT_MS, easing = FastOutSlowInEasing))
            }
        } else {
            opacity.animateTo(0f, tween(PRESS_OUT_MS, easing = FastOutSlowInEasing))
        }
    }

    return drawWithCache {
        val radius = (diameter.toPx() / 2f).coerceAtMost(size.maxDimension * 1.1f)
        val fill = tint.copy(alpha = tint.alpha * alpha)
        val brush = Brush.radialGradient(
            0f to fill,
            PRESS_FEATHER_START to fill,
            1f to tint.copy(alpha = 0f),
            center = Offset(size.width / 2f, size.height / 2f),
            radius = radius.coerceAtLeast(1f),
        )
        onDrawBehind {
            val a = opacity.value
            if (enabled && a > 0.001f) {
                drawCircle(brush = brush, radius = radius, alpha = a)
            }
        }
    }
}

/**
 * Prefetches tiny shared previews for upcoming queue tracks plus full crisp covers for
 * immediate neighbors so rapid swipes always show artwork right away on slow networks.
 */
@Composable
internal fun PrefetchAdjacentArtwork(
    prevTrack: MooziacTrack?,
    nextTrack: MooziacTrack?,
    sizePx: Int,
    upcomingTracks: List<MooziacTrack> = emptyList(),
) {
    val context = LocalContext.current
    val previewQueue = remember(prevTrack?.id, nextTrack?.id, upcomingTracks) {
        buildList {
            if (nextTrack != null) add(nextTrack)
            if (prevTrack != null) add(prevTrack)
            upcomingTracks.forEach { if (none { existing -> existing.id == it.id }) add(it) }
        }.take(6)
    }
    LaunchedEffect(prevTrack?.id, prevTrack?.artworkUrl, nextTrack?.id, nextTrack?.artworkUrl, previewQueue, sizePx) {
        val loader = SingletonImageLoader.get(context)
        // Warm tiny shared previews first into BOTH memory & disk cache so sliding after listening hits frame 0.
        previewQueue.forEach { item ->
            if (item.artworkUrl.isNotBlank() || !item.isLocal) {
                val previewUrl = ArtworkUrl.preview(item.artworkUrl, item.id)
                if (previewUrl.isNotBlank()) {
                    launch {
                        val req = ImageRequest.Builder(context)
                            .data(previewUrl)
                            .memoryCacheKey(previewUrl)
                            .size(ArtworkUrl.PREVIEW_PX, ArtworkUrl.PREVIEW_PX)
                            .precision(Precision.INEXACT)
                            .memoryCachePolicy(CachePolicy.ENABLED)
                            .diskCachePolicy(CachePolicy.ENABLED)
                            .build()
                        runCatching { loader.execute(req) }
                    }
                }
            }
        }
        // Then warm full crisp covers for immediate swipe targets directly into RAM cache.
        listOfNotNull(nextTrack, prevTrack).forEach { item ->
            if (item.artworkUrl.isNotBlank() || !item.isLocal) {
                val fullUrl = ArtworkUrl.highRes(item.artworkUrl, item.id, sizePx)
                if (fullUrl.isNotBlank()) {
                    launch {
                        val req = ImageRequest.Builder(context)
                            .data(fullUrl)
                            .memoryCacheKey(fullUrl)
                            .size(sizePx, sizePx)
                            .precision(Precision.INEXACT)
                            .memoryCachePolicy(CachePolicy.ENABLED)
                            .diskCachePolicy(CachePolicy.ENABLED)
                            .build()
                        runCatching { loader.execute(req) }
                    }
                }
            }
        }
    }
}

/**
 * Direction-aware silk-smooth track title glide (Apple Music style):
 * - Next slides right -> left, Previous slides left -> right.
 * - Commits on the exact same frame as the in-place artwork crossfade.
 * - Always active regardless of Low Power Mode (pure GPU transform/alpha).
 */
@Composable
internal fun SlidingTrackTitle(
    trackId: String,
    title: String,
    artist: String,
    titleColor: Color,
    artistColor: Color,
    titleSize: TextUnit,
    artistSize: TextUnit,
    artistWeight: FontWeight = FontWeight.Medium,
    letterSpacing: TextUnit = TextUnit.Unspecified,
    direction: Int = 1,
    modifier: Modifier = Modifier,
) {
    val dir = if (direction < 0) -1 else 1
    AnimatedContent(
        targetState = Triple(trackId, title, artist),
        contentKey = { it.first },
        transitionSpec = {
            val slideSpec = spring<IntOffset>(
                dampingRatio = 0.94f,
                stiffness = 280f,
            )
            (slideInHorizontally(slideSpec) { w -> (w * 0.42f * dir).toInt() } +
                fadeIn(tween(220, easing = LinearOutSlowInEasing))) togetherWith
                (slideOutHorizontally(slideSpec) { w -> (-w * 0.34f * dir).toInt() } +
                    fadeOut(tween(150, easing = FastOutSlowInEasing)))
        },
        modifier = modifier.clipToBounds(),
        label = "slidingTrackTitle",
    ) { (_, shownTitle, shownArtist) ->
        Column {
            Text(
                text = shownTitle,
                color = titleColor,
                fontFamily = AppDisplayFontFamily,
                fontSize = titleSize,
                fontWeight = FontWeight.Bold,
                letterSpacing = letterSpacing,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(2.dp))
            Text(
                text = shownArtist.ifBlank { "Mooziac" },
                color = artistColor,
                fontSize = artistSize,
                fontWeight = artistWeight,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

private data class ArtworkSnapshot(
    val key: String,
    val rawUrl: String,
    val resolvedUrl: String,
    val title: String,
    val isFull: Boolean,
)

/**
 * Opaque two-layer progressive artwork crossfade:
 * - Base layer stays fully opaque (alpha = 1f) so the Home screen NEVER bleeds through.
 * - For fresh/uncached tracks, a tiny shared preview URL (`ArtworkUrl.preview`) loads in parallel
 *   with the full high-res cover (`ArtworkUrl.highRes`). Whichever arrives first crossfades in
 *   immediately (so you never stay stuck on the previous song), and the full crisp cover smoothly
 *   crossfades over the preview once decoded.
 * - If the full cover is already cached, it renders straight away with no preview step.
 */
@Composable
internal fun ArtworkCrossfadeStage(
    trackKey: String,
    artworkUrl: String,
    title: String,
    sizePx: Int,
    content: @Composable (painter: Painter, hasArtwork: Boolean, shownTitle: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val memoryCache = remember(context) { SingletonImageLoader.get(context).memoryCache }
    val incomingHasArt = artworkUrl.isNotBlank() || !trackKey.startsWith("local:")
    val targetFullUrl = remember(trackKey, artworkUrl, sizePx) {
        ArtworkUrl.highRes(artworkUrl, trackKey, sizePx)
    }
    val targetPreviewUrl = remember(trackKey, artworkUrl) {
        ArtworkUrl.preview(artworkUrl, trackKey)
    }
    val hasDistinctPreview = incomingHasArt && targetPreviewUrl.isNotBlank() && targetPreviewUrl != targetFullUrl

    // Synchronous frame-0 RAM cache lookup so swiping to a prefetched song NEVER shows the old cover for even 1ms.
    val syncFullPainter: Painter? = remember(memoryCache, targetFullUrl, incomingHasArt) {
        if (!incomingHasArt || targetFullUrl.isBlank()) null
        else memoryCache?.get(MemoryCache.Key(targetFullUrl))?.image?.let { img ->
            runCatching { BitmapPainter(img.toBitmap().asImageBitmap()) }.getOrNull()
        }
    }
    val syncPreviewPainter: Painter? = remember(memoryCache, targetPreviewUrl, hasDistinctPreview, syncFullPainter) {
        if (syncFullPainter != null || !hasDistinctPreview) null
        else memoryCache?.get(MemoryCache.Key(targetPreviewUrl))?.image?.let { img ->
            runCatching { BitmapPainter(img.toBitmap().asImageBitmap()) }.getOrNull()
        }
    }

    var base by remember {
        mutableStateOf(
            ArtworkSnapshot(
                key = trackKey,
                rawUrl = artworkUrl,
                resolvedUrl = if (syncFullPainter != null || syncPreviewPainter == null) targetFullUrl else targetPreviewUrl,
                title = title,
                isFull = syncFullPainter != null || syncPreviewPainter == null,
            ),
        )
    }
    val overlayAlpha = remember { Animatable(0f) }
    val staleDim = remember { Animatable(1f) }
    var committedPainter by remember { mutableStateOf<Painter?>(syncFullPainter ?: syncPreviewPainter) }

    val baseSize = if (base.isFull) sizePx else ArtworkUrl.PREVIEW_PX
    val baseReq = remember(context, base.resolvedUrl, baseSize) {
        ImageRequest.Builder(context)
            .data(base.resolvedUrl)
            .memoryCacheKey(base.resolvedUrl)
            .size(baseSize, baseSize)
            .precision(Precision.INEXACT)
            .memoryCachePolicy(CachePolicy.ENABLED)
            .diskCachePolicy(CachePolicy.ENABLED)
            .crossfade(false)
            .build()
    }
    val basePainter = key(base.resolvedUrl, baseSize) { rememberAsyncImagePainter(baseReq) }
    val baseHasArt = base.rawUrl.isNotBlank() || !base.key.startsWith("local:")

    val isNewTrack = base.key != trackKey || base.rawUrl != artworkUrl
    val needsFullUpgrade = !isNewTrack && !base.isFull && incomingHasArt
    val shouldLoadOverlay = isNewTrack || needsFullUpgrade

    // Instant frame-0 display when the new song is already hot in RAM — zero stale artwork frame!
    val immediateHitPainter = when {
        isNewTrack && syncFullPainter != null -> syncFullPainter
        isNewTrack && syncPreviewPainter != null -> syncPreviewPainter
        needsFullUpgrade && syncFullPainter != null -> syncFullPainter
        else -> null
    }
    val hitIsFull = syncFullPainter != null
    val hitUrl = if (hitIsFull) targetFullUrl else targetPreviewUrl
    val effectiveBaseKey = if (immediateHitPainter != null) trackKey else base.key
    val effectiveBaseRawUrl = if (immediateHitPainter != null) artworkUrl else base.rawUrl
    val effectiveBaseIsFull = if (immediateHitPainter != null) hitIsFull else base.isFull
    val shownBasePainter = immediateHitPainter ?: committedPainter ?: basePainter
    val shownBaseTitle = if (immediateHitPainter != null) title else base.title

    LaunchedEffect(immediateHitPainter, trackKey, artworkUrl, hitUrl, hitIsFull, title) {
        if (immediateHitPainter != null) {
            committedPainter = immediateHitPainter
            base = ArtworkSnapshot(trackKey, artworkUrl, hitUrl, title, isFull = hitIsFull)
            overlayAlpha.snapTo(0f)
            staleDim.snapTo(1f)
        }
    }

    val incomingFullReq = remember(context, targetFullUrl, sizePx) {
        ImageRequest.Builder(context)
            .data(targetFullUrl)
            .memoryCacheKey(targetFullUrl)
            .size(sizePx, sizePx)
            .precision(Precision.INEXACT)
            .memoryCachePolicy(CachePolicy.ENABLED)
            .diskCachePolicy(CachePolicy.ENABLED)
            .crossfade(false)
            .build()
    }
    val incomingFullPainter = key(targetFullUrl, sizePx) { rememberAsyncImagePainter(incomingFullReq) }
    val incomingFullState by incomingFullPainter.state.collectAsState()

    val loadPreview = (effectiveBaseKey != trackKey || effectiveBaseRawUrl != artworkUrl) && hasDistinctPreview
    val incomingPreviewPainter: AsyncImagePainter?
    val incomingPreviewState: AsyncImagePainter.State?
    if (loadPreview) {
        val previewReq = remember(context, targetPreviewUrl) {
            ImageRequest.Builder(context)
                .data(targetPreviewUrl)
                .memoryCacheKey(targetPreviewUrl)
                .size(ArtworkUrl.PREVIEW_PX, ArtworkUrl.PREVIEW_PX)
                .precision(Precision.INEXACT)
                .memoryCachePolicy(CachePolicy.ENABLED)
                .diskCachePolicy(CachePolicy.ENABLED)
                .crossfade(false)
                .build()
        }
        val painter = key(targetPreviewUrl) { rememberAsyncImagePainter(previewReq) }
        val state by painter.state.collectAsState()
        incomingPreviewPainter = painter
        incomingPreviewState = state
    } else {
        incomingPreviewPainter = null
        incomingPreviewState = null
    }

    val fullSucceeded = incomingFullState is AsyncImagePainter.State.Success
    val fullFailed = incomingFullState is AsyncImagePainter.State.Error
    val previewSucceeded = incomingPreviewState is AsyncImagePainter.State.Success
    val previewFailed = incomingPreviewState is AsyncImagePainter.State.Error

    val isStillNewTrack = effectiveBaseKey != trackKey || effectiveBaseRawUrl != artworkUrl
    val stillNeedsUpgrade = !isStillNewTrack && !effectiveBaseIsFull && incomingHasArt
    val targetFrame: ArtworkSnapshot?
    val targetPainter: Painter
    when {
        !(isStillNewTrack || stillNeedsUpgrade) -> {
            targetFrame = null
            targetPainter = shownBasePainter
        }
        !incomingHasArt || fullSucceeded || (fullFailed && (!loadPreview || previewFailed)) -> {
            targetFrame = ArtworkSnapshot(trackKey, artworkUrl, targetFullUrl, title, isFull = true)
            targetPainter = incomingFullPainter
        }
        loadPreview && previewSucceeded && incomingPreviewPainter != null -> {
            targetFrame = ArtworkSnapshot(trackKey, artworkUrl, targetPreviewUrl, title, isFull = false)
            targetPainter = incomingPreviewPainter
        }
        else -> {
            targetFrame = null
            targetPainter = shownBasePainter
        }
    }

    // Gently dim the stale previous cover only if a fresh uncached song isn't ready after 85ms,
    // so the old song's artwork never pretends to belong to the new title.
    LaunchedEffect(trackKey, artworkUrl, isStillNewTrack, targetFrame != null) {
        if (!isStillNewTrack || targetFrame != null) {
            staleDim.snapTo(1f)
            return@LaunchedEffect
        }
        delay(85L)
        staleDim.animateTo(0.28f, tween(180, easing = FastOutSlowInEasing))
    }

    LaunchedEffect(targetFrame?.key, targetFrame?.resolvedUrl, targetFrame?.isFull) {
        val next = targetFrame ?: return@LaunchedEffect
        if (next.key == base.key && next.resolvedUrl == base.resolvedUrl && next.isFull == base.isFull) return@LaunchedEffect
        val animMs = if (next.isFull && base.key == next.key) 140 else 100
        overlayAlpha.snapTo(0f)
        overlayAlpha.animateTo(1f, tween(animMs, easing = FastOutSlowInEasing))
        // Promote the actual decoded inner Painter (not lifecycle-bound AsyncImagePainter) to avoid
        // any 1-frame rebuild or onForgotten() blank flash on commit.
        val resolvedInner = if (targetPainter is AsyncImagePainter) {
            (targetPainter.state.value as? AsyncImagePainter.State.Success)?.painter ?: targetPainter
        } else {
            targetPainter
        }
        committedPainter = resolvedInner
        base = next
        overlayAlpha.snapTo(0f)
        staleDim.snapTo(1f)
    }

    Box(modifier = modifier, contentAlignment = Alignment.Center) {
        // Solid opaque base (dims gently only while waiting on a cold uncached track)
        Box(
            Modifier
                .fillMaxSize()
                .graphicsLayer { alpha = staleDim.value },
            contentAlignment = Alignment.Center,
        ) {
            content(shownBasePainter, if (immediateHitPainter != null) incomingHasArt else baseHasArt, shownBaseTitle)
        }
        // Ready preview or crisp full cover fades cleanly on top
        if (targetFrame != null) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer { alpha = overlayAlpha.value },
                contentAlignment = Alignment.Center,
            ) {
                content(targetPainter, incomingHasArt, targetFrame.title)
            }
        }
    }
}

/**
 * True 3-card side-by-side artwork carousel (BitChord / Apple Music feel):
 * - Keeps `prev`, `current`, and `next` covers composed in GPU memory (`beyondViewportPageCount = 1`).
 * - Each page owns its own progressive loader (`preview` instant -> crisp `1080px` WebP) so swiping
 *   NEVER flashes or teleports the previous song's artwork for even 1 frame.
 * - Pure GPU scale + alpha + translation in `graphicsLayer {}` runs at locked 60/120fps even in Low Power Mode.
 */
@Composable
internal fun ArtworkCarouselStage(
    queue: List<MooziacTrack>,
    currentIndex: Int,
    fallbackTrack: MooziacTrack,
    sizePx: Int,
    onSelectTrack: (index: Int, track: MooziacTrack) -> Unit,
    onSwipeProgress: ((pageOffset: Float) -> Unit)? = null,
    content: @Composable (painter: Painter, hasArtwork: Boolean, shownTitle: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val items = remember(queue, fallbackTrack) { queue.ifEmpty { listOf(fallbackTrack) } }
    val safeIndex = currentIndex.coerceIn(0, items.lastIndex)
    val latestSafeIndex by rememberUpdatedState(safeIndex)
    val pagerState = rememberPagerState(initialPage = safeIndex) { items.size }
    var isProgrammatic by remember { mutableStateOf(false) }

    // Sync external track changes (Next/Prev button, auto-advance, queue tap) into the carousel.
    LaunchedEffect(safeIndex, items.size) {
        if (pagerState.currentPage == safeIndex) return@LaunchedEffect
        isProgrammatic = true
        try {
            if (abs(pagerState.currentPage - safeIndex) == 1) {
                pagerState.animateScrollToPage(
                    page = safeIndex,
                    animationSpec = spring(
                        dampingRatio = Spring.DampingRatioNoBouncy,
                        stiffness = 380f,
                    ),
                )
            } else {
                pagerState.scrollToPage(safeIndex)
            }
        } finally {
            isProgrammatic = false
        }
    }

    // Commit track switch only once the user's swipe settles onto a neighboring cover.
    LaunchedEffect(pagerState, items) {
        snapshotFlow { pagerState.settledPage }
            .distinctUntilChanged()
            .collect { settled ->
                if (!isProgrammatic && settled != latestSafeIndex && settled in items.indices) {
                    onSelectTrack(settled, items[settled])
                }
            }
    }

    if (onSwipeProgress != null) {
        LaunchedEffect(pagerState, safeIndex) {
            snapshotFlow { (pagerState.currentPage - safeIndex) + pagerState.currentPageOffsetFraction }
                .collect { onSwipeProgress(it) }
        }
    }

    HorizontalPager(
        state = pagerState,
        beyondViewportPageCount = 1,
        key = { idx -> "${items[idx].id}#$idx" },
        pageSpacing = 14.dp,
        modifier = modifier.fillMaxWidth(),
    ) { page ->
        val item = items[page]
        val hasArt = item.artworkUrl.isNotBlank() || !item.isLocal
        val fullUrl = remember(item.id, item.artworkUrl, sizePx) {
            ArtworkUrl.highRes(item.artworkUrl, item.id, sizePx)
        }
        val previewUrl = remember(item.id, item.artworkUrl) {
            ArtworkUrl.preview(item.artworkUrl, item.id)
        }
        val fullReq = remember(context, fullUrl, sizePx) {
            ImageRequest.Builder(context)
                .data(fullUrl)
                .size(sizePx, sizePx)
                .precision(Precision.INEXACT)
                .crossfade(false)
                .build()
        }
        val fullPainter = key(fullUrl, sizePx) { rememberAsyncImagePainter(fullReq) }
        val fullState by fullPainter.state.collectAsState()

        val hasDistinctPreview = hasArt && previewUrl.isNotBlank() && previewUrl != fullUrl
        val shownPainter: Painter
        if (fullState is AsyncImagePainter.State.Success || !hasDistinctPreview) {
            shownPainter = fullPainter
        } else {
            val previewReq = remember(context, previewUrl) {
                ImageRequest.Builder(context)
                    .data(previewUrl)
                    .size(ArtworkUrl.PREVIEW_PX, ArtworkUrl.PREVIEW_PX)
                    .precision(Precision.INEXACT)
                    .crossfade(false)
                    .build()
            }
            shownPainter = key(previewUrl) { rememberAsyncImagePainter(previewReq) }
        }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer {
                    val pageOffset = ((pagerState.currentPage - page) + pagerState.currentPageOffsetFraction).coerceIn(-1f, 1f)
                    val fraction = abs(pageOffset)
                    val scale = lerp(1f, 0.90f, fraction)
                    scaleX = scale
                    scaleY = scale
                    alpha = lerp(1f, 0.65f, fraction)
                },
            contentAlignment = Alignment.Center,
        ) {
            content(shownPainter, hasArt, item.title)
        }
    }
}
