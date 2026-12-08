# Light Control firmware (ESP32-C3, BLE)

Sketch: [`firmware/light_control/`](../firmware/light_control/). Version 2.2.4, protocol 4.

The firmware drives one RGB LED and is controlled over **Bluetooth Low Energy** by the Light Control app. It replaces the Wi-Fi version ([firmware-wifi.md](firmware-wifi.md), `esp_32.ino`). The light features are the same and the code for them was moved over unchanged: color, brightness, power, per-channel mix, 4 presets, daily schedule, clock, and the light wave (daylight curve and breathing pulse).

New in the BLE version:
- Control from the app over BLE, by up to 3 phones at once
- Pairing with a 6-digit PIN
- Rename, and "find this light" (blink)
- Apply a whole configuration in one command (import, copy between lights)
- Firmware update over BLE (OTA)
- Factory reset with the BOOT button
- **2.1:** a free-point light wave: up to 48 points at any second of the day, with brightness and an optional color each, a smooth curve between them, and up to 4 breathing pulses of 0.5 s to 12 h; a `preview` command for the app's wave editor
- **2.2:**
  - The light keeps the date and the phone's time zone rule, so it follows daylight saving changes by itself, and the clock survives a restart.
  - Up to 3 waves for different weekdays.
  - Points tied to sunrise or sunset, worked out on the light from its location.
  - A style for each stretch of the curve: smooth, straight or hold.
  - Pulse shapes: breathe, ramp, candle, blink and heartbeat.
  - Smooth low dimming: the CIE lightness curve with 13-bit PWM.
- **2.2.4** (fixes from the code review of 8 December 2026):
  - The pairing lockout now also works after the PIN is changed.
  - Connections that are not encrypted 60 s after connecting are dropped.
  - OTA: `begin` answers `busy` while a finished update waits for its restart or a new image is not yet confirmed; an update with no data for 30 s ends with `timeout`; the end step runs in `loop()`.
  - The BOOT factory reset also clears the clock.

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
| PWM | 4 kHz, 13-bit (duty 0–8191). 5 kHz cannot reach 13 bits on the C3. |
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

**Size** (core 4.0.0): 753 KB of 1.9 MB flash (38 %), and 32 KB of RAM used by globals.

**Build outputs** in `firmware/build/`:
- `light_control.ino.bin` is the image for **OTA updates**. The app bundles a copy at `app/light_control/assets/firmware/light_control.bin`.
- `light_control.ino.merged.bin` is the full flash image (bootloader + partitions + app), for flashing a blank board with `esptool` at offset 0.

> The first flash after the Wi-Fi firmware must be over USB, because it changes the partition table. After that, updates can go over BLE.

## First use

1. Flash the board and power it. The serial log shows:
   ```
   Light Control 2.2.4, ESP32-C3, build ..., reset: Power On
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
4. Loads the state, then the time zone and location (`clockBegin()`), then the waves.
5. Starts BLE.
6. Restores the saved color.
7. Turns on the watchdog for `loop()` (`enableLoopWDT()`, 2.2.3).
8. (Then, in `loop()`: once the board has run for 15 s with BLE up, `otaMarkValid()` confirms a new OTA image, so the bootloader keeps it.)

`loop()` runs, every 1 ms:
- `bleTick()`: runs queued commands and sends notifications
- `checkSchedule()`
- `waveTick()`
- `identifyTick()`
- `saveIfNeeded()`
- `factoryButtonTick()`
- `otaTick()`

All light state is changed from `loop()` only. BLE callbacks queue the commands, and `loop()` runs them.

**Watchdog (2.2.3).** If `loop()` stops running for 5 s (a hang), the task watchdog restarts the chip. A restart keeps the clock (only a power cut loses it), so the wave and schedule carry on, and `info` reports the reset as `Task Watchdog`. Nothing in `loop()` blocks that long: OTA flash writes run in the BLE host task. Since 2.2.4 the OTA end step (SHA-256 check and `Update.end()`, which reads the image once) runs in `loop()` through `otaTick()`; it takes well under a second. The Arduino core leaves this watchdog off unless the sketch turns it on.

### `config.h`

Every build-time constant lives here:
- pins
- PWM frequency and resolution: 4 kHz, 13 bits (8191 steps; 13 bits allow at most about 4.9 kHz on the C3)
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
- `setupLeds()`, `applyLeds()`: `channel / 255 × lightOutput(brightness) × 8191`, with switched-off channels dark. Since 2.2, `lightOutput()` maps brightness to light along the CIE 1976 lightness curve, so equal steps look equal and the lowest levels stay smooth (1 % is 9 steps, not 1). Before 2.2 the output was linear in brightness, with 4095 steps.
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
- **Preview** (2.1): `startPreview(br, r, g, b, ms)` shows a brightness and color for up to 5 s without saving or pausing the wave; `previewTick()` restores the light. Identify wins over a preview.

### `clock_wave.h/.cpp` — clock, schedule, sun, wave

Clock (rewritten in 2.2):
- **Two modes.** With a date (`time` op with `utc` and `tz`), `setClockUtc()` sets the system clock to UTC and the POSIX time zone rule with `setenv("TZ")` and `tzset()`; local time, daylight saving included, then comes from `localtime_r()`. The rule is saved under `tz`. Without a date (older apps send only `s`), `setClock()` anchors a time of day to `millis()` as before. A light that knows the date ignores a time-of-day-only set.
- **`clockBegin()`** loads the time zone and location. The ESP32 keeps its system clock across a software restart (OTA, crash), so when the clock still reads a date after 2023 the light carries on with it; after a power cut it waits for a phone.
- **Asking for the time (2.2.2):** `clockNeedsTime()` is true when the light has no date, or when no phone has set it for `CLOCK_RESYNC_S` (24 h; the crystal drifts about 2 s a day). It sets bit 1 of the advertisement's flags byte; `bleTick()` checks every 10 s and refreshes the advertisement when it changes. On Android the app answers from the background, also when it is closed, so a light near the phone gets its clock back within about a minute of a power cut.
- `clockNowMs()`, `clockWeekday()`, `clockDate()`.

- `checkSchedule()` (from `esp_32.ino`, changed in 2.2):
  - acts only on the exact minute
  - when the day changes, ends a manual wave pause (also in zones whose clocks skip 00:00)
  - preset times fire before the daily on/off
  - an off time wins over a preset on the same minute
  - daylight saving: each event remembers the day and minute it last ran, so the hour repeated when clocks go back does not fire it twice; events in the hour skipped when clocks go forward still run
  - without a date, a new day is counted only when the time of day jumps back by more than 12 h (23:59 to 00:00); a small backward correction from a phone is not a new day (2.2.4)
- `clockTick()` re-anchors the time-of-day clock (used before the light knows the date) from `loop()`. `clockNowMs()` only reads, under a lock, so the BLE task can call it while building `info`. `clockTz()` copies the time zone rule under the same lock (2.2.4).
- `resetReason()`, moved unchanged from `esp_32.ino`.

Aquarium features (2.2.1):
- **Feeding light** (`startFeed()`, `stopFeed()`, `feedTick()` in `light.cpp`): for 1–60 minutes the LEDs show a set brightness in the color in force, also when the light is off, then the normal light again. A `set` or `preset` ends it. State carries the seconds left (`fd`), notified each minute.
- **Moon** (`moonLight()`): the moon's lit fraction from the mean month since the new moon of 2000-01-06 18:14 UTC, good to about a day. A wave with the moon flag scales levels up to 10 % by it (dark at new moon) and blends back to the plain curve by 20 %, so dawn and dusk stay smooth.
- **Algae control** (`setDim()`, `dimActive()`): all light, wave and manual, a percentage lower until a UTC time, saved in NVS key `dim`. It ends by itself once the clock passes that time; without a date it stays on. `waveBright()` applies it to `waveBrightRaw()`.

Sun (2.2):
- **`setLocation()` / `clearLocation()`**: latitude and longitude, saved under `loc`.
- **`sunTimes()`**: today's sunrise and sunset in local time, with the "Almanac for Computers" method (zenith 90.833°). Within about a minute of published tables. Polar day gives 00:00–23:59:59 and polar night noon–noon. Without a location or date: 06:00 and 18:00. The app has the same code in `lib/core/sun.dart`.

The wave (see [protocol.md](protocol.md#wave)):
- **`Wave`**: weekday bits, up to 48 `WavePoint`s (time or sun offset, brightness, optional color, anchor, style) and 4 `WavePulse`s (shape, window in seconds, low/high %, period in ms). `waves[3]` holds the 3 slots.
- **`waveResolve()`**: picks today's slot (the first whose days hold today; slot 0 without a date) and places its points for today: sun points at today's sunrise or sunset plus their offset, all sorted (insertion sort, stable), equal times one second apart. It runs after a wave write, a `time`, a `loc`, at start, and when `waveTick()` sees a new day.
- **`curveAt()`**: per stretch, by the first point's style: a monotone cubic (PCHIP, Fritsch–Butland tangents) that never overshoots, a straight line, or a hold. It wraps around midnight. The app has an exact copy in `lib/core/wave_curve.dart`, tested against values from this code compiled on a PC.
- **`waveColor()`**: with colors on, fades between the points' colors (smoothstep, straight or held, by style); points without a color use the stored color. `applyLeds()` uses it through `currentColor()`.
- **`waveBright()`**: the curve's brightness, then the first enabled pulse whose window holds now, scaled between low and high by `pulseLevel()`: breathe `((1 − cos 2πp)/2)²`, ramp, candle (value noise from an integer hash, `hash01()`, eased with a smoothstep, so every light flickers the same), blink, heartbeat. Timed from the window start.
- **`waveTick()`**: refreshes the LEDs at 50 Hz while the wave runs, and calls `bleWaveChanged()`, so the brightness the app shows follows the wave, at most every 5 s. Once a second it checks for a new day and then re-resolves (another weekday's wave, new sun times).
- **`waveEncode()` / `waveDecode()`**: the binary format of the wave characteristics, also used to save each slot in NVS. `waveDecode()` reads format 2 and format 1 (2.1), and rejects anything out of range.
- **`loadWave()`**: reads `ws0`–`ws2`. When `ws0` is missing it converts the wave saved by 2.1 (`wv2`) or the 24-hour wave of 2.0 (`wv`) into slot 0, every day, and saves it; otherwise slot 0 gets the default daylight shape. Slots 1 and 2 start unused.
- **`waveRev`**: bumps on every save, reset or location change and goes out as `wq` in `state`, so phones read the waves again.

### `commands.h/.cpp` — ops and JSON

`runCommand()` dispatches on `op`. It returns `nullptr` on success, or the error string that goes into the error notify.

| op | Handler | Ported from |
|---|---|---|
| `set` | `opSet` | `handleSet()` |
| `preset` | `opPreset` | `handlePreset()` |
| `sched` | `opSched` | `handleSched()`; preset times are arrays now |
| `time` | `opTime` | `handleTime()`; since 2.2 also `utc` and `tz` |
| `wave` | `opWave` | `handleWave()`; since 2.1 only `resume` |
| `config` | `opConfig` | new |
| `name` | `opName` | new |
| `identify` | `opIdentify` | new |
| `pin` | `opPin` | new |
| `factory` | `opFactory` | new |
| `preview` | `opPreview` | new in 2.1 |
| `loc` | `opLoc` | new in 2.2 |

`applyWaveBinary(slot, …)` handles writes to the wave characteristics: decode, save the slot, re-resolve, bump `waveRev`, end a manual pause.

The `num()` helper is the old `argOr()`: it clamps to a range, or returns the default when the field is missing. As with the HTML form, a missing boolean (`en`, `ro`/`go`/`bo` with `mx`) means off.

`buildState()`, `buildConfig()` and `buildInfo()` write the JSON described in [protocol.md](protocol.md).

### `ble_service.h/.cpp` — GATT server

- **Init** (`bleBegin()`):
  - starts NimBLE and loads the name and passkey
  - TX power 3 dBm, MTU 517
  - security: bonding, MITM and Secure Connections, `DisplayOnly`. NimBLE's static passkey is always `123456`, whatever the PIN: NimBLE-Arduino 2.x calls `onPassKeyDisplay()` only while it is `123456`, and that callback hands out the real PIN (since 2.2.4; see Pairing)
- **Characteristics:** every one needs an encrypted, authenticated link (`*_ENC | *_AUTHEN`).
  - `state` and `config`: values kept current by `bleTick()`
  - `info`: built at each read
  - `command`: queued (4 deep) for `loop()`; a full queue answers `{"err":"busy"}`
  - `wave`, `wave1`, `wave2` (slots 0–2): binary writes go through the same queue (tagged with the slot), so they run in order with commands; their read values are refreshed with `config`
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
  - Lockout: each failed passkey pairing can tell an attacker in range one bit of a fixed passkey. After 3 failures in a row, pairing uses a random passkey for 1 minute, so nothing succeeds and nothing is learned. Each new lockout doubles, up to 1 hour; a successful pairing resets it. Phones already paired reconnect with their keys and are not affected.
  - Since 2.2.4 the lockout works with any PIN. Before, `blePinChanged()` gave NimBLE the new PIN as its static passkey; NimBLE then used it directly and never called `onPassKeyDisplay()`, where the lockout lives. Now the static passkey stays `123456` and `onPassKeyDisplay()` returns the PIN from `passkey` (or a random one while locked).
  - Only a failure after a passkey was handed out counts. A phone whose bond was deleted on the light (PIN change, factory reset) fails to encrypt at each reconnect without any passkey; that does not count, so it cannot lock out the owner.
  - The lockout measures time since it began, and `bleTick()` clears it once it has run out, so it cannot come back when `millis()` wraps (2.2.4; before, it could flip on after about 24.8 days without a pairing attempt).
  - **Idle connections (2.2.4):** a connection that is still not encrypted 60 s after it connected is dropped from `loop()`. Without this, three devices that connect and never pair fill the 3 slots, advertising stops and the owner is locked out. A bonded phone encrypts within a second. A first pairing starts at the first characteristic access, right after connect, and the user has to read the PIN and type it; 30 s would be tight for that, so the limit is 60 s.
  - `blePinChanged()`, after a `pin` op, deletes every other bond and disconnects the other phones. The caller's address is taken when its command arrives, so its bond is kept even if it has disconnected since.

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
- **`end`:** the write callback only marks the update as ending. `otaTick()` in `loop()` then (since 2.2.4; before, all of it ran on the 4 KB host task stack):
  - compares the SHA-256
  - calls `Update.end(true)` to switch the boot slot
  - answers `ok` and restarts after 500 ms
- The write callbacks and `otaTick()` share the update's state under a mutex. Data packets that arrive after `end` are ignored.
- **`busy` (2.2.4):** besides a running update, `begin` is refused while a finished update waits for its restart, and while the running image is still pending (`esp_ota_get_state_partition()` on the running partition reads `ESP_OTA_IMG_PENDING_VERIFY`, the first 15 s after an update). In both cases the next OTA slot holds the image the light needs: the new one about to boot, or the old one to roll back to.
- **Timeout (2.2.4):** `otaTick()` drops an update that has had no data packet for 30 s and answers `{"ota":"error","msg":"timeout"}`. Without it, an app killed mid-update while the phone keeps the link would block every other update with `busy`.
- **Errors:** any error, or a disconnect, aborts the update, and the running firmware stays.
- **Rollback:** the bootloader has rollback on. `verifyRollbackLater()` returns true, so the Arduino core leaves a new image "pending" instead of accepting it before `setup()`. `otaMarkValid()` confirms it after 15 s of running with BLE up. An image that crashes or restarts before then (a boot loop) is replaced by the previous one at the next boot. A power cut within those 15 s also rolls back; update again. Images flashed over USB are not affected.

## Saved data

All saved data is in NVS, namespace `rgb`.

| Key | Contents | Written |
|---|---|---|
| `st` | Color, brightness, power, channels, schedule, 4 presets (`State`) | 1 s after the last change |
| `ws0`–`ws2` | Wave slots, in the binary format of the wave characteristics | On a wave write or `factory` |
| `tz` | POSIX time zone rule | On a `time` op with a new rule |
| `loc` | Latitude and longitude, 2 floats | On `loc`, `config` with `loc`; removed by `factory` |
| `wv2` | The wave of 2.1. Read once to convert it, then left alone. | Never by 2.2 |
| `wv` | The 24-hour wave of 2.0. Read once to convert it, then left alone. | Never by 2.1 or later |
| `nm` | Device name | On `name`, `config` with a name, or `factory` (removed) |
| `pk` | Passkey | On `pin` |

The bonds (the phones' pairing keys) are kept by NimBLE in its own NVS namespace.

Not saved:
- **The clock:** the app sets it on every connect. It survives a software restart, not a power cut (and not a BOOT factory reset, since 2.2.4).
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
- sets the clock to 0 (2.2.4), so the light starts without a date, as after a power cut. Before, the clock survived the restart without the time zone: the light ran on UTC until a phone synced, then local time jumped.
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
- clock, date, weekday and time zone rule
- today's sunrise and sunset, and the location
- MAC
- connected phones

Reset reasons: `Exception/panic` or a watchdog (`Task Watchdog`: `loop()` hung for 5 s) means a program fault. `Brownout` or `Power On` points to the supply.

## Limits

- **Connections:** 3 phones at once (`CONFIG_BT_NIMBLE_MAX_CONNECTIONS`).
- **Clock:** after a power cut it is unset until a phone sets it: an Android phone with the app installed does this from the background, also with the app closed, when it is in range; otherwise at the next connect. Schedule events are skipped if the clock is set to a time past them. The time zone rule is the phone's for the current year; a change of the rule itself (a country dropping daylight saving) reaches the light at the next connect.
- **Payload size:** payloads are limited to 512 bytes (the BLE attribute limit). The largest JSON, a full `config`, is about 250 bytes; the largest wave is 441 bytes.
- **Wave:** 3 slots of 48 points and 4 pulses each. Times resolve to the second; sun offsets reach ±12 h; a pulse period is at least 0.5 s and at most 12 h. Sun times are within about a minute.
- **Notifications:** while the wave runs, `state` notifies at most every 5 s, so the app's brightness can lag the LED by that much.
