"""Wire decoders + peer register models for Wave-3 RC/radio protocols.

SBUS / CRSF / FrSky S.Port (UART-style TX on pin0) and SX127x LoRa /
nRF24L01 / CC1101 SPI register control (pins 2/3/4/5, mode 0).
Radio claim shape: "drives the radio chip" -- register transactions
checked against a peer register model; NO RF claim.

Runs each firmware image in the ISA golden model (sim.py), captures
all pins every core tick, and decodes the protocol from the waveform
-- values and timing checked against spec, not firmware intent.
Usage: python3 firmware/tests/decode_wave3.py [proto ...]
"""
import os, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "firmware", "tools"))
from sim import Sim
from record_cosim import load_hex

CHANNELS = [172, 1811] + [992] * 14  # ch1, ch2, ch3..16 center


def pack_channels(ch):
    v = sum(c << (11 * i) for i, c in enumerate(ch))
    return [(v >> (8 * i)) & 0xFF for i in range(22)]


def unpack_channels(packed):
    assert len(packed) == 22
    v = sum(b << (8 * i) for i, b in enumerate(packed))
    return [(v >> (11 * i)) & 0x7FF for i in range(16)]


def crc8_dvbs2(data):
    c = 0
    for b in data:
        c ^= b
        for _ in range(8):
            c = ((c << 1) ^ 0xD5) & 0xFF if c & 0x80 else (c << 1) & 0xFF
    return c


def sport_crc(data):
    c = 0
    for b in data:
        c += b
        c += c >> 8
        c &= 0xFF
    return 0xFF - c


# ---------------------------------------------------------------- peers
class SpiPeer:
    """SPI slave peer: samples MOSI on SCLK rising, drives MISO bit
    presented at CS# fall / SCLK falling (mode 0). Subclasses supply
    first_byte() (MISO during byte 0) and next_byte(done, idx) (MISO
    during byte idx, given the just-completed MOSI byte), and may
    commit state in on_cs_rise(bytes)."""

    def __init__(self):
        self.prev_cs = 1
        self.prev_sclk = 0
        self.bytes = []       # completed MOSI bytes this transaction
        self.cur = 0
        self.bits = 0
        self.miso = 0
        self.transactions = []  # (mosi_bytes, miso_bytes) per CS# frame
        self.miso_bytes = []

    def first_byte(self):
        return 0x00

    def next_byte(self, done, idx):
        return 0x00

    def on_cs_rise(self, mosi_bytes):
        pass

    def _drive(self, sim):
        sim.peer_drv[4] = (self.miso >> (7 - self.bits)) & 1 if self.bits < 8 else 0

    def __call__(self, sim):
        cs = (sim.pin_drv >> 5) & 1 if (sim.pdir >> 5) & 1 else 1
        sclk = (sim.pin_drv >> 2) & 1 if (sim.pdir >> 2) & 1 else 0
        mosi = (sim.pin_drv >> 3) & 1
        if self.prev_cs == 1 and cs == 0:  # CS# fall: start transaction
            self.bytes = []
            self.miso_bytes = []
            self.cur = 0
            self.bits = 0
            self.miso = self.first_byte()
            self.miso_bytes.append(self.miso)
            self._drive(sim)
        elif cs == 0:
            if self.prev_sclk == 0 and sclk == 1:  # rising: sample MOSI
                self.cur = ((self.cur << 1) | mosi) & 0xFF
                self.bits += 1
            elif self.prev_sclk == 1 and sclk == 0:  # falling: present next
                if self.bits == 8:
                    done = self.cur
                    self.bytes.append(done)
                    self.cur = 0
                    self.bits = 0
                    self.miso = self.next_byte(done, len(self.bytes))
                    self.miso_bytes.append(self.miso)
                self._drive(sim)
        elif self.prev_cs == 0 and cs == 1:  # CS# rise: commit
            if self.bytes:
                self.on_cs_rise(list(self.bytes))
                self.transactions.append((list(self.bytes),
                                           self.miso_bytes[:len(self.bytes)]))
            sim.peer_drv[4] = 0
        self.prev_cs = cs
        self.prev_sclk = sclk


class LoraPeer(SpiPeer):
    """SX127x register model. Addr byte: write=addr|0x80, read=addr&0x7F.
    RegVersion 0x42 = 0x12."""

    def __init__(self):
        super().__init__()
        self.regs = {0x42: 0x12}
        self.addr = None
        self.write = False
        self.pending = []

    def next_byte(self, done, idx):
        if idx == 1:
            self.write = bool(done & 0x80)
            self.addr = done & 0x7F
            return 0x00 if self.write else self.regs.get(self.addr, 0x00)
        if self.write:
            self.pending.append((self.addr + idx - 2, done))
        return 0x00

    def on_cs_rise(self, mosi_bytes):
        for a, v in self.pending:
            self.regs[a] = v
        self.pending = []


class Nrf24Peer(SpiPeer):
    """nRF24L01 register model. STATUS (0x0E) is the first MISO byte
    of every transaction. Commands: R_REGISTER 0x00-0x1F,
    W_REGISTER 0x20-0x3F, FLUSH_TX 0xE1, NOP 0xFF."""

    STATUS = 0x0E

    def __init__(self):
        super().__init__()
        self.regs = {}
        self.cmd = None
        self.pending = []

    def first_byte(self):
        return self.STATUS

    def next_byte(self, done, idx):
        if idx == 1:
            self.cmd = done
            if done < 0x20:  # R_REGISTER
                return self.regs.get(done & 0x1F, 0x00)
            return 0x00
        if self.cmd is not None and 0x20 <= self.cmd <= 0x3F:
            self.pending.append(((self.cmd & 0x1F) + idx - 2, done))
        return 0x00

    def on_cs_rise(self, mosi_bytes):
        for a, v in self.pending:
            self.regs[a] = v
        self.pending = []


class Cc1101Peer(SpiPeer):
    """CC1101 register model. Status byte (CHIP_RDYn=0, IDLE) is the
    first MISO byte of every transaction. Header: write addr<0x30,
    read addr|0x80, status-register read addr|0xC0 (PARTNUM 0x30 ->
    0xF0 = 0x00, VERSION 0x31 -> 0xF1 = 0x14), strobes 0x30-0x3D."""

    def __init__(self):
        super().__init__()
        self.regs = {0x30: 0x00, 0x31: 0x14}
        self.hdr = None
        self.pending = []

    def first_byte(self):
        return 0x00  # CHIP_RDYn=0, STATE=IDLE, FIFO bytes=0

    def next_byte(self, done, idx):
        if idx == 1:
            self.hdr = done
            if done & 0x80:  # read (incl. status regs 0xF0/0xF1)
                return self.regs.get(done & 0x3F, 0x00)
            return 0x00
        if self.hdr is not None and not (self.hdr & 0x80) and self.hdr < 0x30:
            self.pending.append(((self.hdr & 0x3F) + idx - 2, done))
        return 0x00

    def on_cs_rise(self, mosi_bytes):
        if mosi_bytes and mosi_bytes[0] == 0x30:  # SRES: reset registers
            self.regs = {0x30: 0x00, 0x31: 0x14}
            self.pending = []
            return
        for a, v in self.pending:
            self.regs[a] = v
        self.pending = []


PEERS = {"lora": LoraPeer, "nrf24": Nrf24Peer, "cc1101": Cc1101Peer}


# ---------------------------------------------------------------- runner
def run_wave(proto):
    words = load_hex(os.path.join(ROOT, "test", "cosim", "hex", proto + ".hex"))
    sim = Sim(list(words))
    sim.rx_fifo = [0x00FF]
    sim.peer_drv = {}
    peer = PEERS[proto]() if proto in PEERS else None
    sim.pins_peer = peer
    wave = []
    orig = sim._tick_delay

    def hooked():
        orig()
        wave.append(sim.pins_phys & 0xFF)

    sim._tick_delay = hooked
    n = 0
    while not sim.halted and n < 5_000_000:
        n += sim.step()
    assert sim.halted, f"{proto}: did not halt"
    return wave, sim.host_pop_tx_words(), len(wave), peer


def pin_wave(wave, pin):
    return [(w >> pin) & 1 for w in wave]


# ---------------------------------------------------------------- UART
def uart_decode(wave, bit, nbytes, inverted=False, parity=False, stop_bits=1):
    """Decode LSB-first bytes on pin0 wave. Returns (bytes, starts).
    Samples mid-bit; asserts every in-frame edge lands on the bit grid
    (within 4 cycles), which pins the measured baud to the grid."""
    idle = 0 if inverted else 1
    start_lvl = 1 - idle
    cursor = 10  # R_ONE high pulse ends ~cyc9; idle set before first start
    out, starts = [], []
    total_bits = 1 + 8 + (1 if parity else 0) + stop_bits
    for _ in range(nbytes):
        j = cursor
        while j < len(wave) - 1 and not (wave[j] == idle and wave[j + 1] == start_lvl):
            j += 1
        assert j < len(wave) - 1, "start edge not found"
        s = j + 1
        starts.append(s)

        def sample(k):
            lvl = wave[min(s + k * bit + bit // 2, len(wave) - 1)]
            return lvl ^ (1 if inverted else 0)

        assert sample(0) == 0, "start bit wrong level"
        byte = 0
        for k in range(8):
            byte |= sample(1 + k) << k
        pos = 9
        if parity:
            p = sample(pos)
            expect = bin(byte).count("1") & 1  # even parity bit
            assert p == expect, f"parity {p} != {expect} for byte {byte:02X}"
            pos += 1
        for k in range(stop_bits):
            assert sample(pos + k) == 1, f"stop bit {k} wrong level"
        # baud grid: all edges inside the frame on bit boundaries
        for i in range(s + 1, min(s + total_bits * bit, len(wave))):
            if wave[i] != wave[i - 1]:
                off = (i - s) % bit
                assert off <= 4 or off >= bit - 4, \
                    f"edge at +{i - s} off {bit}-cycle grid by {off}"
        out.append(byte)
        cursor = s + (total_bits - stop_bits) * bit + bit // 2
    return out, starts


def check_sbus():
    wave, tx, cyc, _ = run_wave("sbus")
    byts, starts = uart_decode(pin_wave(wave, 0), 500, 25,
                               inverted=True, parity=True, stop_bits=2)
    assert byts[0] == 0x0F, f"header {byts[0]:02X}"
    assert byts[23] == 0x00 and byts[24] == 0x00, f"flags/end {byts[23:]}"
    ch = unpack_channels(byts[1:23])
    assert ch == CHANNELS, f"channels {ch} != {CHANNELS}"
    assert tx == [25, 0x5342, 0x5344], tx
    return (f"25B inverted 8E2 exact, parity ok all bytes, channels "
            f"ch1=172 ch2=1811 ch3-16=992 unpacked, bit 500 cyc "
            f"(100kbaud), cycles={cyc}")


def check_crsf():
    wave, tx, cyc, _ = run_wave("crsf")
    byts, starts = uart_decode(pin_wave(wave, 0), 119, 26)
    assert byts[0] == 0xC8 and byts[1] == 0x18 and byts[2] == 0x16, byts[:3]
    ch = unpack_channels(byts[3:25])
    assert ch == CHANNELS, f"channels {ch} != {CHANNELS}"
    crc = crc8_dvbs2(byts[2:25])
    assert byts[25] == crc, f"wire CRC {byts[25]:02X} != computed {crc:02X}"
    assert tx == [crc, 26, 0x4352, 0x4354], tx
    return (f"26B frame C8 18 16 + 22B channels exact (ch1=172 ch2=1811 "
            f"rest 992), firmware CRC8/DVB-S2 {crc:02X} verified, bit 119 "
            f"cyc (420168 baud, +0.04%), cycles={cyc}")


def check_sport():
    wave, tx, cyc, _ = run_wave("sport")
    # wire: 7E 1B [10 00 01 7D5E 7D5D 00 00 CRC] (stuffed after start)
    wire, starts = uart_decode(pin_wave(wave, 0), 868, 12, inverted=True)
    assert wire[0] == 0x7E and wire[1] == 0x1B, wire[:2]
    assert wire[5:9] == [0x7D, 0x5E, 0x7D, 0x5D], f"stuffing {wire[5:9]}"
    logical = []
    i = 2
    while i < len(wire):
        if wire[i] == 0x7D:
            logical.append(wire[i + 1] ^ 0x20)
            i += 2
        else:
            logical.append(wire[i])
            i += 1
    assert logical[:3] == [0x10, 0x00, 0x01], logical[:3]
    value = int.from_bytes(bytes(logical[3:7]), "little", signed=True)
    assert value == 0x00007D7E, hex(value)
    crc = sport_crc(logical[:7])
    assert logical[7] == crc, f"wire CRC {logical[7]:02X} != {crc:02X}"
    assert tx == [crc, 10, 0x5350, 0x5352], tx
    return (f"inverted 8N1, 7E 1B 10 appId 0x0100 value 0x00007D7E, "
            f"stuffing 7E->7D5E and 7D->7D5D on wire, firmware FrSky CRC "
            f"{crc:02X} verified, bit 868 cyc (57604 baud), cycles={cyc}")


# ---------------------------------------------------------------- SPI
def spi_decode(wave):
    """Decode SPI mode-0 transactions from all-pins wave. Returns list
    of (mosi_bytes, miso_bytes, sclk_periods, high_widths, low_widths).
    Ignores the boot transient before CS# is first driven high."""
    cs = pin_wave(wave, 5)
    sclk = pin_wave(wave, 2)
    mosi = pin_wave(wave, 3)
    miso = pin_wave(wave, 4)
    txns = []
    i = 0
    # skip until CS# first high (drivers enabled)
    while i < len(wave) and cs[i] == 0:
        i += 1
    while i < len(wave):
        # find CS# falling edge
        while i < len(wave) - 1 and not (cs[i] == 1 and cs[i + 1] == 0):
            i += 1
        if i >= len(wave) - 1:
            break
        start = i + 1
        rises, falls = [], []
        mosi_bits, miso_bits = [], []
        j = start
        while j < len(wave) and cs[j] == 0:
            if j > start and sclk[j - 1] == 0 and sclk[j] == 1:
                rises.append(j)
                mosi_bits.append(mosi[j])
                miso_bits.append(miso[j])
            if j > start and sclk[j - 1] == 1 and sclk[j] == 0:
                falls.append(j)
            j += 1
        end = j  # CS# high again
        assert len(mosi_bits) % 8 == 0 and mosi_bits, \
            f"transaction at {start}: {len(mosi_bits)} clocks"
        def to_bytes(bits):
            return [int("".join(map(str, bits[k:k + 8])), 2)
                    for k in range(0, len(bits), 8)]
        periods = [rises[k + 1] - rises[k] for k in range(len(rises) - 1)
                   if (k + 1) % 8 != 0]  # intra-byte only
        highs = [f - r for r, f in zip(rises, falls)]
        lows = [rises[k + 1] - falls[k] for k in range(len(falls) - 1)
                if (k + 1) % 8 != 0]
        assert sclk[start] == 0, "SCLK not low at CS# fall (mode 0)"
        txns.append((to_bytes(mosi_bits), to_bytes(miso_bits),
                     periods, highs, lows, start, end))
        i = end
    return txns


def check_spi_common(txns, expect_mosi, expect_miso):
    got_mosi = [t[0] for t in txns]
    got_miso = [t[1] for t in txns]
    assert got_mosi == expect_mosi, f"MOSI {got_mosi} != {expect_mosi}"
    assert got_miso == expect_miso, f"MISO {got_miso} != {expect_miso}"
    periods = sorted({p for t in txns for p in t[2]})
    highs = sorted({h for t in txns for h in t[3]})
    lows = sorted({l for t in txns for l in t[4]})
    assert periods == [11], f"SCLK intra-byte periods {periods}"
    assert highs == [8] and lows == [3], f"SCLK high {highs} low {lows}"
    return periods, highs, lows


def check_lora():
    wave, tx, cyc, peer = run_wave("lora")
    txns = spi_decode(wave)
    expect_mosi = [[0x42, 0x00], [0x81, 0x80], [0x86, 0xE4], [0x87, 0xC0],
                   [0x88, 0x00], [0x89, 0x8F], [0x01, 0x00]]
    expect_miso = [[0x00, 0x12], [0x00, 0x00], [0x00, 0x00], [0x00, 0x00],
                   [0x00, 0x00], [0x00, 0x00], [0x00, 0x80]]
    check_spi_common(txns, expect_mosi, expect_miso)
    frf = (peer.regs[0x06] << 16) | (peer.regs[0x07] << 8) | peer.regs[0x08]
    assert frf == 0xE4C000, hex(frf)
    assert abs(frf * 61.03515625 - 915e6) < 100, frf * 61.03515625
    assert peer.regs[0x01] == 0x80 and peer.regs[0x09] == 0x8F
    assert tx == [0x12, 0x80, 0x4C52, 0x4C54], tx
    return (f"7 txns exact: RegVersion=0x12, OpMode=0x80 LoRa sleep, "
            f"Frf=0xE4C000 (915MHz), PaConfig=0x8F, OpMode readback 0x80; "
            f"SCLK 11 cyc/bit (4.55MHz) high8/low3, cycles={cyc}")


def check_nrf24():
    wave, tx, cyc, peer = run_wave("nrf24")
    txns = spi_decode(wave)
    expect_mosi = [[0xFF], [0x20, 0x0E], [0x25, 76], [0x26, 0x06],
                   [0x05, 0xFF], [0xE1]]
    expect_miso = [[0x0E], [0x0E, 0x00], [0x0E, 0x00], [0x0E, 0x00],
                   [0x0E, 76], [0x0E]]
    check_spi_common(txns, expect_mosi, expect_miso)
    assert peer.regs[0x00] == 0x0E and peer.regs[0x05] == 76 \
        and peer.regs[0x06] == 0x06, peer.regs
    assert tx == [0x0E, 76, 0x4E52, 0x4E54], tx
    return (f"6 txns exact: STATUS=0x0E first MISO byte every txn, "
            f"CONFIG=0x0E, RF_CH=76 readback 76, RF_SETUP=0x06, "
            f"FLUSH_TX; SCLK 11 cyc/bit (4.55MHz) high8/low3, cycles={cyc}")


def check_cc1101():
    wave, tx, cyc, peer = run_wave("cc1101")
    txns = spi_decode(wave)
    expect_mosi = [[0x30], [0x00, 0x29], [0x0D, 0x23], [0x0E, 0x31],
                   [0x0F, 0x3B], [0x10, 0x8C], [0xF0, 0x00], [0xF1, 0x00],
                   [0x34]]
    expect_miso = [[0x00], [0x00, 0x00], [0x00, 0x00], [0x00, 0x00],
                   [0x00, 0x00], [0x00, 0x00], [0x00, 0x00], [0x00, 0x14],
                   [0x00]]
    check_spi_common(txns, expect_mosi, expect_miso)
    freq = (peer.regs[0x0D] << 16) | (peer.regs[0x0E] << 8) | peer.regs[0x0F]
    assert freq == 0x23313B, hex(freq)
    f_hz = freq * 26e6 / 65536
    assert abs(f_hz - 915e6) < 1000, f_hz
    assert peer.regs[0x00] == 0x29 and peer.regs[0x10] == 0x8C
    assert tx == [0x00, 0x14, 0x4342, 0x4344], tx
    return (f"9 txns exact: SRES, IOCFG2=0x29, FREQ=0x23313B "
            f"({f_hz/1e6:.4f}MHz), MDMCFG4=0x8C, PARTNUM=0x00 "
            f"VERSION=0x14 via 0xF0/0xF1, SRX; status byte first MISO; "
            f"SCLK 11 cyc/bit (4.55MHz) high8/low3, cycles={cyc}")


CHECKS = {"sbus": check_sbus, "crsf": check_crsf, "sport": check_sport, "lora": check_lora, "nrf24": check_nrf24, "cc1101": check_cc1101}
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
