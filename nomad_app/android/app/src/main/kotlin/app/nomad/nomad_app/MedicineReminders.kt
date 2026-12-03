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
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone

/**
 * Native side of `nomad/reminders` (module_care's medicine reminders).
 *
 * Dart hands over the plan (each medicine with its times, first and last day,
 * and the time zone its times are kept in); it is kept here so the reminders
 * survive the app being closed and the phone restarting. One alarm per
 * medicine and time, for its next occurrence only: when it rings, the
 * notification is shown and the next one is set. "Taken" is written down here
 * and handed to Dart (it logs the dose) the next time the app opens.
 */
object MedicineReminders {
    private const val PREFS = "nomad_reminders"
    private const val CHANNEL = "medicines"
    const val FIRE = "app.nomad.reminders.FIRE"
    const val TAKEN = "app.nomad.reminders.TAKEN"
    const val LATER = "app.nomad.reminders.LATER"
    const val FIRE_DATED = "app.nomad.reminders.FIRE_DATED"
    private const val DATED_CHANNEL = "documents"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun allowed(c: Context): Boolean =
        NotificationManagerCompat.from(c).areNotificationsEnabled() &&
            (Build.VERSION.SDK_INT < 33 ||
                c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)

    /** Replaces the plan and sets every alarm again. */
    fun plan(c: Context, plan: String) {
        cancelAll(c)
        prefs(c).edit().putString("plan", plan).apply()
        scheduleAll(c)
    }

    fun scheduleAll(c: Context) {
        scheduleDated(c)
        val keys = JSONArray()
        val plan = JSONArray(prefs(c).getString("plan", "[]"))
        for (i in 0 until plan.length()) {
            val m = plan.getJSONObject(i)
            val times = m.getJSONArray("times")
            for (j in 0 until times.length()) {
                val time = times.getString(j)
                val at = next(m, time, System.currentTimeMillis()) ?: continue
                set(c, at, fire(c, m.getString("id"), time))
                keys.put("${m.getString("id")}@$time")
            }
        }
        prefs(c).edit().putString("keys", keys.toString()).apply()
    }

    private fun cancelAll(c: Context) {
        val alarms = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val keys = JSONArray(prefs(c).getString("keys", "[]"))
        for (i in 0 until keys.length()) {
            val (id, time) = keys.getString(i).split("@")
            alarms.cancel(fire(c, id, time))
        }
        prefs(c).edit().remove("keys").apply()
    }

    private fun medicine(c: Context, id: String): JSONObject? {
        val plan = JSONArray(prefs(c).getString("plan", "[]"))
        return (0 until plan.length()).map { plan.getJSONObject(it) }.firstOrNull { it.getString("id") == id }
    }

    /** The next [time] ("HH:MM", in the medicine's zone) after [now], within its days; null when its course is over. */
    fun next(m: JSONObject, time: String, now: Long): Long? {
        val zone = if (m.isNull("zone")) TimeZone.getDefault() else TimeZone.getTimeZone(m.getString("zone"))
        val (h, min) = time.split(":").map { it.toInt() }
        val cal = Calendar.getInstance(zone).apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, h)
            set(Calendar.MINUTE, min)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (cal.timeInMillis <= now) cal.add(Calendar.DAY_OF_MONTH, 1)
        // Days as dates: "yyyymmdd" in the medicine's zone.
        fun day(cal: Calendar) = cal.get(Calendar.YEAR) * 10000 + (cal.get(Calendar.MONTH) + 1) * 100 + cal.get(Calendar.DAY_OF_MONTH)
        val start = if (m.isNull("start")) null else m.getInt("start")
        val end = if (m.isNull("end")) null else m.getInt("end")
        if (start != null && day(cal) < start) {
            cal.set(start / 10000, start / 100 % 100 - 1, start % 100)
        }
        if (end != null && day(cal) > end) return null
        return cal.timeInMillis
    }

    private fun intent(c: Context, action: String, id: String, time: String) =
        Intent(c, ReminderReceiver::class.java).apply {
            this.action = action
            // Distinct data per medicine and time: one PendingIntent each.
            data = Uri.parse("nomad://dose/$id/$time")
            putExtra("id", id)
            putExtra("time", time)
        }

    private fun fire(c: Context, id: String, time: String): PendingIntent =
        PendingIntent.getBroadcast(c, 0, intent(c, FIRE, id, time), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    private fun set(c: Context, at: Long, pi: PendingIntent) {
        val alarms = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        // On time (a medicine an hour late is not a reminder); within 10 minutes
        // if the phone refuses exact alarms (an inexact one may drift by an hour).
        if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
        } else {
            alarms.setWindow(AlarmManager.RTC_WAKEUP, at, 10 * 60_000L, pi)
        }
    }

    private fun notificationId(id: String, time: String) = "$id@$time".hashCode()

    fun ring(c: Context, id: String, time: String, again: Boolean) {
        val m = medicine(c, id) ?: return
        // The next one first, so a failed notification never stops the reminders.
        if (!again) next(m, time, System.currentTimeMillis() + 60_000)?.let { set(c, it, fire(c, id, time)) }
        if (!allowed(c)) return
        val manager = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26 && manager.getNotificationChannel(CHANNEL) == null) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Medicine reminders", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "At the times on your medical card"
                },
            )
        }
        val name = m.getString("name")
        val dose = if (m.isNull("dose")) null else m.getString("dose")
        // Times kept at home: say both, so a traveller isn't confused.
        val home = if (m.isNull("zone")) null else TimeZone.getTimeZone(m.getString("zone"))
        val local = Calendar.getInstance().let { "%02d:%02d".format(it.get(Calendar.HOUR_OF_DAY), it.get(Calendar.MINUTE)) }
        val whenText = if (home == null || home.id == TimeZone.getDefault().id) time else "$time at home ($local here)"
        val open = PendingIntent.getActivity(
            c,
            0,
            Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        fun action(a: String) = PendingIntent.getBroadcast(
            c, 0, intent(c, a, id, time), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val n = NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_medicine)
            .setContentTitle("Time for $name")
            .setContentText(listOfNotNull(dose, whenText).joinToString(" · "))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(open)
            .setAutoCancel(true)
            .addAction(0, "Taken", action(TAKEN))
            .addAction(0, "In 10 minutes", action(LATER))
            .build()
        manager.notify(notificationId(id, time), n)
    }

    fun taken(c: Context, id: String, time: String) {
        val list = JSONArray(prefs(c).getString("taken", "[]"))
        list.put(JSONObject().put("id", id).put("at", System.currentTimeMillis()))
        prefs(c).edit().putString("taken", list.toString()).apply()
        (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notificationId(id, time))
    }

    fun later(c: Context, id: String, time: String) {
        (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notificationId(id, time))
        val pi = PendingIntent.getBroadcast(
            c,
            1,
            intent(c, FIRE, id, time).putExtra("again", true).setData(Uri.parse("nomad://later/$id/$time")),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        set(c, System.currentTimeMillis() + 10 * 60_000, pi)
    }

    // Dated reminders --------------------------------------------------------------
    // One-off notifications at a date and time (Profile's document expiry alerts),
    // kept in named groups. Same alarms, receiver and restart handling as the
    // medicine reminders. A group is replaced as a whole, so changed dates
    // cancel the old alarms and nothing is set twice.

    /** Replaces one group: [json] is a list of {id, title, body, at (epoch ms)}. */
    fun planDated(c: Context, group: String, json: String) {
        val all = JSONObject(prefs(c).getString("dated", "{}"))
        cancelDated(c)
        all.put(group, JSONArray(json))
        prefs(c).edit().putString("dated", all.toString()).apply()
        scheduleDated(c)
    }

    private fun datedAll(c: Context) = JSONObject(prefs(c).getString("dated", "{}"))

    private fun datedIntent(c: Context, group: String, id: String) =
        Intent(c, ReminderReceiver::class.java).apply {
            action = FIRE_DATED
            data = Uri.parse("nomad://dated/$group/$id")
            putExtra("group", group)
            putExtra("id", id)
            putExtra("time", "dated")
        }

    private fun datedFire(c: Context, group: String, id: String): PendingIntent =
        PendingIntent.getBroadcast(c, 0, datedIntent(c, group, id), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    private fun cancelDated(c: Context) {
        val alarms = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val all = datedAll(c)
        for (group in all.keys()) {
            val list = all.getJSONArray(group)
            for (i in 0 until list.length()) alarms.cancel(datedFire(c, group, list.getJSONObject(i).getString("id")))
        }
    }

    /** Sets every future dated reminder (again after a restart). Past ones are skipped. */
    fun scheduleDated(c: Context) {
        val now = System.currentTimeMillis()
        val all = datedAll(c)
        for (group in all.keys()) {
            val list = all.getJSONArray(group)
            for (i in 0 until list.length()) {
                val r = list.getJSONObject(i)
                val at = r.getLong("at")
                if (at > now) set(c, at, datedFire(c, group, r.getString("id")))
            }
        }
    }

    /** How many dated reminders are still to come in [group] (for checks and tests). */
    fun pendingDated(c: Context, group: String): Int {
        val list = datedAll(c).optJSONArray(group) ?: return 0
        val now = System.currentTimeMillis()
        return (0 until list.length()).count { list.getJSONObject(it).getLong("at") > now }
    }

    fun ringDated(c: Context, group: String, id: String) {
        val list = datedAll(c).optJSONArray(group) ?: return
        val r = (0 until list.length()).map { list.getJSONObject(it) }.firstOrNull { it.getString("id") == id } ?: return
        if (!allowed(c)) return
        val manager = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26 && manager.getNotificationChannel(DATED_CHANNEL) == null) {
            manager.createNotificationChannel(
                NotificationChannel(DATED_CHANNEL, "Travel document expiry", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "6, 3 and 1 month before a document in your wallet expires"
                },
            )
        }
        val open = PendingIntent.getActivity(
            c,
            0,
            Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        // On the lock screen: no names or document details.
        val public = NotificationCompat.Builder(c, DATED_CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_medicine)
            .setContentTitle("A travel document expires soon")
            .build()
        val n = NotificationCompat.Builder(c, DATED_CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_medicine)
            .setContentTitle(r.getString("title"))
            .setContentText(r.getString("body"))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        manager.notify("$group/$id".hashCode(), n)
    }

    /** "Taken" taps since the last call, then forgotten here (Dart has them). */
    fun drainTaken(c: Context): List<Map<String, Any>> {
        val list = JSONArray(prefs(c).getString("taken", "[]"))
        prefs(c).edit().remove("taken").apply()
        return (0 until list.length()).map {
            val o = list.getJSONObject(it)
            mapOf("id" to o.getString("id"), "at" to o.getLong("at"))
        }
    }
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra("id") ?: return
        val time = intent.getStringExtra("time") ?: return
        when (intent.action) {
            MedicineReminders.FIRE_DATED -> MedicineReminders.ringDated(context, intent.getStringExtra("group") ?: return, id)
            MedicineReminders.FIRE -> MedicineReminders.ring(context, id, time, intent.getBooleanExtra("again", false))
            MedicineReminders.TAKEN -> MedicineReminders.taken(context, id, time)
            MedicineReminders.LATER -> MedicineReminders.later(context, id, time)
        }
    }
}

/** Alarms don't survive a restart, and a new time zone moves the phone-clock ones. */
class ReminderRestore : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        MedicineReminders.scheduleAll(context)
        // A safety check-in survives a restart too.
        SafetyCheckIn.schedule(context)
    }
}
