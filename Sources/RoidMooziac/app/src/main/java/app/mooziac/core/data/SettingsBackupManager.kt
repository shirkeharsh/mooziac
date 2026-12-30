package app.mooziac.core.data

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

/**
 * Versioned JSON backup/restore helper for non-secret Mooziac preferences and excluded items.
 * Never exports cookies, tokens, or encrypted auth keys.
 */
object SettingsBackupManager {
    data class BackupPayload(
        val schemaVersion: Int,
        val exportedAtIso: String,
        val excludedSongIds: Set<String>,
        val excludedArtists: Set<String>,
        val preferences: Map<String, String>,
    )

    private val blockedFragments = listOf("token", "cookie", "secret", "password", "auth", "sapisid")

    fun isBlockedSecretKey(key: String): Boolean {
        val lower = key.lowercase()
        return blockedFragments.any { lower.contains(it) }
    }

    fun isExcluded(
        videoId: String,
        artist: String,
        excludedIds: Set<String>,
        excludedArtists: Set<String>,
    ): Boolean {
        if (videoId in excludedIds) return true
        val lowerArtist = artist.lowercase()
        return excludedArtists.any { it.isNotBlank() && lowerArtist.contains(it.lowercase()) }
    }

    fun exportJson(
        preferences: Map<String, String>,
        excludedSongIds: Set<String>,
        excludedArtists: Set<String>,
    ): String {
        val safePrefs = JSONObject()
        preferences.forEach { (k, v) ->
            if (!isBlockedSecretKey(k)) safePrefs.put(k, v)
        }
        return JSONObject()
            .put("schemaVersion", 1)
            .put("exportedAtIso", Instant.now().toString())
            .put("excludedSongIds", JSONArray(excludedSongIds.sorted()))
            .put("excludedArtists", JSONArray(excludedArtists.sorted()))
            .put("preferences", safePrefs)
            .toString(2)
    }

    fun importJson(raw: String): BackupPayload {
        val obj = JSONObject(raw)
        val songIds = buildSet {
            val arr = obj.optJSONArray("excludedSongIds") ?: return@buildSet
            for (i in 0 until arr.length()) arr.optString(i).takeIf { it.isNotBlank() }?.let(::add)
        }
        val artists = buildSet {
            val arr = obj.optJSONArray("excludedArtists") ?: return@buildSet
            for (i in 0 until arr.length()) arr.optString(i).takeIf { it.isNotBlank() }?.let(::add)
        }
        val prefs = buildMap {
            val p = obj.optJSONObject("preferences") ?: return@buildMap
            val keys = p.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                if (!isBlockedSecretKey(key)) put(key, p.optString(key))
            }
        }
        return BackupPayload(
            schemaVersion = obj.optInt("schemaVersion", 1),
            exportedAtIso = obj.optString("exportedAtIso"),
            excludedSongIds = songIds,
            excludedArtists = artists,
            preferences = prefs,
        )
    }
}
