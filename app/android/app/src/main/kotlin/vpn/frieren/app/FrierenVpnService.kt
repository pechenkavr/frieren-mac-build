package vpn.frieren.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.EventChannel
import mobile.CoreCallback
import mobile.Mobile
import org.json.JSONObject

class FrierenVpnService : VpnService(), CoreCallback {
    companion object {
        const val ACTION_START = "vpn.frieren.app.START"
        const val ACTION_STOP = "vpn.frieren.app.STOP"
        const val EXTRA_REQUEST_JSON = "request_json"
        private const val CHANNEL_ID = "frieren_vpn_channel"
        private const val NOTIF_ID = 101

        @Volatile
        var stateSink: EventChannel.EventSink? = null
        @Volatile
        var statsSink: EventChannel.EventSink? = null
        @Volatile
        var logSink: EventChannel.EventSink? = null
        @Volatile
        var progressSink: EventChannel.EventSink? = null
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var tunInterface: ParcelFileDescriptor? = null

    override fun onCreate() {
        super.onCreate()
        Mobile.setCallback(this)
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> stopTunnel()
            ACTION_START -> {
                val raw = intent.getStringExtra(EXTRA_REQUEST_JSON) ?: return START_NOT_STICKY
                val notif = buildNotification("Подключение маны...")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    startForeground(
                        NOTIF_ID,
                        notif,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                    )
                } else {
                    startForeground(NOTIF_ID, notif)
                }
                Thread { startTunnel(raw) }.start()
            }
        }
        return START_STICKY
    }

    private fun startTunnel(requestJson: String) {
        val req = JSONObject(requestJson)
        val perApp = req.optJSONObject("per_app")
        val mode = perApp?.optString("mode", "off") ?: "off"
        val appIds = perApp?.optJSONArray("identifiers")

        val ipv6Mode = req.optJSONObject("advanced")?.optString("ipv6_mode", "prefer_v4") ?: "prefer_v4"

        val builder = Builder()
            .setSession("FrierenVPN")
            .setMtu(1500)
            .addAddress("172.19.0.1", 30)
            .addRoute("0.0.0.0", 0)
            .addDnsServer("1.1.1.1")

        if (ipv6Mode == "enable") {
            builder.addAddress("fdfe:dcba:9876::1", 126)
            builder.addRoute("::", 0)
        }

        if (mode == "allow" && appIds != null && appIds.length() > 0) {
            for (i in 0 until appIds.length()) {
                runCatching { builder.addAllowedApplication(appIds.getString(i)) }
            }
        } else {
            // Never route FrierenVPN's own sockets back into TUN
            runCatching { builder.addDisallowedApplication(packageName) }
            if (mode == "bypass" && appIds != null) {
                for (i in 0 until appIds.length()) {
                    runCatching { builder.addDisallowedApplication(appIds.getString(i)) }
                }
            }
        }

        tunInterface?.close()
        tunInterface = builder.establish()
        val fd = tunInterface?.fd ?: -1
        if (fd < 0) {
            onState("""{"state":"error","error_code":"TUN_FAIL","error_message":"Не удалось создать TUN-интерфейс"}""")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }

        val tunObj = req.optJSONObject("tun") ?: JSONObject()
        tunObj.put("fd", fd)
        req.put("tun", tunObj)

        Mobile.startVPN(req.toString())
        updateNotification("Защита активна")
    }

    private fun stopTunnel() {
        Mobile.stopVPN()
        runCatching { tunInterface?.close() }
        tunInterface = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onRevoke() {
        stopTunnel()
        super.onRevoke()
    }

    override fun onDestroy() {
        runCatching { tunInterface?.close() }
        super.onDestroy()
    }

    override fun onState(statusJSON: String) {
        mainHandler.post { stateSink?.success(statusJSON) }
    }

    override fun onStats(statsJSON: String) {
        mainHandler.post { statsSink?.success(statsJSON) }
    }

    override fun onLog(logJSON: String) {
        mainHandler.post { logSink?.success(logJSON) }
    }

    override fun onProgress(progressJSON: String) {
        mainHandler.post { progressSink?.success(progressJSON) }
    }

    override fun protectSocket(fd: Long): Boolean {
        return protect(fd.toInt())
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NotificationManager::class.java)
            val ch = NotificationChannel(
                CHANNEL_ID,
                "FrierenVPN",
                NotificationManager.IMPORTANCE_LOW
            )
            nm.createNotificationChannel(ch)
        }
    }

    private fun buildNotification(text: String): Notification {
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE
        )
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, FrierenVpnService::class.java).apply { action = ACTION_STOP },
            PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("FrierenVPN")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentIntent(openIntent)
            .addAction(Notification.Action.Builder(null, "Отключить", stopIntent).build())
            .setOngoing(true)
            .build()
    }

    private fun updateNotification(text: String) {
        val nm = getSystemService(NotificationManager::class.java)
        nm.notify(NOTIF_ID, buildNotification(text))
    }
}
