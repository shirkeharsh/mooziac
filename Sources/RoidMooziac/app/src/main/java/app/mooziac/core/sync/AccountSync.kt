package app.mooziac.core.sync

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.work.*
import app.mooziac.MooziacApp
import app.mooziac.core.data.MooziacDatabase
import app.mooziac.core.data.MooziacPreferences
import app.mooziac.core.data.MooziacTrack
import app.mooziac.innertube.YouTube
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

data class SyncState(
    val signedIn: Boolean,
    val auto: Boolean,
    val wifi: Boolean,
    val groups: Set<SyncGroup>,
    val lastSuccess: Long,
    val message: String = "",
    val running: Boolean = false,
    val queued: Boolean = false,
    val revision: Int = 0,
    val accountName: String? = null,
    val accountAvatarUrl: String? = null,
)

internal fun ratingGroup(track: MooziacTrack, video: Boolean, sync: SyncState): SyncGroup? {
    if (track.isLocal || track.id.isBlank() || !sync.signedIn) return null
    val group = if (video) SyncGroup.VIDEOS else SyncGroup.LIKES
    return group.takeIf { it in sync.groups }
}

class AccountSync(context: Context, private val prefs: MooziacPreferences, private val db: MooziacDatabase) {
    private val app = context.applicationContext
    private val store = app.getSharedPreferences("account_sync", Context.MODE_PRIVATE)
    private val work by lazy { WorkManager.getInstance(app) }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val ratingWrites = Dispatchers.IO.limitedParallelism(1)
    private val pendingRatings = ConcurrentHashMap<String, Boolean>()
    private val lock = Mutex()
    private var lastCompleteGroups: Set<SyncGroup>? = null
    private val cache = AccountCache(db)
    @Volatile private var session = prefs.loginSession
    private val current = MutableStateFlow(SyncState(
        signedIn = session != null,
        auto = store.getBoolean("auto", true),
        wifi = store.getBoolean("wifi", false),
        groups = SyncGroup.entries.filter { store.getBoolean(it.name, true) }.toSet(),
        lastSuccess = session?.let { store.getLong("success/$it", 0L) } ?: 0L,
        message = session?.let { store.getString("message/$it", "") }.orEmpty(),
        accountName = session?.let { store.getString("account_name/$it", null) },
        accountAvatarUrl = session?.let { store.getString("account_avatar/$it", null) },
    ))
    val state = current.asStateFlow()

    // Only explicit actions create writes. Never upload existing local favourites on sign-in.
    fun setLiked(track: MooziacTrack, liked: Boolean, video: Boolean, dislike: Boolean = false) {
        val id = session
        val group = ratingGroup(track, video, state.value)
        if (id != null && group != null) pendingRatings["$id/${track.id}"] = liked
        scope.launch(ratingWrites) {
            if (video) db.upsertTrack(track, isVideoOverride = true)
            db.setLiked(track, liked)
            if (id == null || group == null || session != id || group !in state.value.groups) return@launch
            val request = OneTimeWorkRequestBuilder<RatingWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setInputData(workDataOf("session" to id, "group" to group.name, "media" to track.id, "liked" to liked, "dislike" to dislike))
                .addTag(id).build()
            // Do not cancel a request already being processed by YouTube. Send the last choice after it.
            work.enqueueUniqueWork("rating/$id/${track.id}", ExistingWorkPolicy.APPEND_OR_REPLACE, request)
        }
    }

    // Called off the main thread, including when opening a song from search.
    fun isLiked(track: MooziacTrack, video: Boolean): Boolean {
        // A cached YouTube like can predate an unlike that is waiting for Wi-Fi.
        val id = session
        if (id != null) pendingRatings["$id/${track.id}"]?.let { return it }
        if (db.isLiked(track.id)) return true
        if (id == null) return false
        val group = ratingGroup(track, video, state.value) ?: return false
        return cache.contains(id, group, track.id) && id == session
    }

    internal suspend fun pushRating(
        id: String, group: SyncGroup, media: String, liked: Boolean, attempt: Int, dislike: Boolean = false,
    ): ListenableWorker.Result {
        val done = ListenableWorker.Result.success()
        val key = "$id/$media"
        fun valid() = session == id && group in state.value.groups &&
            (pendingRatings[key] ?: db.isLiked(media)) == liked
        val cookie = YouTube.cookie
        if (!valid()) return done
        if (!connected()) return ListenableWorker.Result.retry()
        val failure = if (dislike && !liked && group == SyncGroup.VIDEOS && cookie != null)
            YouTube.dislikeVideo(media, cookie).exceptionOrNull()
        else YouTube.likeVideo(media, liked, cookie).exceptionOrNull()
        currentCoroutineContext().ensureActive()
        if (!valid()) return done
        if (failure != null) {
            if (failure is IOException && attempt < 3) return ListenableWorker.Result.retry()
            val message = if (failure is IOException) "Couldn’t sync this rating. Check your connection."
                else "Rating changed on this device only. Check your YouTube sign-in."
            current.update { it.copy(message = message) }
            withContext(Dispatchers.Main) {
                if (session == id) android.widget.Toast.makeText(app, message, android.widget.Toast.LENGTH_LONG).show()
            }
            return done
        }
        // An older account import may still have a snapshot from before this tap.
        lock.withLock {
            if (valid()) {
                cache.applyRating(id, group, media, liked)
                pendingRatings.remove(key, liked)
                current.update { it.copy(revision = it.revision + 1) }
            }
        }
        return done
    }

    fun accountChanged(cookie: String?) {
        val old = session
        session = null
        pendingRatings.clear()
        if (old != null) {
            work.cancelAllWorkByTag(old)
            scope.launch { lock.withLock { cache.clear(old) } }
            store.edit()
                .remove("attempt/$old")
                .remove("success/$old")
                .remove("message/$old")
                .remove("account_name/$old")
                .remove("account_avatar/$old")
                .apply()
        }
        YouTube.cookie = cookie
        YouTube.visitorData = null
        YouTube.dataSyncId = null
        prefs.googleCookie = cookie
        session = prefs.loginSession
        current.update { it.copy(signedIn = session != null, lastSuccess = 0, running = false, queued = false,
            message = "", revision = it.revision + 1, accountName = null, accountAvatarUrl = null) }
        schedule()
    }

    fun configure(auto: Boolean = state.value.auto, wifi: Boolean = state.value.wifi,
                  groups: Set<SyncGroup> = state.value.groups) {
        if (groups != state.value.groups) pendingRatings.clear()
        store.edit().apply {
            putBoolean("auto", auto)
            putBoolean("wifi", wifi)
            SyncGroup.entries.forEach { putBoolean(it.name, it in groups) }
        }.apply()
        current.update { it.copy(auto = auto, wifi = wifi, groups = groups, message = "", running = false) }
        schedule()
    }

    fun setLowPower(enabled: Boolean) {
        prefs.setLowPower(enabled)
        schedule()
    }

    fun onForeground() {
        val id = session ?: return
        if (!automatic()) return
        periodic(id, ExistingPeriodicWorkPolicy.KEEP)
        if (System.currentTimeMillis() - store.getLong("attempt/$id", 0L) >= TimeUnit.HOURS.toMillis(6)) {
            enqueue(id, manual = false)
        }
    }

    private fun automatic() = state.value.auto && !prefs.lowPower.value && state.value.groups.isNotEmpty()

    private fun schedule() {
        val id = session ?: return
        work.cancelUniqueWork("refresh/$id")
        work.cancelUniqueWork("periodic/$id")
        current.update { it.copy(running = false, queued = false, message = "") }
        if (automatic()) {
            periodic(id, ExistingPeriodicWorkPolicy.UPDATE)
            enqueue(id, manual = false)
        }
    }

    private fun periodic(id: String, policy: ExistingPeriodicWorkPolicy) {
        val request = PeriodicWorkRequestBuilder<AccountWorker>(6, TimeUnit.HOURS)
            .setInitialDelay(6, TimeUnit.HOURS)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setInputData(workDataOf("session" to id)).addTag(id).build()
        work.enqueueUniquePeriodicWork("periodic/$id", policy, request)
    }

    private fun connected(): Boolean {
        val cm = app.getSystemService(ConnectivityManager::class.java) ?: return false
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            (!state.value.wifi || caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI))
    }

    fun syncNow() {
        val id = session ?: return
        if (state.value.running || state.value.queued) return
        enqueue(id, manual = true)
    }

    private fun enqueue(id: String, manual: Boolean, after: String = "", failures: Set<String> = emptySet()) {
        if (state.value.groups.isEmpty()) return
        val online = connected()
        val message = if (online) "Queued" else if (state.value.wifi) "Waiting for Wi-Fi" else "Waiting for network"
        current.update { if (it.running) it else it.copy(message = message, queued = online) }
        val request = OneTimeWorkRequestBuilder<AccountWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setInputData(workDataOf("session" to id, "manual" to manual, "after" to after,
                "failures" to failures.toTypedArray())).addTag(id).build()
        val policy = when {
            after.isNotEmpty() -> ExistingWorkPolicy.APPEND_OR_REPLACE
            manual -> ExistingWorkPolicy.REPLACE
            else -> ExistingWorkPolicy.KEEP
        }
        work.enqueueUniqueWork("refresh/$id", policy, request)
    }

    // Must be called off the UI thread. Never expose results for a previous login.
    fun read(group: SyncGroup, playlist: String? = null): List<MooziacTrack> {
        val id = session ?: return emptyList()
        if (group !in state.value.groups) return emptyList()
        val rows = cache.read(id, playlist?.let { "list/" + it.removePrefix("VL") } ?: group.name)
        return if (session == id && group in state.value.groups) rows else emptyList()
    }

    private fun ytPlaylistIdFor(localPlaylistId: Long): String? {
        val source = db.playlistSourceUrl(localPlaylistId)
        return if (source.startsWith("ytmusic:")) source.removePrefix("ytmusic:").removePrefix("VL").takeIf { it.isNotBlank() } else null
    }

    fun onTrackAddedToPlaylist(localPlaylistId: Long, track: MooziacTrack) {
        val id = session ?: return
        if (track.isLocal || track.id.isBlank() || SyncGroup.PLAYLISTS !in state.value.groups) return
        val ytPlaylistId = ytPlaylistIdFor(localPlaylistId) ?: return
        scope.launch(ratingWrites) {
            if (session != id) return@launch
            lock.withLock { cache.applyPlaylistTrack(id, ytPlaylistId, track, removeMediaId = null) }
            val request = OneTimeWorkRequestBuilder<PlaylistSyncWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setInputData(workDataOf(
                    "session" to id,
                    "action" to "add",
                    "playlistId" to ytPlaylistId,
                    "mediaId" to track.id,
                ))
                .addTag(id).build()
            work.enqueueUniqueWork("pl/$id/$ytPlaylistId/${track.id}", ExistingWorkPolicy.APPEND_OR_REPLACE, request)
        }
    }

    fun onTrackRemovedFromPlaylist(localPlaylistId: Long, trackId: String) {
        val id = session ?: return
        if (trackId.startsWith("local:") || trackId.isBlank() || SyncGroup.PLAYLISTS !in state.value.groups) return
        val ytPlaylistId = ytPlaylistIdFor(localPlaylistId) ?: return
        scope.launch(ratingWrites) {
            if (session != id) return@launch
            lock.withLock { cache.applyPlaylistTrack(id, ytPlaylistId, track = null, removeMediaId = trackId) }
            val request = OneTimeWorkRequestBuilder<PlaylistSyncWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setInputData(workDataOf(
                    "session" to id,
                    "action" to "remove",
                    "playlistId" to ytPlaylistId,
                    "mediaId" to trackId,
                ))
                .addTag(id).build()
            work.enqueueUniqueWork("pl/$id/$ytPlaylistId/$trackId", ExistingWorkPolicy.APPEND_OR_REPLACE, request)
        }
    }

    fun onPlaylistRenamed(localPlaylistId: Long, newName: String) {
        val id = session ?: return
        val trimmed = newName.trim()
        if (trimmed.isBlank() || SyncGroup.PLAYLISTS !in state.value.groups) return
        val ytPlaylistId = ytPlaylistIdFor(localPlaylistId) ?: return
        scope.launch(ratingWrites) {
            if (session != id) return@launch
            val request = OneTimeWorkRequestBuilder<PlaylistSyncWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setInputData(workDataOf(
                    "session" to id,
                    "action" to "rename",
                    "playlistId" to ytPlaylistId,
                    "name" to trimmed,
                ))
                .addTag(id).build()
            work.enqueueUniqueWork("pl-rename/$id/$ytPlaylistId", ExistingWorkPolicy.REPLACE, request)
        }
    }

    internal suspend fun pushPlaylistEdit(
        id: String,
        action: String,
        ytPlaylistId: String,
        mediaId: String,
        name: String,
        attempt: Int,
    ): ListenableWorker.Result {
        val done = ListenableWorker.Result.success()
        if (session != id || SyncGroup.PLAYLISTS !in state.value.groups) return done
        if (!connected()) return ListenableWorker.Result.retry()
        val failure = try {
            when (action) {
                "add" -> YouTube.addToPlaylist(ytPlaylistId, mediaId).exceptionOrNull()
                "remove" -> {
                    val page = YouTube.accountPlaylist(ytPlaylistId).getOrThrow()
                    val setVideoId = page.songs.firstOrNull { it.id == mediaId }?.setVideoId
                    if (setVideoId != null) {
                        YouTube.removeFromPlaylist(ytPlaylistId, mediaId, setVideoId).exceptionOrNull()
                    } else null
                }
                "rename" -> YouTube.renamePlaylist(ytPlaylistId, name).exceptionOrNull()
                else -> null
            }
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (err: Exception) {
            err
        }
        currentCoroutineContext().ensureActive()
        if (session != id) return done
        if (failure != null) {
            if (failure is IOException && attempt < 3) return ListenableWorker.Result.retry()
            val message = if (failure is IOException) "Couldn’t sync playlist edit. Check your connection."
                else "Playlist changed on this device only. Check your YouTube sign-in."
            current.update { it.copy(message = message) }
            withContext(Dispatchers.Main) {
                if (session == id) android.widget.Toast.makeText(app, message, android.widget.Toast.LENGTH_LONG).show()
            }
        }
        return done
    }

    fun mirrorCachedPlaylists() {
        val id = session ?: return
        if (SyncGroup.PLAYLISTS !in state.value.groups) return
        scope.launch {
            lock.withLock { syncPlaylistsToLocalDb(id) }
        }
    }

    private suspend fun pushLocalPlaylistsToYouTube(
        id: String,
        valid: () -> Boolean,
    ): Pair<Int, Int> {
        if (!valid() || SyncGroup.PLAYLISTS !in state.value.groups) return 0 to 0
        val localOnly = db.fetchPlaylists().filter { !it.sourceUrl.startsWith("ytmusic:") }
        if (localOnly.isEmpty()) return 0 to 0

        val remoteByName = cache.read(id, SyncGroup.PLAYLISTS.name)
            .associateBy { it.title.trim().lowercase() }

        var failedPlaylists = 0
        var partialFailures = 0
        for (pl in localOnly) {
            currentCoroutineContext().ensureActive()
            if (!valid() || SyncGroup.PLAYLISTS !in state.value.groups) break
            if (!connected()) throw IOException("Network disconnected")

            val onlineTracks = db.fetchPlaylistTracks(pl.id)
                .filter { !it.isLocal && it.id.length == 11 }
                .distinctBy { it.id }
            if (onlineTracks.isEmpty()) continue

            current.update { it.copy(message = "Syncing “${pl.name}” to YouTube Music…") }
            val existingRemote = remoteByName[pl.name.trim().lowercase()]
            val ytId = if (existingRemote != null) {
                existingRemote.id.removePrefix("VL").takeIf { it.isNotBlank() }
            } else {
                val created = try {
                    withContext(Dispatchers.IO) { YouTube.createPlaylist(pl.name).trim() }
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (err: Exception) {
                    if (err is IOException) throw err
                    failedPlaylists++
                    null
                }
                created?.removePrefix("VL")?.takeIf { it.isNotBlank() }
            }
            if (ytId == null) continue

            // Link immediately so an interrupted upload never creates duplicate playlists on the next sync.
            db.linkPlaylistToYouTube(pl.id, ytId)

            val tracksToPush = if (existingRemote != null) {
                val alreadyRemote = cache.read(id, "list/$ytId").map { it.id }.toSet()
                onlineTracks.filterNot { it.id in alreadyRemote }
            } else {
                onlineTracks
            }

            var trackErrors = 0
            for (track in tracksToPush) {
                currentCoroutineContext().ensureActive()
                if (!valid() || !connected()) {
                    trackErrors++
                    break
                }
                val res = try {
                    YouTube.addToPlaylist(ytId, track.id)
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (err: Exception) {
                    Result.failure<Unit>(err)
                }
                if (res.isFailure) {
                    trackErrors++
                    if (res.exceptionOrNull() is IOException && trackErrors >= 3) break
                }
                delay(120)
            }
            if (trackErrors > 0) partialFailures++
        }
        return failedPlaylists to partialFailures
    }

    private fun syncPlaylistsToLocalDb(id: String) {
        if (session != id || SyncGroup.PLAYLISTS !in state.value.groups) return
        val remotePlaylists = cache.read(id, SyncGroup.PLAYLISTS.name)
        for (pl in remotePlaylists) {
            val cleanId = pl.id.removePrefix("VL")
            if (cleanId.isBlank() || cleanId == "LM" || cleanId == "SE" || cleanId.startsWith("RD")) continue
            val refreshed = cache.lastRefresh(id, "list/$cleanId") > 0L
            val tracks = if (refreshed) cache.read(id, "list/$cleanId") else null
            db.upsertYouTubePlaylist(cleanId, pl.title, pl.artworkUrl, tracks)
        }
    }

    internal suspend fun refresh(
        id: String, manual: Boolean, attempt: Int, after: String, failures: Set<String>,
    ): ListenableWorker.Result = lock.withLock {
        val success = ListenableWorker.Result.success()
        fun valid() = session == id && (manual || automatic())
        if (!valid()) return@withLock success
        if (!connected()) {
            current.update { it.copy(queued = false, message = if (it.wifi) "Waiting for Wi-Fi" else "Waiting for network") }
            return@withLock ListenableWorker.Result.retry()
        }
        // A foreground refresh and the periodic worker can reach the mutex together.
        // Skip an overlapping automatic run only after a complete successful import.
        if (!manual && after.isEmpty() && attempt == 0 &&
            System.currentTimeMillis() - state.value.lastSuccess in 0L..60_000L &&
            state.value.groups == lastCompleteGroups) {
            current.update { it.copy(queued = false, message = "Up to date") }
            return@withLock success
        }
        val groups = state.value.groups
        val failed = failures.toMutableSet()
        var retry = false
        var resumeAfter: String? = null
        if (after.isEmpty()) store.edit().putLong("attempt/$id", System.currentTimeMillis()).apply()
        var verified = false
        current.update { it.copy(running = true, queued = false, message = "Checking account…") }
        try {
            val info = YouTube.accountInfo().getOrThrow()
            verified = true
            if (valid()) {
                val avatar = info.thumbnailUrl?.takeIf { it.isNotBlank() }
                val name = info.name.takeIf { it.isNotBlank() }
                store.edit().apply {
                    if (name != null) putString("account_name/$id", name)
                    if (avatar != null) putString("account_avatar/$id", avatar)
                }.apply()
                current.update { it.copy(accountName = name ?: it.accountName, accountAvatarUrl = avatar ?: it.accountAvatarUrl) }
            }
            suspend fun sync(group: SyncGroup, playlist: String? = null) {
                currentCoroutineContext().ensureActive()
                if (!valid() || group !in state.value.groups) return
                if (!connected()) throw IOException()
                current.update { it.copy(message = "Syncing " + group.label.lowercase() + "…") }
                try {
                    cache.refresh(id, group, playlist) { valid() && group in state.value.groups && connected() }
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (failure: Exception) {
                    currentCoroutineContext().ensureActive()
                    failed.add(group.label)
                    if (failure is IOException) retry = true
                }
                delay(200)
            }
            if (after.isEmpty()) for (group in groups) sync(group)
            if (SyncGroup.PLAYLISTS in groups && valid()) {
                val lists = cache.pendingLists(id, after)
                val staleBefore = System.currentTimeMillis() - TimeUnit.HOURS.toMillis(6)
                for (playlist in lists.take(8)) {
                    if (manual || cache.lastRefresh(id, "list/$playlist") < staleBefore) {
                        sync(SyncGroup.PLAYLISTS, playlist)
                    }
                }
                if (lists.size > 8) resumeAfter = lists[7]
                syncPlaylistsToLocalDb(id)
                if (after.isEmpty() && valid()) {
                    val (failedUploads, partialUploads) = try {
                        pushLocalPlaylistsToYouTube(id, ::valid)
                    } catch (cancel: CancellationException) {
                        throw cancel
                    } catch (err: Exception) {
                        if (err is IOException) retry = true
                        failed.add("Local playlist upload")
                        0 to 0
                    }
                    if (failedUploads > 0) failed.add("Local playlist upload")
                    else if (partialUploads > 0) failed.add("Some playlist tracks")
                }
            }
            currentCoroutineContext().ensureActive()
            if (!valid()) return@withLock success
            val message = when {
                failed.isNotEmpty() -> "Couldn’t refresh " + failed.distinct().joinToString()
                resumeAfter != null -> "More playlists queued"
                else -> "Up to date"
            }
            val time = if (failed.isEmpty() && resumeAfter == null) {
                lastCompleteGroups = groups
                System.currentTimeMillis()
            } else state.value.lastSuccess
            store.edit().putLong("success/$id", time).putString("message/$id", message).apply()
            current.update { it.copy(lastSuccess = time, message = message, revision = it.revision + 1) }
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (failure: Exception) {
            currentCoroutineContext().ensureActive()
            retry = failure is IOException
            if (valid()) current.update { it.copy(message = when {
                retry -> "Connection interrupted"
                !verified -> "Couldn’t verify account. Try signing in again."
                else -> "Sync interrupted. Try again."
            }) }
        } finally {
            if (id == session) current.update { it.copy(running = false) }
        }
        if (valid() && retry && attempt < 3) return@withLock ListenableWorker.Result.retry()
        if (valid() && resumeAfter != null) enqueue(id, manual, resumeAfter, failed)
        success
    }
}

class RatingWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val id = inputData.getString("session") ?: return@withContext Result.failure()
        val media = inputData.getString("media") ?: return@withContext Result.failure()
        val group = when (inputData.getString("group")) {
            SyncGroup.LIKES.name -> SyncGroup.LIKES
            SyncGroup.VIDEOS.name -> SyncGroup.VIDEOS
            else -> return@withContext Result.failure()
        }
        (applicationContext as MooziacApp).graph.accountSync.pushRating(
            id, group, media, inputData.getBoolean("liked", false), runAttemptCount, inputData.getBoolean("dislike", false),
        )
    }
}

class AccountWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val id = inputData.getString("session") ?: return@withContext Result.failure()
        (applicationContext as MooziacApp).graph.accountSync.refresh(
            id, inputData.getBoolean("manual", false), runAttemptCount,
            inputData.getString("after").orEmpty(), inputData.getStringArray("failures").orEmpty().toSet(),
        )
    }
}

class PlaylistSyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val id = inputData.getString("session") ?: return@withContext Result.failure()
        val action = inputData.getString("action") ?: return@withContext Result.failure()
        val playlistId = inputData.getString("playlistId") ?: return@withContext Result.failure()
        (applicationContext as MooziacApp).graph.accountSync.pushPlaylistEdit(
            id = id,
            action = action,
            ytPlaylistId = playlistId,
            mediaId = inputData.getString("mediaId").orEmpty(),
            name = inputData.getString("name").orEmpty(),
            attempt = runAttemptCount,
        )
    }
}
