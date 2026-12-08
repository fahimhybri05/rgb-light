# App data

Files: `lib/models/`, `lib/data/`.

## Models

| Class | File | Source |
|---|---|---|
| `LightState`, `PresetSwatch` | `models/light_state.dart` | The `state` characteristic |
| `LightConfig`, `Preset`, `Schedule` | `models/light_config.dart` | The `config` characteristic (location included), plus the waves |
| `WaveWeek`, `WaveProgram`, `WavePoint`, `WavePulse`, `SunTimes` | `models/wave_program.dart` | The wave characteristics (binary `encode()`/`decode()`, formats 1 and 2), today's placing of the points (`resolve()`), and JSON for app data, templates and export files |
| `DeviceInfo` | `models/device_info.dart` | The `info` characteristic |
| `KnownLight`, `LightGroup`, `SceneEntry`, `Scene` | `models/home_models.dart` | App-only data |

Every model is immutable, with `copyWith`, `toJson` and `fromJson`. `LightConfig.toJson()` gives the protocol's `config` object (with `loc` when set) plus a `waves` key: the 3 slots in the app's JSON form, each like this:

```json
{"ce":1,"cc":1,"d":62,"pts":[[19800,5],[25200,35,"ff8a3d"],[-1800,60,null,1,0]],
 "pul":[{"on":1,"sh":2,"s":72000,"e":82800,"lo":20,"hi":100,"ms":4000}]}
```

`d` is the weekday bits (bit 0 Sunday, `0` = unused). `pts` entries are `[seconds, brightness]`, then an optional `"rrggbb"` (or `null`), then anchor (0 clock, 1 sunrise, 2 sunset) and style (0 smooth, 1 straight, 2 hold) when either is not the default; a sun point's seconds are its offset. `sh` is the pulse shape (0 breathe, 1 ramp, 2 candle, 3 blink, 4 heartbeat), left out for breathe; periods are in ms. `LightConfig.fromJson()` also reads files from app 2.1 with one `wave` (it becomes slot 0, every day), and `WaveProgram.fromJson()` the 24-hour wave of protocol 1, converted the way the firmware does.

**Device-side vs app-side data:**
- **On the light:** color, brightness, power, channels, the 4 presets, the schedule, the light wave, the name and the PIN. The light is the source of truth for these. The app reads them on connect and after each change.
- **In the app:** which lights are known, groups, scenes and the widget target. A copy of each light's last `config` and color is also kept, so a light out of reach still shows on the home grid and can be exported.

## Light identity

- **`KnownLight.id`** is the platform BLE device ID used to connect. On Android it is the MAC (lower case); on iOS it is a UUID that iOS assigns per phone.
- **`KnownLight.mac`** comes from the light's `info.mac` and is the same on every phone. Groups, scenes and export files refer to lights by MAC, so they work on other phones.

When a light is added on iOS and a light with the same MAC was imported before, the imported entry is replaced by the new one. Its config is then sent to the light.

## `store.dart` — `AppStore`

A `ChangeNotifier` holding `lights`, `groups`, `scenes`, `widgetTarget` (a light MAC or a group ID), `themeMode` (`'dark'`, `'light'`, or `'system'`), `timeFormat` (`'24h'` or `'12h'`; saved only when not the default), `aquarium` (aquarium mode; `setAquarium()`, saved as `"aquarium":true` only when on), `onboardingDone`, and `waveTemplates` (wave shapes the user saved in the wave editor: `saveWaveTemplate()`, `renameWaveTemplate()`, `duplicateWaveTemplate()`, `removeWaveTemplate()`). The user's templates go into export files as `waveTemplates` and are merged by id on import.

- **Persistence:** `light_control.json` in the app documents folder (`FileBackend`), saved 400 ms after the last change. Writes are serialized and written to a temp file first and then renamed, so concurrent saves never collide and a crash never leaves half a file. It is also saved when the app goes to the background. A failed write does not stop the ones after it. Loading reads everything before using any of it; a record that can't be read is skipped, and a file that can't be read at all, or had skipped records, is first copied to `light_control.json.bak`, so the next save never destroys it. The tests use `MemoryBackend`.
- **Lights:**
  - `upsertLight()` matches by ID or MAC.
  - `noteDevice()` records what a connected light reported.
  - `removeLight()` also removes the light from groups and scenes.
- **Groups and scenes:** `saveGroup()`, `removeGroup()`, `saveScene()` and `removeScene()`.
- **Import:** `replaceAll()` replaces everything at once.

The file format is the same as the export, plus the device IDs and `widgetTarget`:

```json
{"version":1,
 "lights":[{"id":"a0:b1:c2:d3:e4:f5","mac":"a0:b1:c2:d3:e4:f5","name":"Desk","config":{…},"lastRgb":16750140,"addedAt":1765123456789}],
 "groups":[{"id":"lx3k2","name":"Bedroom","members":["a0:b1:c2:d3:e4:f5"]}],
 "scenes":[{"id":"lx3k9","name":"Evening","entries":[{"mac":"a0:b1:…","on":1,"r":255,"g":120,"b":0,"br":40,"ch":7}]}],
 "widgetTarget":"lx3k2",
 "themeMode":"dark",
 "timeFormat":"12h",
 "aquarium":true,
 "onboardingDone":true}
```

## `transfer.dart` — export and import

### Export file: `light-control-export.json`

```json
{
  "format": "light-control",
  "version": 1,
  "exported": "2026-12-07T21:00:00.000Z",
  "lights": [
    {"mac": "a0:b1:c2:d3:e4:f5", "name": "Desk", "config": { "…": "protocol config object" }}
  ],
  "groups": [{"id": "lx3k2", "name": "Bedroom", "members": ["a0:b1:c2:d3:e4:f5"]}],
  "scenes": [{"id": "lx3k9", "name": "Evening", "entries": [{"mac": "a0:b1:…", "on": 1, "r": 255, "g": 120, "b": 0, "br": 40, "ch": 7}]}]
}
```

- **`format` and `version`:** a file with another `format`, or a newer `version`, is rejected with a message. Nothing is changed.
- **`lights[].config`:** the protocol's `config` object. It is missing for a light that was never connected.
- **No device IDs:** the file is meant for other phones, where the IDs differ.

### `ExportFile`

- `ExportFile.fromStore(store, onlyMacs:)` exports everything, or only the chosen lights. The groups and scene entries that refer to those lights come with them.
- `encode()` writes pretty-printed JSON.
- `decode(text)` parses the file and validates it, or throws `FormatException` with a message for the user.

### `applyImport(store, file, mode)`

- **Merge:**
  - A known light (same MAC) gets the file's name and config, and keeps its local device ID.
  - An unknown light is added with its MAC as its device ID. That connects directly on Android; on iOS it connects once the light is added from a scan.
  - Groups and scenes are added, or replaced when the ID is the same.
- **Replace:** only the file's contents remain.

The import screen can then send each light's config to the lights in reach, using the `config` op with the name.

### Before an export

The export screen reads `config` again from every light in reach, so the file has their current settings.
