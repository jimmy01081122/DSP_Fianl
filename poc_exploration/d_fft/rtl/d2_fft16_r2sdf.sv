`timescale 1ns/1ps
// D2: Streaming N=16 Radix-2 SDF (Single-Path Delay Feedback) FFT.
// 4 cascaded R2SDF stages (delay feedback lengths 8, 4, 2, 1 = 15 complex words total)
// + ping-pong 16-word bit-reversal reorder buffer (32 complex words) for natural-order output.
// Steady-state throughput: 1 complex sample/cycle (II = 16 cycles/frame).

// Pipelined R2SDF stage for Stage 0 (D=8) and Stage 1 (D=4) with complex multiplier.
// Stage latency = D + 2 cycles. Uses (D-1)-word delay feedback shift register + 1-cycle input reg.
module r2sdf_stage_pipe #(
    parameter int STAGE_S = 0   // 0 -> D=8, 1 -> D=4
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               in_valid,
    input  logic signed [15:0] in_re,
    input  logic signed [15:0] in_im,
    output logic               out_valid,
    output logic signed [15:0] out_re,
    output logic signed [15:0] out_im
);
    localparam int D      = 8 >> STAGE_S;
    localparam int SR_LEN = D - 1;
    localparam int PH_BIT = 3 - STAGE_S;

    // Input frame counter (0..15) tracks phase: ph=0 load/bypass, ph=1 butterfly
    logic [3:0] in_cnt;
    logic       phase;
    assign phase = in_cnt[PH_BIT];

    // 1-cycle delayed input & phase for Stage A alignment
    logic               in_v_d1;
    logic               ph_d1;
    logic signed [15:0] in_r_d1, in_i_d1;
    logic signed [15:0] byp_r_d1, byp_i_d1;

    // Shift register of length D-1 (sr[0] = newest, sr[SR_LEN-1] = oldest)
    logic signed [15:0] sr_r [0:SR_LEN-1];
    logic signed [15:0] sr_i [0:SR_LEN-1];

    // Delayed valid pipeline of length D+1 (out_valid taps v_pipe[D])
    logic [D:0] v_pipe;

    // Twiddle index during phase==1
    logic [2:0] tw_k;
    always_comb begin
        if (STAGE_S == 0) tw_k = in_cnt[2:0];
        else              tw_k = {in_cnt[1:0], 1'b0};
    end

    // Pipelined DIF butterfly (Stage A inside u_bf, Stage B combinational output -> registered below)
    logic signed [15:0] bf_sr, bf_si, bf_qr, bf_qi;
    fft_bf2_dif_pipe u_bf (
        .clk(clk), .rst_n(rst_n), .en(1'b1),
        .ar(sr_r[SR_LEN-1]), .ai(sr_i[SR_LEN-1]),
        .br(in_re),          .bi(in_im),
        .tw_k(tw_k),
        .sr(bf_sr), .si(bf_si), .qr(bf_qr), .qi(bf_qi)
    );

    integer k;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            in_cnt    <= 4'd0;
            in_v_d1   <= 1'b0;
            ph_d1     <= 1'b0;
            in_r_d1   <= 16'sd0; in_i_d1  <= 16'sd0;
            byp_r_d1  <= 16'sd0; byp_i_d1 <= 16'sd0;
            v_pipe    <= '0;
            out_valid <= 1'b0;
            out_re    <= 16'sd0; out_im   <= 16'sd0;
            for (k = 0; k < SR_LEN; k = k + 1) begin
                sr_r[k] <= 16'sd0; sr_i[k] <= 16'sd0;
            end
        end else begin
            // Advance counter while active or draining; reset to 0 when idle
            if (in_valid || (v_pipe != '0)) begin
                in_cnt <= in_cnt + 4'd1;
            end else begin
                in_cnt <= 4'd0;
            end

            v_pipe <= {v_pipe[D-1:0], in_valid};

            // Stage A registers
            in_v_d1  <= in_valid;
            ph_d1    <= phase;
            in_r_d1  <= in_re;
            in_i_d1  <= in_im;
            byp_r_d1 <= sr_r[SR_LEN-1];
            byp_i_d1 <= sr_i[SR_LEN-1];

            // Shift register advances every cycle:
            // ph_d1 == 0 -> push delayed input (in_r_d1, in_i_d1)
            // ph_d1 == 1 -> push butterfly diff*W (bf_qr, bf_qi)
            for (k = SR_LEN - 1; k > 0; k = k - 1) begin
                sr_r[k] <= sr_r[k-1];
                sr_i[k] <= sr_i[k-1];
            end
            if (ph_d1) begin
                sr_r[0] <= bf_qr;
                sr_i[0] <= bf_qi;
            end else begin
                sr_r[0] <= in_r_d1;
                sr_i[0] <= in_i_d1;
            end

            // Stage B output register
            out_valid <= v_pipe[D];
            if (ph_d1) begin
                out_re <= bf_sr;
                out_im <= bf_si;
            end else begin
                out_re <= byp_r_d1;
                out_im <= byp_i_d1;
            end
        end
    end
endmodule

// 1-cycle R2SDF stage for Stage 2 (D=2, twiddle 0/-j only) and Stage 3 (D=1, twiddle 0 only).
// Zero multipliers! Stage latency = D + 1 cycles.
module r2sdf_stage_trivial #(
    parameter int STAGE_S = 2   // 2 -> D=2, 3 -> D=1
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               in_valid,
    input  logic signed [15:0] in_re,
    input  logic signed [15:0] in_im,
    output logic               out_valid,
    output logic signed [15:0] out_re,
    output logic signed [15:0] out_im
);
    localparam int D      = 8 >> STAGE_S;
    localparam int PH_BIT = 3 - STAGE_S;

    logic [3:0]         in_cnt;
    logic               phase;
    logic signed [15:0] sr_r [0:D-1];
    logic signed [15:0] sr_i [0:D-1];
    logic [D-1:0]       v_pipe;
    logic [D-1:0]       v_pipe_next;

    generate
        if (D == 1) begin : g_vp1
            assign v_pipe_next = in_valid;
        end else begin : g_vpn
            assign v_pipe_next = {v_pipe[D-2:0], in_valid};
        end
    endgenerate

    assign phase = in_cnt[PH_BIT];

    logic [2:0] tw_k;
    always_comb begin
        if (STAGE_S == 2) tw_k = {in_cnt[0], 2'b00}; // 0 or 4 (-j)
        else              tw_k = 3'd0;               // +1 only
    end

    logic signed [15:0] bf_sr, bf_si, bf_qr, bf_qi;
    fft_bf2_dif u_bf (
        .ar(sr_r[D-1]), .ai(sr_i[D-1]),
        .br(in_re),     .bi(in_im),
        .tw_k(tw_k),
        .sr(bf_sr), .si(bf_si), .qr(bf_qr), .qi(bf_qi)
    );

    integer k;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            in_cnt    <= 4'd0;
            v_pipe    <= '0;
            out_valid <= 1'b0;
            out_re    <= 16'sd0; out_im <= 16'sd0;
            for (k = 0; k < D; k = k + 1) begin
                sr_r[k] <= 16'sd0; sr_i[k] <= 16'sd0;
            end
        end else begin
            if (in_valid || (v_pipe != '0)) begin
                in_cnt <= in_cnt + 4'd1;
            end else begin
                in_cnt <= 4'd0;
            end

            v_pipe <= v_pipe_next;

            for (k = D - 1; k > 0; k = k - 1) begin
                sr_r[k] <= sr_r[k-1];
                sr_i[k] <= sr_i[k-1];
            end
            if (phase) begin
                sr_r[0] <= bf_qr;
                sr_i[0] <= bf_qi;
                out_re  <= bf_sr;
                out_im  <= bf_si;
            end else begin
                sr_r[0] <= in_re;
                sr_i[0] <= in_im;
                out_re  <= sr_r[D-1];
                out_im  <= sr_i[D-1];
            end
            out_valid <= v_pipe[D-1];
        end
    end
endmodule

module d2_fft16_r2sdf (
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
    assign in_ready = 1'b1;

    logic               v0, v1, v2, v3;
    logic signed [15:0] r0, i0, r1, i1, r2, i2, r3, i3;

    r2sdf_stage_pipe    #(.STAGE_S(0)) u_s0 (.clk(clk), .rst_n(rst_n), .in_valid(in_valid), .in_re(in_re), .in_im(in_im), .out_valid(v0), .out_re(r0), .out_im(i0));
    r2sdf_stage_pipe    #(.STAGE_S(1)) u_s1 (.clk(clk), .rst_n(rst_n), .in_valid(v0),       .in_re(r0),    .in_im(i0),    .out_valid(v1), .out_re(r1), .out_im(i1));
    r2sdf_stage_trivial #(.STAGE_S(2)) u_s2 (.clk(clk), .rst_n(rst_n), .in_valid(v1),       .in_re(r1),    .in_im(i1),    .out_valid(v2), .out_re(r2), .out_im(i2));
    r2sdf_stage_trivial #(.STAGE_S(3)) u_s3 (.clk(clk), .rst_n(rst_n), .in_valid(v2),       .in_re(r2),    .in_im(i2),    .out_valid(v3), .out_re(r3), .out_im(i3));

    // Ping-pong 16-word bit-reversal output reorder buffer (32 complex words)
    logic signed [15:0] reord_r [0:1][0:15];
    logic signed [15:0] reord_i [0:1][0:15];
    logic       wr_bank, rd_active, rd_bank;
    logic [3:0] wr_idx, rd_idx;

    function automatic logic [3:0] bitrev4(input logic [3:0] x);
        bitrev4 = {x[0], x[1], x[2], x[3]};
    endfunction

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_bank   <= 1'b0;
            wr_idx    <= 4'd0;
            rd_active <= 1'b0;
            rd_bank   <= 1'b0;
            rd_idx    <= 4'd0;
            out_valid <= 1'b0;
            out_last  <= 1'b0;
            out_re    <= 16'sd0;
            out_im    <= 16'sd0;
        end else begin
            out_valid <= 1'b0;
            out_last  <= 1'b0;

            if (v3) begin
                reord_r[wr_bank][wr_idx] <= r3;
                reord_i[wr_bank][wr_idx] <= i3;
                if (wr_idx == 4'd15) begin
                    wr_idx    <= 4'd0;
                    wr_bank   <= ~wr_bank;
                    rd_active <= 1'b1;
                    rd_bank   <= wr_bank;
                    rd_idx    <= 4'd0;
                end else begin
                    wr_idx <= wr_idx + 4'd1;
                end
            end

            if (rd_active) begin
                out_valid <= 1'b1;
                out_re    <= reord_r[rd_bank][bitrev4(rd_idx)];
                out_im    <= reord_i[rd_bank][bitrev4(rd_idx)];
                if (rd_idx == 4'd15) begin
                    out_last <= 1'b1;
                    // If a new frame finished on this exact cycle, keep rd_active high (handled by v3 above)
                    if (!(v3 && (wr_idx == 4'd15))) begin
                        rd_active <= 1'b0;
                    end
                    rd_idx <= 4'd0;
                end else begin
                    rd_idx <= rd_idx + 4'd1;
                end
            end
        end
    end
endmodule
