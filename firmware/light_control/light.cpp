#include "light.h"
#include "clock_wave.h"
#include "ble_service.h"
#include <NimBLEDevice.h>

State st;
bool dirty = false;
uint32_t lastChange = 0;

// Saved state lives in NVS (flash key-value store), namespace "rgb", key "st"
Preferences prefs;

char deviceName[LC_NAME_MAX + 1] = "";
uint32_t passkey = DEFAULT_PASSKEY;

static uint32_t identifyStart = 0, identifyLen = 0;
static uint32_t feedStart = 0, feedLen = 0;
static uint8_t  feedBr = 0;
static uint32_t previewStart = 0, previewLen = 0;
static uint8_t previewBr = 0, previewR = 0, previewG = 0, previewB = 0;

// ---------- LEDs ----------
void setupLeds() {
  const uint8_t pins[3] = {PIN_R, PIN_G, PIN_B};
  for (uint8_t i = 0; i < 3; i++) {
    if (!ledcAttach(pins[i], PWM_FREQ, PWM_BITS)) {
      Serial.printf("LED: PWM on GPIO%u failed (%lu Hz, %u bits)\n", pins[i], (unsigned long)PWM_FREQ, PWM_BITS);
    }
#if COMMON_ANODE
    ledcOutputInvert(pins[i], true);       // duty 0 = pin HIGH = LED off
#endif
    ledcWrite(pins[i], 0);
  }
}

// v = 0-PWM_MAX LED level; PWM_MAX drives the pin fully (the core turns the top value into 100 %)
static void writePin(uint8_t pin, uint16_t v) {
  ledcWrite(pin, v);
}

// Brightness (per mille) to light output 0-1 along the CIE 1976 lightness curve,
// so equal brightness steps look equal to the eye: 50 % is 18 % of the power, and
// 1 % is 0.11 % (9 of 8191 PWM steps), which keeps low dimming smooth.
// lib/core/wave_curve.dart: lightOutput() is the same.
static float lightOutput(uint32_t k) {
  float L = k / 10.0f;                     // lightness 0-100
  return L <= 8.0f ? L / 903.3f : powf((L + 16.0f) / 116.0f, 3.0f);
}

// color (0-255) x brightness (per mille, wave included) -> 0-PWM_MAX
void applyLeds() {
  if (identifyActive()) {                  // identify blink overrides the light
    uint16_t v = ((millis() - identifyStart) / 250) % 2 ? 0 : PWM_MAX;
    writePin(PIN_R, v);
    writePin(PIN_G, v);
    writePin(PIN_B, v);
    return;
  }
  uint8_t r, g, b;
  uint32_t k;                              // 0-1000
  if (previewActive()) {                   // wave editor preview overrides the light
    r = previewR; g = previewG; b = previewB;
    k = previewBr * 10;
  } else if (feedActive()) {               // feeding: a set brightness, the color in force now
    currentColor(r, g, b);
    k = feedBr * 10;
  } else {
    currentColor(r, g, b);
    k = st.on ? waveBright() : 0;
  }
  float f = lightOutput(k) * PWM_MAX / 255.0f;
  writePin(PIN_R, (st.chOn & 1) ? (uint16_t)(r * f + 0.5f) : 0);
  writePin(PIN_G, (st.chOn & 2) ? (uint16_t)(g * f + 0.5f) : 0);
  writePin(PIN_B, (st.chOn & 4) ? (uint16_t)(b * f + 0.5f) : 0);
}

void currentColor(uint8_t& r, uint8_t& g, uint8_t& b) {
  if (waveColor(r, g, b)) return;
  r = st.r; g = st.g; b = st.b;
}

// ---------- Preview ----------
void startPreview(uint8_t br, uint8_t r, uint8_t g, uint8_t b, uint32_t ms) {
  previewBr = br; previewR = r; previewG = g; previewB = b;
  previewStart = millis();
  previewLen = ms;
  applyLeds();
}

bool previewActive() {
  return previewLen && millis() - previewStart < previewLen;
}

// When the preview time is up, show the light again once
void previewTick() {
  if (previewLen && !previewActive()) {
    previewLen = 0;
    applyLeds();
  }
}

// ---------- Feeding ----------
// For a while, the light shows a set brightness in its current color (also when
// it is switched off), then goes back to normal. Nothing is saved and the wave
// is not paused.
void startFeed(uint8_t br, uint32_t ms) {
  feedBr = br;
  feedStart = millis();
  feedLen = ms;
  applyLeds();
  bleStateChanged();
  if (ms) Serial.printf("Feeding: %u%% for %lu min\n", br, (unsigned long)(ms / 60000));
}

void stopFeed() {
  if (!feedLen) return;
  feedLen = 0;
  applyLeds();
  bleStateChanged();
  Serial.println("Feeding: ended");
}

bool feedActive() {
  return feedLen && millis() - feedStart < feedLen;
}

uint32_t feedLeftS() {
  return feedActive() ? (feedLen - (millis() - feedStart) + 999) / 1000 : 0;
}

void feedTick() {
  static uint32_t lastMin = 0;
  if (feedLen && !feedActive()) stopFeed();
  if (!feedActive()) return;
  uint32_t m = (feedLeftS() + 59) / 60;   // phones show whole minutes left
  if (m != lastMin) {
    lastMin = m;
    bleStateChanged();
  }
}

// ---------- Identify ----------
void startIdentify(uint32_t ms) {
  identifyStart = millis();
  identifyLen = ms;
  applyLeds();
  bleStateChanged();
}

bool identifyActive() {
  return identifyLen && millis() - identifyStart < identifyLen;
}

// Redraw the blink every 50 ms; when it ends, show the light again once
void identifyTick() {
  static uint32_t last = 0;
  if (!identifyLen) return;
  if (!identifyActive()) {
    identifyLen = 0;
    applyLeds();
    bleStateChanged();
    return;
  }
  if (millis() - last >= 50) {
    last = millis();
    applyLeds();
  }
}

// ---------- Saved state ----------
// Starter presets (none scheduled): warm white, red, blue, UV
static void defaultPresets() {
  static const Preset DEF[NUM_PRESETS] = {
    {255, 150, 60, 80, CH_ALL, 0, 19 * 60},
    {255, 0, 0, 100, CH_ALL, 0, 20 * 60},
    {0, 0, 255, 100, CH_ALL, 0, 21 * 60},
    {106, 0, 255, 100, CH_ALL, 0, 22 * 60},
  };
  memcpy(st.preset, DEF, sizeof(DEF));
}

void resetState() {
  st = State{MAGIC, 255, 255, 255, 100, 1, 0, 18 * 60, 23 * 60, CH_ALL, {}};
  defaultPresets();
}

void loadState() {
  prefs.begin("rgb", false);
  bool ok = prefs.getBytes("st", &st, sizeof(State)) == sizeof(State);
  ok = ok && st.magic == MAGIC && st.bright <= 100 && st.on <= 1 && st.schedEn <= 1 &&
       st.onMin < 1440 && st.offMin < 1440 && st.chOn <= CH_ALL;
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    const Preset& p = st.preset[i];
    ok = ok && p.bright <= 100 && p.chOn <= CH_ALL && p.en <= 1 && p.at < 1440;
  }
  if (!ok) resetState();
}

// Every change goes through here: save later, and tell the connected phones
void markDirty() {
  dirty = true;
  lastChange = millis();
  bleStateChanged();
}

// Save 1 s after the last change, so dragging a slider doesn't wear out flash
void saveNow() {
  if (!dirty) return;
  prefs.putBytes("st", &st, sizeof(State));
  dirty = false;
  Serial.println("Saved");
}

void saveIfNeeded() {
  if (dirty && millis() - lastChange > 1000) saveNow();
}

// ---------- Name and passkey ----------
void defaultName(char* out) {
  const uint8_t* a = NimBLEDevice::getAddress().getVal();   // little-endian: a[0] is the last byte
  snprintf(out, LC_NAME_MAX + 1, "Light-%02X%02X", a[1], a[0]);
}

// Name under key "nm", passkey under "pk" (separate keys, so "st" keeps its old layout)
void loadIdentity() {
  size_t n = prefs.getString("nm", deviceName, sizeof(deviceName));
  if (n == 0 || deviceName[0] == 0) defaultName(deviceName);
  passkey = prefs.getUInt("pk", DEFAULT_PASSKEY);
  if (passkey > 999999) passkey = DEFAULT_PASSKEY;
}

void saveName(const char* name) {
  strlcpy(deviceName, name, sizeof(deviceName));
  prefs.putString("nm", deviceName);
}

void savePasskey(uint32_t pk) {
  passkey = pk;
  prefs.putUInt("pk", pk);
}

// ---------- Presets ----------
// Use a saved preset: its color, brightness and channel switches; light on
void usePreset(uint8_t i) {
  const Preset& p = st.preset[i];
  st.r = p.r;
  st.g = p.g;
  st.b = p.b;
  st.bright = p.bright;
  st.chOn = p.chOn;
  st.on = 1;
  applyLeds();
  markDirty();
}

// Store the light's current setting in a preset (its schedule is kept)
void savePreset(uint8_t i) {
  Preset& p = st.preset[i];
  p.r = st.r;
  p.g = st.g;
  p.b = st.b;
  p.bright = st.bright;
  p.chOn = st.chOn;
  markDirty();
}

// ---------- Helpers ----------
uint8_t toPct(uint8_t v)  { return (v * 100 + 127) / 255; }
uint8_t fromPct(long p)   { return (p * 255 + 50) / 100; }

void effHex(char* buf, uint8_t r, uint8_t g, uint8_t b, uint8_t ch) {
  snprintf(buf, 7, "%02x%02x%02x", (ch & 1) ? r : 0, (ch & 2) ? g : 0, (ch & 4) ? b : 0);
}
