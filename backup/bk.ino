/*
  ESP8266 RGB Light - simple version
  ----------------------------------
  - WiFi Access Point: SSID "RGB-Light", password "12345678"
  - Open http://192.168.4.1 in a browser
  - PWM outputs: D7 = Red, D6 = Green, D5 = Blue
  - Color, brightness and on/off are saved and restored on power-up
  - The page works without JavaScript (links + form); where scripts run,
    the color picker and slider also update the LEDs live

  HTTP API (all GET):
    /set?c=rrggbb&br=0-100&on=0|1   -> any subset; redirects back to the page
    /set?...&x=1                    -> same, but answers 204 (used by the page script)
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
    uint8_t bright; // 0-100 %
    uint8_t on;     // 0/1
};

const uint8_t MAGIC = 0x5A;
State st;
bool dirty = false;
uint32_t lastChange = 0;

ESP8266WebServer server(80);

// Placeholders {C} {BR} {PWNEXT} {PWTXT} {PWCLS} are filled in by handleRoot().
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
</style></head><body>
<h2>RGB Light</h2>
<form id="f" action="/set" method="get">
<input type="color" name="c" value="#{C}">
<p>Brightness <span id="bv">{BR}</span> %</p>
<input type="range" name="br" min="0" max="100" value="{BR}">
<button class="b" type="submit">Apply</button>
</form>
<div class="sw">
<a href="/set?c=ff0000" style="background:#f00"></a><a href="/set?c=00ff00" style="background:#0f0"></a>
<a href="/set?c=0000ff" style="background:#00f"></a><a href="/set?c=ffffff" style="background:#fff"></a>
<a href="/set?c=ffff00" style="background:#ff0"></a><a href="/set?c=00ffff" style="background:#0ff"></a>
<a href="/set?c=ff00ff" style="background:#f0f"></a><a href="/set?c=ff6000" style="background:#f60"></a>
</div>
<a class="b uv" href="/set?c=6a00ff">UV</a>
<a class="b{PWCLS}" href="/set?on={PWNEXT}">{PWTXT}</a>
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
    if (st.magic != MAGIC || st.bright > 100 || st.on > 1)
    {
        st = {MAGIC, 255, 255, 255, 100, 1};
    }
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
    page.replace("{BR}", String(st.bright));
    page.replace("{PWNEXT}", st.on ? "0" : "1");
    page.replace("{PWTXT}", st.on ? "Turn OFF" : "Turn ON");
    page.replace("{PWCLS}", st.on ? " off" : "");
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
    st.bright = argOr("br", st.bright, 0, 100);
    st.on = argOr("on", st.on, 0, 1);
    applyLeds();
    dirty = true;
    lastChange = millis();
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
    saveIfNeeded();
}
