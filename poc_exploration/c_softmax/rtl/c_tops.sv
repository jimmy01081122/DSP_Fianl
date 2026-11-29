`timescale 1ns/1ps
// Concrete top-level wrappers for Topic C OOC synthesis & P&R comparison (identical N=16/64 interface).
module c0_softmax_lut64 (
    input  logic               clk, rst_n, start, in_valid,
    input  logic [6:0]         cfg_n,
    input  logic signed [15:0] x_in,
    output logic               in_ready, out_valid, busy, done,
    output logic [15:0]        p_out, first_out_cyc, cycle_cnt
);
    softmax_core #(.EXP_MODE(0), .MAX_N(64)) u_core (.*);
endmodule

module c0_softmax_lut256 (
    input  logic               clk, rst_n, start, in_valid,
    input  logic [6:0]         cfg_n,
    input  logic signed [15:0] x_in,
    output logic               in_ready, out_valid, busy, done,
    output logic [15:0]        p_out, first_out_cyc, cycle_cnt
);
    softmax_core #(.EXP_MODE(1), .MAX_N(64)) u_core (.*);
endmodule

module c1_softmax_pwl8 (
    input  logic               clk, rst_n, start, in_valid,
    input  logic [6:0]         cfg_n,
    input  logic signed [15:0] x_in,
    output logic               in_ready, out_valid, busy, done,
    output logic [15:0]        p_out, first_out_cyc, cycle_cnt
);
    softmax_core #(.EXP_MODE(3), .MAX_N(64)) u_core (.*);
endmodule

module c1_softmax_pwl16 (
    input  logic               clk, rst_n, start, in_valid,
    input  logic [6:0]         cfg_n,
    input  logic signed [15:0] x_in,
    output logic               in_ready, out_valid, busy, done,
    output logic [15:0]        p_out, first_out_cyc, cycle_cnt
);
    softmax_core #(.EXP_MODE(4), .MAX_N(64)) u_core (.*);
endmodule
