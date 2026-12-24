// fabric_peers.v -- fabric protocol peers for the Zybo harness.
//
// DHT22 and quadrature firmware cannot complete under pad loopback
// (no peer drives the input pins). These peers model the external
// device in fabric, mirroring the co-sim peer models in
// firmware/tests/decode_wave1.py exactly (same payload, same Gray
// sequence, same cycle timings at 50 MHz). No analog device, cable,
// or sensor is claimed: this proves the firmware executes against a
// spec-timed peer on hardware, like the USB low-speed host peer.
//
// FPGA-EMULATION-ONLY. Not for ASIC synthesis.
//
// SPDX-License-Identifier: Apache-2.0
`default_nettype none

// ---------------------------------------------------------------------
// dht22_peer: DHT22/AM2302 sensor on logical pin0 (open-drain bus
// with pull-up; the harness resolves the bus: any drive-low wins,
// else pull-up high).
//
// Waits for the host start (DUT drives pin0 low >= 10000 cycles =
// 200 us, then releases; firmware holds 1 ms), waits 30 us, replies
// 80 us low / 80 us high, then 40 bits MSB first (50 us low;
// 27 us high = 0, 70 us high = 1), trailing 50 us low, release.
// Payload: humidity 45.2 %RH (0x01C4), temperature 23.5 C (0x00EB),
// checksum 0xB0. BAD_CHECKSUM=1 sends 0xB1 instead (negative test:
// firmware must report checksum_ok = 0).
// ---------------------------------------------------------------------
module dht22_peer #(
    parameter BAD_CHECKSUM = 0
) (
    input  wire clk,
    input  wire rst_n,
    input  wire dut_drive_low,  // DUT pin0 oe && !out
    output reg  drive_low,      // peer pulls the bus low
    output reg  done            // full frame sent
);
    localparam [39:0] FRAME = BAD_CHECKSUM ?
        {8'h01, 8'hC4, 8'h00, 8'hEB, 8'hB1} :
        {8'h01, 8'hC4, 8'h00, 8'hEB, 8'hB0};

    localparam [2:0] S_IDLE    = 3'd0,  // watch for host start low
                     S_START   = 3'd1,  // timing the start low
                     S_WAIT    = 3'd2,  // 30 us release delay
                     S_RESP_LO = 3'd3,  // 80 us response low
                     S_RESP_HI = 3'd4,  // 80 us response high
                     S_BIT_LO  = 3'd5,  // 50 us bit low
                     S_BIT_HI  = 3'd6,  // 27/70 us bit high
                     S_TRAIL   = 3'd7;  // trailing 50 us low
    reg [2:0]  st;
    reg [16:0] cnt;
    reg [5:0]  bit_idx;         // 0..39, MSB first

    wire cur_bit = FRAME[39 - bit_idx];

    always @(posedge clk) begin
        if (!rst_n) begin
            st <= S_IDLE; cnt <= 17'd0; bit_idx <= 6'd0;
            drive_low <= 1'b0; done <= 1'b0;
        end else begin
            case (st)
                S_IDLE: begin
                    drive_low <= 1'b0;
                    if (dut_drive_low) begin
                        cnt <= 17'd0;
                        st <= S_START;
                    end
                end
                S_START: begin
                    if (dut_drive_low) begin
                        if (cnt != 17'h1FFFF) cnt <= cnt + 17'd1;
                    end else if (cnt >= 17'd10000) begin
                        cnt <= 17'd0;            // valid start: reply
                        st <= S_WAIT;
                    end else begin
                        st <= S_IDLE;            // glitch: ignore
                    end
                end
                S_WAIT: begin                    // 1500 cyc = 30 us
                    if (cnt == 17'd1499) begin
                        cnt <= 17'd0; drive_low <= 1'b1; st <= S_RESP_LO;
                    end else cnt <= cnt + 17'd1;
                end
                S_RESP_LO: begin                 // 4000 cyc = 80 us
                    if (cnt == 17'd3999) begin
                        cnt <= 17'd0; drive_low <= 1'b0; st <= S_RESP_HI;
                    end else cnt <= cnt + 17'd1;
                end
                S_RESP_HI: begin                 // 4000 cyc = 80 us
                    if (cnt == 17'd3999) begin
                        cnt <= 17'd0; bit_idx <= 6'd0;
                        drive_low <= 1'b1; st <= S_BIT_LO;
                    end else cnt <= cnt + 17'd1;
                end
                S_BIT_LO: begin                  // 2500 cyc = 50 us
                    if (cnt == 17'd2499) begin
                        cnt <= 17'd0; drive_low <= 1'b0; st <= S_BIT_HI;
                    end else cnt <= cnt + 17'd1;
                end
                S_BIT_HI: begin                  // 1350/3500 cyc
                    if (cnt == (cur_bit ? 17'd3499 : 17'd1349)) begin
                        cnt <= 17'd0;
                        drive_low <= 1'b1;
                        if (bit_idx == 6'd39) begin
                            st <= S_TRAIL;
                        end else begin
                            bit_idx <= bit_idx + 6'd1;
                            st <= S_BIT_LO;
                        end
                    end else cnt <= cnt + 17'd1;
                end
                S_TRAIL: begin                   // 2500 cyc = 50 us
                    if (cnt == 17'd2499) begin
                        cnt <= 17'd0; drive_low <= 1'b0;
                        done <= 1'b1; st <= S_IDLE;
                    end else cnt <= cnt + 17'd1;
                end
                default: st <= S_IDLE;
            endcase
        end
    end
endmodule

// ---------------------------------------------------------------------
// quadrature_peer: rotary encoder A=pin1, B=pin2. Gray sequence,
// A leads B = CW: (A,B) 00->10->11->01->00. 8 CW detents (32
// transitions) then 4 CCW detents (16 transitions), one transition
// every 200 cycles, net +16 -- identical to the co-sim peer.
//
// The harness has no GO signal, so the peer arms on the firmware
// init signature on pin0: driven high (pset 0x01, r15 capture) then
// driven low (pset 0x00). Transitions start 200 cycles later, by
// which time the firmware is in its poll loop.
// ---------------------------------------------------------------------
module quadrature_peer (
    input  wire clk,
    input  wire rst_n,
    input  wire dut_pin0_oe,
    input  wire dut_pin0_out,
    output reg  enc_a,
    output reg  enc_b,
    output reg  done            // all 48 transitions generated
);
    localparam [1:0] S_ARM_HI = 2'd0,  // wait pin0 driven high
                     S_ARM_LO = 2'd1,  // wait pin0 driven low
                     S_RUN    = 2'd2,
                     S_DONE   = 2'd3;
    reg [1:0] st;
    reg [7:0] cnt;              // 200-cycle transition timer
    reg [5:0] trans;            // transitions generated (0..48)
    reg [1:0] phase;            // index into CW Gray cycle

    // CW cycle (A,B): 00 -> 10 -> 11 -> 01 -> 00
    function [1:0] gray_ab(input [1:0] p);
        case (p)
            2'd0: gray_ab = 2'b00;
            2'd1: gray_ab = 2'b10;
            2'd2: gray_ab = 2'b11;
            default: gray_ab = 2'b01;
        endcase
    endfunction

    always @(posedge clk) begin
        if (!rst_n) begin
            st <= S_ARM_HI; cnt <= 8'd0; trans <= 6'd0; phase <= 2'd0;
            enc_a <= 1'b0; enc_b <= 1'b0; done <= 1'b0;
        end else begin
            case (st)
                S_ARM_HI: begin
                    if (dut_pin0_oe && dut_pin0_out) st <= S_ARM_LO;
                end
                S_ARM_LO: begin
                    if (dut_pin0_oe && !dut_pin0_out) begin
                        cnt <= 8'd0; trans <= 6'd0; phase <= 2'd0;
                        st <= S_RUN;
                    end
                end
                S_RUN: begin
                    if (cnt == 8'd199) begin
                        cnt <= 8'd0;
                        // first 32 transitions CW, last 16 CCW
                        phase <= (trans < 6'd32) ? phase + 2'd1
                                                 : phase - 2'd1;
                        {enc_a, enc_b} <= gray_ab(
                            (trans < 6'd32) ? phase + 2'd1
                                            : phase - 2'd1);
                        trans <= trans + 6'd1;
                        if (trans == 6'd47) begin
                            done <= 1'b1;
                            st <= S_DONE;
                        end
                    end else begin
                        cnt <= cnt + 8'd1;
                    end
                end
                default: begin end  // S_DONE: hold final state
            endcase
        end
    end
endmodule
`default_nettype wire
