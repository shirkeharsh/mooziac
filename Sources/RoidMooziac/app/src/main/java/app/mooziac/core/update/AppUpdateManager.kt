package app.mooziac.core.update

import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.content.FileProvider
import app.mooziac.BuildConfig
import app.mooziac.core.data.MooziacPreferences
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.CacheControl
import okhttp3.OkHttpClient
import okhttp3.Request
import timber.log.Timber
import java.io.File
import java.io.FileOutputStream

@Serializable
data class UpdateRelease(
    val versionCode: Int = 0,
    val versionName: String,
    val notes: String = "",
    val apkUrl: String = "",
    val apks: Map<String, String> = emptyMap(),
) {
    fun resolveApkUrl(): String = compatibleApkUrl(Build.SUPPORTED_ABIS.toList(), apks, apkUrl)
}

sealed interface UpdateState {
    data object Idle : UpdateState
    data object Checking : UpdateState
    data class UpToDate(val currentVersion: String) : UpdateState
    data class Available(val release: UpdateRelease, val showDialog: Boolean) : UpdateState
    data class Downloading(val release: UpdateRelease, val progress: Float?, val showDialog: Boolean) : UpdateState
    data class ReadyToInstall(val release: UpdateRelease, val apkFile: File, val showDialog: Boolean) : UpdateState
    data class Error(val message: String, val showDialog: Boolean) : UpdateState
}

class AppUpdateManager(
    private val context: Context,
    private val httpClient: OkHttpClient,
    private val json: Json,
    private val prefs: MooziacPreferences,
) {
    val enabled = acceptsProductionUpdates(context.packageName, BuildConfig.DEBUG)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val _state = MutableStateFlow<UpdateState>(UpdateState.Idle)
    val state: StateFlow<UpdateState> = _state.asStateFlow()

    private var activeJob: Job? = null
    private val notifications = UpdateNotifications(context)
    internal var promptHostResumed = false

    private val updatesDir: File
        get() = File(context.cacheDir, "updates").apply { mkdirs() }

    fun checkForUpdates(auto: Boolean = false) {
        if (!enabled) return
        val current = _state.value
        if (auto && (activeJob?.isActive == true || current is UpdateState.ReadyToInstall || current is UpdateState.Available)) return
        if (current is UpdateState.Checking || current is UpdateState.Downloading) return

        val manifestUrl = BuildConfig.UPDATE_MANIFEST_URL.trim()
        if (manifestUrl.isBlank()) {
            if (!auto) {
                _state.value = UpdateState.Error("Update server is not configured yet", showDialog = false)
            }
            return
        }

        activeJob?.cancel()
        activeJob = scope.launch {
            if (!auto) {
                _state.value = UpdateState.Checking
            }

            val result = withContext(Dispatchers.IO) { fetchManifest(manifestUrl) }
            result.fold(
                onSuccess = { release ->
                    if (!isNewerRelease(release)) {
                        _state.value = if (auto) {
                            UpdateState.Idle
                        } else {
                            UpdateState.UpToDate(BuildConfig.VERSION_NAME)
                        }
                        return@launch
                    }

                    if (auto && release.versionCode > 0 && prefs.dismissedUpdateVersionCode == release.versionCode) {
                        _state.value = UpdateState.Idle
                        return@launch
                    }

                    val cachedApk = withContext(Dispatchers.IO) {
                        apkFileFor(release).takeIf { it.isFile && verifyOrDiscard(it, release) }
                    }
                    if (cachedApk != null) {
                        _state.value = UpdateState.ReadyToInstall(release, cachedApk, showDialog = true)
                        notifications.showReady(release.versionName)
                    } else if (auto) {
                        notifications.showAvailable(release.versionName, release.versionCode)
                        startDownload(release, showDialog = true)
                    } else {
                        notifications.showAvailable(release.versionName, release.versionCode)
                        _state.value = UpdateState.Available(release, showDialog = true)
                    }
                },
                onFailure = { err ->
                    Timber.w(err, "Update check failed")
                    _state.value = if (auto) {
                        UpdateState.Idle
                    } else {
                        UpdateState.Error(err.message ?: "Unable to check for updates", showDialog = false)
                    }
                },
            )
        }
    }

    fun startDownload(release: UpdateRelease, showDialog: Boolean = true) {
        if (!enabled || !isNewerRelease(release) || _state.value is UpdateState.Downloading) return
        val apkUrl = release.resolveApkUrl()
        if (apkUrl.isBlank()) {
            _state.value = UpdateState.Error("No compatible APK found for this device", showDialog = showDialog)
            return
        }

        activeJob?.cancel()
        notifications.clear()
        activeJob = scope.launch {
            _state.value = UpdateState.Downloading(release, progress = null, showDialog = showDialog)
            if (!showDialog || !promptHostResumed) {
                notifications.showDownloading(release.versionName, null)
            }
            val result = withContext(Dispatchers.IO) { downloadApk(release, apkUrl) }
            val download = _state.value as? UpdateState.Downloading ?: return@launch
            result.fold(
                onSuccess = { file ->
                    notifications.clearDownload()
                    _state.value = UpdateState.ReadyToInstall(release, file, showDialog = download.showDialog)
                    if (download.shouldNotifyOnCompletion(promptHostResumed)) {
                        notifications.showReady(release.versionName)
                    }
                },
                onFailure = { err ->
                    notifications.clearDownload()
                    Timber.w(err, "Update download failed")
                    _state.value = UpdateState.Error(err.message ?: "Failed to download update", showDialog = download.showDialog)
                },
            )
        }
    }

    internal fun reviewDownloadedUpdate() {
        if (!enabled) return
        when (_state.value) {
            is UpdateState.ReadyToInstall, is UpdateState.Downloading, is UpdateState.Available -> return showPromptIfAvailable()
            UpdateState.Checking -> return
            else -> Unit
        }
        // Android may have reclaimed the app after posting the notification. Only trust
        // the private cache, and recheck the APK before showing the install prompt.
        activeJob?.cancel()
        activeJob = scope.launch {
            _state.value = UpdateState.Checking
            _state.value = withContext(Dispatchers.IO) {
                val release = runCatching {
                    json.decodeFromString(UpdateRelease.serializer(), File(updatesDir, "ready.json").readText())
                }.getOrNull()
                val file = release?.let(::apkFileFor)
                if (release != null && isNewerRelease(release) && file != null && file.isFile && verifyOrDiscard(file, release)) {
                    UpdateState.ReadyToInstall(release, file, showDialog = true)
                } else {
                    UpdateState.Error("This download is no longer available. Check for updates again.", true)
                }
            }
        }
    }

    fun showPromptIfAvailable() {
        when (val s = _state.value) {
            is UpdateState.Available -> _state.value = s.copy(showDialog = true)
            is UpdateState.Downloading -> _state.value = s.copy(showDialog = true)
            is UpdateState.ReadyToInstall -> _state.value = s.copy(showDialog = true)
            is UpdateState.Error -> _state.value = s.copy(showDialog = true)
            else -> Unit
        }
    }

    fun dismissDialog() {
        when (val s = _state.value) {
            is UpdateState.Available -> {
                if (s.release.versionCode > 0) prefs.dismissedUpdateVersionCode = s.release.versionCode
                _state.value = s.copy(showDialog = false)
            }
            is UpdateState.ReadyToInstall -> {
                notifications.clear()
                if (s.release.versionCode > 0) prefs.dismissedUpdateVersionCode = s.release.versionCode
                _state.value = s.copy(showDialog = false)
            }
            is UpdateState.Downloading -> {
                _state.value = s.copy(showDialog = false)
                notifications.showDownloading(s.release.versionName, s.progress)
            }
            is UpdateState.Error -> _state.value = UpdateState.Idle
            else -> Unit
        }
    }

    fun canInstallPackages(ctx: Context = context): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O || ctx.packageManager.canRequestPackageInstalls()
    }

    private fun verifyOrDiscard(file: File, release: UpdateRelease): Boolean = try {
        verifyUpdateApk(context, file, release)
        true
    } catch (failure: Exception) {
        Timber.w(failure, "Rejected cached update")
        file.delete()
        false
    }

    fun installApk(ctx: Context, apkFile: File) {
        val ready = _state.value as? UpdateState.ReadyToInstall ?: return
        if (!enabled || !canInstallPackages(ctx) || apkFile != ready.apkFile || !isNewerRelease(ready.release)) return
        notifications.clear()
        _state.value = UpdateState.Checking
        activeJob = scope.launch {
            // Permission settings can leave the installer pending for a long time. Check the file again.
            if (!withContext(Dispatchers.IO) { verifyOrDiscard(apkFile, ready.release) }) {
                _state.value = UpdateState.Error("Update verification failed. Check for updates to try again.", true)
                return@launch
            }
            try {
                val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", apkFile)
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(intent)
                _state.value = ready.copy(showDialog = false)
            } catch (failure: Exception) {
                Timber.w(failure, "Unable to open package installer")
                _state.value = UpdateState.Error("Could not open the Android installer.", true)
            }
        }
    }

    private fun fetchManifest(url: String): Result<UpdateRelease> = runCatching {
        val request = Request.Builder()
            .url(url)
            .cacheControl(CacheControl.FORCE_NETWORK)
            .header("Accept", "application/json")
            .build()
        httpClient.newCall(request).execute().use { response ->
            if (!response.isSuccessful) error("HTTP ${response.code}")
            val body = response.body.string()
            if (body.isBlank()) error("Empty update manifest")
            parseRelease(body)
        }
    }

    private fun parseRelease(raw: String): UpdateRelease {
        val el = json.parseToJsonElement(raw)
        if (el is JsonArray) {
            for (item in el) {
                val obj = item.jsonObject
                if (obj["draft"]?.jsonPrimitive?.booleanOrNull == true) continue
                if (obj["prerelease"]?.jsonPrimitive?.booleanOrNull == true) continue
                val parsed = parseGitHubRelease(obj)
                if (parsed.resolveApkUrl().isNotBlank()) return parsed
            }
            return UpdateRelease(versionCode = 0, versionName = BuildConfig.VERSION_NAME)
        }
        return parseGitHubRelease(el.jsonObject)
    }

    /** Parses a single GitHub Release JSON object. */
    private fun parseGitHubRelease(obj: JsonObject): UpdateRelease {
        val rawTag = obj["tag_name"]?.jsonPrimitive?.content.orEmpty()
        if (rawTag.startsWith("mac-", ignoreCase = true) || rawTag.startsWith("win-", ignoreCase = true)) {
            return UpdateRelease(versionCode = 0, versionName = BuildConfig.VERSION_NAME)
        }
        val tagName = rawTag.removePrefix("android-").removePrefix("ANDROID-")
        val notes = obj["body"]?.jsonPrimitive?.content.orEmpty()
        val assets = obj["assets"]?.jsonArray.orEmpty().mapNotNull { el ->
            val asset = el.jsonObject
            val name = asset["name"]?.jsonPrimitive?.content ?: return@mapNotNull null
            val url = asset["browser_download_url"]?.jsonPrimitive?.content ?: return@mapNotNull null
            name to url
        }
        val apks = mutableMapOf<String, String>()
        var fallbackApk = ""
        var hasDesktopAssets = false
        for ((name, url) in assets) {
            if (name.endsWith(".dmg", ignoreCase = true) || name.endsWith(".exe", ignoreCase = true)) {
                hasDesktopAssets = true
                continue
            }
            if (!name.endsWith(".apk", ignoreCase = true)) continue
            when {
                name.contains("arm64-v8a", ignoreCase = true) -> apks["arm64-v8a"] = url
                name.contains("armeabi-v7a", ignoreCase = true) -> apks["armeabi-v7a"] = url
                else -> if (fallbackApk.isBlank()) fallbackApk = url
            }
        }
        val codeMatch = Regex("""versionCode\s*[:=]\s*(\d+)""", RegexOption.IGNORE_CASE).find(notes)
        val parsedCode = codeMatch?.groupValues?.getOrNull(1)?.toIntOrNull() ?: 0
        val androidVerMatch = Regex("""androidVersion\s*[:=]\s*([vV]?\d+(?:\.\d+)+)""", RegexOption.IGNORE_CASE).find(notes)
        val androidHeadingMatch = Regex("""Android\s*\(\s*[vV]?(\d+(?:\.\d+)+)\s*\)""", RegexOption.IGNORE_CASE).find(notes)
        val explicitAndroidVer = androidVerMatch?.groupValues?.getOrNull(1)
            ?: androidHeadingMatch?.groupValues?.getOrNull(1)
        if (hasDesktopAssets && explicitAndroidVer == null && parsedCode == 0) {
            return UpdateRelease(
                versionCode = 0,
                versionName = BuildConfig.VERSION_NAME,
                notes = notes,
                apkUrl = "",
                apks = emptyMap(),
            )
        }
        val parsedVersionName = explicitAndroidVer
            ?: tagName.ifBlank { obj["name"]?.jsonPrimitive?.content.orEmpty() }
        return UpdateRelease(
            versionCode = parsedCode,
            versionName = parsedVersionName,
            notes = extractPlatformSection(notes, "android"),
            apkUrl = fallbackApk,
            apks = apks,
        )
    }

    private fun extractPlatformSection(raw: String, platform: String): String {
        val lines = raw.lines()
        val hasPlatformHeadings = lines.any { line ->
            val t = line.trim().lowercase()
            t.startsWith("## ") || t.startsWith("### ")
        }.let { hasH ->
            hasH && lines.any { l ->
                val t = l.trim().lowercase()
                (t.startsWith("## ") || t.startsWith("### ")) &&
                    (t.contains("macos") || t.contains("windows") || t.contains("android"))
            }
        }
        if (!hasPlatformHeadings) return raw
        val picked = mutableListOf<String>()
        var inTarget = false
        for (line in lines) {
            val t = line.trim().lowercase()
            if (t.startsWith("## ") || t.startsWith("### ")) {
                if (t.contains(platform)) {
                    inTarget = true
                    continue
                } else if (inTarget) {
                    break
                }
            } else if (inTarget) {
                picked.add(line)
            }
        }
        return if (picked.isNotEmpty()) picked.joinToString("\n") else raw
    }

    private fun isNewerRelease(release: UpdateRelease): Boolean {
        if (release.resolveApkUrl().isBlank()) return false
        if (release.versionCode > 0) {
            return release.versionCode > BuildConfig.VERSION_CODE
        }
        return compareVersionStrings(release.versionName, BuildConfig.VERSION_NAME) > 0
    }

    private fun compareVersionStrings(remote: String, local: String): Int {
        val rClean = remote.trim().lowercase()
        val lClean = local.trim().lowercase()
        if (rClean == lClean) return 0
        val rIsBeta = rClean.contains("beta")
        val lIsBeta = lClean.contains("beta")
        if (!rIsBeta && lIsBeta) return 1
        if (rIsBeta && !lIsBeta) return -1

        val rNums = Regex("""\d+""").findAll(rClean).mapNotNull { it.value.toIntOrNull() }.toList()
        val lNums = Regex("""\d+""").findAll(lClean).mapNotNull { it.value.toIntOrNull() }.toList()
        val maxLen = maxOf(rNums.size, lNums.size)
        for (i in 0 until maxLen) {
            val rVal = rNums.getOrElse(i) { 0 }
            val lVal = lNums.getOrElse(i) { 0 }
            if (rVal != lVal) return rVal.compareTo(lVal)
        }
        return 0
    }

    private fun apkFileFor(release: UpdateRelease): File {
        val safeTag = release.versionName.replace(Regex("[^A-Za-z0-9._-]"), "_")
        return File(updatesDir, "mooziac-${release.versionCode}-$safeTag.apk")
    }

    private fun downloadApk(release: UpdateRelease, url: String): Result<File> = runCatching {
        val target = apkFileFor(release)
        updatesDir.listFiles()?.forEach { existing ->
            if (existing != target) existing.delete()
        }
        val tmp = File.createTempFile("pending-", ".apk", updatesDir)
        try {
            writeDownload(tmp, url)
            verifyUpdateApk(context, tmp, release)
            check(tmp.renameTo(target)) { "Unable to save the verified update." }
            runCatching {
                File(updatesDir, "ready.json").writeText(json.encodeToString(UpdateRelease.serializer(), release))
            }.onFailure { Timber.w(it, "Unable to save update details") }
            target
        } finally {
            tmp.delete()
        }
    }

    private fun writeDownload(tmp: File, url: String) {

        val request = Request.Builder().url(url).build()
        httpClient.newCall(request).execute().use { response ->
            if (!response.isSuccessful) error("Download failed (HTTP ${response.code})")
            val body = response.body
            val totalBytes = body.contentLength()
            var downloaded = 0L
            var lastEmitTime = 0L
            var lastNotifTime = 0L

            body.byteStream().use { input ->
                FileOutputStream(tmp).use { output ->
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read == -1) break
                        output.write(buffer, 0, read)
                        downloaded += read
                        val now = System.currentTimeMillis()
                        if (now - lastEmitTime >= 120L) {
                            lastEmitTime = now
                            val progress = if (totalBytes > 0L) (downloaded.toFloat() / totalBytes).coerceIn(0f, 1f) else null
                            val shouldNotify = (now - lastNotifTime >= 1_000L)
                            if (shouldNotify) lastNotifTime = now
                            // A progress tick must not undo "Continue in background" on the UI thread.
                            _state.update {
                                if (it is UpdateState.Downloading) {
                                    if (shouldNotify && (!it.showDialog || !promptHostResumed)) {
                                        notifications.showDownloading(it.release.versionName, progress)
                                    }
                                    it.copy(progress = progress)
                                } else it
                            }
                        }
                    }
                    output.flush()
                }
            }
            check(downloaded > 0 && (totalBytes < 0 || downloaded == totalBytes)) {
                "Incomplete update. Please download it again."
            }
        }
    }
}
