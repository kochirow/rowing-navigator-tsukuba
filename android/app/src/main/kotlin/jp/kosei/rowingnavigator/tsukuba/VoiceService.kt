package jp.kosei.rowingnavigator.tsukuba

import android.app.*
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PowerManager

/**
 * 通話中だけ動き、画面を消しても声を受け取り続ける。話せるのは画面を開いているときだけ
 * なので、裏でマイクを使う許可は求めない。
 */
class VoiceService : Service() {
    companion object {
        private const val CHANNEL = "voice_call"
        private const val ID = 7016
        private var wanted = false
        private var active = false

        fun start(context: Context) {
            wanted = true
            if (active) return
            // 画面を閉じている間は断られることがある。通話はそのまま続ける。
            runCatching { context.startService(Intent(context, VoiceService::class.java)) }
        }

        fun stop(context: Context) {
            wanted = false
            context.stopService(Intent(context, VoiceService::class.java))
        }
    }

    private var lock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!wanted) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (active) return START_NOT_STICKY
        try {
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                (getSystemService(NOTIFICATION_SERVICE) as NotificationManager)
                    .createNotificationChannel(NotificationChannel(
                        CHANNEL, "通話中", NotificationManager.IMPORTANCE_LOW))
                Notification.Builder(this, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val open = PendingIntent.getActivity(this, ID, Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            startForeground(ID, builder.setOngoing(true).setSmallIcon(applicationInfo.icon)
                .setContentIntent(open).setContentTitle("通話に参加中")
                .setContentText("チームの声を受信しています。").build())
            active = true
            lock = (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "RowingNavigator:Voice")
                .also { it.acquire() }
        } catch (_: Exception) {
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        active = false
        lock?.let { if (it.isHeld) it.release() }
        lock = null
        super.onDestroy()
    }
}
