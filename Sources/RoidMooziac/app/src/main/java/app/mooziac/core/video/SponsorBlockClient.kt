package app.mooziac.core.video

import androidx.compose.ui.graphics.Color
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.URLEncoder

data class SponsorSegment(
    val startMs: Long,
    val endMs: Long,
    val category: String,
    val color: Color,
)

class SponsorBlockClient(
    private val http: OkHttpClient,
    private val json: Json,
) {
    suspend fun fetchSegments(videoId: String): List<SponsorSegment> = withContext(Dispatchers.IO) {
        if (videoId.length != 11) return@withContext emptyList()
        val categories = URLEncoder.encode(
            """["sponsor","intro","outro","selfpromo","interaction","music_offtopic"]""",
            "UTF-8",
        )
        val url = "https://sponsor.ajay.app/api/skipSegments?videoID=$videoId&categories=$categories"
        val req = Request.Builder().url(url).build()

        runCatching {
            http.newCall(req).execute().use { res ->
                if (!res.isSuccessful) return@use emptyList()
                val arr = json.parseToJsonElement(res.body?.string().orEmpty()).jsonArray
                arr.mapNotNull { el ->
                    val obj = el.jsonObject
                    val seg = obj["segment"]?.jsonArray ?: return@mapNotNull null
                    val start = seg.getOrNull(0)?.jsonPrimitive?.doubleOrNull ?: return@mapNotNull null
                    val end = seg.getOrNull(1)?.jsonPrimitive?.doubleOrNull ?: return@mapNotNull null
                    val cat = obj["category"]?.jsonPrimitive?.content ?: "sponsor"
                    SponsorSegment(
                        startMs = (start * 1000.0).toLong(),
                        endMs = (end * 1000.0).toLong(),
                        category = cat,
                        color = categoryColor(cat),
                    )
                }
            }
        }.getOrDefault(emptyList())
    }

    private fun categoryColor(category: String): Color = when (category) {
        "sponsor" -> Color(0xFF34C759)
        "intro" -> Color(0xFF00D4FF)
        "outro" -> Color(0xFF5E5CE6)
        "selfpromo" -> Color(0xFFFFD60A)
        "interaction" -> Color(0xFFBF5AF2)
        "music_offtopic" -> Color(0xFFFF9F0A)
        else -> Color(0xFF34C759)
    }
}
