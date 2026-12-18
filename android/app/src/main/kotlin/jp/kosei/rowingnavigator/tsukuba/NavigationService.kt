package jp.kosei.rowingnavigator.tsukuba

import android.Manifest
import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.*
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import io.flutter.plugin.common.MethodChannel

/** One owner per navigation. Geolocator can detach without ending this lease. */
class NavigationService : Service() {
    companion object {
        private const val CHANNEL = "navigation_location"
        private const val LEASE = 120_000L
        private var active: NavigationService? = null
        private var requested: String? = null
        private var failure: String? = null
        private var changedAt = 0L

        // Android O+ reports only our own services, which is all we need.
        @Suppress("DEPRECATION")
        private fun pluginForeground(am: ActivityManager): Boolean? = runCatching {
            am.getRunningServices(64).firstOrNull {
                it.service.className == "com.baseflow.geolocator.GeolocatorLocationService"
            }?.foreground
        }.getOrNull()

        fun command(context: Context, action: String, id: String, result: MethodChannel.Result) {
            val app = context.applicationContext
            val intent = Intent(app, NavigationService::class.java).putExtra("owner", id)
            try {
                if (action == "stop" || action == "fallback") {
                    if (action == "stop" && (requested == null || requested == id)) {
                        app.getSharedPreferences("navigation_lease", Context.MODE_PRIVATE)
                            .edit().putBoolean("running", false).apply()
                    }
                    if (requested == id) {
                        requested = null
                        active?.release()
                        app.stopService(intent)
                    }
                    result.success(null)
                    return
                }
                val lm = app.getSystemService(LOCATION_SERVICE) as LocationManager
                val enabled = LocationManagerCompat.isLocationEnabled(lm)
                val allowed = listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
                    .any { ContextCompat.checkSelfPermission(app, it) == PackageManager.PERMISSION_GRANTED }
                val am = app.getSystemService(ACTIVITY_SERVICE) as ActivityManager
                val pm = app.getSystemService(POWER_SERVICE) as PowerManager
                if (action == "start" && active?.owner != id) {
                    if (allowed && enabled) {
                        requested = id
                        failure = null
                        // Dart requests this only while resumed. Use a normal start so a
                        // cancellation or a rejected promotion cannot leave an outstanding
                        // foreground-start deadline. Promote immediately in onStartCommand.
                        if (app.startService(intent) == null) {
                            requested = null
                            failure = "service_unavailable"
                        }
                    } else failure = "location_unavailable"
                }
                val service = active?.takeIf { it.owner == id }
                val expired = service != null && service.lock?.isHeld != true
                if (action == "renew") service?.renew()
                val history = app.getSharedPreferences("navigation_lease", Context.MODE_PRIVATE)
                val unfinished = action == "begin" && history.getBoolean("running", false)
                if (action == "begin") history.edit().putBoolean("running", true).apply()
                val previousReason = if (action == "begin" && Build.VERSION.SDK_INT >= 30)
                    runCatching { am.getHistoricalProcessExitReasons(null, 0, 1).firstOrNull()?.reason }.getOrNull()
                    else null
                result.success(mapOf(
                    "elapsedRealtime" to SystemClock.elapsedRealtime(), "uptime" to SystemClock.uptimeMillis(),
                    "pluginForeground" to pluginForeground(am),
                    "foreground" to (service != null), "held" to (service?.lock?.isHeld == true),
                    "unfinished" to unfinished, "expired" to expired, "changedAt" to changedAt, "failure" to failure,
                    "permission" to allowed, "enabled" to enabled,
                    "restricted" to if (Build.VERSION.SDK_INT >= 28) am.isBackgroundRestricted else null,
                    "ignoringOptimizations" to pm.isIgnoringBatteryOptimizations(app.packageName),
                    "lastExit" to previousReason
                ))
            } catch (e: Exception) {
                result.error("navigation", e.javaClass.simpleName, null)
            }
        }
    }

    private var owner: String? = null
    private var lock: PowerManager.WakeLock? = null
    private val handler = Handler(Looper.getMainLooper())
    private val expire = Runnable { release(); stopSelf() }

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val id = intent?.getStringExtra("owner")
        if (id == null || id != requested) {
            if (requested == null) stopSelf(startId)
            return START_NOT_STICKY
        }
        try {
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                manager.createNotificationChannel(NotificationChannel(CHANNEL, "航行中の位置情報", NotificationManager.IMPORTANCE_LOW))
                Notification.Builder(this, CHANNEL)
            } else Notification.Builder(this)
            val open = PendingIntent.getActivity(this, 7015, Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            startForeground(7015, builder.setOngoing(true).setSmallIcon(applicationInfo.icon)
                .setContentIntent(open).setContentTitle("Rowing Navigator").setContentText("航行中です。位置情報を使用しています。").build())
            owner = id
            active = this
            changedAt = SystemClock.elapsedRealtime()
            renew()
        } catch (e: Exception) {
            failure = e.javaClass.simpleName
            release()
            stopSelf(startId)
        }
        return START_NOT_STICKY
    }

    private fun renew() {
        val wake = lock ?: (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "RowingNavigator:Navigation")
            .also { it.setReferenceCounted(false); lock = it }
        if (!wake.isHeld) changedAt = SystemClock.elapsedRealtime()
        wake.acquire(LEASE)
        handler.removeCallbacks(expire)
        handler.postDelayed(expire, LEASE)
    }

    private fun release() {
        handler.removeCallbacks(expire)
        if (active === this) active = null
        owner = null
        lock?.let { if (it.isHeld) it.release() }
        lock = null
        stopForeground(true)
    }

    override fun onDestroy() {
        release()
        super.onDestroy()
    }
}
