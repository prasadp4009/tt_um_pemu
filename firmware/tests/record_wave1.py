"""COS2 golden-trace recorder for Wave-1 protocols (with peers).

Replicates record_cosim.record() but installs the peer model from
decode_wave1.PEERS (DHT22 / quadrature / HX711) so input pins are
driven in the golden trace exactly as the decoder saw them; the RTL
co-sim replay drives pins_in from the trace, so peer behaviour is
replayed cycle-exactly. Init RX = [0x00FF] (HALT handshake).
Usage: python3 firmware/tests/record_wave1.py <name> <hex> <out.bin>
"""
import os, struct, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "firmware", "tools"))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim import Sim
from record_cosim import dump_record, load_hex, HDR_SIZE, REC_SIZE
from decode_wave1 import PEERS

def record(name, hex_words, init_rx=(0x00FF,), max_cycles=8_000_000):
    sim = Sim(list(hex_words))
    sim.rx_fifo = list(init_rx)
    sim.peer_drv = {}
    sim.pins_peer = PEERS[name]() if name in PEERS else None
    records = []
    orig_tick = sim._tick_delay
    def hooked():
        orig_tick()
        records.append(dump_record(sim))
    sim._tick_delay = hooked
    n = 0
    while not sim.halted and n < max_cycles:
        n += sim.step()
    if not sim.halted:
        raise RuntimeError(f"golden did not halt after {n} cycles")
    hdr = bytearray(HDR_SIZE)
    hdr[0:4] = b"COS2"
    struct.pack_into("<I", hdr, 4, len(records))
    hdr[8] = 1 if sim.halted else 0
    struct.pack_into("<H", hdr, 9, sim.pc & 0x1FF)
    hdr[12] = len(init_rx) & 0xFF
    for i, w in enumerate(init_rx[:16]):
        struct.pack_into("<H", hdr, 15 + 2 * i, w & 0xFFFF)
    return bytes(hdr), records

def main():
    if len(sys.argv) != 4:
        print("usage: record_wave1.py <name> <hex> <out.bin>", file=sys.stderr)
        sys.exit(2)
    name, hex_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
    hdr, records = record(name, load_hex(hex_path))
    with open(out_path, "wb") as f:
        f.write(hdr)
        for r in records:
            f.write(r)
    print(f"{name}: {len(records)} ticks, {len(hdr) + len(records)*REC_SIZE} bytes -> {out_path}")

if __name__ == "__main__":
    sys.exit(main())
