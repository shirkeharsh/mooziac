package app.mooziac.ui.theme

import android.content.Context
import android.graphics.Typeface
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import app.mooziac.core.data.AppFont
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request

/** Files are retained across launches. Only the picker or a previously selected family loads a font. */
class AppFontStore(context: Context, private val client: OkHttpClient) {
    private val root = File(context.filesDir, "app-fonts")
    private val locks = AppFont.entries.associateWith { Mutex() }
    private val families = ConcurrentHashMap<AppFont, FontFamily>()

    // null lets Inter use its separate text and display cuts.
    fun cached(font: AppFont): FontFamily? = when (font) {
        AppFont.INTER -> null
        AppFont.SYSTEM -> FontFamily.Default
        else -> families[font]
    }

    suspend fun load(font: AppFont): FontFamily? {
        if (font == AppFont.INTER) return null
        cached(font)?.let { return it }
        return withContext(Dispatchers.IO) {
            locks.getValue(font).withLock {
                cached(font) ?: try {
                    readFamily(font).also { families[font] = it }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    null
                }
            }
        }
    }

    @OptIn(ExperimentalTextApi::class)
    private fun readFamily(font: AppFont): FontFamily {
        val weights = listOf("Regular", "Medium", "SemiBold", "Bold", "ExtraBold")
        val variable = if (font == AppFont.POPPINS) null else file(font, "${font.title}[wght].ttf")
        return FontFamily(weights.mapIndexed { index, name ->
            val weight = FontWeight(400 + 100 * index)
            if (variable == null) Font(file(font, "Poppins-$name.ttf"), weight)
            else Font(variable, weight, variationSettings = FontVariation.Settings(FontVariation.weight(weight.weight)))
        })
    }

    private fun file(font: AppFont, name: String): File {
        val target = File(root, name)
        if (target.isFile && target.length() > 0) return target
        root.mkdirs()
        val temp = File.createTempFile("face", ".tmp", root)
        try {
            val path = "ofl/${font.id}/" + name.replace("[", "%5B").replace("]", "%5D")
            for (base in listOf("https://raw.githubusercontent.com/google/fonts/main/", "https://cdn.jsdelivr.net/gh/google/fonts@main/")) {
                try {
                    client.newCall(Request.Builder().url(base + path).build()).execute().use { response ->
                        if (!response.isSuccessful) throw IOException("Font unavailable")
                        response.body.byteStream().use { input ->
                            temp.outputStream().use { out ->
                                val buffer = ByteArray(16 * 1024)
                                var size = 0
                                while (true) {
                                    val count = input.read(buffer)
                                    if (count < 0) break
                                    size += count
                                    if (size > 4 * 1024 * 1024) throw IOException("Oversized font")
                                    out.write(buffer, 0, count)
                                }
                            }
                        }
                    }
                    if (Typeface.Builder(temp).build() == null || !temp.renameTo(target)) throw IOException("Invalid font")
                    return target
                } catch (_: IOException) {
                    // A second host is available when the primary CDN is unreachable.
                }
            }
            throw IOException("Could not load ${font.title}")
        } finally {
            temp.delete()
        }
    }
}
