package jp.kosei.rowingnavigator.tsukuba

import android.content.Context
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.audio.AudioProcessingAdapter
import com.cloudwebrtc.webrtc.audio.AudioProcessingController
import com.cloudwebrtc.webrtc.audio.AudioSwitchManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.sin

/**
 * 受信した声の音圧・合図と、電話の着信の見張り。準備できなければ元の音をそのまま通す。
 * 風などの雑音は、WebRTC に標準で入っている雑音低減が送信側で抑える。
 */
class VoiceSound(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "rowing/voice-sound")
    private val interruption = MethodChannel(messenger, "rowing/voice-interruption")
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private val render = VoiceRender()
    private var controller: AudioProcessingController? = null
    private var talking = false
    private var phone = false
    private val watch = object : Runnable {
        override fun run() {
            // 通話アプリ自身は通常モードのままなので、変わるのは電話のときだけ。
            val busy = audio.mode == AudioManager.MODE_IN_CALL ||
                audio.mode == AudioManager.MODE_RINGTONE
            if (busy != phone) {
                phone = busy
                render.silent = busy
                interruption.invokeMethod(if (busy) "interrupted" else "ended", null)
            }
            main.postDelayed(this, 1000)
        }
    }

    init {
        // 通話専用の音声モードにすると、機種によって警告音が小さくなり、警告を鳴らすたびに
        // 通話の設定も崩れる。端末の音声モード・出力先・他アプリの音には触れない。
        AudioSwitchManager.setAudioSessionManagementEnabled(false)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> open()
                "volume" -> render.loudness.volume = (call.arguments as? Number)?.toFloat() ?: 1f
                "talk" -> talk(call.arguments == true)
                "called" -> render.tone.play(1320f)
                "stats" -> return@setMethodCallHandler result.success(render.stats())
                "close" -> close()
                else -> return@setMethodCallHandler result.notImplemented()
            }
            result.success(null)
        }
    }

    private fun open() {
        VoiceService.start(context)
        main.removeCallbacks(watch)
        main.post(watch)
        if (controller != null) return
        controller = FlutterWebRTCPlugin.sharedSingleton?.audioProcessingController
        controller?.renderPreProcessing?.addProcessor(render)
    }

    private fun talk(on: Boolean) {
        // 裏で作り直したときは開始を断られることがある。話すときは必ず画面が開いている。
        if (on) VoiceService.start(context)
        if (on != talking) render.tone.play(if (on) 880f else 587f)
        talking = on
    }

    fun close() {
        main.removeCallbacks(watch)
        phone = false
        render.silent = false
        talking = false
        controller?.renderPreProcessing?.removeProcessor(render)
        controller = null
        VoiceService.stop(context)
    }
}

/** 話し始めと終わりの短い合図。通話の再生に混ぜるので、警告音の再生には触れない。 */
private class VoiceTone {
    @Volatile private var wanted = 0f
    private var hz = 0f
    private var at = 0

    fun play(hz: Float) {
        wanted = hz
    }

    fun mix(data: FloatArray, count: Int, rate: Float, gain: Float) {
        if (wanted > 0) {
            hz = wanted
            wanted = 0f
            at = 0
        }
        if (hz <= 0) return
        val length = (rate * 0.07f).toInt()
        val pi = PI.toFloat()
        var i = 0
        while (i < count && at < length) {
            val sound = sin(2 * pi * hz * at / rate) * sin(pi * at / length) * gain
            data[i] = (data[i] + sound).coerceIn(-1f, 1f)
            at++
            i++
        }
        if (at >= length) hz = 0f
    }
}

/** 10msごとに呼ばれる。値は16bit整数の範囲の float。 */
private class VoiceRender : AudioProcessingAdapter.ExternalAudioFrameProcessing {
    val loudness = VoiceLoudness()
    val tone = VoiceTone()

    /** 電話の間は鳴らさない。過去の通話の録音は続く。 */
    @Volatile var silent = false
    private var data = FloatArray(0)

    override fun initialize(sampleRateHz: Int, numChannels: Int) {}
    override fun reset(newRate: Int) {}

    override fun process(numBands: Int, numFrames: Int, buffer: ByteBuffer) {
        val floats = buffer.order(ByteOrder.nativeOrder()).asFloatBuffer()
        val count = minOf(numFrames, floats.remaining())
        if (count == 0) return
        val rate = count * 100f
        if (data.size != count) {
            data = FloatArray(count)
            loudness.prepare(rate)
        }
        floats.get(data, 0, count)
        for (i in 0 until count) data[i] /= 32768f
        loudness.process(data, count)
        tone.mix(data, count, rate, 0.2f * loudness.volume.coerceIn(0f, 1f))
        if (silent) data.fill(0f)
        for (i in 0 until count) data[i] *= 32768f
        floats.position(0)
        floats.put(data, 0, count)
    }

    fun stats() = mapOf(
        "renderSeconds" to if (data.isEmpty()) 0 else loudness.samples / (data.size * 100),
        "limitedPermille" to
            if (loudness.samples == 0L) 0 else loudness.limited * 1000 / loudness.samples,
        "isolationBuiltIn" to true,
    )
}
