# App screens

Files: `lib/features/`. Every screen gets the store and connection manager from `AppScope.of(context)` and rebuilds with `ListenableBuilder`.

## Onboarding (`features/onboarding/onboarding_screen.dart`)

Shown on first launch when no lights are stored and onboarding has not been dismissed:
1. **Welcome:** Animated `LcLoader` brand mark intro.
2. **Permissions primer:** Explains Bluetooth access before triggering `UniversalBle.requestPermissions()`.
3. **Ready to pair:** Introduces the default PIN (`123456`) and launches **Add a light** (or can be skipped).

## Home (`features/home/`)

`HomeScreen` has a `FloatingNavPill` at the bottom with 4 tabs: **Home**, **Scenes**, **Routines**, and **Settings**, over a live `AmbientBleed` tinted by active lights. On start it requests Bluetooth permission and connects all known lights. Lights then connect on their own: while the app is open and a light is offline, the app watches for it, and connects it as soon as it is powered on or comes back in range. Turning Bluetooth back on reconnects every light. See [ble.md](ble.md#connection_managerdart--connectionmanager).

### Lights tab (`lights_tab.dart`)

- **Header:** `LcLogo` squircle badge (which animates into `LcLoader` while any light is connecting or pairing), time-aware greeting ("Good morning/afternoon/evening"), count ("3 of 5 lights on"), a master **All on / All off** pill, and an **Add** (`+`) button.
- **Room/group chips:** "All lights", one chip per group (long-press to edit), and "New group".
- **Quick scenes strip:** Horizontal 1-tap pills for saved scenes when viewing all lights.
- **Group panel:** Slides in smoothly when a group is selected.
- **Bluetooth notice:** Shown if Bluetooth is off, unauthorized, or unsupported.
- **Empty state:** Centered frosted stage showcasing the `LcLogo` badge and **Search for lights** action when no lights are stored yet.
- **Grid of `LightTile`s:** Frosted glass cards with a `Hero` `LightOrb` (showing `LcLoader` while connecting/pairing), name, status ("62%", "62% · Wave", "Off", "Out of reach"), inline power/connect button, and a thin live brightness bar along the bottom edge. Long-press opens quick actions with a live **Brightness slider**, power toggle, blink to identify, and open controls.

## Add a light (`features/scan/scan_screen.dart`)

3-step guided wizard:
1. **Discover (Step 1 of 3):** Animated concentric radar rings (`_RadarPainter`) with `LcLoader` pulsing at the center (`LcLogo` once finished), scanning for 20 s filtered by the service UUID. The app's background auto-connect scan pauses while this screen is open and resumes when it closes. Discovered lights show their advertised color `LightOrb`, name, signal strength, and `LcLoader` while pairing.
2. **Pair (Step 2 of 3):** Bottom sheet explaining the 6-digit PIN (`123456`), followed by connection and OS pairing.
3. **Name & place (Step 3 of 3):** Bottom sheet to name the light, optionally **Blink** (`identify`) to confirm which bulb it is, and optionally assign it to a room/group.

## Light (`features/light/`)

`LightScreen` has:
- **Ambient background:** Full-screen `AmbientBleed` tinted by the light's live color.
- **App bar:** Light name and a top-right **On/Off** pill.
- **Hero:** Interactive **Circular Hue Ring** (`9.5 px` glowing ring with `15°` haptic detents—drag the outer ring to shift hue live) around the `Hero` `LightOrb` (tap the center orb to toggle power), animated `%` brightness counter, and status pill ("Following daylight wave", "Wave paused until midnight", "Blinking so you can find it", "Off · tap orb to turn on"). Adapts into a side-by-side split layout in phone landscape.
- **Bottom control deck:** Blurred (`BackdropFilter`) 5-segment frosted pill (`Color · Mix · Presets · Routines · Device`) with smooth `180 ms` tab fades while preserving tab state.
- **Connecting / offline / newer protocol / errors:** Frosted `LcLoader` card while connecting or pairing, "Out of reach" state with **Connect**, "Update Light Control" if `proto` is newer, and toasts for rejected commands.

| Section | File | Contents |
|---|---|---|
| Color | `color_tab.dart` | Brightness, Hue, and Saturation sliders (live while dragging), plus 4 Kelvin **Whites** (*Candle 2000K*, *Warm 2700K*, *Soft 4000K*, *Daylight 5500K*) and 9 **Atmosphere** swatches (*Amber*, *Coral*, *Crimson*, *Emerald*, *Lagoon*, *Ocean*, *Iris*, *Magenta*, *UV*). |
| Mix | `mix_tab.dart` | Red, green, and blue channel sliders and switches. |
| Presets | `presets_tab.dart` | 2×2 frosted cards with `LightOrb` swatches, an active glow border when matching the light's current look, and a scheduled-time badge when scheduled; tap to use, long-press or tap **Save** (shows `LcLoader` while saving in Schedule/Wave). |
| Routines | `schedule_tab.dart`, `wave_tab.dart` | Sub-toggle between **Schedule** (daily on/off + 4 preset times) and **Light wave**: a summary (the day's curve with a "now" dot, what the wave does, the brightness now, Resume when paused) and **Open wave editor**. |
| Device | `device_tab.dart` | Rename, find this light (blink), copy settings to other lights, change PIN, update firmware, device diagnostics (pull to refresh), factory reset, forget light. |

## Wave editor (`features/wave/`)

Full screen, opened from the light's Light wave section. `wave_screen.dart` holds the screen; `wave_controls.dart` the time, point, color and pulse controls; `location_sheet.dart` the light's location.

- **Weekday waves** (protocol 3): a tab per wave, named by its days ("Every day", "Mon–Fri", "Sat, Sun"), with a calendar icon on the one the light runs today, and **+** to add a wave for other days (it starts as a copy). Under the tabs, a toggle per weekday, Monday first: turning a day on here takes it from the other wave that had it. A line names days no wave covers. **Remove this wave** (menu) gives its days to the first wave left. Up to 3 waves.

- **Chart** (`widgets/wave_chart.dart`, `WaveChart`): the curve exactly as the light runs it today, its fill in the curve's colors when colors are on, a color band under it, shaded pulse windows and a live "now" marker. Points that follow the sun wear a gold ring, and dashed gold lines mark today's sunrise and sunset.
  - Pinch to zoom down to a 2-minute window, drag the background to pan, **Zoom in/out** and **Whole day** buttons.
  - Tap a point to select it; drag it to move it in time and brightness. Dragged points snap to 5 min, 1 min, 15 s or 1 s depending on zoom.
  - Double-tap empty space to add a point there.
- **Ambient preview & header bar:** Full-screen `AmbientBleed` and a live simulated `LightOrb` next to the `HH:MM:SS · %` readout animate with the wave's interpolated color and brightness right now or during **Play** (an inline **Play / Stop** pill beside the **Brightness** and **Color** toggle chips).
- **Points** (up to 48): a list in time order, **Add point** (middle of the longest gap) and **Add at now**. The selected point's editor has:
  - what the time follows (protocol 3): **Clock**, **Sunrise** or **Sunset**. A sun point is edited at its time today and keeps its offset ("Sunrise + 30 min") on other days.
  - the time as vertical `Hour : Min : Sec` stepper pillars (`▲` above, tabular digits in the middle that open a wheel picker on tap, `▼` below, hold to repeat, plus a vertical `AM / PM` toggle on the 12-hour clock) sized for mobile thumb reach
  - brightness
  - color: the light's own color, atmosphere swatches, warm and cool white, or hue and saturation
  - how the curve goes on to the next point (protocol 3): **Smooth**, **Straight** or **Hold** (stay, then jump)
  - previous/next point and delete
- **Sunrise and sunset** card (protocol 3): today's sun times from the light, and **Set**/**Change** the light's location: **Use this phone's location** (rough location, asked for once) or latitude and longitude typed in, with today's sun times shown before saving. The location is saved on the light at once, separately from the wave.
- **Pulses** (up to 4): on/off, a shape (protocol 3: Breathe, Ramp, Candle, Blink, Heartbeat, each with a one-line description), all day or a window to the second (may pass midnight), lowest and highest %, and one cycle in a segmented `Sec · Min · Hour` pill (`0.5–59.5 s`, `1–59 min`, or `1–12 h`).
- **Templates**: Daylight, Sunrise to sunset, Sleep and wake, Focus hours, Candle evening, Slow breathing, Follow the sun, Wake with the sun, Three steps, Fireplace, Aurora, Ocean and Wind-down beat, plus the user's own (**Save as template** in the menu). Long-press a template to use, rename, copy or delete it; built-in ones can be used or copied. A template replaces the open wave's points and pulses and keeps its days.
- **Undo** and **Redo** (top bar): every change, up to 60 steps; a drag or slider move is one step.
- **Preview on the light** (menu, on by default): selecting, dragging or editing a point shows it on the light for a moment with the `preview` op. **Play** (chart header) runs the whole day on the chart, the simulated `LightOrb`/`AmbientBleed`, and the light in 12 seconds.
- **Save to light** writes each changed wave to its characteristic. Leaving with unsaved changes asks first. A light on firmware 2.0 shows an **Update** banner instead (the editor needs protocol 2). A light on firmware 2.1 (protocol 2) gets one wave, every day, without the weekday, sun, style and shape controls, and a banner suggests the update.

## Groups (`features/groups/`)

- **`group_editor.dart`:** Bottom sheet to create, edit, or delete a group.
- **`group_panel.dart`:** Shown on the Home tab when a group is chosen: **All on / All off**, brightness slider, 8 color swatches, presets 1–4, **Same wave on all** and **Resume**, and a "Not reached" list for offline members. **Same wave on all** copies one member's waves (and its location) or a template to every member in reach (`ConnectionManager.wavesTo()`); the lights then run in step, as each one's clock comes from the phone.

## Scenes (`features/scenes/scenes_screen.dart`)

- **New scene:** Keyboard-safe scrollable sheet capturing connected lights' power, color, channels, and brightness with mini `LightOrb` previews.
- **Scene cards:** Frosted cards with a gradient mesh from the scene's colors and a cluster of mini `LightOrb`s. Tap to apply (`LcLoader` + `Applying…` indicator and toast with any unreachable lights). Menu to update or delete.

## Routines (`features/routines/routines_screen.dart`)

Cross-light overview showing every known light's daily schedule and light wave status (points, colors, pulses), with one-tap wave resume when paused and direct navigation into that light's Routines section.

## Settings (`features/settings/more_screen.dart`)

- **Brand header:** `LcLogo` badge with `Light Control · Afterglow`.
- **Appearance:** Theme selector (**Dark**, **Light**, **System**) and **Time format** (**24-hour**, the default, or **12-hour (AM/PM)**). The time format applies to every time in the app at once: schedules, the wave chart and editor, time pickers (an AM/PM toggle and wheel appear on the 12-hour clock), the Device page clock, sunrise and sunset, routines and template descriptions. It is a display setting only; the lights keep 24-hour time.
- **Back up and move:** Export settings, Import settings.
- **Home-screen widget:** Choose the light or group the widget controls.
- **Help:** Pairing PIN, forgotten PIN (8 s BOOT button reset), out-of-reach tips.
- **Open-source licenses** (with `LcLogo` application icon).

## Export and import (`features/transfer/transfer_screen.dart`)

- **`ExportScreen`:** Export everything or chosen lights to `light-control-export.json` via `share_plus`.
- **`ImportScreen`:** Preview file contents, merge or replace local data, and optionally send configs to connected lights (`LcLoader` + `Importing…` while running).

## Firmware update (`features/ota/ota_screen.dart`)

- Shows installed and target versions (bundled `assets/firmware/` or picked `.bin`, verified for `0xE9` magic byte).
- Blocks updates below 30 % battery when not charging, keeps the screen awake, displays a determinate `LcLoader(progress:)` spectrum ring alongside `%` and progress bar, and allows **Cancel update**.
