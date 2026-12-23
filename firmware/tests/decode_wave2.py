"""Wire decoders for Wave-2 bus/industrial protocol proof firmware.

Runs each firmware image in the ISA golden model (sim.py), captures ALL
pins every core tick, attaches a peer model where the protocol needs one
(SPI/I2C/QSPI slaves), and decodes the protocol from the waveform --
values and timing checked against spec, not against firmware intent.
Usage: python3 firmware/tests/decode_wave2.py [proto ...]
"""
import os, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "firmware", "tools"))
from sim import Sim
from record_cosim import load_hex

# --------------------------------------------------------------------------
# peer models: callable(sim) run each tick before pin resolution; sees
# sim.pin_drv / sim.pdir / sim.cycle, sets sim.peer_drv {pin: 0/1/None}.
# Filled in per protocol below; PEERS maps proto -> factory() -> callable.
# --------------------------------------------------------------------------
PEERS = {}

def run_wave(proto, max_cycles=5_000_000):
    words = load_hex(os.path.join(ROOT, "test", "cosim", "hex", proto + ".hex"))
    sim = Sim(list(words))
    sim.rx_fifo = [0x00FF]
    sim.peer_drv = {}
    sim.pins_peer = PEERS[proto]() if proto in PEERS else None
    wave = []
    orig = sim._tick_delay
    def hooked():
        orig()
        wave.append(sim.pins_phys & 0xFF)
    sim._tick_delay = hooked
    n = 0
    while not sim.halted and n < max_cycles:
        n += sim.step()
    assert sim.halted, f"{proto}: did not halt after {n} cycles"
    return wave, sim.host_pop_tx_words(), len(wave)

def pin(wave, p):
    return [(v >> p) & 1 for v in wave]

def edges(w, level=None):
    """(cycle, new_level) for transitions in a 0/1 list."""
    out = []
    prev = w[0]
    for i, v in enumerate(w):
        if v != prev:
            if level is None or v == level:
                out.append((i, v))
            prev = v
    return out

def pulses(w, level):
    """(start, width) of runs at level."""
    out, start = [], None
    for i, v in enumerate(w):
        if v == level and start is None:
            start = i
        elif v != level and start is not None:
            out.append((start, i - start)); start = None
    if start is not None:
        out.append((start, len(w) - start))
    return out

def level_at(w, c):
    return w[min(c, len(w) - 1)]

def uart_decode(w, start_edge, bit_cycles, nbytes):
    """Decode 8N1 LSB-first bytes; start_edge = first start-bit cycle.
    Returns (bytes, list_of_start_edges). Samples mid-bit, re-syncs each
    byte to its start falling edge."""
    out, starts = [], []
    c = start_edge
    for _ in range(nbytes):
        starts.append(c)
        assert level_at(w, c + bit_cycles // 2) == 0, "start bit not low"
        byte = 0
        for k in range(8):
            byte |= level_at(w, c + bit_cycles + bit_cycles // 2 + k * bit_cycles) << k
        assert level_at(w, c + 9 * bit_cycles + bit_cycles // 2) == 1, "stop bit not high"
        out.append(byte)
        # next start: first falling edge at/after mid stop bit
        j = c + 9 * bit_cycles + bit_cycles // 2
        while j < len(w) - 1 and not (w[j] == 1 and w[j + 1] == 0):
            j += 1
        c = j + 1
    return out, starts

def crc16_modbus(data):
    crc = 0xFFFF
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ 0xA001 if crc & 1 else crc >> 1
    return crc

# --------------------------------------------------------------------------
def check_modbus():
    wave, tx, cyc = run_wave("modbus")
    w = pin(wave, 0)
    # first start-bit falling edge
    j = 10
    while not (w[j] == 1 and w[j + 1] == 0):
        j += 1
    first = j + 1
    # silent gap before: idle-high run ending at first start
    pre = pulses(w[:first], 1)[-1][1]
    assert pre >= 91140, f"pre-frame silent gap {pre} < 91140 (3.5 chars)"
    byts, starts = uart_decode(w, first, 2604, 8)
    data, crc_rx = byts[:6], byts[6] | (byts[7] << 8)
    assert data == [0x11, 0x03, 0x00, 0x6B, 0x00, 0x03], [hex(b) for b in data]
    crc = crc16_modbus(data)
    assert crc_rx == crc, f"CRC on wire {crc_rx:04X} != computed {crc:04X}"
    pitches = [starts[i + 1] - starts[i] for i in range(7)]
    assert all(26040 <= p <= 26120 for p in pitches), f"byte pitches {pitches}"
    # trailing silent gap: idle high from end of last stop bit
    frame_end = starts[-1] + 10 * 2604
    assert all(v == 1 for v in w[frame_end:frame_end + 91140]), "trailing gap < 3.5 chars"
    assert tx == [crc, 0x4D42, 0x4D44], [hex(t) for t in tx]
    baud = 50_000_000 / 2604
    return (f"frame 11 03 00 6B 00 03 + CRC {crc:04X} (lo first) verified, "
            f"bit 2604 cyc = {baud:.1f} baud (theory 19200, 2604.17 cyc), "
            f"byte pitches {pitches}, silent gaps pre={pre} post>=91140 cyc "
            f"(>=3.5 chars), cycles={cyc}")


def check_dali():
    wave, tx, cyc = run_wave("dali")
    w = pin(wave, 0)
    # frame starts at first falling edge (start bit 1 = low then high)
    j = 10
    while not (w[j] == 1 and w[j + 1] == 0):
        j += 1
    start = j + 1
    te = 20833  # half-bit: 416.67 us @50MHz (bit 833.33us = 41667 cyc)
    bits = []
    for i in range(17):
        first = level_at(w, start + i * 2 * te + te // 2)
        second = level_at(w, start + i * 2 * te + 3 * te // 2)
        assert (first, second) in ((0, 1), (1, 0)), f"bit {i} halves {(first, second)}"
        bits.append(1 if (first, second) == (0, 1) else 0)
    assert bits[0] == 1, "start bit != 1"
    addr = int("".join(map(str, bits[1:9])), 2)
    data = int("".join(map(str, bits[9:17])), 2)
    assert addr == 0x0A, f"addr byte {addr:02X} != 0A (short addr 5, S=0)"
    assert data == 0x64, f"data {data:02X} != 64"
    # every transition lies on the Te grid (loop overhead drift < 300 cyc)
    es = [c for c, _ in edges(w) if c >= start]
    resid = [abs((c - start) - round((c - start) / te) * te) for c in es]
    assert max(resid) < 300, f"edge off Te grid by {max(resid)} cyc"
    spacings = [es[i + 1] - es[i] for i in range(len(es) - 1)]
    assert all(abs(s / te - round(s / te)) * te < 300 and round(s / te) in (1, 2)
               for s in spacings), f"half-bit spacings {spacings}"
    # stop: idle high >= 4*Te after last bit cell (17 bits = 34 Te);
    # stop rise is the last edge, ~34Te after frame start (+loop drift)
    assert abs((es[-1] - start) - 34 * te) < 1000, f"stop rise at {es[-1]-start}"
    assert all(v == 1 for v in w[es[-1]:es[-1] + 4 * te]), "stop < 2 bits idle"
    assert tx == [0x0A64, 0xDA10, 0xDA12], [hex(t) for t in tx]
    frame_te = (es[-1] - start) / 34
    return (f"forward frame start=1 addr=0A (short5,S=0) data=64 Manchester "
            f"(1=low->high, 0=high->low) MSB first, Te measured {frame_te:.1f} cyc "
            f"(theory 20833, bit 41667 cyc = 1200 baud), stop >=4Te idle, cycles={cyc}")


# --------------------------------------------------------------------------
class QspiPeer:
    """Quad flash model: counts CLK rises under CS#; after 32 cmd/addr
    clocks + 8 dummy, presents data nibbles on CLK falling edges
    (IO0=pin3, IO1=pin4, IO2=pin0, IO3=pin1)."""
    DATA = [0xA5, 0x3C, 0xF0, 0x0F]
    def __init__(self):
        self.prev_clk, self.prev_cs = 0, 1
        self.rises, self.nib_idx = 0, 0
        self.nibbles = [n for b in self.DATA for n in (b >> 4, b & 0xF)]
    def __call__(self, sim):
        clk = (sim.pin_drv >> 2) & 1 if (sim.pdir >> 2) & 1 else 0
        cs = (sim.pin_drv >> 5) & 1 if (sim.pdir >> 5) & 1 else 1
        if cs:
            self.rises, self.nib_idx = 0, 0
            sim.peer_drv = {}
        else:
            if clk and not self.prev_clk:
                self.rises += 1
            if self.prev_clk and not clk:  # falling: present next nibble
                if self.rises >= 40 and self.nib_idx < 8:
                    n = self.nibbles[self.nib_idx]
                    self.nib_idx += 1
                    sim.peer_drv = {3: n & 1, 4: (n >> 1) & 1,
                                    0: (n >> 2) & 1, 1: (n >> 3) & 1}
                elif self.rises >= 48:
                    sim.peer_drv = {}
        self.prev_clk, self.prev_cs = clk, cs
PEERS["qspi"] = QspiPeer

def clk_rises(wave, clk_pin):
    w = pin(wave, clk_pin)
    return [c for c, v in edges(w) if v == 1]

def check_qspi():
    wave, tx, cyc = run_wave("qspi")
    rises = clk_rises(wave, 2)
    assert len(rises) == 48, f"CLK rises {len(rises)} != 48 (32 cmd/addr + 8 dummy + 8 quad)"
    assert all((wave[c] >> 5) & 1 == 0 for c in rises), "CLK rise while CS# high"
    cs_low = [(s, w) for s, w in pulses(pin(wave, 5), 0) if w > 1000]
    assert len(cs_low) == 1, f"CS# low segments {cs_low}"
    assert cs_low[0][0] < rises[0] and cs_low[0][0] + cs_low[0][1] > rises[-1]
    io0 = [ (wave[c] >> 3) & 1 for c in rises[:32] ]
    cmd_addr = [int("".join(map(str, io0[i:i+8])), 2) for i in range(0, 32, 8)]
    assert cmd_addr == [0x6B, 0x00, 0x10, 0x00], [hex(b) for b in cmd_addr]
    def nibble(c):
        v = wave[c]
        return ((v >> 3) & 1) | (((v >> 4) & 1) << 1) | ((v & 1) << 2) | (((v >> 1) & 1) << 3)
    dummy = [nibble(c) for c in rises[32:40]]
    assert dummy == [0] * 8, f"dummy nibbles driven {dummy}"
    nibs = [nibble(c) for c in rises[40:48]]
    data = [(nibs[i] << 4) | nibs[i+1] for i in range(0, 8, 2)]
    assert data == QspiPeer.DATA, [hex(b) for b in data]
    periods = [rises[i+1] - rises[i] for i in range(47)]
    assert all(75 <= p <= 120 for p in periods), f"CLK periods {sorted(set(periods))}"
    assert tx == QspiPeer.DATA + [0x5152, 0x5154], [hex(t) for t in tx]
    med = sorted(periods)[len(periods)//2]
    return (f"0x6B + addr 001000 1-bit on IO0, 8 dummy, quad data "
            f"{[hex(b) for b in data]} (IO0=pin3 IO1=pin4 IO2=pin0 IO3=pin1), "
            f"48 CLK rises under one CS# segment, CLK period median {med} cyc "
            f"(~{50_000_000/med/1000:.0f} kHz), cycles={cyc}")

def check_i2s():
    wave, tx, cyc = run_wave("i2s")
    rises = clk_rises(wave, 2)  # BCLK pin2
    assert len(rises) == 65, f"BCLK rises {len(rises)} != 65 (1 dummy + 4x16)"
    ws = [(wave[c] >> 0) & 1 for c in rises]   # WS pin0
    sd = [(wave[c] >> 3) & 1 for c in rises]   # SD pin3
    assert ws == [0]*16 + [1]*16 + [0]*16 + [1]*16 + [0], f"WS seq {ws}"
    # 1-BCLK delay: channel data = 16 SD samples after the WS-edge cell
    chans = []
    for idx in (0, 16, 32, 48):
        chans.append(int("".join(map(str, sd[idx+1:idx+17])), 2))
    assert chans == [0x1234, 0x5678, 0x9ABC, 0xDEF0], [hex(c) for c in chans]
    assert sd[0] == 0, "dummy delay cell SD != 0"
    periods = [rises[i+1] - rises[i] for i in range(64)]
    assert all(30 <= p <= 42 for p in periods), f"BCLK periods {sorted(set(periods))}"
    ws_period = rises[32] - rises[0]
    assert 32*30 <= ws_period <= 32*42, ws_period
    # SD/WS change only while BCLK low
    bclk = pin(wave, 2)
    for pp in (0, 3):
        for c, _ in edges(pin(wave, pp)):
            if c > rises[0] - 50:
                assert bclk[c] == 0 and bclk[c-1] == 0, f"pin{pp} changed while BCLK high @{c}"
    assert tx == [0x1234, 0x5678, 0x9ABC, 0xDEF0, 0x4932, 0x4934], [hex(t) for t in tx]
    med = sorted(periods)[32]
    return (f"L=1234 R=5678 L=9ABC R=DEF0 reconstructed (MSB first, 1-BCLK "
            f"delay after WS edge, SD/WS change on BCLK low, sample rising), "
            f"BCLK period median {med} cyc ({50_000_000/med/1e6:.2f} MHz), "
            f"16 BCLK/channel, WS period {ws_period} cyc = 32 BCLK "
            f"({50_000_000/ws_period/1000:.1f} kHz frame), cycles={cyc}")

# --------------------------------------------------------------------------
def crc8_smbus(data):
    crc = 0
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
    return crc

class SmbusPeer:
    """SMBus slave at 0x48: ACKs write bytes; on read returns
    0x3C + PEC. Watches SCL/SDA via pin_drv/pdir (open-drain:
    pin_drv bit 0 = drive low, 1 = released). Drives SDA low for
    ACK / data-0, releases for data-1."""
    def __init__(self):
        self.prev_scl, self.prev_sda = 1, 1
        self.phase = "idle"   # idle/recv/ack/tx/tx_ack
        self.bit_cnt, self.shift, self.first = 0, 0, True
        self.last_byte, self.addr_read = 0, False
        self.seen_rise, self.master_acked = False, False
        self.tx_queue, self.tx_byte, self.tx_rises, self.tx_idx = [], 0, 0, 0
    def _drive(self, sim, bit):
        sim.peer_drv = {7: 0} if bit == 0 else {}
    def _present_tx_bit(self, sim):
        self._drive(sim, (self.tx_byte >> (7 - self.tx_idx)) & 1)
    def __call__(self, sim):
        scl = 0 if ((sim.pdir >> 6) & 1 and ((sim.pin_drv >> 6) & 1) == 0) else 1
        master_low = (sim.pdir >> 7) & 1 and ((sim.pin_drv >> 7) & 1) == 0
        peer_low = sim.peer_drv.get(7, None) == 0
        sda = 0 if (master_low or peer_low) else 1
        start = scl == 1 and self.prev_sda == 1 and sda == 0
        stop = scl == 1 and self.prev_sda == 0 and sda == 1
        if start:
            self.phase, self.bit_cnt, self.shift, self.first = "recv", 0, 0, True
            sim.peer_drv = {}
        elif stop:
            self.phase = "idle"
            sim.peer_drv = {}
        elif scl == 1 and self.prev_scl == 0:  # SCL rising: sample
            if self.phase == "recv":
                self.shift = ((self.shift << 1) | sda) & 0xFF
                self.bit_cnt += 1
                if self.bit_cnt == 8:
                    self.last_byte = self.shift
                    if self.first:
                        self.addr_read = (self.shift == 0x91)
                        self.first = False
            elif self.phase == "ack":
                self.seen_rise = True
            elif self.phase == "tx":
                self.tx_rises += 1
            elif self.phase == "tx_ack":
                self.seen_rise = True
                self.master_acked = (sda == 0)
        elif scl == 0 and self.prev_scl == 1:  # SCL falling: drive
            if self.phase == "recv" and self.bit_cnt == 8:
                self._drive(sim, 0)  # ACK
                self.phase, self.seen_rise = "ack", False
            elif self.phase == "ack" and self.seen_rise:
                if self.addr_read:
                    pec = crc8_smbus([0x90, 0x02, 0x91, 0x3C])
                    self.tx_queue = [0x3C, pec]
                    self.tx_byte = self.tx_queue.pop(0)
                    self.tx_rises, self.tx_idx = 0, 0
                    self.phase = "tx"
                    self._present_tx_bit(sim)
                else:
                    sim.peer_drv = {}
                    self.phase, self.bit_cnt, self.shift = "recv", 0, 0
            elif self.phase == "tx":
                if self.tx_rises >= 8:
                    sim.peer_drv = {}  # release for master ACK/NACK
                    self.phase, self.seen_rise = "tx_ack", False
                elif self.tx_rises > 0:
                    self.tx_idx += 1
                    self._present_tx_bit(sim)
            elif self.phase == "tx_ack" and self.seen_rise:
                if self.master_acked and self.tx_queue:
                    self.tx_byte = self.tx_queue.pop(0)
                    self.tx_rises, self.tx_idx = 0, 0
                    self.phase = "tx"
                    self._present_tx_bit(sim)
                else:
                    sim.peer_drv = {}
                    self.phase = "idle"
        self.prev_scl = scl
        peer_low = sim.peer_drv.get(7, None) == 0
        self.prev_sda = 0 if (master_low or peer_low) else 1
PEERS["smbus"] = SmbusPeer

def i2c_decode(wave):
    """Returns (segments, scl_rises); segment = (kind, [(byte, ack_bit)])
    kind in start/rep_start/stop-terminated list in wire order."""
    scl, sda = pin(wave, 6), pin(wave, 7)
    segments, bits, rises = [], [], []
    in_txn = False
    for c in range(1, len(wave)):
        if scl[c] == 1 and sda[c-1] == 1 and sda[c] == 0:  # START / Sr
            if in_txn:
                segments.append(("rep_start", bits))
            in_txn, bits = True, []
        elif scl[c] == 1 and sda[c-1] == 0 and sda[c] == 1:  # STOP
            if in_txn:
                segments.append(("stop", bits))
            in_txn, bits = False, []
        elif in_txn and scl[c-1] == 0 and scl[c] == 1:
            bits.append(sda[c]); rises.append(c)
    out = []
    for kind, bits in segments:
        byts = []
        for i in range(0, len(bits) - 8, 9):  # complete byte+ACK groups only
            byts.append((int("".join(map(str, bits[i:i+8])), 2), bits[i+8]))
        out.append((kind, byts))
    return out, rises

def check_smbus():
    wave, tx, cyc = run_wave("smbus")
    segs, rises = i2c_decode(wave)
    pec_w = crc8_smbus([0x90, 0x01, 0xA5])
    pec_r = crc8_smbus([0x90, 0x02, 0x91, 0x3C])
    expect = [("stop", [(0x90,0),(0x01,0),(0xA5,0),(pec_w,0)]),
              ("rep_start", [(0x90,0),(0x02,0)]),
              ("stop", [(0x91,0),(0x3C,0),(pec_r,1)])]
    assert segs == expect, f"segments {segs} != {expect}"
    periods = [rises[i+1]-rises[i] for i in range(len(rises)-1)
               if rises[i+1]-rises[i] < 1000]
    med = sorted(periods)[len(periods)//2]
    assert 400 <= med <= 600, f"SCL period median {med}"
    assert tx == [0x3C, 1, pec_r, 0x5342, 0x5344], [hex(t) for t in tx]
    return (f"Write Byte 90 01 A5 PEC={pec_w:02X}, Read Byte 90 02 Sr 91 "
            f"-> 3C ACK PEC={pec_r:02X} NACK, all ACKs correct, PEC "
            f"CRC-8/0x07 verified both ways + firmware pec_ok=1, "
            f"SCL period median {med} cyc ({50_000_000/med/1000:.0f} kHz), cycles={cyc}")

def check_hd44780():
    wave, tx, cyc = run_wave("hd44780", max_cycles=3_000_000)
    e = pin(wave, 1)
    falls = [c for c, v in edges(e) if v == 0]
    nibs = [((wave[c] >> 2) & 0xF, wave[c] & 1) for c in falls]  # (D7..D4, RS)
    expect = [(3,0),(3,0),(3,0),(2,0),          # init by instruction -> 4-bit
              (2,0),(8,0),(0,0),(0xC,0),(0,0),(6,0),(0,0),(1,0),
              (4,1),(8,1),(6,1),(9,1)]          # "Hi" RS=1
    assert nibs == expect, f"nibbles {nibs}"
    widths = [w for s_, w in pulses(e, 1) if w > 5]
    assert len(widths) == 16 and all(23 <= w <= 100 for w in widths),         f"E high widths {widths} (spec >=450ns = 23 cyc)"
    assert falls[0] >= 750_000, f"first nibble at {falls[0]} < 15ms power-on wait"
    assert falls[1] - falls[0] >= 205_000, f"init wait1 {falls[1]-falls[0]} < 4.1ms"
    assert falls[2] - falls[1] >= 5_000, f"init wait2 {falls[2]-falls[1]} < 100us"
    assert falls[3] - falls[2] >= 5_000, f"init wait3 {falls[3]-falls[2]} < 100us"
    assert falls[12] - falls[11] >= 76_000, f"clear wait {falls[12]-falls[11]} < 1.52ms"
    for a, b in ((5,6),(7,8),(9,10),(13,14)):
        assert falls[b] - falls[a] >= 1_900, f"byte exec gap {falls[b]-falls[a]}"
    assert tx == [0x4869, 0x4844, 0x4846], [hex(t) for t in tx]
    return (f"init 3,3,3,2 then 28 0C 06 01, data 48 69 'Hi' RS=1, "
            f"E pulse {widths[0]} cyc (~1us, spec >=450ns), waits "
            f"power-on {falls[0]} cyc (>=15ms), {falls[1]-falls[0]} (>=4.1ms), "
            f"{falls[2]-falls[1]} (>=100us), clear {falls[12]-falls[11]} "
            f"(>=1.52ms), cycles={cyc}")

def check_apa102():
    wave, tx, cyc = run_wave("apa102")
    rises = clk_rises(wave, 2)  # CLK pin2, DATA pin3
    assert len(rises) == 192, f"CLK rises {len(rises)} != 192 (24 bytes)"
    bits = [(wave[c] >> 3) & 1 for c in rises]
    byts = [int("".join(map(str, bits[i:i+8])), 2) for i in range(0, 192, 8)]
    expect = ([0x00]*4 +
              [0xFF,0x00,0x00,0xFF, 0xF0,0xFF,0x00,0x00,
               0xE8,0x00,0xFF,0x00, 0xFF,0x12,0x34,0x56] +
              [0xFF]*4)
    assert byts == expect, [hex(b) for b in byts]
    for i in range(4):  # LED frame header 111 + brightness
        assert byts[4+4*i] >> 5 == 0b111, f"LED{i} header {byts[4+4*i]:08b}"
    periods = [rises[i+1]-rises[i] for i in range(191)]
    intra = [p_ for i, p_ in enumerate(periods) if (i+1) % 8 != 0]
    assert set(intra) == {10}, f"intra-byte CLK periods {sorted(set(intra))}"
    widths = [w for _, w in pulses(pin(wave, 2), 1) if w > 0]
    assert all(w >= 2 for w in widths), f"CLK high widths {sorted(set(widths))}"
    assert tx == [4, 0x4150, 0x4152], [hex(t) for t in tx]
    return (f"start 32x0, 4 LED frames (111+bright, B,G,R): "
            f"FF0000FF F0FF0000 E800FF00 FF123456, end 32x1 "
            f"(>=n/2=2 clocks), CLK period 10 cyc intra-byte = 5 MHz, "
            f"DATA sampled on rising CLK, cycles={cyc}")

# --------------------------------------------------------------------------
class SpiSlavePeer:
    """Mode-0 SPI slave engine: samples MOSI (pin3) on SCLK (pin2)
    rising edges under CS# (pin5) low, presents MISO (pin4) bits on
    falling edges / CS# fall. Subclass response_for(mosi_bytes) is
    called at each completed MOSI byte and may return MISO bytes to
    queue for the following byte slots."""
    def __init__(self):
        self.prev_clk, self.prev_cs = 0, 1
        self.bit_cnt, self.shift, self.mosi = 0, 0, []
        self.queue, self.miso_byte, self.miso_idx = [], 0xFF, 0
    def response_for(self, mosi):
        return None
    def _drive(self, sim):
        sim.peer_drv = {4: (self.miso_byte >> (7 - self.miso_idx)) & 1}
    def __call__(self, sim):
        clk = (sim.pin_drv >> 2) & 1 if (sim.pdir >> 2) & 1 else 0
        cs = (sim.pin_drv >> 5) & 1 if (sim.pdir >> 5) & 1 else 1
        mosi = (sim.pin_drv >> 3) & 1
        if cs and not self.prev_cs:
            sim.peer_drv = {}
        elif not cs and self.prev_cs:
            self.bit_cnt, self.shift, self.mosi = 0, 0, []
            self.queue, self.miso_byte, self.miso_idx = [], 0xFF, 0
            self._drive(sim)
        elif not cs:
            if clk and not self.prev_clk:
                self.shift = ((self.shift << 1) | mosi) & 0xFF
                self.bit_cnt += 1
                if self.bit_cnt == 8:
                    self.mosi.append(self.shift)
                    self.bit_cnt, self.shift = 0, 0
                    resp = self.response_for(list(self.mosi))
                    if resp:
                        self.queue.extend(resp)
            if self.prev_clk and not clk:
                self.miso_idx += 1
                if self.miso_idx == 8:
                    self.miso_idx = 0
                    self.miso_byte = self.queue.pop(0) if self.queue else 0xFF
                self._drive(sim)
        self.prev_clk, self.prev_cs = clk, cs

def spi_segments(wave):
    """[(cs_level, mosi_bytes, miso_bytes, rises)] grouped by CS# at
    each SCLK rising edge (MOSI pin3, MISO pin4 sampled at rise)."""
    rises = clk_rises(wave, 2)
    segs = []
    prev_c = None
    for c in rises:
        cs = (wave[c] >> 5) & 1
        # split on CS level change, or a CS#-high gap with no clocks
        gap_high = prev_c is not None and any(
            (wave[k] >> 5) & 1 for k in range(prev_c, c))
        if not segs or segs[-1][0] != cs or (gap_high and cs == 0):
            segs.append([cs, [], []])
        prev_c = c
        segs[-1][1].append((wave[c] >> 3) & 1)
        segs[-1][2].append((wave[c] >> 4) & 1)
    out = []
    for cs, mosi_bits, miso_bits in segs:
        def to_bytes(bits):
            return [int("".join(map(str, bits[i:i+8])), 2)
                    for i in range(0, len(bits) - 7, 8)]
        out.append((cs, to_bytes(mosi_bits), to_bytes(miso_bits), len(mosi_bits)))
    return out, rises

class SdPeer(SpiSlavePeer):
    """SD card in SPI mode: CMD0->01, CMD8->01+R7, CMD55->01,
    ACMD41->01 first then 00. One 0xFF delay byte before R1."""
    def __init__(self):
        super().__init__()
        self.acmd_count = 0
    def response_for(self, mosi):
        if len(mosi) != 6:
            return None
        cmd = mosi[0]
        if cmd == 0x40:
            return [0xFF, 0x01]
        if cmd == 0x48:
            return [0xFF, 0x01, 0x00, 0x00, 0x01, 0xAA]
        if cmd == 0x77:
            return [0xFF, 0x01]
        if cmd == 0x69:
            self.acmd_count += 1
            return [0xFF, 0x01 if self.acmd_count == 1 else 0x00]
        return [0xFF, 0xFF]
PEERS["sdspi"] = SdPeer

def crc7_sd(data):
    crc = 0
    for b in data:
        for k in range(7, -1, -1):
            bit = (b >> k) & 1
            crc = ((crc << 1) ^ (0x09 if ((crc >> 6) ^ bit) & 1 else 0)) & 0x7F
    return (crc << 1) | 1

def check_sdspi():
    wave, tx, cyc = run_wave("sdspi")
    segs, rises = spi_segments(wave)
    low = [(m, r) for cs, m, r, n in segs if cs == 0]
    high_clocks = [n for cs, m, r, n in segs if cs == 1]
    assert high_clocks[0] >= 74, f"init clocks CS# high {high_clocks[0]} < 74"
    expect_mosi = [
        [0x40,0,0,0,0,0x95,0xFF,0xFF],
        [0x48,0,0,0x01,0xAA,0x87,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF],
        [0x77,0,0,0,0,0x65,0xFF,0xFF],
        [0x69,0x40,0,0,0,0x77,0xFF,0xFF],
        [0x77,0,0,0,0,0x65,0xFF,0xFF],
        [0x69,0x40,0,0,0,0x77,0xFF,0xFF],
    ]
    expect_miso = [
        [0xFF]*7 + [0x01],
        [0xFF]*7 + [0x01,0x00,0x00,0x01,0xAA],
        [0xFF]*7 + [0x01],
        [0xFF]*7 + [0x01],
        [0xFF]*7 + [0x01],
        [0xFF]*7 + [0x00],
    ]
    assert [m for m, r in low] == expect_mosi, [[hex(b) for b in m] for m, r in low]
    assert [r for m, r in low] == expect_miso, [[hex(b) for b in r] for m, r in low]
    for m, r in low:  # CRC7 byte correct on every command frame
        assert crc7_sd(m[:5]) == m[5], f"CRC7 for {m[:5]}: {crc7_sd(m[:5]):02X} != {m[5]:02X}"
    periods = [rises[i+1]-rises[i] for i in range(len(rises)-1)
               if rises[i+1]-rises[i] < 1000]
    med = sorted(periods)[len(periods)//2]
    assert med >= 125, f"SCLK period {med} < 125 cyc (>400kHz init limit)"
    assert tx == [0x01,0x01,0x00,0x00,0x01,0xAA,2,0x00,0x5344,0x5346],         [hex(t) for t in tx]
    return (f"{high_clocks[0]} init clocks CS# high, CMD0 R1=01, CMD8 R1=01 "
            f"R7=000001AA, CMD55+ACMD41(HCS) x2 R1 01->00, CRC7 verified "
            f"on all frames (95/87/65/77), SCLK period median {med} cyc "
            f"({50_000_000/med/1000:.0f} kHz <= 400 kHz), cycles={cyc}")

class SpiFlashPeer(SpiSlavePeer):
    """SPI NOR flash: 0x9F -> EF 40 18; 0x03 addr -> DE AD BE EF."""
    def response_for(self, mosi):
        if len(mosi) == 1 and mosi[0] == 0x9F:
            return [0xEF, 0x40, 0x18]
        if len(mosi) == 1 and mosi[0] == 0x03:
            return [0xFF, 0xFF, 0xFF, 0xDE, 0xAD, 0xBE, 0xEF]
        return None
PEERS["spiflash"] = SpiFlashPeer

def check_spiflash():
    wave, tx, cyc = run_wave("spiflash")
    segs, rises = spi_segments(wave)
    low = [(m, r) for cs, m, r, n in segs if cs == 0]
    assert low == [([0x9F,0xFF,0xFF,0xFF], [0xFF,0xEF,0x40,0x18]),
                   ([0x03,0x00,0x10,0x00,0xFF,0xFF,0xFF,0xFF],
                    [0xFF,0xFF,0xFF,0xFF,0xDE,0xAD,0xBE,0xEF])], low
    periods = [rises[i+1]-rises[i] for i in range(len(rises)-1)
               if rises[i+1]-rises[i] < 100]
    med = sorted(periods)[len(periods)//2]
    assert 12 <= med <= 20, f"SCLK period median {med}"
    assert tx == [0xEF,0x40,0x18,0xDE,0xAD,0xBE,0xEF,0x5346,0x5348],         [hex(t) for t in tx]
    return (f"JEDEC 0x9F -> EF 40 18, Read 0x03 addr 001000 -> DE AD BE EF, "
            f"mode 0 MSB first, 2 CS# segments, SCLK period median {med} cyc "
            f"({50_000_000/med/1e6:.1f} MHz bit-bang bound), cycles={cyc}")

CHECKS = {"modbus": check_modbus, "dali": check_dali, "qspi": check_qspi, "i2s": check_i2s, "smbus": check_smbus, "hd44780": check_hd44780, "apa102": check_apa102, "sdspi": check_sdspi, "spiflash": check_spiflash}
if __name__ == "__main__":
    names = sys.argv[1:] or list(CHECKS)
    ok = True
    for n in names:
        try:
            print(f"[PASS] {n}: {CHECKS[n]()}")
        except AssertionError as e:
            ok = False
            print(f"[FAIL] {n}: {e}")
    sys.exit(0 if ok else 1)
