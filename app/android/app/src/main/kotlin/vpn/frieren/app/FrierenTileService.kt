package vpn.frieren.app

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import mobile.Mobile
import org.json.JSONObject

class FrierenTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        val state = runCatching {
            JSONObject(Mobile.getStatus()).optString("state", "disconnected")
        }.getOrDefault("disconnected")

        qsTile?.apply {
            this.state = if (state == "connected") Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
            subtitle = if (state == "connected") "Активен" else "Отключён"
            updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        val status = runCatching {
            JSONObject(Mobile.getStatus()).optString("state", "disconnected")
        }.getOrDefault("disconnected")

        if (status == "connected") {
            startService(Intent(this, FrierenVpnService::class.java).apply {
                action = FrierenVpnService.ACTION_STOP
            })
        } else {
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
}
