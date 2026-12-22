#!/usr/bin/env python3
"""COS2 golden-trace recorder for the USB low-speed device stack.

Modeled on tests/record_usb_full.py: the record loop drives the golden
model with the scripted USB host peer attached (test_usb_stack.make_peer),
which feeds the 70-halfword descriptor preload over the host port, plays
the full enumeration + negative-case script on D+/D-, then feeds the
halt word. Sanity: golden must halt and the independent wire decoder
must reproduce the expected 128-packet transcript exactly.

Usage: python3 tests/record_usb_stack.py <hex> <out.bin>
Trace is large (~320k ticks); regenerate, do not commit.
"""
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.normpath(os.path.join(HERE, "..", "tools"))
sys.path.insert(0, TOOLS)
sys.path.insert(0, HERE)

from sim import Sim                    # noqa: E402
from record_cosim import dump_record, load_hex, REC_SIZE, HDR_SIZE  # noqa: E402
import test_usb_stack                  # noqa: E402


def record_usb_stack(hex_words, max_cycles=2_000_000):
    sim = Sim(list(hex_words))
    sim.rx_fifo = []
    sim.peer_drv = {}
    sim.pins_peer = test_usb_stack.make_peer()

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

    hist = [(c, s) for (c, s) in test_usb_stack._hist if c >= 3000]
    packets, derrs = test_usb_stack.decode(hist)
    derrs = [e for e in derrs if "CRC" not in e]
    assert not derrs, f"decoder errors: {derrs}"
    exp = test_usb_stack.SCRIPT.expected
    assert len(packets) == len(exp), \
        f"packet count {len(packets)} != expected {len(exp)}"
    for pkt, (who, epid, epayload, bad) in zip(packets, exp):
        got = pkt["token"] if pkt["token"] is not None else pkt["payload"]
        assert pkt["pid"] == epid and got == epayload, \
            f"transcript mismatch: got {pkt['pid']} {got!r}, want {epid} {epayload!r}"

    hdr = bytearray(HDR_SIZE)
    hdr[0:4] = b"COS2"
    struct.pack_into("<I", hdr, 4, len(records))
    hdr[8] = 1 if sim.halted else 0
    struct.pack_into("<H", hdr, 9, sim.pc & 0x1FF)
    hdr[12] = 0          # peer feeds preload/halt via rx_fifo appends
    return bytes(hdr), records


def main():
    if len(sys.argv) != 3:
        print("usage: record_usb_stack.py <hex> <out.bin>", file=sys.stderr)
        sys.exit(2)
    hex_path, out_path = sys.argv[1], sys.argv[2]
    hdr, records = record_usb_stack(load_hex(hex_path))
    with open(out_path, "wb") as f:
        f.write(hdr)
        for r in records:
            f.write(r)
    print(f"usb_stack: {len(records)} ticks, "
          f"{len(hdr) + len(records) * REC_SIZE} bytes -> {out_path} "
          f"(full enumeration + negative cases, 128 packets)")


if __name__ == "__main__":
    sys.exit(main())
