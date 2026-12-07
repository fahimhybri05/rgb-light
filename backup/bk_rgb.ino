/*
  ESP8266 RGB Light - simple version
  ----------------------------------
  - WiFi Access Point: SSID "RGB-Light", password "12345678"
  - Open http://192.168.4.1 in a browser
  - PWM outputs: D7 = Red, D6 = Green, D5 = Blue
  - Color, brightness and on/off are saved and restored on power-up
  - The page works without JavaScript (links + form); where scripts run,
    the color picker and slider also update the LEDs live
  - Daily schedule: turn on at one time of day, off at another.
    The board clock is set from the phone/laptop: automatically when the page
    script runs, or by hand with "Set clock". It is lost on power loss, and the
    schedule waits until the clock is set again.

  HTTP API (all GET):
    /set?c=rrggbb&br=0-100&on=0|1   -> any subset; redirects back to the page
    /set?r=0-255&g=0-255&b=0-255    -> mix a color from the three channels
    /set?...&x=1                    -> same, but answers 204 (used by the page script)
    /sched?en=1&ton=HH:MM&toff=HH:MM -> save schedule (en missing = schedule off)
    /time?t=HH:MM  or  /time?s=seconds-after-midnight -> set the board clock
    /state                          -> JSON state

  Backups (open on their own in the Arduino IDE):
    backup/rgb-light-enhanced/  modes, timer, pin mapping, fades, captive portal
    backup/rgb-light-full/      earlier full version
    backup/rgb-light-simple/    earlier copy of this simple version

  Board: NodeMCU 1.0 / Wemos D1 mini, core esp8266 3.1.x
*/

#include <ESP8266WiFi.h>
#include <ESP8266WebServer.h>
#include <EEPROM.h>

const char* AP_SSID = "RGB-Light";
const char* AP_PASS = "12345678";   // at least 8 characters

const uint8_t PIN_R = D7;
const uint8_t PIN_G = D6;
const uint8_t PIN_B = D5;

// true = common-anode LED (pin LOW = LED on). Your LED tested as common-anode.
// The pins then run open-drain: they only pull down (on) or let go (off), so an
// LED whose common + is above 3.3 V (e.g. 5 V) turns fully off instead of
// glowing and flickering with the WiFi's supply ripple.
#define COMMON_ANODE true

struct State {
  uint8_t magic;
  uint8_t r, g, b;
  uint8_t bright;   // 0-100 %
  uint8_t on;       // 0/1
  uint8_t schedEn;  // 0/1 daily schedule
  uint16_t onMin;   // turn on at, minutes after midnight
  uint16_t offMin;  // turn off at, minutes after midnight
};

const uint8_t MAGIC    = 0x5B;
const uint8_t MAGIC_V1 = 0x5A;   // older layout without the schedule; upgraded on load
State st;
bool dirty = false;
uint32_t lastChange = 0;

// Board clock (time of day only). Set from the phone; lost on power loss.
bool     clockSet    = false;
uint32_t clockMs     = 0;   // ms after midnight at clockAnchor
uint32_t clockAnchor = 0;   // millis() when clockMs was taken

ESP8266WebServer server(80);

// Placeholders {C} {R} {G} {B} {BR} {ONCLS} {PWNEXT} {PWTXT} {SCHK} {SON} {SOFF}
// {CLOCK} {CLOCKV} are filled in by handleRoot().
// Everything works through plain links and forms; the script is only an extra,
// written in old-style JavaScript so older phone browsers can run it too.
// Self-contained (no fonts/images/CDN): the board's network has no internet.
const char PAGE[] PROGMEM = R"html(<!DOCTYPE html><html><head>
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
.tm{overflow:hidden;margin-bottom:14px}
.half{float:left;width:48%}
.half+.half{float:right}
.half label{display:block;margin-bottom:4px;font-size:12px;color:#7d879b}
input[type=time]{width:100%;padding:10px;font-size:17px;color:#e9ecf3;background:#0e1118;border:1px solid #262c3b;border-radius:10px}
.cl{overflow:hidden;margin-top:16px;padding-top:12px;border-top:1px solid #1f2533}
.foot{margin:10px 0 0;font-size:12px;color:#6b7487}
</style></head><body class="{ONCLS}">

<div class="top"><h1>RGB Light</h1><a class="pw" href="/set?on={PWNEXT}">{PWTXT}</a></div>

<div class="hero">
<div class="orb" id="pv" style="background:#{C};box-shadow:0 0 60px #{C}"></div>
<div class="hx" id="hx">#{C}</div>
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
<div class="row">Red <b id="mr">{R}</b></div>
<input class="r" type="range" name="r" min="0" max="255" value="{R}">
<div class="row">Green <b id="mg">{G}</b></div>
<input class="g" type="range" name="g" min="0" max="255" value="{G}">
<div class="row">Blue <b id="mb">{B}</b></div>
<input class="bl" type="range" name="b" min="0" max="255" value="{B}">
<button class="btn" type="submit">Apply mix</button>
</form>
</div>

<div class="card">
<p class="t">Presets</p>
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
var f=$('f'),m=$('m'),busy=false,pend=null;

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
}
function col(){
  paint(f.c.value);$('bv').innerHTML=f.br.value;
  go('/set?x=1&c='+f.c.value.substr(1)+'&br='+f.br.value);
}
function mix(){
  $('mr').innerHTML=m.r.value;$('mg').innerHTML=m.g.value;$('mb').innerHTML=m.b.value;
  paint('#'+h2(m.r.value)+h2(m.g.value)+h2(m.b.value));
  go('/set?x=1&r='+m.r.value+'&g='+m.g.value+'&b='+m.b.value);
}
var ev=['oninput','onchange'],i;
for(i=0;i<2;i++){f.c[ev[i]]=col;f.br[ev[i]]=col;m.r[ev[i]]=mix;m.g[ev[i]]=mix;m.b[ev[i]]=mix;}

// Give the board this device's time of day
var d=new Date(),y=new XMLHttpRequest();
y.open('GET','/time?x=1&s='+(d.getHours()*3600+d.getMinutes()*60+d.getSeconds()),true);y.send();
$('clk').innerHTML=$('tf').t.value=p2(d.getHours())+':'+p2(d.getMinutes());
</script>
</body></html>
)html";

// ---------- LEDs ----------
void writePin(uint8_t pin, uint8_t v) {
#if COMMON_ANODE
  analogWriteMode(pin, 255 - v, true);   // open-drain: 255 = released = LED off
#else
  analogWrite(pin, v);
#endif
}

void applyLeds() {
  uint16_t k = st.on ? st.bright : 0;   // 0-100
  writePin(PIN_R, st.r * k / 100);
  writePin(PIN_G, st.g * k / 100);
  writePin(PIN_B, st.b * k / 100);
}

// ---------- Saved state ----------
void loadState() {
  EEPROM.begin(sizeof(State));
  EEPROM.get(0, st);
  if (st.magic == MAGIC_V1) {      // keep the saved color, add a schedule (off)
    st.magic   = MAGIC;
    st.schedEn = 0;
    st.onMin   = 18 * 60;
    st.offMin  = 23 * 60;
  }
  if (st.magic != MAGIC || st.bright > 100 || st.on > 1 || st.schedEn > 1 ||
      st.onMin >= 1440 || st.offMin >= 1440) {
    st = {MAGIC, 255, 255, 255, 100, 1, 0, 18 * 60, 23 * 60};
  }
}

void markDirty() {
  dirty = true;
  lastChange = millis();
}

// Save 1 s after the last change, so dragging a slider doesn't wear out flash
void saveIfNeeded() {
  if (dirty && millis() - lastChange > 1000) {
    EEPROM.put(0, st);
    EEPROM.commit();
    dirty = false;
    Serial.println("Saved");
  }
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
  if (!st.schedEn) return;
  if (now == st.onMin && !st.on) {
    st.on = 1;
    applyLeds();
    markDirty();
    Serial.printf("Schedule: on at %s\n", hhmm(now).c_str());
  }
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

void sendState() {
  char buf[64];
  snprintf(buf, sizeof(buf), "{\"r\":%u,\"g\":%u,\"b\":%u,\"br\":%u,\"on\":%u}",
           st.r, st.g, st.b, st.bright, st.on);
  server.send(200, "application/json", buf);
}

// Page with the current color, brightness and on/off filled in
void handleRoot() {
  char hex[7];
  snprintf(hex, sizeof(hex), "%02x%02x%02x", st.r, st.g, st.b);
  String page = FPSTR(PAGE);
  page.replace("{C}", hex);
  page.replace("{R}", String(st.r));
  page.replace("{G}", String(st.g));
  page.replace("{B}", String(st.b));
  page.replace("{BR}", String(st.bright));
  page.replace("{ONCLS}", st.on ? "on" : "off");
  page.replace("{PWNEXT}", st.on ? "0" : "1");
  page.replace("{PWTXT}", st.on ? "ON" : "OFF");
  page.replace("{SCHK}", st.schedEn ? " checked" : "");
  page.replace("{SON}", hhmm(st.onMin));
  page.replace("{SOFF}", hhmm(st.offMin));
  String clock = clockSet ? hhmm(clockNowMs() / 60000) : "";
  page.replace("{CLOCK}", clockSet ? clock : "not set");
  page.replace("{CLOCKV}", clock);
  server.sendHeader("Cache-Control", "no-store");
  server.send(200, "text/html", page);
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
      st.on = 1;                       // picking a color turns the light on
    }
  }
  if (server.hasArg("r") || server.hasArg("g") || server.hasArg("b")) {   // mixer
    st.r  = argOr("r", st.r, 0, 255);
    st.g  = argOr("g", st.g, 0, 255);
    st.b  = argOr("b", st.b, 0, 255);
    st.on = 1;
  }
  st.bright = argOr("br", st.bright, 0, 100);
  st.on     = argOr("on", st.on, 0, 1);
  applyLeds();
  markDirty();
  Serial.printf("[%lus] color %02x%02x%02x, %u%%, %s\n", millis() / 1000,
                st.r, st.g, st.b, st.bright, st.on ? "on" : "off");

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
  markDirty();
  Serial.printf("Schedule %s: on %s, off %s\n", st.schedEn ? "enabled" : "disabled",
                hhmm(st.onMin).c_str(), hhmm(st.offMin).c_str());
  server.sendHeader("Location", "/");
  server.send(303);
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

// Keep-alive off: the core advertises a far longer keep-alive than it honors,
// so browsers would reuse connections the board already closed.
void route(const char* uri, void (*fn)()) {
  server.on(uri, HTTP_GET, [fn]() {
    server.keepAlive(false);
    Serial.printf("[%lus] %s %s\n", millis() / 1000, server.client().remoteIP().toString().c_str(),
                  server.uri().c_str());
    fn();
  });
}

// Log devices joining/leaving the access point (handlers must stay alive)
WiFiEventHandler onJoin, onLeave;

// ---------- Setup / Loop ----------
void setup() {
  Serial.begin(115200);
  Serial.println();
  Serial.printf("RGB-Light simple, build %s %s, reset reason: %s\n",
                __DATE__, __TIME__, ESP.getResetReason().c_str());

  analogWriteRange(255);
  loadState();
  bool on = st.on;
  st.on = 0;
  applyLeds();              // LEDs off while WiFi starts
  st.on = on;

  WiFi.persistent(false);
  WiFi.mode(WIFI_AP);
  // Lower radio power: each transmit burst dips the 3.3 V rail, and LEDs fed
  // from the GPIO pins show that as flicker. 10 dBm still covers a room.
  WiFi.setOutputPower(10.0f);
  WiFi.softAP(AP_SSID, AP_PASS);
  Serial.printf("AP \"%s\" up. Open http://%s\n", AP_SSID, WiFi.softAPIP().toString().c_str());
  onJoin = WiFi.onSoftAPModeStationConnected([](const WiFiEventSoftAPModeStationConnected&) {
    Serial.printf("[%lus] device joined\n", millis() / 1000);
  });
  onLeave = WiFi.onSoftAPModeStationDisconnected([](const WiFiEventSoftAPModeStationDisconnected&) {
    Serial.printf("[%lus] device left\n", millis() / 1000);
  });

  // Wait until each reply is acknowledged before the server closes the connection.
  // By default writes are only queued; closing then can abort the connection (RST)
  // with the page still in flight.
  WiFiClient::setDefaultSync(true);
  WiFiClient::setDefaultNoDelay(true);

  route("/", handleRoot);
  route("/state", sendState);
  route("/set", handleSet);
  route("/sched", handleSched);
  route("/time", handleTime);
  server.onNotFound([]() {
    server.keepAlive(false);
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
}
