package app.mooziac.core.greeting

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import app.mooziac.R
import java.util.Calendar

/**
 * One-time, fail-silent "Happy New Year 2027!" local notification.
 * Checks device local date/time when the app opens. If inside the New Year 2027
 * window (Jan 1–7, 2027 local time) and not yet sent, posts a dismissible notification
 * that opens Buy Me a Coffee when tapped. Never crashes on denied permissions or OEM limits.
 */
object NewYearGreetingNotifier {
    private const val PREFS = "mooziac_greetings"
    private const val KEY_SENT = "new_year_2027_notif_sent"
    private const val CHANNEL_ID = "mooziac_greetings"
    private const val NOTIF_ID = 202701
    private const val COFFEE_URL = "https://buymeacoffee.com/shirkeharsh"

    fun maybeSend(context: Context) {
        runCatching {
            val app = context.applicationContext
            val cal = Calendar.getInstance()
            val year = cal.get(Calendar.YEAR)
            val month = cal.get(Calendar.MONTH) // 0-indexed: January == 0
            val day = cal.get(Calendar.DAY_OF_MONTH)
            if (!(year == 2027 && month == Calendar.JANUARY && day in 1..7)) return

            val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            if (prefs.getBoolean(KEY_SENT, false)) return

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
                    NotificationChannel(CHANNEL_ID, "Seasonal Greetings", NotificationManager.IMPORTANCE_DEFAULT),
                )
            }

            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(COFFEE_URL)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val pending = PendingIntent.getActivity(app, NOTIF_ID, intent, flags)

            val notification = NotificationCompat.Builder(app, CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Happy New Year 2027! 🎉")
                .setContentText("Wishing you a year full of great music from Mooziac. Tap to buy us a coffee!")
                .setStyle(
                    NotificationCompat.BigTextStyle()
                        .bigText("Wishing you a year full of great music from Mooziac! If you enjoyed listening with us, tap to send a coffee."),
                )
                .setAutoCancel(true)
                .setContentIntent(pending)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .build()

            NotificationManagerCompat.from(app).notify(NOTIF_ID, notification)
            prefs.edit().putBoolean(KEY_SENT, true).apply()
        }
    }
}
