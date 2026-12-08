# Light Control — BLE firmware + Flutter app plan

## Status (2026-12-08)

| Phase | State |
|---|---|
| 1. Protocol spec | Done: [protocol.md](protocol.md) |
| 2. Firmware port + BLE core | Done, compiles cleanly. Not yet run on hardware. [firmware.md](firmware.md) |
| 3. App skeleton | Done: BLE layer, store, scan and pairing, auto-connect, tests |
| 4. Design + single-light UI | Done: "Afterglow" design ([app/design.md](app/design.md)), all light tabs |
| 5. Multi-light | Done: home grid, groups, scenes |
| 6. Import/export | Done |
| 7. OTA | Done (firmware and app). Not yet run on hardware. |
| 8. Android widget | Done. iOS widget planned: [app/widget.md](app/widget.md) |
| 9. Docs | Done: [README.md](README.md) |

Firmware 2.2.0 (protocol 3: weekday waves, sunrise/sunset points, curve styles, pulse shapes, date and time zone with daylight saving, CIE dimming with 13-bit PWM) is flashed on an ESP32-C3 SuperMini and boots clean. On 2.1.0 (protocol 2) the app on an Android phone (Galaxy S24 Ultra) confirmed pairing, auto-connect and reading the wave; the 2.2.0 app build still has to be tried on the phone. `flutter analyze` is clean and 80 tests pass. The rest of the hardware checklist is in [testing.md](testing.md).

Changes from this plan, with the reasons:
- **BLE package:** `universal_ble` instead of `flutter_blue_plus`, which now needs a paid license for commercial use.
- **Fewer packages:** no riverpod, go_router, drift or freezed. The app uses `ChangeNotifier`s and one JSON file.
- **Auto-connect:** besides backoff retries, the app scans while it is open and a saved light is offline, and connects the light as soon as it advertises. See [app/ble.md](app/ble.md).
- **Factory reset:** hold BOOT for 8 s *while running*, not at power-up. GPIO9 is a strapping pin, so holding it at power-up starts the ROM download mode.
- **Time format:** times in the BLE protocol are minutes (integers), not `"HH:MM"`.
- **Firmware modules:** the command handlers live in their own module, `commands.cpp`.

Next: run the hardware checklist in [testing.md](testing.md).

---

## Context

Today the ESP32-C3 light ([esp_32.ino](../esp_32.ino), documented in [firmware-wifi.md](firmware-wifi.md)) is controlled through its own Wi-Fi access point and a web page. Each light is a separate network, so one phone can talk to only one light at a time, and the clock is lost on every power cut.

The goal is a phone app, **Light Control** (Flutter, Android + iOS), that controls **many lights at once over Bluetooth Low Energy**. The firmware moves to **BLE only**: Wi-Fi, the web server and the HTML page are removed. Every existing light feature is kept: color, brightness, power, mix, 4 presets, schedule, clock, and the light wave (daylight curve + breathing pulse). New features:

- multiple lights, each with its own settings
- groups and scenes
- import/export of settings and light configs
- rename and identify (blink)
- BLE pairing PIN
- firmware OTA update over BLE
- home-screen widget

The board is an **ESP32-C3 SuperMini** (4 MB flash, GPIO2/3/4 = R/G/B, common anode, GPIO9 = BOOT button, GPIO8 = onboard LED).

**Step 0 for Claude Code:** copy this plan to `docs/light-control-plan.md` in the repo, then `git init` the repo (it is not a git repo yet) and commit the starting point before changing anything.

## Repo layout (target)

```
rgb-light/
  esp_32.ino                     # kept as-is: Wi-Fi reference version
  rgb-light.ino                  # kept as-is: ESP8266 original
  firmware/light_control/        # NEW BLE sketch (Arduino sketch folder)
    light_control.ino            # setup/loop, BOOT-button reset
    config.h                     # pins, PWM, UUIDs, protocol version, defaults
    light.h / light.cpp          # State, presets, LEDs, NVS save  (moved from esp_32.ino)
    clock_wave.h / .cpp          # clock, schedule, wave            (moved from esp_32.ino)
    ble_service.h / .cpp         # NimBLE GATT server, security, command dispatch
    ota.h / ota.cpp              # BLE OTA receiver
  app/light_control/             # NEW Flutter app
  docs/
    firmware.md                  # rewritten for the BLE firmware
    protocol.md                  # NEW: BLE protocol spec (source of truth for both sides)
    light-control-plan.md        # this plan
```

## Part A — BLE protocol (write `docs/protocol.md` first)

Both sides are built against this spec. It mirrors the existing HTTP API from `docs/firmware.md`, so behavior and field names stay the same.

**Transport:** a custom GATT service with one 128-bit base UUID (generate it once and put it in `config.h` and in the app's `ble_uuids.dart`). The payload is **UTF-8 JSON**. The app requests MTU 517.

| Characteristic | Props | Payload |
|---|---|---|
| `state` | read, notify | Same fields as today's `/state`: `r,g,b,br,on,ch,wa,wb,wh,p`. Adds `seq` (a counter). |
| `command` | write (with response) | `{"op":…, …}`. One op per write. Ops are listed below. |
| `config` | read | Full device config: `name`, `sched`, `presets[]`, `wave`. Used for export, import and copy. |
| `info` | read | `proto` (protocol version, starting at 1), `fw` (version string), `build`, `uptime`, `heap`, `maxBlock`, `reset`, `clockSet`, `mac` |
| `ota_ctrl` | write, notify | OTA control. See Part B6. |
| `ota_data` | write without response | Firmware chunks |

**Ops on `command`.** Parameter names are the same as the HTTP API, so the firmware handler logic is reused.

| op | Fields | Same as |
|---|---|---|
| `set` | `c`, `r/g/b`, `mx` + `rp/gp/bp` + `ro/go/bo`, `br`, `on` | `/set` |
| `preset` | `n` (1–4), `save` | `/preset` |
| `sched` | `en`, `ton`, `toff`, `p1..p4`, `t1..t4` | `/sched` |
| `time` | `s` (seconds after midnight) | `/time` |
| `wave` | `ce`, `h` (array of 24), `pe`, `ps`, `pt`, `pl`, `ph`, `pp`, or `resume` | `/wave` |
| `config` | the full `config` object | NEW: import or copy a config onto a device in one write |
| `name` | `name` (1–20 chars) | NEW: rename |
| `identify` | `ms` (default 3000) | NEW: blink white/off |
| `pin` | `pin` (6 digits) | NEW: change the pairing passkey, and clear the other bonds |
| `factory` | — | NEW: reset to defaults (same values as `loadState()` uses when data is invalid) |

Rules that must carry over from the HTTP API:
- For `sched` and `wave`, a missing boolean means off, as with the HTML checkboxes.
- A manual brightness change or a preset pauses the wave.
- Out-of-range numbers are clamped.
- After every state change the firmware notifies `state` to **all** connected centrals, so several phones stay in sync.

**Errors.** A bad op is answered with a notify on `state` carrying `{"err":"…","op":…}`. The app shows it as a toast.

**Clock.** The app sends `time` on **every connect**, and again every 6 h while connected. This fixes the "clock lost after power cut" limit for practical use.

**Versioning.** The app reads `info.proto` on connect. If it is higher than the app knows, the app shows "update the app". If it is lower, the app offers an OTA update.

## Part B — Firmware (`firmware/light_control/`)

### B1. Port the core logic (no behavior change)

Move these functions out of `esp_32.ino` with their comments intact:

- **`light.cpp`:** `struct State`, `struct Preset`, `setupLeds`, `writePin`, `applyLeds`, `defaultPresets`, `loadState`, `markDirty`, `saveIfNeeded`, `usePreset`, `savePreset`, `effHex`, `toPct`, `fromPct`
- **`clock_wave.cpp`:** `clockNowMs`, `setClock`, `parseHHMM`, `hhmm`, `struct Wave`, `DAYLIGHT`, `loadWave`, `waveOn`, `curveCtrl`, `curveAt`, `inPulse`, `waveActive`, `waveBright`, `waveTick`, `checkSchedule`, `resetReason`

Delete everything else: Wi-Fi, `WebServer`, `PAGE`, `sendPage`, the `out*` helpers, `pageField`, and `route`. Rewrite the `handleSet`/`handleSched`/`handlePreset`/`handleWave`/`handleTime` bodies as functions that take an `ArduinoJson` `JsonObjectConst` instead of `server.arg`. Keep the logic line-for-line.

The NVS keys `st` and `wv` stay unchanged, so a board flashed from `esp_32.ino` keeps its saved settings. New NVS keys:
- `nm`: device name
- `pk`: passkey

### B2. BLE server (`ble_service.cpp`)

- **Library:** **NimBLE-Arduino 2.x** (much smaller than Bluedroid; needed for the C3's RAM) and **ArduinoJson 7**. Board core: esp32 3.x.
- **Advertising:** the service UUID, plus the device name (default `Light-XXXX` from the last 2 MAC bytes, or `nm` if set). Manufacturer data carries `on`, `r`, `g`, `b`, `br`, so the app's scan list can show color without connecting.
- **Multiple centrals:** allow up to 3 connections (`CONFIG_BT_NIMBLE_MAX_CONNECTIONS`). Keep advertising while a central is connected, so another phone can still connect.
- **Security:**
  - Bonding with Secure Connections and MITM protection, using a static 6-digit passkey (IO cap `DisplayOnly`).
  - The default passkey is `123456`. It is printed on serial at boot and stored in `pk`.
  - Every characteristic needs an encrypted, authenticated link (`READ_ENC|READ_AUTHEN`, `WRITE_ENC|WRITE_AUTHEN`).
  - The `pin` op changes `pk` and deletes all bonds except the caller's.
- **Factory reset:** hold BOOT (GPIO9) for 5 s at power-up. This clears bonds, resets the passkey to the default and restores default settings. GPIO8 (onboard LED) blinks to confirm.
- **Main loop:** keep `checkSchedule()`, `waveTick()` and `saveIfNeeded()` in `loop()`.
  - BLE callbacks only **queue** commands into a FreeRTOS queue. `loop()` runs them, so state is changed from one task only.
  - `state` is notified at most every 50 ms (coalesced) while a slider is dragged.
- **Identify:** a non-blocking blink driven from `loop()`. It overrides `applyLeds()` while active.
- **BLE TX power:** start at `ESP_PWR_LVL_P3`. The supply-dip and flicker note in firmware.md still applies.

### B3. Diagnostics

Keep the serial logging (same messages). `info` replaces `/info`.

### B4. Partition / build

- Board **ESP32C3 Dev Module**, Flash 4 MB, Partition Scheme **"Minimal SPIFFS (1.9MB APP with OTA)"** (OTA needs two app slots), USB CDC On Boot Enabled.
- Build with **arduino-cli**, installed in user space under `~/development` like the Flutter install:

  ```
  arduino-cli compile --fqbn esp32:esp32:esp32c3:PartitionScheme=min_spiffs,CDCOnBoot=cdc firmware/light_control
  ```

  Export the `.bin` for OTA with `--output-dir firmware/build`.

### B5. Firmware version

`#define FW_VERSION "2.0.0"` and `PROTO_VERSION 1` in `config.h`.

### B6. OTA over BLE (`ota.cpp`)

1. The app writes `ota_ctrl` `{"op":"begin","size":N,"sha256":"…","ver":"2.0.1"}`. The firmware checks that `size` fits the OTA slot, calls `Update.begin(N)`, and notifies `{"ota":"ready"}`.
2. The app streams `ota_data` chunks of MTU−3 bytes, write without response.
   - Each chunk starts with a 4-byte offset.
   - Every 16 KB the firmware notifies `{"ota":"ack","off":X}`, and the app waits for that ack (flow control).
3. The app writes `{"op":"end"}`. The firmware checks the SHA-256 of the received image, calls `Update.end(true)`, notifies `{"ota":"ok"}`, then restarts after 500 ms.

On any error the firmware notifies `{"ota":"error","msg":…}` and calls `Update.abort()`. The bootloader's rollback keeps the old image if the new one fails to boot: call `esp_ota_mark_app_valid_cancel_rollback()` once BLE is up.

## Part C — Flutter app (`app/light_control/`)

### C1. Setup

```
flutter create --org com.lightcontrol --project-name light_control --platforms android,ios app/light_control
```

The org id is a placeholder; ask the user for the real one before release.

- **Android:** `minSdk 23`. Add the `BLUETOOTH_SCAN` (`neverForLocation`) and `BLUETOOTH_CONNECT` permissions, plus legacy `BLUETOOTH`/`ACCESS_FINE_LOCATION` for SDK ≤ 30.
- **iOS:** add `NSBluetoothAlwaysUsageDescription`. The iOS build needs a Mac with Xcode; everything else is built and tested on Android first.

**Packages:**

| Package | Purpose |
|---|---|
| `flutter_blue_plus` | BLE |
| `flutter_riverpod` | State |
| `go_router` | Navigation |
| `drift` + `drift_flutter` | Local DB: lights, groups, scenes |
| `freezed` + `json_serializable` | Models |
| `flex_color_picker` | Color picker |
| `file_picker` | Import files and OTA `.bin` |
| `share_plus` | Export |
| `crypto` | OTA SHA-256 |
| `home_widget` | Home-screen widget |
| `permission_handler` | Permissions |

### C2. Architecture

```
lib/
  main.dart, app.dart, router.dart
  ble/        ble_uuids.dart, protocol.dart (op builders + state/config/info parsers),
              light_connection.dart (one device: connect, MTU, bond, subscribe, time sync, reconnect),
              connection_manager.dart (all known lights, auto-reconnect with backoff, max 6 live links),
              ota_service.dart
  data/       db.dart (drift: lights, groups, group_members, scenes, scene_entries),
              repositories, export_import.dart
  models/     light_state.dart, light_config.dart, device_info.dart, preset.dart,
              schedule.dart, wave.dart, group.dart, scene.dart
  features/   home/, scan/, light/ (color, mix, presets, schedule, wave, settings tabs),
              groups/, scenes/, transfer/ (import/export), ota/, settings/
  widgets/    shared UI (color orb, wave chart, brightness slider, light tile)
```

`protocol.dart` is the only file that knows the JSON shapes. Give it full unit tests against fixtures copied from `docs/protocol.md`.

**Wave chart.** Port the page's Catmull-Rom/Bézier curve from `esp_32.ino` (JS `path()` and C++ `curveCtrl`/`curveAt`) to Dart. The chart then matches the device exactly, including drag-to-edit.

**Slider writes.** Throttle to one in-flight write per light, replacing any queued one, the same way the page script queues requests (`go()`/`run()` in `esp_32.ino`).

### C3. Screens and features

1. **Home.** A grid of light tiles: live color orb, name, on/off toggle, brightness, and connection status. A row of group chips filters the grid and has a group power toggle.
2. **Add light.** Scan filtered by service UUID, with color shown from advertising data. Tap a light, enter the PIN (the OS pairing dialog on both platforms), then name it. The light is saved to the DB.
3. **Light detail.** Tabs:
   - **Color:** picker, 9 quick colors, brightness
   - **Mix:** 3 channel sliders and switches
   - **Presets:** 4 slots; tap to use, long-press to save
   - **Schedule:** on/off times, and the 4 preset times
   - **Wave:** curve chart with drag and per-hour fields, "Reset to daylight shape", pulse settings, and a "Paused · Resume" banner
   - **Settings:** rename, identify, change PIN, info (firmware, uptime, reset reason), firmware update, copy config to other lights, factory reset (with confirmation), forget device
4. **Groups.** Create, rename and delete groups, and pick their member lights. Group actions (power, color, brightness, preset N) are sent to each member in parallel. A member that is offline shows a "not reached" chip.
5. **Scenes.** A snapshot of the `state` of chosen lights (color, brightness, channels, on). Applying a scene writes `set` to each light. Scenes can also be created from the current state.
6. **Import/export.**
   - The file is `light-control-export.json`:
     ```
     {"format":"light-control","version":1,"exported":ISO,"lights":[{id(mac), name, config}],"groups":[…],"scenes":[…]}
     ```
   - **Export:** everything, or chosen lights. Shared through `share_plus`.
   - **Import:** preview what is in the file. Merge or replace the app data, and optionally "apply config to device" for lights that are connected (this uses the `config` op).
   - Per light: "Copy config to…" sends one light's config to other lights.
   - Validate `format` and `version`, and reject unknown versions with a message.
7. **OTA.** Pick a `.bin`, or use one bundled in `assets/firmware/` together with its version. Show the current and new versions, a progress bar, and the result. Keep the screen awake. Block the update below 30 % battery.
8. **Widget.**
   - Android `AppWidget` through `home_widget`: shows a group or light chosen by the user, with on/off and preset 1–4 buttons.
   - Taps run a Dart background callback that connects over BLE, writes, and disconnects.
   - The iOS widget (WidgetKit + App Intents, needs Xcode) comes in a later phase.
9. **App settings.** Theme (dark default, light option), keep connections alive in the background (Android foreground service: off by default), and about.

### C4. Design

Invoke the **`frontend-design`** skill before building any screen (Phase 4). Design brief:
- dark-first, the light's own color as the accent (the glowing orb from the web page)
- large touch targets and one-hand use
- tactile sliders and smooth color transitions
- a distinctive, not templated look

Write the resulting tokens (colors, type scale, spacing, radii, motion) into `lib/theme/` and use them everywhere.

## Phases (each ends with a working, tested state)

1. **Protocol spec.** Write `docs/protocol.md`, generate the UUIDs, and write the JSON fixtures.
2. **Firmware port + BLE core.** B1–B3 and B5: state, presets, schedule, wave, clock, name, identify, PIN, factory reset. Verify with **nRF Connect**.
3. **App skeleton.** Packages, DB, the `protocol.dart` tests, `light_connection` and `connection_manager`, and the scan/pair/add flow.
4. **Design + single-light UI.** Run `frontend-design`, then build the theme and the full light detail screen.
5. **Multi-light.** Home grid, groups, scenes.
6. **Import/export** and copy config.
7. **OTA.** Firmware B6 plus the app's OTA screen.
8. **Android widget.**
9. **Docs.** Rewrite `docs/firmware.md` for BLE, add the app README, and plan the iOS widget.

## Verification

- **Firmware**
  - `arduino-cli compile` succeeds, and RAM/flash use is logged; flash RAM headroom must stay above 40 KB at runtime (check `info.heap`).
  - Flash the SuperMini over USB and check the serial log.
  - In **nRF Connect**: pair with the passkey, read `state`/`config`/`info`, write every op from `docs/protocol.md`, and confirm that the LEDs and notifications match.
  - Connect 2 phones at once and confirm both get the notifies.
  - Power-cycle and confirm the settings persist.
  - Hold BOOT for 5 s and confirm the factory reset.
- **App**
  - `flutter analyze` is clean. `flutter test` passes: protocol codec, export/import round-trip, the wave curve matching the firmware's `curveAt` sample values, and the group fan-out with a fake transport.
- **End to end (2+ boards)**
  - `flutter run` on a USB Android phone, then add 2 lights and use the same scenarios as the nRF Connect check.
  - Groups and scenes apply to both lights.
  - Export, wipe the app data, and import; the restored state is identical.
  - OTA to a build with a bumped `FW_VERSION`, and `info.fw` shows the new version.
  - A bad image is rejected, and the board keeps working.
  - The widget toggles a light while the app is closed.
- **Regression**
  - The wave curve, the pause until midnight, the schedule-off-wins rule, and the 1 s debounced save behave as described in the current `docs/firmware.md`.
