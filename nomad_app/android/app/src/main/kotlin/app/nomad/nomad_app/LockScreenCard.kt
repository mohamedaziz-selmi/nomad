package app.nomad.nomad_app

import android.app.WallpaperManager
import android.content.Context
import android.graphics.BitmapFactory
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native side of `nomad/wallpaper` (module_care's lock-screen card): sets the
 * lock-screen wallpaper to the medical card image Dart drew, or takes it off
 * (the lock screen then shows the home wallpaper again). Only the lock screen
 * is touched. Needs SET_WALLPAPER, a normal permission granted at install.
 */
class LockScreenCard(private val context: Context) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 24) return result.error("old", "Needs Android 7 or later", null)
        val wallpapers = WallpaperManager.getInstance(context)
        try {
            when (call.method) {
                "set" -> {
                    val bytes = call.argument<ByteArray>("png")!!
                    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                        ?: return result.error("image", "Could not read the image", null)
                    wallpapers.setBitmap(bitmap, null, true, WallpaperManager.FLAG_LOCK)
                    result.success(true)
                }
                "clear" -> {
                    wallpapers.clear(WallpaperManager.FLAG_LOCK)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("wallpaper", e.message, null)
        }
    }
}
