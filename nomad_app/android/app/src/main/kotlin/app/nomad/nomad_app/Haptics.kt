package app.nomad.nomad_app

import android.content.Context
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.PI
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Native side of `nomad/haptics` (nomad_ui NomadHaptics): the app's vibration
 * language, one waveform per kind of moment, and the breath that swells and
 * fades. Gentle amplitudes; follows the phone's "touch feedback" setting.
 */
class Haptics(private val context: Context) : MethodChannel.MethodCallHandler {
    private val vibrator: Vibrator? by lazy {
        if (Build.VERSION.SDK_INT >= 31) {
            (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    // Timings (ms) and amplitudes (0–255), alternating off / on.
    private val words = mapOf(
        "done" to (longArrayOf(0, 14, 80, 22) to intArrayOf(0, 90, 0, 150)),
        "carry" to (longArrayOf(0, 45) to intArrayOf(0, 200)),
        "ticked" to (longArrayOf(0, 10) to intArrayOf(0, 180)),
        "allDone" to (longArrayOf(0, 12, 70, 14, 70, 18) to intArrayOf(0, 70, 0, 130, 0, 220)),
        "added" to (longArrayOf(0, 16, 90, 24) to intArrayOf(0, 100, 0, 200)),
        "turn" to (longArrayOf(0, 8) to intArrayOf(0, 120)),
        "sos" to (longArrayOf(0, 120, 90, 120) to intArrayOf(0, 255, 0, 255)),
    )

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val v = vibrator
        if (v == null || !v.hasVibrator() || !touchFeedbackOn()) return result.success(false)
        when (call.method) {
            "play" -> {
                val (timings, amplitudes) = words[call.argument<String>("name")] ?: return result.notImplemented()
                vibrate(v, timings, amplitudes)
                result.success(true)
            }
            "breathe" -> {
                breathe(v, call.argument<Boolean>("in") ?: true, (call.argument<Int>("ms") ?: 4000).toLong())
                result.success(true)
            }
            "stop" -> {
                v.cancel()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    /** Android 13+ applies the setting itself (USAGE_TOUCH); before, read it. */
    private fun touchFeedbackOn(): Boolean =
        Build.VERSION.SDK_INT >= 33 ||
            Settings.System.getInt(context.contentResolver, Settings.System.HAPTIC_FEEDBACK_ENABLED, 1) != 0

    private fun breathe(v: Vibrator, inhale: Boolean, ms: Long) {
        if (Build.VERSION.SDK_INT >= 26 && v.hasAmplitudeControl()) {
            // A smooth swell (or fade) in 50 ms steps, never strong: a hum, not a buzz.
            val steps = (ms / 50).toInt().coerceAtLeast(2)
            val timings = LongArray(steps) { 50 }
            val amplitudes = IntArray(steps) {
                val x = it / (steps - 1).toDouble()
                val level = sin((if (inhale) x else 1 - x) * PI / 2)
                (4 + 96 * level).roundToInt()
            }
            vibrate(v, timings, amplitudes)
        } else {
            // On/off motors only: ticks that come closer as the breath fills, further apart as it empties.
            val timings = mutableListOf<Long>()
            var t = 0L
            while (t < ms) {
                val x = t / ms.toDouble()
                val gap = (if (inhale) 480 - 340 * x else 140 + 340 * x).toLong()
                timings += gap
                timings += 12
                t += gap + 12
            }
            vibrate(v, timings.toLongArray(), IntArray(timings.size) { if (it % 2 == 1) 255 else 0 })
        }
    }

    private fun vibrate(v: Vibrator, timings: LongArray, amplitudes: IntArray) {
        if (Build.VERSION.SDK_INT < 26) {
            @Suppress("DEPRECATION")
            v.vibrate(timings, -1)
            return
        }
        val effect = if (v.hasAmplitudeControl()) {
            VibrationEffect.createWaveform(timings, amplitudes, -1)
        } else {
            VibrationEffect.createWaveform(timings, -1)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            v.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH))
        } else {
            v.vibrate(effect)
        }
    }
}
