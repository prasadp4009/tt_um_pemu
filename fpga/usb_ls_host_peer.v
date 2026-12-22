// usb_ls_host_peer.v -- scripted USB 1.1 low-speed HOST peer for the Zybo
// harness. FPGA-EMULATION-ONLY; not for ASIC synthesis.
//
// This is a deterministic enumeration script in fabric, not a general USB
// host controller. It drives D+/D- at the real low-speed bit rate
// (33/33/34 core cycles per cell at 50 MHz = 1.5 Mb/s), generates SYNC,
// PID+complement, CRC5/CRC16, NRZI and bit stuffing, and decodes/checks
// every device response (PID, DATA toggle via expected PID, exact payload
// bytes, CRC16, stuffing, EOP) before advancing. Script:
//
//   bus reset -> GET_DESCRIPTOR(device,8) @0 -> SET_ADDRESS(5) ->
//   old address silent -> GET_DESCRIPTOR(device,18) ->
//   GET_DESCRIPTOR(config,18) -> GET_DESCRIPTOR(string lang/product) ->
//   SET_CONFIGURATION(1) -> GET_CONFIGURATION -> GET_STATUS ->
//   SET_FEATURE (expect STALL) -> wrong-address IN (expect silence) ->
//   class GET_REPORT (expect STALL)
//
// Bus convention matches firmware/usb/usb_stack.asm: bit0=D+, bit1=D-,
// J=2'b10, K=2'b01, SE0=2'b00. The top level resolves host drive, DUT
// drive and the modeled D- pull-up into bus_state. There is no analog
// transceiver and this is not a PC enumeration; it proves the TT RTL +
// firmware on FPGA against a synchronous fabric host at real LS timing.
//
// SPDX-License-Identifier: Apache-2.0
`default_nettype none

module usb_ls_host_peer (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,       // 1-cycle pulse
    input  wire [1:0]  bus_state,   // resolved {D-,D+}
    input  wire [1:0]  dut_oe,      // DUT drive enables for {D-,D+}
    output reg         host_oe,
    output reg  [1:0]  host_state,  // {D-,D+}
    output reg         busy,
    output reg         done,
    output reg         pass,
    output reg  [7:0]  fail_code,   // {1'b1, script step} on failure
    output reg  [3:0]  fail_reason,
    output reg  [4:0]  stage_mask,
    output reg  [7:0]  tx_packets,
    output reg  [7:0]  rx_packets,
    output reg  [31:0] signature
);
    localparam [1:0] BUS_J = 2'b10, BUS_K = 2'b01, BUS_SE0 = 2'b00;
    localparam [3:0] PID_OUT = 4'h1, PID_IN = 4'h9, PID_SETUP = 4'hD,
                     PID_DATA0 = 4'h3, PID_DATA1 = 4'hB,
                     PID_ACK = 4'h2, PID_STALL = 4'hE;
    localparam [2:0] A_WAIT = 3'd0, A_RESET = 3'd1, A_SEND = 3'd2,
                     A_DONE = 3'd3;
    localparam [1:0] TX_TOKEN = 2'd0, TX_DATA = 2'd1, TX_HS = 2'd2;
    localparam [1:0] EXP_NONE = 2'd0, EXP_RESP = 2'd1, EXP_SILENCE = 2'd2;
    localparam [3:0] FR_TIMEOUT = 4'd1, FR_SYNC_PID = 4'd2,
                     FR_PAYLOAD = 4'd3, FR_CRC = 4'd4,
                     FR_STUFF_EOP = 4'd5, FR_UNEXPECTED = 4'd6,
                     FR_CONTENTION = 4'd7, FR_SCRIPT = 4'd8;

    // ---------------- payload / descriptor ROM ----------------
    // IDs: 1,3,4,6,8,10,11,12,14,16,17 = SETUP payloads;
    //      2,5,7,9 = descriptors; 13,15 = short responses.
    function [7:0] payload_byte(input [4:0] id, input [4:0] idx);
        begin
            payload_byte = 8'h00;
            case (id)
            5'd1: case (idx) // GET_DESCRIPTOR device, wLength 8
                0: payload_byte = 8'h80; 1: payload_byte = 8'h06;
                3: payload_byte = 8'h01; 6: payload_byte = 8'h08;
                default: payload_byte = 8'h00; endcase
            5'd2: case (idx) // device descriptor
                0: payload_byte = 8'h12; 1: payload_byte = 8'h01;
                2: payload_byte = 8'h10; 3: payload_byte = 8'h01;
                7: payload_byte = 8'h08; 8: payload_byte = 8'h09;
                9: payload_byte = 8'h12; 10: payload_byte = 8'h01;
                13: payload_byte = 8'h01; 15: payload_byte = 8'h01;
                17: payload_byte = 8'h01;
                default: payload_byte = 8'h00; endcase
            5'd3: case (idx) // SET_ADDRESS 5
                1: payload_byte = 8'h05; 2: payload_byte = 8'h05;
                default: payload_byte = 8'h00; endcase
            5'd4: case (idx) // GET_DESCRIPTOR device, wLength 18
                0: payload_byte = 8'h80; 1: payload_byte = 8'h06;
                3: payload_byte = 8'h01; 6: payload_byte = 8'h12;
                default: payload_byte = 8'h00; endcase
            5'd5: case (idx) // configuration descriptor (18 B)
                0: payload_byte = 8'h09; 1: payload_byte = 8'h02;
                2: payload_byte = 8'h12; 4: payload_byte = 8'h01;
                5: payload_byte = 8'h01; 7: payload_byte = 8'h80;
                8: payload_byte = 8'h32; 9: payload_byte = 8'h09;
                10: payload_byte = 8'h04; 14: payload_byte = 8'hFF;
                default: payload_byte = 8'h00; endcase
            5'd6: case (idx) // GET_DESCRIPTOR config, wLength 18
                0: payload_byte = 8'h80; 1: payload_byte = 8'h06;
                3: payload_byte = 8'h02; 6: payload_byte = 8'h12;
                default: payload_byte = 8'h00; endcase
            5'd7: case (idx) // language string
                0: payload_byte = 8'h04; 1: payload_byte = 8'h03;
                2: payload_byte = 8'h09; 3: payload_byte = 8'h04;
                default: payload_byte = 8'h00; endcase
            5'd8: case (idx) // GET_DESCRIPTOR string 0
                0: payload_byte = 8'h80; 1: payload_byte = 8'h06;
                3: payload_byte = 8'h03; 6: payload_byte = 8'h04;
                default: payload_byte = 8'h00; endcase
            5'd9: case (idx) // product string "Tarang"
                0: payload_byte = 8'h0E; 1: payload_byte = 8'h03;
                2: payload_byte = 8'h54; 4: payload_byte = 8'h61;
                6: payload_byte = 8'h72; 8: payload_byte = 8'h61;
                10: payload_byte = 8'h6E; 12: payload_byte = 8'h67;
                default: payload_byte = 8'h00; endcase
            5'd10: case (idx) // GET_DESCRIPTOR string 1, wIndex 0x0409
                0: payload_byte = 8'h80; 1: payload_byte = 8'h06;
                2: payload_byte = 8'h01; 3: payload_byte = 8'h03;
                4: payload_byte = 8'h09; 5: payload_byte = 8'h04;
                6: payload_byte = 8'h0E;
                default: payload_byte = 8'h00; endcase
            5'd11: case (idx) // SET_CONFIGURATION 1
                1: payload_byte = 8'h09; 2: payload_byte = 8'h01;
                default: payload_byte = 8'h00; endcase
            5'd12: case (idx) // GET_CONFIGURATION
                0: payload_byte = 8'h80; 1: payload_byte = 8'h08;
                6: payload_byte = 8'h01;
                default: payload_byte = 8'h00; endcase
            5'd13: payload_byte = 8'h01;
            5'd14: case (idx) // GET_STATUS
                0: payload_byte = 8'h80; 6: payload_byte = 8'h02;
                default: payload_byte = 8'h00; endcase
            5'd15: payload_byte = 8'h00;
            5'd16: case (idx) // SET_FEATURE (unsupported -> STALL)
                1: payload_byte = 8'h03;
                default: payload_byte = 8'h00; endcase
            5'd17: case (idx) // class GET_REPORT (unsupported -> STALL)
                0: payload_byte = 8'hA1; 1: payload_byte = 8'h01;
                6: payload_byte = 8'h08;
                default: payload_byte = 8'h00; endcase
            default: payload_byte = 8'h00;
            endcase
        end
    endfunction

    function [15:0] crc16_comp(input [4:0] id, input [4:0] off,
                               input [3:0] len);
        integer i, j;
        reg [15:0] crc;
        reg fb;
        reg [7:0] b;
        begin
            crc = 16'hFFFF;
            for (i = 0; i < 8; i = i + 1) begin
                if (i < len) begin
                    b = payload_byte(id, off + i[4:0]);
                    for (j = 0; j < 8; j = j + 1) begin
                        fb = crc[15] ^ b[j];
                        crc = {crc[14:0], 1'b0};
                        if (fb) crc = crc ^ 16'h8005;
                    end
                end
            end
            crc16_comp = ~crc;
        end
    endfunction

    function [15:0] token_field(input [6:0] addr, input [3:0] endp);
        integer i;
        reg [4:0] crc;
        reg fb;
        reg [10:0] field;
        begin
            field = {endp, addr};
            crc = 5'h1F;
            for (i = 0; i < 11; i = i + 1) begin
                fb = crc[4] ^ field[i];
                crc = {crc[3:0], 1'b0};
                if (fb) crc = crc ^ 5'h05;
            end
            // bits[15:11] transmitted as complement MSB-first
            token_field = {~crc[0], ~crc[1], ~crc[2], ~crc[3], ~crc[4],
                           field};
        end
    endfunction

    function [5:0] cell_dur(input [1:0] phase);
        cell_dur = (phase == 2'd2) ? 6'd34 : 6'd33;
    endfunction

    function [31:0] sig_fold(input [31:0] s, input [7:0] b);
        sig_fold = (s << 1) ^ {24'b0, b} ^
                   (s[31] ? 32'h04C11DB7 : 32'b0);
    endfunction

    // ---------------- script table ----------------
    reg [6:0] step;
    reg [2:0] t_action;
    reg [1:0] t_tx_kind;
    reg [3:0] t_tx_pid;
    reg [6:0] t_addr;
    reg [3:0] t_endp;
    reg [4:0] t_payload_id;
    reg [3:0] t_payload_len;
    reg [1:0] t_exp_kind;
    reg [3:0] t_exp_pid;
    reg [4:0] t_exp_id;
    reg [4:0] t_exp_off;
    reg [3:0] t_exp_len;
    reg [2:0] t_stage_set;   // 7 = none
    reg [15:0] t_wait;

    always @(*) begin
        t_action = A_WAIT; t_tx_kind = TX_TOKEN; t_tx_pid = PID_IN;
        t_addr = 7'd0; t_endp = 4'd0;
        t_payload_id = 5'd0; t_payload_len = 4'd0;
        t_exp_kind = EXP_NONE; t_exp_pid = PID_ACK;
        t_exp_id = 5'd0; t_exp_off = 5'd0; t_exp_len = 4'd0;
        t_stage_set = 3'd7; t_wait = 16'd0;
        case (step)
        // ---- reset ----
        0: begin t_action = A_WAIT; t_wait = 16'd10000; end
        1: begin t_action = A_RESET; t_wait = 16'd12000; end
        2: begin t_action = A_WAIT; t_wait = 16'd2000; end
        // ---- stage A: GET_DESCRIPTOR(device,8) @0 ----
        3: begin t_action = A_SEND; t_tx_pid = PID_SETUP; end
        4: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                 t_payload_id = 5'd1; t_payload_len = 4'd8;
                 t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        5: begin t_action = A_SEND; t_tx_pid = PID_IN;
                 t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1;
                 t_exp_id = 5'd2; t_exp_len = 4'd8; end
        6: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        7: begin t_action = A_SEND; t_tx_pid = PID_OUT; end
        8: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA1;
                 t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK;
                 t_stage_set = 3'd0; end
        // ---- stage B: SET_ADDRESS(5), old silent, device desc 18 ----
        9: begin t_action = A_SEND; t_tx_pid = PID_SETUP; end
        10: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd3; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        11: begin t_action = A_SEND; t_tx_pid = PID_IN;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1; end
        12: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        13: begin t_action = A_SEND; t_tx_pid = PID_IN;
                  t_exp_kind = EXP_SILENCE; end
        14: begin t_action = A_SEND; t_tx_pid = PID_SETUP; t_addr = 7'd5; end
        15: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd4; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        16: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1;
                  t_exp_id = 5'd2; t_exp_len = 4'd8; end
        17: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        18: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA0;
                  t_exp_id = 5'd2; t_exp_off = 5'd8; t_exp_len = 4'd8; end
        19: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        20: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1;
                  t_exp_id = 5'd2; t_exp_off = 5'd16; t_exp_len = 4'd2; end
        21: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        22: begin t_action = A_SEND; t_tx_pid = PID_OUT; t_addr = 7'd5; end
        23: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA1;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK;
                  t_stage_set = 3'd1; end
        // ---- stage C: config + strings ----
        24: begin t_action = A_SEND; t_tx_pid = PID_SETUP; t_addr = 7'd5; end
        25: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd6; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        26: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1;
                  t_exp_id = 5'd5; t_exp_len = 4'd8; end
        27: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        28: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA0;
                  t_exp_id = 5'd5; t_exp_off = 5'd8; t_exp_len = 4'd8; end
        29: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        30: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1;
                  t_exp_id = 5'd5; t_exp_off = 5'd16; t_exp_len = 4'd2; end
        31: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        32: begin t_action = A_SEND; t_tx_pid = PID_OUT; t_addr = 7'd5; end
        33: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA1;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        34: begin t_action = A_SEND; t_tx_pid = PID_SETUP; t_addr = 7'd5; end
        35: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd8; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        36: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1;
                  t_exp_id = 5'd7; t_exp_len = 4'd4; end
        37: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        38: begin t_action = A_SEND; t_tx_pid = PID_OUT; t_addr = 7'd5; end
        39: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA1;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        40: begin t_action = A_SEND; t_tx_pid = PID_SETUP; t_addr = 7'd5; end
        41: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd10; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        42: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1;
                  t_exp_id = 5'd9; t_exp_len = 4'd8; end
        43: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        44: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA0;
                  t_exp_id = 5'd9; t_exp_off = 5'd8; t_exp_len = 4'd6; end
        45: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        46: begin t_action = A_SEND; t_tx_pid = PID_OUT; t_addr = 7'd5; end
        47: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA1;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK;
                  t_stage_set = 3'd2; end
        // ---- stage D: SET/GET_CONFIGURATION, GET_STATUS ----
        48: begin t_action = A_SEND; t_tx_pid = PID_SETUP; t_addr = 7'd5; end
        49: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd11; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        50: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1; end
        51: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        52: begin t_action = A_SEND; t_tx_pid = PID_SETUP; t_addr = 7'd5; end
        53: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd12; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        54: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1;
                  t_exp_id = 5'd13; t_exp_len = 4'd1; end
        55: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        56: begin t_action = A_SEND; t_tx_pid = PID_OUT; t_addr = 7'd5; end
        57: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA1;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        58: begin t_action = A_SEND; t_tx_pid = PID_SETUP; t_addr = 7'd5; end
        59: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd14; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        60: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_DATA1;
                  t_exp_id = 5'd15; t_exp_len = 4'd2; end
        61: begin t_action = A_SEND; t_tx_kind = TX_HS; t_tx_pid = PID_ACK; end
        62: begin t_action = A_SEND; t_tx_pid = PID_OUT; t_addr = 7'd5; end
        63: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA1;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK;
                  t_stage_set = 3'd3; end
        // ---- stage E: negatives ----
        64: begin t_action = A_SEND; t_tx_pid = PID_SETUP; t_addr = 7'd5; end
        65: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd16; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        66: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_STALL; end
        67: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd6;
                  t_exp_kind = EXP_SILENCE; end
        68: begin t_action = A_SEND; t_tx_pid = PID_SETUP; t_addr = 7'd5; end
        69: begin t_action = A_SEND; t_tx_kind = TX_DATA; t_tx_pid = PID_DATA0;
                  t_payload_id = 5'd17; t_payload_len = 4'd8;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_ACK; end
        70: begin t_action = A_SEND; t_tx_pid = PID_IN; t_addr = 7'd5;
                  t_exp_kind = EXP_RESP; t_exp_pid = PID_STALL;
                  t_stage_set = 3'd4; end
        71: begin t_action = A_WAIT; t_wait = 16'd2000; end
        72: begin t_action = A_DONE; end
        default: begin t_action = A_DONE; end
        endcase
    end

    // ---------------- latched packet descriptors ----------------
    reg [1:0] tx_kind;
    reg [3:0] tx_pid;
    reg [15:0] tx_token;
    reg [4:0] tx_payload_id;
    reg [3:0] tx_payload_len;
    reg [15:0] tx_crc;
    reg [7:0] raw_total;
    reg [1:0] exp_kind;
    reg [3:0] exp_pid;
    reg [4:0] exp_id;
    reg [4:0] exp_off;
    reg [3:0] exp_len;
    reg [15:0] exp_crc;
    reg [2:0] stage_set;

    function raw_bit(input [7:0] idx);
        reg [7:0] b;
        reg [7:0] rel;
        begin
            rel = idx - 8'd16;
            if (idx < 8'd8) begin
                b = 8'h80;
                raw_bit = b[idx[2:0]];
            end else if (idx < 8'd16) begin
                b = {~tx_pid, tx_pid};
                raw_bit = b[idx[2:0]];
            end else if (tx_kind == TX_TOKEN) begin
                raw_bit = tx_token[idx[3:0]];
            end else if (idx < (8'd16 + {1'b0, tx_payload_len, 3'b0})) begin
                b = payload_byte(tx_payload_id, rel[7:3]);
                raw_bit = b[rel[2:0]];
            end else begin
                rel = rel - {1'b0, tx_payload_len, 3'b0};
                raw_bit = tx_crc[4'd15 - rel[3:0]];
            end
        end
    endfunction

    // ---------------- FSM ----------------
    localparam [3:0] P_IDLE = 4'd0, P_STEP = 4'd1, P_WAIT = 4'd2,
                     P_TX = 4'd3, P_TX_EOP = 4'd4, P_TX_J = 4'd5,
                     P_GAP = 4'd6, P_RX_WAIT = 4'd7, P_RX = 4'd8,
                     P_RX_EOP = 4'd9, P_SILENCE = 4'd10, P_DONE = 4'd11;
    reg [3:0] state;
    reg [15:0] timer;
    reg [7:0] gap_grace;
    reg [5:0] cell_timer;
    reg [1:0] cell_phase;
    reg [7:0] bit_idx;
    reg [2:0] ones;
    reg cur_bit;
    reg cur_stuff;
    reg [1:0] bus_cur;
    reg [127:0] rx_bits;
    reg [7:0] rx_bit_count;
    reg [2:0] rx_ones;
    reg [1:0] rx_prev;
    reg [7:0] rx_eop_count;

    // temps (blocking, inside clocked always)
    reg [2:0] ones_next;
    reg [7:0] bit_idx_next;
    reg stuff_next_next;
    reg next_bit;
    integer vi;
    reg vbad;
    reg [31:0] sig_next;

    task do_fail(input [3:0] reason);
        begin
            fail_code <= {1'b1, step};
            fail_reason <= reason;
            host_oe <= 1'b0;
            busy <= 1'b0;
            done <= 1'b1;
            pass <= 1'b0;
            state <= P_DONE;
        end
    endtask

    task next_step;
        begin
            if (stage_set != 3'd7) stage_mask[stage_set] <= 1'b1;
            step <= step + 7'd1;
            state <= P_STEP;
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= P_IDLE; step <= 7'd0;
            host_oe <= 1'b0; host_state <= BUS_J;
            busy <= 1'b0; done <= 1'b0; pass <= 1'b0;
            fail_code <= 8'd0; fail_reason <= 4'd0;
            stage_mask <= 5'd0; tx_packets <= 8'd0; rx_packets <= 8'd0;
            signature <= 32'h55534231;
            timer <= 16'd0; cell_timer <= 6'd0; cell_phase <= 2'd0;
            bit_idx <= 8'd0; ones <= 3'd0;
            cur_bit <= 1'b0; cur_stuff <= 1'b0; bus_cur <= BUS_J;
            rx_bits <= 128'd0; rx_bit_count <= 8'd0; rx_ones <= 3'd0;
            rx_prev <= BUS_J; rx_eop_count <= 8'd0;
            tx_kind <= TX_TOKEN; tx_pid <= PID_IN; tx_token <= 16'd0;
            tx_payload_id <= 5'd0; tx_payload_len <= 4'd0;
            tx_crc <= 16'd0; raw_total <= 8'd0;
            exp_kind <= EXP_NONE; exp_pid <= PID_ACK;
            exp_id <= 5'd0; exp_off <= 5'd0; exp_len <= 4'd0;
            exp_crc <= 16'd0; stage_set <= 3'd7;
        end else if (busy && host_oe && (dut_oe != 2'b00)) begin
            do_fail(FR_CONTENTION);
        end else begin
            case (state)
            P_IDLE: begin
                host_oe <= 1'b0;
                if (start) begin
                    step <= 7'd0;
                    busy <= 1'b1; done <= 1'b0; pass <= 1'b0;
                    fail_code <= 8'd0; fail_reason <= 4'd0;
                    stage_mask <= 5'd0;
                    tx_packets <= 8'd0; rx_packets <= 8'd0;
                    signature <= 32'h55534231;
                    state <= P_STEP;
                end
            end

            P_STEP: begin
                stage_set <= t_stage_set;
                case (t_action)
                A_WAIT: begin
                    host_oe <= 1'b0;
                    timer <= t_wait;
                    state <= P_WAIT;
                end
                A_RESET: begin
                    host_oe <= 1'b1;
                    host_state <= BUS_SE0;
                    timer <= t_wait;
                    state <= P_WAIT;
                end
                A_SEND: begin
                    tx_kind <= t_tx_kind;
                    tx_pid <= t_tx_pid;
                    tx_token <= token_field(t_addr, t_endp);
                    tx_payload_id <= t_payload_id;
                    tx_payload_len <= t_payload_len;
                    tx_crc <= crc16_comp(t_payload_id, 5'd0,
                                         t_payload_len);
                    raw_total <= (t_tx_kind == TX_TOKEN) ? 8'd32 :
                                 (t_tx_kind == TX_HS) ? 8'd16 :
                                 (8'd32 + {1'b0, t_payload_len, 3'b0});
                    exp_kind <= t_exp_kind;
                    exp_pid <= t_exp_pid;
                    exp_id <= t_exp_id;
                    exp_off <= t_exp_off;
                    exp_len <= t_exp_len;
                    exp_crc <= crc16_comp(t_exp_id, t_exp_off, t_exp_len);
                    tx_packets <= tx_packets + 8'd1;
                    signature <= sig_fold(signature, {4'b0, t_tx_pid});
                    // first SYNC bit is 0: J -> K
                    host_oe <= 1'b1;
                    host_state <= BUS_K;
                    bus_cur <= BUS_K;
                    bit_idx <= 8'd0;
                    ones <= 3'd0;
                    cur_bit <= 1'b0;
                    cur_stuff <= 1'b0;
                    cell_phase <= 2'd0;
                    cell_timer <= cell_dur(2'd0) - 6'd1;
                    state <= P_TX;
                end
                default: begin // A_DONE
                    host_oe <= 1'b0;
                    busy <= 1'b0;
                    done <= 1'b1;
                    if (stage_mask == 5'b11111) begin
                        pass <= 1'b1;
                    end else begin
                        pass <= 1'b0;
                        fail_code <= {1'b1, step};
                        fail_reason <= FR_SCRIPT;
                    end
                    state <= P_DONE;
                end
                endcase
            end

            P_WAIT: begin
                if (!host_oe && ((bus_state == BUS_K) ||
                                 (dut_oe != 2'b00)))
                    do_fail(FR_UNEXPECTED);
                else if (timer <= 16'd1) begin
                    host_oe <= 1'b0;
                    host_state <= BUS_J;
                    // stage_set was latched in P_STEP; waits set none
                    step <= step + 7'd1;
                    state <= P_STEP;
                end else timer <= timer - 16'd1;
            end

            P_TX: begin
                if (cell_timer != 6'd0) begin
                    cell_timer <= cell_timer - 6'd1;
                end else begin
                    if (cur_stuff) begin
                        ones_next = 3'd0;
                        bit_idx_next = bit_idx;
                    end else begin
                        bit_idx_next = bit_idx + 8'd1;
                        ones_next = cur_bit ? (ones + 3'd1) : 3'd0;
                    end
                    stuff_next_next = (ones_next == 3'd6);
                    if ((bit_idx_next == raw_total) && !stuff_next_next) begin
                        host_state <= BUS_SE0;
                        bus_cur <= BUS_SE0;
                        timer <= 16'd65; // 66-cycle EOP
                        state <= P_TX_EOP;
                    end else begin
                        ones <= ones_next;
                        bit_idx <= bit_idx_next;
                        cur_stuff <= stuff_next_next;
                        next_bit = stuff_next_next ? 1'b0 :
                                   raw_bit(bit_idx_next);
                        cur_bit <= next_bit;
                        bus_cur <= next_bit ? bus_cur : ~bus_cur;
                        host_state <= next_bit ? bus_cur : ~bus_cur;
                        cell_phase <= (cell_phase == 2'd2) ? 2'd0 :
                                      cell_phase + 2'd1;
                        cell_timer <= cell_dur((cell_phase == 2'd2) ?
                                               2'd0 : cell_phase + 2'd1)
                                      - 6'd1;
                    end
                end
            end

            P_TX_EOP: begin
                if (timer == 16'd0) begin
                    host_state <= BUS_J;
                    bus_cur <= BUS_J;
                    timer <= 16'd32; // 33-cycle J after EOP
                    state <= P_TX_J;
                end else timer <= timer - 16'd1;
            end

            P_TX_J: begin
                if (timer == 16'd0) begin
                    host_oe <= 1'b0;
                    if (exp_kind == EXP_RESP) begin
                        timer <= 16'd8000;
                        state <= P_RX_WAIT;
                    end else if (exp_kind == EXP_SILENCE) begin
                        timer <= 16'd2500;
                        state <= P_SILENCE;
                    end else begin
                        // Firmware needs time to dispatch a token and
                        // re-arm its packet wait before DATA arrives;
                        // the co-sim host peer uses ~1.75k cycles here.
                        timer <= (tx_kind == TX_TOKEN) ? 16'd1600 :
                                 16'd800;
                        gap_grace <= 8'd200;
                        state <= P_GAP;
                    end
                end else timer <= timer - 16'd1;
            end

            P_GAP: begin
                // Device may still be driving J briefly after its EOP
                // (validated at J start, released shortly after):
                // allow a bounded release grace, bus must stay J.
                if (bus_state == BUS_K)
                    do_fail(FR_UNEXPECTED);
                else if (dut_oe != 2'b00) begin
                    if (gap_grace == 8'd0) do_fail(FR_UNEXPECTED);
                    else gap_grace <= gap_grace - 8'd1;
                end else if (timer == 16'd0) next_step;
                else timer <= timer - 16'd1;
            end

            P_SILENCE: begin
                if ((bus_state == BUS_K) || (dut_oe != 2'b00))
                    do_fail(FR_UNEXPECTED);
                else if (timer == 16'd0) next_step;
                else timer <= timer - 16'd1;
            end

            P_RX_WAIT: begin
                if (bus_state == BUS_K) begin
                    rx_bits <= 128'd0;
                    rx_bit_count <= 8'd0;
                    rx_ones <= 3'd0;
                    rx_prev <= BUS_J;
                    cell_phase <= 2'd0;
                    cell_timer <= 6'd0;
                    timer <= 16'd20000;
                    state <= P_RX;
                end else if (bus_state == 2'b11) begin
                    do_fail(FR_STUFF_EOP);
                end else if (timer == 16'd0) begin
                    do_fail(FR_TIMEOUT);
                end else timer <= timer - 16'd1;
            end

            P_RX: begin
                if (timer == 16'd0) begin
                    do_fail(FR_TIMEOUT);
                end else begin
                    timer <= timer - 16'd1;
                    if (cell_timer == 6'd16) begin
                        if (bus_state == BUS_SE0) begin
                            rx_eop_count <= 8'd0;
                            state <= P_RX_EOP;
                        end else if (bus_state == 2'b11) begin
                            do_fail(FR_STUFF_EOP);
                        end else begin
                            next_bit = (bus_state == rx_prev);
                            rx_prev <= bus_state;
                            if (rx_ones == 3'd6) begin
                                if (next_bit) do_fail(FR_STUFF_EOP);
                                rx_ones <= 3'd0;
                            end else if (rx_bit_count >= 8'd128) begin
                                do_fail(FR_PAYLOAD);
                            end else begin
                                rx_bits[rx_bit_count[6:0]] <= next_bit;
                                rx_bit_count <= rx_bit_count + 8'd1;
                                rx_ones <= next_bit ?
                                           (rx_ones + 3'd1) : 3'd0;
                            end
                        end
                    end
                    if (cell_timer == cell_dur(cell_phase) - 6'd1) begin
                        cell_timer <= 6'd0;
                        cell_phase <= (cell_phase == 2'd2) ? 2'd0 :
                                      cell_phase + 2'd1;
                    end else cell_timer <= cell_timer + 6'd1;
                end
            end

            P_RX_EOP: begin
                if (bus_state == BUS_J) begin
                    // ---- validate captured packet ----
                    vbad = 1'b0;
                    sig_next = sig_fold(signature, {4'b0, exp_pid});
                    if ((rx_eop_count < 8'd25) ||
                        (rx_eop_count > 8'd90)) vbad = 1'b1;
                    if (vbad) begin
                        do_fail(FR_STUFF_EOP);
                    end else if ((rx_bit_count < 8'd16) ||
                                 (rx_bits[7:0] != 8'h80) ||
                                 (rx_bits[11:8] != exp_pid) ||
                                 (rx_bits[15:12] != ~exp_pid)) begin
                        do_fail(FR_SYNC_PID);
                    end else if ((exp_pid == PID_ACK) ||
                                 (exp_pid == PID_STALL)) begin
                        if (rx_bit_count != 8'd16) begin
                            do_fail(FR_PAYLOAD);
                        end else begin
                            signature <= sig_next;
                            rx_packets <= rx_packets + 8'd1;
                            timer <= 16'd800;
                            gap_grace <= 8'd200;
                            state <= P_GAP;
                        end
                    end else begin
                        if (rx_bit_count !=
                            (8'd32 + {1'b0, exp_len, 3'b0})) begin
                            do_fail(FR_PAYLOAD);
                        end else begin
                            vbad = 1'b0;
                            for (vi = 0; vi < 8; vi = vi + 1) begin
                                if (vi < exp_len) begin
                                    if (rx_bits[16 + vi*8 +: 8] !=
                                        payload_byte(exp_id,
                                                     exp_off + vi[4:0]))
                                        vbad = 1'b1;
                                    sig_next = sig_fold(sig_next,
                                        payload_byte(exp_id,
                                                     exp_off + vi[4:0]));
                                end
                            end
                            if (vbad) begin
                                do_fail(FR_PAYLOAD);
                            end else begin
                                vbad = 1'b0;
                                for (vi = 0; vi < 16; vi = vi + 1) begin
                                    if (rx_bits[16 + {1'b0, exp_len, 3'b0}
                                                + vi[7:0]] !=
                                        exp_crc[15 - vi])
                                        vbad = 1'b1;
                                end
                                if (vbad) begin
                                    do_fail(FR_CRC);
                                end else begin
                                    signature <= sig_next;
                                    rx_packets <= rx_packets + 8'd1;
                                    timer <= 16'd800;
                                    gap_grace <= 8'd200;
                                    state <= P_GAP;
                                end
                            end
                        end
                    end
                end else if (rx_eop_count > 8'd200) begin
                    do_fail(FR_STUFF_EOP);
                end else rx_eop_count <= rx_eop_count + 8'd1;
            end

            P_DONE: begin
                host_oe <= 1'b0;
                if (start) begin
                    step <= 7'd0;
                    busy <= 1'b1; done <= 1'b0; pass <= 1'b0;
                    fail_code <= 8'd0; fail_reason <= 4'd0;
                    stage_mask <= 5'd0;
                    tx_packets <= 8'd0; rx_packets <= 8'd0;
                    signature <= 32'h55534231;
                    state <= P_STEP;
                end
            end

            default: state <= P_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
