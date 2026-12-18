package app.mooziac.core.stream.sabr

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.webkit.ConsoleMessage
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import app.mooziac.core.stream.cipher.CipherDeobfuscator
import app.mooziac.core.stream.cipher.PlayerJsFetcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import timber.log.Timber
import java.io.File
import kotlin.coroutines.Continuation
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

object EjsNTransformSolver {
    private const val TAG = "MooziacEjsSolver"

    private val createMutex = Mutex()
    private val callMutex = Mutex()

    @Volatile
    private var solverWebView: SolverWebView? = null

    suspend fun warmUp() {
        runCatching { getOrCreateSolver() }
            .onFailure { Timber.tag(TAG).d("EJS solver warm-up skipped: %s", it.message) }
    }

    suspend fun deobfuscateCipherUrl(cipher: String): String? {
        val params = parseQueryParams(cipher)
        val rawSig = params["s"] ?: return null
        val sp = params["sp"] ?: "sig"
        val baseUrl = params["url"] ?: return null

        return withContext(NonCancellable) {
            val solver = getOrCreateSolver() ?: return@withContext null
            if (!solver.sigFunctionAvailable) {
                Timber.tag(TAG).w("EJS sig solver not available")
                return@withContext null
            }

            val decodedSig = runCatching {
                callMutex.withLock {
                    withTimeout(6_000L) { solver.transformSig(rawSig) }
                }
            }.onFailure {
                Timber.tag(TAG).e(it, "EJS sig transform failed: %s", it.message)
            }.getOrNull() ?: return@withContext null

            val sep = if ('?' in baseUrl) '&' else '?'
            val sigUrl = "$baseUrl${sep}$sp=${Uri.encode(decodedSig)}"
            transformNParamInUrl(sigUrl)
        }
    }

    suspend fun transformNParamInUrl(url: String): String {
        val nMatch = Regex("[?&]n=([^&]+)").find(url)
        if (nMatch == null) {
            return url
        }
        val nValue = Uri.decode(nMatch.groupValues[1])

        return withContext(NonCancellable) {
            val solver = getOrCreateSolver() ?: return@withContext url
            if (!solver.nFunctionAvailable) {
                Timber.tag(TAG).e("EJS n-solver not available")
                return@withContext url
            }

            try {
                val transformed = callMutex.withLock {
                    withTimeout(6_000L) { solver.transformN(nValue) }
                }
                Timber.tag(TAG).d("N-param transformed: %s -> %s", nValue, transformed)
                url.replaceFirst(
                    Regex("([?&])n=[^&]+"),
                    "$1n=${Uri.encode(transformed)}",
                )
            } catch (e: Exception) {
                Timber.tag(TAG).e(e, "EJS n-transform failed: %s", e.message)
                url
            }
        }
    }

    private suspend fun getOrCreateSolver(): SolverWebView? {
        solverWebView?.let { return it }
        return createMutex.withLock {
            solverWebView?.let { return@withLock it }
            val result = PlayerJsFetcher.getPlayerJs(forceRefresh = false)
            if (result == null) {
                Timber.tag(TAG).e("Failed to get player JS for EJS solver")
                return@withLock null
            }
            val (playerJs, hash) = result
            Timber.tag(TAG).d("Creating EJS solver (player hash=%s, %d chars)", hash, playerJs.length)

            try {
                val sv = withTimeout(20_000L) {
                    SolverWebView.create(CipherDeobfuscator.appContext, playerJs)
                }
                solverWebView = sv
                sv
            } catch (e: Exception) {
                Timber.tag(TAG).e(e, "Failed to create EJS solver: %s", e.message)
                null
            }
        }
    }

    suspend fun close() {
        withContext(Dispatchers.Main) {
            solverWebView?.close()
        }
        solverWebView = null
    }

    private fun parseQueryParams(query: String): Map<String, String> {
        val result = mutableMapOf<String, String>()
        for (pair in query.split("&")) {
            val idx = pair.indexOf('=')
            if (idx > 0) {
                val key = Uri.decode(pair.substring(0, idx))
                val value = Uri.decode(pair.substring(idx + 1))
                result[key] = value
            }
        }
        return result
    }

    @SuppressLint("SetJavaScriptEnabled")
    class SolverWebView private constructor(
        context: Context,
        private val playerJs: String,
        private val initContinuation: Continuation<SolverWebView>,
    ) {
        private val webView = WebView(context)
        private var nContinuation: Continuation<String>? = null
        private var sigContinuation: Continuation<String>? = null

        @Volatile
        var nFunctionAvailable: Boolean = false
            private set

        @Volatile
        var sigFunctionAvailable: Boolean = false
            private set

        init {
            val settings = webView.settings
            settings.javaScriptEnabled = true
            settings.allowFileAccess = true
            @Suppress("DEPRECATION")
            settings.allowFileAccessFromFileURLs = true
            settings.blockNetworkLoads = true

            webView.addJavascriptInterface(this, "EjsBridge")

            webView.webChromeClient = object : WebChromeClient() {
                override fun onConsoleMessage(m: ConsoleMessage): Boolean {
                    val msg = m.message()
                    if (msg.contains("Uncaught")) {
                        Timber.tag(TAG).e("EJS WebView error: %s at %s:%d", msg, m.sourceId(), m.lineNumber())
                    }
                    return super.onConsoleMessage(m)
                }
            }
        }

        private fun loadSolverAndPlayer() {
            val cacheDir = File(webView.context.cacheDir, "ejs_solver")
            cacheDir.mkdirs()

            val assetManager = webView.context.assets
            for (file in listOf("meriyah.js", "astring.js", "yt.solver.core.js")) {
                assetManager.open("solver/$file").use { input ->
                    File(cacheDir, file).outputStream().use { output ->
                        input.copyTo(output)
                    }
                }
            }

            File(cacheDir, "player.js").writeText(playerJs)

            val html = """<!DOCTYPE html>
<html><head>
<script src="meriyah.js"></script>
<script src="astring.js"></script>
<script src="yt.solver.core.js"></script>
<script>
var _nSolver = null;
var _sigSolver = null;

function initSolver() {
    try {
        var xhr = new XMLHttpRequest();
        xhr.open('GET', 'player.js', true);
        xhr.onload = function() {
            try {
                var playerCode = xhr.responseText;
                if (!playerCode || playerCode.length < 1000) {
                    EjsBridge.onSolverError('Player JS too small: ' + (playerCode ? playerCode.length : 0));
                    return;
                }

                var result = jsc({
                    type: 'player',
                    player: playerCode,
                    requests: [],
                    output_preprocessed: true
                });

                if (result.type === 'error') {
                    EjsBridge.onSolverError('EJS preprocess: ' + result.error);
                    return;
                }

                var resultObj = {n: null, sig: null};
                (new Function('_result', result.preprocessed_player))(resultObj);

                _nSolver = resultObj.n;
                _sigSolver = resultObj.sig;
                EjsBridge.onSolverReady(
                    (typeof _nSolver === 'function').toString(),
                    (typeof _sigSolver === 'function').toString()
                );
            } catch(e) {
                EjsBridge.onSolverError(e.toString() + '\n' + (e.stack || ''));
            }
        };
        xhr.onerror = function() {
            EjsBridge.onSolverError('XHR failed to read player.js');
        };
        xhr.send();
    } catch(e) {
        EjsBridge.onSolverError(e.toString() + '\n' + (e.stack || ''));
    }
}

function transformN(nValue) {
    try {
        if (!_nSolver) {
            EjsBridge.onNError('N solver not available');
            return;
        }
        var result = _nSolver(nValue);
        if (result === undefined || result === null) {
            EjsBridge.onNError('N solver returned null/undefined');
            return;
        }
        EjsBridge.onNResult(String(result));
    } catch(e) {
        EjsBridge.onNError(e.toString() + '\n' + (e.stack || ''));
    }
}

function transformSig(sigValue) {
    try {
        if (!_sigSolver) {
            EjsBridge.onSigError('Sig solver not available');
            return;
        }
        var result = _sigSolver(sigValue);
        if (result === undefined || result === null) {
            EjsBridge.onSigError('Sig solver returned null/undefined');
            return;
        }
        EjsBridge.onSigResult(String(result));
    } catch(e) {
        EjsBridge.onSigError(e.toString() + '\n' + (e.stack || ''));
    }
}
</script>
</head><body onload="initSolver()"></body></html>"""

            webView.loadDataWithBaseURL(
                "file://${cacheDir.absolutePath}/",
                html,
                "text/html",
                "utf-8",
                null,
            )
        }

        @JavascriptInterface
        fun onLog(message: String) {
            Timber.tag(TAG).d(message)
        }

        @JavascriptInterface
        fun onSolverReady(nAvailable: String, sigAvailable: String) {
            nFunctionAvailable = nAvailable == "true"
            sigFunctionAvailable = sigAvailable == "true"
            Timber.tag(TAG).d("EJS solver ready: n=%s sig=%s", nFunctionAvailable, sigFunctionAvailable)
            initContinuation.resume(this)
        }

        @JavascriptInterface
        fun onSolverError(error: String) {
            Timber.tag(TAG).e("EJS solver error: %s", error)
            initContinuation.resume(this)
        }

        suspend fun transformN(nValue: String): String {
            if (!nFunctionAvailable) {
                throw SabrException("EJS n-transform not available")
            }
            return withContext(Dispatchers.Main) {
                suspendCancellableCoroutine { cont ->
                    nContinuation = cont
                    webView.evaluateJavascript("transformN('${escapeJsString(nValue)}')", null)
                }
            }
        }

        suspend fun transformSig(sigValue: String): String {
            if (!sigFunctionAvailable) {
                throw SabrException("EJS sig-transform not available")
            }
            return withContext(Dispatchers.Main) {
                suspendCancellableCoroutine { cont ->
                    sigContinuation = cont
                    webView.evaluateJavascript("transformSig('${escapeJsString(sigValue)}')", null)
                }
            }
        }

        @JavascriptInterface
        fun onNResult(result: String) {
            nContinuation?.resume(result)
            nContinuation = null
        }

        @JavascriptInterface
        fun onNError(error: String) {
            Timber.tag(TAG).e("N-transform error: %s", error)
            nContinuation?.resumeWithException(SabrException("EJS n-transform failed: $error"))
            nContinuation = null
        }

        @JavascriptInterface
        fun onSigResult(result: String) {
            sigContinuation?.resume(result)
            sigContinuation = null
        }

        @JavascriptInterface
        fun onSigError(error: String) {
            Timber.tag(TAG).e("Sig-transform error: %s", error)
            sigContinuation?.resumeWithException(SabrException("EJS sig-transform failed: $error"))
            sigContinuation = null
        }

        fun close() {
            webView.clearHistory()
            webView.clearCache(true)
            webView.loadUrl("about:blank")
            webView.onPause()
            webView.removeAllViews()
            webView.destroy()
        }

        private fun escapeJsString(s: String): String =
            s.replace("\\", "\\\\")
                .replace("'", "\\'")
                .replace("\n", "\\n")
                .replace("\r", "\\r")

        companion object {
            suspend fun create(context: Context, playerJs: String): SolverWebView =
                withContext(Dispatchers.Main) {
                    suspendCancellableCoroutine { cont ->
                        val sv = SolverWebView(context, playerJs, cont)
                        sv.loadSolverAndPlayer()
                    }
                }
        }
    }
}
