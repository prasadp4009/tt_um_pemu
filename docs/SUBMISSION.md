# Tarang — Submission Checklist (Jane Street Protocol Emulator ASIC Competition)

*Prepared 2026-12-23, updated 2026-12-24 (submissions open).
Nothing here submits anything; the entry itself is Prasad's step.*

## Deadline and form status

- **Deadline: 18 January 2027, 23:59 AoE** (Anywhere on Earth).
  Winners early Feb 2027 (~4 designs), March 2027 CMOS5L shuttle.
- **Submissions are OPEN** (organizer email 2026-12-24). Form:
  <https://docs.google.com/forms/d/e/1FAIpQLSedL7exSkltl9oOoXaoSXMcSUmv0WwTRk4mNAC9xCSn_HaEyQ/viewform>
- **Resubmitting updates the entry — the latest submission is the one
  judged.** Strategy: submit early with the current proven state
  (`v1.6-proven-complete` + datasheet/programming docs once merged),
  then resubmit after any further polish (layout renders, HID) well
  before the deadline. There is no benefit to waiting for a perfect
  final state before the first submission; there is real risk in a
  first submission attempted on deadline day.
- Official pages:
  - Jane Street announcement:
    <https://blog.janestreet.com/protocol-emulator-asic-competition/>
  - Tiny Tapeout competition page:
    <https://www.tinytapeout.com/competitions/jane-street-tt-protocol-emulator/>
- What the form will ask for (per announcement FAQ): link to the
  **public repository** with RTL, tests, and a passing GDS/precheck
  from the Tiny Tapeout flow, plus architecture/ISA documentation,
  assembler/toolchain with example programs, and a verification
  write-up. All of those exist in this repo today.

## Judge first-look links (keep these green and current)

1. Repo: <https://github.com/prasadp4009/tt_um_pemu> — README leads
   with the debugger's-chip positioning, 39-protocol index link,
   honest timing note, limitations, reproduce commands, AI disclosure.
2. Website: <https://prasadp4009.github.io/tt_um_pemu/>
3. Simulator: <https://prasadp4009.github.io/tt_um_pemu/simulator.html>
   (actual firmware in-browser; CAN example = current DLC 0–8
   data-RAM firmware; DRAM window modelled incl. hazard).
4. Master proof index: `docs/PROVEN_PROTOCOLS.md`.
5. Technical datasheet: `docs/DATASHEET.md`; programming reference
   (host sequences + all 39 protocols): `docs/PROGRAMMING.md`.
6. Tiny Tapeout datasheet: `docs/info.md` (TT renders this).
7. Viewer: `docs/viewer/` on the site.

## Current proven state (main)

- Main tagged `v1.6-proven-complete`: 8×4 + data RAM, CAN DLC 0–8
  TX+RX (479 w combined, sim/co-sim), USB low-speed enumeration
  (FPGA, fabric host peer), Observer capture (FPGA, zero-cycle
  non-intrusion), 39 protocols, 25/25 expansion FPGA-passed
  (DHT22 + quadrature vs fabric peers).
- Gate: bench 681/681, formal 37/37, template 1/1, co-sim 19/19 +
  CAN RX (canrx/canrxbad) + 25/25 decoders/replays, CI
  docs/test/gds+precheck+gl_test/Pages green.
- RTL (`src/`) unchanged since the data-RAM hardening; every merge
  since has been firmware/docs/harness only.

## Landed 2026-12-23 (batch merge)

- ☑ CAN RX receiver-to-DRAM (`dev/can-rx`) — CAN TX+RX stated in
  README/site/index.
- ☑ Fabric peers for DHT22 + quadrature (`dev/fabric-peers`) — 25/25
  FPGA stated in index/README/site.
- ☑ Submission prep (`dev/submission-prep`) — README/site/datasheet
  truth pass, JS DRAM model, this checklist.

## Final gate before submitting (on the exact submission commit)

1. Merge all approved branches; no unmerged claim anywhere in docs.
2. Full gate: bench 681/681, formal 37/37, template 1/1, co-sim
   19/19 identical counts + canrx/canrxbad + 25/25, FPGA spot
   (SPI 0xa6b864d9, DHT22 0x11e258a4, quadrature 0x00bb79ff,
   Observer 0xf22e4fa3, USB enumeration 0xf84f507f).
3. Push main; verify CI docs/test/gds+precheck+gl_test/Pages green
   on that commit (GDS ~2 h — start early, not deadline day).
4. Tag the submission commit (proposed `v2.0-submission`); submit
   that tag/commit link if the form allows pinning.
5. Click through README → website → simulator → viewer as a judge
   would, desktop + phone; fix any dead link or stale number.
6. Confirm AI disclosure present (README + site footer) and wording
   still accurate.
7. Submit via the official form (open since 2026-12-24, link above);
   screenshot/record the confirmation. **Target: first submission as
   soon as the datasheet branch merges; final resubmission by
   2027-01-15**, three days early, to absorb form/CI surprises.
   Resubmission updates the entry, latest judged — every improvement
   after the first submit is a resubmit, not a risk.

## Known presentation gaps (decisions for Prasad)

- Layout renders / GDS explorer / 3D stack show the earlier 6×4
  IMEM-512 hardening, now labelled historical everywhere. Regenerating
  from the current 8×4 + DRAM GDS is the main remaining polish item.
- `test/regress.sh` stage counts predate the current gate (noted in
  README reproduce section); updating it is optional polish.
- Display-name collision: another public project uses "Tarang";
  repo name `tt_um_pemu` is fixed by Tiny Tapeout convention.
- T17 WAIT tsel 2/3 ruling, HID trim, second-PE study: parked,
  documented limitations — not submission blockers.

## Rules reminders (from the announcement)

- 8×4 tiles max; smaller allowed but winners take a full 8×4 slot —
  designs that make the most of the area are favoured. Tarang fills
  8×4 (data RAM in the extra area).
- Open-source, general-purpose, reprogrammable after fabrication.
- SRAM macros allowed; no clock target (50 MHz nominal, ≤43.6 MHz
  slow-corner guidance stated honestly).
- Judging emphasises unique functionality, novel design/verification,
  and flexibility over protocol count.
