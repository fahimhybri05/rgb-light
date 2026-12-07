#include "commands.h"
#include "config.h"
#include "light.h"
#include "clock_wave.h"
#include "ble_service.h"

// Number field, clamped to lo-hi; def when missing. Same as argOr() in esp_32.ino.
static long num(JsonObjectConst o, const char* k, long def, long lo, long hi) {
  JsonVariantConst v = o[k];
  if (v.isNull()) return def;
  return constrain(v.as<long>(), lo, hi);
}

static bool has(JsonObjectConst o, const char* k) { return !o[k].isNull(); }

uint8_t brightNowPct() { return (waveBright() + 5) / 10; }

// ---------- ops ----------
// Same logic as handleSet() in esp_32.ino
static const char* opSet(JsonObjectConst o) {
  if (has(o, "c")) {                   // "rrggbb" or "#rrggbb"
    const char* c = o["c"] | "";
    if (*c == '#') c++;
    if (strlen(c) != 6) return "bad value";
    uint32_t v = strtoul(c, nullptr, 16);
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

static const char* opTime(JsonObjectConst o) {
  if (!has(o, "s")) return "bad value";
  setClock(num(o, "s", 0, 0, 86399));
  applyLeds();
  bleStateChanged();
  return nullptr;
}

// Wave fields (op "wave", or config.wave). Missing ce/pe = off; the rest keep their value.
static const char* applyWave(JsonObjectConst o) {
  JsonArrayConst h = o["h"];
  if (!h.isNull() && h.size() != 24) return "bad value";
  wv.curveEn = num(o, "ce", 0, 0, 1);
  for (uint8_t i = 0; i < 24 && !h.isNull(); i++) wv.hour[i] = constrain(h[i].as<long>(), 0L, 100L);
  wv.pulseEn = num(o, "pe", 0, 0, 1);
  wv.pStart  = num(o, "ps", wv.pStart, 0, 1439);
  wv.pEnd    = num(o, "pt", wv.pEnd, 0, 1439);
  wv.pLow    = num(o, "pl", wv.pLow, 0, 100);
  wv.pHigh   = num(o, "ph", wv.pHigh, 0, 100);
  if (has(o, "pp")) {                  // seconds, 0.5 steps
    wv.pPeriod = constrain(lroundf(o["pp"].as<float>() * 2), 1L, 120L);
  }
  return nullptr;
}

static const char* opWave(JsonObjectConst o) {
  if (num(o, "resume", 0, 0, 1)) {
    waveHold = false;
    Serial.println("Wave: resumed");
  } else {
    const char* e = applyWave(o);
    if (e) return e;
    saveWave();                        // only on save: rare flash writes
    waveHold = false;
    Serial.printf("Wave saved: curve %s, pulse %s %s-%s %u-%u%% every %.1fs\n",
                  wv.curveEn ? "on" : "off", wv.pulseEn ? "on" : "off",
                  hhmm(wv.pStart).c_str(), hhmm(wv.pEnd).c_str(), wv.pLow, wv.pHigh,
                  wv.pPeriod / 2.0f);
  }
  applyLeds();
  bleStateChanged();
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
  JsonObjectConst w = o["wave"];
  if (!w.isNull()) {
    JsonArrayConst h = w["h"];
    if (!h.isNull() && h.size() != 24) return "bad value";
  }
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
  if (!w.isNull()) {
    applyWave(w);
    saveWave();
  }
  if (name) {
    saveName(name);
    bleNameChanged();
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
  saveWave();
  waveHold = false;
  prefs.remove("nm");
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
  return "bad op";
}

// ---------- JSON out ----------
size_t buildState(char* buf, size_t size, uint16_t seq) {
  int n = snprintf(buf, size, "{\"seq\":%u,\"r\":%u,\"g\":%u,\"b\":%u,\"br\":%u,\"on\":%u,\"ch\":%u,"
                   "\"wa\":%u,\"wb\":%u,\"wh\":%u,\"id\":%u,\"p\":[",
                   seq, st.r, st.g, st.b, st.bright, st.on, st.chOn,
                   waveActive(), brightNowPct(), waveHold, identifyActive());
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    const Preset& p = st.preset[i];
    char h[7];
    effHex(h, p.r, p.g, p.b, p.chOn);
    n += snprintf(buf + n, size - n, "%s[\"%s\",%u]", i ? "," : "", h, p.bright);
  }
  n += snprintf(buf + n, size - n, "]}");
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
  JsonObject w = d["wave"].to<JsonObject>();
  w["ce"] = wv.curveEn;
  JsonArray h = w["h"].to<JsonArray>();
  for (uint8_t i = 0; i < 24; i++) h.add(wv.hour[i]);
  w["pe"] = wv.pulseEn;
  w["ps"] = wv.pStart;
  w["pt"] = wv.pEnd;
  w["pl"] = wv.pLow;
  w["ph"] = wv.pHigh;
  if (wv.pPeriod & 1) w["pp"] = wv.pPeriod / 2.0f;
  else w["pp"] = wv.pPeriod / 2;
  return serializeJson(d, buf, size);
}

size_t buildInfo(char* buf, size_t size) {
  uint32_t freeHeap = ESP.getFreeHeap();
  return snprintf(buf, size,
                  "{\"proto\":%u,\"fw\":\"%s\",\"build\":\"%s %s\",\"uptime\":%lu,\"heap\":%u,"
                  "\"maxBlock\":%u,\"reset\":\"%s\",\"clockSet\":%u,\"clock\":%ld,\"mac\":\"%s\",\"conns\":%u}",
                  PROTO_VERSION, FW_VERSION, __DATE__, __TIME__, millis() / 1000,
                  (unsigned)freeHeap, (unsigned)ESP.getMaxAllocHeap(), resetReason(), clockSet,
                  clockSet ? (long)(clockNowMs() / 60000) : -1L, bleMac().c_str(), bleConnCount());
}
