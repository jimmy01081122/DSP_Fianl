`timescale 1ns/1ps
// B0: 4x4 Output Stationary (OS) Systolic Array for C = A * B (INT8 x INT8 -> INT32).
// Supports matrix shapes M <= 8, N <= 8, K <= 16 via on-chip tile buffers and outer (M, N) tiling.
// Partial sums remain stationary in PEs across the full K dimension, then drain row-by-row.
module pe_os (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               clr_acc,
    input  logic               a_valid_in,
    input  logic               b_valid_in,
    input  logic signed [7:0]  a_in,
    input  logic signed [7:0]  b_in,
    output logic               a_valid_out,
    output logic               b_valid_out,
    output logic signed [7:0]  a_out,
    output logic signed [7:0]  b_out,
    output logic signed [31:0] acc_out,
    output logic               mac_fired
);
    logic signed [15:0] prod;
    assign prod = a_in * b_in;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            a_valid_out <= 1'b0;
            b_valid_out <= 1'b0;
            a_out       <= 8'sd0;
            b_out       <= 8'sd0;
            acc_out     <= 32'sd0;
            mac_fired   <= 1'b0;
        end else begin
            a_valid_out <= a_valid_in;
            b_valid_out <= b_valid_in;
            a_out       <= a_in;
            b_out       <= b_in;
            mac_fired   <= 1'b0;

            if (clr_acc) begin
                acc_out <= 32'sd0;
            end else if (a_valid_in && b_valid_in) begin
                acc_out   <= acc_out + {{16{prod[15]}}, prod};
                mac_fired <= 1'b1;
            end
        end
    end
endmodule

module b0_systolic_os (
    input  logic               clk,
    input  logic               rst_n,
    // Tile buffer write/read ports (host / TB loads A, B before start, reads C after done)
    input  logic               wr_a_en,
    input  logic [6:0]         wr_a_addr,   // row*16 + k  (M<=8, K<=16)
    input  logic signed [7:0]  wr_a_data,
    input  logic               wr_b_en,
    input  logic [6:0]         wr_b_addr,   // k*8 + col   (K<=16, N<=8)
    input  logic signed [7:0]  wr_b_data,
    input  logic [5:0]         rd_c_addr,   // row*8 + col (M<=8, N<=8)
    output logic signed [31:0] rd_c_data,
    // Control
    input  logic               start,
    input  logic [3:0]         cfg_m,       // 1..8
    input  logic [3:0]         cfg_n,       // 1..8
    input  logic [4:0]         cfg_k,       // 1..16
    output logic               busy,
    output logic               done,
    // RTL performance & traffic counters
    output logic [15:0]        cnt_total_cycles,
    output logic [15:0]        cnt_compute_cycles,
    output logic [15:0]        cnt_preload_cycles,
    output logic [15:0]        cnt_drain_cycles,
    output logic [15:0]        cnt_valid_macs,
    output logic [15:0]        cnt_buf_a_reads,
    output logic [15:0]        cnt_buf_b_reads,
    output logic [15:0]        cnt_buf_c_reads,
    output logic [15:0]        cnt_buf_c_writes,
    output logic [15:0]        cnt_pe_transfers
);
    // On-chip tile buffers
    logic signed [7:0]  buf_a [0:127];
    logic signed [7:0]  buf_b [0:127];
    logic signed [31:0] buf_c [0:63];

    always_ff @(posedge clk) begin
        if (wr_a_en) buf_a[wr_a_addr] <= wr_a_data;
        if (wr_b_en) buf_b[wr_b_addr] <= wr_b_data;
    end
    assign rd_c_data = buf_c[rd_c_addr];

    typedef enum logic [1:0] {
        ST_IDLE    = 2'd0,
        ST_CLEAR   = 2'd1,
        ST_COMPUTE = 2'd2,
        ST_DRAIN   = 2'd3
    } state_t;

    state_t state;
    logic [3:0] m_reg, n_reg;
    logic [4:0] k_reg;
    logic [3:0] m0, n0;
    logic [5:0] t_step;
    logic [1:0] drain_row;
    logic       clr_acc_sig;

    // Systolic mesh wires
    logic               a_v [0:3][0:4];
    logic signed [7:0]  a_d [0:3][0:4];
    logic               b_v [0:4][0:3];
    logic signed [7:0]  b_d [0:4][0:3];
    logic signed [31:0] pe_acc [0:3][0:3];
    logic               pe_mac [0:3][0:3];

    genvar r, c;
    generate
        for (r = 0; r < 4; r = r + 1) begin : g_row
            for (c = 0; c < 4; c = c + 1) begin : g_col
                pe_os u_pe (
                    .clk        (clk),
                    .rst_n      (rst_n),
                    .clr_acc    (clr_acc_sig),
                    .a_valid_in (a_v[r][c]),
                    .b_valid_in (b_v[r][c]),
                    .a_in       (a_d[r][c]),
                    .b_in       (b_d[r][c]),
                    .a_valid_out(a_v[r][c+1]),
                    .b_valid_out(b_v[r+1][c]),
                    .a_out      (a_d[r][c+1]),
                    .b_out      (b_d[r+1][c]),
                    .acc_out    (pe_acc[r][c]),
                    .mac_fired  (pe_mac[r][c])
                );
            end
        end
    endgenerate

    // Skewed West and North edge injection
    logic [2:0] a_reads_cyc, b_reads_cyc;
    always_comb begin
        clr_acc_sig = (state == ST_CLEAR);
        a_reads_cyc = 3'd0;
        b_reads_cyc = 3'd0;
        for (int i = 0; i < 4; i++) begin
            a_v[i][0] = 1'b0;
            a_d[i][0] = 8'sd0;
            b_v[0][i] = 1'b0;
            b_d[0][i] = 8'sd0;
        end
        if (state == ST_COMPUTE) begin
            for (int rr = 0; rr < 4; rr++) begin
                if ((t_step >= rr) && (t_step < (k_reg + rr)) && ((m0 + rr) < m_reg)) begin
                    a_v[rr][0] = 1'b1;
                    a_d[rr][0] = buf_a[((m0 + rr) << 4) + (t_step - rr)];
                    a_reads_cyc = a_reads_cyc + 3'd1;
                end
            end
            for (int cc = 0; cc < 4; cc++) begin
                if ((t_step >= cc) && (t_step < (k_reg + cc)) && ((n0 + cc) < n_reg)) begin
                    b_v[0][cc] = 1'b1;
                    b_d[0][cc] = buf_b[((t_step - cc) << 3) + (n0 + cc)];
                    b_reads_cyc = b_reads_cyc + 3'd1;
                end
            end
        end
    end

    // Combinational count of MACs fired and inter-PE hops this cycle
    logic [4:0] mac_sum_cyc;
    logic [5:0] xfer_sum_cyc;
    logic [2:0] c_wr_cyc;
    always_comb begin
        mac_sum_cyc  = 5'd0;
        xfer_sum_cyc = 6'd0;
        c_wr_cyc     = 3'd0;
        for (int rr = 0; rr < 4; rr++) begin
            for (int cc = 0; cc < 4; cc++) begin
                mac_sum_cyc = mac_sum_cyc + {4'd0, pe_mac[rr][cc]};
                if (cc < 3) xfer_sum_cyc = xfer_sum_cyc + {5'd0, a_v[rr][cc+1]};
                if (rr < 3) xfer_sum_cyc = xfer_sum_cyc + {5'd0, b_v[rr+1][cc]};
            end
        end
        if (state == ST_DRAIN) begin
            for (int cc = 0; cc < 4; cc++) begin
                if (((m0 + drain_row) < m_reg) && ((n0 + cc) < n_reg))
                    c_wr_cyc = c_wr_cyc + 3'd1;
            end
        end
    end

    assign busy = (state != ST_IDLE);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state              <= ST_IDLE;
            done               <= 1'b0;
            m_reg              <= 4'd0;
            n_reg              <= 4'd0;
            k_reg              <= 5'd0;
            m0                 <= 4'd0;
            n0                 <= 4'd0;
            t_step             <= 6'd0;
            drain_row          <= 2'd0;
            cnt_total_cycles   <= 16'd0;
            cnt_compute_cycles <= 16'd0;
            cnt_preload_cycles <= 16'd0;
            cnt_drain_cycles   <= 16'd0;
            cnt_valid_macs     <= 16'd0;
            cnt_buf_a_reads    <= 16'd0;
            cnt_buf_b_reads    <= 16'd0;
            cnt_buf_c_reads    <= 16'd0;
            cnt_buf_c_writes   <= 16'd0;
            cnt_pe_transfers   <= 16'd0;
        end else begin
            done <= 1'b0;

            if (state != ST_IDLE) begin
                cnt_total_cycles <= cnt_total_cycles + 16'd1;
                cnt_valid_macs   <= cnt_valid_macs + {11'd0, mac_sum_cyc};
                cnt_pe_transfers <= cnt_pe_transfers + {10'd0, xfer_sum_cyc};
            end

            case (state)
                ST_IDLE: begin
                    if (start) begin
                        m_reg              <= cfg_m;
                        n_reg              <= cfg_n;
                        k_reg              <= cfg_k;
                        m0                 <= 4'd0;
                        n0                 <= 4'd0;
                        t_step             <= 6'd0;
                        drain_row          <= 2'd0;
                        cnt_total_cycles   <= 16'd0;
                        cnt_compute_cycles <= 16'd0;
                        cnt_preload_cycles <= 16'd0;
                        cnt_drain_cycles   <= 16'd0;
                        cnt_valid_macs     <= 16'd0;
                        cnt_buf_a_reads    <= 16'd0;
                        cnt_buf_b_reads    <= 16'd0;
                        cnt_buf_c_reads    <= 16'd0;
                        cnt_buf_c_writes   <= 16'd0;
                        cnt_pe_transfers   <= 16'd0;
                        state              <= ST_CLEAR;
                    end
                end

                ST_CLEAR: begin
                    // 1-cycle PE accumulator clear & pipeline flush before tile compute
                    t_step <= 6'd0;
                    state  <= ST_COMPUTE;
                end

                ST_COMPUTE: begin
                    cnt_compute_cycles <= cnt_compute_cycles + 16'd1;
                    cnt_buf_a_reads    <= cnt_buf_a_reads + {13'd0, a_reads_cyc};
                    cnt_buf_b_reads    <= cnt_buf_b_reads + {13'd0, b_reads_cyc};
                    // Last PE (3,3) finishes k = k_reg-1 at t_step = k_reg - 1 + 6 = k_reg + 5
                    if (t_step == ({1'b0, k_reg} + 6'd5)) begin
                        drain_row <= 2'd0;
                        state     <= ST_DRAIN;
                    end else begin
                        t_step <= t_step + 6'd1;
                    end
                end

                ST_DRAIN: begin
                    // Drain 1 row (up to 4 columns) of stationary accumulators per cycle
                    cnt_drain_cycles <= cnt_drain_cycles + 16'd1;
                    for (int cc = 0; cc < 4; cc++) begin
                        if (((m0 + drain_row) < m_reg) && ((n0 + cc) < n_reg)) begin
                            buf_c[((m0 + drain_row) << 3) + (n0 + cc)] <= pe_acc[drain_row][cc];
                        end
                    end
                    cnt_buf_c_writes <= cnt_buf_c_writes + {13'd0, c_wr_cyc};

                    if (drain_row == 2'd3) begin
                        // Advance to next (m0, n0) output tile
                        if ((n0 + 4'd4) < n_reg) begin
                            n0    <= n0 + 4'd4;
                            state <= ST_CLEAR;
                        end else if ((m0 + 4'd4) < m_reg) begin
                            n0    <= 4'd0;
                            m0    <= m0 + 4'd4;
                            state <= ST_CLEAR;
                        end else begin
                            state <= ST_IDLE;
                            done  <= 1'b1;
                        end
                    end else begin
                        drain_row <= drain_row + 2'd1;
                    end
                end
            endcase
        end
    end
endmodule
