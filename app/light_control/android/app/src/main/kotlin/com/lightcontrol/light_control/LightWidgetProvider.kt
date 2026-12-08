package com.lightcontrol.light_control

import android.app.Activity
import android.app.AlertDialog
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetBackgroundIntent
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import org.json.JSONArray
import org.json.JSONObject

/**
 * What the home-screen widgets show, kept in home_widget's SharedPreferences.
 *
 * Written by the app (lib/features/widget/home_widget_bridge.dart):
 *   lc_targets        JSON [{"id","name","macs":[..]}]: every light and group
 *   lc_default        the target of widgets placed before each picked its own
 *   lc_aquarium       "1" in aquarium mode (shows the Feed button)
 * Written by the app, the widget buttons' background callback and TimeSync:
 *   lc_light_<mac>    JSON {"on","rgb","br","reach","t"}: last known state
 * Written here:
 *   w_<appWidgetId>   the light or group that widget controls
 */
object WidgetData {
    const val PREFS = "HomeWidgetPreferences"
    private const val OFF_COLOR = 0xFF3A3852.toInt()
    private const val UNKNOWN_COLOR = 0xFFFFD9A8.toInt()

    data class Target(val id: String, val name: String, val macs: List<String>, val group: Boolean)
    data class LightNow(val on: Boolean, val rgb: Int, val br: Int, val reach: Boolean)
    data class Look(val title: String, val status: String, val color: Int, val on: Boolean, val target: Target?)

    fun prefs(ctx: Context): SharedPreferences = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun targets(ctx: Context): List<Target> {
        val raw = prefs(ctx).getString("lc_targets", null) ?: return emptyList()
        return try {
            val a = JSONArray(raw)
            (0 until a.length()).map { i ->
                val o = a.getJSONObject(i)
                val m = o.optJSONArray("macs") ?: JSONArray()
                Target(o.getString("id"), o.optString("name", "Light"), (0 until m.length()).map { m.getString(it) }, o.optBoolean("group"))
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    /**
     * The light or group a widget controls: its own pick, or for a widget placed
     * before each widget had its own, the old shared target. Null when there is
     * none, or when it was deleted in the app: such a widget must not fall back
     * to the shared target, its buttons open the picker instead (see [action]).
     */
    fun targetFor(ctx: Context, widgetId: Int): Target? {
        val p = prefs(ctx)
        val id = p.getString("w_$widgetId", null) ?: p.getString("lc_default", null) ?: return null
        return targets(ctx).firstOrNull { it.id == id }
    }

    fun light(ctx: Context, mac: String): LightNow? {
        val raw = prefs(ctx).getString("lc_light_${mac.lowercase()}", null) ?: return null
        return try {
            val o = JSONObject(raw)
            LightNow(o.optInt("on") == 1, o.optInt("rgb"), o.optInt("br"), o.optInt("reach", 1) == 1)
        } catch (_: Exception) {
            null
        }
    }

    /** Store a light's state read over BLE (the `state` JSON), or that it was out of reach. */
    fun saveLight(ctx: Context, mac: String, state: String?) {
        val key = "lc_light_${mac.lowercase()}"
        val o = try {
            if (state == null) null else JSONObject(state)
        } catch (_: Exception) {
            null
        }
        val out = if (o == null) {
            // keep what was known, marked out of reach
            val old = prefs(ctx).getString(key, null)?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()
            old.put("reach", 0)
        } else {
            // the color shown: the wave's when it sets one, switched-off channels dark
            val wc = o.optString("wc", "").toIntOrNull(16)
            val c = wc ?: ((o.optInt("r", 255) shl 16) or (o.optInt("g", 255) shl 8) or o.optInt("b", 255))
            val ch = o.optInt("ch", 7)
            val rgb = (if (ch and 1 != 0) c and 0xFF0000 else 0) or
                (if (ch and 2 != 0) c and 0x00FF00 else 0) or
                (if (ch and 4 != 0) c and 0x0000FF else 0)
            JSONObject().put("on", o.optInt("on")).put("rgb", rgb)
                .put("br", o.optInt("wb", o.optInt("br", 100))).put("reach", 1)
        }
        out.put("t", System.currentTimeMillis())
        prefs(ctx).edit().putString(key, out.toString()).apply()
    }

    fun look(ctx: Context, t: Target?): Look {
        if (t == null) return Look("Choose a light", "Tap to set up", UNKNOWN_COLOR, false, null)
        val states = t.macs.map { light(ctx, it) }
        val known = states.filterNotNull()
        val lit = known.filter { it.on }
        val color = when {
            lit.isNotEmpty() -> 0xFF000000.toInt() or lit.first().rgb
            known.isEmpty() -> UNKNOWN_COLOR
            else -> OFF_COLOR
        }
        val status = when {
            t.macs.isEmpty() -> "No lights in this group"
            known.isEmpty() -> "Tap a button to connect"
            known.none { it.reach } -> "Out of reach"
            t.macs.size == 1 -> if (lit.isNotEmpty()) "On · ${lit.first().br} %" else "Off"
            else -> "${lit.size} of ${t.macs.size} on"
        }
        return Look(t.name, status, color, lit.isNotEmpty(), t)
    }

    /** Redraw every widget of both kinds. */
    fun updateAll(ctx: Context) {
        val m = AppWidgetManager.getInstance(ctx)
        LightWidgetProvider.draw(ctx, m, m.getAppWidgetIds(ComponentName(ctx, LightWidgetProvider::class.java)))
        PowerWidgetProvider.draw(ctx, m, m.getAppWidgetIds(ComponentName(ctx, PowerWidgetProvider::class.java)))
    }

    /**
     * A button: runs widgetCallback() in Dart, in the background, for this target.
     * The URI always carries the target's id (the old shared target is resolved
     * here, not in Dart). With no target the button opens the picker instead, so
     * a widget that shows "Choose a light" never switches some other light.
     */
    fun action(ctx: Context, widgetId: Int, t: Target?, path: String): PendingIntent {
        if (t == null) return configure(ctx, widgetId)
        return HomeWidgetBackgroundIntent.getBroadcast(
            ctx,
            Uri.parse("lightcontrol://$path${if (path.contains('?')) "&" else "?"}t=${Uri.encode(t.id)}"),
        )
    }

    /** Opens the light or group picker for this widget, or the app when it has no lights yet. */
    private fun configure(ctx: Context, widgetId: Int): PendingIntent {
        if (targets(ctx).isEmpty()) return HomeWidgetLaunchIntent.getActivity(ctx, MainActivity::class.java)
        val i = Intent(ctx, WidgetConfigActivity::class.java)
            .setAction(AppWidgetManager.ACTION_APPWIDGET_CONFIGURE)
            .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
            // a different URI for each widget, so each gets its own PendingIntent
            .setData(Uri.parse("lightcontrol-widget://configure/$widgetId"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return PendingIntent.getActivity(ctx, widgetId, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    fun forget(ctx: Context, ids: IntArray) {
        val e = prefs(ctx).edit()
        ids.forEach { e.remove("w_$it") }
        e.apply()
    }
}

/** 4x2: name and status, On, Off, dimmer, brighter, resume wave, presets 1-4, Feed (aquarium mode). */
class LightWidgetProvider : AppWidgetProvider() {
    companion object {
        fun draw(ctx: Context, m: AppWidgetManager, ids: IntArray) {
            val aquarium = WidgetData.prefs(ctx).getString("lc_aquarium", "0") == "1"
            for (id in ids) {
                val l = WidgetData.look(ctx, WidgetData.targetFor(ctx, id))
                val t = l.target
                val v = RemoteViews(ctx.packageName, R.layout.light_widget).apply {
                    setTextViewText(R.id.title, l.title)
                    setTextViewText(R.id.status, l.status)
                    setInt(R.id.window, "setColorFilter", l.color)
                    setOnClickPendingIntent(R.id.header, HomeWidgetLaunchIntent.getActivity(ctx, MainActivity::class.java))
                    fun on(view: Int, path: String) = setOnClickPendingIntent(view, WidgetData.action(ctx, id, t, path))
                    on(R.id.btn_on, "power?on=1")
                    on(R.id.btn_off, "power?on=0")
                    on(R.id.btn_down, "bright?d=-10")
                    on(R.id.btn_up, "bright?d=10")
                    on(R.id.btn_wave, "wave")
                    on(R.id.btn_p1, "preset?n=1")
                    on(R.id.btn_p2, "preset?n=2")
                    on(R.id.btn_p3, "preset?n=3")
                    on(R.id.btn_p4, "preset?n=4")
                    on(R.id.btn_feed, "feed")
                    setViewVisibility(R.id.btn_feed, if (aquarium) View.VISIBLE else View.GONE)
                }
                m.updateAppWidget(id, v)
            }
        }
    }

    override fun onUpdate(ctx: Context, m: AppWidgetManager, ids: IntArray) = draw(ctx, m, ids)
    override fun onDeleted(ctx: Context, ids: IntArray) = WidgetData.forget(ctx, ids)
}

/** 1x1: one round button in the light's color; a tap turns it on or off. */
class PowerWidgetProvider : AppWidgetProvider() {
    companion object {
        fun draw(ctx: Context, m: AppWidgetManager, ids: IntArray) {
            for (id in ids) {
                val l = WidgetData.look(ctx, WidgetData.targetFor(ctx, id))
                val v = RemoteViews(ctx.packageName, R.layout.power_widget).apply {
                    setTextViewText(R.id.name, l.title)
                    setInt(R.id.orb, "setColorFilter", l.color)
                    // a dark icon on a bright orb, a white one on the dim "off" orb
                    setInt(R.id.power_icon, "setColorFilter", if (l.on && luma(l.color) > 140) 0xFF141322.toInt() else 0xFFFFFFFF.toInt())
                    setContentDescription(R.id.power_icon, "${l.title}: ${l.status}. Tap to turn ${if (l.on) "off" else "on"}")
                    setOnClickPendingIntent(R.id.power_root, WidgetData.action(ctx, id, l.target, "toggle"))
                }
                m.updateAppWidget(id, v)
            }
        }

        private fun luma(c: Int) = (((c shr 16) and 0xFF) * 299 + ((c shr 8) and 0xFF) * 587 + (c and 0xFF) * 114) / 1000
    }

    override fun onUpdate(ctx: Context, m: AppWidgetManager, ids: IntArray) = draw(ctx, m, ids)
    override fun onDeleted(ctx: Context, ids: IntArray) = WidgetData.forget(ctx, ids)
}

/** Shown when a widget is added, or long-pressed and reconfigured: pick its light or group. */
class WidgetConfigActivity : Activity() {
    private var widgetId = AppWidgetManager.INVALID_APPWIDGET_ID

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setResult(RESULT_CANCELED)
        widgetId = intent?.extras?.getInt(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
            ?: AppWidgetManager.INVALID_APPWIDGET_ID
        if (widgetId == AppWidgetManager.INVALID_APPWIDGET_ID) return finish()

        val targets = WidgetData.targets(this)
        val b = AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle("Widget controls")
            .setOnCancelListener { finish() }
        if (targets.isEmpty()) {
            b.setMessage("Open Light Control and add a light first.")
                .setPositiveButton("OK") { _, _ -> finish() }
        } else {
            val names = targets.map { if (it.group) "${it.name} (group of ${it.macs.size})" else it.name }.toTypedArray()
            b.setItems(names) { _, i ->
                WidgetData.prefs(this).edit().putString("w_$widgetId", targets[i].id).apply()
                WidgetData.updateAll(this)
                setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId))
                finish()
            }
        }
        b.show()
    }
}
