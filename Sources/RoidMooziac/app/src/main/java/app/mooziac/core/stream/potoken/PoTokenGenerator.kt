package app.mooziac.core.stream.potoken

import android.content.Context
import android.webkit.CookieManager
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import okhttp3.OkHttpClient
import timber.log.Timber

class PoTokenGenerator(
    private val context: Context,
    private val httpClient: OkHttpClient? = null,
) {
    private val TAG = "PoTokenGenerator"

    private val webViewSupported by lazy { runCatching { CookieManager.getInstance() }.isSuccess }
    private var webViewBadImpl = false

    private val webPoTokenGenLock = Mutex()
    private var webPoTokenSessionId: String? = null
    private var webPoTokenStreamingPot: String? = null
    private var webPoTokenGenerator: PoTokenMinter? = null

    suspend fun getWebClientPoToken(videoId: String, sessionId: String): PoTokenResult? {
        if (!webViewSupported || webViewBadImpl) {
            Timber.tag(TAG).d("WebView unavailable: supported=%s, badImpl=%s", webViewSupported, webViewBadImpl)
            return null
        }

        return try {
            withTimeout(POTOKEN_TIMEOUT_MS) {
                getWebClientPoToken(videoId, sessionId, forceRecreate = false)
            }
        } catch (e: TimeoutCancellationException) {
            Timber.tag(TAG).w("PoToken generation timed out after %dms", POTOKEN_TIMEOUT_MS)
            clearGenerator()
            null
        } catch (e: CancellationException) {
            throw e
        } catch (e: BadWebViewException) {
            Timber.tag(TAG).e(e, "WebView unusable for PoToken")
            webViewBadImpl = true
            clearGenerator()
            null
        } catch (e: Exception) {
            Timber.tag(TAG).w(e, "PoToken generation failed: %s", e.message)
            null
        }
    }

    suspend fun clearGenerator() {
        webPoTokenGenLock.withLock {
            runCatching { webPoTokenGenerator?.close() }
            webPoTokenGenerator = null
            webPoTokenStreamingPot = null
            webPoTokenSessionId = null
        }
    }

    private suspend fun getWebClientPoToken(
        videoId: String,
        sessionId: String,
        forceRecreate: Boolean,
    ): PoTokenResult {
        val (poTokenGenerator, streamingPot, hasBeenRecreated) = webPoTokenGenLock.withLock {
            val shouldRecreate =
                forceRecreate ||
                    webPoTokenGenerator == null ||
                    webPoTokenGenerator!!.isExpired ||
                    webPoTokenGenerator!!.isDead ||
                    webPoTokenSessionId != sessionId

            if (shouldRecreate) {
                Timber.tag(TAG).d("Creating new PoTokenWebView (forceRecreate=%s)", forceRecreate)
                runCatching { webPoTokenGenerator?.close() }
                webPoTokenGenerator = null
                webPoTokenStreamingPot = null
                webPoTokenSessionId = null

                val newGenerator = PoTokenWebView.getNewPoTokenGenerator(context, httpClient)
                val newStreamingPot = try {
                    newGenerator.generatePoToken(sessionId)
                } catch (t: Throwable) {
                    runCatching { newGenerator.close() }
                    throw t
                }

                webPoTokenGenerator = newGenerator
                webPoTokenStreamingPot = newStreamingPot
                webPoTokenSessionId = sessionId
                Timber.tag(TAG).d("Streaming PoToken minted (%d chars)", newStreamingPot.length)
            }
            Triple(webPoTokenGenerator!!, webPoTokenStreamingPot!!, shouldRecreate)
        }

        val playerPot = try {
            poTokenGenerator.generatePoToken(videoId)
        } catch (throwable: Throwable) {
            if (hasBeenRecreated) {
                throw throwable
            }
            Timber.tag(TAG).w(throwable, "PoToken mint failed; recreating WebView")
            return getWebClientPoToken(videoId = videoId, sessionId = sessionId, forceRecreate = true)
        }

        Timber.tag(TAG).d(
            "PoToken ready: player=%s..., streaming=%s...",
            playerPot.take(16),
            streamingPot.take(16),
        )
        return PoTokenResult(
            playerRequestPoToken = playerPot,
            streamingDataPoToken = streamingPot,
        )
    }

    private companion object {
        const val POTOKEN_TIMEOUT_MS = 8_000L
    }
}
