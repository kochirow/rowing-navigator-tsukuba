package jp.kosei.rowingnavigator.tsukuba

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.Handler
import java.io.File
import java.io.FileOutputStream
import java.nio.ShortBuffer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * 1つの音声経路の録音。発話の知らせは声より少し遅れて届くことがあるので、
 * 直前の音を常に少しだけ持っておき、録音の先頭へ付ける。iOS の VoiceTake.swift と同じ。
 */
class VoiceTake(private val queue: Handler) {
    private companion object {
        const val BEFORE = 0.8
        /** 送信は120秒で止まる。知らせが途切れて終わりが分からないときの歯止め。 */
        const val LONGEST = 130.0
    }

    private var recent = ShortArray(0)
    private var at = 0
    private var count = 0
    private var rate = 0
    private var chunk = ShortArray(0)
    private var used = 0
    private var file: VoiceFile? = null
    private var seconds = 0.0

    /** 音の処理スレッドから呼ばれる。中では写すだけにし、書き込みは queue で行う。 */
    @Synchronized
    fun add(data: ShortBuffer, frames: Int, channels: Int, newRate: Int) {
        if (newRate != rate) {
            flush()
            rate = newRate
            recent = ShortArray((rate * BEFORE).toInt())
            chunk = ShortArray(rate * 2)
            at = 0
            count = 0
        }
        if (file == null) {
            for (i in 0 until frames) {
                recent[at] = data[i * channels]
                at = if (at + 1 == recent.size) 0 else at + 1
            }
            count = min(count + frames, recent.size)
            return
        }
        if (seconds >= LONGEST) return
        if (used + frames > chunk.size) flush()
        for (i in 0 until min(frames, chunk.size)) chunk[used++] = data[i * channels]
        seconds += frames.toDouble() / rate
        if (used >= rate / 2) flush()
    }

    private fun flush() {
        val to = file ?: return
        if (used == 0) return
        val samples = chunk.copyOf(used)
        val from = rate
        used = 0
        queue.post { to.write(samples, from) }
    }

    @Synchronized
    fun start(path: File) {
        if (file != null) return
        file = VoiceFile(path)
        used = 0
        val first = if (count < recent.size) 0 else at
        for (i in 0 until count) chunk[used++] = recent[(first + i) % recent.size]
        seconds = if (rate == 0) 0.0 else count.toDouble() / rate
        count = 0
        at = 0
    }

    /** 録音していなければ null。結果は queue で返す。 */
    @Synchronized
    fun stop(done: (VoiceFile.Result?) -> Unit) {
        flush()
        val ended = file
        file = null
        queue.post { done(ended?.close()) }
    }
}

/** 聞きやすい音量にそろえ、AAC 16kHz・16kbps の ADTS で書く。 */
class VoiceFile(private val path: File) {
    /** [heard] は声が入っていたか。押しただけの発話や、使われなかった個別の経路では false。 */
    class Result(val ok: Boolean, val seconds: Double, val heard: Boolean)

    private companion object {
        const val RATE = 16000
        const val WAIT_US = 10_000L
    }

    private val loudness = VoiceLoudness()
    private var codec: MediaCodec? = null
    private var out: FileOutputStream? = null
    private var smooth = emptyArray<Biquad>()
    private var rate = 0
    private var next = 0.0
    private var last = 0f
    private var written = 0L
    private var peak = 0
    private var failed = false

    fun write(samples: ShortArray, from: Int) {
        if (failed) return
        try {
            if (codec == null) create()
            if (from != rate) {
                // Bluetooth の抜き差しなどで、届く音の細かさは途中でも変わる。
                rate = from
                loudness.prepare(rate.toFloat())
                smooth = if (rate > RATE) Biquad.butterworth(7000f, rate.toFloat(), high = false)
                else emptyArray()
            }
            for (s in samples) peak = max(peak, abs(s.toInt()))
            val data = FloatArray(samples.size) { samples[it] / 32768f }
            loudness.process(data, data.size)
            encode(resample(data))
        } catch (_: Exception) {
            failed = true
        }
    }

    fun close(): Result {
        try {
            if (codec != null && !failed) {
                var tries = 0
                while (!feed(ShortArray(0), 0, 0, end = true)) {
                    drain()
                    check(++tries < 200)
                }
                while (!drain()) check(++tries < 400)
            }
        } catch (_: Exception) {
            failed = true
        }
        runCatching { codec?.stop() }
        runCatching { codec?.release() }
        try {
            out?.close()
        } catch (_: Exception) {
            failed = true
        }
        codec = null
        out = null
        return Result(!failed, written.toDouble() / RATE, peak > 100)
    }

    private fun create() {
        out = FileOutputStream(path)
        val type = MediaFormat.MIMETYPE_AUDIO_AAC
        val format = MediaFormat.createAudioFormat(type, RATE, 1).apply {
            setInteger(MediaFormat.KEY_BIT_RATE, 16000)
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
        }
        codec = MediaCodec.createEncoderByType(type).also {
            it.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            it.start()
        }
    }

    /** 16kHz にそろえる。折り返しの雑音は、先に高い音を落として防ぐ。 */
    private fun resample(data: FloatArray): ShortArray {
        for (f in smooth) for (i in data.indices) data[i] = f.run(data[i])
        val step = rate.toDouble() / RATE
        val result = ShortArray((data.size / step).toInt() + 2)
        var n = 0
        while (next < data.size && n < result.size) {
            val i = next.toInt()
            val left = if (i == 0) last else data[i - 1]
            val value = left + (data[i] - left) * (next - i).toFloat()
            result[n++] = (value * 32767).coerceIn(-32768f, 32767f).toInt().toShort()
            next += step
        }
        next -= data.size
        last = data.last()
        return result.copyOf(n)
    }

    private fun encode(data: ShortArray) {
        var from = 0
        var tries = 0
        while (from < data.size) {
            val size = min(1024, data.size - from)
            if (feed(data, from, size, end = false)) {
                from += size
                tries = 0
            } else {
                check(++tries < 200)
            }
            drain()
        }
    }

    private fun feed(data: ShortArray, from: Int, size: Int, end: Boolean): Boolean {
        val c = codec!!
        val index = c.dequeueInputBuffer(WAIT_US)
        if (index < 0) return false
        val buffer = c.getInputBuffer(index)!!
        buffer.clear()
        for (i in 0 until size) buffer.putShort(data[from + i])
        c.queueInputBuffer(
            index, 0, size * 2, written * 1_000_000 / RATE,
            if (end) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0,
        )
        written += size
        return true
    }

    /** できた分を書く。最後まで書き終えたら true。 */
    private fun drain(): Boolean {
        val c = codec!!
        val info = MediaCodec.BufferInfo()
        while (true) {
            val index = c.dequeueOutputBuffer(info, 1000)
            if (index == MediaCodec.INFO_TRY_AGAIN_LATER) return false
            if (index < 0) continue
            if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                val bytes = ByteArray(info.size)
                c.getOutputBuffer(index)!!.apply { position(info.offset) }.get(bytes)
                out!!.write(header(info.size + 7))
                out!!.write(bytes)
            }
            c.releaseOutputBuffer(index, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return true
        }
    }

    /** ADTS の見出し。AAC-LC・16kHz(番号8)・モノラル。 */
    private fun header(length: Int) = byteArrayOf(
        0xFF.toByte(), 0xF1.toByte(),
        ((1 shl 6) or (8 shl 2)).toByte(),
        ((1 shl 6) or (length shr 11)).toByte(),
        (length shr 3).toByte(),
        (((length and 7) shl 5) or 0x1F).toByte(),
        0xFC.toByte(),
    )
}
