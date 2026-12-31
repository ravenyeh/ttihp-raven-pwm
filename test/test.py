# SPDX-License-Identifier: Apache-2.0
import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer

SCLK, MOSI, CS_N, FAULT_N = 0, 1, 2, 3
DUTY, TOP, DEAD, CTRL = 0, 1, 2, 3
R, G, B, LED, RATE = 4, 5, 6, 7, 8
LED_PERIOD = 4224


class Chip:
    def __init__(self, dut):
        self.dut, self.pins = dut, (1 << CS_N) | (1 << FAULT_N)

    def pin(self, bit, v):
        self.pins = self.pins & ~(1 << bit) | (v << bit)
        self.dut.ui_in.value = self.pins

    def out(self):
        return int(self.dut.uo_out.value)

    async def start(self):
        d = self.dut
        cocotb.start_soon(Clock(d.clk, 20, unit="ns").start())
        d.ena.value, d.uio_in.value, d.rst_n.value = 1, 0, 0
        d.ui_in.value = self.pins
        await ClockCycles(d.clk, 10)
        d.rst_n.value = 1
        await ClockCycles(d.clk, 5)

    async def spi(self, word):
        rx = 0
        self.pin(CS_N, 0)
        await Timer(200, "ns")
        for k in range(15, -1, -1):
            self.pin(MOSI, word >> k & 1)
            await Timer(100, "ns")
            self.pin(SCLK, 1)
            rx = rx << 1 | (self.out() >> 5 & 1)
            await Timer(100, "ns")
            self.pin(SCLK, 0)
        await Timer(200, "ns")
        self.pin(CS_N, 1)
        await Timer(200, "ns")
        return rx & 0xFF

    async def write(self, addr, data):
        await self.spi(0x8000 | addr << 8 | data)

    async def read(self, addr):
        return await self.spi(addr << 8)

    async def sync(self):
        for _ in range(2000):
            await FallingEdge(self.dut.clk)
            if self.out() & 8:
                return
        assert False, "no SYNC pulse"

    async def measure(self):
        """One full period: (period, high, low) in clocks. Also checks no overlap."""
        await self.sync()
        await self.sync()
        per = hi = lo = 0
        while True:
            await FallingEdge(self.dut.clk)
            o = self.out()
            assert o & 3 != 3, "PWM_H and PWM_L on together"
            per, hi, lo = per + 1, hi + (o & 1), lo + (o >> 1 & 1)
            if o & 8:
                return per, hi, lo


async def boot(dut):
    c = Chip(dut)
    await c.start()
    return c


@cocotb.test()
async def test_registers(dut):
    c = await boot(dut)
    assert c.out() & 7 == 4, "must power up locked with outputs off"
    assert await c.read(0x7F) == 0xA5
    for a, v in ((DUTY, 0x5A), (TOP, 0xC3), (DEAD, 0x11)):
        await c.write(a, v)
        assert await c.read(a) == v


@cocotb.test()
async def test_pwm(dut):
    c = await boot(dut)
    await c.write(DUTY, 128)
    await c.write(CTRL, 1)
    await ClockCycles(dut.clk, 300)
    assert c.out() & 3 == 0, "run without unlock must stay off"
    await c.write(CTRL, 3)
    assert await c.measure() == (256, 123, 123)
    rng = random.Random(1)
    for _ in range(25):
        top, dead = rng.randint(40, 255), rng.randint(0, 7)
        duty = rng.randint(dead + 2, top - dead - 2)
        for a, v in ((TOP, top), (DEAD, dead), (DUTY, duty)):
            await c.write(a, v)
        assert await c.measure() == (top + 1, duty - dead - 1, top - duty - dead)
    await c.write(TOP, 63)
    await c.write(DUTY, 0)
    assert await c.measure() == (64, 0, 64)
    await c.write(DUTY, 255)
    assert await c.measure() == (64, 64, 0)


@cocotb.test()
async def test_fault(dut):
    c = await boot(dut)
    await c.write(DUTY, 128)
    await c.write(CTRL, 3)
    await c.measure()
    while not c.out() & 1:
        await FallingEdge(dut.clk)
    await Timer(3, "ns")
    c.pin(FAULT_N, 0)
    await Timer(5, "ns")
    assert c.out() & 3 == 0, "fault must cut outputs without a clock"
    c.pin(FAULT_N, 1)
    await ClockCycles(dut.clk, 600)
    assert c.out() & 7 == 4, "must stay locked"
    c.pin(FAULT_N, 0)
    await c.write(CTRL, 3)
    c.pin(FAULT_N, 1)
    await ClockCycles(dut.clk, 20)
    assert c.out() & 4, "cannot unlock while fault is active"
    await c.write(CTRL, 3)
    assert (await c.measure())[1] == 123


def on_time(level):
    return sum(g // 8 + 1 for g in range(level))


async def led_counts(dut):
    """Clocks each LED is on in one 4224-clock LED period."""
    for _ in range(9000):
        await FallingEdge(dut.clk)
        if int(dut.uio_out.value) & 8:
            break
    else:
        assert False, "no LED_SYNC"
    n = [0, 0, 0]
    for _ in range(4224):
        await FallingEdge(dut.clk)
        v = int(dut.uio_out.value)
        n = [n[i] + (v >> i & 1) for i in range(3)]
    return n


@cocotb.test()
async def test_led(dut):
    c = await boot(dut)
    await ClockCycles(dut.clk, 4224 * 200)
    assert min(await led_counts(dut)) > 0, "LEDs must breathe with no command"
    await c.write(8, 0)
    await c.write(7, 1)
    await ClockCycles(dut.clk, 4224 * 300)
    for a, v in ((4, 255), (5, 100), (6, 3)):
        await c.write(a, v)
        assert await c.read(a) == v
    await ClockCycles(dut.clk, 4224 * 2)
    assert await led_counts(dut) == [on_time(255), on_time(100), on_time(3)]


@cocotb.test()
async def test_narrow_and_full_duty(dut):
    """Pulses shorter than the dead time vanish; limits of the duty range."""
    c = await boot(dut)
    await c.write(TOP, 63)
    await c.write(DEAD, 7)
    await c.write(DUTY, 1)
    await c.write(CTRL, 3)
    for duty, high, low in ((1, 0, 55), (8, 0, 48), (9, 1, 47), (55, 47, 1), (56, 48, 0), (63, 55, 0)):
        await c.write(DUTY, duty)
        assert await c.measure() == (64, high, low), f"DUTY={duty}"
    await c.write(DEAD, 0)
    await c.write(DUTY, 32)
    assert await c.measure() == (64, 31, 31), "at least one clock of dead time"
    await c.write(DEAD, 4)
    await c.write(DUTY, 255)
    await c.write(TOP, 255)
    assert await c.measure() == (256, 250, 0), "TOP=255 cannot reach 100%"
    await c.write(TOP, 254)
    assert await c.measure() == (255, 255, 0), "TOP=254 reaches 100%"


@cocotb.test()
async def test_ena(dut):
    c = await boot(dut)
    await c.write(DUTY, 128)
    await c.write(CTRL, 3)
    await c.measure()
    dut.ena.value = 0
    await ClockCycles(dut.clk, 2)
    for _ in range(600):
        await FallingEdge(dut.clk)
        assert c.out() & 3 == 0, "ena low must keep both outputs off"


@cocotb.test()
async def test_no_glitches(dut):
    """Count every edge, also between clock edges. Matters for the gate-level run."""
    c = await boot(dut)
    for a, v in ((R, 255), (G, 200), (B, 90), (RATE, 0), (DUTY, 128), (CTRL, 3)):
        await c.write(a, v)
    await ClockCycles(dut.clk, 3 * LED_PERIOD)
    edges = {}

    async def count(name):
        while True:
            await RisingEdge(getattr(dut, name))
            edges[name] += 1

    pwm, led = ("pwm_h", "pwm_l", "raw", "sync"), ("led_r", "led_g", "led_b", "led_sync")
    await FallingEdge(dut.clk)
    tasks = []
    for name in pwm + led:
        edges[name] = 0
        tasks.append(cocotb.start_soon(count(name)))
    await ClockCycles(dut.clk, 4 * LED_PERIOD, FallingEdge)  # = 66 PWM periods
    for t in tasks:
        t.cancel()
    expected = {**dict.fromkeys(pwm, 66), **dict.fromkeys(led, 4)}
    wrong = {n: f"{edges[n]} instead of {expected[n]}" for n in edges if edges[n] != expected[n]}
    assert not wrong, f"rising edges: {wrong}"


@cocotb.test()
async def test_led_off_and_invert(dut):
    c = await boot(dut)
    for a, v in ((R, 255), (G, 255), (B, 255), (RATE, 0), (LED, 1)):
        await c.write(a, v)
    await ClockCycles(dut.clk, 8 * LED_PERIOD)
    lit = await led_counts(dut)
    assert min(lit) > 0, "LEDs must fade in"
    await c.write(LED, 5)  # on, inverted for common anode
    await ClockCycles(dut.clk, LED_PERIOD)
    assert max(await led_counts(dut)) < LED_PERIOD - min(lit), "inverted output must be low while lit"
    await c.write(LED, 0)
    await ClockCycles(dut.clk, 16 * LED_PERIOD)
    assert await led_counts(dut) == [0, 0, 0], "LEDs must fade out"
    await c.write(LED, 4)
    await ClockCycles(dut.clk, LED_PERIOD)
    assert await led_counts(dut) == [LED_PERIOD] * 3, "off and inverted must stay high"
