package com.lightcontrol.light_control

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetBackgroundIntent
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Home-screen widget. The app writes lc_title, lc_status and lc_color
 * (lib/features/widget/home_widget_bridge.dart); the buttons send
 * lightcontrol:// URIs to widgetCallback() in Dart, which talks to the lights.
 */
class LightWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val title = widgetData.getString("lc_title", null) ?: "Light Control"
        val status = widgetData.getString("lc_status", null) ?: "Open the app to set up"
        val color = (widgetData.all["lc_color"] as? Number)?.toInt() ?: 0xFFFFD9A8.toInt()

        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.light_widget).apply {
                setTextViewText(R.id.title, title)
                setTextViewText(R.id.status, status)
                setInt(R.id.window, "setColorFilter", color)
                setOnClickPendingIntent(
                    R.id.header,
                    HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java),
                )
                fun action(view: Int, uri: String) = setOnClickPendingIntent(
                    view,
                    HomeWidgetBackgroundIntent.getBroadcast(context, Uri.parse(uri)),
                )
                action(R.id.btn_on, "lightcontrol://power?on=1")
                action(R.id.btn_off, "lightcontrol://power?on=0")
                action(R.id.btn_p1, "lightcontrol://preset?n=1")
                action(R.id.btn_p2, "lightcontrol://preset?n=2")
                action(R.id.btn_p3, "lightcontrol://preset?n=3")
                action(R.id.btn_p4, "lightcontrol://preset?n=4")
            }
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}
