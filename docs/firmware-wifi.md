# RGB Light firmware, Wi-Fi version (ESP32-C3, `esp_32.ino`)

> This is the earlier Wi-Fi firmware, kept for reference. The current firmware is the BLE version: see [firmware.md](firmware.md).

Firmware: [`esp_32.ino`](../esp_32.ino). It is a port of the ESP8266 sketch [`rgb-light.ino`](../rgb-light.ino), with the same web page, features and HTTP API.

The board drives one RGB LED with PWM, runs its own Wi-Fi access point, and serves a control page plus a small HTTP API. It needs no internet, no cloud and no app: any phone or laptop browser can control it.

## Contents

- [Quick start](#quick-start)
- [Hardware](#hardware)
- [Building and flashing](#building-and-flashing)
- [Features](#features)
- [HTTP API](#http-api)
- [Saved data](#saved-data)
- [Diagnostics](#diagnostics)
- [Configuration constants](#configuration-constants)
- [Limits and known behavior](#limits-and-known-behavior)

## Quick start

1. Flash the sketch (see [Building and flashing](#building-and-flashing)).
2. Join the Wi-Fi network **`RGB-Light`**, password **`12345678`**.
3. Open **http://192.168.4.1** in a browser.

The page sets the board clock from your device automatically, so the schedule and light wave start working as soon as you open it.

## Hardware

| Item | Value |
|---|---|
| Board | ESP32-C3 (Dev Module or SuperMini) |
| Red | GPIO2 |
| Green | GPIO3 |
| Blue | GPIO4 |
| LED type | Common anode (`COMMON_ANODE true`) |
| PWM | 5 kHz, 12-bit (duty 0–4095) |

On the ESP8266 build the same channels were D7 = Red, D6 = Green, D5 = Blue.

### Wiring rules

- **The ESP32-C3 pins are not 5 V tolerant.** Feed the LED's common anode from **3.3 V**, never 5 V.
- **GPIO2 is a strapping pin.** It must not be pulled LOW at power-up. A common-anode LED tied to 3.3 V keeps it HIGH, so this wiring is safe.
- **Avoid GPIO8 and GPIO9** (boot mode) and **GPIO18/19** (USB). On the SuperMini, GPIO8 is the onboard LED and GPIO9 is the BOOT button.

With a common-anode LED the PWM output is inverted in hardware (`ledcOutputInvert`). A duty of 0 therefore keeps the pin HIGH and the LED off. For a common-cathode LED, set `COMMON_ANODE` to `false`.

## Building and flashing

- Arduino IDE with the **esp32 core 3.x** (the code uses the 3.x `ledcAttach` API).
- Board: **ESP32C3 Dev Module**. Use this for the SuperMini as well.
- **Tools > USB CDC On Boot: Enabled**, to see the serial log over the USB port.
- Serial monitor: **115200 baud**.

Libraries used, all bundled with the core: `WiFi`, `WebServer`, `Preferences`, `esp_system`.

## Features

### Color and brightness

- Pick any color with the color picker, or tap one of 9 quick colors: red, green, blue, white, yellow, cyan, magenta, orange and UV (`#6a00ff`).
- Brightness runs from 0 to 100 %.
- The power button switches the light on and off. The color and brightness are kept while it is off.
- Picking a color turns the light on and switches all three channels on.

Each channel's output is computed as follows:

```
duty = channel (0-255) × brightness (per mille, 0-1000) × 4095 / 255000
```

A channel that is switched off, or a light that is off, gets a duty of 0.

### Mix (per-channel control)

Each of Red, Green and Blue has its own level (0–100 %) and its own on/off switch. A switched-off channel keeps its level, so switching it back on restores that level. Levels convert to 0–255 with rounding: `(p × 255 + 50) / 100`, and back with `(v × 100 + 127) / 255`.

### Presets

There are 4 slots. Each slot stores a color, a brightness and the channel switches.

- **Tap a slot** to use it. This turns the light on.
- **Save** stores the light's current setting in that slot. The page asks for confirmation first. The slot's schedule time is kept.
- Each slot can also switch on automatically at a set time of day (see [Schedule](#schedule)).

| Slot | Factory default | Brightness | Default time (disabled) |
|---|---|---|---|
| 1 | Warm white `ff963c` | 80 % | 19:00 |
| 2 | Red `ff0000` | 100 % | 20:00 |
| 3 | Blue `0000ff` | 100 % | 21:00 |
| 4 | UV `6a00ff` | 100 % | 22:00 |

### Clock

The board has no battery-backed clock and no internet time. It keeps time of day only, counted from `millis()`.

- The page script sends the device's local time each time the page loads (`/time?s=…`).
- Without JavaScript, set the clock by hand with the **Set** form.
- **The clock is lost on power loss or restart.** The schedule and light wave wait until it is set again.

### Schedule

- **Daily on/off:** turn the light on at one time and off at another. The default times are 18:00 and 23:00, and the schedule is disabled by default.
- **Preset times:** each preset can switch on at its own time every day.
- Schedule events fire only at the moment the clock reaches that minute. A manual on/off in between is kept until the next event.
- When an "off" time and a preset time fall on the same minute, the off time wins.

### Light wave

The light wave needs the clock, like the schedule. It changes brightness only while the light is on.

**Daylight curve.** You set a brightness percentage for each hour (00–23). The board follows a smooth curve through those 24 points: a cubic Bézier per hour with Catmull-Rom control points, clamped to 0–100 %. The page chart draws exactly the same curve. Drag on the chart or type values into the per-hour fields. **Reset to daylight shape** restores the default:

```
00-05: 5 %   06: 15   07: 35   08: 60   09: 85
10-15: 100   16: 90   17: 75   18: 60   19: 45
20: 30       21: 20   22: 10   23: 5
```

**Breathing pulse.** Brightness rises and falls smoothly in a repeating cycle.

- It runs only between a start and an end time. The window may pass midnight. Equal start and end times mean all day.
- **Low % / High %** set the range, as a percentage of the brightness in force: the slider's value, or the curve's value when the curve is on.
- **Seconds** is the length of one breath, from 0.5 to 60 s in 0.5 s steps.
- The shape is `w = ((1 − cos 2πt) / 2)²`. Squaring makes the breath look even, because the eye sees brightness roughly squared.
- Defaults: off, 20:00–23:00, 20–100 %, 4 s.

**Manual pause.** Changing brightness by hand pauses the wave until midnight. This includes the brightness slider and using a preset. While paused, the page shows "Paused until midnight · Resume". **Resume**, or saving the wave settings, starts it again. The pause lives in RAM only, so a restart also clears it.

**Refresh rate.** During the pulse window the LEDs update 50 times per second. With only the curve running, they update once per second.

### Web page

- Self-contained: no fonts, images or CDN, because the board's network has no internet. The dark theme uses a 2-column layout on screens 760 px and wider.
- **Works without JavaScript:** every control is a plain link or form.
- With JavaScript, the color picker and sliders update the LEDs live. Power, quick colors and presets apply without a page reload; the page redraws itself from the `/state` JSON.
- Requests go out one at a time, in order. A new slider request replaces a queued one of the same kind, so dragging never floods the board.
- The script is written in old-style JavaScript so that older phone browsers can run it.
- The page is streamed in 1436-byte chunks (one TCP segment) with placeholders filled in as it is sent. It is never held whole in RAM.

### Wi-Fi

- Access-point mode only. SSID `RGB-Light`, WPA2 password `12345678`, IP `192.168.4.1`.
- Transmit power is lowered to **8.5 dBm**. Each transmit burst dips the 3.3 V rail, which shows as LED flicker; lower power reduces it. 8.5 dBm still covers a room, and small C3 boards with chip antennas often work better at low power.

## HTTP API

Every endpoint uses `GET`. Endpoints that change state answer with `303 See Other` to `/` by default, so links and forms return to the page. Add **`x=1`** to `/set`, `/preset` or `/wave` to get the `/state` JSON instead. `/time?…&x=1` answers `204 No Content`.

Out-of-range numbers are clamped to their valid range. Invalid times are ignored.

### `GET /set`

Change color, brightness or power. Any subset of parameters may be sent.

| Parameter | Value | Effect |
|---|---|---|
| `c` | `rrggbb` or `#rrggbb` | Set color; light on; all channels on |
| `r`, `g`, `b` | 0–255 | Mix color by channel; light on; all channels on |
| `mx=1` with `rp`, `gp`, `bp` | 0–100 | Mixer: channel levels in percent; light on |
| `ro`, `go`, `bo` | `1` | Mixer channel switches. **With `mx=1`, a missing switch means that channel is off.** |
| `br` | 0–100 | Brightness. A change pauses the light wave. |
| `on` | `0` / `1` | Power. Applied last, so `on=0` overrides the "light on" of the other parameters. |
| `x` | `1` | Reply with `/state` JSON |

Examples:

```
/set?c=ff6000&br=60
/set?on=0
/set?mx=1&rp=100&gp=40&bp=0&ro=1&go=1
```

### `GET /preset`

| Request | Effect |
|---|---|
| `/preset?n=1-4` | Use preset N. Light on; pauses the light wave if the wave is enabled. |
| `/preset?n=1-4&save=1` | Store the current setting in preset N |

### `GET /sched`

Saves the whole schedule in one request. Send every field, because missing checkboxes mean "off".

| Parameter | Value | Effect |
|---|---|---|
| `en` | `1` | Daily on/off enabled (missing = disabled) |
| `ton`, `toff` | `HH:MM` | On and off times |
| `p1`…`p4` | `1` | Preset N scheduled (missing = not scheduled) |
| `t1`…`t4` | `HH:MM` | Preset N time |

### `GET /time`

Set the board clock.

| Request | Effect |
|---|---|
| `/time?t=HH:MM` | Set to that minute |
| `/time?s=0-86399` | Set to seconds after midnight |

### `GET /wave`

Saves the whole wave configuration in one request. Saving also ends a manual pause.

| Parameter | Value | Effect |
|---|---|---|
| `ce` | `1` | Daylight curve on (missing = off) |
| `h0`…`h23` | 0–100 | Curve brightness at each hour |
| `pe` | `1` | Breathing pulse on (missing = off) |
| `ps`, `pt` | `HH:MM` | Pulse window start and end |
| `pl`, `ph` | 0–100 | Pulse low and high, % |
| `pp` | 0.5–60 | Seconds per breath |

`/wave?resume=1` ends a manual pause without changing the settings.

### `GET /state`

Returns the current state as JSON:

```json
{"r":255,"g":150,"b":60,"br":80,"on":1,"ch":7,
 "wa":0,"wb":80,"wh":0,
 "p":[["ff963c",80],["ff0000",100],["0000ff",100],["6a00ff",100]]}
```

| Field | Meaning |
|---|---|
| `r`, `g`, `b` | Stored color, 0–255. Switched-off channels keep their value here. |
| `br` | Brightness set by hand, % |
| `on` | Power, 0/1 |
| `ch` | Channel switches bitmask: bit 0 red, bit 1 green, bit 2 blue (7 = all on) |
| `wa` | 1 = the light wave is changing the light now |
| `wb` | Brightness shown now, %, including the wave |
| `wh` | 1 = wave paused by hand until midnight |
| `p` | Presets: `[color as shown (off channels dark), brightness %]` |

### `GET /info`

Returns plain-text diagnostics: build date, uptime, free heap, largest heap block and fragmentation, connected devices, clock, wave status and the last reset reason.

### Other paths

Any other path returns `404 Not found`.

## Saved data

Settings are stored in NVS flash through `Preferences`, in namespace `rgb`.

| Key | Contents | When written |
|---|---|---|
| `st` | Color, brightness, power, channel switches, schedule, 4 presets | 1 s after the last change, so slider drags don't wear out the flash |
| `wv` | Light wave settings | Only when the wave settings are saved |

Each record starts with a magic byte (`0x5D` for `st`, `0x57` for `wv`) and is range-checked when it loads. An invalid or missing record is replaced with factory defaults: white, 100 %, on, all channels, schedule off, the default presets and the default wave. The wave has its own key, so firmware that adds the wave keeps older saved state.

A running wave never writes to flash: the current brightness is computed, not stored.

Not saved, and lost on restart: the clock and the manual wave pause.

## Diagnostics

**Serial log (115200 baud).** The log shows boot messages and the reset reason, every HTTP request with the client IP and free heap, devices joining and leaving, state changes, schedule events, wave pause and resume, and "Saved" on each flash write.

**`/info` reset reasons:**

- `Exception/panic` or a `… Watchdog` reason means a program fault.
- `Power On`, `Brownout` or `External pin` means the supply dipped or the reset pin was pulled. That points to wiring or power, not the code.

## Configuration constants

All at the top of `esp_32.ino`:

| Constant | Default | Purpose |
|---|---|---|
| `AP_SSID` | `"RGB-Light"` | Wi-Fi network name |
| `AP_PASS` | `"12345678"` | Wi-Fi password, at least 8 characters |
| `PIN_R`, `PIN_G`, `PIN_B` | 2, 3, 4 | LED pins |
| `PWM_FREQ` | 5000 | PWM frequency, Hz |
| `PWM_BITS` | 12 | PWM resolution |
| `COMMON_ANODE` | `true` | `false` for a common-cathode LED |
| `NUM_PRESETS` | 4 | Number of preset slots |
| `DAYLIGHT[24]` | see above | Default curve shape |

Changing the `State` or `Wave` struct layout invalidates the saved data. The record then fails its checks and resets to defaults; change the magic byte too, to make the reset deliberate.

## Limits and known behavior

- **Security:** The API has no authentication. Anyone who joins the access point can control the light. The default password `12345678` is public in the source. Change `AP_PASS` before deploying anywhere shared.
- After a power loss the clock is unset, so the schedule and wave do nothing until a device opens the page or calls `/time`.
- Schedule events fire only on the exact minute. If the clock is set to a time past an event, that event is skipped until the next day.
- The clock drifts with the crystal (`millis()`). Opening the page re-syncs it.
- The web server handles one request at a time.
