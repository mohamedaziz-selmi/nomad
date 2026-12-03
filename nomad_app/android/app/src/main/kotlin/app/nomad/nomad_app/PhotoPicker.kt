package app.nomad.nomad_app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

/**
 * Native side of `nomad/photos` (module_care's prescription reader and
 * module_bookings' trip and stay photos): takes a
 * photo with the camera app or lets the person choose a picture, then answers
 * with an upright JPEG no larger than [MAX_SIDE] px (null if cancelled). No
 * permission: the camera app takes the picture; picking uses the system UI.
 */
class PhotoPicker(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var waiting: MethodChannel.Result? = null
    private var cameraFile: File? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (waiting != null) return result.error("busy", "Already choosing a photo", null)
        try {
            when (call.method) {
                "take" -> {
                    val dir = File(activity.cacheDir, "photos").apply { mkdirs() }
                    val file = File(dir, "prescription.jpg").apply { delete() }
                    val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.photos", file)
                    val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE)
                        .putExtra(MediaStore.EXTRA_OUTPUT, uri)
                        .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    cameraFile = file
                    waiting = result
                    activity.startActivityForResult(intent, TAKE)
                }
                "choose" -> {
                    val intent = if (Build.VERSION.SDK_INT >= 33) {
                        Intent(MediaStore.ACTION_PICK_IMAGES)
                    } else {
                        Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE)
                    }
                    waiting = result
                    activity.startActivityForResult(intent, CHOOSE)
                }
                else -> result.notImplemented()
            }
        } catch (e: ActivityNotFoundException) {
            waiting = null
            result.error("unavailable", "No app can do that on this phone", null)
        } catch (e: Exception) {
            waiting = null
            result.error("photos", e.message, null)
        }
    }

    /** From MainActivity.onActivityResult; true if it was ours. */
    fun onResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != TAKE && requestCode != CHOOSE) return false
        val result = waiting ?: return true
        waiting = null
        if (resultCode != Activity.RESULT_OK) {
            result.success(null)
            return true
        }
        // Decoding can take a moment: off the main thread.
        Thread {
            val bytes = try {
                when (requestCode) {
                    TAKE -> cameraFile?.takeIf { it.exists() && it.length() > 0 }?.let { prepare(Uri.fromFile(it)) }
                    else -> data?.data?.let { prepare(it) }
                }
            } catch (e: Exception) {
                null
            }
            // The camera's full-size original (possibly a passport page) never stays
            // behind in the cache: only the bytes just returned exist now.
            if (requestCode == TAKE) {
                try {
                    cameraFile?.delete()
                } catch (e: Exception) {
                }
                cameraFile = null
            }
            activity.runOnUiThread { result.success(bytes) }
        }.start()
        return true
    }

    /** Downscaled, rotated upright, JPEG. */
    private fun prepare(uri: Uri): ByteArray? {
        val resolver = activity.contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        val longest = maxOf(bounds.outWidth, bounds.outHeight)
        if (longest <= 0) return null
        var sample = 1
        while (longest / (sample * 2) >= MAX_SIDE) sample *= 2
        var bitmap = resolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample })
        } ?: return null
        val scale = MAX_SIDE.toFloat() / maxOf(bitmap.width, bitmap.height)
        val matrix = Matrix()
        if (scale < 1f) matrix.postScale(scale, scale)
        val degrees = if (Build.VERSION.SDK_INT >= 24) {
            resolver.openInputStream(uri)?.use {
                when (ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                    else -> 0f
                }
            } ?: 0f
        } else {
            0f
        }
        if (degrees != 0f) matrix.postRotate(degrees)
        if (!matrix.isIdentity) bitmap = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
        return ByteArrayOutputStream().use {
            bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it)
            it.toByteArray()
        }
    }

    companion object {
        private const val TAKE = 7101
        private const val CHOOSE = 7102

        /** Enough to read handwriting; keeps the upload small. */
        private const val MAX_SIDE = 1600
    }
}
