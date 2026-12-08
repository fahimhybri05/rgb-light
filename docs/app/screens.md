# App screens

Files: `lib/features/`. Every screen gets the store and connection manager from `AppScope.of(context)` and rebuilds with `ListenableBuilder`.

## Onboarding (`features/onboarding/onboarding_screen.dart`)

Shown on first launch when no lights are stored and onboarding has not been dismissed:
1. **Welcome:** Luminous Orb intro.
2. **Permissions primer:** Explains Bluetooth access before triggering `UniversalBle.requestPermissions()`.
3. **Ready to pair:** Introduces the default PIN (`123456`) and launches **Add a light** (or can be skipped).

## Home (`features/home/`)

`HomeScreen` has a `FloatingNavPill` at the bottom with 4 tabs: **Home**, **Scenes**, **Routines**, and **Settings**, over a live `AmbientBleed` tinted by active lights. On start it requests Bluetooth permission and connects all known lights. Lights then connect on their own: while the app is open and a light is offline, the app watches for it, and connects it as soon as it is powered on or comes back in range. Turning Bluetooth back on reconnects every light. See [ble.md](ble.md#connection_managerdart--connectionmanager).

### Lights tab (`lights_tab.dart`)

- **Header:** Time-aware greeting ("Good morning/afternoon/evening"), count ("3 of 5 lights on"), a master **All on / All off** pill, and an **Add** (`+`) button.
- **Room/group chips:** "All lights", one chip per group (long-press to edit), and "New group".
- **Quick scenes strip:** Horizontal 1-tap pills for saved scenes when viewing all lights.
- **Group panel:** Slides in smoothly when a group is selected.
- **Bluetooth notice:** Shown if Bluetooth is off, unauthorized, or unsupported.
- **Grid of `LightTile`s:** Frosted glass cards with a `Hero` `LightOrb`, name, status ("62%", "62% · Wave", "Off", "Out of reach"), and inline power/retry button. Long-press opens quick actions (power, blink to identify, open controls).

## Add a light (`features/scan/scan_screen.dart`)

3-step guided wizard:
1. **Discover (Step 1 of 3):** Animated concentric radar rings (`_RadarPainter`) scanning for 20 s filtered by the service UUID. The app's background auto-connect scan pauses while this screen is open and resumes when it closes. Discovered lights show their advertised color `LightOrb`, name, and signal strength.
2. **Pair (Step 2 of 3):** Bottom sheet explaining the 6-digit PIN (`123456`), followed by connection and OS pairing.
3. **Name & place (Step 3 of 3):** Bottom sheet to name the light, optionally **Blink** (`identify`) to confirm which bulb it is, and optionally assign it to a room/group.

## Light (`features/light/`)

`LightScreen` has:
- **Ambient background:** Full-screen `AmbientBleed` tinted by the light's live color.
- **App bar:** Light name and a top-right **On/Off** pill.
- **Hero:** Interactive **Circular Hue Ring** around the `Hero` `LightOrb` (drag around the ring to shift hue live), animated `%` brightness counter, and status pill ("Following daylight wave", "Wave paused until midnight", "Blinking so you can find it", "Off").
- **Bottom control deck:** 5-segment frosted pill (`Color · Mix · Presets · Routines · Device`).
- **Offline / newer protocol / errors:** "Out of reach" state with **Connect**, "Update Light Control" if `proto` is newer, and toasts for rejected commands.

| Section | File | Contents |
|---|---|---|
| Color | `color_tab.dart` | Brightness, Hue, and Saturation sliders (live while dragging), plus 9 quick colors. |
| Mix | `mix_tab.dart` | Red, green, and blue channel sliders and switches. |
| Presets | `presets_tab.dart` | 2×2 frosted cards with `LightOrb` swatches; tap to use, long-press or tap **Save** to store. |
| Routines | `schedule_tab.dart`, `wave_tab.dart` | Sub-toggle between **Schedule** (daily on/off + 4 preset times) and **Daylight wave** (interactive `WaveChart`, per-hour fields, daylight reset, breathing pulse). |
| Device | `device_tab.dart` | Rename, find this light (blink), copy settings to other lights, change PIN, update firmware, device diagnostics (pull to refresh), factory reset, forget light. |

## Groups (`features/groups/`)

- **`group_editor.dart`:** Bottom sheet to create, edit, or delete a group.
- **`group_panel.dart`:** Shown on the Home tab when a group is chosen: **All on / All off**, brightness slider, 8 color swatches, presets 1–4, and a "Not reached" list for offline members.

## Scenes (`features/scenes/scenes_screen.dart`)

- **New scene:** Captures connected lights' power, color, channels, and brightness.
- **Scene cards:** Frosted cards with a gradient mesh from the scene's colors and a cluster of mini `LightOrb`s. Tap to apply (`Applying…` indicator + toast with any unreachable lights). Menu to update or delete.

## Routines (`features/routines/routines_screen.dart`)

Cross-light overview showing every known light's daily schedule and daylight wave status, with one-tap wave resume when paused and direct navigation into that light's Routines section.

## Settings (`features/settings/more_screen.dart`)

- **Appearance:** Theme selector (**Dark**, **Light**, **System**).
- **Back up and move:** Export settings, Import settings.
- **Home-screen widget:** Choose the light or group the widget controls.
- **Help:** Pairing PIN, forgotten PIN (8 s BOOT button reset), out-of-reach tips.
- **Open-source licenses.**

## Export and import (`features/transfer/transfer_screen.dart`)

- **`ExportScreen`:** Export everything or chosen lights to `light-control-export.json` via `share_plus`.
- **`ImportScreen`:** Preview file contents, merge or replace local data, and optionally send configs to connected lights.

## Firmware update (`features/ota/ota_screen.dart`)

- Shows installed and target versions (bundled `assets/firmware/` or picked `.bin`, verified for `0xE9` magic byte).
- Blocks updates below 30 % battery when not charging, keeps the screen awake, shows progress, and allows **Cancel update**.
