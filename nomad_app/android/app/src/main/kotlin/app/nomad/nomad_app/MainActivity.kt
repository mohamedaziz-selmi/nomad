package app.nomad.nomad_app

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.telephony.TelephonyManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Native side of `nomad/device` (see nomad_shell DeviceBridge).
 *
 * Everything here is offline and hands control to a system app: the dialer is
 * opened with ACTION_DIAL (never ACTION_CALL) and messages open as drafts.
 * The user always completes the call or sends the message.
 */
class MainActivity : FlutterFragmentActivity() {
    private val photos by lazy { PhotoPicker(this) }
    private var asking: MethodChannel.Result? = null
    private var askingSos: MethodChannel.Result? = null
    private var askingCheckIn: MethodChannel.Result? = null
    private val sos by lazy { SosDirect(this) }
    private val lock by lazy { MedicalLock(this) }

    /**
     * One Flutter engine for the app's life, not the activity's. Android
     * relaunches the activity when the system theme changes, and setting the
     * lock-screen card does that: with a lock-screen-only wallpaper, Material
     * You takes its colours from it. A new engine would restart the app on
     * its first screen; this one keeps every screen, sheet and timer as it was.
     *
     * It is handed to Flutter as a cached engine. Flutter's fragment treats an
     * engine from provideFlutterEngine as its own and destroys it whenever the
     * activity goes away: a relaunch lost it, and closing the app (Back on the
     * first screen) destroyed it a second time in onDestroy and crashed.
     */
    override fun onCreate(savedInstanceState: Bundle?) {
        appEngine()
        super.onCreate(savedInstanceState)
    }

    override fun getCachedEngineId(): String = ENGINE_ID

    // Flutter's fragment never destroys it; onDestroy does, once, when the app is really closed.
    override fun shouldDestroyEngineWithHost(): Boolean = false

    // Only asked by a fragment restored from an older build.
    override fun provideFlutterEngine(context: Context): FlutterEngine = appEngine()

    override fun onStart() {
        super.onStart()
        // Flutter doesn't start a cached engine: run main() once the activity is attached, as before.
        val dart = FlutterEngineCache.getInstance().get(ENGINE_ID)?.dartExecutor
        if (dart != null && !dart.isExecutingDart) dart.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }

    private fun appEngine(): FlutterEngine =
        FlutterEngineCache.getInstance().get(ENGINE_ID)
            ?: FlutterEngine(applicationContext, FlutterShellArgs.fromIntent(intent).toArray()).also { engine ->
                // Whoever destroys it, the next activity starts a fresh one.
                engine.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
                    override fun onPreEngineRestart() {}

                    override fun onEngineWillDestroy() {
                        FlutterEngineCache.getInstance().remove(ENGINE_ID)
                    }
                })
                FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
            }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Iroh's tea-room music (module_care DeviceMusic); playing on through a relaunch.
        val tea = music ?: TeaRoomMusic(applicationContext).also { music = it }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/music").setMethodCallHandler(tea)
        // Iroh's own voice (module_care GradiumVoice).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/voice").setMethodCallHandler(voice)
        // A prescription photo, taken or chosen (module_care's prescription reader).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/photos").setMethodCallHandler(photos)
        // The medical card on the lock screen (module_care).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/wallpaper").setMethodCallHandler(LockScreenCard(this))
        // A file the person asked to keep, into Downloads (the "Hey Iroh" test recording).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/files").setMethodCallHandler(DownloadsSaver(this))
        // The medical details' lock (fingerprint / PIN) and their encryption key (module_care).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/lock").setMethodCallHandler(lock)
        // The vibration language and the breath you can feel (nomad_ui NomadHaptics).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/haptics").setMethodCallHandler(Haptics(this))
        // Safety check-in: "back by 18:00", or the emergency contact is texted (SafetyCheckIn.kt).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/checkin").setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(SafetyCheckIn.status(this))
                "start" -> {
                    SafetyCheckIn.start(
                        this,
                        (call.argument<Number>("deadline") ?: 0).toLong(),
                        call.argument<Int>("grace") ?: 5,
                        call.argument<String>("number") ?: "",
                        call.argument<String>("contact") ?: "",
                        call.argument<String>("message") ?: "",
                    )
                    result.success(true)
                }
                "safe" -> {
                    SafetyCheckIn.safe(this)
                    result.success(true)
                }
                "extend" -> {
                    SafetyCheckIn.extend(this, call.argument<Int>("minutes") ?: 30)
                    result.success(true)
                }
                // Texts and notifications: asked here, when a check-in is first started.
                "allow" -> {
                    val wanted = buildList {
                        add(Manifest.permission.SEND_SMS)
                        if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
                    }
                    if (wanted.all { checkSelfPermission(it) == android.content.pm.PackageManager.PERMISSION_GRANTED }) {
                        result.success(true)
                    } else {
                        askingCheckIn?.success(false)
                        askingCheckIn = result
                        requestPermissions(wanted.toTypedArray(), ASK_CHECKIN)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // Medicine reminders at the times on the medical card (MedicineReminders.kt).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/reminders").setMethodCallHandler { call, result ->
            when (call.method) {
                "allowed" -> result.success(MedicineReminders.allowed(this))
                "ask" -> {
                    if (MedicineReminders.allowed(this) || Build.VERSION.SDK_INT < 33) {
                        result.success(MedicineReminders.allowed(this))
                    } else {
                        asking?.success(false)
                        asking = result
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), ASK_NOTIFICATIONS)
                    }
                }
                "plan" -> {
                    MedicineReminders.plan(this, call.argument<String>("plan") ?: "[]")
                    result.success(true)
                }
                "taken" -> result.success(MedicineReminders.drainTaken(this))
                "planDated" -> {
                    MedicineReminders.planDated(this, call.argument<String>("group") ?: "default", call.argument<String>("plan") ?: "[]")
                    result.success(true)
                }
                "pendingDated" -> result.success(MedicineReminders.pendingDated(this, call.argument<String>("group") ?: "default"))
                "zone" -> result.success(java.util.TimeZone.getDefault().id)
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nomad/device").setMethodCallHandler { call, result ->
            when (call.method) {
                // Network country = where the phone is registered now; SIM country = where the SIM is from.
                // Neither needs a permission or a data connection.
                "countries" -> {
                    val tm = getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
                    result.success(
                        mapOf(
                            "network" to (tm?.networkCountryIso ?: ""),
                            "sim" to (tm?.simCountryIso ?: ""),
                        ),
                    )
                }
                "dial" -> {
                    val number = call.argument<String>("number")
                    val intent = Intent(Intent.ACTION_DIAL)
                    if (!number.isNullOrBlank()) intent.data = Uri.fromParts("tel", number, null)
                    result.success(start(intent))
                }
                "sms" -> {
                    val number = call.argument<String>("number") ?: ""
                    val intent = Intent(Intent.ACTION_SENDTO, Uri.fromParts("smsto", number, null))
                    intent.putExtra("sms_body", call.argument<String>("body") ?: "")
                    result.success(start(intent))
                }
                // SOS: the contact called and texted without a second tap (Settings turns it on).
                "sosAllowed" -> result.success(sos.allowed())
                "sosAsk" -> {
                    if (sos.allowed()) {
                        result.success(true)
                    } else {
                        askingSos?.success(false)
                        askingSos = result
                        requestPermissions(arrayOf(Manifest.permission.SEND_SMS, Manifest.permission.CALL_PHONE), ASK_SOS)
                    }
                }
                "sosText" -> sos.sendSms(call.argument<String>("number")!!, call.argument<String>("body")!!, result)
                "sosCall" -> result.success(sos.call(call.argument<String>("number")!!))
                // The nearest hospital or pharmacy: the maps app searches around where the phone is.
                "maps" -> {
                    val query = call.argument<String>("query") ?: ""
                    result.success(start(Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0?q=" + Uri.encode(query)))))
                }
                // "Hand over" on the responder and doctor cards: Android's app pinning.
                "pin" -> {
                    val on = call.argument<Boolean>("on") ?: false
                    try {
                        if (on) startLockTask() else stopLockTask()
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "keepScreenOn" -> {
                    val on = call.argument<Boolean>("on") ?: false
                    runOnUiThread {
                        if (on) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Activity results still arrive here for FlutterFragmentActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (photos.onResult(requestCode, resultCode, data) || lock.onResult(requestCode, resultCode)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == ASK_NOTIFICATIONS) {
            asking?.success(MedicineReminders.allowed(this))
            asking = null
        }
        if (requestCode == ASK_CHECKIN) {
            // Texts are what matters; without notifications the check-in still texts.
            askingCheckIn?.success(checkSelfPermission(Manifest.permission.SEND_SMS) == android.content.pm.PackageManager.PERMISSION_GRANTED)
            askingCheckIn = null
        }
        if (requestCode == ASK_SOS) {
            askingSos?.success(sos.allowed())
            askingSos = null
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        // A relaunch (theme, rotation…) keeps the engine, the music and the voice.
        if (isFinishing && !isChangingConfigurations) {
            music?.release()
            music = null
            voice.stop()
            FlutterEngineCache.getInstance().get(ENGINE_ID)?.destroy()
        }
    }

    private fun start(intent: Intent): Boolean =
        try {
            startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }

    private companion object {
        const val ASK_NOTIFICATIONS = 7041
        const val ASK_SOS = 7042
        const val ASK_CHECKIN = 7044
        const val ENGINE_ID = "nomad"
        var music: TeaRoomMusic? = null
        val voice = IrohVoicePlayer()
    }
}
