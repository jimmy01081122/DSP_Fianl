`timescale 1ns/1ps
// A1: Bit-serial MAC (activation bit-serial LSB-first, weight parallel).
// Supports INT8 (prec_mode=0, 8 cyc/MAC), INT4 (prec_mode=1, 4 cyc/MAC), INT2 (prec_mode=2, 2 cyc/MAC).
// Two's complement handled by subtracting the MSB partial product.
module a1_mac_bitserial (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               start,
    input  logic [1:0]         prec_mode,
    input  logic [7:0]         vec_len,
    input  logic               in_valid,
    output logic               in_ready,
    input  logic signed [7:0]  a_in,
    input  logic signed [7:0]  b_in,
    output logic               busy,
    output logic               done,
    output logic signed [31:0] acc_out,
    output logic [15:0]        cycle_cnt
);
    logic [7:0]         rem_cnt;
    logic [2:0]         max_bit;
    logic [2:0]         bit_idx;
    logic               elem_active;
    logic [7:0]         a_shift;
    logic signed [15:0] b_shift;
    logic signed [31:0] acc_reg;
    logic               done_reg;
    logic [15:0]        cyc_reg;

    assign in_ready  = busy && !elem_active && (rem_cnt != 8'd0);
    assign acc_out   = acc_reg;
    assign done      = done_reg;
    assign cycle_cnt = cyc_reg;

    logic signed [15:0] b_in_sext;
    assign b_in_sext = {{8{b_in[7]}}, b_in};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            busy        <= 1'b0;
            rem_cnt     <= 8'd0;
            max_bit     <= 3'd7;
            bit_idx     <= 3'd0;
            elem_active <= 1'b0;
            a_shift     <= 8'd0;
            b_shift     <= 16'sd0;
            acc_reg     <= 32'sd0;
            done_reg    <= 1'b0;
            cyc_reg     <= 16'd0;
        end else begin
            done_reg <= 1'b0;

            if (busy) begin
                cyc_reg <= cyc_reg + 16'd1;
            end

            if (!busy && start) begin
                busy        <= 1'b1;
                rem_cnt     <= vec_len;
                elem_active <= 1'b0;
                bit_idx     <= 3'd0;
                acc_reg     <= 32'sd0;
                cyc_reg     <= 16'd0;
                case (prec_mode)
                    2'd0: max_bit <= 3'd7; // INT8: bits 0..7
                    2'd1: max_bit <= 3'd3; // INT4: bits 0..3
                    2'd2: max_bit <= 3'd1; // INT2: bits 0..1
                    default: max_bit <= 3'd7;
                endcase
            end else if (busy) begin
                if (!elem_active) begin
                    // Cycle 0 of an element: process LSB immediately (never sign bit since B >= 2)
                    if (in_valid && in_ready) begin
                        if (a_in[0]) begin
                            acc_reg <= acc_reg + {{16{b_in_sext[15]}}, b_in_sext};
                        end
                        a_shift     <= {1'b0, a_in[7:1]};
                        b_shift     <= b_in_sext <<< 1;
                        bit_idx     <= 3'd1;
                        elem_active <= 1'b1;
                    end
                end else begin
                    // Remaining bits 1..max_bit
                    if (bit_idx == max_bit) begin
                        // Sign bit: subtract shifted weight if sign bit is 1
                        if (a_shift[0]) begin
                            acc_reg <= acc_reg - {{16{b_shift[15]}}, b_shift};
                        end
                        elem_active <= 1'b0;
                        if (rem_cnt == 8'd1) begin
                            rem_cnt  <= 8'd0;
                            busy     <= 1'b0;
                            done_reg <= 1'b1;
                        end else begin
                            rem_cnt <= rem_cnt - 8'd1;
                        end
                    end else begin
                        if (a_shift[0]) begin
                            acc_reg <= acc_reg + {{16{b_shift[15]}}, b_shift};
                        end
                        a_shift <= {1'b0, a_shift[7:1]};
                        b_shift <= b_shift <<< 1;
                        bit_idx <= bit_idx + 3'd1;
                    end
                end
            end
        end
    end
endmodule
