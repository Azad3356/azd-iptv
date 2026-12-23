package com.azd.azd_iptv

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.*
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.util.Rational
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var ch: MethodChannel? = null
    private var auto = false
    private var playing = false
    private var ratio = 16 to 9
    private val pipOk get() = Build.VERSION.SDK_INT >= 26 && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    private val toggle = object : BroadcastReceiver() { override fun onReceive(c: Context?, i: Intent?) { ch?.invokeMethod("pipToggle", null) } }

    override fun configureFlutterEngine(e: FlutterEngine) {
        super.configureFlutterEngine(e)
        ch = MethodChannel(e.dartExecutor.binaryMessenger, "azd/native").also { it.setMethodCallHandler(::call) }
        ContextCompat.registerReceiver(this, toggle, IntentFilter(TOGGLE), ContextCompat.RECEIVER_NOT_EXPORTED)
    }
    override fun onDestroy() { try { unregisterReceiver(toggle) } catch (_: IllegalArgumentException) {}; super.onDestroy() }

    private fun call(c: MethodCall, r: MethodChannel.Result) {
        when (c.method) {
            "pipSupported" -> r.success(pipOk)
            "pipState" -> {
                auto = c.argument<Boolean>("auto") == true; playing = c.argument<Boolean>("playing") == true
                ratio = (c.argument<Int>("w") ?: 16) to (c.argument<Int>("h") ?: 9)
                if (Build.VERSION.SDK_INT >= 26 && pipOk) try { setPictureInPictureParams(params()) } catch (_: RuntimeException) {}
                r.success(null)
            }
            "pipEnter" -> r.success(enter())
            "keepAlive" -> { KeepAliveService.set(this, c.arguments as String?); r.success(null) }
            "external" -> r.success(external(c))
            else -> r.notImplemented()
        }
    }

    // --- kucuk pencere
    private fun params(): PictureInPictureParams {
        check(Build.VERSION.SDK_INT >= 26)
        val (w, h) = ratio; val q = if (w <= 0 || h <= 0) 1.777 else w.toDouble() / h
        val b = PictureInPictureParams.Builder().setAspectRatio(if (q > 2.39 || q < 0.42) Rational(16, 9) else Rational((q * 1000).toInt(), 1000)) // sistem siniri 2.39:1
        val icon = if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play; val name = if (playing) "Duraklat" else "Oynat"
        b.setActions(listOf(RemoteAction(Icon.createWithResource(this, icon), name, name, PendingIntent.getBroadcast(this, 1, Intent(TOGGLE).setPackage(packageName), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))))
        if (Build.VERSION.SDK_INT >= 31) b.setAutoEnterEnabled(auto && playing).setSeamlessResizeEnabled(true)
        return b.build()
    }
    private fun enter(): Boolean = pipOk && try { Build.VERSION.SDK_INT >= 26 && enterPictureInPictureMode(params()) } catch (_: RuntimeException) { false }
    override fun onUserLeaveHint() { super.onUserLeaveHint(); if (Build.VERSION.SDK_INT in 26..30 && auto && playing) enter() }
    override fun onPictureInPictureModeChanged(on: Boolean, c: Configuration) { super.onPictureInPictureModeChanged(on, c); ch?.invokeMethod("pip", on) }

    // --- harici oynatici: VLC, MX Player, Just Player, mpv ... (baslik, konum ve istek basliklari ortak adlarla)
    private fun external(c: MethodCall): Boolean {
        val i = Intent(Intent.ACTION_VIEW); val path = c.argument<String>("path"); val title = c.argument<String>("title") ?: ""
        val uri = if (path != null) FileProvider.getUriForFile(this, "$packageName.dosya", File(path)) else Uri.parse(c.argument<String>("url"))
        i.setDataAndType(uri, "video/*").putExtra("title", title)
        if (path != null) i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION).setClipData(ClipData.newRawUri(null, uri))
        val pos = c.argument<Int>("pos") ?: 0; if (pos > 0) i.putExtra("position", pos).putExtra("from_start", false)
        c.argument<Map<String, String>>("headers")?.let { m -> i.putExtra("headers", m.flatMap { listOf(it.key, it.value) }.toTypedArray()); m["User-Agent"]?.let { i.putExtra("User-Agent", it) } }
        return try { startActivity(Intent.createChooser(i, title).putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(this, MainActivity::class.java)))); true } catch (_: ActivityNotFoundException) { false }
    }
    private companion object { const val TOGGLE = "com.azd.iptv.PIP_TOGGLE" }
}
