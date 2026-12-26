package jp.kosei.rowingnavigator.tsukuba

import android.media.AudioAttributes
import android.media.MediaPlayer
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.StatFs
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.webrtc.AudioTrack
import org.webrtc.AudioTrackSink
import java.io.File
import java.nio.ByteOrder

/** 過去の通話の再生。受信した声を発話ごとに端末へ書き、あとから再生する。 */
class VoiceReplay(messenger: BinaryMessenger) {
    private class Tap(val track: AudioTrack, queue: Handler) {
        val take = VoiceTake(queue)
        val sink = AudioTrackSink { data, bits, rate, channels, frames, _ ->
            if (bits == 16) {
                take.add(data.order(ByteOrder.nativeOrder()).asShortBuffer(), frames, channels, rate)
            }
        }
    }

    private val channel = MethodChannel(messenger, "rowing/voice-replay")
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("voice-replay").apply { start() }
    private val queue = Handler(thread.looper)
    private val taps = mutableMapOf<String, Tap>()
    private var player: MediaPlayer? = null
    private var playing: String? = null

    init {
        channel.setMethodCallHandler { call, result ->
            fun text(name: String) = call.argument<String>(name) ?: ""
            when (call.method) {
                "prepare" -> result.success(File(text("path")).run { isDirectory || mkdirs() })
                "attach" -> {
                    attach(text("pc"), call.argument<Map<String, String>>("tracks") ?: emptyMap())
                    result.success(null)
                }
                "detach" -> {
                    detach(text("pc") + ":")
                    result.success(null)
                }
                "start" -> {
                    val tap = taps[text("tap")]
                    val file = File(text("path"))
                    val ok = tap != null && hasRoom(file)
                    if (ok) tap!!.take.start(file)
                    result.success(ok)
                }
                "stop" -> {
                    val tap = taps[text("tap")]
                    if (tap == null) result.success(null)
                    else tap.take.stop { r ->
                        main.post {
                            result.success(r?.let {
                                mapOf("ok" to it.ok, "seconds" to it.seconds, "heard" to it.heard)
                            })
                        }
                    }
                }
                "play" -> result.success(
                    play(text("path"), call.argument<Number>("volume")?.toFloat() ?: 1f))
                "pause" -> {
                    runCatching { player?.pause() }
                    result.success(null)
                }
                "unload" -> {
                    unload()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun hasRoom(file: File) =
        runCatching { StatFs(file.parent!!).availableBytes > 200_000_000 }.getOrDefault(false)

    private fun attach(pc: String, tracks: Map<String, String>) {
        for ((mid, name) in tracks) {
            val track = FlutterWebRTCPlugin.sharedSingleton?.getTrackForId(name, pc) as? AudioTrack
                ?: continue
            val id = "$pc:$mid"
            if (taps[id]?.track === track) continue
            remove(id)
            taps[id] = Tap(track, queue).also { track.addSink(it.sink) }
        }
    }

    private fun detach(prefix: String) {
        for (id in taps.keys.filter { it.startsWith(prefix) }) remove(id)
    }

    private fun remove(id: String) {
        val tap = taps.remove(id) ?: return
        // 接続が先に閉じていると、取り外しは例外になる。
        runCatching { tap.track.removeSink(tap.sink) }
        tap.take.stop {}
    }

    private fun play(path: String, volume: Float): Boolean = try {
        if (playing != path || player == null) {
            unload()
            player = MediaPlayer().apply {
                // 警告音と同じ扱いにし、他アプリの音も止めない。
                setAudioAttributes(
                    AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                setOnCompletionListener {
                    if (it !== player) return@setOnCompletionListener
                    unload()
                    channel.invokeMethod("ended", null)
                }
                setDataSource(path)
                prepare()
            }
            playing = path
        }
        player!!.setVolume(volume, volume)
        player!!.start()
        true
    } catch (_: Exception) {
        unload()
        false
    }

    private fun unload() {
        player?.release()
        player = null
        playing = null
    }

    fun close() {
        detach("")
        unload()
        thread.quitSafely()
    }
}
