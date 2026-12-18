package app.mooziac.core.download

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.IBinder
import app.mooziac.MainActivity
import app.mooziac.MooziacApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import timber.log.Timber

/** Keeps downloads alive in the background and mirrors their progress in the notification panel. */
class DownloadService : Service() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var watcher: Job? = null
    private var lastStartId = 0
    private var primaryId: String? = null
    private val displayed = mutableMapOf<String, String>()
    private var pending: Job? = null
    private var nextUpdate = 0L

    private val downloader get() = (application as MooziacApp).graph.ytDlp
    private val notifications get() = getSystemService(NotificationManager::class.java)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Downloads", NotificationManager.IMPORTANCE_LOW),
        )
        // Must happen right away after startForegroundService().
        val placeholder = builder(null, android.R.drawable.stat_sys_download)
            .setProgress(100, 0, true).setOngoing(true).build()
        primaryId = null
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(FOREGROUND_ID, placeholder, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(FOREGROUND_ID, placeholder)
        }

        if (intent?.action == ACTION_CANCEL) {
            intent.getStringExtra(EXTRA_JOB_ID)?.let { downloader.cancel(it) }
        }

        render(downloader.jobs.value)
        if (watcher == null) {
            watcher = scope.launch {
                downloader.jobs.collect { jobs ->
                    val wait = nextUpdate - android.os.SystemClock.elapsedRealtime()
                    if (wait <= 0 || jobs.any { it.terminal && it.id !in announced }) {
                        pending?.cancel()
                        render(jobs)
                    } else if (pending?.isActive != true) {
                        pending = scope.launch {
                            delay(wait)
                            render(downloader.jobs.value)
                        }
                    }
                }
            }
        }
        return START_NOT_STICKY
    }

    private val DownloadJob.terminal get() = state != DownloadState.RUNNING && state != DownloadState.QUEUED

    private fun render(jobs: List<DownloadJob>) {
        nextUpdate = android.os.SystemClock.elapsedRealtime() + 500L
        val active = jobs
            .filter { it.state == DownloadState.RUNNING || it.state == DownloadState.QUEUED }
            .sortedByDescending { it.state == DownloadState.RUNNING }

        announced.retainAll(jobs.mapTo(mutableSetOf()) { it.id })
        jobs.forEach { job ->
            if (!job.terminal || !announced.add(job.id)) return@forEach
            displayed.remove(job.id)
            notifications.cancel(job.id, PROGRESS_ID)
            if (job.state != DownloadState.CANCELLED) {
                notifications.notify(job.id, RESULT_ID, resultNotification(job))
            }
        }

        val primary = active.firstOrNull()
        if (primary == null) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelfResult(lastStartId)
            return
        }
        active.forEach { job ->
            val value = job.progressTitle
            val changedSlot = (job.id == primary.id) != (job.id == primaryId)
            if (displayed.put(job.id, value) == value && !changedSlot) return@forEach
            if (job.id == primary.id) {
                notifications.cancel(job.id, PROGRESS_ID)
                notifications.notify(FOREGROUND_ID, progressNotification(job))
            } else {
                notifications.notify(job.id, PROGRESS_ID, progressNotification(job))
            }
        }
        primaryId = primary.id
    }

    private val DownloadJob.progressTitle: String
        get() = transferPercent?.let { "$it%" } ?: statusText

    private fun progressNotification(job: DownloadJob): Notification {
        val percent = job.transferPercent
        val cancel = PendingIntent.getService(
            this,
            job.id.hashCode(),
            Intent(this, DownloadService::class.java).setAction(ACTION_CANCEL).putExtra(EXTRA_JOB_ID, job.id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return builder(job.progressTitle, android.R.drawable.stat_sys_download)
            .setProgress(100, percent ?: 0, percent == null)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Cancel", cancel).build())
            .build()
    }

    private fun resultNotification(job: DownloadJob): Notification {
        val done = job.state == DownloadState.DONE
        val open = if (done && job.savedUri != null) {
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(Uri.parse(job.savedUri), job.savedMime)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        } else {
            Intent(this, MainActivity::class.java)
        }
        return builder(
            title = if (done) "Downloaded" else "Download failed",
            icon = if (done) android.R.drawable.stat_sys_download_done else android.R.drawable.stat_notify_error,
        )
            .setContentIntent(
                PendingIntent.getActivity(
                    this,
                    job.id.hashCode(),
                    open,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .setAutoCancel(true)
            .build()
    }

    private fun builder(title: String?, icon: Int): Notification.Builder =
        Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(icon)
            .setContentTitle(title)
            .setOnlyAlertOnce(true)

    /** Android 15+ limits how long a dataSync service may run. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL_ID = "mooziac_downloads"
        private const val FOREGROUND_ID = 4100
        private const val PROGRESS_ID = 4101
        private const val RESULT_ID = 4102
        private const val ACTION_CANCEL = "app.mooziac.action.CANCEL_DOWNLOAD"
        private const val EXTRA_JOB_ID = "job_id"

        /** Jobs whose final notification was already posted (survives service restarts). */
        private val announced = mutableSetOf<String>()

        fun start(context: Context) {
            runCatching { context.startForegroundService(Intent(context, DownloadService::class.java)) }
                .onFailure { Timber.w(it, "Could not start download service") }
        }
    }
}
