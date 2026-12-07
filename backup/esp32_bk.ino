/*
  ESP32-C3 RGB Light - simple version
  -----------------------------------
  Port of rgb-light.ino (ESP8266) to the ESP32-C3. Same page, same features,
  same HTTP API.

  - WiFi Access Point: SSID "RGB-Light", password "12345678"
  - Open http://192.168.4.1 in a browser
  - PWM outputs: GPIO2 = Red, GPIO3 = Green, GPIO4 = Blue
    (same color order as the ESP8266 version: D7 = Red, D6 = Green, D5 = Blue)
  - Color, brightness and on/off are saved and restored on power-up
  - Mix: each channel (Red, Green, Blue) has its own 0-100 % level and on/off
    switch. A channel switched off keeps its level, so switching it back on
    restores it. Levels and switches are saved too.
  - Saved presets: 4 slots, each holding a color, brightness and channel
    switches. Tap a slot to use it, "Save current" to store the light's
    current setting in it. Each slot can also switch on at a time of day.
  - The page works without JavaScript (links + form); where scripts run,
    the color picker and slider also update the LEDs live
  - Daily schedule: turn on at one time of day, off at another.
    The board clock is set from the phone/laptop: automatically when the page
    script runs, or by hand with "Set clock". It is lost on power loss, and the
    schedule waits until the clock is set again.

  HTTP API (all GET):
    /set?c=rrggbb&br=0-100&on=0|1   -> any subset; redirects back to the page
    /set?r=0-255&g=0-255&b=0-255    -> mix a color from the three channels
    /set?mx=1&rp=0-100&gp=..&bp=..&ro=1&go=1&bo=1
                                    -> mixer: channel levels in %, and channel
                                       on/off (ro/go/bo missing = that channel off)
    /set?...&x=1                    -> same, but answers 204 (used by the page script)
    /sched?en=1&ton=HH:MM&toff=HH:MM -> save schedule (en missing = schedule off)
           &p1=1&t1=HH:MM ...p4/t4      also preset N daily at tN (pN missing = not scheduled)
    /preset?n=1-4                   -> use saved preset N (turns the light on)
    /preset?n=1-4&save=1            -> store the current setting in preset N
    /time?t=HH:MM  or  /time?s=seconds-after-midnight -> set the board clock
    /state                          -> JSON state
    /info                           -> uptime, free memory, last reset reason (for crashes)

  Board: "ESP32C3 Dev Module" (or your C3 board), core esp32 3.x
  Tools > USB CDC On Boot: Enabled, to see the serial log over the USB port.

  Wiring: the ESP32-C3 pins are NOT 5 V tolerant. With a common-anode LED, feed
  the common + from 3.3 V, not 5 V. GPIO2 is a strapping pin: it must not be
  pulled LOW at power-up. A common-anode LED to 3.3 V keeps it HIGH, so it is
  fine. Avoid GPIO8 and GPIO9 (boot mode) and GPIO18/19 (USB).
*/

#include <WiFi.h>
#include <WebServer.h>
#include <Preferences.h>
#include <esp_system.h>

const char* AP_SSID = "RGB-Light";
const char* AP_PASS = "12345678";   // at least 8 characters

const uint8_t PIN_R = 2;   // was D7 on the ESP8266
const uint8_t PIN_G = 3;   // was D6 on the ESP8266
const uint8_t PIN_B = 4;   // was D5 on the ESP8266

const uint32_t PWM_FREQ = 5000;   // Hz
const uint8_t  PWM_BITS = 8;      // duty 0-255

// true = common-anode LED (pin LOW = LED on). Your LED tested as common-anode.
// The PWM output is inverted in hardware, so a duty of 0 keeps the pin HIGH (off).
#define COMMON_ANODE true

// A saved preset: everything needed to bring back one look of the light
struct Preset {
  uint8_t r, g, b;
  uint8_t bright;   // 0-100 %
  uint8_t chOn;     // channel switches, as in State
  uint8_t en;       // 0/1 switch to this preset every day at 'at'
  uint16_t at;      // minutes after midnight
};

const uint8_t NUM_PRESETS = 4;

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
State st;
bool dirty = false;
uint32_t lastChange = 0;

// Saved state lives in NVS (flash key-value store), namespace "rgb", key "st"
Preferences prefs;

// Board clock (time of day only). Set from the phone; lost on power loss.
bool     clockSet    = false;
uint32_t clockMs     = 0;   // ms after midnight at clockAnchor
uint32_t clockAnchor = 0;   // millis() when clockMs was taken

WebServer server(80);

// Placeholders {NAME} (capital letters and digits only) are filled in by
// pageField() while the page is sent; see sendPage().
// Everything works through plain links and forms; the script is only an extra,
// written in old-style JavaScript so older phone browsers can run it too.
// Self-contained (no fonts/images/CDN): the board's network has no internet.
const char PAGE[] = R"html(<!DOCTYPE html><html><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="theme-color" content="#0b0d12">
<link rel="icon" href="data:,">
<title>RGB Light</title>
<style>
*{box-sizing:border-box}
html{color-scheme:dark}
body{max-width:420px;margin:0 auto;padding:16px 16px 28px;font:15px/1.4 -apple-system,"Segoe UI",Roboto,sans-serif;color:#e9ecf3;background:#0b0d12}
a{text-decoration:none}
.top{overflow:hidden}
.top h1{float:left;margin:6px 0;font-size:20px;font-weight:600}
.pw{float:right;padding:7px 20px;border-radius:20px;font-size:14px;font-weight:700;letter-spacing:1px;color:#8a93a6;background:#171b26;border:1px solid #262c3b}
.on .pw{color:#fff;background:#4f8cff;border-color:#4f8cff;box-shadow:0 0 16px rgba(79,140,255,.45)}
.hero{text-align:center;padding:26px 0 10px}
.orb{width:120px;height:120px;margin:0 auto 16px;border-radius:50%;border:3px solid rgba(255,255,255,.14)}
.off .orb{opacity:.2;box-shadow:none!important}
.hx{font-size:22px;font-weight:600;letter-spacing:1px;text-transform:uppercase}
.sub{font-size:13px;color:#7d879b}
.card{margin-top:14px;padding:16px;border-radius:16px;background:#141822;border:1px solid #1f2533}
.t{margin:0 0 12px;font-size:12px;font-weight:700;letter-spacing:1.4px;text-transform:uppercase;color:#7d879b}
.row{overflow:hidden;margin:8px 0 2px;font-size:14px;color:#aab3c5}
.row b{float:right;color:#e9ecf3}
input[type=color]{display:block;width:100%;height:56px;padding:0;border:0;border-radius:12px;background:none}
input[type=color]::-webkit-color-swatch-wrapper{padding:0}
input[type=color]::-webkit-color-swatch{border:0;border-radius:12px}
input[type=range]{-webkit-appearance:none;appearance:none;display:block;width:100%;height:8px;margin:8px 0 14px;border-radius:4px;background:#262c3b;outline:0}
input[type=range]::-webkit-slider-thumb{-webkit-appearance:none;width:22px;height:22px;border-radius:50%;background:#fff;box-shadow:0 1px 5px rgba(0,0,0,.6)}
input[type=range]::-moz-range-thumb{width:22px;height:22px;border:0;border-radius:50%;background:#fff}
input.br{background:linear-gradient(90deg,#222,#fff)}
input.r{background:linear-gradient(90deg,#222,#ff3b3b)}
input.g{background:linear-gradient(90deg,#222,#2ee66b)}
input.bl{background:linear-gradient(90deg,#222,#3b7bff)}
.btn{display:block;width:100%;padding:13px;border:0;border-radius:12px;font-size:15px;font-weight:600;text-align:center;color:#fff;background:#5b7cff;background:linear-gradient(135deg,#4f8cff,#7a5bff)}
.btn.alt{background:#222838}
.sw{overflow:hidden;margin:-2%}
.sw a{float:left;width:19%;margin:3%;padding-top:19%;border-radius:50%;border:2px solid rgba(255,255,255,.14)}
.uv{display:block;margin-top:14px;padding:12px;border-radius:12px;text-align:center;font-weight:700;letter-spacing:2px;color:#fff;background:#6a00ff;background:linear-gradient(135deg,#3a00b0,#8a2be2);box-shadow:0 0 18px rgba(106,0,255,.5)}
.tg{display:block;overflow:hidden;margin-bottom:14px;font-size:14px;color:#aab3c5;line-height:26px}
.tg input{display:none}
.tg span{float:right;position:relative;width:46px;height:26px;border-radius:13px;background:#2a3142}
.tg span:after{content:"";position:absolute;top:3px;left:3px;width:20px;height:20px;border-radius:50%;background:#fff;-webkit-transition:left .2s;transition:left .2s}
.tg input:checked+span{background:#4f8cff}
.tg input:checked+span:after{left:23px}
.tg.ch{margin:10px 0 0}
.tg.ch b{color:#e9ecf3}
.pr{overflow:hidden;margin-bottom:10px;line-height:40px;font-size:14px;color:#aab3c5}
.pr a{color:#e9ecf3}
.pr small{color:#7d879b}
.pc{float:left;width:40px;height:40px;margin-right:12px;border-radius:50%;border:2px solid rgba(255,255,255,.14)}
.sv{float:right;margin-top:3px;padding:0 14px;line-height:34px;border-radius:10px;font-size:13px;font-weight:600;background:#222838}
.pr i{float:left;width:26px;height:26px;margin:7px 10px 0 0;border-radius:50%;border:2px solid rgba(255,255,255,.14)}
.pr .tg{float:right;margin:7px 0 0}
.pr input[type=time]{float:right;width:112px;margin:2px 10px 0 0;padding:6px 8px;font-size:15px}
.t2{margin:4px 0 10px;font-size:13px;color:#7d879b}
.tm{overflow:hidden;margin-bottom:14px}
.half{float:left;width:48%}
.half+.half{float:right}
.half label{display:block;margin-bottom:4px;font-size:12px;color:#7d879b}
input[type=time]{width:100%;padding:10px;font-size:17px;color:#e9ecf3;background:#0e1118;border:1px solid #262c3b;border-radius:10px}
.cl{overflow:hidden;margin-top:16px;padding-top:12px;border-top:1px solid #1f2533}
.foot{margin:10px 0 0;font-size:12px;color:#6b7487}
</style></head><body class="{ONCLS}">

<div class="top"><h1>RGB Light</h1><a class="pw" id="pw" href="/set?on={PWNEXT}">{PWTXT}</a></div>

<div class="hero">
<div class="orb" id="pv" style="background:#{E};box-shadow:0 0 60px #{E}"></div>
<div class="hx" id="hx">#{E}</div>
<div class="sub">Brightness {BR}%</div>
</div>

<div class="card">
<p class="t">Color</p>
<form id="f" action="/set" method="get">
<input type="color" name="c" value="#{C}">
<div class="row">Brightness <b><span id="bv">{BR}</span>%</b></div>
<input class="br" type="range" name="br" min="0" max="100" value="{BR}">
<button class="btn" type="submit">Apply</button>
</form>
</div>

<div class="card">
<p class="t">Mix</p>
<form id="m" action="/set" method="get">
<input type="hidden" name="mx" value="1">
<label class="tg ch">Red <b><span id="mr">{RP}</span>%</b><input type="checkbox" name="ro" value="1"{RO}><span></span></label>
<input class="r" type="range" name="rp" min="0" max="100" value="{RP}">
<label class="tg ch">Green <b><span id="mg">{GP}</span>%</b><input type="checkbox" name="go" value="1"{GO}><span></span></label>
<input class="g" type="range" name="gp" min="0" max="100" value="{GP}">
<label class="tg ch">Blue <b><span id="mb">{BP}</span>%</b><input type="checkbox" name="bo" value="1"{BO}><span></span></label>
<input class="bl" type="range" name="bp" min="0" max="100" value="{BP}">
<button class="btn" type="submit">Apply mix</button>
</form>
</div>

<div class="card">
<p class="t">Saved presets</p>
{PRESETS}
<p class="foot">Tap a preset to use it. "Save current" stores the light's color, brightness and channel switches in that slot.</p>
</div>

<div class="card">
<p class="t">Quick colors</p>
<div class="sw">
<a href="/set?c=ff0000" style="background:#f00"></a><a href="/set?c=00ff00" style="background:#0f0"></a>
<a href="/set?c=0000ff" style="background:#00f"></a><a href="/set?c=ffffff" style="background:#fff"></a>
<a href="/set?c=ffff00" style="background:#ff0"></a><a href="/set?c=00ffff" style="background:#0ff"></a>
<a href="/set?c=ff00ff" style="background:#f0f"></a><a href="/set?c=ff6000" style="background:#f60"></a>
</div>
<a class="uv" href="/set?c=6a00ff">UV</a>
</div>

<div class="card">
<p class="t">Schedule</p>
<form action="/sched" method="get">
<label class="tg">Turn on and off every day<input type="checkbox" name="en" value="1"{SCHK}><span></span></label>
<div class="tm">
<div class="half"><label>On at</label><input type="time" name="ton" value="{SON}"></div>
<div class="half"><label>Off at</label><input type="time" name="toff" value="{SOFF}"></div>
</div>
<p class="t2">Switch to a preset every day at</p>
{PSCHED}
<button class="btn" type="submit">Save schedule</button>
</form>
<form id="tf" class="cl" action="/time" method="get">
<div class="row">Board clock <b id="clk">{CLOCK}</b></div>
<div class="half"><input type="time" name="t" value="{CLOCKV}"></div>
<div class="half"><button class="btn alt" type="submit">Set clock</button></div>
</form>
<p class="foot">The clock syncs from this device when the page opens. If it says "not set", enter the time and tap Set clock. A power cut clears it.</p>
</div>

<script>
function $(i){return document.getElementById(i);}
function h2(n){n=(+n).toString(16);return n.length<2?'0'+n:n;}
function p2(n){return (n<10?'0':'')+n;}
var f=$('f'),m=$('m'),CH=['r','g','b'],busy=false,pend=null;
function lv(p){return Math.round(p*255/100);}   // channel % -> 0-255

// One request in flight; while busy only the latest change is kept
function go(u){
  if(busy){pend=u;return;}
  busy=true;
  var x=new XMLHttpRequest();
  x.onreadystatechange=function(){if(x.readyState==4){busy=false;if(pend){var n=pend;pend=null;go(n);}}};
  x.open('GET',u,true);x.send();
}
function paint(hex){
  $('pv').style.background=hex;$('pv').style.boxShadow='0 0 60px '+hex;
  $('hx').innerHTML=hex;document.body.className='on';
  $('pw').innerHTML='ON';$('pw').href='/set?on=0';
}
// Color the LEDs show: mix levels, with switched-off channels dark
function eff(){
  var h='#',i,c;
  for(i=0;i<3;i++){c=CH[i];h+=h2(m[c+'o'].checked?lv(m[c+'p'].value):0);}
  return h;
}
// Color picker: show the new color on the mix sliders too, all channels on
function col(){
  var v=f.c.value,i,c;
  for(i=0;i<3;i++){
    c=CH[i];m[c+'p'].value=Math.round(parseInt(v.substr(1+2*i,2),16)*100/255);
    m[c+'o'].checked=true;$('m'+c).innerHTML=m[c+'p'].value;
  }
  paint(v);
  go('/set?x=1&c='+v.substr(1));
}
function bri(){
  $('bv').innerHTML=f.br.value;paint(eff());
  go('/set?x=1&on=1&br='+f.br.value);
}
// Mixer: send each channel's level and switch; keep the picker in step
function mix(){
  var q='/set?x=1&mx=1',h='#',i,c;
  for(i=0;i<3;i++){
    c=CH[i];$('m'+c).innerHTML=m[c+'p'].value;
    q+='&'+c+'p='+m[c+'p'].value+(m[c+'o'].checked?'&'+c+'o=1':'');
    h+=h2(lv(m[c+'p'].value));
  }
  f.c.value=h;paint(eff());go(q);
}
var ev=['oninput','onchange'],i,j;
for(i=0;i<2;i++){
  f.c[ev[i]]=col;f.br[ev[i]]=bri;
  for(j=0;j<3;j++)m[CH[j]+'p'][ev[i]]=mix;
}
for(j=0;j<3;j++)m[CH[j]+'o'].onclick=mix;

// Give the board this device's time of day
var d=new Date(),y=new XMLHttpRequest();
y.open('GET','/time?x=1&s='+(d.getHours()*3600+d.getMinutes()*60+d.getSeconds()),true);y.send();
$('clk').innerHTML=$('tf').t.value=p2(d.getHours())+':'+p2(d.getMinutes());
</script>
</body></html>
)html";

// ---------- LEDs ----------
void setupLeds() {
  const uint8_t pins[3] = {PIN_R, PIN_G, PIN_B};
  for (uint8_t i = 0; i < 3; i++) {
    ledcAttach(pins[i], PWM_FREQ, PWM_BITS);
#if COMMON_ANODE
    ledcOutputInvert(pins[i], true);       // duty 0 = pin HIGH = LED off
#endif
    ledcWrite(pins[i], 0);
  }
}

// v = 0-255 LED level; 255 drives the pin fully (the core turns 255 into 100 %)
void writePin(uint8_t pin, uint8_t v) {
  ledcWrite(pin, v);
}

void applyLeds() {
  uint16_t k = st.on ? st.bright : 0;   // 0-100
  writePin(PIN_R, (st.chOn & 1) ? st.r * k / 100 : 0);
  writePin(PIN_G, (st.chOn & 2) ? st.g * k / 100 : 0);
  writePin(PIN_B, (st.chOn & 4) ? st.b * k / 100 : 0);
}

// ---------- Saved state ----------
// Starter presets (none scheduled): warm white, red, blue, UV
void defaultPresets() {
  static const Preset DEF[NUM_PRESETS] = {
    {255, 150, 60, 80, CH_ALL, 0, 19 * 60},
    {255, 0, 0, 100, CH_ALL, 0, 20 * 60},
    {0, 0, 255, 100, CH_ALL, 0, 21 * 60},
    {106, 0, 255, 100, CH_ALL, 0, 22 * 60},
  };
  memcpy(st.preset, DEF, sizeof(DEF));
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
  if (!ok) {
    st = State{MAGIC, 255, 255, 255, 100, 1, 0, 18 * 60, 23 * 60, CH_ALL, {}};
    defaultPresets();
  }
}

void markDirty() {
  dirty = true;
  lastChange = millis();
}

// Save 1 s after the last change, so dragging a slider doesn't wear out flash
void saveIfNeeded() {
  if (dirty && millis() - lastChange > 1000) {
    prefs.putBytes("st", &st, sizeof(State));
    dirty = false;
    Serial.println("Saved");
  }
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

// "HH:MM" or "HH:MM:SS" -> minutes after midnight, -1 if invalid
int parseHHMM(const String& s) {
  int c = s.indexOf(':');
  if (c < 1) return -1;
  int h = s.substring(0, c).toInt();
  int m = s.substring(c + 1, c + 3).toInt();
  if (h < 0 || h > 23 || m < 0 || m > 59) return -1;
  return h * 60 + m;
}

String hhmm(uint16_t minutes) {
  char buf[8];
  snprintf(buf, sizeof(buf), "%02u:%02u", minutes / 60, minutes % 60);
  return buf;
}

// Switch on/off when the clock reaches the set minutes. Only acts at that moment,
// so turning the light on or off by hand in between is kept.
void checkSchedule() {
  static int lastMin = -1;
  if (!clockSet) return;
  int now = clockNowMs() / 60000;
  if (now == lastMin) return;
  lastMin = now;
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

// ---------- Web ----------
long argOr(const char* name, long def, long lo, long hi) {
  if (!server.hasArg(name)) return def;
  return constrain(server.arg(name).toInt(), lo, hi);
}

// Channel level 0-255 <-> 0-100 %, rounded (same rounding as the page script)
uint8_t toPct(uint8_t v)  { return (v * 100 + 127) / 255; }
uint8_t fromPct(long p)   { return (p * 255 + 50) / 100; }

void sendState() {
  char buf[80];
  snprintf(buf, sizeof(buf), "{\"r\":%u,\"g\":%u,\"b\":%u,\"br\":%u,\"on\":%u,\"ch\":%u}",
           st.r, st.g, st.b, st.bright, st.on, st.chOn);
  server.send(200, "application/json", buf);
}

// ---------- Page output ----------
// The page goes out in pieces, with placeholders filled in on the way, so it
// never sits whole in RAM as a String being copied by replace().
static char outBuf[1024];
static size_t outLen = 0;

void outFlush() {
  if (outLen) {
    server.sendContent(outBuf, outLen);
    outLen = 0;
  }
}

void out(const char* s, size_t n) {
  while (n) {
    size_t k = sizeof(outBuf) - outLen;
    if (k > n) k = n;
    memcpy(outBuf + outLen, s, k);
    outLen += k;
    s += k;
    n -= k;
    if (outLen == sizeof(outBuf)) outFlush();
  }
}

void out(const char* s) { out(s, strlen(s)); }

void outf(const char* fmt, ...) {
  char t[200];
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(t, sizeof(t), fmt, ap);
  va_end(ap);
  if (n > 0) out(t, n < (int)sizeof(t) ? n : sizeof(t) - 1);
}

// Color the LEDs show for these values: switched-off channels dark
void effHex(char* buf, uint8_t r, uint8_t g, uint8_t b, uint8_t ch) {
  snprintf(buf, 7, "%02x%02x%02x", (ch & 1) ? r : 0, (ch & 2) ? g : 0, (ch & 4) ? b : 0);
}

// Write the value of one placeholder
void pageField(const char* f) {
  char h[7];
  if      (!strcmp(f, "C"))      { effHex(h, st.r, st.g, st.b, CH_ALL); out(h); }
  else if (!strcmp(f, "E"))      { effHex(h, st.r, st.g, st.b, st.chOn); out(h); }
  else if (!strcmp(f, "RP"))     outf("%u", toPct(st.r));
  else if (!strcmp(f, "GP"))     outf("%u", toPct(st.g));
  else if (!strcmp(f, "BP"))     outf("%u", toPct(st.b));
  else if (!strcmp(f, "RO"))     out((st.chOn & 1) ? " checked" : "");
  else if (!strcmp(f, "GO"))     out((st.chOn & 2) ? " checked" : "");
  else if (!strcmp(f, "BO"))     out((st.chOn & 4) ? " checked" : "");
  else if (!strcmp(f, "BR"))     outf("%u", st.bright);
  else if (!strcmp(f, "ONCLS"))  out(st.on ? "on" : "off");
  else if (!strcmp(f, "PWNEXT")) out(st.on ? "0" : "1");
  else if (!strcmp(f, "PWTXT"))  out(st.on ? "ON" : "OFF");
  else if (!strcmp(f, "SCHK"))   out(st.schedEn ? " checked" : "");
  else if (!strcmp(f, "SON"))    out(hhmm(st.onMin).c_str());
  else if (!strcmp(f, "SOFF"))   out(hhmm(st.offMin).c_str());
  else if (!strcmp(f, "CLOCK"))  out(clockSet ? hhmm(clockNowMs() / 60000).c_str() : "not set");
  else if (!strcmp(f, "CLOCKV")) { if (clockSet) out(hhmm(clockNowMs() / 60000).c_str()); }
  else if (!strcmp(f, "PRESETS")) {          // one row per slot: use / save
    for (uint8_t i = 0; i < NUM_PRESETS; i++) {
      const Preset& p = st.preset[i];
      effHex(h, p.r, p.g, p.b, p.chOn);
      outf("<div class=\"pr\"><a class=\"pc\" href=\"/preset?n=%u\" style=\"background:#%s\"></a>"
           "<a class=\"sv\" href=\"/preset?n=%u&amp;save=1\" "
           "onclick=\"return confirm('Save the current light in preset %u?')\">Save current</a>",
           i + 1, h, i + 1, i + 1);
      outf("<a href=\"/preset?n=%u\"><b>Preset %u</b> <small>#%s &middot; %u%%</small></a></div>\n",
           i + 1, i + 1, h, p.bright);
    }
  }
  else if (!strcmp(f, "PSCHED")) {           // one schedule row per slot
    for (uint8_t i = 0; i < NUM_PRESETS; i++) {
      const Preset& p = st.preset[i];
      effHex(h, p.r, p.g, p.b, p.chOn);
      outf("<div class=\"pr\"><i style=\"background:#%s\"></i>"
           "<label class=\"tg\"><input type=\"checkbox\" name=\"p%u\" value=\"1\"%s><span></span></label>"
           "<input type=\"time\" name=\"t%u\" value=\"%s\">Preset %u</div>\n",
           h, i + 1, p.en ? " checked" : "", i + 1, hhmm(p.at).c_str(), i + 1);
    }
  }
  else { out("{"); out(f); out("}"); }      // not a placeholder: leave as is
}

// Send PAGE, replacing each {NAME} (capital letters/digits) via pageField().
// Chunked transfer: the length isn't known in advance.
void sendPage() {
  server.sendHeader("Cache-Control", "no-store");
  server.setContentLength(CONTENT_LENGTH_UNKNOWN);
  server.send(200, "text/html", "");
  outLen = 0;
  const char* p = PAGE;
  const char* start = PAGE;
  while (*p) {
    if (*p == '{') {
      char name[12];
      uint8_t k = 0;
      const char* q = p + 1;
      while (k < sizeof(name) - 1 && ((*q >= 'A' && *q <= 'Z') || (*q >= '0' && *q <= '9'))) {
        name[k++] = *q++;
      }
      if (k && *q == '}') {
        name[k] = 0;
        out(start, p - start);
        pageField(name);
        p = start = q + 1;
        continue;
      }
    }
    p++;
  }
  out(start, p - start);
  outFlush();
  server.sendContent("");                   // end of chunked reply
}

void handleRoot() {
  sendPage();
}

void handleSet() {
  if (server.hasArg("c")) {            // "rrggbb" or "#rrggbb"
    String c = server.arg("c");
    if (c.startsWith("#")) c.remove(0, 1);
    if (c.length() == 6) {
      uint32_t v = strtoul(c.c_str(), nullptr, 16);
      st.r = v >> 16;
      st.g = (v >> 8) & 0xFF;
      st.b = v & 0xFF;
      st.on   = 1;                     // picking a color turns the light on
      st.chOn = CH_ALL;                // ... with all three channels
    }
  }
  if (server.hasArg("r") || server.hasArg("g") || server.hasArg("b")) {   // 0-255 mix
    st.r    = argOr("r", st.r, 0, 255);
    st.g    = argOr("g", st.g, 0, 255);
    st.b    = argOr("b", st.b, 0, 255);
    st.on   = 1;
    st.chOn = CH_ALL;
  }
  if (server.hasArg("mx")) {           // mixer form: % levels and channel switches
    if (server.hasArg("rp")) st.r = fromPct(argOr("rp", 0, 0, 100));
    if (server.hasArg("gp")) st.g = fromPct(argOr("gp", 0, 0, 100));
    if (server.hasArg("bp")) st.b = fromPct(argOr("bp", 0, 0, 100));
    // an unchecked box sends nothing, so a missing switch means that channel is off
    st.chOn = (argOr("ro", 0, 0, 1) ? 1 : 0) | (argOr("go", 0, 0, 1) ? 2 : 0) |
              (argOr("bo", 0, 0, 1) ? 4 : 0);
    st.on   = 1;
  }
  st.bright = argOr("br", st.bright, 0, 100);
  st.on     = argOr("on", st.on, 0, 1);
  applyLeds();
  markDirty();
  Serial.printf("[%lus] color %02x%02x%02x, %u%%, %s, channels %c%c%c\n", millis() / 1000,
                st.r, st.g, st.b, st.bright, st.on ? "on" : "off",
                (st.chOn & 1) ? 'R' : '-', (st.chOn & 2) ? 'G' : '-', (st.chOn & 4) ? 'B' : '-');

  if (server.hasArg("x")) {            // live update from the page script
    server.send(204);
    return;
  }
  server.sendHeader("Location", "/");  // link or form: show the updated page
  server.send(303);
}

void handleSched() {
  st.schedEn = server.hasArg("en");    // unchecked box sends nothing
  int m = parseHHMM(server.arg("ton"));
  if (m >= 0) st.onMin = m;
  m = parseHHMM(server.arg("toff"));
  if (m >= 0) st.offMin = m;
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {   // p1/t1 ... p4/t4
    char n[4];
    snprintf(n, sizeof(n), "p%u", i + 1);
    st.preset[i].en = server.hasArg(n);
    n[0] = 't';
    m = parseHHMM(server.arg(n));
    if (m >= 0) st.preset[i].at = m;
  }
  markDirty();
  Serial.printf("Schedule %s: on %s, off %s\n", st.schedEn ? "enabled" : "disabled",
                hhmm(st.onMin).c_str(), hhmm(st.offMin).c_str());
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    if (st.preset[i].en) Serial.printf("  preset %u at %s\n", i + 1, hhmm(st.preset[i].at).c_str());
  }
  server.sendHeader("Location", "/");
  server.send(303);
}

void handlePreset() {
  long n = argOr("n", 0, 0, NUM_PRESETS);   // 1-4
  if (n >= 1) {
    if (server.hasArg("save")) {
      savePreset(n - 1);
      Serial.printf("Preset %ld saved\n", n);
    } else {
      usePreset(n - 1);
      Serial.printf("Preset %ld in use\n", n);
    }
  }
  server.sendHeader("Location", "/");
  server.send(303);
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

// For tracking down crashes: open http://192.168.4.1/info after the board restarts.
// "reset" tells what restarted it: "Exception/panic" / "... Watchdog" = a program
// fault, "Power On" / "Brownout" / "External pin" = the supply dipped or the reset
// pin was pulled (a wiring or power problem, not the code).
void handleInfo() {
  uint32_t freeHeap = ESP.getFreeHeap();
  uint32_t maxBlock = ESP.getMaxAllocHeap();
  char buf[400];
  snprintf(buf, sizeof(buf),
           "build %s %s\nuptime %lus\nfree heap %u bytes, largest block %u, fragmentation %u%%\n"
           "devices connected %u\nclock %s\nreset: %s\n",
           __DATE__, __TIME__, millis() / 1000, (unsigned)freeHeap, (unsigned)maxBlock,
           freeHeap ? (unsigned)(100 - maxBlock * 100 / freeHeap) : 0u,
           (unsigned)WiFi.softAPgetStationNum(),
           clockSet ? hhmm(clockNowMs() / 60000).c_str() : "not set",
           resetReason());
  server.sendHeader("Cache-Control", "no-store");
  server.send(200, "text/plain", buf);
}

void handleTime() {
  long sec = -1;
  if (server.hasArg("s")) {            // from the page script: seconds after midnight
    sec = argOr("s", -1, 0, 86399);
  } else {                             // from the form: "HH:MM"
    int m = parseHHMM(server.arg("t"));
    if (m >= 0) sec = m * 60L;
  }
  if (sec >= 0) setClock(sec);
  if (server.hasArg("x")) {
    server.send(204);
    return;
  }
  server.sendHeader("Location", "/");
  server.send(303);
}

// Log each request (WebServer already answers with "Connection: close")
void route(const char* uri, void (*fn)()) {
  server.on(uri, HTTP_GET, [fn]() {
    Serial.printf("[%lus] %s %s (free heap %u)\n", millis() / 1000,
                  server.client().remoteIP().toString().c_str(), server.uri().c_str(),
                  (unsigned)ESP.getFreeHeap());
    fn();
  });
}

// ---------- Setup / Loop ----------
void setup() {
  Serial.begin(115200);
  Serial.println();
  Serial.printf("RGB-Light ESP32-C3, build %s %s, reset: %s\n",
                __DATE__, __TIME__, resetReason());

  setupLeds();              // LEDs off while WiFi starts
  loadState();

  WiFi.persistent(false);
  WiFi.mode(WIFI_AP);
  WiFi.softAP(AP_SSID, AP_PASS);
  // Lower radio power: each transmit burst dips the 3.3 V rail, and LEDs fed
  // from the GPIO pins show that as flicker. 8.5 dBm still covers a room, and
  // many small C3 boards with a chip antenna work better at low power.
  WiFi.setTxPower(WIFI_POWER_8_5dBm);
  Serial.printf("AP \"%s\" up. Open http://%s\n", AP_SSID, WiFi.softAPIP().toString().c_str());

  // Log devices joining/leaving the access point
  WiFi.onEvent([](WiFiEvent_t, WiFiEventInfo_t) {
    Serial.printf("[%lus] device joined\n", millis() / 1000);
  }, ARDUINO_EVENT_WIFI_AP_STACONNECTED);
  WiFi.onEvent([](WiFiEvent_t, WiFiEventInfo_t) {
    Serial.printf("[%lus] device left\n", millis() / 1000);
  }, ARDUINO_EVENT_WIFI_AP_STADISCONNECTED);

  route("/", handleRoot);
  route("/state", sendState);
  route("/set", handleSet);
  route("/sched", handleSched);
  route("/time", handleTime);
  route("/preset", handlePreset);
  route("/info", handleInfo);
  server.onNotFound([]() {
    Serial.printf("[%lus] 404 %s%s\n", millis() / 1000, server.hostHeader().c_str(), server.uri().c_str());
    server.send(404, "text/plain", "Not found");
  });
  server.begin();

  applyLeds();              // restore saved color
}

void loop() {
  server.handleClient();
  checkSchedule();
  saveIfNeeded();
  delay(1);                 // let the idle task run (keeps the watchdog fed)
}
