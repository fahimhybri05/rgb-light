# Light Control app

Flutter app for Android and iOS: [`app/light_control/`](../../app/light_control/). It controls ESP32-C3 lights running the BLE firmware ([../firmware.md](../firmware.md)) over the protocol in [../protocol.md](../protocol.md).

For users: the illustrated guide to every screen is [../guide/index.html](../guide/index.html).

## Features

- Add lights by scanning and pairing with the light's PIN
- Control each light, live:
  - color (hue ring, sliders, Kelvin whites, atmosphere swatches), brightness, power
  - per-channel mix
  - 4 presets (with active indicator and scheduled-time badge)
  - daily schedule and preset times
  - light waves: up to 3 for different weekdays, points to the second or around sunrise and sunset, smooth, straight or held stretches, color fades, and pulses (breathe, ramp, candle, blink, heartbeat)
- Many lights at once:
  - a home grid with each light's live color, brightness bar, and long-press quick dimming
  - groups, with group power, brightness, color, presets, and "Same wave on all"
  - scenes: save and apply a look across lights
- Device page:
  - rename, "find this light" (blink)
  - change PIN
  - device info
  - copy settings to other lights
  - factory reset, forget
- **Settings & Backup:** Dark/Light/System theme, 24-hour / 12-hour (AM/PM) clock display, export and import settings as a JSON file
- **Firmware update** over Bluetooth, with the firmware image bundled in the app or picked from a file
- **Android home-screen widgets:** a 4×2 one (on, off, dimmer, brighter, resume wave, presets 1–4, Feed in aquarium mode) and a 1×1 power button, each for its own light or group, with live color and status

## Requirements

- Flutter 3.50 (stable) with Dart 3.14. On this machine: `~/development/flutter`.
- **Android:** SDK 37, build-tools 37.0.0, JDK 21 (`~/development/jdk-21`; `flutter config --jdk-dir` is set). Min SDK 24.
- **iOS:** a Mac with Xcode, for building and signing. Not possible on this Linux machine.

## Build and run

```bash
cd app/light_control
flutter pub get
flutter analyze          # no issues expected
flutter test             # 107 tests
flutter run              # on a USB-connected phone
flutter build apk --release
```

For a release build, set up signing in `android/app/build.gradle.kts`; the template uses the debug key. Replace the placeholder application ID `com.lightcontrol.light_control` with your own before publishing.

`compileSdk` is pinned to 37 in `android/app/build.gradle.kts` because `permission_handler_android` will not build against API 36 (Flutter's default). Install the Android 37 platform with `sdkmanager "platforms;android-37.0"`. `flutter build apk --debug` is verified to build; the first build downloads Gradle and takes about 25 minutes, later builds under a minute.

**Bluetooth does not work in the Android emulator.** Use a real phone.

### Bundled firmware

The OTA screen offers the firmware shipped in `assets/firmware/`:
- `light_control.bin`: copy of `firmware/build/light_control.ino.bin`
- `version.json`: `{"version":"2.2.3"}`, which must match `FW_VERSION` in `firmware/light_control/config.h`

After a firmware change, rebuild the firmware, copy the `.bin`, update `version.json` and rebuild the app.

## Project structure

```
lib/
  main.dart                 start-up: store, connection manager, widget callback, app lifecycle
  app_scope.dart            InheritedWidget giving screens the store and the connection manager
  ble/
    protocol.dart           UUIDs, every JSON shape, command builders, parsers
    link.dart               LightLink interface + universal_ble implementation
    light_connection.dart   one light: connect, pair, notifications, command queue
    connection_manager.dart all lights: auto-connect, reconnect with backoff, group fan-out
    presence.dart           scanner that spots known lights nearby and Bluetooth on/off
    ota_service.dart        firmware update over BLE
  core/wave_curve.dart      the wave curve, colors, pulse shapes and light output, identical to the firmware's
  core/sun.dart             sunrise and sunset, the same method as the firmware
  core/time_format.dart     24-hour and 12-hour (AM/PM) display helpers and ThemeExtension
  core/time_zone.dart       the phone's time zone as a POSIX rule, for the light
  core/wave_templates.dart  built-in wave shapes, and the WaveTemplate model
  data/
    store.dart              app data (lights, groups, scenes, wave templates) in a JSON file
    transfer.dart           export/import file format, merge/replace
  models/                   LightState, LightConfig (+Preset, Schedule), WaveProgram, DeviceInfo,
                            KnownLight, LightGroup, Scene
  theme/                    "Afterglow" dark/light tokens and ThemeData (see design.md)
  widgets/                  LcLogo, LcLoader, LightOrb, GlassCard, AmbientBleed, FloatingNavPill,
                            LcSlider, WaveChart, Panel, EmptyState
  features/
    onboarding/             3-step first-run intro and Bluetooth primer
    home/                   floating nav pill scaffold, greeting + brand badge, lights grid, light tile
    scan/                   3-step radar scan, guided pair, name & group assignment
    light/                  light detail: hue ring + Hero orb, color, mix, presets, routines, device
    groups/                 group editor, group control panel
    scenes/                 scenes list, save and apply
    routines/               cross-light schedules and light waves overview
    wave/                   full-screen wave editor: weekday waves, chart, points, pulses, templates, location
    transfer/               export and import screens
    ota/                    firmware update screen
    settings/               Settings tab (theme, time format, backup, widget, help)
    widget/                 home-screen widget bridge and background callback
test/                       protocol, connection/manager/auto-connect, wave3, time format, transfer/store tests
web/                        Flutter web shell + icons; on web the app keeps its data in memory only (not saved)
android/app/src/main/       manifest (BLE permissions, widget, round/adaptive icons), LightWidgetProvider.kt, widget layout
ios/Runner/                 Info.plist (Bluetooth usage text, background mode), Assets.xcassets (AppIcon)
```

## Packages

| Package | Use | License |
|---|---|---|
| `universal_ble` | BLE: scan, connect, pair, GATT | BSD-3-Clause |
| `path_provider` | Store file location | BSD-3 |
| `file_picker` | Import file, OTA `.bin` | MIT |
| `share_plus` | Share the export file | BSD-3 |
| `crypto` | SHA-256 for OTA | BSD-3 |
| `home_widget` | Android home-screen widget | BSD-3 |
| `wakelock_plus` | Keep the screen on during OTA | BSD-3 |
| `battery_plus` | Block OTA under 30 % battery | BSD-3 |
| `permission_handler` | Runtime Bluetooth permissions | MIT |
| `material_ui` | Material widgets (Flutter 3.47+ moved them out of the SDK) | BSD-3 |

### Changes from the plan

- **BLE package:** `flutter_blue_plus` was replaced by `universal_ble`. `flutter_blue_plus` 2.x requires a paid license for commercial use and sends build-time telemetry.
- **Dropped packages:** `riverpod`, `go_router`, `drift` and `freezed` are not used. The app state is two `ChangeNotifier`s (`AppStore`, `ConnectionManager`) given to screens through `AppScope`. Data is a single JSON file. This means fewer dependencies and no code generation, and the export format is close to the stored format.
- **Not built:** the "keep connections alive in the background" setting (an Android foreground service). Connections stay up while the app is open. The widget connects on its own when tapped.

## How the pieces fit

1. `main()` loads the `AppStore` from `light_control.json`, creates the `ConnectionManager`, and registers the widget callback.
2. The home screen asks for Bluetooth permission, then calls `ConnectionManager.connectAll()`. Each known light gets a `LightConnection`, which:
   - connects and requests MTU 517
   - makes sure the link is bonded (the OS pairing dialog asks for the PIN the first time)
   - subscribes to `state` and reads `state`, `config` and `info`
   - sets the light's clock
3. Screens listen to the connections with `ListenableBuilder` and send commands with `LightConnection.send(Protocol.xxx(...))`. Slider streams pass a `key`, so only the latest value waits in the queue.
4. A dropped link is retried after 2, 4, 8 ... up to 60 s while the app is in front. Retries stop when the app goes to the background and resume when it comes back.
