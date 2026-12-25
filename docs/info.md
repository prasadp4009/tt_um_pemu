## What it does

Tarang (Timing-Exact Programmable Protocol Emulator) is a programmable serial-protocol
emulator. Instead of hard-wiring one protocol, the chip executes firmware
written in a 32-bit *timed* instruction set (Tarang-32 ISA v0.2): every
instruction carries a 5-bit delay field, pin effects and pin sampling happen on
exact clock cycles, `WAIT` returns the number of cycles actually elapsed, and
`CAP` takes an atomic {timestamp, pins} snapshot. One engine therefore speaks
many protocols — the personality is the program, not the silicon.

Firmware images are included for **39 proven protocols** (UART, SPI,
I²C, 1-Wire, JTAG, SWD, PS/2, CAN TX+RX DLC 0–8, USB low-speed device
enumeration, WS2812, DMX512, MIDI, LIN, and 25 more — master index in
`docs/PROVEN_PROTOCOLS.md`), each with an independent wire decoder and
cycle-exact co-simulation evidence. Programs are
loaded at run time through a framed 2-wire host port (autobaud, ACK/NACK
framing; commands load and verify the program SRAM, move data through the
FIFOs, read the Observer trace, configure, GO/HALT, and report status), so
the chip can be re-purposed in-system without re-spinning anything.

Alongside the protocol engine sits an **independent Observer**: a separate
hardware block that watches the 8 protocol pins, timestamps every qualified
event with a 32-bit cycle counter, and records up to 204 timestamped entries
into its own trace SRAM — triggered by edge, pattern, pulse or watermark
conditions that firmware configures but cannot falsify. The protocol engine
has *no* data path to the trace SRAM (structurally checked), so the Observer
is a trustworthy on-chip logic analyser for the bus the engine is driving:
generate a protocol with the engine, characterise a peer with the Observer.

Target: 50 MHz clock (20 ns cycle = timestamp resolution; ≤43.6 MHz
guarantees setup at the slow corner — see README timing note). IHP
130 nm SG13G2 (CMOS5L) via Tiny Tapeout, 8×4 tiles
(1724.16 × 710.64 µm), three foundry SRAM macros (512×32 program
memory, 1024×8 trace memory, 512×32 data RAM).

## How it works

Three blocks, one contract: cycle-exact timing, no hidden stalls.

- **PE (protocol engine)** — single-cycle, non-pipelined core; 16 × 16-bit
  registers; 24 opcodes (pin ops, SLEEP/WAIT/CAP timing ops, ALU, branches,
  CALL/RET, host FIFO PUSH/PULL, observer + data-RAM config via
  MRS/MSR). Fetches from the 512×32 program SRAM; payload buffering in
  the 512×32 data RAM behind the DRAM_ADDR/DATA/CTL window. Per-instruction delay field (0–31 cycles) makes
  bit timing a compile-time property of the firmware.
- **Observer** — independent trigger + capture engine: 2-flop pin
  synchroniser, edge/pattern/pulse trigger qualifiers, prescaler, watermark
  event; writes 40-bit {timestamp[31:0], pins[7:0]} entries (5 bytes each)
  into the 1024×8 trace SRAM; host reads the trace back through the host port.
- **Host port** — 2-wire framed serial interface (RX in, TX out, autobaud
  from a sync byte) with ACK/NACK framing: LOAD_IMEM / VERIFY_IMEM (program
  load with read-back), RD/WR FIFO data, RD_TRACE, GO, HALT_REQ
  (WR_CFG/RD_CFG are unimplemented and return NACK_ERR; all pin/
  Observer configuration is firmware MSR),
  RD_STATUS.

Full technical datasheet: `docs/DATASHEET.md`. Programming
reference (host sequences, assembler, per-protocol usage for all 39
protocols): `docs/PROGRAMMING.md`. Key ISA points (full spec:
`docs/ISA_v0.2.md`, machine-readable: `docs/isa_v0.2.yaml`):

| Field | Bits | Meaning |
|---|---|---|
| opcode | [31:26] | 24 opcodes, values 0–23 |
| delay | [25:21] | extra cycles (0–31) added to the instruction |
| operands | [20:0] | per-opcode fields |

`WAIT` waits for a configured pin condition with a programmable timeout and
writes the *elapsed cycles* to a register on exit (timeout sets a sticky
flag) — firmware can measure a peer, not just talk to it. `CAP` atomically
captures {cycle counter, synchronised pins} into a register pair.

## How to test

Simulation (no hardware needed):

- Tiny Tapeout cocotb test — loads the SPI firmware through the host port,
  verifies the read-back bit-exact, runs it, and checks the pins: one CS#
  pulse containing exactly 16 SCLK rising edges with MOSI = `0xA5, 0x3C`:
  `cd test && make -B`
- Full verification regression (independent of the TT test): 37 formal
  proofs, Verilator benches (681/681 checks), and cycle-exact
  co-simulation (19/19 cases plus 25/25 expansion-protocol decoders and
  replays) against the ISA golden model — commands in
  `docs/PROVEN_PROTOCOLS.md` (Reproduce) and the README.

Hardware validation was done on a Digilent Zybo Z7-10 with the actual
`tt_um_pemu` top wrapped for FPGA (`fpga/`) at 50 MHz: SPI, UART, I²C,
1-Wire, USB device-stack enumeration (against a fabric host peer),
Observer trace capture (54 entries, zero-cycle non-intrusion), and all
25 expansion protocols passed load/verify/run/signature checks
(DHT22 and quadrature against fabric peers in the harness — spec-timed
peer, no physical sensor/encoder). CAN 2.0A TX+RX (479-word combined
image, DLC 0–8, RX to data-RAM mailbox) is proven in sim + co-sim;
it has not run on FPGA (no transceiver/peer in the harness). Fault injection produces a fail, never a false pass.
**Known anomaly:** SPI at 125 MHz is observed, not guaranteed (an
earlier baseline failed deterministically there; the current build
passed twice with the identical signature; root cause unproven). The
ASIC is specified and verified at 50 MHz nominal, ≤43.6 MHz for
slow-corner setup guarantee.

## External hardware

- A host to drive the 2-wire port: any UART-capable controller (the port
  autobauds; a USB-UART bridge, a microcontroller, or the TT demo board's
  RP2040 all work) on `ui[0]` (RX) / `uo[0]` (TX).
- The device under test / peer bus on the 8 bidirectional protocol pins
  `uio[0..7]`, wired per the firmware's pin map (e.g. SPI image: SCLK=pin2,
  MOSI=pin3, CS#=pin5, MISO=pin0). Standard 3.3 V logic; open-drain buses
  (I²C, 1-Wire) need the usual external pull-ups.
- Validation only: Digilent Zybo Z7-10 for the FPGA build in `fpga/`.
