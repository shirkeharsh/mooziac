package app.mooziac.ui.player

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.data.LyricsStyle
import app.mooziac.core.lyrics.LyricsResult
import app.mooziac.ui.theme.LocalLyricsStyle
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens

internal data class LyricTypography(
    val family: FontFamily,
    val activeSize: TextUnit,
    val otherSize: TextUnit,
    val spacing: Dp,
    val weight: FontWeight,
    val align: TextAlign = TextAlign.Start,
    val dim: Float = 0.42f,
)

@Composable
internal fun LyricsStyle.lyricTypography(): LyricTypography = when (this) {
    LyricsStyle.KARAOKE -> LyricTypography(AppDisplayFontFamily, 26.sp, 22.sp, 22.dp, FontWeight.Bold)
    LyricsStyle.CENTERED -> LyricTypography(AppDisplayFontFamily, 24.sp, 22.sp, 16.dp,
        FontWeight.SemiBold, TextAlign.Center, 0.56f)
    LyricsStyle.SPOTLIGHT -> LyricTypography(AppDisplayFontFamily, 32.sp, 18.sp, 26.dp,
        FontWeight.ExtraBold, TextAlign.Center, 0.32f)
    LyricsStyle.COMPACT -> LyricTypography(AppDisplayFontFamily, 19.sp, 18.sp, 10.dp, FontWeight.Medium, dim = 0.68f)
    LyricsStyle.SERIF -> LyricTypography(FontFamily.Serif, 27.sp, 23.sp, 18.dp, FontWeight.Medium, dim = 0.58f)
}

@Composable
fun KaraokeLyricsStage(
    lyrics: LyricsResult?,
    isLoading: Boolean,
    positionMs: Long,
    onSeekTo: (Long) -> Unit,
    modifier: Modifier = Modifier,
    followPlayback: Boolean = true,
) {
    val tokens = LocalMooziacTokens.current
    val style = LocalLyricsStyle.current
    val typography = style.lyricTypography()
    val lowPower = LocalLowPower.current
    val lines = lyrics?.lines.orEmpty()
    val listState = rememberLazyListState()
    // Keep line height, highlighting and scroll position stable while the page moves.
    val lyricTime = if (followPlayback) positionMs else remember(lines) { positionMs }
    val activeIndex = remember(lines, lyricTime) {
        lines.indexOfLast { lyricTime >= it.startMs }.coerceAtLeast(0)
    }

    LaunchedEffect(activeIndex, lines.size, style, lowPower, followPlayback) {
        if (followPlayback && lines.isNotEmpty()) {
            val start = (activeIndex - 1).coerceAtLeast(0)
            if (lowPower) listState.scrollToItem(start) else listState.animateScrollToItem(start)
        }
    }

    Box(modifier = modifier.fillMaxSize()) {
        when {
            isLoading -> {
                CircularProgressIndicator(
                    color = tokens.accent,
                    modifier = Modifier.align(Alignment.Center),
                )
            }
            lines.isEmpty() -> {
                Text(
                    text = "No lyrics found for this track",
                    color = Color.White.copy(alpha = 0.76f),
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.align(Alignment.Center),
                )
            }
            else -> {
                val context = LocalContext.current
                val romanizeOn = remember {
                    context.getSharedPreferences("mooziac_lyrics_prefs", android.content.Context.MODE_PRIVATE)
                        .getBoolean("romanize_lyrics", false)
                }
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(top = 36.dp, bottom = 36.dp, start = 8.dp, end = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(typography.spacing),
                ) {
                    itemsIndexed(lines) { idx, line ->
                        val isActive = idx == activeIndex
                        val alpha by animateFloatAsState(
                            targetValue = if (isActive) 1f else typography.dim,
                            animationSpec = tween(if (lowPower) 0 else 280),
                            label = "lyricAlpha",
                        )

                        val size = if (isActive) typography.activeSize else typography.otherSize
                        val annotated = remember(line, if (isActive) lyricTime else null, typography, romanizeOn) {
                            buildAnnotatedString {
                                if (isActive && line.words.isNotEmpty()) {
                                    line.words.forEachIndexed { wIdx, w ->
                                        val sung = lyricTime >= w.startMs
                                        withStyle(
                                            SpanStyle(
                                                color = if (sung) Color.White else Color.White.copy(alpha = 0.50f),
                                                fontWeight = if (sung) FontWeight.ExtraBold else typography.weight,
                                            ),
                                        ) {
                                            append(if (romanizeOn) app.mooziac.lyrics.LyricsRomanizer.romanize(w.text) else w.text)
                                        }
                                        if (wIdx < line.words.lastIndex) append(" ")
                                    }
                                } else {
                                    val displayRaw = line.text.ifBlank { "•••" }
                                    append(if (romanizeOn && line.text.isNotBlank()) app.mooziac.lyrics.LyricsRomanizer.romanize(displayRaw) else displayRaw)
                                }
                            }
                        }

                        Text(
                            text = annotated,
                            fontFamily = typography.family,
                            fontSize = size,
                            lineHeight = size * 1.32f,
                            fontWeight = typography.weight,
                            letterSpacing = (-0.3).sp,
                            textAlign = if (line.isBackground && typography.align == TextAlign.Start)
                                TextAlign.End else typography.align,
                            color = Color.White,
                            modifier = Modifier
                                .fillMaxWidth()
                                .alpha(alpha)
                                .clickable { onSeekTo(line.startMs) },
                        )
                    }
                }
            }
        }
    }
}
