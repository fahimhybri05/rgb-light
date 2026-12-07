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
  - The page works without JavaScript (links + forms). Where scripts run, the
    picker and sliders update the LEDs live, and power, quick colors and presets
    apply without reloading the page. On wide screens the cards sit in 2 columns.
  - Daily schedule: turn on at one time of day, off at another.
    The board clock is set from the phone/laptop: automatically when the page
    script runs, or by hand with "Set clock". It is lost on power loss, and the
    schedule waits until the clock is set again.
  - Light wave (needs the clock, like the schedule):
    * Daylight curve: a brightness % for each hour; the board follows a smooth
      curve through those points (the same curve the page draws), so brightness
      follows the day like a slow wave. Drag the chart or type the values.
    * Breathing pulse: brightness rises and falls every few seconds, only
      between a start and an end time (same start and end = all day). It scales
      whatever brightness is in force (the slider's or the curve's).
    * Changing brightness by hand (slider, preset) pauses the wave until
      midnight; "Resume" on the page or saving the wave starts it again.
    Wave settings are saved under their own key, so older saved state is kept.

  HTTP API (all GET):
    /set?c=rrggbb&br=0-100&on=0|1   -> any subset; redirects back to the page
    /set?r=0-255&g=0-255&b=0-255    -> mix a color from the three channels
    /set?mx=1&rp=0-100&gp=..&bp=..&ro=1&go=1&bo=1
                                    -> mixer: channel levels in %, and channel
                                       on/off (ro/go/bo missing = that channel off)
    /set?...&x=1, /preset?...&x=1   -> same, but answers with /state JSON (page script)
    /sched?en=1&ton=HH:MM&toff=HH:MM -> save schedule (en missing = schedule off)
           &p1=1&t1=HH:MM ...p4/t4      also preset N daily at tN (pN missing = not scheduled)
    /preset?n=1-4                   -> use saved preset N (turns the light on)
    /preset?n=1-4&save=1            -> store the current setting in preset N
    /time?t=HH:MM  or  /time?s=seconds-after-midnight -> set the board clock
    /wave?ce=1&h0=0-100..h23&pe=1&ps=HH:MM&pt=HH:MM&pl=0-100&ph=0-100&pp=0.5-60
                                    -> save the wave: ce = daylight curve on, hN = % at
                                       hour N, pe = pulse on from ps to pt, pl/ph = pulse
                                       low/high %, pp = seconds per breath (ce/pe missing = off)
    /wave?resume=1                  -> end a manual pause of the wave
    /state                          -> JSON state, presets as "p":[["rrggbb",br],...],
                                       wave: "wa" running 0/1, "wb" brightness % now, "wh" paused 0/1
    /info                           -> uptime, free memory, last reset reason (for crashes)

  Board: "ESP32C3 Dev Module" (also for the ESP32-C3 SuperMini), core esp32 3.x
  Tools > USB CDC On Boot: Enabled, to see the serial log over the USB port.

  Wiring: the ESP32-C3 pins are NOT 5 V tolerant. With a common-anode LED, feed
  the common + from 3.3 V, not 5 V. GPIO2 is a strapping pin: it must not be
  pulled LOW at power-up. A common-anode LED to 3.3 V keeps it HIGH, so it is
  fine. Avoid GPIO8 and GPIO9 (boot mode) and GPIO18/19 (USB). On the SuperMini
  GPIO8 is the onboard LED and GPIO9 the BOOT button.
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
const uint8_t  PWM_BITS = 12;     // duty 0-4095: fine steps, so slow fades don't flicker
const uint16_t PWM_MAX  = 4095;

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

// Light wave settings, saved under key "wv" (separate from "st")
struct Wave {
  uint8_t  magic;
  uint8_t  curveEn;        // 0/1 daylight curve
  uint8_t  hour[24];       // brightness % at hh:00
  uint8_t  pulseEn;        // 0/1 breathing pulse
  uint16_t pStart, pEnd;   // pulse window, minutes after midnight (may pass midnight)
  uint8_t  pLow, pHigh;    // pulse range, % of the brightness in force
  uint8_t  pPeriod;        // seconds per breath x2 (1-120 = 0.5-60 s)
};

const uint8_t WAVE_MAGIC = 0x57;
// Default curve: night 5 %, up from 06:00, full 10:00-15:00, down to 5 % by 23:00
const uint8_t DAYLIGHT[24] = {5, 5, 5, 5, 5, 5, 15, 35, 60, 85, 100, 100,
                              100, 100, 100, 100, 90, 75, 60, 45, 30, 20, 10, 5};
Wave wv;
bool waveHold = false;   // paused by a manual brightness change, until midnight (RAM only)

uint16_t waveBright();
bool waveActive();

WebServer server(80);

// Placeholders {NAME} (capital letters and digits only) are filled in by
// pageField() while the page is sent; see sendPage().
// Everything works through plain links and forms; the script is only an extra,
// written in old-style JavaScript so older phone browsers can run it too.
// Self-contained (no fonts/images/CDN): the board's network has no internet.
// Page script: requests go out one at a time, in order; a slider request
// replaces a waiting one of the same kind, so dragging never piles up. Taps on
// power, quick colors and presets get the /state JSON back and redraw the page
// from it (render), with no reload. No comments inside it: they would be sent.
const char PAGE[] = R"html(<!DOCTYPE html><html><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="theme-color" content="#0d1017"><link rel="icon" href="data:,">
<title>RGB Light</title>
<style>
*{box-sizing:border-box;margin:0}
html{color-scheme:dark}
body{max-width:440px;margin:0 auto;padding:12px 12px 24px;font:15px/1.4 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;color:#e8eaf0;background:#0d1017;-webkit-tap-highlight-color:transparent}
a{color:inherit;text-decoration:none}
.c{margin-top:12px;padding:14px;border-radius:16px;background:#161a23}
h2{margin-bottom:12px;font-size:12px;font-weight:700;letter-spacing:1.2px;text-transform:uppercase;color:#7c8598}
small{color:#7c8598;font-size:13px}
.f{display:flex;align-items:center}
.x{flex:1;min-width:0}
.hd .orb{width:56px;height:56px;margin-right:14px;border-radius:50%;border:2px solid rgba(255,255,255,.15);transition:background .2s,box-shadow .2s,opacity .2s}
.off .orb{opacity:.2;box-shadow:none!important}
#hx{display:block;font-size:19px;font-weight:600;letter-spacing:1px;text-transform:uppercase}
.pw{min-width:72px;padding:10px 0;border-radius:22px;text-align:center;font-weight:700;letter-spacing:1px;color:#8a93a6;background:#222837}
.on .pw{color:#fff;background:#4f8cff;box-shadow:0 0 14px rgba(79,140,255,.5)}
input[type=color]{display:block;width:100%;height:52px;padding:0;border:0;border-radius:12px;background:none}
input[type=color]::-webkit-color-swatch-wrapper{padding:0}
input[type=color]::-webkit-color-swatch{border:0;border-radius:12px}
input[type=color]::-moz-color-swatch{border:0;border-radius:12px}
.sw{display:flex;margin:10px -3px 14px}
.sw a{flex:1;height:34px;margin:0 3px;border-radius:9px;font:700 11px/34px sans-serif;text-align:center}
a:active,.pw:active,.btn:active{opacity:.7}
.lb{margin-bottom:6px;font-size:14px;color:#aab3c5}
.lb b{float:right;color:#e8eaf0}
input[type=range]{-webkit-appearance:none;appearance:none;display:block;width:100%;height:6px;margin:12px 0;border-radius:3px;background:#2a3142;outline:0}
input[type=range]::-webkit-slider-thumb{-webkit-appearance:none;width:24px;height:24px;border-radius:50%;background:#fff;box-shadow:0 1px 4px rgba(0,0,0,.6)}
input[type=range]::-moz-range-thumb{width:24px;height:24px;border:0;border-radius:50%;background:#fff}
.br{background:linear-gradient(90deg,#222,#fff)!important}
.r{background:linear-gradient(90deg,#222,#ff4d4d)!important}
.g{background:linear-gradient(90deg,#222,#2ee66b)!important}
.b{background:linear-gradient(90deg,#222,#3b7bff)!important}
.ch b{width:40px;text-align:right;font-size:14px}
.ch .x{margin:0 12px}
.tg{position:relative;flex:none;width:44px;height:26px}
.tg input{position:absolute;opacity:0}
.tg span{position:absolute;top:0;left:0;right:0;bottom:0;border-radius:13px;background:#2a3142;transition:background .2s}
.tg span:after{content:"";position:absolute;top:3px;left:3px;width:20px;height:20px;border-radius:50%;background:#fff;transition:transform .2s}
.tg input:checked+span{background:#4f8cff}
.tg input:checked+span:after{transform:translateX(18px)}
.tr input:checked+span{background:#e84545}
.tgg input:checked+span{background:#22b85a}
.tb input:checked+span{background:#3b7bff}
.btn{display:block;width:100%;margin-top:6px;padding:12px;border:0;border-radius:12px;font:600 15px sans-serif;color:#fff;background:#4f6dff}
.alt{width:auto;margin:0 0 0 10px;padding:10px 16px;background:#2a3142}
.js .nj{display:none}
.ps{display:flex;margin:0 -4px}
.ps div{flex:1;margin:0 4px;text-align:center}
.pc{display:block;height:48px;border-radius:12px;border:2px solid rgba(255,255,255,.12)}
.ps small{display:block;margin:4px 0 6px}
.sv{display:block;padding:5px 0;border-radius:8px;font-size:12px;font-weight:600;color:#aab3c5;background:#222837}
.row{margin-bottom:12px}
.row i{flex:none;width:22px;height:22px;margin-right:10px;border-radius:50%}
.two{display:flex;margin:0 -5px 14px}
.two label{flex:1;margin:0 5px;font-size:12px;color:#7c8598}
input[type=time]{width:128px;padding:7px 8px;font:15px sans-serif;color:#e8eaf0;background:#0d1017;border:1px solid #2a3142;border-radius:10px}
.two input{display:block;width:100%;margin-top:4px}
.row input[type=time]{margin-right:12px}
.hold{margin-bottom:12px;padding:8px 10px;border-radius:10px;font-size:13px;color:#ffd27a;background:#2a2412}
.hold a{font-weight:700;text-decoration:underline}
.no,.jo{display:none}
.js .jo{display:block}
.wc svg{display:block;width:100%;height:110px;border-radius:10px;background:#11151d;touch-action:none;cursor:pointer}
.gl{fill:none;stroke:#222937;stroke-width:1;vector-effect:non-scaling-stroke}
.ln{fill:none;stroke:#7aa2ff;stroke-width:2.5;stroke-linejoin:round;vector-effect:non-scaling-stroke}
.nw{stroke:#ffd27a;stroke-width:1.5;stroke-dasharray:4 3;vector-effect:non-scaling-stroke}
.ax{position:relative;height:16px;margin:5px 0 12px;font-size:11px;color:#7c8598}
.ax span{position:absolute;-webkit-transform:translateX(-50%);transform:translateX(-50%)}
.ax span:first-child{-webkit-transform:none;transform:none}
.ax span:last-child{-webkit-transform:translateX(-100%);transform:translateX(-100%)}
#wr{color:#ffd27a}
.hrs{display:flex;flex-wrap:wrap;margin:0 -3px 6px}
.hrs label{width:16.66%;padding:0 3px 6px;font-size:11px;color:#7c8598;text-align:center}
input[type=number]{width:100%;padding:6px 2px;font:14px sans-serif;text-align:center;color:#e8eaf0;background:#0d1017;border:1px solid #2a3142;border-radius:8px;-moz-appearance:textfield}
input::-webkit-inner-spin-button{-webkit-appearance:none}
.two input[type=number]{margin-top:4px;padding:7px 8px;font-size:15px}
.sm{width:100%;margin:0 0 16px;padding:8px}
@media(min-width:760px){body{max-width:900px}.gr{margin-top:12px;-webkit-column-count:2;column-count:2;-webkit-column-gap:12px;column-gap:12px}.gr .c{margin:0 0 12px;-webkit-column-break-inside:avoid;break-inside:avoid}}
</style></head><body class="{ONCLS}">

<div class="c f hd">
<i class="orb" id="pv" style="background:#{E};box-shadow:0 0 28px #{E}"></i>
<div class="x"><b id="hx">#{E}</b><small>Brightness <span id="bs">{BS}</span></small></div>
<a class="pw" id="pw" href="/set?on={PWNEXT}">{PWTXT}</a>
</div>

<div class="gr">
<form id="f" class="c" action="/set">
<h2>Color</h2>
<input type="color" name="c" value="#{C}">
<div class="sw">
<a href="/set?c=ff0000" style="background:#f00"></a><a href="/set?c=00ff00" style="background:#0f0"></a><a href="/set?c=0000ff" style="background:#00f"></a><a href="/set?c=ffffff" style="background:#fff"></a><a href="/set?c=ffff00" style="background:#ff0"></a><a href="/set?c=00ffff" style="background:#0ff"></a><a href="/set?c=ff00ff" style="background:#f0f"></a><a href="/set?c=ff6000" style="background:#f60"></a><a href="/set?c=6a00ff" style="background:#6a00ff">UV</a>
</div>
<div class="lb">Brightness <b id="bv">{BR}%</b></div>
<input class="br" type="range" name="br" min="0" max="100" value="{BR}">
<button class="btn nj">Apply</button>
</form>

<form id="m" class="c" action="/set">
<h2>Mix</h2>
<input type="hidden" name="mx" value="1">
<div class="f ch"><label class="tg tr"><input type="checkbox" name="ro" value="1"{RO}><span></span></label><div class="x"><input class="r" type="range" name="rp" min="0" max="100" value="{RP}"></div><b id="mr">{RP}%</b></div>
<div class="f ch"><label class="tg tgg"><input type="checkbox" name="go" value="1"{GO}><span></span></label><div class="x"><input class="g" type="range" name="gp" min="0" max="100" value="{GP}"></div><b id="mg">{GP}%</b></div>
<div class="f ch"><label class="tg tb"><input type="checkbox" name="bo" value="1"{BO}><span></span></label><div class="x"><input class="b" type="range" name="bp" min="0" max="100" value="{BP}"></div><b id="mb">{BP}%</b></div>
<button class="btn nj">Apply mix</button>
</form>

<div class="c">
<h2>Presets</h2>
<div class="ps">{PRESETS}</div>
</div>

<form class="c" action="/sched">
<h2>Schedule</h2>
<div class="f row"><span class="x">On and off every day</span><label class="tg"><input type="checkbox" name="en" value="1"{SCHK}><span></span></label></div>
<div class="two"><label>On at<input type="time" name="ton" value="{SON}"></label><label>Off at<input type="time" name="toff" value="{SOFF}"></label></div>
{PSCHED}
<button class="btn">Save schedule</button>
</form>

<form id="tf" class="c f" action="/time">
<span class="x">Clock <b id="clk">{CLOCK}</b><br><small>Synced from this device</small></span>
<input type="time" name="t" value="{CLOCKV}"><button class="btn alt">Set</button>
</form>

<form id="w" class="c" action="/wave">
<h2>Light wave</h2>
<p id="wh" class="hold{WHOLD}">Paused until midnight &middot; <a href="/wave?resume=1">Resume</a></p>
<div class="f row"><span class="x">Daylight curve <small id="wr"></small></span><label class="tg"><input type="checkbox" name="ce" value="1"{CECHK}><span></span></label></div>
<div class="wc"><svg id="wsv" viewBox="0 0 240 100" preserveAspectRatio="none">
<defs><linearGradient id="wg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#4f8cff" stop-opacity=".5"/><stop offset="1" stop-color="#4f8cff" stop-opacity="0"/></linearGradient></defs>
<path class="gl" d="M30,0V100M60,0V100M90,0V100M120,0V100M150,0V100M180,0V100M210,0V100M0,50H240"/>
<path id="wa" fill="url(#wg)" d="{WPATH}L240,100L0,100Z"/>
<path id="wl" class="ln" d="{WPATH}"/>
<line id="wn" class="nw" x1="{WNOW}" x2="{WNOW}" y1="0" y2="100"/>
</svg>
<div class="ax"><span style="left:0">00</span><span style="left:12.5%">03</span><span style="left:25%">06</span><span style="left:37.5%">09</span><span style="left:50%">12</span><span style="left:62.5%">15</span><span style="left:75%">18</span><span style="left:87.5%">21</span><span style="left:100%">24</span></div>
</div>
<div class="hrs">{WHOURS}</div>
<button type="button" class="btn alt sm jo" id="dl">Reset to daylight shape</button>
<div class="f row"><span class="x">Breathing pulse</span><label class="tg"><input type="checkbox" name="pe" value="1"{PECHK}><span></span></label></div>
<div class="two"><label>From<input type="time" name="ps" value="{PST}"></label><label>To<input type="time" name="pt" value="{PEN}"></label></div>
<div class="two"><label>Low %<input type="number" name="pl" min="0" max="100" value="{PL}"></label><label>High %<input type="number" name="ph" min="0" max="100" value="{PH}"></label><label>Seconds<input type="number" name="pp" min="0.5" max="60" step="0.5" value="{PP}"></label></div>
<button class="btn">Save wave</button>
</form>
</div>

<script>
var d=document,CH=['r','g','b'],q=[],busy=0;
function $(i){return d.getElementById(i);}
var f=$('f'),m=$('m'),pv=$('pv'),pw=$('pw');
d.documentElement.className='js';
function h2(n){n=(+n).toString(16);return n.length<2?'0'+n:n;}
function p2(n){return (n<10?'0':'')+n;}
function lv(p){return Math.round(p*255/100);}
function pc(v){return Math.round(v*100/255);}
function go(u,k,cb){
for(var i=0;i<q.length;i++)if(k&&q[i].k==k){q[i].u=u;return;}
q.push({u:u,k:k,cb:cb});run();
}
function run(){
if(busy||!q.length)return;
var r=q.shift(),x=new XMLHttpRequest();busy=1;
x.onreadystatechange=function(){
if(x.readyState!=4)return;
busy=0;
if(r.cb&&x.status==200){try{r.cb(JSON.parse(x.responseText));}catch(e){}}
run();
};
x.open('GET',r.u+'&x=1',true);x.timeout=4000;x.send();
}
function show(on){
var h='#',i,c;
for(i=0;i<3;i++){c=CH[i];h+=h2(m[c+'o'].checked?lv(m[c+'p'].value):0);$('m'+c).innerHTML=m[c+'p'].value+'%';}
pv.style.background=h;pv.style.boxShadow='0 0 28px '+h;$('hx').innerHTML=h;
$('bv').innerHTML=$('bs').innerHTML=f.br.value+'%';
d.body.className=on?'on':'off';pw.innerHTML=on?'ON':'OFF';pw.href='/set?on='+(on?0:1);
}
function wst(s){
$('wh').className='hold'+(s.wh?'':' no');
if(s.wa)$('bs').innerHTML=s.wb+'% wave';
}
function render(s){
var v=[s.r,s.g,s.b],i;
f.c.value='#'+h2(s.r)+h2(s.g)+h2(s.b);f.br.value=s.br;
for(i=0;i<3;i++){m[CH[i]+'p'].value=pc(v[i]);m[CH[i]+'o'].checked=(s.ch>>i)&1;}
for(i=0;i<s.p.length;i++){$('pc'+i).style.background='#'+s.p[i][0];$('ps'+i).style.background='#'+s.p[i][0];$('pt'+i).innerHTML=s.p[i][1]+'%';}
show(s.on);wst(s);
}
function col(){
var v=f.c.value,i;
for(i=0;i<3;i++){m[CH[i]+'p'].value=pc(parseInt(v.substr(1+2*i,2),16));m[CH[i]+'o'].checked=true;}
show(1);go('/set?c='+v.substr(1),'c');
}
function bri(){show(1);go('/set?on=1&br='+f.br.value,'b',wst);}
function mix(){
var u='/set?mx=1',h='#',i,c;
for(i=0;i<3;i++){c=CH[i];u+='&'+c+'p='+m[c+'p'].value+(m[c+'o'].checked?'&'+c+'o=1':'');h+=h2(lv(m[c+'p'].value));}
f.c.value=h;show(1);go(u,'m');
}
f.c.oninput=f.c.onchange=col;
f.br.oninput=f.br.onchange=bri;
for(var i=0;i<3;i++){m[CH[i]+'p'].oninput=m[CH[i]+'p'].onchange=m[CH[i]+'o'].onclick=mix;}
f.onsubmit=m.onsubmit=function(){return false;};
d.onclick=function(e){
e=e||window.event;
var a=e.target||e.srcElement,u;
while(a&&a.tagName!='A')a=a.parentNode;
u=a&&a.getAttribute('href');
if(!u||!/^\/(set|preset)\?/.test(u))return;
if(a.className=='sv'&&!confirm('Save the current light in this preset?'))return false;
go(u,0,render);return false;
};
var w=$('w'),bb=$('wsv'),dn=0,DL=[5,5,5,5,5,5,15,35,60,85,100,100,100,100,100,100,90,75,60,45,30,20,10,5];
function cl(v){return v<0?0:v>100?100:v;}
function Y(v){return (96-cl(v)*.92).toFixed(1);}
function path(){
var h=[],i,s,p0,p1,p2,p3;
for(i=0;i<24;i++)h[i]=cl(+w['h'+i].value||0);
s='M0,'+Y(h[0]);
for(i=0;i<24;i++){p0=h[(i+23)%24];p1=h[i];p2=h[(i+1)%24];p3=h[(i+2)%24];
s+='C'+(i*10+3.3)+','+Y(p1+(p2-p0)/6)+' '+(i*10+6.7)+','+Y(p2-(p3-p1)/6)+' '+(i*10+10)+','+Y(p2);}
$('wl').setAttribute('d',s);$('wa').setAttribute('d',s+'L240,100L0,100Z');
}
function setH(i,v){v=Math.round(cl(v));w['h'+i].value=v;$('wr').innerHTML=p2(i)+':00 &middot; '+v+'%';path();}
function drag(e){
var b=bb.getBoundingClientRect(),p=e.touches?e.touches[0]:e,i=Math.round((p.clientX-b.left)/b.width*24)%24;
if(i>=0)setH(i,(96-(p.clientY-b.top)/b.height*100)/.92);
if(e.preventDefault)e.preventDefault();
}
bb.onmousedown=function(e){dn=1;drag(e);};
d.onmousemove=function(e){if(dn)drag(e);};
d.onmouseup=bb.ontouchend=function(){dn=0;$('wr').innerHTML='';};
bb.ontouchstart=bb.ontouchmove=drag;
for(i=0;i<24;i++)w['h'+i].oninput=path;
$('dl').onclick=function(){for(var i=0;i<24;i++)setH(i,DL[i]);};
var t=new Date();
go('/time?s='+(t.getHours()*3600+t.getMinutes()*60+t.getSeconds()),0);
$('clk').innerHTML=$('tf').t.value=p2(t.getHours())+':'+p2(t.getMinutes());
var nx=((t.getHours()*60+t.getMinutes())/6).toFixed(1);$('wn').setAttribute('x1',nx);$('wn').setAttribute('x2',nx);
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

// v = 0-4095 LED level; 4095 drives the pin fully (the core turns the top value into 100 %)
void writePin(uint8_t pin, uint16_t v) {
  ledcWrite(pin, v);
}

// color (0-255) x brightness (per mille, wave included) -> 0-4095
void applyLeds() {
  uint32_t k = st.on ? waveBright() : 0;   // 0-1000
  writePin(PIN_R, (st.chOn & 1) ? st.r * k * PWM_MAX / 255000UL : 0);
  writePin(PIN_G, (st.chOn & 2) ? st.g * k * PWM_MAX / 255000UL : 0);
  writePin(PIN_B, (st.chOn & 4) ? st.b * k * PWM_MAX / 255000UL : 0);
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

// ---------- Light wave ----------
void loadWave() {
  bool ok = prefs.isKey("wv") && prefs.getBytes("wv", &wv, sizeof(Wave)) == sizeof(Wave);
  ok = ok && wv.magic == WAVE_MAGIC && wv.curveEn <= 1 && wv.pulseEn <= 1 &&
       wv.pStart < 1440 && wv.pEnd < 1440 && wv.pLow <= 100 && wv.pHigh <= 100 &&
       wv.pPeriod >= 1 && wv.pPeriod <= 120;
  for (uint8_t i = 0; i < 24; i++) ok = ok && wv.hour[i] <= 100;
  if (!ok) {
    wv = Wave{WAVE_MAGIC, 0, {}, 0, 20 * 60, 23 * 60, 20, 100, 8};
    memcpy(wv.hour, DAYLIGHT, sizeof(DAYLIGHT));
  }
}

bool waveOn() { return wv.curveEn || wv.pulseEn; }

// The curve from hour i to hour i+1 is a cubic Bezier through the two hour values,
// with control values from the neighbours (Catmull-Rom), clamped to 0-100 so the
// curve never leaves 0-100 %. The page draws exactly this curve.
void curveCtrl(uint8_t i, float& c1, float& c2) {
  float p0 = wv.hour[(i + 23) % 24], p1 = wv.hour[i];
  float p2 = wv.hour[(i + 1) % 24], p3 = wv.hour[(i + 2) % 24];
  c1 = constrain(p1 + (p2 - p0) / 6.0f, 0.0f, 100.0f);
  c2 = constrain(p2 - (p3 - p1) / 6.0f, 0.0f, 100.0f);
}

// Curve brightness, %, at ms after midnight
float curveAt(uint32_t ms) {
  uint8_t i = ms / 3600000UL;
  float t = (ms % 3600000UL) / 3600000.0f, u = 1.0f - t, c1, c2;
  curveCtrl(i, c1, c2);
  return u * u * u * wv.hour[i] + 3 * u * u * t * c1 + 3 * u * t * t * c2 +
         t * t * t * wv.hour[(i + 1) % 24];
}

// Is minute m inside the pulse window? Start == end means all day.
bool inPulse(uint16_t m) {
  if (!wv.pulseEn) return false;
  if (wv.pStart == wv.pEnd) return true;
  if (wv.pStart < wv.pEnd) return m >= wv.pStart && m < wv.pEnd;
  return m >= wv.pStart || m < wv.pEnd;          // window passes midnight
}

// The wave changes the light only with the light on, the clock set and no pause
bool waveActive() {
  if (!st.on || !clockSet || waveHold) return false;
  return wv.curveEn || inPulse(clockNowMs() / 60000);
}

// Brightness to show now, per mille. Computed, never stored, so a running wave
// doesn't write flash.
uint16_t waveBright() {
  uint32_t b = st.bright * 10;
  if (!clockSet || waveHold) return b;
  uint32_t ms = clockNowMs();
  if (wv.curveEn) b = curveAt(ms) * 10.0f + 0.5f;   // smooth curve through the hours
  if (inPulse(ms / 60000)) {
    uint32_t per = wv.pPeriod * 500UL;
    float w = (1.0f - cosf(2.0f * PI * (millis() % per) / per)) * 0.5f;
    w *= w;                                      // eye sees brightness ~squared: even breath
    b = b * (wv.pLow + (wv.pHigh - wv.pLow) * w) / 100.0f;
  }
  return b;
}

// Refresh the LEDs while the wave runs: 50 times a second for the pulse, once a
// second for the curve alone. One last refresh when it stops (pulse window ends,
// pause), so the light settles on the plain brightness.
void waveTick() {
  static uint32_t last = 0;
  static bool was = false;
  bool pulse = false, active = false;
  if (st.on && clockSet && !waveHold) {
    pulse = inPulse(clockNowMs() / 60000);
    active = pulse || wv.curveEn;
  }
  if (!active) {
    if (was) applyLeds();
    was = false;
    return;
  }
  was = true;
  uint32_t m = millis();
  if (m - last < (pulse ? 20u : 1000u)) return;
  last = m;
  applyLeds();
}

// Switch on/off when the clock reaches the set minutes. Only acts at that moment,
// so turning the light on or off by hand in between is kept.
void checkSchedule() {
  static int lastMin = -1;
  if (!clockSet) return;
  int now = clockNowMs() / 60000;
  if (now == lastMin) return;
  lastMin = now;
  if (now == 0 && waveHold) {                    // a new day: the wave takes over again
    waveHold = false;
    Serial.println("Wave: resumed at midnight");
  }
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

// Color the LEDs show for these values: switched-off channels dark
void effHex(char* buf, uint8_t r, uint8_t g, uint8_t b, uint8_t ch) {
  snprintf(buf, 7, "%02x%02x%02x", (ch & 1) ? r : 0, (ch & 2) ? g : 0, (ch & 4) ? b : 0);
}

// Light state as JSON; "p" lists each preset as [color it shows, brightness %].
// The page script redraws itself from this after a tap, without reloading.
void sendState() {
  char buf[240];
  int n = snprintf(buf, sizeof(buf), "{\"r\":%u,\"g\":%u,\"b\":%u,\"br\":%u,\"on\":%u,\"ch\":%u,"
                   "\"wa\":%u,\"wb\":%u,\"wh\":%u,\"p\":[",
                   st.r, st.g, st.b, st.bright, st.on, st.chOn,
                   waveActive(), (waveBright() + 5) / 10, waveHold);
  for (uint8_t i = 0; i < NUM_PRESETS; i++) {
    const Preset& p = st.preset[i];
    char h[7];
    effHex(h, p.r, p.g, p.b, p.chOn);
    n += snprintf(buf + n, sizeof(buf) - n, "%s[\"%s\",%u]", i ? "," : "", h, p.bright);
  }
  snprintf(buf + n, sizeof(buf) - n, "]}");
  server.sendHeader("Cache-Control", "no-store");
  server.send(200, "application/json", buf);
}

// ---------- Page output ----------
// The page goes out in pieces, with placeholders filled in on the way, so it
// never sits whole in RAM as a String being copied by replace().
static char outBuf[1436];   // one TCP segment per chunk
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
  else if (!strcmp(f, "PRESETS")) {          // one tile per slot: tap to use, Save below
    for (uint8_t i = 0; i < NUM_PRESETS; i++) {
      const Preset& p = st.preset[i];
      effHex(h, p.r, p.g, p.b, p.chOn);
      outf("<div><a class=\"pc\" id=\"pc%u\" href=\"/preset?n=%u\" style=\"background:#%s\"></a>"
           "<small>%u &middot; <span id=\"pt%u\">%u%%</span></small>",
           i, i + 1, h, i + 1, i, p.bright);
      outf("<a class=\"sv\" href=\"/preset?n=%u&amp;save=1\">Save</a></div>\n", i + 1);
    }
  }
  else if (!strcmp(f, "PSCHED")) {           // one schedule row per slot
    for (uint8_t i = 0; i < NUM_PRESETS; i++) {
      const Preset& p = st.preset[i];
      effHex(h, p.r, p.g, p.b, p.chOn);
      outf("<div class=\"f row\"><i id=\"ps%u\" style=\"background:#%s\"></i><span class=\"x\">Preset %u</span>"
           "<input type=\"time\" name=\"t%u\" value=\"%s\">",
           i, h, i + 1, i + 1, hhmm(p.at).c_str());
      outf("<label class=\"tg\"><input type=\"checkbox\" name=\"p%u\" value=\"1\"%s><span></span></label></div>\n",
           i + 1, p.en ? " checked" : "");
    }
  }
  else if (!strcmp(f, "BS")) {               // header: brightness now, wave included
    if (waveActive()) outf("%u%% wave", (waveBright() + 5) / 10);
    else outf("%u%%", st.bright);
  }
  else if (!strcmp(f, "WHOLD"))  out(waveHold ? "" : " no");
  else if (!strcmp(f, "CECHK"))  out(wv.curveEn ? " checked" : "");
  else if (!strcmp(f, "PECHK"))  out(wv.pulseEn ? " checked" : "");
  else if (!strcmp(f, "PST"))    out(hhmm(wv.pStart).c_str());
  else if (!strcmp(f, "PEN"))    out(hhmm(wv.pEnd).c_str());
  else if (!strcmp(f, "PL"))     outf("%u", wv.pLow);
  else if (!strcmp(f, "PH"))     outf("%u", wv.pHigh);
  else if (!strcmp(f, "PP"))     outf("%u%s", wv.pPeriod / 2, (wv.pPeriod & 1) ? ".5" : "");
  else if (!strcmp(f, "WPATH")) {            // curve chart: x 0-240 (10 per hour), y 4-96
    outf("M0,%.1f", 96 - wv.hour[0] * 0.92f);
    for (uint8_t i = 0; i < 24; i++) {
      float c1, c2;
      curveCtrl(i, c1, c2);
      outf("C%u.3,%.1f %u.7,%.1f %u,%.1f", i * 10 + 3, 96 - c1 * 0.92f, i * 10 + 6,
           96 - c2 * 0.92f, i * 10 + 10, 96 - wv.hour[(i + 1) % 24] * 0.92f);
    }
  }
  else if (!strcmp(f, "WNOW"))                // "now" line; off the chart until the clock is set
    outf("%.1f", clockSet ? clockNowMs() / 360000.0f : -10.0f);
  else if (!strcmp(f, "WHOURS")) {           // one input per hour
    for (uint8_t i = 0; i < 24; i++) {
      outf("<label>%02u<input type=\"number\" name=\"h%u\" min=\"0\" max=\"100\" value=\"%u\"></label>",
           i, i, wv.hour[i]);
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
  long br = argOr("br", st.bright, 0, 100);
  if (br != st.bright && waveOn() && !waveHold) {   // brightness by hand: pause the wave
    waveHold = true;
    Serial.println("Wave: paused until midnight");
  }
  st.bright = br;
  st.on     = argOr("on", st.on, 0, 1);
  applyLeds();
  markDirty();
  Serial.printf("[%lus] color %02x%02x%02x, %u%%, %s, channels %c%c%c\n", millis() / 1000,
                st.r, st.g, st.b, st.bright, st.on ? "on" : "off",
                (st.chOn & 1) ? 'R' : '-', (st.chOn & 2) ? 'G' : '-', (st.chOn & 4) ? 'B' : '-');

  if (server.hasArg("x")) {            // from the page script: answer with the new state
    sendState();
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
      if (waveOn()) waveHold = true;   // a preset sets brightness by hand: pause the wave
      usePreset(n - 1);
      Serial.printf("Preset %ld in use\n", n);
    }
  }
  if (server.hasArg("x")) {            // from the page script
    sendState();
    return;
  }
  server.sendHeader("Location", "/");
  server.send(303);
}

void handleWave() {
  if (server.hasArg("resume")) {
    waveHold = false;
    Serial.println("Wave: resumed");
  } else {
    wv.curveEn = server.hasArg("ce");            // unchecked box sends nothing
    for (uint8_t i = 0; i < 24; i++) {
      char n[4];
      snprintf(n, sizeof(n), "h%u", i);
      wv.hour[i] = argOr(n, wv.hour[i], 0, 100);
    }
    wv.pulseEn = server.hasArg("pe");
    int m = parseHHMM(server.arg("ps"));
    if (m >= 0) wv.pStart = m;
    m = parseHHMM(server.arg("pt"));
    if (m >= 0) wv.pEnd = m;
    wv.pLow  = argOr("pl", wv.pLow, 0, 100);
    wv.pHigh = argOr("ph", wv.pHigh, 0, 100);
    if (server.hasArg("pp")) {                   // seconds, 0.5 steps
      wv.pPeriod = constrain(lroundf(server.arg("pp").toFloat() * 2), 1, 120);
    }
    prefs.putBytes("wv", &wv, sizeof(Wave));     // only on save: rare flash writes
    waveHold = false;
    Serial.printf("Wave saved: curve %s, pulse %s %s-%s %u-%u%% every %.1fs\n",
                  wv.curveEn ? "on" : "off", wv.pulseEn ? "on" : "off",
                  hhmm(wv.pStart).c_str(), hhmm(wv.pEnd).c_str(), wv.pLow, wv.pHigh,
                  wv.pPeriod / 2.0f);
  }
  applyLeds();
  if (server.hasArg("x")) {
    sendState();
    return;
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
           "devices connected %u\nclock %s\nwave: curve %s, pulse %s, %s, brightness now %u%%\nreset: %s\n",
           __DATE__, __TIME__, millis() / 1000, (unsigned)freeHeap, (unsigned)maxBlock,
           freeHeap ? (unsigned)(100 - maxBlock * 100 / freeHeap) : 0u,
           (unsigned)WiFi.softAPgetStationNum(),
           clockSet ? hhmm(clockNowMs() / 60000).c_str() : "not set",
           wv.curveEn ? "on" : "off", wv.pulseEn ? "on" : "off",
           waveHold ? "paused" : (waveActive() ? "running" : "idle"), (waveBright() + 5) / 10,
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
  loadWave();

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
  route("/wave", handleWave);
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
  waveTick();
  saveIfNeeded();
  delay(1);                 // let the idle task run (keeps the watchdog fed)
}
