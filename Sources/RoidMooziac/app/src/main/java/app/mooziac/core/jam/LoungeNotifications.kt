package app.mooziac.core.jam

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
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

internal const val REVIEW_LOUNGE = "app.mooziac.REVIEW_LOUNGE"
private const val CHANNEL = "lounge_requests"
private const val ALERT = 7014

internal fun JamRoomSnapshot.hostRequests() = if (joined && isHost)
    pendingRequests.distinctBy { it.clientId } else emptyList()

// Observe the host socket for the life of the session, even when the Activity is stopped.
internal fun MooziacJamClient.observeRequests(context: Context, scope: CoroutineScope) {
    val manager = context.getSystemService(NotificationManager::class.java) ?: return
    scope.launch {
        var previous = emptySet<String>()
        snapshot.map { it.code to it.hostRequests() }.distinctUntilChanged().collect { (room, requests) ->
            val ids = requests.mapTo(mutableSetOf()) { "$room/${it.clientId}" }
            val added = ids.any { it !in previous }
            previous = ids
            if (ids.isEmpty()) {
                manager.cancel(ALERT)
                return@collect
            }
            if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) return@collect
            manager.createNotificationChannel(NotificationChannel(CHANNEL, "Lounge join requests",
                NotificationManager.IMPORTANCE_HIGH))
            val open = Intent(context, MainActivity::class.java).setAction(REVIEW_LOUNGE)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val intent = PendingIntent.getActivity(context, ALERT, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val message = if (requests.size == 1) "${requests.first().displayName.take(48)} wants to join"
                else "${requests.size} listeners want to join"
            val notification = Notification.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle("Lounge join request")
                .setContentText(message)
                .setContentIntent(intent)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setOnlyAlertOnce(!added)
                .setAutoCancel(true)
                .build()
            manager.notify(ALERT, notification)
        }
    }
}
