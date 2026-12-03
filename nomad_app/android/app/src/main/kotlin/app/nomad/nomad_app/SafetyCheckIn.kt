package app.nomad.nomad_app

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.telephony.SmsManager
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Native side of `nomad/checkin` (module_care's safety check-in): "I'll be back
 * by 18:00". Kept here so it works with the app closed and after a restart.
 *
 * - At the time: a notification, "Are you safe?", with "I'm safe" and "+30 min".
 * - After the grace minutes with no answer: the text Dart prepared (who, since
 *   when, the last known place) is sent to the emergency contact, once.
 *
 * Needs SEND_SMS (asked when the first check-in is started, never later).
 */
object SafetyCheckIn {
    private const val PREFS = "nomad_checkin"
    private const val CHANNEL = "safety"
    private const val NOTE = 7301
    const val DUE = "app.nomad.checkin.DUE"
    const val ESCALATE = "app.nomad.checkin.ESCALATE"
    const val SAFE = "app.nomad.checkin.SAFE"
    const val EXTEND = "app.nomad.checkin.EXTEND"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun start(c: Context, deadline: Long, graceMinutes: Int, number: String, contact: String, message: String) {
        prefs(c).edit()
            .putLong("deadline", deadline)
            .putInt("grace", graceMinutes)
            .putString("number", number)
            .putString("contact", contact)
            .putString("message", message)
            .putString("state", "waiting")
            .remove("sentAt")
            .remove("problem")
            .apply()
        schedule(c)
    }

    /** "I'm safe": nothing more happens. */
    fun safe(c: Context) {
        cancelAlarms(c)
        prefs(c).edit().clear().apply()
        notifications(c).cancel(NOTE)
    }

    fun extend(c: Context, minutes: Int) {
        val p = prefs(c)
        if (!p.contains("deadline") || p.getString("state", "") == "sent") return
        val from = maxOf(p.getLong("deadline", 0), System.currentTimeMillis())
        p.edit().putLong("deadline", from + minutes * 60_000L).putString("state", "waiting").apply()
        notifications(c).cancel(NOTE)
        schedule(c)
    }

    fun status(c: Context): Map<String, Any?> {
        val p = prefs(c)
        if (!p.contains("deadline")) return mapOf("active" to false)
        return mapOf(
            "active" to true,
            "deadline" to p.getLong("deadline", 0),
            "grace" to p.getInt("grace", 5),
            "state" to p.getString("state", "waiting"),
            "contact" to p.getString("contact", ""),
            "sentAt" to (if (p.contains("sentAt")) p.getLong("sentAt", 0) else null),
            "problem" to p.getString("problem", null),
        )
    }

    /** Sets the alarms again (a new check-in, an extension, a restart). */
    fun schedule(c: Context) {
        val p = prefs(c)
        if (!p.contains("deadline") || p.getString("state", "") == "sent") return
        cancelAlarms(c)
        val deadline = p.getLong("deadline", 0)
        val escalate = deadline + p.getInt("grace", 5) * 60_000L
        val now = System.currentTimeMillis()
        // After a restart past the time: ask at once, then give the full grace again.
        set(c, maxOf(deadline, now + 1_000), pending(c, DUE))
        set(c, if (deadline < now) now + p.getInt("grace", 5) * 60_000L else escalate, pending(c, ESCALATE))
    }

    private fun cancelAlarms(c: Context) {
        val alarms = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarms.cancel(pending(c, DUE))
        alarms.cancel(pending(c, ESCALATE))
    }

    private fun pending(c: Context, action: String): PendingIntent =
        PendingIntent.getBroadcast(
            c,
            0,
            Intent(c, CheckInReceiver::class.java).setAction(action).setData(Uri.parse("nomad://checkin/$action")),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    private fun set(c: Context, at: Long, pi: PendingIntent) {
        val alarms = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
        } else {
            alarms.setWindow(AlarmManager.RTC_WAKEUP, at, 60_000L, pi)
        }
    }

    private fun notifications(c: Context) = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun notify(c: Context, title: String, text: String, actions: Boolean) {
        val manager = notifications(c)
        if (Build.VERSION.SDK_INT >= 26 && manager.getNotificationChannel(CHANNEL) == null) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Safety check-in", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Asks whether you are safe at the time you set"
                    enableVibration(true)
                },
            )
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val open = PendingIntent.getActivity(
            c,
            0,
            Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val b = NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_medicine)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setContentIntent(open)
            .setOngoing(actions)
            .setAutoCancel(!actions)
        if (actions) {
            b.addAction(0, "I'm safe", pending(c, SAFE))
            b.addAction(0, "30 more minutes", pending(c, EXTEND))
        }
        manager.notify(NOTE, b.build())
    }

    fun due(c: Context) {
        val p = prefs(c)
        if (!p.contains("deadline") || p.getString("state", "") == "sent") return
        p.edit().putString("state", "due").apply()
        val contact = p.getString("contact", "your contact")
        notify(
            c,
            "Are you safe?",
            "Your check-in time has passed. In ${p.getInt("grace", 5)} minutes, $contact is texted where you last were.",
            actions = true,
        )
    }

    fun escalate(c: Context) {
        val p = prefs(c)
        if (!p.contains("deadline") || p.getString("state", "") == "sent") return
        val number = p.getString("number", "") ?: ""
        val contact = p.getString("contact", "your contact")
        var problem: String? = null
        if (ContextCompat.checkSelfPermission(c, Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
            problem = "NOMAD may not send texts"
        } else {
            try {
                val sms = if (Build.VERSION.SDK_INT >= 31) {
                    c.getSystemService(SmsManager::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    SmsManager.getDefault()
                }
                val parts = sms.divideMessage(p.getString("message", "") ?: "")
                sms.sendMultipartTextMessage(number, null, parts, null, null)
            } catch (e: Exception) {
                problem = e.message ?: "the text could not be sent"
            }
        }
        p.edit().putString("state", "sent").putLong("sentAt", System.currentTimeMillis()).putString("problem", problem).apply()
        notify(
            c,
            if (problem == null) "$contact was texted" else "The text to $contact was not sent",
            if (problem == null) {
                "You did not confirm you were safe. Open NOMAD and tap \"I'm safe\" when you can, and call them."
            } else {
                "$problem. Call them, or press SOS in NOMAD."
            },
            actions = false,
        )
    }
}

class CheckInReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            SafetyCheckIn.DUE -> SafetyCheckIn.due(context)
            SafetyCheckIn.ESCALATE -> SafetyCheckIn.escalate(context)
            SafetyCheckIn.SAFE -> SafetyCheckIn.safe(context)
            SafetyCheckIn.EXTEND -> SafetyCheckIn.extend(context, 30)
        }
    }
}
