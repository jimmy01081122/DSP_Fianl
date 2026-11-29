`timescale 1ns/1ps
// B1: 4x4 Weight Stationary (WS) Systolic Array for C = A * B (INT8 x INT8 -> INT32).
// Weights B[k0+r][n0+c] are preloaded North->South into stationary PE registers (4 cycles/tile).
// Activations A flow West->East; partial sums flow North->South and accumulate into buf_C across K tiles.
// cfg_retain_w=1 streams all M rows per weight load (cross-M-tile weight retention);
// cfg_retain_w=0 reloads weights per 4-row M-tile (isolates first-preload vs steady-state retention).
module pe_ws (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               preload_en,
    input  logic signed [7:0]  w_in,
    input  logic               w_valid_in,
    output logic signed [7:0]  w_out,
    output logic               w_valid_out,
    input  logic               a_valid_in,
    input  logic signed [7:0]  a_in,
    output logic               a_valid_out,
    output logic signed [7:0]  a_out,
    input  logic               p_valid_in,
    input  logic signed [31:0] psum_in,
    output logic               p_valid_out,
    output logic signed [31:0] psum_out,
    output logic               mac_fired
);
    logic signed [7:0]  w_reg;
    logic               w_val_reg;
    logic signed [15:0] prod;

    assign w_out       = w_reg;
    assign w_valid_out = w_val_reg;
    assign prod        = a_in * w_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            w_reg       <= 8'sd0;
            w_val_reg   <= 1'b0;
            a_valid_out <= 1'b0;
            a_out       <= 8'sd0;
            p_valid_out <= 1'b0;
            psum_out    <= 32'sd0;
            mac_fired   <= 1'b0;
        end else begin
            mac_fired <= 1'b0;
            if (preload_en) begin
                w_reg       <= w_in;
                w_val_reg   <= w_valid_in;
                a_valid_out <= 1'b0;
                a_out       <= 8'sd0;
                p_valid_out <= 1'b0;
                psum_out    <= 32'sd0;
            end else begin
                a_valid_out <= a_valid_in;
                a_out       <= a_in;
                p_valid_out <= p_valid_in;
                if (a_valid_in && p_valid_in && w_val_reg) begin
                    psum_out  <= psum_in + {{16{prod[15]}}, prod};
                    mac_fired <= 1'b1;
                end else begin
                    psum_out  <= psum_in;
                end
            end
        end
    end
endmodule

module b1_systolic_ws (
    input  logic               clk,
    input  logic               rst_n,
    // Tile buffer write/read ports (identical layout to B0)
    input  logic               wr_a_en,
    input  logic [6:0]         wr_a_addr,
    input  logic signed [7:0]  wr_a_data,
    input  logic               wr_b_en,
    input  logic [6:0]         wr_b_addr,
    input  logic signed [7:0]  wr_b_data,
    input  logic [5:0]         rd_c_addr,
    output logic signed [31:0] rd_c_data,
    // Control
    input  logic               start,
    input  logic [3:0]         cfg_m,
    input  logic [3:0]         cfg_n,
    input  logic [4:0]         cfg_k,
    input  logic               cfg_retain_w, // 1: stream full M per weight load; 0: 4-row M-tiles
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
        ST_PRELOAD = 2'd1,
        ST_COMPUTE = 2'd2
    } state_t;

    state_t state;
    logic [3:0] m_reg, n_reg;
    logic [4:0] k_reg;
    logic       retain_reg;
    logic [3:0] m0, m_chunk, n0;
    logic [4:0] k0;
    logic [1:0] preload_step;
    logic [5:0] t_step;

    // Systolic mesh wires
    logic               preload_en_sig;
    logic signed [7:0]  w_d [0:4][0:3];
    logic               w_v [0:4][0:3];
    logic               a_v [0:3][0:4];
    logic signed [7:0]  a_d [0:3][0:4];
    logic               p_v [0:4][0:3];
    logic signed [31:0] p_d [0:4][0:3];
    logic               pe_mac [0:3][0:3];

    genvar r, c;
    generate
        for (r = 0; r < 4; r = r + 1) begin : g_row
            for (c = 0; c < 4; c = c + 1) begin : g_col
                pe_ws u_pe (
                    .clk        (clk),
                    .rst_n      (rst_n),
                    .preload_en (preload_en_sig),
                    .w_in       (w_d[r][c]),
                    .w_valid_in (w_v[r][c]),
                    .w_out      (w_d[r+1][c]),
                    .w_valid_out(w_v[r+1][c]),
                    .a_valid_in (a_v[r][c]),
                    .a_in       (a_d[r][c]),
                    .a_valid_out(a_v[r][c+1]),
                    .a_out      (a_d[r][c+1]),
                    .p_valid_in (p_v[r][c]),
                    .psum_in    (p_d[r][c]),
                    .p_valid_out(p_v[r+1][c]),
                    .psum_out   (p_d[r+1][c]),
                    .mac_fired  (pe_mac[r][c])
                );
            end
        end
    endgenerate

    // Boundary injection: Preload weights (bottom-most k_local=3 first), or skewed A & psum_in
    logic [2:0] a_reads_cyc, b_reads_cyc, c_reads_cyc, c_wr_cyc;
    logic [1:0] k_loc;
    always_comb begin
        preload_en_sig = (state == ST_PRELOAD);
        a_reads_cyc    = 3'd0;
        b_reads_cyc    = 3'd0;
        c_reads_cyc    = 3'd0;
        c_wr_cyc       = 3'd0;
        k_loc          = 2'd3 - preload_step;
        for (int i = 0; i < 4; i++) begin
            w_v[0][i] = 1'b0;
            w_d[0][i] = 8'sd0;
            a_v[i][0] = 1'b0;
            a_d[i][0] = 8'sd0;
            p_v[0][i] = 1'b0;
            p_d[0][i] = 32'sd0;
        end

        if (state == ST_PRELOAD) begin
            // preload_step = 0 -> k_local = 3; preload_step = 3 -> k_local = 0
            for (int cc = 0; cc < 4; cc++) begin
                if (((k0 + {3'd0, k_loc}) < k_reg) && ((n0 + cc) < n_reg)) begin
                    w_v[0][cc]  = 1'b1;
                    w_d[0][cc]  = buf_b[((k0 + {3'd0, k_loc}) << 3) + (n0 + cc)];
                    b_reads_cyc = b_reads_cyc + 3'd1;
                end
            end
        end else if (state == ST_COMPUTE) begin
            // West edge: A[m0 + (t_step - rr)][k0 + rr]
            for (int rr = 0; rr < 4; rr++) begin
                if ((t_step >= rr) && (t_step < (m_chunk + rr)) && ((k0 + rr) < k_reg)) begin
                    a_v[rr][0]  = 1'b1;
                    a_d[rr][0]  = buf_a[((m0 + (t_step - rr)) << 4) + (k0 + rr)];
                    a_reads_cyc = a_reads_cyc + 3'd1;
                end
            end
            // North edge: psum_in for (m0 + (t_step - cc), n0 + cc)
            for (int cc = 0; cc < 4; cc++) begin
                if ((t_step >= cc) && (t_step < (m_chunk + cc)) && ((n0 + cc) < n_reg)) begin
                    p_v[0][cc] = 1'b1;
                    if (k0 == 5'd0) begin
                        p_d[0][cc] = 32'sd0;
                    end else begin
                        p_d[0][cc]  = buf_c[((m0 + (t_step - cc)) << 3) + (n0 + cc)];
                        c_reads_cyc = c_reads_cyc + 3'd1;
                    end
                end
                if (p_v[4][cc] && (t_step >= (cc + 4)) && ((t_step - cc - 4) < m_chunk) && ((n0 + cc) < n_reg)) begin
                    c_wr_cyc = c_wr_cyc + 3'd1;
                end
            end
        end
    end

    logic [4:0] mac_sum_cyc;
    logic [5:0] xfer_sum_cyc;
    always_comb begin
        mac_sum_cyc  = 5'd0;
        xfer_sum_cyc = 6'd0;
        for (int rr = 0; rr < 4; rr++) begin
            for (int cc = 0; cc < 4; cc++) begin
                mac_sum_cyc = mac_sum_cyc + {4'd0, pe_mac[rr][cc]};
                if (state == ST_PRELOAD) begin
                    if (rr < 3) xfer_sum_cyc = xfer_sum_cyc + {5'd0, w_v[rr+1][cc]};
                end else if (state == ST_COMPUTE) begin
                    if (cc < 3) xfer_sum_cyc = xfer_sum_cyc + {5'd0, a_v[rr][cc+1]};
                    if (rr < 3) xfer_sum_cyc = xfer_sum_cyc + {5'd0, p_v[rr+1][cc]};
                end
            end
        end
    end

    assign busy = (state != ST_IDLE);

    function automatic logic [3:0] calc_chunk(input logic [3:0] m_tot, input logic [3:0] m_off, input logic retain);
        if (retain) begin
            calc_chunk = m_tot;
        end else begin
            calc_chunk = ((m_tot - m_off) > 4'd4) ? 4'd4 : (m_tot - m_off);
        end
    endfunction

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state              <= ST_IDLE;
            done               <= 1'b0;
            m_reg              <= 4'd0;
            n_reg              <= 4'd0;
            k_reg              <= 5'd0;
            retain_reg         <= 1'b1;
            m0                 <= 4'd0;
            m_chunk            <= 4'd0;
            n0                 <= 4'd0;
            k0                 <= 5'd0;
            preload_step       <= 2'd0;
            t_step             <= 6'd0;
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
                        retain_reg         <= cfg_retain_w;
                        m0                 <= 4'd0;
                        m_chunk            <= calc_chunk(cfg_m, 4'd0, cfg_retain_w);
                        n0                 <= 4'd0;
                        k0                 <= 5'd0;
                        preload_step       <= 2'd0;
                        t_step             <= 6'd0;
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
                        state              <= ST_PRELOAD;
                    end
                end

                ST_PRELOAD: begin
                    cnt_preload_cycles <= cnt_preload_cycles + 16'd1;
                    cnt_buf_b_reads    <= cnt_buf_b_reads + {13'd0, b_reads_cyc};
                    if (preload_step == 2'd3) begin
                        t_step <= 6'd0;
                        state  <= ST_COMPUTE;
                    end else begin
                        preload_step <= preload_step + 2'd1;
                    end
                end

                ST_COMPUTE: begin
                    // Last active PE MAC occurs at t_step = (m_chunk - 1) + 3 + 3 = m_chunk + 5;
                    // South edge deskewed psum_out[4][cc] for m = t_step - cc - 4 is written back up to t_step = m_chunk + 6.
                    if (t_step <= ({2'd0, m_chunk} + 6'd5)) begin
                        cnt_compute_cycles <= cnt_compute_cycles + 16'd1;
                    end else begin
                        cnt_drain_cycles <= cnt_drain_cycles + 16'd1;
                    end

                    cnt_buf_a_reads <= cnt_buf_a_reads + {13'd0, a_reads_cyc};
                    cnt_buf_c_reads <= cnt_buf_c_reads + {13'd0, c_reads_cyc};

                    // Deskew & write back South edge partial sums
                    for (int cc = 0; cc < 4; cc++) begin
                        if (p_v[4][cc] && (t_step >= (cc + 4)) && ((t_step - cc - 4) < m_chunk) && ((n0 + cc) < n_reg)) begin
                            buf_c[((m0 + (t_step - cc - 4)) << 3) + (n0 + cc)] <= p_d[4][cc];
                        end
                    end
                    cnt_buf_c_writes <= cnt_buf_c_writes + {13'd0, c_wr_cyc};

                    if (t_step == ({2'd0, m_chunk} + 6'd6)) begin
                        // Advance tile: if !retain_reg, step m0 first (reloading weights); else m_chunk covered all M
                        if (!retain_reg && ((m0 + 4'd4) < m_reg)) begin
                            m0           <= m0 + 4'd4;
                            m_chunk      <= calc_chunk(m_reg, m0 + 4'd4, 1'b0);
                            preload_step <= 2'd0;
                            state        <= ST_PRELOAD;
                        end else if ((n0 + 4'd4) < n_reg) begin
                            m0           <= 4'd0;
                            m_chunk      <= calc_chunk(m_reg, 4'd0, retain_reg);
                            n0           <= n0 + 4'd4;
                            preload_step <= 2'd0;
                            state        <= ST_PRELOAD;
                        end else if ((k0 + 5'd4) < k_reg) begin
                            m0           <= 4'd0;
                            m_chunk      <= calc_chunk(m_reg, 4'd0, retain_reg);
                            n0           <= 4'd0;
                            k0           <= k0 + 5'd4;
                            preload_step <= 2'd0;
                            state        <= ST_PRELOAD;
                        end else begin
                            state <= ST_IDLE;
                            done  <= 1'b1;
                        end
                    end else begin
                        t_step <= t_step + 6'd1;
                    end
                end
            endcase
        end
    end
endmodule
