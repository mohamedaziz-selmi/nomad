package app.nomad.nomad_app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native side of `nomad/music` (see module_care DeviceMusic): the quiet,
 * looping track in Iroh's tea room. Dart owns the fades; this only plays,
 * sets the volume, pauses and releases. Media usage, so it follows the
 * phone's media volume and stays silent when that is muted.
 */
class TeaRoomMusic(private val context: Context) : MethodChannel.MethodCallHandler {
    private var player: MediaPlayer? = null
    private var source: String? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                // Checked before starting, while ours is silent: is another app playing?
                "otherAudioPlaying" -> {
                    val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    result.success(player?.isPlaying != true && audio.isMusicActive)
                }
                "play" -> {
                    val path = call.argument<String>("path")!!
                    val volume = (call.argument<Double>("volume") ?: 0.0).toFloat()
                    val p = playerFor(path)
                    p.setVolume(volume, volume)
                    if (!p.isPlaying) p.start()
                    result.success(null)
                }
                "volume" -> {
                    val v = (call.argument<Double>("volume") ?: 0.0).toFloat()
                    player?.setVolume(v, v)
                    result.success(null)
                }
                "pause" -> {
                    if (player?.isPlaying == true) player?.pause()
                    result.success(null)
                }
                "release" -> {
                    release()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("music", e.message, null)
        }
    }

    private fun playerFor(path: String): MediaPlayer {
        player?.let { if (source == path) return it }
        release()
        return MediaPlayer().apply {
            setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            setDataSource(path)
            isLooping = true
            prepare()
            player = this
            source = path
        }
    }

    fun release() {
        player?.release()
        player = null
        source = null
    }
}
