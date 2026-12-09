package vpn.frieren.app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import mobile.HostResolver
import mobile.Mobile
import mobile.ProgressCallback
import org.json.JSONArray
import org.json.JSONObject
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "vpn.frieren.app/methods"
        private const val STATE_CHANNEL = "vpn.frieren.app/state"
        private const val STATS_CHANNEL = "vpn.frieren.app/stats"
        private const val LOGS_CHANNEL = "vpn.frieren.app/logs"
        private const val PROGRESS_CHANNEL = "vpn.frieren.app/progress"
        private const val VPN_PREPARE_REQ = 10042
        private const val NOTIF_PERM_REQ = 10043
    }

    private fun ensureNotificationPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIF_PERM_REQ)
            }
        }
    }

    private var pendingStartJson: String? = null
    private var pendingResult: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val dnsExecutor = Executors.newCachedThreadPool()
    private val progressBridge = object : ProgressCallback {
        override fun onProgress(progressJSON: String) {
            mainHandler.post { FrierenVpnService.progressSink?.success(progressJSON) }
        }
    }
    private val hostResolverBridge = object : HostResolver {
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
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, STATE_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    FrierenVpnService.stateSink = events
                }
                override fun onCancel(arguments: Any?) {
                    FrierenVpnService.stateSink = null
                }
            }
        )

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, STATS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    FrierenVpnService.statsSink = events
                }
                override fun onCancel(arguments: Any?) {
                    FrierenVpnService.statsSink = null
                }
            }
        )

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, LOGS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    FrierenVpnService.logSink = events
                }
                override fun onCancel(arguments: Any?) {
                    FrierenVpnService.logSink = null
                }
            }
        )

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, PROGRESS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    FrierenVpnService.progressSink = events
                }
                override fun onCancel(arguments: Any?) {
                    FrierenVpnService.progressSink = null
                }
            }
        )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "initCore" -> {
                        val geoDir = call.argument<String>("geo_dir") ?: ""
                        if (geoDir.isNotEmpty()) {
                            Mobile.setGeoDir(geoDir)
                            getSharedPreferences(FrierenVpnService.PREFS_NAME, MODE_PRIVATE)
                                .edit()
                                .putString(FrierenVpnService.KEY_GEO_DIR, geoDir)
                                .apply()
                        }
                        Mobile.setProgressCallback(progressBridge)
                        Mobile.setHostResolver(hostResolverBridge)
                        result.success(true)
                    }
                    "startVpn" -> {
                        ensureNotificationPermission()
                        val reqJson = call.argument<String>("request_json") ?: "{}"
                        val prep = VpnService.prepare(this)
                        if (prep != null) {
                            pendingStartJson = reqJson
                            pendingResult = result
                            startActivityForResult(prep, VPN_PREPARE_REQ)
                        } else {
                            startVpnService(reqJson)
                            result.success(Mobile.getStatus())
                        }
                    }
                    "stopVpn" -> {
                        val stopIntent = Intent(this, FrierenVpnService::class.java).apply {
                            action = FrierenVpnService.ACTION_STOP
                        }
                        startService(stopIntent)
                        result.success("""{"state":"disconnected"}""")
                    }
                    "getStatus" -> result.success(Mobile.getStatus())
                    "coreVersion" -> result.success(Mobile.coreVersion())
                    "recentLogs" -> result.success(Mobile.recentLogs())
                    "parseInput" -> {
                        val raw = call.argument<String>("raw_input") ?: ""
                        val hwid = call.argument<String>("local_hwid") ?: ""
                        result.success(Mobile.parseInput(raw, hwid))
                    }
                    "fetchSubscription" -> {
                        val reqJson = call.argument<String>("request_json") ?: "{}"
                        Thread {
                            val res = Mobile.fetchSubscription(reqJson)
                            runOnUiThread { result.success(res) }
                        }.start()
                    }
                    "pingBatch" -> {
                        val reqJson = call.argument<String>("request_json") ?: "{}"
                        Thread {
                            val res = Mobile.pingBatch(reqJson)
                            runOnUiThread { result.success(res) }
                        }.start()
                    }
                    "updateGeoFiles" -> {
                        val gs = call.argument<String>("geosite_url") ?: ""
                        val gi = call.argument<String>("geoip_url") ?: ""
                        val dir = call.argument<String>("target_dir") ?: ""
                        Thread {
                            val res = Mobile.updateGeoFiles(gs, gi, dir)
                            runOnUiThread { result.success(res) }
                        }.start()
                    }
                    "getInstalledApps" -> {
                        Thread {
                            val arr = listInstalledAppsJson()
                            runOnUiThread { result.success(arr) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_PREPARE_REQ) {
            val res = pendingResult
            val reqJson = pendingStartJson
            pendingResult = null
            pendingStartJson = null
            if (resultCode == Activity.RESULT_OK && reqJson != null) {
                startVpnService(reqJson)
                res?.success(Mobile.getStatus())
            } else {
                res?.success("""{"state":"error","error_code":"VPN_DENIED","error_message":"Разрешение на VPN не выдано"}""")
            }
        }
    }

    private fun startVpnService(reqJson: String) {
        val intent = Intent(this, FrierenVpnService::class.java).apply {
            action = FrierenVpnService.ACTION_START
            putExtra(FrierenVpnService.EXTRA_REQUEST_JSON, reqJson)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun listInstalledAppsJson(): String {
        val pm = packageManager
        val apps = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0L))
        } else {
            @Suppress("DEPRECATION")
            pm.getInstalledApplications(0)
        }
        val arr = JSONArray()
        apps.filter { it.packageName != packageName }
            .sortedBy { pm.getApplicationLabel(it).toString().lowercase() }
            .forEach { info ->
                val isSys = (info.flags and ApplicationInfo.FLAG_SYSTEM) != 0
                arr.put(JSONObject().apply {
                    put("identifier", info.packageName)
                    put("name", pm.getApplicationLabel(info).toString())
                    put("is_system", isSys)
                })
            }
        return arr.toString()
    }
}
