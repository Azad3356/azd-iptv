package com.azd.azd_iptv

import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/** Kayit ya da canli yansitma surerken uygulamanin arka planda durdurulmasini onler. */
class KeepAliveService : Service() {
    private var cpu: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null
    override fun onBind(i: Intent?): IBinder? = null

    override fun onStartCommand(i: Intent?, flags: Int, id: Int): Int {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) nm.createNotificationChannel(NotificationChannel(CH, "Kayıt ve yansıtma", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE)
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CH) else Notification.Builder(this)
        val n = b.setSmallIcon(android.R.drawable.ic_media_play).setContentTitle("AZD IPTV").setContentText(i?.getStringExtra("t") ?: "").setOngoing(true).setContentIntent(open).build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(7, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) else startForeground(7, n)
        if (cpu == null) {
            cpu = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "azd:kayit").apply { acquire(12 * 60 * 60 * 1000L) }
            @Suppress("DEPRECATION")
            wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager).createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "azd:kayit").apply { acquire() }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() { cpu?.let { if (it.isHeld) it.release() }; wifi?.let { if (it.isHeld) it.release() }; super.onDestroy() }
    /** Uygulama son kullanilanlardan silindi: Dart kodu durdu, bildirim yalniz kalmasin. */
    override fun onTaskRemoved(i: Intent?) { stopSelf() }

    companion object {
        private const val CH = "azd_kayit"
        fun set(c: Context, t: String?) {
            val i = Intent(c, KeepAliveService::class.java)
            if (t == null) { c.stopService(i); return }
            i.putExtra("t", t)
            try { if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i) } catch (_: IllegalStateException) { /* arka plandan baslatilamaz; kayit on planda surer */ }
        }
    }
}
