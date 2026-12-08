// Firmware update over BLE (docs/protocol.md, "OTA").
#pragma once
#include <Arduino.h>

class NimBLECharacteristic;

void otaBegin(NimBLECharacteristic* ctrl);   // the ota_ctrl characteristic, for notifications
void otaControl(const uint8_t* data, size_t len, uint16_t conn, uint16_t mtu);
void otaData(const uint8_t* data, size_t len, uint16_t conn);
void otaDisconnected(uint16_t conn);
void otaTick();                              // restart after a finished update; also runs the end step and drops an idle update
void otaMarkValid();                         // this firmware booted fine: keep it
