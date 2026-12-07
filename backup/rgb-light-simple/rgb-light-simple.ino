/*
  ESP8266 RGB Light - simple version
  ----------------------------------
  - WiFi Access Point: SSID "RGB-Light", password "12345678"
  - Open http://192.168.4.1 in a browser
  - PWM outputs: D5 = Red, D6 = Green, D7 = Blue
  - Color, brightness and on/off are saved and restored on power-up

  Full-featured version (modes, pin mapping, fades, captive portal):
  backup/rgb-light-full/rgb-light-full.ino

  Board: NodeMCU 1.0 / Wemos D1 mini, core esp8266 3.1.x
*/

#include <ESP8266WiFi.h>
#include <ESP8266WebServer.h>
#include <EEPROM.h>

const char* AP_SSID = "RGB-Light";
const char* AP_PASS = "12345678";   // at least 8 characters

const uint8_t PIN_R = D5;
const uint8_t PIN_G = D6;
const uint8_t PIN_B = D7;

// Set to true if your LED is common-anode (pin LOW = LED on)
#define COMMON_ANODE false

struct State {
  uint8_t magic;
  uint8_t r, g, b;
  uint8_t bright;   // 0-100 %
  uint8_t on;       // 0/1
};

const uint8_t MAGIC = 0x5A;
State st;
bool dirty = false;
uint32_t lastChange = 0;

ESP8266WebServer server(80);

const char PAGE[] PROGMEM = R"html(<!DOCTYPE html><html><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="icon" href="data:,">
<title>RGB Light</title>
<style>
body{font-family:system-ui,sans-serif;background:#111;color:#eee;max-width:360px;margin:auto;padding:24px}
input[type=color]{width:100%;height:80px;border:none;background:none;padding:0}
input[type=range]{width:100%}
button{width:100%;padding:14px;margin-top:16px;font-size:16px;border:none;border-radius:10px;background:#333;color:#eee}
button.on{background:#4f8cff}
</style></head><body>
<h2>RGB Light</h2>
<input type="color" id="c" value="#ffffff">
<p>Brightness <span id="bv"></span>%</p>
<input type="range" id="br" min="0" max="100">
<button id="pw">ON</button>
<script>
const $=id=>document.getElementById(id);
let S={r:255,g:255,b:255,br:100,on:1},busy=false,again=false;

// One request at a time; if more changes come in meanwhile, send the latest once done
function send(){
  if(busy){again=true;return;}
  busy=true;again=false;
  fetch(`/set?r=${S.r}&g=${S.g}&b=${S.b}&br=${S.br}&on=${S.on}`)
    .catch(()=>{}).finally(()=>{busy=false;if(again)send();});
}

function show(){
  $('c').value='#'+[S.r,S.g,S.b].map(v=>v.toString(16).padStart(2,'0')).join('');
  $('br').value=S.br;$('bv').textContent=S.br;
  $('pw').textContent=S.on?'ON':'OFF';$('pw').className=S.on?'on':'';
}

$('c').oninput=e=>{const h=e.target.value;
  S.r=parseInt(h.substr(1,2),16);S.g=parseInt(h.substr(3,2),16);S.b=parseInt(h.substr(5,2),16);
  S.on=1;show();send();};
$('br').oninput=e=>{S.br=+e.target.value;show();send();};
$('pw').onclick=()=>{S.on=S.on?0:1;show();send();};

fetch('/state').then(r=>r.json()).then(j=>{S=j;show();}).catch(show);
</script></body></html>
)html";

// ---------- LEDs ----------
void writePin(uint8_t pin, uint8_t v) {
#if COMMON_ANODE
  v = 255 - v;
#endif
  analogWrite(pin, v);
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
  if (st.magic != MAGIC || st.bright > 100 || st.on > 1) {
    st = {MAGIC, 255, 255, 255, 100, 1};
  }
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

void handleRoot() {
  server.send_P(200, "text/html", PAGE);
}

void handleSet() {
  st.r      = argOr("r", st.r, 0, 255);
  st.g      = argOr("g", st.g, 0, 255);
  st.b      = argOr("b", st.b, 0, 255);
  st.bright = argOr("br", st.bright, 0, 100);
  st.on     = argOr("on", st.on, 0, 1);
  applyLeds();
  dirty = true;
  lastChange = millis();
  sendState();
}

// Keep-alive off: the core advertises a far longer keep-alive than it honors,
// and Chrome then fails with ERR_TOO_MANY_RETRIES.
void route(const char* uri, void (*fn)()) {
  server.on(uri, HTTP_GET, [fn]() {
    server.keepAlive(false);
    fn();
  });
}

// ---------- Setup / Loop ----------
void setup() {
  Serial.begin(115200);
  Serial.println();
  Serial.printf("RGB-Light simple, build %s %s, reset reason: %s\n",
                __DATE__, __TIME__, ESP.getResetReason().c_str());

  analogWriteRange(255);
  pinMode(PIN_R, OUTPUT);
  pinMode(PIN_G, OUTPUT);
  pinMode(PIN_B, OUTPUT);
  loadState();
  bool on = st.on;
  st.on = 0;
  applyLeds();              // LEDs off while WiFi starts
  st.on = on;

  WiFi.persistent(false);
  WiFi.mode(WIFI_AP);
  WiFi.softAP(AP_SSID, AP_PASS);
  Serial.printf("AP \"%s\" up. Open http://%s\n", AP_SSID, WiFi.softAPIP().toString().c_str());

  // Wait until each reply is acknowledged before the server closes the connection.
  // By default writes are only queued; closing then can abort the connection (RST)
  // with the page still in flight, and Chrome fails with ERR_TOO_MANY_RETRIES.
  WiFiClient::setDefaultSync(true);
  WiFiClient::setDefaultNoDelay(true);

  route("/", handleRoot);
  route("/state", sendState);
  route("/set", handleSet);
  server.onNotFound([]() {
    server.keepAlive(false);
    server.send(404, "text/plain", "Not found");
  });
  server.begin();

  applyLeds();              // restore saved color
}

void loop() {
  server.handleClient();
  saveIfNeeded();
}
