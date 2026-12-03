package app.nomad.nomad_app

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.telephony.SmsManager
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel

/**
 * SOS without a second tap (nomad_shell DeviceBridge): sends the help text to
 * the emergency contact and calls them, by themselves, once the person turned
 * it on in Settings (which asked for SEND_SMS and CALL_PHONE). The countdown and
 * its Cancel are in Dart; this only acts when it reaches zero.
 */
class SosDirect(private val activity: Activity) {
    fun allowed(): Boolean =
        listOf(Manifest.permission.SEND_SMS, Manifest.permission.CALL_PHONE).all {
            ContextCompat.checkSelfPermission(activity, it) == PackageManager.PERMISSION_GRANTED
        }

    /** Answers {"ok": true} once the network took every part, or why not. */
    fun sendSms(number: String, body: String, result: MethodChannel.Result) {
        if (!allowed()) return result.success(mapOf("ok" to false, "reason" to "NOMAD may not send texts"))
        val sms = if (Build.VERSION.SDK_INT >= 31) {
            activity.getSystemService(SmsManager::class.java)
        } else {
            @Suppress("DEPRECATION")
            SmsManager.getDefault()
        }
        val parts = sms.divideMessage(body)
        val action = "app.nomad.sos.SENT.${System.nanoTime()}"
        var left = parts.size
        var failure: String? = null
        var answered = false
        val handler = Handler(Looper.getMainLooper())
        lateinit var receiver: BroadcastReceiver
        fun answer(ok: Boolean, reason: String?) {
            if (answered) return
            answered = true
            handler.removeCallbacksAndMessages(null)
            try {
                activity.unregisterReceiver(receiver)
            } catch (e: IllegalArgumentException) {
                // Already gone.
            }
            result.success(mapOf("ok" to ok, "reason" to reason))
        }
        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (resultCode != Activity.RESULT_OK && failure == null) {
                    failure = when (resultCode) {
                        SmsManager.RESULT_ERROR_NO_SERVICE -> "no signal"
                        SmsManager.RESULT_ERROR_RADIO_OFF -> "the phone's radio is off (airplane mode?)"
                        SmsManager.RESULT_ERROR_NULL_PDU, SmsManager.RESULT_ERROR_GENERIC_FAILURE -> "the network refused it"
                        else -> "the network refused it (code $resultCode)"
                    }
                }
                left -= 1
                if (left <= 0) answer(failure == null, failure)
            }
        }
        ContextCompat.registerReceiver(activity, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED)
        val sent = ArrayList<PendingIntent>()
        for (i in parts.indices) {
            sent.add(
                PendingIntent.getBroadcast(
                    activity,
                    i,
                    Intent(action).setPackage(activity.packageName),
                    PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
        }
        handler.postDelayed({ answer(false, "no answer from the network") }, 30_000)
        try {
            sms.sendMultipartTextMessage(number, null, parts, sent, null)
        } catch (e: Exception) {
            answer(false, e.message ?: "it could not be sent")
        }
    }

    /** Places the call (ACTION_CALL). Emergency numbers are never passed here. */
    fun call(number: String): Boolean {
        if (!allowed()) return false
        return try {
            activity.startActivity(Intent(Intent.ACTION_CALL, Uri.fromParts("tel", number, null)))
            true
        } catch (e: Exception) {
            false
        }
    }
}
