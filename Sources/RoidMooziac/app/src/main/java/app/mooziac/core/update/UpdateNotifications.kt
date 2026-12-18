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
import timber.log.Timber

internal const val REVIEW_UPDATE = "app.mooziac.REVIEW_UPDATE"
private const val CHANNEL = "app_updates"
private const val READY_ID = 7015

internal class UpdateNotifications(private val context: Context) {
    private val manager get() = context.getSystemService(NotificationManager::class.java)

    fun showReady(version: String) {
        try {
            if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) return
            val notifications = manager ?: return
            if (!notifications.areNotificationsEnabled()) return
            notifications.createNotificationChannel(
                NotificationChannel(CHANNEL, "App updates", NotificationManager.IMPORTANCE_DEFAULT)
            )
            val open = Intent(context, MainActivity::class.java).setAction(REVIEW_UPDATE)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val pending = PendingIntent.getActivity(context, READY_ID, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            notifications.notify(READY_ID, Notification.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle("Mooziac update ready")
                .setContentText("Version $version has downloaded. Tap to review and install.")
                .setContentIntent(pending)
                .setAutoCancel(true)
                .build())
        } catch (failure: SecurityException) {
            Timber.w(failure, "Unable to post update notification")
        }
    }

    fun clear() {
        manager?.cancel(READY_ID)
    }
}
