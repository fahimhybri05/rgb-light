# Light Control BLE protocol — version 1

This is the contract between the BLE firmware (`firmware/light_control/`) and the Light Control app (`app/light_control/`). Both sides are built against this file, so change it first and bump `PROTO_VERSION` when a change is not backward compatible.

The behavior mirrors the Wi-Fi HTTP API of `esp_32.ino` (see [firmware.md](firmware.md)). Field names are the same wherever possible. One deliberate difference: **all times are integers, minutes after midnight (0–1439)**, instead of `"HH:MM"` strings. That keeps payloads short and parsing trivial on both sides.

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

- All payloads except `ota_data` are UTF-8 JSON without whitespace.
- The app requests **MTU 517**. Every JSON payload is at most 512 bytes (the BLE attribute limit).
- **Security:** every characteristic needs an encrypted and authenticated (MITM) link. The first access triggers OS pairing with a 6-digit passkey. The default passkey is `123456`.
- The device allows up to **3 connections** at a time and keeps advertising while connected.

## Advertising

- **Advertising packet:** flags, the 128-bit service UUID, and manufacturer data.
- **Scan response:** the complete local name. The default is `Light-XXXX`, where `XXXX` is the last 2 bytes of the BLE MAC in hex; a name set with the `name` op replaces it.
- **Manufacturer data** (8 bytes):

| Byte | Value |
|---|---|
| 0–1 | Company ID `0xFFFF` (test/unassigned), little-endian |
| 2 | Protocol version (`1`) |
| 3 | `on` (0/1) |
| 4–6 | Color as shown: `r`, `g`, `b`, with switched-off channels as 0 |
| 7 | Brightness in force, % (wave included) |

The advertisement is refreshed after each state change, so a scan list can show each light's color without connecting.

## State

Read from `state`, and notified to **every** connected central after any change. Notifications are coalesced to at most one per 50 ms, so the last value always arrives.

```json
{"seq":42,"r":255,"g":150,"b":60,"br":80,"on":1,"ch":7,"wa":0,"wb":80,"wh":0,"id":0,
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
| `id` | 0/1 | An identify blink is running |
| `p` | array[4] | Presets: `[hex color as shown, brightness %]` |

**Error notify.** When a command is rejected, the device notifies `state` with an error object instead of a state:

```json
{"err":"bad op","op":"foo"}
```

The app tells the two apart by the `err` key.

`err` values: `bad json`, `bad op`, `bad value`, `too long`, `busy` (command queue full; send again).

## Config

The settings of a light, without the live color or power state. They are read from `config` and written with the `config` op. This is the unit of export, import and "copy to other lights".

```json
{"name":"Desk","sched":{"en":0,"ton":1080,"toff":1380},
 "presets":[[255,150,60,80,7,0,1140],[255,0,0,100,7,0,1200],[0,0,255,100,7,0,1260],[106,0,255,100,7,0,1320]],
 "wave":{"ce":0,"h":[5,5,5,5,5,5,15,35,60,85,100,100,100,100,100,100,90,75,60,45,30,20,10,5],
 "pe":0,"ps":1200,"pt":1380,"pl":20,"ph":100,"pp":4}}
```

| Field | Meaning |
|---|---|
| `name` | Device name, 1–20 bytes UTF-8 |
| `sched.en` | Daily on/off enabled, 0/1 |
| `sched.ton`, `sched.toff` | On and off times, minutes |
| `presets[i]` | `[r, g, b, br, ch, en, at]`: color 0–255, brightness %, channel bits, scheduled 0/1, time in minutes |
| `wave.ce` | Daylight curve on, 0/1 |
| `wave.h` | 24 brightness % values, one per hour |
| `wave.pe` | Breathing pulse on, 0/1 |
| `wave.ps`, `wave.pt` | Pulse window start and end, minutes. Equal values mean all day. |
| `wave.pl`, `wave.ph` | Pulse low and high, % |
| `wave.pp` | Seconds per breath, 0.5–60, in 0.5 steps (JSON number) |

## Info

Read-only diagnostics, read once on connect.

```json
{"proto":1,"fw":"2.0.0","build":"Dec  7 2026 21:40:00","uptime":1234,"heap":182000,
 "maxBlock":110000,"reset":"Power On","clockSet":1,"clock":1265,"mac":"a0:b1:c2:d3:e4:f5","conns":1}
```

| Field | Meaning |
|---|---|
| `proto` | Protocol version. The app refuses a value higher than it knows, and offers an update for a lower one. |
| `fw` | Firmware version |
| `build` | Compile date and time |
| `uptime` | Seconds since boot |
| `heap`, `maxBlock` | Free heap and largest free block, bytes |
| `reset` | Last reset reason. Same strings as `/info` in firmware.md. |
| `clockSet`, `clock` | Whether the clock is set, and the time in minutes after midnight (`-1` if not set) |
| `mac` | BLE MAC address. The app uses it as the light's stable ID in exports. |
| `conns` | Connected centrals |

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
| `time` | `s` (0–86399) | Set the clock, seconds after midnight. The app sends this on every connect and every 6 h. |
| `wave` | `ce`, `h` (24 values), `pe`, `ps`, `pt`, `pl`, `ph`, `pp` | Save the wave. A missing `ce` or `pe` means off; a missing `h`, `ps`, `pt`, `pl`, `ph` or `pp` keeps the old value. Ends a manual pause. |
| | `resume:1` | End a manual pause only |
| `config` | `sched`, `presets`, `wave`, optional `name` | Apply a whole [Config](#config) in one write. A missing section is left unchanged. Ends a manual pause. |
| `name` | `name` (1–20 bytes) | Rename. The advertising name changes at once. |
| `identify` | `ms` (500–10000, default 3000) | Blink white/off at 2 Hz, then return to the normal light |
| `pin` | `pin` (`"000000"`–`"999999"`) | Change the pairing passkey. Every bond except the caller's is deleted, so other phones must pair again with the new PIN. |
| `factory` | — | Reset settings to defaults: color, presets, schedule, wave and name. The passkey and bonds are kept. To clear those too, hold the BOOT button for 8 s while the light runs. |

Examples:

```json
{"op":"set","c":"ff6000","br":60}
{"op":"set","on":0}
{"op":"set","mx":1,"rp":100,"gp":40,"bp":0,"ro":1,"go":1}
{"op":"preset","n":2}
{"op":"sched","en":1,"ton":1080,"toff":1380,"pe":[1,0,0,0],"pt":[1140,1200,1260,1320]}
{"op":"time","s":75600}
{"op":"wave","ce":1,"h":[5,5,5,5,5,5,15,35,60,85,100,100,100,100,100,100,90,75,60,45,30,20,10,5],"pe":0}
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

   Packets must arrive in order. After each 16384 bytes, and after the last byte, the device notifies `{"ota":"ack","off":X}`, where `X` is the number of bytes received. The app must not send more than 16384 bytes past the last ack.
3. After the final ack the app writes `{"op":"end"}`. The device compares the SHA-256 of the received bytes with the one from `begin`.
   - If they match, it finalizes the update, notifies `{"ota":"ok"}` and restarts after 500 ms.
4. To cancel, the app writes `{"op":"abort"}`.

On any error the device notifies `{"ota":"error","msg":"…"}` and drops the partial image. The running firmware is not changed. `msg` values: `busy`, `too big`, `begin failed`, `bad offset`, `write failed`, `sha mismatch`, `end failed`, `aborted`, `disconnected`.

Only one OTA can run at a time. Normal commands keep working during an OTA.

## Version history

| Version | Firmware | Change |
|---|---|---|
| 1 | 2.0.0 | First BLE protocol |
