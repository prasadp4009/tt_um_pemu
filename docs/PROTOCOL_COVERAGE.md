# Tarang Protocol Coverage — audit, expansion, consolidated sweep

Built on `dev/protocols` (from main `83ef836`, 8x4 + data RAM) and
merged to `main` 2026-12-22 together with `dev/can-dlc` (CAN DLC 0-8).
Competition page list (Jane Street blog): start UART/SPI/I2C; stretch
low-speed USB, 10 Mbit Ethernet; other interesting JTAG, SWD, PS/2, CAN.
Judging: unique functionality + novel design/verification; flexibility
over protocol count; concurrent/dual roles a plus.

Master index of everything proven (incl. the 2026-12-22 expansion
waves): [`PROVEN_PROTOCOLS.md`](PROVEN_PROTOCOLS.md).

## 1. Coverage audit vs the competition page

| Protocol | Page tier | Status | Image | Co-sim cycles | Proof level |
|---|---|---|---|---|---|
| UART 115200 8N1 | start | ✅ | 125 w | 8,747 | FPGA + co-sim, wire-checked |
| SPI master 1 MHz | start | ✅ | 71 w | 855 | FPGA pin-level (CS, 16 SCLK, MOSI) + co-sim |
| I2C 100 kHz | start | ✅ | 209 w | 4,929 | FPGA + co-sim |
| USB low-speed | stretch | ✅ enumeration device stack | 506 w | 326,997 | sim + co-sim scripted-host enumeration (128 packets, independent decoder, negative cases) + **FPGA enumeration vs fabric host peer** (`fpga/usb_ls_host_peer.v`, real 1.5 Mb/s timing, 68 host / 34 device packets, stages A–E incl. STALL/silence negatives, milestones 0x7fff, peer sig 0xec050f79; not PC enumeration — no analog transceiver, D− pull-up modeled in harness); merged TX+RX 299 w FPGA-proven earlier; HID class demo ~596 w, over IMEM, not shipped; device TX cells 33/34 cy, avg 33.46 cy/bit (+0.38%, inside LS ±1.5%), max cumulative edge deviation 12 cy over a 96-cell packet |
| 10 Mbit Ethernet | stretch | ❌ on-chip | — | — | 10BASE-T infeasible on-chip (20 ns grid vs 50 ns Manchester half-bit, jitter, analog PHY); external-PHY route only |
| JTAG | other | ✅ | 169 w | 3,013 | sim + co-sim (IDCODE), not FPGA |
| SWD | other | ✅ | 111 w | 3,340 | sim + co-sim (IDCODE), not FPGA |
| PS/2 | other | ✅ both dirs | 216 w | 31,831 | sim + co-sim, not FPGA |
| CAN 2.0A 1 Mb/s | other | ✅ DLC 0–8 TX+RX | 479 w | can8 5,928, canrx 8,458 | sim + co-sim proven (TX wire-decoder; RX peer-transmitter matrix DLC 0/1/2/3/5/8, stuff-heavy, back-to-back, bad-CRC/stuff-error/extended rejection, RTR, DLC 9–15 clamp, DRAM mailbox byte-exact); combined TX+RX image on `dev/can-rx`; not FPGA (no transceiver/peer) |
| 1-Wire | beyond page | ✅ | 132 w | 28,050 | FPGA + co-sim |
| Observer trace/debug | beyond page | ✅ | 89 w demo | — | differentiator; **FPGA capture proven 2026-12-22** (merged to main): RD_TRACE dump of 54 entries (44 SPI + 10 UART), monotonic timestamps, MOSI=0xA53C reconstructed from trace, delta off==on non-intrusion, milestones 0x7fff, sig 0xf22e4fa3 sim==FPGA; uio loopback, no external peer |
| WS2812/NeoPixel | beyond page | ✅ new | 57 w | 18,156 | co-sim + wire decoder (this branch) |
| DMX512 | beyond page | ✅ new | 61 w | 120,046 | co-sim + wire decoder (this branch) |
| MIDI | beyond page | ✅ new | 49 w | 96,036 | co-sim + wire decoder (this branch) |
| LIN master | beyond page | ✅ new | 74 w | 210,092 | co-sim + wire decoder (this branch) |

Every protocol named on the page is covered except on-chip Ethernet,
which is excluded on physics/timing grounds, not effort. Depth gaps:
USB class demo (HID does not fit beside the stack). CAN RX landed on `dev/can-rx` 2026-12-23 (combined TX+RX 479 w, co-sim canrx 8,458 / canrxbad 6,483).
Observer hardware capture closed 2026-12-22 (see Observer row).

## 2. Candidate feasibility (20 ns grid @ 50 MHz, 512-word IMEM, 2 KiB DRAM)

| Candidate | Bit/tick timing | Fit | Verdict |
|---|---|---|---|
| WS2812 | 1.25 µs bit = 62.5 cyc; T0H/T1H 20/40 cyc | DRAM framebuffer, 57 w | ✅ built |
| DMX512 | 4 µs bit = 200 cyc; 512-slot universe = 513 B in DRAM | 61 w | ✅ built |
| MIDI | 31,250 baud = 1,600 cyc/bit | UART-class, 49 w | ✅ built |
| LIN | 20 kbit/s = 2,500 cyc/bit; break 13 bits | 74 w; real bus needs transceiver | ✅ built |
| NEC IR | 562.5 µs pulse = 28,125 cyc; 38 kHz carrier = 1,316 cyc | trivial timing | feasible, medium value |
| DShot600 | 1.67 µs bit = 83 cyc; T1H/T0H 50/25 cyc | timing showcase | feasible, ESC niche |
| SENT | 3 µs tick = 150 cyc; nibble 12–27 ticks | automotive niche | feasible |
| DHT22 | bit high 26–28 µs vs 70 µs = 1,300–1,400 vs 3,500 cyc | open-drain RX, needs sensor peer | feasible, low value |
| QSPI | 4 data + clk + cs = 6 of 8 pins; loop-bound ≲12 MHz | flash quad-read demo | feasible, medium value |
| I2S | 48 kHz/24-bit BCLK 3.07 MHz = 16.3 cyc period | tight loop; 44.1 k/16-bit = 35 cyc ok | borderline |
| Modbus RTU | UART timing + CRC-16 + 3.5-char gap | easy | feasible, undifferentiated |
| CAN FD | 8 Mbit/s data = 6.25 cyc/bit before stuff/CRC/sample | does not fit 50 MHz grid | ❌ poor fit |
| USB device stack | LS bit 33.3 cyc already TX/RX-proven; descriptors/buffers in DRAM | 506 w firmware | ✅ built (enumeration + EP0 control); HID variant ~596 w over IMEM |
| Ethernet via PHY | MII nibble 400 ns = 20 cyc; SPI MAC/PHY (ENC28J60) easier | system demo, claim = "drives a PHY" | feasible, integration proof |

Optimization logic: breadth is nearly free in firmware (49–74 words
each for the four new ones) and each addition is another existence
proof of the flexibility claim; WS2812/DMX additionally *show*
cycle-exact timing and DRAM streaming. Depth money is best spent on
the USB device stack (page stretch goal, DRAM buffers now exist).
CAN FD and on-chip Ethernet are excluded by the timing grid, not by
area — no amount of the 8x4 die fixes 6.25 cycles/bit or an analog PHY.

## 3. New protocols implemented (this branch)

All firmware-only, no RTL change. Each proven by a protocol-specific
wire decoder (`firmware/tests/decode_protocols.py`) running the ISA
golden model and decoding pin0's waveform against spec, plus RTL
co-sim replay of the recorded golden trace (cycle-exact).

- **WS2812** (57 w): 8 LEDs GRB from DRAM framebuffer; T0H/T1H exactly
  20/40 cycles, intra-byte period exactly 62, byte-boundary 67
  (DRAM refill; spec period tolerance ±600 ns), reset ≥50 µs.
- **DMX512** (61 w): universe in DRAM, 2 frames of start code + 24
  slots (firmware streams a counted universe; 512 fits DRAM);
  break 4,501 cycles, MAB ≥400, slots exact, bit 200 cycles.
- **MIDI** (49 w): Note On/Off, bit exactly 1,600 cycles (31,250 baud).
- **LIN** (74 w): break exactly 32,500 cycles (13 bits), delimiter,
  sync 0x55, PID 0x92 parity verified, data exact, enhanced checksum
  0x58 computed in firmware and verified by decoder.

New co-sim traces (2.2–25 MB each, long bit times) are not committed;
they regenerate deterministically with
`python3 firmware/tools/record_cosim.py <proto> test/cosim/hex/<proto>.hex test/cosim/traces/<proto>_trace.bin`
and were replayed cycle-exact locally for this report.

Honesty notes: DMX/LIN/MIDI need external transceivers/drivers for a
real bus; WS2812 needs only the data pin. FPGA proof is generic-harness
LOAD/VERIFY/GO/HALT + signature (loopback, no external peer), same
caveat as UART/I2C/1-Wire/USB FPGA proofs.

## 4. Consolidated sweep

Co-sim cases on merged main: spi 855, uart 8,747, i2c 4,929,
onewire 28,050, jtag 3,013, swd 3,340, ps2 31,831, can 3,517,
can_arb 306, can8 5,928, can8z 6,529, usb 3,871, usb_full 6,297,
dram 3,169, ws2812 18,156, dmx 120,046, midi 96,036, lin 210,092
cycles, plus usb_stack 326,997 cycles (full scripted enumeration +
negative cases, 128 packets decoder-verified; trace regenerated by
`firmware/tests/record_usb_stack.py`, not committed). All 19 co-sim
cases PASS cycle-exact in one sweep on merged main (2026-12-22).
Baselines re-run on merged main: Verilator bench
681/681 PASS (PE 401, host 177, observer 35, top 68), formal 37/37
PASS, TT template test 1/1 PASS. RTL untouched (`src/` diff empty).

FPGA (Zybo Z7-10, 50 MHz, generic harness LOAD/VERIFY/GO/HALT,
milestones 0x03ff, loopback, no external peer): ws2812 PASS
sig 0x4545403f, dmx PASS sig 0xd4ecb57a, midi PASS sig 0x1ac42861,
lin PASS sig 0x23f995af; SPI @50 regression PASS milestones 0x7fff
sig 0xa6b864d9. USB device stack enumeration on FPGA (2026-12-22,
fabric host peer in harness, descriptor preload via loader host port):
PASS milestones 0x7fff (PRELOAD + USB_A..USB_E), loader sig
0xf84f507f, peer sig 0xec050f79, 68 host / 34 device packets, stage
mask 0x1f — identical signature in RTL sim (`fpga/tb_usb_stack.v`).
Not PC enumeration: no analog transceiver/cable, D− pull-up modeled
in harness bus resolution (enabled for enumeration phase). Harness fix included: loader now polls RD_STATUS
until halted (<=250 retries, discarding pending TX bytes before the
ack) because long demos outlast the single fixed HALT wait, and a
single long wait cannot be used — host autobaud re-arms after
>65535 idle clocks.

## 5. Open decisions

HID class demo scope (needs ~84 words freed or a smaller stack);
CAN RX; simulator DRAM-window modeling (website JS
simulator still doesn't model DRAM).
