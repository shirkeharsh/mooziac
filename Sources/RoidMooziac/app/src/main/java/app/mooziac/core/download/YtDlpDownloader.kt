package app.mooziac.core.download

import android.content.ContentValues
import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaScannerConnection
import android.net.Uri
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import app.mooziac.core.data.AudioQuality
import app.mooziac.core.data.sourceSelector
import app.mooziac.core.data.MediaPreferences
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.stream.StreamResolver
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import okhttp3.OkHttpClient
import okhttp3.Request
import timber.log.Timber
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

enum class DownloadFormat(
    val label: String,
    val ytAudioFormat: String,
    val defaultExt: String,
    val mimeType: String,
    val isVideo: Boolean,
) {
    M4A("M4A", "m4a", "m4a", "audio/mp4", false),
    MP3("MP3", "mp3", "mp3", "audio/mpeg", false),
    OPUS("Opus", "opus", "opus", "audio/ogg", false),
    ORIGINAL("Original", "", "", "audio/*", false),
    MP4_VIDEO("MP4 Video", "", "mp4", "video/mp4", true),
}

enum class DownloadState {
    QUEUED,
    RUNNING,
    DONE,
    FAILED,
    CANCELLED,
}

data class DownloadJob(
    val id: String,
    val trackId: String? = null,
    val title: String,
    val artist: String = "",
    val artworkUrl: String = "",
    val sourceUrl: String,
    val format: DownloadFormat,
    val quality: AudioQuality,
    val playlist: Boolean = false,
    val transferPercent: Int? = null,
    val statusText: String = "Queued",
    val state: DownloadState = DownloadState.QUEUED,
    val savedCount: Int = 0,
    val savedLocation: String? = null,
    val savedUri: String? = null,
    val savedMime: String? = null,
)

/**
 * yt-dlp + FFmpeg powered song, video, and playlist downloader exporting directly to
 * Music/Mooziac (or Movies/Mooziac) via MediaStore. Automatically updates yt-dlp if stale
 * and falls back cleanly to chunked StreamResolver extraction for YouTube tracks if needed.
 */
class YtDlpDownloader(
    context: Context,
    private val httpClient: OkHttpClient,
    private val streamResolver: StreamResolver,
    private val media: MediaPreferences,
) {

    private val appContext = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val initMutex = Mutex()
    private val updateMutex = Mutex()
    private val concurrency = Semaphore(2)
    private val attemptErrors = ConcurrentHashMap<String, String>()

    @Volatile
    private var initialized = false

    @Volatile
    private var autoUpdatedOnce = false

    private val _jobs = MutableStateFlow<List<DownloadJob>>(emptyList())
    val jobs: StateFlow<List<DownloadJob>> = _jobs.asStateFlow()

    private val _version = MutableStateFlow<String?>(null)
    val version: StateFlow<String?> = _version.asStateFlow()

    private val _isUpdating = MutableStateFlow(false)
    val isUpdating: StateFlow<Boolean> = _isUpdating.asStateFlow()

    private val _bannerMessage = MutableStateFlow<String?>(null)
    val bannerMessage: StateFlow<String?> = _bannerMessage.asStateFlow()

    private val _completedRefreshTick = MutableStateFlow(0L)
    val completedRefreshTick: StateFlow<Long> = _completedRefreshTick.asStateFlow()

    /** Set by the activity: requests missing permissions, then runs the download. */
    @Volatile
    var permissionGate: ((action: () -> Unit) -> Unit)? = null

    fun warmUp() {
        scope.launch {
            runCatching { ensureInitialized() }
                .onFailure { Timber.tag(TAG).w(it, "yt-dlp warm-up warning") }
        }
    }

    private suspend fun ensureInitialized() {
        if (initialized) return
        initMutex.withLock {
            if (initialized) return
            YoutubeDL.getInstance().init(appContext)
            FFmpeg.getInstance().init(appContext)
            initialized = true
            _version.value = runCatching { YoutubeDL.getInstance().version(appContext) }.getOrNull()
            Timber.tag(TAG).d("yt-dlp initialized (version=%s)", _version.value)
        }
    }

    private suspend fun runBinaryUpdate(): Boolean = updateMutex.withLock {
        _isUpdating.value = true
        _bannerMessage.value = "Checking for updates…"
        try {
            ensureInitialized()
            val status = YoutubeDL.getInstance().updateYoutubeDL(appContext, YoutubeDL.UpdateChannel._STABLE)
            _version.value = YoutubeDL.getInstance().version(appContext)
            autoUpdatedOnce = true
            _bannerMessage.value = when (status) {
                YoutubeDL.UpdateStatus.DONE -> "Downloader updated"
                YoutubeDL.UpdateStatus.ALREADY_UP_TO_DATE -> "Already up to date"
                null -> "Checked for updates"
            }
            status == YoutubeDL.UpdateStatus.DONE
        } catch (e: Throwable) {
            Timber.tag(TAG).e(e, "yt-dlp update failed")
            _bannerMessage.value = "Update failed. Try again later."
            false
        } finally {
            _isUpdating.value = false
        }
    }

    fun updateBinary() {
        if (_isUpdating.value) return
        scope.launch { runBinaryUpdate() }
    }

    fun enqueueTrack(track: MooziacTrack, format: DownloadFormat = media.options.value.format) {
        if (track.isLocal) return
        val isYtId = Regex("^[a-zA-Z0-9_-]{11}$").matches(track.id)
        val url = if (isYtId) {
            "https://www.youtube.com/watch?v=${track.id}"
        } else {
            "ytsearch1:${track.title} ${track.artist}"
        }

        val job = DownloadJob(
            id = UUID.randomUUID().toString(),
            trackId = track.id,
            title = track.title,
            artist = track.artist,
            artworkUrl = track.artworkUrl,
            sourceUrl = url,
            format = format,
            quality = if (format.isVideo) AudioQuality.BEST else media.qualityFor(download = true),
        )
        startJob(job)
    }

    fun enqueueUrl(
        input: String,
        format: DownloadFormat = media.options.value.format,
        allowPlaylist: Boolean = false,
    ) {
        val raw = input.trim()
        if (raw.isBlank()) return
        val normalizedUrl = if (raw.startsWith("http://") || raw.startsWith("https://") || raw.startsWith("ytsearch")) {
            raw
        } else {
            "ytsearch1:$raw"
        }

        val label = when {
            allowPlaylist -> "Playlist"
            normalizedUrl.startsWith("ytsearch1:") -> normalizedUrl.removePrefix("ytsearch1:")
            else -> if (format.isVideo) "Video" else "Audio"
        }

        val job = DownloadJob(
            id = UUID.randomUUID().toString(),
            title = label,
            artist = if (allowPlaylist) "Playlist / URL" else format.label,
            sourceUrl = normalizedUrl,
            format = format,
            quality = if (format.isVideo) AudioQuality.BEST else media.qualityFor(download = true),
        )
        startJob(job.copy(playlist = allowPlaylist))
    }

    fun cancel(jobId: String) {
        updateJob(jobId) {
            copy(state = DownloadState.CANCELLED, statusText = "Cancelled")
        }
        scope.launch { YoutubeDL.getInstance().destroyProcessById(jobId) }
    }

    fun retry(job: DownloadJob) {
        if (job.state != DownloadState.FAILED) return
        startJob(job.copy(id = UUID.randomUUID().toString(), state = DownloadState.QUEUED,
            transferPercent = null, statusText = "Queued"))
    }

    fun fileDeleted(uri: Uri) {
        _jobs.update { jobs ->
            jobs.filterNot { job ->
                job.state == DownloadState.DONE && !job.format.isVideo &&
                    job.savedUri?.let { Uri.parse(it).lastPathSegment } == uri.lastPathSegment
            }
        }
        _completedRefreshTick.update { it + 1 }
    }

    fun clearCompleted() {
        _jobs.update { list ->
            list.filter { it.state == DownloadState.QUEUED || it.state == DownloadState.RUNNING }
        }
    }

    private fun startJob(job: DownloadJob) {
        val gate = permissionGate
        if (gate != null) gate { launchJob(job) } else launchJob(job)
    }

    @Synchronized
    private fun launchJob(job: DownloadJob) {
        val duplicate = _jobs.value.any {
            it.sourceUrl == job.sourceUrl && it.playlist == job.playlist &&
                it.format == job.format &&
                (it.state == DownloadState.QUEUED || it.state == DownloadState.RUNNING)
        }
        if (duplicate) return

        _jobs.update { jobs ->
            val (active, history) = jobs.partition { it.state == DownloadState.QUEUED || it.state == DownloadState.RUNNING }
            listOf(job) + active + history.take(30)
        }
        DownloadService.start(appContext)
        scope.launch {
            concurrency.withPermit {
                val cur = _jobs.value.firstOrNull { it.id == job.id }
                if (cur?.state != DownloadState.QUEUED) return@withPermit

                updateJob(job.id) { copy(state = DownloadState.RUNNING, statusText = "Preparing…") }
                val stageDir = File(appContext.cacheDir, "ytdlp_stage/${job.id}").apply { mkdirs() }
                val cacheDir = File(appContext.cacheDir, "ytdlp_cache").apply { mkdirs() }

                val network = appContext.getSystemService(ConnectivityManager::class.java)
                val monitor = object : ConnectivityManager.NetworkCallback() {
                    override fun onCapabilitiesChanged(n: Network, caps: NetworkCapabilities) = checkWifi()
                    override fun onLost(n: Network) = checkWifi()
                    private fun checkWifi() {
                        if (!media.canDownload()) {
                            failWifi(job.id)
                            scope.launch { YoutubeDL.getInstance().destroyProcessById(job.id) }
                        }
                    }
                }
                try {
                    network?.registerDefaultNetworkCallback(monitor)
                    if (!canTransfer(job.id)) return@withPermit
                    ensureInitialized()

                    var produced = executeYtDlpAttempt(job, stageDir, cacheDir, job.playlist)
                    if (produced == null && !autoUpdatedOnce && canTransfer(job.id)) {
                        updateJob(job.id) { copy(transferPercent = null, statusText = "Preparing…") }
                        if (runBinaryUpdate()) {
                            stageDir.listFiles()?.forEach { it.deleteRecursively() }
                            produced = executeYtDlpAttempt(job, stageDir, cacheDir, job.playlist)
                        }
                    }

                    if (produced.isNullOrEmpty() && !job.trackId.isNullOrBlank() && canTransfer(job.id)) {
                        updateJob(job.id) { copy(transferPercent = null, statusText = "Trying another source…") }
                        val fallbackFile = try {
                            downloadViaStreamResolver(job, stageDir)
                        } catch (t: Throwable) {
                            val ytError = attemptErrors.remove(job.id)
                            val detail = listOfNotNull(
                                ytError?.let { "yt-dlp: $it" },
                                t.message?.let { "stream fallback: $it" },
                            ).joinToString("; ").ifBlank { "stream fallback failed" }
                            throw IllegalStateException(detail, t)
                        }
                        if (fallbackFile != null) {
                            produced = listOf(fallbackFile)
                        }
                    }

                    if (!canTransfer(job.id)) return@withPermit
                    val readyFiles = produced.orEmpty()
                    if (readyFiles.isEmpty()) {
                        val detail = attemptErrors.remove(job.id)
                        error(detail?.let { "YouTube download failed: $it" } ?: "Downloader produced no media file")
                    }

                    updateJob(job.id) { copy(transferPercent = null, statusText = "Saving…") }
                    var lastSavedName = readyFiles.first().name
                    var lastSavedUri: Uri? = null
                    readyFiles.forEach { file ->
                        if (!canTransfer(job.id)) return@withPermit
                        lastSavedUri = saveToPublicMediaStore(file, job.format.isVideo)
                        lastSavedName = file.name
                    }

                    val folder = if (job.format.isVideo) "DCIM/Mooziac" else "Music/Mooziac"
                    _completedRefreshTick.update { it + 1 }
                    updateJob(job.id) {
                        copy(
                            state = DownloadState.DONE,
                            transferPercent = 100,
                            savedCount = readyFiles.size,
                            savedUri = lastSavedUri?.toString(),
                            savedMime = mimeFor(lastSavedName.substringAfterLast('.').lowercase(), job.format.isVideo),
                            savedLocation = "$folder/$lastSavedName",
                            statusText = if (readyFiles.size > 1) {
                                "Saved ${readyFiles.size} files"
                            } else {
                                "Saved"
                            },
                        )
                    }
                } catch (_: YoutubeDL.CanceledException) {
                    updateJob(job.id) { copy(state = DownloadState.CANCELLED, statusText = "Cancelled") }
                } catch (t: Throwable) {
                    val existingState = _jobs.value.firstOrNull { it.id == job.id }?.state
                    if (existingState == DownloadState.RUNNING) {
                        Timber.tag(TAG).e(t, "yt-dlp download failed for %s", job.sourceUrl)
                        updateJob(job.id) {
                            copy(
                                state = DownloadState.FAILED,
                                statusText = "Download failed",
                                transferPercent = null,
                            )
                        }
                    }
                } finally {
                    runCatching { network?.unregisterNetworkCallback(monitor) }
                    attemptErrors.remove(job.id)
                    runCatching { stageDir.deleteRecursively() }
                }
            }
        }
    }

    private fun executeYtDlpAttempt(
        job: DownloadJob,
        stageDir: File,
        cacheDir: File,
        allowPlaylist: Boolean,
    ): List<File>? {
        attemptErrors.remove(job.id)
        var lastOutputLine: String? = null
        return try {
            if (!canTransfer(job.id)) return null
            val request = YoutubeDLRequest(job.sourceUrl).apply {
                addOption("--no-mtime")
                addOption("--cache-dir", cacheDir.absolutePath)
                if (!allowPlaylist) {
                    addOption("--no-playlist")
                }
                if (job.format.isVideo) {
                    // H.264 + AAC plays in every gallery app. "res" is the short side, so Shorts get 1080x1920.
                    addOption("-f", "bv*+ba/b")
                    addOption("-S", "vcodec:h264,res:1080,acodec:aac")
                    addOption("--merge-output-format", "mp4")
                } else {
                    val original = job.format == DownloadFormat.ORIGINAL
                    val source = job.quality.sourceSelector()
                    addOption("-f", if (original) source else "$source/b")
                    addOption("-S", "abr")
                    if (!original) {
                        addOption("-x")
                        addOption("--audio-format", job.format.ytAudioFormat)
                        addOption("--audio-quality", job.quality.targetKbps?.let { "${it}K" } ?: "0")
                    }
                }
                addOption("--add-metadata")
                if (job.format != DownloadFormat.ORIGINAL) {
                    addOption("--embed-thumbnail")
                    addOption("--convert-thumbnails", "jpg")
                }
                addOption("-o", "${stageDir.absolutePath}/%(title).100B.%(ext)s")
            }

            YoutubeDL.getInstance().execute(request, job.id) { pct, eta, line ->
                line.trim().takeIf { it.isNotBlank() }?.let { lastOutputLine = it }
                if (pct.isFinite() && pct > 0f) {
                    val value = pct.toInt().coerceIn(1, 99)
                    updateJob(job.id) {
                        copy(transferPercent = value, statusText = if (eta > 0L) "$value% · ${eta}s left" else "$value%")
                    }
                }
            }

            stageDir.listFiles()
                ?.filter { f ->
                    f.isFile &&
                        f.length() > 0 &&
                        !f.name.endsWith(".part") &&
                        !f.name.endsWith(".ytdl") &&
                        !f.name.endsWith(".jpg") &&
                        !f.name.endsWith(".jpeg") &&
                        !f.name.endsWith(".webp") &&
                        !f.name.endsWith(".png")
                }
                .orEmpty()
                .ifEmpty { null }
        } catch (c: YoutubeDL.CanceledException) {
            throw c
        } catch (t: Throwable) {
            val detail = t.message?.takeIf { it.isNotBlank() } ?: lastOutputLine ?: t.javaClass.simpleName
            attemptErrors[job.id] = detail
            Timber.tag(TAG).w(t, "yt-dlp attempt failed for %s: %s", job.sourceUrl, detail)
            null
        }
    }

    private suspend fun downloadViaStreamResolver(job: DownloadJob, stageDir: File): File? {
        val trackId = job.trackId ?: return null
        // The direct fallback cannot convert audio to MP3.
        if (job.format == DownloadFormat.MP3) return null
        val resolved = streamResolver.resolve(trackId, preferVideo = job.format.isVideo, quality = job.quality) ?: return null
        val url = (if (job.format.isVideo) resolved.videoUrl else resolved.url) ?: resolved.url
        val ext = when {
            job.format.isVideo -> "mp4"
            "flac" in resolved.mimeType -> "flac"
            "webm" in resolved.mimeType -> "webm"
            else -> "m4a"
        }
        // A direct fallback cannot transcode. Keep the actual container and reject incompatible exports.
        if (job.format == DownloadFormat.M4A && ext != "m4a") return null
        if (job.format == DownloadFormat.OPUS && !resolved.mimeType.contains("opus", true)) return null
        val safeTitle = job.title.replace(Regex("[^a-zA-Z0-9._ -]"), "_").trim().ifBlank { trackId }.take(80)
        val outFile = File(stageDir, "$safeTitle.$ext")
        // Adaptive video has no sound of its own: fetch the audio too and merge them.
        val audioUrl = resolved.audioMuxUrl?.takeIf { job.format.isVideo && it != url }

        if (audioUrl == null) {
            fetchToFile(job.id, url, outFile)
        } else {
            val videoPart = File(stageDir, "video.part")
            val audioPart = File(stageDir, "audio.part")
            fetchToFile(job.id, url, videoPart)
            fetchToFile(job.id, audioUrl, audioPart)
            updateJob(job.id) { copy(transferPercent = null, statusText = "Merging…") }
            muxToMp4(videoPart, audioPart, outFile)
            videoPart.delete()
            audioPart.delete()
        }
        return outFile.takeIf { it.exists() && it.length() > 0L }
    }

    private fun fetchToFile(jobId: String, url: String, outFile: File) {
        val headers = streamResolver.headersForUrl(url)
        val totalBytes = runCatching { Uri.parse(url).getQueryParameter("clen")?.toLongOrNull() }.getOrNull()
        val chunk = 512L * 1024L

        FileOutputStream(outFile).use { fos ->
            if (totalBytes != null && totalBytes > 0L) {
                var pos = 0L
                while (pos < totalBytes) {
                    if (!canTransfer(jobId)) {
                        throw kotlinx.coroutines.CancellationException("Cancelled")
                    }
                    val end = minOf(pos + chunk, totalBytes) - 1
                    val req = Request.Builder()
                        .url(url)
                        .header("Range", "bytes=$pos-$end")
                        .apply { headers.forEach { (k, v) -> header(k, v) } }
                        .build()
                    val bytes = httpClient.newCall(req).execute().use { resp ->
                        if (!resp.isSuccessful) error("Fallback HTTP ${resp.code}")
                        resp.body.bytes()
                    }
                    check(bytes.isNotEmpty()) { "Incomplete transfer" }
                    fos.write(bytes)
                    pos += bytes.size
                    val pct = (100L * pos / totalBytes).coerceIn(0L, 99L).toInt()
                    updateJob(jobId) { copy(transferPercent = pct, statusText = "$pct%") }
                }
            } else {
                val req = Request.Builder()
                    .url(url)
                    .apply { headers.forEach { (k, v) -> header(k, v) } }
                    .build()
                httpClient.newCall(req).execute().use { resp ->
                    if (!resp.isSuccessful) error("Fallback HTTP ${resp.code}")
                    resp.body.byteStream().use { input ->
                        val buffer = ByteArray(64 * 1024)
                        while (canTransfer(jobId)) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            fos.write(buffer, 0, read)
                        }
                    }
                }
            }
        }
    }

    private fun muxToMp4(video: File, audio: File, out: File) {
        val muxer = MediaMuxer(out.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val extractors = mutableListOf<MediaExtractor>()
        try {
            val tracks = listOf(video to "video/", audio to "audio/").map { (file, prefix) ->
                val extractor = MediaExtractor().also { extractors += it }
                extractor.setDataSource(file.absolutePath)
                val index = (0 until extractor.trackCount).first {
                    extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME).orEmpty().startsWith(prefix)
                }
                extractor.selectTrack(index)
                extractor to muxer.addTrack(extractor.getTrackFormat(index))
            }
            muxer.start()
            val buffer = ByteBuffer.allocate(8 * 1024 * 1024)
            val info = MediaCodec.BufferInfo()
            tracks.forEach { (extractor, outTrack) ->
                while (true) {
                    val size = extractor.readSampleData(buffer, 0)
                    if (size < 0) break
                    val flags = if (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) {
                        MediaCodec.BUFFER_FLAG_KEY_FRAME
                    } else {
                        0
                    }
                    info.set(0, size, extractor.sampleTime, flags)
                    muxer.writeSampleData(outTrack, buffer, info)
                    extractor.advance()
                }
            }
            muxer.stop()
        } finally {
            extractors.forEach { it.release() }
            muxer.release()
        }
    }

    private fun mimeFor(ext: String, isVideo: Boolean): String = when (ext) {
        "mp4" -> if (isVideo) "video/mp4" else "audio/mp4"
        "webm" -> if (isVideo) "video/webm" else "audio/webm"
        "m4a" -> "audio/mp4"
        "mp3" -> "audio/mpeg"
        "opus", "ogg" -> "audio/ogg"
        "mkv" -> "video/x-matroska"
        else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: if (isVideo) "video/mp4" else "audio/mp4"
    }

    fun saveClip(file: File, onSaved: (Boolean) -> Unit) {
        scope.launch {
            val saved = runCatching { saveToPublicMediaStore(file, isVideo = false) }.isSuccess
            file.delete()
            if (saved) _completedRefreshTick.update { it + 1 }
            kotlinx.coroutines.withContext(Dispatchers.Main) { onSaved(saved) }
        }
    }

    private fun saveToPublicMediaStore(file: File, isVideo: Boolean): Uri {
        val ext = file.extension.lowercase()
        val mime = mimeFor(ext, isVideo)

        val resolver = appContext.contentResolver
        val collection = if (isVideo) {
            if (Build.VERSION.SDK_INT >= 29) MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            else MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        } else {
            if (Build.VERSION.SDK_INT >= 29) MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            else MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        }

        val nowMs = System.currentTimeMillis()
        val nowSec = nowMs / 1000L
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.DATE_ADDED, nowSec)
            put(MediaStore.MediaColumns.DATE_MODIFIED, nowSec)
            put(MediaStore.MediaColumns.SIZE, file.length())
            if (isVideo) {
                put(MediaStore.Video.Media.DATE_TAKEN, nowMs)
            }
            if (Build.VERSION.SDK_INT >= 29) {
                val dir = if (isVideo) Environment.DIRECTORY_DCIM else Environment.DIRECTORY_MUSIC
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$dir/Mooziac")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            } else {
                // Before Android 10 the target folder must be given as a file path.
                val root = if (isVideo) Environment.DIRECTORY_DCIM else Environment.DIRECTORY_MUSIC
                val dir = File(Environment.getExternalStoragePublicDirectory(root), "Mooziac").apply { mkdirs() }
                var target = File(dir, file.name)
                if (target.exists()) target = File(dir, "${file.nameWithoutExtension}-$nowSec.$ext")
                put(MediaStore.MediaColumns.DATA, target.absolutePath)
            }
        }

        val uri = resolver.insert(collection, values)
            ?: error("MediaStore insert returned null for ${file.name}")

        resolver.openOutputStream(uri)?.use { out ->
            file.inputStream().use { input -> input.copyTo(out) }
        } ?: error("Cannot write MediaStore stream for ${file.name}")

        if (Build.VERSION.SDK_INT >= 29) {
            val ready = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            resolver.update(uri, ready, null, null)
        }
        runCatching {
            resolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val path = c.getString(0)
                    if (!path.isNullOrBlank()) {
                        MediaScannerConnection.scanFile(appContext, arrayOf(path), arrayOf(mime), null)
                    }
                }
            }
        }
        return uri
    }

    private fun failWifi(jobId: String) {
        updateJob(jobId) { copy(state = DownloadState.FAILED, transferPercent = null, statusText = "Connect to Wi-Fi to retry") }
    }

    private fun canTransfer(jobId: String): Boolean {
        if (_jobs.value.none { it.id == jobId && it.state == DownloadState.RUNNING }) return false
        if (media.canDownload()) return true
        failWifi(jobId)
        return false
    }

    private fun updateJob(jobId: String, transform: DownloadJob.() -> DownloadJob) {
        _jobs.update { list ->
            list.map { if (it.id == jobId && (it.state == DownloadState.RUNNING || it.state == DownloadState.QUEUED)) it.transform() else it }
        }
    }

    private companion object {
        const val TAG = "YtDlpDownloader"
    }
}
