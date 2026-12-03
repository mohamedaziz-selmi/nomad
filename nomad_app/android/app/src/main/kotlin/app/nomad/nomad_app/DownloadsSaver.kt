package app.nomad.nomad_app

import android.content.ContentValues
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Native side of `nomad/files`: saves a file the person asked to keep (the
 * "Hey Iroh" test recording) into Downloads, where any file manager or a USB
 * cable finds it. Android 10+: MediaStore, no permission. Older: the app's own
 * Downloads folder (Android/data/app.nomad.nomad_app/files/Download).
 * Answers with where it went.
 */
class DownloadsSaver(private val context: Context) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "saveToDownloads") return result.notImplemented()
        val name = call.argument<String>("name")!!
        val mime = call.argument<String>("mime") ?: "application/octet-stream"
        val bytes = call.argument<ByteArray>("bytes")!!
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = context.contentResolver
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, name)
                    put(MediaStore.Downloads.MIME_TYPE, mime)
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
                val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    ?: throw IllegalStateException("No Downloads collection")
                resolver.openOutputStream(uri)!!.use { it.write(bytes) }
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                // A health report: shown at once in the phone's PDF viewer when asked.
                if (call.argument<Boolean>("open") == true) open(uri, mime)
                result.success("Downloads/$name")
            } else {
                val dir = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)!!
                val file = File(dir, name)
                file.writeBytes(bytes)
                if (call.argument<Boolean>("open") == true) {
                    open(FileProvider.getUriForFile(context, "${context.packageName}.photos", file), mime)
                }
                result.success(file.absolutePath)
            }
        } catch (e: Exception) {
            result.error("files", e.message, null)
        }
    }

    private fun open(uri: Uri, mime: String) {
        try {
            context.startActivity(
                Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (e: ActivityNotFoundException) {
            // No viewer: the file is still in Downloads.
        }
    }
}
