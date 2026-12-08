# Light Control — documentation

Light Control is a system of RGB lights on ESP32-C3 SuperMini boards, controlled over Bluetooth Low Energy from a Flutter app (Android and iOS). One phone controls many lights, and up to 3 phones can control one light at the same time.

```
 ┌──────────────────────────┐        BLE (GATT, JSON)         ┌──────────────────────┐
 │  Light Control app       │  ◄──────────────────────────►   │  ESP32-C3 light      │
 │  app/light_control/      │   state · command · config ·    │  firmware/           │
 │  Flutter: Android + iOS  │   info · wave · ota_ctrl/data   │  light_control/      │
 └──────────────────────────┘                                 └──────────────────────┘
        │ many lights, groups, scenes,                              GPIO2/3/4 → RGB LED
        │ export/import, widget                                     NVS: settings, name, PIN
```

## Documents

| Document | What it covers |
|---|---|
| [protocol.md](protocol.md) | **The BLE protocol.** GATT layout, JSON payloads, commands, OTA. The contract both sides are built against. |
| [firmware.md](firmware.md) | BLE firmware: build, flash, modules, saved data, security, factory reset |
| [firmware-wifi.md](firmware-wifi.md) | The earlier Wi-Fi firmware (`esp_32.ino`), kept for reference |
| [guide/index.html](guide/index.html) | User guide: every screen and feature, with screenshots |
| [app/README.md](app/README.md) | The app: setup, build, run, project structure |
| [app/ble.md](app/ble.md) | App BLE layer: link, connection, manager, OTA |
| [app/data.md](app/data.md) | App data: models, store, export/import file format |
| [app/screens.md](app/screens.md) | App screens and features, one by one |
| [app/design.md](app/design.md) | Design system "Afterglow": dark/light tokens, type, brand logo & loader, orbs, glass components |
| [app/widget.md](app/widget.md) | Home-screen widgets (4×2 and 1×1) |
| [testing.md](testing.md) | Automated tests and the hardware test checklist |
| [code-review-2026-12-08.md](code-review-2026-12-08.md) | Code review of firmware 2.2.3 and the app: findings, fixes and test results |
| [light-control-plan.md](light-control-plan.md) | The original plan, with the status of each part |

## Repository layout

```
esp_32.ino, rgb-light.ino   Wi-Fi firmware (ESP32-C3) and the ESP8266 original, kept as-is
backup/                     older sketches
firmware/light_control/     BLE firmware (Arduino sketch)
firmware/build/             compile output (git-ignored)
app/light_control/          Flutter app
docs/                       these documents
```

## Quick start

```bash
# Firmware
~/development/arduino/arduino-cli compile \
  --fqbn esp32:esp32:esp32c3:PartitionScheme=min_spiffs,CDCOnBoot=cdc \
  --output-dir firmware/build firmware/light_control
~/development/arduino/arduino-cli upload -p /dev/ttyACM0 \
  --fqbn esp32:esp32:esp32c3:PartitionScheme=min_spiffs,CDCOnBoot=cdc firmware/light_control

# App (phone connected with USB debugging)
cd app/light_control
flutter test
flutter run
```

Then, in the app, tap **Add a light** and enter PIN `123456`.
