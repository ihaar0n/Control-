package com.axid.control

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/** Widget de la pantalla de inicio: estado del PC y botones rápidos. */
class ControlWidget : AppWidgetProvider() {

    companion object {
        fun refresh(ctx: Context) {
            val mgr = AppWidgetManager.getInstance(ctx)
            val ids = mgr.getAppWidgetIds(ComponentName(ctx, ControlWidget::class.java))
            if (ids.isNotEmpty()) for (id in ids) mgr.updateAppWidget(id, views(ctx))
        }

        private fun views(ctx: Context): RemoteViews {
            val p = ControlService.prefs(ctx)
            val online = p.getBoolean("online", false) && System.currentTimeMillis() - p.getLong("statusAt", 0) < 6 * 3600_000
            val v = RemoteViews(ctx.packageName, R.layout.widget_control)
            v.setTextViewText(R.id.w_name, p.getString("name", "PC") ?: "PC")
            v.setTextViewText(R.id.w_status, if (online) (p.getString("statusText", "Encendido") ?: "Encendido") else "Sin conexión o apagado")
            v.setImageViewResource(R.id.w_dot, if (online) R.drawable.dot_on else R.drawable.dot_off)
            val open = PendingIntent.getActivity(
                ctx, 1, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            v.setOnClickPendingIntent(R.id.w_root, open)
            v.setOnClickPendingIntent(R.id.w_open, open)
            v.setOnClickPendingIntent(R.id.w_lock, ControlService.commandPending(ctx, 501, "power", ControlService.power("lock"), "PC bloqueado"))
            v.setOnClickPendingIntent(R.id.w_sleep, ControlService.commandPending(ctx, 502, "power", ControlService.power("sleep"), "Suspendiendo el PC"))
            return v
        }
    }

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        for (id in appWidgetIds) appWidgetManager.updateAppWidget(id, views(context))
    }
}
