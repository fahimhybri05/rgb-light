// Light Control firmware: build-time settings.
// The BLE protocol these values belong to is described in docs/protocol.md.
#pragma once
#include <Arduino.h>

#define FW_VERSION    "2.2.2"
#define PROTO_VERSION 4

// ---------- LEDs ----------
// Same pins and color order as esp_32.ino (was D7/D6/D5 on the ESP8266)
const uint8_t PIN_R = 2;
const uint8_t PIN_G = 3;
const uint8_t PIN_B = 4;

const uint32_t PWM_FREQ = 4000;   // Hz; 13 bits allow at most ~4.9 kHz from the 40 MHz clock
const uint8_t  PWM_BITS = 13;     // duty 0-8191: fine steps, so slow, dim fades don't flicker
const uint16_t PWM_MAX  = 8191;

// true = common-anode LED (pin LOW = LED on). Your LED tested as common-anode.
// The PWM output is inverted in hardware, so a duty of 0 keeps the pin HIGH (off).
#define COMMON_ANODE true

// SuperMini: GPIO9 is the BOOT button (LOW when pressed), GPIO8 the onboard LED (LOW = on)
const uint8_t PIN_BOOT_BTN  = 9;
const uint8_t PIN_BOARD_LED = 8;
const uint32_t FACTORY_HOLD_MS = 8000;   // hold BOOT this long while running to reset

// ---------- BLE ----------
#define UUID_SERVICE  "4c430001-f8b6-4b18-8302-fd5fe540b5b4"
#define UUID_STATE    "4c430002-f8b6-4b18-8302-fd5fe540b5b4"
#define UUID_COMMAND  "4c430003-f8b6-4b18-8302-fd5fe540b5b4"
#define UUID_CONFIG   "4c430004-f8b6-4b18-8302-fd5fe540b5b4"
#define UUID_INFO     "4c430005-f8b6-4b18-8302-fd5fe540b5b4"
#define UUID_OTA_CTRL "4c430006-f8b6-4b18-8302-fd5fe540b5b4"
#define UUID_OTA_DATA "4c430007-f8b6-4b18-8302-fd5fe540b5b4"
#define UUID_WAVE     "4c430008-f8b6-4b18-8302-fd5fe540b5b4"   // wave slot 0
#define UUID_WAVE1    "4c430009-f8b6-4b18-8302-fd5fe540b5b4"
#define UUID_WAVE2    "4c43000a-f8b6-4b18-8302-fd5fe540b5b4"

const uint16_t MFR_COMPANY_ID  = 0xFFFF;   // test/unassigned company ID
// Ask phones for the time again (advertising flag) after this long without a sync
const uint32_t CLOCK_RESYNC_S  = 86400;
const uint32_t DEFAULT_PASSKEY = 123456;
const uint8_t  LC_NAME_MAX        = 20;       // bytes, device name
const uint32_t NOTIFY_MIN_MS   = 50;       // coalesce state notifications
const uint32_t WAVE_NOTIFY_MS  = 5000;     // notify brightness changes made by the wave at most this often

// BLE transmit power, dBm. Each transmit burst dips the 3.3 V rail, and LEDs fed
// from the GPIO pins can show that as flicker: keep it low, a room is enough.
const int8_t LC_TX_DBM = 3;
