# Light Control BLE protocol — version 3

This is the contract between the BLE firmware (`firmware/light_control/`) and the Light Control app (`app/light_control/`). Both sides are built against this file, so change it first and bump `PROTO_VERSION` when a change is not backward compatible.

The behavior mirrors the Wi-Fi HTTP API of `esp_32.ino` (see [firmware.md](firmware.md)). Field names are the same wherever possible. One deliberate difference: **all times are integers**, instead of `"HH:MM"` strings: minutes after midnight (0–1439) for the schedule and presets, and seconds after midnight (0–86399) for the [wave](#wave). That keeps payloads short and parsing trivial on both sides.

## GATT layout

One primary service. All UUIDs share the tail `-f8b6-4b18-8302-fd5fe540b5b4`.

| Name | UUID | Properties | Payload |
|---|---|---|---|
| Service | `4c430001-f8b6-4b18-8302-fd5fe540b5b4` | — | — |
| `state` | `4c430002-…` | read, notify | JSON, [State](#state) |
| `command` | `4c430003-…` | write (with response) | JSON, one [op](#commands) per write |
| `config` | `4c430004-…` | read | JSON, [Config](#config) |
| `info` | `4c430005-…` | read | JSON, [Info](#info) |
| `ota_ctrl` | `4c430006-…` | write (with response), notify | JSON, [OTA](#ota) |
| `ota_data` | `4c430007-…` | write without response | binary, [OTA](#ota) |
| `wave` | `4c430008-…` | read, write (with response) | binary, [Wave](#wave) slot 0. Protocol 2. |
| `wave1` | `4c430009-…` | read, write (with response) | binary, wave slot 1. Protocol 3. |
| `wave2` | `4c43000a-…` | read, write (with response) | binary, wave slot 2. Protocol 3. |

- All payloads except `ota_data` and the wave characteristics are UTF-8 JSON without whitespace.
- The app requests **MTU 517**. Every JSON payload is at most 512 bytes (the BLE attribute limit).
- **Minimum MTU for `state` notifications: 202.** A notification carries at most MTU − 3 bytes, and the longest `state` is 199 bytes (`seq` and `wq` at 65535, `ws` at `-1`, `fd` at 3600, `wc` present, every preset at 100 %); a typical one is about 165 bytes. With a smaller MTU (23 when the exchange fails, 185 on some iPhones) a notification can arrive cut off and fail to parse. A read is not limited this way (a long read returns the whole value), so on a parse failure the app reads `state` again. Error objects and OTA notifications are under 64 bytes and fit any MTU.
- **Security:** every characteristic needs an encrypted and authenticated (MITM) link. The first access triggers OS pairing with a 6-digit passkey. The default passkey is `123456`.
  - After 3 failed passkey pairings in a row, pairing is locked: for 1 minute, doubling with each new lockout up to 1 hour, every pairing fails. This works for any PIN since 2.2.4 (before, only for `123456`). Bonded phones are not affected.
  - Since 2.2.4 the device drops a connection that is not encrypted 60 s after it connected, so devices that never pair cannot hold the connection slots. A bonded phone encrypts within a second; a first pairing must be finished within that time.
- The device allows up to **3 connections** at a time and keeps advertising while connected.

## Advertising

- **Advertising packet:** flags, the 128-bit service UUID, and manufacturer data.
- **Scan response:** the complete local name. The default is `Light-XXXX`, where `XXXX` is the last 2 bytes of the BLE MAC in hex; a name set with the `name` op replaces it.
- **Manufacturer data** (8 bytes):

| Byte | Value |
|---|---|
| 0–1 | Company ID `0xFFFF` (test/unassigned), little-endian |
| 2 | Protocol version (`4`) |
| 3 | Flags: bit 0 `on`; bit 1 the light asks for the time (2.2.2): it has no date (after a power cut) or no phone set it in the last 24 h. Older apps read the whole byte as `on`. |
| 4–6 | Color as shown: `r`, `g`, `b`, with switched-off channels as 0 |
| 7 | Brightness in force, % (wave included) |

The advertisement is refreshed after each state change, so a scan list can show each light's color without connecting.

## State

Read from `state`, and notified to **every** connected central after any change. Notifications are coalesced to at most one per 50 ms, so the last value always arrives.

```json
{"seq":42,"r":255,"g":150,"b":60,"br":80,"on":1,"ch":7,"wa":1,"wb":80,"wh":0,"wq":3,"ws":0,"id":0,"wc":"ff9a50",
 "p":[["ff963c",80],["ff0000",100],["0000ff",100],["6a00ff",100]]}
```

| Field | Type | Meaning |
|---|---|---|
| `seq` | int | Increments on every notify. It wraps at 65535. |
| `r`, `g`, `b` | 0–255 | Stored color. A switched-off channel keeps its value. |
| `br` | 0–100 | Brightness set by hand |
| `on` | 0/1 | Power |
| `ch` | 0–7 | Channel switches: bit 0 red, bit 1 green, bit 2 blue |
| `wa` | 0/1 | The light wave is changing the light now |
| `wb` | 0–100 | Brightness in force now, wave included |
| `wh` | 0/1 | Wave paused by hand until midnight |
| `wq` | int | Wave revision: it changes whenever a wave is saved or reset, or the location changes. A phone that sees a new value reads the wave characteristics again. Protocol 2. |
| `ws` | int | The wave slot in force today, or `-1` when no slot holds today. Protocol 3. |
| `wc` | `"rrggbb"` | Only while the wave sets the color: the color in force now (before channel switches). Protocol 2. |
| `id` | 0/1 | An identify blink is running |
| `fd` | seconds | Feeding light time left, 0 when not feeding. Notified each minute while feeding. Protocol 4. |
| `p` | array[4] | Presets: `[hex color as shown, brightness %]` |

**Error notify.** When a command is rejected, the device notifies `state` with an error object instead of a state:

```json
{"err":"bad op","op":"foo"}
```

The app tells the two apart by the `err` key.

`err` values: `bad json`, `bad op`, `bad value`, `too long`, `busy` (command queue full; send again), `no date` (`dim` with `pct` above 0 while the light has no date: send `time` with `utc` and `tz` first).

## Config

The settings of a light, without the live color or power state and without the waves. They are read from `config` and written with the `config` op. Together with the [waves](#wave) this is the unit of export, import and "copy to other lights".

```json
{"name":"Desk","sched":{"en":0,"ton":1080,"toff":1380},
 "presets":[[255,150,60,80,7,0,1140],[255,0,0,100,7,0,1200],[0,0,255,100,7,0,1260],[106,0,255,100,7,0,1320]],
 "loc":[52.52,13.405]}
```

Protocol 1 (firmware 2.0.0) also carried a `wave` object here with 24 hourly values (`ce`, `h`, `pe`, `ps`, `pt`, `pl`, `ph`, `pp`). The app still reads it from older lights and from old export files, and converts it the way the firmware does: 24 points on the hour, and one pulse.

| Field | Meaning |
|---|---|
| `name` | Device name, 1–20 bytes UTF-8 |
| `sched.en` | Daily on/off enabled, 0/1 |
| `sched.ton`, `sched.toff` | On and off times, minutes |
| `presets[i]` | `[r, g, b, br, ch, en, at]`: color 0–255, brightness %, channel bits, scheduled 0/1, time in minutes |
| `loc` | `[latitude, longitude]`, degrees, 4 decimals. Only when a location is set. Protocol 3. |
| `dim` | `[percent, until]`: algae control in force, `until` in UTC seconds. Only while it runs. Read only: not taken by the `config` op. Protocol 4. |

## Info

Read from `info`. Built on each read, so `uptime`, `heap` and the clock are current.

```json
{"proto":4,"fw":"2.2.1","build":"Dec  8 2026 15:09:16","uptime":812,"heap":187000,"maxBlock":110580,
 "reset":"Power On","clockSet":1,"clock":1215,"mac":"90:da:72:89:01:7e","conns":1,
 "date":"2026-12-08","wd":2,"tz":"<+01>-1<+02>,M3.5.0,M10.5.0/3","sun":[29280,57180],"loc":[52.52,13.405]}
```

| Field | Meaning |
|---|---|
| `proto`, `fw`, `build` | Protocol version, firmware version, build date |
| `uptime` | Seconds since start |
| `heap`, `maxBlock` | Free heap and largest free block, bytes |
| `reset` | Why the board last started |
| `clockSet`, `clock` | 1 once the clock is set; local time in minutes, `-1` before |
| `mac`, `conns` | BLE MAC; connected phones |
| `date`, `wd` | Local date and weekday (0 Sunday). Only when the light knows the date. Protocol 3. |
| `tz` | POSIX time zone rule in use (`UTC0` until a phone sends one). Protocol 3. |
| `sun` | Today's sunrise and sunset, local seconds after midnight. `[21600,64800]` (06:00, 18:00) without a location or date. Protocol 3. |
| `loc` | `[latitude, longitude]`, only when set. Protocol 3. |
| `moon` | % of the moon lit now (0 new, 100 full). Only when the date is known. Protocol 4. |

## Wave

A light holds up to **3 waves** ("slots"), each for a set of weekdays. On a given day it runs the first slot whose days include that day; the app keeps the days of the slots apart, so at most one slot holds each day. A day no slot holds has no wave. Without a known date (an older app set only the time of day) slot 0 runs every day, if it is in use.

Each slot is read and written as **binary** on its own characteristic: slot 0 on `wave`, slot 1 on `wave1`, slot 2 on `wave2` (slots 1 and 2 are protocol 3). A write replaces that slot, is saved to flash, bumps `wq`, ends a manual pause and is notified to every phone through `state`. An invalid write is answered with the error notify `{"err":"bad value","op":"wave"}` and changes nothing: the characteristic reads the slot as it was again.

A wave is a curve through up to **48 points**, plus up to **4 pulses**.

- **Points:** each point has a brightness, an optional color, and a time. The time is either a time of day to the second, or an offset of up to ±12 h from today's **sunrise** or **sunset** (protocol 3). Sun times come from the light's [location](#commands) and date, worked out on the light every day; without them the light uses 06:00 and 18:00.
- **Placing the points:** each day (and after a wave write, a `time` or a `loc`), the light places today's points: sun points at their time today, all sorted by time, equal times moved one second apart, and any pushed past midnight dropped. The app does the same to draw the wave.
- **Curve:** from each point to the next the curve follows the point's **style** (protocol 3): *smooth*, a monotone cubic (PCHIP) that never overshoots, so it stays between the two points' values; *straight*, a line; or *hold*, the point's value until the next point. The curve wraps around midnight. With one point the brightness is constant. Brightness follows the curve while the curve is on (`flags` bit 0).
- **Colors:** with colors on (`flags` bit 1), the color fades between the points' colors the same way: a smoothstep for smooth, a straight fade, or held. A point without a color uses the light's own color (`r`,`g`,`b`). Channel switches still apply.
- **Pulses:** the first enabled pulse whose window holds the current second wins. It scales the brightness in force between `low` and `high` %, one cycle per period, with a **shape** (protocol 3): *breathe* (squared raised cosine), *ramp* (straight up and down), *candle* (a new random level each cycle, eased; the same on every light), *blink* (high for the first half, low for the second), or *heartbeat* (two beats, then rest). Each window starts its first cycle at the start of the window. `start == end` means all day; a window may pass midnight.
- The wave only acts while the light is on, the clock is set and there is no manual pause.
- **Brightness to light:** from firmware 2.2 the LEDs follow the CIE 1976 lightness curve with 13-bit PWM, so equal brightness steps look equal and the lowest levels fade smoothly: 50 % is 18 % of full power, 1 % is 9 of 8191 steps. This applies to all brightness, not only the wave.

All numbers are little-endian. Size, format 2: `5 + 8 × points + 13 × pulses`, at most 441 bytes.

| Offset | Size | Field |
|---|---|---|
| 0 | 1 | Format version, `2` |
| 1 | 1 | Flags: bit 0 curve on, bit 1 colors on, bit 2 moon (protocol 4: levels up to 10 % follow the moon's phase, dark at new moon, blending back to the curve by 20 %). Firmware 2.2.0 refuses bit 2. |
| 2 | 1 | Days: bit 0 Sunday … bit 6 Saturday; `0` = slot not in use |
| 3 | 1 | Number of points, 0–48 |
| 4 | 1 | Number of pulses, 0–4 |
| 5 | 8 × n | Points |
| … | 13 × m | Pulses |

Point, 8 bytes:

| Offset | Size | Field |
|---|---|---|
| 0 | 3 | `t` (u24). Clock points: seconds 0–86399. Sun points: offset + 43200, so 0–86400 for −12 h to +12 h. |
| 3 | 1 | `br`, 0–100 |
| 4 | 1 | Flags: bit 0 has a color; bits 1–2 anchor (0 clock, 1 sunrise, 2 sunset); bits 3–4 style to the next point (0 smooth, 1 straight, 2 hold) |
| 5 | 3 | `r`, `g`, `b` (ignored without a color) |

Pulse, 13 bytes: `flags` (u8: bit 0 on, bits 1–3 shape: 0 breathe, 1 ramp, 2 candle, 3 blink, 4 heartbeat), `start` (u24, seconds), `end` (u24, seconds), `low` (u8, %), `high` (u8, %), `period` (u32, ms, 500 to 43 200 000 = 0.5 s to 12 h).

**Format 1** (protocol 2, firmware 2.1) has a 4-byte header without the days byte (`1`, flags, points, pulses), only bit 0 in the point and pulse flags, and clock times only. Firmware 2.2 still accepts it on `wave` only (the slot then runs every day); on `wave1` and `wave2` it is refused; the app writes format 1 to a protocol 2 light, with sun points placed for that day, smooth styles and breathing pulses.

The firmware rejects a write whose length does not match, or with any value out of range. Firmware 2.2 moves the wave saved by 2.1 (or the 24-hour wave of 2.0) to slot 0 on its first start; slots 1 and 2 start unused.

## Commands

Write a JSON object to `command`. The `op` field selects the operation. Unknown fields are ignored, and numbers outside their range are clamped. After a successful op the device notifies `state`. The `config` op also changes what `config` reads.

| op | Fields | Effect |
|---|---|---|
| `set` | `c` (`"rrggbb"`), or `r`,`g`,`b` (0–255) | Set the color. Light on, all channels on. |
| | `mx:1` + `rp`,`gp`,`bp` (0–100) + `ro`,`go`,`bo` (0/1) | Mixer. **With `mx`, a missing `ro`/`go`/`bo` means that channel is off.** Light on. |
| | `br` (0–100) | Brightness. A change pauses the wave until midnight. |
| | `on` (0/1) | Power. Applied last, so it wins over the "light on" of the other fields. |
| `preset` | `n` (1–4) | Use preset N. Light on. Pauses the wave if the wave is enabled. |
| | `n`, `save:1` | Store the current color, brightness and channels in preset N. The preset's schedule is kept. |
| `sched` | `en`, `ton`, `toff`, `pe` (array of 4 × 0/1), `pt` (array of 4 × minutes) | Save the whole schedule. A missing `en` means off. A missing `pe` means no preset is scheduled. |
| `time` | `s` (0–86399), and from protocol 3 `utc` (Unix seconds) + `tz` (POSIX TZ rule, under 64 bytes, only letters, digits and `<>+-,./:`) | Set the clock. With `utc` and `tz` the light keeps the date and turns UTC into local time with the rule, daylight saving changes included, by itself; the rule is saved, and the clock survives a restart (not a power cut). With `s` alone (older apps) it keeps the time of day only; a light that already knows the date then ignores `s`. The app sends all three on every connect and every 6 h. |
| `loc` | `lat` (−90–90), `lon` (−180–180), or `clear:1` | Where the light is, for sunrise and sunset points. Saved. Bumps `wq` (sun points move). Protocol 3. |
| `wave` | `resume:1` | End a manual pause. (The wave itself is written to the [`wave`](#wave) characteristic.) |
| `config` | `sched`, `presets`, optional `name`, optional `loc` | Apply a whole [Config](#config) in one write. A missing section is left unchanged. A `wave` section is ignored. Ends a manual pause. |
| `feed` | `min` (1–60, default 15), `br` (0–100, default 30); `min:0` ends it | Feeding light: this brightness in the color in force, also when the light is off, then the normal light again. Nothing is saved and the wave is not paused. A `set` or `preset` ends it. Protocol 4. |
| `dim` | `pct` (1–90), `days` (1–60, default 7); `pct:0` ends it | Algae control: all light, wave and manual, `pct` % lower until that many days from now, then normal by itself. Saved; survives a restart, and stays on while the light has no date. Needs the date (`no date` error otherwise). Protocol 4. |
| `preview` | `br` (0–100), optional `c` (`"rrggbb"`, default the stored color), `ms` (0–5000, default 1500) | Show this brightness and color for `ms`, then the normal light again. Nothing is saved and the wave is not paused. `ms:0` ends a preview. Used by the app's wave editor. Protocol 2. |
| `name` | `name` (1–20 bytes) | Rename. The advertising name changes at once. |
| `identify` | `ms` (500–10000, default 3000) | Blink white/off at 2 Hz, then return to the normal light |
| `pin` | `pin` (`"000000"`–`"999999"`) | Change the pairing passkey. Every bond except the caller's is deleted, so other phones must pair again with the new PIN. |
| `factory` | — | Reset settings to defaults: color, presets, schedule, waves (slot 0 daylight shape, every day; slots 1–2 unused), location and name. The time zone, passkey and bonds are kept. To clear those too, hold the BOOT button for 8 s while the light runs. |

Examples:

```json
{"op":"set","c":"ff6000","br":60}
{"op":"set","on":0}
{"op":"set","mx":1,"rp":100,"gp":40,"bp":0,"ro":1,"go":1}
{"op":"preset","n":2}
{"op":"sched","en":1,"ton":1080,"toff":1380,"pe":[1,0,0,0],"pt":[1140,1200,1260,1320]}
{"op":"time","s":75600,"utc":1796929200,"tz":"<+01>-1<+02>,M3.5.0,M10.5.0/3"}
{"op":"loc","lat":52.52,"lon":13.405}
{"op":"wave","resume":1}
{"op":"preview","br":60,"c":"ff8800","ms":2000}
{"op":"identify"}
```

## OTA

Firmware update over BLE. The image is the `.bin` file that `arduino-cli compile --output-dir` produces (`light_control.ino.bin`), **not** the merged image. The board must use a partition scheme with two OTA slots ("Minimal SPIFFS").

1. The app writes `ota_ctrl`:
   ```json
   {"op":"begin","size":1234567,"sha256":"<64 hex chars>","ver":"2.0.1"}
   ```
   The device checks that the size fits the OTA slot and starts the update. It notifies `{"ota":"ready","chunk":N}` on `ota_ctrl`, where `N` is the largest data size per write: MTU − 3 − 4, at most 508, so a packet fits the 512-byte attribute limit.
2. The app writes `ota_data` packets, without response. Each packet is:
   - 4 bytes: the offset of the data in the image, uint32 little-endian
   - the data, 1–`N` bytes

   Packets must arrive in order. After each 16384 bytes, and after the last byte, the device notifies `{"ota":"ack","off":X}`, where `X` is the number of bytes received. The app waits for an ack once 16384 or more bytes are unacknowledged, so at most 16384 bytes plus one packet are ever in flight. (A window smaller than the ack interval would stall: the ack that frees it never comes.)
3. After the final ack the app writes `{"op":"end"}`. The device compares the SHA-256 of the received bytes with the one from `begin`.
   - If they match, it finalizes the update, notifies `{"ota":"ok"}` and restarts after 500 ms.
4. To cancel, the app writes `{"op":"abort"}`.

On any error the device notifies `{"ota":"error","msg":"…"}` and drops the partial image. The running firmware is not changed. `msg` values: `busy`, `too big`, `begin failed`, `bad offset`, `write failed`, `sha mismatch`, `end failed`, `aborted`, `disconnected`, `timeout`. `busy` answers a `begin` while another update runs, and leaves that update running (since 2.2.0; before, it ended it). Since 2.2.4 `busy` also answers a `begin` while a finished update waits for its restart, and while a new image is not yet confirmed (its first 15 s after an update): a new update would overwrite the image the light goes back to. Try again after the restart and the 15 s. `timeout` (2.2.4): no data packet arrived for 30 s, so the device dropped the update; the phone that sent it is told if it is still connected. When an update ends with an error caused by another phone, the phone sending it is told too.

A new image starts "pending". The device confirms it once it has run for 15 s with BLE up. If it restarts before then (a crash, a boot loop, a power cut), the bootloader goes back to the previous firmware (since 2.2.0).

Only one OTA can run at a time. Normal commands keep working during an OTA.

## Version history

| Version | Firmware | Change |
|---|---|---|
| 1 | 2.0.0 | First BLE protocol |
| 2 | 2.1.0 | Free-point wave on its own `wave` characteristic (48 points to the second, colors, 4 pulses of 0.5 s to 12 h); `preview` op; `wq` and `wc` in `state`; `wave` left out of `config` |
| 4 | 2.2.4 | No format change. The pairing lockout works with any PIN; a connection not encrypted 60 s after connecting is dropped; OTA `begin` answers `busy` while a restart is pending or the new image is unconfirmed; OTA `timeout` error after 30 s without data; `dim` `days` clamped to 1–60 (0 switched it off); a BOOT factory reset also clears the clock |
| 4 | 2.2.3 | No protocol change: watchdog restarts the light if its main loop hangs |
| 4 | 2.2.2 | "Needs time" bit in the advertisement's byte 3 |
| 4 | 2.2.1 | `feed` op and `fd` in `state`; `dim` op and `dim` in `config`; moon flag in the wave header and `moon` in `info` |
| 3 | 2.2.0 | Weekday waves: 3 slots (`wave1`, `wave2`), wave format 2 with days, sunrise/sunset points, point styles and pulse shapes; date and time zone in `time`; `loc` op and `loc` in `config`; `ws` in `state`; `date`, `wd`, `tz`, `sun`, `loc` in `info`; CIE lightness and 13-bit PWM |
