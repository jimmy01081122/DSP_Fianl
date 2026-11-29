`timescale 1ns/1ps
// Pipelined 2-stage version of fft_bf2_dif (identical bit-exact arithmetic & rounding).
// Stage 1 (registered): add/sub + /2 scaling + saturation -> sr_s1, si_s1, dr_s1, di_s1, tw_s1
// Stage 2 (combinational from s1 regs -> registered by caller): complex twiddle multiply + saturation.
module fft_bf2_dif_pipe (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               en,
    input  logic signed [15:0] ar,
    input  logic signed [15:0] ai,
    input  logic signed [15:0] br,
    input  logic signed [15:0] bi,
    input  logic [2:0]         tw_k,
    output logic signed [15:0] sr,
    output logic signed [15:0] si,
    output logic signed [15:0] qr,
    output logic signed [15:0] qi
);
    function automatic logic signed [15:0] sat16_from_18(input logic signed [17:0] x);
        if (x > 18'sd32767)       sat16_from_18 = 16'sd32767;
        else if (x < -18'sd32768) sat16_from_18 = -16'sd32768;
        else                      sat16_from_18 = x[15:0];
    endfunction

    function automatic logic signed [15:0] sat16_from_20(input logic signed [19:0] x);
        if (x > 20'sd32767)       sat16_from_20 = 16'sd32767;
        else if (x < -20'sd32768) sat16_from_20 = -16'sd32768;
        else                      sat16_from_20 = x[15:0];
    endfunction

    // Stage 1: add/sub + /2 scaling
    logic signed [17:0] sum_r, sum_i, dif_r, dif_i;
    logic signed [15:0] sr_r, si_r, dr_r, di_r;
    logic [2:0]         tw_r;

    always_comb begin
        sum_r = ($signed({{2{ar[15]}}, ar}) + $signed({{2{br[15]}}, br}) + 18'sd1) >>> 1;
        sum_i = ($signed({{2{ai[15]}}, ai}) + $signed({{2{bi[15]}}, bi}) + 18'sd1) >>> 1;
        dif_r = ($signed({{2{ar[15]}}, ar}) - $signed({{2{br[15]}}, br}) + 18'sd1) >>> 1;
        dif_i = ($signed({{2{ai[15]}}, ai}) - $signed({{2{bi[15]}}, bi}) + 18'sd1) >>> 1;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sr_r <= 16'sd0; si_r <= 16'sd0;
            dr_r <= 16'sd0; di_r <= 16'sd0;
            tw_r <= 3'd0;
        end else if (en) begin
            sr_r <= sat16_from_18(sum_r);
            si_r <= sat16_from_18(sum_i);
            dr_r <= sat16_from_18(dif_r);
            di_r <= sat16_from_18(dif_i);
            tw_r <= tw_k;
        end
    end

    // Stage 2: twiddle multiply (combinational output -> registered at caller's write/output FF)
    logic signed [15:0] wr, wi;
    logic signed [33:0] pr, pi;
    logic signed [19:0] pr_s, pi_s;

    always_comb begin
        case (tw_r)
            3'd0: begin wr =  16'sd32767; wi =  16'sd0;     end
            3'd1: begin wr =  16'sd30274; wi = -16'sd12540; end
            3'd2: begin wr =  16'sd23170; wi = -16'sd23170; end
            3'd3: begin wr =  16'sd12540; wi = -16'sd30274; end
            3'd4: begin wr =  16'sd0;     wi = -16'sd32768; end
            3'd5: begin wr = -16'sd12540; wi = -16'sd30274; end
            3'd6: begin wr = -16'sd23170; wi = -16'sd23170; end
            3'd7: begin wr = -16'sd30274; wi = -16'sd12540; end
        endcase

        sr   = sr_r;
        si   = si_r;
        pr   = (dr_r * wr) - (di_r * wi);
        pi   = (dr_r * wi) + (di_r * wr);
        pr_s = (pr + 34'sd16384) >>> 15;
        pi_s = (pi + 34'sd16384) >>> 15;

        if (tw_r == 3'd0) begin
            qr = dr_r;
            qi = di_r;
        end else if (tw_r == 3'd4) begin
            qr = di_r;
            qi = (dr_r == -16'sd32768) ? 16'sd32767 : -dr_r;
        end else begin
            qr = sat16_from_20(pr_s);
            qi = sat16_from_20(pi_s);
        end
    end
endmodule
