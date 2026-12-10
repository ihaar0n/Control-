package com.axid.control

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** Base de los botones de ajustes rápidos: muestra si el PC está encendido y manda la orden. */
abstract class PcTile : TileService() {
    abstract val action: String
    abstract val label: String
    open val confirm = false
    private var armedUntil = 0L
    private val h = Handler(Looper.getMainLooper())

    override fun onStartListening() {
        super.onStartListening()
        render()
    }

    protected fun render(subtitle: String? = null) {
        val t = qsTile ?: return
        val p = ControlService.prefs(this)
        val online = p.getBoolean("online", false) && System.currentTimeMillis() - p.getLong("statusAt", 0) < 6 * 3600_000
        t.state = if (online) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        t.label = label
        if (Build.VERSION.SDK_INT >= 29) {
            t.subtitle = subtitle ?: if (online) (p.getString("name", "PC") ?: "PC") else "PC sin conexión"
        }
        t.updateTile()
    }

    override fun onClick() {
        super.onClick()
        if (confirm && System.currentTimeMillis() > armedUntil) {
            // Apagar pide un segundo toque para no hacerlo sin querer.
            armedUntil = System.currentTimeMillis() + 4000
            render("Toca otra vez para confirmar")
            h.postDelayed({ render() }, 4100)
            return
        }
        armedUntil = 0
        ControlService.sendCommand(this, "power", ControlService.power(action), label)
        render("Enviado")
        h.postDelayed({ render() }, 2500)
    }
}

class LockTile : PcTile() {
    override val action = "lock"
    override val label = "Bloquear PC"
}

class SleepTile : PcTile() {
    override val action = "sleep"
    override val label = "Suspender PC"
}

class ShutdownTile : PcTile() {
    override val action = "shutdown"
    override val label = "Apagar PC"
    override val confirm = true
}
