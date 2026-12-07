#include "clock_wave.h"
#include "light.h"
#include "ble_service.h"
#include <esp_system.h>

// Board clock (time of day only). Set from the phone; lost on power loss.
bool     clockSet    = false;
uint32_t clockMs     = 0;   // ms after midnight at clockAnchor
uint32_t clockAnchor = 0;   // millis() when clockMs was taken

const uint8_t WAVE_MAGIC = 0x57;
// Default curve: night 5 %, up from 06:00, full 10:00-15:00, down to 5 % by 23:00
const uint8_t DAYLIGHT[24] = {5, 5, 5, 5, 5, 5, 15, 35, 60, 85, 100, 100,
                              100, 100, 100, 100, 90, 75, 60, 45, 30, 20, 10, 5};
Wave wv;
bool waveHold = false;

// ---------- Clock / schedule ----------
// Re-anchored on every call (several times a second), so millis() wrapping never matters
uint32_t clockNowMs() {
  uint32_t m = millis();
  clockMs = (clockMs + (m - clockAnchor)) % 86400000UL;
  clockAnchor = m;
  return clockMs;
}

void setClock(uint32_t secOfDay) {
  clockMs = secOfDay % 86400UL * 1000UL;
  clockAnchor = millis();
  clockSet = true;
  Serial.printf("Clock set to %02u:%02u:%02u\n", (unsigned)(secOfDay / 3600),
                (unsigned)(secOfDay / 60 % 60), (unsigned)(secOfDay % 60));
}

String hhmm(uint16_t minutes) {
  char buf[8];
  snprintf(buf, sizeof(buf), "%02u:%02u", minutes / 60, minutes % 60);
  return buf;
}

// ---------- Light wave ----------
void resetWave() {
  wv = Wave{WAVE_MAGIC, 0, {}, 0, 20 * 60, 23 * 60, 20, 100, 8};
  memcpy(wv.hour, DAYLIGHT, sizeof(DAYLIGHT));
}

void loadWave() {
  bool ok = prefs.isKey("wv") && prefs.getBytes("wv", &wv, sizeof(Wave)) == sizeof(Wave);
  ok = ok && wv.magic == WAVE_MAGIC && wv.curveEn <= 1 && wv.pulseEn <= 1 &&
       wv.pStart < 1440 && wv.pEnd < 1440 && wv.pLow <= 100 && wv.pHigh <= 100 &&
       wv.pPeriod >= 1 && wv.pPeriod <= 120;
  for (uint8_t i = 0; i < 24; i++) ok = ok && wv.hour[i] <= 100;
  if (!ok) resetWave();
}

// Only on save: rare flash writes
void saveWave() {
  prefs.putBytes("wv", &wv, sizeof(Wave));
}

bool waveOn() { return wv.curveEn || wv.pulseEn; }

// The curve from hour i to hour i+1 is a cubic Bezier through the two hour values,
// with control values from the neighbours (Catmull-Rom), clamped to 0-100 so the
// curve never leaves 0-100 %. The app draws exactly this curve.
static void curveCtrl(uint8_t i, float& c1, float& c2) {
  float p0 = wv.hour[(i + 23) % 24], p1 = wv.hour[i];
  float p2 = wv.hour[(i + 1) % 24], p3 = wv.hour[(i + 2) % 24];
  c1 = constrain(p1 + (p2 - p0) / 6.0f, 0.0f, 100.0f);
  c2 = constrain(p2 - (p3 - p1) / 6.0f, 0.0f, 100.0f);
}

// Curve brightness, %, at ms after midnight
static float curveAt(uint32_t ms) {
  uint8_t i = ms / 3600000UL;
  float t = (ms % 3600000UL) / 3600000.0f, u = 1.0f - t, c1, c2;
  curveCtrl(i, c1, c2);
  return u * u * u * wv.hour[i] + 3 * u * u * t * c1 + 3 * u * t * t * c2 +
         t * t * t * wv.hour[(i + 1) % 24];
}

// Is minute m inside the pulse window? Start == end means all day.
static bool inPulse(uint16_t m) {
  if (!wv.pulseEn) return false;
  if (wv.pStart == wv.pEnd) return true;
  if (wv.pStart < wv.pEnd) return m >= wv.pStart && m < wv.pEnd;
  return m >= wv.pStart || m < wv.pEnd;          // window passes midnight
}

// The wave changes the light only with the light on, the clock set and no pause
bool waveActive() {
  if (!st.on || !clockSet || waveHold) return false;
  return wv.curveEn || inPulse(clockNowMs() / 60000);
}

// Brightness to show now, per mille. Computed, never stored, so a running wave
// doesn't write flash.
uint16_t waveBright() {
  uint32_t b = st.bright * 10;
  if (!clockSet || waveHold) return b;
  uint32_t ms = clockNowMs();
  if (wv.curveEn) b = curveAt(ms) * 10.0f + 0.5f;   // smooth curve through the hours
  if (inPulse(ms / 60000)) {
    uint32_t per = wv.pPeriod * 500UL;
    float w = (1.0f - cosf(2.0f * PI * (millis() % per) / per)) * 0.5f;
    w *= w;                                      // eye sees brightness ~squared: even breath
    b = b * (wv.pLow + (wv.pHigh - wv.pLow) * w) / 100.0f;
  }
  return b;
}

// Refresh the LEDs while the wave runs: 50 times a second for the pulse, once a
// second for the curve alone. One last refresh when it stops (pulse window ends,
// pause), so the light settles on the plain brightness.
void waveTick() {
  static uint32_t last = 0;
  static bool was = false;
  bool pulse = false, active = false;
  if (st.on && clockSet && !waveHold) {
    pulse = inPulse(clockNowMs() / 60000);
    active = pulse || wv.curveEn;
  }
  if (!active) {
    if (was) {
      applyLeds();
      bleStateChanged();
    }
    was = false;
    return;
  }
  if (!was) bleStateChanged();                   // the wave just took over
  was = true;
  uint32_t m = millis();
  if (m - last < (pulse ? 20u : 1000u)) return;
  last = m;
  applyLeds();
  bleWaveChanged();
}

// Switch on/off when the clock reaches the set minutes. Only acts at that moment,
// so turning the light on or off by hand in between is kept.
void checkSchedule() {
  static int lastMin = -1;
  if (!clockSet) return;
  int now = clockNowMs() / 60000;
  if (now == lastMin) return;
  lastMin = now;
  if (now == 0 && waveHold) {                    // a new day: the wave takes over again
    waveHold = false;
    bleStateChanged();
    Serial.println("Wave: resumed at midnight");
  }
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    if (st.preset[i].en && now == st.preset[i].at) {
      usePreset(i);
      Serial.printf("Schedule: preset %u at %s\n", i + 1, hhmm(now).c_str());
    }
  }
  if (!st.schedEn) return;
  if (now == st.onMin && !st.on) {
    st.on = 1;
    applyLeds();
    markDirty();
    Serial.printf("Schedule: on at %s\n", hhmm(now).c_str());
  }
  // checked last, so an off time wins over a preset set for the same minute
  if (now == st.offMin && st.on) {
    st.on = 0;
    applyLeds();
    markDirty();
    Serial.printf("Schedule: off at %s\n", hhmm(now).c_str());
  }
}

// Why the board last restarted
const char* resetReason() {
  switch (esp_reset_reason()) {
    case ESP_RST_POWERON:   return "Power On";
    case ESP_RST_EXT:       return "External pin";
    case ESP_RST_SW:        return "Software restart";
    case ESP_RST_PANIC:     return "Exception/panic";
    case ESP_RST_INT_WDT:   return "Interrupt Watchdog";
    case ESP_RST_TASK_WDT:  return "Task Watchdog";
    case ESP_RST_WDT:       return "Other Watchdog";
    case ESP_RST_DEEPSLEEP: return "Deep sleep wake";
    case ESP_RST_BROWNOUT:  return "Brownout";
    case ESP_RST_SDIO:      return "SDIO";
    default:                return "Unknown";
  }
}
