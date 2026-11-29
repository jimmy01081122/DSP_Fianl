`timescale 1ns/1ps
// D1: Frame-Buffered 4-Stage Pipelined N=16 Radix-2 DIF FFT (NOT SDF).
// 4 dedicated butterflies separated by 5 ping-pong (double) 16-word complex frame buffers
// (5 x 2 x 16 = 160 complex words). Achieves steady-state II = 16 cycles/frame (1 sample/cycle).
module d1_fft16_stage_pipe (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               in_valid,
    output logic               in_ready,
    input  logic signed [15:0] in_re,
    input  logic signed [15:0] in_im,
    output logic               out_valid,
    output logic               out_last,
    output logic signed [15:0] out_re,
    output logic signed [15:0] out_im
);
    // 5 ping-pong buffers: stage_buf[stage 0..4][bank 0..1][word 0..15]
    logic signed [15:0] buf_r [0:4][0:1][0:15];
    logic signed [15:0] buf_i [0:4][0:1][0:15];

    logic       running;
    logic [3:0] slot;          // 0..15 within current 16-cycle epoch
    logic       wr_bank;       // bank written by Load/S0/S1/S2/S3 in current epoch; read from ~wr_bank
    logic [4:0] pipe_valid;    // bit s=0..3: stage s active this epoch; bit 4: unload active this epoch
    logic       load_active;   // whether an input frame is being loaded in this epoch

    assign in_ready = 1'b1;    // accepts continuous 16-sample frames back-to-back

    // 4 dedicated stage butterflies
    logic [3:0]         s_addr_a [0:3], s_addr_b [0:3];
    logic [3:0]         s_addr_a_d1 [0:3], s_addr_b_d1 [0:3];
    logic [2:0]         s_tw_k [0:3];
    logic               s_wb_en [0:3];
    logic signed [15:0] s_sr [0:3], s_si [0:3], s_qr [0:3], s_qi [0:3];

    always_comb begin
        // Stage 0: half=8
        s_addr_a[0] = {1'b0, slot[2:0]};
        s_addr_b[0] = {1'b1, slot[2:0]};
        s_tw_k[0]   = slot[2:0];
        // Stage 1: half=4
        s_addr_a[1] = {slot[2], 1'b0, slot[1:0]};
        s_addr_b[1] = {slot[2], 1'b1, slot[1:0]};
        s_tw_k[1]   = {slot[1:0], 1'b0};
        // Stage 2: half=2
        s_addr_a[2] = {slot[2:1], 1'b0, slot[0]};
        s_addr_b[2] = {slot[2:1], 1'b1, slot[0]};
        s_tw_k[2]   = {slot[0], 2'b00};
        // Stage 3: half=1
        s_addr_a[3] = {slot[2:0], 1'b0};
        s_addr_b[3] = {slot[2:0], 1'b1};
        s_tw_k[3]   = 3'd0;
    end

    genvar gs;
    generate
        for (gs = 0; gs < 4; gs = gs + 1) begin : g_stg
            logic bf_en;
            assign bf_en = running && pipe_valid[gs] && (slot < 4'd8);
            fft_bf2_dif_pipe u_bf (
                .clk(clk), .rst_n(rst_n), .en(bf_en),
                .ar(buf_r[gs][~wr_bank][s_addr_a[gs]]),
                .ai(buf_i[gs][~wr_bank][s_addr_a[gs]]),
                .br(buf_r[gs][~wr_bank][s_addr_b[gs]]),
                .bi(buf_i[gs][~wr_bank][s_addr_b[gs]]),
                .tw_k(s_tw_k[gs]),
                .sr(s_sr[gs]), .si(s_si[gs]), .qr(s_qr[gs]), .qi(s_qi[gs])
            );
        end
    endgenerate

    function automatic logic [3:0] bitrev4(input logic [3:0] x);
        bitrev4 = {x[0], x[1], x[2], x[3]};
    endfunction

    logic [4:0] next_pv;
    assign next_pv = {pipe_valid[3:0], load_active};

    integer k;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            running     <= 1'b0;
            slot        <= 4'd0;
            wr_bank     <= 1'b0;
            pipe_valid  <= 5'd0;
            load_active <= 1'b0;
            out_valid   <= 1'b0;
            out_last    <= 1'b0;
            out_re      <= 16'sd0;
            out_im      <= 16'sd0;
            for (k = 0; k < 4; k = k + 1) begin
                s_wb_en[k]     <= 1'b0;
                s_addr_a_d1[k] <= 4'd0;
                s_addr_b_d1[k] <= 4'd0;
            end
        end else begin
            out_valid <= 1'b0;
            out_last  <= 1'b0;

            for (k = 0; k < 4; k = k + 1) begin
                s_wb_en[k]     <= running && pipe_valid[k] && (slot < 4'd8);
                s_addr_a_d1[k] <= s_addr_a[k];
                s_addr_b_d1[k] <= s_addr_b[k];
                if (s_wb_en[k]) begin
                    buf_r[k+1][wr_bank][s_addr_a_d1[k]] <= s_sr[k];
                    buf_i[k+1][wr_bank][s_addr_a_d1[k]] <= s_si[k];
                    buf_r[k+1][wr_bank][s_addr_b_d1[k]] <= s_qr[k];
                    buf_i[k+1][wr_bank][s_addr_b_d1[k]] <= s_qi[k];
                end
            end

            if (!running) begin
                if (in_valid) begin
                    running            <= 1'b1;
                    load_active        <= 1'b1;
                    buf_r[0][wr_bank][0] <= in_re;
                    buf_i[0][wr_bank][0] <= in_im;
                    slot               <= 4'd1;
                end
            end else begin
                // Capture input sample 0..15 if in_valid
                if (in_valid) begin
                    buf_r[0][wr_bank][slot] <= in_re;
                    buf_i[0][wr_bank][slot] <= in_im;
                    if (slot == 4'd0) load_active <= 1'b1;
                end

                // Unload natural-order outputs from buf[4][~wr_bank]
                if (pipe_valid[4]) begin
                    out_valid <= 1'b1;
                    out_re    <= buf_r[4][~wr_bank][bitrev4(slot)];
                    out_im    <= buf_i[4][~wr_bank][bitrev4(slot)];
                    out_last  <= (slot == 4'd15);
                end

                if (slot == 4'd15) begin
                    pipe_valid  <= next_pv;
                    wr_bank     <= ~wr_bank;
                    slot        <= 4'd0;
                    load_active <= 1'b0;
                    if (next_pv == 5'd0) begin
                        running <= 1'b0;
                    end
                end else begin
                    slot <= slot + 4'd1;
                end
            end
        end
    end
endmodule
