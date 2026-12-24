# ISA Addendum — Data RAM Window (DRAM_ADDR / DRAM_DATA / DRAM_CTL)

*Status: implemented and merged to `main` 2026-12-21 (tag
`v1.1-proven-dram`). First Stage-2 consumer: CAN DLC 0-8 TX streaming
(`firmware/can/can.asm`, merged to `main` 2026-12-22). This addendum is a
pointer-form extension in the style of `docs/isa_v0.3_note.md`: the
frozen ISA v0.2 text is not rewritten.*

## Why

The 8×4 tile allocation (Jane Street update, Nov 2026) left roughly a
third of the die empty to the right of the trace SRAM. The ranked use of
that area (`docs/8X4_ARCHITECTURE_EXPLORATION.md`, Option B) is a data
RAM: the missing piece for payload protocols. CAN was capped at
DLC ≤ 2 because there is nowhere to put a frame buffer; a USB device
stack needs endpoint buffers. This addendum defines the PE-visible
window onto a 512×32-bit (2 KiB) single-port SRAM macro
(`RM_IHPSG13_1P_512x32_c2_bm_bist`, same family as IMEM).

## Sreg map (no new opcode)

Access is through the existing `MRS`/`MSR` instructions. Three
previously unallocated sregs are assigned:

| Sreg | Name | Access | Reset | Meaning |
|------|------|--------|-------|---------|
| 0x14 | `DRAM_ADDR` | RW | 0x0000 | Window address: 10-bit **halfword** address [9:0] (1024 halfwords = 512 words). Upper bits ignored on write, read as zero. |
| 0x15 | `DRAM_DATA` | RW | — | 16-bit halfword at `DRAM_ADDR`. `MSR` writes, `MRS` reads. |
| 0x16 | `DRAM_CTL` | RW | 0x0000 | Bit [0] `AUTO_INC`. Bits [15:1] reserved, read as zero. |

Unallocated sregs are now 0x17–0x3F (read-as-zero / write-ignored,
unchanged). Note: 0x13 remains `EVTFLAG`; an earlier exploration draft
that placed `DRAM_ADDR` at 0x13 was wrong and is superseded by this
addendum.

The window is 16-bit because the GPRs are 16-bit: a halfword is the
natural unit. Even `DRAM_ADDR` selects the low half of a 32-bit SRAM
word, odd the high half (byte-mask merge in hardware; the neighbor
halfword is never disturbed).

## Cycle semantics (normative)

DRAM accesses are ordinary instructions: **1+d cycles, no stalls, ever.**
The timing contract (T1) is unchanged; pin timing of surrounding
protocol code is unaffected. The 1-port SRAM has registered output, so
the address for the *next* read is presented combinationally during the
current instruction's base cycle — the same trick IMEM fetch uses for
next-PC. Rules:

1. **`MSR DRAM_ADDR`** commits the new address at the end of its base
   cycle and presents it to the macro during that base cycle.
   Therefore **`MRS DRAM_DATA` in the next instruction reads
   `mem[new_addr]`** — no bubble needed after an address change.
2. **`MRS DRAM_DATA`** returns the halfword at `DRAM_ADDR`. With
   `AUTO_INC=1` it post-increments `DRAM_ADDR` (mod 1024) and presents
   `addr+1` during its base cycle, so **back-to-back `MRS DRAM_DATA`
   streams 1 halfword/cycle** (2 cycles per 32-bit word).
3. **`MSR DRAM_DATA`** writes the halfword; the write commits at the
   end of the base cycle (delay cycles never write). With
   `AUTO_INC=1` it post-increments, so **back-to-back `MSR DRAM_DATA`
   streams 1 halfword/cycle**. The macro is run write-through
   (MEN=1, REN=1, WEN=1 per the datasheet operation table), so
   **read-after-write at the same address (`AUTO_INC=0`) returns the
   written value in the next instruction**.
4. **Turnaround hazard (the one sharp edge).** `MRS DRAM_DATA` in the
   instruction *immediately following* an `AUTO_INC=1` `MSR DRAM_DATA`
   write returns stale data: during the write cycle the single port was
   busy writing, so the registered output still holds the just-written
   word, and the read selects a half of *that* word by the new
   address's low bit. Firmware must insert **one bubble instruction**
   (any instruction — an `MSR DRAM_ADDR` rewind is the natural choice)
   or a delay field `d≥1` on the write before reading after a write
   stream. Direction switches are rare (streams are unidirectional);
   the cost is one cycle per switch. The stale value is deterministic
   and is pinned by bench check, formal proof `dram_raw_hazard`, and
   the golden model — it is defined behavior, not undefined behavior.
5. **Wrap:** `DRAM_ADDR` is 10 bits; auto-increment wraps
   0x3FF → 0x000. There is no bounds fault.
6. **Delay fields** behave as for any instruction: effects commit in
   the base cycle; delay cycles present the current window address, so
   a delay on a write doubles as the turnaround bubble (rule 4).

Sequential cost summary: after one `MSR DRAM_ADDR` setup, store and
load streams run at **1 cycle/halfword = 2 cycles/32-bit word**
(40 ns/word at 50 MHz). A CAN frame (8 payload bytes = 4 halfwords)
streams in 4 cycles against a 1 Mbit/s bit period of 50 cycles; USB
low-speed byte periods are hundreds of cycles. The window is never the
bottleneck.

## Reset and contents

`DRAM_ADDR` and `DRAM_CTL` reset to 0 on `rst_n` and on entering
program mode (so every GO starts from a known window state, per the
competition reset rule). **SRAM contents are not reset**: undefined at
power-on, preserved across HLT, GO, and reprogramming. Firmware must
not rely on initial contents. While halted or in program mode the PE
issues no writes (write enable is gated by instruction execution).

## Access scope

PE-only in this stage. The host port cannot read or preload DRAM;
host preload (e.g. loading a CAN payload from the host) is a possible
later addition and would need its own host-command definition.

## Worked example

```asm
        msr r15, DRAM_CTL        ; AUTO_INC = 1        (r15 = 1)
        msr r0, DRAM_ADDR        ; addr = 0
fill:   msr r2, DRAM_DATA        ; mem[addr++] = r2    (1/cycle stream)
        add r2, r2, r15
        djnz r3, fill
        msr r0, DRAM_ADDR        ; rewind = turnaround bubble
read:   mrs r4, DRAM_DATA        ; r4 = mem[addr++]    (1/cycle stream)
        ...
```

Full proof program: `firmware/dram/dram.asm` (pattern fill, checksum,
verify, wrap, random access; pushes `[mismatch, sum, xor, 0xD2A4]`).

## Verification

- Bench `test/tb_pe.v` Part 13 (38 checks): store/load, read-after-
  write, streams, wrap, boundaries, delay behavior, hazard value,
  pin-timing interleave, contents preservation.
- Formal (`test/formal/gen_dram.py`): `dram_wen_gate` (write enable
  only in the `MSR DRAM_DATA` base cycle, arbitrary instruction
  stream), `dram_stream_integrity`, `dram_wrap_seq`,
  `dram_raw_hazard`, `dram_noinc_overwrite`.
- Co-sim: `dram` case, cycle-exact against the golden model
  (`firmware/tools/sim.py` models the registered-output presentation).
- FPGA: proof firmware on Zybo (see branch commit record).

## Version judgment (owner decision)

ISA §10 forces a version bump for a claimed opcode, a semantics change,
a STATUS-bit assignment, a host-command addition, or a timing-contract
change. This addendum claims none of those — it assigns three sregs
from the unallocated range and adds no opcode — so the honest reading
is that it is addendum-class, like the IMEM-512 note, and does not by
itself force v0.3. Whether to fold it into a v0.3 document anyway
(alongside the IMEM-512 note) is the owner's call; this file is written
so it can be merged into either form without change.

## Known divergences / open items

- The website JS simulator (`docs/simulator.html`) models the DRAM
  window since 2026-12-23 (AUTO_INC streaming + turnaround hazard;
  contents zero-init there vs undefined at hardware power-on).
- Host-port DRAM preload: not built (see Access scope).
- Stage-2 consumers landed: CAN DLC 0–8 TX and the USB device stack
  (descriptors in DRAM) are on main and proven; see
  `docs/PROVEN_PROTOCOLS.md`.
