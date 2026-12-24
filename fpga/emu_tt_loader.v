// emu_tt_loader.v -- FPGA host-loader replicating test/test.py on real hardware.
//
// Drives tt_um_pemu's 2-wire host port EXACTLY like the TT template sim:
//   reset, hp_tx idles high
//   0x00 autobaud sync; RD_STATUS in PROG (expect 0x10)
//   LOAD_IMEM SPI image (71 words) in 2 chunked frames (60+11), ACK each
//   VERIFY_IMEM readback, byte-exact vs image
//     (0x00 resync between VERIFY chunks is MANDATORY: the 240-byte reply
//      idles the chip's RX line >65535 clocks, re-arming autobaud;
//      the 44-byte reply does NOT re-arm, so GO follows it directly --
//      an extra 0x00 there would be parsed as cmd=0x00 and corrupt framing)
//   GO, RD_STATUS = PE_RUNNING (0x80 set, 0x40 clear)
//   drain TX FIFO (idle markers)
//   WR_RXFIFO single-word HALT command (0x00FF); RD_STATUS = PE_HALTED
//     (0x40 set, 0x80 clear)
//   drain TX FIFO
//   WR_RXFIFO TRANSFER command {0x0001,0x0002,0x00A5,0x003C} while halted
//   GO (wake PE); capture the CS# pulse on uio pins:
//     expect exactly 16 SCLK rising edges, MOSI = 0xA5,0x3C MSB-first
//     (pin wait <= 20000 clocks like test.py, so no autobaud re-arm)
//   RD_TXFIFO: every word in {0x0000,0xFFFF}; 3 consecutive 0x0000 present
//
// UART: 10-bit frames (start + 8b LSB-first + stop), T=100 core clocks/bit,
// idle high, bit edges on posedge boundaries -- identical to emu_loader and
// test/tb_top.v. Responses sampled at 1.5T, 2.5T, ... after the falling edge.
//
// Results: 15 milestones + fail_code + tt_pass + done + CRC-style signature
// to VIO. inject_fault (latched at run start) inverts the post-HALT RD_STATUS
// expectation to PE_RUNNING: the vacuity (negative-control) run.
// Observation registers dbg0/dbg1/dbg2 -> vio_dbg for exact-vector readout.
//
// Frame map (matches test.py wire bytes exactly):
//   RD_STATUS : 08 00                       -> ACK + status byte
//   LOAD_IMEM : 01 LEN ahi alo <4n bytes>    -> ACK
//   VERIFY    : 02 03 ahi alo n             -> ACK + 4n bytes
//   GO        : 09 00                       -> ACK
//   WR_RXFIFO : 05 LEN <data>               -> ACK
//   RD_TXFIFO : 06 01 20                    -> ACK + count + count bytes
//   RD_TRACE  : 07 02 start count           -> ACK + ret + 5*ret + ptr
//   0x00      : NOP (also the autobaud sync when sync_armed)
//
// OBSERVER_MODE (with GENERIC_MODE, PROTO=observer): firmware/observer
// runs SPI 0xA53C with Observer off, then on (EDGE both edges CS#/SCLK/
// MOSI), then a UART 0x55 byte (EDGE pin0), pushes {deltaA, deltaB,
// ptr_after_spi, ptr_final, 0x0B5E} and halts. After HALTED + TX drain
// capture, the loader dumps trace SRAM via RD_TRACE (cmd 0x07, 16
// entries/frame, 0x00 autobaud resync after long replies) and checks in
// fabric: ptr match, timestamps monotonic, CS# fall -> 16 SCLK rises
// with MOSI=0xA53C -> CS# rise exactly at ptr_after_spi, 10 UART edges,
// deltaA==deltaB (non-intrusion). Milestones 10-14 are these checks;
// dbg1={ptr_final,sclk_rises,mosi}, dbg2={uart_edges,ptr_spi,last_ts_lo}.
//
// FABRIC_PEER_MODE (with GENERIC_MODE, PROTO=dht22|quadrature): a fabric
// peer (fpga/fabric_peers.v) drives the input pins with spec timing --
// DHT22 sensor frame on pin0, quadrature Gray sequence on pins1/2.
// Result words are captured across the TX drains and checked exactly
// in fabric; milestones 10-14 are the peer checks (see M_PEER_* below);
// dbg1/dbg2 carry the first result words / word count. Pass requires
// every check, not just HALTED. DHT22_BAD_CKSUM (sim negative only)
// expects the peer's corrupted checksum to be reported as not-ok.
//
// USB_STACK_MODE (with GENERIC_MODE, PROTO=usb_stack): after GO/RUNNING,
// preload the fixed 70-halfword descriptor image over WR_RXFIFO in
// 16-word chunks, start fpga/usb_ls_host_peer.v (scripted low-speed host
// in fabric), wait for its checked enumeration, idle >65535 clocks to
// re-arm host autobaud, resync, send the firmware halt word 0x0000, and
// pass only if the peer passed all five stages and the PE halted.
// Milestones 10-14 are the USB stages; dbg1/dbg2 carry peer evidence.
//
// FPGA-EMULATION-ONLY. Not for ASIC synthesis.
//
// SPDX-License-Identifier: Apache-2.0
`default_nettype none

module emu_tt_loader (
    input  wire        clk,          // test clock
    input  wire        rst_n,        // async-assert, sync-deassert, active low
    // DUT host port
    output reg         hp_rx,        // -> DUT ui_in[0], idle high
    input  wire        hp_tx,        // <- DUT uo_out[0]
    input  wire [7:0]  uio_out,      // <- DUT uio_out (pin recorder)
    input  wire [7:0]  uio_oe,       // <- DUT uio_oe
    output wire        phase_reset,  // DUT reset during T_RST
    // USB fabric host peer (USB_STACK_MODE only; unconnected otherwise)
    output reg         peer_start,
    input  wire        peer_done,
    input  wire        peer_pass,
    input  wire [7:0]  peer_fail_code,
    input  wire [3:0]  peer_fail_reason,
    input  wire [4:0]  peer_stage_mask,
    input  wire [7:0]  peer_tx_packets,
    input  wire [7:0]  peer_rx_packets,
    input  wire [31:0] peer_signature,
    // control (already synchronized into clk domain by emu_tt_top)
    input  wire        start_test,   // level; rising edge starts a run
    input  wire        inject_fault, // latched at run start; vacuity hook
    // results
    output reg  [15:0] milestones,
    output reg  [7:0]  fail_code,
    output reg         tt_pass,
    output reg         done,
    output reg  [31:0] signature,
    output wire [7:0]  st,           // FSM state (ILA)
    output wire        tx_busy_o,
    output wire        rx_valid_o,
    // observation registers (to vio_dbg)
    output reg  [31:0] dbg0,         // {8'b0, st_halt, st_run, st_prog}
    output reg  [31:0] dbg1,         // {saw_pulse, spi_ok, 6'b0, edge_cnt, mosi[15:0]}
    output reg  [31:0] dbg2          // {txf_n, txf_zeros, txf_bad, three_zero, 14'b0}
);

    localparam T = 100;  // UART bit period in core clocks
    localparam [17:0] RX_TIMEOUT  = 18'd100000;
    localparam [17:0] REC_TIMEOUT = 18'd20000;  // matches test.py wait_done(20000)

    // ---------------- SPI image ROM (71 words) ----------------
    // NOTE: case-based ROM (not array+initial) because Vivado init
    // extraction for LUTRAM proved unreliable (DCP: all-zero INIT).
    // Case statement synthesizes to LUT equations; cannot be dropped.
    // Generated from fpga/spi_fpga.hex.
    // Firmware image descriptor: total 32-bit words in the img_word
    // case ROM. Rewritten per protocol by fpga/gen_fw_rom.py
    // (do not hand-edit the value).
    localparam [8:0] IMG_WORDS = 9'd132;
    function [31:0] img_word(input [8:0] w);
        case (w)
            9'd0 : img_word = 32'h101fe000;
            9'd1 : img_word = 32'h0c1fe000;
            9'd2 : img_word = 32'h00802000;
            9'd3 : img_word = 32'h081e0000;
            9'd4 : img_word = 32'h28018000;
            9'd5 : img_word = 32'h14000000;
            9'd6 : img_word = 32'h0c100000;
            9'd7 : img_word = 32'h10100000;
            9'd8 : img_word = 32'h00100000;
            9'd9 : img_word = 32'h4c00b600;
            9'd10 : img_word = 32'h4c009000;
            9'd11 : img_word = 32'h300e0000;
            9'd12 : img_word = 32'h28000000;
            9'd13 : img_word = 32'h3c001e00;
            9'd14 : img_word = 32'h480e0000;
            9'd15 : img_word = 32'h4c023100;
            9'd16 : img_word = 32'h3c001e00;
            9'd17 : img_word = 32'h480e0000;
            9'd18 : img_word = 32'h4c044100;
            9'd19 : img_word = 32'h3c001e00;
            9'd20 : img_word = 32'h480e0000;
            9'd21 : img_word = 32'h4c05a100;
            9'd22 : img_word = 32'h3c001e00;
            9'd23 : img_word = 32'h480e0000;
            9'd24 : img_word = 32'h4c072100;
            9'd25 : img_word = 32'h280001fc;
            9'd26 : img_word = 32'h3c001e00;
            9'd27 : img_word = 32'h480e0000;
            9'd28 : img_word = 32'h4c022100;
            9'd29 : img_word = 32'h2801fffc;
            9'd30 : img_word = 32'h3c001e00;
            9'd31 : img_word = 32'h2c000000;
            9'd32 : img_word = 32'h5c020000;
            9'd33 : img_word = 32'h4c009000;
            9'd34 : img_word = 32'h58000000;
            9'd35 : img_word = 32'h5402d000;
            9'd36 : img_word = 32'h4801e000;
            9'd37 : img_word = 32'h4c02a100;
            9'd38 : img_word = 32'h28000000;
            9'd39 : img_word = 32'h2c000000;
            9'd40 : img_word = 32'h5c020000;
            9'd41 : img_word = 32'h4c009000;
            9'd42 : img_word = 32'h2c1e0000;
            9'd43 : img_word = 32'h5c000000;
            9'd44 : img_word = 32'h4c009000;
            9'd45 : img_word = 32'h00000000;
            9'd46 : img_word = 32'h181f3f00;
            9'd47 : img_word = 32'h181f3f00;
            9'd48 : img_word = 32'h181f3f00;
            9'd49 : img_word = 32'h00100000;
            9'd50 : img_word = 32'h1c1e0800;
            9'd51 : img_word = 32'h1c1c2800;
            9'd52 : img_word = 32'h4c042500;
            9'd53 : img_word = 32'h280c0008;
            9'd54 : img_word = 32'h34000000;
            9'd55 : img_word = 32'h38000000;
            9'd56 : img_word = 32'h1c1e2800;
            9'd57 : img_word = 32'h4c03b500;
            9'd58 : img_word = 32'h4c03d000;
            9'd59 : img_word = 32'h500c3600;
            9'd60 : img_word = 32'h4c042000;
            9'd61 : img_word = 32'h181fff00;
            9'd62 : img_word = 32'h181fff00;
            9'd63 : img_word = 32'h28000000;
            9'd64 : img_word = 32'h3c001e00;
            9'd65 : img_word = 32'h54000800;
            9'd66 : img_word = 32'h28000000;
            9'd67 : img_word = 32'h54000800;
            9'd68 : img_word = 32'h4c046600;
            9'd69 : img_word = 32'h4c044000;
            9'd70 : img_word = 32'h30040000;
            9'd71 : img_word = 32'h5404c000;
            9'd72 : img_word = 32'h28000000;
            9'd73 : img_word = 32'h2c000000;
            9'd74 : img_word = 32'h5c000000;
            9'd75 : img_word = 32'h4c009000;
            9'd76 : img_word = 32'h28020010;
            9'd77 : img_word = 32'h44045f00;
            9'd78 : img_word = 32'h4c054300;
            9'd79 : img_word = 32'h00000000;
            9'd80 : img_word = 32'h180be800;
            9'd81 : img_word = 32'h00100000;
            9'd82 : img_word = 32'h1801bc00;
            9'd83 : img_word = 32'h4c058000;
            9'd84 : img_word = 32'h00000000;
            9'd85 : img_word = 32'h18012a00;
            9'd86 : img_word = 32'h00100000;
            9'd87 : img_word = 32'h180c7b00;
            9'd88 : img_word = 32'h50024d00;
            9'd89 : img_word = 32'h54000800;
            9'd90 : img_word = 32'h5405e000;
            9'd91 : img_word = 32'h2c040000;
            9'd92 : img_word = 32'h5c000000;
            9'd93 : img_word = 32'h4c009000;
            9'd94 : img_word = 32'h28020010;
            9'd95 : img_word = 32'h28040000;
            9'd96 : img_word = 32'h28080100;
            9'd97 : img_word = 32'h2800000c;
            9'd98 : img_word = 32'h3c001e00;
            9'd99 : img_word = 32'h00000000;
            9'd100 : img_word = 32'h18012a00;
            9'd101 : img_word = 32'h00100000;
            9'd102 : img_word = 32'h1801c300;
            9'd103 : img_word = 32'h08060000;
            9'd104 : img_word = 32'h44066100;
            9'd105 : img_word = 32'h44045f00;
            9'd106 : img_word = 32'h4807e000;
            9'd107 : img_word = 32'h4c06e200;
            9'd108 : img_word = 32'h40044880;
            9'd109 : img_word = 32'h4c06f000;
            9'd110 : img_word = 32'h18000100;
            9'd111 : img_word = 32'h180ab200;
            9'd112 : img_word = 32'h50026300;
            9'd113 : img_word = 32'h54000800;
            9'd114 : img_word = 32'h5402d000;
            9'd115 : img_word = 32'h4801e000;
            9'd116 : img_word = 32'h4c079100;
            9'd117 : img_word = 32'h28000000;
            9'd118 : img_word = 32'h2c000000;
            9'd119 : img_word = 32'h5c020000;
            9'd120 : img_word = 32'h4c009000;
            9'd121 : img_word = 32'h28040198;
            9'd122 : img_word = 32'h5404c000;
            9'd123 : img_word = 32'h2804017c;
            9'd124 : img_word = 32'h5404c000;
            9'd125 : img_word = 32'h280c0010;
            9'd126 : img_word = 32'h3c0cde00;
            9'd127 : img_word = 32'h5405e000;
            9'd128 : img_word = 32'h2c040000;
            9'd129 : img_word = 32'h500c7f00;
            9'd130 : img_word = 32'h5c000000;
            9'd131 : img_word = 32'h4c009000;
            default: img_word = 32'h00000000;
        endcase
    endfunction


    function [7:0] img_byte(input [8:0] w, input [1:0] s);
        reg [31:0] word;
        begin
            word = img_word(w);
            img_byte = (s == 2'd0) ? word[31:24] :
                       (s == 2'd1) ? word[23:16] :
                       (s == 2'd2) ? word[15:8] : word[7:0];
        end
    endfunction

    // TRANSFER command payload bytes: 00 01 | 00 02 | 00 A5 | 00 3C
    function [7:0] xf_byte(input [2:0] i);
        xf_byte = (i == 3'd0) ? 8'h00 : (i == 3'd1) ? 8'h01 :
                  (i == 3'd2) ? 8'h00 : (i == 3'd3) ? 8'h02 :
                  (i == 3'd4) ? 8'h00 : (i == 3'd5) ? 8'hA5 :
                  (i == 3'd6) ? 8'h00 : 8'h3C;
    endfunction

    // USB descriptor preload: exact 70 halfwords from
    // firmware/tests/test_usb_stack.py PRELOAD, fed via WR_RXFIFO.
    function [15:0] usb_preload_word(input [6:0] i);
        case (i)
            7'd0: usb_preload_word = 16'h0112;
            7'd1: usb_preload_word = 16'h0110;
            7'd2: usb_preload_word = 16'h0000;
            7'd3: usb_preload_word = 16'h0800;
            7'd4: usb_preload_word = 16'h1209;
            7'd5: usb_preload_word = 16'h0001;
            7'd6: usb_preload_word = 16'h0100;
            7'd7: usb_preload_word = 16'h0100;
            7'd8: usb_preload_word = 16'h0100;
            7'd9: usb_preload_word = 16'h0000;
            7'd10: usb_preload_word = 16'h0000;
            7'd11: usb_preload_word = 16'h0000;
            7'd12: usb_preload_word = 16'h0000;
            7'd13: usb_preload_word = 16'h0000;
            7'd14: usb_preload_word = 16'h0000;
            7'd15: usb_preload_word = 16'h0000;
            7'd16: usb_preload_word = 16'h0209;
            7'd17: usb_preload_word = 16'h0012;
            7'd18: usb_preload_word = 16'h0101;
            7'd19: usb_preload_word = 16'h8000;
            7'd20: usb_preload_word = 16'h0932;
            7'd21: usb_preload_word = 16'h0004;
            7'd22: usb_preload_word = 16'h0000;
            7'd23: usb_preload_word = 16'h00ff;
            7'd24: usb_preload_word = 16'h0000;
            7'd25: usb_preload_word = 16'h0000;
            7'd26: usb_preload_word = 16'h0000;
            7'd27: usb_preload_word = 16'h0000;
            7'd28: usb_preload_word = 16'h0000;
            7'd29: usb_preload_word = 16'h0000;
            7'd30: usb_preload_word = 16'h0000;
            7'd31: usb_preload_word = 16'h0000;
            7'd32: usb_preload_word = 16'h0304;
            7'd33: usb_preload_word = 16'h0409;
            7'd34: usb_preload_word = 16'h0000;
            7'd35: usb_preload_word = 16'h0000;
            7'd36: usb_preload_word = 16'h030e;
            7'd37: usb_preload_word = 16'h0054;
            7'd38: usb_preload_word = 16'h0061;
            7'd39: usb_preload_word = 16'h0072;
            7'd40: usb_preload_word = 16'h0061;
            7'd41: usb_preload_word = 16'h006e;
            7'd42: usb_preload_word = 16'h0067;
            7'd43: usb_preload_word = 16'h0000;
            7'd44: usb_preload_word = 16'h0000;
            7'd45: usb_preload_word = 16'h0000;
            7'd46: usb_preload_word = 16'h0000;
            7'd47: usb_preload_word = 16'h0000;
            7'd48: usb_preload_word = 16'h0100;
            7'd49: usb_preload_word = 16'h1200;
            7'd50: usb_preload_word = 16'h0200;
            7'd51: usb_preload_word = 16'h1210;
            7'd52: usb_preload_word = 16'h0300;
            7'd53: usb_preload_word = 16'h0420;
            7'd54: usb_preload_word = 16'h0301;
            7'd55: usb_preload_word = 16'h0e24;
            7'd56: usb_preload_word = 16'h0000;
            7'd57: usb_preload_word = 16'h0000;
            7'd58: usb_preload_word = 16'h0001;
            7'd59: usb_preload_word = 16'h0005;
            7'd60: usb_preload_word = 16'h0006;
            7'd61: usb_preload_word = 16'h0002;
            7'd62: usb_preload_word = 16'h0007;
            7'd63: usb_preload_word = 16'h0001;
            7'd64: usb_preload_word = 16'h0009;
            7'd65: usb_preload_word = 16'h0004;
            7'd66: usb_preload_word = 16'h000a;
            7'd67: usb_preload_word = 16'h0003;
            7'd68: usb_preload_word = 16'h0000;
            7'd69: usb_preload_word = 16'h0000;
            default: usb_preload_word = 16'h0000;
        endcase
    endfunction
    // ---------------- FSM states ----------------
    localparam [7:0]
        S_IDLE   = 8'h00,
        T_RST    = 8'h01, T_RSTREL = 8'h02, T_CHKIDLE = 8'h03,
        T_SYNC   = 8'h04,
        T_ST_TX  = 8'h05, T_ST_AK = 8'h06, T_ST_RX = 8'h07,
        T_LD_TX  = 8'h08, T_LD_AK = 8'h09,
        T_VF_TX  = 8'h0A, T_VF_AK = 8'h0B, T_VF_RX = 8'h0C,
        T_RS1    = 8'h0D,
        T_RS2    = 8'h0E,   // 0x00 resync before GO (GENERIC_MODE)
        T_GO_TX  = 8'h10, T_GO_AK = 8'h11, T_GO_W = 8'h12,
        T_ST2_TX = 8'h13, T_ST2_AK = 8'h14, T_ST2_RX = 8'h15,
        T_DR1_TX = 8'h16, T_DR1_AK = 8'h17, T_DR1_CNT = 8'h18, T_DR1_RX = 8'h19,
        T_HLT_TX = 8'h1A, T_HLT_AK = 8'h1B, T_HLT_W = 8'h1C,
        T_ST3_TX = 8'h1D, T_ST3_AK = 8'h1E, T_ST3_RX = 8'h1F,
        T_DR2_TX = 8'h20, T_DR2_AK = 8'h21, T_DR2_CNT = 8'h22, T_DR2_RX = 8'h23,
        T_XF_TX  = 8'h24, T_XF_AK = 8'h25,
        T_GO2_TX = 8'h26, T_GO2_AK = 8'h27, T_REC_W = 8'h28, T_REC_AN = 8'h29,
        T_TXF_TX = 8'h2B, T_TXF_AK = 8'h2C, T_TXF_CNT = 8'h2D,
        T_TXF_RX = 8'h2E, T_TXF_EVAL = 8'h2F,
        T_OK     = 8'h30,
        T_DG_TX  = 8'h31, T_DG_AK = 8'h32, T_DG_CNT = 8'h33,
        T_DG_RX  = 8'h34, T_DG_DONE = 8'h35,
        T_USB_PRE_TX = 8'h36, T_USB_PRE_AK = 8'h37,
        T_USB_PEER_START = 8'h38, T_USB_PEER_WAIT = 8'h39,
        T_USB_IDLE_WAIT = 8'h3A, T_USB_SYNC = 8'h3B,
        T_USB_HLT_TX = 8'h3C, T_USB_HLT_AK = 8'h3D,
        T_OB_RT_TX = 8'h40, T_OB_RT_AK = 8'h41, T_OB_RT_CNT = 8'h42,
        T_OB_RT_RX = 8'h43, T_OB_RT_PTR = 8'h44, T_OB_SYNC = 8'h45,
        T_OB_EVAL  = 8'h46,
        T_PEER_EVAL = 8'h47;  // FABRIC_PEER_MODE result evaluation

    // milestones
    localparam M_TX_IDLE = 0,  // hp_tx idles high after reset
               M_ST_PROG = 1,  // RD_STATUS in PROG == 0x10
               M_LOAD0   = 2,  // LOAD_IMEM chunk0 (60w) ACK
               M_LOAD1   = 3,  // LOAD_IMEM chunk1 (11w) ACK
               M_VF0     = 4,  // VERIFY chunk0 byte-exact
               M_VF1     = 5,  // VERIFY chunk1 byte-exact
               M_GO      = 6,  // GO ACK
               M_RUNNING = 7,  // RD_STATUS: 0x80 set, 0x40 clear
               M_DRAIN1  = 8,  // TX FIFO drained (idle markers)
               M_HALTED  = 9,  // RD_STATUS: 0x40 set, 0x80 clear
               M_DRAIN2  = 10, // TX FIFO pre-drained
               M_XFER    = 11, // WR_RXFIFO TRANSFER command ACK
               M_PULSE   = 12, // CS# pulse captured on pins
               M_SPIOK   = 13, // 16 SCLK edges, MOSI = 0xA5,0x3C
               M_TXFIFO  = 14; // TX FIFO: words in {0,0xFFFF}, 3x 0x0000 found
    // USB_STACK_MODE aliases: bits 10-14 = peer stages A-E;
    // bit 8 = descriptor preload complete instead of TX drain.
    localparam M_USB_A = 10, M_USB_B = 11, M_USB_C = 12,
               M_USB_D = 13, M_USB_E = 14;
    // OBSERVER_MODE aliases: bits 10-14 = trace checks (see header).
    localparam M_OB_PTR = 10, M_OB_MONO = 11, M_OB_SPI = 12,
               M_OB_UART = 13, M_OB_NOINTR = 14;
    // FABRIC_PEER_MODE aliases: bits 10-14 = peer result checks.
    // DHT22: 10 = humidity/temp bytes exact, 11 = checksum byte +
    // ok flag, 12 = magic + final word, 13 = exact word count,
    // 14 = peer frame complete. Quadrature: 10 = net +16,
    // 11 = 48 transitions, 12 = magic, 13 = final + count, 14 = peer.
    localparam M_PEER_A = 10, M_PEER_B = 11, M_PEER_C = 12,
               M_PEER_D = 13, M_PEER_E = 14;
    // Expected firmware result words in FABRIC_PEER_MODE.
    function [15:0] peer_expected(input [3:0] idx);
        begin
`ifdef DHT22_PEER_MODE
  `ifdef DHT22_BAD_CKSUM
            case (idx)
                4'd0: peer_expected = 16'h0001;
                4'd1: peer_expected = 16'h00C4;
                4'd2: peer_expected = 16'h0000;
                4'd3: peer_expected = 16'h00EB;
                4'd4: peer_expected = 16'h00B1;
                4'd5: peer_expected = 16'h0000;  // checksum NOT ok
                4'd6: peer_expected = 16'h4448;
                4'd7: peer_expected = 16'h4449;
                default: peer_expected = 16'hFFFF;
            endcase
  `else
            case (idx)
                4'd0: peer_expected = 16'h0001;
                4'd1: peer_expected = 16'h00C4;
                4'd2: peer_expected = 16'h0000;
                4'd3: peer_expected = 16'h00EB;
                4'd4: peer_expected = 16'h00B0;
                4'd5: peer_expected = 16'h0001;  // checksum ok
                4'd6: peer_expected = 16'h4448;
                4'd7: peer_expected = 16'h4449;
                default: peer_expected = 16'hFFFF;
            endcase
  `endif
`elsif QUADRATURE_PEER_MODE
            case (idx)
                4'd0: peer_expected = 16'd16;    // net count
                4'd1: peer_expected = 16'd48;    // transitions
                4'd2: peer_expected = 16'h5144;
                4'd3: peer_expected = 16'h5145;
                default: peer_expected = 16'hFFFF;
            endcase
`else
            peer_expected = 16'hFFFF;
`endif
        end
    endfunction
`ifdef DHT22_PEER_MODE
    localparam [3:0] PEER_WORDS = 4'd8;
`else
    localparam [3:0] PEER_WORDS = 4'd4;
`endif

    reg [7:0] st_r;
    assign st = st_r;
    assign phase_reset = (st_r == T_RST);

    reg [7:0]  bcnt;        // byte counter within a TX frame
    reg [8:0]  dcnt;        // VERIFY data-byte counter
    reg [17:0] tcnt;        // wait / RX timeout counter
    reg        fault_lat;   // inject_fault latched at run start

    reg [8:0] ld_base, ld_n;   // LOAD chunk descriptor (9-bit: IMEM-512)
    reg [8:0] vf_base, vf_n;   // VERIFY chunk descriptor (9-bit: IMEM-512)
    reg [7:0] dr_n;            // drain count
    reg [11:0] hlt_retry;       // HALT status poll retries (long demos)
    reg [6:0]  usb_pre_base;
    reg [4:0]  usb_pre_n;
    reg [21:0] usb_wait_cnt;
    reg        peer_pass_lat;
    reg [7:0]  peer_fail_lat;
    wire [15:0] usb_pre_word =
        usb_preload_word(usb_pre_base + {1'b0, bcnt[7:1]} - 7'd1);
    // OBSERVER_MODE capture/check registers
    reg [2:0]  obs_tx_cnt;
    reg [15:0] obs_delta_a, obs_delta_b, obs_ptr_spi, obs_ptr_fin;
    reg        obs_magic_ok;
    reg [7:0]  ob_start, ob_ret, ob_entries, ob_rises, ob_uart_edges;
    reg [2:0]  ob_bidx;
    reg [8:0]  ob_byte_cnt;
    reg [31:0] ob_ts, ob_prev_ts, ob_first_ts, ob_last_ts;
    reg [7:0]  ob_prev_pins;
    reg [15:0] ob_mosi;
    reg        ob_mono_ok, ob_cs_fall, ob_spi_done, ob_spi_entries_ok;
    // FABRIC_PEER_MODE result capture/check registers
    reg [3:0]  peer_tx_cnt;
    reg [5:0]  peer_word_ok;    // per-word exact-match flags (first 6)
    reg        peer_magic_ok, peer_final_ok, peer_extra;
    reg [15:0] peer_w0, peer_w1;
    reg [7:0] txf_n, rxc;      // TXFIFO count / received bytes
    reg [7:0] w_hi;            // TXFIFO word high byte
    reg       byte_odd;
    reg [7:0] txf_zeros, zero_run;
    reg       three_zero, txf_bad;

    // pin recorder
    reg       rec_run;
    reg       rec_saw_low;
    reg       rec_sclk_prev, rec_sclk_valid;
    reg [7:0] rec_edge_cnt;
    reg [15:0] rec_mosi;
    reg [17:0] rec_tcnt;
    reg       rec_pulse_done, rec_timeout;

    // ---------------- signature fold ----------------
    function [31:0] sig_fold(input [31:0] s, input [7:0] b);
        sig_fold = (s << 1) ^ {24'b0, b} ^ (s[31] ? 32'h04C11DB7 : 32'b0);
    endfunction

    // ---------------- TX byte mux ----------------
    wire [7:0] ld_pcnt = bcnt - 8'd4;
    reg [7:0] txb;
    always @(*) begin
        case (st_r)
            T_SYNC, T_RS1, T_RS2, T_USB_SYNC:
                txb = 8'h00;
            T_ST_TX, T_ST2_TX, T_ST3_TX:
                txb = (bcnt == 8'd0) ? 8'h08 : 8'h00;
            T_LD_TX:
                txb = (bcnt == 8'd0) ? 8'h01 :
                      (bcnt == 8'd1) ? (8'd2 + (ld_n[7:0] << 2)) :
                      (bcnt == 8'd2) ? {7'b0, ld_base[8]} :
                      (bcnt == 8'd3) ? ld_base[7:0] :
                      img_byte(ld_base + {3'b0, ld_pcnt[7:2]}, ld_pcnt[1:0]);
            T_VF_TX:
                txb = (bcnt == 8'd0) ? 8'h02 :
                      (bcnt == 8'd1) ? 8'h03 :
                      (bcnt == 8'd2) ? {7'b0, vf_base[8]} :
                      (bcnt == 8'd3) ? vf_base[7:0] : vf_n[7:0];
            T_GO_TX, T_GO2_TX:
                txb = (bcnt == 8'd0) ? 8'h09 : 8'h00;
            T_DR1_TX, T_DR2_TX, T_TXF_TX, T_DG_TX:
                txb = (bcnt == 8'd0) ? 8'h06 :
                      (bcnt == 8'd1) ? 8'h01 : 8'h20;
            T_HLT_TX:
                txb = (bcnt == 8'd0) ? 8'h05 :
                      (bcnt == 8'd1) ? 8'h02 :
                      (bcnt == 8'd2) ? 8'h00 : 8'hFF;
            T_XF_TX:
                txb = (bcnt == 8'd0) ? 8'h05 :
                      (bcnt == 8'd1) ? 8'h08 : xf_byte(bcnt[2:0] - 3'd2);
            T_USB_PRE_TX:
                txb = (bcnt == 8'd0) ? 8'h05 :
                      (bcnt == 8'd1) ? {3'b0, usb_pre_n, 1'b0} :
                      bcnt[0] ? usb_pre_word[7:0] : usb_pre_word[15:8];
            T_USB_HLT_TX:
                txb = (bcnt == 8'd0) ? 8'h05 :
                      (bcnt == 8'd1) ? 8'h02 : 8'h00;
            T_OB_RT_TX:
                txb = (bcnt == 8'd0) ? 8'h07 :
                      (bcnt == 8'd1) ? 8'h02 :
                      (bcnt == 8'd2) ? ob_start :
                      ((obs_ptr_fin[7:0] - ob_start) > 8'd16) ? 8'd16
                          : (obs_ptr_fin[7:0] - ob_start);
            T_OB_SYNC:
                txb = 8'h00;
            default:
                txb = 8'h00;
        endcase
    end

    // ---------------- TX frame length mux ----------------
    reg [7:0] tx_last;
    always @(*) begin
        case (st_r)
            T_SYNC, T_RS1, T_RS2, T_USB_SYNC:
                tx_last = 8'd0;                        // 1 byte
            T_VF_TX:
                tx_last = 8'd4;                        // 5 bytes
            T_HLT_TX:
                tx_last = 8'd3;                        // 4 bytes
            T_XF_TX:
                tx_last = 8'd9;
            T_USB_PRE_TX:
                tx_last = 8'd1 + {3'b0, usb_pre_n, 1'b0};
            T_USB_HLT_TX:
                tx_last = 8'd3;                        // 10 bytes
            T_OB_RT_TX:
                tx_last = 8'd3;                        // 4 bytes
            T_OB_SYNC:
                tx_last = 8'd0;                        // 1 byte
            T_LD_TX:
                tx_last = 8'd3 + (ld_n[7:0] << 2);    // 4 + 4n bytes (n<=60 -> <=243)
            T_DR1_TX, T_DR2_TX, T_TXF_TX, T_DG_TX:
                tx_last = 8'd2;                        // 3 bytes: 06 01 20
            default:
                tx_last = 8'd1;                        // 2 bytes: ST / GO
        endcase
    end

    // ---------------- UART TX engine (verbatim from emu_loader) ----------------
    reg [9:0] tx_shr;
    reg [6:0] tx_ccnt;
    reg [3:0] tx_bidx;
    reg       tx_busy;
    reg       tx_done;       // 1-cycle pulse
    reg       tx_launched;
    reg [7:0] tx_byte;
    reg       tx_start;      // 1-cycle pulse from FSM
    assign tx_busy_o = tx_busy;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_shr <= 10'h3FF; tx_ccnt <= 7'd0; tx_bidx <= 4'd0;
            tx_busy <= 1'b0; tx_done <= 1'b0; tx_launched <= 1'b0;
            hp_rx <= 1'b1;
        end else begin
            tx_done <= 1'b0;
            if (tx_start && !tx_busy) begin
                tx_shr <= {1'b1, tx_byte, 1'b0};  // stop, d7..d0, start
                tx_bidx <= 4'd0; tx_ccnt <= 7'd0; tx_busy <= 1'b1;
                tx_launched <= 1'b1;
            end else if (tx_busy) begin
                if (tx_ccnt == T - 1) begin
                    tx_ccnt <= 7'd0;
                    if (tx_bidx == 4'd9) begin
                        tx_busy <= 1'b0; tx_done <= 1'b1; tx_launched <= 1'b0;
                    end else begin
                        tx_bidx <= tx_bidx + 4'd1;
                        tx_shr <= {1'b1, tx_shr[9:1]};
                    end
                end else tx_ccnt <= tx_ccnt + 7'd1;
            end
            hp_rx <= tx_busy ? tx_shr[0] : 1'b1;
        end
    end

    // ---------------- UART RX monitor (verbatim from emu_loader) ----------------
    reg        hp_tx_d;
    reg        rx_active;
    reg [15:0] rx_ccnt;
    reg [2:0]  rx_bidx;
    reg [7:0]  rx_shr;
    reg [7:0]  rx_byte;
    reg        rx_valid;      // 1-cycle pulse
    assign rx_valid_o = rx_valid;
    wire [15:0] obs_tx_word = {w_hi, rx_byte};  // OBSERVER_MODE drain capture

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hp_tx_d <= 1'b1; rx_active <= 1'b0; rx_ccnt <= 16'd0;
            rx_bidx <= 3'd0; rx_shr <= 8'd0; rx_byte <= 8'd0; rx_valid <= 1'b0;
        end else begin
            hp_tx_d <= hp_tx;
            rx_valid <= 1'b0;
            if (!rx_active) begin
                if (hp_tx_d && !hp_tx) begin  // falling edge
                    rx_active <= 1'b1; rx_ccnt <= 16'd0; rx_bidx <= 3'd0;
                end
            end else begin
                if (rx_ccnt == (rx_bidx == 3'd0 ? 16'd149 : 16'd99)) begin
                    rx_ccnt <= 16'd0;
                    rx_shr[rx_bidx] <= hp_tx;
                    if (rx_bidx == 3'd7) begin
                        rx_active <= 1'b0;
                        rx_byte <= {hp_tx, rx_shr[6:0]};
                        rx_valid <= 1'b1;
                    end else rx_bidx <= rx_bidx + 3'd1;
                end else rx_ccnt <= rx_ccnt + 16'd1;
            end
        end
    end

    // ---------------- start edge detect ----------------
    reg start_d;
    wire start_re = start_test && !start_d;

    task do_fail(input [7:0] code);
        begin
            fail_code <= code;
            rec_run <= 1'b0;
            done <= 1'b1;
        end
    endtask

    // generic TX-frame driver: send tx_last+1 bytes from the txb mux
    task tx_step(input [7:0] nxt);
        begin
            tx_byte <= txb;
            if (!tx_busy && !tx_launched && !tx_done) tx_start <= 1'b1;
            if (tx_done) begin
                if (bcnt == tx_last) begin
                    bcnt <= 8'd0; tcnt <= 18'd0; st_r <= nxt;
                end else bcnt <= bcnt + 8'd1;
            end
        end
    endtask

    // generic ACK wait
    task rx_ack(input [7:0] nxt, input [7:0] code);
        begin
            tcnt <= tcnt + 18'd1;
            if (rx_valid) begin
                tcnt <= 18'd0;
                if (rx_byte == 8'hA5) st_r <= nxt;
                else do_fail(code);
            end else if (tcnt == RX_TIMEOUT) do_fail(code);
        end
    endtask

    // ---------------- main FSM ----------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st_r <= S_IDLE; bcnt <= 8'd0; tcnt <= 18'd0; dcnt <= 9'd0;
            milestones <= 16'd0; fail_code <= 8'd0;
            tt_pass <= 1'b0; done <= 1'b0;
            signature <= 32'd0; fault_lat <= 1'b0;
            dbg0 <= 32'd0; dbg1 <= 32'd0; dbg2 <= 32'd0;
            tx_byte <= 8'd0; tx_start <= 1'b0;
            peer_start <= 1'b0;
            usb_pre_base <= 7'd0; usb_pre_n <= 5'd0;
            usb_wait_cnt <= 22'd0;
            peer_pass_lat <= 1'b0; peer_fail_lat <= 8'd0;
            obs_tx_cnt <= 3'd0; obs_delta_a <= 16'd0; obs_delta_b <= 16'd0;
            obs_ptr_spi <= 16'd0; obs_ptr_fin <= 16'd0; obs_magic_ok <= 1'b0;
            ob_start <= 8'd0; ob_ret <= 8'd0; ob_entries <= 8'd0;
            ob_rises <= 8'd0; ob_uart_edges <= 8'd0; ob_bidx <= 3'd0;
            ob_byte_cnt <= 9'd0; ob_ts <= 32'd0; ob_prev_ts <= 32'd0;
            ob_first_ts <= 32'd0; ob_last_ts <= 32'd0;
            ob_prev_pins <= 8'h21; ob_mosi <= 16'd0;
            ob_mono_ok <= 1'b1; ob_cs_fall <= 1'b0; ob_spi_done <= 1'b0;
            ob_spi_entries_ok <= 1'b0;
            peer_tx_cnt <= 4'd0; peer_word_ok <= 6'd0;
            peer_magic_ok <= 1'b0; peer_final_ok <= 1'b0;
            peer_extra <= 1'b0; peer_w0 <= 16'd0; peer_w1 <= 16'd0;
            start_d <= 1'b0;
            ld_base <= 9'd0; ld_n <= 9'd0; vf_base <= 9'd0; vf_n <= 9'd0;
            dr_n <= 8'd0; txf_n <= 8'd0; rxc <= 8'd0; hlt_retry <= 12'd0;
            w_hi <= 8'd0; byte_odd <= 1'b0;
            txf_zeros <= 8'd0; zero_run <= 8'd0;
            three_zero <= 1'b0; txf_bad <= 1'b0;
            rec_run <= 1'b0; rec_saw_low <= 1'b0;
            rec_sclk_prev <= 1'b0; rec_sclk_valid <= 1'b0;
            rec_edge_cnt <= 8'd0; rec_mosi <= 16'd0;
            rec_tcnt <= 18'd0; rec_pulse_done <= 1'b0; rec_timeout <= 1'b0;
        end else begin
            tx_start <= 1'b0;
            peer_start <= 1'b0;
            start_d <= start_test;
            if (rx_valid && !done) signature <= sig_fold(signature, rx_byte);

            // ---- pin recorder: samples uio while rec_run ----
            if (rec_run && !done) begin
                rec_tcnt <= rec_tcnt + 18'd1;
                if (uio_oe[5]) begin
                    if (!uio_out[5]) begin
                        rec_saw_low <= 1'b1;
                        if (rec_sclk_valid && !rec_sclk_prev && uio_out[2]) begin
                            rec_edge_cnt <= rec_edge_cnt + 8'd1;
                            rec_mosi <= {rec_mosi[14:0], uio_out[3]};
                        end
                        rec_sclk_prev <= uio_out[2];
                        rec_sclk_valid <= 1'b1;
                    end else if (rec_saw_low) begin
                        rec_run <= 1'b0;
                        rec_pulse_done <= 1'b1;
                    end
                end
                if (rec_tcnt == REC_TIMEOUT) begin
                    rec_run <= 1'b0;
                    rec_timeout <= 1'b1;
                end
            end

            if (done) begin
                if (!start_test) begin
                    st_r <= S_IDLE; done <= 1'b0;  // re-arm
                end
                // else hold results
            end else begin
                case (st_r)
                // ============ IDLE ============
                S_IDLE: begin
                    if (start_re) begin
                        milestones <= 16'd0; fail_code <= 8'd0;
                        tt_pass <= 1'b0; done <= 1'b0;
                        signature <= 32'd0; fault_lat <= inject_fault;
                        dbg0 <= 32'd0; dbg1 <= 32'd0; dbg2 <= 32'd0;
                        bcnt <= 8'd0; tcnt <= 18'd0; dcnt <= 9'd0;
                        hlt_retry <= 12'd0;
                        usb_pre_base <= 7'd0; usb_pre_n <= 5'd0;
                        usb_wait_cnt <= 22'd0;
                        peer_pass_lat <= 1'b0; peer_fail_lat <= 8'd0;
                        obs_tx_cnt <= 3'd0; obs_magic_ok <= 1'b0;
                        ob_start <= 8'd0; ob_entries <= 8'd0;
                        ob_rises <= 8'd0; ob_uart_edges <= 8'd0;
                        ob_prev_pins <= 8'h21; ob_mosi <= 16'd0;
                        ob_mono_ok <= 1'b1; ob_cs_fall <= 1'b0;
                        ob_spi_done <= 1'b0; ob_spi_entries_ok <= 1'b0;
                        peer_tx_cnt <= 4'd0; peer_word_ok <= 6'd0;
                        peer_magic_ok <= 1'b0; peer_final_ok <= 1'b0;
                        peer_extra <= 1'b0;
                        peer_w0 <= 16'd0; peer_w1 <= 16'd0;
                        rec_run <= 1'b0; rec_pulse_done <= 1'b0; rec_timeout <= 1'b0;
                        st_r <= T_RST;
                    end
                end
                // ============ reset, hp_tx idle check ============
                T_RST: begin
                    tcnt <= tcnt + 18'd1;
                    if (tcnt == 18'd20) begin tcnt <= 18'd0; st_r <= T_RSTREL; end
                end
                T_RSTREL: begin
                    tcnt <= tcnt + 18'd1;
                    if (tcnt == 18'd10) begin tcnt <= 18'd0; st_r <= T_CHKIDLE; end
                end
                T_CHKIDLE: begin
                    tcnt <= tcnt + 18'd1;
                    if (tcnt == 18'd5) begin
                        tcnt <= 18'd0;
                        if (hp_tx) begin
                            milestones[M_TX_IDLE] <= 1'b1;
                            st_r <= T_SYNC;
                        end else do_fail(8'h01);
                    end
                end
                // ============ autobaud sync + RD_STATUS in PROG ============
                T_SYNC:  tx_step(T_ST_TX);
                T_ST_TX: tx_step(T_ST_AK);
                T_ST_AK: rx_ack(T_ST_RX, 8'h02);
                T_ST_RX: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        dbg0[7:0] <= rx_byte;
                        if (rx_byte == 8'h10) begin
                            milestones[M_ST_PROG] <= 1'b1;
                            ld_base <= 9'd0;
`ifdef GENERIC_MODE
                            ld_n <= (IMG_WORDS > 9'd60) ? 9'd60 : IMG_WORDS;
`else
                            ld_n <= 9'd60;
`endif
                            st_r <= T_LD_TX;
                        end else do_fail(8'h03);
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h03);
                end
                // ============ LOAD_IMEM, chunked frames (60w + tail) ============
                T_LD_TX: tx_step(T_LD_AK);
                T_LD_AK: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rx_byte == 8'hA5) begin
`ifdef GENERIC_MODE
                            // N-chunk LOAD: 60-word chunks + tail chunk.
                            // ld_base/ld_n still hold the just-ACKed chunk.
                            if (ld_base == 9'd0)
                                milestones[M_LOAD0] <= 1'b1;
                            if (ld_base + ld_n >= IMG_WORDS) begin
                                // final chunk loaded
                                milestones[M_LOAD1] <= 1'b1;
                                vf_base <= 9'd0;
                                vf_n <= (IMG_WORDS > 9'd60) ? 9'd60 : IMG_WORDS;
                                dcnt <= 9'd0;
                                st_r <= T_VF_TX;
                            end else begin
                                ld_n <= ((IMG_WORDS - (ld_base + ld_n)) > 9'd60)
                                        ? 9'd60 : (IMG_WORDS - (ld_base + ld_n));
                                ld_base <= ld_base + ld_n;
                                st_r <= T_LD_TX;
                            end
`else
                            if (ld_base == 9'd0) begin
                                milestones[M_LOAD0] <= 1'b1;
                                ld_base <= 9'd60; ld_n <= 9'd11;
                                st_r <= T_LD_TX;
                            end else begin
                                milestones[M_LOAD1] <= 1'b1;
                                vf_base <= 9'd0; vf_n <= 9'd60; dcnt <= 9'd0;
                                st_r <= T_VF_TX;
                            end
`endif
                        end else do_fail(ld_base == 9'd0 ? 8'h04 : 8'h05);
                    end else if (tcnt == RX_TIMEOUT) do_fail(ld_base == 9'd0 ? 8'h04 : 8'h05);
                end
                // ============ VERIFY_IMEM, byte-exact ============
                T_VF_TX: tx_step(T_VF_AK);
                T_VF_AK: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rx_byte == 8'hA5) begin
                            dcnt <= 9'd0;
                            st_r <= T_VF_RX;
                        end else do_fail(vf_base == 9'd0 ? 8'h06 : 8'h08);
                    end else if (tcnt == RX_TIMEOUT) do_fail(vf_base == 9'd0 ? 8'h06 : 8'h08);
                end
                T_VF_RX: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rx_byte != img_byte(vf_base + {2'b0, dcnt[8:2]}, dcnt[1:0]))
                            do_fail(vf_base == 9'd0 ? 8'h07 : 8'h09);
                        else if ((dcnt + 9'd1) == ({1'b0, vf_n} << 2)) begin
                            dcnt <= 9'd0;
`ifdef GENERIC_MODE
                            if (vf_base == 9'd0)
                                milestones[M_VF0] <= 1'b1;
                            if (vf_base + vf_n >= IMG_WORDS) begin
                                // final chunk verified byte-exact
                                milestones[M_VF1] <= 1'b1;
                                // 0x00 resync before GO only if the final reply
                                // was long enough (>65535 clocks) to re-arm the
                                // host autobaud; otherwise 0x00 is a NOP command
                                // that would eat the GO byte as its length.
                                // vf_n*4000 > 65535  <=>  vf_n > 16
                                st_r <= (vf_n > 9'd16) ? T_RS2 : T_GO_TX;
                            end else begin
                                // mandatory 0x00 resync between VERIFY chunks:
                                // each long reply idles the chip RX line
                                vf_n <= ((IMG_WORDS - (vf_base + vf_n)) > 9'd60)
                                        ? 9'd60 : (IMG_WORDS - (vf_base + vf_n));
                                vf_base <= vf_base + vf_n;
                                st_r <= T_RS1;
                            end
`else
                            if (vf_base == 9'd0) begin
                                milestones[M_VF0] <= 1'b1;
                                // mandatory 0x00 resync: the 240-byte reply
                                // idles the chip RX line >65535 clocks
                                vf_base <= 9'd60; vf_n <= 9'd11;
                                st_r <= T_RS1;
                            end else begin
                                milestones[M_VF1] <= 1'b1;
                                st_r <= T_GO_TX;
                            end
`endif
                        end else dcnt <= dcnt + 9'd1;
                    end else if (tcnt == RX_TIMEOUT) do_fail(vf_base == 9'd0 ? 8'h07 : 8'h09);
                end
                T_RS1:    tx_step(T_VF_TX);   // 0x00 resync between VERIFY chunks
                T_RS2:    tx_step(T_GO_TX);   // 0x00 resync before GO (GENERIC_MODE)
                // ============ GO, expect PE_RUNNING ============
                T_GO_TX: tx_step(T_GO_AK);
                T_GO_AK: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rx_byte == 8'hA5) begin
                            milestones[M_GO] <= 1'b1;
                            st_r <= T_GO_W;
                        end else do_fail(8'h0A);
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h0A);
                end
                T_GO_W: begin
                    tcnt <= tcnt + 18'd1;
                    if (tcnt == 18'd50) begin tcnt <= 18'd0; st_r <= T_ST2_TX; end
                end
                T_ST2_TX: tx_step(T_ST2_AK);
                T_ST2_AK: rx_ack(T_ST2_RX, 8'h0B);
                T_ST2_RX: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        dbg0[15:8] <= rx_byte;
                        if ((rx_byte & 8'h80) && !(rx_byte & 8'h40)) begin
                            milestones[M_RUNNING] <= 1'b1;
`ifdef USB_STACK_MODE
                            usb_pre_base <= 7'd0;
                            usb_pre_n <= 5'd16;
                            st_r <= T_USB_PRE_TX;
`else
                            st_r <= T_DR1_TX;
`endif
                        end else do_fail(8'h0B);
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h0B);
                end
                // ============ drain TX FIFO ============
                T_DR1_TX: tx_step(T_DR1_AK);
                T_DR1_AK: rx_ack(T_DR1_CNT, 8'h0C);
                T_DR1_CNT: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rx_byte == 8'd0) begin
                            milestones[M_DRAIN1] <= 1'b1;
                            st_r <= T_HLT_TX;
                        end else begin
                            dr_n <= rx_byte; rxc <= 8'd0; byte_odd <= 1'b0;
                            st_r <= T_DR1_RX;
                        end
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h0C);
                end
                T_DR1_RX: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
`ifdef OBSERVER_MODE
                        if (!byte_odd) begin
                            w_hi <= rx_byte; byte_odd <= 1'b1;
                        end else begin
                            byte_odd <= 1'b0;
                            case (obs_tx_cnt)
                                3'd0: obs_delta_a <= obs_tx_word;
                                3'd1: obs_delta_b <= obs_tx_word;
                                3'd2: obs_ptr_spi <= obs_tx_word;
                                3'd3: obs_ptr_fin <= obs_tx_word;
                                3'd4: obs_magic_ok <=
                                          (obs_tx_word == 16'h0B5E);
                                default: begin end
                            endcase
                            if (obs_tx_cnt < 3'd7)
                                obs_tx_cnt <= obs_tx_cnt + 3'd1;
                        end
`endif
`ifdef FABRIC_PEER_MODE
                        if (!byte_odd) begin
                            w_hi <= rx_byte; byte_odd <= 1'b1;
                        end else begin
                            byte_odd <= 1'b0;
                            if (peer_tx_cnt < 4'd6)
                                peer_word_ok[peer_tx_cnt[2:0]] <=
                                    (obs_tx_word ==
                                     peer_expected(peer_tx_cnt));
                            if (peer_tx_cnt == 4'd0)
                                peer_w0 <= obs_tx_word;
                            if (peer_tx_cnt == 4'd1)
                                peer_w1 <= obs_tx_word;
`ifdef DHT22_PEER_MODE
                            if (peer_tx_cnt == 4'd6)
                                peer_magic_ok <=
                                    (obs_tx_word == 16'h4448);
                            if (peer_tx_cnt == 4'd7)
                                peer_final_ok <=
                                    (obs_tx_word == 16'h4449);
`else
                            if (peer_tx_cnt == 4'd2)
                                peer_magic_ok <=
                                    (obs_tx_word == 16'h5144);
                            if (peer_tx_cnt == 4'd3)
                                peer_final_ok <=
                                    (obs_tx_word == 16'h5145);
`endif
                            if (peer_tx_cnt >= PEER_WORDS)
                                peer_extra <= 1'b1;
                            if (peer_tx_cnt < 4'd15)
                                peer_tx_cnt <= peer_tx_cnt + 4'd1;
                        end
`endif
                        rxc <= rxc + 8'd1;
                        if (rxc + 8'd1 == dr_n) begin
                            milestones[M_DRAIN1] <= 1'b1;
                            st_r <= T_HLT_TX;
                        end
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h0C);
                end
                // ============ HALT via firmware command 0x00FF ============
                T_HLT_TX: tx_step(T_HLT_AK);
                T_HLT_AK: rx_ack(T_HLT_W, 8'h0D);
                T_HLT_W: begin
                    tcnt <= tcnt + 18'd1;
                    if (tcnt == 18'd200) begin tcnt <= 18'd0; st_r <= T_ST3_TX; end
                end
                T_ST3_TX: tx_step(T_ST3_AK);
                T_ST3_AK: begin
                    // Firmware result/ack words may still be draining
                    // from the TX FIFO ahead of the status ack; discard
                    // non-A5 bytes instead of failing (long GENERIC_MODE
                    // demos push after the early drain).
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid && rx_byte == 8'hA5) begin
                        tcnt <= 18'd0; st_r <= T_ST3_RX;
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h0E);
                end
                T_ST3_RX: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        dbg0[23:16] <= rx_byte;
                        // test.py: assert (st & 0x40) and not (st & 0x80).
                        // (0x50 here = HALTED + tx_empty bit4; exact 0x40 is wrong.)
                        // fault_lat inverts to expect RUNNING -> vacuity must fail.
                        if (fault_lat ? ((rx_byte & 8'h80) && !(rx_byte & 8'h40))
                                      : ((rx_byte & 8'h40) && !(rx_byte & 8'h80))) begin
                            milestones[M_HALTED] <= 1'b1;
`ifdef USB_STACK_MODE
                            if (peer_pass_lat &&
                                (milestones[14:10] == 5'b11111)) begin
                                tt_pass <= 1'b1;
                            end else begin
                                fail_code <= (peer_fail_lat != 8'd0) ?
                                             peer_fail_lat : 8'h17;
                            end
                            done <= 1'b1;
                            st_r <= T_OK;
`elsif OBSERVER_MODE
                            // Firmware halted: drain remaining result
                            // words, then dump + check trace SRAM.
                            st_r <= T_DR2_TX;
`elsif FABRIC_PEER_MODE
                            // Firmware halted: drain remaining result
                            // words, then evaluate peer checks.
                            st_r <= T_DR2_TX;
`elsif GENERIC_MODE
                            // Generic protocol proof is complete here:
                            // LOAD + byte-exact VERIFY + GO + RUNNING +
                            // TX drain + HALTED, with the folded signature.
                            // Skip the SPI-specific pin/TXFIFO checks.
                            tt_pass <= 1'b1;
                            done <= 1'b1;
                            st_r <= T_OK;
`else
                            st_r <= T_DR2_TX;
`endif
                        end else if (!fault_lat && hlt_retry < 12'd2000) begin
                            // Long GENERIC_MODE demos still running: poll
                            // again. Keeps host RX active (autobaud
                            // re-arms after >65535 idle clocks, so one
                            // long wait cannot be used instead).
                            hlt_retry <= hlt_retry + 12'd1;
                            st_r <= T_HLT_W;
                        end else begin
                            // DIAG: HALT status mismatch. Drain TX FIFO,
                            // capture first 4 bytes in dbg1, count in
                            // dbg2[31:24], then fail 0xEE.
                            rxc <= 8'd0; txf_n <= 8'd0; dbg1 <= 32'd0;
                            st_r <= T_DG_TX;
                        end
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h0E);
                end
                // ============ USB_STACK_MODE: preload + fabric host ====
                T_USB_PRE_TX: tx_step(T_USB_PRE_AK);
                T_USB_PRE_AK: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rx_byte != 8'hA5) begin
                            do_fail(8'h16);
                        end else if (usb_pre_base + {2'b0, usb_pre_n}
                                     >= 7'd70) begin
                            milestones[M_DRAIN1] <= 1'b1; // preload done
                            st_r <= T_USB_PEER_START;
                        end else begin
                            usb_pre_n <=
                                ((7'd70 - (usb_pre_base +
                                           {2'b0, usb_pre_n})) > 7'd16)
                                ? 5'd16
                                : (7'd70 - (usb_pre_base +
                                            {2'b0, usb_pre_n}));
                            usb_pre_base <= usb_pre_base +
                                            {2'b0, usb_pre_n};
                            st_r <= T_USB_PRE_TX;
                        end
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h16);
                end
                T_USB_PEER_START: begin
                    peer_start <= 1'b1;
                    usb_wait_cnt <= 22'd0;
                    st_r <= T_USB_PEER_WAIT;
                end
                T_USB_PEER_WAIT: begin
                    if (peer_done) begin
                        peer_pass_lat <= peer_pass;
                        peer_fail_lat <= peer_fail_code;
                        milestones[14:10] <= peer_stage_mask;
                        dbg1 <= {2'b0, peer_stage_mask, peer_fail_reason,
                                 peer_tx_packets[6:0],
                                 peer_rx_packets[5:0], peer_fail_code};
                        dbg2 <= peer_signature;
                        signature <= sig_fold(sig_fold(sig_fold(sig_fold(
                            signature, peer_signature[31:24]),
                            peer_signature[23:16]),
                            peer_signature[15:8]),
                            peer_signature[7:0]);
                        usb_wait_cnt <= 22'd0;
                        st_r <= T_USB_IDLE_WAIT;
                    end else if (usb_wait_cnt >= 22'd1000000) begin
                        peer_pass_lat <= 1'b0;
                        peer_fail_lat <= 8'h17;
                        dbg1 <= {2'b0, peer_stage_mask, peer_fail_reason,
                                 peer_tx_packets[6:0],
                                 peer_rx_packets[5:0], 8'h17};
                        dbg2 <= peer_signature;
                        usb_wait_cnt <= 22'd0;
                        st_r <= T_USB_IDLE_WAIT;
                    end else usb_wait_cnt <= usb_wait_cnt + 22'd1;
                end
                T_USB_IDLE_WAIT: begin
                    // >65535 idle clocks re-arm host autobaud after the
                    // long peer run; then resync before the halt frame.
                    if (usb_wait_cnt >= 22'd70000) begin
                        usb_wait_cnt <= 22'd0;
                        st_r <= T_USB_SYNC;
                    end else usb_wait_cnt <= usb_wait_cnt + 22'd1;
                end
                T_USB_SYNC: tx_step(T_USB_HLT_TX);
                T_USB_HLT_TX: tx_step(T_USB_HLT_AK);
                T_USB_HLT_AK: rx_ack(T_HLT_W, 8'h18);
                // ============ pre-drain TX FIFO ============
                T_DR2_TX: tx_step(T_DR2_AK);
                T_DR2_AK: rx_ack(T_DR2_CNT, 8'h0F);
                T_DR2_CNT: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rx_byte == 8'd0) begin
                            milestones[M_DRAIN2] <= 1'b1;
`ifdef OBSERVER_MODE
                            st_r <= T_OB_RT_TX;
`elsif FABRIC_PEER_MODE
                            st_r <= T_PEER_EVAL;
`else
                            st_r <= T_XF_TX;
`endif
                        end else begin
                            dr_n <= rx_byte; rxc <= 8'd0; byte_odd <= 1'b0;
                            st_r <= T_DR2_RX;
                        end
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h0F);
                end
                T_DR2_RX: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
`ifdef OBSERVER_MODE
                        if (!byte_odd) begin
                            w_hi <= rx_byte; byte_odd <= 1'b1;
                        end else begin
                            byte_odd <= 1'b0;
                            case (obs_tx_cnt)
                                3'd0: obs_delta_a <= obs_tx_word;
                                3'd1: obs_delta_b <= obs_tx_word;
                                3'd2: obs_ptr_spi <= obs_tx_word;
                                3'd3: obs_ptr_fin <= obs_tx_word;
                                3'd4: obs_magic_ok <=
                                          (obs_tx_word == 16'h0B5E);
                                default: begin end
                            endcase
                            if (obs_tx_cnt < 3'd7)
                                obs_tx_cnt <= obs_tx_cnt + 3'd1;
                        end
`endif
`ifdef FABRIC_PEER_MODE
                        if (!byte_odd) begin
                            w_hi <= rx_byte; byte_odd <= 1'b1;
                        end else begin
                            byte_odd <= 1'b0;
                            if (peer_tx_cnt < 4'd6)
                                peer_word_ok[peer_tx_cnt[2:0]] <=
                                    (obs_tx_word ==
                                     peer_expected(peer_tx_cnt));
                            if (peer_tx_cnt == 4'd0)
                                peer_w0 <= obs_tx_word;
                            if (peer_tx_cnt == 4'd1)
                                peer_w1 <= obs_tx_word;
`ifdef DHT22_PEER_MODE
                            if (peer_tx_cnt == 4'd6)
                                peer_magic_ok <=
                                    (obs_tx_word == 16'h4448);
                            if (peer_tx_cnt == 4'd7)
                                peer_final_ok <=
                                    (obs_tx_word == 16'h4449);
`else
                            if (peer_tx_cnt == 4'd2)
                                peer_magic_ok <=
                                    (obs_tx_word == 16'h5144);
                            if (peer_tx_cnt == 4'd3)
                                peer_final_ok <=
                                    (obs_tx_word == 16'h5145);
`endif
                            if (peer_tx_cnt >= PEER_WORDS)
                                peer_extra <= 1'b1;
                            if (peer_tx_cnt < 4'd15)
                                peer_tx_cnt <= peer_tx_cnt + 4'd1;
                        end
`endif
                        rxc <= rxc + 8'd1;
                        if (rxc + 8'd1 == dr_n) begin
                            milestones[M_DRAIN2] <= 1'b1;
`ifdef OBSERVER_MODE
                            st_r <= T_OB_RT_TX;
`elsif FABRIC_PEER_MODE
                            st_r <= T_PEER_EVAL;
`else
                            st_r <= T_XF_TX;
`endif
                        end
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h0F);
                end
                // ============ WR_RXFIFO TRANSFER while halted ============
                T_XF_TX: tx_step(T_XF_AK);
                T_XF_AK: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rx_byte == 8'hA5) begin
                            milestones[M_XFER] <= 1'b1;
                            // arm pin recorder BEFORE the GO that wakes the PE
                            rec_run <= 1'b1; rec_saw_low <= 1'b0;
                            rec_sclk_prev <= 1'b0; rec_sclk_valid <= 1'b0;
                            rec_edge_cnt <= 8'd0; rec_mosi <= 16'd0;
                            rec_tcnt <= 18'd0;
                            rec_pulse_done <= 1'b0; rec_timeout <= 1'b0;
                            st_r <= T_GO2_TX;
                        end else do_fail(8'h10);
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h10);
                end
                // ============ GO (wake), capture CS# pulse ============
                T_GO2_TX: tx_step(T_GO2_AK);
                T_GO2_AK: rx_ack(T_REC_W, 8'h11);
                T_REC_W: begin
                    if (rec_pulse_done) begin
                        milestones[M_PULSE] <= 1'b1;
                        st_r <= T_REC_AN;
                    end else if (rec_timeout) begin
                        do_fail(8'h12);
                    end
                end
                T_REC_AN: begin
                    signature <= sig_fold(sig_fold(sig_fold(signature, rec_edge_cnt),
                                                   rec_mosi[15:8]), rec_mosi[7:0]);
                    if (rec_edge_cnt == 8'd16 && rec_mosi == 16'hA53C) begin
                        dbg1 <= {1'b1, 1'b1, 6'd0, rec_edge_cnt, rec_mosi};
                        milestones[M_SPIOK] <= 1'b1;
                        st_r <= T_TXF_TX;
                    end else begin
                        dbg1 <= {1'b1, 1'b0, 6'd0, rec_edge_cnt, rec_mosi};
                        do_fail(8'h13);
                    end
                end
                // ============ RD_TXFIFO results ============
                T_TXF_TX: tx_step(T_TXF_AK);
                T_TXF_AK: rx_ack(T_TXF_CNT, 8'h14);
                T_TXF_CNT: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        txf_n <= rx_byte; rxc <= 8'd0; byte_odd <= 1'b0;
                        txf_zeros <= 8'd0; zero_run <= 8'd0;
                        three_zero <= 1'b0; txf_bad <= 1'b0;
                        st_r <= (rx_byte == 8'd0) ? T_TXF_EVAL : T_TXF_RX;
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h14);
                end
                T_TXF_RX: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (!byte_odd) begin
                            w_hi <= rx_byte; byte_odd <= 1'b1;
                        end else begin
                            if (w_hi == 8'h00 && rx_byte == 8'h00) begin
                                txf_zeros <= txf_zeros + 8'd1;
                                zero_run <= zero_run + 8'd1;
                                if (zero_run == 8'd2) three_zero <= 1'b1;
                            end else if (w_hi == 8'hFF && rx_byte == 8'hFF) begin
                                zero_run <= 8'd0;
                            end else begin
                                txf_bad <= 1'b1;
                                zero_run <= 8'd0;
                            end
                            byte_odd <= 1'b0;
                        end
                        rxc <= rxc + 8'd1;
                        if (rxc + 8'd1 == txf_n) st_r <= T_TXF_EVAL;
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h14);
                end
                T_TXF_EVAL: begin
                    dbg2 <= {txf_n, txf_zeros, txf_bad, three_zero, 14'd0};
                    if (!txf_bad && three_zero) begin
                        milestones[M_TXFIFO] <= 1'b1;
                        tt_pass <= 1'b1;
                        done <= 1'b1;
                        st_r <= T_OK;
                    end else do_fail(8'h15);
                end
                // ============ OBSERVER_MODE: RD_TRACE dump + check ============
                T_OB_RT_TX: tx_step(T_OB_RT_AK);
                T_OB_RT_AK: rx_ack(T_OB_RT_CNT, 8'h20);
                T_OB_RT_CNT: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        ob_ret <= rx_byte;
                        ob_bidx <= 3'd0;
                        ob_byte_cnt <= 9'd0;
                        st_r <= (rx_byte == 8'd0) ? T_OB_RT_PTR : T_OB_RT_RX;
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h20);
                end
                T_OB_RT_RX: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (ob_bidx < 3'd4) begin
                            ob_ts <= {ob_ts[23:0], rx_byte};
                            ob_bidx <= ob_bidx + 3'd1;
                        end else begin
                            // complete entry {ob_ts, rx_byte=pins}
                            ob_bidx <= 3'd0;
                            if (ob_entries == 8'd0)
                                ob_first_ts <= ob_ts;
                            ob_last_ts <= ob_ts;
                            if (ob_ts < ob_prev_ts)
                                ob_mono_ok <= 1'b0;
                            ob_prev_ts <= ob_ts;
                            if (!ob_spi_done) begin
                                if (ob_prev_pins[5] && !rx_byte[5])
                                    ob_cs_fall <= 1'b1;
                                if (!ob_prev_pins[2] && rx_byte[2] &&
                                    !rx_byte[5]) begin
                                    ob_rises <= ob_rises + 8'd1;
                                    ob_mosi <= {ob_mosi[14:0], rx_byte[3]};
                                end
                                if (!ob_prev_pins[5] && rx_byte[5] &&
                                    ob_cs_fall) begin
                                    ob_spi_done <= 1'b1;
                                    if ((ob_entries + 8'd1) ==
                                        obs_ptr_spi[7:0])
                                        ob_spi_entries_ok <= 1'b1;
                                end
                            end else if (rx_byte[0] != ob_prev_pins[0]) begin
                                ob_uart_edges <= ob_uart_edges + 8'd1;
                            end
                            ob_prev_pins <= rx_byte;
                            ob_entries <= ob_entries + 8'd1;
                        end
                        ob_byte_cnt <= ob_byte_cnt + 9'd1;
                        if ((ob_byte_cnt + 9'd1) ==
                            ({1'b0, ob_ret} * 9'd5))
                            st_r <= T_OB_RT_PTR;
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h21);
                end
                T_OB_RT_PTR: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rx_byte != obs_ptr_fin[7:0]) begin
                            dbg1 <= {obs_ptr_fin[7:0], ob_rises, ob_mosi};
                            dbg2 <= {ob_uart_edges, obs_ptr_spi[7:0],
                                     ob_last_ts[15:0]};
                            do_fail(8'h22);
                        end else if (ob_entries == obs_ptr_fin[7:0]) begin
                            milestones[M_OB_PTR] <= 1'b1;
                            st_r <= T_OB_EVAL;
                        end else if (ob_entries < obs_ptr_fin[7:0]) begin
                            ob_start <= ob_entries;
                            // long reply idled chip RX >65535 clocks:
                            // autobaud re-armed, resync before next frame
                            st_r <= (ob_ret >= 8'd13) ? T_OB_SYNC
                                                      : T_OB_RT_TX;
                        end else begin
                            do_fail(8'h23);
                        end
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'h21);
                end
                T_OB_SYNC: tx_step(T_OB_RT_TX);
                T_OB_EVAL: begin
                    dbg1 <= {obs_ptr_fin[7:0], ob_rises, ob_mosi};
                    dbg2 <= {ob_uart_edges, obs_ptr_spi[7:0],
                             ob_last_ts[15:0]};
                    if (ob_mono_ok)
                        milestones[M_OB_MONO] <= 1'b1;
                    if (ob_cs_fall && ob_spi_done && ob_spi_entries_ok &&
                        ob_rises == 8'd16 && ob_mosi == 16'hA53C)
                        milestones[M_OB_SPI] <= 1'b1;
                    if (ob_uart_edges == 8'd10)
                        milestones[M_OB_UART] <= 1'b1;
                    if (obs_tx_cnt == 3'd5 && obs_magic_ok &&
                        obs_delta_a == obs_delta_b &&
                        obs_delta_a != 16'd0)
                        milestones[M_OB_NOINTR] <= 1'b1;
                    if (ob_mono_ok && ob_cs_fall && ob_spi_done &&
                        ob_spi_entries_ok && ob_rises == 8'd16 &&
                        ob_mosi == 16'hA53C && ob_uart_edges == 8'd10 &&
                        obs_tx_cnt == 3'd5 && obs_magic_ok &&
                        obs_delta_a == obs_delta_b &&
                        obs_delta_a != 16'd0) begin
                        tt_pass <= 1'b1;
                        done <= 1'b1;
                        st_r <= T_OK;
                    end else begin
                        do_fail(8'h24);
                    end
                end
                // ============ FABRIC_PEER_MODE evaluation ============
                T_PEER_EVAL: begin
`ifdef DHT22_PEER_MODE
                    if (peer_word_ok[3:0] == 4'b1111)
                        milestones[M_PEER_A] <= 1'b1;
                    if (peer_word_ok[5:4] == 2'b11)
                        milestones[M_PEER_B] <= 1'b1;
                    if (peer_magic_ok && peer_final_ok)
                        milestones[M_PEER_C] <= 1'b1;
`else
                    if (peer_word_ok[0]) milestones[M_PEER_A] <= 1'b1;
                    if (peer_word_ok[1]) milestones[M_PEER_B] <= 1'b1;
                    if (peer_magic_ok)   milestones[M_PEER_C] <= 1'b1;
`endif
                    if (peer_tx_cnt == PEER_WORDS && !peer_extra &&
                        peer_final_ok)
                        milestones[M_PEER_D] <= 1'b1;
                    if (peer_done) milestones[M_PEER_E] <= 1'b1;
                    dbg1 <= {peer_w0, peer_w1};
                    dbg2 <= {peer_tx_cnt, peer_word_ok, peer_magic_ok,
                             peer_final_ok, peer_extra, peer_done, 14'd0};
                    if (peer_tx_cnt == PEER_WORDS && !peer_extra &&
                        peer_magic_ok && peer_final_ok && peer_done &&
`ifdef DHT22_PEER_MODE
                        peer_word_ok == 6'b111111) begin
`else
                        peer_word_ok[1:0] == 2'b11) begin
`endif
                        tt_pass <= 1'b1;
                        done <= 1'b1;
                        st_r <= T_OK;
                    end else begin
                        do_fail(8'h25);
                    end
                end
                T_DG_TX: tx_step(T_DG_AK);
                T_DG_AK: rx_ack(T_DG_CNT, 8'hEB);
                T_DG_CNT: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        txf_n <= rx_byte; rxc <= 8'd0;
                        st_r <= (rx_byte == 8'd0) ? T_DG_DONE : T_DG_RX;
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'hEC);
                end
                T_DG_RX: begin
                    tcnt <= tcnt + 18'd1;
                    if (rx_valid) begin
                        tcnt <= 18'd0;
                        if (rxc < 8'd4) dbg1 <= {dbg1[23:0], rx_byte};
                        rxc <= rxc + 8'd1;
                        if ((rxc + 8'd1 == txf_n) || (rxc + 8'd1 == 8'd8))
                            st_r <= T_DG_DONE;
                    end else if (tcnt == RX_TIMEOUT) do_fail(8'hED);
                end
                T_DG_DONE: begin
                    dbg2 <= {txf_n, 24'd0};
                    do_fail(8'hEE);
                end
                T_OK: begin
                    // hold; re-arm handled by the done branch above
                end
                default: st_r <= S_IDLE;
                endcase
            end
        end
    end

endmodule
`default_nettype wire
