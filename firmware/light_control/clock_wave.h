// Board clock, daily schedule and light wave. Ported from esp_32.ino.
#pragma once
#include <Arduino.h>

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

extern Wave wv;
extern bool waveHold;      // paused by a manual brightness change, until midnight (RAM only)
extern bool clockSet;

// Clock (time of day only). Set from the phone; lost on power loss.
uint32_t clockNowMs();
void setClock(uint32_t secOfDay);
String hhmm(uint16_t minutes);

void loadWave();
void resetWave();
void saveWave();
bool waveOn();
bool waveActive();
uint16_t waveBright();     // per mille, wave included
void waveTick();
void checkSchedule();

const char* resetReason();
