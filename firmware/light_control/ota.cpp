#include "ota.h"
#include "light.h"
#include <NimBLEDevice.h>
#include <ArduinoJson.h>
#include <Update.h>
#include <SHA2Builder.h>
#include <esp_ota_ops.h>

// Runs in the BLE host task (the write callbacks): the image goes to flash as it
// arrives, without a copy in RAM.
// The end step (SHA-256 check, Update.end(), which verifies the whole image,
// and the answer) runs in loop() instead, from otaTick(): the host task has a
// small 4 KB stack. The two tasks share the update's state under `lock`.
static NimBLECharacteristic* ctrl;
static SemaphoreHandle_t lock;
static volatile bool running    = false;
static volatile bool endPending = false;   // "end" received: otaTick() finishes the update
static uint16_t otaConn   = 0;
static uint32_t total     = 0;
static uint32_t received  = 0;
static uint32_t lastAck   = 0;
static volatile uint32_t lastData  = 0;    // millis() of the last data packet (or begin)
static volatile uint32_t restartAt = 0;
static char     wantSha[65];
static SHA256Builder sha;

const uint32_t ACK_EVERY = 16384;
const uint32_t IDLE_MS   = 30000;          // an update with no data this long is dropped

static void send(const char* json, uint16_t conn) {
  ctrl->notify((const uint8_t*)json, strlen(json), conn);
}

// Answers an error without touching an update that is running
static void reject(const char* msg, uint16_t conn) {
  char buf[64];
  snprintf(buf, sizeof(buf), "{\"ota\":\"error\",\"msg\":\"%s\"}", msg);
  send(buf, conn);
  Serial.printf("OTA error: %s\n", msg);
}

// Ends the running update. The phone sending it is told, whoever caused it.
static void fail(const char* msg, uint16_t conn) {
  bool was = running;
  if (running) Update.abort();
  running = false;
  endPending = false;
  reject(msg, conn);
  if (was && otaConn != conn) reject(msg, otaConn);
}

void otaBegin(NimBLECharacteristic* c) {
  ctrl = c;
  lock = xSemaphoreCreateMutex();
}

// A new image that has not been confirmed yet (see otaMarkValid()). Its slot
// is the one a new update would write: the only image to go back to.
static bool runningPendingVerify() {
  esp_ota_img_states_t state;
  return esp_ota_get_state_partition(esp_ota_get_running_partition(), &state) == ESP_OK &&
         state == ESP_OTA_IMG_PENDING_VERIFY;
}

static void control(JsonDocument& d, uint16_t conn, uint16_t mtu) {
  const char* op = d["op"] | "";

  if (!strcmp(op, "begin")) {
    if (running) {
      reject("busy", conn);   // another update is under way: leave it running
      return;
    }
    // A finished update waits for its restart: the next OTA slot is now the one
    // just set to boot, and a new begin would overwrite it. The same holds while
    // a freshly updated image is still pending (its first 15 s).
    if (restartAt || runningPendingVerify()) {
      reject("busy", conn);
      return;
    }
    uint32_t size = d["size"] | 0;
    const char* s = d["sha256"] | "";
    const esp_partition_t* next = esp_ota_get_next_update_partition(nullptr);
    if (!next || size == 0 || size > next->size) {
      fail("too big", conn);
      return;
    }
    if (strlen(s) != 64 || !Update.begin(size)) {
      fail("begin failed", conn);
      return;
    }
    strlcpy(wantSha, s, sizeof(wantSha));
    sha.begin();
    running  = true;
    otaConn  = conn;
    total    = size;
    received = 0;
    lastAck  = 0;
    lastData = millis();
    char buf[48];
    // data per packet: ATT payload (MTU - 3) minus the 4-byte offset, and the
    // whole packet within the 512-byte attribute limit
    unsigned chunk = mtu > 7 ? mtu - 7 : 16;
    if (chunk > 508) chunk = 508;
    snprintf(buf, sizeof(buf), "{\"ota\":\"ready\",\"chunk\":%u}", chunk);
    send(buf, conn);
    Serial.printf("OTA begin: %lu bytes, version %s\n", (unsigned long)size, d["ver"] | "?");

  } else if (!strcmp(op, "end")) {
    if (!running || conn != otaConn || endPending) return;
    if (received != total) {
      fail("end failed", conn);
      return;
    }
    endPending = true;        // otaTick() checks the SHA-256 and finishes

  } else if (!strcmp(op, "abort")) {
    if (running && conn == otaConn) fail("aborted", conn);
  }
}

void otaControl(const uint8_t* data, size_t len, uint16_t conn, uint16_t mtu) {
  JsonDocument d;
  if (deserializeJson(d, data, len)) return;
  xSemaphoreTake(lock, portMAX_DELAY);
  control(d, conn, mtu);
  xSemaphoreGive(lock);
}

// Packet: uint32 little-endian offset, then the data
static void dataPacket(const uint8_t* data, size_t len, uint16_t conn) {
  if (!running || endPending || conn != otaConn || len < 5) return;
  lastData = millis();
  uint32_t off = data[0] | (data[1] << 8) | (data[2] << 16) | ((uint32_t)data[3] << 24);
  if (off != received) {
    fail("bad offset", conn);
    return;
  }
  size_t n = len - 4;
  if (received + n > total || Update.write((uint8_t*)data + 4, n) != n) {
    fail("write failed", conn);
    return;
  }
  sha.add(data + 4, n);
  received += n;
  if (received - lastAck >= ACK_EVERY || received == total) {
    lastAck = received;
    char buf[40];
    snprintf(buf, sizeof(buf), "{\"ota\":\"ack\",\"off\":%lu}", (unsigned long)received);
    send(buf, conn);
  }
}

void otaData(const uint8_t* data, size_t len, uint16_t conn) {
  xSemaphoreTake(lock, portMAX_DELAY);
  dataPacket(data, len, conn);
  xSemaphoreGive(lock);
}

void otaDisconnected(uint16_t conn) {
  xSemaphoreTake(lock, portMAX_DELAY);
  if (running && conn == otaConn) {
    Update.abort();
    running = false;
    endPending = false;
    Serial.println("OTA error: disconnected");
  }
  xSemaphoreGive(lock);
}

// The end step, from loop() with the lock held: all bytes are in
static void finish() {
  endPending = false;
  sha.calculate();
  if (strcasecmp(sha.toString().c_str(), wantSha) != 0) {
    fail("sha mismatch", otaConn);
    return;
  }
  if (!Update.end(true)) {
    fail("end failed", otaConn);
    return;
  }
  running = false;
  send("{\"ota\":\"ok\"}", otaConn);
  Serial.println("OTA done, restarting");
  restartAt = millis() + 500;
  if (!restartAt) restartAt = 1;      // 0 means "no restart pending"
}

void otaTick() {
  // Unlocked reads only decide whether to take the lock; checked again under it
  if (endPending || (running && millis() - lastData >= IDLE_MS)) {
    xSemaphoreTake(lock, portMAX_DELAY);
    if (endPending) {
      finish();
    } else if (running && millis() - lastData >= IDLE_MS) {
      fail("timeout", otaConn);        // the phone stopped sending but kept the link
    }
    xSemaphoreGive(lock);
  }
  if (restartAt && (int32_t)(millis() - restartAt) >= 0) {
    saveNow();               // a change made in the last second would be lost
    ESP.restart();
  }
}

// The Arduino core marks a new image valid before setup() unless this says
// we check it ourselves. We do: see otaMarkValid().
extern "C" bool verifyRollbackLater() { return true; }

// A new image starts as "pending". If it restarts before this is called (a crash
// in setup, a boot loop), the bootloader goes back to the previous image. Called
// once the light has run for a while with BLE up. Harmless for an image that is
// already valid, or flashed over USB.
void otaMarkValid() {
  const esp_partition_t* run = esp_ota_get_running_partition();
  esp_ota_img_states_t state;
  if (esp_ota_get_state_partition(run, &state) == ESP_OK && state == ESP_OTA_IMG_PENDING_VERIFY) {
    esp_ota_mark_app_valid_cancel_rollback();
    Serial.println("OTA: new firmware confirmed");
  }
}
