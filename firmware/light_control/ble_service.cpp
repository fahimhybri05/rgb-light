#include "ble_service.h"
#include "config.h"
#include "light.h"
#include "clock_wave.h"
#include "commands.h"
#include "ota.h"
#include <NimBLEDevice.h>
#include <ArduinoJson.h>

static NimBLEServer* server;
static NimBLECharacteristic *chState, *chCommand, *chConfig, *chInfo, *chOtaCtrl, *chOtaData, *chWave[WAVE_SLOTS];

// Commands are written by the BLE host task; loop() runs them, so the light's
// state is only ever changed from one task.
struct Cmd {
  uint16_t conn;
  ble_addr_t who;                      // the caller's identity address, taken while it is connected
  uint8_t  kind;                       // CMD_JSON, or CMD_WAVE0 + wave slot
  uint16_t len;
  char data[512];
};
enum : uint8_t { CMD_JSON, CMD_WAVE0 };   // CMD_WAVE0..CMD_WAVE0+2: wave slots 0-2
static QueueHandle_t cmdQueue;

static volatile bool stateFlag = false, waveFlag = false, nameFlag = false;
static uint32_t lastNotify = 0, lastWaveNotify = 0;
static uint16_t seq = 0;
static uint8_t lastWb = 255;

void bleStateChanged() { stateFlag = true; }
void bleWaveChanged()  { waveFlag = true; }
void bleNameChanged()  { nameFlag = true; }

uint8_t bleConnCount() { return server ? server->getConnectedCount() : 0; }

String bleMac() { return String(NimBLEDevice::getAddress().toString().c_str()); }

void bleDeleteAllBonds() { NimBLEDevice::deleteAllBonds(); }

// ---------- Advertising ----------
// Advertising packet: flags (3 bytes) + 128-bit service UUID (18) + manufacturer
// data (10) = 31 bytes, the maximum. The name goes in the scan response.
static void updateAdvertising() {
  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  char h[7];
  uint8_t r, g, b;
  currentColor(r, g, b);               // the wave's color when it sets one
  effHex(h, r, g, b, st.chOn);
  uint32_t c = strtoul(h, nullptr, 16);
  // byte 3: bit 0 on, bit 1 "needs time", so a phone can set the clock from
  // the background (a scan filter on this bit wakes the app)
  uint8_t flags = (st.on ? 1 : 0) | (clockNeedsTime() ? 2 : 0);
  uint8_t m[8] = {(uint8_t)(MFR_COMPANY_ID & 0xFF), (uint8_t)(MFR_COMPANY_ID >> 8), PROTO_VERSION,
                  flags, (uint8_t)(c >> 16), (uint8_t)(c >> 8), (uint8_t)c, brightNowPct()};
  NimBLEAdvertisementData ad;
  ad.setFlags(BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP);
  ad.addServiceUUID(NimBLEUUID(UUID_SERVICE));
  ad.setManufacturerData(m, sizeof(m));
  adv->setAdvertisementData(ad);
  NimBLEAdvertisementData sr;
  sr.setName(deviceName);
  adv->setScanResponseData(sr);
}

// Keep advertising while a slot is free, so another phone can connect too
static void advertiseIfFree() {
  if (bleConnCount() < CONFIG_BT_NIMBLE_MAX_CONNECTIONS && !NimBLEDevice::getAdvertising()->isAdvertising()) {
    NimBLEDevice::startAdvertising();
  }
}

// ---------- Callbacks ----------
// Pairing lockout (host task only)
const uint8_t  PAIR_MAX_FAILS   = 3;
const uint32_t PAIR_LOCK_MS     = 60000;
const uint32_t PAIR_LOCK_MAX_MS = 3600000;
static uint8_t  pairFails     = 0;
static bool     pairLocked    = false;
static uint32_t pairLockUntil = 0;
static uint32_t pairLockMs    = PAIR_LOCK_MS;

class ServerCB : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer* s, NimBLEConnInfo& ci) override {
    Serial.printf("[%lus] connected %s\n", millis() / 1000, ci.getAddress().toString().c_str());
    advertiseIfFree();
  }
  void onDisconnect(NimBLEServer* s, NimBLEConnInfo& ci, int reason) override {
    Serial.printf("[%lus] disconnected %s (reason %d)\n", millis() / 1000,
                  ci.getAddress().toString().c_str(), reason);
    otaDisconnected(ci.getConnHandle());
    advertiseIfFree();
  }
  // Each failed passkey pairing tells an attacker in range one bit of a fixed
  // passkey. After PAIR_MAX_FAILS failures in a row, pairing uses a random
  // passkey for a while (nothing can be learned, nothing succeeds); the lockout
  // doubles each time, up to an hour. Phones already paired reconnect with
  // their keys and are not affected.
  uint32_t onPassKeyDisplay() override {
    if (pairLocked && (int32_t)(millis() - pairLockUntil) < 0) {
      Serial.println("Pairing locked after failed attempts: try again later");
      return esp_random() % 1000000;
    }
    pairLocked = false;
    return passkey;
  }
  void onAuthenticationComplete(NimBLEConnInfo& ci) override {
    if (!ci.isEncrypted() || !ci.isAuthenticated()) {
      Serial.printf("Pairing failed with %s\n", ci.getAddress().toString().c_str());
      if (++pairFails >= PAIR_MAX_FAILS) {
        pairFails = 0;
        pairLocked = true;
        pairLockUntil = millis() + pairLockMs;
        Serial.printf("Pairing locked for %lu s\n", (unsigned long)(pairLockMs / 1000));
        pairLockMs = min(pairLockMs * 2, PAIR_LOCK_MAX_MS);
      }
      server->disconnect(ci.getConnHandle());
      return;
    }
    pairFails = 0;
    pairLockMs = PAIR_LOCK_MS;
    Serial.printf("Paired with %s\n", ci.getAddress().toString().c_str());
  }
};

// Commands (JSON) and wave writes (binary) share one queue, run in order by loop()
class CommandCB : public NimBLECharacteristicCallbacks {
  uint8_t kind;
 public:
  explicit CommandCB(uint8_t k) : kind(k) {}
  void onWrite(NimBLECharacteristic* c, NimBLEConnInfo& ci) override {
    NimBLEAttValue v = c->getValue();
    static Cmd cmd;                    // host task only: one at a time
    cmd.conn = ci.getConnHandle();
    cmd.who  = *ci.getIdAddress().getBase();
    cmd.kind = kind;
    cmd.len  = min((size_t)v.length(), sizeof(cmd.data));
    memcpy(cmd.data, v.data(), cmd.len);
    if (xQueueSend(cmdQueue, &cmd, 0) != pdTRUE) {
      static const char busy[] = "{\"err\":\"busy\"}";
      chState->notify((const uint8_t*)busy, sizeof(busy) - 1, ci.getConnHandle());
    }
  }
};

// info is built when read: uptime and heap change all the time
class InfoCB : public NimBLECharacteristicCallbacks {
  void onRead(NimBLECharacteristic* c, NimBLEConnInfo& ci) override {
    static char buf[512];              // host task only; off its small stack
    size_t n = buildInfo(buf, sizeof(buf));
    c->setValue((const uint8_t*)buf, n);
  }
};

class OtaCtrlCB : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c, NimBLEConnInfo& ci) override {
    NimBLEAttValue v = c->getValue();
    otaControl(v.data(), v.length(), ci.getConnHandle(), ci.getMTU());
  }
};

class OtaDataCB : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c, NimBLEConnInfo& ci) override {
    NimBLEAttValue v = c->getValue();
    otaData(v.data(), v.length(), ci.getConnHandle());
  }
};

// ---------- Setup ----------
void bleBegin() {
  cmdQueue = xQueueCreate(4, sizeof(Cmd));
  NimBLEDevice::init("");
  loadIdentity();                      // the default name needs the BLE MAC
  NimBLEDevice::setDeviceName(deviceName);
  NimBLEDevice::setPower(LC_TX_DBM);
  NimBLEDevice::setMTU(517);
  // Bonding, MITM protection (passkey) and Secure Connections
  NimBLEDevice::setSecurityAuth(true, true, true);
  NimBLEDevice::setSecurityIOCap(BLE_HS_IO_DISPLAY_ONLY);
  NimBLEDevice::setSecurityPasskey(passkey);

  server = NimBLEDevice::createServer();
  server->setCallbacks(new ServerCB());
  server->advertiseOnDisconnect(true);

  const uint32_t R  = NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::READ_ENC | NIMBLE_PROPERTY::READ_AUTHEN;
  const uint32_t W  = NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_ENC | NIMBLE_PROPERTY::WRITE_AUTHEN;
  const uint32_t WN = NIMBLE_PROPERTY::WRITE_NR | NIMBLE_PROPERTY::WRITE_ENC | NIMBLE_PROPERTY::WRITE_AUTHEN;

  NimBLEService* svc = server->createService(UUID_SERVICE);
  chState   = svc->createCharacteristic(UUID_STATE, R | NIMBLE_PROPERTY::NOTIFY, 512);
  chCommand = svc->createCharacteristic(UUID_COMMAND, W, 512);
  chConfig  = svc->createCharacteristic(UUID_CONFIG, R, 512);
  chInfo    = svc->createCharacteristic(UUID_INFO, R, 512);
  chOtaCtrl = svc->createCharacteristic(UUID_OTA_CTRL, W | NIMBLE_PROPERTY::NOTIFY, 160);
  chOtaData = svc->createCharacteristic(UUID_OTA_DATA, WN, 512);
  static const char* const WAVE_UUIDS[WAVE_SLOTS] = {UUID_WAVE, UUID_WAVE1, UUID_WAVE2};
  for (uint8_t i = 0; i < WAVE_SLOTS; i++) {
    chWave[i] = svc->createCharacteristic(WAVE_UUIDS[i], R | W, 512);
    chWave[i]->setCallbacks(new CommandCB(CMD_WAVE0 + i));
  }
  chCommand->setCallbacks(new CommandCB(CMD_JSON));
  chInfo->setCallbacks(new InfoCB());
  chOtaCtrl->setCallbacks(new OtaCtrlCB());
  chOtaData->setCallbacks(new OtaDataCB());
  otaBegin(chOtaCtrl);

  stateFlag = true;                    // fill state/config before the first read
  bleTick();
  updateAdvertising();
  NimBLEDevice::getAdvertising()->enableScanResponse(true);
  NimBLEDevice::startAdvertising();
  Serial.printf("BLE \"%s\" advertising, MAC %s, passkey %06lu\n", deviceName,
                bleMac().c_str(), (unsigned long)passkey);
}

// A new passkey: every other phone must pair again with it
static ble_addr_t cmdWho;              // caller of the command being run

void blePinChanged(uint16_t keepConn) {
  NimBLEDevice::setSecurityPasskey(passkey);
  // Taken when the command arrived: the caller may have left since, and its
  // bond must survive either way
  NimBLEAddress keepAddr(cmdWho);
  for (int i = NimBLEDevice::getNumBonds() - 1; i >= 0; i--) {
    NimBLEAddress a = NimBLEDevice::getBondedAddress(i);
    if (!(a == keepAddr)) NimBLEDevice::deleteBond(a);
  }
  for (uint16_t h : server->getPeerDevices()) {
    if (h != keepConn) server->disconnect(h);
  }
}

// ---------- Loop ----------
static void notifyError(const char* err, const char* op, uint16_t conn) {
  // The op comes from the phone: keep only plain characters, so the reply is valid JSON
  char safe[17];
  size_t k = 0;
  for (const char* p = op ? op : ""; *p && k < sizeof(safe) - 1; p++) {
    if (isalnum((unsigned char)*p) || *p == '_') safe[k++] = *p;
  }
  safe[k] = 0;
  op = safe;
  char buf[96];
  int n = snprintf(buf, sizeof(buf), "{\"err\":\"%s\",\"op\":\"%s\"}", err, op);
  chState->notify((const uint8_t*)buf, n, conn);
  Serial.printf("Command error: %s (%s)\n", err, op ? op : "");
}

static void runQueued() {
  Cmd cmd;
  while (xQueueReceive(cmdQueue, &cmd, 0) == pdTRUE) {
    if (cmd.kind >= CMD_WAVE0) {
      const char* err = applyWaveBinary(cmd.kind - CMD_WAVE0, (const uint8_t*)cmd.data, cmd.len);
      if (err) {
        notifyError(err, "wave", cmd.conn);
        bleStateChanged();             // the rejected bytes are in the characteristic: put the wave back
      }
      continue;
    }
    JsonDocument doc;
    if (deserializeJson(doc, cmd.data, cmd.len) || !doc.is<JsonObject>()) {
      notifyError("bad json", "", cmd.conn);
      continue;
    }
    JsonObjectConst o = doc.as<JsonObjectConst>();
    cmdWho = cmd.who;
    const char* err = runCommand(o, cmd.conn);
    if (err) notifyError(err, o["op"] | "", cmd.conn);
  }
}

void bleTick() {
  runQueued();
  uint32_t now = millis();
  // the "needs time" bit also changes with time alone (a day without a sync)
  static uint32_t lastClockCheck = 0;
  static bool advNeedsTime = false;
  if (now - lastClockCheck >= 10000) {
    lastClockCheck = now;
    bool n = clockNeedsTime();
    if (n != advNeedsTime) {
      advNeedsTime = n;
      updateAdvertising();
    }
  }
  if (nameFlag) {
    nameFlag = false;
    NimBLEDevice::setDeviceName(deviceName);
    stateFlag = true;
  }
  if (waveFlag && !stateFlag && now - lastWaveNotify >= WAVE_NOTIFY_MS) {
    waveFlag = false;
    if (brightNowPct() != lastWb) stateFlag = true;   // the wave moved the brightness shown
    lastWaveNotify = now;
  }
  if (stateFlag && now - lastNotify >= NOTIFY_MIN_MS) {
    stateFlag = false;
    lastNotify = now;
    lastWb = brightNowPct();
    char buf[512];
    size_t n = buildState(buf, sizeof(buf), ++seq);
    chState->setValue((const uint8_t*)buf, n);
    chState->notify();
    n = buildConfig(buf, sizeof(buf));
    chConfig->setValue((const uint8_t*)buf, n);
    static uint8_t wbuf[WAVE_BIN_MAX];
    for (uint8_t i = 0; i < WAVE_SLOTS; i++) chWave[i]->setValue(wbuf, waveEncode(waves[i], wbuf));
    updateAdvertising();
  }
}
