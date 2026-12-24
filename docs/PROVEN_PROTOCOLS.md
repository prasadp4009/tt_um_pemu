# Tarang — Master Index of Proven Protocols

Every protocol proven on Tarang, with the code that proves it. One row =
one firmware image + one independent wire decoder + one cycle-exact RTL
co-simulation replay. "Proven" means: the decoder reconstructs values
and timing from the recorded pin waveform and checks them against the
protocol specification (not against firmware intent), and the RTL
replays the golden-model trace cycle-for-cycle (`COSIM PASS`).

Core: 50 MHz, 1 cycle = 20 ns, 512-word IMEM, 2 KiB data RAM.
All protocol firmware is standalone: load image, GO, host exchanges
16-bit words over the RX/TX FIFOs, reprogram any time for a different
protocol. No protocol below required an RTL change (`src/` diff empty
vs `ce03590` for the 2026-12-22 expansion waves).

Proof levels: **FPGA** = run on Zybo Z7-10 hardware (generic harness,
loopback unless stated); **co-sim** = wire decoder + RTL cycle-exact
replay; **sim** = golden model only. The 25 expansion protocols were
FPGA-swept 2026-12-22 (`fpga/run_fpga_sweep.sh`, results
`fpga/logs/fpga_sweep_2026-12-22.csv`): each image LOAD/VERIFY/GO/HALT
on hardware at 50 MHz, milestones + loader signature compared against
an RTL-sim pre-check of the identical harness+loopback. 23/25 PASS
(milestones 0x03ff, signature bit-identical sim vs FPGA). DHT22 and
quadrature cannot complete under pad loopback (no peer drives the
input pin), so they were closed 2026-12-23 with fabric peers
(`fpga/fabric_peers.v`, same payload/sequence/timings as the co-sim
peer models): DHT22 sensor frame on pin0 and quadrature Gray sequence
on pins1/2, with the loader checking the exact result words in fabric
(milestones 0x7fff, signatures bit-identical sim vs FPGA; addendum
rows at the end of `fpga/logs/fpga_sweep_2026-12-22.csv`). Caveat, as
with the USB host peer: fabric peer, no physical sensor/encoder —
proven is spec-timed peer interaction + exact decoded values on
hardware. A corrupted-checksum DHT22 frame is reported checksum
not-ok (sim negative, loader vacuity-checked). Expansion sweep is
now 25/25 FPGA PASS.
Peer-model rows that PASS on FPGA (HX711, QSPI, SMBus, SD-SPI, SPI
flash, LoRa, nRF24, CC1101) prove the firmware executes and completes
on hardware with loopback inputs (MISO = own MOSI etc.); the peer
register/data values are proven by co-sim, not by the FPGA run.
TX-only rows prove full firmware execution + host contract on hardware;
wire timing/values are proven by the decoder in co-sim. Observer
capture was not armed during this sweep; it is FPGA-proven separately
(merged to main, see Observer section below). Total on main after the
2026-12-22 merges: **39 protocols** (13 + USB device stack + 25
expansion), plus Observer hardware capture.

## Base protocols (13 at `ce03590`, tag `v1.2-proven-protocols`; on main)

| Protocol | Firmware | Hex | Words | Decoder / test | Co-sim cycles | Proof | Spec |
|---|---|---|---|---|---|---|---|
| UART 115200 8N1 | `firmware/uart/uart.asm` | `test/cosim/hex/uart.hex` | 125 | `firmware/tests/test_uart.py` | 8,747 | FPGA + co-sim | TTL UART |
| SPI master 1 MHz | `firmware/spi/spi.asm` | `test/cosim/hex/spi.hex` | 71 | `firmware/tests/test_spi.py` | 855 | FPGA pin-level + co-sim | SPI mode 0 |
| I2C 100 kHz | `firmware/i2c/i2c.asm` | `test/cosim/hex/i2c.hex` | 209 | `firmware/tests/test_i2c.py` | 4,929 | FPGA + co-sim | UM10204 |
| 1-Wire | `firmware/onewire/onewire.asm` | `test/cosim/hex/onewire.hex` | 132 | `firmware/tests/test_onewire.py` | 28,050 | FPGA + co-sim | Maxim 1-Wire |
| JTAG | `firmware/jtag/jtag.asm` | `test/cosim/hex/jtag.hex` | 169 | `firmware/tests/test_jtag.py` | 3,013 | co-sim | IEEE 1149.1 |
| SWD | `firmware/swd/swd.asm` | `test/cosim/hex/swd.hex` | 111 | `firmware/tests/test_swd.py` | 3,340 | co-sim | ARM ADI |
| PS/2 both dirs | `firmware/ps2/ps2.asm` | `test/cosim/hex/ps2.hex` | 216 | `firmware/tests/test_ps2.py` | 31,831 | co-sim | PS/2 |
| CAN 2.0A 1 Mb/s TX+RX DLC 0–8 | `firmware/can/can.asm` | `firmware/can/can.hex` | 479 | `firmware/tests/test_can.py` + `test_can_rx.py` | can8 5,928, canrx 8,458 | co-sim (TX+RX combined image; RX to DRAM mailbox, ACK, CRC/stuff/form errors; not FPGA — no transceiver/peer) | ISO 11898-1 |
| USB low-speed TX+RX merged | `firmware/usb/usb_full.asm` | `test/cosim/hex/usb_full.hex` | 299 | `firmware/tests/test_usb_full.py` | 6,297 | FPGA + co-sim | USB 2.0 LS |
| WS2812/NeoPixel | `firmware/ws2812/ws2812.asm` | `test/cosim/hex/ws2812.hex` | 57 | `decode_protocols.py:check_ws2812` | 18,156 | FPGA + co-sim | WS2812B |
| DMX512 | `firmware/dmx/dmx.asm` | `test/cosim/hex/dmx.hex` | 61 | `decode_protocols.py:check_dmx` | 120,046 | FPGA + co-sim | ANSI E1.11 |
| MIDI | `firmware/midi/midi.asm` | `test/cosim/hex/midi.hex` | 49 | `decode_protocols.py:check_midi` | 96,036 | FPGA + co-sim | MIDI 1.0 |
| LIN master | `firmware/lin/lin.asm` | `test/cosim/hex/lin.hex` | 74 | `decode_protocols.py:check_lin` | 210,092 | FPGA + co-sim | LIN 2.x |

Also on main: data-RAM proof image `firmware/dram/dram.asm` (89 w,
3,169 cycles).

## Observer hardware capture (FPGA-proven, merged to main)

| Capability | Firmware | Hex | Words | Proof |
|---|---|---|---|---|
| Observer trace/debug capture (EDGE both edges, `RD_TRACE` dump) | `firmware/observer/observer.asm` | `test/cosim/hex/observer.hex` | 89 | FPGA (Zybo `OBSERVER_MODE`, milestones 0x7fff, signature 0xf22e4fa3 sim==FPGA) + RTL sim (`fpga/tb_observer.v`): 54 trace entries (44 SPI + 10 UART), monotonic timestamps, MOSI=0xA53C reconstructed from trace, SPI cycle delta identical Observer off vs on (non-intrusion); uio loopback, no external peer |

## USB device stack (FPGA-proven, merged to main)

| Protocol | Firmware | Hex | Words | Decoder / test | Co-sim cycles | Proof | Spec |
|---|---|---|---|---|---|---|---|
| USB low-speed device stack (enumeration, EP0 control, descriptors in DRAM) | `firmware/usb/usb_stack.asm` | `test/cosim/hex/usb_stack.hex` | 506 | `firmware/tests/test_usb_stack.py` | 326,997 | FPGA (fabric host peer, enumeration stages A-E, milestones 0x7fff) + co-sim (128 packets, 0 decoder errors) | USB 2.0 LS |

HID does not fit beside the stack in 512 words (~596 w measured);
enumeration + EP0 is the proven scope.

## Expansion waves 2026-12-22 (25 protocols, co-sim + FPGA sweep, merged to main)

Each row: `firmware/<name>/<name>.asm`, hex at
`firmware/<name>/<name>.hex` = `test/cosim/hex/<name>.hex`
(byte-identical), decoder `check_<name>` in the wave file below,
trace recorder `firmware/tests/record_wave<N>.py` (traces regenerate
deterministically, not committed — see Reproduce).

### Wave 1 — timing showcases (`firmware/tests/decode_wave1.py`)

| Protocol | Words | Cycles | Wire evidence (measured) | Spec |
|---|---|---|---|---|
| NEC IR TX (38 kHz carrier) — FPGA ✓ | 70 | 3,387,099 | Leader 9/4.5 ms, addr 0x20 cmd 0x10 + complements, carrier 1316 cyc | NEC |
| RC-5 IR TX (36 kHz carrier) — FPGA ✓ | 46 | 1,245,053 | 14 bits Manchester, toggle/addr 0x05/cmd 0x0C, carrier 1389 cyc | RC-5 |
| DShot600 — FPGA ✓ | 72 | 6,731 | Throttle 1000, CRC nibble verified, bit 83.33 cyc, T1H 62/T0H 31 | DShot |
| SENT TX — FPGA ✓ | 88 | 27,837 | Sync 56 ticks, status+3 data nibbles, J2716 CRC-4 verified, tick 150 cyc | SAE J2716 |
| DHT22 host read — FPGA ✓ (fabric peer) | 76 | 241,601 | Start 1 ms open-drain, peer 40 bits → 45.2 %RH, 23.5 °C, checksum ok | DHT22/AM2302 |
| Servo PWM — FPGA ✓ | 43 | 3,000,062 | 50 Hz frames, pulses 1.0/1.5/2.0 ms exact | RC servo |
| Stepper step/dir — FPGA ✓ | 41 | 305,035 | 12 steps 2 kHz, 100 µs pulses, DIR 8 fwd + 4 rev | Step/dir |
| Quadrature decode — FPGA ✓ (fabric peer) | 50 | 10,440 | 48 Gray transitions, 8 CW + 4 CCW detents, net +16 | Quadrature |
| Wiegand 26-bit TX — FPGA ✓ | 83 | 325,171 | Facility 0x2A card 0x1234, even/odd parity, 50 µs pulses | Wiegand |
| HX711 read — FPGA ✓ | 64 | 2,548 | 24-bit 0x0ABCDE MSB-first, 25 SCK pulses (gain 128) | HX711 |

### Wave 2 — bus / industrial (`firmware/tests/decode_wave2.py`)

| Protocol | Words | Cycles | Wire evidence (measured) | Spec |
|---|---|---|---|---|
| Modbus RTU TX — FPGA ✓ | 93 | 405,179 | `11 03 00 6B 00 03` + CRC16 `8776` in firmware, 19200 baud, ≥3.5-char gaps | Modbus RTU |
| DALI TX — FPGA ✓ | 59 | 799,616 | Forward frame addr 0x0A data 0x64, Manchester Te 20837 cyc | IEC 62386 |
| QSPI quad read — FPGA ✓ | 122 | 4,863 | 0x6B + addr 0x001000 1-bit, 8 dummy, quad data A5 3C F0 0F vs peer | QSPI flash |
| I2S TX — FPGA ✓ | 73 | 2,290 | Stereo L/R samples exact, BCLK 35 cyc, 1-BCLK WS delay | I2S |
| SMBus + PEC — FPGA ✓ | 198 | 45,665 | Write Byte + Read Byte vs peer 0x48, CRC-8 PEC both ways, 99 kHz | SMBus 2.0 |
| HD44780 4-bit LCD — FPGA ✓ | 88 | 1,076,909 | Init 3,3,3,2 → 28 0C 06 01, "Hi", spec waits measured | HD44780 |
| APA102 — FPGA ✓ | 103 | 2,105 | Start/4 LED/end frames exact, CLK 10 cyc = 5 MHz | APA102 — FPGA ✓ |
| SD card SPI init — FPGA ✓ | 167 | 70,546 | CMD0/CMD8/ACMD41 vs peer card, CRC7 verified, 391 kHz | SD SPI mode |
| SPI flash — FPGA ✓ | 101 | 1,597 | JEDEC 0x9F → EF 40 18, Read 0x03 → DE AD BE EF vs peer, 3.6 MHz | SPI NOR |

### Wave 3 — RC / radio control (`firmware/tests/decode_wave3.py`)

Radio rows prove SPI register transactions against a peer register
model — "drives the radio chip", no RF claim.

| Protocol | Words | Cycles | Wire evidence (measured) | Spec |
|---|---|---|---|---|
| SBUS TX — FPGA ✓ | 106 | 150,046 | 25 B inverted 8E2, even parity, 16 channels unpacked, 100 kbaud | Futaba SBUS |
| CRSF TX — FPGA ✓ | 135 | 32,163 | RC channels frame, CRC8/DVB-S2 in firmware, 420 kbaud | TBS CRSF |
| FrSky S.Port — FPGA ✓ | 94 | 104,310 | Inverted 8N1, byte stuffing proven, FrSky CRC verified, 57600 baud | S.Port |
| LoRa SX127x control — FPGA ✓ | 87 | 1,401 | RegVersion 0x12, OpMode, Frf 915 MHz, PaConfig vs peer regs | SX127x |
| nRF24L01 control — FPGA ✓ | 77 | 1,011 | STATUS first byte, CONFIG/RF_CH/RF_SETUP readback vs peer | nRF24L01 |
| CC1101 control — FPGA ✓ | 95 | 1,599 | SRES, FREQ 915 MHz, PARTNUM/VERSION, SRX vs peer | CC1101 |

## Feasible, not yet built

- UART-framing industrial variants: Profibus DP, IO-Link, HART,
  BACnet MS/TP (UART timing + framing/CRC; transceivers external).
- USB HID (needs ~90-word density trim beside the enumeration stack).
- Ethernet via external PHY/MAC over SPI or MII — system demo,
  claim shape "drives a commercial PHY".

## Not feasible on-chip (timing/analog, not area)

- 10BASE-T Ethernet: Manchester half-bit 50 ns = 2.5 cycles on the
  20 ns grid, jitter budget exceeded, analog PHY/magnetics absent.
- CAN FD high-rate data phase: 8 Mb/s = 6.25 cycles/bit before
  stuffing/CRC/sampling.
- Anything needing on-chip RF/analog: NFC, Bluetooth, Wi-Fi, Zigbee.

## Reproduce

```bash
PY=/home/jarvis/asic/venv/bin/python   # needs PyYAML
# assemble (byte-identical to committed hex)
$PY firmware/tools/asm.py firmware/<name>/<name>.asm -o /home/jarvis/<name>.hex
cmp /home/jarvis/<name>.hex test/cosim/hex/<name>.hex
# wire decoder (golden model, spec checks)
$PY firmware/tests/decode_wave<N>.py <name>
# RTL co-sim replay (cycle-exact)
$PY firmware/tests/record_wave<N>.py <name> test/cosim/hex/<name>.hex /home/jarvis/<name>_trace.bin
make -C test/cosim TRACE=/home/jarvis/<name>_trace.bin HEX=$PWD/test/cosim/hex/<name>.hex
# expect: COSIM PASS: <cycles> cycles verified
```

Baselines that must stay green: Verilator bench 681/681, formal
37/37, TT template 1/1, existing 19 co-sim cases at their recorded
cycle counts (see `docs/PROTOCOL_COVERAGE.md` §4).
