"""Wire decoders for Wave-1 timing-showcase proof firmware.

Runs each firmware image in the ISA golden model (sim.py), captures ALL
pins every core tick, and decodes the protocol from the waveform --
values and timing checked against the protocol spec, not firmware intent.
Peer models (DHT22 / quadrature / HX711) live here and are shared with
record_wave1.py so the golden trace and the decoder see the same peer.
Usage: python3 firmware/tests/decode_wave1.py [proto ...]
50 MHz core: 1 cycle = 20 ns.
"""
import os, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "firmware", "tools"))
from sim import Sim
from record_cosim import load_hex

# ---------------------------------------------------------------- peers
def peer_dht22():
    """DHT22 sensor on pin0 (open-drain, pull-up). Waits for host start
    (low >= 10000 cycles then release), waits 30us, then 80us low /
    80us high, then 40 bits MSB first: 50us low, 27us high = 0,
    70us high = 1. Payload humidity 45.2% (452), temp 23.5C (235),
    checksum = sum of first 4 bytes & 0xFF."""
    payload = [0x01, 0xC4, 0x00, 0xEB]
    payload.append(sum(payload) & 0xFF)
    bits = [(b >> k) & 1 for b in payload for k in range(7, -1, -1)]
    st = {"phase": "idle", "low_start": None, "t0": None, "segs": []}
    def peer(sim):
        drv = sim.pin_drv & 1
        if st["phase"] == "idle":
            sim.peer_drv = {0: None}
            if drv == 0 and (sim.pdir & 1):
                if st["low_start"] is None:
                    st["low_start"] = sim.cycle
            elif drv == 1 and st["low_start"] is not None:
                if sim.cycle - st["low_start"] >= 10000:
                    # host released: build segment schedule from now
                    segs = []
                    t = sim.cycle + 1500          # 30us host-release delay
                    segs.append((t, 0)); t += 4000  # 80us response low
                    segs.append((t, None)); t += 4000  # 80us response high
                    for bit in bits:
                        segs.append((t, 0)); t += 2500   # 50us bit low
                        segs.append((t, None)); t += 3500 if bit else 1350
                    segs.append((t, 0)); t += 2500  # trailing low
                    segs.append((t, None))
                    st["segs"] = segs
                    st["phase"] = "reply"
                st["low_start"] = None
        else:
            cur = None
            for start, lvl in st["segs"]:
                if sim.cycle >= start:
                    cur = lvl
                else:
                    break
            sim.peer_drv = {0: cur}
    return peer

def peer_quadrature():
    """Rotary encoder A=pin1, B=pin2. Gray sequence, A leads B = CW:
    (A,B) 00->10->11->01->00 ... 8 CW detents (32 transitions) then
    4 CCW detents (16 transitions), one transition every 200 cycles
    starting at cycle 1000."""
    cw = [(0, 0), (1, 0), (1, 1), (0, 1)]
    seq = [cw[0]]
    idx = 0
    for _ in range(32):
        idx = (idx + 1) % 4
        seq.append(cw[idx])
    for _ in range(16):
        idx = (idx - 1) % 4
        seq.append(cw[idx])
    def peer(sim):
        if sim.cycle < 1000:
            k = 0
        else:
            k = min(1 + (sim.cycle - 1000) // 200, len(seq) - 1)
        a, b = seq[k]
        sim.peer_drv = {1: a, 2: b}
    return peer

def peer_hx711():
    """HX711 ADC: DOUT=pin1, SCK=pin0 (firmware). DOUT low = ready.
    On each SCK rising edge present the next data bit MSB first
    (value 0x0ABCDE, 24 bits); on the 25th (gain-select) pulse DOUT
    goes high (not ready)."""
    value = 0x0ABCDE
    bits = [(value >> k) & 1 for k in range(23, -1, -1)]
    st = {"prev_sck": 0, "count": 0, "dout": 0}
    def peer(sim):
        sck = sim.pin_drv & 1
        if sck == 1 and st["prev_sck"] == 0:
            if st["count"] < 24:
                st["dout"] = bits[st["count"]]
            else:
                st["dout"] = 1
            st["count"] += 1
        st["prev_sck"] = sck
        sim.peer_drv = {1: st["dout"]}
    return peer

PEERS = {"dht22": peer_dht22, "quadrature": peer_quadrature,
         "hx711": peer_hx711}

# ---------------------------------------------------------------- harness
def run_wave(proto):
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
    while not sim.halted and n < 8_000_000:
        n += sim.step()
    assert sim.halted, f"{proto}: did not halt"
    return wave, sim.host_pop_tx_words(), len(wave)

def pin_wave(wave, pin):
    return [(w >> pin) & 1 for w in wave]

def pulses(wave, level):
    """(start, width) of runs at level in a 0/1 list."""
    out, start = [], None
    for i, v in enumerate(wave):
        if v == level and start is None:
            start = i
        elif v != level and start is not None:
            out.append((start, i - start)); start = None
    if start is not None:
        out.append((start, len(wave) - start))
    return out

def edges(wave):
    """(cycle, new_level) for every transition in a 0/1 list."""
    out = []
    prev = wave[0]
    for i, v in enumerate(wave):
        if v != prev:
            out.append((i, v))
            prev = v
    return out

# ---------------------------------------------------------------- dshot
def check_dshot():
    wave, tx, cyc = run_wave("dshot")
    w = pin_wave(wave, 0)
    hi = [(s, wd) for s, wd in pulses(w, 1) if wd >= 10]
    # group into frames by idle gap > 200 cycles between pulses
    frames, cur = [], [hi[0]]
    for p in hi[1:]:
        if p[0] - (cur[-1][0] + cur[-1][1]) > 200:
            frames.append(cur); cur = [p]
        else:
            cur.append(p)
    frames.append(cur)
    assert len(frames) == 4, f"expected 4 frames, got {len(frames)}"
    gaps = []
    for fi, fr in enumerate(frames):
        assert len(fr) == 16, f"frame {fi}: {len(fr)} bits"
        bits = []
        for s, wd in fr:
            assert 28 <= wd <= 34 or 59 <= wd <= 66, f"high width {wd}"
            bits.append(1 if wd > 45 else 0)
        periods = [fr[i + 1][0] - fr[i][0] for i in range(15)]
        assert set(periods) <= {83, 84}, f"bit periods {sorted(set(periods))}"
        avg = sum(periods) / len(periods)
        assert abs(avg - 250 / 3) < 0.2, f"avg period {avg}"
        frame = int("".join(map(str, bits)), 2)
        value, crc = frame >> 4, frame & 0xF
        expect_crc = ((value ^ (value >> 4) ^ (value >> 8)) & 0xF)
        assert crc == expect_crc, f"CRC {crc:X} != {expect_crc:X}"
        throttle, telemetry = value >> 1, value & 1
        assert (throttle, telemetry) == (1000, 0), (throttle, telemetry)
        if fi:
            gaps.append(fr[0][0] - (frames[fi - 1][-1][0] + frames[fi - 1][-1][1]))
    assert all(470 <= g <= 530 for g in gaps), f"frame gaps {gaps}"
    assert tx == [0x7D0A, 4, 0x4453, 0x4454], tx
    return (f"4 frames x 16 bits, throttle=1000 telemetry=0 CRC=A verified, "
            f"period 83/84 avg 83.33 cyc (1.667us), T1H~62 T0H~31, "
            f"gaps {gaps} cyc (~10us), cycles={cyc}")

# ---------------------------------------------------------------- sent
SENT_CRC_TABLE = [0, 13, 7, 10, 14, 3, 9, 4, 1, 12, 6, 11, 15, 2, 8, 5]

def sent_crc(data_nibbles):
    """SAE J2716 CRC-4: poly x^4+x^3+x^2+1, seed 5, data nibbles only
    (status excluded), augmented with a zero nibble."""
    crc = 5
    for n in list(data_nibbles) + [0]:
        crc = SENT_CRC_TABLE[crc] ^ n
    return crc

def check_sent():
    # verify the table independently: table[x] must equal x advanced by
    # 4 zero-bit LFSR shifts (poly low bits 0xD), and the J2716 worked
    # example data [7,4,8,7,4,8] must reproduce through the same code
    for x in range(16):
        r = x
        for _ in range(4):
            fb = (r >> 3) & 1
            r = ((r << 1) & 0xF) ^ (0xD if fb else 0)
        assert r == SENT_CRC_TABLE[x], (x, r)
    assert sent_crc([7, 4, 8, 7, 4, 8]) == 0x3  # J2716 example vector
    wave, tx, cyc = run_wave("sent")
    w = pin_wave(wave, 0)
    falls = [c for c, v in edges(w) if v == 0]
    assert len(falls) == 8, f"falling edges {len(falls)}"
    intervals = [falls[i + 1] - falls[i] for i in range(7)]
    assert all(iv % 150 == 0 for iv in intervals), intervals
    ticks = [iv // 150 for iv in intervals]
    assert ticks[0] == 56, f"sync {ticks[0]} ticks"
    nibbles = [t - 12 for t in ticks[1:6]]
    status, data, crc = nibbles[0], nibbles[1:4], nibbles[4]
    assert status == 0x5 and data == [0xA, 0xB, 0xC], nibbles
    assert crc == sent_crc(data), f"CRC {crc:X} != {sent_crc(data):X}"
    assert ticks[6] == 24, f"pause {ticks[6]} ticks"
    lows = [wd for s, wd in pulses(w, 0) if wd >= 100]
    assert len(lows) == 8 and set(lows) == {744}, lows
    assert tx == [0x5ABC, crc, 0x5345, 0x5346], tx
    return (f"sync 56 ticks, status=5 data=A,B,C CRC={crc:X} verified "
            f"(seed5, zero-augmented, table LFSR-checked), pause 24 ticks, "
            f"tick 150 cyc exact, low 744 cyc, cycles={cyc}")

# ---------------------------------------------------------------- stepper
def check_stepper():
    wave, tx, cyc = run_wave("stepper")
    step, dirw = pin_wave(wave, 0), pin_wave(wave, 1)
    hi = [(s, wd) for s, wd in pulses(step, 1) if wd >= 100]
    assert len(hi) == 12, f"STEP pulses {len(hi)}"
    assert set(wd for _, wd in hi) == {5000}, [wd for _, wd in hi]
    dirs = [dirw[s] for s, _ in hi]
    assert dirs == [1] * 8 + [0] * 4, dirs
    periods = [hi[i + 1][0] - hi[i][0] for i in range(11) if i != 7]
    assert set(periods) == {25000}, sorted(set(periods))
    # DIR must be stable >= 2000 cycles (40us) before first STEP of a burst
    dir_edges = [c for c, v in edges(dirw)]
    setup1 = hi[0][0] - dir_edges[0]
    setup2 = hi[8][0] - dir_edges[-1]
    assert setup1 >= 2000 and setup2 >= 2000, (setup1, setup2)
    assert tx == [12, 0x5354, 0x5355], tx
    return (f"12 STEP pulses high 5000 cyc (100us), period 25000 cyc (2kHz), "
            f"DIR 1x8 then 0x4, DIR setup {setup1}/{setup2} cyc, cycles={cyc}")

# ---------------------------------------------------------------- wiegand
def check_wiegand():
    wave, tx, cyc = run_wave("wiegand")
    d0, d1 = pin_wave(wave, 0), pin_wave(wave, 1)
    pulses_all = [(s, wd, 0) for s, wd in pulses(d0, 0) if wd >= 100]
    pulses_all += [(s, wd, 1) for s, wd in pulses(d1, 0) if wd >= 100]
    pulses_all.sort()
    assert len(pulses_all) == 26, f"pulses {len(pulses_all)}"
    assert set(wd for _, wd, _ in pulses_all) == {2500}, \
        sorted(set(wd for _, wd, _ in pulses_all))
    intervals = [pulses_all[i + 1][0] - pulses_all[i][0] for i in range(25)]
    assert all(12495 <= iv <= 12510 for iv in intervals), intervals
    bits = [b for _, _, b in pulses_all]
    even, facility = bits[0], int("".join(map(str, bits[1:9])), 2)
    card = int("".join(map(str, bits[9:25])), 2)
    odd = bits[25]
    assert (facility, card) == (0x2A, 0x1234), (hex(facility), hex(card))
    first12 = bits[1:13]
    last12 = bits[13:25]
    assert (sum(first12) + even) % 2 == 0, "even parity"
    assert (sum(last12) + odd) % 2 == 1, "odd parity"
    assert tx == [0x2A, 0x1234, 0x5747, 0x5748], tx
    return (f"26 bits facility=0x2A card=0x1234, even/odd parity verified, "
            f"pulse low 2500 cyc (50us), interval 12500 cyc (250us) "
            f"max dev {max(abs(iv-12500) for iv in intervals)}, cycles={cyc}")

# ---------------------------------------------------------------- hx711
def check_hx711():
    wave, tx, cyc = run_wave("hx711")
    sck, dout = pin_wave(wave, 0), pin_wave(wave, 1)
    hi = [(s, wd) for s, wd in pulses(sck, 1) if wd >= 10]
    assert len(hi) == 25, f"SCK pulses {len(hi)} (24 data + 1 gain)"
    assert set(wd for _, wd in hi) == {50}, sorted(set(wd for _, wd in hi))
    lows = [hi[i + 1][0] - (hi[i][0] + hi[i][1]) for i in range(24)]
    assert set(lows) <= {50, 52, 55}, sorted(set(lows))
    bits = [dout[s + 25] for s, _ in hi[:24]]
    value = int("".join(map(str, bits)), 2)
    assert value == 0x0ABCDE, hex(value)
    # DOUT was low (ready) before first SCK rise, high after gain pulse
    assert dout[hi[0][0] - 5] == 0
    assert dout[hi[24][0] + 25] == 1
    assert tx == [0x0A, 0xBC, 0xDE, 0x4858, 0x4859], tx
    return (f"value 0x0ABCDE MSB-first, 25 SCK pulses high 50 cyc (1us), "
            f"low {sorted(set(lows))} cyc, ready-wait + gain pulse ok, "
            f"cycles={cyc}")

# ---------------------------------------------------------------- quadrature
def check_quadrature():
    wave, tx, cyc = run_wave("quadrature")
    a, b = pin_wave(wave, 1), pin_wave(wave, 2)
    states = []
    prev = (a[0], b[0])
    trans_cycles = []
    for i in range(len(wave)):
        cur = (a[i], b[i])
        if cur != prev:
            states.append(cur)
            trans_cycles.append(i)
            prev = cur
    assert len(states) == 48, f"transitions {len(states)}"
    intervals = [trans_cycles[i + 1] - trans_cycles[i] for i in range(47)]
    assert set(intervals) == {200}, sorted(set(intervals))
    # Gray validity + direction from phase sequence
    def phase(s):
        v = (s[1] << 1) | s[0]
        return v ^ (v >> 1)
    seq = [(0, 0)] + states
    deltas = [(phase(seq[i + 1]) - phase(seq[i])) & 3 for i in range(48)]
    assert set(deltas) <= {1, 3}, deltas
    assert deltas[:32] == [1] * 32, "first 32 must be CW"
    assert deltas[32:] == [3] * 16, "last 16 must be CCW"
    net = sum(1 if d == 1 else -1 for d in deltas)
    assert net == 16
    assert tx == [16, 48, 0x5144, 0x5145], tx
    return (f"48 Gray transitions every 200 cyc, 32 CW + 16 CCW "
            f"(8 detents CW, 4 CCW), net +16, TX matches, cycles={cyc}")

# ---------------------------------------------------------------- dht22
def check_dht22():
    wave, tx, cyc = run_wave("dht22")
    w = pin_wave(wave, 0)
    lows = [(s, wd) for s, wd in pulses(w, 0) if wd >= 10]
    # host start low, peer response low, 40 bit lows, trailing low
    assert len(lows) == 43, f"low pulses {len(lows)}"
    start_w = lows[0][1]
    assert 49000 <= start_w <= 51000, f"host start low {start_w} (1ms)"
    resp_low = lows[1][1]
    assert 3900 <= resp_low <= 4100, f"response low {resp_low} (80us)"
    bit_lows = [wd for _, wd in lows[2:42]]
    assert all(2400 <= wd <= 2600 for wd in bit_lows), sorted(set(bit_lows))
    # response high = gap between response low end and first bit low
    resp_high = lows[2][0] - (lows[1][0] + lows[1][1])
    assert 3900 <= resp_high <= 4100, f"response high {resp_high} (80us)"
    # bit highs = gaps between successive bit lows
    highs = [lows[i + 1][0] - (lows[i][0] + lows[i][1]) for i in range(2, 42)]
    bits = []
    for h in highs:
        assert 1200 <= h <= 1500 or 3350 <= h <= 3650, f"bit high {h}"
        bits.append(1 if h > 2400 else 0)
    byts = [int("".join(map(str, bits[i:i + 8])), 2) for i in range(0, 40, 8)]
    assert byts == [0x01, 0xC4, 0x00, 0xEB, 0xB0], [hex(b) for b in byts]
    assert (sum(byts[:4]) & 0xFF) == byts[4], "checksum"
    humidity = ((byts[0] << 8) | byts[1]) / 10
    temp = (((byts[2] & 0x7F) << 8) | byts[3]) / 10
    assert (humidity, temp) == (45.2, 23.5), (humidity, temp)
    assert tx == byts + [1, 0x4448, 0x4449], tx
    return (f"host start low {start_w} cyc (1ms), response 80/80us, "
            f"40 bits humidity=45.2% temp=23.5C checksum B0 verified, "
            f"TX==peer payload, cycles={cyc}")

# ---------------------------------------------------------------- nec
def check_nec():
    wave, tx, cyc = run_wave("nec")
    w = pin_wave(wave, 0)
    hi = [(s, wd) for s, wd in pulses(w, 1) if wd >= 100]
    assert set(wd for _, wd in hi) == {439}, sorted(set(wd for _, wd in hi))
    periods = [hi[i + 1][0] - hi[i][0] for i in range(len(hi) - 1)]
    carrier = [p for p in periods if p < 3000]
    assert set(carrier) == {1316}, sorted(set(carrier))
    # group carrier pulses into mark bursts (gap > 3000 = space)
    bursts, cur = [], [hi[0]]
    for p in hi[1:]:
        if p[0] - (cur[-1][0] + cur[-1][1]) > 3000:
            bursts.append(cur); cur = [p]
        else:
            cur.append(p)
    bursts.append(cur)
    assert len(bursts) == 34, f"bursts {len(bursts)} (leader+32+final)"
    counts = [len(b) for b in bursts]
    assert counts[0] == 342 and set(counts[1:]) == {21}, counts
    # envelope: mark = carrier_count * 1316, space = next burst start
    # minus envelope mark end
    marks = [n * 1316 for n in counts]
    spaces = [bursts[i + 1][0][0] - (bursts[i][0][0] + marks[i])
              for i in range(33)]
    assert abs(marks[0] - 450000) <= 4500, f"leader mark {marks[0]} (9ms)"
    assert abs(spaces[0] - 225000) <= 300, f"leader space {spaces[0]} (4.5ms)"
    assert all(abs(m - 28125) <= 700 for m in marks[1:]), marks[1:]
    bits = []
    for sp in spaces[1:]:
        assert abs(sp - 28125) <= 300 or abs(sp - 84375) <= 300, sp
        bits.append(1 if sp > 50000 else 0)
    # bits sent LSB first within each byte
    byts = [sum(bits[i + k] << k for k in range(8)) for i in range(0, 32, 8)]
    assert byts == [0x20, 0xDF, 0x10, 0xEF], [hex(b) for b in byts]
    assert byts[1] == (~byts[0] & 0xFF) and byts[3] == (~byts[2] & 0xFF)
    assert tx == [0x20, 0x10, 0x4E44, 0x4E45], tx
    return (f"leader {marks[0]}/{spaces[0]} cyc (9/4.5ms), 32 bits "
            f"addr=0x20 cmd=0x10 complements ok, bit mark {marks[1]} cyc, "
            f"spaces 28125/84375, carrier 1316 cyc (37.99kHz) high 439, "
            f"cycles={cyc}")

# ---------------------------------------------------------------- rc5
def check_rc5():
    wave, tx, cyc = run_wave("rc5")
    w = pin_wave(wave, 0)
    hi = [(s, wd) for s, wd in pulses(w, 1) if wd >= 100]
    assert set(wd for _, wd in hi) == {347}, sorted(set(wd for _, wd in hi))
    assert len(hi) == 14 * 32, f"carrier pulses {len(hi)}"
    periods = [hi[i + 1][0] - hi[i][0] for i in range(len(hi) - 1)]
    carrier = [p for p in periods if p < 3000]
    assert set(carrier) <= {1389, 1395}, sorted(set(carrier))
    # Manchester half-bit grid: S1=1 means first half is space, so the
    # frame starts one half-bit (44468 cyc) before the first burst.
    half = 44468
    frame_start = hi[0][0] - half
    occupied = []
    for h in range(28):
        lo, hi_c = frame_start + h * half, frame_start + (h + 1) * half
        n = sum(1 for s, _ in hi if lo <= s < hi_c)
        occupied.append(n)
    bits = []
    for i in range(14):
        first, second = occupied[2 * i], occupied[2 * i + 1]
        assert (first >= 28) != (second >= 28), (i, first, second)
        bits.append(1 if second >= 28 else 0)
    value = int("".join(map(str, bits)), 2)
    assert value == 0x394C, hex(value)
    s1, s2, toggle = bits[0], bits[1], bits[2]
    addr = int("".join(map(str, bits[3:8])), 2)
    cmd = int("".join(map(str, bits[8:14])), 2)
    assert (s1, s2, toggle, addr, cmd) == (1, 1, 1, 0x05, 0x0C)
    assert tx == [0x394C, 0x5242, 0x5243], tx
    return (f"14 bits S1=S2=toggle=1 addr=0x05 cmd=0x0C Manchester "
            f"(1=space+burst), half-bit 44468 cyc, bit 88936 cyc, "
            f"carrier 1389 cyc (36.0kHz) high 347 (25%), cycles={cyc}")

# ---------------------------------------------------------------- servo
def check_servo():
    wave, tx, cyc = run_wave("servo")
    w = pin_wave(wave, 0)
    hi = [(s, wd) for s, wd in pulses(w, 1) if wd >= 1000]
    assert len(hi) == 3, f"pulses {len(hi)}"
    widths = [wd for _, wd in hi]
    nominal = [50000, 75000, 100000]
    for wd, nom in zip(widths, nominal):
        assert abs(wd - nom) <= 100, f"pulse {wd} vs {nom} (1/1.5/2ms)"
    periods = [hi[i + 1][0] - hi[i][0] for i in range(2)]
    for p in periods:
        assert abs(p - 1000000) <= 100, f"frame period {p} (20ms/50Hz)"
    assert tx == [3, 0x5356, 0x5357], tx
    return (f"3 frames period {periods} cyc (20ms, 50Hz), pulse widths "
            f"{widths} cyc (1.0/1.5/2.0ms), cycles={cyc}")

# ---------------------------------------------------------------- registry
CHECKS = {n[6:]: f for n, f in sorted(globals().items())
          if n.startswith("check_") and callable(f)}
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
