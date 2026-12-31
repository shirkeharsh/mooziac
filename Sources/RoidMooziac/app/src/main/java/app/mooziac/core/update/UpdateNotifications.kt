package app.mooziac.core.update

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import app.mooziac.MainActivity
import app.mooziac.R
import timber.log.Timber

internal const val REVIEW_UPDATE = "app.mooziac.REVIEW_UPDATE"
private const val CHANNEL = "app_updates"
private const val AVAILABLE_ID = 7014
private const val READY_ID = 7015
private const val DOWNLOAD_ID = 7016
private const val PREFS = "mooziac_update_notifs"
private const val KEY_NOTIFIED_VERSION = "notified_available_version"

internal class UpdateNotifications(private val context: Context) {
    private val manager get() = context.getSystemService(NotificationManager::class.java)

    private fun canNotify(): NotificationManager? {
        if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) return null
        val notifications = manager ?: return null
        if (!notifications.areNotificationsEnabled()) return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notifications.createNotificationChannel(
                NotificationChannel(CHANNEL, "App updates", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        return notifications
    }

    private fun reviewPendingIntent(requestCode: Int): PendingIntent {
        val open = Intent(context, MainActivity::class.java).setAction(REVIEW_UPDATE)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(
            context,
            requestCode,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun showAvailable(version: String, versionCode: Int) {
        try {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val marker = "$versionCode:$version"
            if (prefs.getString(KEY_NOTIFIED_VERSION, null) == marker) return
            val notifications = canNotify() ?: return
            notifications.notify(
                AVAILABLE_ID,
                Notification.Builder(context, CHANNEL)
                    .setSmallIcon(R.mipmap.ic_launcher)
                    .setContentTitle("Update available — Mooziac $version")
                    .setContentText("Tap to view what’s new and update.")
                    .setContentIntent(reviewPendingIntent(AVAILABLE_ID))
                    .setAutoCancel(true)
                    .build(),
            )
            prefs.edit().putString(KEY_NOTIFIED_VERSION, marker).apply()
        } catch (failure: SecurityException) {
            Timber.w(failure, "Unable to post update available notification")
        }
    }

    fun showDownloading(version: String, progress: Float?) {
        try {
            val notifications = canNotify() ?: return
            val builder = Notification.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("Downloading Mooziac $version")
                .setContentText(if (progress != null) "${(progress * 100).toInt()}% complete" else "Downloading in background…")
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(reviewPendingIntent(DOWNLOAD_ID))
            if (progress != null) {
                builder.setProgress(100, (progress * 100).toInt().coerceIn(0, 100), false)
            } else {
                builder.setProgress(100, 0, true)
            }
            notifications.notify(DOWNLOAD_ID, builder.build())
        } catch (failure: SecurityException) {
            Timber.w(failure, "Unable to post update download notification")
        }
    }

    fun showReady(version: String) {
        try {
            val notifications = canNotify() ?: return
            notifications.cancel(DOWNLOAD_ID)
            notifications.cancel(AVAILABLE_ID)
            notifications.notify(
                READY_ID,
                Notification.Builder(context, CHANNEL)
                    .setSmallIcon(android.R.drawable.stat_sys_download_done)
                    .setContentTitle("Mooziac $version is ready to install")
                    .setContentText("Download complete. Tap to install now.")
                    .setContentIntent(reviewPendingIntent(READY_ID))
                    .setAutoCancel(true)
                    .build(),
            )
        } catch (failure: SecurityException) {
            Timber.w(failure, "Unable to post update notification")
        }
    }

    fun clearDownload() {
        manager?.cancel(DOWNLOAD_ID)
    }

    fun clear() {
        manager?.cancel(AVAILABLE_ID)
        manager?.cancel(DOWNLOAD_ID)
        manager?.cancel(READY_ID)
    }
}
