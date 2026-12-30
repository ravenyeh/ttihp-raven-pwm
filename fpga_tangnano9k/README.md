# Tang Nano 9K 預演

燒錄（OSS CAD Suite）：`openFPGALoader -b tangnano9k raven_pwm_tangnano9k.fs`，加 `-f` 可斷電保存。
燒好後不接線，板上 LED 就會呼吸。S1 是重置。

| Raven32 | Tang Nano 9K | 訊號 |
|---|---|---|
| IO18 | 25 | SCLK |
| IO23 | 26 | MOSI |
| IO5 | 27 | CS_N |
| IO21 | 28 | FAULT_N |
| IO34 | 29 | PWM_H |
| IO35 | 30 | PWM_L |
| IO32 | 33 | LOCKED |
| IO19 | 35 | MISO |
| GND | GND | 共地 |

外接 RGB LED：51 = R、53 = G、54 = B，各串 1 kΩ 到地。
79-86 腳是 1.8V，不要接 Raven32。`raven32_test.ino` 的 `CLK_HZ` 改成 `27e6`。
