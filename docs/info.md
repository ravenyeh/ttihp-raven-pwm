## How it works

An 8-bit counter is compared with a duty register to make a PWM signal, which drives two complementary outputs with programmable dead time. New settings load only at a period boundary, so changing them never produces a partial pulse.

`FAULT_N` low turns both outputs off without waiting for a clock and locks them. The chip also powers up locked. Outputs start only after an unlock command.

The RGB dimmer runs on its own. After reset it breathes with no command. Brightness follows an approximate square law, so steps look even. Fading is done by the chip, and it keeps running during a fault.

SPI mode 0, 16 bits, MSB first: `{write, address[6:0], data[7:0]}`. SCLK must be at most clk/8.

| Address | Name | Meaning | Reset |
|---|---|---|---|
| 0 | DUTY | High time before dead time, in clocks | 0 |
| 1 | TOP | Period = TOP + 1 clocks | 255 |
| 2 | DEAD | Dead time = DEAD + 1 clocks per edge | 4 |
| 3 | CTRL | bit 0 run, bit 1 unlock (self-clearing); reads back {locked = 0 / unlocked = 1, run} | 0 |
| 4, 5, 6 | R, G, B | Brightness, 0-255 | 64 |
| 7 | LED | bit 0 on, bit 1 breathe, bit 2 invert (common anode) | 3 |
| 8 | RATE | Fade step every RATE + 1 LED periods | 47 |
| other | ID | Reads 0xA5 | |

The LED period is 4224 clocks (11.8 kHz at 50 MHz). RATE = 47 fades in about 1 second.

At 50 MHz, TOP = 255 gives 195.3 kHz and TOP = 63 gives 781 kHz.

## How to test

0. Connect an LED with a 1 kohm series resistor from `LED_R` to ground. It breathes as soon as the chip has a clock and leaves reset.
1. Set the clock to 50 MHz, hold `CS_N` and `FAULT_N` high, then reset.
2. Read address 0x7F. 0xA5 means the chip and SPI work.
3. Write DUTY = 128 and CTRL = 3. `PWM_H` and `PWM_L` show 195.3 kHz, each high for 123 clocks.
4. Pull `FAULT_N` low. Both outputs drop and `LOCKED` rises.

If nothing appears, check `CLK_DIV2` first (clock and reset), then the ID, then `CNT0`-`CNT3`, then `RAW`.

## Usage notes

- **100% duty needs TOP = 254 or less.** The output is high while the counter is below DUTY, so with TOP = 255 the largest setting (DUTY = 255) still turns both outputs off for DEAD + 2 clocks in every period: 250 of 256 clocks high (97.7%) with the reset value DEAD = 4. For a steady high output, set TOP to 254 or less and DUTY above TOP.
- **Filter `FAULT_N` on the board.** It acts without a clock and has no filter in the chip, so a very short low pulse locks the outputs until the next unlock command (CTRL = 3). Add a pull-up resistor and a small RC filter close to the pin. The filter also delays the shutdown, so keep it faster than your power stage needs.
- **Do not share `MISO` with other SPI devices.** It is always driven, also while `CS_N` is high. Use a separate line or a buffer with an output enable.

## External hardware

An SPI host such as an ESP32 or the demo board's RP2040, and an oscilloscope. The outputs are logic signals: add a gate driver and MOSFETs before driving any load.
