// tb_observer.v -- Icarus pre-check of the FPGA Observer capture harness:
// emu_tt_loader (OBSERVER_MODE) + real tt_um_pemu, uio loopback.
//
// Prerequisite: loader case-ROM must contain the observer image:
//   python3 fpga/gen_fw_rom.py observer
// Build/run from repo root:
//   iverilog -g2012 -DGENERIC_MODE -DOBSERVER_MODE \
//     -o /home/jarvis/tb_observer fpga/tb_observer.v \
//     fpga/emu_tt_loader.v fpga/sram_emu.v \
//     src/tt_um_pemu.v src/tt_um_pemu_pe.v src/tt_um_pemu_host.v \
//     src/tt_um_pemu_observer.v
//   vvp /home/jarvis/tb_observer
// Restore the committed loader ROM afterwards (saved copy, not git
// checkout, to keep uncommitted harness changes).
//
// FPGA-EMULATION-ONLY. Not for ASIC synthesis.
// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps

module tb_observer;
    reg clk = 0;
    always #10 clk = ~clk;  // 50 MHz

    reg rst_n = 0;
    wire hp_rx, hp_tx;
    wire [7:0] uio_out, uio_oe;
    wire [7:0] uio_in = uio_out & uio_oe;  // TT pad loopback
    wire phase_reset;
    reg start_test = 0;

    wire [15:0] milestones;
    wire [7:0] fail_code;
    wire tt_pass, loader_done;
    wire [31:0] signature;
    wire [7:0] loader_st;
    wire [31:0] dbg0, dbg1, dbg2;
    wire dut_rst_n = rst_n & ~phase_reset;
    wire [7:0] uo_bus;

    emu_tt_loader u_loader (
        .clk(clk), .rst_n(rst_n),
        .hp_rx(hp_rx), .hp_tx(hp_tx),
        .uio_out(uio_out), .uio_oe(uio_oe),
        .phase_reset(phase_reset),
        .peer_start(), .peer_done(1'b0), .peer_pass(1'b0),
        .peer_fail_code(8'd0), .peer_fail_reason(4'd0),
        .peer_stage_mask(5'd0), .peer_tx_packets(8'd0),
        .peer_rx_packets(8'd0), .peer_signature(32'd0),
        .start_test(start_test), .inject_fault(1'b0),
        .milestones(milestones), .fail_code(fail_code),
        .tt_pass(tt_pass), .done(loader_done), .signature(signature),
        .st(loader_st), .tx_busy_o(), .rx_valid_o(),
        .dbg0(dbg0), .dbg1(dbg1), .dbg2(dbg2)
    );

    tt_um_pemu u_dut (
        .ui_in({7'b0, hp_rx}), .uo_out(uo_bus),
        .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe),
        .ena(1'b1), .clk(clk), .rst_n(dut_rst_n)
    );
    assign hp_tx = uo_bus[0];

    integer i;
    initial begin
        #100;
        rst_n = 1;
        #200;
        start_test = 1;
        for (i = 0; i < 12000000; i = i + 1) begin
            @(posedge clk);
            if (loader_done) i = 12000000;
        end
        #100;
        $display("SIM RESULT: tt_pass=%0d fail_code=0x%02x milestones=0x%04x",
                 tt_pass, fail_code, milestones);
        $display("SIM RESULT: signature=0x%08x", signature);
        $display("SIM RESULT: dbg0=0x%08x dbg1=0x%08x dbg2=0x%08x loader_st=0x%02x",
                 dbg0, dbg1, dbg2, loader_st);
        $display("SIM RESULT: ptr_fin=%0d sclk_rises=%0d mosi=0x%04x uart_edges=%0d ptr_spi=%0d last_ts_lo=0x%04x",
                 dbg1[31:24], dbg1[23:16], dbg1[15:0],
                 dbg2[31:24], dbg2[23:16], dbg2[15:0]);
        if (tt_pass && fail_code == 0 && milestones == 16'h7FFF)
            $display("SIM RESULT: PASS");
        else
            $display("SIM RESULT: FAIL");
        $finish;
    end
endmodule
`default_nettype wire
