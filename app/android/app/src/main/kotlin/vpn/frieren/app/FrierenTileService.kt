package vpn.frieren.app

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import mobile.Mobile
import org.json.JSONObject

class FrierenTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        val goState = runCatching {
            JSONObject(Mobile.getStatus()).optString("state", "disconnected")
        }.getOrDefault("disconnected")
        val active = goState == "connected" || goState == "connecting" || FrierenVpnService.isActiveOrConnecting()
        val effectiveState = if (goState == "connecting") "connecting" else if (active) "connected" else "disconnected"
        updateTileUi(effectiveState)
    }

    private fun updateTileUi(state: String) {
        val prefs = getSharedPreferences(FrierenVpnService.PREFS_NAME, Context.MODE_PRIVATE)
        val lastServer = prefs.getString(FrierenVpnService.KEY_LAST_SERVER, "") ?: ""
        val isEn = prefs.getString(FrierenVpnService.KEY_LAST_LOCALE, "ru") == "en"
        val active = state == "connected" || state == "connecting"

        qsTile?.apply {
            this.state = if (active) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                subtitle = when {
                    state == "connecting" -> if (isEn) "Connecting..." else "Подключение..."
                    active && lastServer.isNotEmpty() -> lastServer
                    active -> if (isEn) "Protected" else "Защита активна"
                    lastServer.isNotEmpty() -> lastServer
                    else -> if (isEn) "Disconnected" else "Отключён"
                }
            }
            updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        val status = runCatching {
            JSONObject(Mobile.getStatus()).optString("state", "disconnected")
        }.getOrDefault("disconnected")

        if (status == "connected" || status == "connecting" || FrierenVpnService.isActiveOrConnecting()) {
            // Reflect stop immediately in the Quick Settings tile and bypass
            // Android 12+ background startService restrictions by stopping in-process.
            updateTileUi("disconnected")
            FrierenVpnService.requestStopFromOutside(applicationContext)
            return
        }

        if (status == "disconnecting") {
            updateTileUi("disconnected")
            return
        }

        val prefs = getSharedPreferences(FrierenVpnService.PREFS_NAME, Context.MODE_PRIVATE)
        val lastRequest = prefs.getString(FrierenVpnService.KEY_LAST_REQUEST_JSON, null)
        val needsVpnPermission = VpnService.prepare(this) != null

        if (!lastRequest.isNullOrBlank() && !needsVpnPermission) {
            val started = runCatching {
                val startIntent = Intent(this, FrierenVpnService::class.java).apply {
                    action = FrierenVpnService.ACTION_START
                    putExtra(FrierenVpnService.EXTRA_REQUEST_JSON, lastRequest)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(startIntent)
                } else {
                    startService(startIntent)
                }
                true
            }.getOrDefault(false)

            if (started) {
                updateTileUi("connecting")
                return
            }
        }

        val launch = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pi = PendingIntent.getActivity(
                this,
                0,
                launch,
                PendingIntent.FLAG_IMMUTABLE
            )
            startActivityAndCollapse(pi)
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(launch)
        }
    }
}
