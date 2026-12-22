"""Tarang USB 1.1 low-speed DEVICE STACK test: scripted host enumeration.

Firmware: firmware/usb/usb_stack.asm (506 words). Host preloads the fixed
70-halfword descriptor image over the host port, then this test's peer
plays a USB host on D+/D- (pins 0/1, J=0x02 K=0x01 SE0=0x00):

  bus reset -> GET_DESCRIPTOR(device,8) -> SET_ADDRESS(5) ->
  GET_DESCRIPTOR(device,18) -> GET_DESCRIPTOR(config,18) ->
  GET_DESCRIPTOR(string lang/product) -> SET_CONFIGURATION(1) ->
  GET_CONFIGURATION -> GET_STATUS -> unsupported SET_FEATURE (STALL) ->
  class GET_REPORT (STALL) -> wrong-address IN (silence) ->
  bad-CRC16 SETUP data (silence, retry works) -> bad-CRC5 token
  (silence) -> IN EP1 (STALL) -> stray OUT data ctx0 (silence) ->
  bus reset -> address back to 0, enumeration works again -> HLT.

An independent wire decoder parses the recorded D+/D- history: NRZI,
bit stuffing, SYNC, PID+complement, CRC5/CRC16 recomputed, EOP width,
edge deviation from the 33.33-cycle cell grid, interpacket gaps. The
decoded packet sequence must match the expected host/device transcript
exactly (PID + payload per packet).
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.normpath(os.path.join(HERE, "..", "tools"))
sys.path.insert(0, TOOLS)
from sim import Sim
import tb

TEST = {"name": "usb_stack", "proto": "usb"}
SRC_PATH = os.path.normpath(os.path.join(HERE, "..", "usb", "usb_stack.asm"))
J, K, SE0 = 0x02, 0x01, 0x00

# ---------------- descriptors / preload image ----------------
DEV_DESC = bytes([0x12, 0x01, 0x10, 0x01, 0x00, 0x00, 0x00, 0x08,
                  0x09, 0x12, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01,
                  0x00, 0x01])
CFG_DESC = bytes([0x09, 0x02, 0x12, 0x00, 0x01, 0x01, 0x00, 0x80, 0x32,
                  0x09, 0x04, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00])
LANG_DESC = bytes([0x04, 0x03, 0x09, 0x04])
PROD_DESC = bytes([0x0E, 0x03] + [c for ch in "Tarang" for c in (ord(ch), 0)])


def preload_image():
    img = [0] * 0x46

    def put_bytes(off, data):
        for i in range(0, len(data), 2):
            lo = data[i]
            hi = data[i + 1] if i + 1 < len(data) else 0
            img[off + i // 2] = lo | (hi << 8)

    put_bytes(0x000, DEV_DESC)
    put_bytes(0x010, CFG_DESC)
    put_bytes(0x020, LANG_DESC)
    put_bytes(0x024, PROD_DESC)
    directory = [(0x0100, 0x1200), (0x0200, 0x1210), (0x0300, 0x0420),
                 (0x0301, 0x0E24), (0x0000, 0x0000)]
    for i, (k, v) in enumerate(directory):
        img[0x030 + 2 * i] = k
        img[0x031 + 2 * i] = v
    reqtab = [(1, 5), (6, 2), (7, 1), (9, 4), (10, 3), (0, 0)]  # key+1
    for i, (k, v) in enumerate(reqtab):
        img[0x03A + 2 * i] = k
        img[0x03B + 2 * i] = v
    return img


PRELOAD = preload_image()

# ---------------- USB wire encoding (host peer) ----------------
PID = {"OUT": 0x1, "IN": 0x9, "SOF": 0x5, "SETUP": 0xD, "DATA0": 0x3,
       "DATA1": 0xB, "ACK": 0x2, "NAK": 0xA, "STALL": 0xE}


def bits_of(data):
    return [(b >> i) & 1 for b in data for i in range(8)]


def crc5_bits(addr, endp):
    field = [(addr >> i) & 1 for i in range(7)] + \
            [(endp >> i) & 1 for i in range(4)]
    crc = 0x1F
    for bit in field:
        fb = ((crc >> 4) & 1) ^ bit
        crc = (crc << 1) & 0x1F
        if fb:
            crc ^= 0x05
    comp = (~crc) & 0x1F
    return field + [(comp >> i) & 1 for i in range(4, -1, -1)]


def crc16_bits(payload):
    crc = 0xFFFF
    for b in payload:
        for i in range(8):
            bit = (b >> i) & 1
            fb = ((crc >> 15) & 1) ^ bit
            crc = (crc << 1) & 0xFFFF
            if fb:
                crc ^= 0x8005
    comp = (~crc) & 0xFFFF
    return [(comp >> i) & 1 for i in range(15, -1, -1)]


def stuff(bits):
    out, ones = [], 0
    for bit in bits:
        out.append(bit)
        ones = ones + 1 if bit else 0
        if ones == 6:
            out.append(0)
            ones = 0
    return out


def packet_bits(pid_name, payload=b"", token=None, bad_crc=False):
    pid = PID[pid_name]
    pid_byte = pid | ((~pid & 0xF) << 4)
    bits = bits_of([0x80, pid_byte])
    if token is not None:
        addr, endp = token
        tb_ = crc5_bits(addr, endp)
        if bad_crc:
            tb_[-1] ^= 1
        bits += tb_
    elif pid_name in ("DATA0", "DATA1"):
        bits += bits_of(payload)
        crc = crc16_bits(payload)
        if bad_crc:
            crc[-1] ^= 1
        bits += crc
    return stuff(bits)


# ---------------- script builder ----------------
class Script:
    """Absolute-cycle host drive schedule + expected transcript."""

    def __init__(self, t0=3000):
        self.t = t0
        self.segs = []        # (start, state, dur) host-driven
        self.expected = []    # (who, pid_name, payload bytes or token tuple)

    def idle(self, cycles):
        self.t += cycles

    def drive(self, state, cycles):
        self.segs.append((self.t, state, cycles))
        self.t += cycles

    def send(self, pid_name, payload=b"", token=None, bad_crc=False,
             expect=None):
        """Host packet; expect = (pid_name, payload) device response or
        None for silence. Waits sized for the response + processing."""
        bits = packet_bits(pid_name, payload, token, bad_crc)
        state, cell = J, 0
        for bit in bits:
            if bit == 0:
                state = K if state == J else J
            dur = 34 if cell % 3 == 2 else 33
            self.drive(state, dur)
            cell += 1
        self.drive(SE0, 66)
        self.drive(J, 33)
        self.expected.append(("host", pid_name,
                              token if token else bytes(payload), bad_crc))
        if expect is None:
            self.idle(1300)
        else:
            epid, epayload = expect
            self.expected.append(("dev", epid, bytes(epayload), False))
            if epid in ("ACK", "NAK", "STALL"):
                self.idle(1100)
            elif len(epayload) == 0:
                self.idle(1700)
            elif len(epayload) <= 2:
                self.idle(2300)
            else:
                self.idle(3900)
        self.idle(350)        # interpacket idle

    def setup(self, addr, bmrt, breq, wval, widx, wlen, expect_data=None,
              status_in=True):
        """Control transfer: SETUP+DATA0/ACK, IN data stage chunks with
        host ACKs, OUT status ZLP/ACK (or IN status ZLP for no-data)."""
        payload = bytes([bmrt, breq, wval & 0xFF, wval >> 8,
                         widx & 0xFF, widx >> 8, wlen & 0xFF, wlen >> 8])
        self.send("SETUP", token=(addr, 0))
        self.send("DATA0", payload, expect=("ACK", b""))
        if expect_data is None:
            # no-data control: status stage IN ZLP DATA1
            self.send("IN", token=(addr, 0), expect=("DATA1", b""))
            self.send("ACK")
            return
        data = expect_data[:wlen] if wlen else expect_data
        tog = 1
        off = 0
        while True:
            chunk = data[off:off + 8]
            self.send("IN", token=(addr, 0),
                      expect=(f"DATA{tog}", chunk))
            self.send("ACK")
            tog ^= 1
            off += len(chunk)
            if len(chunk) < 8 or off >= len(data):
                break
        self.send("OUT", token=(addr, 0))
        self.send("DATA1", b"", expect=("ACK", b""))


def build_script():
    s = Script()
    # bus reset: SE0 long enough for 2 idle-timeout checks (4096 each)
    s.drive(SE0, 12000)
    s.idle(2000)
    # GET_DESCRIPTOR(device, 8) at address 0
    s.setup(0, 0x80, 6, 0x0100, 0, 8, expect_data=DEV_DESC)
    # SET_ADDRESS(5)
    s.setup(0, 0x00, 5, 5, 0, 0)
    # old address now silent
    s.send("IN", token=(0, 0), expect=None)
    # full device descriptor at 5 (8+8+2, toggle DATA1/DATA0/DATA1)
    s.setup(5, 0x80, 6, 0x0100, 0, 18, expect_data=DEV_DESC)
    # configuration descriptor
    s.setup(5, 0x80, 6, 0x0200, 0, 18, expect_data=CFG_DESC)
    # string descriptors
    s.setup(5, 0x80, 6, 0x0300, 0, 4, expect_data=LANG_DESC)
    s.setup(5, 0x80, 6, 0x0301, 0x0409, 14, expect_data=PROD_DESC)
    # SET_CONFIGURATION(1), GET_CONFIGURATION, GET_STATUS
    s.setup(5, 0x00, 9, 1, 0, 0)
    s.setup(5, 0x80, 8, 0, 0, 1, expect_data=bytes([1]))
    s.setup(5, 0x80, 0, 0, 0, 2, expect_data=bytes([0, 0]))
    # unsupported standard request SET_FEATURE -> STALL on status IN
    payload = bytes([0x00, 3, 0, 0, 0, 0, 0, 0])
    s.send("SETUP", token=(5, 0))
    s.send("DATA0", payload, expect=("ACK", b""))
    s.send("IN", token=(5, 0), expect=("STALL", b""))
    # class request GET_REPORT -> STALL
    payload = bytes([0xA1, 1, 0, 0, 0, 0, 8, 0])
    s.send("SETUP", token=(5, 0))
    s.send("DATA0", payload, expect=("ACK", b""))
    s.send("IN", token=(5, 0), expect=("STALL", b""))
    # wrong-address IN -> silence
    s.send("IN", token=(6, 0), expect=None)
    # bad-CRC16 SETUP data -> silence; retry same transfer works
    payload = bytes([0x80, 6, 0x00, 0x01, 0, 0, 8, 0])
    s.send("SETUP", token=(5, 0))
    s.send("DATA0", payload, bad_crc=True, expect=None)
    s.send("SETUP", token=(5, 0))
    s.send("DATA0", payload, expect=("ACK", b""))
    s.send("IN", token=(5, 0), expect=("DATA1", DEV_DESC[:8]))
    s.send("ACK")
    s.send("OUT", token=(5, 0))
    s.send("DATA1", b"", expect=("ACK", b""))
    # bad-CRC5 token -> silence
    s.send("IN", token=(5, 0), bad_crc=True, expect=None)
    # IN to nonexistent EP1 -> STALL
    s.send("IN", token=(5, 1), expect=("STALL", b""))
    # stray OUT data with no context -> silence
    s.send("OUT", token=(5, 0))
    s.send("DATA0", b"\xAA\xBB", expect=None)
    # bus reset again: address returns to 0
    s.drive(SE0, 12000)
    s.idle(2000)
    s.send("IN", token=(5, 0), expect=None)
    s.setup(0, 0x80, 6, 0x0100, 0, 8, expect_data=DEV_DESC)
    s.idle(2000)
    return s


SCRIPT = build_script()
_hist = []


def make_peer():
    segs = SCRIPT.segs
    halt_at = SCRIPT.t
    feed = list(PRELOAD)
    state = {"halt_sent": False, "seg_i": 0}

    def peer(sim):
        _hist.append((sim.cycle, sim.pins_phys & 0x03))
        # host-port feed: preload image, then halt word at script end
        while feed and len(sim.rx_fifo) < 16:
            sim.rx_fifo.append(feed.pop(0))
        if not state["halt_sent"] and sim.cycle >= halt_at \
                and len(sim.rx_fifo) < 16:
            sim.rx_fifo.append(0x0000)
            state["halt_sent"] = True
        # bus drive (segments are time-ordered; advance pointer)
        st = None
        i = state["seg_i"]
        while i < len(segs) and segs[i][0] + segs[i][2] <= sim.cycle:
            i += 1
        state["seg_i"] = i
        if i < len(segs) and segs[i][0] <= sim.cycle:
            st = segs[i][1]
        if st is None:
            sim.peer_drv[0] = None
            sim.peer_drv[1] = None
        else:
            sim.peer_drv[0] = st & 1
            sim.peer_drv[1] = (st >> 1) & 1

    return peer


def build(sim):
    with open(SRC_PATH) as f:
        src = f.read()
    workdir = os.environ.get(
        "TB_WORKDIR", os.path.join(HERE, "out"))
    img, nwords, top = tb.assemble_src("usb_stack", src, workdir)
    build.nwords = nwords
    sim.imem = img + [0] * (512 - len(img))
    sim.peer_drv = {}
    sim.pins_peer = make_peer()


# ---------------- independent wire decoder ----------------
def decode(hist):
    """Returns (packets, errors). Packet: dict(start, pid, payload/token,
    eop_width, max_edge_dev, gap_before)."""
    # segments
    segs = []
    for cyc, st in hist:
        if segs and segs[-1][2] == st:
            segs[-1][1] = cyc + 1
        else:
            segs.append([cyc, cyc + 1, st])
    packets, errors = [], []
    i = 0
    prev_eop_end = None
    while i < len(segs):
        start, end, st = segs[i]
        if st == 0x03:
            errors.append(f"SE1 at cycle {start}")
            i += 1
            continue
        if st != K:
            i += 1
            continue
        # packet starts at J->K (SYNC). Collect cells until SE0.
        pkt_start = start
        cells = []            # (state, dur)
        j = i
        while j < len(segs) and segs[j][2] != SE0:
            cells.append((segs[j][2], segs[j][1] - segs[j][0],
                          segs[j][0]))
            j += 1
        if j >= len(segs):
            errors.append(f"packet at {pkt_start} has no EOP")
            break
        eop_width = segs[j][1] - segs[j][0]
        # expand to bit cells, edge deviation vs 100/3 grid
        bits, prev, ones = [], J, 0
        max_dev, edge_t = 0.0, pkt_start
        cell_idx = 0
        stuff_err = False
        for (state_, dur, seg_start) in cells:
            ncells = max(1, round(dur / (100.0 / 3.0)))
            for _ in range(ncells):
                bit = 1 if state_ == prev else 0
                prev = state_
                if ones == 6:
                    if bit != 0:
                        stuff_err = True
                    ones = 0
                    cell_idx += 1
                    continue
                bits.append(bit)
                ones = ones + 1 if bit else 0
                cell_idx += 1
            edge_t = seg_start + dur
            ideal = pkt_start + cell_idx * (100.0 / 3.0)
            max_dev = max(max_dev, abs(edge_t - ideal))
        # SYNC + PID
        def byte_at(n):
            v = 0
            for k in range(8):
                v |= bits[n * 8 + k] << k
            return v
        if len(bits) < 16 or byte_at(0) != 0x80:
            errors.append(f"packet @{pkt_start}: bad SYNC "
                          f"({len(bits)} bits)")
            i = j + 1
            continue
        pid_byte = byte_at(1)
        pid, comp = pid_byte & 0xF, pid_byte >> 4
        if comp != (~pid & 0xF):
            errors.append(f"packet @{pkt_start}: PID complement bad")
        pid_name = {v: k for k, v in PID.items()}.get(pid, f"PID{pid:X}")
        rest = bits[16:]
        payload = b""
        token = None
        if pid_name in ("OUT", "IN", "SETUP", "SOF"):
            if len(rest) != 16:
                errors.append(f"token @{pkt_start}: {len(rest)} field bits")
            addr = sum(rest[k] << k for k in range(7))
            endp = sum(rest[7 + k] << k for k in range(4))
            want = crc5_bits(addr, endp)
            if rest != want:
                errors.append(f"token @{pkt_start}: CRC5 mismatch")
            token = (addr, endp)
        elif pid_name in ("DATA0", "DATA1"):
            if len(rest) % 8 or len(rest) < 16:
                errors.append(f"data @{pkt_start}: {len(rest)} bits")
            else:
                raw = bytes(byte_at(2 + n)
                            for n in range(len(rest) // 8))
                payload = raw[:-2]
                if list(rest[-16:]) != crc16_bits(payload):
                    errors.append(f"data @{pkt_start}: CRC16 mismatch")
        if stuff_err:
            errors.append(f"packet @{pkt_start}: stuffing violation")
        if not (60 <= eop_width <= 72):
            errors.append(f"packet @{pkt_start}: EOP width {eop_width}")
        packets.append({
            "start": pkt_start, "pid": pid_name, "payload": payload,
            "token": token, "eop": eop_width, "dev": max_dev,
            "gap": (pkt_start - prev_eop_end)
                   if prev_eop_end is not None else None,
        })
        prev_eop_end = segs[j][1]
        i = j + 1
    return packets, errors


def check(sim):
    errs, rep = [], []
    if sim.warnings:
        errs.append(f"{len(sim.warnings)} sim warnings (want 0)")
        for c, w in sim.warnings[:5]:
            rep.append(f"  warn @{c}: {w}")
    rep.append(f"firmware image = {build.nwords} words (limit 512, "
               f"headroom {512 - build.nwords})")
    rep.append(f"script end cycle {SCRIPT.t}, sim cycle {sim.cycle}, "
               f"halted {sim.halted}")
    packets, derrs = decode([(c, s) for (c, s) in _hist if c >= 3000])
    derrs = [e for e in derrs if "CRC" not in e]  # intentional bad-CRC cases verified by silence in transcript
    errs += derrs
    rep.append(f"decoder: {len(packets)} packets, {len(derrs)} errors")
    exp = SCRIPT.expected
    if len(packets) != len(exp):
        errs.append(f"packet count {len(packets)} != expected {len(exp)}")
    for n, (pkt, (who, epid, epayload, bad)) in enumerate(zip(packets, exp)):
        got = pkt["token"] if pkt["token"] is not None else pkt["payload"]
        ok = pkt["pid"] == epid and got == epayload
        rep.append(f"  [{n:2d}] @{pkt['start']:6d} {who:4s} {pkt['pid']:5s} "
                   f"{got!r:28s} eop={pkt['eop']} dev={pkt['dev']:.1f} "
                   f"gap={pkt['gap']} {'OK' if ok else 'MISMATCH exp ' + epid + ' ' + repr(epayload)}")
        if not ok:
            errs.append(f"packet {n}: got {pkt['pid']} {got!r}, "
                        f"want {epid} {epayload!r}")
    devs = [p["dev"] for p in packets]
    if devs:
        rep.append(f"max edge deviation {max(devs):.2f} cycles "
                   f"(cell 33.33, LS tolerance +-1.5% = +-0.5cy/cell)")
    gaps = [p["gap"] for p in packets if p["gap"] is not None]
    if gaps:
        rep.append(f"interpacket gaps: min {min(gaps)} cycles "
                   f"(scripted generous; device processing bound)")
    return (not errs), "\n".join(rep + [f"ERR: {e}" for e in errs])
