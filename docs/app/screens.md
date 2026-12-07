# App screens

Files: `lib/features/`. Every screen gets the store and the connection manager from `AppScope.of(context)`, and rebuilds with `ListenableBuilder`.

## Home (`features/home/`)

`HomeScreen` has a bottom navigation bar with 3 tabs, reachable with a thumb: **Lights**, **Scenes** and **More**. On start it asks for Bluetooth permission and connects all known lights.

### Lights tab (`lights_tab.dart`)

The top of the tab has:
- the title, a count ("2 of 3 on")
- an **Add a light** button
- **group chips**: "All lights", one chip per group, and "New group". Long-press a group chip to edit the group.
- a **Bluetooth notice** when Bluetooth is off, not allowed or missing. It says how to fix it.
- with a group chosen, the **group panel** (below)

Below that is the **grid of `LightTile`s**: each light's arch window with its live color, its name, a status line ("62%", "62% wave", "Off", "Out of reach"), and a power button.
- Tap the window to open the light.
- The power button turns the light on or off. When the light is offline it becomes **retry**.

Empty states:
- No lights: an invitation to search, with the default PIN.
- An empty group: a pointer to the group editor.

## Add a light (`features/scan/scan_screen.dart`)

1. The screen scans for 20 s, filtered by the service UUID. "Search again" restarts the scan.
2. Each light is listed with:
   - a small window in its advertised color, read from the manufacturer data before connecting
   - its name
   - its signal strength
3. Lights already added show "Added". Lights with a newer protocol show "Needs a newer app" and can't be tapped.
4. Tap a light, then confirm in the pairing dialog, which explains the PIN. The light is added to the store and connected, and the OS asks for the PIN.
5. On success, name the light. The new name is sent with the `name` op. If an import already holds a config for this MAC, that config is sent too.
6. On failure, the light is removed again and the reason is shown.

## Light (`features/light/`)

`LightScreen` has:
- **On top:** the hero. A large arch window shows the light live, with the brightness in force as a big number, a status line, and a **Turn on/off** button. The status line reads "Following the light wave", "Wave paused until midnight", "Blinking so you can find it" or "Off".
- **At the bottom:** tabs for the sections, within thumb reach.
- **Offline:** an "Out of reach" state with **Connect**.
- **Light protocol newer than the app:** an "Update Light Control" message.
- **Rejected commands:** shown as toasts.

| Tab | File | Contents |
|---|---|---|
| Color | `color_tab.dart` | Hue and saturation sliders, then brightness. All three send live while dragging. 9 quick colors, the same as the web page. A note when moving brightness pauses the wave. |
| Mix | `mix_tab.dart` | Red, green and blue: a level slider and a switch each. A switched-off channel keeps its level. |
| Presets | `presets_tab.dart` | 4 arch tiles in the presets' colors. Tap to use; long-press or **Save here** to store the current look, after a confirmation. |
| Schedule | `schedule_tab.dart` | Daily on/off with time pickers, and the 4 preset times with switches. Edits stay local until **Save schedule**. |
| Wave | `wave_tab.dart` | A paused banner with **Resume**. Daylight curve: a switch, the drag-to-edit chart, exact per-hour fields and **Reset to daylight shape**. Breathing pulse: a switch, from/to times, lowest/highest and seconds per breath. Edits stay local until **Save wave**. |
| Device | `device_tab.dart` | Name, find this light, copy settings to other lights, change PIN, update firmware, and an about panel (firmware, uptime, last restart, clock, phones connected, address, free memory). Pull down to refresh. Restore factory settings; forget this light. |

The **accent** of the light's screens (tab indicator, switches, sliders, chart) comes from the light's own color. `Lc.accentFrom()` keeps it readable: very dark colors fall back to lamp white, and an off light uses grey.

## Groups (`features/groups/`)

- **`group_editor.dart`:** a bottom sheet to create or edit a group (name and a checklist of lights), or delete it.
- **`group_panel.dart`:** shown on the Lights tab when a group is chosen. It has:
  - **All on** / **All off**
  - brightness, sent when you let go
  - 8 colors
  - presets 1–4: each light uses its own preset N

  Commands go to every member in parallel. Members out of reach are listed under "Not reached".

## Scenes (`features/scenes/scenes_screen.dart`)

- **Save current look:** a sheet with the scene name and the connected lights to include (all checked). It stores each light's power, color, channels and brightness.
- **Scene cards:** each shows the name and small windows in the stored colors. Tap to apply: every light gets one `set` with `mx` + levels + switches + `br` + `on`. A toast says how many lights were out of reach.
- **Card menu:** update from the current look, or delete.

## More (`features/settings/more_screen.dart`)

- **Back up and move:** Export settings, Import settings.
- **Home-screen widget:** choose the light or group the widget controls.
- **Help:** the pairing PIN, a forgotten PIN (BOOT button reset), and a light that stays out of reach.
- **Open-source licenses.**

## Export and import (`features/transfer/transfer_screen.dart`)

- **`ExportScreen`:**
  - Choose **Everything** or **Chosen lights**.
  - Lights never connected are listed; they export without settings.
  - **Export and share** reads fresh configs from the lights in reach, writes `light-control-export.json`, and opens the share sheet.
- **`startImport()`:**
  - Pick a `.json` file. A bad file shows its reason and nothing changes.
  - **`ImportScreen`** shows what is in the file, then asks:
    - **Add to what is here** or **Replace what is here** (replace asks for confirmation)
    - **Send settings to the lights**, on by default
  - After the import, the app reconnects.

## Firmware update (`features/ota/ota_screen.dart`)

- **Shows:** the installed version, and the new one, either bundled (`assets/firmware/`) or chosen as a `.bin` file. A file must start with the ESP32 image magic byte `0xE9`, so the merged image is refused.
- **Blocks the update** when the phone is under 30 % battery and not charging.
- **During the update:**
  - the screen stays on
  - a progress bar shows how much was sent
  - **Cancel update** sends `abort`
  - the back button is disabled
- **Result:** "The light is restarting…", or a reason (the light always keeps its current firmware on failure).

## Widget (`features/widget/home_widget_bridge.dart`)

See [widget.md](widget.md).
