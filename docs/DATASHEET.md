# Tarang — Technical Datasheet

**PDF version (Rev. 1.0, customer-ready): [Tarang_Datasheet.pdf](Tarang_Datasheet.pdf)** — regenerate with docs/datasheet/build_datasheet.py.

**Tarang: Timing-Exact Programmable Protocol Emulator**
Top module `tt_um_pemu` · Tiny Tapeout, IHP 130 nm SG13G2 (CMOS5L),
8×4 tiles · Jane Street Protocol Emulator ASIC Competition entry
Author: Prasad Pandit · Licence: Apache-2.0
Design state: `v1.6-proven-complete` (main @ `0595c8b`, 2026-12-24)

Companion documents: [PROGRAMMING.md](PROGRAMMING.md) (host sequences,
assembler, per-protocol usage for all 39 proven protocols) ·
[PROVEN_PROTOCOLS.md](PROVEN_PROTOCOLS.md) (master proof index) ·
[ISA_v0.2.md](ISA_v0.2.md) + [isa_v0.3_note.md](isa_v0.3_note.md) +
[isa_dram_addendum.md](isa_dram_addendum.md) (ISA specification) ·
[ARCHITECTURE.md](ARCHITECTURE.md) · [SUBMISSION.md](SUBMISSION.md)

> **Status honesty:** the ASIC is not fabricated yet. Every functional
> claim below is proven in simulation, cycle-exact RTL co-simulation,
> formal proof, and/or on the Zybo Z7-10 FPGA port of the same RTL, at
> the proof level stated in [PROVEN_PROTOCOLS.md](PROVEN_PROTOCOLS.md).
> Nothing here claims silicon measurement.

---

## 1. Overview

Tarang is a programmable serial-protocol emulator with an independent
on-chip logic analyser. It does not hard-wire a protocol: a
single-cycle, non-pipelined core (the **protocol engine**, PE) executes
firmware in the 32-bit *timed* Tarang-32 instruction set, in which
timing is part of the program — every instruction carries a 5-bit
delay field, pin effects and pin sampling land on exact clock cycles,
`WAIT` returns the cycles actually elapsed, and `CAP` atomically
snapshots {timestamp, pins}. Change the program, change the protocol;
reprogramming in-system takes milliseconds over the host port, with no
power cycle.

Beside the engine sits the **Observer**, an independent hardware trace
block. It watches the same 8 protocol pins, timestamps qualified
events with a 32-bit cycle counter, and records up to 204 timestamped
entries into its own trace SRAM under firmware-set triggers. The
engine has **no data path to the trace memory** (a structural
invariant, checked in the testbench), so the Observer can be trusted
to characterise the bus — including the engine's own output, and a
peer's. Capture costs the engine zero cycles (proven on FPGA: SPI
transfer cycle delta identical with Observer armed vs off).

**39 protocols are proven** on this design (13 base + USB low-speed
device stack + 25 expansion), each as a standalone firmware image with
an independent wire decoder and cycle-exact co-simulation evidence;
see §10 and the master index.

## 2. Features

- **Timed ISA (Tarang-32 v0.2 + v0.3 note + data-RAM addendum):**
  24 opcodes, 16 × 16-bit GPRs, per-instruction delay 0–31 cycles,
  cycle-exact pin effects/sampling, `WAIT` elapsed-cycle return,
  `CAP` atomic {timestamp, pins}, CALL/RET (4-deep stack), host FIFO
  PUSH/PULL, special-register access via MRS/MSR.
- **Program memory:** 512 × 32-bit SRAM (`u_imem`), host-loadable and
  read-back verifiable at run time.
- **Data RAM:** 512 × 32-bit SRAM (`u_dram`, 2 KiB) behind a
  halfword window (`DRAM_ADDR`/`DRAM_DATA`/`DRAM_CTL`), streaming
  1 halfword/cycle with AUTO_INC, no stalls ever.
- **Observer:** EDGE / PATTERN / PULSE triggers on 2-flop-synchronised
  pins, prescaler (÷1/16/256/4096, shared with the timestamp
  counter), watermark event, 204-entry × 40-bit trace SRAM
  (`u_tmem`, 1024 × 8-bit), host readout via `RD_TRACE`.
- **Host port:** 2-wire framed serial (autobaud, ACK/NACK) — load and
  verify program SRAM, stream 16-bit words through 16-deep RX/TX
  FIFOs, read trace and status, GO/HALT. See §7.
- **8 protocol pins**, per-pin direction (`PDIR`), mask (`PMASK`),
  open-drain + pull-up modes (`PMODE`), 2-flop input synchroniser
  (2-cycle architectural input latency, accounted in every image).
- **Deterministic timing contract:** every instruction takes exactly
  1+d cycles (SLEEP 1+imm13, WAIT 1..1+timeout, HLT indefinite);
  no hidden stalls, no cache, no pipeline hazards to model.

## 3. Pinout

24 Tiny Tapeout pins, no analog pins; plus `clk`, `rst_n`, `ena`,
VPWR, VGND.

| Pin | Name | Direction | Function |
|---|---|---|---|
| `ui[0]` | HP_RX | in | Host port receive (framed serial, autobaud; idle high) |
| `ui[1..7]` | — | in | Unused (tied off internally) |
| `uo[0]` | HP_TX | out | Host port transmit (idle high) |
| `uo[1..7]` | — | out | Tied to 0 |
| `uio[0]` | PIN0 | bidir | Protocol pin 0 (firmware-defined) |
| `uio[1]` | PIN1 | bidir | Protocol pin 1 |
| `uio[2]` | PIN2 | bidir | Protocol pin 2 |
| `uio[3]` | PIN3 | bidir | Protocol pin 3 |
| `uio[4]` | PIN4 | bidir | Protocol pin 4 |
| `uio[5]` | PIN5 | bidir | Protocol pin 5 |
| `uio[6]` | PIN6 | bidir | Protocol pin 6 |
| `uio[7]` | PIN7 | bidir | Protocol pin 7 |

Protocol-pin electrical behaviour is firmware-configured per pin:
push-pull drive, Hi-Z input, or open-drain with optional internal
pull-up (`PMODE` bits [2i+1:2i] = {open_drain, pull_up} for pin i).
At reset all protocol pins are Hi-Z (`PDIR` = 0x00) — the safe
power-on state. Standard 3.3 V logic; open-drain buses (I²C, 1-Wire,
DHT22, PS/2) need the usual external pull-ups for real hardware, and
buses with a physical layer (CAN, LIN, DMX512, MIDI, USB) need their
external transceiver/driver — the chip speaks logic levels.

Each firmware image defines its own pin map; examples: SPI image
SCLK=PIN2, MOSI=PIN3, CS#=PIN5, MISO=PIN0; USB image D+=PIN0,
D−=PIN1; I²C image SCL=PIN6, SDA=PIN7. Per-protocol maps for all 39
images are in [PROGRAMMING.md](PROGRAMMING.md) §6.

## 4. Electrical and timing characteristics

| Item | Value | Notes |
|---|---|---|
| Process | IHP 130 nm SG13G2 (CMOS5L) via Tiny Tapeout | March 2027 shuttle if selected |
| Die | 1724.16 × 710.64 µm (1,225,245 µm²) | exactly 8×4 tiles (tile unit 215.52 × 177.66 µm) |
| Utilisation | 37.9 % instance (24.9 % stdcell) | with data RAM fitted; 3 SRAM macros |
| SRAMs | `u_imem` 512×32 @ (205.68, 3.78) · `u_tmem` 1024×8 @ (1127.36, 3.78) · `u_dram` 512×32 @ (1295.96, 3.78) | foundry macros, FS orientation |
| Power (typical) | 6.74 mW | 8×4 + data-RAM hardening, typical corner |
| Clock | 50 MHz nominal (20 ns cycle = timestamp resolution) | **≤ 43.6 MHz guarantees setup at the slow corner** — see below |
| Timing | Slow-corner (1.08 V, 125 °C) setup WNS −2.932 ns | all violators on the IMEM fetch path, none from `u_dram`; typical/fast corners meet 50 MHz with margin; hold clean |
| Sign-off | GDS ✅ · precheck 9/9 ✅ · LVS "Circuits match uniquely" ✅ · KLayout DRC 0 errors ✅ · antenna 0 ✅ · worst IR drop 0.128 mV ✅ | Tiny Tapeout flow, CI green on `v1.6-proven-complete` |

**The honest timing note.** The slow-corner setup violation is the one
genuine silicon-risk item, characterised not hidden: at the slow
corner the IMEM fetch-path net cannot meet a 20 ns cycle (worst slack
−2.932 ns ⇒ slow-corner fmax ≈ 43.6 MHz). **Run at ≤ 43.6 MHz if
setup must be guaranteed at the slow corner; 50 MHz is met with margin
at typical and fast corners only.** The competition sets no clock
target. All protocol timing in this datasheet is quoted at 50 MHz;
at a lower clock, cycle counts are unchanged and wall-clock rates
scale linearly. SPI operation at 125 MHz was observed twice on FPGA
but is **not** a guaranteed operating point (an earlier baseline
failed deterministically there; root cause unproven).

## 5. Architecture

Three blocks, one contract: cycle-exact timing, no hidden stalls.

- **PE core (`u_pe`)** — Tarang-32 engine: 16 × 16-bit GPRs, 23
  allocated special registers, ALU + Z/N/C flags, CALL/RET stack
  (4 deep), TX/RX FIFOs (16 × 16-bit each), 9-bit PC (512 words).
  Fetches from `u_imem`; payload buffering in `u_dram`.
- **Observer (`u_obs` + `u_tmem`)** — independent trigger + capture:
  2-flop pin synchroniser, EDGE/PATTERN/PULSE qualifiers, prescaler,
  watermark; writes 40-bit {timestamp[31:0], pins[7:0]} entries
  (5 bytes each, trigger→commit ≤ 6 cycles) into trace SRAM;
  append-only, pointer saturates at 204, never wraps. The PE can
  configure the Observer and read `OBS_PTR`, but can never read trace
  data — readout is host-only via `RD_TRACE`.
- **Host port (`u_host`)** — 2-wire framed serial on `ui[0]`/`uo[0]`
  (§7), PROG/RUN mode control, IMEM loader/verifier, FIFO bridge,
  trace readout, status/event capture.
- **Pin fabric (top level)** — per-pin direction/mask/mode, open-drain
  + pull-up, 2-FF input synchroniser shared by PE sampling (`PGET`,
  `WAIT`, `CAP`) and the Observer.

### Timing contract (summary)

Every instruction executes in **1 + d cycles** (d = delay field
0–31); pin effects commit at the end of the base cycle and delay
cycles run with pins stable. `PGET` reads the 2-FF-synchronised pins
(2-cycle architectural latency). `SLEEP imm13` is exactly
1 + imm13 cycles. `WAIT` exits when its pin condition is met or the
timeout expires, writing elapsed cycles to a register; a condition
true exactly at the deadline counts as satisfied (elapsed = timeout,
no TIMEOUT sticky). `HLT` gates PE clocks while the Observer and
timestamp counter keep running. Full contract: [ISA_v0.2.md](ISA_v0.2.md).

## 6. Instruction set summary

Instruction word: opcode [31:26], delay [25:21], operands [20:0].
24 opcodes (values 0–23); illegal opcodes 24–63 execute as NOP and
set CONFIG_ERR.

| Group | Instructions |
|---|---|
| Pins | `PSET`, `PSETR`, `PGET`, `PMASK`, `PDIR`, `PMODE` |
| Timing / measurement | `SLEEP`, `WAIT`, `CAP` |
| Data | `MOV`, `LDI` (imm16 even only — bit 0 reserved; see PROGRAMMING.md R_ONE idiom) |
| Host FIFOs | `PUSH` (full → drop + TX_OVERRUN, never stalls), `PULL` (empty → 0 + RX_UNDERRUN) |
| Special registers | `MRS`, `MSR` (STATUS write-1-to-clear; EVTFLAG writes ignored) |
| ALU | `ADD`, `SUB`, `AND`, `OR`, `XOR`, `SHL`, `SHR`, `CMP` |
| Control | `JMP` (conds: al/z/nz/c/nc/tmo/rxne/txnf), `DJNZ`, `CALL`, `RET`, `HLT`, `EVT` |

WAIT timeout presets: tsel 0 → 256 cycles, 1 → 4096 cycles.
**tsel 2/3 are not implemented** (fall back to 256/4096 and set
CONFIG_ERR); chain 4096-cycle waits for longer budgets. CALL on a
full stack drops the call + CONFIG_ERR; RET on an empty stack is a
NOP + CONFIG_ERR. Encoding authority: [isa_v0.2.yaml](isa_v0.2.yaml);
512-word extension: [isa_v0.3_note.md](isa_v0.3_note.md).

### Special registers (MRS/MSR, 6-bit address)

| Addr | Name | Access | Reset | Function |
|---|---|---|---|---|
| 0x00 | STATUS | RO/W1C | 0x0000 | Sticky flags (TIMEOUT, TX_OVERRUN, RX_UNDERRUN, TRACE_FULL, CONFIG_ERR, TRACE_WM) + live bits (PE_RUNNING, PE_HALTED, TX_EMPTY, RX_FULL, CFG_DIRTY) |
| 0x01 | CYCLES_LO | RO | 0 | Timestamp [15:0], 32-bit free-running counter (prescaled) |
| 0x02 | CYCLES_HI | RO | 0 | Timestamp [31:16] |
| 0x03 | CTS_HI | RO | 0 | CAP snapshot timestamp [31:16] |
| 0x04 | CTS_PINS | RO | 0 | CAP snapshot {8'b0, sync_pins} |
| 0x05 | OBS_PTR | RO | 0 | Observer entries recorded, 0–204, saturates |
| 0x06 | PMASKR | RO | 0x00FF | PMASK readback |
| 0x07 | PDIRR | RO | 0x0000 | PDIR readback |
| 0x08 | PMODER | RO | 0x0000 | PMODE readback (8 × 2-bit pin modes) |
| 0x09 | TRIG_MODE | RW | 0 | 00=DISABLED, 01=EDGE, 10=PATTERN, 11=PULSE; **any write disarms** (clears OBS_EN) |
| 0x0A | PIN_SEL | RW | 0 | PULSE-mode pin select [2:0] — see limitation §11 |
| 0x0B | MASK | RW | 0 | PATTERN-mode mask [7:0] |
| 0x0C | VALUE | RW | 0 | PATTERN-mode value [7:0] |
| 0x0D | EDGE_MASK | RW | 0 | EDGE-mode per-pin enable [7:0] |
| 0x0E | EDGE_CFG0 | RW | 0 | Edge select pins 0–3, 2 bits/pin (00=off, 01=rising, 10=falling, 11=either) |
| 0x0F | EDGE_CFG1 | RW | 0 | Edge select pins 4–7, 2 bits/pin |
| 0x10 | WMARK | RW | 0 | Trace watermark entry count (0 = disabled) |
| 0x11 | PRESCALER | RW | 0 | Shared timestamp/Observer prescaler: 00=÷1, 01=÷16, 10=÷256, 11=÷4096 |
| 0x12 | OBS_CTL | RW | 0 | bit0 OBS_EN (set last), bit2 OBS_CLR strobe (clears OBS_PTR + TRACE_WM) |
| 0x13 | EVTFLAG | RO | 0 | 16 host event flags raised by `EVT imm4`; firmware cannot clear |
| 0x14 | DRAM_ADDR | RW | 0 | Data-RAM halfword address [9:0] (1024 halfwords) |
| 0x15 | DRAM_DATA | RW | — | Halfword at DRAM_ADDR (MSR writes, MRS reads) |
| 0x16 | DRAM_CTL | RW | 0 | bit0 AUTO_INC (post-increment on DRAM_DATA access) |
| 0x17–0x3F | — | — | — | Unallocated: read as zero, writes ignored |

### Data RAM window

16-bit halfword window onto the 512×32 `u_dram` (even address = low
half, odd = high half; neighbour halfword never disturbed). All
accesses are ordinary 1+d-cycle instructions — **no stalls, ever**.
`MSR DRAM_ADDR` presents the new address in its base cycle, so
`MRS DRAM_DATA` in the next instruction reads `mem[new_addr]` with no
bubble. With AUTO_INC, back-to-back `MRS`/`MSR DRAM_DATA` streams
1 halfword/cycle (2 cycles per 32-bit word, 40 ns/word at 50 MHz);
address wraps 0x3FF → 0x000. Read-after-write at the same address
(AUTO_INC=0) returns the written value next instruction.
**Turnaround hazard (defined behaviour):** `MRS DRAM_DATA`
immediately after an AUTO_INC `MSR DRAM_DATA` write returns stale
data — insert one bubble instruction (an `MSR DRAM_ADDR` rewind is
the natural choice) or a delay field d≥1 on the write.
`DRAM_ADDR`/`DRAM_CTL` reset on `rst_n` and on entering program mode;
**SRAM contents are not reset** (undefined at power-on, preserved
across HLT, GO, and reprogramming — firmware must not rely on initial
contents). The window is PE-only: the host port cannot read or
preload data RAM. Full semantics:
[isa_dram_addendum.md](isa_dram_addendum.md).

### Observer

Trigger modes are evaluated per cycle on the synchronised pins.
Configure-then-arm discipline: write TRIG_MODE/masks first (any
TRIG_MODE write disarms), set OBS_EN last; OBS_CLR|OBS_EN in one
write clears then enables. A pin fires in EDGE mode only if
EDGE_MASK[i]=1 **and** its EDGE_CFG select ≠ 00. Entries commit
≤ 6 cycles after the trigger; readout during capture is allowed
(capture writes win the SRAM port; the entry count is latched at
RD_TRACE decode so entries cannot tear). FPGA-proven: 54 entries
(44 SPI + 10 UART), MOSI 0xA53C reconstructed from trace pins,
monotonic timestamps, zero-cycle non-intrusion (loopback harness, no
external peer).

## 7. Host port protocol

2-wire framed serial, UART-style 10-bit byte frames (start + 8 data
LSB-first + stop), idle high, on HP_RX (`ui[0]`) / HP_TX (`uo[0]`).
**Autobaud:** the host must send `0x00` as the first byte after reset
or after > 65535 core clocks of idle; the chip measures the 9-bit-time
low pulse and sets the bit time (clamped 16–4096 core cycles, default
64). Any UART-capable controller works (USB-UART bridge, MCU, TT demo
board RP2040).

Frame format: `[CMD] [LEN] [DATA…]` → `[ACK] [DATA…]`, where
ACK_OK = `0xA5`, NACK_ERR = `0x5B`. (NACK_BUSY `0x5A` is defined by
the ISA but never emitted by this implementation.) Rejected commands
consume their payload before NACKing, so the byte stream never
desynchronises.

| CMD | Name | Mode | Request DATA | Response |
|---|---|---|---|---|
| 0x00 | NOP / autobaud sync | any | LEN bytes discarded | none |
| 0x01 | LOAD_IMEM | PROG | addr16 (MSB first) + N×32-bit words MSB-first; LEN = 2+4N, N ≤ 63/frame, span must fit 512 words | ACK_OK / NACK_ERR |
| 0x02 | VERIFY_IMEM | PROG | addr16 + nwords (LEN=3) | ACK_OK + nwords×4 bytes MSB-first |
| 0x03 | WR_CFG | — | — | **NACK_ERR — not implemented** (no config interface; Observer/pin config is firmware MSR only) |
| 0x04 | RD_CFG | — | — | **NACK_ERR — not implemented** |
| 0x05 | WR_RXFIFO | RUN | 16-bit words MSB-first (odd LEN zero-pads last word); all-or-nothing vs 16-word FIFO space | ACK_OK / NACK_ERR |
| 0x06 | RD_TXFIFO | RUN | max **bytes** to read (LEN=1) | ACK_OK + ret (byte count) + ret bytes, words MSB-first |
| 0x07 | RD_TRACE | RUN | start_idx, count ≤ 16 (LEN=2) | ACK_OK + ret + ret×5 entry bytes + OBS_PTR |
| 0x08 | RD_STATUS | any | LEN=0 | ACK_OK + status byte (below) |
| 0x09 | GO | any | LEN=0 | ACK_OK; PROG→RUN releases PE at PC=0; GO in RUN restarts PE at PC=0 |
| 0x0A | HALT_REQ | RUN | LEN=0 | ACK_OK; halt request held until GO / PROG entry / reset |
| other | — | — | payload discarded | NACK_ERR |

Power-on state is PROG mode (PE held in reset). LOAD/VERIFY are
rejected in RUN; WR_RXFIFO/RD_TXFIFO/RD_TRACE/HALT_REQ are rejected
in PROG. Reload sequence: HALT_REQ (or reset) → LOAD_IMEM →
VERIFY_IMEM → GO; no power cycle needed.

**RD_STATUS byte:** bit7 PE_RUNNING, bit6 PE_HALTED, bit5 TIMEOUT
sticky, bit4 TX_EMPTY, bit3 RX_FULL, bit2 TRACE_WM (live:
OBS_PTR ≥ WMARK), bit1 TRACE_FULL, bit0 CONFIG_ERR. This 8-bit byte
is distinct from the 16-bit firmware-visible STATUS sreg (§6).

Concrete byte-level sequences are in
[PROGRAMMING.md](PROGRAMMING.md) §2.

## 8. Operating modes

- **PROG** (power-on / after reset): PE held in reset; host loads and
  verifies the program image. Protocol pins Hi-Z.
- **RUN**: PE executes from PC=0 on GO; host streams command/data
  words via WR_RXFIFO and collects responses/events via RD_TXFIFO /
  RD_STATUS. Firmware images are command-driven (16-bit command words;
  `0x00FF` = halt in most images) and signal completion with `EVT`.
- **HALT** (`HLT` instruction or HALT_REQ): PE clocks gated; Observer
  and timestamp counter keep running; host may RD_TRACE, then GO to
  restart at PC=0 or reload a different personality. Data-RAM contents
  survive HLT/GO/reprogramming.

## 9. Verification summary

Main @ `v1.6-proven-complete`, all stages green in CI
(docs/test/GDS+precheck+gl_test/Pages):

- Verilator benches **681/681** (PE 401, host 177, Observer 35, top 68)
- Formal proofs **37/37**
- Tiny Tapeout template test **1/1**
- Cycle-exact co-simulation **21/21** recorded cases (19 base +
  canrx/canrxbad) plus **25/25** expansion-protocol wire decoders and
  RTL replays, all cycle counts exact
- FPGA (Zybo Z7-10 @ 50 MHz): SPI pin-level, UART, I²C, 1-Wire, USB
  merged TX+RX, USB device-stack enumeration vs fabric host peer,
  Observer capture, and 25/25 expansion protocols (DHT22 + quadrature
  vs fabric peers) — signatures bit-identical to RTL-sim predictions
- Fault injection produces a fail, never a false pass

Reproduce commands: README "Reproduce the proofs" and
[PROVEN_PROTOCOLS.md](PROVEN_PROTOCOLS.md) §Reproduce.

## 10. Proven protocol capability (summary)

39 protocols, each a standalone ≤512-word firmware image. Full table
with firmware paths, word counts, decoders, cycle counts, and proof
levels: [PROVEN_PROTOCOLS.md](PROVEN_PROTOCOLS.md). Usage (pin map,
host words, example sequence) for every one:
[PROGRAMMING.md](PROGRAMMING.md) §6.

- **Base (13):** UART 115200, SPI master 1 MHz, I²C 100 kHz, 1-Wire,
  JTAG, SWD, PS/2 (both directions), CAN 2.0A 1 Mb/s TX+RX DLC 0–8,
  USB low-speed TX+RX, WS2812, DMX512, MIDI, LIN master.
- **USB device stack (1):** low-speed enumeration + EP0 control
  (506 words, descriptors in data RAM), FPGA-proven vs fabric host
  peer — not PC enumeration (no analog transceiver/cable; D− pull-up
  modelled in harness).
- **Expansion (25):** NEC IR, RC-5 IR, DShot600, SENT, DHT22, servo
  PWM, stepper, quadrature, Wiegand, HX711, Modbus RTU, DALI, QSPI,
  I2S, SMBus+PEC, HD44780, APA102, SD-SPI init, SPI flash, SBUS,
  CRSF, S.Port, LoRa SX127x / nRF24L01 / CC1101 register control
  (drives the radio chip; no RF claim).

## 11. Limitations (characterised, not hidden)

- **Slow-corner timing:** ≤ 43.6 MHz guaranteed; 50 MHz typical/fast
  only (§4). 125 MHz observed on FPGA, not guaranteed.
- **USB:** enumeration + EP0 only. HID does not fit beside the stack
  in 512 words (~596 measured) and is not claimed. FPGA proof is vs a
  fabric host peer, not a PC.
- **CAN:** TX+RX proven in sim + co-sim only; not run on FPGA (no
  transceiver/peer in the harness). Receiver samples free-running
  from SOF (no bit resynchronisation — peer must hold nominal
  50-cycle bit time); standard frames only (extended IDE=1 rejected);
  RTR and DLC 9–15 (clamped to 8 bytes) handled.
- **Observer PULSE mode watches pin 0 only**, regardless of PIN_SEL
  (top level ties the select to 0). EDGE and PATTERN are unaffected.
- **WAIT tsel 2/3 not implemented** (§6); chain 4096-cycle waits.
- **WR_CFG/RD_CFG not implemented** (NACK_ERR); all pin/Observer
  configuration is firmware MSR. No host EVTFLAG-clear command.
- **Host cannot preload data RAM**; payloads/descriptors reach DRAM
  through firmware (host FIFO words packed by the image).
- **UART TX host starvation blocks** (firmware waits for the declared
  words; recover by supplying them or resetting) — it does not abort.
- **10BASE-T Ethernet not feasible on-chip** (Manchester half-bit
  50 ns = 2.5 cycles on the 20 ns grid + analog PHY) and not claimed;
  CAN FD high-rate data phase likewise. No on-chip RF/analog.
- Layout renders / GDS explorer on the website show the earlier 6×4
  IMEM-512 hardening, labelled historical; the submittable design is
  the 8×4 + data-RAM hardening specified here.

## 12. Ordering / submission information

Competition entry, not a commercial part. Public repository:
<https://github.com/prasadp4009/tt_um_pemu> · Website:
<https://prasadp4009.github.io/tt_um_pemu/> · Simulator:
<https://prasadp4009.github.io/tt_um_pemu/simulator.html>
Submission: Jane Street Protocol Emulator ASIC Competition, deadline
**18 January 2027, 23:59 AoE**; form and strategy in
[SUBMISSION.md](SUBMISSION.md). If selected, the design tapes out on
the March 2027 CMOS5L shuttle in a full 8×4 slot.

*AI disclosure: this design and documentation were produced by Prasad
Pandit with AI assistance (Jarvis/Muse and other AI tools); every
claim is gated by the proofs in §9. See README for the full
disclosure.*
