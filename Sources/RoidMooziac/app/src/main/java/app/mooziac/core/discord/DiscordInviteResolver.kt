package app.mooziac.core.discord

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit

/**
 * Fetches the live Discord invite link from GitHub README.md (with built-in fallback)
 * so an expired invite only needs to be updated once in README.md.
 */
object DiscordInviteResolver {
    private const val README_RAW_URL = "https://raw.githubusercontent.com/shirkeharsh/mooziac/main/README.md"
    const val FALLBACK_INVITE_URL = "https://discord.gg/hUYKMwc6pr"

    private val inviteRegex = Regex("""https://(?:discord\.gg|discord\.com/invite)/[A-Za-z0-9_-]+""")
    private val defaultClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(5, TimeUnit.SECONDS)
            .build()
    }

    @Volatile
    private var cachedUrl: String? = null

    suspend fun getInviteUrl(client: OkHttpClient? = null): String {
        cachedUrl?.let { return it }
        return withContext(Dispatchers.IO) {
            runCatching {
                val req = Request.Builder()
                    .url(README_RAW_URL)
                    .header("User-Agent", "Mooziac-Android")
                    .build()
                (client ?: defaultClient).newCall(req).execute().use { res ->
                    if (!res.isSuccessful) return@runCatching null
                    val body = res.body?.string().orEmpty()
                    inviteRegex.find(body)?.value
                }
            }.getOrNull()?.also { cachedUrl = it } ?: FALLBACK_INVITE_URL
        }
    }

    suspend fun openInvite(context: Context, client: OkHttpClient? = null) {
        val url = getInviteUrl(client)
        withContext(Dispatchers.Main) {
            runCatching {
                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
            }.onFailure {
                Toast.makeText(context, "Couldn’t open Discord invite", Toast.LENGTH_SHORT).show()
            }
        }
    }
}
