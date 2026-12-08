# App data

Files: `lib/models/`, `lib/data/`.

## Models

| Class | File | Source |
|---|---|---|
| `LightState`, `PresetSwatch` | `models/light_state.dart` | The `state` characteristic |
| `LightConfig`, `Preset`, `Schedule`, `WaveConfig` | `models/light_config.dart` | The `config` characteristic |
| `DeviceInfo` | `models/device_info.dart` | The `info` characteristic |
| `KnownLight`, `LightGroup`, `SceneEntry`, `Scene` | `models/home_models.dart` | App-only data |

Every model is immutable, with `copyWith`, `toJson` and `fromJson`. `LightConfig.toJson()` gives exactly the protocol's `config` object. The test `config round-trips through JSON unchanged` checks this byte for byte.

**Device-side vs app-side data:**
- **On the light:** color, brightness, power, channels, the 4 presets, the schedule, the light wave, the name and the PIN. The light is the source of truth for these. The app reads them on connect and after each change.
- **In the app:** which lights are known, groups, scenes and the widget target. A copy of each light's last `config` and color is also kept, so a light out of reach still shows on the home grid and can be exported.

## Light identity

- **`KnownLight.id`** is the platform BLE device ID used to connect. On Android it is the MAC (lower case); on iOS it is a UUID that iOS assigns per phone.
- **`KnownLight.mac`** comes from the light's `info.mac` and is the same on every phone. Groups, scenes and export files refer to lights by MAC, so they work on other phones.

When a light is added on iOS and a light with the same MAC was imported before, the imported entry is replaced by the new one. Its config is then sent to the light.

## `store.dart` — `AppStore`

A `ChangeNotifier` holding `lights`, `groups`, `scenes`, `widgetTarget` (a light MAC or a group ID), `themeMode` (`'dark'`, `'light'`, or `'system'`), and `onboardingDone`.

- **Persistence:** `light_control.json` in the app documents folder (`FileBackend`), saved 400 ms after the last change. Writes are serialized and written to a temp file first and then renamed, so concurrent saves never collide and a crash never leaves half a file. It is also saved when the app goes to the background. The tests use `MemoryBackend`.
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
