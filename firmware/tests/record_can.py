#!/usr/bin/env python3
"""COS2 golden-trace recorder for the CAN protocol.

Mirrors tools/record_cosim.py (same header/record format, reuses its
dump_record so the trace is COS2 byte-compatible), but the record loop
drives the golden model with the CAN bus peer attached (sim.pins_peer),
because the receiver's ACK drive onto RXD is part of the recorded
scenario -- record_cosim.py's peer-less loop cannot produce it.

Scenarios (compact, init_rx <= 16 words for the co-sim FIFO model):
  can    TX frame ID=0x123 DLC=2 data FF 00, ACKd (regression)
  arb    arbitration loss ID=0x155 -> 0xFFA0
  can8   TX frame ID=0x123 DLC=8 data DE AD BE EF 01 23 45 67, ACKd
         (DRAM-streamed payload, full DLC range)
  can8z  TX frame ID=0x155 DLC=8 data 00*8, ACKd (stuff-heavy; CRC ends
         in a 5-run, so a trailing stuff bit precedes the delimiter)
  canrx  RX frame ID=0x123 DLC=8 data DE AD BE EF 01 23 45 67 from the
         peer transmitter (tests/test_can_rx.py Peer); firmware ACKs,
         stores the DRAM mailbox, pushes status/ID/DLC/payload
  canrxbad RX frame ID=0x333 DLC=3 with corrupted CRC; firmware
         withholds ACK, pushes status 1 + readback
The golden test (tests/test_can.py) runs the fuller DLC sweep.

Usage: python3 tests/record_can.py <can.hex> <out_trace.bin> [scenario]
"""
import importlib.util
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.normpath(os.path.join(HERE, "..", "tools"))
sys.path.insert(0, TOOLS)
sys.path.insert(0, HERE)

from sim import Sim                    # noqa: E402
from record_cosim import dump_record, load_hex, REC_SIZE, HDR_SIZE  # noqa: E402

spec = importlib.util.spec_from_file_location("test_can",
                                              os.path.join(HERE, "test_can.py"))
test_can = importlib.util.module_from_spec(spec)
spec.loader.exec_module(test_can)

SCENARIOS = {
    "can":   ([0x0001, 0x0123, 0x0002, 0x00FF, 0x0000, 0x00FF], [0x0000]),
    "arb":   ([0x0002, 0x0155, 0x00FF], [0xFFA0]),
    "can8":  ([0x0001, 0x0123, 0x0008, 0x00DE, 0x00AD, 0x00BE, 0x00EF,
               0x0001, 0x0023, 0x0045, 0x0067, 0x00FF], [0x0000]),
    "can8z": ([0x0001, 0x0155, 0x0008] + [0x0000] * 8 + [0x00FF], [0x0000]),
    "canrx": ([0x0003, 0x00FF],
              [0x0000, 0x0123, 0x0008, 0x00DE, 0x00AD, 0x00BE, 0x00EF,
               0x0001, 0x0023, 0x0045, 0x0067]),
    "canrxbad": ([0x0003, 0x00FF],
                 [0x0001, 0x0333, 0x0003, 0x0001, 0x0002, 0x0003]),
}

RX_FRAMES = {
    "canrx": [(0x123, 8, [0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x23, 0x45, 0x67],
               {})],
    "canrxbad": [(0x333, 3, [0x01, 0x02, 0x03], {"bad_crc": True})],
}


def record_can(hex_words, scenario="can", max_cycles=5_000_000):
    init_rx, want = SCENARIOS[scenario]
    if scenario == "arb":
        # arm the bus model on the first (only) frame of this scenario
        test_can.ARB_FRAME_IDX = 0
    sim = Sim(list(hex_words))
    sim.rx_fifo = list(init_rx)
    if scenario in RX_FRAMES:
        spec_rx = importlib.util.spec_from_file_location(
            "test_can_rx", os.path.join(HERE, "test_can_rx.py"))
        test_can_rx = importlib.util.module_from_spec(spec_rx)
        spec_rx.loader.exec_module(test_can_rx)
        test_can_rx.FRAMES = RX_FRAMES[scenario]
        sim.pins_peer = test_can_rx.Peer()
    else:
        sim.pins_peer = test_can.CANBus()

    records = []
    orig_tick = sim._tick_delay

    def hooked():
        orig_tick()
        records.append(dump_record(sim))

    sim._tick_delay = hooked

    n = 0
    while not sim.halted and n < max_cycles:
        c = sim.step()
        n += c
    if not sim.halted:
        raise RuntimeError(f"golden did not halt after {n} cycles")

    tx = sim.host_pop_tx_words()
    assert tx == want, \
        f"recorded scenario sanity: TX words {tx}, want {want}"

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
    if len(sys.argv) not in (3, 4):
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    hex_path, out_path = sys.argv[1], sys.argv[2]
    scenario = sys.argv[3] if len(sys.argv) == 4 else "can"
    if scenario not in SCENARIOS:
        print(f"unknown scenario {scenario!r}, want one of "
              f"{sorted(SCENARIOS)}", file=sys.stderr)
        sys.exit(2)
    hdr, records = record_can(load_hex(hex_path), scenario=scenario)
    with open(out_path, "wb") as f:
        f.write(hdr)
        for r in records:
            f.write(r)
    print(f"{scenario}: {len(records)} ticks, "
          f"{len(hdr) + len(records) * REC_SIZE} bytes -> {out_path}")


if __name__ == "__main__":
    sys.exit(main())
