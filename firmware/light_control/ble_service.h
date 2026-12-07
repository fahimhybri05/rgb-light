// BLE GATT server: advertising, pairing, the command queue and notifications.
// Layout and payloads: docs/protocol.md.
#pragma once
#include <Arduino.h>

void bleBegin();          // after loadState()/loadWave(); calls loadIdentity()
void bleTick();           // from loop(): run queued commands, send notifications

void bleStateChanged();   // state (and config) changed: notify soon, refresh advertising
void bleWaveChanged();    // only the wave moved the brightness: notify now and then
void bleNameChanged();    // device name changed: new advertising name
void blePinChanged(uint16_t keepConn);   // new passkey: drop every other bond and connection

uint8_t bleConnCount();
String bleMac();
void bleDeleteAllBonds();
