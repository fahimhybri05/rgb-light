// Board clock (date, time zone, daylight saving), daily schedule, sun times and
// the light wave.
#pragma once
#include <Arduino.h>

const uint8_t  WAVE_SLOTS      = 3;     // one wave per group of weekdays
const uint8_t  WAVE_MAX_POINTS = 48;
const uint8_t  WAVE_MAX_PULSES = 4;
const uint32_t WAVE_DAY_S      = 86400;
const uint32_t SUN_OFFSET_BIAS = 43200;            // sun-anchored t = offset + bias (±12 h)
const uint32_t PULSE_MIN_MS    = 500;              // shortest pulse period
const uint32_t PULSE_MAX_MS    = 12UL * 3600000UL; // longest: 12 h
// Binary wave format (the wave characteristics and NVS keys "ws0".."ws2"): docs/protocol.md
const size_t   WAVE_HDR_BYTES   = 5;
const size_t   WAVE_POINT_BYTES = 8;
const size_t   WAVE_PULSE_BYTES = 13;
const size_t   WAVE_BIN_MAX = WAVE_HDR_BYTES + WAVE_MAX_POINTS * WAVE_POINT_BYTES +
                              WAVE_MAX_PULSES * WAVE_PULSE_BYTES;   // 441

enum : uint8_t { ANCHOR_CLOCK, ANCHOR_SUNRISE, ANCHOR_SUNSET };
enum : uint8_t { STYLE_SMOOTH, STYLE_LINEAR, STYLE_HOLD };          // shape of the stretch after a point
enum : uint8_t { SHAPE_BREATHE, SHAPE_TRIANGLE, SHAPE_CANDLE, SHAPE_BLINK, SHAPE_HEARTBEAT };

// A point of the curve: brightness (and optionally a color) at a time of day,
// or at an offset from sunrise or sunset
struct WavePoint {
  uint32_t t;          // ANCHOR_CLOCK: seconds after midnight; sun anchors: offset + SUN_OFFSET_BIAS
  uint8_t  br;         // 0-100 %
  uint8_t  hasColor;   // 0 = use the light's own color here
  uint8_t  anchor;
  uint8_t  style;
  uint8_t  r, g, b;
};

// A pulse inside a time window
struct WavePulse {
  uint8_t  en;
  uint8_t  shape;
  uint32_t start, end; // seconds after midnight; start == end means all day
  uint8_t  lo, hi;     // % of the brightness in force
  uint32_t periodMs;   // one cycle, PULSE_MIN_MS-PULSE_MAX_MS
};

struct Wave {
  uint8_t   curveEn;   // follow the curve's brightness
  uint8_t   colorEn;   // follow the curve's colors too
  uint8_t   moonEn;    // night levels follow the moon's phase (protocol 4)
  uint8_t   days;      // bit 0 Sunday ... bit 6 Saturday; 0 = slot unused
  uint8_t   n;         // points
  uint8_t   np;        // pulses; the first enabled one whose window holds now wins
  WavePoint pts[WAVE_MAX_POINTS];
  WavePulse pul[WAVE_MAX_PULSES];
};

extern Wave waves[WAVE_SLOTS];
extern bool waveHold;      // paused by a manual brightness change, until midnight (RAM only)
extern uint16_t waveRev;   // bumps on every wave change, so phones know to read it again
extern bool clockSet;      // time of day known
extern bool dateKnown;     // date and time zone known too (time op with "utc")
bool clockNeedsTime();     // no date, or not set by a phone for CLOCK_RESYNC_S
extern bool locSet;
extern float locLat, locLon;

// Clock. Set from the phone; survives a restart, lost on power loss.
void clockBegin();                               // after prefs: load the time zone
void clockTick();                               // re-anchor the time-of-day clock (loop only)
uint32_t clockNowMs();                           // local ms after midnight
void setClock(uint32_t secOfDay);                // time of day only (protocol 1/2 apps)
void setClockUtc(uint32_t utc, const char* tz);  // date and time zone (POSIX TZ rule)
int  clockWeekday();                             // 0 = Sunday, -1 unknown
bool clockDate(char* buf, size_t size);          // "YYYY-MM-DD"
void clockTz(char* out, size_t size);             // copy of the POSIX TZ rule in use
String hhmm(uint16_t minutes);

void setLocation(float lat, float lon);
void clearLocation();
void sunTimes(uint32_t& rise, uint32_t& set);    // today, local seconds after midnight

void loadWave();
void resetWave();
void saveWave(uint8_t slot);
size_t waveEncode(const Wave& w, uint8_t* out);                // returns bytes written
bool waveDecode(const uint8_t* in, size_t len, Wave& out);     // false: invalid
void waveResolve();                              // re-pick today's wave and place its points
int  waveSlotToday();                            // slot in force today, -1 none
bool waveOn();
bool waveActive();
uint16_t waveBright();     // per mille, wave, moon and algae control included
uint16_t waveBrightRaw();  // the same before algae control

// Moon: today's lit fraction, 0 at new moon, 1 at full (1 without a date)
float moonLight();

// Algae control: all light lower by dimPct % until dimEnd (UTC seconds)
const uint8_t DIM_MAX_PCT = 90;
struct DimSave { uint8_t pct; uint32_t end; };
extern uint8_t  dimPct;
extern uint32_t dimEnd;
void setDim(uint8_t pct, uint32_t days);   // 0 turns it off
bool dimActive();
bool waveColor(uint8_t& r, uint8_t& g, uint8_t& b);   // true: the curve sets the color now
void waveTick();
void checkSchedule();

const char* resetReason();
