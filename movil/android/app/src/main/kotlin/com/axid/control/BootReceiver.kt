package com.axid.control

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Al encender el móvil (o al actualizar la app) vuelve a arrancar el servicio de avisos. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val p = context.getSharedPreferences(ControlService.PREFS, Context.MODE_PRIVATE)
        if (p.getBoolean("enabled", false) && !p.getString("id", "").isNullOrEmpty()) {
            ControlService.start(context)
        }
    }
}
