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

const char *AP_SSID = "RGB-Light";
const char *AP_PASS = "12345678"; // at least 8 characters

const uint8_t PIN_R = D7;
const uint8_t PIN_G = D6;
const uint8_t PIN_B = D5;

// true = common-anode LED (pin LOW = LED on). Your LED tested as common-anode.
// The pins then run open-drain: they only pull down (on) or let go (off), so an
// LED whose common + is above 3.3 V (e.g. 5 V) turns fully off instead of
// glowing and flickering with the WiFi's supply ripple.
#define COMMON_ANODE true

struct State
{
    uint8_t magic;
    uint8_t r, g, b;
    uint8_t bright;  // 0-100 %
    uint8_t on;      // 0/1
    uint8_t schedEn; // 0/1 daily schedule
    uint16_t onMin;  // turn on at, minutes after midnight
    uint16_t offMin; // turn off at, minutes after midnight
};

const uint8_t MAGIC = 0x5B;
const uint8_t MAGIC_V1 = 0x5A; // older layout without the schedule; upgraded on load
State st;
bool dirty = false;
uint32_t lastChange = 0;

// Board clock (time of day only). Set from the phone; lost on power loss.
bool clockSet = false;
uint32_t clockMs = 0;     // ms after midnight at clockAnchor
uint32_t clockAnchor = 0; // millis() when clockMs was taken

ESP8266WebServer server(80);

// Placeholders {C} {R} {G} {B} {BR} {PWNEXT} {PWTXT} {PWCLS} {SCHK} {SON} {SOFF}
// {CLOCK} {CLOCKV} are filled in by handleRoot().
// Everything works through plain links and the form; the script is only an extra,
// written in old-style JavaScript so older phone browsers can run it too.
const char PAGE[] PROGMEM = R"html(<!DOCTYPE html><html><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="icon" href="data:,">
<title>RGB Light</title>
<style>
body{font-family:sans-serif;background:#111;color:#eee;max-width:360px;margin:0 auto;padding:20px}
input[type=color]{width:100%;height:70px;border:0;padding:0;background:none}
input[type=range]{width:100%}
.b{display:block;box-sizing:border-box;width:100%;padding:14px;margin-top:14px;font-size:16px;border:0;border-radius:10px;background:#4f8cff;color:#fff;text-align:center;text-decoration:none}
.b.off{background:#333}
.b.uv{background:#6a00ff}
.sw{overflow:hidden;margin-top:14px}
.sw a{float:left;width:23%;height:44px;margin:1%;border-radius:8px}
h3{margin:28px 0 8px}
.pv{height:50px;border-radius:10px;border:1px solid #444}
input[name=r]{accent-color:#f44}input[name=g]{accent-color:#4d4}input[name=b]{accent-color:#48f}
input[type=time]{font-size:18px;padding:6px;background:#222;color:#eee;border:1px solid #444;border-radius:6px}
.h{font-size:12px;color:#999}
</style></head><body>
<h2>RGB Light</h2>
<form id="f" action="/set" method="get">
<input type="color" name="c" value="#{C}">
<p>Brightness <span id="bv">{BR}</span> %</p>
<input type="range" name="br" min="0" max="100" value="{BR}">
<button class="b" type="submit">Apply</button>
</form>

<h3>Mix colors</h3>
<div class="pv" id="pv" style="background:#{C}"></div>
<form id="m" action="/set" method="get">
<p>Red <span id="mr">{R}</span></p><input type="range" name="r" min="0" max="255" value="{R}">
<p>Green <span id="mg">{G}</span></p><input type="range" name="g" min="0" max="255" value="{G}">
<p>Blue <span id="mb">{B}</span></p><input type="range" name="b" min="0" max="255" value="{B}">
<button class="b" type="submit">Apply mix</button>
</form>

<div class="sw">
<a href="/set?c=ff0000" style="background:#f00"></a><a href="/set?c=00ff00" style="background:#0f0"></a>
<a href="/set?c=0000ff" style="background:#00f"></a><a href="/set?c=ffffff" style="background:#fff"></a>
<a href="/set?c=ffff00" style="background:#ff0"></a><a href="/set?c=00ffff" style="background:#0ff"></a>
<a href="/set?c=ff00ff" style="background:#f0f"></a><a href="/set?c=ff6000" style="background:#f60"></a>
</div>
<a class="b uv" href="/set?c=6a00ff">UV</a>
<a class="b{PWCLS}" href="/set?on={PWNEXT}">{PWTXT}</a>

<h3>Schedule</h3>
<form action="/sched" method="get">
<p><label><input type="checkbox" name="en" value="1"{SCHK}> Turn on and off every day</label></p>
<p>On at <input type="time" name="ton" value="{SON}"></p>
<p>Off at <input type="time" name="toff" value="{SOFF}"></p>
<button class="b" type="submit">Save schedule</button>
</form>
<p>Board clock: <b id="clk">{CLOCK}</b></p>
<form id="tf" action="/time" method="get">
<input type="time" name="t" value="{CLOCKV}">
<button class="b off" type="submit">Set clock</button>
</form>
<p class="h">The clock is taken from this phone each time the page opens (if the browser runs scripts). Otherwise enter the current time and tap Set clock. After a power cut the clock is lost and the schedule waits until it is set again.</p>
<script>
var f=document.getElementById('f'),busy=false,again=false;
function send(){
  if(busy){again=true;return;}
  busy=true;again=false;
  var x=new XMLHttpRequest();
  x.onreadystatechange=function(){if(x.readyState==4){busy=false;if(again)send();}};
  x.open('GET','/set?x=1&c='+f.c.value.substr(1)+'&br='+f.br.value,true);
  x.send();
  document.getElementById('bv').innerHTML=f.br.value;
}
f.c.oninput=send;f.c.onchange=send;f.br.oninput=send;f.br.onchange=send;

// Mixer: live update of LEDs, numbers and preview while dragging
var m=document.getElementById('m'),mBusy=false,mAgain=false;
function mix(){
  document.getElementById('mr').innerHTML=m.r.value;
  document.getElementById('mg').innerHTML=m.g.value;
  document.getElementById('mb').innerHTML=m.b.value;
  document.getElementById('pv').style.background='rgb('+m.r.value+','+m.g.value+','+m.b.value+')';
  if(mBusy){mAgain=true;return;}
  mBusy=true;mAgain=false;
  var x=new XMLHttpRequest();
  x.onreadystatechange=function(){if(x.readyState==4){mBusy=false;if(mAgain)mix();}};
  x.open('GET','/set?x=1&r='+m.r.value+'&g='+m.g.value+'&b='+m.b.value,true);
  x.send();
}
m.r.oninput=mix;m.r.onchange=mix;m.g.oninput=mix;m.g.onchange=mix;m.b.oninput=mix;m.b.onchange=mix;

// Give the board this device's time of day
function p2(n){return (n<10?'0':'')+n;}
var d=new Date(),y=new XMLHttpRequest();
y.open('GET','/time?x=1&s='+(d.getHours()*3600+d.getMinutes()*60+d.getSeconds()),true);
y.send();
document.getElementById('clk').innerHTML=p2(d.getHours())+':'+p2(d.getMinutes());
document.getElementById('tf').t.value=p2(d.getHours())+':'+p2(d.getMinutes());
</script>
</body></html>
)html";

// ---------- LEDs ----------
void writePin(uint8_t pin, uint8_t v)
{
#if COMMON_ANODE
    analogWriteMode(pin, 255 - v, true); // open-drain: 255 = released = LED off
#else
    analogWrite(pin, v);
#endif
}

void applyLeds()
{
    uint16_t k = st.on ? st.bright : 0; // 0-100
    writePin(PIN_R, st.r * k / 100);
    writePin(PIN_G, st.g * k / 100);
    writePin(PIN_B, st.b * k / 100);
}

// ---------- Saved state ----------
void loadState()
{
    EEPROM.begin(sizeof(State));
    EEPROM.get(0, st);
    if (st.magic == MAGIC_V1)
    { // keep the saved color, add a schedule (off)
        st.magic = MAGIC;
        st.schedEn = 0;
        st.onMin = 18 * 60;
        st.offMin = 23 * 60;
    }
    if (st.magic != MAGIC || st.bright > 100 || st.on > 1 || st.schedEn > 1 ||
        st.onMin >= 1440 || st.offMin >= 1440)
    {
        st = {MAGIC, 255, 255, 255, 100, 1, 0, 18 * 60, 23 * 60};
    }
}

void markDirty()
{
    dirty = true;
    lastChange = millis();
}

// Save 1 s after the last change, so dragging a slider doesn't wear out flash
void saveIfNeeded()
{
    if (dirty && millis() - lastChange > 1000)
    {
        EEPROM.put(0, st);
        EEPROM.commit();
        dirty = false;
        Serial.println("Saved");
    }
}

// ---------- Clock / schedule ----------
// Re-anchored on every call (several times a second), so millis() wrapping never matters
uint32_t clockNowMs()
{
    uint32_t m = millis();
    clockMs = (clockMs + (m - clockAnchor)) % 86400000UL;
    clockAnchor = m;
    return clockMs;
}

void setClock(uint32_t secOfDay)
{
    clockMs = secOfDay % 86400UL * 1000UL;
    clockAnchor = millis();
    clockSet = true;
    Serial.printf("Clock set to %02u:%02u:%02u\n", (unsigned)(secOfDay / 3600),
                  (unsigned)(secOfDay / 60 % 60), (unsigned)(secOfDay % 60));
}

// "HH:MM" or "HH:MM:SS" -> minutes after midnight, -1 if invalid
int parseHHMM(const String &s)
{
    int c = s.indexOf(':');
    if (c < 1)
        return -1;
    int h = s.substring(0, c).toInt();
    int m = s.substring(c + 1, c + 3).toInt();
    if (h < 0 || h > 23 || m < 0 || m > 59)
        return -1;
    return h * 60 + m;
}

String hhmm(uint16_t minutes)
{
    char buf[8];
    snprintf(buf, sizeof(buf), "%02u:%02u", minutes / 60, minutes % 60);
    return buf;
}

// Switch on/off when the clock reaches the set minutes. Only acts at that moment,
// so turning the light on or off by hand in between is kept.
void checkSchedule()
{
    static int lastMin = -1;
    if (!clockSet)
        return;
    int now = clockNowMs() / 60000;
    if (now == lastMin)
        return;
    lastMin = now;
    if (!st.schedEn)
        return;
    if (now == st.onMin && !st.on)
    {
        st.on = 1;
        applyLeds();
        markDirty();
        Serial.printf("Schedule: on at %s\n", hhmm(now).c_str());
    }
    if (now == st.offMin && st.on)
    {
        st.on = 0;
        applyLeds();
        markDirty();
        Serial.printf("Schedule: off at %s\n", hhmm(now).c_str());
    }
}

// ---------- Web ----------
long argOr(const char *name, long def, long lo, long hi)
{
    if (!server.hasArg(name))
        return def;
    return constrain(server.arg(name).toInt(), lo, hi);
}

void sendState()
{
    char buf[64];
    snprintf(buf, sizeof(buf), "{\"r\":%u,\"g\":%u,\"b\":%u,\"br\":%u,\"on\":%u}",
             st.r, st.g, st.b, st.bright, st.on);
    server.send(200, "application/json", buf);
}

// Page with the current color, brightness and on/off filled in
void handleRoot()
{
    char hex[7];
    snprintf(hex, sizeof(hex), "%02x%02x%02x", st.r, st.g, st.b);
    String page = FPSTR(PAGE);
    page.replace("{C}", hex);
    page.replace("{R}", String(st.r));
    page.replace("{G}", String(st.g));
    page.replace("{B}", String(st.b));
    page.replace("{BR}", String(st.bright));
    page.replace("{PWNEXT}", st.on ? "0" : "1");
    page.replace("{PWTXT}", st.on ? "Turn OFF" : "Turn ON");
    page.replace("{PWCLS}", st.on ? " off" : "");
    page.replace("{SCHK}", st.schedEn ? " checked" : "");
    page.replace("{SON}", hhmm(st.onMin));
    page.replace("{SOFF}", hhmm(st.offMin));
    String clock = clockSet ? hhmm(clockNowMs() / 60000) : "";
    page.replace("{CLOCK}", clockSet ? clock : "not set");
    page.replace("{CLOCKV}", clock);
    server.sendHeader("Cache-Control", "no-store");
    server.send(200, "text/html", page);
}

void handleSet()
{
    if (server.hasArg("c"))
    { // "rrggbb" or "#rrggbb"
        String c = server.arg("c");
        if (c.startsWith("#"))
            c.remove(0, 1);
        if (c.length() == 6)
        {
            uint32_t v = strtoul(c.c_str(), nullptr, 16);
            st.r = v >> 16;
            st.g = (v >> 8) & 0xFF;
            st.b = v & 0xFF;
            st.on = 1; // picking a color turns the light on
        }
    }
    if (server.hasArg("r") || server.hasArg("g") || server.hasArg("b"))
    { // mixer
        st.r = argOr("r", st.r, 0, 255);
        st.g = argOr("g", st.g, 0, 255);
        st.b = argOr("b", st.b, 0, 255);
        st.on = 1;
    }
    st.bright = argOr("br", st.bright, 0, 100);
    st.on = argOr("on", st.on, 0, 1);
    applyLeds();
    markDirty();
    Serial.printf("[%lus] color %02x%02x%02x, %u%%, %s\n", millis() / 1000,
                  st.r, st.g, st.b, st.bright, st.on ? "on" : "off");

    if (server.hasArg("x"))
    { // live update from the page script
        server.send(204);
        return;
    }
    server.sendHeader("Location", "/"); // link or form: show the updated page
    server.send(303);
}

void handleSched()
{
    st.schedEn = server.hasArg("en"); // unchecked box sends nothing
    int m = parseHHMM(server.arg("ton"));
    if (m >= 0)
        st.onMin = m;
    m = parseHHMM(server.arg("toff"));
    if (m >= 0)
        st.offMin = m;
    markDirty();
    Serial.printf("Schedule %s: on %s, off %s\n", st.schedEn ? "enabled" : "disabled",
                  hhmm(st.onMin).c_str(), hhmm(st.offMin).c_str());
    server.sendHeader("Location", "/");
    server.send(303);
}

void handleTime()
{
    long sec = -1;
    if (server.hasArg("s"))
    { // from the page script: seconds after midnight
        sec = argOr("s", -1, 0, 86399);
    }
    else
    { // from the form: "HH:MM"
        int m = parseHHMM(server.arg("t"));
        if (m >= 0)
            sec = m * 60L;
    }
    if (sec >= 0)
        setClock(sec);
    if (server.hasArg("x"))
    {
        server.send(204);
        return;
    }
    server.sendHeader("Location", "/");
    server.send(303);
}

// Keep-alive off: the core advertises a far longer keep-alive than it honors,
// so browsers would reuse connections the board already closed.
void route(const char *uri, void (*fn)())
{
    server.on(uri, HTTP_GET, [fn]()
              {
    server.keepAlive(false);
    Serial.printf("[%lus] %s %s\n", millis() / 1000, server.client().remoteIP().toString().c_str(),
                  server.uri().c_str());
    fn(); });
}

// Log devices joining/leaving the access point (handlers must stay alive)
WiFiEventHandler onJoin, onLeave;

// ---------- Setup / Loop ----------
void setup()
{
    Serial.begin(115200);
    Serial.println();
    Serial.printf("RGB-Light simple, build %s %s, reset reason: %s\n",
                  __DATE__, __TIME__, ESP.getResetReason().c_str());

    analogWriteRange(255);
    loadState();
    bool on = st.on;
    st.on = 0;
    applyLeds(); // LEDs off while WiFi starts
    st.on = on;

    WiFi.persistent(false);
    WiFi.mode(WIFI_AP);
    // Lower radio power: each transmit burst dips the 3.3 V rail, and LEDs fed
    // from the GPIO pins show that as flicker. 10 dBm still covers a room.
    WiFi.setOutputPower(10.0f);
    WiFi.softAP(AP_SSID, AP_PASS);
    Serial.printf("AP \"%s\" up. Open http://%s\n", AP_SSID, WiFi.softAPIP().toString().c_str());
    onJoin = WiFi.onSoftAPModeStationConnected([](const WiFiEventSoftAPModeStationConnected &)
                                               { Serial.printf("[%lus] device joined\n", millis() / 1000); });
    onLeave = WiFi.onSoftAPModeStationDisconnected([](const WiFiEventSoftAPModeStationDisconnected &)
                                                   { Serial.printf("[%lus] device left\n", millis() / 1000); });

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
    server.onNotFound([]()
                      {
    server.keepAlive(false);
    Serial.printf("[%lus] 404 %s%s\n", millis() / 1000, server.hostHeader().c_str(), server.uri().c_str());
    server.send(404, "text/plain", "Not found"); });
    server.begin();

    applyLeds(); // restore saved color
}

void loop()
{
    server.handleClient();
    checkSchedule();
    saveIfNeeded();
}
