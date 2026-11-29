`timescale 1ns/1ps
// A0 (DSP-forced variant): identical functionality to a0_mac_par8, with (* use_dsp = "yes" *)
// to evaluate DSP48E1 inference vs fabric-only LUT mapping on XC7Z020.
module a0_mac_par8_dsp (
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
    (* use_dsp = "yes" *) logic signed [31:0] acc_reg;
    logic               done_reg;
    logic [15:0]        cyc_reg;
    logic               pipe_valid;
    logic               pipe_last;
    (* use_dsp = "yes" *) logic signed [15:0] prod_reg;
    logic               draining;

    assign in_ready  = busy && !draining;
    assign acc_out   = acc_reg;
    assign done      = done_reg;
    assign cycle_cnt = cyc_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            busy       <= 1'b0;
            draining   <= 1'b0;
            rem_cnt    <= 8'd0;
            acc_reg    <= 32'sd0;
            prod_reg   <= 16'sd0;
            pipe_valid <= 1'b0;
            pipe_last  <= 1'b0;
            done_reg   <= 1'b0;
            cyc_reg    <= 16'd0;
        end else begin
            done_reg   <= 1'b0;
            pipe_valid <= 1'b0;
            pipe_last  <= 1'b0;

            if (busy) begin
                cyc_reg <= cyc_reg + 16'd1;
            end

            if (!busy && start) begin
                busy     <= 1'b1;
                draining <= 1'b0;
                rem_cnt  <= vec_len;
                acc_reg  <= 32'sd0;
                cyc_reg  <= 16'd0;
            end else if (busy) begin
                if (in_valid && in_ready) begin
                    prod_reg   <= a_in * b_in;
                    pipe_valid <= 1'b1;
                    if (rem_cnt == 8'd1) begin
                        pipe_last <= 1'b1;
                        draining  <= 1'b1;
                        rem_cnt   <= 8'd0;
                    end else begin
                        rem_cnt <= rem_cnt - 8'd1;
                    end
                end
                if (pipe_valid) begin
                    acc_reg <= acc_reg + {{16{prod_reg[15]}}, prod_reg};
                    if (pipe_last) begin
                        busy     <= 1'b0;
                        draining <= 1'b0;
                        done_reg <= 1'b1;
                    end
                end
            end
        end
    end
endmodule
