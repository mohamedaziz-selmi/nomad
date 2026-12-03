package app.nomad.nomad_app

import android.media.AudioAttributes
import android.media.MediaPlayer
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native side of `nomad/voice` (see module_care GradiumVoice): plays one of
 * Iroh's spoken replies, a file Dart already downloaded. `play` answers when
 * he has finished (or was stopped), so Dart knows when he's speaking.
 */
class IrohVoicePlayer : MethodChannel.MethodCallHandler {
    private var player: MediaPlayer? = null
    private var waiting: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "play" -> {
                stop()
                try {
                    val p = MediaPlayer()
                    p.setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANT)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build(),
                    )
                    p.setDataSource(call.argument<String>("path")!!)
                    p.setOnCompletionListener { stop() }
                    p.setOnErrorListener { _, _, _ ->
                        stop()
                        true
                    }
                    p.prepare()
                    player = p
                    waiting = result
                    p.start()
                } catch (e: Exception) {
                    stop()
                    result.error("voice", e.message, null)
                }
            }
            "stop" -> {
                stop()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Ends playback and answers the pending `play`. */
    fun stop() {
        player?.release()
        player = null
        waiting?.success(null)
        waiting = null
    }
}
