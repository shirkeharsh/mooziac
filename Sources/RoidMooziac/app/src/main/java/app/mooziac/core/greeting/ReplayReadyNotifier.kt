package app.mooziac.core.greeting

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import app.mooziac.MainActivity
import app.mooziac.R

/**
 * Posts a one-time-per-year local notification when Replay '26 data is ready.
 * Tapping the notification opens Mooziac directly to the Replay '26 / Flashback experience.
 */
object ReplayReadyNotifier {
    const val EXTRA_OPEN_REPLAY = "app.mooziac.extra.OPEN_REPLAY_26"

    private const val PREFS = "mooziac_replay_notif"
    private const val KEY_SENT_YEAR = "replay_ready_notif_year"
    private const val CHANNEL_ID = "mooziac_replay"
    private const val NOTIF_ID = 202699

    fun maybeSend(context: Context, year: Int) {
        runCatching {
            val app = context.applicationContext
            val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            if (prefs.getInt(KEY_SENT_YEAR, 0) == year) return

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val granted = ContextCompat.checkSelfPermission(
                    app,
                    android.Manifest.permission.POST_NOTIFICATIONS,
                ) == PackageManager.PERMISSION_GRANTED
                if (!granted) return
            }

            val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, "Replay Ready", NotificationManager.IMPORTANCE_DEFAULT),
                )
            }

            val launchIntent = Intent(app, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_OPEN_REPLAY, true)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val pending = PendingIntent.getActivity(app, NOTIF_ID, launchIntent, flags)

            val shortYear = year.toString().takeLast(2)
            val notification = NotificationCompat.Builder(app, CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Your Replay '$shortYear is ready!")
                .setContentText("Tap to view your top songs, artists, and unforgettable moments.")
                .setAutoCancel(true)
                .setContentIntent(pending)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .build()

            NotificationManagerCompat.from(app).notify(NOTIF_ID, notification)
            prefs.edit().putInt(KEY_SENT_YEAR, year).apply()
        }
    }
}
