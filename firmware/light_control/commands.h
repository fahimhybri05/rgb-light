// BLE command ops and the JSON the device sends (state, config, info).
// The JSON shapes are specified in docs/protocol.md; this file is the only
// place in the firmware that knows them.
#pragma once
#include <Arduino.h>
#include <ArduinoJson.h>

// Run one command. Returns nullptr on success, or the "err" value of the error notify.
// connHandle is the connection that sent it (the pin op keeps that phone's bond).
const char* runCommand(JsonObjectConst o, uint16_t connHandle);

// A wave written to wave characteristic `slot` (binary). Same return as runCommand.
const char* applyWaveBinary(uint8_t slot, const uint8_t* data, size_t len);

size_t buildState(char* buf, size_t size, uint16_t seq);
size_t buildConfig(char* buf, size_t size);
size_t buildInfo(char* buf, size_t size);

// Brightness in force now, %, wave included
uint8_t brightNowPct();
