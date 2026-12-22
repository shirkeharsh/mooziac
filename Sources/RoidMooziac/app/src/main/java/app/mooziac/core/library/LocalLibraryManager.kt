package app.mooziac.core.library

import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.Context
import android.content.IntentSender
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.MediaStore.Audio.Media as Audio
import app.mooziac.core.data.MooziacTrack
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.withContext
import java.io.File

sealed interface DeleteResult {
    data object Deleted : DeleteResult
    data class Approval(val sender: IntentSender, val retry: Boolean) : DeleteResult
}

class LocalLibraryManager(context: Context) {
    private val resolver = context.applicationContext.contentResolver
    private val scoped = Build.VERSION.SDK_INT >= 29
    private val downloadsUri = if (scoped) Audio.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        else Audio.EXTERNAL_CONTENT_URI
    private val pathColumn = if (scoped) Audio.RELATIVE_PATH else Audio.DATA
    @Suppress("DEPRECATION")
    private val legacyFolder = if (scoped) null else
        File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC), "Mooziac").absolutePath

    val pendingDelete = MutableStateFlow<DownloadedAudio?>(null)
    val changes = callbackFlow {
        val observer = object : ContentObserver(null) {
            override fun onChange(selfChange: Boolean) { trySend(Unit) }
        }
        runCatching { resolver.registerContentObserver(Uri.parse("content://media"), true, observer) }
        trySend(Unit)
        awaitClose { resolver.unregisterContentObserver(observer) }
    }.conflate()

    suspend fun scanDeviceAudio(): List<MooziacTrack> = withContext(Dispatchers.IO) {
        query(false).map { it.track }
    }

    suspend fun downloads(): List<DownloadedAudio> = withContext(Dispatchers.IO) { query(true) }

    suspend fun downloadFor(track: MooziacTrack): DownloadedAudio? = withContext(Dispatchers.IO) {
        if (!track.isLocal || !track.id.startsWith("local:")) return@withContext null
        val id = track.id.removePrefix("local:").toLongOrNull() ?: return@withContext null
        query(true, id).singleOrNull()?.takeIf { it.track.id == track.id && it.track.localUri == track.localUri }
    }

    private fun query(downloads: Boolean, singleId: Long? = null): List<DownloadedAudio> {
        val base = if (downloads) downloadsUri else Audio.EXTERNAL_CONTENT_URI
        val uri = singleId?.let { ContentUris.withAppendedId(base, it) } ?: base
        val fields = arrayOf(Audio._ID, Audio.TITLE, Audio.ARTIST, Audio.ALBUM, Audio.DURATION,
            Audio.ALBUM_ID, Audio.SIZE, Audio.DATE_ADDED, Audio.DISPLAY_NAME, pathColumn)
        val where = when {
            !downloads -> "(${Audio.IS_MUSIC} != 0 OR $pathColumn LIKE ?)"
            scoped -> "$pathColumn = ? AND ${Audio.IS_PENDING} = 0"
            else -> "$pathColumn LIKE ?"
        }
        val folder = legacyFolder?.let { "$it/%" } ?: "Music/Mooziac/"
        val songs = mutableListOf<DownloadedAudio>()
        checkNotNull(resolver.query(uri, fields, where, arrayOf(folder), "${Audio.TITLE} ASC")).use { c ->
            while (c.moveToNext()) {
                if (downloads && (!isDownloadFolder(c.getString(9), legacyFolder) || c.getLong(6) <= 0)) continue
                val id = c.getLong(0)
                val filename = c.getString(8).orEmpty()
                val rawPath = c.getString(9).orEmpty()
                val folderPath = normalizeFolderPath(rawPath)
                val albumId = c.getLong(5)
                val durationMs = c.getLong(4).coerceAtLeast(0L)
                val localUri = ContentUris.withAppendedId(Audio.EXTERNAL_CONTENT_URI, id).toString()
                val baseTrack = MooziacTrack(
                    id = "local:$id",
                    title = c.getString(1)?.takeIf { it.isNotBlank() }
                        ?: filename.substringBeforeLast('.').ifBlank { "Unknown track" },
                    artist = c.getString(2)?.takeUnless { it.isBlank() || it == "<unknown>" } ?: "Unknown artist",
                    album = c.getString(3).orEmpty(),
                    artworkUrl = if (albumId > 0) "content://media/external/audio/albumart/$albumId" else "",
                    durationSec = (durationMs / 1000L).toInt(),
                    isLocal = true,
                    localUri = localUri,
                    folderPath = folderPath,
                )
                val cueTracks = if (!downloads) expandCueTracks(baseTrack, rawPath, filename, durationMs) else emptyList()
                if (cueTracks.isNotEmpty()) {
                    for (ct in cueTracks) {
                        songs += DownloadedAudio(ct, c.getLong(6), c.getLong(7), filename)
                    }
                } else {
                    songs += DownloadedAudio(baseTrack, c.getLong(6), c.getLong(7), filename)
                }
            }
        }
        return songs
    }

    private fun normalizeFolderPath(raw: String): String {
        val normalized = raw.replace('\\', '/').trim('/')
        val parent = if (!scoped && normalized.contains('/')) normalized.substringBeforeLast('/') else normalized
        return parent
            .removePrefix("storage/emulated/0/")
            .removePrefix("sdcard/")
            .trim('/')
    }

    private fun expandCueTracks(
        base: MooziacTrack,
        rawPath: String,
        filename: String,
        audioDurationMs: Long,
    ): List<MooziacTrack> = runCatching {
        if (filename.isBlank()) return emptyList()
        val dir: File = if (!scoped) {
            File(rawPath).parentFile ?: return emptyList()
        } else {
            val rel = rawPath.replace('\\', '/').trim('/')
            File(Environment.getExternalStorageDirectory(), rel)
        }
        if (!dir.isDirectory) return emptyList()
        val stem = filename.substringBeforeLast('.')
        val candidates = listOf(File(dir, "$stem.cue"), File(dir, "$filename.cue")) +
            dir.listFiles { f -> f.isFile && f.extension.equals("cue", ignoreCase = true) }.orEmpty().toList()
        val cueFile = candidates.firstOrNull { it.isFile && it.canRead() } ?: return emptyList()
        val sheet = CueSheetParser.parseFile(cueFile, audioDurationMs)
        val matched = sheet.tracks.filter {
            it.fileName.isBlank() || it.fileName.substringAfterLast('/').substringAfterLast('\\')
                .equals(filename, ignoreCase = true)
        }
        if (matched.size <= 1) return emptyList()
        matched.map { ct ->
            val segDurationMs = if (ct.endMs > ct.startMs) ct.endMs - ct.startMs else (audioDurationMs - ct.startMs).coerceAtLeast(0L)
            base.copy(
                id = "${base.id}#cue${ct.number}",
                title = ct.title,
                artist = ct.performer.ifBlank { base.artist },
                album = sheet.albumTitle.ifBlank { base.album },
                durationSec = (segDurationMs / 1000L).toInt(),
                cueStartMs = ct.startMs,
                cueEndMs = ct.endMs,
            )
        }
    }.getOrDefault(emptyList())

    // Always re-read the primary volume and folder. Never accept an arbitrary URI from a playlist.
    suspend fun delete(song: DownloadedAudio): DeleteResult = withContext(Dispatchers.IO) {
        val current = downloadFor(song.track)
        check(song.matchesFile(current)) { "Download changed. Refresh and try again." }
        val uri = ContentUris.withAppendedId(downloadsUri, ContentUris.parseId(Uri.parse(song.track.localUri!!)))
        try {
            check(resolver.delete(uri, null, null) == 1) { "Could not delete download" }
            DeleteResult.Deleted
        } catch (error: SecurityException) {
            when {
                Build.VERSION.SDK_INT >= 30 ->
                    DeleteResult.Approval(MediaStore.createDeleteRequest(resolver, listOf(uri)).intentSender, false)
                Build.VERSION.SDK_INT == 29 && error is RecoverableSecurityException ->
                    DeleteResult.Approval(error.userAction.actionIntent.intentSender, true)
                else -> throw error
            }
        }
    }
}
