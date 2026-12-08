/*
  Light Control - ESP32-C3 RGB light, BLE version
  -----------------------------------------------
  BLE port of esp_32.ino (Wi-Fi). Same light features: color, brightness, power,
  per-channel mix, 4 presets, daily schedule, clock, light wave (daylight curve
  and breathing pulse). Control is over Bluetooth Low Energy from the Light
  Control app; Wi-Fi and the web page are gone.

  - Protocol (GATT layout, JSON payloads, OTA): docs/protocol.md
  - Firmware guide (build, flash, wiring, behavior): docs/firmware.md
  - Pairing passkey: 123456 until changed from the app (printed on serial at boot)
  - Factory reset: hold the BOOT button (GPIO9) for 8 s while the light is running.
    The onboard LED (GPIO8) blinks while held. Clears settings, name, passkey and
    all bonds. (Holding BOOT at power-up instead starts the ROM download mode:
    GPIO9 is a strapping pin.)

  Board: "ESP32C3 Dev Module" (also for the ESP32-C3 SuperMini), core esp32 3.x/4.x
  Tools > Partition Scheme: "Minimal SPIFFS (1.9MB APP with OTA/128KB SPIFFS)"
  Tools > USB CDC On Boot: Enabled, to see the serial log over the USB port.
  Libraries: NimBLE-Arduino 2.x, ArduinoJson 7.x

  Wiring: the ESP32-C3 pins are NOT 5 V tolerant. With a common-anode LED, feed
  the common + from 3.3 V, not 5 V. GPIO2 is a strapping pin: it must not be
  pulled LOW at power-up. A common-anode LED to 3.3 V keeps it HIGH, so it is
  fine. Avoid GPIO8 and GPIO9 (boot mode) and GPIO18/19 (USB). On the SuperMini
  GPIO8 is the onboard LED and GPIO9 the BOOT button.
*/

#include "config.h"
#include "light.h"
#include "clock_wave.h"
#include "ble_service.h"
#include "ota.h"
#include <sys/time.h>

// Hold BOOT for FACTORY_HOLD_MS: wipe settings, passkey and bonds, then restart
void factoryButtonTick() {
  static uint32_t pressedAt = 0;
  bool down = digitalRead(PIN_BOOT_BTN) == LOW;
  if (!down) {
    if (pressedAt) digitalWrite(PIN_BOARD_LED, HIGH);   // released early: LED off
    pressedAt = 0;
    return;
  }
  uint32_t m = millis();
  if (!pressedAt) pressedAt = m ? m : 1;
  uint32_t held = m - pressedAt;
  if (held > 1000) digitalWrite(PIN_BOARD_LED, (held / 150) % 2 ? HIGH : LOW);
  if (held >= FACTORY_HOLD_MS) {
    Serial.println("Factory reset: clearing settings, passkey and bonds");
    prefs.clear();
    bleDeleteAllBonds();
    // The system clock survives the restart. Without the time zone it would
    // run as UTC until a phone syncs; set it to 0 so the light starts without
    // a date, as after a power cut.
    struct timeval tv = {0, 0};
    settimeofday(&tv, nullptr);
    digitalWrite(PIN_BOARD_LED, LOW);
    delay(500);
    ESP.restart();
  }
}

void setup() {
  Serial.begin(115200);
  Serial.println();
  Serial.printf("Light Control %s, ESP32-C3, build %s %s, reset: %s\n",
                FW_VERSION, __DATE__, __TIME__, resetReason());

  pinMode(PIN_BOOT_BTN, INPUT_PULLUP);
  pinMode(PIN_BOARD_LED, OUTPUT);
  digitalWrite(PIN_BOARD_LED, HIGH);   // onboard LED off

  setupLeds();              // LEDs off while BLE starts
  loadState();
  clockBegin();             // time zone and location, before the wave picks today's slot
  loadWave();
  bleBegin();
  applyLeds();              // restore saved color
  // Watchdog on loop(): if it stops running for 5 s (a hang), the chip restarts.
  // A restart keeps the clock (only a power cut loses it), so the wave and
  // schedule carry on; "info" then reports the reset as "Task Watchdog".
  // Nothing in loop() blocks that long: OTA flash work runs in the BLE task.
  // (Only the OTA end step runs in loop(), in otaTick(): it checks the image
  // once, well under a second.)
  enableLoopWDT();
}

// A new image is kept once it has run this long with BLE up (see otaMarkValid)
const uint32_t OTA_CONFIRM_MS = 15000;

void loop() {
  bleTick();
  checkSchedule();
  waveTick();
  identifyTick();
  previewTick();
  feedTick();
  saveIfNeeded();
  factoryButtonTick();
  otaTick();
  static bool confirmed = false;
  if (!confirmed && millis() > OTA_CONFIRM_MS) {
    otaMarkValid();
    confirmed = true;
  }
  delay(1);                 // let the idle task run (keeps the watchdog fed)
}
