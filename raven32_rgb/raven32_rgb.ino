// Raven32 控制晶片的 RGB 調光。序列埠 115200，輸入：
//   #FF8800  換顏色    b 呼吸    s 恆亮    0 熄滅    r20 漸變速度 0-255（越大越慢）
// 接線同 raven32_test。LED 接晶片 uio[0..2]，各串 1 kΩ 到地（共陰）。
#include <SPI.h>
const int P_SCLK = 18, P_MISO = 19, P_MOSI = 23, P_CS = 5, P_FAULT = 21;
enum { R = 4, G, B, LED, RATE };

uint8_t spi(uint16_t w) {
  SPI.beginTransaction(SPISettings(1000000, MSBFIRST, SPI_MODE0));
  digitalWrite(P_CS, LOW); delayMicroseconds(1);
  uint16_t r = SPI.transfer16(w);
  delayMicroseconds(1); digitalWrite(P_CS, HIGH);
  SPI.endTransaction(); delayMicroseconds(2);
  return r & 0xFF;
}
void wr(uint8_t a, uint8_t d) { spi(0x8000 | a << 8 | d); }

void setup() {
  Serial.begin(115200);
  Serial.setTimeout(50);
  pinMode(P_CS, OUTPUT); digitalWrite(P_CS, HIGH);
  pinMode(P_FAULT, OUTPUT); digitalWrite(P_FAULT, HIGH);
  SPI.begin(P_SCLK, P_MISO, P_MOSI, -1);
  delay(500);
  Serial.println(spi(0x7F00) == 0xA5 ? "chip OK" : "chip not found");
}

void loop() {
  if (!Serial.available()) return;
  String s = Serial.readStringUntil('\n');
  s.trim();
  if (s.length() == 7 && s[0] == '#') {
    long c = strtol(s.c_str() + 1, nullptr, 16);
    wr(R, c >> 16); wr(G, c >> 8 & 255); wr(B, c & 255);
  } else if (s == "b") wr(LED, 3);
  else if (s == "s") wr(LED, 1);
  else if (s == "0") wr(LED, 0);
  else if (s.startsWith("r")) wr(RATE, constrain(s.substring(1).toInt(), 0, 255));
  else { Serial.println("? #RRGGBB  b  s  0  rN"); return; }
  Serial.println("ok");
}
