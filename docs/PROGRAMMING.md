# Tarang — Programming Reference

How to load, run, observe, and write firmware for Tarang
(`tt_um_pemu`, design state `v1.6-proven-complete`). Companion:
[DATASHEET.md](DATASHEET.md) (electrical/architecture/host-port
specification) · [PROVEN_PROTOCOLS.md](PROVEN_PROTOCOLS.md) (master
proof index) · [ISA_v0.2.md](ISA_v0.2.md) ·
[isa_v0.3_note.md](isa_v0.3_note.md) ·
[isa_dram_addendum.md](isa_dram_addendum.md) ·
`firmware/ISA_CHEATSHEET.md` (assembler quick reference).

**Two kinds of firmware image** appear in §6, and the distinction
matters:

- **Command-driven images** (the 13 base protocols): load, GO, then
  stream 16-bit command/data words through the host FIFOs; the image
  loops until you send the halt word `0x00FF`. These are usable
  drivers as-is.
- **Proof/demo images** (USB device stack behaviour aside, the 25
  expansion protocols + Observer + data-RAM proofs): on GO the image
  runs one fixed, spec-timed transaction (payload in immediates or
  data RAM), PUSHes result words, polls the RX FIFO for the halt word
  `0x00FF`, PUSHes a final magic word, and HLTs. They prove the chip
  speaks the protocol cycle-exactly; to send your own payload, edit
  the immediates/framebuffer fill and reassemble (§4) — the timing
  loops are payload-independent unless noted.

All timing is quoted at 50 MHz (1 cycle = 20 ns). At ≤ 43.6 MHz
(slow-corner guarantee, see DATASHEET §4) cycle counts are identical
and wall-clock rates scale linearly.

---

## 1. Programming model in one page

1. Host loads a ≤ 512-word firmware image into program SRAM over the
   2-wire host port, verifies it byte-identical, and issues GO.
2. The image runs its protocol indefinitely (command-driven) or once
   (proof image). Host exchanges 16-bit words via the 16-deep RX/TX
   FIFOs; completion is signalled with `EVT` flags + RD_STATUS.
3. The Observer can be armed by firmware (MSR) before/during the
   transaction; the host dumps timestamped trace entries afterwards
   with RD_TRACE — capture costs the engine zero cycles.
4. Halt + reload = a new protocol personality in milliseconds. Data
   RAM contents survive HLT/GO/reprogramming; program SRAM does not
   need a power cycle to reload.

There is no packet-size or transaction limit imposed by the chip:
limits quoted per image (e.g. SPI N ≤ 15 bytes/transfer) are
firmware choices, usually FIFO-depth driven.

## 2. Host sequences (byte level)

Physical layer and command table: DATASHEET §7. Frames are
`[CMD] [LEN] [DATA…]` → `[ACK=0xA5 | NACK=0x5B] [DATA…]`, bytes
UART-style LSB-first, idle high. Examples below show frame bytes in
hex; `→` is host→chip, `←` is chip→host.

### 2.1 Reset and autobaud sync

Assert `rst_n`, release. Chip powers on in PROG mode (PE held in
reset, protocol pins Hi-Z). Send the autobaud sync byte — a single
`0x00` byte at your chosen baud; the chip measures its 9-bit-time low
pulse and locks its bit time (clamped 16–4096 core cycles). Re-sync
the same way after > 65535 core clocks (≈1.31 ms at 50 MHz) of idle.

```
→ 00                                  ; autobaud sync (no reply)
```

### 2.2 Load and verify a firmware image (PROG mode)

LOAD_IMEM (0x01): DATA = addr16 MSB-first + up to 63 instruction
words MSB-first per frame (LEN = 2 + 4N). Span must fit 512 words.

```
→ 01 06 00 00  DE AD BE EF            ; load 1 word 0xDEADBEEF at addr 0
← A5                                  ; ACK_OK
→ 01 FE 00 3F  <63 words × 4 bytes>   ; next frame at addr 63, etc.
← A5
```

VERIFY_IMEM (0x02): DATA = addr16 + nwords; reply is ACK + the words
MSB-first, byte-identical to what was loaded.

```
→ 02 03 00 00 01                     ; verify 1 word at addr 0
← A5 DE AD BE EF
```

LOAD/VERIFY in RUN mode are NACKed (payload consumed first, stream
stays synchronised).

### 2.3 Configure

There is no host config command: WR_CFG/RD_CFG (0x03/0x04) return
NACK_ERR by design. Pin direction/mode/mask and all Observer
configuration are firmware MSR writes inside the image (§5 recipes).
If your image needs host-selected options, pass them as RX FIFO words
after GO — that is what the command-driven images do.

### 2.4 GO and stream command words (RUN mode)

```
→ 09 00                               ; GO: PE starts at PC=0
← A5
→ 05 04 00 01 00 02                   ; WR_RXFIFO: words 0x0001, 0x0002
← A5
→ 08 00                               ; RD_STATUS
← A5 80                               ; bit7 PE_RUNNING (bits below)
→ 06 01 20                            ; RD_TXFIFO: up to 32 bytes
← A5 04 00 00 12 34                   ; ret=4 bytes: words 0x0000, 0x1234
```

WR_RXFIFO (0x05) packs 16-bit words MSB-first and is all-or-nothing
against the 16-word RX FIFO space (NACK if it would overflow — drain
or wait, then retry). RD_TXFIFO (0x06) takes a max **byte** count and
returns ACK + ret byte count + ret bytes (words MSB-first). Poll
RD_STATUS (0x08) for PE_HALTED (bit6), TX_EMPTY (bit4), RX_FULL
(bit3), TRACE_WM (bit2), TRACE_FULL (bit1), TIMEOUT (bit5),
CONFIG_ERR (bit0); bit7 = PE_RUNNING.

Worked example — SPI transfer of 0xA5, 0x3C with `firmware/spi`
(command 0x0001, N=2, data words; replies: 2 received-byte words +
0x0000 status):

```
→ 05 08 00 01 00 02 00 A5 00 3C       ; TRANSFER, N=2, bytes A5 3C
← A5
   … wait for EVT / poll RD_STATUS …
→ 06 01 20
← A5 06 <rx0 hi> <rx0 lo> <rx1 hi> <rx1 lo> 00 00
```

### 2.5 Observe: dump the trace

RD_TRACE (0x07): DATA = start_idx, count (≤ 16). Reply: ACK + ret +
ret × 5 entry bytes + OBS_PTR. Each entry is
{timestamp[31:0], pins[7:0]} MSB-first (timestamp first). The entry
count is latched at decode, so readout during capture cannot tear;
capture writes win the SRAM port. Page through with start_idx =
0, 16, 32, … until ret < count or start_idx ≥ OBS_PTR.

```
→ 07 02 00 10                         ; entries 0..15
← A5 10 <16×5 bytes> 36               ; ret=16, OBS_PTR=0x36=54
```

### 2.6 Halt, restart, reload

```
→ 05 02 00 FF                         ; firmware halt word (most images)
← A5                                  ; …or host-level:
→ 0A 00                               ; HALT_REQ (RUN mode)
← A5
→ 09 00                               ; GO again: restart same image at PC=0
← A5
```

To change personality: HALT_REQ (or reset) → LOAD_IMEM new image →
VERIFY_IMEM → GO. GO issued in RUN restarts the current image at
PC=0. Data RAM contents are preserved across all of this.

## 3. Assembler and toolchain

```bash
# assemble (byte-identical to the committed .hex images)
python3 firmware/tools/asm.py firmware/spi/spi.asm -o spi.hex --listing spi.lst
# run a firmware test module against the golden model
python3 firmware/tools/tb.py run firmware/tests/test_spi.py
python3 firmware/tools/tb.py selftest     # tool self-check
```

Assembler syntax: labels, `.org addr`, `.word`, `;` comments,
registers `r0`–`r15`, delay suffix `, d=N` where allowed, special
registers by name (`mrs rd, STATUS` / `msr rs, OBS_CTL`). Encoding
authority is `docs/isa_v0.2.yaml`; the in-browser
[simulator](https://prasadp4009.github.io/tt_um_pemu/simulator.html)
assembles and runs the same images cycle-exactly, including the
data-RAM window and its turnaround hazard.

## 4. Writing firmware: structure and conventions

Every image is standalone: own init, own host loop, ≤ 512 words.
Conventions used by all 39 proven images (follow them and the golden
model, decoders, and harness will treat your image the same way):

- **R_ONE idiom.** `LDI` immediates are even-only (bit 0 reserved),
  so materialise 1 at boot from the pin unit and preserve it:
  ```asm
          pdir 0x01
          pmask 0xFF
          pset 0x01, d=4      ; drive pin0 high, settle 2-FF sync
          pget r15            ; r15 = 1, preserve forever
  ```
  (Images whose pin0 must never drive push-pull — PS/2 — materialise
  r15 differently; see their headers.)
- **Registers:** r0–r7 scratch, r8–r14 protocol state, r15 = 1.
- **Host contract:** 16-bit command words via RX FIFO; every `PULL`
  preceded by an RXNE wait (`jmp …, rxne`) because host words arrive
  ~2000 core clocks apart — back-to-back PULLs underrun. PUSH result
  words, `evt 0` on completion, loop; `0x00FF` = halt. Unknown
  commands PUSH `0xFFFF` (or are ignored — per-image, §6).
- **Timing:** `SLEEP` for exact delays; `WAIT` for event sync +
  elapsed measurement (tsel 0/1 only — 256/4096 cycles; chain for
  longer). Remember the **2-cycle input synchroniser**: an edge on
  the wire is visible to PGET/WAIT/CAP 2 core cycles later; calibrate
  sampling points against the synchronised pins.
- **Open-drain:** `PMODE` bit[2i+1]=1 (+ pull-up bit[2i]=1); then
  PSET 0 = drive low, PSET 1 = release. Set idle levels **before**
  enabling drivers with PDIR, or CS#-style pins glitch.
- **Data RAM:** stream payloads with AUTO_INC (§5); respect the one
  turnaround bubble on write→read direction switch.
- **Observer:** firmware configures, host reads. The PE can never
  read trace SRAM — debug via Observer + PUSH/EVT (§5).

## 5. Recipes

### 5.1 Observer capture (configure-then-arm)

```asm
; capture falling edges on pin1; host dumps with RD_TRACE afterwards
        msr rX, EDGE_MASK   ; rX = 0x02 (pin1 enabled)
        msr rY, EDGE_CFG0   ; rY = 0x08 (pin1 falling, bits[3:2]=10)
        msr rZ, TRIG_MODE   ; rZ = 1 (EDGE) — any TRIG_MODE write disarms
        msr rW, OBS_CTL     ; rW = 0x05 (OBS_CLR|OBS_EN) — arm LAST
; … run transaction …
; host: RD_TRACE (0x07) → {timestamp, pins} entries + OBS_PTR
```

PATTERN mode example (from the SPI image): MASK=0x24, VALUE=0x04,
TRIG_MODE=2 fires while {CS#=0 & SCLK=1} — one entry per SCLK-high
cycle. PULSE mode watches pin 0 only (DATASHEET §11).

### 5.2 Data-RAM streaming

```asm
        msr r15, DRAM_CTL   ; AUTO_INC = 1 (r15 = 1)
        msr r0, DRAM_ADDR   ; addr = 0 (halfword address)
fill:   msr r2, DRAM_DATA   ; mem[addr++] = r2   (1 halfword/cycle)
        add r2, r2, r15
        djnz r3, fill
        msr r0, DRAM_ADDR   ; rewind = turnaround bubble
read:   mrs r4, DRAM_DATA   ; r4 = mem[addr++]   (1 halfword/cycle)
```

Full proof program: `firmware/dram/dram.asm` (89 words; PUSHes
`[mismatch, sum, xor, 0xD2A4]`, then HALT handshake; PASS =
mismatch 0, sum 0x7F80; co-sim 3,169 cycles).

## 6. Per-protocol usage (all 39 proven protocols)

Proof level and cycle counts are from
[PROVEN_PROTOCOLS.md](PROVEN_PROTOCOLS.md); pin maps and host words are
extracted from each firmware header (cited per image). "Example" shows
RX FIFO words the host sends (`→`) and TX FIFO words it reads back
(`←`), after LOAD + GO (§2). Proof/demo images need no command words:
GO, read result words, send `0x00FF`, read the final magic word.

### 6.1 Base protocols (command-driven)

#### UART 115200 8N1 — `firmware/uart/uart.asm` (125 w, FPGA + co-sim 8,747)

Pins: TX=PIN0 (push-pull, idle high), RX=PIN1 (input). Bit = 434
cycles exact.
Host words: `0x0001` TX demo (then N, then N byte-words) → `0x0000`
status, EVT 0. `0x0002` RX demo (then N) → N byte-words; `0xFFFF`
RX timeout/framing error, `0xFFFD` host underrun, `0xFFFE` break
(EVT 1/2 on abort). `0x00FF` halt; unknown → `0xFFFF`.
Example: `→ 0001 0003 0048 0069 0021` sends "Hi!"; `← 0000`.
Note: a starved TX host blocks the image (DATASHEET §11).

#### SPI master mode 0, 1 MHz — `firmware/spi/spi.asm` (71 w, FPGA pin-level + co-sim 855)

Pins: SCLK=PIN2, MOSI=PIN3, CS#=PIN5, MISO=PIN0. Bit = 50 cycles,
408 cycles/byte, CS# low for the whole transaction, MSB first.
Host words: `0x0001` TRANSFER (then N=0..15, then N byte-words) →
N received-byte words + `0x0000`, EVT 0. `0x0003` SET MODE (then mode
word) → `0xFFFF` (mode 3 not implemented). `0x00FF` halt; unknown →
`0xFFFF`.
Example: §2.4 (0xA5, 0x3C loopback reads back as sent).

#### I²C master 100 kHz — `firmware/i2c/i2c.asm` (209 w, FPGA + co-sim 4,929)

Pins: SCL=PIN6, SDA=PIN7, open-drain + pull-up (external pull-ups for
real bus). Bit = 500 cycles; clock stretch tolerated to 4096 cycles.
Host words: `0x0001` write (addr word with 7-bit addr in [7:1], N,
N data words) → `0x0000` + EVT 0, or `0xFFE0|idx` on NACK at byte
idx + EVT 1. `0x0002` read (addr word, N) → N byte-words + EVT 0, or
`0xFFE0` on address NACK. SCL stuck low > 4096 cycles → `0xFFFD`,
EVT 3. `0x00FF` halt; unknown ignored.
Example: write 0xA5 to register-less slave 0x48:
`→ 0001 0090 0001 00A5` ← `0000`.

#### 1-Wire master — `firmware/onewire/onewire.asm` (132 w, FPGA + co-sim 28,050)

Pin: PIN7 open-drain + pull-up. Reset 480 µs, 70 µs slots.
Host words: `0x0001` reset+presence → `0x0001` present / `0x0000`
none. `0x0002 <byte>` write byte LSB-first → `0x0000`.
`0x0003` read byte → byte word. `0x0004` DS18B20 demo (SKIP ROM +
READ SCRATCHPAD) → 9 scratchpad byte-words (proven 25.0625 °C) or
`0x0000` no device. `0x00FF` halt; other → `0xFFFF`.

#### JTAG master — `firmware/jtag/jtag.asm` (169 w, co-sim 3,013)

Pins: TCK=PIN0 (idle low), TMS=PIN1, TDI=PIN2, TDO=PIN3 (input,
never driven). TCK ≈1.2–1.5 MHz by segment (static protocol).
Host words: `0x0001` IDCODE read (full TAP navigation from any state,
4-bit IR) → IDCODE low, IDCODE high, EVT 0 (peer model IDCODE
0x1BA00477). `0x0002` BYPASS test (shift 0xA5) → `0x004A` (pattern
delayed one bit), EVT 0. `0x00FF` halt; unknown → `0xFFFF`.
Note: boot emits one spurious TCK edge (R_ONE idiom); every command
starts with the 5×TMS=1 reset, so it is harmless by construction.

#### SWD master (DP only) — `firmware/swd/swd.asm` (111 w, co-sim 3,340)

Pins: SWCLK=PIN0 (idle low), SWDIO=PIN1 (push-pull bidirectional,
strict phase separation; real targets want ~100 Ω series on SWDIO).
SWCLK period 32 cycles = 1.5625 MHz.
Host words: `0x0001` read DP IDCODE (line reset, request, turnaround,
ACK, 32-bit data, parity; 102 SWCLK edges) → ACK value, IDCODE low,
IDCODE high, parity-ok (peer IDCODE 0x2BA01477). `0x00FF` halt;
unknown → `0xFFFF`.

#### PS/2 host, both directions — `firmware/ps2/ps2.asm` (216 w, co-sim 31,831)

Pins: CLK=PIN0, DATA=PIN1, open-drain + pull-up; device generates
the clock (~12 kHz modelled). Odd parity, LSB first.
Host words: `0x0001` receive one frame → byte, status (0 OK, 1 parity
error, 2 framing error, 4 clock timeout; bits combine), EVT 0.
`0x0002 <byte>` transmit (inhibit + request-to-send) → status
(0 device ACK seen, 1 no ACK, 4 timeout), EVT 0. `0x00FF` halt;
unknown ignored.
Example: `→ 0002 00ED` sets keyboard LEDs; `← 0000` = ACKed.

#### CAN 2.0A 1 Mb/s TX+RX, DLC 0–8 — `firmware/can/can.asm` (479 w, co-sim; not FPGA — no transceiver/peer)

Pins: TXD=PIN0 out (1=recessive, 0=dominant), RXD=PIN1 in (bus level
from transceiver). Bit cell exactly 50 cycles; payload buffered in
data RAM. External CAN transceiver required for a real bus.
Host words: `0x0001` TX frame (ID word 11-bit, DLC word 0..8, DLC
byte-words) → status (0 ACK dominant, 1 no ACK), EVT 0; DLC>8 args
consumed/discarded → `0xFFFF`. `0x0002` arbitration test (ID word) →
`0xFFA0` if arbitration lost, else ACK status. `0x0003` blocking RX
→ status (0 valid+ACK, 1 CRC error/no ACK, 2 stuff/form/extended/no
ACK), then for status 0/1: ID, raw DLC, payload byte-words (from the
data-RAM mailbox, halfwords 16=ID, 17=DLC, 18+i=payload[i]); queue
`0x0003` repeatedly for back-to-back frames. RTR handled; DLC 9–15
clamped to 8 data bytes with raw DLC preserved; extended frames
rejected. `0x00FF` halt; unknown → `0xFFFF`.
Example: `→ 0001 0321 0002 00DE 00AD` transmits ID 0x321, DLC 2;
`← 0000` = ACKed. Receiver limits: DATASHEET §11.

#### USB low-speed TX+RX — `firmware/usb/usb_full.asm` (299 w, FPGA + co-sim 6,297)

Pins: D+=PIN0, D−=PIN1, push-pull (1.5 kΩ D− pull-up external on
real hardware identifies a low-speed device). Bit cells dither
33/33/34 cycles (avg exactly 33.333 = 1.5 Mb/s), NRZI + bit stuffing,
CRC5/CRC16 in firmware.
Host words: `0x0001` TX one packet (staging words per
`firmware/usb/usb.asm` header) → `0x0000`, EVT 0. `0x0002` RX decode
one packet → de-stuffed byte-words in stream order + `0x0000`, EVT 0.
`0x00FF` halt; other → `0xFFFF`.

#### WS2812/NeoPixel — `firmware/ws2812/ws2812.asm` (57 w, FPGA + co-sim 18,156)

Pin: PIN0 data out, idle low. 8 LEDs × GRB framebuffer in data RAM
(one byte/halfword); bit period 62 cycles, T0H 20, T1H 40, reset
60 µs. Proof image: pattern byte[i] = (0x11 + 37i) & 0xFF; PUSH
`[24, 0x5753]`, halt handshake PUSH `0x5754`. Edit the framebuffer
fill for your own colours (512 slots fit data RAM).

#### DMX512 — `firmware/dmx/dmx.asm` (61 w, FPGA + co-sim 120,046)

Pin: PIN0 out, idle high (RS-485 transceiver external). Universe in
data RAM (start code + slots, one byte/halfword; proof frame 24
slots, 512 fit). Bit 200 cycles (250 kbit/s), break 90 µs, MAB
10 µs, 8N2; two frames sent. PUSH `[25, 0x444E]`, halt → `0x4450`.

#### MIDI — `firmware/midi/midi.asm` (49 w, FPGA + co-sim 96,036)

Pin: PIN0 TX, idle high (current-loop opto driver external).
31250 baud 8N1, bit exactly 1600 cycles. Proof image sends Note On
(90 3C 64) + Note Off (80 3C 40). PUSH `[6, 0x4D49]`, halt → `0x4D4A`.

#### LIN master — `firmware/lin/lin.asm` (74 w, FPGA + co-sim 210,092)

Pin: PIN0 TX, idle high (LIN transceiver external). 20 kbit/s, bit
exactly 2500 cycles: break 13 bits, delimiter, sync 0x55, PID
(ID 0x12 → 0x92), data 12 34 56 78, enhanced checksum in firmware.
PUSH `[checksum, 0x4C49]`, halt → `0x4C4A`.

### 6.2 USB low-speed device stack (enumeration + EP0)

`firmware/usb/usb_stack.asm` (506 w, FPGA vs fabric host peer +
co-sim 326,997 cycles, 128 packets, 0 decoder errors).
Pins: D+=PIN0, D−=PIN1; bus released except TX; D− pull-up on.
Behaviour: real enumerating device — EP0 control transfers with
DATA0/DATA1 toggle, 8-byte packets, wLength truncation, short-packet
termination, ACK/NAK/STALL; GET_DESCRIPTOR (device/configuration/
string, product "Tarang"), SET_ADDRESS (applied after STATUS),
SET/GET_CONFIGURATION, GET_STATUS; all other requests STALL. Bus
reset (SE0) re-enumerates; wrong-address/bad-CRC packets ignored
without handshake. Descriptors live in data RAM as a fixed 70-halfword
host-fed image loaded with the firmware (halfword map in the image
header: 0x000 device, 0x010 config, 0x020/0x024 strings, 0x030
directory, 0x03A request table). Idle host word `0x0000` halts.
Limits: enumeration + EP0 only — HID does not fit (~596 w measured);
FPGA proof is vs a fabric host peer, not PC enumeration (no analog
transceiver/cable). TX timing +0.38 % (LS tolerance ±1.5 %).

### 6.3 Observer capture demo

`firmware/observer/observer.asm` (89 w, FPGA milestones 0x7fff,
signature 0xf22e4fa3). Self-contained: SPI 0xA53C with Observer off,
same transfer with EDGE capture on CS#/SCLK/MOSI, then one UART byte
0x55 captured on PIN0; PUSH `[deltaA, deltaB, ptr_after_spi,
ptr_final, 0x0B5E]`, EVT 0, HLT (deltaA must equal deltaB —
non-intrusion). Host then RD_TRACE-dumps 54 entries and reconstructs
MOSI=0xA53C from trace pins. This is the template for arming the
Observer around your own transaction (§5.1).

### 6.4 Expansion protocols (25, proof/demo images, all FPGA-passed)

Each: GO → fixed spec-timed transaction → PUSH result words → send
`0x00FF` → PUSH final magic → HLT. Wire evidence and cycle counts:
PROVEN_PROTOCOLS.md waves 1–3. Peer rows (HX711, QSPI, SMBus, SD-SPI,
SPI flash, radio control) prove execution/completion on FPGA with
loopback inputs; peer register/data values are co-sim-proven.

#### Wave 1 — timing showcases

- **NEC IR TX** `firmware/nec/nec.asm` (70 w): PIN0 IR LED, 38 kHz
  carrier (1316-cycle period, ~1/3 duty), leader 9/4.5 ms, addr 0x20
  cmd 0x10 + complements LSB-first. PUSH `[0x20, 0x10, 0x4E44]`,
  halt → `0x4E45`.
- **RC-5 IR TX** `firmware/rc5/rc5.asm` (46 w): PIN0, 36 kHz carrier,
  Manchester, 14 bits MSB-first (toggle=1, addr 0x05, cmd 0x0C).
  PUSH `[0x394C, 0x5242]`, halt → `0x5243`.
- **DShot600** `firmware/dshot/dshot.asm` (72 w): PIN0 idle low,
  MSB-first, bit 83.33 cycles (83/83/84 dither), T1H 62/T0H 31,
  throttle 1000 + CRC nibble in firmware, 4 frames.
  PUSH `[frame, 4, 0x4453]`, halt → `0x4454`.
- **SENT TX** `firmware/sent/sent.asm` (88 w): PIN0 idle high, tick
  150 cycles (3 µs), sync 56 ticks, status+3 data nibbles, J2716
  CRC-4 in firmware. PUSH `[0x5ABC, crc, 0x5345]`, halt → `0x5346`.
- **DHT22 host read** `firmware/dht22/dht22.asm` (76 w, FPGA vs
  fabric peer): PIN0 open-drain + pull-up; 1 ms start, peer 40 bits
  measured by polling loop. PUSH `[b0..b4, checksum_ok, 0x4448]`
  (45.2 %RH, 23.5 °C vs peer), halt → `0x4449`. Bad-checksum frame
  reports checksum_ok=0.
- **Servo PWM** `firmware/servo/servo.asm` (43 w): PIN0, 50 Hz
  frames, pulses 1.0/1.5/2.0 ms exact. PUSH `[3, 0x5356]`,
  halt → `0x5357`.
- **Stepper step/dir** `firmware/stepper/stepper.asm` (41 w):
  STEP=PIN0, DIR=PIN1; 8 steps fwd + 4 rev at 2 kHz, 100 µs pulses.
  PUSH `[12, 0x5354]`, halt → `0x5355`.
- **Quadrature decode** `firmware/quadrature/quadrature.asm` (50 w,
  FPGA vs fabric peer): A=PIN1, B=PIN2 Gray code polled via PGET;
  runs to 48 transitions. PUSH `[net, transitions, 0x5144]`
  (net +16 vs peer), halt → `0x5145`.
- **Wiegand 26-bit TX** `firmware/wiegand/wiegand.asm` (83 w):
  D0=PIN0, D1=PIN1 idle high, 50 µs pulses, 250 µs interval,
  facility 0x2A card 0x1234, parity in firmware.
  PUSH `[0x2A, 0x1234, 0x5747]`, halt → `0x5748`.
- **HX711 read** `firmware/hx711/hx711.asm` (64 w): SCK=PIN0,
  DOUT=PIN1; waits ready (bounded timeout → `0xFFFF` first), 24 bits
  MSB-first + gain pulse (25 total, gain 128).
  PUSH `[b2, b1, b0, 0x4858]`, halt → `0x4859`.

#### Wave 2 — bus / industrial

- **Modbus RTU TX** `firmware/modbus/modbus.asm` (93 w): PIN0,
  19200 baud (2604 cycles/bit), frame `11 03 00 6B 00 03` + CRC16
  computed in firmware, ≥3.5-char silent intervals.
  PUSH `[crc16, 0x4D42]`, halt → `0x4D44`.
- **DALI TX** `firmware/dali/dali.asm` (59 w): PIN0 idle high,
  1200 baud Manchester (Te 20833 cycles), forward frame addr 0x0A
  data 0x64. PUSH `[0x0A64, 0xDA10]`, halt → `0xDA12`.
- **QSPI quad read** `firmware/qspi/qspi.asm` (122 w): CLK=PIN2,
  CS#=PIN5, IO0=PIN3, IO1=PIN4, IO2=PIN0, IO3=PIN1; cmd 0x6B +
  addr 0x001000 1-bit, 8 dummy, quad data vs peer, CLK 500 kHz.
  PUSH `[data0..data3, 0x5152]`, halt → `0x5154`.
- **I2S TX** `firmware/i2s/i2s.asm` (73 w): BCLK=PIN2 (~1.43 MHz),
  WS=PIN0, SD=PIN3; 16-bit stereo, standard 1-BCLK WS offset,
  frames L/R 0x1234/0x5678, 0x9ABC/0xDEF0.
  PUSH `[0x1234, 0x5678, 0x9ABC, 0xDEF0, 0x4932]`, halt → `0x4934`.
- **SMBus + PEC** `firmware/smbus/smbus.asm` (198 w): SCL=PIN6,
  SDA=PIN7 open-drain, ~100 kHz; Write Byte + Read Byte vs peer
  0x48, CRC-8 PEC both ways computed/verified in firmware.
  PUSH `[0x3C, pec_ok, pec_rx, 0x5342]`, halt → `0x5344`.
- **HD44780 4-bit LCD** `firmware/hd44780/hd44780.asm` (88 w):
  RS=PIN0, E=PIN1, D4–D7=PIN2–PIN5 (R/W tied low); spec init
  3,3,3,2 → 28 0C 06 01, prints "Hi".
  PUSH `[0x4869, 0x4844]`, halt → `0x4846`.
- **APA102** `firmware/apa102/apa102.asm` (103 w): CLK=PIN2,
  DATA=PIN3, MSB-first, CLK 10 cycles = 5 MHz; start frame, 4 LED
  frames (brightness + BGR), end frame. PUSH `[4, 0x4150]`,
  halt → `0x4152`.
- **SD card SPI init** `firmware/sdspi/sdspi.asm` (167 w):
  SCLK=PIN2, MOSI=PIN3, MISO=PIN4, CS#=PIN5, mode 0, 391 kHz;
  CMD0/CMD8/ACMD41 vs peer card, CRC7 verified.
  PUSH `[cmd0_R1, cmd8_R1, R7×4, attempts, final_R1, 0x5344]`,
  halt → `0x5346`.
- **SPI flash** `firmware/spiflash/spiflash.asm` (101 w): same SPI
  pins, mode 0, 3.6 MHz; JEDEC 0x9F → EF 40 18, Read 0x03 @0x001000
  → DE AD BE EF vs peer. PUSH `[EF,40,18, DE,AD,BE,EF, 0x5346]`,
  halt → `0x5348`.

#### Wave 3 — RC / radio control

Radio rows drive the chip's SPI register interface (pins 2/3/4/5,
mode 0, 11 cycles/bit = 4.55 MHz) against a peer register model —
"drives the radio chip", no RF claim.

- **SBUS TX** `firmware/sbus/sbus.asm` (106 w): PIN0 inverted,
  100 kbaud 8E2, 25-byte frame, 16 channels × 11 bit.
  PUSH `[25, 0x5342]`, halt → `0x5344`.
- **CRSF TX** `firmware/crsf/crsf.asm` (135 w): PIN0, 420 kbaud 8N1,
  RC-channels frame (addr 0xC8, type 0x16), CRC8/DVB-S2 in firmware.
  PUSH `[crc, 26, 0x4352]`, halt → `0x4354`.
- **FrSky S.Port** `firmware/sport/sport.asm` (94 w): PIN0 inverted
  57600 baud 8N1, byte stuffing + FrSky CRC in firmware.
  PUSH `[crc, 10, 0x5350]`, halt → `0x5352`.
- **LoRa SX127x control** `firmware/lora/lora.asm` (87 w): read
  RegVersion (0x12), OpMode LoRa sleep, Frf 915 MHz, PaConfig,
  readback vs peer. PUSH `[version, opmode, 0x4C52]`, halt → `0x4C54`.
- **nRF24L01 control** `firmware/nrf24/nrf24.asm` (77 w): STATUS,
  CONFIG/RF_CH/RF_SETUP write + readback, FLUSH_TX vs peer.
  PUSH `[status, rf_ch, 0x4E52]`, halt → `0x4E54`.
- **CC1101 control** `firmware/cc1101/cc1101.asm` (95 w): SRES,
  IOCFG2, FREQ 915 MHz, MDMCFG4, PARTNUM/VERSION, SRX vs peer.
  PUSH `[partnum, version, 0x4342]`, halt → `0x4344`.

## 7. Adapting a proof image into a driver

1. Copy the image; replace fixed immediates with RX FIFO words
   (RXNE-guarded PULLs, §4) or a data-RAM framebuffer filled from
   host words (WS2812/DMX/CAN pattern).
2. Keep the timing loops untouched — they are cycle-counted; any
   instruction added inside a bit cell changes the wire timing.
   Refill registers in inter-bit gaps (CAN does this from data RAM).
3. Reassemble, run the image's decoder test against the golden
   model, and replay co-sim before trusting it on hardware
   (PROVEN_PROTOCOLS.md §Reproduce).
4. Arm the Observer around the transaction (§5.1) and RD_TRACE-dump
   it — if the trace disagrees with your intent, the trace is right.

*AI disclosure: see README. Every protocol claim above is gated by
the proofs indexed in [PROVEN_PROTOCOLS.md](PROVEN_PROTOCOLS.md).*
