#include "commands.h"
#include "config.h"
#include "light.h"
#include "clock_wave.h"
#include "ble_service.h"
#include <stdarg.h>

// Number field, clamped to lo-hi; def when missing. Same as argOr() in esp_32.ino.
static long num(JsonObjectConst o, const char* k, long def, long lo, long hi) {
  JsonVariantConst v = o[k];
  if (v.isNull()) return def;
  return constrain(v.as<long>(), lo, hi);
}

static bool has(JsonObjectConst o, const char* k) { return !o[k].isNull(); }

uint8_t brightNowPct() { return (waveBright() + 5) / 10; }

// "rrggbb" or "#rrggbb": exactly six hex digits
static bool parseHex(const char* c, uint32_t& v) {
  if (*c == '#') c++;
  if (strlen(c) != 6) return false;
  for (uint8_t i = 0; i < 6; i++) {
    if (!isxdigit((unsigned char)c[i])) return false;
  }
  v = strtoul(c, nullptr, 16);
  return true;
}

// A POSIX TZ rule has only these characters. Anything else is refused, so the
// rule saved and sent back in info is always valid JSON.
static bool tzOk(const char* tz) {
  for (; *tz; tz++) {
    if (!isalnum((unsigned char)*tz) && !strchr("<>+-,./:", *tz)) return false;
  }
  return true;
}

// ---------- ops ----------
// Same logic as handleSet() in esp_32.ino
static const char* opSet(JsonObjectConst o) {
  stopFeed();                          // a change by hand ends feeding
  if (has(o, "c")) {                   // "rrggbb" or "#rrggbb"
    uint32_t v;
    if (!parseHex(o["c"] | "", v)) return "bad value";
    st.r = v >> 16;
    st.g = (v >> 8) & 0xFF;
    st.b = v & 0xFF;
    st.on   = 1;                       // picking a color turns the light on
    st.chOn = CH_ALL;                  // ... with all three channels
  }
  if (has(o, "r") || has(o, "g") || has(o, "b")) {   // 0-255 mix
    st.r    = num(o, "r", st.r, 0, 255);
    st.g    = num(o, "g", st.g, 0, 255);
    st.b    = num(o, "b", st.b, 0, 255);
    st.on   = 1;
    st.chOn = CH_ALL;
  }
  if (has(o, "mx")) {                  // mixer: % levels and channel switches
    if (has(o, "rp")) st.r = fromPct(num(o, "rp", 0, 0, 100));
    if (has(o, "gp")) st.g = fromPct(num(o, "gp", 0, 0, 100));
    if (has(o, "bp")) st.b = fromPct(num(o, "bp", 0, 0, 100));
    // like an unchecked box, a missing switch means that channel is off
    st.chOn = (num(o, "ro", 0, 0, 1) ? 1 : 0) | (num(o, "go", 0, 0, 1) ? 2 : 0) |
              (num(o, "bo", 0, 0, 1) ? 4 : 0);
    st.on   = 1;
  }
  long br = num(o, "br", st.bright, 0, 100);
  if (br != st.bright && waveOn() && !waveHold) {   // brightness by hand: pause the wave
    waveHold = true;
    Serial.println("Wave: paused until midnight");
  }
  st.bright = br;
  st.on     = num(o, "on", st.on, 0, 1);
  applyLeds();
  markDirty();
  Serial.printf("[%lus] color %02x%02x%02x, %u%%, %s, channels %c%c%c\n", millis() / 1000,
                st.r, st.g, st.b, st.bright, st.on ? "on" : "off",
                (st.chOn & 1) ? 'R' : '-', (st.chOn & 2) ? 'G' : '-', (st.chOn & 4) ? 'B' : '-');
  return nullptr;
}

static const char* opPreset(JsonObjectConst o) {
  stopFeed();
  long n = num(o, "n", 0, 0, NUM_PRESETS);   // 1-4
  if (n < 1) return "bad value";
  if (num(o, "save", 0, 0, 1)) {
    savePreset(n - 1);
    Serial.printf("Preset %ld saved\n", n);
  } else {
    if (waveOn()) waveHold = true;   // a preset sets brightness by hand: pause the wave
    usePreset(n - 1);
    Serial.printf("Preset %ld in use\n", n);
  }
  return nullptr;
}

// Daily on/off fields of a sched object (op "sched", or config.sched)
static void applySched(JsonObjectConst o) {
  st.schedEn = num(o, "en", 0, 0, 1);  // missing = off, like an unchecked box
  st.onMin   = num(o, "ton", st.onMin, 0, 1439);
  st.offMin  = num(o, "toff", st.offMin, 0, 1439);
}

static const char* opSched(JsonObjectConst o) {
  applySched(o);
  JsonArrayConst pe = o["pe"], pt = o["pt"];
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    st.preset[i].en = constrain(pe[i] | 0, 0, 1);   // missing = not scheduled
    if (!pt[i].isNull()) st.preset[i].at = constrain(pt[i].as<long>(), 0L, 1439L);
  }
  markDirty();
  Serial.printf("Schedule %s: on %s, off %s\n", st.schedEn ? "enabled" : "disabled",
                hhmm(st.onMin).c_str(), hhmm(st.offMin).c_str());
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    if (st.preset[i].en) Serial.printf("  preset %u at %s\n", i + 1, hhmm(st.preset[i].at).c_str());
  }
  return nullptr;
}

// {"s":secOfDay} from older apps; {"s","utc","tz"} sets the date and the time
// zone too (POSIX TZ rule, daylight saving included)
static const char* opTime(JsonObjectConst o) {
  if (has(o, "utc")) {
    uint32_t utc = o["utc"].as<uint32_t>();
    const char* tz = o["tz"] | "";
    if (utc < 1700000000UL || strlen(tz) >= 64 || !tzOk(tz)) return "bad value";
    setClockUtc(utc, tz);
  } else {
    if (!has(o, "s")) return "bad value";
    setClock(num(o, "s", 0, 0, 86399));
  }
  applyLeds();
  bleStateChanged();
  return nullptr;
}

// Only {"resume":1} now: the wave itself is written to the "wave" characteristic
static const char* opWave(JsonObjectConst o) {
  if (!num(o, "resume", 0, 0, 1)) return "bad value";
  waveHold = false;
  Serial.println("Wave: resumed");
  applyLeds();
  bleStateChanged();
  return nullptr;
}

// Location for the sun points: {"lat","lon"} or {"clear":1}
static const char* opLoc(JsonObjectConst o) {
  if (num(o, "clear", 0, 0, 1)) {
    clearLocation();
    Serial.println("Location cleared");
  } else {
    if (!has(o, "lat") || !has(o, "lon")) return "bad value";
    float lat = o["lat"].as<float>(), lon = o["lon"].as<float>();
    if (lat < -90 || lat > 90 || lon < -180 || lon > 180) return "bad value";
    setLocation(lat, lon);
    uint32_t r, s;
    sunTimes(r, s);
    Serial.printf("Location %.2f, %.2f: sunrise %s, sunset %s\n", lat, lon,
                  hhmm(r / 60).c_str(), hhmm(s / 60).c_str());
  }
  applyLeds();
  bleStateChanged();
  return nullptr;
}

// A whole wave from wave characteristic `slot` (binary, docs/protocol.md)
const char* applyWaveBinary(uint8_t slot, const uint8_t* data, size_t len) {
  static Wave w;                       // ~500 bytes: keep off the loop task's stack
  if (slot >= WAVE_SLOTS || !waveDecode(data, len, w)) return "bad value";
  if (slot > 0 && data[0] == 1) return "bad value";   // format 1 has no days: slot 0 only
  waves[slot] = w;
  saveWave(slot);                      // only on save: rare flash writes
  waveResolve();
  waveRev++;
  waveHold = false;
  uint8_t pulses = 0;
  for (uint8_t i = 0; i < w.np; i++) pulses += w.pul[i].en;
  Serial.printf("Wave %u saved: days %02x, %u points, curve %s, colors %s, %u of %u pulses on\n",
                slot, w.days, w.n, w.curveEn ? "on" : "off", w.colorEn ? "on" : "off", pulses, w.np);
  applyLeds();
  bleStateChanged();
  return nullptr;
}

// Algae control: {"pct":1-90,"days":1-60} lowers all light until then; {"pct":0} ends it
static const char* opDim(JsonObjectConst o) {
  long pct = num(o, "pct", 0, 0, DIM_MAX_PCT);
  long days = num(o, "days", 7, 1, 60);
  if (pct && !dateKnown) return "no date";   // the end needs today's date
  setDim(pct, pct ? days : 0);
  applyLeds();
  bleStateChanged();
  return nullptr;
}

// Feeding light: {"min":1-60,"br":0-100}; {"min":0} ends it
static const char* opFeed(JsonObjectConst o) {
  long m = num(o, "min", 15, 0, 60);
  if (m == 0) {
    stopFeed();
    return nullptr;
  }
  startFeed(num(o, "br", 30, 0, 100), (uint32_t)m * 60000UL);
  return nullptr;
}

// Show a brightness/color for a moment, without saving or pausing the wave
static const char* opPreview(JsonObjectConst o) {
  uint8_t r = st.r, g = st.g, b = st.b;
  if (has(o, "c")) {
    uint32_t v;
    if (!parseHex(o["c"] | "", v)) return "bad value";
    r = v >> 16; g = (v >> 8) & 0xFF; b = v & 0xFF;
  }
  startPreview(num(o, "br", st.bright, 0, 100), r, g, b, num(o, "ms", 1500, 0, 5000));
  return nullptr;
}

static const char* checkName(const char* n) {
  size_t len = strlen(n);
  if (len == 0) return "bad value";
  if (len > LC_NAME_MAX) return "too long";
  return nullptr;
}

// A whole config in one write: import, or copy from another light
static const char* opConfig(JsonObjectConst o) {
  const char* name = o["name"] | (const char*)nullptr;
  if (name && checkName(name)) return checkName(name);
  JsonArrayConst ps = o["presets"];
  if (!ps.isNull() && ps.size() != NUM_PRESETS) return "bad value";
  JsonObjectConst s = o["sched"];
  if (!s.isNull()) applySched(s);
  for (uint8_t i = 0; i < NUM_PRESETS && !ps.isNull(); i++) {
    JsonArrayConst a = ps[i];
    Preset& p = st.preset[i];
    p.r      = constrain(a[0] | 0, 0, 255);
    p.g      = constrain(a[1] | 0, 0, 255);
    p.b      = constrain(a[2] | 0, 0, 255);
    p.bright = constrain(a[3] | 100, 0, 100);
    p.chOn   = constrain(a[4] | (int)CH_ALL, 0, (int)CH_ALL);
    p.en     = constrain(a[5] | 0, 0, 1);
    p.at     = constrain(a[6] | 0, 0, 1439);
  }
  if (name) {
    saveName(name);
    bleNameChanged();
  }
  JsonArrayConst loc = o["loc"];
  if (loc.size() == 2) {
    float lat = loc[0].as<float>(), lon = loc[1].as<float>();
    if (lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180) setLocation(lat, lon);
  }
  waveHold = false;
  applyLeds();
  markDirty();
  Serial.println("Config applied");
  return nullptr;
}

static const char* opName(JsonObjectConst o) {
  const char* n = o["name"] | "";
  const char* e = checkName(n);
  if (e) return e;
  saveName(n);
  bleNameChanged();
  bleStateChanged();                   // config changed too
  Serial.printf("Name: %s\n", deviceName);
  return nullptr;
}

static const char* opIdentify(JsonObjectConst o) {
  startIdentify(num(o, "ms", 3000, 500, 10000));
  return nullptr;
}

static const char* opPin(JsonObjectConst o, uint16_t conn) {
  const char* p = o["pin"] | "";
  if (strlen(p) != 6) return "bad value";
  for (uint8_t i = 0; i < 6; i++) {
    if (p[i] < '0' || p[i] > '9') return "bad value";
  }
  savePasskey(atol(p));
  blePinChanged(conn);
  Serial.println("Passkey changed");
  return nullptr;
}

static const char* opFactory() {
  resetState();
  resetWave();
  for (uint8_t i = 0; i < WAVE_SLOTS; i++) saveWave(i);
  if (locSet) clearLocation();         // also re-resolves the wave
  else waveResolve();
  waveRev++;
  waveHold = false;
  prefs.remove("nm");
  setDim(0, 0);
  defaultName(deviceName);
  bleNameChanged();
  applyLeds();
  markDirty();
  Serial.println("Factory settings restored");
  return nullptr;
}

const char* runCommand(JsonObjectConst o, uint16_t conn) {
  const char* op = o["op"] | "";
  if (!strcmp(op, "set"))      return opSet(o);
  if (!strcmp(op, "preset"))   return opPreset(o);
  if (!strcmp(op, "sched"))    return opSched(o);
  if (!strcmp(op, "time"))     return opTime(o);
  if (!strcmp(op, "wave"))     return opWave(o);
  if (!strcmp(op, "config"))   return opConfig(o);
  if (!strcmp(op, "name"))     return opName(o);
  if (!strcmp(op, "identify")) return opIdentify(o);
  if (!strcmp(op, "pin"))      return opPin(o, conn);
  if (!strcmp(op, "factory"))  return opFactory();
  if (!strcmp(op, "preview"))  return opPreview(o);
  if (!strcmp(op, "feed"))     return opFeed(o);
  if (!strcmp(op, "dim"))      return opDim(o);
  if (!strcmp(op, "loc"))      return opLoc(o);
  return "bad op";
}

// ---------- JSON out ----------
// Appends to buf at length n and returns the new length. Output that does not
// fit is cut off, and the length never passes size - 1, so the next append
// cannot run past the buffer (size - n would wrap around otherwise).
static int put(char* buf, size_t size, int n, const char* fmt, ...) __attribute__((format(printf, 4, 5)));
static int put(char* buf, size_t size, int n, const char* fmt, ...) {
  if (size == 0) return 0;
  if (n < 0) n = 0;
  if ((size_t)n >= size) return size - 1;
  va_list ap;
  va_start(ap, fmt);
  int r = vsnprintf(buf + n, size - n, fmt, ap);
  va_end(ap);
  if (r < 0) return n;
  return (size_t)n + r >= size ? (int)size - 1 : n + r;
}

size_t buildState(char* buf, size_t size, uint16_t seq) {
  int n = put(buf, size, 0, "{\"seq\":%u,\"r\":%u,\"g\":%u,\"b\":%u,\"br\":%u,\"on\":%u,\"ch\":%u,"
                   "\"wa\":%u,\"wb\":%u,\"wh\":%u,\"wq\":%u,\"ws\":%d,\"id\":%u,\"fd\":%lu,",
                   seq, st.r, st.g, st.b, st.bright, st.on, st.chOn,
                   waveActive(), brightNowPct(), waveHold, waveRev, waveSlotToday(), identifyActive(),
                   (unsigned long)feedLeftS());
  uint8_t wr, wg, wb;
  if (waveColor(wr, wg, wb)) {         // the wave's color in force now
    n = put(buf, size, n, "\"wc\":\"%02x%02x%02x\",", wr, wg, wb);
  }
  n = put(buf, size, n, "\"p\":[");
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    const Preset& p = st.preset[i];
    char h[7];
    effHex(h, p.r, p.g, p.b, p.chOn);
    n = put(buf, size, n, "%s[\"%s\",%u]", i ? "," : "", h, p.bright);
  }
  n = put(buf, size, n, "]}");
  return n;
}

size_t buildConfig(char* buf, size_t size) {
  JsonDocument d;
  d["name"] = deviceName;
  JsonObject s = d["sched"].to<JsonObject>();
  s["en"] = st.schedEn;
  s["ton"] = st.onMin;
  s["toff"] = st.offMin;
  JsonArray ps = d["presets"].to<JsonArray>();
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    const Preset& p = st.preset[i];
    JsonArray a = ps.add<JsonArray>();
    a.add(p.r); a.add(p.g); a.add(p.b); a.add(p.bright); a.add(p.chOn); a.add(p.en); a.add(p.at);
  }
  if (dimActive()) {                   // algae control: [percent, until (UTC seconds)]
    JsonArray a = d["dim"].to<JsonArray>();
    a.add(dimPct);
    a.add(dimEnd);
  }
  if (locSet) {
    JsonArray l = d["loc"].to<JsonArray>();
    l.add(serialized(String(locLat, 4)));
    l.add(serialized(String(locLon, 4)));
  }
  return serializeJson(d, buf, size);
}

size_t buildInfo(char* buf, size_t size) {
  uint32_t freeHeap = ESP.getFreeHeap();
  int n = put(buf, size, 0,
                  "{\"proto\":%u,\"fw\":\"%s\",\"build\":\"%s %s\",\"uptime\":%lu,\"heap\":%u,"
                  "\"maxBlock\":%u,\"reset\":\"%s\",\"clockSet\":%u,\"clock\":%ld,\"mac\":\"%s\",\"conns\":%u}",
                  PROTO_VERSION, FW_VERSION, __DATE__, __TIME__, millis() / 1000,
                  (unsigned)freeHeap, (unsigned)ESP.getMaxAllocHeap(), resetReason(), clockSet,
                  clockSet ? (long)(clockNowMs() / 60000) : -1L, bleMac().c_str(), bleConnCount());
  // date, weekday, time zone, today's sun times (seconds after midnight) and location
  if (n > 0) buf[--n] = 0;             // reopen the object
  char date[12];
  if (clockDate(date, sizeof(date))) {
    n = put(buf, size, n, ",\"date\":\"%s\",\"wd\":%d", date, clockWeekday());
  }
  uint32_t rise, set;
  sunTimes(rise, set);
  char tz[64];
  clockTz(tz, sizeof(tz));
  n = put(buf, size, n, ",\"tz\":\"%s\",\"sun\":[%lu,%lu]", tz,
                (unsigned long)rise, (unsigned long)set);
  if (locSet) n = put(buf, size, n, ",\"loc\":[%.4f,%.4f]", locLat, locLon);
  if (dateKnown) n = put(buf, size, n, ",\"moon\":%d", (int)lroundf(moonLight() * 100));
  n = put(buf, size, n, "}");
  return n;
}
