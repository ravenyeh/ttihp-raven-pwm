// 用 Raven32 測試 tt_um_raven_pwm。Arduino IDE，esp32 core 3.x，開發板選 ESP32 Dev Module。
#include <SPI.h>
#include "driver/pulse_cnt.h"
#include "soc/gpio_struct.h"

// Raven32 腳位（括號內是排針位置） → 晶片腳位
const int P_SCLK = 18;   // J2-10 → ui[0]
const int P_MOSI = 23;   // J2-17 → ui[1]
const int P_CS = 5;      // J2-9  → ui[2]
const int P_FAULT = 21;  // J2-13 → ui[3]
const int P_MISO = 19;   // J2-11 ← uo[5]
const int P_H = 34;      // J3-15 ← uo[0]
const int P_L = 35;      // J3-14 ← uo[1]
const int P_LOCK = 32;   // J3-13 ← uo[2]
const float CLK_HZ = 50e6;  // 要和測試板給晶片的時脈一致

enum { DUTY, TOP, DEAD, CTRL };
pcnt_unit_handle_t pc;
int fails = 0;

uint8_t spi(uint16_t w) {
  SPI.beginTransaction(SPISettings(1000000, MSBFIRST, SPI_MODE0));
  digitalWrite(P_CS, LOW);
  delayMicroseconds(1);
  uint16_t r = SPI.transfer16(w);
  delayMicroseconds(1);
  digitalWrite(P_CS, HIGH);
  SPI.endTransaction();
  delayMicroseconds(2);
  return r & 0xFF;
}
void wr(uint8_t a, uint8_t d) { spi(0x8000 | a << 8 | d); }
uint8_t rd(uint8_t a) { return spi(a << 8); }

void check(bool ok, const char *name) {
  Serial.printf("%s  %s\n", ok ? "PASS" : "FAIL", name);
  if (!ok) fails++;
}

float freqHz() {  // 硬體計數器數 20 ms 內的上升緣
  int n = 0;
  pcnt_unit_clear_count(pc);
  uint32_t t = micros();
  while (micros() - t < 20000) {}
  pcnt_unit_get_count(pc, &n);
  return n / 0.020f;
}

struct Share { float h, l; int both; };
Share sample() {  // 隨機時間點抽樣 20 萬次；H、L 在同一次讀取取得
  const int N = 200000;
  int h = 0, l = 0, b = 0;
  for (int i = 0; i < N; i++) {
    uint32_t v = GPIO.in1.val;  // GPIO32 以上
    bool H = v >> (P_H - 32) & 1, L = v >> (P_L - 32) & 1;
    h += H; l += L; b += H && L;
    for (volatile int k = esp_random() & 15; k > 0; k = k - 1) {}
  }
  return { 100.0f * h / N, 100.0f * l / N, b };
}

void testPwm(int top, int duty, int dead) {
  wr(TOP, top); wr(DEAD, dead); wr(DUTY, duty);
  delay(2);
  float f = freqHz(), f0 = CLK_HZ / (top + 1);
  Share s = sample();
  float h0 = 100.0f * (duty - dead - 1) / (top + 1), l0 = 100.0f * (top - duty - dead) / (top + 1);
  Serial.printf("\nTOP=%d DUTY=%d DEAD=%d\n  freq %.1f kHz (expect %.1f)\n  H %.2f%% (expect %.2f)  L %.2f%% (expect %.2f)\n",
                top, duty, dead, f / 1e3, f0 / 1e3, s.h, h0, s.l, l0);
  check(fabsf(f / f0 - 1) < 0.01f, "frequency");
  check(fabsf(s.h - h0) < 1.5f && fabsf(s.l - l0) < 1.5f, "duty");
  check(s.both == 0, "H and L never on together");
}

void setup() {
  Serial.begin(115200);
  delay(500);
  pinMode(P_CS, OUTPUT); digitalWrite(P_CS, HIGH);
  pinMode(P_FAULT, OUTPUT); digitalWrite(P_FAULT, HIGH);
  pinMode(P_H, INPUT); pinMode(P_L, INPUT); pinMode(P_LOCK, INPUT);
  SPI.begin(P_SCLK, P_MISO, P_MOSI, -1);

  pcnt_unit_config_t u = {};
  u.low_limit = -1; u.high_limit = 32000;
  ESP_ERROR_CHECK(pcnt_new_unit(&u, &pc));
  pcnt_chan_config_t c = {};
  c.edge_gpio_num = P_H; c.level_gpio_num = -1;
  pcnt_channel_handle_t ch;
  ESP_ERROR_CHECK(pcnt_new_channel(pc, &c, &ch));
  pcnt_channel_set_edge_action(ch, PCNT_CHANNEL_EDGE_ACTION_INCREASE, PCNT_CHANNEL_EDGE_ACTION_HOLD);
  pcnt_unit_enable(pc); pcnt_unit_clear_count(pc); pcnt_unit_start(pc);

  Serial.println("\n== Raven PWM bring-up ==");
  uint8_t id = rd(0x7F);
  Serial.printf("ID = 0x%02X\n", id);
  check(id == 0xA5, "chip answers with 0xA5");
  if (id != 0xA5) { Serial.println("STOP: check power, clock, project select, then SPI wiring"); return; }

  bool same = true;
  for (int v : { 0x00, 0xFF, 0x55, 0xAA }) { wr(DUTY, v); same &= rd(DUTY) == v; }
  check(same, "register write and read");

  digitalWrite(P_FAULT, LOW); delay(1); digitalWrite(P_FAULT, HIGH);
  check(digitalRead(P_LOCK), "locked after fault");
  wr(CTRL, 3);
  check(!digitalRead(P_LOCK), "unlock and run");

  testPwm(255, 128, 4);
  testPwm(255, 64, 4);
  testPwm(255, 128, 20);
  testPwm(63, 32, 1);

  digitalWrite(P_FAULT, LOW); delay(1);
  Share s = sample();
  check(s.h == 0 && s.l == 0, "fault turns both outputs off");
  digitalWrite(P_FAULT, HIGH); delay(1);
  s = sample();
  check(s.h == 0 && s.l == 0 && digitalRead(P_LOCK), "stays locked after fault clears");

  wr(TOP, 255); wr(DEAD, 4); wr(DUTY, 128); wr(CTRL, 3);  // 留著輸出給示波器看
  Serial.printf("\n%s  fails=%d\n", fails ? "RESULT: FAIL" : "RESULT: ALL PASS", fails);
}
void loop() {}
