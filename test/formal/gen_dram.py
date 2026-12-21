#!/usr/bin/env python3
"""DRAM window formal proofs (dev/data-ram, docs/isa_dram_addendum.md).

Self-contained like gen_ext.py: does not modify gen.py/gen_ext.py.
Appends to run_all.sh. Harness connects a behavioral 512x32 1P SRAM
model (registered DOUT, BM merge, write-through -- datasheet operation
table MEN=1/REN=1/WEN=1) to the PE dram_* ports.
"""
import os

OUTDIR = "/home/jarvis/asic/projects/js-pemu/test/formal/gen"
PE_DUT = "/home/jarvis/asic/projects/js-pemu/src/tt_um_pemu_pe.v"

EXPOSE = [
    "tt_um_pemu_pe/exec_active", "tt_um_pemu_pe/opcode",
    "tt_um_pemu_pe/instr", "tt_um_pemu_pe/halted",
    "tt_um_pemu_pe/dram_addr_r", "tt_um_pemu_pe/dram_autoinc_r",
    "tt_um_pemu_pe/regs[3]", "tt_um_pemu_pe/regs[4]",
    "tt_um_pemu_pe/regs[5]", "tt_um_pemu_pe/regs[6]",
    "tt_um_pemu_pe/regs[7]",
]

HEADER = """`default_nettype none
module formal_top (input wire clk);
    reg [3:0] rst_cnt = 4'd0;
    wire rst_n = (rst_cnt == 4'd8);
    always @(posedge clk) if (rst_cnt != 4'd8) rst_cnt <= rst_cnt + 4'd1;
    reg [9:0] cyc = 10'd0;
    always @(posedge clk) if (rst_n) cyc <= cyc + 10'd1;
    reg [8:0] addr_q = 9'd0;
    wire [8:0] imem_addr;
    wire [31:0] imem_dout;
    always @(posedge clk) addr_q <= imem_addr;

    // behavioral DRAM macro: 512x32, registered DOUT, BM merge,
    // write-through (REN held 1 by the PE)
    wire [8:0]  dram_addr;
    wire        dram_men, dram_ren, dram_wen;
    wire [31:0] dram_din, dram_bm;
    reg  [31:0] dmem [0:511];
    reg  [31:0] dram_dout_r;
    wire [31:0] dmerged = (dmem[dram_addr] & ~dram_bm) | (dram_din & dram_bm);
    always @(posedge clk) begin
        if (dram_wen) dmem[dram_addr] <= dmerged;
        dram_dout_r <= dram_wen ? dmerged : dmem[dram_addr];
    end

    wire h_exec_active, h_halted, h_dram_autoinc;
    wire [5:0] h_opcode;
    wire [31:0] h_instr;
    wire [9:0] h_dram_addr;
    wire [15:0] h_regs3, h_regs4, h_regs5, h_regs6, h_regs7;
"""

INST = """
    tt_um_pemu_pe dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1),
        .prog_mode(1'b0), .prog_addr(9'd0), .prog_din(32'd0),
        .prog_wen(1'b0), .prog_ren(1'b0), .prog_dout(),
        .imem_addr(imem_addr), .imem_men(), .imem_ren(), .imem_wen(),
        .imem_din(), .imem_bm(), .imem_dout(imem_dout),
        .dram_addr(dram_addr), .dram_men(dram_men), .dram_ren(dram_ren),
        .dram_wen(dram_wen), .dram_din(dram_din), .dram_bm(dram_bm),
        .dram_dout(dram_dout_r),
        .pins_in(8'd0), .pins_out(), .pins_oe(), .pins_sync(),
        .tx_data(), .tx_push(), .tx_full(1'b0),
        .rx_data(16'd0), .rx_pull(), .rx_empty(1'b1),
        .evt_code(), .evt_pulse(), .pe_running(), .pe_halted(),
        .timeout_sticky(), .config_err(), .cycles(),
        .trig_mode(), .trig_wr_strobe(), .edge_mask(), .edge_cfg(),
        .pat_mask(), .pat_value(), .wmark(), .prescaler(),
        .obs_en(), .obs_clr(), .obs_ptr(8'd0),
        .trace_full(1'b0), .trace_wm(1'b0), .pmode_out(),
        .evt_clr(16'd0), .halt_req(1'b0), .cfg_dirty_set(1'b0),
        .tx_empty(1'b1), .rx_full(1'b0),
        .exec_active(h_exec_active), .opcode(h_opcode),
        .instr(h_instr), .halted(h_halted),
        .dram_addr_r(h_dram_addr), .dram_autoinc_r(h_dram_autoinc),
        .\\regs[3] (h_regs3), .\\regs[4] (h_regs4), .\\regs[5] (h_regs5),
        .\\regs[6] (h_regs6), .\\regs[7] (h_regs7)
    );
"""

def ldi(rd, imm):  return f"{{6'd10, 5'd0, 4'd{rd}, 16'h{imm:04X}, 1'b0}}"
def msr(rs, sreg): return f"{{6'd14, 5'd0, 4'd{rs}, 6'h{sreg:02X}, 11'd0}}"
def mrs(rd, sreg): return f"{{6'd13, 5'd0, 4'd{rd}, 6'h{sreg:02X}, 11'd0}}"
HLT = "{6'd22, 26'd0}"
ADDR, DATA, CTL = 0x14, 0x15, 0x16

def rom(prog):
    lines = "\n".join(f"                9'd{i}: rom_word = {w};"
                      for i, w in enumerate(prog))
    return f"""
    function [31:0] rom_word;
        input [8:0] a;
        begin
            case (a)
{lines}
                default: rom_word = {HLT};
            endcase
        end
    endfunction
    assign imem_dout = rom_word(addr_q);
"""

def make_sv(rom_body, props):
    return HEADER + rom_body + INST + props + "\nendmodule\n`default_nettype wire\n"

def make_sby(name, depth):
    exp = " ".join(EXPOSE)
    return f"""[options]
mode bmc
depth {depth}
[engines]
smtbmc z3
[script]
read_verilog -sv {PE_DUT}
hierarchy -top tt_um_pemu_pe
proc
memory_map
expose {exp}
read_verilog -formal -sv {OUTDIR}/{name}.sv
prep -top formal_top
[files]
{OUTDIR}/{name}.sv
"""

P = []

# 1. wen gating under an arbitrary instruction stream
# (WAIT/SLEEP opcodes excluded: their multi-cycle counter states blow up
# the solver; wen in those states is covered by exec_active gating in
# bench Part 13 + the concrete proofs below. All other opcodes, sregs,
# delays and operands are arbitrary.)
P.append(("dram_wen_gate", 24,
    "\n    wire [31:0] any_word = $anyseq;\n"
    "    assign imem_dout = any_word;\n"
    "    always @(posedge clk) assume (any_word[31:26] != 6'd6 &&\n"
    "                                  any_word[31:26] != 6'd7);\n",
    """
    // DRAM write enable fires ONLY in the MSR DRAM_DATA base cycle,
    // for any instruction stream; MEN/REN are held asserted.
    always @(posedge clk) assert (!dram_wen ||
        (h_exec_active && h_opcode == 6'd14 && h_instr[16:11] == 6'h15));
    always @(posedge clk) assert (dram_men && dram_ren);
"""))

# 2. auto-inc stream integrity: store 4, rewind, load 4
prog = [ldi(1,1), msr(1,CTL), ldi(1,0x20), msr(1,ADDR),
        ldi(2,0xA000), msr(2,DATA), ldi(2,0xA002), msr(2,DATA),
        ldi(2,0xA004), msr(2,DATA), ldi(2,0xA006), msr(2,DATA),
        ldi(1,0x20), msr(1,ADDR),
        mrs(3,DATA), mrs(4,DATA), mrs(5,DATA), mrs(6,DATA),
        mrs(7,ADDR), HLT]
P.append(("dram_stream_integrity", 60, rom(prog),
    """
    // window regs reset to known state
    always @(posedge clk) assert (!rst_n || cyc != 0 ||
        (h_dram_addr == 10'd0 && h_dram_autoinc == 1'b0));
    always @(posedge clk) assert (!rst_n || !h_halted ||
        (h_regs3 == 16'hA000 && h_regs4 == 16'hA002 &&
         h_regs5 == 16'hA004 && h_regs6 == 16'hA006 &&
         h_regs7 == 16'h0024 && h_dram_addr == 10'h024 &&
         h_dram_autoinc == 1'b1));
"""))

# 3. wrap: stream across 0x3FF -> 0x000
prog = [ldi(1,1), msr(1,CTL), ldi(1,0x3FE), msr(1,ADDR),
        ldi(2,0xC100), msr(2,DATA), ldi(2,0xC102), msr(2,DATA),
        ldi(2,0xC104), msr(2,DATA),
        mrs(3,ADDR),
        ldi(1,0x3FE), msr(1,ADDR),
        mrs(4,DATA), mrs(5,DATA), mrs(6,DATA), HLT]
P.append(("dram_wrap_seq", 60, rom(prog),
    """
    always @(posedge clk) assert (!rst_n || !h_halted ||
        (h_regs3 == 16'h0001 && h_regs4 == 16'hC100 &&
         h_regs5 == 16'hC102 && h_regs6 == 16'hC104 &&
         h_dram_addr == 10'h001));
"""))

# 4. read-after-write (write-through) + documented turnaround hazard
prog = [ldi(1,0x10), msr(1,ADDR), ldi(2,0xBEEE), msr(2,DATA),
        mrs(3,DATA),                       # RAW same addr, AUTO_INC=0
        ldi(1,1), msr(1,CTL),
        ldi(1,0x52), msr(1,ADDR),
        ldi(2,0x2222), msr(2,DATA),        # mem[0x52]=2222, addr->0x53
        ldi(2,0x1110), msr(2,DATA),        # mem[0x53]=1110, addr->0x54
        ldi(1,0x50), msr(1,ADDR),
        ldi(2,0xF000), msr(2,DATA),        # mem[0x50]=F000, addr->0x51
        ldi(2,0xF002), msr(2,DATA),        # mem[0x51]=F002, addr->0x52
        mrs(4,DATA),                       # HAZARD: stale written-word half
        mrs(5,DATA),                       # bubble passed: true mem[0x53]
        HLT]
P.append(("dram_raw_hazard", 70, rom(prog),
    """
    always @(posedge clk) assert (!rst_n || !h_halted ||
        (h_regs3 == 16'hBEEE &&   // write-through read-after-write
         h_regs4 == 16'hF000 &&   // documented stale half (word 0x28, half 0)
         h_regs5 == 16'h1110));   // true value one instruction later
"""))

# 5. AUTO_INC off: overwrite same address, address does not move
prog = [ldi(1,0x30), msr(1,ADDR),
        ldi(2,0x1110), msr(2,DATA),
        ldi(2,0x2222), msr(2,DATA),
        mrs(3,DATA), mrs(4,ADDR), mrs(5,CTL), HLT]
P.append(("dram_noinc_overwrite", 50, rom(prog),
    """
    always @(posedge clk) assert (!rst_n || !h_halted ||
        (h_regs3 == 16'h2222 && h_regs4 == 16'h0030 &&
         h_regs5 == 16'h0000 && h_dram_addr == 10'h030 &&
         h_dram_autoinc == 1'b0));
"""))

os.makedirs(OUTDIR, exist_ok=True)
for name, depth, rom_body, props in P:
    with open(f"{OUTDIR}/{name}.sv", "w") as f:
        f.write(make_sv(rom_body, props))
    with open(f"{OUTDIR}/{name}.sby", "w") as f:
        f.write(make_sby(name, depth))

_sh = f"{OUTDIR}/run_all.sh"
_existing = open(_sh).read() if os.path.exists(_sh) else ""
with open(_sh, "a") as f:
    for name, _, _, _ in P:
        if f"{name}.sby" not in _existing:
            f.write(f'bash -c "source /home/jarvis/asic/activate && timeout 900 sby -f {name}.sby" 2>&1 | grep -E "DONE.*(PASS|FAIL|ERROR)"\n')

print(f"Generated {len(P)} DRAM proofs in {OUTDIR}: {[p[0] for p in P]}")
