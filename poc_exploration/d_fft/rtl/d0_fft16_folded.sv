`timescale 1ns/1ps
// D0: Iterative / Folded N=16 Radix-2 DIF FFT.
// Reuses 1 pipelined complex butterfly across all 4 stages x 8 butterflies (36 calc cycles).
// Includes natural-order input load (16 cyc) and bit-reversed natural-order output unload (16 cyc).
module d0_fft16_folded (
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
    typedef enum logic [1:0] {
        ST_LOAD   = 2'd0,
        ST_CALC   = 2'd1,
        ST_UNLOAD = 2'd2
    } state_t;

    state_t state;
    logic signed [15:0] ram_r [0:15];
    logic signed [15:0] ram_i [0:15];
    logic [3:0]         io_idx;
    logic [1:0]         stg;
    logic [3:0]         bf_step; // 0..7 issue, 8 drain last butterfly of stage

    // Address generation for DIF stage stg and butterfly index bf = bf_step[2:0]
    logic [3:0] addr_a, addr_b;
    logic [2:0] tw_k;
    logic [3:0] addr_a_d1, addr_b_d1;
    logic       wb_en;

    always_comb begin
        case (stg)
            2'd0: begin
                addr_a = {1'b0, bf_step[2:0]};
                addr_b = {1'b1, bf_step[2:0]};
                tw_k   = bf_step[2:0];
            end
            2'd1: begin
                addr_a = {bf_step[2], 1'b0, bf_step[1:0]};
                addr_b = {bf_step[2], 1'b1, bf_step[1:0]};
                tw_k   = {bf_step[1:0], 1'b0};
            end
            2'd2: begin
                addr_a = {bf_step[2:1], 1'b0, bf_step[0]};
                addr_b = {bf_step[2:1], 1'b1, bf_step[0]};
                tw_k   = {bf_step[0], 2'b00};
            end
            default: begin
                addr_a = {bf_step[2:0], 1'b0};
                addr_b = {bf_step[2:0], 1'b1};
                tw_k   = 3'd0;
            end
        endcase
    end

    logic signed [15:0] bf_sr, bf_si, bf_qr, bf_qi;
    logic               bf_issue;
    assign bf_issue = (state == ST_CALC) && (bf_step < 4'd8);

    fft_bf2_dif_pipe u_bf (
        .clk(clk), .rst_n(rst_n), .en(bf_issue),
        .ar(ram_r[addr_a]), .ai(ram_i[addr_a]),
        .br(ram_r[addr_b]), .bi(ram_i[addr_b]),
        .tw_k(tw_k),
        .sr(bf_sr), .si(bf_si), .qr(bf_qr), .qi(bf_qi)
    );

    function automatic logic [3:0] bitrev4(input logic [3:0] x);
        bitrev4 = {x[0], x[1], x[2], x[3]};
    endfunction

    assign in_ready = (state == ST_LOAD);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state     <= ST_LOAD;
            io_idx    <= 4'd0;
            stg       <= 2'd0;
            bf_step   <= 4'd0;
            wb_en     <= 1'b0;
            addr_a_d1 <= 4'd0;
            addr_b_d1 <= 4'd0;
            out_valid <= 1'b0;
            out_last  <= 1'b0;
            out_re    <= 16'sd0;
            out_im    <= 16'sd0;
        end else begin
            out_valid <= 1'b0;
            out_last  <= 1'b0;
            wb_en     <= bf_issue;
            addr_a_d1 <= addr_a;
            addr_b_d1 <= addr_b;

            if (wb_en) begin
                ram_r[addr_a_d1] <= bf_sr;
                ram_i[addr_a_d1] <= bf_si;
                ram_r[addr_b_d1] <= bf_qr;
                ram_i[addr_b_d1] <= bf_qi;
            end

            case (state)
                ST_LOAD: begin
                    if (in_valid) begin
                        ram_r[io_idx] <= in_re;
                        ram_i[io_idx] <= in_im;
                        if (io_idx == 4'd15) begin
                            io_idx  <= 4'd0;
                            stg     <= 2'd0;
                            bf_step <= 4'd0;
                            state   <= ST_CALC;
                        end else begin
                            io_idx <= io_idx + 4'd1;
                        end
                    end
                end

                ST_CALC: begin
                    if (bf_step == 4'd8) begin
                        bf_step <= 4'd0;
                        if (stg == 2'd3) begin
                            io_idx <= 4'd0;
                            state  <= ST_UNLOAD;
                        end else begin
                            stg <= stg + 2'd1;
                        end
                    end else begin
                        bf_step <= bf_step + 4'd1;
                    end
                end

                ST_UNLOAD: begin
                    out_valid <= 1'b1;
                    out_re    <= ram_r[bitrev4(io_idx)];
                    out_im    <= ram_i[bitrev4(io_idx)];
                    if (io_idx == 4'd15) begin
                        out_last <= 1'b1;
                        io_idx   <= 4'd0;
                        state    <= ST_LOAD;
                    end else begin
                        io_idx <= io_idx + 4'd1;
                    end
                end

                default: state <= ST_LOAD;
            endcase
        end
    end
endmodule
