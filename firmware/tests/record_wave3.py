"""COS2 golden-trace recorder for Wave-3 RC/radio co-simulation.

Replicates firmware/tools/record_cosim.record() (importing dump_record
/ load_hex from it) but attaches the Wave-3 peer register model from
decode_wave3.py for the SPI radio protocols (lora/nrf24/cc1101), so
the recorded trace carries the peer-driven MISO pin. UART-style
protocols (sbus/crsf/sport) run peerless. Init RX = [0x00FF] (HALT
handshake) for all six.

Usage: python3 firmware/tests/record_wave3.py <name> <hex> <out.bin>
Traces are NOT committed; record to /home/jarvis/traces-w3/.
"""
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "firmware", "tools"))
sys.path.insert(0, HERE)
from sim import Sim
from record_cosim import dump_record, load_hex, HDR_SIZE, REC_SIZE
from decode_wave3 import PEERS


def record(name, hex_words, init_rx=(0x00FF,), max_cycles=5_000_000):
    """Run the golden model with prefilled RX FIFO and the protocol's
    peer (if any). Returns (header_bytes, records_list)."""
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
        print("usage: record_wave3.py <name> <hex> <out.bin>", file=sys.stderr)
        sys.exit(2)
    name, hex_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
    hdr, records = record(name, load_hex(hex_path))
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(hdr)
        for r in records:
            f.write(r)
    print(f"{name}: {len(records)} ticks, "
          f"{len(hdr) + len(records) * REC_SIZE} bytes -> {out_path}")


if __name__ == "__main__":
    sys.exit(main())
