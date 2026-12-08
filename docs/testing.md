# Testing

## Automated

### App: `cd app/light_control && flutter test`

37 tests, no radio needed. BLE is replaced by `test/fake_link.dart`, and scanning by a `FakeScanner` in `test/connection_test.dart`.

| File | Covers |
|---|---|
| `test/protocol_test.dart` | Parsing `state` (fixture from protocol.md), error notifies, `config` round-trip byte for byte, `info`, every command builder, the 512-byte size limit for the largest `config`, percent rounding, advertising data, OTA packet layout, the wave curve against reference values from the firmware's formula |
| `test/connection_test.dart` | Connect flow (reads and clock set), pairing failure, slider coalescing (only first and last values are written), notifications update state, dropped link goes offline; manager: group fan-out reports unreachable lights, forgetting a light disposes its connection; auto-connect: scans while a light is offline and connects it when seen (device IDs matched without regard to case), a dropped light starts the scan again, unknown devices are ignored, the add-light screen's hold and the app's pause stop the scan, Bluetooth turning on retries every light |
| `test/transfer_test.dart` | Export, wipe and import gives identical data; unknown lights get the MAC as ID; merge keeps the local ID; partial export; rejecting other or newer files; store save and load |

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
4. **Groups:** create one with both lights and use all on/off, brightness, color and presets. Turn one light off at the mains: it is listed under "Not reached", and the other still reacts.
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
