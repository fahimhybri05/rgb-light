# Home-screen widgets

Two Android widgets. Each one controls its own light or group, picked when it is added.

| Widget | Size | What it has |
|---|---|---|
| Light Control | 4×2, resizable | Orb in the light's color, name, live status; **On**, **Off**, **−**, **+** (10 % steps), **Wave** (resume), presets **1–4**, **Feed** (aquarium mode only) |
| Light Control power | 1×1 | One round button in the light's color, dim when off; a tap toggles power (a group: all off when any is on, otherwise all on) |

## Parts

| Part | File |
|---|---|
| Providers, shared data, target picker | `android/app/src/main/kotlin/com/lightcontrol/light_control/LightWidgetProvider.kt`: `WidgetData`, `LightWidgetProvider`, `PowerWidgetProvider`, `WidgetConfigActivity` |
| Layouts | `res/layout/light_widget.xml`, `res/layout/power_widget.xml`; styles in `res/values/widget_styles.xml` |
| Widget info | `res/xml/light_widget_info.xml` (4×2, resizable), `res/xml/power_widget_info.xml` (1×1). Both name `WidgetConfigActivity` as `configure`, are `reconfigurable`, and use their layout as `previewLayout` |
| Drawables | `widget_bg.xml`, `widget_button.xml`, `widget_window.xml` (the orb, tinted at runtime), `ic_widget_power.xml` |
| Manifest | both providers, `WidgetConfigActivity` (`APPWIDGET_CONFIGURE`), `HomeWidgetBackgroundReceiver`, the launch intent filter |
| Dart side | `lib/features/widget/home_widget_bridge.dart`: `WidgetBridge`, `widgetCallback()` |

## Data

Everything the widgets show is in home_widget's SharedPreferences (`HomeWidgetPreferences`), all values strings. Android draws the widgets natively from it, so they render correctly while the app is closed.

| Key | Written by | Value |
|---|---|---|
| `lc_targets` | app (`WidgetBridge`) | JSON list of every light (`id` = MAC) and group: `{"id","name","macs":[...],"group":bool}` |
| `lc_default` | app | the old shared target (`store.widgetTarget`), used by widgets placed before each picked its own |
| `lc_aquarium` | app | `"1"` in aquarium mode: shows **Feed** |
| `lc_light_<mac>` | app, `widgetCallback`, `TimeSync` | last known state: `{"on","rgb","br","reach","t"}`; `rgb` is the shown color (wave color, switched-off channels dark), `br` the brightness in force |
| `w_<appWidgetId>` | `WidgetConfigActivity` | the target id of that widget; removed in `onDeleted` |

`WidgetData.look()` turns a target into what is shown. The status is "On · N %" / "Off" for a light, "N of M on" for a group, "Out of reach" when no member was reached last time, "Tap a button to connect" when nothing is known yet. The orb takes the first lit light's color, a dim grey when all are off.

**App to widgets.** `WidgetBridge` listens to the store and the connections. Half a second after a change, it writes the keys above (only lights online in the app get a new `lc_light_*`) and redraws both providers.

**Widgets to lights.** Each button is a `HomeWidgetBackgroundIntent` with a URI ending in `t=<target id>`:

| Button | URI |
|---|---|
| On / Off | `lightcontrol://power?on=1` / `?on=0` |
| 1×1 tap | `lightcontrol://toggle` |
| − / + | `lightcontrol://bright?d=-10` / `?d=10` |
| Wave | `lightcontrol://wave` |
| Preset N | `lightcontrol://preset?n=N` |
| Feed | `lightcontrol://feed` (the app's last feed length and brightness) |

`home_widget` runs `widgetCallback(uri)` in a background Dart isolate:
1. Loads the store file and resolves the target to lights (an empty `t` uses `store.widgetTarget`).
2. Connects to all of them in parallel (8 s timeout) and reads each `state`. A toggle needs all states first, to decide on or off for the whole group.
3. Writes one command per light: `+` from the brightness in force (off counts as 0), `−` does nothing to a light that is off.
4. Waits 250 ms, reads `state` again, saves `lc_light_<mac>`, disconnects. A light not reached gets `"reach":0`, keeping its last values.
5. Redraws both providers.

The background clock sync (`TimeSync.kt`) also reads `state` after setting a light's clock and redraws the widgets. Tapping the name on the 4×2 widget opens the app.

## Requirements and limits

- The phone must already be **paired** with the lights. Pairing happens when a light is added in the app. The widget never asks for a PIN.
- A tap takes a few seconds, because each light is connected for the tap.
- **−**, **+** and presets pause the wave until midnight, the same as in the app. **Wave** resumes it.
- The light accepts up to 3 connections; a tap while the app is connected uses one more.

## iOS

Not built yet. An iOS widget needs a WidgetKit extension with App Intents (iOS 17+) and an App Group shared with the app, all set up in Xcode on a Mac. The Dart bridge already calls `HomeWidget.updateWidget`, and that call fails silently on iOS for now. Steps for later:

1. In Xcode, add a Widget Extension target and an App Group (for example `group.com.lightcontrol`).
2. Call `HomeWidget.setAppGroupId('group.com.lightcontrol')` in `main()`.
3. Build the SwiftUI view from `lc_title`, `lc_status` and `lc_color`.
4. Add App Intents for on, off and presets that call into Dart through `home_widget`'s iOS interactivity support, or that talk to the light with CoreBluetooth directly.
