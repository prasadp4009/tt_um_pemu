// tb_usb_stack.v -- Icarus pre-check of the FPGA USB enumeration harness:
// emu_tt_loader (USB_STACK_MODE) + usb_ls_host_peer + real tt_um_pemu.
//
// Prerequisite: loader case-ROM must contain the usb_stack image:
//   python3 fpga/gen_fw_rom.py usb_stack
// Build/run from repo root:
//   iverilog -g2012 -DGENERIC_MODE -DUSB_STACK_MODE \
//     -o /home/jarvis/tb_usb_stack fpga/tb_usb_stack.v \
//     fpga/emu_tt_loader.v fpga/usb_ls_host_peer.v fpga/sram_emu.v \
//     src/tt_um_pemu.v src/tt_um_pemu_pe.v src/tt_um_pemu_host.v \
//     src/tt_um_pemu_observer.v
//   vvp /home/jarvis/tb_usb_stack
// Restore the committed loader ROM afterwards (git checkout --
// fpga/emu_tt_loader.v would also drop harness changes if uncommitted;
// use a saved copy).
//
// FPGA-EMULATION-ONLY. Not for ASIC synthesis.
// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns/1ps

module tb_usb_stack;
    reg clk = 0;
    always #10 clk = ~clk;  // 50 MHz

    reg rst_n = 0;
    wire hp_rx, hp_tx;
    wire [7:0] uio_out, uio_oe;
    wire phase_reset;
    reg start_test = 0;

    wire peer_start, peer_done, peer_pass;
    wire [7:0] peer_fail_code;
    wire [3:0] peer_fail_reason;
    wire [4:0] peer_stage_mask;
    wire [7:0] peer_tx_packets, peer_rx_packets;
    wire [31:0] peer_signature;
    wire peer_host_oe;
    wire [1:0] peer_host_state;
    // Modeled D- pull-up enabled only for the enumeration phase
    // (peer_start): firmware init captures r15=1 via pget before it
    // enables the pull-up in pmode, so an always-on modeled pull-up
    // would corrupt that invariant (r15=3). pmode is not visible
    // outside the TT wrapper, so peer_start is the harness proxy.
    reg usb_pullup_en = 1'b0;
    always @(posedge clk) begin
        if (peer_start) usb_pullup_en <= 1'b1;
    end
    wire [1:0] usb_bus;
    assign usb_bus[0] =
        ((uio_oe[0] && !uio_out[0]) ||
         (peer_host_oe && !peer_host_state[0])) ? 1'b0 :
        ((uio_oe[0] && uio_out[0]) ||
         (peer_host_oe && peer_host_state[0])) ? 1'b1 : 1'b0;
    assign usb_bus[1] =
        ((uio_oe[1] && !uio_out[1]) ||
         (peer_host_oe && !peer_host_state[1])) ? 1'b0 :
        ((uio_oe[1] && uio_out[1]) ||
         (peer_host_oe && peer_host_state[1])) ? 1'b1 : usb_pullup_en;
    wire [7:0] uio_in = {6'b0, usb_bus};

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
        .peer_start(peer_start), .peer_done(peer_done),
        .peer_pass(peer_pass), .peer_fail_code(peer_fail_code),
        .peer_fail_reason(peer_fail_reason),
        .peer_stage_mask(peer_stage_mask),
        .peer_tx_packets(peer_tx_packets),
        .peer_rx_packets(peer_rx_packets),
        .peer_signature(peer_signature),
        .start_test(start_test), .inject_fault(1'b0),
        .milestones(milestones), .fail_code(fail_code),
        .tt_pass(tt_pass), .done(loader_done), .signature(signature),
        .st(loader_st), .tx_busy_o(), .rx_valid_o(),
        .dbg0(dbg0), .dbg1(dbg1), .dbg2(dbg2)
    );

    usb_ls_host_peer u_peer (
        .clk(clk), .rst_n(rst_n), .start(peer_start),
        .bus_state(usb_bus), .dut_oe(uio_oe[1:0]),
        .host_oe(peer_host_oe), .host_state(peer_host_state),
        .busy(), .done(peer_done), .pass(peer_pass),
        .fail_code(peer_fail_code), .fail_reason(peer_fail_reason),
        .stage_mask(peer_stage_mask),
        .tx_packets(peer_tx_packets), .rx_packets(peer_rx_packets),
        .signature(peer_signature)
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
        $display("SIM RESULT: signature=0x%08x peer_signature=0x%08x",
                 signature, peer_signature);
        $display("SIM RESULT: peer pass=%0d stage_mask=0x%02x tx=%0d rx=%0d fail=0x%02x reason=%0d",
                 peer_pass, peer_stage_mask, peer_tx_packets,
                 peer_rx_packets, peer_fail_code, peer_fail_reason);
        $display("SIM RESULT: dbg0=0x%08x dbg1=0x%08x dbg2=0x%08x loader_st=0x%02x",
                 dbg0, dbg1, dbg2, loader_st);
        if (tt_pass && fail_code == 0 && milestones == 16'h7FFF &&
            peer_pass && peer_stage_mask == 5'h1F)
            $display("SIM RESULT: PASS");
        else
            $display("SIM RESULT: FAIL");
        $finish;
    end
endmodule
`default_nettype wire
