package app.mooziac.core.playback

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** One equalizer curve the user saved: 10 band gains plus the preamp level. */
data class EqPreset(val name: String, val gains: List<Float>, val preampDb: Float)

/** Saves the user's own equalizer presets on the device. */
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
                )
            }
        }.getOrDefault(emptyList())
    }

    /** Adds the preset, or replaces one with the same name. Returns the new list. */
    fun save(c: Context, name: String, gains: List<Float>, preampDb: Float): List<EqPreset> {
        val clean = name.trim().take(MAX_NAME)
        if (clean.isEmpty() || gains.size != EqSettings.BANDS) return load(c)
        val updated = load(c).filterNot { it.name.equals(clean, ignoreCase = true) } +
            EqPreset(clean, gains.toList(), preampDb)
        write(c, updated)
        return updated
    }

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
                    .put("g", JSONArray(preset.gains.map { it.toDouble() })),
            )
        }
        prefs(c).edit().putString(KEY, array.toString()).apply()
    }
}
