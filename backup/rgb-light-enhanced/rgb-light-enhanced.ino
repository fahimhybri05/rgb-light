/*
  ESP8266 RGB Light Controller
  ----------------------------
  - Always runs its own WiFi Access Point
      SSID: RGB-Light
      Pass: 12345678
  - Open http://192.168.4.1 (captive portal usually pops up automatically)
  - PWM outputs (default): D5 = Red, D6 = Green, D7 = Blue
    Pin mapping, LED type (common anode/cathode) and pin test on the web page
  - Modes: Solid, Rainbow, Breathe, Cycle, Candle
  - Auto-off timer (15 min - 2 h)
  - 10-bit PWM with gamma correction, smooth fades, soft start at power-up
  - Last setting and pin mapping are saved to flash and restored on power-up
  - Factory reset: hold the board's FLASH button for 5 s

  Board: NodeMCU 1.0 / Wemos D1 mini (any ESP8266 board with D5-D7 labels)
  Core:  esp8266 3.1.x

  HTTP API (all GET):
    /state                                   -> JSON state
    /set?r=&g=&b=&br=&mode=&speed=&on=&timer= -> any subset, returns JSON state
                                                (timer = minutes until off, 0 = cancel)
    /pins?r=14&g=12&b=13&anode=0             -> any subset, returns JSON state
    /test?pin=14                             -> light one pin alone for 3 s
    /info                                    -> JSON: build, uptime, heap, clients, reset reason

  Backups (open on their own in the Arduino IDE):
    backup/rgb-light-full/    previous full version
    backup/rgb-light-simple/  minimal version: color, brightness, on/off
*/

#include <ESP8266WiFi.h>
#include <ESP8266WebServer.h>
#include <DNSServer.h>
#include <EEPROM.h>

// ================= Config =================
const char*   AP_SSID    = "RGB-Light";
const char*   AP_PASS    = "12345678";   // at least 8 characters
const uint8_t AP_CHANNEL = 6;            // 1, 6 or 11
const float   AP_TX_DBM  = 17.0f;        // max 20.5; lower = smaller current spikes

// Default pin mapping (changeable from the web page, saved to flash)
#define DEFAULT_PIN_R D5   // GPIO14
#define DEFAULT_PIN_G D6   // GPIO12
#define DEFAULT_PIN_B D7   // GPIO13

// Pins the web page may assign/test. D3, D4, D8 left out: they decide boot mode.
const uint8_t AVAIL_PINS[] = {D1, D2, D5, D6, D7};

// Default LED type: true = common-anode (pin LOW = LED on). Changeable on the web page.
#define DEFAULT_COMMON_ANODE false

const uint16_t PWM_FREQ      = 1000;   // Hz
const uint16_t PWM_MAX       = 1023;   // 10-bit: smoother low end than 8-bit
const float    GAMMA         = 2.2f;   // perceptual brightness; 1.0 = linear

const uint16_t FRAME_MS      = 20;     // effect update rate (50 fps)
const uint16_t FADE_MS       = 250;    // color change fade time
const uint16_t BOOT_FADE_MS  = 1500;   // soft start after power-up
const uint16_t TEST_MS       = 3000;   // how long a pin test stays lit
const uint16_t SAVE_DELAY_MS = 1000;   // save to flash 1 s after the last change (slider released)
const uint16_t MAX_TIMER_MIN = 720;    // longest auto-off timer

// FLASH button on NodeMCU / D1 mini (GPIO0). Hold this long to reset all settings.
const uint8_t  RESET_BTN     = 0;
const uint16_t RESET_HOLD_MS = 5000;

#define DEBUG_LOG 1   // 1 = log to Serial at 115200, 0 = silent

#if DEBUG_LOG
  #define LOG(...) Serial.printf(__VA_ARGS__)
#else
  #define LOG(...)
#endif

// ================= State =================
enum Mode : uint8_t { MODE_SOLID = 0, MODE_RAINBOW, MODE_BREATHE, MODE_CYCLE, MODE_CANDLE, MODE_COUNT };

struct State {
  uint8_t magic;
  uint8_t r, g, b;
  uint8_t bright;            // 0-100 %
  uint8_t mode;              // Mode
  uint8_t speed;             // 1-100
  uint8_t on;                // 0/1
  uint8_t pinR, pinG, pinB;  // GPIO numbers
  uint8_t anode;             // 1 = common-anode LED
};

const uint8_t MAGIC    = 0xA9;    // change when State layout changes
const uint8_t MAGIC_V1 = 0xA8;    // previous layout (no 'anode'), upgraded on load
const uint8_t NO_PIN   = 255;
const uint8_t DNS_PORT = 53;

State st;
bool dirty = false;
uint32_t lastChange = 0;

uint8_t  testPin   = NO_PIN;
uint32_t testStart = 0;

bool     timerOn   = false;       // auto-off timer running (not saved: a reboot cancels it)
uint32_t timerEnd  = 0;

int16_t  lastOut[17];             // last PWM value per GPIO, -1 = unknown
float    level[3];                // shown R/G/B level, 0..1 linear light (before gamma)
uint32_t bootFadeUntil = 0;

IPAddress apIP;
ESP8266WebServer server(80);
DNSServer dns;

// Changes with every build, so browsers re-download the page after a reflash
static const char PAGE_ETAG[] = "\"" __DATE__ " " __TIME__ "\"";

// ================= Web page =================
const char INDEX_HTML[] PROGMEM = R"rawliteral(<!DOCTYPE html><html><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="icon" href="data:,">
<title>RGB Light</title>
<style>
:root{--bg:#111418;--card:#1b2027;--txt:#e8ecf1;--mut:#8a94a3;--acc:#4f8cff;--btn:#262d37}
*{box-sizing:border-box}
body{margin:0;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:var(--bg);color:var(--txt)}
.wrap{max-width:420px;margin:0 auto;padding:16px}
h1{font-size:20px;margin:4px 0 16px;display:flex;justify-content:space-between;align-items:center}
#dot{display:inline-block;width:9px;height:9px;border-radius:50%;background:#e5484d;margin-right:8px;vertical-align:middle}
#dot.ok{background:#3ddc6a}
.card{background:var(--card);border-radius:14px;padding:16px;margin-bottom:14px}
#preview{height:90px;border-radius:12px;margin-bottom:14px;transition:background .15s,opacity .15s;box-shadow:0 0 40px -6px var(--glow,#000)}
.row{display:flex;align-items:center;gap:10px;margin:10px 0}
.row label{width:70px;color:var(--mut);font-size:14px}
.row span{width:38px;text-align:right;font-variant-numeric:tabular-nums;font-size:14px}
input[type=range]{flex:1;accent-color:var(--acc)}
#r{accent-color:#ff4d4d}#g{accent-color:#3ddc6a}#b{accent-color:#4d7dff}
input[type=color]{width:100%;height:54px;border:none;background:none;padding:0;cursor:pointer}
.btns{display:grid;grid-template-columns:repeat(3,1fr);gap:8px}
.pins{display:grid;grid-template-columns:repeat(auto-fit,minmax(56px,1fr));gap:8px}
button{background:var(--btn);color:var(--txt);border:none;border-radius:10px;padding:12px 4px;font-size:14px;cursor:pointer}
button.on{background:var(--acc);color:#fff}
#power{padding:8px 18px;border-radius:20px}
select{flex:1;background:var(--btn);color:var(--txt);border:none;border-radius:10px;padding:10px;font-size:14px}
.sw{display:grid;grid-template-columns:repeat(8,1fr);gap:8px}
.sw div{aspect-ratio:1;border-radius:50%;cursor:pointer;border:2px solid #0003}
.title{font-size:13px;color:var(--mut);margin:0 0 10px;text-transform:uppercase;letter-spacing:.06em}
.hint{font-size:12px;color:var(--mut);margin:10px 0 0}
summary{cursor:pointer;list-style:none}summary::-webkit-details-marker{display:none}
details[open] summary{margin-bottom:10px}
#inf{line-height:1.7;font-size:13px}
</style></head><body><div class="wrap">
<h1><span><i id="dot"></i>RGB Light</span><button id="power">ON</button></h1>

<div class="card">
  <div id="preview"></div>
  <input type="color" id="pick" value="#ffffff">
  <div class="row"><label>Red</label><input type="range" id="r" min="0" max="255"><span id="rv"></span></div>
  <div class="row"><label>Green</label><input type="range" id="g" min="0" max="255"><span id="gv"></span></div>
  <div class="row"><label>Blue</label><input type="range" id="b" min="0" max="255"><span id="bv"></span></div>
  <div class="row"><label>Bright</label><input type="range" id="br" min="0" max="100"><span id="brv"></span></div>
  <div class="row"><label>Auto-off</label><select id="tm">
    <option value="0">Never</option><option value="15">15 min</option><option value="30">30 min</option>
    <option value="60">1 hour</option><option value="120">2 hours</option></select><span id="tmv"></span></div>
</div>

<div class="card">
  <p class="title">Presets</p>
  <div class="sw" id="sw"></div>
</div>

<div class="card">
  <p class="title">Mode</p>
  <div class="btns">
    <button data-m="0">Solid</button><button data-m="1">Rainbow</button>
    <button data-m="2">Breathe</button><button data-m="3">Cycle</button>
    <button data-m="4">Candle</button>
  </div>
  <div class="row"><label>Speed</label><input type="range" id="sp" min="1" max="100"><span id="spv"></span></div>
</div>

<div class="card">
  <p class="title">Pin mapping</p>
  <div class="row"><label style="color:#ff6b6b">Red</label><select id="pr"></select></div>
  <div class="row"><label style="color:#3ddc6a">Green</label><select id="pg"></select></div>
  <div class="row"><label style="color:#6b8cff">Blue</label><select id="pb"></select></div>
  <div class="row"><label>LED type</label><select id="an">
    <option value="0">Common cathode (&minus; shared)</option>
    <option value="1">Common anode (+ shared)</option></select></div>
  <p class="title" style="margin-top:16px">Test a pin</p>
  <div class="pins" id="tp"></div>
  <p class="hint">Tap a pin: only that pin lights at full for 3 s. See which color it is, then pick that pin for that color above. If off looks on and colors look inverted, switch LED type.</p>
</div>

<details class="card" id="info">
  <summary class="title">Device info</summary>
  <div id="inf">Loading...</div>
  <p class="hint">Factory reset: hold the FLASH button on the board for 5 s.</p>
</details>
</div>

<script>
const $=id=>document.getElementById(id);
const CH=['pr','pg','pb'];
const DN={16:'D0',5:'D1',4:'D2',0:'D3',2:'D4',14:'D5',12:'D6',13:'D7',15:'D8'};
const pinName=p=>DN[p]||'GPIO'+p;
const hex=(r,g,b)=>'#'+[r,g,b].map(v=>(+v).toString(16).padStart(2,'0')).join('');
const unhex=h=>[1,3,5].map(i=>parseInt(h.substr(i,2),16));
const PRESETS=['#ff0000','#ff7f00','#ffff00','#00ff00','#00ffff','#0000ff','#8b00ff','#ff00ff',
               '#ff1493','#ffb347','#ffffff','#ffe4b5','#7fffd4','#87cefa','#9370db','#ff6347'];
// Firmware defaults, so every control (pin lists too) shows before the first /state reply
let S={r:255,g:255,b:255,br:100,mode:0,speed:50,on:1,timer:0,pr:14,pg:12,pb:13,anode:0,avail:[5,4,14,12,13]};
let synced=false,lastInput=0;
const touch=()=>lastInput=Date.now();

// GET JSON with a 3 s timeout; the dot shows whether the ESP answers
function api(path){
  const c=new AbortController(),t=setTimeout(()=>c.abort(),3000);
  return fetch(path,{signal:c.signal,cache:'no-store'})
    .then(r=>{if(!r.ok)throw r.status;return r.json();})
    .then(j=>{$('dot').className='ok';return j;})
    .catch(e=>{$('dot').className='';throw e;})
    .finally(()=>clearTimeout(t));
}

function apply(j){
  const rebuild=String(j.avail)!=String(S.avail);
  S=j;synced=true;
  if(rebuild)buildPins();
  render();
}

// Throttled sender: merges params, max one /set in flight
let pending=null,busy=false;
function send(p){touch();pending=Object.assign(pending||{},p);if(!busy)flush();}
function flush(){
  if(!pending){busy=false;return;}
  busy=true;const q=new URLSearchParams(pending);pending=null;
  api('/set?'+q).catch(()=>{}).finally(()=>setTimeout(flush,30));
}

// One load at a time, one pending retry at most
let loading=false,retryT;
function load(){
  if(loading)return;
  loading=true;clearTimeout(retryT);
  api('/state')
    .then(j=>{if(!synced||Date.now()-lastInput>1000)apply(j);})   // don't yank a slider mid-drag
    .catch(()=>{if(!document.hidden)retryT=setTimeout(load,2000);})
    .finally(()=>loading=false);
}

function render(){
  const h=hex(S.r,S.g,S.b);
  $('pick').value=h;
  ['r','g','b','br'].forEach(k=>{$(k).value=S[k];$(k+'v').textContent=S[k];});
  $('sp').value=S.speed;$('spv').textContent=S.speed;
  const pv=$('preview');
  pv.style.background=(S.mode==1||S.mode==3)?'linear-gradient(90deg,red,orange,yellow,lime,cyan,blue,magenta)':h;
  pv.style.opacity=S.on?(0.25+0.75*S.br/100):0.1;
  pv.style.setProperty('--glow',S.on?h:'#000');
  document.querySelectorAll('[data-m]').forEach(b=>b.classList.toggle('on',b.dataset.m==S.mode));
  const pw=$('power');pw.textContent=S.on?'ON':'OFF';pw.classList.toggle('on',!!S.on);
  CH.forEach(k=>{if(S[k]!=null)$(k).value=S[k];});
  if(S.anode!=null)$('an').value=S.anode;
  $('tmv').textContent=S.timer?Math.ceil(S.timer/60)+'m':'';
  if(!S.timer)$('tm').value='0';
}

function setColor(r,g,b){
  S.r=r;S.g=g;S.b=b;S.on=1;
  if(S.mode==1||S.mode==3)S.mode=0;   // picking a color leaves rainbow/cycle
  render();send({r,g,b,mode:S.mode,on:1});
}

// ---- Pin mapping / LED type / test ----
function buildPins(){
  const av=S.avail||[];
  CH.forEach(k=>$(k).innerHTML=av.map(p=>`<option value="${p}">${pinName(p)}</option>`).join(''));
  $('tp').innerHTML=av.map(p=>`<button data-t="${p}">${pinName(p)}</button>`).join('');
  document.querySelectorAll('[data-t]').forEach(b=>b.onclick=()=>testPin(b));
}

let testTimer;
function testPin(btn){
  touch();
  document.querySelectorAll('[data-t]').forEach(x=>x.classList.remove('on'));
  btn.classList.add('on');
  api('/test?pin='+btn.dataset.t).catch(()=>{});
  clearTimeout(testTimer);
  testTimer=setTimeout(()=>btn.classList.remove('on'),3000);
}

CH.forEach(k=>$(k).onchange=e=>{
  touch();
  const v=+e.target.value,o=CH.find(x=>x!=k&&S[x]==v);
  if(o)S[o]=S[k];   // swap so each color keeps its own pin
  S[k]=v;render();
  api(`/pins?r=${S.pr}&g=${S.pg}&b=${S.pb}`).then(apply).catch(load);
});
$('an').onchange=e=>{touch();S.anode=+e.target.value;api('/pins?anode='+S.anode).then(apply).catch(load);};

// ---- Controls ----
$('pick').oninput=e=>setColor(...unhex(e.target.value));
['r','g','b'].forEach(k=>$(k).oninput=e=>{S[k]=+e.target.value;setColor(S.r,S.g,S.b);});
$('br').oninput=e=>{S.br=+e.target.value;render();send({br:S.br});};
$('sp').oninput=e=>{S.speed=+e.target.value;render();send({speed:S.speed});};
$('power').onclick=()=>{S.on=S.on?0:1;if(!S.on)S.timer=0;render();send({on:S.on});};
$('tm').onchange=e=>{const m=+e.target.value;S.timer=m*60;render();send({timer:m});};
document.querySelectorAll('[data-m]').forEach(b=>b.onclick=()=>{S.mode=+b.dataset.m;S.on=1;render();send({mode:S.mode,on:1});});

PRESETS.forEach(c=>{const d=document.createElement('div');d.style.background=c;
  d.onclick=()=>setColor(...unhex(c));$('sw').appendChild(d);});

// ---- Device info (loaded when the section is opened) ----
const dur=s=>(s>=86400?Math.floor(s/86400)+'d ':'')+Math.floor(s%86400/3600)+'h '+Math.floor(s%3600/60)+'m';
function loadInfo(){
  api('/info').then(j=>{$('inf').innerHTML=
    `Firmware: ${j.build}<br>Uptime: ${dur(j.uptime)}<br>Connected devices: ${j.clients}<br>`+
    `Free memory: ${j.heap} bytes<br>Last reset: ${j.reset}<br>Chip ID: ${j.chip}`;}).catch(()=>{});
}
$('info').addEventListener('toggle',()=>{if($('info').open)loadInfo();});

// Stay in sync with other phones; skip while the user is busy
setInterval(()=>{if(!document.hidden&&!busy&&Date.now()-lastInput>3000)load();},5000);
document.addEventListener('visibilitychange',()=>{if(!document.hidden)load();});
buildPins();render();load();
</script></body></html>
)rawliteral";

// ================= LED output =================
bool isAvail(uint8_t pin) {
  for (uint8_t p : AVAIL_PINS) if (p == pin) return true;
  return false;
}

bool validPins(uint8_t r, uint8_t g, uint8_t b) {
  return isAvail(r) && isAvail(g) && isAvail(b) && r != g && g != b && r != b;
}

bool isMapped(uint8_t pin) {
  return pin == st.pinR || pin == st.pinG || pin == st.pinB;
}

void claimPin(uint8_t pin) {
  pinMode(pin, OUTPUT);
  lastOut[pin] = -1;
}

// v: 0 = off, PWM_MAX = full, whatever the LED polarity.
// analogWrite only on change: re-writing the same value restarts the PWM
// timer, which together with WiFi traffic can trip the HW watchdog.
void outPin(uint8_t pin, uint16_t v) {
  if (st.anode) v = PWM_MAX - v;
  if (lastOut[pin] == (int16_t)v) return;
  lastOut[pin] = v;
  analogWrite(pin, v);
}

// x: 0..1 linear light -> gamma-corrected PWM value
uint16_t toPwm(float x) {
  if (x <= 0.0f) return 0;
  if (x >= 1.0f) return PWM_MAX;
  uint16_t v = powf(x, GAMMA) * PWM_MAX + 0.5f;
  return v ? v : 1;   // keep very dim colors from rounding to off
}

void writeLevels() {
  outPin(st.pinR, toPwm(level[0]));
  outPin(st.pinG, toPwm(level[1]));
  outPin(st.pinB, toPwm(level[2]));
}

void allOff() {
  outPin(st.pinR, 0);
  outPin(st.pinG, 0);
  outPin(st.pinB, 0);
}

void setupPins() {
  claimPin(st.pinR);
  claimPin(st.pinG);
  claimPin(st.pinB);
  allOff();
}

void endTest() {
  if (testPin == NO_PIN) return;
  if (!isMapped(testPin)) outPin(testPin, 0);
  testPin = NO_PIN;
}

void startTest(uint8_t pin) {
  endTest();
  if (!isMapped(pin)) claimPin(pin);
  testPin = pin;
  testStart = millis();
}

// h: 0-359, full saturation/value
void hsvToRgb(uint16_t h, uint8_t &r, uint8_t &g, uint8_t &b) {
  uint8_t region = h / 60;
  uint8_t t = (uint32_t)(h % 60) * 255 / 60;
  uint8_t q = 255 - t;
  switch (region) {
    case 0:  r = 255; g = t;   b = 0;   break;
    case 1:  r = q;   g = 255; b = 0;   break;
    case 2:  r = 0;   g = 255; b = t;   break;
    case 3:  r = 0;   g = q;   b = 255; break;
    case 4:  r = t;   g = 0;   b = 255; break;
    default: r = 255; g = 0;   b = q;   break;
  }
}

// force = run now (after a pin/test change) instead of waiting for the next frame
void updateLeds(bool force) {
  static uint32_t lastFrame = 0;
  uint32_t now = millis();
  uint32_t dt = now - lastFrame;
  if (!force && dt < FRAME_MS) return;
  lastFrame = now;
  if (dt > 100) dt = FRAME_MS;   // first frame or a stall: don't jump straight to target

  // Pin test: only the tested pin at full, everything else off, no fading
  if (testPin != NO_PIN) {
    if (now - testStart < TEST_MS) {
      outPin(st.pinR, st.pinR == testPin ? PWM_MAX : 0);
      outPin(st.pinG, st.pinG == testPin ? PWM_MAX : 0);
      outPin(st.pinB, st.pinB == testPin ? PWM_MAX : 0);
      if (!isMapped(testPin)) outPin(testPin, PWM_MAX);
      return;
    }
    endTest();
  }

  uint8_t c[3] = {st.r, st.g, st.b};
  float lvl = 1.0f;
  switch (st.mode) {
    case MODE_RAINBOW: {
      uint32_t period = map(st.speed, 1, 100, 20000, 1000);
      hsvToRgb((now % period) * 360UL / period, c[0], c[1], c[2]);
      break;
    }
    case MODE_BREATHE: {
      uint32_t period = map(st.speed, 1, 100, 8000, 800);
      float phase = (float)(now % period) / period;             // 0..1
      lvl = 0.05f + 0.95f * (1.0f - cosf(phase * TWO_PI)) * 0.5f;
      break;
    }
    case MODE_CYCLE: {
      static const uint8_t colors[][3] = {
        {255,0,0}, {0,255,0}, {0,0,255}, {255,255,0}, {0,255,255}, {255,0,255}, {255,255,255}
      };
      uint32_t step = map(st.speed, 1, 100, 3000, 100);
      memcpy(c, colors[(now / step) % (sizeof(colors) / sizeof(colors[0]))], 3);
      break;
    }
    case MODE_CANDLE: {
      // Random brightness steps; the fade below smooths them into a flicker
      static float flick = 1.0f;
      static uint32_t nextFlick = 0;
      if ((int32_t)(now - nextFlick) >= 0) {
        flick = 0.55f + random(0, 450) / 1000.0f;
        nextFlick = now + map(st.speed, 1, 100, 250, 40);
      }
      lvl = flick;
      break;
    }
  }

  // Ease the shown level toward the target: smooth color changes, soft start,
  // and no sudden current jumps on the power supply.
  float k = st.on ? st.bright / 100.0f * lvl / 255.0f : 0.0f;
  float tau = ((int32_t)(now - bootFadeUntil) < 0 ? BOOT_FADE_MS : FADE_MS) / 3.0f;
  float a = 1.0f - expf(-(float)dt / tau);
  for (uint8_t i = 0; i < 3; i++) {
    float target = c[i] * k;
    level[i] += (target - level[i]) * a;
    if (fabsf(target - level[i]) < 0.0005f) level[i] = target;
  }
  writeLevels();
}

// ================= Persistence =================
void setDefaults() {
  st = {MAGIC, 255, 255, 255, 100, MODE_SOLID, 50, 1,
        DEFAULT_PIN_R, DEFAULT_PIN_G, DEFAULT_PIN_B, DEFAULT_COMMON_ANODE};
}

void loadState() {
  EEPROM.begin(sizeof(State));
  EEPROM.get(0, st);
  if (st.magic == MAGIC_V1) {      // older firmware: keep settings, add LED type
    st.magic = MAGIC;
    st.anode = DEFAULT_COMMON_ANODE;
  }
  if (st.magic != MAGIC || st.mode >= MODE_COUNT || st.bright > 100 ||
      !validPins(st.pinR, st.pinG, st.pinB)) {
    setDefaults();
  }
  st.speed = constrain(st.speed, 1, 100);
  st.on    = st.on ? 1 : 0;
  st.anode = st.anode ? 1 : 0;
}

void markDirty() {
  dirty = true;
  lastChange = millis();
}

// Writes flash only if the data differs from what's stored (EEPROM.put compares)
void saveNow() {
  EEPROM.put(0, st);
  if (EEPROM.commit()) {
    dirty = false;
    LOG("Saved\n");
  } else {
    markDirty();   // try again after SAVE_DELAY_MS
    LOG("Save failed, will retry\n");
  }
}

// Wait for a quiet period so dragging a slider doesn't wear out flash
void saveIfNeeded() {
  if (dirty && millis() - lastChange > SAVE_DELAY_MS) saveNow();
}

// ================= Timer / reset button =================
void checkTimer() {
  if (timerOn && (int32_t)(millis() - timerEnd) >= 0) {
    timerOn = false;
    st.on = 0;                // LEDs fade out
    markDirty();
    LOG("Auto-off timer: off\n");
  }
}

uint32_t timerLeftSec() {
  return timerOn ? (timerEnd - millis()) / 1000 : 0;
}

// Hold FLASH for RESET_HOLD_MS: back to default color, pins and LED type, then restart
void checkResetButton() {
  static uint32_t pressedSince = 0;
  if (digitalRead(RESET_BTN) != LOW) {
    pressedSince = 0;
    return;
  }
  if (!pressedSince) {
    pressedSince = millis() | 1;   // never 0 while pressed
  } else if (millis() - pressedSince > RESET_HOLD_MS) {
    LOG("Factory reset\n");
    allOff();
    setDefaults();
    saveNow();
    delay(100);
    ESP.restart();
  }
}

// ================= Web handlers =================
long argOr(const char* name, long def, long lo, long hi) {
  if (!server.hasArg(name)) return def;
  return constrain(server.arg(name).toInt(), lo, hi);
}

void sendState() {
  char buf[256];
  int n = snprintf(buf, sizeof(buf),
    "{\"r\":%u,\"g\":%u,\"b\":%u,\"br\":%u,\"mode\":%u,\"speed\":%u,\"on\":%u,\"timer\":%lu,"
    "\"pr\":%u,\"pg\":%u,\"pb\":%u,\"anode\":%u,\"avail\":[",
    st.r, st.g, st.b, st.bright, st.mode, st.speed, st.on, (unsigned long)timerLeftSec(),
    st.pinR, st.pinG, st.pinB, st.anode);
  for (uint8_t i = 0; i < sizeof(AVAIL_PINS); i++) {
    n += snprintf(buf + n, sizeof(buf) - n, "%s%u", i ? "," : "", AVAIL_PINS[i]);
  }
  snprintf(buf + n, sizeof(buf) - n, "]}");
  server.sendHeader("Cache-Control", "no-store");
  server.send(200, "application/json", buf);
}

void handleRoot() {
  LOG("HTTP %s /\n", server.client().remoteIP().toString().c_str());
  // Browser already has this build's page: answer "not modified", send nothing
  if (server.header("If-None-Match") == PAGE_ETAG) {
    server.send(304);
    return;
  }
  server.sendHeader("ETag", PAGE_ETAG);
  server.sendHeader("Cache-Control", "no-cache");   // cache, but revalidate each load
  server.send_P(200, "text/html", INDEX_HTML);
}

void handleState() {
  sendState();
}

void handleSet() {
  st.r      = argOr("r", st.r, 0, 255);
  st.g      = argOr("g", st.g, 0, 255);
  st.b      = argOr("b", st.b, 0, 255);
  st.bright = argOr("br", st.bright, 0, 100);
  st.mode   = argOr("mode", st.mode, 0, MODE_COUNT - 1);
  st.speed  = argOr("speed", st.speed, 1, 100);
  st.on     = argOr("on", st.on, 0, 1);
  if (server.hasArg("timer")) {
    long minutes = argOr("timer", 0, 0, MAX_TIMER_MIN);
    timerOn  = minutes > 0;
    timerEnd = millis() + minutes * 60000UL;
    LOG("Auto-off timer: %ld min\n", minutes);
  }
  if (!st.on) timerOn = false;   // turned off by hand: cancel the timer
  markDirty();
  sendState();   // LEDs fade to the new state over the next frames
}

void handleInfo() {
  char buf[200];
  snprintf(buf, sizeof(buf),
    "{\"build\":\"%s %s\",\"uptime\":%lu,\"heap\":%u,\"clients\":%u,\"reset\":\"%s\",\"chip\":\"%06X\"}",
    __DATE__, __TIME__, millis() / 1000, ESP.getFreeHeap(), WiFi.softAPgetStationNum(),
    ESP.getResetReason().c_str(), ESP.getChipId());
  server.sendHeader("Cache-Control", "no-store");
  server.send(200, "application/json", buf);
}

void handlePins() {
  uint8_t r     = argOr("r", st.pinR, 0, 255);
  uint8_t g     = argOr("g", st.pinG, 0, 255);
  uint8_t b     = argOr("b", st.pinB, 0, 255);
  uint8_t anode = argOr("anode", st.anode, 0, 1);
  if (!validPins(r, g, b)) {
    server.send(400, "text/plain", "Pins must be different and from the allowed list");
    return;
  }
  endTest();
  allOff();                 // release old pins (with the old polarity)
  st.pinR = r; st.pinG = g; st.pinB = b;
  st.anode = anode;
  setupPins();
  saveNow();                // wiring settings: save right away
  updateLeds(true);
  LOG("Pins now R=GPIO%u G=GPIO%u B=GPIO%u, %s\n", r, g, b, anode ? "common anode" : "common cathode");
  sendState();
}

// /test?pin=14 lights only that pin for TEST_MS; /test with no pin stops it
void handleTest() {
  uint8_t pin = argOr("pin", NO_PIN, 0, 255);
  if (pin == NO_PIN) {
    endTest();
  } else if (isAvail(pin)) {
    startTest(pin);
  } else {
    server.send(400, "text/plain", "Pin not allowed");
    return;
  }
  updateLeds(true);
  sendState();
}

// Captive portal: any other URL (phone connectivity checks too) -> control page
void handleNotFound() {
  LOG("HTTP %s %s%s -> redirect\n", server.client().remoteIP().toString().c_str(),
      server.hostHeader().c_str(), server.uri().c_str());
  server.keepAlive(false);
  server.sendHeader("Location", String("http://") + apIP.toString() + "/", true);
  server.sendHeader("Cache-Control", "no-cache");
  server.send(302, "text/plain", "");
}

// Register a GET handler with keep-alive off. The core turns keep-alive on for every
// request and advertises "Keep-Alive: timeout=2000" (seconds, to the browser), but
// drops the socket after 2 s or as soon as another client waits, so browsers would
// reuse dead sockets.
void route(const char* uri, void (*fn)()) {
  server.on(uri, HTTP_GET, [fn]() {
    server.keepAlive(false);
    fn();
  });
}

// ================= WiFi =================
#if DEBUG_LOG
WiFiEventHandler onJoin, onLeave;  // must stay alive, or events stop firing

void printMac(const char* what, const uint8_t* m) {
  Serial.printf("%s %02X:%02X:%02X:%02X:%02X:%02X\n", what, m[0], m[1], m[2], m[3], m[4], m[5]);
}

// Print connected clients' IPs when the list changes.
// 0.0.0.0 means the phone joined but has no IP from DHCP yet.
void logStations() {
  static uint32_t last = 0;
  static String lastList;
  if (millis() - last < 2000) return;
  last = millis();

  String list;
  struct station_info* s = wifi_softap_get_station_info();
  while (s) {
    list += IPAddress(s->ip.addr).toString();
    list += ' ';
    s = STAILQ_NEXT(s, next);
  }
  wifi_softap_free_station_info();

  if (list != lastList) {
    Serial.printf("Clients: %s\n", list.length() ? list.c_str() : "none");
    lastList = list;
  }
}
#endif

void startAP() {
  // Clean start: ignore anything stored in flash by older sketches
  WiFi.persistent(false);
  WiFi.disconnect(true);
  WiFi.mode(WIFI_OFF);
  delay(100);
  WiFi.mode(WIFI_AP);
  WiFi.setSleepMode(WIFI_NONE_SLEEP);
  WiFi.setOutputPower(AP_TX_DBM);

  if (!WiFi.softAP(AP_SSID, AP_PASS, AP_CHANNEL, false, 4)) {
    LOG("softAP FAILED, restarting\n");
    delay(1000);
    ESP.restart();
  }
  apIP = WiFi.softAPIP();
  LOG("AP \"%s\" up on channel %d. Open http://%s\n",
      AP_SSID, WiFi.channel(), apIP.toString().c_str());

#if DEBUG_LOG
  onJoin = WiFi.onSoftAPModeStationConnected([](const WiFiEventSoftAPModeStationConnected& e) {
    printMac("Client joined:", e.mac);
  });
  onLeave = WiFi.onSoftAPModeStationDisconnected([](const WiFiEventSoftAPModeStationDisconnected& e) {
    printMac("Client left:  ", e.mac);
  });
#endif

  dns.setErrorReplyCode(DNSReplyCode::NoError);
  dns.start(DNS_PORT, "*", apIP);
}

void startServer() {
  // Wait until each reply is acknowledged before the server closes the connection.
  // By default writes are only queued; closing then can abort the connection (RST)
  // with the page still in flight.
  WiFiClient::setDefaultSync(true);
  WiFiClient::setDefaultNoDelay(true);

  route("/", handleRoot);
  route("/state", handleState);
  route("/set", handleSet);
  route("/pins", handlePins);
  route("/test", handleTest);
  route("/info", handleInfo);
  route("/favicon.ico", []() { server.send(204); });   // else it redirects and re-downloads the page
  server.onNotFound(handleNotFound);
  server.begin();
}

// ================= Setup / Loop =================
void setup() {
#if DEBUG_LOG
  Serial.begin(115200);
  Serial.println();
#endif
  LOG("RGB-Light build %s %s, reset reason: %s\n",
      __DATE__, __TIME__, ESP.getResetReason().c_str());

  for (auto& v : lastOut) v = -1;
  pinMode(RESET_BTN, INPUT_PULLUP);
  randomSeed(ESP.random());
  analogWriteRange(PWM_MAX);
  analogWriteFreq(PWM_FREQ);

  loadState();
  setupPins();              // LEDs off while WiFi starts (avoids power dip)
  LOG("Pins R=GPIO%u G=GPIO%u B=GPIO%u, %s\n", st.pinR, st.pinG, st.pinB,
      st.anode ? "common anode" : "common cathode");

  startAP();
  startServer();
  bootFadeUntil = millis() + BOOT_FADE_MS;   // saved color fades in once the AP is up
}

void loop() {
  dns.processNextRequest();
  server.handleClient();
  updateLeds(false);
  checkTimer();
  checkResetButton();
  saveIfNeeded();
#if DEBUG_LOG
  logStations();
#endif
}
