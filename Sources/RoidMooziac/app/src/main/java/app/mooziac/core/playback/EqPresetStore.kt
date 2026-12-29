package app.mooziac.core.playback

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** One equalizer + audio-effects profile saved by the user (10-band EQ, preamp, & full DSP state). */
data class EqPreset(
    val name: String,
    val gains: List<Float>,
    val preampDb: Float,
    val spatialEnabled: Boolean = false,
    val spatialWidth: Float = 0.45f,
    val bassBoostDb: Float = 0f,
    val reverbMix: Float = 0f,
    val muffleAmount: Float = 0f,
    val eightDEnabled: Boolean = false,
    val eightDSpeed: Float = 0.35f,
    val playbackSpeed: Float = 1f,
    val pitchShiftSemitones: Float = 0f,
    val linkPitchToSpeed: Boolean = false,
)

/** Saves the user's own equalizer + audio effects presets on the device. */
object EqPresetStore {
    private const val PREFS = "equalizer_presets"
    private const val KEY = "list"
    private const val MAX_NAME = 24

    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun load(c: Context): List<EqPreset> {
        val raw = prefs(c).getString(KEY, null) ?: return emptyList()
        return runCatching {
            val array = JSONArray(raw)
            (0 until array.length()).mapNotNull { index ->
                val item = array.getJSONObject(index)
                val gains = item.getJSONArray("g")
                if (gains.length() != EqSettings.BANDS) return@mapNotNull null
                EqPreset(
                    name = item.getString("n"),
                    gains = List(EqSettings.BANDS) { gains.getDouble(it).toFloat() },
                    preampDb = item.optDouble("p", 0.0).toFloat(),
                    spatialEnabled = item.optBoolean("spOn", false),
                    spatialWidth = item.optDouble("spW", 0.45).toFloat().coerceIn(0f, 1f),
                    bassBoostDb = item.optDouble("bb", 0.0).toFloat().coerceIn(0f, 12f),
                    reverbMix = item.optDouble("rv", 0.0).toFloat().coerceIn(0f, 1f),
                    muffleAmount = item.optDouble("mf", 0.0).toFloat().coerceIn(0f, 1f),
                    eightDEnabled = item.optBoolean("8dOn", false),
                    eightDSpeed = item.optDouble("8dSp", 0.35).toFloat().coerceIn(0.1f, 1.2f),
                    playbackSpeed = item.optDouble("spd", 1.0).toFloat().coerceIn(0.5f, 2f),
                    pitchShiftSemitones = item.optDouble("pt", 0.0).toFloat().coerceIn(-12f, 12f),
                    linkPitchToSpeed = item.optBoolean("lp", false),
                )
            }
        }.getOrDefault(emptyList())
    }

    /** Adds the preset (full EQ + effects), or replaces one with the same name. Returns the new list. */
    fun save(c: Context, preset: EqPreset): List<EqPreset> {
        val clean = preset.name.trim().take(MAX_NAME)
        if (clean.isEmpty() || preset.gains.size != EqSettings.BANDS) return load(c)
        val updated = load(c).filterNot { it.name.equals(clean, ignoreCase = true) } +
            preset.copy(name = clean, gains = preset.gains.toList())
        write(c, updated)
        return updated
    }

    fun save(c: Context, name: String, gains: List<Float>, preampDb: Float): List<EqPreset> =
        save(c, EqPreset(name, gains, preampDb))

    fun delete(c: Context, name: String): List<EqPreset> {
        val updated = load(c).filterNot { it.name == name }
        write(c, updated)
        return updated
    }

    private fun write(c: Context, list: List<EqPreset>) {
        val array = JSONArray()
        list.forEach { preset ->
            array.put(
                JSONObject()
                    .put("n", preset.name)
                    .put("p", preset.preampDb.toDouble())
                    .put("g", JSONArray(preset.gains.map { it.toDouble() }))
                    .put("spOn", preset.spatialEnabled)
                    .put("spW", preset.spatialWidth.toDouble())
                    .put("bb", preset.bassBoostDb.toDouble())
                    .put("rv", preset.reverbMix.toDouble())
                    .put("mf", preset.muffleAmount.toDouble())
                    .put("8dOn", preset.eightDEnabled)
                    .put("8dSp", preset.eightDSpeed.toDouble())
                    .put("spd", preset.playbackSpeed.toDouble())
                    .put("pt", preset.pitchShiftSemitones.toDouble())
                    .put("lp", preset.linkPitchToSpeed),
            )
        }
        prefs(c).edit().putString(KEY, array.toString()).apply()
    }
}
