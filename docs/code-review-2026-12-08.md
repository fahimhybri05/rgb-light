# Code review — 8 December 2026

Review of the firmware (2.2.3) and the Light Control app. It covers four areas: the firmware, the Android native code, the app's Bluetooth and data layer, and the app UI. The findings were fixed the same day; see the status section below.

Line numbers are those of 8 December 2026. Firmware paths are relative to `firmware/light_control/`. App paths are relative to `app/light_control/`. Android paths are relative to `app/light_control/android/app/src/main/`.

**Verified** means the claim was checked against the source (and the library source where relevant) after the review. The other findings come from careful reading by the reviewers but were not re-checked one by one. **Unsure** marks findings the reviewer could not confirm.

## Status after the fixes (8 December 2026)

All findings below were fixed the same day in firmware **2.2.4** and the app, except the four left open on purpose (end of this section). The app passes `flutter analyze` with no issues and 126 unit tests, up from 107; the new tests are in `test/review_fixes_2_test.dart`.

**OTA is hidden in the app for now:** `kOtaEnabled = false` in `lib/features/ota/ota_flag.dart`. The code and the bundled firmware stay, so setting it to `true` brings the feature back.

Tested on the hardware: an ESP32-C3 board on 2.2.4 and a Samsung S24 Ultra.

| Item | Result on the hardware |
|---|---|
| H1 PIN lockout | Wrong PINs from a PC: the 3rd failure printed "Pairing locked for 60 s", and the next attempts got a random passkey. The phone's bond was not affected. |
| H2 imported lights | Unit tests only (upper-case id on Android, MAC check, migration of stored ids). |
| H3 sync after Bluetooth toggle | Bluetooth off and on: "Bluetooth on: registering the background scan again". The periodic job `TimeSyncWorker` is registered with JobScheduler; its run after 3 h was not observed. |
| Background sync, app closed | After the app process was killed, the restarted light got the time 6 s after booting. |
| M4 idle connections | Not reproduced: the PC either pairs, or needs root for a raw connection. A failed "Just Works" pairing from the PC was dropped at once and did not count toward the lockout. |
| M6 exported receiver | The broadcast that switched the light before the fix no longer reaches the app. |
| M7 deleted widget target | The widget shows "Choose a light / Tap to set up", a button opens the picker, and the light does not change. Widget buttons still work with the receiver not exported. |
| M17 header count | Bluetooth off: "0 of 1 lights on", and the stale "All off" is gone. |
| M18 wave editor playback | Play, then "Remove all points": no error. Discard restores the wave. |
| M19 schedule draft | An unsaved "On at" change survives switching sub-tabs and a light restart. |
| L19 group chip | After deleting the selected group, "All lights" is highlighted. |
| L21, L22 export | Checkboxes are visible in the light theme. A double tap opens one share sheet, with a loader on the button. |
| Device tab | No "Update firmware" row; firmware shows 2.2.4. |

**Not tested on the hardware:**
- M1-M3 (OTA): OTA is hidden.
- L2 (factory reset clears the clock): needs the BOOT button.
- M11-M14, M16 (scene update with an offline light), L23-L26: covered by unit tests or by reading the code.

**Left open on purpose:**
- **M15** (app-side OTA errors): OTA is hidden.
- **L7** (scan wake-ups): kept every-match callbacks, because first-match would stop the retry after a failed sync. The reason is written in `TimeSync.start()`.
- **M5** (cut-off state on a small MTU): only documented, with the minimum MTU (202) in `protocol.md`.
- **M8** (Android 10-11): `ACCESS_BACKGROUND_LOCATION` is declared, but the app does not ask for it yet. The user must set location to "Allow all the time" in Android settings.

**Follow-up:** the guide screenshot `docs/guide/img/light-device.webp` still shows the hidden "Update firmware" row.

## Contents

- [Status after the fixes](#status-after-the-fixes-8-december-2026)
- [Summary](#summary)
- [High](#high)
- [Medium](#medium)
  - [Firmware](#firmware)
  - [Android native code](#android-native-code)
  - [App: Bluetooth and data](#app-bluetooth-and-data)
  - [App: UI](#app-ui)
- [Low](#low)
- [Checked and found fine](#checked-and-found-fine)
- [Suggested order of work](#suggested-order-of-work)

## Summary

| Severity | Firmware | Android | App data | App UI | Total |
|---|---|---|---|---|---|
| High | 1 | 1 | 1 | 0 | 3 |
| Medium | 5 | 5 | 5 | 4 | 19 |
| Low | 6 | 5 | 7 | 8 | 26 |

## High

### H1. A changed PIN loses the brute-force lockout — firmware, verified

- **Where:** `ble_service.cpp:98-105`, `:179`, `:220`. Library: `NimBLE-Arduino/src/NimBLEServer.cpp:672`.
- **What is wrong:** NimBLE calls `onPassKeyDisplay()` only while the static passkey is 123456. The firmware calls `setSecurityPasskey(passkey)` with the user's PIN, so after a `pin` op NimBLE uses that PIN directly and never calls the callback. The pairing lockout lives in that callback.
- **Failure:** the user sets PIN 482913. Someone in range can make repeated passkey-entry attempts with no lockout. The lockout only protects the default PIN 123456, which is public anyway.
- **Side effect:** after a PIN change, phones whose bonds were removed fail encryption on every auto-reconnect.
- **Fix:** keep the static passkey at 123456 so NimBLE always calls `onPassKeyDisplay()`, and return the real PIN (or a random one while locked) from the callback.

### H2. Imported lights never connect on Android — app, verified

- **Where:** `lib/data/transfer.dart:112` (MAC lowercased), `:136` (`KnownLight(id: e.mac, ...)`). Also `lib/ble/connection_manager.dart` and `lib/features/widget/home_widget_bridge.dart`.
- **What is wrong:** the import lowercases the MAC and uses it as the device id. universal_ble's Android `connect` calls `BluetoothAdapter.getRemoteDevice(id)`, which accepts only upper-case addresses and throws `IllegalArgumentException` otherwise.
- **Failure:** a user restores an export on a new Android phone. Every imported light retries forever with backoff and never connects.
- **Fix:** on Android, store the id as `mac.toUpperCase()`. Validate the MAC format in `decode`: today any string, such as `"foo"`, becomes a device id that is retried forever.

### H3. Background time sync stops after Bluetooth is toggled — Android

- **Where:** `AndroidManifest.xml:86-92`, `TimeSync.kt` (`TimeSyncBootReceiver`, and `start()` returning false when the adapter is off).
- **What is wrong:** since Android 8, `BluetoothAdapter.ACTION_STATE_CHANGED` is not delivered to receivers declared in the manifest; it is not on the exempt list. Turning Bluetooth off cancels the PendingIntent scan, and nothing registers it again. The same can happen at boot: `BOOT_COMPLETED` may arrive before Bluetooth is on, `start()` returns false, and the follow-up state change never arrives.
- **Failure:** after airplane mode, a Bluetooth toggle, or (possibly) a reboot, lights no longer get the time in the background until the app is opened. Nothing shows that sync has stopped.
- **Fix:** a periodic WorkManager job (every few hours) that calls `TimeSync.start`. It also covers the boot case. Optionally, a runtime-registered receiver while the app process is alive.
- **Status:** a test on the phone (Bluetooth off and on, then check the log) was started but not finished because the phone disconnected.

## Medium

### Firmware

#### M1. A `begin` right after a finished OTA can wipe the new image — verified

- **Where:** `ota.cpp:51-81`, `:101`.
- **What is wrong:** after `Update.end(true)`, `running` is false and the restart is 500 ms away. `esp_ota_get_next_update_partition(nullptr)` is relative to the running partition, so it returns the slot just set as boot. A new `begin` starts writing over it.
- **Failure:** the app retries, or a second phone sends `begin` in that window. The device restarts, the bootloader rejects the damaged slot and falls back to the old firmware, and the update is silently lost. A `begin` in the first 15 s after an update (image still pending verify) similarly overwrites the only rollback target.
- **Fix:** answer `busy` when `restartAt != 0`, or when the running image is `ESP_OTA_IMG_PENDING_VERIFY`.

#### M2. The OTA end step runs on the 4 KB Bluetooth host stack — unsure

- **Where:** `ota.cpp:83-101`.
- **What is wrong:** `JsonDocument`, `sha.toString()`, `Update.end(true)` (which runs `esp_ota_set_boot_partition` and image verification) and `Serial.printf` all run inside the write callback. The NimBLE host task has a 4096-byte stack.
- **Failure:** a stack overflow panics at the very end of an update.
- **Fix:** measure with `uxTaskGetStackHighWaterMark` during an OTA. If it is tight, raise `CONFIG_BT_NIMBLE_HOST_TASK_STACK_SIZE` to 6-8 KB, or move the end step to `loop()`.

#### M3. No OTA inactivity timeout

- **Where:** `ota.cpp:46-61`, `:131-137`.
- **Failure:** the app is killed mid-update while the OS keeps the link up. `running` stays true, and every other phone gets `busy` until that link drops.
- **Fix:** record when the last chunk arrived, and abort the update after about 30 s of silence.

#### M4. Unpaired devices can hold every connection slot

- **Where:** `ble_service.cpp:83-92`.
- **What is wrong:** connecting needs no pairing, and nothing drops links that never encrypt.
- **Failure:** three idle connections from any device fill the 3 slots, stop advertising and lock out the owner.
- **Fix:** from `loop()`, disconnect links that are not encrypted within about 30 s.

#### M5. The state notification can be cut off by a small MTU

- **Where:** `commands.cpp:328-346`, `ble_service.cpp:302-303`.
- **What is wrong:** the state JSON is about 165 bytes, up to about 199. `notify()` sends at most MTU − 3 bytes.
- **Failure:** a phone that ends up with a small MTU (for example 23, when the exchange fails; iOS values are unsure) receives cut-off JSON and fails to parse it.
- **Fix:** have the app read `state` again after a parse failure, or shorten the payload. Document the minimum MTU in `protocol.md`.

### Android native code

#### M6. The widget-button receiver is exported — verified

- **Where:** `AndroidManifest.xml:77-78`.
- **What is wrong:** `HomeWidgetBackgroundReceiver` has `android:exported="true"`.
- **Failure:** any installed app can send `es.antonborri.home_widget.action.BACKGROUND` with `lightcontrol://power?on=0&t=<mac>` (or `feed`), and the app runs it.
- **Fix:** `android:exported="false"`. The widget PendingIntents are explicit and sent with the app's identity, so the buttons keep working.

#### M7. A widget whose light or group was deleted controls the default light

- **Where:** `LightWidgetProvider.kt:57-61`, `:130`; against `lib/features/widget/home_widget_bridge.dart:103-108`.
- **What is wrong:** for a removed target, `targetFor` returns null, the widget shows "Choose a light", and its buttons send an empty `t=`. The Dart side treats an empty `t` as "use the default target".
- **Failure:** a widget that says "Choose a light" switches the default light.
- **Fix:** when there is no target, give the buttons a configure or open-app intent instead of an action. Kotlin and Dart must agree.

#### M8. Background sync does not work on Android 10 and 11

- **Where:** `TimeSync.kt:51-53`, `AndroidManifest.xml:9`.
- **What is wrong:** on Android 10-11 (API 29-30), scan results reach a backgrounded app only with `ACCESS_BACKGROUND_LOCATION`. It is not declared or requested. The scan registers successfully but never fires while the app is closed.
- **Fix:** declare `ACCESS_BACKGROUND_LOCATION` with `maxSdkVersion="30"` and request it on those versions. Or document that background sync needs Android 12 or newer.

#### M9. GATT callbacks race with the main thread

- **Where:** `TimeSync.kt` (`TimeWriter`: `gatt`, `ok`, `mtuDone`, `writeSent`).
- **What is wrong:** these fields are written on the main thread and read on Binder callback threads without synchronization. `gatt = device.connectGatt(...)` is assigned after the call returns. When the link is already up, `onConnectionStateChange(CONNECTED)` can arrive first. `g == gatt` is then false, `requestMtu` is skipped, and the attempt waits out its 12 s timeout.
- **Fix:** pass a main-looper `Handler` to `connectGatt` (API 26+), or hop every callback onto the main thread before touching state.

#### M10. The receiver's time limit leaves Bluetooth work running

- **Where:** `TimeSync.kt` (`GIVE_UP_MS`, `finish()`, `next()`).
- **What is wrong:** when the 45 s limit fires, `finish()` releases the broadcast, but the running `TimeWriter` is not cancelled. Its `done` callback later starts the next light with no broadcast keeping the process alive. One light can take 39 s, so two slow lights go over 45 s.
- **Failure:** Android freezes the cached process mid-connection, and the `BluetoothGatt` is never closed until the process thaws or dies.
- **Fix:** keep a reference to the current writer and end it from `finish()`, and have `next()` stop once finished.

### App: Bluetooth and data

#### M11. A drop during connect can leave a light "online" with no updates

- **Where:** `lib/ble/light_connection.dart:81-105`, `:341-346`.
- **What is wrong:** `_dropped` also runs while connecting or pairing. It cancels the connection and state subscriptions and sets the status to offline, but `_connect` does not re-check after its awaits and sets the status to online without either subscription.
- **Failure:** the light shows online, gets no state updates, and a later real drop is never seen, so it never reconnects.
- **Fix:** give each connect attempt a token, and abort the attempt after any await if the token changed or the status went offline.

#### M12. Two writes can be in flight after a fast reconnect

- **Where:** `lib/ble/light_connection.dart:312-324` (`_pump`), `:359` (`_teardown`).
- **What is wrong:** `_teardown` sets `_busy = false` while an old write is still pending (up to 10 s). After a fast reconnect a new pump starts. When the old write fails, the old pump also runs `_busy = false; _pump()`.
- **Failure:** the one-write-in-flight rule breaks, and old slider values pile up.
- **Fix:** add a queue epoch. A pump from an old epoch must not touch `_busy` or call `_pump()`.

#### M13. A wave that cannot be decoded is replaced by the default wave

- **Where:** `lib/ble/light_connection.dart:131`, `:157-171`.
- **What is wrong:** `readWave` returns null when decoding fails instead of throwing. On first connect the config then keeps the default daylight wave, which the manager stores and export includes.
- **Failure:** the wave editor shows a wave the light does not have. Saving from the editor overwrites the light's real wave.
- **Fix:** throw when decoding fails, and keep a "waves unknown" state instead of falling back to defaults.

#### M14. Sending a config with a bad name fails silently

- **Where:** `lib/ble/protocol.dart:220-224`; `lib/features/transfer/transfer_screen.dart:138`; firmware `commands.cpp:229-230`.
- **What is wrong:** `Protocol.config(withName: true)` sends the name without `fitName`. The firmware rejects the whole `config` op when the name is over 20 bytes or empty, but the write itself succeeds. The error only arrives later as a notification.
- **Failure:** an export file with a long or empty name: the schedule, presets and location are not applied, yet the app says "Settings sent".
- **Fix:** send `fitName(name)`, and leave the name out when it is empty.

#### M15. OTA errors escape as raw exceptions, and an ack without `off` stalls the update

- **Where:** `lib/ble/ota_service.dart:53-55`, `:85-111`.
- **What is wrong:** a disconnect mid-update throws `PlatformException`, which reaches the UI unwrapped. In the ack listener, `(m['off'] as num)` throws when `off` is missing, so the ack is lost and the update stalls for 15 s.
- **Fix:** wrap every other error in `OtaException`. Use `(m['off'] as num?)?.toInt() ?? acked`.

### App: UI

#### M16. "Update scene" drops the scene's offline lights

- **Where:** `lib/features/scenes/scenes_screen.dart:58-66`, `:124-133`.
- **What is wrong:** `_capture(update:)` builds the list only from connected lights, and saving overwrites the scene.
- **Failure:** a scene has lights A, B and C, and C is out of reach. "Update from current look" saves a scene with only A and B, with no warning.
- **Fix:** keep the existing entries of lights that are not online, or show them as kept but not re-captured.

#### M17. The home header counts offline lights as "on"

- **Where:** `lib/features/home/lights_tab.dart:58`, used at `:92-112`.
- **What is wrong:** `lit` checks only `state?.on == true`. A connection keeps its last state after the light disconnects.
- **Failure:** "2 of 3 lights on" when one of them is out of reach. If the online lights are off, the button reads "All off" and does nothing, and "All on" cannot be reached.
- **Fix:** also require `isOnline`, as `LightTile` does.

#### M18. Wave editor playback crashes when the wave has no points

- **Where:** `lib/features/wave/wave_screen.dart:262-264`; triggered at `:709-710` ("Remove all points"), deleting the last point, switching slot, undo and redo.
- **What is wrong:** the play timer uses `curve.colorAt(...)!` and `curve.at(...)!`, which return null with no points.
- **Failure:** with "Preview on the light" on, Play, then "Remove all points": a null-check error every 80 ms until playback ends.
- **Fix:** at the top of the tick, stop playback when there are no points.

#### M19. Unsaved schedule edits are lost when switching sub-tab

- **Where:** `lib/features/light/light_screen.dart:95`, `:334-336`; `lib/features/light/schedule_tab.dart:42`.
- **What is wrong:** switching to "Light wave" destroys `ScheduleTab` and its unsaved edits. A short connection drop does the same to the whole tab stack. `schedule_tab.dart:42` also calls `setState` after two awaits without checking `mounted`; a `catch` hides the error.
- **Fix:** keep both sub-tabs in an `IndexedStack` (or keep the draft in the parent), and add `if (!mounted) return;`.

## Low

### Firmware

| # | Where | Issue | Fix |
|---|---|---|---|
| L1 | `ble_service.cpp:99-104`, `:112` | `pairLocked` stays true until the next pairing attempt. After about 24.8 days with no attempt, the signed `millis()` comparison flips and a real pairing gets a random passkey. | Clear `pairLocked` when it expires, or compare elapsed time since locking. |
| L2 | `light_control.ino:50`, `clock_wave.cpp:41` | The BOOT factory reset clears `tz` but keeps the clock, so the light runs in UTC until a phone syncs. Then local time jumps, and up to 61 skipped minutes of events can run at once. | On factory reset, also set the system time to 0 so `dateKnown` starts false. |
| L3 | `clock_wave.cpp:749` | Without a date, a small backward time correction counts as a new day. That ends a manual wave pause, and an event can run twice. | Count a wrap only when `lastMin - now > 720`. |
| L4 | `commands.cpp:328-346`, `:384-396` | The JSON builders have no truncation guard. If an `snprintf` ever truncates, `size - n` underflows. Today the worst case (about 370 of 512 bytes) cannot trigger it. | Clamp `n` to `size - 1` after each `snprintf`, and check `n > 0` before `--n`. |
| L5 | `commands.cpp:189`, `protocol.md:79` | `dim` accepts 0 days, which switches it off; the spec says 1-60, clamped. The spec also doesn't list the `no date` error. | Change the lower bound to 1, and document `no date`. |
| L6 | `clock_wave.cpp:144-147` | The `info` read can see a half-copied `tzRule`. It stays valid JSON, so this is harmless. | Optional: copy it under `clockLock`. |

### Android native code

| # | Where | Issue | Fix |
|---|---|---|---|
| L7 | `TimeSync.kt:79` | The default `CALLBACK_TYPE_ALL_MATCHES` wakes the receiver on every batch while a light asks for the time. The retry limits only throttle connections, not wake-ups. | Use `CALLBACK_TYPE_FIRST_MATCH` where supported, or a report delay. |
| L8 | `TimeSync.kt` (`requestMtu`, `onMtuChanged`) | When `requestMtu` returns false, or the MTU callback never comes, the attempt waits out 12 s. | `if (!g.requestMtu(185)) g.discoverServices()`, plus a short MTU timer. |
| L9 | `TimeSync.kt` (`bondedDevices`, `connectGatt`, GATT calls) | A `SecurityException` (permission revoked) or `IllegalStateException` (Bluetooth turned off) on a Binder thread crashes the process. | Wrap the callback bodies and `connect()` in try/catch that retries or ends. |
| L10 | `TimeSync.kt:157-166`, `lib/core/time_zone.dart:67-77` | Zones with a "Saturday 24:00" rule (Chile) are written as Sunday 0:00, with a week number taken from this year only. The light is re-synced often, so the effect is small. | Optional: document the limitation. |
| L11 | `TimeSync.kt` (retry limit) | Retrying every 20 s after a failure is fine for a light that is out of reach. A light that is in reach but never accepts the write (not bonded on its side) is retried every 20 s indefinitely. | Back off after repeated failures (for example 20 s, 1 min, 5 min). |

### App: Bluetooth and data

| # | Where | Issue | Fix |
|---|---|---|---|
| L12 | `lib/ble/light_connection.dart:62`, `:278` | `_waveRev` is not reset on teardown, so a reconnect can trigger two full wave reads that race. | Set `_waveRev = -1` in `_teardown`. |
| L13 | `lib/ble/light_connection.dart:297-305` | A replaced slider value keeps its old queue position, so it can be sent after a preset tapped later. | On replacement, move the entry to the end and keep the old completer. |
| L14 | `lib/ble/protocol.dart:22`, `:26`; `lib/models/device_info.dart:59`, `:62` | Unchecked `as num` casts throw on unexpected types. This only matters if the firmware or protocol changes. | Use `is num` checks, as `Preset._i` does. |
| L15 | `lib/ble/connection_manager.dart:83-87`, `lib/data/store.dart:200-209` | `noteDevice` encodes two full configs on every notify. A colour drag fires store listeners (scan, widget bridge) up to 20 times a second. | Compare cheaply, and save `lastRgb` without notifying or with a longer debounce. |
| L16 | `lib/ble/connection_manager.dart:235-239` | `retryNow` ignores `maxLinks` and schedules no retry when it fails. | Route it through `_tryConnect`. |
| L17 | `lib/features/widget/home_widget_bridge.dart:72-81` | `_last` is set before the saves, so a failed widget push is never retried. | Set `_last` only after the saves succeed. |
| L18 | `lib/ble/connection_manager.dart:310-312`, `lib/ble/light_connection.dart:380-385` | Disposing the connection manager leaves the OS-level links up. | Call `link.disconnect()` in `LightConnection.dispose()`. |

### App: UI

| # | Where | Issue | Fix |
|---|---|---|---|
| L19 | `lib/features/home/lights_tab.dart:31`, `:56`, `:226`, `:228` | After deleting the selected group, no chip is highlighted: `_group` keeps the deleted id (seen on the phone). Import in Replace mode does the same. | Select chips from the resolved group (`group?.id`), or reset `_group` when the lookup fails. |
| L20 | `lib/features/home/lights_tab.dart:149`, `lib/features/groups/group_panel.dart:28-29` | Switching between groups reuses the panel state, so group B shows group A's "Not reached" list. | `GroupPanel(key: ValueKey(group.id), group: group)`. |
| L21 | `lib/features/transfer/transfer_screen.dart:72-73` | Export checkboxes use the dark-theme colours `Lc.moon` and `Lc.dusk`, so they are invisible in the light theme. | Use `Lc.of(context).brand` and `Colors.white`. |
| L22 | `lib/features/transfer/transfer_screen.dart:27-44`, `:84` | Export has no busy flag (a double tap opens two share sheets), and its errors are not caught. | Add a `_busy` guard and try/catch with a toast. |
| L23 | `lib/features/scan/scan_screen.dart:153-176` | Leaving "Add a light" during pairing skips the merge with an existing entry for the same light, leaving a duplicate. (Unsure.) | Block back during pairing, or run the merge regardless of `mounted`. |
| L24 | `lib/features/light/light_screen.dart:83` | "Forget this light" briefly shows a blank page with no back button during the closing animation. | Show an app bar and an empty state, or pop in a post-frame callback. |
| L25 | `lib/features/groups/group_panel.dart:197-198` | "Feed all" uses `context` after an await without a `mounted` check. | `if (v != null && mounted) _all(...)`. |
| L26 | `lib/widgets/common.dart:121`, `lib/features/scan/scan_screen.dart:222`, `lib/features/scenes/scenes_screen.dart:67`, `lib/features/groups/group_editor.dart:29`, `lib/features/wave/wave_controls.dart:233` | Text and scroll controllers are never disposed; `pickTime` creates new wheel controllers on every rebuild. | Dispose them, and create the wheel controllers once. |

## Checked and found fine

- **Firmware:**
  - Light state has a single writer: Bluetooth callbacks queue commands and `loop()` runs them.
  - Nothing in `loop()` can block for 5 s, so the watchdog fires only on a real hang.
  - `millis()` comparisons are wrap-safe, except L1.
  - Flash writes are throttled: state 1 s after the last change, `tz` and `loc` only when they change, waves only on save.
  - OTA sizes, offsets and the SHA-256 check (before `Update.end`) are correct, and a disconnect aborts the update.
  - Wave decoding bounds, the curve maths and the 31-byte advertisement are correct.
- **Android:**
  - The scan PendingIntent is mutable on Android 12+, as required, with a stable request code.
  - Widget PendingIntents do not collide.
  - Every `TimeWriter` path closes its `BluetoothGatt`, apart from M10.
  - Bad widget JSON falls back to "Choose a light" without crashing.
- **App:**
  - The UI isolate and the widget isolate cannot corrupt the store: only the UI isolate writes it, the writes are serialized, and the file is replaced atomically.
  - The wave maths match the firmware: tangents, styles, colours, all pulse shapes, the moon blend and the binary formats.
  - Time zone rules are correct for the southern hemisphere, half-hour offsets and 30-minute DST.
  - OTA flow control matches the firmware's ack rule.
  - Sliders are clamped, and the 12/24-hour setting reaches every time display.
  - Dialogs, sheets, snackbars, popup menus and the time picker all have solid backgrounds in the dark theme.

## Suggested order of work

1. **Security, small fixes:** M6 (exported receiver), H1 (PIN lockout), M4 (idle connections).
2. **Things users will hit:**
   - H2 (imported lights)
   - H3 and M8 (background sync)
   - M7 (deleted widget target)
   - M16 (scene update)
   - M17 (header count)
   - M19 (lost schedule edits)
3. **Firmware update path:** M1 (begin after OTA), M2 (stack), M3 (OTA timeout).
4. **Robustness:** M9-M15, M18, M5.
5. **Low items** as convenient. L19-L22 are quick.

The firmware fixes go into 2.2.4: flash it over USB, then bundle it with the app for OTA.
