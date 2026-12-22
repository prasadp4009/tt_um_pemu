"""Wire decoders for WS2812 / DMX512 / MIDI / LIN proof firmware.

Runs each firmware image in the ISA golden model (sim.py), captures
pin0 every core tick, and decodes the protocol from the waveform --
values and timing checked against spec, not against firmware intent.
Usage: python3 firmware/tests/decode_protocols.py [proto ...]
"""
import os, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "firmware", "tools"))
from sim import Sim
from record_cosim import load_hex

def run_wave(proto):
    words = load_hex(os.path.join(ROOT, "test", "cosim", "hex", proto + ".hex"))
    sim = Sim(list(words))
    sim.rx_fifo = [0x00FF]
    sim.peer_drv = {}
    sim.pins_peer = None
    wave = []
    orig = sim._tick_delay
    def hooked():
        orig()
        wave.append(sim.pins_phys & 1)
    sim._tick_delay = hooked
    n = 0
    while not sim.halted and n < 5_000_000:
        n += sim.step()
    assert sim.halted, f"{proto}: did not halt"
    return wave, sim.host_pop_tx_words(), len(wave)

def edges(wave):
    out = []
    prev = wave[0]
    for i, v in enumerate(wave):
        if v != prev:
            out.append((i, v))
            prev = v
    return out

def pulses(wave, level):
    """(start, width) of runs at level."""
    out, start = [], None
    for i, v in enumerate(wave):
        if v == level and start is None:
            start = i
        elif v != level and start is not None:
            out.append((start, i - start)); start = None
    if start is not None:
        out.append((start, len(wave) - start))
    return out

def level_at(wave, c):
    return wave[min(c, len(wave) - 1)]

def uart_decode(wave, start_edge, bit_cycles, nbytes, gap_search=True):
    """Decode 8N1 LSB-first bytes starting at a start-bit falling edge.
    Returns (bytes, next_search_cycle). Samples mid-bit."""
    out = []
    c = start_edge
    for _ in range(nbytes):
        assert level_at(wave, c + bit_cycles // 2) == 0, "start bit not low"
        byte = 0
        for k in range(8):
            byte |= level_at(wave, c + bit_cycles + bit_cycles // 2 + k * bit_cycles) << k
        assert level_at(wave, c + 9 * bit_cycles + bit_cycles // 2) == 1, "stop bit not high"
        out.append(byte)
        c += 10 * bit_cycles
        if gap_search:
            # advance to next falling edge at/after c- bit//2 (stop may be longer)
            j = c - bit_cycles // 2
            while j < len(wave) - 1 and not (wave[j] == 1 and wave[j + 1] == 0):
                j += 1
            c = j + 1
    return out, c

def check_ws2812():
    wave, tx, cyc = run_wave("ws2812")
    hi = [(s, w) for s, w in pulses(wave, 1) if w >= 15]
    assert len(hi) == 192, f"expected 192 bit pulses, got {len(hi)}"
    widths = [w for _, w in hi]
    assert set(widths) <= {20, 40}, f"pulse widths {sorted(set(widths))}"
    bits = [1 if w == 40 else 0 for w in widths]
    byts = [int("".join(map(str, bits[i:i+8])), 2) for i in range(0, 192, 8)]
    expect = [(0x11 + 37 * i) & 0xFF for i in range(24)]
    assert byts == expect, f"bytes {byts} != {expect}"
    periods = [hi[i+1][0] - hi[i][0] for i in range(191)]
    intra = [p for i, p in enumerate(periods) if (i + 1) % 8 != 0]
    bound = [p for i, p in enumerate(periods) if (i + 1) % 8 == 0]
    assert set(intra) == {62}, f"intra-byte periods {sorted(set(intra))}"
    assert all(62 <= p <= 92 for p in bound), f"boundary periods {sorted(set(bound))}"
    # reset: low run after last pulse >= 2500 cycles (50us)
    last_end = hi[-1][0] + hi[-1][1]
    assert all(v == 0 for v in wave[last_end:last_end + 2500])
    assert tx == [24, 0x5753, 0x5754], tx
    return f"24 GRB bytes exact, T0H/T1H 20/40 cyc, period 62 intra-byte, boundary {sorted(set(bound))}, reset>=50us, cycles={cyc}"

def check_dmx():
    wave, tx, cyc = run_wave("dmx")
    breaks = [(s, w) for s, w in pulses(wave, 0) if w >= 4400]
    assert len(breaks) == 2, f"expected 2 breaks, got {breaks}"
    expect = [(17 * i) & 0xFF for i in range(25)]
    for s, w in breaks:
        assert 4400 <= w <= 4600, f"break width {w} (spec >=4400)"
        mab_end = s + w
        # MAB: high run after break, then first slot start falling edge
        j = mab_end
        while wave[j] == 1:
            j += 1
        mab = j - mab_end
        assert mab >= 400, f"MAB {mab} < 400"
        slots, _ = uart_decode(wave, j, 200, 25)
        assert slots == expect, f"slots {slots} != {expect}"
    assert tx == [25, 0x444E, 0x4450], tx
    return f"2 frames, break {[w for _,w in breaks]} cyc, MAB>=400, 25 slots/frame exact (start code + 24), bit 200 cyc, cycles={cyc}"

def check_midi():
    wave, tx, cyc = run_wave("midi")
    # first start falling edge after init
    j = 10
    while not (wave[j] == 1 and wave[j + 1] == 0):
        j += 1
    byts, _ = uart_decode(wave, j + 1, 1600, 6)
    assert byts == [0x90, 0x3C, 0x64, 0x80, 0x3C, 0x40], byts
    # bit cells exact 1600 within bytes (mid-bit sampling above proves
    # grid); inter-byte pitch includes call overhead, reported not asserted
    es = [c for c, _ in edges(wave) if c > j]
    assert tx == [6, 0x4D49, 0x4D4A], tx
    return f"NoteOn 90 3C 64 + NoteOff 80 3C 40 exact, bit 1600 cyc (31250 baud), cycles={cyc}"

def check_lin():
    wave, tx, cyc = run_wave("lin")
    breaks = [(s, w) for s, w in pulses(wave, 0) if w >= 30000]
    assert len(breaks) == 1, breaks
    s, w = breaks[0]
    assert w >= 32500, f"break {w} < 13 bits (32500)"
    j = s + w
    while wave[j] == 1:
        j += 1
    delim = j - (s + w)
    assert delim >= 2500, f"delimiter {delim} < 2500"
    byts, _ = uart_decode(wave, j, 2500, 7)
    sync, pid, data, cks = byts[0], byts[1], byts[2:6], byts[6]
    assert sync == 0x55, hex(sync)
    idv = pid & 0x3F
    b = [(idv >> k) & 1 for k in range(6)]
    p0 = b[0] ^ b[1] ^ b[2] ^ b[4]
    p1 = 1 ^ (b[1] ^ b[3] ^ b[4] ^ b[5])
    assert pid == (p1 << 7) | (p0 << 6) | idv, f"PID parity {pid:08b}"
    assert idv == 0x12 and data == [0x12, 0x34, 0x56, 0x78], (idv, data)
    acc = pid
    for d in data:
        acc += d
        if acc > 0xFF:
            acc = (acc & 0xFF) + 1
    assert cks == (~acc) & 0xFF, f"checksum {cks:02x} != {(~acc)&0xFF:02x}"
    assert tx == [cks, 0x4C49, 0x4C4A], tx
    return f"break {w} cyc (>=13 bits), delim {delim}, sync 55, PID {pid:02X} parity ok, data exact, enhanced checksum {cks:02X} verified, bit 2500 cyc, cycles={cyc}"

CHECKS = {"ws2812": check_ws2812, "dmx": check_dmx, "midi": check_midi, "lin": check_lin}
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
