#!/usr/bin/env python3
"""Build Tarang customer-ready PDF datasheet. Source of truth: docs/DATASHEET.md,
docs/PROGRAMMING.md, docs/PROVEN_PROTOCOLS.md in this repo. Regenerate:
  python3 docs/datasheet/build_datasheet.py   (needs reportlab, matplotlib, pillow)
Figures are drawn by docs/datasheet/figures.py into docs/datasheet/figs/.
"""
import os
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.lib import colors
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.enums import TA_LEFT, TA_CENTER, TA_JUSTIFY
from reportlab.platypus import (BaseDocTemplate, PageTemplate, Frame, Paragraph, Spacer,
                                Table, TableStyle, Image, PageBreak, KeepTogether, HRFlowable, ListFlowable, ListItem)
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont

HERE = os.path.dirname(os.path.abspath(__file__))
FIG = os.path.join(HERE, "figs")
OUT = os.path.join(HERE, "..", "Tarang_Datasheet.pdf")
NAVY = colors.HexColor("#123a5f"); TEAL = colors.HexColor("#0e7c86")
ORANGE = colors.HexColor("#e07b24"); GREY = colors.HexColor("#5a6b7a")
LIGHT = colors.HexColor("#eaf2f8"); GOLD = colors.HexColor("#c9a227")

for name, path in [("DejaVu", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"),
                   ("DejaVu-Bold", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"),
                   ("DejaVu-Oblique", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Oblique.ttf"),
                   ("DejaVuMono", "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf")]:
    if os.path.exists(path):
        pdfmetrics.registerFont(TTFont(name, path))
F = "DejaVu" if "DejaVu" in pdfmetrics.getRegisteredFontNames() else "Helvetica"
FB = "DejaVu-Bold" if "DejaVu-Bold" in pdfmetrics.getRegisteredFontNames() else "Helvetica-Bold"
FM = "DejaVuMono" if "DejaVuMono" in pdfmetrics.getRegisteredFontNames() else "Courier"

S = {}
S["h1"] = ParagraphStyle("h1", fontName=FB, fontSize=15, leading=18, textColor=NAVY, spaceBefore=14, spaceAfter=7, keepWithNext=1)
S["h2"] = ParagraphStyle("h2", fontName=FB, fontSize=11.5, leading=14, textColor=TEAL, spaceBefore=11, spaceAfter=5, keepWithNext=1)
S["body"] = ParagraphStyle("body", fontName=F, fontSize=9.5, leading=13.5, alignment=TA_JUSTIFY, spaceAfter=6)
S["small"] = ParagraphStyle("small", fontName=F, fontSize=8.5, leading=11.5, textColor=GREY, spaceAfter=5)
S["cap"] = ParagraphStyle("cap", fontName=F, fontSize=8.5, leading=11, textColor=GREY, alignment=TA_CENTER, spaceBefore=3, spaceAfter=10)
S["cell"] = ParagraphStyle("cell", fontName=F, fontSize=8.3, leading=10.5)
S["cellb"] = ParagraphStyle("cellb", fontName=FB, fontSize=8.3, leading=10.5, textColor=colors.white)
S["mono"] = ParagraphStyle("mono", fontName=FM, fontSize=8.2, leading=11, leftIndent=8, spaceAfter=6,
                           backColor=colors.HexColor("#f4f8fb"), borderPadding=(6,6,6))
S["bullet"] = ParagraphStyle("bullet", parent=S["body"], alignment=TA_LEFT, spaceAfter=3)

def P(t, st="body"):
    return Paragraph(t, S[st] if isinstance(st,str) else st)
def H1(t): return Paragraph(t, S["h1"])
def H2(t): return Paragraph(t, S["h2"])
def bullets(items):
    return ListFlowable([ListItem(P(i, "bullet"), leftIndent=14) for i in items],
                        bulletType="bullet", bulletFontSize=7, leftIndent=14)
def fig(name, caption, w=170*mm):
    path = os.path.join(FIG, name)
    from PIL import Image as PILImage
    iw, ih = PILImage.open(path).size
    return [Image(path, width=w, height=w*ih/iw), P(caption, "cap")]
def table(headers, rows, widths, zebra=True):
    data = [[P(h, "cellb") for h in headers]] + [[P(str(c), "cell") for c in r] for r in rows]
    t = Table(data, colWidths=widths, repeatRows=1)
    style = [("BACKGROUND", (0,0), (-1,0), NAVY), ("VALIGN", (0,0), (-1,-1), "TOP"),
             ("GRID", (0,0), (-1,-1), 0.4, colors.HexColor("#c7d6e2")),
             ("LEFTPADDING", (0,0), (-1,-1), 5), ("RIGHTPADDING", (0,0), (-1,-1), 5),
             ("TOPPADDING", (0,0), (-1,-1), 3.5), ("BOTTOMPADDING", (0,0), (-1,-1), 3.5)]
    if zebra:
        for i in range(1, len(data)):
            if i % 2 == 0: style.append(("BACKGROUND", (0,i), (-1,i), LIGHT))
    t.setStyle(TableStyle(style)); return t
def note(text, color=ORANGE):
    t = Table([[P(text, "cell")]], colWidths=[170*mm])
    t.setStyle(TableStyle([("BACKGROUND", (0,0), (-1,-1), colors.HexColor("#fff7ee")),
                           ("BOX", (0,0), (-1,-1), 0.8, color), ("LEFTPADDING", (0,0), (-1,-1), 8),
                           ("RIGHTPADDING", (0,0), (-1,-1), 8), ("TOPPADDING", (0,0), (-1,-1), 6),
                           ("BOTTOMPADDING", (0,0), (-1,-1), 6)]))
    return [Spacer(1, 3), t, Spacer(1, 6)]

story = []
# ---------- COVER ----------
story += [Spacer(1, 18*mm)]
story.append(P("TARANG", ParagraphStyle("t", fontName=FB, fontSize=44, leading=48, textColor=NAVY, alignment=TA_CENTER)))
story.append(P("Timing-Exact Programmable Protocol Emulator", ParagraphStyle("st", fontName=FB, fontSize=15, leading=19, textColor=TEAL, alignment=TA_CENTER)))
story.append(P("with Independent On-Chip Logic Analyser (Observer)", ParagraphStyle("st2", fontName=F, fontSize=11.5, leading=15, textColor=GREY, alignment=TA_CENTER)))
story += [Spacer(1, 5*mm), HRFlowable(width="72%", thickness=1.6, color=ORANGE, hAlign="CENTER"), Spacer(1, 6*mm)]
cover_img = os.path.join(FIG, "chip_top.jpg")
if os.path.exists(cover_img):
    from PIL import Image as PILImage
    iw, ih = PILImage.open(cover_img).size; w = 138*mm
    story += [Image(cover_img, width=w, height=w*ih/iw, hAlign="CENTER"),
              P("Layout render of the Tarang die (earlier 6×4 hardening shown; the submittable design is the "
                "8×4 + data-RAM hardening specified in this datasheet — see §12).", "cap")]
story.append(table(["Item", "Detail"], [
    ["Top module", "<b>tt_um_pemu</b> · Tiny Tapeout, IHP 130 nm SG13G2 (CMOS5L), 8×4 tiles"],
    ["Design state", "<b>v1.6-proven-complete</b> (main @ 0595c8b, 24 December 2026)"],
    ["Entry", "Jane Street Protocol Emulator ASIC Competition — deadline 18 January 2027, 23:59 AoE"],
    ["Author / licence", "Prasad Pandit · Apache-2.0"],
    ["Datasheet revision", "Rev. 1.1 — 24 December 2026 (competition submission)"],
    ["Repository / website", "github.com/prasadp4009/tt_um_pemu · prasadp4009.github.io/tt_um_pemu"],
], [42*mm, 128*mm]))
story += note("<b>Status honesty.</b> The ASIC is not fabricated yet. Every functional claim in this datasheet is proven in "
              "simulation, cycle-exact RTL co-simulation, formal proof, and/or on the Zybo Z7-10 FPGA port of the same RTL, "
              "at the proof level stated. Electrical figures are from the Tiny Tapeout hardening flow (typical corner unless "
              "stated). Nothing here claims silicon measurement.")
story.append(PageBreak())

# ---------- TOC ----------
story.append(H1("Contents"))
toc = ["1 &nbsp; Features", "2 &nbsp; Applications", "3 &nbsp; Description", "4 &nbsp; Pin configuration and functions",
       "5 &nbsp; Typical application circuit", "6 &nbsp; Electrical characteristics", "7 &nbsp; Timing characteristics",
       "8 &nbsp; Functional description — architecture, ISA, registers, data RAM, Observer",
       "9 &nbsp; Host port protocol", "10 &nbsp; Programming — sequences, assembler, worked examples",
       "11 &nbsp; Proven protocol capability (39 protocols)", "12 &nbsp; Limitations (characterised, not hidden)",
       "13 &nbsp; Verification summary", "14 &nbsp; Ordering / submission information",
       "15 &nbsp; Revision history and AI disclosure",
       "Appendix A &nbsp; Host-side example code",
       "Appendix B &nbsp; Base protocol firmware listings (13)",
       "Appendix C &nbsp; USB low-speed device-stack firmware",
       "Appendix D &nbsp; Expansion protocol firmware listings (25)",
       "Appendix E &nbsp; Observer and data-RAM firmware listings"]
for t in toc: story.append(P(t, "body"))
story.append(P("Companion documents in the repository: <b>docs/PROGRAMMING.md</b> (per-protocol usage for all 39 protocols), "
               "<b>docs/PROVEN_PROTOCOLS.md</b> (master proof index), <b>docs/ISA_v0.2.md</b> + v0.3 note + data-RAM addendum, "
               "<b>docs/DATASHEET.md</b> (Markdown source of this datasheet). An in-browser cycle-exact simulator is at "
               "prasadp4009.github.io/tt_um_pemu/simulator.html.", "small"))

story.append(H1("1 &nbsp; Features"))
story.append(bullets([
 "<b>Timed ISA (Tarang-32):</b> 24 opcodes, 16 × 16-bit GPRs, per-instruction delay field 0–31 cycles, cycle-exact pin effects and sampling, WAIT returns elapsed cycles, CAP atomically snapshots {timestamp, pins}, CALL/RET (4-deep stack), host FIFO PUSH/PULL, MRS/MSR special-register access.",
 "<b>512 × 32-bit program SRAM</b> (u_imem), host-loadable and read-back verifiable at run time; reprogramming in-system in milliseconds, no power cycle.",
 "<b>2 KiB data RAM</b> (u_dram, 512 × 32-bit) behind a halfword window with AUTO_INC streaming at 1 halfword/cycle — no stalls, ever. Contents survive halt, restart and reprogramming.",
 "<b>Independent Observer logic analyser:</b> EDGE / PATTERN / PULSE triggers on synchronised pins, prescaler ÷1/16/256/4096, watermark, 204-entry × 40-bit trace SRAM, host readout. Capture costs the engine <b>zero cycles</b> (FPGA-proven). The engine has no data path to trace memory.",
 "<b>2-wire host port:</b> framed serial with autobaud and ACK/NACK — load/verify program, stream 16-bit words through 16-deep RX/TX FIFOs, read trace and status, GO/HALT. Any UART-capable controller works.",
 "<b>8 protocol pins</b>, per-pin direction, mask, open-drain + pull-up modes, 2-flop input synchroniser (2-cycle architectural latency, accounted in every firmware image).",
 "<b>Deterministic timing contract:</b> every instruction takes exactly 1+d cycles; no hidden stalls, no cache, no pipeline hazards to model.",
 "<b>39 protocols proven</b> as standalone firmware images with independent wire decoders and cycle-exact co-simulation (§11) — UART to USB device enumeration to CAN TX+RX.",
]))
story.append(H1("2 &nbsp; Applications"))
story.append(bullets([
 "Protocol bring-up and interoperability testing: emulate the other end of a bus before the real device exists.",
 "Bus debugging and timing measurement: arm the Observer, run the transaction, dump timestamped pin events.",
 "Legacy and industrial interface bridging (CAN, LIN, Modbus, DMX512, MIDI, DALI) from one reprogrammable device.",
 "Sensor/actuator emulation for firmware development (DHT22, HX711, quadrature, servo, stepper, LED strings).",
 "Teaching and research: a cycle-exact, fully documented, open-source (Apache-2.0) protocol engine with an in-browser simulator.",
]))
story.append(H1("3 &nbsp; Description"))
story.append(P("Tarang is a programmable serial-protocol emulator with an independent on-chip logic analyser. It does not "
 "hard-wire a protocol: a single-cycle, non-pipelined core — the <b>protocol engine (PE)</b> — executes firmware in the "
 "32-bit <i>timed</i> Tarang-32 instruction set, in which timing is part of the program. Every instruction carries a "
 "5-bit delay field, pin effects and pin sampling land on exact clock cycles, WAIT returns the cycles actually elapsed, "
 "and CAP atomically snapshots {timestamp, pins}. Change the program, change the protocol."))
story.append(P("Beside the engine sits the <b>Observer</b>, an independent hardware trace block. It watches the same 8 "
 "protocol pins, timestamps qualified events with a 32-bit cycle counter, and records up to 204 timestamped entries into "
 "its own trace SRAM under firmware-set triggers. Because the engine can never read trace memory, the Observer can be "
 "trusted to characterise the bus — including the engine's own output, and a peer's. This is the debugger's chip: "
 "measurement is part of the instruction set, not an afterthought."))

story.append(H1("4 &nbsp; Pin configuration and functions"))
story += fig("pinout.png", "Figure 1. Pin configuration — 24 Tiny Tapeout pins plus clock, reset, select and supplies. No analog pins.")
story.append(table(["Pin", "Name", "Dir.", "Function"], [
 ["ui[0]", "HP_RX", "in", "Host port receive (framed serial, autobaud; idle high)"],
 ["ui[1..7]", "—", "in", "Unused (tied off internally)"],
 ["uo[0]", "HP_TX", "out", "Host port transmit (idle high)"],
 ["uo[1..7]", "—", "out", "Tied to 0"],
 ["uio[0..7]", "PIN0–PIN7", "bidir", "Protocol pins (firmware-defined per image; direction/mask/mode per pin)"],
 ["clk", "—", "in", "Core clock, 50 MHz nominal (§6)"],
 ["rst_n", "—", "in", "Reset, active low; power-on state is PROG mode, protocol pins Hi-Z"],
 ["ena", "—", "in", "Tiny Tapeout select"],
 ["VPWR / VGND", "—", "supply", "Core supply and ground per Tiny Tapeout shuttle/board (§6)"],
], [26*mm, 28*mm, 18*mm, 98*mm]))
story.append(P("Table 1. Pin functions.", "cap"))
story.append(P("Protocol-pin electrical behaviour is firmware-configured per pin: push-pull drive, Hi-Z input, or open-drain "
 "with optional internal pull-up (PMODE bits [2i+1:2i] = {open_drain, pull_up} for pin i). At reset all protocol pins are "
 "Hi-Z (PDIR = 0x00) — the safe power-on state. Logic is standard 3.3 V; open-drain buses (I²C, 1-Wire, DHT22, PS/2) need "
 "the usual external pull-ups on real hardware, and buses with a physical layer (CAN, LIN, DMX512, MIDI, USB) need their "
 "external transceiver/driver — the chip speaks logic levels. Each firmware image defines its own pin map; examples: SPI "
 "SCLK=PIN2, MOSI=PIN3, CS#=PIN5, MISO=PIN0; USB D+=PIN0, D−=PIN1; I²C SCL=PIN6, SDA=PIN7. Maps for all 39 images are in "
 "docs/PROGRAMMING.md §6."))

story.append(H1("5 &nbsp; Typical application circuit"))
story += fig("application.png", "Figure 2. Typical application — host controller loads firmware over the 2-wire host port; "
             "the 8 protocol pins connect to the target device or, via its transceiver, to the target bus.")
story.append(P("<b>Connecting.</b> Wire HP_RX/HP_TX to any UART-capable host (MCU, RP2040 on the Tiny Tapeout demo board, or a "
 "USB-UART bridge); both lines idle high. Supply clock (50 MHz nominal), rst_n and ena per the Tiny Tapeout board, and "
 "VPWR/VGND from the board rails with its standard decoupling. Connect PIN0–PIN7 to the target: directly for logic-level "
 "buses (SPI, UART, I2S, QSPI, SWD/JTAG), with external pull-ups for open-drain buses (I²C, 1-Wire, DHT22, PS/2, SMBus), "
 "and through the bus transceiver for CAN, LIN, DMX512 (RS-485) and MIDI (current loop). For USB low-speed, PIN0=D+ and "
 "PIN1=D− drive at logic level; the series/pull-up network follows the USB LS specification and board design (the D− "
 "pull-up was modelled in the FPGA harness — see §12). Unused ui/uo pins need no connection."))

story.append(H1("6 &nbsp; Electrical characteristics"))
story.append(P("Values are from the Tiny Tapeout hardening flow for design state v1.6-proven-complete (typical corner unless "
 "stated); the ASIC is not fabricated, so no silicon-measured values exist. Supply rails are provided by the Tiny Tapeout "
 "shuttle/board: the core is characterised at the SG13G2 slow corner (1.08 V, 125 °C) quoted below, and the pins present "
 "standard 3.3 V logic to the board. Absolute-maximum ratings follow the Tiny Tapeout / IHP SG13G2 shuttle documentation "
 "and are not restated here."))
story.append(table(["Parameter", "Value", "Conditions / notes"], [
 ["Process", "IHP 130 nm SG13G2 (CMOS5L)", "via Tiny Tapeout; March 2027 shuttle if selected"],
 ["Die size", "1724.16 × 710.64 µm (1,225,245 µm²)", "exactly 8×4 tiles (tile unit 215.52 × 177.66 µm)"],
 ["Utilisation", "37.9 % instance (24.9 % stdcell)", "with data RAM fitted; 3 SRAM macros"],
 ["SRAM macros", "u_imem 512×32 · u_tmem 1024×8 · u_dram 512×32", "foundry macros, FS orientation; placement Figure 4"],
 ["Logic levels", "3.3 V standard logic", "open-drain mode + optional internal pull-up per pin"],
 ["Power (typical)", "6.74 mW", "8×4 + data-RAM hardening, typical corner (simulated)"],
 ["Clock, nominal", "50 MHz (20 ns cycle)", "timestamp resolution = 1 cycle; all protocol timing quoted at 50 MHz"],
 ["Clock, guaranteed", "≤ 43.6 MHz", "setup guaranteed at slow corner (1.08 V, 125 °C); see §7"],
 ["Worst IR drop", "0.128 mV", "sign-off report"],
 ["Sign-off", "GDS, precheck 9/9, LVS clean, DRC 0, antenna 0", "Tiny Tapeout flow, CI green on v1.6-proven-complete"],
], [42*mm, 58*mm, 70*mm]))
story.append(P("Table 2. Electrical and physical characteristics (hardening-flow values, not silicon measurements).", "cap"))
story += fig("floorplan.png", "Figure 3. Die floorplan schematic — SRAM macro x-positions from the hardening report "
             "(u_imem @ 205.68, u_tmem @ 1127.36, u_dram @ 1295.96 µm).")

story.append(H1("7 &nbsp; Timing characteristics"))
story.append(P("<b>The honest timing note.</b> The slow-corner setup violation is the one genuine silicon-risk item, "
 "characterised not hidden: at the slow corner (1.08 V, 125 °C) the IMEM fetch-path net cannot meet a 20 ns cycle (worst "
 "slack WNS −2.932 ns ⇒ slow-corner f<sub>max</sub> ≈ 43.6 MHz; all violators are on the IMEM fetch path, none from u_dram; "
 "hold is clean). <b>Run at ≤ 43.6 MHz if setup must be guaranteed at the slow corner; 50 MHz is met with margin at typical "
 "and fast corners only.</b> The competition sets no clock target. At a lower clock, cycle counts are unchanged and "
 "wall-clock rates scale linearly. SPI operation at 125 MHz was observed twice on FPGA but is <b>not</b> a guaranteed "
 "operating point."))
story.append(table(["Timing parameter", "Value at 50 MHz", "Source"], [
 ["Core cycle / timestamp resolution", "20 ns", "architecture"],
 ["Instruction execution", "1+d cycles (d = 0–31); SLEEP 1+imm13", "timing contract, formal + bench"],
 ["Input synchroniser latency", "2 cycles (PGET / WAIT / CAP)", "architecture, accounted in firmware"],
 ["Observer trigger → entry commit", "≤ 6 cycles", "RTL / bench"],
 ["Data-RAM streaming (AUTO_INC)", "1 halfword/cycle; 40 ns per 32-bit word", "addendum semantics, co-sim"],
 ["Host-port bit time (autobaud)", "16–4096 core cycles, default 64", "RTL-verified host protocol"],
 ["SPI SCLK (proven image)", "1 MHz, period 50 cycles, zero deviation", "wire decoder + FPGA"],
 ["I²C SCL (proven image)", "100 kHz class, period 499 cycles exact", "wire decoder + FPGA"],
 ["UART (proven image)", "115200 8N1, bit cell 434 cycles exact", "wire decoder + FPGA"],
 ["CAN (proven image)", "1 Mb/s, bit cell 50 cycles exact", "wire decoder + co-sim"],
 ["USB low-speed (proven stack)", "1.5 Mb/s, cells dithered 33/33/34 cycles", "wire decoder + FPGA fabric peer"],
], [62*mm, 58*mm, 50*mm]))
story.append(P("Table 3. Timing characteristics. Cycle counts are exact by construction and verified cycle-for-cycle (§13).", "cap"))
story += fig("timing.png", "Figure 4a. Timing diagrams — host-port byte frame and proven SPI / I²C waveforms. "
             "Shapes are schematic; annotated cycle counts are measured by the independent wire decoders.")
story += fig("uart.png", "Figure 4b. UART 115200 8N1 waveform (measured bit cell 434 cycles).")

story.append(H1("8 &nbsp; Functional description"))
story += fig("block.png", "Figure 5. Functional block diagram. Note the missing arrow: the protocol engine has no data "
             "path to trace memory — readout is host-only.")
story.append(H2("8.1 &nbsp; Architecture and dataflow — the showcase"))
story.append(P("Figure 6 is the whole chip on one page. Tarang is deliberately <b>not</b> a pipelined CPU with peripherals "
 "bolted on: it is a timing machine. One single-cycle engine owns the pins, one independent Observer watches them, one "
 "host port loads and streams, and three SRAMs hold program, payload and trace. There is no cache, no bus arbiter in the "
 "execution path, and no stall source anywhere — which is why a firmware author can compute every pin edge to the cycle "
 "before running it, and why the proofs in §13 can be cycle-exact rather than approximate."))
story += fig("architecture.png", "Figure 6. Internal architecture and numbered dataflows (see Table 5a). "
             "HP_RX = ui[0], HP_TX = uo[0]; PIN0–PIN7 = uio[0..7].", w=158*mm)
story.append(table(["#", "Dataflow", "Mechanics"], [
 ["1", "Instruction fetch", "PC (9-bit) addresses u_imem; the 32-bit word {opcode[31:26], delay[25:21], operands[20:0]} is decoded combinationally in the base cycle. No prefetch queue, no branch prediction — control flow is exactly as written."],
 ["2", "Operand / execute", "GPR file (16×16-bit) feeds the ALU; flags Z/N/C update in the base cycle. The delay counter then holds the machine for d further cycles with all outputs stable — delay is architectural, not a NOP stream."],
 ["3", "Data-RAM window", "MRS/MSR on DRAM_ADDR/DRAM_DATA/DRAM_CTL (0x14–0x16) access u_dram halfwords; AUTO_INC streams 1 halfword/cycle. Payloads, descriptors and CAN mailboxes live here, decoupled from the 512-word program budget."],
 ["4", "Program load", "Host LOAD_IMEM writes u_imem in PROG mode (≤63 words/frame); VERIFY_IMEM reads it back byte-identical. The PE cannot run during load, so a running personality is never half-overwritten."],
 ["5", "Host streaming", "WR_RXFIFO / RD_TXFIFO move 16-bit command/result words through 16-deep FIFOs. PUSH never stalls (drop + TX_OVERRUN); PULL on empty returns 0 + RX_UNDERRUN — firmware polls RXNE/TXNF conditions instead of blocking."],
 ["6", "Pin commit / sample", "PSET/PSETR commit masked pin levels at the end of the base cycle; PGET/WAIT/CAP sample the 2-FF-synchronised pins (2-cycle architectural latency). PMASK selects which pins an operation may touch; PDIR/PMODE set direction and drive type per pin."],
 ["7", "Observer watch", "The same synchronised pin vector feeds the Observer trigger engine every cycle — EDGE (per-pin rising/falling/either), PATTERN (mask/value) or PULSE (pin 0). This path is read-only and shares no resource with execution."],
 ["8", "Trace write", "A qualified event commits {timestamp[31:0], pins[7:0]} as 5 bytes into u_tmem within ≤6 cycles; the pointer saturates at 204 entries and never wraps, so the beginning of a capture is never overwritten."],
 ["9", "Trace readout", "RD_TRACE pages entries to the host only, count latched at decode so entries cannot tear; capture writes win the SRAM port during concurrent readout. The PE has no path to u_tmem at all."],
 ["10", "Configuration", "Firmware configures Observer triggers, prescaler, watermark and pin modes via the sreg bus (MSR). Host WR_CFG is not implemented (NACK_ERR) — configuration is part of the program, hence reproducible with it."],
], [10*mm, 38*mm, 122*mm]))
story.append(P("Table 5a. Numbered dataflows of Figure 6.", "cap"))
story += fig("execution.png", "Figure 7. Execution timing: pin effects commit at the end of the base cycle and hold through "
             "the programmed delay; input sampling sees the pin through the 2-flop synchroniser.")
story.append(P("<b>Cycle-by-cycle.</b> In the base cycle the instruction is fetched, decoded and executed; register writes, "
 "flag updates, FIFO transfers, sreg accesses and pin commits all land on that cycle's closing edge. The delay field "
 "then inserts exactly d idle cycles — outputs frozen, timestamp and Observer still running — before the next fetch. "
 "SLEEP imm13 is the same mechanism with a 13-bit count (1+imm13 cycles total). There are no wait states to model: SRAM "
 "access, ALU result and pin commit are all single-cycle by construction, which is precisely what makes a 50-cycle CAN "
 "bit cell or a 434-cycle UART bit cell exact rather than nominal."))
story.append(P("<b>WAIT and CAP — measurement as ISA.</b> WAIT polls the synchronised pins against a mask/value (or edge "
 "condition) and writes the <i>elapsed</i> cycles to a register on exit; a condition true exactly at the timeout counts "
 "as satisfied, with no TIMEOUT sticky. Firmware therefore measures peer timing (I²C clock stretch, DHT22 pulse widths, "
 "CAN arbitration) in the same units it generates timing. CAP atomically snapshots {timestamp, pins} into CTS registers — "
 "the timestamp and the pin vector are guaranteed to belong to the same cycle, so a captured edge can be placed on the "
 "Observer's timeline without skew."))
story.append(P("<b>Why Observer capture is free.</b> Non-intrusion is structural, not budgeted: the Observer taps the "
 "synchronised pin vector (flow 7) and writes its own SRAM (flow 8); it never requests the PE, the pin fabric or u_imem. "
 "The only shared resource is the u_tmem port during host readout, where capture writes win. Hence the FPGA result in "
 "§8.6 — identical SPI cycle delta with the Observer armed and disarmed — is a property of the datapath, not a tuned "
 "coincidence. The converse also holds by construction: firmware cannot read, forge or erase trace entries."))
story.append(P("<b>Defined hazards.</b> Exactly one data hazard exists and it is documented, not hidden: MRS DRAM_DATA "
 "immediately after an AUTO_INC MSR DRAM_DATA write returns stale data (registered SRAM output turnaround) — insert one "
 "bubble or d≥1 on the write (§8.5). CALL on a full 4-deep stack drops the call and sets CONFIG_ERR; RET on an empty "
 "stack is a NOP + CONFIG_ERR; illegal opcodes 24–63 are NOP + CONFIG_ERR. Every abnormal path is a defined, observable "
 "state — there is no undefined behaviour for firmware to discover on silicon."))
story.append(H2("8.2 &nbsp; Block functions"))
story.append(bullets([
 "<b>PE core (u_pe)</b> — Tarang-32 engine: 16 × 16-bit GPRs, 23 allocated special registers, ALU + Z/N/C flags, CALL/RET stack (4 deep), TX/RX FIFOs (16 × 16-bit each), 9-bit PC (512 words). Fetches from u_imem; payload buffering in u_dram.",
 "<b>Observer (u_obs + u_tmem)</b> — independent trigger + capture: 2-flop pin synchroniser, EDGE/PATTERN/PULSE qualifiers, prescaler, watermark; writes 40-bit {timestamp[31:0], pins[7:0]} entries (5 bytes each) into trace SRAM, append-only, pointer saturates at 204 and never wraps.",
 "<b>Host port (u_host)</b> — 2-wire framed serial (§9), PROG/RUN mode control, IMEM loader/verifier, FIFO bridge, trace readout, status/event capture.",
 "<b>Pin fabric</b> — per-pin direction/mask/mode, open-drain + pull-up, 2-FF input synchroniser shared by PE sampling and the Observer.",
]))
story.append(P("<b>Timing contract.</b> Every instruction executes in 1+d cycles; pin effects commit at the end of the base "
 "cycle and delay cycles run with pins stable. SLEEP imm13 is exactly 1+imm13 cycles. WAIT exits when its pin condition is "
 "met or the timeout expires, writing elapsed cycles to a register; a condition true exactly at the deadline counts as "
 "satisfied. HLT gates PE clocks while the Observer and timestamp counter keep running."))
story.append(H2("8.3 &nbsp; Instruction set summary"))
story.append(P("Instruction word: opcode [31:26], delay [25:21], operands [20:0]. 24 opcodes (0–23); illegal opcodes 24–63 "
 "execute as NOP and set CONFIG_ERR. LDI immediates are even-only (bit 0 reserved) — firmware materialises 1 at boot "
 "(the R_ONE idiom, §10). WAIT timeout presets: tsel 0 → 256 cycles, 1 → 4096 cycles; tsel 2/3 are not implemented "
 "(§12). CALL on a full stack drops the call + CONFIG_ERR; RET on an empty stack is a NOP + CONFIG_ERR."))
story.append(table(["Group", "Instructions"], [
 ["Pins", "PSET, PSETR, PGET, PMASK, PDIR, PMODE"],
 ["Timing / measurement", "SLEEP, WAIT, CAP"],
 ["Data", "MOV, LDI"],
 ["Host FIFOs", "PUSH (full → drop + TX_OVERRUN, never stalls), PULL (empty → 0 + RX_UNDERRUN)"],
 ["Special registers", "MRS, MSR (STATUS write-1-to-clear; EVTFLAG writes ignored)"],
 ["ALU", "ADD, SUB, AND, OR, XOR, SHL, SHR, CMP"],
 ["Control", "JMP (al/z/nz/c/nc/tmo/rxne/txnf), DJNZ, CALL, RET, HLT, EVT"],
], [45*mm, 125*mm]))
story.append(P("Table 4. Tarang-32 instruction groups. Encoding authority: docs/isa_v0.2.yaml.", "cap"))
story.append(H2("8.4 &nbsp; Special registers (MRS/MSR, 6-bit address)"))
story.append(table(["Addr", "Name", "Access", "Function"], [
 ["0x00", "STATUS", "RO/W1C", "Sticky flags (TIMEOUT, TX_OVERRUN, RX_UNDERRUN, TRACE_FULL, CONFIG_ERR, TRACE_WM) + live bits"],
 ["0x01–0x02", "CYCLES_LO/HI", "RO", "32-bit free-running timestamp (prescaled)"],
 ["0x03–0x04", "CTS_HI / CTS_PINS", "RO", "CAP snapshot timestamp high half / {8'b0, sync_pins}"],
 ["0x05", "OBS_PTR", "RO", "Observer entries recorded, 0–204, saturates"],
 ["0x06–0x08", "PMASKR / PDIRR / PMODER", "RO", "Pin mask / direction / mode readback"],
 ["0x09", "TRIG_MODE", "RW", "00=DISABLED, 01=EDGE, 10=PATTERN, 11=PULSE; any write disarms"],
 ["0x0A", "PIN_SEL", "RW", "PULSE-mode pin select — see limitation §12 (pin 0 only)"],
 ["0x0B–0x0C", "MASK / VALUE", "RW", "PATTERN-mode mask and value [7:0]"],
 ["0x0D", "EDGE_MASK", "RW", "EDGE-mode per-pin enable [7:0]"],
 ["0x0E–0x0F", "EDGE_CFG0/1", "RW", "Edge select, 2 bits/pin (00=off, 01=rising, 10=falling, 11=either)"],
 ["0x10", "WMARK", "RW", "Trace watermark entry count (0 = disabled)"],
 ["0x11", "PRESCALER", "RW", "Shared timestamp/Observer prescaler ÷1/16/256/4096"],
 ["0x12", "OBS_CTL", "RW", "bit0 OBS_EN (set last), bit2 OBS_CLR strobe"],
 ["0x13", "EVTFLAG", "RO", "16 host event flags raised by EVT imm4; firmware cannot clear"],
 ["0x14", "DRAM_ADDR", "RW", "Data-RAM halfword address [9:0] (1024 halfwords)"],
 ["0x15", "DRAM_DATA", "RW", "Halfword at DRAM_ADDR (MSR writes, MRS reads)"],
 ["0x16", "DRAM_CTL", "RW", "bit0 AUTO_INC (post-increment on DRAM_DATA access)"],
 ["0x17–0x3F", "—", "—", "Unallocated: read as zero, writes ignored"],
], [24*mm, 42*mm, 20*mm, 84*mm]))
story.append(P("Table 5. Special-register map.", "cap"))
story.append(H2("8.5 &nbsp; Data RAM window"))
story.append(P("16-bit halfword window onto the 512×32 u_dram (even address = low half, odd = high half; the neighbour "
 "halfword is never disturbed). All accesses are ordinary 1+d-cycle instructions — no stalls, ever. With AUTO_INC, "
 "back-to-back MRS/MSR DRAM_DATA streams 1 halfword/cycle; the address wraps 0x3FF → 0x000. <b>Turnaround hazard (defined "
 "behaviour):</b> MRS DRAM_DATA immediately after an AUTO_INC MSR DRAM_DATA write returns stale data — insert one bubble "
 "instruction or a delay field d≥1 on the write. SRAM contents are not reset (undefined at power-on, preserved across HLT, "
 "GO and reprogramming); the window is PE-only — the host port cannot read or preload data RAM."))
story.append(H2("8.6 &nbsp; Observer"))
story.append(P("Trigger modes are evaluated per cycle on the synchronised pins. Configure-then-arm discipline: write "
 "TRIG_MODE and masks first (any TRIG_MODE write disarms), set OBS_EN last. Entries commit ≤ 6 cycles after the trigger; "
 "readout during capture is allowed (capture writes win the SRAM port; the entry count is latched at RD_TRACE decode so "
 "entries cannot tear). FPGA-proven: 54 entries (44 SPI + 10 UART), MOSI 0xA53C reconstructed from trace pins, monotonic "
 "timestamps, zero-cycle non-intrusion (loopback harness, no external peer)."))

story.append(H1("9 &nbsp; Host port protocol"))
story.append(P("2-wire framed serial, UART-style 10-bit byte frames (start + 8 data LSB-first + stop), idle high, on HP_RX "
 "(ui[0]) / HP_TX (uo[0]) — Figure 4, top. <b>Autobaud:</b> send 0x00 as the first byte after reset or after &gt; 65535 core "
 "clocks of idle; the chip measures the 9-bit-time low pulse and sets the bit time (clamped 16–4096 core cycles, default "
 "64). Frame format: [CMD] [LEN] [DATA…] → [ACK] [DATA…], ACK_OK = 0xA5, NACK_ERR = 0x5B. Rejected commands consume "
 "their payload before NACKing, so the byte stream never desynchronises."))
story.append(table(["CMD", "Name", "Mode", "Request → response"], [
 ["0x00", "NOP / autobaud sync", "any", "LEN bytes discarded → no reply"],
 ["0x01", "LOAD_IMEM", "PROG", "addr16 + N×32-bit words MSB-first (N ≤ 63/frame) → ACK/NACK"],
 ["0x02", "VERIFY_IMEM", "PROG", "addr16 + nwords → ACK + words MSB-first"],
 ["0x03/0x04", "WR_CFG / RD_CFG", "—", "NACK_ERR — not implemented (config is firmware MSR only)"],
 ["0x05", "WR_RXFIFO", "RUN", "16-bit words MSB-first, all-or-nothing vs FIFO space → ACK/NACK"],
 ["0x06", "RD_TXFIFO", "RUN", "max bytes → ACK + ret + ret bytes, words MSB-first"],
 ["0x07", "RD_TRACE", "RUN", "start_idx, count ≤ 16 → ACK + ret + ret×5 entry bytes + OBS_PTR"],
 ["0x08", "RD_STATUS", "any", "→ ACK + status byte (bit7 RUNNING … bit0 CONFIG_ERR)"],
 ["0x09", "GO", "any", "→ ACK; releases PE at PC=0 (GO in RUN restarts)"],
 ["0x0A", "HALT_REQ", "RUN", "→ ACK; halt held until GO / PROG entry / reset"],
], [20*mm, 38*mm, 20*mm, 92*mm]))
story.append(P("Table 6. Host-port commands. Power-on state is PROG mode; LOAD/VERIFY are rejected in RUN, FIFO/trace/halt "
               "commands are rejected in PROG.", "cap"))

story.append(H1("10 &nbsp; Programming"))
story += fig("flow.png", "Figure 8. Programming sequence. Halt + reload is a new protocol personality in milliseconds; "
             "data-RAM contents survive.")
story.append(H2("10.1 &nbsp; Host sequences (byte level)"))
story.append(P("Frames below are hex bytes; → is host→chip, ← is chip→host. Full sequences: docs/PROGRAMMING.md §2.", "small"))
story.append(P("→ 00 &nbsp;&nbsp;; autobaud sync (no reply)<br/>"
 "→ 01 06 00 00 DE AD BE EF &nbsp;&nbsp;; LOAD_IMEM: 1 word 0xDEADBEEF at addr 0<br/>"
 "← A5 &nbsp;&nbsp;; ACK_OK<br/>"
 "→ 02 03 00 00 01 &nbsp;&nbsp;; VERIFY_IMEM 1 word at addr 0<br/>"
 "← A5 DE AD BE EF<br/>"
 "→ 09 00 &nbsp;&nbsp;; GO — PE starts at PC=0<br/>"
 "← A5<br/>"
 "→ 05 08 00 01 00 02 00 A5 00 3C &nbsp;&nbsp;; SPI image: TRANSFER, N=2, bytes A5 3C<br/>"
 "← A5<br/>"
 "→ 06 01 20 &nbsp;&nbsp;; RD_TXFIFO up to 32 bytes<br/>"
 "← A5 06 &lt;rx0&gt; &lt;rx1&gt; 00 00 &nbsp;&nbsp;; received bytes + status<br/>"
 "→ 07 02 00 10 &nbsp;&nbsp;; RD_TRACE entries 0..15<br/>"
 "← A5 10 &lt;16×5 bytes&gt; 36 &nbsp;&nbsp;; ret=16, OBS_PTR=54<br/>"
 "→ 0A 00 &nbsp;&nbsp;; HALT_REQ — then LOAD a new personality, VERIFY, GO", "mono"))
story.append(H2("10.2 &nbsp; Assembler and firmware conventions"))
story.append(P("python3 firmware/tools/asm.py firmware/spi/spi.asm -o spi.hex --listing spi.lst<br/>"
 "python3 firmware/tools/tb.py run firmware/tests/test_spi.py", "mono"))
story.append(bullets([
 "<b>Two image kinds:</b> command-driven images (13 base protocols) loop on 16-bit host command words until halt word 0x00FF — usable drivers as-is. Proof/demo images (25 expansion + Observer + data-RAM) run one fixed spec-timed transaction, PUSH results, and halt; edit immediates/framebuffer fill and reassemble to send your own payload.",
 "<b>R_ONE idiom:</b> LDI immediates are even-only, so materialise 1 at boot (drive pin0 high, settle, PGET r15) and preserve it.",
 "<b>Host contract:</b> every PULL is preceded by an RXNE wait (host words arrive ~2000 core clocks apart); PUSH results, EVT 0 on completion, 0x00FF = halt, unknown commands PUSH 0xFFFF (per-image).",
 "<b>Timing:</b> SLEEP for exact delays, WAIT for event sync + elapsed measurement; remember the 2-cycle input synchroniser when calibrating sampling points.",
 "<b>Open-drain:</b> set idle levels before enabling drivers with PDIR, or CS#-style pins glitch.",
 "<b>Observer recipe:</b> firmware writes TRIG_MODE/masks, OBS_CLR, then OBS_EN last; host dumps with RD_TRACE paging (start_idx = 0, 16, 32, …).",
]))
story.append(P("The in-browser simulator (prasadp4009.github.io/tt_um_pemu/simulator.html) assembles and runs the same images "
 "cycle-exactly, including the data-RAM window and its turnaround hazard — the fastest way to try Tarang without hardware."))

story.append(H1("11 &nbsp; Proven protocol capability"))
story.append(P("39 protocols, each a standalone ≤ 512-word firmware image with an independent wire decoder and cycle-exact "
 "co-simulation. Proof levels: <b>FPGA</b> = run on Zybo Z7-10 hardware at 50 MHz (loopback or fabric peer as noted); "
 "<b>co-sim</b> = wire decoder + RTL cycle-exact replay. Full index with firmware paths, decoders and cycle counts: "
 "docs/PROVEN_PROTOCOLS.md. Usage for every protocol: docs/PROGRAMMING.md §6."))
base = [
 ["UART 115200 8N1", "125", "8,747", "FPGA + co-sim"],
 ["SPI master 1 MHz, mode 0", "71", "855", "FPGA pin-level + co-sim"],
 ["I²C master 100 kHz", "209", "4,929", "FPGA + co-sim"],
 ["1-Wire master", "132", "28,050", "FPGA + co-sim"],
 ["JTAG (IEEE 1149.1)", "169", "3,013", "co-sim"],
 ["SWD (ARM ADI, DP)", "111", "3,340", "co-sim"],
 ["PS/2 host, both directions", "216", "31,831", "co-sim"],
 ["CAN 2.0A 1 Mb/s TX+RX, DLC 0–8", "479", "can8 5,928 · canrx 8,458", "co-sim (no FPGA — no transceiver)"],
 ["USB low-speed TX+RX merged", "299", "6,297", "FPGA + co-sim"],
 ["USB LS device stack (enumeration, EP0)", "506", "326,997", "FPGA fabric host peer + co-sim"],
 ["WS2812 / NeoPixel", "57", "18,156", "FPGA + co-sim"],
 ["DMX512", "61", "120,046", "FPGA + co-sim"],
 ["MIDI 1.0", "49", "96,036", "FPGA + co-sim"],
 ["LIN master", "74", "210,092", "FPGA + co-sim"],
]
story.append(table(["Base protocol (14 incl. USB stack)", "Words", "Co-sim cycles", "Proof"], base,
                   [72*mm, 20*mm, 42*mm, 36*mm]))
story.append(P("Table 7. Base protocols. CAN RX: destuffing, CRC check, ACK, data-RAM mailbox, bad-frame rejection. "
               "USB stack: GET_DESCRIPTOR from data RAM, SET_ADDRESS, SET/GET_CONFIGURATION, GET_STATUS, STALL negatives.", "cap"))
exp = [
 ["NEC IR TX (38 kHz)", "70", "FPGA"], ["RC-5 IR TX (36 kHz)", "46", "FPGA"],
 ["DShot600", "72", "FPGA"], ["SENT TX (SAE J2716)", "88", "FPGA"],
 ["DHT22 host read", "76", "FPGA fabric peer"], ["Servo PWM 50 Hz", "43", "FPGA"],
 ["Stepper step/dir", "41", "FPGA"], ["Quadrature decode", "50", "FPGA fabric peer"],
 ["Wiegand 26-bit TX", "83", "FPGA"], ["HX711 read", "64", "FPGA (values co-sim)"],
 ["Modbus RTU TX (CRC16 in FW)", "93", "FPGA"], ["DALI TX (IEC 62386)", "59", "FPGA"],
 ["QSPI quad read", "122", "FPGA (values co-sim)"], ["I2S TX", "73", "FPGA"],
 ["SMBus + PEC", "198", "FPGA (values co-sim)"], ["HD44780 4-bit LCD", "88", "FPGA"],
 ["APA102 LED", "103", "FPGA"], ["SD card SPI init", "167", "FPGA (values co-sim)"],
 ["SPI flash (JEDEC + read)", "101", "FPGA (values co-sim)"], ["SBUS TX", "106", "FPGA"],
 ["CRSF TX", "135", "FPGA"], ["FrSky S.Port", "94", "FPGA"],
 ["LoRa SX127x control", "87", "FPGA (regs co-sim)"], ["nRF24L01 control", "77", "FPGA (regs co-sim)"],
 ["CC1101 control", "95", "FPGA (regs co-sim)"],
]
rows = []
for i in range(0, len(exp), 2):
    a = exp[i]; b = exp[i+1] if i+1 < len(exp) else ["", "", ""]
    rows.append([a[0], a[1], a[2], b[0], b[1], b[2]])
story.append(table(["Expansion protocol", "W", "Proof", "Expansion protocol", "W", "Proof"], rows,
                   [52*mm, 12*mm, 21*mm, 52*mm, 12*mm, 21*mm]))
story.append(P("Table 8. The 25 expansion protocols — 25/25 FPGA-passed (DHT22 + quadrature vs fabric peers; peer-value rows "
               "prove execution on hardware with values proven in co-sim). Radio rows drive the radio chip's registers; "
               "no RF claim. Plus Observer hardware capture (89 words, FPGA-proven, §8.6).", "cap"))

story.append(H1("12 &nbsp; Limitations (characterised, not hidden)"))
story.append(bullets([
 "<b>Slow-corner timing:</b> ≤ 43.6 MHz guaranteed; 50 MHz typical/fast corners only (§7). 125 MHz observed on FPGA, not guaranteed.",
 "<b>USB:</b> enumeration + EP0 only. HID does not fit beside the stack in 512 words (~596 measured) and is not claimed. FPGA proof is vs a fabric host peer, not a PC (no analog transceiver/cable; D− pull-up modelled).",
 "<b>CAN:</b> TX+RX proven in sim + co-sim only (no transceiver/peer in the FPGA harness). Receiver samples free-running from SOF with no bit resynchronisation — the peer must hold nominal 50-cycle bit time. Standard frames only (extended IDE=1 rejected); RTR and DLC 9–15 (clamped to 8) handled.",
 "<b>Observer PULSE mode watches pin 0 only</b>, regardless of PIN_SEL. EDGE and PATTERN are unaffected.",
 "<b>WAIT tsel 2/3 not implemented;</b> chain 4096-cycle waits. <b>WR_CFG/RD_CFG not implemented</b> (NACK_ERR); all configuration is firmware MSR. No host EVTFLAG-clear command.",
 "<b>Host cannot preload data RAM;</b> payloads/descriptors reach DRAM through firmware. <b>UART TX host starvation blocks</b> until the declared words are supplied or the chip is reset.",
 "<b>Not feasible on-chip and not claimed:</b> 10BASE-T Ethernet (Manchester half-bit 50 ns = 2.5 cycles on the 20 ns grid + analog PHY), CAN FD high-rate data phase, anything needing on-chip RF/analog (NFC, Bluetooth, Wi-Fi, Zigbee).",
 "Layout renders / GDS explorer on the website show the earlier 6×4 IMEM-512 hardening, labelled historical; the submittable design is the 8×4 + data-RAM hardening specified here.",
]))

story.append(H1("13 &nbsp; Verification summary"))
story.append(table(["Stage", "Result", "Notes"], [
 ["Verilator benches", "681/681", "PE 401 · host 177 · Observer 35 · top 68"],
 ["Formal proofs", "37/37", "including data-RAM window properties"],
 ["Tiny Tapeout template test", "1/1", ""],
 ["Cycle-exact co-simulation", "21/21 + 25/25", "19 base + canrx/canrxbad; 25 expansion decoders + RTL replays, counts exact"],
 ["FPGA (Zybo Z7-10 @ 50 MHz)", "PASS", "SPI pin-level, UART, I²C, 1-Wire, USB TX+RX, USB enumeration vs fabric peer, Observer capture, 25/25 expansion — signatures bit-identical to RTL-sim predictions"],
 ["CI (docs/test/GDS+precheck+gl_test/Pages)", "all green", "on v1.6-proven-complete"],
 ["Fault injection", "fails, never false-passes", "including Observer vacuity check"],
], [62*mm, 34*mm, 74*mm]))
story.append(P("Table 9. Verification summary. Reproduce commands: README “Reproduce the proofs” and docs/PROVEN_PROTOCOLS.md.", "cap"))

story.append(H1("14 &nbsp; Ordering / submission information"))
story.append(P("Competition entry, not a commercial part. Public repository: <b>github.com/prasadp4009/tt_um_pemu</b> · "
 "Website: <b>prasadp4009.github.io/tt_um_pemu</b> · Simulator: <b>prasadp4009.github.io/tt_um_pemu/simulator.html</b>. "
 "Submitted to the Jane Street Protocol Emulator ASIC Competition (deadline 18 January 2027, 23:59 AoE; submissions open, "
 "resubmission updates the entry — docs/SUBMISSION.md). If selected, the design tapes out on the March 2027 CMOS5L shuttle "
 "in a full 8×4 slot. Licence: Apache-2.0."))
story.append(H1("15 &nbsp; Revision history and AI disclosure"))
story.append(table(["Revision", "Date", "Description"], [
 ["1.1", "24 Dec 2026", "Redrawn §5/§8 diagrams (orthogonal wiring), architecture/dataflow showcase (§8.1, Figures 6–7), Appendices A–E with verbatim firmware listings for all 39 protocols + Observer/data-RAM."],
 ["1.0", "24 Dec 2026", "First PDF datasheet, design state v1.6-proven-complete (39 protocols, CAN TX+RX, USB enumeration, Observer capture, 25/25 expansion FPGA)."],
], [28*mm, 32*mm, 110*mm]))
story.append(Spacer(1, 4))
story.append(P("<b>AI disclosure.</b> This design and documentation were produced by Prasad Pandit with AI assistance "
 "(Jarvis/Muse and other AI tools); every claim is gated by the proofs in §13. See the repository README for the full disclosure."))


# ---------- APPENDICES ----------
from xml.sax.saxutils import escape as _esc
from reportlab.platypus import XPreformatted as _Pre
S["code"] = ParagraphStyle("code", fontName=FM, fontSize=6.3, leading=7.5, leftIndent=4, spaceAfter=8)
REPO = os.path.join(HERE, "..", "..")
def listing(name, path, words, proof):
    full = os.path.join(REPO, path)
    src = open(full).read().rstrip("\n")
    lines = src.count("\n") + 1
    out = [H2(f"{name}"), P(f"<b>File:</b> {path} · <b>{words} words</b> · {lines} source lines · <b>Proof:</b> {proof}. "
           "Verbatim tested source; assemble with firmware/tools/asm.py.", "small")]
    out.append(_Pre(_esc(src.expandtabs(4)), S["code"]))
    return out

story.append(PageBreak())
story.append(H1("Appendix A &nbsp; Host-side example code"))
story.append(P("Reference host driver sketch (Python-style pseudocode over any UART). Frame format §9; "
               "ACK_OK = 0xA5, NACK_ERR = 0x5B. The same sequences are exercised by firmware/tests/ in the repository."))
story.append(_Pre(_esc("""# --- Tarang host driver sketch -------------------------------------------
ACK, NACK = 0xA5, 0x5B
def frame(uart, cmd, payload=b""):
    uart.write(bytes([cmd, len(payload)]) + payload)
    r = uart.read(1)[0]
    assert r == ACK, f"cmd {cmd:#04x} NACKed"
    return r
def autobaud(uart):            # first byte after reset / long idle
    uart.write(b"\\x00")        # 9-bit-time low pulse; no reply
def load_image(uart, words):   # words: list of 32-bit ints, <=512
    for base in range(0, len(words), 63):
        chunk = words[base:base+63]
        payload = base.to_bytes(2, "big") + b"".join(
            w.to_bytes(4, "big") for w in chunk)
        frame(uart, 0x01, payload)          # LOAD_IMEM (PROG mode)
def verify_image(uart, words):
    for base in range(0, len(words), 63):
        n = min(63, len(words) - base)
        frame(uart, 0x02, base.to_bytes(2, "big") + bytes([n]))
        got = uart.read(4 * n)              # VERIFY_IMEM readback
        want = b"".join(w.to_bytes(4, "big") for w in words[base:base+n])
        assert got == want
def go(uart):        frame(uart, 0x09)      # GO: PC <- 0
def halt(uart):      frame(uart, 0x0A)      # HALT_REQ
def send_words(uart, ws):                   # WR_RXFIFO, 16-bit words
    frame(uart, 0x05, b"".join(w.to_bytes(2, "big") for w in ws))
def recv_words(uart, max_bytes=32):         # RD_TXFIFO
    frame(uart, 0x06, bytes([max_bytes]))
    ret = uart.read(1)[0]; data = uart.read(ret)
    return [int.from_bytes(data[i:i+2], "big")
            for i in range(0, ret - 1, 2)]
def read_trace(uart):                       # RD_TRACE paging, 16/page
    entries, start = [], 0
    while True:
        frame(uart, 0x07, bytes([start, 16]))
        ret = uart.read(1)[0]; raw = uart.read(5 * ret)
        ptr = uart.read(1)[0]
        for i in range(ret):
            e = raw[5*i:5*i+5]
            entries.append((int.from_bytes(e[:4], "big"), e[4]))
        start += ret
        if start >= ptr or ret == 0: return entries
# Example: SPI transfer of A5 3C, then dump Observer trace
#   autobaud(u); load_image(u, spi_words); verify_image(u, spi_words)
#   go(u); send_words(u, [0x0001, 2, 0x00A5, 0x003C])
#   print(recv_words(u))        # [rx0, rx1, status]
#   print(read_trace(u))        # [(timestamp, pins), ...]
#   halt(u)                     # reload a new personality, no power cycle
"""), S["code"]))

BASE = [
 ("B.1 UART 115200 8N1","firmware/uart/uart.asm",125,"FPGA + co-sim 8,747 cycles"),
 ("B.2 SPI master 1 MHz mode 0","firmware/spi/spi.asm",71,"FPGA pin-level + co-sim 855 cycles"),
 ("B.3 I2C master 100 kHz","firmware/i2c/i2c.asm",209,"FPGA + co-sim 4,929 cycles"),
 ("B.4 1-Wire master","firmware/onewire/onewire.asm",132,"FPGA + co-sim 28,050 cycles"),
 ("B.5 JTAG (IEEE 1149.1)","firmware/jtag/jtag.asm",169,"co-sim 3,013 cycles"),
 ("B.6 SWD (ARM ADI)","firmware/swd/swd.asm",111,"co-sim 3,340 cycles"),
 ("B.7 PS/2 host, both directions","firmware/ps2/ps2.asm",216,"co-sim 31,831 cycles"),
 ("B.8 CAN 2.0A TX+RX DLC 0-8","firmware/can/can.asm",479,"co-sim can8 5,928 / canrx 8,458 cycles (no FPGA - no transceiver)"),
 ("B.9 USB low-speed TX+RX merged","firmware/usb/usb_full.asm",299,"FPGA + co-sim 6,297 cycles"),
 ("B.10 WS2812 / NeoPixel","firmware/ws2812/ws2812.asm",57,"FPGA + co-sim 18,156 cycles"),
 ("B.11 DMX512","firmware/dmx/dmx.asm",61,"FPGA + co-sim 120,046 cycles"),
 ("B.12 MIDI 1.0","firmware/midi/midi.asm",49,"FPGA + co-sim 96,036 cycles"),
 ("B.13 LIN master","firmware/lin/lin.asm",74,"FPGA + co-sim 210,092 cycles"),
]
story.append(H1("Appendix B &nbsp; Base protocol firmware listings"))
story.append(P("Command-driven images: loop on 16-bit host command words (contract in each file header) until halt "
               "word 0x00FF. These are the exact tested sources."))
for n,path,w,pr in BASE: story += listing(n,path,w,pr)

story.append(H1("Appendix C &nbsp; USB low-speed device-stack firmware"))
story.append(P("EP0 enumeration stack: GET_DESCRIPTOR (device/config/string from data RAM), SET_ADDRESS, "
               "SET/GET_CONFIGURATION, GET_STATUS, STALL otherwise; bus-reset re-enumeration."))
story += listing("C.1 USB LS device stack (enumeration)","firmware/usb/usb_stack.asm",506,
                 "FPGA fabric host peer + co-sim 326,997 cycles, 128 packets, 0 decoder errors")

EXP = [
 ("D.1 NEC IR TX","firmware/nec/nec.asm",70),("D.2 RC-5 IR TX","firmware/rc5/rc5.asm",46),
 ("D.3 DShot600","firmware/dshot/dshot.asm",72),("D.4 SENT TX","firmware/sent/sent.asm",88),
 ("D.5 DHT22 host read","firmware/dht22/dht22.asm",76),("D.6 Servo PWM","firmware/servo/servo.asm",43),
 ("D.7 Stepper step/dir","firmware/stepper/stepper.asm",41),("D.8 Quadrature decode","firmware/quadrature/quadrature.asm",50),
 ("D.9 Wiegand 26-bit TX","firmware/wiegand/wiegand.asm",83),("D.10 HX711 read","firmware/hx711/hx711.asm",64),
 ("D.11 Modbus RTU TX","firmware/modbus/modbus.asm",93),("D.12 DALI TX","firmware/dali/dali.asm",59),
 ("D.13 QSPI quad read","firmware/qspi/qspi.asm",122),("D.14 I2S TX","firmware/i2s/i2s.asm",73),
 ("D.15 SMBus + PEC","firmware/smbus/smbus.asm",198),("D.16 HD44780 4-bit LCD","firmware/hd44780/hd44780.asm",88),
 ("D.17 APA102 LED","firmware/apa102/apa102.asm",103),("D.18 SD card SPI init","firmware/sdspi/sdspi.asm",167),
 ("D.19 SPI flash","firmware/spiflash/spiflash.asm",101),("D.20 SBUS TX","firmware/sbus/sbus.asm",106),
 ("D.21 CRSF TX","firmware/crsf/crsf.asm",135),("D.22 FrSky S.Port","firmware/sport/sport.asm",94),
 ("D.23 LoRa SX127x control","firmware/lora/lora.asm",87),("D.24 nRF24L01 control","firmware/nrf24/nrf24.asm",77),
 ("D.25 CC1101 control","firmware/cc1101/cc1101.asm",95),
]
story.append(H1("Appendix D &nbsp; Expansion protocol firmware listings"))
story.append(P("Proof/demo images: one fixed spec-timed transaction, results PUSHed to the host, then halt. "
               "All 25 FPGA-passed (DHT22/quadrature vs fabric peers; peer-value rows values proven in co-sim). "
               "Edit immediates/framebuffer fill and reassemble to send your own payload."))
for n,path,w in EXP: story += listing(n,path,w,"FPGA + co-sim (see Table 8)")

story.append(H1("Appendix E &nbsp; Observer and data-RAM firmware listings"))
story += listing("E.1 Observer capture demo","firmware/observer/observer.asm",89,
                 "FPGA milestones 0x7fff, 54 entries, zero-cycle non-intrusion")
story += listing("E.2 Data-RAM window exerciser","firmware/dram/dram.asm","-",
                 "co-sim 3,169 cycles; JS simulator halt at 3,169 ticks")


def footer(canvas, doc):
    canvas.saveState()
    if doc.page > 1:
        canvas.setFont(F, 7.5); canvas.setFillColor(GREY)
        canvas.drawString(20*mm, 12*mm, "TARANG  ·  tt_um_pemu  ·  Datasheet Rev. 1.1 — 24 December 2026")
        canvas.drawRightString(190*mm, 12*mm, f"Page {doc.page}")
        canvas.setStrokeColor(colors.HexColor("#c7d6e2")); canvas.line(20*mm, 15*mm, 190*mm, 15*mm)
        canvas.setFont(FB, 8); canvas.setFillColor(NAVY)
        canvas.drawString(20*mm, 282*mm, "TARANG")
        canvas.setFont(F, 7.5); canvas.setFillColor(GREY)
        canvas.drawRightString(190*mm, 282*mm, "Timing-Exact Programmable Protocol Emulator")
    canvas.restoreState()

doc = BaseDocTemplate(OUT, pagesize=A4, leftMargin=20*mm, rightMargin=20*mm, topMargin=20*mm, bottomMargin=18*mm,
                      title="Tarang — Timing-Exact Programmable Protocol Emulator Datasheet",
                      author="Prasad Pandit", subject="tt_um_pemu technical datasheet Rev 1.1")
frame = Frame(doc.leftMargin, doc.bottomMargin, doc.width, doc.height, id="main")
doc.addPageTemplates([PageTemplate(id="page", frames=[frame], onPage=footer)])
doc.build(story)
print("built", OUT, os.path.getsize(OUT))
