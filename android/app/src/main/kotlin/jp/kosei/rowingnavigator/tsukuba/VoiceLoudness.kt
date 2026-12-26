package jp.kosei.rowingnavigator.tsukuba

import kotlin.math.*

/**
 * 受信した通話の声を聞き取りやすくする。iOS の VoiceLoudness.swift と同じ処理・同じ値。
 * 変えるときは両方を変える。
 *
 * 音声スレッドで動くので、処理中にメモリ確保・ロック・ログ出力をしない。
 */
class VoiceLoudness {
    companion object {
        const val LOW_CUT_HZ = 180f
        const val THRESHOLD_DB = -38f
        const val RATIO = 3f
        const val MAKEUP_DB = 21f
        const val QUIET_DB = -48f
        const val CEILING = 0.89f

        fun gainDb(level: Float): Float {
            val up = MAKEUP_DB - max(0f, level - THRESHOLD_DB) * (1 - 1 / RATIO)
            return if (level >= QUIET_DB) up else max(0f, up - (QUIET_DB - level) * 1.5f)
        }
    }

    /** 利用者が選ぶ音量 [0, 1]。 */
    @Volatile var volume = 1f
    var samples = 0L
        private set
    var limited = 0L
        private set

    private var filters = Biquad.butterworth(LOW_CUT_HZ, 48000f, high = true)
    private var power = 0f
    private var gain = 1f
    private var limit = 1f
    private var held = 1f
    private var hold = 0
    private var delay = FloatArray(1)
    private var at = 0
    private var attack = 0f
    private var release = 0f
    private var limitAttack = 0f
    private var limitRelease = 0f
    private var smoothVolume = 1f

    fun prepare(rate: Float) {
        filters = Biquad.butterworth(LOW_CUT_HZ, rate, high = true)
        fun pole(seconds: Float) = exp(-1 / (seconds * rate))
        attack = pole(0.005f)
        release = pole(0.15f)
        limitAttack = pole(0.0006f)
        limitRelease = pole(0.08f)
        // 3ms先を見て、山が来る前に下げ終える。
        delay = FloatArray(max(1, (rate * 0.003f).toInt()))
        at = 0
        power = 0f
        gain = 1f
        limit = 1f
        held = 1f
        hold = 0
        smoothVolume = volume
    }

    fun process(data: FloatArray, count: Int) {
        val target = volume.coerceIn(0f, 1f)
        for (i in 0 until count) {
            val x = filters[1].run(filters[0].run(data[i]))
            val energy = x * x
            val pole = if (energy > power) attack else release
            power = energy + pole * (power - energy)
            // log/pow は16標本に1回で足りる。
            if (i and 15 == 0) gain = 10f.pow(gainDb(10 * log10(power + 1e-10f)) / 20)
            val y = x * gain
            val old = delay[at]
            delay[at] = y
            at = if (at + 1 == delay.size) 0 else at + 1
            val need = if (abs(y) > CEILING) CEILING / abs(y) else 1f
            hold = if (need < held) delay.size else max(0, hold - 1)
            if (need < held || hold == 0) held = need
            limit = held + (if (held < limit) limitAttack else limitRelease) * (limit - held)
            if (limit < 0.98f) limited++
            smoothVolume += (target - smoothVolume) * 0.002f
            data[i] = (old * limit).coerceIn(-CEILING, CEILING) * smoothVolume
        }
        samples += count
    }
}

class Biquad private constructor(hz: Float, q: Float, rate: Float, high: Boolean) {
    companion object {
        /** 4次バターワース。2つを続けて通す。 */
        fun butterworth(hz: Float, rate: Float, high: Boolean) =
            arrayOf(Biquad(hz, 0.5412f, rate, high), Biquad(hz, 1.3066f, rate, high))
    }

    private val b0: Float
    private val b1: Float
    private val b2: Float
    private val a1: Float
    private val a2: Float
    private var z1 = 0f
    private var z2 = 0f

    init {
        val w = 2 * PI.toFloat() * hz / rate
        val alpha = sin(w) / (2 * q)
        val a0 = 1 + alpha
        b0 = (if (high) 1 + cos(w) else 1 - cos(w)) / 2 / a0
        b1 = b0 * (if (high) -2 else 2)
        b2 = b0
        a1 = -2 * cos(w) / a0
        a2 = (1 - alpha) / a0
    }

    fun run(x: Float): Float {
        val y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}
