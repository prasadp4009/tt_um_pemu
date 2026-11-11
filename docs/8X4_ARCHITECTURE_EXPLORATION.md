# 8x4 Architecture Exploration — Tarang (tt_um_pemu)

**Status: exploration only. No RTL written, nothing merged to main, no
functionality built in this phase.** The only config change is the
`info.yaml` tiles move (6x4 → 8x4) on branch `dev/8x4`. Everything below
is measured, designed, and written up so the next build step can be
picked with numbers on the table.

**Date:** 2026-11-10 · **Branch:** `dev/8x4` (from `main@f71fa4c`,
tagged `v1.0-proven-512` before branching — see §8).
**Baseline:** the proven 512-word design — 41.4% instance / 31.6%
stdcell utilization, die 1289.28 × 710.64 µm = 916,214 µm², power
6.56 mW typ, slow-corner WNS −2.824 ns (fmax ≈ 43.8 MHz),
`FINAL_STATS.md` §8, run 40699493628.
**Trigger:** Jane Street confirmed 8x4 tiles for the March 2027 shuttle
(blog update Nov 9; organizer email Nov 10, Ben and Anish); Tiny
Tapeout says the tile sizes are final; the template main branch now
targets CMOS5L.

**Evidence rule:** every number below is measured from a project file,
the PDK library on starklabs, or the Tiny Tapeout template DEF on
starklabs (paths named inline), or is arithmetic shown inline. Nothing
is estimated without being labelled as an estimate.

---

## 1. Measured 8x4 headroom

### 1.1 Die and core

| | 6x4 (proven) | 8x4 (this branch) |
|---|---|---|
| Die rectangle (template DEF, `tt/tech/ihp-sg13g2/def/tt_block_*_pgvdd.def`, `DIEAREA`) | (0 0) (1289280 710640) = 1289.28 × 710.64 µm | (0 0) (1724160 710640) = **1724.16 × 710.64 µm** |
| Die area | 916,214 µm² | **1,225,245 µm²** |
| Delta | — | **+309,031 µm² (+33.7%), +8 tiles** |
| Core (6x4 measured 1283.52 × 703.08; 8x4 by same margins, estimate) | 902,338 µm² | ≈ 1,208,174 µm² |

Note the 8x4 width is 1724.16 µm, not the naive 1289.28 × 8/6 =
1719.04 µm — the template DEF is authoritative and the extra 5.12 µm
is edge/pad-ring accounting. All area math below uses the DEF number.

### 1.2 Utilization projection for the unchanged design (estimate)

Instance area today ≈ 0.414 × 902,338 ≈ **373,568 µm²**; stdcell
area ≈ 0.316 × 902,338 ≈ **285,139 µm²**. Carried unchanged onto 8x4:

- Instance utilization ≈ 373,568 / 1,208,174 ≈ **30.9%** (was 41.4%).
- Stdcell utilization ≈ 285,139 / 1,208,174 ≈ **23.6%** (was 31.6%).
- Free instance area ≈ **834,600 µm²** (was ≈ 528,800 µm²).

**This is a projection, not a measurement** — the branch gds run
measures the real numbers (§8; blocked on push at time of writing).

### 1.3 Macro table — measured from the PDK on starklabs

Library: `ihp-sg13g2` ciel `c4b8b4e…` (the version the flow uses),
`libs.ref/sg13g2_sram/lef/`. SIZE is the LEF `SIZE` line; "pins" is
the `PIN`-block count (same counting method as the Oct 27 IMEM
analysis, whose 189/191 figures for 256x32/512x32 reproduce exactly).

| Macro | LEF size (µm) | Area (µm²) | % of 8x4 die | Pins | Status |
|---|---|---|---|---|---|
| RM_IHPSG13_1P_256x32_c2_bm_bist | 416.64 × 118.78 | 49,489 | 4.0% | 189 | candidate data RAM (small) |
| RM_IHPSG13_1P_512x32_c2_bm_bist | 416.64 × 191.34 | 79,720 | 6.5% | 191 | **current u_imem**; candidate data RAM |
| RM_IHPSG13_1P_1024x32_c2_bm_bist | 416.64 × 336.46 | 140,183 | 11.4% | 193 | IMEM-1024 candidate (§4) |
| RM_IHPSG13_1P_1024x8_c2_bm_bist | 146.88 × 336.46 | 49,414 | 4.0% | 73 | **current u_tmem** (204 trace entries) |
| RM_IHPSG13_1P_256x8_c3_bm_bist | 236.8 × 74.1 | 17,545 | 1.4% | 69 | — |
| RM_IHPSG13_1P_512x8_c3_bm_bist | 236.8 × 110.38 | 26,138 | 2.1% | 71 | — |
| RM_IHPSG13_1P_4096x8_c3_bm_bist | 236.8 × 618.3 | 146,414 | 11.9% | 77 | deep-trace candidate (§3) |
| RM_IHPSG13_1P_256x16_c2_bm_bist | 236.8 × 118.78 | 28,127 | 2.3% | 109 | narrow data RAM |
| RM_IHPSG13_1P_512x16_c2_bm_bist | 236.8 × 191.34 | 45,309 | 3.7% | 111 | narrow data RAM |
| RM_IHPSG13_1P_1024x16_c2_bm_bist | 236.8 × 336.46 | 79,674 | 6.5% | 113 | narrow data RAM |
| RM_IHPSG13_1P_1024x64_c2_bm_bist | 784.48 × 336.46 | 263,945 | 21.5% | 353 | not a candidate (oversized) |

Findings:

- **No 2048x8 macro exists** in this library — trace depth has no
  middle step between 1024x8 (204 entries) and 4096x8 (819 entries).
- All candidate views verified present (gds / lef / lib ×3 corners /
  cdl / verilog) for 4096x8_c3, 1024x32_c2, and 256x32_c2. The
  4096x8 is a **_c3** BIST variant while the current trace macro is
  **_c2** — flow acceptance of the _c3 BIST configuration must be
  verified at hardening time, not assumed.
- The 4096x8 is **618.3 µm tall** against a ≈703 µm core height:
  it fits, with ≈85 µm of slack, but it dominates the floorplan
  height. Its pin-row orientation must be verified before placement
  (October saga lesson: both current macros carry all signal pins on
  their bottom edge and must sit FS at the core bottom edge, pins
  facing in).
- **Dual-port (2P) macros exist** in the library
  (`RM_IHPSG13_2P_256x32`, `RM_IHPSG13_2P_1024x32`, lib views
  present). Whether the flow supports them, and whether the design
  wants them (simultaneous host + PE access, no arbitration stalls),
  is an open question for the data-RAM decision (§2.4).
- **Stale comment, flagged not fixed:** the `info.yaml` tiles line
  still reads `# Valid values: 1x1, 1x2, 2x2, 3x2, 4x2, 6x2 or 8x2`
  — a template comment that predates 8x4. The flow accepts 8x4 per
  the Jane Street update; the comment was deliberately left untouched
  by the config-only move (one-line diff discipline).

---

## 2. DATA RAM — the biggest unlock

**Why:** the stretch campaign's headline finding was that the binding
constraints were instruction memory (256 words) and **the lack of
data RAM**. IMEM-512 fixed the first; the RAM is still missing.
Consumers: CAN DLC > 2 (audit item 2), the full USB device stack
(audit item 7e), and firmware buffering generally. Nothing else in
this document matters as much, because this is the last *structural*
limitation: everything else is firmware, a harness, or a decision.

### 2.1 Option A — PE load/store via new instructions

- **Mechanism:** new LD/ST instructions claiming reserved opcodes
  (opcodes 24–63 are unassigned; ISA_v0.2 §3). Random access, one
  address per instruction, ~1-cycle access once addressed.
- **RTL:** decode + address path + a second SRAM port/arbitration
  against the IMEM fetch and the host port; the PE already arbitrates
  IMEM vs host, so the pattern exists, but a second memory doubles
  the arbitration surface.
- **ISA impact:** claiming a reserved opcode **forces a v0.3 bump**
  per ISA_v0.2 §10 — issued as a v0.3 note, same governance as the
  IMEM-512 activation.
- **Verification:** new benches (RAM read/write, arbitration,
  host/PE contention), formal memory-consistency properties, full
  regression gate, CI hardening, Zybo re-proof. The largest cost of
  the three options.

### 2.2 Option B (recommended) — sreg window, no new opcodes

- **Mechanism:** a `DRAM_ADDR` / `DRAM_DATA` sreg pair, accessed
  with the existing MRS/MSR instructions. Write the address, then
  read/write the data word. 2–3 cycles per word; sequential access
  (streaming) is the natural pattern, random access costs an address
  write per word.
- **Sreg room (measured):** the sreg space is 6-bit (`ISA_v0.2.md`
  §4), 0x00–0x3F. Assigned today: 0x00 STATUS through 0x12 OBS_CTL
  (19 sregs). **Free: 0x13–0x3F (45 slots)** — a two-sreg window
  (e.g. 0x13 DRAM_ADDR, 0x14 DRAM_DATA) fits with ample room and
  claims no opcode.
- **ISA impact:** sreg assignment needs an ISA-lead ruling; the
  honest reading is that it lands as a v0.3 note like IMEM-512 (new
  programmer-visible registers), not a silent addition. Smaller blast
  radius than Option A — no decode change, no opcode claimed.
- **Why it is sufficient for both consumers:** CAN streams bytes
  sequentially during the data field (the audit's own redesign
  sketch); USB buffers are sequential (descriptors, SETUP packets,
  multi-packet dispatch state). Neither consumer needs single-cycle
  random access. **Measure first:** revisit Option A only if a
  consumer proves it needs random-access speed.
- **RTL:** address/data registers + SRAM wrapper + arbitration with
  the host load path (host must be able to preload the RAM, e.g. a
  LOAD_DRAM host command — adding a host-port command also falls
  under the §10 v0.3 triggers, so it rides in the same note).

### 2.3 Option C — host-only mailbox (listed to exclude it)

A RAM the host can fill but the PE cannot read is not a data RAM for
firmware purposes. It serves neither CAN nor USB. Excluded, not
recommended, recorded so it is not proposed again.

### 2.4 Macro choice

| Macro | Area | % of 8x4 die | Holds | Verdict |
|---|---|---|---|---|
| 256x32 | 49,489 µm² | 4.0% | 1 KiB | Adequate only if firmware budgeting shows 1 KiB suffices (CAN frames + USB buffers are small; the budget must be written before choosing). |
| **512x32 (recommended default)** | **79,720 µm²** | **6.5%** | **2 KiB** | **Matches the IMEM width, covers CAN frames + USB descriptors/buffers with headroom, and is already proven in-flow twice over (current u_imem + Pettit's two-macro design).** |
| 1024x32 | 140,183 µm² | 11.4% | 4 KiB | Oversized for the known consumers; no firmware asks for 4 KiB today. |
| 512x16 | 45,309 µm² | 3.7% | 1 KiB (16-bit words) | Only if the CAN streaming design wants 16-bit chunks; narrower bus, same area class as 256x32. Decide from the firmware sketch, not now. |

The 2P question (§1.3): a dual-port macro would let the host
preload while the PE runs, removing arbitration stalls. It is a
genuine fork — 1P keeps the design's existing arbitration pattern,
2P removes a stall class at the cost of flow/BIST unknowns. The
decision needs the flow-support answer first; it does not block
choosing Option B's interface.

### 2.5 Firmware impact (the two consumers)

- **CAN DLC > 2 (audit item 2):** today all 16 GPRs are allocated
  mid-frame and the data stream (≤16 bits at DLC ≤ 2) must survive
  SOF..DLC in one register. With DRAM: the host preloads frame
  bytes; firmware streams bytes from DRAM during the data field
  (the audit's redesign sketch — streaming out of a buffer during
  the data field, so frame timing never waits on the host); DLC to
  8 becomes feasible. Still required: a re-timed cell loop, a
  firmware rewrite, CAN bench updates, co-sim re-record (baseline
  6,366 cycles), and Zybo proof with a peer + transceiver.
- **Full USB device stack (audit item 7e):** merged TX+RX is
  299 words with 213 spare at IMEM-512. The stack still needs SETUP
  decode, enumeration state, control transfers, and descriptors —
  the *logic* fits in the spare IMEM words; the *buffers* need DRAM.
  Multi-packet dispatch (flagged as an optional exception in the
  FPGA stretch scope) also becomes writable with dispatch state in
  DRAM.

### 2.6 Verification cost

New benches (DRAM read/write, arbitration, host/PE contention),
host-command benches if a LOAD_DRAM command is added, formal
memory-consistency properties, full regression gate (643 benches +
formal 32/32 + co-sim 11/11, re-recorded where traces change), one CI
hardening round, Zybo re-proof. Nothing is waived — the same gate
discipline as the IMEM-512 expansion.

---

## 3. Deeper Observer trace

**Current:** trace SRAM is `RM_IHPSG13_1P_1024x8` (49,414 µm²), 1024
bytes = **204 entries** of 40-bit {timestamp, pins} (5 bytes each),
saturating, never wrapping (STATUS[12] TRACE_WM sticky, OBS_PTR
saturates at 204).

**Options:**

| Option | Macro | Area | Entries | Cost |
|---|---|---|---|---|
| Keep 1024x8 | current | 0 | 204 | 0 |
| **Swap to 4096x8_c3** | 236.8 × 618.3 µm | 146,414 µm² (11.9% of 8x4 die) | **819 (4× depth)** | Macro swap (same pattern as the IMEM-512 swap: cell name + views + OBS_PTR width) + bench updates + CI round |
| 512x8_c3 (smaller) | 236.8 × 110.38 µm | 26,138 µm² | 102 (halves depth) | Nonsense direction — listed only to show the family is not monotonic in usefulness |

**There is no middle step:** no 2048x8 macro exists in the library
(§1.3). Depth jumps 204 → 819 or not at all.

**The honest note (audit item 6):** depth without capture is
unverifiable. No hardware trace-SRAM capture has ever been
demonstrated — the Zybo harness has no RD_TRACE path (the loader FSM
implements LOAD_IMEM / VERIFY / GO / TRANSFER / RD_TXFIFO only), and
using the silicon path that already exists (host RD_TRACE command
0x07, Observer configured via MSR) needs a scoped harness build
(firmware image + loader-FSM extension + Vivado rebuild + validation).
That build is **independent of area** and can proceed in parallel
with the 8x4 work.

**Recommendation: defer the trace swap until the harness is scoped.**
Do not spend 146,414 µm² (and 618.3 µm of floorplan height) on depth
nobody can read yet. When the harness exists, the 4096x8 swap is a
mechanical follow-on — but verify the _c3 BIST variant's flow
acceptance first (§1.3).

## 4. IMEM-1024 verdict — unchanged: rejected, nothing needs it

- **Cost:** swap 512×32 → 1024×32: +60,463 µm² (140,183 − 79,720);
  same 416.64 µm width, +145.12 µm height; pin row +2 by analogy with
  the 512 swap (A_ADDR[9] + its BIST twin). All views verified
  present (§1.3).
- **Consumer check:** the largest image contemplated is 291 words
  (merged USB TX+RX); the 512-word IMEM leaves 213 spare. The USB
  device stack's logic fits in the spare words (§2.5); its buffers
  need DRAM, not more IMEM. No current plan produces a single image
  above 512 words.
- **Verdict (confirming the Oct 27 analysis):** rejected. 8x4 room
  does not create a consumer for 1024 words. **Revisit condition:**
  a credible single image exceeding 512 words — e.g. the USB stack
  plus a second full protocol image with no dispatch story. If that
  ever appears, the swap is the same mechanical pattern as 512.

## 5. Second PE — feasibility sketch (study-first, build-later)

The competition gives stretch credit for concurrent/dual roles, and 8
extra tiles make a dual-engine design geometrically discussable. This
section is a **sketch, not a design**: it records what a second PE
would take and what is not yet known. **No RTL in this phase.**

**What it would take:**

- Second PE + second IMEM (512x32, +79,720 µm²) — the PE logic
  itself is the same 16,577-stdcell-class block, duplicated.
- Host-port sharing: the host port is a single two-wire framed link
  with one program/load path. Two PEs need an addressing scheme
  (separate PROG channels? a PE-select? shared FIFOs with tags?) —
  **no such scheme exists** in the ISA or the host protocol today.
- Trace: shared Observer (one trace SRAM, two trigger sources with
  source tags?) or a second trace SRAM — undecided, and the current
  Observer has no source-tag concept.
- Firmware model: two programs, two load sequences, two halt
  states. Who loads which, and what "the chip is running" means with
  two engines, is undefined.
- Clock/reset: shared, trivially. Power: roughly +6 mW-class (the
  512 design is 6.56 mW typ; a second PE + IMEM adds a similar
  order) — unmeasured, needs the hardening run.

**Area estimate (labelled estimate):** stdcell ≈ 2× (285,139 →
≈570,000 µm² ≈ 47% of the 8x4 core) + second IMEM 79,720 µm².
Geometrically fits on 8x4. Unproven — no floorplan exists.

**Risks:** arbitration complexity (the highest-risk new RTL in this
document), verification doubling (whole gate ×2 plus cross-PE
interaction benches), GDS time at the larger size, an undefined
firmware model, and unclear judging value — it is not established
that "two protocols at once" scores above "one protocol at a time,
reprogrammed in milliseconds," which the single PE already does.

**Not yet known:** the host-port sharing design; the program-loading
model; whether the judges' concurrent-role credit justifies the
complexity; GDS convergence at that size; power.

**Recommendation:** study-first. A one-page feasibility note with
costed options (shared vs separate trace, host-port scheme
candidates) before any RTL. Revisit after the DATA RAM lands — the
RAM is the prerequisite for any dual-role firmware anyway (two
engines sharing one RAM, or each with its own, is the first design
question the study must answer).

## 6. What 8x4 does NOT unlock (stated plainly)

- **On-chip 10BASE-T Ethernet.** Three independent grounds, none of
  them area (`stretch_results/ethernet.md`): Manchester half-bit
  50 ns = 2.5 cycles on the 20 ns grid (dithered edges ±10 ns vs the
  802.3 ±5.5/±8.0 ns jitter limit); exact Manchester needs a 100 MHz
  grid vs slow-corner fmax ≈ 43.8 MHz; 10BASE-T needs an analog PHY
  (differential template, magnetics, squelch) and Tarang exposes only
  3.3 V digital GPIO. The feasible route is unchanged: Tarang +
  external PHY over MII/SPI as a system, honestly labelled.
- **Slow-corner 50 MHz guarantee.** The critical path is the IMEM
  fetch net (`u_imem/A_DOUT[17/18]`); it needs fanout buffering /
  replication or fetch pipelining — a redesign, not tiles. One
  mitigating note: a roomier floorplan should converge faster (a
  fellow entrant's 8x4 GDS run took ~4h04m vs ~5h11m at 6x4), but
  the WNS class will persist until the path is redesigned.
- **CAN DLC > 2 by itself.** 8x4 supplies the RAM that makes the
  datapath redesign possible (§2.5); it is not the redesign.
- **Observer hardware capture by itself.** Needs the harness build
  (§3), not area.
- **T17 WAIT presets (65536 / 1M cycles).** A decision item (audit
  item 1, Option A vs B), not an area item. The as-built 256/4096 +
  CONFIG_ERR behavior is safe and proven; the ruling is the ISA
  lead's, at zero area cost either way.

---

## 7. Recommended build order

1. **8x4 config + GDS green (this branch, in progress).** One-line
   config move, full CI, measured utilization/WNS/precheck from the
   real 8x4 run. Nothing else builds on an unmeasured floorplan.
2. **DATA RAM decision (user pick — §2).** Interface (Option B
   recommended), macro (512x32 recommended default), 1P vs 2P open
   question. This is the decision that gates everything below it.
3. **CAN DLC > 2 redesign + USB device-stack firmware.** The two
   consumers of the RAM, in that order (CAN first: it has the
   sharpest proof — a peer-observed DLC-8 frame; USB second: it is
   the larger firmware build).
4. **Observer harness build (parallel, independent of area).** The
   capture is the top remaining score item and needs no 8x4
   anything; it can proceed on the 6x4-proven bitstream path while
   the RAM work hardens. Needs the user's go-ahead on the harness
   scope (audit item 6).
5. **Deferred:** IMEM-1024 (revisit only if a single image exceeds
   512 words), second PE (revisit after the DATA RAM lands, with the
   feasibility study first).

**Decisions needed from the user before any RTL is written:**

- (a) Data-RAM interface: Option B (sreg window) vs Option A
  (new LD/ST instructions), and macro: 512x32 vs 256x32; 1P vs 2P.
- (b) Build order: RAM first vs Observer harness first (they are
  parallel-capable; the question is where attention goes).
- (c) Second PE: commission the feasibility study, or park it.
- (d) Unblock pushes (see §8): `gh` re-authentication on starklabs.

## 8. Status and blockers

- **Tag:** `v1.0-proven-512` → `f71fa4c` (annotated; "Proven
  512-word Tarang design, all CI green, FPGA-proven on Zybo.
  Rollback point for the 8x4 exploration."). **Local only** (see
  push blocker).
- **Branch:** `dev/8x4` @ `0f1b6e2` (config commit) + this doc.
  Branch diff vs main: `info.yaml` (1 line, tiles 6x4 → 8x4) and
  `docs/8X4_ARCHITECTURE_EXPLORATION.md` (new). No `src/`, no other
  config, no main change.
- **Config verification (local):** `info.yaml` parses
  (`yaml.safe_load`, tiles = `8x4`).
- **Local bench re-run:** Full Verilator suite on dev/8x4 2026-11-10: PASS 643/643 - pe 357, host 139, observer 35, top 112 (bench test/run_verilator.sh all, Verilator 5.053). The config-only change and the new doc touch no RTL, so this is the expected result; branch CI on push remains the authoritative gate.
- **Branch CI:** NOT TRIGGERED — no docs/test runs exist for
  `dev/8x4` because the branch has never been pushed (push blocker
  below). There is nothing to wait on and nothing has failed; the
  runs will exist after the first push.
- **GDS run:** NOT TRIGGERED, for the same reason. Expected ≈4h
  once triggered (a fellow entrant's 8x4 GDS took ~4h04m; the
  roomier floorplan may converge faster than 6x4's ~5h11m, but that
  is their data, not ours).
- **Push blocker (the one thing stopping CI):** the `gh` token on
  starklabs is invalid (`gh auth status`: "The token in
  /home/jarvis/.config/gh/hosts.yml is invalid"); there is no git
  credential helper configured; SSH to GitHub fails with
  "Permission denied (publickey)"; `gh auth refresh` hangs waiting
  for interactive auth. Every push in this phase failed with
  `fatal: could not read Username for 'https://github.com'`. **No
  work in this phase is lost** — tag, branch, config commit, and
  this doc all exist locally on starklabs and are ready to push.
  **Unblock (user action, ~2 minutes):** on starklabs, run
  `gh auth login -h github.com` and complete the browser/device
  flow (or otherwise restore a valid `gh` token / add an SSH key),
  then from `/home/jarvis/asic/projects/js-pemu`:
  `git push github v1.0-proven-512 dev/8x4`. That one push
  publishes the tag + branch, triggers branch docs/test/gds CI, and
  unblocks the rest of this plan. If the token cannot be restored,
  the fallback is creating a fresh fine-grained PAT with `repo`
  scope and configuring it as the credential helper — also a user
  action; do not paste tokens into chat.
