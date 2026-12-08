// Light state, presets, LED output and saving. Ported from esp_32.ino.
#pragma once
#include <Arduino.h>
#include <Preferences.h>
#include "config.h"

// A saved preset: everything needed to bring back one look of the light
struct Preset {
  uint8_t r, g, b;
  uint8_t bright;   // 0-100 %
  uint8_t chOn;     // channel switches, as in State
  uint8_t en;       // 0/1 switch to this preset every day at 'at'
  uint16_t at;      // minutes after midnight
};

const uint8_t NUM_PRESETS = 4;

// Layout unchanged from esp_32.ino, so a board moved from the Wi-Fi firmware keeps
// its saved settings (NVS namespace "rgb", key "st").
struct State {
  uint8_t magic;
  uint8_t r, g, b;
  uint8_t bright;   // 0-100 %
  uint8_t on;       // 0/1
  uint8_t schedEn;  // 0/1 daily schedule
  uint16_t onMin;   // turn on at, minutes after midnight
  uint16_t offMin;  // turn off at, minutes after midnight
  uint8_t chOn;     // channel switches: bit 0 = red, bit 1 = green, bit 2 = blue
  Preset preset[NUM_PRESETS];
};

const uint8_t CH_ALL = 7;      // all three channels on
const uint8_t MAGIC  = 0x5D;

extern State st;
extern Preferences prefs;
extern char deviceName[LC_NAME_MAX + 1];
extern uint32_t passkey;

void setupLeds();
void applyLeds();
void loadState();
void resetState();             // factory values for State (color, schedule, presets)
void markDirty();
void saveIfNeeded();
void saveNow();                // write pending changes at once (before a restart)
void usePreset(uint8_t i);
void savePreset(uint8_t i);

void loadIdentity();           // device name and passkey
void saveName(const char* name);
void savePasskey(uint32_t pk);
void defaultName(char* out);   // "Light-XXXX" from the BLE MAC

// Identify: blink white/off at 2 Hz for ms milliseconds, then show the light again
void startIdentify(uint32_t ms);
bool identifyActive();
void identifyTick();

// Preview: show a brightness and color for ms milliseconds without saving or
// pausing anything (the app's wave editor while a point is dragged). ms 0 ends it.
void startPreview(uint8_t br, uint8_t r, uint8_t g, uint8_t b, uint32_t ms);
bool previewActive();

// Feeding: a set brightness for a while, then normal again (op "feed")
void startFeed(uint8_t br, uint32_t ms);
void stopFeed();
bool feedActive();
uint32_t feedLeftS();                // seconds left, 0 when not feeding
void feedTick();
void previewTick();

// Color the light shows now: the wave's color when it sets one, else the stored one
void currentColor(uint8_t& r, uint8_t& g, uint8_t& b);

// Channel level 0-255 <-> 0-100 %, rounded (same rounding as the app)
uint8_t toPct(uint8_t v);
uint8_t fromPct(long p);
// Color the LEDs show for these values: switched-off channels dark
void effHex(char* buf, uint8_t r, uint8_t g, uint8_t b, uint8_t ch);
