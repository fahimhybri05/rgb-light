# App BLE layer

Files: `lib/ble/`. Everything that talks to a light goes through these classes. The JSON shapes themselves live only in `protocol.dart`.

## `protocol.dart`

- **`LcUuids`:** the service and characteristic UUIDs. They must match `firmware/light_control/config.h`.
- **`kProtoVersion`:** the highest protocol version this app understands, currently 3. `kWaveProto` (2) is the first with the `wave` characteristic; `kWeekProto` (3) the first with weekday waves (`LcUuids.waves`: `wave`, `wave1`, `wave2`), sun points, styles, shapes, the date and time zone, and `loc`.
- **`Protocol`** (static helpers):
  - **Parsers:**
    - `parseStateOrError()` returns a `LightState`, or a `DeviceError` for `{"err":…}` notifies.
    - `parseConfig()`, `parseInfo()`.
    - `parseAdvert()` reads the 6 bytes of manufacturer data after the company ID.
  - **Command builders**, one per op in [../protocol.md](../protocol.md):
    - `setColor`, `setPower`, `setBrightness`, `setMix`, `setLook` (scenes)
    - `usePreset`, `savePreset`, `schedule`, `time` (with `tz`, also `utc` and the rule), `location`, `clearLocation`, `waveResume`, `preview`
    - `config` (leaves out the name unless `withName: true`, and always leaves out the waves)
    - `name`, `identify`, `pin`, `factory`
  - **OTA:** `otaBegin`, `otaEnd`, `otaAbort`, `otaPacket` (a 4-byte LE offset plus the data), `parseOta`.
  - **Rounding:** `toPct` and `fromPct` round the same way as the firmware.
- **`DeviceError.message`:** turns a device error into a sentence for the user.

To add a command:
1. Add it to `docs/protocol.md`.
2. Add it to `commands.cpp` in the firmware.
3. Add a builder here.
4. Add a test in `test/protocol_test.dart`.

## `link.dart` — `LightLink`

An interface with the few BLE operations one light needs:
- `connect`, `disconnect`
- `requestMtu`, `pair`
- `read`, `write` (with or without response)
- `subscribe`, and the `connected` stream

`UniversalBleLink` implements it with `universal_ble`. The tests use `FakeLink` (`test/fake_link.dart`).

**Pairing.** `pair()` first checks `UniversalBle.isPaired`, then calls `UniversalBle.pair`:
- **Android** shows the system dialog where the user types the PIN.
- **iOS** has no pairing API. Reading the encrypted `info` characteristic triggers the system PIN dialog, so `info` is passed as the pairing command.

## `light_connection.dart` — `LightConnection`

One light. It is a `ChangeNotifier` with:

| Field | Meaning |
|---|---|
| `status` | `offline`, `connecting`, `pairing` or `online` |
| `state`, `config`, `info` | Latest values from the light |
| `problem` | Last failure, in user words |
| `errors` | Stream of rejected-command messages, shown as toasts by the light screen |
| `needsAppUpdate` | The light's protocol is newer than the app |
| `supportsWave` | The light speaks protocol 2 (firmware 2.1), so it has the `wave` characteristic |
| `supportsWeek` | The light speaks protocol 3 (firmware 2.2): 3 wave slots, sun points, styles, shapes, date and time zone |
| `sun` | Today's sunrise and sunset from `info` (06:00/18:00 when unknown) |

**`connect()`** runs these steps in order:
1. Connect.
2. Request MTU 517.
3. Pair.
4. Watch the connection.
5. Subscribe to `state`.
6. Read `info`, `state` and `config`, and with protocol 2 the `wave` (protocol 3: all 3 slots) into `config.waves`. If the wave can't be read (Android still has the service list of older firmware cached), `link.rediscover()` clears the cache and the read is tried once more; a light whose wave still can't be read stays connected.
7. Set the clock (`time` op): the time of day, and the UTC time with the phone's POSIX time zone rule (`core/time_zone.dart`). With protocol 3, read `info` again for today's sun times.
8. Start a 6-hour timer that sets the clock again.

On failure it tears everything down, sets `problem` and rethrows.

**`send(op, {key})`** keeps one write in flight per light. When `key` is given (slider streams: `color`, `bright`, `mix`), a waiting command with the same key is replaced. Dragging a slider therefore sends the first value at once, then always the latest value, and never piles up writes. This is the same scheme as the web page's `go()`/`run()` in `esp_32.ino`.

**Other methods:**
- `preview(state)` updates the local state at once while a slider moves. The device's notify then confirms it.
- `reloadConfig()` reads `config` again after a settings change, because `state` notifies don't carry the config.
- `refresh()` and `readInfo()` read `state`/`config`/`info` again.
- `readWave()`, `writeWave(wave, slot:)` and `writeWaves(week)`: the binary wave characteristics, format 2 for protocol 3 and format 1 (sun points placed for today, smooth, breathing) for protocol 2, which has slot 0 only. Writes go through the same queue as commands. When a `state` notify carries a `wq` different from the last read, the wave is read again, so a wave saved on another phone shows up.
- `setLocation(loc)`: the `loc` op (null clears it), then `config` and `info` again.
- `applyConfig(config, {withName})`: the `config` op (location included), then (protocol 2) the waves. Used by import, "copy settings" and adding a light that was imported before.

**Drops.** When the link drops (the `connected` stream goes false), the connection cancels its subscriptions and fails the waiting commands. It then sets `problem = 'Connection lost.'` and goes `offline`.

## `connection_manager.dart` — `ConnectionManager`

All lights. A `ChangeNotifier` that:
- **Creates connections:** `of(id)` makes a `LightConnection` for each light in the store, on first use. `byMac(mac)` finds one by MAC.
- **Connects:** `connectAll()` connects every known light in parallel, at most `maxLinks` = 6. Android handles about 7, and one is left free for adding a light.
- **Retries:** a light that drops or fails is retried after 2, 4, 8, 16, 32 and then 60 s. `retryNow(id)` retries at once, from a tile's button or a light's "Connect".
- **Auto-connects:** with a `scanner` (see `presence.dart`), the app scans while it is in front and any known light is offline. When a known light advertises (for example, it was just powered on or came back in range), it connects at once instead of waiting for its next retry. Each light is tried at most once per `seenRetryGap` (5 s), because a light advertises many times a second. The scan stops once every light is online, when `maxLinks` is reached, when the app goes to the background, and while the add-light screen holds it with `holdScan()`/`releaseScan()`.
- **Follows Bluetooth:** when Bluetooth is turned back on, every light is tried at once, with its backoff reset.
- **Follows the app lifecycle:** `pause()` stops retries and the scan when the app goes to the background, and `resume()` reconnects.
- **Updates the store:** when a light comes online, it records the light's name, MAC, config and color, used for offline tiles and for export.
- **Sends to groups:** `sendTo(macs, op)` sends one op to many lights in parallel. It returns the MACs it reached, and the group panel lists the rest as "Not reached".
- **Forgets:** when a light is removed from the store, its connection is disconnected and disposed. From then on, events from that connection are ignored.

## `presence.dart` — `LightScanner`

What the manager uses to find lights nearby. `seen` gives the device ID of each Light Control advertisement, filtered by the service UUID. `adapterOn` reports Bluetooth turning on and off, `isAdapterOn()` reads the current state, and `start()`/`stop()` run the scan. `UniversalBleScanner` is the real one. The tests use a fake scanner, and a manager without a scanner only reconnects on its backoff timer.

## `ota_service.dart` — `OtaService`

`run(image, version, progress)` follows the OTA steps in [../protocol.md](../protocol.md#ota):
1. Subscribe to `ota_ctrl`.
2. Send `begin` with the size and SHA-256, then wait for `ready` and its chunk size.
3. Stream `ota_data` packets, written without response. The app never runs more than 16 KB ahead of the last `ack`. Acks are counted as they arrive and polled, so an early ack is never missed.
4. Wait for the final ack, send `end`, and wait for `ok`.

`cancel()` sends `abort` at the next chunk. Errors from the device become `OtaException` with a message for the user, and so do timeouts (15 s per ack, 30 s for `ok`).
