`timescale 1ns/1ps
// Self-checking testbench for Topic B: B0 (4x4 OS) vs B1 (4x4 WS, with/without weight retention).
module tb_topic_b;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    always #5 clk = ~clk;

    // Shared write ports
    logic               wr_a_en, wr_b_en;
    logic [6:0]         wr_a_addr, wr_b_addr;
    logic signed [7:0]  wr_a_data, wr_b_data;
    logic [5:0]         rd_c_addr;

    // B0 (OS)
    logic               b0_start, b0_busy, b0_done;
    logic [3:0]         cfg_m, cfg_n;
    logic [4:0]         cfg_k;
    logic signed [31:0] b0_rd_c;
    logic [15:0]        b0_tot, b0_cmp, b0_pre, b0_drn, b0_macs, b0_ar, b0_br, b0_cr, b0_cw, b0_xf;

    b0_systolic_os u_b0 (
        .clk(clk), .rst_n(rst_n),
        .wr_a_en(wr_a_en), .wr_a_addr(wr_a_addr), .wr_a_data(wr_a_data),
        .wr_b_en(wr_b_en), .wr_b_addr(wr_b_addr), .wr_b_data(wr_b_data),
        .rd_c_addr(rd_c_addr), .rd_c_data(b0_rd_c),
        .start(b0_start), .cfg_m(cfg_m), .cfg_n(cfg_n), .cfg_k(cfg_k),
        .busy(b0_busy), .done(b0_done),
        .cnt_total_cycles(b0_tot), .cnt_compute_cycles(b0_cmp),
        .cnt_preload_cycles(b0_pre), .cnt_drain_cycles(b0_drn),
        .cnt_valid_macs(b0_macs), .cnt_buf_a_reads(b0_ar),
        .cnt_buf_b_reads(b0_br), .cnt_buf_c_reads(b0_cr),
        .cnt_buf_c_writes(b0_cw), .cnt_pe_transfers(b0_xf)
    );

    // B1 (WS)
    logic               b1_start, b1_retain, b1_busy, b1_done;
    logic signed [31:0] b1_rd_c;
    logic [15:0]        b1_tot, b1_cmp, b1_pre, b1_drn, b1_macs, b1_ar, b1_br, b1_cr, b1_cw, b1_xf;

    b1_systolic_ws u_b1 (
        .clk(clk), .rst_n(rst_n),
        .wr_a_en(wr_a_en), .wr_a_addr(wr_a_addr), .wr_a_data(wr_a_data),
        .wr_b_en(wr_b_en), .wr_b_addr(wr_b_addr), .wr_b_data(wr_b_data),
        .rd_c_addr(rd_c_addr), .rd_c_data(b1_rd_c),
        .start(b1_start), .cfg_m(cfg_m), .cfg_n(cfg_n), .cfg_k(cfg_k), .cfg_retain_w(b1_retain),
        .busy(b1_busy), .done(b1_done),
        .cnt_total_cycles(b1_tot), .cnt_compute_cycles(b1_cmp),
        .cnt_preload_cycles(b1_pre), .cnt_drain_cycles(b1_drn),
        .cnt_valid_macs(b1_macs), .cnt_buf_a_reads(b1_ar),
        .cnt_buf_b_reads(b1_br), .cnt_buf_c_reads(b1_cr),
        .cnt_buf_c_writes(b1_cw), .cnt_pe_transfers(b1_xf)
    );

    integer mat_a [0:7][0:15];
    integer mat_b [0:15][0:7];
    integer mat_c [0:7][0:7];
    bit printed_shape [0:3];

    function automatic int shape_id(input int M, input int N, input int K);
        if (M == 4 && N == 4 && K == 4)  return 0;
        if (M == 4 && N == 4 && K == 16) return 1;
        if (M == 8 && N == 8 && K == 8)  return 2;
        return 3; // (2,4,8)
    endfunction

    task automatic load_matrices(input int M, input int N, input int K);
        for (int i = 0; i < M; i++) begin
            for (int k = 0; k < K; k++) begin
                @(negedge clk);
                wr_a_en   = 1'b1;
                wr_a_addr = (i << 4) + k;
                wr_a_data = mat_a[i][k][7:0];
                @(posedge clk);
            end
        end
        @(negedge clk);
        wr_a_en = 1'b0;

        for (int k = 0; k < K; k++) begin
            for (int j = 0; j < N; j++) begin
                @(negedge clk);
                wr_b_en   = 1'b1;
                wr_b_addr = (k << 3) + j;
                wr_b_data = mat_b[k][j][7:0];
                @(posedge clk);
            end
        end
        @(negedge clk);
        wr_b_en = 1'b0;
    endtask

    task automatic run_and_check_b0(input int M, input int N, input int K, output bit ok);
        int i, j;
        ok = 1'b1;
        @(negedge clk);
        cfg_m = M[3:0]; cfg_n = N[3:0]; cfg_k = K[4:0];
        b0_start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        b0_start = 1'b0;

        // Wait for done (while testing start-while-busy ignored)
        while (!b0_done) begin
            @(posedge clk);
            #1;
        end

        if (b0_macs !== (M * N * K)) begin
            $display("ERROR B0 MAC count mismatch (%0dx%0dx%0d): got=%0d exp=%0d", M, N, K, b0_macs, M*N*K);
            ok = 1'b0;
        end
        for (i = 0; i < M; i++) begin
            for (j = 0; j < N; j++) begin
                rd_c_addr = (i << 3) + j;
                #1;
                if (b0_rd_c !== mat_c[i][j]) begin
                    $display("ERROR B0 C[%0d][%0d] (%0dx%0dx%0d): got=%0d exp=%0d", i, j, M, N, K, b0_rd_c, mat_c[i][j]);
                    ok = 1'b0;
                end
            end
        end
    endtask

    task automatic run_and_check_b1(input int M, input int N, input int K, input bit retain_w, output bit ok);
        int i, j;
        ok = 1'b1;
        @(negedge clk);
        cfg_m = M[3:0]; cfg_n = N[3:0]; cfg_k = K[4:0];
        b1_retain = retain_w;
        b1_start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        b1_start = 1'b0;

        while (!b1_done) begin
            @(posedge clk);
            #1;
        end

        if (b1_macs !== (M * N * K)) begin
            $display("ERROR B1(ret=%0d) MAC count mismatch (%0dx%0dx%0d): got=%0d exp=%0d", retain_w, M, N, K, b1_macs, M*N*K);
            ok = 1'b0;
        end
        for (i = 0; i < M; i++) begin
            for (j = 0; j < N; j++) begin
                rd_c_addr = (i << 3) + j;
                #1;
                if (b1_rd_c !== mat_c[i][j]) begin
                    $display("ERROR B1(ret=%0d) C[%0d][%0d] (%0dx%0dx%0d): got=%0d exp=%0d", retain_w, i, j, M, N, K, b1_rd_c, mat_c[i][j]);
                    ok = 1'b0;
                end
            end
        end
    endtask

    initial begin
        int fd, n_cases, c, i, j, k, M, N, K, sid;
        int p0, f0, p1, f1, p1nr, f1nr;
        bit ok0, ok1, ok1nr;

        wr_a_en = 0; wr_b_en = 0; wr_a_addr = 0; wr_b_addr = 0; wr_a_data = 0; wr_b_data = 0;
        rd_c_addr = 0; b0_start = 0; b1_start = 0; b1_retain = 1; cfg_m = 0; cfg_n = 0; cfg_k = 0;
        p0 = 0; f0 = 0; p1 = 0; f1 = 0; p1nr = 0; f1nr = 0;
        for (i = 0; i < 4; i++) printed_shape[i] = 1'b0;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        fd = $fopen("vectors_b.txt", "r");
        if (fd == 0) begin
            $display("FATAL: cannot open vectors_b.txt");
            $fatal(1);
        end
        if ($fscanf(fd, "%d\n", n_cases) != 1) $fatal(1);

        for (c = 0; c < n_cases; c++) begin
            if ($fscanf(fd, "%d %d %d\n", M, N, K) != 3) $fatal(1);
            for (i = 0; i < M; i++)
                for (k = 0; k < K; k++)
                    if ($fscanf(fd, "%d", mat_a[i][k]) != 1) $fatal(1);
            for (k = 0; k < K; k++)
                for (j = 0; j < N; j++)
                    if ($fscanf(fd, "%d", mat_b[k][j]) != 1) $fatal(1);
            for (i = 0; i < M; i++)
                for (j = 0; j < N; j++)
                    if ($fscanf(fd, "%d", mat_c[i][j]) != 1) $fatal(1);

            load_matrices(M, N, K);
            run_and_check_b0(M, N, K, ok0);
            run_and_check_b1(M, N, K, 1'b1, ok1);
            if (ok0) p0++; else f0++;
            if (ok1) p1++; else f1++;

            sid = shape_id(M, N, K);
            if (!printed_shape[sid]) begin
                printed_shape[sid] = 1'b1;
                $display("DATAFLOW_METRIC variant=B0_OS shape=%0dx%0dx%0d total=%0d compute=%0d preload=%0d drain=%0d macs=%0d buf_a_r=%0d buf_b_r=%0d buf_c_r=%0d buf_c_w=%0d pe_xfer=%0d",
                         M, N, K, b0_tot, b0_cmp, b0_pre, b0_drn, b0_macs, b0_ar, b0_br, b0_cr, b0_cw, b0_xf);
                $display("DATAFLOW_METRIC variant=B1_WS_retain shape=%0dx%0dx%0d total=%0d compute=%0d preload=%0d drain=%0d macs=%0d buf_a_r=%0d buf_b_r=%0d buf_c_r=%0d buf_c_w=%0d pe_xfer=%0d",
                         M, N, K, b1_tot, b1_cmp, b1_pre, b1_drn, b1_macs, b1_ar, b1_br, b1_cr, b1_cw, b1_xf);
                // Also measure WS without cross-M-tile retention for (8,8,8)
                if (M > 4) begin
                    run_and_check_b1(M, N, K, 1'b0, ok1nr);
                    if (ok1nr) p1nr++; else f1nr++;
                    $display("DATAFLOW_METRIC variant=B1_WS_noretain shape=%0dx%0dx%0d total=%0d compute=%0d preload=%0d drain=%0d macs=%0d buf_a_r=%0d buf_b_r=%0d buf_c_r=%0d buf_c_w=%0d pe_xfer=%0d",
                             M, N, K, b1_tot, b1_cmp, b1_pre, b1_drn, b1_macs, b1_ar, b1_br, b1_cr, b1_cw, b1_xf);
                end
            end else if (M > 4) begin
                run_and_check_b1(M, N, K, 1'b0, ok1nr);
                if (ok1nr) p1nr++; else f1nr++;
            end
        end
        $fclose(fd);

        $display("SUMMARY B0_OS pass=%0d fail=%0d", p0, f0);
        $display("SUMMARY B1_WS_retain pass=%0d fail=%0d", p1, f1);
        $display("SUMMARY B1_WS_noretain pass=%0d fail=%0d", p1nr, f1nr);

        if (f0 == 0 && f1 == 0 && f1nr == 0) begin
            $display("TOPIC_B_SIM_PASS total_cases_per_variant=%0d", n_cases);
        end else begin
            $display("TOPIC_B_SIM_FAIL");
            $fatal(1);
        end
        $finish;
    end
endmodule
