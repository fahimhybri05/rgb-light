# Testing

## Automated

### App: `cd app/light_control && flutter test`

103 tests, no radio needed. BLE is replaced by `test/fake_link.dart`, and scanning by a `FakeScanner` in `test/connection_test.dart`.

| File | Covers |
|---|---|
| `test/protocol_test.dart` | Parsing `state` (fixture from protocol.md, `wq`/`wc`), error notifies, reading a protocol 1 `config` and converting its 24-hour wave, `info`, every command builder, the 512-byte size limit (`config` with a location) and the 441-byte wave (440 in format 1), percent rounding, advertising data, OTA packet layout; wave: binary layout byte for byte, round-trips, rejecting bad bytes, sorting points; the curve and colors against values from the firmware's own `clock_wave.cpp` compiled on a PC, no overshoot, pulse timing, time and period text |
| `test/connection_test.dart` | Connect flow; wave (protocol 2): read on connect, a stale service cache cleared and read again, save writes the binary wave, a new `wq` re-reads it, `applyConfig` sends config then wave, firmware 2.0 never gets the new wave; (reads and clock set), pairing failure, slider coalescing (only first and last values are written), notifications update state, dropped link goes offline; manager: group fan-out reports unreachable lights, forgetting a light disposes its connection; auto-connect: scans while a light is offline and connects it when seen (device IDs matched without regard to case), a dropped light starts the scan again, unknown devices are ignored, the add-light screen's hold and the app's pause stop the scan, Bluetooth turning on retries every light |
| `test/wave3_test.dart` | Protocol 3: wave format 2 decoded from the firmware's own bytes and round-tripped with days, sun anchors, styles and shapes; format 1 for protocol 2 lights; rejecting unknown anchors and shapes; placing points like `waveResolve()`; straight, hold and smooth stretches, all 5 pulse shapes (the candle's random flicker included) and a curve between sun points against values from the firmware compiled on a PC; CIE light output; sun times for Berlin, Dhaka and Tromsø within a minute of the firmware; POSIX time zone rules for Central Europe, US Eastern, Sydney and fixed offsets; the `time` op with date and rule; reading 3 slots, sun times and date on connect, the clock with the rule, saving to a slot, a protocol 2 light keeping one slot, setting and clearing the location; weekday lookup and free days; config JSON with waves and location, and older files with one wave; all built-in templates valid |
| `test/review_fixes_test.dart` | Fixes from the December 2026 review: a failed save does not stop later saves; a bad record is skipped and the file kept as `.bak`; replacing an imported twin keeps its groups; a second `connect()` waits for the first; saving several wave slots never reads between the writes; names cut to 20 bytes; imported pulse values clamped; polar day near the equinox decided by the sun |
| `test/aquarium_test.dart` | Protocol 4: `feed` and `dim` ops, `fd` in state, the moon flag in format 2 (never format 1, refused unknown bits), moon phase against the firmware for the new and full moon of December 2026, moonlight scaling night levels only, a protocol 3 light written without the moon flag, `dim` read from config and not exported, photoperiod hours |
| `test/time_format_test.dart` | 24-hour and 12-hour (AM/PM) text for every form `hhmm()`/`hhmmss()` give, template descriptions in the chosen format, and the setting saved with the app data |
| `test/transfer_test.dart` | Export, wipe and import gives identical data (wave templates, weekday waves and sun points included); unknown lights get the MAC as ID; merge keeps the local ID; partial export; rejecting other or newer files; store save and load |

`flutter analyze` reports no issues.

`test/widget_test.dart` is not part of the suite. It is the counter-app sample that `flutter create` writes, and it refers to a `MyApp` class this app does not have, so it breaks both commands. Delete it if it reappears, for example after running `flutter create` again in the project.

### Firmware: compile

```bash
~/development/arduino/arduino-cli compile --warnings all \
  --fqbn esp32:esp32:esp32c3:PartitionScheme=min_spiffs,CDCOnBoot=cdc firmware/light_control
```

It compiles without warnings in the sketch's own files (core 4.0.0, NimBLE-Arduino 2.6.0, ArduinoJson 7.4.3).

## On hardware (not done yet)

These steps need a board and a phone. None of them has been run yet, because the code was written without hardware.

### Firmware with nRF Connect

1. Flash over USB and check the serial log: version, `BLE "Light-XXXX" advertising`, passkey.
2. **Scan:** the light shows the service UUID, the name in the scan response, and 8 bytes of manufacturer data under company `0xFFFF`.
3. **Pair:** reading `info` triggers pairing; enter `123456`. A wrong PIN must fail and disconnect.
4. **Read** `state`, `config` and `info`. Each must be valid JSON matching protocol.md.
5. **Enable notifications** on `state`, then write each example from protocol.md to `command`. After each write:
   - the LED matches the command
   - a notify arrives
   - `config` changes when it should
6. **Errors:** write `{"op":"nope"}` and get `{"err":"bad op",…}`. Write invalid JSON and get `bad json`.
7. **Two phones:** connect two phones at once. Both must get the notifies. A third phone can still connect, and a fourth cannot.
8. **Persistence:** power-cycle the board. The color, presets, schedule, wave and name must survive. Then reconnect: the clock is set again by `time`.
9. **Wave:**
   - set the clock and enable the curve; the brightness follows the curve
   - move the brightness: the wave pauses (`wh`:1); `resume` restarts it
   - set the clock to 23:59:50: the pause ends at midnight
10. **Schedule:** set the on time to the next minute and watch it switch. With an off time and a preset time on the same minute, the light ends up off.
11. **PIN:** change it with the `pin` op. The other phone's bond must be gone, and pairing must need the new PIN.
12. **Factory:** hold BOOT for 8 s. The onboard LED blinks, the board restarts, and the PIN is `123456` again.
13. **Upgrade from Wi-Fi:** a board with the Wi-Fi firmware and saved settings, flashed with this firmware over USB, keeps its color, presets, schedule and wave.

### App on a phone

1. `flutter run` on an Android phone with USB debugging.
2. Add two lights: pair, name them, and check their tiles show the live color.
3. Go through each tab of the light screen. Each control must change the LED. Then check:
   - Save schedule and Save wave persist after the screen is reopened.
   - Rename, find, change PIN, copy settings, factory reset and forget all work.
   - **Wave (firmware 2.2):**
     - After connecting, the Device page shows today's date and the phone's time zone; the serial log shows `Clock set to <date> <time> (<rule>)`.
     - Set the location: the editor's sun card shows today's sunrise and sunset, matching a weather app within a few minutes.
     - Add a sunrise point; it sits on the dashed sunrise line. Change the location: it moves with it.
     - Make a Mon–Fri and a Sat, Sun wave: the calendar icon is on today's, and the light follows it.
     - Try each pulse shape with a short period and watch the LED; candle flickers alike on two lights.
     - Fade from 10 % to 0 % over a minute: no visible steps at the low end.
     - Undo and redo across a few edits; leaving with unsaved changes asks first.
     - Power-cycle the light, connect, and check the waves, location and time zone are kept.
4. **Groups:** create one with both lights and use all on/off, brightness, color and presets. Use **Same wave on all** from a light and from a template; both lights then follow it in step. Turn one light off at the mains: it is listed under "Not reached", and the other still reacts.
5. **Scenes:** save, change the lights, apply. Both lights must return to the saved look.
6. **Export and import:**
   - export everything
   - clear the app data, or use a second phone
   - import with "Send settings to the lights"
   - the lights, groups, scenes and the lights' settings must match
7. **Firmware update:**
   - bump `FW_VERSION` to 2.0.1 and rebuild
   - copy the `.bin` into `assets/firmware/`, update `version.json` and rebuild the app
   - install the update; the light restarts and the Device page shows 2.0.1
   - cancel halfway once: the light keeps 2.0.0
   - choose a wrong file: it is refused
8. **Widget:**
   - add the widget and choose a group in More
   - close the app; On, Off and Preset 2 must work
   - the status line updates after each tap
9. **Lifecycle:** with the app in the background for a minute, the connections recover when it returns. Out-of-range lights reconnect on their own when they come back.
