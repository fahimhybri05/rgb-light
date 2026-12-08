# Home-screen widget

The Android widget shows one light or one group, chosen in **Settings > Home-screen widget**. It has 6 buttons: **On**, **Off** and presets **1–4**.

## Parts

| Part | File |
|---|---|
| Widget provider | `android/app/src/main/kotlin/com/lightcontrol/light_control/LightWidgetProvider.kt` |
| Layout | `android/app/src/main/res/layout/light_widget.xml`, with styles in `res/values/widget_styles.xml` |
| Widget info | `android/app/src/main/res/xml/light_widget_info.xml`: 4×2 cells, resizable |
| Drawables | `res/drawable/widget_bg.xml` (frosted midnight ink card with 1 dp border), `widget_button.xml`, `widget_window.xml` (circular Orb, tinted at runtime) |
| Manifest | the `LightWidgetProvider` receiver, the `HomeWidgetBackgroundReceiver`, and the launch intent filter |
| Dart side | `lib/features/widget/home_widget_bridge.dart` |

## Data flow

**App to widget.** `WidgetBridge` listens to the store and the connections. Half a second after a change, it writes 3 values through `home_widget` and calls `updateWidget`:
- `lc_title`: the light or group name
- `lc_status`: "On", "Off" or "2 of 3 on"
- `lc_color`: ARGB of a lit member

The provider puts the title and status on the widget and tints the Orb with the color.

**Widget to lights.** Each button is a `HomeWidgetBackgroundIntent` with a URI:

| Button | URI |
|---|---|
| On / Off | `lightcontrol://power?on=1` / `lightcontrol://power?on=0` |
| Preset N | `lightcontrol://preset?n=N` |

`home_widget` runs `widgetCallback(uri)` in a background Dart isolate. The callback:
1. Loads the store file.
2. Resolves the target to device IDs.
3. For each light, in parallel: connects (8 s timeout), discovers services, writes one command and disconnects.
4. Writes `"Turned on"`, `"Turned off"`, or `"Preset N"` if at least one light write succeeded, or `"Light out of reach"` if none succeeded.

Tapping the title area opens the app.

## Requirements and limits

- The phone must already be **paired** with the lights. Pairing happens when a light is added in the app. The widget never asks for a PIN.
- A tap takes 1–3 seconds per light, because each one is connected for the tap.
- A light that is out of reach is skipped silently. The widget shows the real state again the next time the app runs.
- A tap while the app is also connected to the light has not been tested. The background isolate opens its own GATT client, and the light accepts up to 3 connections.

## iOS

Not built yet. An iOS widget needs a WidgetKit extension with App Intents (iOS 17+) and an App Group shared with the app, all set up in Xcode on a Mac. The Dart bridge already calls `HomeWidget.updateWidget`, and that call fails silently on iOS for now. Steps for later:

1. In Xcode, add a Widget Extension target and an App Group (for example `group.com.lightcontrol`).
2. Call `HomeWidget.setAppGroupId('group.com.lightcontrol')` in `main()`.
3. Build the SwiftUI view from `lc_title`, `lc_status` and `lc_color`.
4. Add App Intents for on, off and presets that call into Dart through `home_widget`'s iOS interactivity support, or that talk to the light with CoreBluetooth directly.
