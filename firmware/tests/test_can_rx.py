"""Tarang CAN 2.0A RX test: peer transmitter -> firmware receiver (cmd 0x0003).

The peer builds spec frames (bit stuffing SOF..CRC incl. trailing stuff,
CRC-15 poly 0x4599) and drives pin1 (RXD) as the wired-AND bus:
bus = dominant iff firmware TXD==0 OR peer drives dominant. Each raw
bit cell is exactly 50 cycles. The peer releases the bus during the
ACK slot and samples it mid-cell to verify the firmware ACK drive.

Frames (one queued 0x0003 per frame, then 0x00FF halt):
  DLC 0/1/2/3/5/8 sweep, all-00 and all-FF stuff-heavy DLC=8,
  back-to-back pair (next SOF immediately after IFS),
  bad CRC (status 1, ACK withheld, mailbox still read back),
  stuff error (status 2, ACK withheld, status word only),
  remote frame RTR=1 DLC=4 (status 0, ACK, no payload),
  DLC=12 with 8 data bytes (ISO clamp, raw DLC in mailbox),
  extended frame IDE=1 (status 2, ACK withheld),
  final DLC=8 frame; checker verifies the DRAM mailbox halfwords
  (16=ID, 17=raw DLC, 18+i=payload byte) byte-exact in the sim.
Host readback words are checked against every sent frame.
"""
import os, sys
from collections import deque

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.normpath(os.path.join(HERE, "..", "tools"))
sys.path.insert(0, TOOLS)
import tb

TEST = {"name": "can_rx", "proto": "can"}
SRC_PATH = os.path.normpath(os.path.join(HERE, "..", "can", "can.asm"))
TXD, RXD = 0, 1
BIT = 50

# (id, dlc_raw, data, opts) ; opts: rtr, ide, bad_crc, stuff_err, gap_after
FRAMES = [
    (0x123, 0, [], {}),
    (0x321, 1, [0xA5], {}),
    (0x123, 2, [0xFF, 0x00], {}),
    (0x2A5, 3, [0x11, 0x22, 0x33], {}),
    (0x155, 5, [0x11, 0x22, 0x33, 0x44, 0x55], {}),
    (0x123, 8, [0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x23, 0x45, 0x67], {}),
    (0x155, 8, [0x00] * 8, {}),          # stuff-heavy dominant
    (0x000, 8, [0xFF] * 8, {}),          # stuff-heavy recessive
    (0x111, 2, [0xAA, 0x55], {"gap_after": 0}),   # back-to-back pair
    (0x222, 2, [0x55, 0xAA], {}),
    (0x333, 3, [0x01, 0x02, 0x03], {"bad_crc": True}),
    (0x444, 2, [0x00, 0x00], {"stuff_err": True}),
    (0x555, 4, [], {"rtr": 1}),
    (0x666, 12, [0x10, 0x32, 0x54, 0x76, 0x98, 0xBA, 0xDC, 0xFE], {}),
    (0x777, 2, [0x99, 0x66], {"ide": 1}),
    (0x321, 8, [0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF], {}),
]
GAP = 3000  # idle cycles between frames (firmware report + re-arm)


def crc15_can(bits):
    crc = 0
    for b in bits:
        top = (crc >> 14) & 1
        crc = (crc << 1) & 0x7FFF
        if top ^ b:
            crc ^= 0x4599
    return crc


def bits_of(val, n):
    return [(val >> (n - 1 - i)) & 1 for i in range(n)]


def frame_cells(fid, dlc_raw, data, opts):
    """Raw bus cells for one frame; returns (cells, ack_cell_index).
    Peer drive per cell; ACK slot cell is recessive from the peer."""
    destuffed = [0] + bits_of(fid, 11) + [opts.get("rtr", 0),
                                          opts.get("ide", 0), 0] \
        + bits_of(dlc_raw, 4)
    for byte in data:
        destuffed += bits_of(byte, 8)
    crc = crc15_can(destuffed)
    if opts.get("bad_crc"):
        crc ^= 0x0001
    destuffed += bits_of(crc, 15)
    # bit stuffing across SOF..CRC
    raw = []
    run, last = 0, None
    for b in destuffed:
        if run == 5:
            raw.append(1 - last)     # stuff bit
            run, last = 1, 1 - last
        raw.append(b)
        if b == last:
            run += 1
        else:
            run, last = 1, b
    if run == 5:
        raw.append(1 - last)         # trailing stuff before delimiter
    if opts.get("stuff_err"):
        # corrupt: make the first stuff bit equal to the run bit
        # (6 consecutive equal bits on the wire)
        run, last = 0, None
        for i, b in enumerate(raw):
            if run == 5:
                raw[i] = last
                break
            if b == last:
                run += 1
            else:
                run, last = 1, b
    ack_idx = len(raw) + 1           # + CRC delimiter cell
    cells = raw + [1, 1, 1] + [1] * 7 + [1] * 3   # delim, ACK, ACK-delim, EOF, IFS
    return cells, ack_idx


class Peer:
    def __init__(self):
        self.schedule = []   # (start_cycle, cells, ack_idx)
        t = 3000
        for (fid, dlc, data, opts) in FRAMES:
            cells, ack_idx = frame_cells(fid, dlc, data, opts)
            self.schedule.append((t, cells, ack_idx))
            t += len(cells) * BIT + opts.get("gap_after", GAP)
        self.ack_samples = [None] * len(FRAMES)

    def __call__(self, sim):
        txd = (sim.pin_drv >> TXD) & 1 if (sim.pdir >> TXD) & 1 else 1
        cyc = sim.cycle
        peer = 1
        for fi, (t0, cells, ack_idx) in enumerate(self.schedule):
            k = (cyc - t0) // BIT
            if 0 <= k < len(cells) and cyc >= t0:
                peer = cells[k]
                if k == ack_idx and cyc == t0 + ack_idx * BIT + 25:
                    self.ack_samples[fi] = 0 if (txd == 0 or peer == 0) else 1
                break
        bus = 0 if (txd == 0 or peer == 0) else 1
        sim.peer_drv[RXD] = bus


_peer = None
_feed = deque()


_drained = []


def peer(sim):
    while _feed and len(sim.rx_fifo) < 16:
        sim.rx_fifo.append(_feed.popleft())
    _drained.extend(sim.tx_fifo)   # host drains TX FIFO continuously
    sim.tx_fifo = []
    _peer(sim)


def build(sim):
    global _peer, _feed
    with open(SRC_PATH) as f:
        src = f.read()
    workdir = os.environ.get("TB_WORKDIR", os.path.join(HERE, "out"))
    img, nwords, top = tb.assemble_src("can", src, workdir)
    build.nwords = nwords
    sim.imem = img + [0] * (512 - len(img))
    _feed = deque([0x0003] * len(FRAMES) + [0x00FF])
    _peer = Peer()


def expected_tx():
    want = []
    for (fid, dlc, data, opts) in FRAMES:
        if opts.get("stuff_err") or opts.get("ide"):
            want += [2]
        elif opts.get("bad_crc"):
            want += [1, fid, dlc] + data
        else:
            want += [0, fid, dlc] + data
    return want


def check(sim):
    errs, rep = [], []
    if sim.warnings:
        errs.append(f"{len(sim.warnings)} sim warnings (want 0)")
        rep += [f"  warn @{c}: {w}" for c, w in sim.warnings[:5]]
    if not sim.halted:
        errs.append("PE did not halt on 0x00FF")
    else:
        rep.append(f"PE halted after {sim.cycle} cycles")
    if _feed:
        errs.append(f"host feeder: {len(_feed)} words never consumed")

    for fi, (fid, dlc, data, opts) in enumerate(FRAMES):
        want_ack = 1 if (opts.get("bad_crc") or opts.get("stuff_err")
                         or opts.get("ide")) else 0
        got = _peer.ack_samples[fi]
        if got != want_ack:
            errs.append(f"frame{fi} ID={fid:#05x}: ACK slot bus={got}, "
                        f"want {'recessive (withheld)' if want_ack else 'dominant (ACK)'}")
        else:
            rep.append(f"frame{fi} ID={fid:#05x} DLC={dlc} "
                       f"data={[hex(d) for d in data]} "
                       f"ACK={'withheld' if want_ack else 'dominant'} OK")

    tx = _drained + sim.host_pop_tx_words()
    want = expected_tx()
    if tx != want:
        errs.append(f"TX words {[hex(w) for w in tx]} != "
                    f"want {[hex(w) for w in want]}")
    else:
        rep.append(f"TX words OK ({len(tx)} words: status/ID/DLC/payload "
                   f"readback per frame)")

    # final frame mailbox, byte-exact in DRAM halfwords 16..
    fid, dlc, data, _ = FRAMES[-1]
    mbox = [sim.dram_mem[8 + i] & 0xFFFF for i in range(2 + len(data))]
    # dram_mem is 32-bit words; halfword h = low half of word h//2 if even
    def half(h):
        w = sim.dram_mem[h >> 1]
        return (w & 0xFFFF) if h % 2 == 0 else (w >> 16) & 0xFFFF
    mbox = [half(16 + i) for i in range(2 + len(data))]
    want_mbox = [fid, dlc] + data
    if mbox != want_mbox:
        errs.append(f"DRAM mailbox {[hex(x) for x in mbox]} != "
                    f"want {[hex(x) for x in want_mbox]}")
    else:
        rep.append(f"DRAM mailbox[16..] byte-exact: "
                   f"{[hex(x) for x in mbox]}")

    rep.append(f"firmware size: {getattr(build, 'nwords', '?')} words / 512")
    return (not errs), "\n".join(rep + (["ERRORS:"] + errs if errs else []))
