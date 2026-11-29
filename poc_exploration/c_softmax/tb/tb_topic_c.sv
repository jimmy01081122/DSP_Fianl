`timescale 1ns/1ps
// Self-checking testbench for Topic C: verifies LUT64, LUT256, PWL4, PWL8, PWL16 bit-exact vs Python fixed model.
module tb_topic_c;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    always #5 clk = ~clk;

    logic               start, in_valid;
    logic [6:0]         cfg_n;
    logic signed [15:0] x_in;

    logic               in_ready  [0:4];
    logic               out_valid [0:4];
    logic [15:0]        p_out     [0:4];
    logic               busy      [0:4];
    logic               done      [0:4];
    logic [15:0]        first_cyc [0:4];
    logic [15:0]        tot_cyc   [0:4];

    genvar m;
    generate
        for (m = 0; m < 5; m = m + 1) begin : g_dut
            softmax_core #(.EXP_MODE(m), .MAX_N(64)) u_dut (
                .clk(clk), .rst_n(rst_n), .start(start), .cfg_n(cfg_n),
                .in_valid(in_valid), .in_ready(in_ready[m]), .x_in(x_in),
                .out_valid(out_valid[m]), .p_out(p_out[m]),
                .busy(busy[m]), .done(done[m]),
                .first_out_cyc(first_cyc[m]), .cycle_cnt(tot_cyc[m])
            );
        end
    endgenerate

    integer vec_x [0:63];
    integer exp_p [0:4][0:63];
    integer got_p [0:4][0:63];
    integer out_cnt [0:4];

    initial begin
        int fd, n_vecs, N, v, i, cfg, ok_cnt[0:4], err_cnt[0:4];
        bit printed_lat;
        start = 0; in_valid = 0; cfg_n = 0; x_in = 0;
        printed_lat = 0;
        for (cfg = 0; cfg < 5; cfg++) begin ok_cnt[cfg] = 0; err_cnt[cfg] = 0; end

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        fd = $fopen("vectors_c_n16.txt", "r");
        if (fd == 0) begin
            $display("FATAL: cannot open vectors_c_n16.txt");
            $fatal(1);
        end
        if ($fscanf(fd, "%d %d\n", n_vecs, N) != 2) $fatal(1);

        for (v = 0; v < n_vecs; v++) begin
            for (i = 0; i < N; i++) if ($fscanf(fd, "%d", vec_x[i]) != 1) $fatal(1);
            for (cfg = 0; cfg < 5; cfg++)
                for (i = 0; i < N; i++)
                    if ($fscanf(fd, "%d", exp_p[cfg][i]) != 1) $fatal(1);

            for (cfg = 0; cfg < 5; cfg++) out_cnt[cfg] = 0;

            @(negedge clk);
            cfg_n = N[6:0];
            start = 1'b1;
            @(posedge clk);
            @(negedge clk);
            start = 1'b0;

            // Stream N inputs (all 5 DUTs have identical load timing)
            for (i = 0; i < N; i++) begin
                @(negedge clk);
                in_valid = 1'b1;
                x_in     = vec_x[i][15:0];
                @(posedge clk);
            end
            @(negedge clk);
            in_valid = 1'b0;

            // Capture outputs until done
            while (!done[0]) begin
                @(posedge clk);
                #1;
                for (cfg = 0; cfg < 5; cfg++) begin
                    if (out_valid[cfg]) begin
                        got_p[cfg][out_cnt[cfg]] = p_out[cfg];
                        out_cnt[cfg]++;
                    end
                end
            end

            if (!printed_lat) begin
                printed_lat = 1'b1;
                $display("LATENCY_METRIC N=%0d first_out_cyc=%0d full_vec_cyc=%0d", N, first_cyc[1], tot_cyc[1]);
            end

            for (cfg = 0; cfg < 5; cfg++) begin
                bit vec_ok;
                vec_ok = (out_cnt[cfg] == N);
                for (i = 0; i < N; i++) begin
                    if (got_p[cfg][i] !== exp_p[cfg][i]) begin
                        $display("ERROR cfg=%0d vec=%0d idx=%0d got=%0d exp=%0d", cfg, v, i, got_p[cfg][i], exp_p[cfg][i]);
                        vec_ok = 1'b0;
                    end
                end
                if (vec_ok) ok_cnt[cfg]++; else err_cnt[cfg]++;
            end
        end
        $fclose(fd);

        $display("SUMMARY LUT64  pass=%0d fail=%0d", ok_cnt[0], err_cnt[0]);
        $display("SUMMARY LUT256 pass=%0d fail=%0d", ok_cnt[1], err_cnt[1]);
        $display("SUMMARY PWL4   pass=%0d fail=%0d", ok_cnt[2], err_cnt[2]);
        $display("SUMMARY PWL8   pass=%0d fail=%0d", ok_cnt[3], err_cnt[3]);
        $display("SUMMARY PWL16  pass=%0d fail=%0d", ok_cnt[4], err_cnt[4]);

        if (err_cnt[0]==0 && err_cnt[1]==0 && err_cnt[2]==0 && err_cnt[3]==0 && err_cnt[4]==0) begin
            $display("TOPIC_C_SIM_PASS total_vectors_per_cfg=%0d", n_vecs);
        end else begin
            $display("TOPIC_C_SIM_FAIL");
            $fatal(1);
        end
        $finish;
    end
endmodule
