#include "clock_wave.h"
#include "light.h"
#include "ble_service.h"
#include <esp_system.h>
#include <sys/time.h>
#include <time.h>

// ---------- Clock ----------
// Two modes. With a date (time op with "utc" and "tz"), the system clock keeps
// UTC and the POSIX TZ rule turns it into local time, daylight saving included;
// the ESP32 keeps the system clock across a restart (not a power loss). Without
// one (older apps send only seconds after midnight), a time of day is anchored
// to millis() as before.
bool     clockSet    = false;
bool     dateKnown   = false;
uint32_t clockMs     = 0;   // anchor mode: ms after midnight at clockAnchor
uint32_t clockAnchor = 0;   // anchor mode: millis() when clockMs was taken
static char tzRule[64] = "UTC0";
static uint32_t lastSyncUtc = 0;   // when a phone last set the date (RAM only)

bool  locSet = false;
float locLat = 0, locLon = 0;

Wave waves[WAVE_SLOTS];
bool waveHold = false;
uint16_t waveRev = 0;

static bool localNow(struct tm& t, uint32_t* ms = nullptr) {
  struct timeval tv;
  gettimeofday(&tv, nullptr);
  localtime_r(&tv.tv_sec, &t);
  if (ms) *ms = tv.tv_usec / 1000;
  return true;
}

void clockBegin() {
  String tz = prefs.isKey("tz") ? prefs.getString("tz", "UTC0") : String("UTC0");
  strlcpy(tzRule, tz.c_str(), sizeof(tzRule));
  setenv("TZ", tzRule, 1);
  tzset();
  if (time(nullptr) > 1700000000) {   // the clock survived a restart (OTA, crash)
    dateKnown = clockSet = true;
    Serial.println("Clock kept across the restart");
  }
  float l[2];
  if (prefs.isKey("loc") && prefs.getBytes("loc", l, sizeof(l)) == sizeof(l)) {
    locLat = l[0];
    locLon = l[1];
    locSet = true;
  }
  DimSave d;
  if (prefs.isKey("dim") && prefs.getBytes("dim", &d, sizeof(d)) == sizeof(d) && d.pct <= DIM_MAX_PCT) {
    dimPct = d.pct;
    dimEnd = d.end;
  }
}

static uint32_t utcNow() {
  struct timeval tv;
  gettimeofday(&tv, nullptr);
  return (uint32_t)tv.tv_sec;
}

// ---------- Moon ----------
// Phase from a known new moon (2000-01-06 18:14 UTC) and the mean month.
// Accurate to about a day, plenty for moonlight.
float moonLight() {
  if (!dateKnown) return 1.0f;
  double days = ((double)utcNow() - 947182440.0) / 86400.0;
  double age = fmod(days, 29.530588853);
  if (age < 0) age += 29.530588853;
  return (1.0f - cosf(2.0f * PI * (float)(age / 29.530588853))) / 2.0f;
}

// ---------- Algae control ----------
// All light (wave and manual) lower by a percentage until a date, then back to
// normal by itself. Saved, so it survives a restart. Without a date (after a
// power cut, before a phone connects) it stays on: the safe side.
uint8_t  dimPct = 0;
uint32_t dimEnd = 0;                   // UTC seconds

void setDim(uint8_t pct, uint32_t days) {
  if (pct == 0 || days == 0) {
    dimPct = 0;
    dimEnd = 0;
    prefs.remove("dim");
    Serial.println("Algae control: off");
  } else {
    dimPct = pct > DIM_MAX_PCT ? DIM_MAX_PCT : pct;
    dimEnd = utcNow() + days * 86400UL;
    DimSave d = {dimPct, dimEnd};
    prefs.putBytes("dim", &d, sizeof(d));
    Serial.printf("Algae control: -%u%% for %lu days\n", dimPct, (unsigned long)days);
  }
}

bool dimActive() {
  return dimPct && (!dateKnown || utcNow() < dimEnd);
}

// Anchor mode is read from the BLE host task too (info), so readers never
// write: they take both anchor values under the lock. clockTick() re-anchors
// from loop(), so millis() wrapping (49 days) never matters.
static portMUX_TYPE clockLock = portMUX_INITIALIZER_UNLOCKED;

void clockTick() {
  if (dateKnown) return;
  portENTER_CRITICAL(&clockLock);
  uint32_t m = millis();
  clockMs = (clockMs + (m - clockAnchor)) % 86400000UL;
  clockAnchor = m;
  portEXIT_CRITICAL(&clockLock);
}

uint32_t clockNowMs() {
  if (dateKnown) {
    struct tm t;
    uint32_t ms;
    localNow(t, &ms);
    return ((uint32_t)(t.tm_hour * 3600 + t.tm_min * 60 + t.tm_sec) * 1000UL + ms) % 86400000UL;
  }
  portENTER_CRITICAL(&clockLock);
  uint32_t now = (clockMs + (millis() - clockAnchor)) % 86400000UL;
  portEXIT_CRITICAL(&clockLock);
  return now;
}

void setClock(uint32_t secOfDay) {
  if (dateKnown) {                     // an older app: keep the date and time zone we have
    Serial.println("Clock: has a date, time-of-day set ignored");
    return;
  }
  portENTER_CRITICAL(&clockLock);
  clockMs = secOfDay % 86400UL * 1000UL;
  clockAnchor = millis();
  portEXIT_CRITICAL(&clockLock);
  clockSet = true;
  Serial.printf("Clock set to %02u:%02u:%02u (no date)\n", (unsigned)(secOfDay / 3600),
                (unsigned)(secOfDay / 60 % 60), (unsigned)(secOfDay % 60));
  waveResolve();
}

void setClockUtc(uint32_t utc, const char* tz) {
  if (tz && *tz && strcmp(tz, tzRule)) {
    portENTER_CRITICAL(&clockLock);    // info (host task) copies it under the lock
    strlcpy(tzRule, tz, sizeof(tzRule));
    portEXIT_CRITICAL(&clockLock);
    prefs.putString("tz", tzRule);
  }
  setenv("TZ", tzRule, 1);
  tzset();
  struct timeval tv = {(time_t)utc, 0};
  settimeofday(&tv, nullptr);
  dateKnown = clockSet = true;
  lastSyncUtc = utc;
  char d[12];
  clockDate(d, sizeof(d));
  uint32_t s = clockNowMs() / 1000;
  Serial.printf("Clock set to %s %02u:%02u:%02u (%s)\n", d, (unsigned)(s / 3600),
                (unsigned)(s / 60 % 60), (unsigned)(s % 60), tzRule);
  waveResolve();
}

// The light asks for the time in its advertisement: when it has no date (power
// cut, or only an older app's time of day), or no phone set it for a day (the
// crystal drifts about 2 s a day). The app answers from the background.
bool clockNeedsTime() {
  return !dateKnown || utcNow() - lastSyncUtc > CLOCK_RESYNC_S;
}

int clockWeekday() {
  if (!dateKnown) return -1;
  struct tm t;
  localNow(t);
  return t.tm_wday;
}

bool clockDate(char* buf, size_t size) {
  if (!dateKnown) return false;
  struct tm t;
  localNow(t);
  snprintf(buf, size, "%04d-%02d-%02d", t.tm_year + 1900, t.tm_mon + 1, t.tm_mday);
  return true;
}

// A copy, taken under the lock: info reads it from the BLE host task while a
// time op may be changing it in loop()
void clockTz(char* out, size_t size) {
  portENTER_CRITICAL(&clockLock);
  strlcpy(out, tzRule, size);
  portEXIT_CRITICAL(&clockLock);
}

String hhmm(uint16_t minutes) {
  char buf[8];
  snprintf(buf, sizeof(buf), "%02u:%02u", minutes / 60, minutes % 60);
  return buf;
}

// ---------- Sun ----------
void setLocation(float lat, float lon) {
  lat = constrain(lat, -90.0f, 90.0f);
  lon = constrain(lon, -180.0f, 180.0f);
  // the same place again: no flash write, and phones need not read the waves again
  if (locSet && lat == locLat && lon == locLon) return;
  locLat = lat;
  locLon = lon;
  locSet = true;
  float l[2] = {locLat, locLon};
  prefs.putBytes("loc", l, sizeof(l));
  waveRev++;                           // sun points move: phones redraw
  waveResolve();
}

void clearLocation() {
  locSet = false;
  prefs.remove("loc");
  waveRev++;
  waveResolve();
}

// Days since 1970-01-01 for a civil date (H. Hinnant's algorithm)
static int32_t daysFromCivil(int y, unsigned m, unsigned d) {
  y -= m <= 2;
  const int era = (y >= 0 ? y : y - 399) / 400;
  const unsigned yoe = (unsigned)(y - era * 400);
  const unsigned doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  const unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  return era * 146097 + (int32_t)doe - 719468;
}

// Sunrise or sunset in UTC hours for day-of-year n, or NAN when the sun does not
// rise or set that day (the "Almanac for Computers" method, zenith 90.833°).
// lib/core/sun.dart has the same code.
// polar: +1 the sun stays up all day, -1 it stays down (then NAN is returned)
static float sunUtcHours(int n, bool rising, int* polar = nullptr) {
  const float D2R = PI / 180.0f;
  float lngHour = locLon / 15.0f;
  float t = n + ((rising ? 6.0f : 18.0f) - lngHour) / 24.0f;
  float M = 0.9856f * t - 3.289f;
  float L = M + 1.916f * sinf(M * D2R) + 0.020f * sinf(2 * M * D2R) + 282.634f;
  L = fmodf(L + 720.0f, 360.0f);
  float RA = atanf(0.91764f * tanf(L * D2R)) / D2R;
  RA = fmodf(RA + 720.0f, 360.0f);
  RA += floorf(L / 90.0f) * 90.0f - floorf(RA / 90.0f) * 90.0f;
  RA /= 15.0f;
  float sinDec = 0.39782f * sinf(L * D2R);
  float cosDec = cosf(asinf(sinDec));
  float cosH = (cosf(90.833f * D2R) - sinDec * sinf(locLat * D2R)) / (cosDec * cosf(locLat * D2R));
  if (cosH > 1 || cosH < -1) {
    if (polar) *polar = cosH < -1 ? 1 : -1;
    return NAN;
  }
  float H = (rising ? 360.0f - acosf(cosH) / D2R : acosf(cosH) / D2R) / 15.0f;
  float T = H + RA - 0.06571f * t - 6.622f;
  return fmodf(T - lngHour + 48.0f, 24.0f);
}

// Today's sunrise and sunset, local seconds after midnight. Without a date or a
// location: 06:00 and 18:00. Polar day: 00:00 and 23:59:59; polar night: both noon.
void sunTimes(uint32_t& rise, uint32_t& set) {
  rise = 6 * 3600;
  set = 18 * 3600;
  if (!dateKnown || !locSet) return;
  struct tm t;
  localNow(t);
  int32_t day = daysFromCivil(t.tm_year + 1900, t.tm_mon + 1, t.tm_mday);
  int pr = 0, ps = 0;
  float r = sunUtcHours(t.tm_yday + 1, true, &pr), s = sunUtcHours(t.tm_yday + 1, false, &ps);
  if (isnan(r) || isnan(s)) {
    // decided by the sun itself, not the month: near the poles a polar day
    // can start before the equinox
    bool up = (pr ? pr : ps) > 0;
    rise = up ? 0 : 12 * 3600;
    set = up ? WAVE_DAY_S - 1 : 12 * 3600;
    return;
  }
  auto local = [&](float utcH) -> uint32_t {
    time_t at = (time_t)day * 86400 + (time_t)lroundf(utcH * 3600.0f);
    struct tm lt;
    localtime_r(&at, &lt);
    return lt.tm_hour * 3600 + lt.tm_min * 60 + lt.tm_sec;
  };
  rise = local(r);
  set = local(s);
}

// ---------- Light wave ----------
// Up to 3 waves, each for a set of weekdays. Today's wave is "resolved": its
// sun-anchored points get today's times, and all points are sorted. Between
// two points the curve is a monotone cubic (PCHIP; smooth, never overshoots),
// a straight line, or a hold, as the first point's style says; it wraps around
// midnight. Colors fade the same way (smoothstep for smooth). The app draws
// exactly this curve (lib/core/wave_curve.dart).

struct Resolved {
  uint32_t t;
  uint8_t  br, style, hasColor, r, g, b;
};
static Resolved cur[WAVE_MAX_POINTS];
static uint8_t curN = 0;
static int8_t  curSlot = -1;

// Default: slot 0 every day with a daylight shape, no colors, one pulse (off)
void resetWave() {
  static const struct { uint32_t t; uint8_t br; } DAYLIGHT[] = {
    {5 * 3600 + 1800, 5}, {7 * 3600, 35}, {9 * 3600, 85}, {10 * 3600 + 1800, 100},
    {15 * 3600, 100}, {18 * 3600, 60}, {21 * 3600, 25}, {23 * 3600, 5},
  };
  memset(waves, 0, sizeof(waves));
  Wave& w = waves[0];
  w.days = 0x7F;
  w.n = sizeof(DAYLIGHT) / sizeof(DAYLIGHT[0]);
  for (uint8_t i = 0; i < w.n; i++) w.pts[i] = {DAYLIGHT[i].t, DAYLIGHT[i].br, 0, ANCHOR_CLOCK, STYLE_SMOOTH, 255, 255, 255};
  w.np = 1;
  w.pul[0] = {0, SHAPE_BREATHE, 20 * 3600, 23 * 3600, 20, 100, 4000};
}

static void put24(uint8_t* p, uint32_t v) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; }
static void put32(uint8_t* p, uint32_t v) { put24(p, v); p[3] = v >> 24; }
static uint32_t get24(const uint8_t* p) { return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16; }
static uint32_t get32(const uint8_t* p) { return get24(p) | (uint32_t)p[3] << 24; }

size_t waveEncode(const Wave& w, uint8_t* out) {
  out[0] = 2;                                    // format version
  out[1] = (w.curveEn ? 1 : 0) | (w.colorEn ? 2 : 0) | (w.moonEn ? 4 : 0);
  out[2] = w.days & 0x7F;
  out[3] = w.n;
  out[4] = w.np;
  uint8_t* p = out + WAVE_HDR_BYTES;
  for (uint8_t i = 0; i < w.n; i++, p += WAVE_POINT_BYTES) {
    const WavePoint& q = w.pts[i];
    put24(p, q.t);
    p[3] = q.br;
    p[4] = (q.hasColor ? 1 : 0) | (q.anchor & 3) << 1 | (q.style & 3) << 3;
    p[5] = q.r; p[6] = q.g; p[7] = q.b;
  }
  for (uint8_t i = 0; i < w.np; i++, p += WAVE_PULSE_BYTES) {
    const WavePulse& u = w.pul[i];
    p[0] = (u.en ? 1 : 0) | (u.shape & 7) << 1;
    put24(p + 1, u.start);
    put24(p + 4, u.end);
    p[7] = u.lo;
    p[8] = u.hi;
    put32(p + 9, u.periodMs);
  }
  return p - out;
}

// Format 2 (this firmware) and format 1 (firmware 2.1: no days, anchors, styles
// or shapes; points sorted). Anything out of range is rejected.
bool waveDecode(const uint8_t* in, size_t len, Wave& w) {
  if (len < 4 || (in[0] != 1 && in[0] != 2)) return false;
  bool v2 = in[0] == 2;
  size_t hdr = v2 ? WAVE_HDR_BYTES : 4;
  if (len < hdr || in[1] > (v2 ? 7 : 3)) return false;
  uint8_t days = v2 ? in[2] : 0x7F, n = in[hdr - 2], np = in[hdr - 1];
  if (days > 0x7F || n > WAVE_MAX_POINTS || np > WAVE_MAX_PULSES) return false;
  if (len != hdr + n * WAVE_POINT_BYTES + np * WAVE_PULSE_BYTES) return false;
  memset(&w, 0, sizeof(w));
  w.curveEn = in[1] & 1;
  w.colorEn = (in[1] >> 1) & 1;
  w.moonEn = v2 ? (in[1] >> 2) & 1 : 0;
  w.days = days;
  w.n = n;
  w.np = np;
  const uint8_t* p = in + hdr;
  for (uint8_t i = 0; i < n; i++, p += WAVE_POINT_BYTES) {
    WavePoint& q = w.pts[i];
    q.t = get24(p);
    q.br = p[3];
    q.hasColor = p[4] & 1;
    q.anchor = v2 ? (p[4] >> 1) & 3 : ANCHOR_CLOCK;
    q.style = v2 ? (p[4] >> 3) & 3 : STYLE_SMOOTH;
    q.r = p[5]; q.g = p[6]; q.b = p[7];
    if (q.br > 100 || p[4] >> (v2 ? 5 : 1) || q.anchor > ANCHOR_SUNSET || q.style > STYLE_HOLD) return false;
    if (q.anchor == ANCHOR_CLOCK ? q.t >= WAVE_DAY_S : q.t > 2 * SUN_OFFSET_BIAS) return false;
  }
  for (uint8_t i = 0; i < np; i++, p += WAVE_PULSE_BYTES) {
    WavePulse& u = w.pul[i];
    u.en = p[0] & 1;
    u.shape = v2 ? (p[0] >> 1) & 7 : SHAPE_BREATHE;
    u.start = get24(p + 1);
    u.end = get24(p + 4);
    u.lo = p[7];
    u.hi = p[8];
    u.periodMs = get32(p + 9);
    if (p[0] >> (v2 ? 4 : 1) || u.shape > SHAPE_HEARTBEAT) return false;
    if (u.start >= WAVE_DAY_S || u.end >= WAVE_DAY_S || u.lo > 100 || u.hi > 100) return false;
    if (u.periodMs < PULSE_MIN_MS || u.periodMs > PULSE_MAX_MS) return false;
  }
  return true;
}

// The wave of firmware 2.0 (NVS key "wv"): 24 hourly values and one pulse
struct LegacyWave {
  uint8_t  magic;
  uint8_t  curveEn;
  uint8_t  hour[24];
  uint8_t  pulseEn;
  uint16_t pStart, pEnd;   // minutes
  uint8_t  pLow, pHigh;
  uint8_t  pPeriod;        // seconds x2
};

static bool loadLegacyWave(Wave& w) {
  LegacyWave o;
  if (!prefs.isKey("wv") || prefs.getBytes("wv", &o, sizeof(o)) != sizeof(o)) return false;
  bool ok = o.magic == 0x57 && o.curveEn <= 1 && o.pulseEn <= 1 && o.pStart < 1440 &&
            o.pEnd < 1440 && o.pLow <= 100 && o.pHigh <= 100 && o.pPeriod >= 1 && o.pPeriod <= 120;
  for (uint8_t i = 0; i < 24; i++) ok = ok && o.hour[i] <= 100;
  if (!ok) return false;
  memset(&w, 0, sizeof(w));
  w.curveEn = o.curveEn;
  w.days = 0x7F;
  w.n = 24;
  for (uint8_t i = 0; i < 24; i++) w.pts[i] = {(uint32_t)i * 3600, o.hour[i], 0, ANCHOR_CLOCK, STYLE_SMOOTH, 255, 255, 255};
  w.np = 1;
  w.pul[0] = {o.pulseEn, SHAPE_BREATHE, (uint32_t)o.pStart * 60, (uint32_t)o.pEnd * 60, o.pLow, o.pHigh,
              (uint32_t)o.pPeriod * 500};
  return true;
}

static const char* const SLOT_KEYS[WAVE_SLOTS] = {"ws0", "ws1", "ws2"};

// Slot 0 falls back to 2.1's "wv2", then 2.0's "wv", then the default
void loadWave() {
  static uint8_t buf[WAVE_BIN_MAX];
  static Wave tmp;                               // a blob that fails halfway leaves the slot as reset
  resetWave();
  for (uint8_t s = 0; s < WAVE_SLOTS; s++) {
    size_t len = prefs.isKey(SLOT_KEYS[s]) ? prefs.getBytes(SLOT_KEYS[s], buf, sizeof(buf)) : 0;
    if (len && waveDecode(buf, len, tmp)) {
      waves[s] = tmp;
      continue;
    }
    if (s) continue;                             // slots 1-2 start unused
    len = prefs.isKey("wv2") ? prefs.getBytes("wv2", buf, sizeof(buf)) : 0;
    if (len && waveDecode(buf, len, tmp)) {
      waves[0] = tmp;
      Serial.println("Wave: moved the 2.1 wave to slot 0");
      saveWave(0);
    } else if (loadLegacyWave(waves[0])) {
      Serial.println("Wave: moved the 24-hour wave to slot 0");
      saveWave(0);
    }
  }
  waveResolve();
}

// Only on save: rare flash writes
void saveWave(uint8_t slot) {
  static uint8_t buf[WAVE_BIN_MAX];
  prefs.putBytes(SLOT_KEYS[slot], buf, waveEncode(waves[slot], buf));
}

int waveSlotToday() { return curSlot; }

// Pick today's slot (the first whose days hold today; without a date, slot 0 if
// it is used) and give its points today's times, sorted, times unique
void waveResolve() {
  int wd = clockWeekday();
  curSlot = -1;
  for (uint8_t s = 0; s < WAVE_SLOTS && curSlot < 0; s++) {
    uint8_t d = waves[s].days;
    if (wd < 0 ? (s == 0 && d) : (d >> wd) & 1) curSlot = s;
  }
  curN = 0;
  if (curSlot < 0) return;
  const Wave& w = waves[curSlot];
  uint32_t rise, set;
  sunTimes(rise, set);
  for (uint8_t i = 0; i < w.n; i++) {
    const WavePoint& q = w.pts[i];
    int32_t t = q.t;
    if (q.anchor != ANCHOR_CLOCK) {
      t = (int32_t)(q.anchor == ANCHOR_SUNRISE ? rise : set) + (int32_t)q.t - (int32_t)SUN_OFFSET_BIAS;
      t = ((t % (int32_t)WAVE_DAY_S) + WAVE_DAY_S) % WAVE_DAY_S;
    }
    cur[curN++] = {(uint32_t)t, q.br, q.style, q.hasColor, q.r, q.g, q.b};
  }
  for (uint8_t i = 1; i < curN; i++) {           // insertion sort: at most 48
    Resolved x = cur[i];
    int8_t j = i - 1;
    while (j >= 0 && cur[j].t > x.t) { cur[j + 1] = cur[j]; j--; }
    cur[j + 1] = x;
  }
  for (uint8_t i = 1; i < curN; i++) {           // equal times: one second apart
    if (cur[i].t <= cur[i - 1].t) cur[i].t = cur[i - 1].t + 1;
  }
  while (curN && cur[curN - 1].t >= WAVE_DAY_S) curN--;   // pushed past midnight: dropped
}

static const Wave* today() { return curSlot < 0 ? nullptr : &waves[curSlot]; }
static bool curveOn() { const Wave* w = today(); return w && w->curveEn && curN; }
static bool colorOn() { const Wave* w = today(); return w && w->colorEn && curN; }

// Index of the pulse in force at second s of the day, or -1
static int activePulse(uint32_t s) {
  const Wave* w = today();
  if (!w) return -1;
  for (uint8_t i = 0; i < w->np; i++) {
    const WavePulse& u = w->pul[i];
    if (!u.en) continue;
    if (u.start == u.end) return i;                             // all day
    if (u.start < u.end ? (s >= u.start && s < u.end) : (s >= u.start || s < u.end)) return i;
  }
  return -1;
}

// Today's slot does something: a manual brightness change then pauses the wave
bool waveOn() {
  const Wave* w = today();
  if (!w) return false;
  if ((w->curveEn || w->colorEn) && w->n) return true;
  for (uint8_t i = 0; i < w->np; i++) if (w->pul[i].en) return true;
  return false;
}

// Point k with wrap-around: k may be -1 or n, n+1; times shift by whole days
static float ptT(int k) {
  int n = curN, d = k < 0 ? -1 : k / n;
  return cur[(k % n + n) % n].t + (float)d * WAVE_DAY_S;
}
static float ptV(int k) { int n = curN; return cur[(k % n + n) % n].br; }
static const Resolved& pt(int k) { int n = curN; return cur[(k % n + n) % n]; }

// PCHIP tangent at point k (Fritsch-Butland weights for uneven spacing)
static float tangent(int k) {
  float h0 = ptT(k) - ptT(k - 1), h1 = ptT(k + 1) - ptT(k);
  float d0 = (ptV(k) - ptV(k - 1)) / h0, d1 = (ptV(k + 1) - ptV(k)) / h1;
  if (d0 * d1 <= 0) return 0;
  float w1 = 2 * h1 + h0, w2 = h1 + 2 * h0;
  return (w1 + w2) / (w1 / d0 + w2 / d1);
}

// Segment holding second x: points i and i+1, x moved into [T(i), T(i+1))
static int segment(float& x) {
  int i = curN - 1;
  for (int k = 0; k < curN; k++) {
    if (cur[k].t <= x) i = k;
    else break;
  }
  if (x < cur[0].t) x += WAVE_DAY_S;   // before the first point: last point to first
  return i;
}

// Curve brightness, %, at second x of the day
static float curveAt(float x) {
  if (curN == 1) return cur[0].br;
  int i = segment(x);
  float t0 = ptT(i), h = ptT(i + 1) - t0, s = (x - t0) / h;
  uint8_t style = pt(i).style;
  if (style == STYLE_HOLD) return ptV(i);
  if (style == STYLE_LINEAR) return ptV(i) + (ptV(i + 1) - ptV(i)) * s;
  float s2 = s * s, s3 = s2 * s;
  float v = (2 * s3 - 3 * s2 + 1) * ptV(i) + (s3 - 2 * s2 + s) * h * tangent(i) +
            (-2 * s3 + 3 * s2) * ptV(i + 1) + (s3 - s2) * h * tangent(i + 1);
  return constrain(v, 0.0f, 100.0f);
}

// The light's own color: points without a color use it
static void pointColor(int k, float& r, float& g, float& b) {
  const Resolved& q = pt(k);
  if (q.hasColor) { r = q.r; g = q.g; b = q.b; }
  else { r = st.r; g = st.g; b = st.b; }
}

// The wave changes the light only with the light on, the clock set and no pause
bool waveActive() {
  if (!st.on || !clockSet || waveHold) return false;
  return curveOn() || colorOn() || activePulse(clockNowMs() / 1000) >= 0;
}

bool waveColor(uint8_t& r, uint8_t& g, uint8_t& b) {
  if (!st.on || !clockSet || waveHold || !colorOn()) return false;
  float x = clockNowMs() / 1000.0f, r0, g0, b0, r1, g1, b1;
  int i = curN == 1 ? 0 : segment(x);
  pointColor(i, r0, g0, b0);
  uint8_t style = pt(i).style;
  if (curN == 1 || style == STYLE_HOLD) {
    r = r0; g = g0; b = b0;
    return true;
  }
  pointColor(i + 1, r1, g1, b1);
  float s = (x - ptT(i)) / (ptT(i + 1) - ptT(i));
  if (style == STYLE_SMOOTH) s = s * s * (3 - 2 * s);   // eases in and out of each point
  r = r0 + (r1 - r0) * s + 0.5f;
  g = g0 + (g1 - g0) * s + 0.5f;
  b = b0 + (b1 - b0) * s + 0.5f;
  return true;
}

// 0-1 hash of an integer, for the candle flicker (lowbias32)
static float hash01(uint32_t x) {
  x ^= x >> 16; x *= 0x7feb352dUL; x ^= x >> 15; x *= 0x846ca68bUL; x ^= x >> 16;
  return (x & 0xFFFFFF) / 16777215.0f;
}

// Pulse level 0-1 at `since` ms into its window (lib/core/wave_curve.dart: pulseLevel)
static float pulseLevel(uint8_t shape, uint32_t since, uint32_t per) {
  float p = (float)(since % per) / per;
  switch (shape) {
    case SHAPE_TRIANGLE: return 1.0f - fabsf(2.0f * p - 1.0f);
    case SHAPE_BLINK:    return p < 0.5f ? 1.0f : 0.0f;
    case SHAPE_HEARTBEAT:                        // two beats, then rest
      if (p < 0.14f) return sinf(PI * p / 0.14f);
      if (p >= 0.22f && p < 0.36f) return 0.7f * sinf(PI * (p - 0.22f) / 0.14f);
      return 0.0f;
    case SHAPE_CANDLE: {                         // a new random level every period, eased
      uint32_t k = since / per;
      float a = hash01(k), b = hash01(k + 1), f = p * p * (3 - 2 * p);
      return a + (b - a) * f;
    }
    default: {                                   // breathe: eye sees brightness ~squared
      float w = (1.0f - cosf(2.0f * PI * p)) * 0.5f;
      return w * w;
    }
  }
}

// Brightness to show now, per mille. Computed, never stored, so a running wave
// doesn't write flash.
// Brightness in force, 0-1000: algae control applied to the wave or the manual level
uint16_t waveBright() {
  uint32_t b = waveBrightRaw();
  return dimActive() ? b * (100 - dimPct) / 100 : b;
}

uint16_t waveBrightRaw() {
  uint32_t b = st.bright * 10;
  if (!clockSet || waveHold) return b;
  uint32_t ms = clockNowMs();
  if (curveOn()) {
    float c = curveAt(ms / 1000.0f) * 10.0f;    // 0-1000
    // Moonlight: levels up to 10 % follow the moon's phase (dark at new moon),
    // blending back to the curve by 20 %, so dawn and dusk stay smooth
    if (today()->moonEn && c < 200.0f) {
      float f = moonLight();
      float k = c <= 100.0f ? f : f + (1.0f - f) * (c - 100.0f) / 100.0f;
      c *= k;
    }
    b = c + 0.5f;
  }
  int k = activePulse(ms / 1000);
  if (k >= 0) {
    const WavePulse& u = today()->pul[k];
    // timed from the window start, so every window begins the same way
    uint32_t since = (ms + 86400000UL - u.start * 1000UL) % 86400000UL;
    float w = pulseLevel(u.shape, since, u.periodMs);
    b = b * (u.lo + (u.hi - u.lo) * w) / 100.0f;
  }
  return b;
}

// Refresh the LEDs 50 times a second while the wave runs (points may be seconds
// apart, and colors fade). One last refresh when it stops (pulse window ends,
// pause), so the light settles on the plain brightness. Once a second, notice a
// new day (another weekday's wave, new sun times).
void waveTick() {
  static uint32_t last = 0, lastDayCheck = 0;
  static int lastDay = -2;
  static bool was = false;
  uint32_t m = millis();
  if (m - lastDayCheck >= 1000) {
    lastDayCheck = m;
    clockTick();
    if (dimPct && dateKnown && utcNow() >= dimEnd) {   // algae control ran its course
      setDim(0, 0);
      bleStateChanged();
    }
    int day = -1;
    if (dateKnown) {
      struct tm t;
      localNow(t);
      day = t.tm_yday;
    }
    if (day != lastDay) {
      if (lastDay != -2) {
        waveResolve();
        bleStateChanged();
      }
      lastDay = day;
    }
  }
  bool active = waveActive();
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
  if (m - last < 20) return;
  last = m;
  applyLeds();
  bleWaveChanged();
}

// Switch on/off when the clock reaches the set minutes. Only acts at that moment,
// so turning the light on or off by hand in between is kept.
//
// Daylight saving: when clocks go back, the repeated minutes do not fire an event
// a second time (each event remembers the day and minute it last ran). When clocks
// go forward, events in the skipped hour still run. The wave pause ends when the
// day changes, also in zones that skip 00:00.
struct Fired { int32_t day; int16_t min; };

static void runAt(int m, int32_t day, Fired* fired) {
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    if (st.preset[i].en && m == st.preset[i].at && !(fired[i].day == day && fired[i].min == m)) {
      fired[i] = {day, (int16_t)m};
      usePreset(i);
      Serial.printf("Schedule: preset %u at %s\n", i + 1, hhmm(m).c_str());
    }
  }
  if (!st.schedEn) return;
  Fired& on = fired[NUM_PRESETS];
  Fired& off = fired[NUM_PRESETS + 1];
  if (m == st.onMin && !(on.day == day && on.min == m)) {
    on = {day, (int16_t)m};
    if (!st.on) {
      st.on = 1;
      applyLeds();
      markDirty();
      Serial.printf("Schedule: on at %s\n", hhmm(m).c_str());
    }
  }
  // checked last, so an off time wins over a preset set for the same minute
  if (m == st.offMin && !(off.day == day && off.min == m)) {
    off = {day, (int16_t)m};
    if (st.on) {
      st.on = 0;
      applyLeds();
      markDirty();
      Serial.printf("Schedule: off at %s\n", hhmm(m).c_str());
    }
  }
}

void checkSchedule() {
  static int lastMin = -1;
  static int32_t lastDay = INT32_MIN;
  static int32_t wraps = 0;                      // days passed, without a date
  static Fired fired[NUM_PRESETS + 2] = {};
  static bool init = false;
  if (!init) {
    for (auto& f : fired) f = {INT32_MIN, -1};
    init = true;
  }
  if (!clockSet) return;
  int now = clockNowMs() / 60000;
  if (now == lastMin) return;
  // A new day only when the time jumps back by more than 12 h (23:59 -> 00:00);
  // a small backward correction from a phone is not a new day
  if (!dateKnown && lastMin >= 0 && lastMin - now > 720) wraps++;
  int32_t day = wraps;
  if (dateKnown) {
    struct tm t;
    localNow(t);
    day = (t.tm_year + 1900) * 400 + t.tm_yday;
  }
  // Minutes skipped since the last check (clocks going forward): up to an hour
  int from = now;
  if (lastMin >= 0 && day == lastDay && now > lastMin + 1 && now - lastMin <= 61) from = lastMin + 1;
  if (lastDay != INT32_MIN && day != lastDay && waveHold) {   // a new day: the wave takes over again
    waveHold = false;
    bleStateChanged();
    Serial.println("Wave: resumed for the new day");
  }
  lastMin = now;
  lastDay = day;
  for (int m = from; m <= now; m++) runAt(m, day, fired);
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
    case ESP_RST_USB:       return "USB reset";
    default:                return "Unknown";
  }
}
