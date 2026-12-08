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
| Routines | `schedule_tab.dart`, `wave_tab.dart` | Sub-toggle between **Schedule** (daily on/off + 4 preset times) and **Light wave**: a summary (the day's curve with a "now" dot, what the wave does, hours of light a day, the brightness now, Resume when paused), **Open wave editor**, and (firmware 2.2.1) **Algae control**: all light 10–50 % lower for 3–21 days, then normal by itself, with the days left and **Stop**. |
| Device | `device_tab.dart` | Rename, find this light (blink), copy settings to other lights, change PIN, update firmware (hidden in this build, `kOtaEnabled = false`), device diagnostics (pull to refresh), factory reset, forget light. |

**Feeding light** (firmware 2.2.1): a **Feed** button under the light page's status pill opens a sheet (5–60 min, brightness; remembered) and starts it; while it runs the pill reads "Feeding light · N min left" and the button turns into **Stop feeding**. Groups have **Feed all**.

## Wave editor (`features/wave/`)

Full screen, opened from the light's Light wave section. `wave_screen.dart` holds the screen; `wave_controls.dart` the time, point, color and pulse controls; `location_sheet.dart` the light's location.

The page has three parts, top to bottom: a row of waves, the chart, and three tabs (**Points**, **Pulses**, **Templates**) of which one shows at a time. The Save bar appears only with unsaved changes.

- **Weekday waves** (protocol 3): a chip per wave, named by its days ("Every day", "Mon–Fri", "Sat, Sun"), with a calendar icon on the one the light runs today, and **+** to add a wave for other days (it starts as a copy). **Days** opens a sheet with a toggle per weekday, Monday first: turning a day on there takes it from the other wave that had it. The sheet names days no wave covers and has **Remove this wave**, which gives its days to the first wave left. Up to 3 waves.

- **Chart** (`widgets/wave_chart.dart`, `WaveChart`): the curve exactly as the light runs it today, its fill in the curve's colors when colors are on, a color band under it, shaded pulse windows and a live "now" marker. Points that follow the sun wear a gold ring, and dashed gold lines mark today's sunrise and sunset.
  - Pinch to zoom down to a 2-minute window, drag the background to pan, **Zoom in/out** and **Whole day** buttons.
  - Tap a point to select it; drag it to move it in time and brightness. Dragged points snap to 5 min, 1 min, 15 s or 1 s depending on zoom.
  - Double-tap empty space to add a point there.
- **Full-screen chart:** the button in the chart's corner turns the phone sideways and fills the screen with the chart, to shape the wave by hand. Drag points, double-tap to add, pinch to zoom. A bar under the chart edits the selected point: previous/next, time (−/+ 1 minute, or tap it for the wheel picker), brightness (−/+ 1 %), color (a sheet with the color choices) and delete. Undo, Redo, **Play day** and **Save** are in the top bar; Back or the close button returns to the page.
- **Photoperiod:** under the chart, the light a day above 5 % ("7 h 30 min of light"), shown in amber with a warning above 8 hours, the usual limit for planted tanks. The light page's wave summary shows it too.
- **Header:** a live simulated `LightOrb` and "Now HH:MM · %" (the moment shown during **Play day**), animating with the full-page `AmbientBleed`. Zoom out, zoom in and whole day sit under the chart.
- **How the wave works** (menu) explains the clock, the pause after a manual change, and days without a wave.
- **Points** tab (up to 48): **The wave sets: Brightness, Color, Moon** toggles (Moon, firmware 2.2.1: night levels up to 10 % follow the moon's phase; a line shows tonight's moon), **Add at now** and **Add point** (middle of the longest gap), and the points in time order. Tapping one replaces the list with its editor:
  - what the time follows (protocol 3): **Clock**, **Sunrise** or **Sunset**. A sun point is edited at its time today and keeps its offset ("Sunrise + 30 min") on other days.
  - the time as vertical `Hour : Min : Sec` stepper pillars (`▲` above, tabular digits in the middle that open a wheel picker on tap, `▼` below, hold to repeat, plus a vertical `AM / PM` toggle on the 12-hour clock) sized for mobile thumb reach
  - brightness
  - color: the light's own color, atmosphere swatches, warm and cool white, or hue and saturation
  - how the curve goes on to the next point (protocol 3): **Smooth**, **Straight** or **Hold** (stay, then jump)
  - previous/next point and delete
- **Sunrise and sunset** card (protocol 3): today's sun times from the light, and **Set**/**Change** the light's location: **Use this phone's location** (rough location, asked for once) or latitude and longitude typed in, with today's sun times shown before saving. The location is saved on the light at once, separately from the wave.
- **Pulses** tab (up to 4): on/off, a shape (protocol 3: Breathe, Ramp, Candle, Blink, Heartbeat, each with a one-line description), all day or a window to the second (may pass midnight), lowest and highest %, and one cycle in a segmented `Sec · Min · Hour` pill (`0.5–59.5 s`, `1–59 min`, or `1–12 h`).
- **Templates** tab, for aquariums, in a grid by group. Every one has a slow dawn and dusk, and the planted ones keep to 6–8 hours of light:
  - **Planted tanks:** Low-tech planted (no CO₂, 6 h at 60 %), High-tech CO₂ (8 h at 100 %), Siesta (two 4-hour periods with a 3-hour break), Red plants (pink-white), New tank (5 h at 50 % while cycling)
  - **Fish tanks:** Community tank (dawn, day, dusk, blue moonlight all night), Shrimp and nano (7 h at 45 %), Blackwater (amber at 45 %), African cichlids (bright cool white), Night viewing (blue evening for nocturnal fish)
  - **Reef and special:** Reef blue (blue mornings and evenings, white midday, moonlight), Follow the sun (sunrise and sunset points), Afternoon storm (a 45-minute storm with lightning flashes)
  - **Yours:** templates the user saved (**Save this wave as a template** at the end of the tab, or in the menu). Long-press a template to use, rename, copy or delete it; built-in ones can be used or copied. A template replaces the open wave's points and pulses, keeps its days, and opens the Points tab.
- **Undo** and **Redo** (top bar): every change, up to 60 steps; a drag or slider move is one step.
- **Preview on the light** (menu, on by default): selecting, dragging or editing a point shows it on the light for a moment with the `preview` op. **Play day** (chart header) runs the whole day on the chart, the simulated `LightOrb`/`AmbientBleed`, and the light in 12 seconds.
- **Save to light** writes each changed wave to its characteristic. Leaving with unsaved changes asks first. A light on firmware 2.0 shows a banner instead, saying its firmware is too old for the wave (the editor needs protocol 2). A light on firmware 2.1 (protocol 2) gets one wave, every day, without the weekday, sun, style and shape controls. With `kOtaEnabled = true` the first banner has an **Update** button and a second banner suggests the update on 2.1.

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
- **Aquarium:** an **Aquarium mode** switch, off by default and saved with the app's other settings, so it survives a restart. On, the app shows the aquarium tools: the **Feed** button on the light page and **Feed all** on a group, the **Algae control** card, the **Moon** toggle in the wave editor, the warning when a wave gives more than 8 hours of light, and the aquarium wave templates (planted tanks, fish tanks, reef and special). Off, it is a plain RGB light control: those are hidden and the editor offers the everyday templates (**Every day** and **Mood**). A feed or algae control that is already running still shows its Stop control, and the Moon toggle still shows for a wave that uses it, so each can be turned off. The lights themselves do not know the mode.
- **Back up and move:** Export settings, Import settings.
- **Home-screen widgets:** says how to add them; each widget picks its own light or group.
- **Help:** Pairing PIN, forgotten PIN (8 s BOOT button reset), out-of-reach tips.
- **Open-source licenses** (with `LcLogo` application icon).

## Export and import (`features/transfer/transfer_screen.dart`)

- **`ExportScreen`:** Export everything or chosen lights to `light-control-export.json` via `share_plus`.
- **`ImportScreen`:** Preview file contents, merge or replace local data, and optionally send configs to connected lights (`LcLoader` + `Importing…` while running).

## Firmware update (`features/ota/ota_screen.dart`)

**Hidden in this build (`kOtaEnabled = false` in `features/ota/ota_flag.dart`).** The screen and the bundled firmware stay in the app; set the flag to `true` to bring back the Device tab row and the wave editor's update banners and button.

- Shows installed and target versions (bundled `assets/firmware/` or picked `.bin`, verified for `0xE9` magic byte).
- Blocks updates below 30 % battery when not charging, keeps the screen awake, displays a determinate `LcLoader(progress:)` spectrum ring alongside `%` and progress bar, and allows **Cancel update**.

## Background clock sync (Android)

Lights running firmware 2.2.2 ask for the time in their advertisement when they have no date (after a power cut) or were not set for 24 h. The app registers a background Bluetooth scan for that flag (`lib/ble/background_clock.dart`, started by `ConnectionManager.connectAll()`). Android keeps it running with the app closed and wakes `TimeSyncReceiver` (`android/.../TimeSync.kt`) when a light asks. It connects only to bonded lights, writes the `time` op (time, date and the phone's POSIX time zone rule, a port of `core/time_zone.dart`) and disconnects. No Flutter engine starts. All the Bluetooth work runs on the main thread (the GATT callbacks are moved there), so it needs no locks. A connection that drops before the write is confirmed is made again, up to 3 times: right after a power cut the phone can still hold the old, dead link, and the first write is lost on it. Android can deliver a GATT callback twice when another client shares the link, so each step runs once per attempt. When the larger MTU cannot be asked for, or its answer does not come within 2 s, services are discovered anyway. A Bluetooth error such as a revoked permission or Bluetooth turned off fails the attempt instead of crashing the app. After a success the same light is synced at most once a minute. After a failure it is tried again after 20 s, then 1 min, then 5 min for each further failure in a row (the count is kept per light in the `lc_timesync` preferences and cleared by a success). The receiver stops after 45 s, as Android allows a background receiver about a minute: the light being set at that moment is disconnected and counted as failed, and the lights after it wait for the next wake-up. Tested with the app closed: the light got the time within 1 to 5 s of each restart.

The scan is cancelled when Bluetooth is turned off, and it does not survive a reboot or an app update. It is registered again:
- each time the app starts;
- after a reboot or an app update (`TimeSyncBootReceiver`). If Bluetooth is not on yet at boot, it tries again 2 minutes later;
- when Bluetooth is turned on while the app's process is still alive (a receiver registered at run time: Android 8 and newer do not deliver that broadcast to receivers declared in the manifest);
- every 3 hours by a periodic WorkManager job (`TimeSyncWorker`). This covers Bluetooth turned back on while the process was not running: background sync can then be off for up to about 3 hours, or until the app is opened.

On Android 10 and 11, Android gives scan results to an app in the background only when its location permission is set to **Allow all the time**. The app declares that permission (`ACCESS_BACKGROUND_LOCATION`, for those versions only) but does not ask for it: the user must set it in Android settings (App info, Permissions, Location). Without it, background sync stays off on those versions and the clock is set only when the app connects. Android 12 and newer use the Bluetooth permissions and need no location.

The default scan callback (every match) is kept: `CALLBACK_TYPE_FIRST_MATCH` would report a light only once while it keeps asking, so a light whose write failed would not be tried again, and a report delay would slow every sync. A light that asks wakes the receiver every few seconds; the wake-ups that come too soon return at once.

Limits: a force stop from Android settings removes the scan and the periodic job until the app is opened again; some phones' battery savers can delay it; iOS has no such scan, so there the clock is set when the app connects.

## Home-screen widgets (Android)

Two widgets, both added from the launcher's widget list. Adding one opens a picker (`WidgetConfigActivity`) for the light or group it controls; long-press a widget to pick again. Widgets placed before this asked use the old shared target.

- **Light Control (4×2):** the orb in the light's color, the name and a status line ("On · 60 %", "Off", "2 of 3 on", "Out of reach"); buttons **On**, **Off**, **−** and **+** (10 % steps from the brightness in force; this pauses the wave, as on the light page), **Wave** (resume), presets **1–4**, and **Feed** in aquarium mode (the feed length and brightness last picked in the app). Tapping the name opens the app.
- **Light Control power (1×1):** a round button in the light's color, dim when off, with the name under it. A tap turns the light on or off; a group turns all off when any is on, otherwise all on.

Android draws the widgets natively (`LightWidgetProvider.kt`) from values in home_widget's preferences: the list of lights and groups and the aquarium mode, written by the app while it runs (`WidgetBridge`), and each light's last known state (`lc_light_<mac>`). A button runs `widgetCallback()` in a background Dart isolate, also with the app closed: it connects to each light of the target, reads its state, writes one command, reads the state back and disconnects, then the widgets redraw. The background clock sync also refreshes a light's state when it connects.

