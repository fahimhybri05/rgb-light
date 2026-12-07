# Light Control firmware (ESP32-C3, BLE)

Sketch: [`firmware/light_control/`](../firmware/light_control/). Version 2.0.0, protocol 1.

The firmware drives one RGB LED and is controlled over **Bluetooth Low Energy** by the Light Control app. It replaces the Wi-Fi version ([firmware-wifi.md](firmware-wifi.md), `esp_32.ino`). The light features are the same and the code for them was moved over unchanged: color, brightness, power, per-channel mix, 4 presets, daily schedule, clock, and the light wave (daylight curve and breathing pulse).

New in the BLE version:
- Control from the app over BLE, by up to 3 phones at once
- Pairing with a 6-digit PIN
- Rename, and "find this light" (blink)
- Apply a whole configuration in one command (import, copy between lights)
- Firmware update over BLE (OTA)
- Factory reset with the BOOT button

Gone: the Wi-Fi access point, the web page and the HTTP API.

The wire format is specified in [protocol.md](protocol.md).

## Contents

- [Hardware](#hardware)
- [Build and flash](#build-and-flash)
- [First use](#first-use)
- [Modules](#modules)
- [Saved data](#saved-data)
- [Security](#security)
- [Factory reset](#factory-reset)
- [Diagnostics](#diagnostics)
- [Limits](#limits)

## Hardware

The GPIO mapping is the same as in `esp_32.ino`.

| Item | Value |
|---|---|
| Board | ESP32-C3 SuperMini (or ESP32-C3 Dev Module) |
| Red | GPIO2 |
| Green | GPIO3 |
| Blue | GPIO4 |
| LED type | Common anode (`COMMON_ANODE true`) |
| PWM | 5 kHz, 12-bit (duty 0–4095) |
| BOOT button | GPIO9: factory reset (read only, internal pull-up) |
| Onboard LED | GPIO8: blinks during a factory reset |

The wiring rules are unchanged:
- **The pins are not 5 V tolerant.** Feed the common anode from 3.3 V.
- **GPIO2 is a strapping pin** and must not be pulled LOW at power-up. A common-anode LED tied to 3.3 V keeps it HIGH.
- **Avoid GPIO18/19** (USB).

## Build and flash

**Requirements**
- esp32 Arduino core **3.x or 4.x**. The sketch is tested to compile with 4.0.0.
- Libraries:
  - **NimBLE-Arduino 2.x**: tested with 2.6.0
  - **ArduinoJson 7.x**: tested with 7.4.3

**Arduino IDE settings**
- Board: **ESP32C3 Dev Module**
- Partition Scheme: **Minimal SPIFFS (1.9MB APP with OTA/128KB SPIFFS)**. OTA needs two app slots.
- USB CDC On Boot: **Enabled**, for the serial log over USB
- Serial monitor: 115200 baud

**arduino-cli**

```bash
arduino-cli lib install "NimBLE-Arduino" "ArduinoJson"
arduino-cli compile \
  --fqbn esp32:esp32:esp32c3:PartitionScheme=min_spiffs,CDCOnBoot=cdc \
  --output-dir firmware/build firmware/light_control
arduino-cli upload -p /dev/ttyACM0 \
  --fqbn esp32:esp32:esp32c3:PartitionScheme=min_spiffs,CDCOnBoot=cdc firmware/light_control
```

On this machine, `arduino-cli` is at `~/development/arduino/arduino-cli`.

**Size** (core 4.0.0): 718 KB of 1.9 MB flash, and 26 KB of RAM used by globals.

**Build outputs** in `firmware/build/`:
- `light_control.ino.bin` is the image for **OTA updates**. The app bundles a copy at `app/light_control/assets/firmware/light_control.bin`.
- `light_control.ino.merged.bin` is the full flash image (bootloader + partitions + app), for flashing a blank board with `esptool` at offset 0.

> The first flash after the Wi-Fi firmware must be over USB, because it changes the partition table. After that, updates can go over BLE.

## First use

1. Flash the board and power it. The serial log shows:
   ```
   Light Control 2.0.0, ESP32-C3, build ..., reset: Power On
   BLE "Light-1A2B" advertising, MAC a0:b1:c2:d3:1a:2b, passkey 123456
   ```
2. In the app, tap **Add a light**, pick `Light-1A2B` and enter PIN **123456**.
3. Change the PIN on the light's **Device** page.

A board that ran the Wi-Fi firmware keeps its color, presets, schedule and light wave, because the NVS keys `st` and `wv` are unchanged.

## Modules

| File | Purpose |
|---|---|
| `light_control.ino` | `setup()`, `loop()`, BOOT-button factory reset |
| `config.h` | Pins, PWM, UUIDs, versions, timing constants |
| `light.h/.cpp` | Light state, presets, LED output, saving, name and passkey, identify blink |
| `clock_wave.h/.cpp` | Clock, schedule, light wave, reset reason |
| `commands.h/.cpp` | The command ops and the JSON the device sends (state, config, info) |
| `ble_service.h/.cpp` | NimBLE GATT server, advertising, pairing, command queue, notifications |
| `ota.h/.cpp` | Firmware update over BLE |

### `light_control.ino`

`setup()` does the following, in order:
1. Starts serial.
2. Sets up the BOOT button and onboard LED.
3. Starts the LEDs dark.
4. Loads the state and the wave.
5. Starts BLE.
6. Restores the saved color.
7. Marks the running firmware as valid for OTA rollback.

`loop()` runs, every 1 ms:
- `bleTick()`: runs queued commands and sends notifications
- `checkSchedule()`
- `waveTick()`
- `identifyTick()`
- `saveIfNeeded()`
- `factoryButtonTick()`
- `otaTick()`

All light state is changed from `loop()` only. BLE callbacks queue the commands, and `loop()` runs them.

### `config.h`

Every build-time constant lives here:
- pins
- PWM frequency and resolution
- `COMMON_ANODE`
- the GATT UUIDs
- `FW_VERSION` and `PROTO_VERSION`
- the default passkey
- the name length limit (`LC_NAME_MAX`, 20 bytes)
- notification timing (`NOTIFY_MIN_MS` = 50 ms, `WAVE_NOTIFY_MS` = 5 s)
- the BLE transmit power (`LC_TX_DBM` = 3 dBm)

### `light.h/.cpp` — state, LEDs, presets

Moved from `esp_32.ino` with the same logic and comments:
- `State` and `Preset` structs: the same byte layout, so old saved data still loads
- `setupLeds()`, `applyLeds()`: `channel × brightness(‰) × 4095 / 255000`, with switched-off channels dark
- `loadState()`: the magic byte and range checks, with defaults when invalid
- `markDirty()` and `saveIfNeeded()`: save 1 s after the last change, to spare the flash
- `usePreset()`, `savePreset()`
- `toPct()`, `fromPct()`, `effHex()`

New:
- **`markDirty()`** also calls `bleStateChanged()`, so every change reaches the phones.
- **`resetState()`** restores the factory values (used by the `factory` op).
- **Name and passkey** are stored under the NVS keys `nm` and `pk`:
  - `loadIdentity()`, `saveName()`, `savePasskey()`
  - `defaultName()` gives `Light-XXXX` from the last 2 bytes of the BLE MAC.
- **Identify:**
  - `startIdentify(ms)` blinks white/off at 2 Hz.
  - `applyLeds()` draws the blink while it runs.
  - `identifyTick()` redraws it and restores the light when it ends.

### `clock_wave.h/.cpp` — clock, schedule, wave

Moved unchanged from `esp_32.ino`:
- `clockNowMs()`, `setClock()`: time of day only, re-anchored on every call
- `checkSchedule()`:
  - acts only on the exact minute
  - at midnight, ends a manual wave pause
  - preset times fire before the daily on/off
  - an off time wins over a preset on the same minute
- `curveCtrl()`, `curveAt()`: Catmull-Rom control points into a cubic Bézier per hour, clamped to 0–100. The app has an exact copy in `lib/core/wave_curve.dart`.
- `inPulse()`, `waveBright()`, `waveTick()`: the pulse is `((1 − cos 2πt)/2)²`. LEDs refresh at 50 Hz during the pulse and at 1 Hz with the curve alone.
- `resetReason()`

New:
- `resetWave()` and `saveWave()`.
- `waveTick()` calls `bleWaveChanged()`, so the brightness the app shows follows the wave, at most every 5 s.

### `commands.h/.cpp` — ops and JSON

`runCommand()` dispatches on `op`. It returns `nullptr` on success, or the error string that goes into the error notify.

| op | Handler | Ported from |
|---|---|---|
| `set` | `opSet` | `handleSet()` |
| `preset` | `opPreset` | `handlePreset()` |
| `sched` | `opSched` | `handleSched()`; preset times are arrays now |
| `time` | `opTime` | `handleTime()` |
| `wave` | `opWave` | `handleWave()` |
| `config` | `opConfig` | new |
| `name` | `opName` | new |
| `identify` | `opIdentify` | new |
| `pin` | `opPin` | new |
| `factory` | `opFactory` | new |

The `num()` helper is the old `argOr()`: it clamps to a range, or returns the default when the field is missing. As with the HTML form, a missing boolean (`en`, `ce`, `pe`, `ro`/`go`/`bo` with `mx`) means off.

`buildState()`, `buildConfig()` and `buildInfo()` write the JSON described in [protocol.md](protocol.md).

### `ble_service.h/.cpp` — GATT server

- **Init** (`bleBegin()`):
  - starts NimBLE and loads the name and passkey
  - TX power 3 dBm, MTU 517
  - security: bonding, MITM and Secure Connections, `DisplayOnly` with a static passkey
- **Characteristics:** every one needs an encrypted, authenticated link (`*_ENC | *_AUTHEN`).
  - `state` and `config`: values kept current by `bleTick()`
  - `info`: built at each read
  - `command`: queued (4 deep) for `loop()`; a full queue answers `{"err":"busy"}`
  - `ota_ctrl` and `ota_data`: handed to `ota.cpp`
- **Notifications:**
  - `bleStateChanged()` sets a flag.
  - `bleTick()` sends at most one `state` notify per 50 ms, to every subscribed phone. In the same step it refreshes the `config` value and the advertising data.
- **Advertising:**
  - The advertising packet has flags, the 128-bit service UUID and 8 bytes of manufacturer data (31 bytes, the maximum).
  - The name goes in the scan response.
  - Advertising restarts after each connect while a slot is free (3 connections max) and after each disconnect.
- **Pairing:**
  - `onAuthenticationComplete()` drops a link that is not encrypted and authenticated.
  - `blePinChanged()`, after a `pin` op, deletes every other bond and disconnects the other phones.

### `ota.h/.cpp` — firmware update

The image is written to the inactive OTA slot as it arrives, inside the BLE write callback. It never sits in RAM.

- **`begin`:**
  - checks the size against the next OTA partition
  - calls `Update.begin()`
  - starts a SHA-256
  - answers `ready` with the chunk size: MTU − 7, at most 508
- **Data packets:**
  - each starts with a 4-byte offset, which must match the bytes received so far
  - the firmware acks every 16 KB and at the end
- **`end`:**
  - compares the SHA-256
  - calls `Update.end(true)` to switch the boot slot
  - answers `ok` and restarts after 500 ms
- **Errors:** any error, or a disconnect, aborts the update, and the running firmware stays.
- **Rollback:** `otaMarkValid()` calls `esp_ota_mark_app_valid_cancel_rollback()` after a good boot. This only matters when the bootloader has rollback enabled; otherwise it is harmless.

## Saved data

All saved data is in NVS, namespace `rgb`.

| Key | Contents | Written |
|---|---|---|
| `st` | Color, brightness, power, channels, schedule, 4 presets (`State`) | 1 s after the last change |
| `wv` | Light wave (`Wave`) | On `wave`, `config` or `factory` |
| `nm` | Device name | On `name`, `config` with a name, or `factory` (removed) |
| `pk` | Passkey | On `pin` |

The bonds (the phones' pairing keys) are kept by NimBLE in its own NVS namespace.

Not saved:
- **The clock:** the app sets it on every connect.
- **The manual wave pause:** it is cleared at restart.

## Security

- Every characteristic requires an encrypted and authenticated (MITM) link. A phone must pair with the passkey before it can read or write anything.
- **The default passkey is `123456` for every board, and it is printed on the serial log.** Change it from the app after adding the light. Anyone within BLE range who knows the passkey can pair.
- Changing the passkey unpairs every other phone. They must pair again with the new PIN.
- **OTA images are checked for integrity (SHA-256), not for authenticity.** Only a phone that is already paired can start an update.

## Factory reset

Hold the **BOOT button for 8 seconds while the light is running**. The onboard LED blinks after 1 s; release before 8 s to cancel. At 8 s the firmware:
- clears the `rgb` namespace: settings, name and passkey
- deletes all bonds
- restarts with factory settings and PIN `123456`

On each phone, remove the light from the phone's Bluetooth settings, then add it again in the app.

> Do not hold BOOT while powering up. GPIO9 is a strapping pin, so that starts the ROM download mode instead of the firmware.

The `factory` command from the app resets the settings and the name only. The passkey and bonds stay.

## Diagnostics

**Serial log (115200 baud)** shows:
- boot (version, build, reset reason)
- BLE start (name, MAC, passkey)
- connects and disconnects with the reason
- pairing results
- each light change
- schedule events
- wave pause and resume
- `Saved` on each flash write
- command errors
- OTA progress

**`info` characteristic** (Device page in the app):
- firmware and protocol version
- uptime
- free heap and the largest block
- last reset reason
- clock
- MAC
- connected phones

Reset reasons: `Exception/panic` or a watchdog means a program fault. `Brownout` or `Power On` points to the supply.

## Limits

- **Connections:** 3 phones at once (`CONFIG_BT_NIMBLE_MAX_CONNECTIONS`).
- **Clock:** after a power cut it is unset until a phone connects. Schedule events are skipped if the clock is set to a time past them.
- **Payload size:** JSON payloads are limited to 512 bytes (the BLE attribute limit). The largest, a full `config`, is about 450 bytes.
- **Notifications:** while the wave runs, `state` notifies at most every 5 s, so the app's brightness can lag the LED by that much.
