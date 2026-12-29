package app.mooziac.flashback

import android.graphics.RuntimeShader
import android.opengl.GLSurfaceView
import android.os.Build
import androidx.compose.ui.viewinterop.AndroidView
import app.mooziac.flashback.gl.FlashbackGlRenderer
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.LocalDate
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.random.Random

private val Gold = Color(0xFFE8C488)
private val Brass = Color(0xFFE8C27A)
private val Tungsten = Color(0xFFFFD89B)

private fun pseudo(seed: Int): Double {
    val x = sin(seed * 12.9898 + 78.233) * 43758.5453
    return x - floor(x)
}

// 1:1 AGSL port of MetalRenderer.swift MODE 1 (Slide 11 Oxblood Velvet Liquid-Glass Aurora)
private const val OXBLOOD_AURORA_AGSL = """
uniform float2 uRes;
uniform float uTime;

float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

half4 main(float2 fragCoord) {
    float2 uv = fragCoord / max(uRes, float2(1.0));
    float aspect = uRes.x / max(1.0, uRes.y);
    float2 q = (uv - 0.5) * float2(aspect, 1.0);
    float t = uTime;

    float w1 = sin(q.x * 2.8 + t * 0.42) * cos(q.y * 2.2 - t * 0.30);
    float w2 = cos(q.x * 2.0 - t * 0.35 + w1 * 1.15) * sin(q.y * 3.1 + t * 0.34);
    float w3 = sin(length(q * 1.7) * 2.6 - t * 0.48 + w2 * 0.85);

    float3 voidWine = float3(0.035, 0.006, 0.010);
    float3 oxblood  = float3(0.28, 0.032, 0.052) * smoothstep(-0.45, 0.90, w1 + 0.35);
    float3 crimson  = float3(0.46, 0.068, 0.088) * pow(clamp(w2 * 0.55 + 0.42, 0.0, 1.0), 1.8) * 0.78;
    float3 garnet   = float3(0.18, 0.020, 0.045) * pow(clamp(-w1 * 0.45 + w3 * 0.45 + 0.36, 0.0, 1.0), 1.7);
    float3 antiqueGold = float3(0.68, 0.44, 0.22) * pow(clamp(w3 * 0.55 + 0.25, 0.0, 1.0), 3.0) * 0.44;

    float ribbon1 = exp(-pow(uv.y - (0.30 + sin(uv.x * 3.8 + t * 0.52) * 0.11 + w1 * 0.05), 2.0) * 22.0);
    float ribbon2 = exp(-pow(uv.y - (0.72 + cos(uv.x * 3.2 - t * 0.44) * 0.10 + w2 * 0.05), 2.0) * 26.0);
    float3 c = voidWine + oxblood + crimson + garnet + antiqueGold;
    c += float3(0.86, 0.24, 0.26) * ribbon1 * 0.24;
    c += float3(0.92, 0.66, 0.36) * ribbon2 * 0.16;

    float2 eg = uv * float2(18.0, 32.0) + float2(0.0, t * 0.35);
    float2 eid = floor(eg);
    float2 ef = fract(eg) - 0.5;
    float eh = hash21(eid);
    if (eh > 0.92) {
        float tw = 0.40 + 0.60 * sin(t * (1.8 + eh * 2.4) + eh * 32.0);
        float ember = smoothstep(0.15, 0.01, length(ef));
        c += mix(float3(1.0, 0.58, 0.38), float3(0.96, 0.80, 0.52), fract(eh * 7.3)) * ember * tw * 0.38;
    }

    float vDist = length((uv - 0.5) * float2(1.22, 1.04));
    float edgeDark = smoothstep(0.28, 1.02, vDist) * 0.62;
    c *= (1.0 - edgeDark);
    return half4(half3(c), 1.0);
}
"""

@Composable
fun OxbloodAuroraBackdrop(timeSec: Float) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        val shader = remember { RuntimeShader(OXBLOOD_AURORA_AGSL) }
        Canvas(modifier = Modifier.fillMaxSize()) {
            shader.setFloatUniform("uRes", size.width, size.height)
            shader.setFloatUniform("uTime", timeSec)
            drawRect(brush = ShaderBrush(shader))
        }
    } else {
        Box(
            modifier = Modifier.fillMaxSize().background(
                Brush.radialGradient(listOf(Color(0xFF5E0F17), Color(0xFF220508), Color(0xFF0A0203)))
            )
        )
    }
}

/** Golden-hour drifting radial sky + subtle bokeh dust + diagonal glass light-sweep on chapter cuts. */
@Composable
fun AmbientGoldenSkyLayer(timeSec: Float, cutKick: Float, accent: Color) {
    Canvas(modifier = Modifier.fillMaxSize()) {
        val orbX = size.width * (0.5f + sin(timeSec * 0.24f) * 0.16f)
        val orbY = size.height * (0.28f + cos(timeSec * 0.20f) * 0.08f)
        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(accent.copy(alpha = 0.24f), Gold.copy(alpha = 0.10f), Color.Transparent),
                center = Offset(orbX, orbY),
                radius = size.maxDimension * 0.58f,
            ),
            radius = size.maxDimension * 0.58f,
            center = Offset(orbX, orbY),
        )
        bokehSeeds.forEach { mote ->
            val yFrac = ((mote.y - timeSec * mote.speed) % 1f + 1f) % 1f
            val x = (mote.x + sin(timeSec * 0.4f + mote.phase) * 0.025f) * size.width
            val y = yFrac * size.height
            drawCircle(
                color = Gold.copy(alpha = mote.alpha * (0.45f + 0.55f * sin(timeSec * 1.4f + mote.phase))),
                radius = mote.radius,
                center = Offset(x, y),
            )
        }
        if (cutKick > 0.01f) {
            val sweepX = lerp(-size.width * 0.5f, size.width * 1.4f, 1f - cutKick)
            val sweep = Path().apply {
                moveTo(sweepX, 0f)
                lineTo(sweepX + size.width * 0.24f, 0f)
                lineTo(sweepX - size.width * 0.12f, size.height)
                lineTo(sweepX - size.width * 0.36f, size.height)
                close()
            }
            drawPath(
                sweep,
                Brush.linearGradient(
                    colors = listOf(Color.Transparent, Color.White.copy(alpha = cutKick * 0.20f), Color.Transparent),
                    start = Offset(sweepX - 180f, 0f),
                    end = Offset(sweepX + 180f, size.height),
                ),
            )
        }
    }
}

private data class BokehMote(val x: Float, val y: Float, val radius: Float, val speed: Float, val alpha: Float, val phase: Float)
private val bokehSeeds = run {
    val rng = Random(70)
    List(26) {
        BokehMote(rng.nextFloat(), rng.nextFloat(), 2.2f + rng.nextFloat() * 7f, 0.012f + rng.nextFloat() * 0.03f, 0.07f + rng.nextFloat() * 0.15f, rng.nextFloat() * 6.28f)
    }
}

@Composable
private fun CoverArt(bitmap: ImageBitmap?, modifier: Modifier, fallbackA: Color = Color(0xFF291427), fallbackB: Color = Color(0xFFB87A32), label: String = "") {
    if (bitmap != null) {
        Image(bitmap = bitmap, contentDescription = label, contentScale = ContentScale.Crop, modifier = modifier)
    } else {
        Box(modifier = modifier.background(Brush.linearGradient(listOf(fallbackA, fallbackB))), contentAlignment = Alignment.Center) {
            if (label.isNotBlank()) {
                Text(label.trim().take(1).uppercase(), color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Black)
            }
        }
    }
}

/** Artist photo with clean fallback chain: real portrait -> album cover -> stylized monogram. */
@Composable
private fun ArtistAvatar(artist: RealArtist, stats: RealListeningStats, idx: Int, modifier: Modifier) {
    val bmp = artist.photoBitmap ?: stats.coverForUrl(artist.artworkUrl, idx)
    CoverArt(bitmap = bmp, modifier = modifier, label = artist.name)
}

// ── Helper: Real 120Hz OpenGL ES 3.0 Surface hosting unified 3D scenes ──
@Composable
private fun FlashbackGlStage(script: FlashbackScript, stats: RealListeningStats, mode: Int, ms: Double) {
    val renderer = remember(script, stats) { FlashbackGlRenderer(script, stats) }
    renderer.mode = mode
    renderer.slideMs = ms
    AndroidView(
        modifier = Modifier.fillMaxSize(),
        factory = { ctx ->
            GLSurfaceView(ctx).apply {
                setEGLContextClientVersion(3)
                preserveEGLContextOnPause = true
                setRenderer(renderer)
                renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
            }
        },
        update = {
            renderer.mode = mode
            renderer.slideMs = ms
        },
    )
}

// ── 01 / 11: REAL 3D OPENGL ES 3.0 MARVEL COMIC-WALL FLASHBACK TITLE SCREEN ──
@Composable
fun SlideTunnel(script: FlashbackScript, stats: RealListeningStats, ms: Double) {
    val tDur = script.meta.tunnelDurationMs
    val lockMs = script.meta.heroLockTimeMs
    val inSilence = script.isSilenceGap(ms)
    val postLock = ms >= lockMs
    val bundles = stats.bundleTracks

    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        // Real unified 3D Marvel corridor of flipping full-bright artwork walls (zero spotlight/vignette!)
        FlashbackGlStage(script = script, stats = stats, mode = 0, ms = ms)

        // Minimal crisp bottom timecode during montage
        if (!postLock && !inSilence && bundles.isNotEmpty()) {
            val normT = (ms / tDur).coerceIn(0.0, 1.0).toFloat()
            val sec = (normT * 3600).toInt()
            val code = "2026:%02d:%02d:%02d".format((sec / 60) % 60, sec % 60, (normT * 24).toInt() % 24)
            Row(
                modifier = Modifier.fillMaxWidth().align(Alignment.BottomCenter).padding(horizontal = 22.dp, vertical = 26.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(code, color = Tungsten, fontSize = 9.5.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, letterSpacing = 1.6.sp)
                Text("70MM · HOLD TO PAUSE", color = Tungsten, fontSize = 9.5.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, letterSpacing = 1.6.sp)
            }
        }

        // Direct cut into Slide 2 after 180ms silent breath — NO "Now Playing" wait card!
    }
}

// ── 02 / 11: Exact Mac slideMinutes (NO graph — pure kinetic count-up + confetti + punch!) ──
@Composable
fun SlideMinutes(stats: RealListeningStats, ms: Double) {
    val t = ms.toFloat()
    val reveal = 750f
    val countFor = 1750f
    val landed = reveal + countFor
    val cp = easeOutCubic(((t - reveal) / countFor).coerceIn(0f, 1f))
    val mins = (stats.totalMinutes * cp).roundToInt()
    val accent = Color(0xFF38BDF8)
    val punch = if (t in landed..(landed + 360f)) 1f + 0.12f * sin(((t - landed) / 360f) * PI.toFloat()) else 1f
    val shake = if (t in landed..(landed + 280f)) sin(t * 0.18f) * (1f - (t - landed) / 280f) * 9f else 0f
    val daysOfSound = stats.totalMinutes / 1440.0

    Box(modifier = Modifier.fillMaxSize()) {
        ConfettiBurst(t = t, startMs = landed, accent = accent)
        Column(
            modifier = Modifier.fillMaxSize().padding(horizontal = 26.dp, vertical = 82.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            SetupWord("This year you\npressed play for", t, 0f, 420f)
            Column(
                modifier = Modifier.graphicsLayer {
                    translationX = shake
                    scaleX = punch; scaleY = punch
                },
            ) {
                Text(
                    "%,d".format(mins),
                    color = Color.White,
                    fontSize = 84.sp,
                    fontWeight = FontWeight.Black,
                    letterSpacing = (-3.5).sp,
                    modifier = Modifier.graphicsLayer {
                        val s = easeOutBack(((t - reveal) / 320f).coerceIn(0f, 1f))
                        scaleX = 0.62f + 0.38f * s
                        scaleY = 0.62f + 0.38f * s
                        alpha = ((t - reveal) / 180f).coerceIn(0f, 1f)
                    },
                )
                Text(
                    "minutes",
                    color = accent,
                    fontSize = 40.sp,
                    fontWeight = FontWeight.Black,
                    letterSpacing = (-1.4).sp,
                    modifier = Modifier.alpha(((t - (reveal + 240f)) / 240f).coerceIn(0f, 1f)),
                )
            }
            SetupWord(
                String.format("That’s %.1f days of sound\nacross %d active days.", daysOfSound, stats.activeDays),
                t, landed + 220f, 420f,
            )
        }
    }
}

// ── 03 / 11: UNIFIED OPENGL ES 3.0 PIANO ROAD + MERGED WALL STREET SONG BILLBOARD CANYON ──
@Composable
fun SlideBusiest(script: FlashbackScript, stats: RealListeningStats, ms: Double) {
    val t = ms.toFloat()
    val sorted = remember(stats.dayPlays) { stats.dayPlays.entries.sortedBy { it.key } }
    val rawDraw = ((t - 140f) / 2600f).coerceIn(0f, 1f)
    val droneP = rawDraw * rawDraw * (3f - 2f * rawDraw)
    val activeIdx = if (sorted.isEmpty()) 0 else (droneP * (sorted.size - 1)).roundToInt().coerceIn(0, sorted.lastIndex)
    val liveRaw = sorted.getOrNull(activeIdx)?.key ?: stats.busiestDayRaw
    val livePlays = sorted.getOrNull(activeIdx)?.value ?: stats.busiestDayPlays
    val isLocked = droneP >= 0.96f
    val displayDate = if (isLocked) stats.busiestDayLabel.uppercase() else {
        val parts = liveRaw.split("-")
        val mos = arrayOf("", "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC")
        if (parts.size == 3) "${mos.getOrElse(parts[1].toIntOrNull() ?: 0) { "" }} ${parts[2]}" else liveRaw
    }
    val reveal = 1850f
    val accent = Color(0xFFFFB25E)
    val slamP = easeOutBack(((t - reveal) / 420f).coerceIn(0f, 1f))

    Box(modifier = Modifier.fillMaxSize()) {
        // Real unified OpenGL ES 3.0 scene: Piano road + Left/Right Wall Street billboard towers!
        FlashbackGlStage(script = script, stats = stats, mode = 1, ms = ms)

        Column(
            modifier = Modifier.fillMaxSize().padding(horizontal = 24.dp).padding(top = 98.dp, bottom = 52.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Column {
                SetupWord("Your biggest day was", t, 0f, 320f)
                Text(
                    stats.busiestDayLabel,
                    color = accent,
                    fontSize = 46.sp,
                    fontWeight = FontWeight.Black,
                    letterSpacing = (-1.6).sp,
                    modifier = Modifier.graphicsLayer {
                        scaleX = lerp(1.6f, 1f, slamP.coerceIn(0f, 1.2f))
                        scaleY = lerp(1.6f, 1f, slamP.coerceIn(0f, 1.2f))
                        alpha = ((t - reveal) / 220f).coerceIn(0.1f, 1f)
                    },
                )
                Spacer(Modifier.height(10.dp))
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.56f))
                        .border(1.dp, accent.copy(alpha = if (isLocked) 0.85f else 0.45f), CircleShape)
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                ) {
                    Box(modifier = Modifier.size(7.dp).clip(CircleShape).background(if (isLocked) accent else Tungsten))
                    Text(
                        "$displayDate  ·  ${(if (isLocked) stats.busiestDayPlays else livePlays)} PLAYS",
                        color = Color.White,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold,
                        fontFamily = FontFamily.Monospace,
                    )
                }
            }

            Column(
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color.Black.copy(alpha = 0.68f))
                    .padding(horizontal = 14.dp, vertical = 12.dp),
            ) {
                Text("${stats.busiestDayPlays} songs · all-time daily peak", color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    CoverArt(
                        bitmap = stats.coverForUrl(stats.busiestDayArtworkUrl, 2),
                        modifier = Modifier.size(46.dp).clip(RoundedCornerShape(9.dp)),
                    )
                    Text(stats.busiestDayTopLine, color = Color.White.copy(alpha = 0.94f), fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

/** Higher-volume, larger organic popping musical note particles (zero square confetti!). */
@Composable
fun AmbientMusicParticles(timeSec: Float, intensity: Float = 0.78f) {
    val glyphs = remember { arrayOf("♪", "♫", "♩", "♬") }
    val paint = remember {
        android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            textAlign = android.graphics.Paint.Align.CENTER
            typeface = android.graphics.Typeface.DEFAULT_BOLD
        }
    }
    Canvas(modifier = Modifier.fillMaxSize()) {
        for (i in 0 until 26) {
            val seed = i * 19 + 7
            val speed = 0.14f + pseudo(seed).toFloat() * 0.24f
            val life = ((timeSec * speed + pseudo(seed + 1).toFloat()) % 1f)
            val baseX = (0.05f + pseudo(seed + 2).toFloat() * 0.90f) * size.width
            val sway = sin(timeSec * 1.4f + i) * 34f
            val x = baseX + sway
            val y = size.height * (0.90f - life * 0.80f)
            val popScale = when {
                life < 0.12f -> life / 0.12f
                life > 0.78f -> 1f + ((life - 0.78f) / 0.22f) * 0.55f
                else -> 1f
            }
            val alpha = when {
                life < 0.12f -> life / 0.12f
                life > 0.78f -> (1f - life) / 0.22f
                else -> 0.88f
            } * intensity.coerceIn(0.25f, 1f)
            if (alpha <= 0.02f) continue
            paint.color = if (i % 3 == 0) {
                android.graphics.Color.argb((alpha * 220).toInt().coerceIn(0, 255), 255, 255, 255)
            } else {
                android.graphics.Color.argb((alpha * 230).toInt().coerceIn(0, 255), 255, 218, 145)
            }
            paint.textSize = (32f + pseudo(seed + 3).toFloat() * 24f) * popScale
            drawContext.canvas.nativeCanvas.drawText(glyphs[i % glyphs.size], x, y, paint)
        }
    }
}

// ── 04 / 11: Real Time-of-Day Ambient Sky + 24-Hour Glowing Horizon Arc (NO brass clock!) ──
@Composable
fun SlideClock(stats: RealListeningStats, ms: Double) {
    val t = ms.toDouble()
    val maxV = (stats.hourlyPlays.maxOrNull() ?: 1).coerceAtLeast(1)
    val sweepP = easeOutCubic(((t - 200.0) / 1700.0).toFloat().coerceIn(0f, 1f))

    data class SkyMood(val label: String, val line: String, val tint: Color, val top: Color, val mid: Color, val bot: Color)
    val mood = when (stats.peakHour) {
        in 5..10 -> SkyMood("DAYLIGHT", "Your soundtrack wakes up right around ${stats.peakHourFormatted}.", Color(0xFFFFDB8F), Color(0xFF1E3A5F), Color(0xFF8C6239), Color(0xFF1A1624))
        in 11..15 -> SkyMood("HIGH NOON", "Bright skies and peak energy right at ${stats.peakHourFormatted}.", Color(0xFFFAE694), Color(0xFF164E63), Color(0xFF0284C7), Color(0xFF0C192C))
        in 16..19 -> SkyMood("GOLDEN HOUR", "You peak right around ${stats.peakHourFormatted}, as the sky turns amber.", Color(0xFFFFB866), Color(0xFF1E132B), Color(0xFF9A3412), Color(0xFFD97706))
        else -> SkyMood("AFTER DARK", "Most of your listening comes alive under the night sky.", Color(0xFFB8D6FF), Color(0xFF050814), Color(0xFF1E1B4B), Color(0xFF090B1A))
    }
    val tintColor = mood.tint
    val skyAlpha = easeOutCubic(((t - 80.0) / 1200.0).toFloat().coerceIn(0f, 1f))

    Box(modifier = Modifier.fillMaxSize()) {
        // Real dynamic sky gradient morphing smoothly in
        Box(
            modifier = Modifier.fillMaxSize().alpha(skyAlpha).background(
                Brush.verticalGradient(listOf(mood.top, mood.mid, mood.bot))
            )
        )
        // Giant radiant sun/moon horizon + sweeping 24-hour sky wave arc
        Canvas(modifier = Modifier.fillMaxSize().alpha(skyAlpha)) {
            val w = size.width; val h = size.height
            val horizonY = h * 0.62f
            val sunX = w * lerp(0.28f, 0.50f, sweepP)
            val sunY = h * lerp(0.76f, 0.48f, sweepP)

            // Radiant golden-hour sun/moon glow + soft halo
            drawCircle(
                Brush.radialGradient(
                    colors = listOf(Color.White.copy(alpha = 0.85f), tintColor.copy(alpha = 0.62f), tintColor.copy(alpha = 0.16f), Color.Transparent),
                    center = Offset(sunX, sunY),
                    radius = size.minDimension * 0.78f,
                ),
                radius = size.minDimension * 0.78f,
                center = Offset(sunX, sunY),
            )
            // Crisp sun disc
            drawCircle(
                Brush.radialGradient(listOf(Color.White, tintColor), center = Offset(sunX, sunY), radius = 84f),
                radius = 84f,
                center = Offset(sunX, sunY),
            )

            // Twinkling stars for night mood
            if (stats.peakHour !in 5..19) {
                for (i in 0 until 40) {
                    val sx = pseudo(i * 13 + 3).toFloat() * w
                    val sy = pseudo(i * 13 + 7).toFloat() * h * 0.58f
                    val tw = 0.35f + 0.65f * sin(t.toFloat() * 0.002f + i)
                    drawCircle(Color.White.copy(alpha = tw * 0.8f), 2.8f, Offset(sx, sy))
                }
            }

            // Smooth 24-hour glowing soundwave horizon curve across the sky (replaces the clock!)
            val wave = Path()
            val fill = Path()
            val segs = 23
            val stepX = w / segs
            for (hIdx in 0..segs) {
                val frac = hIdx / segs.toFloat()
                val amp = (stats.hourlyPlays.getOrElse(hIdx) { 0 }.toFloat() / maxV) * (0.25f + 0.75f * sweepP)
                val x = hIdx * stepX
                val y = horizonY - amp * h * 0.20f
                if (hIdx == 0) {
                    wave.moveTo(x, y)
                    fill.moveTo(x, h)
                    fill.lineTo(x, y)
                } else {
                    wave.lineTo(x, y)
                    fill.lineTo(x, y)
                }
                // Highlight peak hour beacon point
                if (hIdx == stats.peakHour && sweepP > 0.6f) {
                    drawLine(tintColor.copy(alpha = 0.55f), Offset(x, y), Offset(x, h * 0.74f), 2.5f)
                    drawCircle(Color.White, 11f, Offset(x, y))
                    drawCircle(tintColor.copy(alpha = 0.45f), 26f, Offset(x, y))
                }
            }
            fill.lineTo(w, h); fill.close()
            drawPath(fill, Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.28f), Color.Black.copy(alpha = 0.72f)), startY = horizonY - h * 0.16f, endY = h))
            drawPath(wave, tintColor.copy(alpha = 0.55f), style = Stroke(14f, cap = StrokeCap.Round, join = StrokeJoin.Round))
            drawPath(wave, Color.White, style = Stroke(4.5f, cap = StrokeCap.Round, join = StrokeJoin.Round))
        }

        Column(
            modifier = Modifier.fillMaxSize().padding(horizontal = 26.dp).padding(top = 98.dp, bottom = 68.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Column {
                SetupWord("When you listened most", t.toFloat(), 0f, 340f)
                Spacer(Modifier.height(10.dp))
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.38f))
                        .border(1.dp, tintColor.copy(alpha = 0.65f), CircleShape)
                        .padding(horizontal = 12.dp, vertical = 5.dp),
                ) {
                    Text(
                        "${mood.label} · ${stats.peakHourFormatted}",
                        color = Color.White,
                        fontSize = 10.5.sp,
                        fontWeight = FontWeight.Bold,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 1.4.sp,
                    )
                }
            }

            Column {
                Text(
                    stats.peakHourFormatted,
                    color = Color.White,
                    fontSize = 68.sp,
                    fontWeight = FontWeight.Black,
                    letterSpacing = (-2.5).sp,
                )
                Text(mood.label, color = tintColor, fontSize = 34.sp, fontWeight = FontWeight.Black)
                Spacer(Modifier.height(6.dp))
                Text(mood.line, color = Color.White.copy(alpha = 0.90f), fontSize = 15.sp, fontWeight = FontWeight.Medium)
            }
        }
    }
}

// ── 05 / 11: HIGH-ENERGY 3D Orbit Cover Roulette + Rotating Magic Music Particles -> Slam @ 2520ms! ──
@Composable
fun SlideArtistReveal(stats: RealListeningStats, ms: Double) {
    val t = ms.toFloat()
    val list = stats.topArtists; if (list.isEmpty()) return
    val reveal = 2520f
    val convergeStart = 2050f
    val revealed = t >= reveal
    val top = list[0]
    val shake = if (t in reveal..(reveal + 340f)) sin(t * 0.16f) * (1f - (t - reveal) / 340f) * 12f else 0f
    val noteGlyphs = remember { arrayOf("♪", "♫", "♩", "♬") }
    val notePaint = remember {
        android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            textAlign = android.graphics.Paint.Align.CENTER
            typeface = android.graphics.Typeface.DEFAULT_BOLD
        }
    }

    Box(modifier = Modifier.fillMaxSize().graphicsLayer { translationX = shake }, contentAlignment = Alignment.Center) {
        // Phase 1: Accelerating 3D orbit roulette + SWIRLING MAGIC MUSIC PARTICLES vortex!
        if (!revealed) {
            val orbitSpeed = 0.0022f + (t / reveal).pow(2f) * 0.0085f
            val baseAngle = t * orbitSpeed
            val convergeP = ((t - convergeStart) / (reveal - convergeStart)).coerceIn(0f, 1f)
            val radiusDp = lerp(120f, 0f, easeInOutCubic(convergeP))

            // Rotating magical vortex of golden music particles orbiting the spinning artists!
            Canvas(modifier = Modifier.fillMaxSize()) {
                val c = Offset(size.width / 2f, size.height / 2f)
                drawCircle(Gold.copy(alpha = 0.24f), radius = (radiusDp + 22f) * density * 0.65f, center = c, style = Stroke(2.5f))
                drawCircle(Tungsten.copy(alpha = 0.12f), radius = (radiusDp + 64f) * density * 0.65f, center = c, style = Stroke(1.5f))

                for (i in 0 until 24) {
                    val ringMul = 0.72f + (i % 3) * 0.34f
                    val ang = baseAngle * (1.25f + (i % 2) * 0.35f) + i * (2f * PI.toFloat() / 24f)
                    val rPx = (radiusDp + 38f) * density * ringMul * (1f - convergeP * 0.65f)
                    val px = c.x + cos(ang) * rPx
                    val py = c.y + sin(ang) * rPx * 0.56f
                    val depthA = (0.38f + 0.62f * ((sin(ang) + 1f) * 0.5f))
                    notePaint.color = android.graphics.Color.argb((depthA * 245).toInt(), 255, 224, 150)
                    notePaint.textSize = (32f + (i % 3) * 12f) * (0.7f + 0.3f * depthA)
                    drawContext.canvas.nativeCanvas.drawText(noteGlyphs[i % noteGlyphs.size], px, py, notePaint)
                }
            }

            list.forEachIndexed { i, artist ->
                val a = baseAngle + i * (2f * PI.toFloat() / list.size.coerceAtLeast(1))
                val z = cos(a)
                val x = sin(a) * radiusDp
                val y = cos(a * 1.1f) * (radiusDp * 0.26f)
                val sc = lerp(0.54f, 1.04f, (z + 1f) * 0.5f) * (1f - convergeP * 0.35f)
                val op = lerp(0.32f, 1f, (z + 1f) * 0.5f)

                ArtistAvatar(
                    artist = artist,
                    stats = stats,
                    idx = i,
                    modifier = Modifier
                        .size(116.dp)
                        .graphicsLayer {
                            translationX = x * density
                            translationY = y * density
                            scaleX = sc; scaleY = sc
                            rotationY = -sin(a) * 32f
                            alpha = op
                            cameraDistance = 12f * density
                        }
                        .clip(CircleShape)
                        .border(2.dp, if (z > 0.5f) Tungsten else Color.White.copy(alpha = 0.25f), CircleShape),
                )
            }

            Text(
                "YOUR #1 ARTIST",
                color = Gold,
                fontSize = 13.sp,
                fontWeight = FontWeight.Black,
                letterSpacing = 2.8.sp,
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 124.dp).alpha(((t - 120f) / 300f).coerceIn(0f, 1f)),
            )

            if (convergeP > 0.2f) {
                Box(modifier = Modifier.fillMaxSize().background(Tungsten.copy(alpha = (convergeP - 0.2f) * 0.65f)))
            }
        }

        // Phase 2: Seismic #1 Reveal + Shockwave Ring + Rotating Halo Notes + Music Particle Burst!
        if (revealed) {
            val dt = t - reveal
            val pop = easeOutBack((dt / 520f).coerceIn(0f, 1f))
            val ringP = (dt / 780f).coerceIn(0f, 1f)
            val flashA = (1f - dt / 360f).coerceIn(0f, 1f)

            ConfettiBurst(t = t, startMs = reveal, accent = Gold)
            Canvas(modifier = Modifier.fillMaxSize()) {
                val c = Offset(size.width / 2f, size.height * 0.44f)
                drawCircle(
                    color = Tungsten.copy(alpha = (1f - ringP) * 0.85f),
                    radius = 80f + ringP * size.maxDimension * 0.48f,
                    center = c,
                    style = Stroke(width = (18f * (1f - ringP)).coerceAtLeast(1f)),
                )
                // Gently rotating magic halo of music notes around #1 Artist
                for (i in 0 until 12) {
                    val ang = dt * 0.0014f + i * (2f * PI.toFloat() / 12f)
                    val r = 158f * density
                    val px = c.x + cos(ang) * r
                    val py = c.y + sin(ang) * r * 0.82f
                    notePaint.color = android.graphics.Color.argb(215, 255, 224, 150)
                    notePaint.textSize = 36f + (i % 2) * 10f
                    drawContext.canvas.nativeCanvas.drawText(noteGlyphs[i % noteGlyphs.size], px, py, notePaint)
                }
            }

            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(28.dp)) {
                Text("YOUR #1 ARTIST", color = Gold, fontSize = 13.sp, fontWeight = FontWeight.Bold, letterSpacing = 2.5.sp)
                Spacer(Modifier.height(22.dp))
                Box(
                    modifier = Modifier
                        .size(236.dp)
                        .graphicsLayer { scaleX = pop; scaleY = pop }
                        .clip(CircleShape)
                        .border(3.dp, Tungsten, CircleShape),
                ) {
                    ArtistAvatar(top, stats, 0, Modifier.fillMaxSize())
                }
                Spacer(Modifier.height(24.dp))
                Text(top.name, color = Color.White, fontSize = 40.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center)
                Text("${top.plays} plays", color = Gold.copy(alpha = 0.92f), fontSize = 17.sp, fontFamily = FontFamily.Monospace)
            }

            if (flashA > 0.01f) {
                Box(modifier = Modifier.fillMaxSize().background(Tungsten.copy(alpha = flashA * 0.62f)))
            }
        }
    }
}

// ── 06 / 10: Top Artists — FULL-PAGE Editorial Showcase (Hero #1 Card + #2-#5 + Library Summary Footer) ──
@Composable
fun SlideTopArtists(stats: RealListeningStats, ms: Double) {
    val t = ms.toFloat()
    val artists = stats.topArtists; if (artists.isEmpty()) return
    val hero = artists[0]
    val rest = artists.drop(1)
    val maxPlays = (artists.maxOfOrNull { it.plays } ?: 1).toFloat().coerceAtLeast(1f)
    val activeFloat = if (t > 1200f && rest.isNotEmpty()) ((t - 1200f) / 880f) % rest.size else 0f
    val heroEnter = easeOutBack((t / 520f).coerceIn(0f, 1f))
    val totalTopPlays = artists.sumOf { it.plays }

    Column(
        modifier = Modifier.fillMaxSize().padding(horizontal = 22.dp).padding(top = 92.dp, bottom = 36.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            SetupWord("Top Artists", t, 0f, 340f)

            // HERO #1 ARTIST FULL-WIDTH BANNER CARD
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .graphicsLayer {
                        val s = 0.90f + 0.10f * heroEnter
                        scaleX = s; scaleY = s
                        alpha = heroEnter.coerceIn(0f, 1f)
                    }
                    .clip(RoundedCornerShape(22.dp))
                    .background(Brush.linearGradient(listOf(Color(0xFF2D2315).copy(alpha = 0.85f), Color(0xFF141824).copy(alpha = 0.92f))))
                    .border(1.4.dp, Tungsten.copy(alpha = 0.65f), RoundedCornerShape(22.dp))
                    .padding(16.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Box(contentAlignment = Alignment.Center) {
                        Canvas(modifier = Modifier.size(104.dp)) {
                            val ang = (t * 0.12f) % 360f
                            drawArc(Tungsten, ang, 230f, false, style = Stroke(4f, cap = StrokeCap.Round))
                        }
                        ArtistAvatar(hero, stats, 0, Modifier.size(90.dp).clip(CircleShape).border(2.dp, Tungsten, CircleShape))
                    }
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("#1 MOST PLAYED ARTIST", color = Gold, fontSize = 9.5.sp, fontWeight = FontWeight.Black, fontFamily = FontFamily.Monospace, letterSpacing = 1.6.sp)
                        Text(hero.name, color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Black, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (hero.topSong.isNotEmpty()) {
                            Text("Signature: ${hero.topSong}", color = Color.White.copy(alpha = 0.72f), fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Spacer(Modifier.height(4.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            StatPill("${hero.plays} plays", Tungsten)
                            if (hero.uniqueSongs > 0) StatPill("${hero.uniqueSongs} songs", Color(0xFF7DD3FC))
                        }
                    }
                }
            }
        }

        // #2 - #5 ARTISTS FILLING THE MIDDLE
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            rest.forEachIndexed { rIdx, a ->
                val idx = rIdx + 1
                val enterP = easeOutBack(((t - 220f - idx * 120f) / 480f).coerceIn(0f, 1f))
                val barP = easeOutCubic(((t - 420f - idx * 120f) / 760f).coerceIn(0f, 1f))
                val spot = (1f - (kotlin.math.abs(activeFloat - rIdx) / 0.85f)).coerceIn(0f, 1f) * (if (t > 1200f) 1f else 0f)
                val barFrac = (a.plays / maxPlays) * barP

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(Color.White.copy(alpha = 0.04f + spot * 0.06f))
                        .border(1.dp, if (spot > 0.35f) Color(0xFF7DD3FC).copy(alpha = 0.5f) else Color.White.copy(alpha = 0.08f), RoundedCornerShape(16.dp))
                        .padding(horizontal = 12.dp, vertical = 10.dp)
                        .graphicsLayer {
                            translationX = lerp(-40f, 0f, enterP.coerceIn(0f, 1.2f))
                            alpha = enterP.coerceIn(0f, 1f)
                        },
                ) {
                    Text("${a.rank}", color = if (spot > 0.45f) Gold else Color.White.copy(alpha = 0.45f), fontSize = 26.sp, fontWeight = FontWeight.Black, modifier = Modifier.width(30.dp))
                    ArtistAvatar(a, stats, idx, Modifier.size(54.dp).scale(1f + spot * 0.08f).clip(CircleShape))
                    Spacer(Modifier.width(12.dp))
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Text(a.name, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            Text("${a.plays}×", color = Color(0xFF7DD3FC), fontSize = 13.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
                        }
                        if (a.uniqueSongs > 0 || a.topSong.isNotEmpty()) {
                            Text(
                                buildString {
                                    if (a.uniqueSongs > 0) append("${a.uniqueSongs} songs")
                                    if (a.uniqueSongs > 0 && a.topSong.isNotEmpty()) append(" · ")
                                    if (a.topSong.isNotEmpty()) append(a.topSong)
                                },
                                color = Color.White.copy(alpha = 0.62f),
                                fontSize = 11.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Box(modifier = Modifier.fillMaxWidth().height(4.5.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.10f))) {
                            Box(modifier = Modifier.fillMaxWidth(barFrac.coerceIn(0.06f, 1f)).height(4.5.dp).clip(CircleShape).background(Brush.horizontalGradient(listOf(Color(0xFF38BDF8), Gold))))
                        }
                    }
                }
            }
        }

        // FULL-WIDTH BOTTOM STATS STRIP (no empty half-screen!)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(18.dp))
                .background(Color.Black.copy(alpha = 0.42f))
                .border(1.dp, Color.White.copy(alpha = 0.12f), RoundedCornerShape(18.dp))
                .padding(vertical = 14.dp, horizontal = 18.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            FooterStat("ARTISTS", "%,d".format(stats.uniqueArtists), Gold)
            FooterStat("TOP 5 PLAYS", "$totalTopPlays", Color(0xFF7DD3FC))
            FooterStat("DISCOVERY", "${stats.discoveryPct}%", Color(0xFF6EE7B7))
        }
    }
}

@Composable
private fun StatPill(text: String, color: Color) {
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .background(color.copy(alpha = 0.16f))
            .border(0.8.dp, color.copy(alpha = 0.6f), CircleShape)
            .padding(horizontal = 9.dp, vertical = 3.dp),
    ) {
        Text(text, color = color, fontSize = 10.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
    }
}

@Composable
private fun FooterStat(label: String, value: String, color: Color) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text(value, color = color, fontSize = 20.sp, fontWeight = FontWeight.Black, fontFamily = FontFamily.Monospace)
        Text(label, color = Color.White.copy(alpha = 0.56f), fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.4.sp)
    }
}

// ── 07 / 11: Exact BCCDReveal (Cracking Holographic CD + 16 Flying 3D ShardTriangles @ 1950ms) ──
@Composable
fun SlideSongReveal(stats: RealListeningStats, ms: Double) {
    val hero = stats.topTracks.firstOrNull() ?: return
    val cover = stats.coverForUrl(hero.artworkUrl, 0)
    val t = ms
    val popMs = 1950.0
    val dropP = easeOutBack(((t - 150.0) / 900.0).toFloat().coerceIn(0f, 1f))
    val cdY = (-220f * (1f - dropP))
    val cdSpin = if (t < popMs) (t * 0.42).toFloat() else (popMs * 0.42).toFloat()
    val tumbleX = (1f - ((t - 150.0) / 900.0).toFloat().coerceIn(0f, 1f)) * 55f
    val crackP = ((t - 1280.0) / (popMs - 1280.0)).toFloat().coerceIn(0f, 1f)
    val popElapsed = ((t - popMs) / 1000.0).coerceAtLeast(0.0).toFloat()
    val isPopped = t >= popMs
    val revealP = easeOutBack(((t - popMs) / 520.0).toFloat().coerceIn(0f, 1f))
    val shakeX = if (t in 1280.0..popMs) sin(t * 0.16).toFloat() * crackP * 9f else 0f
    val typedCount = if (isPopped) (((t - 2250.0) / 60.0).toInt()).coerceIn(0, hero.title.length) else 0

    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(24.dp)) {
            Text(if (isPopped) "YOUR #1 SONG" else "ON REPEAT ALL YEAR", color = Color(0xFFFB7185), fontSize = 13.sp, fontWeight = FontWeight.Bold, letterSpacing = 2.4.sp)
            Spacer(Modifier.height(26.dp))

            Box(modifier = Modifier.size(260.dp), contentAlignment = Alignment.Center) {
                // Spinning tumbling CD disc before pop
                if (popElapsed < 0.50f) {
                    Box(
                        modifier = Modifier
                            .size(220.dp)
                            .graphicsLayer {
                                translationX = shakeX
                                translationY = (cdY + popElapsed * popElapsed * 420f) * density
                                rotationZ = cdSpin
                                rotationX = tumbleX
                                scaleX = 1f + popElapsed * 0.25f
                                scaleY = 1f + popElapsed * 0.25f
                                alpha = if (isPopped) (1f - popElapsed / 0.35f).coerceIn(0f, 1f) else 1f
                                cameraDistance = 14f * density
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Canvas(modifier = Modifier.fillMaxSize()) {
                            drawCircle(Brush.sweepGradient(listOf(Color(0xFFC7DCF5), Color(0xFFFABDE0), Color(0xFFA6F5E0), Color(0xFFFAE69E), Color(0xFFC7DCF5))))
                        }
                        CoverArt(cover, Modifier.size(204.dp).clip(CircleShape).alpha(0.86f))
                        Canvas(modifier = Modifier.fillMaxSize()) {
                            drawCircle(Color.White.copy(alpha = 0.35f), radius = 58f)
                            drawCircle(Color.Black.copy(alpha = 0.88f), radius = 28f)
                            drawCircle(Color.White.copy(alpha = 0.65f), radius = 28f, style = Stroke(4f))
                            if (crackP > 0.01f) {
                                val mid = Offset(size.width / 2f, size.height / 2f)
                                val rays = listOf(
                                    listOf(mid, Offset(mid.x + 68f, mid.y - 52f), Offset(mid.x + 176f, mid.y - 144f)),
                                    listOf(mid, Offset(mid.x - 84f, mid.y - 28f), Offset(mid.x - 196f, mid.y - 104f)),
                                    listOf(mid, Offset(mid.x + 56f, mid.y + 88f), Offset(mid.x + 152f, mid.y + 184f)),
                                    listOf(mid, Offset(mid.x - 48f, mid.y + 104f), Offset(mid.x - 160f, mid.y + 176f)),
                                    listOf(mid, Offset(mid.x + 12f, mid.y - 120f), Offset(mid.x - 32f, mid.y - 216f)),
                                )
                                for (r in rays) {
                                    val path = Path().apply {
                                        moveTo(r[0].x, r[0].y)
                                        lineTo(lerp(r[0].x, r[1].x, crackP), lerp(r[0].y, r[1].y, crackP))
                                        if (crackP > 0.45f) {
                                            val k = (crackP - 0.45f) / 0.55f
                                            lineTo(lerp(r[1].x, r[2].x, k), lerp(r[1].y, r[2].y, k))
                                        }
                                    }
                                    drawPath(path, Color.White.copy(alpha = 0.96f), style = Stroke(4.5f, cap = StrokeCap.Round))
                                }
                            }
                        }
                    }
                }

                // Razor-sharp #1 cover bursting out
                if (isPopped) {
                    CoverArt(
                        cover,
                        Modifier
                            .size(228.dp)
                            .graphicsLayer {
                                val s = 0.42f + 0.58f * revealP
                                scaleX = s; scaleY = s
                                rotationX = (1f - (popElapsed / 0.48f).coerceIn(0f, 1f)) * -28f
                                cameraDistance = 14f * density
                            }
                            .clip(RoundedCornerShape(16.dp))
                            .border(1.8.dp, Color(0xFFFB7185), RoundedCornerShape(16.dp)),
                    )
                }

                // 16 Flying 3D glass/prism ShardTriangles!
                if (isPopped && popElapsed < 1.25f) {
                    val fade = (1f - (popElapsed / 1.25f).pow(1.7f)).coerceIn(0f, 1f)
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        val cx = size.width / 2f; val cy = size.height / 2f
                        for (i in 0 until 16) {
                            val ang = pseudo(i * 7 + 13) * 2.0 * PI
                            val spd = (180.0 + pseudo(i * 7 + 17) * 320.0).toFloat()
                            val dx = cos(ang).toFloat() * spd * popElapsed
                            val dy = sin(ang).toFloat() * spd * popElapsed + 420f * popElapsed * popElapsed
                            val sz = (22f + pseudo(i * 7 + 19).toFloat() * 34f)
                            val spin = (pseudo(i * 7 + 23).toFloat() * 2f - 1f) * 620f * popElapsed
                            val col = if (i % 2 == 0) Color.White else Color(0xFFFAB7E0)
                            rotate(spin, Offset(cx + dx, cy + dy)) {
                                val tri = Path().apply {
                                    moveTo(cx + dx, cy + dy - sz * 0.55f)
                                    lineTo(cx + dx + sz * 0.5f, cy + dy + sz * 0.55f)
                                    lineTo(cx + dx - sz * 0.5f, cy + dy + sz * 0.35f)
                                    close()
                                }
                                drawPath(tri, col.copy(alpha = fade * 0.88f))
                            }
                        }
                    }
                }
            }

            Spacer(Modifier.height(22.dp))
            Text(if (isPopped) hero.title.take(typedCount) else "···", color = Color.White, fontSize = 32.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center)
            if (isPopped) Text("${hero.artist} · ${hero.plays} plays", color = Color.White.copy(alpha = 0.8f), fontSize = 15.sp)
        }
    }
}

// ── 08 / 10: Top Songs — FULL-PAGE Editorial Showcase (Hero #1 Card + #2-#5 + Footer Stats) ──
@Composable
fun SlideTopSongs(stats: RealListeningStats, ms: Double) {
    val t = ms.toFloat()
    val tracks = stats.topTracks.take(5); if (tracks.isEmpty()) return
    val hero = tracks[0]
    val rest = tracks.drop(1)
    val maxPlays = (tracks.maxOfOrNull { it.plays } ?: 1).toFloat().coerceAtLeast(1f)
    val activeFloat = if (t > 1200f && rest.isNotEmpty()) ((t - 1200f) / 860f) % rest.size else 0f
    val rose = Color(0xFFFB7185)
    val heroEnter = easeOutBack((t / 520f).coerceIn(0f, 1f))
    val totalTopPlays = tracks.sumOf { it.plays }

    Column(
        modifier = Modifier.fillMaxSize().padding(horizontal = 22.dp).padding(top = 92.dp, bottom = 36.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            SetupWord("Top Songs", t, 0f, 340f)

            // HERO #1 SONG FULL-WIDTH BANNER CARD
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .graphicsLayer {
                        val s = 0.90f + 0.10f * heroEnter
                        scaleX = s; scaleY = s
                        alpha = heroEnter.coerceIn(0f, 1f)
                    }
                    .clip(RoundedCornerShape(22.dp))
                    .background(Brush.linearGradient(listOf(Color(0xFF381624).copy(alpha = 0.88f), Color(0xFF14111E).copy(alpha = 0.92f))))
                    .border(1.4.dp, rose.copy(alpha = 0.65f), RoundedCornerShape(22.dp))
                    .padding(16.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    CoverArt(
                        stats.coverForUrl(hero.artworkUrl, 0),
                        Modifier.size(92.dp).clip(RoundedCornerShape(16.dp)).border(1.8.dp, rose, RoundedCornerShape(16.dp)),
                    )
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text("#1 MOST PLAYED", color = rose, fontSize = 9.5.sp, fontWeight = FontWeight.Black, fontFamily = FontFamily.Monospace, letterSpacing = 1.6.sp)
                            Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.Bottom, modifier = Modifier.height(12.dp)) {
                                for (b in 0..2) {
                                    val bh = (3f + 9f * ((sin(t * 0.015f + b * 2.1f) + 1f) * 0.5f)).dp
                                    Box(modifier = Modifier.width(2.5.dp).height(bh).clip(CircleShape).background(rose))
                                }
                            }
                        }
                        Text(hero.title, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Black, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(hero.artist, color = Color.White.copy(alpha = 0.72f), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Spacer(Modifier.height(2.dp))
                        StatPill("${hero.plays} plays on repeat", rose)
                    }
                }
            }
        }

        // #2 - #5 SONGS FILLING THE MIDDLE
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            rest.forEachIndexed { rIdx, s ->
                val idx = rIdx + 1
                val enterP = easeOutBack(((t - 220f - idx * 120f) / 480f).coerceIn(0f, 1f))
                val barP = easeOutCubic(((t - 420f - idx * 120f) / 760f).coerceIn(0f, 1f))
                val spot = (1f - (kotlin.math.abs(activeFloat - rIdx) / 0.85f)).coerceIn(0f, 1f) * (if (t > 1200f) 1f else 0f)
                val barFrac = (s.plays / maxPlays) * barP

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(Color.White.copy(alpha = 0.04f + spot * 0.06f))
                        .border(1.dp, if (spot > 0.35f) rose.copy(alpha = 0.55f) else Color.White.copy(alpha = 0.08f), RoundedCornerShape(16.dp))
                        .padding(horizontal = 12.dp, vertical = 10.dp)
                        .graphicsLayer {
                            translationX = lerp(42f, 0f, enterP.coerceIn(0f, 1.2f))
                            alpha = enterP.coerceIn(0f, 1f)
                        },
                ) {
                    Text("${s.rank}", color = if (spot > 0.45f) rose else Color.White.copy(alpha = 0.45f), fontSize = 26.sp, fontWeight = FontWeight.Black, modifier = Modifier.width(30.dp))
                    CoverArt(stats.coverForUrl(s.artworkUrl, idx), Modifier.size(54.dp).scale(1f + spot * 0.08f).clip(RoundedCornerShape(12.dp)))
                    Spacer(Modifier.width(12.dp))
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Text(s.title, color = Color.White, fontSize = 16.5.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            Text("${s.plays}×", color = rose, fontSize = 13.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
                        }
                        Text(s.artist, color = Color.White.copy(alpha = 0.62f), fontSize = 11.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Box(modifier = Modifier.fillMaxWidth().height(4.5.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.10f))) {
                            Box(modifier = Modifier.fillMaxWidth(barFrac.coerceIn(0.06f, 1f)).height(4.5.dp).clip(CircleShape).background(Brush.horizontalGradient(listOf(rose, Gold))))
                        }
                    }
                }
            }
        }

        // FULL-WIDTH BOTTOM STATS STRIP (no empty half-screen!)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(18.dp))
                .background(Color.Black.copy(alpha = 0.42f))
                .border(1.dp, Color.White.copy(alpha = 0.12f), RoundedCornerShape(18.dp))
                .padding(vertical = 14.dp, horizontal = 18.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            FooterStat("UNIQUE SONGS", "%,d".format(stats.uniqueTracks), rose)
            FooterStat("TOP 5 PLAYS", "$totalTopPlays", Gold)
            FooterStat("TOTAL PLAYS", "%,d".format(stats.totalPlays), Color(0xFF7DD3FC))
        }
    }
}

// ── 09 / 10: Exact BCMonthsSpiral3D Helix + Dynamic Active Month Top/Bottom Editorial Cards! ──
@Composable
fun SlideMonths(stats: RealListeningStats, ms: Double) {
    val mos = stats.months.ifEmpty { return }
    val baseAngle = (ms / 1000.0) * 1.05
    val enterA = easeOutCubic(((ms - 120.0) / 520.0).toFloat().coerceIn(0f, 1f))

    val ordered = mos.indices.map { i ->
        val a = i * (2.0 * PI / mos.size.coerceAtLeast(1)) - baseAngle
        Triple(i, cos(a), a)
    }.sortedBy { it.second }
    val frontMonth = mos[ordered.last().first]
    val peakMonth = remember(mos) { mos.maxByOrNull { it.plays } ?: mos.first() }

    Column(
        modifier = Modifier.fillMaxSize().padding(top = 92.dp, bottom = 38.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        // TOP: Title + Live front-facing month badge
        Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            SetupWord("Month by month", ms.toFloat(), 0f, 320f)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(stats.spanLabel, color = Gold.copy(alpha = 0.85f), fontSize = 11.sp, letterSpacing = 1.8.sp)
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Gold.copy(alpha = 0.16f))
                        .border(0.8.dp, Gold.copy(alpha = 0.65f), CircleShape)
                        .padding(horizontal = 10.dp, vertical = 3.dp),
                ) {
                    Text("${frontMonth.label} · %,d".format(frontMonth.plays), color = Tungsten, fontSize = 10.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
                }
            }
        }

        // CENTER: 3D Spiral Helix
        Box(modifier = Modifier.fillMaxWidth().height(360.dp), contentAlignment = Alignment.Center) {
            Box(modifier = Modifier.width(2.dp).height(310.dp).background(Brush.verticalGradient(listOf(Color.Transparent, Gold.copy(alpha = 0.35f), Color.Transparent))))

            ordered.forEach { (idx, z, a) ->
                val m = mos[idx]
                val xDp = (sin(a) * 116.0).toFloat()
                val yDp = ((idx - (mos.size - 1) / 2.0) * 26.0 + sin(a + 0.6) * 30.0).toFloat()
                val sc = (0.64 + 0.42 * ((z + 1.0) * 0.5)).toFloat()
                val op = (0.34 + 0.66 * ((z + 1.0) * 0.5)).toFloat() * enterA
                val rotY = (-sin(a) * 42.0).toFloat()

                Column(
                    modifier = Modifier
                        .width(166.dp)
                        .graphicsLayer {
                            translationX = xDp * density
                            translationY = yDp * density
                            scaleX = sc; scaleY = sc
                            rotationY = rotY
                            alpha = op
                            cameraDistance = 14f * density
                        }
                        .clip(RoundedCornerShape(16.dp))
                        .background(Color.Black.copy(alpha = 0.62f))
                        .border(1.2.dp, if (z > 0.65) Gold.copy(alpha = 0.85f) else Color.White.copy(alpha = 0.18f), RoundedCornerShape(16.dp))
                        .padding(10.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(m.label, color = Gold, fontSize = 18.sp, fontWeight = FontWeight.Black)
                    CoverArt(stats.coverForUrl(m.artworkUrl, idx), Modifier.size(146.dp).clip(RoundedCornerShape(11.dp)))
                    Text(m.topTrack, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text("%,d plays".format(m.plays), color = Color.White.copy(alpha = 0.72f), fontSize = 11.sp, fontFamily = FontFamily.Monospace)
                }
            }
        }

        // BOTTOM: Dynamic Active Month Card + Peak Month Callout (zero empty bottom space!)
        Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 22.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(Color.Black.copy(alpha = 0.46f))
                    .border(1.dp, Gold.copy(alpha = 0.35f), RoundedCornerShape(18.dp))
                    .padding(14.dp),
            ) {
                CoverArt(stats.coverForUrl(frontMonth.artworkUrl, 0), Modifier.size(50.dp).clip(RoundedCornerShape(10.dp)))
                Column(modifier = Modifier.weight(1f)) {
                    Text("ON REPEAT IN ${frontMonth.label}", color = Gold, fontSize = 9.5.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, letterSpacing = 1.4.sp)
                    Text(frontMonth.topTrack, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Black, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(frontMonth.topArtist, color = Color.White.copy(alpha = 0.7f), fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Column(horizontalAlignment = Alignment.End) {
                    Text("%,d".format(frontMonth.plays), color = Tungsten, fontSize = 18.sp, fontWeight = FontWeight.Black, fontFamily = FontFamily.Monospace)
                    Text("PLAYS", color = Color.White.copy(alpha = 0.55f), fontSize = 8.5.sp, letterSpacing = 1.2.sp)
                }
            }
            Text(
                "Peak month: ${peakMonth.label} with %,d plays".format(peakMonth.plays),
                color = Color.White.copy(alpha = 0.62f),
                fontSize = 11.5.sp,
                modifier = Modifier.fillMaxWidth(),
                textAlign = TextAlign.Center,
            )
        }
    }
}

// ── 10 / 11: Interactive BCCrashBG Mini-Game ("TAP TO LOCK" before crash!) ──
@Composable
fun SlideDiscovery(
    stats: RealListeningStats,
    ms: Double,
    lockedAtMs: Double?,
    onLockTap: () -> Unit,
) {
    val t = ms.toDouble()
    val crashMs = 3500.0
    val targetMult = (stats.uniqueTracks.toDouble() / stats.uniqueArtists.coerceAtLeast(1)).coerceIn(1.4, 9.9)
    val effectiveT = lockedAtMs ?: t
    val runP = ((effectiveT - 200.0) / (crashMs - 200.0)).coerceIn(0.0, 1.0).toFloat()
    val crashed = lockedAtMs == null && t >= crashMs
    val wonLock = lockedAtMs != null && lockedAtMs < crashMs
    val curveP = runP.pow(1.85f)
    val currentMult = 1.0 + (targetMult - 1.0) * curveP
    val glowCol = when {
        crashed -> Color(0xFFFF4D70)
        wonLock -> Color(0xFFFCD17A)
        curveP > 0.62f -> Color(0xFFFFB83D)
        else -> Color(0xFF3DF0A3)
    }
    val shake = if ((crashed && t < crashMs + 320.0) || (wonLock && t < (lockedAtMs ?: 0.0) + 260.0)) {
        sin(t * 0.16).toFloat() * 9f
    } else 0f

    val grade = when {
        crashed -> "MISSED"
        runP >= 0.80f -> "LEGENDARY"
        runP >= 0.55f -> "CLUTCH"
        else -> "SAFE"
    }

    Box(modifier = Modifier.fillMaxSize()) {
        if (wonLock) {
            ConfettiBurst(t = t.toFloat(), startMs = (lockedAtMs ?: 0.0).toFloat(), accent = glowCol)
        }
        Canvas(modifier = Modifier.fillMaxSize()) {
            val w = size.width; val h = size.height
            for (i in 1..5) drawLine(Color.White.copy(alpha = 0.06f), Offset(0f, h * i / 6f), Offset(w, h * i / 6f), 1.2f)
            for (i in 1..4) drawLine(Color.White.copy(alpha = 0.05f), Offset(w * i / 5f, 0f), Offset(w * i / 5f, h), 1.2f)

            val startY = h * 0.86f; val endX = w * (0.08f + 0.80f * runP)
            val path = Path(); val fill = Path()
            for (s in 0..96) {
                val u = (s / 96f) * runP
                val x = w * (0.08f + 0.80f * u)
                val y = startY - h * 0.66f * u.pow(2.15f)
                if (s == 0) { path.moveTo(x, y); fill.moveTo(x, h); fill.lineTo(x, y) }
                else { path.lineTo(x, y); fill.lineTo(x, y) }
            }
            val headY = startY - h * 0.66f * runP.pow(2.15f)
            fill.lineTo(endX, h); fill.close()

            drawPath(fill, Brush.verticalGradient(listOf(glowCol.copy(alpha = 0.28f), Color.Transparent)))
            drawPath(path, glowCol.copy(alpha = 0.45f), style = Stroke(16f, cap = StrokeCap.Round))
            drawPath(path, glowCol, style = Stroke(5.5f, cap = StrokeCap.Round))
            val pulseR = if (crashed || wonLock) 28f else 18f
            drawCircle(glowCol.copy(alpha = 0.45f), pulseR, Offset(endX, headY))
            drawCircle(Color.White, 7f, Offset(endX, headY))
        }

        Column(horizontalAlignment = Alignment.End, modifier = Modifier.align(Alignment.TopEnd).padding(top = 92.dp, end = 22.dp).graphicsLayer { translationX = shake }) {
            Text(String.format("%.2f×", currentMult), color = glowCol, fontSize = 52.sp, fontWeight = FontWeight.Black, fontFamily = FontFamily.Monospace)
            if (crashed || wonLock) {
                Text(grade, color = glowCol, fontSize = 11.sp, fontWeight = FontWeight.Black, fontFamily = FontFamily.Monospace, letterSpacing = 2.4.sp)
            }
        }

        Column(modifier = Modifier.fillMaxSize().padding(horizontal = 26.dp, vertical = 78.dp), verticalArrangement = Arrangement.Center) {
            SetupWord("Your sound expanded", t.toFloat(), 0f, 340f)
            Spacer(Modifier.height(10.dp))
            Text("${stats.discoveryPct}%", color = glowCol, fontSize = 78.sp, fontWeight = FontWeight.Black)
            Text("brand new tracks discovered", color = Color.White.copy(alpha = 0.86f), fontSize = 19.sp, fontWeight = FontWeight.SemiBold)
            Text("%,d songs across %,d artists".format(stats.uniqueTracks, stats.uniqueArtists), color = Color.White.copy(alpha = 0.65f), fontSize = 14.sp)
            Spacer(Modifier.height(28.dp))
            if (!crashed && !wonLock) {
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(glowCol)
                        .padding(horizontal = 22.dp, vertical = 11.dp),
                ) {
                    Text(
                        "TAP TO LOCK IN",
                        color = Color.Black,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Black,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 1.6.sp,
                    )
                }
            }
        }

        if (crashed && t < crashMs + 340.0) {
            Box(modifier = Modifier.fillMaxSize().background(glowCol.copy(alpha = 0.22f * (1f - ((t - crashMs) / 340.0).toFloat()))))
        }
    }
}

// ── 11 / 11: Interactive BCPinata3D (tap early to smash!) + Oxblood Liquid-Glass Summary ──
@Composable
fun SlideSummary(stats: RealListeningStats, ms: Double, manualBurstAtMs: Double? = null) {
    val t = ms
    val burstMs = manualBurstAtMs ?: 1050.0
    val isBurst = t >= burstMs
    val elapsed = ((t - burstMs) / 1000.0).coerceAtLeast(0.0).toFloat()
    val swing = sin(t / 135.0).toFloat() * (12f + (t / burstMs).toFloat().coerceIn(0f, 1f) * 18f)
    val swell = 1f + (t / burstMs).toFloat().coerceIn(0f, 1f).pow(2f) * 0.28f

    Box(modifier = Modifier.fillMaxSize()) {
        // Pre-burst swinging metallic diamond '26 piñata
        if (!isBurst) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 78.dp).graphicsLayer {
                    rotationZ = swing
                },
            ) {
                Box(modifier = Modifier.width(2.dp).height(72.dp).background(Color.White.copy(alpha = 0.45f)))
                Box(contentAlignment = Alignment.Center) {
                    Box(
                        modifier = Modifier.size(104.dp).scale(swell).rotate(45f)
                            .clip(RoundedCornerShape(22.dp))
                            .background(Brush.linearGradient(listOf(Color(0xFFFCD17A), Color(0xFFF5759E), Color(0xFF6BB8FA)))),
                    )
                    Text("’26", color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Black)
                }
            }
        }

        // 3D Piñata Explosion: 42 BIG popping music notes + soft bokeh sparks + 6 tumbling REAL album covers!
        if (isBurst && elapsed < 2.3f) {
            val fade = (1f - (elapsed / 2.3f).pow(1.7f)).coerceIn(0f, 1f)
            val glyphs = remember { arrayOf("♪", "♫", "♩", "♬") }
            val paint = remember {
                android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
                    textAlign = android.graphics.Paint.Align.CENTER
                    typeface = android.graphics.Typeface.DEFAULT_BOLD
                }
            }
            Canvas(modifier = Modifier.fillMaxSize()) {
                val cx = size.width / 2f; val cy = size.height * 0.36f
                for (i in 0 until 42) {
                    val ang = pseudo(i * 11 + 5) * 2.0 * PI
                    val spd = (200.0 + pseudo(i * 11 + 7) * 440.0).toFloat()
                    val drag = 1f - exp(-elapsed * 2.1f)
                    val x = cx + cos(ang).toFloat() * spd * drag
                    val y = cy + sin(ang).toFloat() * spd * drag * 0.78f + 410f * elapsed * elapsed - 170f * elapsed
                    if (i % 3 == 0) {
                        drawCircle(Tungsten.copy(alpha = fade * 0.8f), radius = (10f * fade).coerceAtLeast(2f), center = Offset(x, y))
                    } else {
                        paint.color = android.graphics.Color.argb((fade * 255).toInt(), 255, if (i % 2 == 0) 222 else 255, if (i % 2 == 0) 145 else 255)
                        paint.textSize = (38f + pseudo(i * 5 + 2).toFloat() * 26f) * (0.85f + 0.3f * fade)
                        drawContext.canvas.nativeCanvas.drawText(glyphs[i % glyphs.size], x, y, paint)
                    }
                }
            }
            // 6 Tumbling mini REAL album covers bursting out of the piñata!
            val miniList = stats.topTracks.take(6)
            miniList.forEachIndexed { i, tr ->
                val ang = i * (2.0 * PI / miniList.size.coerceAtLeast(1)) + 0.35
                val spd = 115f + (i % 2) * 38f
                val drag = 1f - exp(-elapsed * 2.0f)
                val xDp = cos(ang).toFloat() * spd * drag
                val yDp = sin(ang).toFloat() * spd * drag * 0.72f + 130f * elapsed * elapsed - 85f * elapsed
                CoverArt(
                    bitmap = stats.coverForUrl(tr.artworkUrl, i),
                    modifier = Modifier
                        .align(Alignment.Center)
                        .size(44.dp)
                        .graphicsLayer {
                            translationX = xDp * density
                            translationY = (yDp - 64f) * density
                            rotationZ = elapsed * (if (i % 2 == 0) 340f else -340f)
                            alpha = fade
                        }
                        .clip(RoundedCornerShape(8.dp))
                        .border(1.dp, Color.White.copy(alpha = 0.65f), RoundedCornerShape(8.dp)),
                )
            }
        }

        val nyEnter = easeOutBack(((t - burstMs - 520.0) / 680.0).toFloat().coerceIn(0f, 1f))
        val nyBreathe = 1f + sin(t / 700.0).toFloat() * 0.025f

        Column(
            modifier = Modifier.fillMaxSize().padding(horizontal = 22.dp).padding(top = 90.dp, bottom = 34.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            // Header + Hero #1 cover
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                Column(modifier = Modifier.weight(1f)) {
                    Text("MOOZIAC · ${stats.spanLabel}", color = Gold, fontSize = 10.5.sp, fontWeight = FontWeight.Bold, letterSpacing = 2.4.sp)
                    Text("Replay ’26", color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Black, letterSpacing = (-1.4).sp)
                    Text("Your year in sound", color = Color.White.copy(alpha = 0.74f), fontSize = 13.sp)
                }
                CoverArt(
                    bitmap = stats.coverForUrl(stats.topTracks.firstOrNull()?.artworkUrl, 0),
                    modifier = Modifier
                        .size(80.dp)
                        .clip(RoundedCornerShape(16.dp))
                        .border(1.8.dp, Tungsten.copy(alpha = 0.85f), RoundedCornerShape(16.dp)),
                )
            }

            // Full-width Stats Strip
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(Color.Black.copy(alpha = 0.44f))
                    .border(1.dp, Gold.copy(alpha = 0.28f), RoundedCornerShape(18.dp))
                    .padding(vertical = 12.dp, horizontal = 18.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                FooterStat("MINUTES", "%,d".format(stats.totalMinutes), Tungsten)
                FooterStat("PLAYS", "%,d".format(stats.totalPlays), Color.White)
                FooterStat("STREAK", "${stats.streakDays}d", Gold)
            }

            // Frosted 2-Column Top Artists + Top Songs Showcase Card
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(22.dp))
                    .background(Color.Black.copy(alpha = 0.46f))
                    .border(1.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(22.dp))
                    .padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("TOP ARTISTS", color = Gold, fontSize = 10.sp, fontWeight = FontWeight.Black, letterSpacing = 1.8.sp)
                    stats.topArtists.forEachIndexed { idx, a ->
                        val p = easeOutCubic(((t - burstMs - 220.0 - idx * 75.0) / 360.0).toFloat().coerceIn(0f, 1f))
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.alpha(p)) {
                            ArtistAvatar(a, stats, idx, Modifier.size(30.dp).clip(CircleShape))
                            Text("${a.rank}. ${a.name}", color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("TOP SONGS", color = Gold, fontSize = 10.sp, fontWeight = FontWeight.Black, letterSpacing = 1.8.sp)
                    stats.topTracks.take(5).forEachIndexed { idx, s ->
                        val p = easeOutCubic(((t - burstMs - 340.0 - idx * 75.0) / 360.0).toFloat().coerceIn(0f, 1f))
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.alpha(p)) {
                            CoverArt(stats.coverForUrl(s.artworkUrl, idx), Modifier.size(30.dp).clip(RoundedCornerShape(7.dp)))
                            Text("${s.rank}. ${s.title}", color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }

            // GRAND HAPPY NEW YEAR 2027 MOTION FINALE BANNER!
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .graphicsLayer {
                        val s = (0.86f + 0.14f * nyEnter) * nyBreathe
                        scaleX = s; scaleY = s
                        alpha = nyEnter.coerceIn(0f, 1f)
                    }
                    .clip(RoundedCornerShape(22.dp))
                    .background(Brush.linearGradient(listOf(Color(0xFF4A1822), Color(0xFF6B3C1B), Color(0xFF2B1228))))
                    .border(1.5.dp, Brush.horizontalGradient(listOf(Gold, Tungsten, Gold)), RoundedCornerShape(22.dp))
                    .padding(vertical = 18.dp, horizontal = 18.dp),
                contentAlignment = Alignment.Center,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        "✦  HAPPY NEW YEAR 2027  ✦",
                        color = Tungsten,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Black,
                        letterSpacing = 1.6.sp,
                        textAlign = TextAlign.Center,
                    )
                    Text(
                        "Here’s to another year of loud nights & unforgettable music.",
                        color = Color.White.copy(alpha = 0.82f),
                        fontSize = 11.5.sp,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }
    }
}

@Composable
private fun SetupWord(text: String, t: Float, startMs: Float, durMs: Float) {
    val p = easeOutBack(((t - startMs) / durMs).coerceIn(0f, 1f))
    Text(
        text,
        color = Color.White.copy(alpha = 0.92f),
        fontSize = 26.sp,
        fontWeight = FontWeight.SemiBold,
        modifier = Modifier.graphicsLayer {
            translationY = lerp(26f, 0f, p.coerceIn(0f, 1.2f))
            alpha = p.coerceIn(0f, 1f)
        },
    )
}

private val confettiSeeds = run {
    val rng = Random(42)
    List(44) { Triple((rng.nextFloat() - 0.5f) * 2.4f, -0.7f - rng.nextFloat() * 1.5f, rng.nextFloat()) }
}

/** High-volume popping music note burst (replaces all square confetti!). */
@Composable
private fun ConfettiBurst(t: Float, startMs: Float, accent: Color) {
    val dt = (t - startMs) / 1000f
    if (dt < 0f || dt > 2.3f) return
    val glyphs = remember { arrayOf("♪", "♫", "♩", "♬") }
    val paint = remember {
        android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            textAlign = android.graphics.Paint.Align.CENTER
            typeface = android.graphics.Typeface.DEFAULT_BOLD
        }
    }
    Canvas(modifier = Modifier.fillMaxSize()) {
        val cx = size.width / 2f; val cy = size.height * 0.38f
        confettiSeeds.forEachIndexed { idx, (vx, vy, rnd) ->
            val x = cx + vx * size.width * 0.48f * dt
            val y = cy + vy * size.height * 0.28f * dt + 390f * dt * dt
            val alpha = (1f - (dt / 2.3f).pow(1.6f)).coerceIn(0f, 1f)
            if (idx % 4 == 0) {
                drawCircle(
                    color = (if (idx % 8 == 0) Color.White else accent).copy(alpha = alpha * 0.85f),
                    radius = (11f * (0.5f + 0.5f * alpha)).coerceAtLeast(2f),
                    center = Offset(x, y),
                )
            } else {
                paint.color = if (idx % 3 == 0) {
                    android.graphics.Color.argb((alpha * 255).toInt(), 255, 255, 255)
                } else {
                    android.graphics.Color.argb((alpha * 255).toInt(), 255, 218, 145)
                }
                paint.textSize = (36f + rnd * 28f) * (0.88f + 0.28f * alpha)
                drawContext.canvas.nativeCanvas.drawText(glyphs[idx % glyphs.size], x, y, paint)
            }
        }
    }
}
