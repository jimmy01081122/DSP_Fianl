`timescale 1ns/1ps
// Shared Softmax Hardware Accelerator core for Topic C.
// EXP_MODE:
//   0 = C0 LUT-64
//   1 = C0 LUT-256
//   2 = C1 PWL-4
//   3 = C1 PWL-8
//   4 = C1 PWL-16
// All variants share identical max-finding, 17-bit diff + [-8,0] clipping,
// 24-bit sum accumulation, and 16-cycle restoring fixed-point divider.
module softmax_core #(
    parameter int EXP_MODE = 1,
    parameter int MAX_N    = 64
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               start,
    input  logic [6:0]         cfg_n,        // vector length (1..MAX_N)
    input  logic               in_valid,
    output logic               in_ready,
    input  logic signed [15:0] x_in,         // signed Q8.8
    output logic               out_valid,
    output logic [15:0]        p_out,        // unsigned Q1.15 (1.0 = 32768)
    output logic               busy,
    output logic               done,
    output logic [15:0]        first_out_cyc,
    output logic [15:0]        cycle_cnt
);
    import softmax_exp_pkg::*;

    localparam int ADDR_W = $clog2(MAX_N);

    typedef enum logic [2:0] {
        ST_IDLE    = 3'd0,
        ST_LOAD    = 3'd1,
        ST_EXP     = 3'd2,
        ST_EXP_DRAIN = 3'd3,
        ST_NORM_LD = 3'd4,
        ST_NORM_DIV = 3'd5
    } state_t;

    state_t state;
    logic [6:0]         n_reg;
    logic [ADDR_W:0]    idx;
    logic signed [15:0] x_buf [0:MAX_N-1];
    logic [15:0]        e_buf [0:MAX_N-1];
    logic signed [15:0] x_max;
    logic [23:0]        sum_exp;

    // 1-stage pipelined exp approximation registers
    logic               exp_v1;
    logic [ADDR_W-1:0]  exp_idx1;
    logic [15:0]        exp_val1;

    // Shared 16-cycle restoring fixed-point divider registers
    // Computes q = min(32768, ((e_i << 15) + (sum >> 1)) / sum)
    logic [24:0]        div_rem;
    logic [15:0]        div_low;   // remaining lower 16 bits of 32-bit numerator
    logic [15:0]        div_quot;
    logic [3:0]         div_step;
    logic               first_seen;
    logic [15:0]        cyc_reg;
    logic [15:0]        first_cyc_reg;

    assign in_ready      = (state == ST_LOAD);
    assign busy          = (state != ST_IDLE);
    assign cycle_cnt     = cyc_reg;
    assign first_out_cyc = first_cyc_reg;

    // Combinational diff and exp approximation from x_buf[idx]
    logic signed [16:0] diff_raw;
    logic [11:0]        u_mag;
    logic [15:0]        exp_raw_val;
    logic [15:0]        exp_comb;

    always_comb begin
        diff_raw = {x_buf[idx[ADDR_W-1:0]][15], x_buf[idx[ADDR_W-1:0]]} - {x_max[15], x_max};
        u_mag    = (diff_raw < 17'sd0) ? (-diff_raw[11:0]) : 12'd0;
    end

    generate
        if (EXP_MODE == 0) begin : g_lut64
            logic [5:0] lut_idx;
            always_comb begin
                lut_idx     = (u_mag - 12'd1) >> 5;
                exp_raw_val = LUT64_TBL[lut_idx];
            end
        end else if (EXP_MODE == 1) begin : g_lut256
            logic [7:0] lut_idx;
            always_comb begin
                lut_idx     = (u_mag - 12'd1) >> 3;
                exp_raw_val = LUT256_TBL[lut_idx];
            end
        end else if (EXP_MODE == 2) begin : g_pwl4
            logic [1:0]         seg;
            logic [8:0]         frac;
            logic [24:0]        prod;
            logic [15:0]        drop;
            logic signed [17:0] res;
            always_comb begin
                if (u_mag >= 12'd2048) begin
                    seg  = 2'd3;
                    frac = 9'd511;
                end else begin
                    seg  = u_mag[10:9];
                    frac = u_mag[8:0];
                end
                prod        = PWL4_SLOPE[seg] * frac;
                drop        = (prod + 25'd256) >> 9;
                res         = $signed({2'b0, PWL4_INTER[seg]}) - $signed({2'b0, drop});
                exp_raw_val = (res < 18'sd0) ? 16'd0 : (res > 18'sd32768 ? 16'd32768 : res[15:0]);
            end
        end else if (EXP_MODE == 3) begin : g_pwl8
            logic [2:0]         seg;
            logic [7:0]         frac;
            logic [23:0]        prod;
            logic [15:0]        drop;
            logic signed [17:0] res;
            always_comb begin
                if (u_mag >= 12'd2048) begin
                    seg  = 3'd7;
                    frac = 8'd255;
                end else begin
                    seg  = u_mag[10:8];
                    frac = u_mag[7:0];
                end
                prod        = PWL8_SLOPE[seg] * frac;
                drop        = (prod + 24'd128) >> 8;
                res         = $signed({2'b0, PWL8_INTER[seg]}) - $signed({2'b0, drop});
                exp_raw_val = (res < 18'sd0) ? 16'd0 : (res > 18'sd32768 ? 16'd32768 : res[15:0]);
            end
        end else begin : g_pwl16
            logic [3:0]         seg;
            logic [6:0]         frac;
            logic [22:0]        prod;
            logic [15:0]        drop;
            logic signed [17:0] res;
            always_comb begin
                if (u_mag >= 12'd2048) begin
                    seg  = 4'd15;
                    frac = 7'd127;
                end else begin
                    seg  = u_mag[10:7];
                    frac = u_mag[6:0];
                end
                prod        = PWL16_SLOPE[seg] * frac;
                drop        = (prod + 23'd64) >> 7;
                res         = $signed({2'b0, PWL16_INTER[seg]}) - $signed({2'b0, drop});
                exp_raw_val = (res < 18'sd0) ? 16'd0 : (res > 18'sd32768 ? 16'd32768 : res[15:0]);
            end
        end
    endgenerate

    always_comb begin
        if (diff_raw < -17'sd2048) begin
            exp_comb = 16'd0;
        end else if (diff_raw >= 17'sd0) begin
            exp_comb = 16'd32768;
        end else begin
            exp_comb = exp_raw_val;
        end
    end

    // Divider step combinational logic
    logic [24:0] div_rem_shift;
    logic        div_ge;
    logic [24:0] div_rem_next;
    logic [15:0] div_quot_next;
    always_comb begin
        div_rem_shift = {div_rem[23:0], div_low[15]};
        div_ge        = (div_rem_shift >= {1'b0, sum_exp});
        div_rem_next  = div_ge ? (div_rem_shift - {1'b0, sum_exp}) : div_rem_shift;
        div_quot_next = {div_quot[14:0], div_ge};
    end

    logic [31:0] norm_num;
    assign norm_num = ({1'b0, e_buf[idx[ADDR_W-1:0]], 15'd0}) + {9'd0, sum_exp[23:1]};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state         <= ST_IDLE;
            n_reg         <= 7'd0;
            idx           <= '0;
            x_max         <= -16'sd32768;
            sum_exp       <= 24'd0;
            exp_v1        <= 1'b0;
            exp_idx1      <= '0;
            exp_val1      <= 16'd0;
            div_rem       <= 25'd0;
            div_low       <= 16'd0;
            div_quot      <= 16'd0;
            div_step      <= 4'd0;
            out_valid     <= 1'b0;
            p_out         <= 16'd0;
            done          <= 1'b0;
            first_seen    <= 1'b0;
            cyc_reg       <= 16'd0;
            first_cyc_reg <= 16'd0;
        end else begin
            out_valid <= 1'b0;
            done      <= 1'b0;

            if (state != ST_IDLE) begin
                cyc_reg <= cyc_reg + 16'd1;
            end

            case (state)
                ST_IDLE: begin
                    if (start) begin
                        n_reg         <= cfg_n;
                        idx           <= '0;
                        x_max         <= -16'sd32768;
                        sum_exp       <= 24'd0;
                        exp_v1        <= 1'b0;
                        first_seen    <= 1'b0;
                        cyc_reg       <= 16'd0;
                        first_cyc_reg <= 16'd0;
                        state         <= ST_LOAD;
                    end
                end

                ST_LOAD: begin
                    if (in_valid) begin
                        x_buf[idx[ADDR_W-1:0]] <= x_in;
                        if ((idx == '0) || (x_in > x_max)) begin
                            x_max <= x_in;
                        end
                        if (idx + 1 == n_reg) begin
                            idx    <= '0;
                            exp_v1 <= 1'b0;
                            state  <= ST_EXP;
                        end else begin
                            idx <= idx + 1'b1;
                        end
                    end
                end

                ST_EXP: begin
                    // Stage 1: compute exp_comb -> exp_val1
                    exp_v1   <= 1'b1;
                    exp_idx1 <= idx[ADDR_W-1:0];
                    exp_val1 <= exp_comb;

                    // Stage 2: commit previous exp_val1 to e_buf and sum_exp
                    if (exp_v1) begin
                        e_buf[exp_idx1] <= exp_val1;
                        sum_exp         <= sum_exp + {8'd0, exp_val1};
                    end

                    if (idx + 1 == n_reg) begin
                        state <= ST_EXP_DRAIN;
                    end else begin
                        idx <= idx + 1'b1;
                    end
                end

                ST_EXP_DRAIN: begin
                    if (exp_v1) begin
                        e_buf[exp_idx1] <= exp_val1;
                        sum_exp         <= sum_exp + {8'd0, exp_val1};
                        exp_v1          <= 1'b0;
                    end
                    idx   <= '0;
                    state <= ST_NORM_LD;
                end

                ST_NORM_LD: begin
                    div_rem  <= {9'd0, norm_num[31:16]};
                    div_low  <= norm_num[15:0];
                    div_quot <= 16'd0;
                    div_step <= 4'd0;
                    state    <= ST_NORM_DIV;
                end

                ST_NORM_DIV: begin
                    div_rem  <= div_rem_next;
                    div_low  <= {div_low[14:0], 1'b0};
                    div_quot <= div_quot_next;
                    if (div_step == 4'd15) begin
                        out_valid <= 1'b1;
                        p_out     <= (div_quot_next > 16'd32768) ? 16'd32768 : div_quot_next;
                        if (!first_seen) begin
                            first_seen    <= 1'b1;
                            first_cyc_reg <= cyc_reg + 16'd1;
                        end
                        if (idx + 1 == n_reg) begin
                            done  <= 1'b1;
                            state <= ST_IDLE;
                        end else begin
                            idx   <= idx + 1'b1;
                            state <= ST_NORM_LD;
                        end
                    end else begin
                        div_step <= div_step + 4'd1;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
