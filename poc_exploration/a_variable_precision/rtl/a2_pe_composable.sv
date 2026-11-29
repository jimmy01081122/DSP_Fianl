`timescale 1ns/1ps
// A2: Spatially composable Bit-Fusion-style low-bit PE.
// Uses a 4x4 grid of 2b x 2b signed/unsigned-configurable bit-bricks (16 bricks total):
//   - prec_mode == 0 (INT8): 1 lane / beat  (all 16 bricks recompose 1x 8b*8b signed product)
//   - prec_mode == 1 (INT4): 4 lanes / beat (4x 2x2 brick clusters compute 4x 4b*4b signed products)
//   - prec_mode == 2 (INT2): 16 lanes / beat (16 independent 2b*2b signed products)
// All lanes are reduced and accumulated in a 2-stage pipeline (II = 1 beat/cycle).
module a2_pe_composable (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               start,
    input  logic [1:0]         prec_mode,
    input  logic [7:0]         vec_len,     // scalar MAC count (multiple of 1/4/16 per mode)
    input  logic               in_valid,
    output logic               in_ready,
    input  logic [31:0]        a_data,      // packed: INT8[7:0], INT4 4x4b[15:0], INT2 16x2b[31:0]
    input  logic [31:0]        b_data,
    output logic               busy,
    output logic               done,
    output logic signed [31:0] acc_out,
    output logic [15:0]        cycle_cnt
);
    logic [1:0]         mode_reg;
    logic [7:0]         beats_rem;
    logic               draining;
    logic               done_reg;
    logic [15:0]        cyc_reg;
    logic signed [31:0] acc_reg;

    // Pipeline stage 1: 16 shifted brick outputs (each fits in signed 18-bit: max 9 << 12 = 36864, min -6 << 12 = -24576)
    logic signed [17:0] brick_shifted_reg [0:15];
    logic               s1_valid;
    logic               s1_last;

    // Pipeline stage 2: 4 partial sums (sum of 4 bricks each -> 20-bit signed)
    logic signed [19:0] quad_sum_reg [0:3];
    logic               s2_valid;
    logic               s2_last;

    assign in_ready  = busy && !draining;
    assign acc_out   = acc_reg;
    assign done      = done_reg;
    assign cycle_cnt = cyc_reg;

    // Combinational 16-brick array with dynamic operand routing, sign flags, and shift weights
    logic signed [17:0] brick_shifted_comb [0:15];

    genvar gi, gj;
    generate
        for (gi = 0; gi < 4; gi = gi + 1) begin : gen_row
            for (gj = 0; gj < 4; gj = gj + 1) begin : gen_col
                localparam int IDX = gi * 4 + gj;
                // INT4 cluster mapping: cluster_id = (gi/2)*2 + (gj/2), local (li, lj) = (gi%2, gj%2)
                localparam int CLUST_ID = (gi / 2) * 2 + (gj / 2);
                localparam int LI       = gi % 2;
                localparam int LJ       = gj % 2;
                localparam int SH_INT8  = 2 * gi + 2 * gj;
                localparam int SH_INT4  = 2 * LI + 2 * LJ;

                logic [1:0]        a2, b2;
                logic              sa, sb;
                logic signed [2:0] a3, b3;
                logic signed [5:0] prod6;
                logic signed [17:0] p_ext;

                always_comb begin
                    case (mode_reg)
                        2'd0: begin // INT8: 1 lane
                            a2 = a_data[2*gi +: 2];
                            b2 = b_data[2*gj +: 2];
                            sa = (gi == 3);
                            sb = (gj == 3);
                        end
                        2'd1: begin // INT4: 4 lanes
                            a2 = a_data[4*CLUST_ID + 2*LI +: 2];
                            b2 = b_data[4*CLUST_ID + 2*LJ +: 2];
                            sa = (LI == 1);
                            sb = (LJ == 1);
                        end
                        default: begin // INT2: 16 lanes
                            a2 = a_data[2*IDX +: 2];
                            b2 = b_data[2*IDX +: 2];
                            sa = 1'b1;
                            sb = 1'b1;
                        end
                    endcase

                    a3    = sa ? {a2[1], a2} : {1'b0, a2};
                    b3    = sb ? {b2[1], b2} : {1'b0, b2};
                    prod6 = a3 * b3;
                    p_ext = {{12{prod6[5]}}, prod6};

                    case (mode_reg)
                        2'd0:    brick_shifted_comb[IDX] = p_ext <<< SH_INT8;
                        2'd1:    brick_shifted_comb[IDX] = p_ext <<< SH_INT4;
                        default: brick_shifted_comb[IDX] = p_ext;
                    endcase
                end
            end
        end
    endgenerate

    integer k;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            busy      <= 1'b0;
            draining  <= 1'b0;
            mode_reg  <= 2'd0;
            beats_rem <= 8'd0;
            s1_valid  <= 1'b0;
            s1_last   <= 1'b0;
            s2_valid  <= 1'b0;
            s2_last   <= 1'b0;
            done_reg  <= 1'b0;
            cyc_reg   <= 16'd0;
            acc_reg   <= 32'sd0;
            for (k = 0; k < 16; k = k + 1) brick_shifted_reg[k] <= 18'sd0;
            for (k = 0; k < 4;  k = k + 1) quad_sum_reg[k]      <= 20'sd0;
        end else begin
            done_reg <= 1'b0;
            s1_valid <= 1'b0;
            s1_last  <= 1'b0;
            s2_valid <= 1'b0;
            s2_last  <= 1'b0;

            if (busy) begin
                cyc_reg <= cyc_reg + 16'd1;
            end

            if (!busy && start) begin
                busy     <= 1'b1;
                draining <= 1'b0;
                mode_reg <= prec_mode;
                acc_reg  <= 32'sd0;
                cyc_reg  <= 16'd0;
                case (prec_mode)
                    2'd0:    beats_rem <= vec_len;            // 1 MAC/beat
                    2'd1:    beats_rem <= vec_len >> 2;       // 4 MAC/beat
                    2'd2:    beats_rem <= vec_len >> 4;       // 16 MAC/beat
                    default: beats_rem <= vec_len;
                endcase
            end else if (busy) begin
                // Stage 1: brick products + shift
                if (in_valid && in_ready) begin
                    for (k = 0; k < 16; k = k + 1) begin
                        brick_shifted_reg[k] <= brick_shifted_comb[k];
                    end
                    s1_valid <= 1'b1;
                    if (beats_rem == 8'd1) begin
                        s1_last   <= 1'b1;
                        draining  <= 1'b1;
                        beats_rem <= 8'd0;
                    end else begin
                        beats_rem <= beats_rem - 8'd1;
                    end
                end

                // Stage 2: 4-way partial reduction
                if (s1_valid) begin
                    s2_valid <= 1'b1;
                    s2_last  <= s1_last;
                    for (k = 0; k < 4; k = k + 1) begin
                        quad_sum_reg[k] <=
                            {{2{brick_shifted_reg[4*k+0][17]}}, brick_shifted_reg[4*k+0]} +
                            {{2{brick_shifted_reg[4*k+1][17]}}, brick_shifted_reg[4*k+1]} +
                            {{2{brick_shifted_reg[4*k+2][17]}}, brick_shifted_reg[4*k+2]} +
                            {{2{brick_shifted_reg[4*k+3][17]}}, brick_shifted_reg[4*k+3]};
                    end
                end

                // Stage 3: final 4-way sum + accumulate
                if (s2_valid) begin
                    acc_reg <= acc_reg +
                        {{12{quad_sum_reg[0][19]}}, quad_sum_reg[0]} +
                        {{12{quad_sum_reg[1][19]}}, quad_sum_reg[1]} +
                        {{12{quad_sum_reg[2][19]}}, quad_sum_reg[2]} +
                        {{12{quad_sum_reg[3][19]}}, quad_sum_reg[3]};
                    if (s2_last) begin
                        busy     <= 1'b0;
                        draining <= 1'b0;
                        done_reg <= 1'b1;
                    end
                end
            end
        end
    end
endmodule
