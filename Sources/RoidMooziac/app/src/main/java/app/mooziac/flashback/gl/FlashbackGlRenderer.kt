package app.mooziac.flashback.gl

import android.opengl.GLES30
import android.opengl.GLSurfaceView
import android.opengl.Matrix
import app.mooziac.flashback.FlashbackScript
import app.mooziac.flashback.RealListeningStats
import app.mooziac.flashback.lerp
import java.nio.FloatBuffer
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.pow
import kotlin.math.sin

/**
 * True OpenGL ES 3.0 3D engine for Scenes 1 & 3 (0 MB extra deps, locked 120 FPS):
 *
 *  - Mode 0 (Slide 1 — Marvel Flashback Title Screen):
 *      Unified 3D camera racing down a full-bright, seamless corridor of flipping real album
 *      artwork walls (ZERO dark spotlight, ZERO vignette cap!). Pages whip past the lens
 *      with real 3D perspective & acceleration right into the 180ms silent cut.
 *
 *  - Mode 1 (Slide 3 — Piano Road Through Wall Street):
 *      ONE unified 3D camera matrix driving BOTH:
 *        (a) The ROAD: continuous 3D grand piano keyboard (lit ivory + glossy obsidian keys)
 *            physically depressing with golden emissive glow as the drone flies straight over it!
 *        (b) The LEFT & RIGHT WALLS: towering, seamlessly merged skyscraper billboard facades
 *            tiled with real album covers rising straight out of the road edges like Times Square / Wall Street!
 */
class FlashbackGlRenderer(
    private val script: FlashbackScript,
    private val stats: RealListeningStats,
) : GLSurfaceView.Renderer {

    @Volatile var mode: Int = 0 // 0 = Marvel tunnel, 1 = Piano street
    @Volatile var slideMs: Double = 0.0

    private var texProgram = 0
    private var litProgram = 0

    // Tex shader uniforms/attrs
    private var tLocMvp = 0
    private var tLocTex = 0
    private var tLocAlpha = 0
    private var tLocFog = 0
    private var tLocFogCol = 0
    private var tLocBlur = 0
    private var tLocFeather = 0

    // Lit box shader uniforms/attrs
    private var lLocMvp = 0
    private var lLocModel = 0
    private var lLocBaseCol = 0
    private var lLocEmissive = 0
    private var lLocFog = 0
    private var lLocFogCol = 0

    private lateinit var quadBuf: FloatBuffer
    private lateinit var cubeBuf: FloatBuffer

    private var bundleTexIds: IntArray = IntArray(0)
    private var trackTexIds: IntArray = IntArray(0)
    private var busiestTexId: Int = 0
    private var aspect = 9f / 16f

    // Reusable matrices (ZERO allocations per frame!)
    private val proj = FloatArray(16)
    private val view = FloatArray(16)
    private val vp = FloatArray(16)
    private val model = FloatArray(16)
    private val mvp = FloatArray(16)

    private val sortedDays: List<Pair<String, Int>> = run {
        val real = stats.dayPlays.entries.sortedBy { it.key }.map { it.key to it.value }
        if (real.size >= 24) real
        else {
            // Pad sparse/fresh history to a full 30-row cinematic piano street leading into the peak day!
            val peak = stats.busiestDayRaw.ifBlank { "peak" } to stats.busiestDayPlays.coerceAtLeast(5)
            val base = ArrayList<Pair<String, Int>>(30)
            val seed = real.ifEmpty { listOf(peak) }
            for (i in 0 until 26) {
                val src = seed[i % seed.size]
                val wave = ((sin(i * 0.72) * 0.5 + 0.5) * maxOf(2, peak.second - 1)).toInt().coerceAtLeast(1)
                base.add("pad-$i" to if (i < seed.size) src.second else wave)
            }
            base.add(peak)
            base.add("after-1" to maxOf(1, peak.second / 2))
            base.add("after-2" to maxOf(1, peak.second / 3))
            base
        }
    }
    private val maxDayPlays: Float = (sortedDays.maxOfOrNull { it.second } ?: 1).toFloat().coerceAtLeast(1f)
    private val peakDayIdx: Int = sortedDays.indexOfFirst { it.first == stats.busiestDayRaw }.let { if (it < 0) (sortedDays.size - 3).coerceAtLeast(0) else it }
    private val blackPattern = setOf(0, 1, 3, 4, 5)

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        GLES30.glEnable(GLES30.GL_DEPTH_TEST)
        GLES30.glEnable(GLES30.GL_BLEND)
        GLES30.glBlendFunc(GLES30.GL_SRC_ALPHA, GLES30.GL_ONE_MINUS_SRC_ALPHA)

        texProgram = GlUtil.compileProgram(TEX_VS, TEX_FS)
        tLocMvp = GLES30.glGetUniformLocation(texProgram, "uMvp")
        tLocTex = GLES30.glGetUniformLocation(texProgram, "uTex")
        tLocAlpha = GLES30.glGetUniformLocation(texProgram, "uAlpha")
        tLocFog = GLES30.glGetUniformLocation(texProgram, "uFogAmt")
        tLocFogCol = GLES30.glGetUniformLocation(texProgram, "uFogColor")
        tLocBlur = GLES30.glGetUniformLocation(texProgram, "uBlur")
        tLocFeather = GLES30.glGetUniformLocation(texProgram, "uFeather")

        litProgram = GlUtil.compileProgram(LIT_VS, LIT_FS)
        lLocMvp = GLES30.glGetUniformLocation(litProgram, "uMvp")
        lLocModel = GLES30.glGetUniformLocation(litProgram, "uModel")
        lLocBaseCol = GLES30.glGetUniformLocation(litProgram, "uBaseColor")
        lLocEmissive = GLES30.glGetUniformLocation(litProgram, "uEmissive")
        lLocFog = GLES30.glGetUniformLocation(litProgram, "uFogAmt")
        lLocFogCol = GLES30.glGetUniformLocation(litProgram, "uFogColor")

        quadBuf = GlUtil.floatBuffer(GlUtil.QUAD_VERTS)
        cubeBuf = GlUtil.floatBuffer(GlUtil.CUBE_VERTS)

        // Upload hi-res 1200x1200 HD top track covers (used for crisp Slide 1 Marvel walls AND Slide 3 Wall Street billboards!)
        val tTex = ArrayList<Int>()
        for (i in stats.topTracks.indices) {
            val bmp = stats.coverForUrl(stats.topTracks[i].artworkUrl, i)
            if (bmp != null) tTex.add(GlUtil.uploadTexture(bmp))
        }
        // Append remaining HD covers for richer variety in the corridor
        for (bmp in stats.allCovers) {
            if (tTex.size >= 12) break
            tTex.add(GlUtil.uploadTexture(bmp))
        }
        trackTexIds = tTex.toIntArray()
        bundleTexIds = if (tTex.isNotEmpty()) tTex.toIntArray() else IntArray(0)

        // Exact busiest-day cover for the IMAX theatre screen finale!
        val bdBmp = stats.coverForUrl(stats.busiestDayArtworkUrl, 0) ?: stats.allCovers.firstOrNull()
        busiestTexId = if (bdBmp != null) GlUtil.uploadTexture(bdBmp) else (tTex.firstOrNull() ?: 0)
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) {
        GLES30.glViewport(0, 0, width, height)
        aspect = width.toFloat() / height.coerceAtLeast(1).toFloat()
        Matrix.perspectiveM(proj, 0, 56f, aspect, 0.1f, 120f)
    }

    override fun onDrawFrame(gl: GL10?) {
        if (mode == 0) drawMarvelFlashback() else drawPianoStreet()
    }

    // ── SCENE 1: True Full-Bright Marvel Comic-Wall Flipping Corridor ──
    private fun drawMarvelFlashback() {
        val ms = slideMs
        val inSilence = script.isSilenceGap(ms)
        val lockMs = script.meta.heroLockTimeMs
        val tDur = script.meta.tunnelDurationMs

        if (inSilence) {
            GLES30.glClearColor(0.01f, 0.012f, 0.018f, 1f)
            GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT or GLES30.GL_DEPTH_BUFFER_BIT)
            return
        }

        GLES30.glClearColor(0.04f, 0.03f, 0.05f, 1f)
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT or GLES30.GL_DEPTH_BUFFER_BIT)

        if (bundleTexIds.isEmpty()) return

        if (ms >= lockMs) {
            // Post-lock: softly blurred full-bleed matching cover field behind crisp 1:1 hero lock card
            val u = ((ms - lockMs) / 600.0).toFloat().coerceIn(0f, 1f)
            Matrix.setLookAtM(view, 0, 0f, 0f, 2.2f, 0f, 0f, 0f, 0f, 1f, 0f)
            Matrix.multiplyMM(vp, 0, proj, 0, view, 0)
            bindTexProgram(fogR = 0.03f, fogG = 0.02f, fogB = 0.04f)
            drawQuad(
                texId = bundleTexIds[0],
                tx = 0f, ty = 0f, tz = -0.2f,
                sx = 5.4f, sy = 5.4f / aspect,
                ry = 0f, rz = 0f,
                alpha = 0.42f * u,
                fogAmt = 0.28f,
                blurAmt = 0.055f,
                featherAmt = 0f,
            )
            return
        }

        // Accelerating camera gliding through crisp 1:1 Marvel comic pages over soft blurred full-bleed color field!
        val normT = (ms / tDur).coerceIn(0.0, 1.0).toFloat()
        val camZ = -(normT * normT * 20f + normT * 9f)
        val bank = sin(normT * PI * 3.0).toFloat() * 5.0f
        val swayX = sin(normT * PI * 4.0).toFloat() * 0.18f
        val swayY = cos(normT * PI * 3.0).toFloat() * 0.10f

        // 1. Ambient softly blurred full-bleed backdrop matching the active flipping cover (zero black bars!)
        val activePageIdx = ((-camZ) / 2.2f).toInt().coerceAtLeast(0) % bundleTexIds.size
        Matrix.setLookAtM(view, 0, 0f, 0f, 2.0f, 0f, 0f, 0f, 0f, 1f, 0f)
        Matrix.multiplyMM(vp, 0, proj, 0, view, 0)
        bindTexProgram(fogR = 0.04f, fogG = 0.03f, fogB = 0.05f)
        GLES30.glDisable(GLES30.GL_DEPTH_TEST)
        drawQuad(
            texId = bundleTexIds[activePageIdx],
            tx = 0f, ty = 0f, tz = -0.5f,
            sx = 4.6f, sy = 4.6f / aspect,
            ry = 0f, rz = 0f,
            alpha = 0.88f,
            fogAmt = 0.18f,
            blurAmt = 0.075f,
            featherAmt = 0f,
        )
        GLES30.glEnable(GLES30.GL_DEPTH_TEST)

        // 2. Real 3D camera with strictly 1:1 uncropped, tack-sharp flipping pages!
        Matrix.setLookAtM(
            view, 0,
            swayX, swayY, camZ + 4.4f,
            swayX * 0.25f, swayY * 0.25f, camZ - 14f,
            sin(bank * PI.toFloat() / 180f), cos(bank * PI.toFloat() / 180f), 0f,
        )
        Matrix.multiplyMM(vp, 0, proj, 0, view, 0)

        val pageSpacing = 2.6f
        val pageCount = 16
        for (i in pageCount - 1 downTo 0) {
            val worldZ = -i * pageSpacing
            val relZ = worldZ - (camZ + 4.4f)
            if (relZ > 0.2f || relZ < -32f) continue

            val texId = bundleTexIds[i % bundleTexIds.size]
            val dist = (-relZ).coerceAtLeast(0f)
            val fog = ((dist - 10f) / 24f).coerceIn(0f, 0.45f)
            val flipP = ((camZ + 4.4f - worldZ) / 4.8f).coerceIn(-1f, 1f)
            val ry = if (i % 2 == 0) flipP * 22f else -flipP * 22f
            val rz = (if (i % 2 == 0) 1f else -1f) * 1.4f

            // Strictly 1:1 companion pages angled gently inward on Left & Right
            drawQuad(
                texId = bundleTexIds[(i + 1) % bundleTexIds.size],
                tx = -2.45f, ty = 0f, tz = worldZ + 0.12f,
                sx = 2.15f, sy = 2.15f,
                ry = 18f, rz = 0f,
                alpha = 0.96f,
                fogAmt = fog * 0.55f,
                blurAmt = 0f,
                featherAmt = 0.025f,
            )
            drawQuad(
                texId = bundleTexIds[(i + 2) % bundleTexIds.size],
                tx = 2.45f, ty = 0f, tz = worldZ + 0.12f,
                sx = 2.15f, sy = 2.15f,
                ry = -18f, rz = 0f,
                alpha = 0.96f,
                fogAmt = fog * 0.55f,
                blurAmt = 0f,
                featherAmt = 0.025f,
            )
            // Primary center 1:1 page — razor sharp 1200x1200 HD, crisp native ratio!
            val fadeNear = if (relZ > -1.8f) ((0.2f - relZ) / 2.0f).coerceIn(0f, 1f) else 1f
            drawQuad(
                texId = texId,
                tx = 0f, ty = 0f, tz = worldZ,
                sx = 2.55f, sy = 2.55f,
                ry = ry, rz = rz,
                alpha = fadeNear,
                fogAmt = fog * 0.35f,
                blurAmt = 0f,
                featherAmt = 0.02f,
            )
        }
    }

    // ── SCENE 3: Clean 3D Piano Road + Crisp True-Color Wall Street Billboards + IMAX Theatre Finale! ──
    private fun drawPianoStreet() {
        val ms = slideMs
        // Continuous non-stop drone glide straight into the glowing November 22 theatre screen!
        val rawDraw = (ms / 3900.0).coerceIn(0.0, 1.0).toFloat()
        val droneP = rawDraw * rawDraw * (3f - 2f * rawDraw)

        // Clean deep cinema night sky (zero yellow wash!)
        GLES30.glClearColor(0.032f, 0.036f, 0.052f, 1f)
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT or GLES30.GL_DEPTH_BUFFER_BIT)

        val totalDays = sortedDays.size.coerceAtLeast(24)
        val roadSpacing = 1.15f
        val targetStopRow = peakDayIdx.coerceIn(18, totalDays - 1)
        val camPos = droneP * targetStopRow
        val endZ = -targetStopRow * roadSpacing - 3.8f
        // Continuous smooth forward push-in even through the final frames (never stops dead!)
        val pushIn = rawDraw * 1.4f
        val eyeZ = -camPos * roadSpacing + (7.8f - pushIn)
        val eyeY = lerp(2.15f + sin(ms / 1400.0).toFloat() * 0.10f, 3.45f, rawDraw)
        val eyeX = sin(ms / 1700.0).toFloat() * 0.30f * (1f - rawDraw * 0.8f)
        val targetZ = endZ

        val fov = 56f
        Matrix.perspectiveM(proj, 0, fov, aspect, 0.1f, 120f)
        Matrix.setLookAtM(view, 0, eyeX, eyeY, eyeZ, eyeX * 0.12f, lerp(1.5f, 3.55f, rawDraw), targetZ, 0f, 1f, 0f)
        Matrix.multiplyMM(vp, 0, proj, 0, view, 0)

        // Neutral cool-dark cinema fog so poster colors stay 100% PURE (no yellow tint!)
        val fogR = 0.035f; val fogG = 0.038f; val fogB = 0.055f
        val roadHalfW = 2.55f
        val keysPerRow = 7
        val keyW = (roadHalfW * 2f) / keysPerRow

        // 1. Draw the CONTINUOUS 3D GRAND PIANO KEYBOARD ROAD (runs cleanly right up to the theatre screen!)
        bindLitProgram(fogR, fogG, fogB)
        val startRow = (targetStopRow + 4).coerceAtMost(sortedDays.lastIndex)
        val endRow = (camPos.toInt() - 6).coerceAtLeast(0)

        for (row in startRow downTo endRow) {
            val z = -row * roadSpacing
            val dist = (-z + eyeZ).coerceAtLeast(0f)
            val fog = ((dist - 16f) / 36f).coerceIn(0f, 0.65f)

            val dayCount = sortedDays.getOrNull(row)?.second ?: 0
            val intensity = (dayCount / maxDayPlays).coerceIn(0f, 1f)
            val isPeak = row == peakDayIdx
            val passDist = kotlin.math.abs(row - camPos)
            val press = ((1.45f - passDist) / 1.45f).coerceIn(0f, 1f) * (0.38f + intensity * 0.62f)
            val hitKey = (row * 3 + (dayCount % 7)) % keysPerRow

            for (k in 0 until keysPerRow) {
                val x = -roadHalfW + (k + 0.5f) * keyW
                val active = k == hitKey || (isPeak && k in 2..4)
                val drop = if (active) press * 0.28f else 0f

                if (isPeak && active) {
                    drawBox(x, -drop, z, keyW - 0.05f, 0.30f, roadSpacing - 0.06f,
                        1.0f, 0.90f, 0.65f, 0.72f, 0.48f, 0.18f, fog)
                } else if (active && press > 0.10f) {
                    drawBox(x, -drop, z, keyW - 0.05f, 0.30f, roadSpacing - 0.06f,
                        0.95f, 0.76f, 0.52f, press * 0.48f, press * 0.28f, press * 0.12f, fog)
                } else {
                    drawBox(x, 0f, z, keyW - 0.05f, 0.28f, roadSpacing - 0.06f,
                        0.96f, 0.95f, 0.93f, 0f, 0f, 0f, fog)
                }
            }

            for (k in 0 until keysPerRow - 1) {
                if (k !in blackPattern) continue
                val bx = -roadHalfW + (k + 1.0f) * keyW
                val bActive = (row + k) % 5 == 0 && press > 0.22f
                drawBox(
                    bx,
                    0.22f - (if (bActive) press * 0.15f else 0f),
                    z + 0.1f,
                    keyW * 0.58f, 0.30f, roadSpacing * 0.68f,
                    if (bActive) 0.96f else 0.07f,
                    if (bActive) 0.72f else 0.07f,
                    if (bActive) 0.40f else 0.09f,
                    if (bActive) 0.42f else 0f,
                    if (bActive) 0.22f else 0f,
                    if (bActive) 0.08f else 0f,
                    fog,
                )
            }
        }

        // Sleek dark cinema/theatre screen bezel right at endZ!
        // Matte black theatre screen backing
        drawBox(0f, 3.6f, endZ - 0.25f, 6.1f, 6.1f, 0.18f, 0.05f, 0.05f, 0.07f, 0f, 0f, 0f, 0f)
        // Subtle slim warm-white architectural theatre frame trim
        drawBox(0f, 6.72f, endZ - 0.18f, 6.3f, 0.10f, 0.22f, 0.92f, 0.90f, 0.86f, 0.22f, 0.20f, 0.16f, 0f)
        drawBox(0f, 0.48f, endZ - 0.18f, 6.3f, 0.10f, 0.22f, 0.92f, 0.90f, 0.86f, 0.22f, 0.20f, 0.16f, 0f)
        drawBox(-3.12f, 3.6f, endZ - 0.18f, 0.12f, 6.34f, 0.22f, 0.92f, 0.90f, 0.86f, 0.22f, 0.20f, 0.16f, 0f)
        drawBox( 3.12f, 3.6f, endZ - 0.18f, 0.12f, 6.34f, 0.22f, 0.92f, 0.90f, 0.86f, 0.22f, 0.20f, 0.16f, 0f)

        // 2. Draw CLEAN, UN-TORN, TRUE-COLOR Wall Street 1:1 billboard towers flanking the piano road!
        if (trackTexIds.isNotEmpty()) {
            bindTexProgram(fogR, fogG, fogB)
            val wallTileW = 3.2f
            val wallTileH = 3.2f
            val wallCount = (((targetStopRow * roadSpacing + 6f) / wallTileW).toInt() + 4).coerceAtMost(32)

            for (wIdx in 0 until wallCount) {
                val wz = -wIdx * wallTileW + 2.0f
                if (wz < endZ + 1.2f) continue
                val dist = (-wz + eyeZ).coerceAtLeast(0f)
                if (dist > 48f || dist < -4f) continue
                val fog = ((dist - 22f) / 38f).coerceIn(0f, 0.40f)

                for (tier in 0..1) {
                    val wy = 1.65f + tier * (wallTileH + 0.08f)
                    val lTex = trackTexIds[(wIdx * 2 + tier) % trackTexIds.size]
                    val rTex = trackTexIds[(wIdx * 2 + tier + 1) % trackTexIds.size]

                    drawQuad(
                        texId = lTex,
                        tx = -roadHalfW - 0.14f, ty = wy, tz = wz,
                        sx = wallTileW - 0.06f, sy = wallTileH,
                        ry = 90f, rz = 0f,
                        alpha = 1f,
                        fogAmt = fog,
                    )
                    drawQuad(
                        texId = rTex,
                        tx = roadHalfW + 0.14f, ty = wy, tz = wz,
                        sx = wallTileW - 0.06f, sy = wallTileH,
                        ry = -90f, rz = 0f,
                        alpha = 1f,
                        fogAmt = fog,
                    )
                }
            }

            // CRYSTAL-CLEAR 1:1 THEATRE SCREEN FINALE showing exact busiest-day artwork (ZERO fog, ZERO tint!)
            drawQuad(
                texId = if (busiestTexId != 0) busiestTexId else trackTexIds[0],
                tx = 0f, ty = 3.6f, tz = endZ,
                sx = 5.6f, sy = 5.6f,
                ry = 0f, rz = 0f,
                alpha = 1f,
                fogAmt = 0.0f,
            )
        }
    }

    private fun bindTexProgram(fogR: Float, fogG: Float, fogB: Float) {
        GLES30.glUseProgram(texProgram)
        GLES30.glUniform3f(tLocFogCol, fogR, fogG, fogB)
        GLES30.glUniform1i(tLocTex, 0)
        GLES30.glEnableVertexAttribArray(0)
        GLES30.glEnableVertexAttribArray(1)
        quadBuf.position(0)
        GLES30.glVertexAttribPointer(0, 3, GLES30.GL_FLOAT, false, 20, quadBuf)
        quadBuf.position(3)
        GLES30.glVertexAttribPointer(1, 2, GLES30.GL_FLOAT, false, 20, quadBuf)
    }

    private fun drawQuad(
        texId: Int,
        tx: Float, ty: Float, tz: Float,
        sx: Float, sy: Float,
        ry: Float, rz: Float,
        alpha: Float,
        fogAmt: Float,
        blurAmt: Float = 0f,
        featherAmt: Float = 0f,
    ) {
        Matrix.setIdentityM(model, 0)
        Matrix.translateM(model, 0, tx, ty, tz)
        if (ry != 0f) Matrix.rotateM(model, 0, ry, 0f, 1f, 0f)
        if (rz != 0f) Matrix.rotateM(model, 0, rz, 0f, 0f, 1f)
        Matrix.scaleM(model, 0, sx, sy, 1f)
        Matrix.multiplyMM(mvp, 0, vp, 0, model, 0)

        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, texId)
        GLES30.glUniformMatrix4fv(tLocMvp, 1, false, mvp, 0)
        GLES30.glUniform1f(tLocAlpha, alpha)
        GLES30.glUniform1f(tLocFog, fogAmt)
        GLES30.glUniform1f(tLocBlur, blurAmt)
        GLES30.glUniform1f(tLocFeather, featherAmt)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, 6)
    }

    private fun bindLitProgram(fogR: Float, fogG: Float, fogB: Float) {
        GLES30.glUseProgram(litProgram)
        GLES30.glUniform3f(lLocFogCol, fogR, fogG, fogB)
        GLES30.glEnableVertexAttribArray(0)
        GLES30.glEnableVertexAttribArray(1)
        cubeBuf.position(0)
        GLES30.glVertexAttribPointer(0, 3, GLES30.GL_FLOAT, false, 24, cubeBuf)
        cubeBuf.position(3)
        GLES30.glVertexAttribPointer(1, 3, GLES30.GL_FLOAT, false, 24, cubeBuf)
    }

    private fun drawBox(
        tx: Float, ty: Float, tz: Float, sx: Float, sy: Float, sz: Float,
        br: Float, bg: Float, bb: Float,
        er: Float, eg: Float, eb: Float,
        fogAmt: Float,
    ) {
        Matrix.setIdentityM(model, 0)
        Matrix.translateM(model, 0, tx, ty, tz)
        Matrix.scaleM(model, 0, sx, sy, sz)
        Matrix.multiplyMM(mvp, 0, vp, 0, model, 0)

        GLES30.glUniformMatrix4fv(lLocMvp, 1, false, mvp, 0)
        GLES30.glUniformMatrix4fv(lLocModel, 1, false, model, 0)
        GLES30.glUniform3f(lLocBaseCol, br, bg, bb)
        GLES30.glUniform3f(lLocEmissive, er, eg, eb)
        GLES30.glUniform1f(lLocFog, fogAmt)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, 36)
    }

    companion object {
        private const val TEX_VS = """#version 300 es
            layout(location = 0) in vec3 aPos;
            layout(location = 1) in vec2 aUv;
            uniform mat4 uMvp;
            out vec2 vUv;
            void main() {
                vUv = aUv;
                gl_Position = uMvp * vec4(aPos, 1.0);
            }
        """

        private const val TEX_FS = """#version 300 es
            precision mediump float;
            in vec2 vUv;
            uniform sampler2D uTex;
            uniform float uAlpha;
            uniform float uFogAmt;
            uniform vec3 uFogColor;
            uniform float uBlur;
            uniform float uFeather;
            out vec4 fragColor;
            void main() {
                vec3 texCol;
                if (uBlur > 0.001) {
                    vec3 acc = texture(uTex, vUv).rgb * 0.20;
                    acc += texture(uTex, vUv + vec2(uBlur, 0.0)).rgb * 0.12;
                    acc += texture(uTex, vUv - vec2(uBlur, 0.0)).rgb * 0.12;
                    acc += texture(uTex, vUv + vec2(0.0, uBlur)).rgb * 0.12;
                    acc += texture(uTex, vUv - vec2(0.0, uBlur)).rgb * 0.12;
                    acc += texture(uTex, vUv + vec2(uBlur * 0.72, uBlur * 0.72)).rgb * 0.08;
                    acc += texture(uTex, vUv + vec2(-uBlur * 0.72, uBlur * 0.72)).rgb * 0.08;
                    acc += texture(uTex, vUv + vec2(uBlur * 0.72, -uBlur * 0.72)).rgb * 0.08;
                    acc += texture(uTex, vUv + vec2(-uBlur * 0.72, -uBlur * 0.72)).rgb * 0.08;
                    texCol = acc;
                } else {
                    texCol = texture(uTex, vUv).rgb;
                }
                float edgeMask = 1.0;
                if (uFeather > 0.001) {
                    float ex = smoothstep(0.0, uFeather, min(vUv.x, 1.0 - vUv.x));
                    float ey = smoothstep(0.0, uFeather, min(vUv.y, 1.0 - vUv.y));
                    edgeMask = ex * ey;
                }
                vec3 col = mix(texCol, uFogColor, uFogAmt);
                fragColor = vec4(col, uAlpha * edgeMask);
            }
        """

        private const val LIT_VS = """#version 300 es
            layout(location = 0) in vec3 aPos;
            layout(location = 1) in vec3 aNorm;
            uniform mat4 uMvp;
            uniform mat4 uModel;
            out vec3 vNorm;
            void main() {
                vNorm = mat3(uModel) * aNorm;
                gl_Position = uMvp * vec4(aPos, 1.0);
            }
        """

        private const val LIT_FS = """#version 300 es
            precision mediump float;
            in vec3 vNorm;
            uniform vec3 uBaseColor;
            uniform vec3 uEmissive;
            uniform float uFogAmt;
            uniform vec3 uFogColor;
            out vec4 fragColor;
            void main() {
                vec3 n = normalize(vNorm);
                vec3 lightDir = normalize(vec3(0.32, 0.85, 0.42));
                float diff = max(dot(n, lightDir), 0.0);
                vec3 col = uBaseColor * (0.36 + diff * 0.68) + uEmissive;
                col = mix(col, uFogColor, uFogAmt);
                fragColor = vec4(col, 1.0);
            }
        """
    }
}
