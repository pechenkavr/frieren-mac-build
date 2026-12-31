package vpn.frieren.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.service.quicksettings.TileService
import android.view.View
import android.widget.RemoteViews
import io.flutter.plugin.common.EventChannel
import mobile.CoreCallback
import mobile.HostResolver
import mobile.Mobile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class FrierenVpnService : VpnService(), CoreCallback {
    companion object {
        const val ACTION_START = "vpn.frieren.app.START"
        const val ACTION_STOP = "vpn.frieren.app.STOP"
        const val ACTION_NEXT_SERVER = "vpn.frieren.app.NEXT_SERVER"
        const val EXTRA_REQUEST_JSON = "request_json"
        const val PREFS_NAME = "frieren_vpn_prefs"
        const val KEY_LAST_SERVER = "last_server_name"
        const val KEY_LAST_LOCALE = "last_locale"
        const val KEY_LAST_REQUEST_JSON = "last_request_json"
        const val KEY_GEO_DIR = "geo_dir"
        private const val KEY_SWITCH_NODES_JSON = "switch_nodes_json"
        private const val KEY_CURRENT_NODE_ID = "current_node_id"
        private const val CHANNEL_ID = "frieren_vpn_channel"
        private const val NOTIF_ID = 101
        private const val STATS_THROTTLE_MS = 3000L

        @Volatile
        var stateSink: EventChannel.EventSink? = null
        @Volatile
        var statsSink: EventChannel.EventSink? = null
        @Volatile
        var logSink: EventChannel.EventSink? = null
        @Volatile
        var progressSink: EventChannel.EventSink? = null

        @Volatile
        private var activeInstance: FrierenVpnService? = null

        fun isActiveOrConnecting(): Boolean {
            val inst = activeInstance
            if (inst != null) {
                if (inst.currentState == "connected" || inst.currentState == "connecting") {
                    return true
                }
            }
            val goState = runCatching {
                JSONObject(Mobile.getStatus()).optString("state", "disconnected")
            }.getOrDefault("disconnected")
            return goState == "connected" || goState == "connecting"
        }

        fun requestStopFromOutside(context: Context) {
            val appCtx = context.applicationContext
            val inst = activeInstance
            if (inst != null) {
                inst.initiateStop()
                return
            }
            // Fallback when the tile is tapped while the service reference is gone
            // (e.g. stale Go core state or OS restarted process). stopService is
            // permitted from background contexts on Android 12+.
            runCatching {
                appCtx.stopService(Intent(appCtx, FrierenVpnService::class.java))
            }
            Thread {
                runCatching { Mobile.stopVPN() }
                Handler(Looper.getMainLooper()).post {
                    runCatching { stateSink?.success("""{"state":"disconnected"}""") }
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    runCatching {
                        TileService.requestListeningState(
                            appCtx,
                            ComponentName(appCtx, FrierenTileService::class.java)
                        )
                    }
                }
            }.start()
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val tunnelExecutor = Executors.newSingleThreadExecutor()
    private val dnsExecutor = Executors.newCachedThreadPool()

    @Volatile
    private var opGeneration: Long = 0L
    @Volatile
    private var isTunnelActive: Boolean = false
    @Volatile
    private var currentState: String = "disconnected"
    @Volatile
    private var currentServerName: String = "FrierenVPN App"
    @Volatile
    private var currentNodeId: Long = -1L
    @Volatile
    private var hasMultipleServers: Boolean = false
    @Volatile
    private var currentModeLabel: String = "TUN"
    @Volatile
    private var isEn: Boolean = false
    @Volatile
    private var connectedElapsedBase: Long = 0L
    @Volatile
    private var lastRxBps: Long = 0L
    @Volatile
    private var lastTxBps: Long = 0L
    @Volatile
    private var lastRxTotal: Long = 0L
    @Volatile
    private var lastTxTotal: Long = 0L
    @Volatile
    private var lastNotifUpdateMs: Long = 0L

    private var cachedAvatarColor: Int = 0
    private var cachedAvatarBitmap: Bitmap? = null

    override fun onCreate() {
        super.onCreate()
        activeInstance = this
        Mobile.setCallback(this)
        Mobile.setHostResolver(object : HostResolver {
            override fun resolveHost(host: String): String {
                val future = dnsExecutor.submit<String> {
                    val addrs = InetAddress.getAllByName(host)
                    val v4 = addrs.filterIsInstance<Inet4Address>().mapNotNull { it.hostAddress }
                    val chosen = if (v4.isNotEmpty()) v4 else addrs.mapNotNull { it.hostAddress }
                    chosen.joinToString(",")
                }
                return runCatching {
                    future.get(1500, TimeUnit.MILLISECONDS)
                }.onFailure {
                    future.cancel(true)
                }.getOrDefault("")
            }
        })
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        isEn = prefs.getString(KEY_LAST_LOCALE, "ru") == "en"
        ensureChannel()
        val savedGeo = prefs.getString(KEY_GEO_DIR, null)
        val effectiveGeo = if (!savedGeo.isNullOrBlank()) savedGeo else File(filesDir, "geo").absolutePath
        runCatching { Mobile.setGeoDir(effectiveGeo) }
        currentServerName = prefs.getString(KEY_LAST_SERVER, "FrierenVPN App") ?: "FrierenVPN App"
        currentNodeId = prefs.getLong(KEY_CURRENT_NODE_ID, -1L)
        val nodesRaw = prefs.getString(KEY_SWITCH_NODES_JSON, null)
        hasMultipleServers = runCatching {
            nodesRaw != null && JSONArray(nodesRaw).length() > 1
        }.getOrDefault(false)
    }

    internal fun initiateStop() {
        val gen = ++opGeneration
        isTunnelActive = false
        currentState = "disconnected"
        lastRxBps = 0L
        lastTxBps = 0L
        mainHandler.post {
            stopForeground(STOP_FOREGROUND_REMOVE)
            val nm = getSystemService(NotificationManager::class.java)
            nm?.cancel(NOTIF_ID)
            requestTileRefresh()
        }
        tunnelExecutor.execute { stopTunnelWork(gen) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                initiateStop()
            }
            ACTION_NEXT_SERVER -> {
                // Redirect user into the app instead of cycling servers blindly in the background
                val openApp = Intent(this, MainActivity::class.java).apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP
                    )
                    putExtra("open_servers", true)
                }
                runCatching { startActivity(openApp) }
            }
            ACTION_START -> {
                val raw = intent.getStringExtra(EXTRA_REQUEST_JSON) ?: return START_NOT_STICKY
                val gen = ++opGeneration
                val cleanedRaw = parseDisplayMeta(raw)
                currentState = "connecting"
                connectedElapsedBase = SystemClock.elapsedRealtime()
                lastRxBps = 0L
                lastTxBps = 0L
                lastRxTotal = 0L
                lastTxTotal = 0L

                val notif = buildNotification()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    startForeground(
                        NOTIF_ID,
                        notif,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                    )
                } else {
                    startForeground(NOTIF_ID, notif)
                }
                tunnelExecutor.execute { startTunnel(cleanedRaw, gen) }
            }
        }
        return START_NOT_STICKY
    }

    private fun parseDisplayMeta(requestJson: String): String {
        return runCatching {
            val req = JSONObject(requestJson)
            val srv = req.optString("server_name", "").trim()
            if (srv.isNotEmpty()) currentServerName = srv
            val nodeId = req.optLong("node_id", -1L)
            if (nodeId > 0L) currentNodeId = nodeId
            val loc = req.optString("locale", "").trim()
            if (loc.isNotEmpty()) isEn = (loc == "en")
            val mode = req.optString("tunnel_mode", "tun")
            currentModeLabel = if (mode == "system_proxy") "Proxy" else "TUN"

            val editor = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
                .putString(KEY_LAST_SERVER, currentServerName)
                .putLong(KEY_CURRENT_NODE_ID, currentNodeId)
                .putString(KEY_LAST_LOCALE, if (isEn) "en" else "ru")

            val switchNodes = req.optJSONArray("switch_nodes")
            if (switchNodes != null) {
                hasMultipleServers = switchNodes.length() > 1
                editor.putString(KEY_SWITCH_NODES_JSON, switchNodes.toString())
                req.remove("switch_nodes")
            }

            val cleaned = req.toString()
            editor.putString(KEY_LAST_REQUEST_JSON, cleaned)
            editor.apply()
            cleaned
        }.getOrDefault(requestJson)
    }

    private fun startTunnel(requestJson: String, gen: Long) {
        if (gen != opGeneration) return

        // Tear down any previous Go tunnel + detached TUN fd completely BEFORE calling builder.establish(),
        // preventing kernel FD number reuse collisions and Android fdsan SIGABRT double-close crashes.
        runCatching { Mobile.stopVPN() }
        runCatching { Thread.sleep(220) }
        if (gen != opGeneration) return

        val req = JSONObject(requestJson)
        val perApp = req.optJSONObject("per_app")
        val mode = perApp?.optString("mode", "off") ?: "off"
        val appIds = perApp?.optJSONArray("identifiers")
        val ipv6Mode = req.optJSONObject("advanced")?.optString("ipv6_mode", "prefer_v4") ?: "prefer_v4"

        val builder = Builder()
            .setSession("FrierenVPN App")
            .setMtu(1280)
            .addAddress("172.19.0.1", 30)
            .addRoute("0.0.0.0", 0)
            .addAddress("fdfe:dcba:9876::1", 126)
            .addRoute("::", 0)
            .addDnsServer("1.1.1.1")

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

        val pfd = builder.establish()
        // Transfer sole FD ownership to Go tun2socks/fdbased via detachFd() so Kotlin never double-closes it.
        val fd = pfd?.detachFd() ?: -1
        if (fd < 0) {
            isTunnelActive = false
            val errMsg = if (isEn) "Failed to establish TUN interface" else "Не удалось создать TUN-интерфейс"
            currentState = "error"
            onState("""{"state":"error","error_code":"TUN_FAIL","error_message":"$errMsg"}""")
            mainHandler.post {
                if (gen == opGeneration) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    requestTileRefresh()
                    stopSelf()
                }
            }
            return
        }

        val tunObj = req.optJSONObject("tun") ?: JSONObject()
        tunObj.put("fd", fd)
        tunObj.put("mtu", 1280)
        req.put("tun", tunObj)
        // Android always runs over the VpnService TUN FD (never desktop xray_tun / sing_box / system_proxy)
        req.put("tunnel_mode", "tun")

        isTunnelActive = true
        val resRaw = runCatching { Mobile.startVPN(req.toString()) }.getOrElse {
            JSONObject().put("error", it.message ?: "startVPN failed").toString()
        }
        val errText = runCatching { JSONObject(resRaw).optString("error", "") }.getOrDefault("")
        if (errText.isNotEmpty() || gen != opGeneration) {
            isTunnelActive = false
            if (gen != opGeneration) {
                runCatching { Mobile.stopVPN() }
                return
            }
            currentState = "error"
            val escaped = JSONObject.quote(errText)
            onState("""{"state":"error","error_code":"START_FAIL","error_message":$escaped}""")
            mainHandler.post {
                if (gen == opGeneration) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    requestTileRefresh()
                    stopSelf()
                }
            }
            return
        }

        currentState = "connected"
        connectedElapsedBase = SystemClock.elapsedRealtime()
        mainHandler.post {
            refreshNotification(force = true)
            requestTileRefresh()
        }
    }

    private fun stopTunnelWork(gen: Long) {
        isTunnelActive = false
        runCatching { Mobile.stopVPN() }
        onState("""{"state":"disconnected"}""")
        mainHandler.post {
            if (gen == opGeneration && currentState == "disconnected") {
                stopForeground(STOP_FOREGROUND_REMOVE)
                requestTileRefresh()
                stopSelf()
            }
        }
    }

    override fun onRevoke() {
        val gen = ++opGeneration
        isTunnelActive = false
        currentState = "disconnected"
        tunnelExecutor.execute { stopTunnelWork(gen) }
        super.onRevoke()
    }

    override fun onDestroy() {
        if (activeInstance === this) {
            activeInstance = null
        }
        opGeneration++
        isTunnelActive = false
        currentState = "disconnected"
        runCatching { Mobile.clearCallback() }
        tunnelExecutor.execute { runCatching { Mobile.stopVPN() } }
        mainHandler.post {
            runCatching { stateSink?.success("""{"state":"disconnected"}""") }
            requestTileRefresh()
        }
        super.onDestroy()
    }

    override fun onState(statusJSON: String) {
        runCatching {
            val st = JSONObject(statusJSON).optString("state", "")
            if (st.isNotEmpty() && st != currentState) {
                currentState = st
                if (st == "connected") {
                    connectedElapsedBase = SystemClock.elapsedRealtime()
                }
                mainHandler.post {
                    if (st == "connected" || st == "connecting" || st == "error") {
                        refreshNotification(force = true)
                    }
                    requestTileRefresh()
                }
            }
        }
        mainHandler.post { runCatching { stateSink?.success(statusJSON) } }
    }

    override fun onStats(statsJSON: String) {
        runCatching {
            val js = JSONObject(statsJSON)
            lastRxBps = js.optLong("rx_bps", 0L)
            lastTxBps = js.optLong("tx_bps", 0L)
            lastRxTotal = js.optLong("rx_total", 0L)
            lastTxTotal = js.optLong("tx_total", 0L)
            if (currentState == "connected") {
                mainHandler.post { refreshNotification(force = false) }
            }
        }
        mainHandler.post { runCatching { statsSink?.success(statsJSON) } }
    }

    override fun onLog(logJSON: String) {
        mainHandler.post { runCatching { logSink?.success(logJSON) } }
    }

    override fun onProgress(progressJSON: String) {
        mainHandler.post { runCatching { progressSink?.success(progressJSON) } }
    }

    override fun protectSocket(fd: Long): Boolean {
        if (!isTunnelActive) return true
        return runCatching { protect(fd.toInt()) }.getOrDefault(true)
    }

    private fun requestTileRefresh() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            runCatching {
                TileService.requestListeningState(
                    this,
                    ComponentName(this, FrierenTileService::class.java)
                )
            }
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NotificationManager::class.java)
            val ch = NotificationChannel(
                CHANNEL_ID,
                "FrierenVPN App",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = if (isEn) "Active VPN tunnel status and traffic" else "Статус активного VPN-туннеля и трафик"
                setShowBadge(false)
            }
            nm.createNotificationChannel(ch)
        }
    }

    private fun refreshNotification(force: Boolean) {
        val now = SystemClock.elapsedRealtime()
        if (!force) {
            val pm = getSystemService(PowerManager::class.java)
            if (pm != null && !pm.isInteractive) {
                return
            }
            if ((now - lastNotifUpdateMs) < STATS_THROTTLE_MS) {
                return
            }
        }
        lastNotifUpdateMs = now
        val nm = getSystemService(NotificationManager::class.java)
        nm.notify(NOTIF_ID, buildNotification())
    }

    private fun buildNotification(): Notification {
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val openActivityIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            openActivityIntent,
            pendingFlags
        )
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, FrierenVpnService::class.java).apply { action = ACTION_STOP },
            pendingFlags
        )
        // Pressing "⇄ Сервер" opens the app so user can choose any server cleanly
        val switchServersIntent = PendingIntent.getActivity(
            this,
            2,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("open_servers", true)
            },
            pendingFlags
        )

        val monoPrimary = getColor(R.color.frieren_mana_violet)
        val liveSage = getColor(R.color.frieren_shield_teal)
        val champagne = getColor(R.color.frieren_staff_gold)
        val crimson = getColor(R.color.frieren_mimic_crimson)

        val stateAccentColor = when (currentState) {
            "connected" -> liveSage
            "error" -> crimson
            else -> champagne
        }
        val avatarRingColor = when (currentState) {
            "error" -> crimson
            else -> monoPrimary
        }

        val stateLabel = when (currentState) {
            "connected" -> if (isEn) "Connected • Protection active" else "Подключено • Защита активна"
            "connecting" -> if (isEn) "Connecting..." else "Подключение..."
            "error" -> if (isEn) "Connection error" else "Ошибка подключения"
            else -> if (isEn) "Disconnected" else "Отключено"
        }

        val downSpeedStr = "${fmtBytes(lastRxBps)}/s"
        val upSpeedStr = "${fmtBytes(lastTxBps)}/s"
        val totalTrafficStr = "${if (isEn) "Total" else "Всего"}: ${fmtBytes(lastRxTotal + lastTxTotal)}"

        val avatarBmp = getStyledAvatar(avatarRingColor)
        val runningTimer = currentState == "connected" && connectedElapsedBase > 0L

        val compact = RemoteViews(packageName, R.layout.notification_frieren_compact).apply {
            setImageViewBitmap(R.id.iv_avatar, avatarBmp)
            setTextViewText(R.id.tv_server, currentServerName)
            setTextViewText(R.id.tv_status_badge, currentModeLabel)
            setTextColor(R.id.tv_status_badge, monoPrimary)
            setTextViewText(
                R.id.tv_speed_compact,
                if (currentState == "connected") "↓ $downSpeedStr  •  ↑ $upSpeedStr" else stateLabel
            )
            if (runningTimer) {
                setViewVisibility(R.id.ch_timer, View.VISIBLE)
                setChronometer(R.id.ch_timer, connectedElapsedBase, null, true)
            } else {
                setViewVisibility(R.id.ch_timer, View.GONE)
            }
        }

        val disconnectTitle = if (isEn) "Disconnect" else "Отключить"
        val openTitle = if (isEn) "Open" else "Открыть"
        val switchServerTitle = if (isEn) "⇄ Server" else "⇄ Сервер"

        val expanded = RemoteViews(packageName, R.layout.notification_frieren_expanded).apply {
            setImageViewBitmap(R.id.iv_avatar_big, avatarBmp)
            setTextViewText(R.id.tv_server_big, currentServerName)
            setTextViewText(R.id.tv_state_sub, stateLabel)
            setTextColor(R.id.tv_state_sub, stateAccentColor)
            setTextViewText(R.id.tv_mode_chip, currentModeLabel)
            if (runningTimer) {
                setViewVisibility(R.id.ch_timer_big, View.VISIBLE)
                setChronometer(R.id.ch_timer_big, connectedElapsedBase, null, true)
            } else {
                setViewVisibility(R.id.ch_timer_big, View.GONE)
            }
            setTextViewText(R.id.tv_down_rate, "↓ $downSpeedStr")
            setTextViewText(R.id.tv_up_rate, "↑ $upSpeedStr")
            setTextViewText(R.id.tv_total_traffic, totalTrafficStr)

            setViewVisibility(
                R.id.btn_switch_server,
                if (hasMultipleServers) View.VISIBLE else View.GONE
            )
            setTextViewText(R.id.btn_switch_server, switchServerTitle)
            setTextViewText(R.id.btn_disconnect, disconnectTitle)
            setTextViewText(R.id.btn_open, openTitle)

            setOnClickPendingIntent(R.id.btn_switch_server, switchServersIntent)
            setOnClickPendingIntent(R.id.btn_disconnect, stopIntent)
            setOnClickPendingIntent(R.id.btn_open, openIntent)
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setContentTitle("FrierenVPN App • $currentServerName")
            .setContentText("$stateLabel • ↓ $downSpeedStr ↑ $upSpeedStr")
            .setSmallIcon(R.drawable.ic_frieren_tile)
            .setColor(monoPrimary)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            builder
                .setStyle(Notification.DecoratedCustomViewStyle())
                .setCustomContentView(compact)
                .setCustomBigContentView(expanded)
        } else {
            @Suppress("DEPRECATION")
            builder.addAction(R.drawable.ic_frieren_stop, disconnectTitle, stopIntent)
        }

        return builder.build()
    }

    private fun getStyledAvatar(accentColor: Int): Bitmap {
        val existing = cachedAvatarBitmap
        if (existing != null && cachedAvatarColor == accentColor) {
            return existing
        }
        val sizePx = 128
        val src = BitmapFactory.decodeResource(resources, R.drawable.frieren_notif_avatar)
            ?: return Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val scaled = Bitmap.createScaledBitmap(src, sizePx, sizePx, true)
        val out = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)

        val radius = sizePx * 0.24f
        val rect = RectF(0f, 0f, sizePx.toFloat(), sizePx.toFloat())
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        canvas.drawRoundRect(rect, radius, radius, paint)
        paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        canvas.drawBitmap(scaled, Rect(0, 0, sizePx, sizePx), rect, paint)

        // Subtle minimalist Frieren hairline frame
        val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 3f
            color = accentColor
            alpha = 185
        }
        val insetRect = RectF(2.5f, 2.5f, sizePx - 2.5f, sizePx - 2.5f)
        canvas.drawRoundRect(insetRect, radius - 2f, radius - 2f, borderPaint)

        cachedAvatarColor = accentColor
        cachedAvatarBitmap = out
        return out
    }

    private fun fmtBytes(bytes: Long): String {
        if (bytes < 1024L) return "$bytes B"
        if (bytes < 1024L * 1024L) return String.format("%.1f KB", bytes / 1024.0)
        if (bytes < 1024L * 1024L * 1024L) return String.format("%.1f MB", bytes / (1024.0 * 1024.0))
        return String.format("%.2f GB", bytes / (1024.0 * 1024.0 * 1024.0))
    }
}
