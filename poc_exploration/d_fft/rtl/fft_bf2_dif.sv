`timescale 1ns/1ps
// Shared Radix-2 DIF Fixed-Point Butterfly (Q1.15, per-stage /2 scaling, round-half-up, saturation).
// Exact +1 (tw_k=0) and -j (tw_k=4) bypass; identical across D0, D1, and D2.
module fft_bf2_dif (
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

    // Twiddle ROM W_16^k = cos(2*pi*k/16) - j*sin(2*pi*k/16) in signed Q1.15
    logic signed [15:0] wr, wi;
    always_comb begin
        case (tw_k)
            3'd0: begin wr =  16'sd32767; wi =  16'sd0;     end // bypassed
            3'd1: begin wr =  16'sd30274; wi = -16'sd12540; end
            3'd2: begin wr =  16'sd23170; wi = -16'sd23170; end
            3'd3: begin wr =  16'sd12540; wi = -16'sd30274; end
            3'd4: begin wr =  16'sd0;     wi = -16'sd32768; end // bypassed
            3'd5: begin wr = -16'sd12540; wi = -16'sd30274; end
            3'd6: begin wr = -16'sd23170; wi = -16'sd23170; end
            3'd7: begin wr = -16'sd30274; wi = -16'sd12540; end
        endcase
    end

    logic signed [17:0] sum_r, sum_i, dif_r, dif_i;
    logic signed [15:0] dr, di;
    logic signed [33:0] pr, pi;
    logic signed [19:0] pr_s, pi_s;

    always_comb begin
        sum_r = ($signed({{2{ar[15]}}, ar}) + $signed({{2{br[15]}}, br}) + 18'sd1) >>> 1;
        sum_i = ($signed({{2{ai[15]}}, ai}) + $signed({{2{bi[15]}}, bi}) + 18'sd1) >>> 1;
        dif_r = ($signed({{2{ar[15]}}, ar}) - $signed({{2{br[15]}}, br}) + 18'sd1) >>> 1;
        dif_i = ($signed({{2{ai[15]}}, ai}) - $signed({{2{bi[15]}}, bi}) + 18'sd1) >>> 1;

        sr = sat16_from_18(sum_r);
        si = sat16_from_18(sum_i);
        dr = sat16_from_18(dif_r);
        di = sat16_from_18(dif_i);

        pr   = (dr * wr) - (di * wi);
        pi   = (dr * wi) + (di * wr);
        pr_s = (pr + 34'sd16384) >>> 15;
        pi_s = (pi + 34'sd16384) >>> 15;

        if (tw_k == 3'd0) begin
            qr = dr;
            qi = di;
        end else if (tw_k == 3'd4) begin
            qr = di;
            qi = (dr == -16'sd32768) ? 16'sd32767 : -dr;
        end else begin
            qr = sat16_from_20(pr_s);
            qi = sat16_from_20(pi_s);
        end
    end
endmodule
