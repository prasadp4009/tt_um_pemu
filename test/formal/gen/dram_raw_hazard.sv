`default_nettype none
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

    function [31:0] rom_word;
        input [8:0] a;
        begin
            case (a)
                9'd0: rom_word = {6'd10, 5'd0, 4'd1, 16'h0010, 1'b0};
                9'd1: rom_word = {6'd14, 5'd0, 4'd1, 6'h14, 11'd0};
                9'd2: rom_word = {6'd10, 5'd0, 4'd2, 16'hBEEE, 1'b0};
                9'd3: rom_word = {6'd14, 5'd0, 4'd2, 6'h15, 11'd0};
                9'd4: rom_word = {6'd13, 5'd0, 4'd3, 6'h15, 11'd0};
                9'd5: rom_word = {6'd10, 5'd0, 4'd1, 16'h0001, 1'b0};
                9'd6: rom_word = {6'd14, 5'd0, 4'd1, 6'h16, 11'd0};
                9'd7: rom_word = {6'd10, 5'd0, 4'd1, 16'h0052, 1'b0};
                9'd8: rom_word = {6'd14, 5'd0, 4'd1, 6'h14, 11'd0};
                9'd9: rom_word = {6'd10, 5'd0, 4'd2, 16'h2222, 1'b0};
                9'd10: rom_word = {6'd14, 5'd0, 4'd2, 6'h15, 11'd0};
                9'd11: rom_word = {6'd10, 5'd0, 4'd2, 16'h1110, 1'b0};
                9'd12: rom_word = {6'd14, 5'd0, 4'd2, 6'h15, 11'd0};
                9'd13: rom_word = {6'd10, 5'd0, 4'd1, 16'h0050, 1'b0};
                9'd14: rom_word = {6'd14, 5'd0, 4'd1, 6'h14, 11'd0};
                9'd15: rom_word = {6'd10, 5'd0, 4'd2, 16'hF000, 1'b0};
                9'd16: rom_word = {6'd14, 5'd0, 4'd2, 6'h15, 11'd0};
                9'd17: rom_word = {6'd10, 5'd0, 4'd2, 16'hF002, 1'b0};
                9'd18: rom_word = {6'd14, 5'd0, 4'd2, 6'h15, 11'd0};
                9'd19: rom_word = {6'd13, 5'd0, 4'd4, 6'h15, 11'd0};
                9'd20: rom_word = {6'd13, 5'd0, 4'd5, 6'h15, 11'd0};
                9'd21: rom_word = {6'd22, 26'd0};
                default: rom_word = {6'd22, 26'd0};
            endcase
        end
    endfunction
    assign imem_dout = rom_word(addr_q);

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
        .\regs[3] (h_regs3), .\regs[4] (h_regs4), .\regs[5] (h_regs5),
        .\regs[6] (h_regs6), .\regs[7] (h_regs7)
    );

    always @(posedge clk) assert (!rst_n || !h_halted ||
        (h_regs3 == 16'hBEEE &&   // write-through read-after-write
         h_regs4 == 16'hF000 &&   // documented stale half (word 0x28, half 0)
         h_regs5 == 16'h1110));   // true value one instruction later

endmodule
`default_nettype wire
