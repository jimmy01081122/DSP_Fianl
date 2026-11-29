`timescale 1ns/1ps
// Self-checking testbench for Topic A: A0 (par8), A1 (bit-serial), A2 (spatially composable).
module tb_topic_a;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    always #5 clk = ~clk;

    // A0 signals
    logic               a0_start, a0_in_valid, a0_in_ready, a0_busy, a0_done;
    logic [1:0]         a0_prec;
    logic [7:0]         a0_len;
    logic signed [7:0]  a0_a, a0_b;
    logic signed [31:0] a0_acc;
    logic [15:0]        a0_cyc;

    a0_mac_par8 u_a0 (
        .clk(clk), .rst_n(rst_n), .start(a0_start), .prec_mode(a0_prec), .vec_len(a0_len),
        .in_valid(a0_in_valid), .in_ready(a0_in_ready), .a_in(a0_a), .b_in(a0_b),
        .busy(a0_busy), .done(a0_done), .acc_out(a0_acc), .cycle_cnt(a0_cyc)
    );

    // A1 signals
    logic               a1_start, a1_in_valid, a1_in_ready, a1_busy, a1_done;
    logic [1:0]         a1_prec;
    logic [7:0]         a1_len;
    logic signed [7:0]  a1_a, a1_b;
    logic signed [31:0] a1_acc;
    logic [15:0]        a1_cyc;

    a1_mac_bitserial u_a1 (
        .clk(clk), .rst_n(rst_n), .start(a1_start), .prec_mode(a1_prec), .vec_len(a1_len),
        .in_valid(a1_in_valid), .in_ready(a1_in_ready), .a_in(a1_a), .b_in(a1_b),
        .busy(a1_busy), .done(a1_done), .acc_out(a1_acc), .cycle_cnt(a1_cyc)
    );

    // A2 signals
    logic               a2_start, a2_in_valid, a2_in_ready, a2_busy, a2_done;
    logic [1:0]         a2_prec;
    logic [7:0]         a2_len;
    logic [31:0]        a2_a, a2_b;
    logic signed [31:0] a2_acc;
    logic [15:0]        a2_cyc;

    a2_pe_composable u_a2 (
        .clk(clk), .rst_n(rst_n), .start(a2_start), .prec_mode(a2_prec), .vec_len(a2_len),
        .in_valid(a2_in_valid), .in_ready(a2_in_ready), .a_data(a2_a), .b_data(a2_b),
        .busy(a2_busy), .done(a2_done), .acc_out(a2_acc), .cycle_cnt(a2_cyc)
    );

    // Storage for a single vector (max 64 elements)
    integer vec_a [0:63];
    integer vec_b [0:63];

    // Record representative zero-stall transaction cycles for [variant][prec][len_idx]
    integer rec_cyc [0:2][0:2][0:1];
    integer pass_cnt [0:2];
    integer fail_cnt [0:2];

    task automatic run_a0(input int prec, input int vlen, input int expected, input bit inject_stall, output int cyc_out, output bit ok);
        int idx;
        int stall_cnt;
        @(negedge clk);
        a0_prec = prec[1:0];
        a0_len  = vlen[7:0];
        a0_start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        a0_start = 1'b0;

        idx = 0;
        stall_cnt = 0;
        while (!a0_done) begin
            @(negedge clk);
            // Test busy-ignore: pulse start once mid-transaction
            a0_start = (idx == 2) ? 1'b1 : 1'b0;
            if (idx < vlen) begin
                if (inject_stall && ((stall_cnt % 5) == 2)) begin
                    a0_in_valid = 1'b0;
                end else begin
                    a0_in_valid = 1'b1;
                    a0_a = vec_a[idx][7:0];
                    a0_b = vec_b[idx][7:0];
                end
            end else begin
                a0_in_valid = 1'b0;
            end
            @(posedge clk);
            stall_cnt++;
            if (a0_in_valid && a0_in_ready) begin
                idx++;
            end
            #1;
        end
        a0_start = 1'b0;
        a0_in_valid = 1'b0;
        cyc_out = a0_cyc;
        ok = (a0_acc === expected);
        if (!ok) begin
            $display("ERROR A0 prec=%0d len=%0d got=%0d exp=%0d", prec, vlen, a0_acc, expected);
        end
    endtask

    task automatic run_a1(input int prec, input int vlen, input int expected, input bit inject_stall, output int cyc_out, output bit ok);
        int idx;
        int stall_cnt;
        @(negedge clk);
        a1_prec = prec[1:0];
        a1_len  = vlen[7:0];
        a1_start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        a1_start = 1'b0;

        idx = 0;
        stall_cnt = 0;
        while (!a1_done) begin
            @(negedge clk);
            a1_start = (idx == 2) ? 1'b1 : 1'b0;
            if (idx < vlen) begin
                if (inject_stall && ((stall_cnt % 7) == 3)) begin
                    a1_in_valid = 1'b0;
                end else begin
                    a1_in_valid = 1'b1;
                    a1_a = vec_a[idx][7:0];
                    a1_b = vec_b[idx][7:0];
                end
            end else begin
                a1_in_valid = 1'b0;
            end
            @(posedge clk);
            stall_cnt++;
            if (a1_in_valid && a1_in_ready) begin
                idx++;
            end
            #1;
        end
        a1_start = 1'b0;
        a1_in_valid = 1'b0;
        cyc_out = a1_cyc;
        ok = (a1_acc === expected);
        if (!ok) begin
            $display("ERROR A1 prec=%0d len=%0d got=%0d exp=%0d", prec, vlen, a1_acc, expected);
        end
    endtask

    task automatic run_a2(input int prec, input int vlen, input int expected, input bit inject_stall, output int cyc_out, output bit ok);
        int beat, n_beats, lanes, l;
        int stall_cnt;
        logic [31:0] pa, pb;
        lanes   = (prec == 0) ? 1 : (prec == 1 ? 4 : 16);
        n_beats = vlen / lanes;

        @(negedge clk);
        a2_prec = prec[1:0];
        a2_len  = vlen[7:0];
        a2_start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        a2_start = 1'b0;

        beat = 0;
        stall_cnt = 0;
        while (!a2_done) begin
            @(negedge clk);
            a2_start = (beat == 1) ? 1'b1 : 1'b0;
            if (beat < n_beats) begin
                if (inject_stall && ((stall_cnt % 5) == 2)) begin
                    a2_in_valid = 1'b0;
                end else begin
                    pa = 32'd0;
                    pb = 32'd0;
                    if (prec == 0) begin
                        pa[7:0] = vec_a[beat][7:0];
                        pb[7:0] = vec_b[beat][7:0];
                    end else if (prec == 1) begin
                        for (l = 0; l < 4; l++) begin
                            pa[4*l +: 4] = vec_a[beat*4 + l][3:0];
                            pb[4*l +: 4] = vec_b[beat*4 + l][3:0];
                        end
                    end else begin
                        for (l = 0; l < 16; l++) begin
                            pa[2*l +: 2] = vec_a[beat*16 + l][1:0];
                            pb[2*l +: 2] = vec_b[beat*16 + l][1:0];
                        end
                    end
                    a2_in_valid = 1'b1;
                    a2_a = pa;
                    a2_b = pb;
                end
            end else begin
                a2_in_valid = 1'b0;
            end
            @(posedge clk);
            stall_cnt++;
            if (a2_in_valid && a2_in_ready) begin
                beat++;
            end
            #1;
        end
        a2_start = 1'b0;
        a2_in_valid = 1'b0;
        cyc_out = a2_cyc;
        ok = (a2_acc === expected);
        if (!ok) begin
            $display("ERROR A2 prec=%0d len=%0d got=%0d exp=%0d", prec, vlen, a2_acc, expected);
        end
    endtask

    initial begin
        int fd, n_cases, c, i, prec, vlen, exp_val, len_idx;
        int cyc0, cyc1, cyc2;
        bit ok0, ok1, ok2, do_stall;

        a0_start = 0; a0_in_valid = 0; a0_prec = 0; a0_len = 0; a0_a = 0; a0_b = 0;
        a1_start = 0; a1_in_valid = 0; a1_prec = 0; a1_len = 0; a1_a = 0; a1_b = 0;
        a2_start = 0; a2_in_valid = 0; a2_prec = 0; a2_len = 0; a2_a = 0; a2_b = 0;
        for (int v = 0; v < 3; v++) begin
            pass_cnt[v] = 0; fail_cnt[v] = 0;
            for (int p = 0; p < 3; p++)
                for (int li = 0; li < 2; li++) rec_cyc[v][p][li] = -1;
        end

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        fd = $fopen("vectors_a.txt", "r");
        if (fd == 0) begin
            $display("FATAL: cannot open vectors_a.txt");
            $fatal(1);
        end
        if ($fscanf(fd, "%d\n", n_cases) != 1) $fatal(1);

        for (c = 0; c < n_cases; c++) begin
            if ($fscanf(fd, "%d %d %d\n", prec, vlen, exp_val) != 3) $fatal(1);
            for (i = 0; i < vlen; i++) begin
                if ($fscanf(fd, "%d %d\n", vec_a[i], vec_b[i]) != 2) $fatal(1);
            end
            len_idx  = (vlen == 16) ? 0 : 1;
            // Inject input stalls on 10% of cases to verify valid/ready backpressure
            do_stall = ((c % 10) == 9);

            run_a0(prec, vlen, exp_val, do_stall, cyc0, ok0);
            run_a1(prec, vlen, exp_val, do_stall, cyc1, ok1);
            run_a2(prec, vlen, exp_val, do_stall, cyc2, ok2);

            if (ok0) pass_cnt[0]++; else fail_cnt[0]++;
            if (ok1) pass_cnt[1]++; else fail_cnt[1]++;
            if (ok2) pass_cnt[2]++; else fail_cnt[2]++;

            if (!do_stall && rec_cyc[0][prec][len_idx] < 0) begin
                rec_cyc[0][prec][len_idx] = cyc0;
                rec_cyc[1][prec][len_idx] = cyc1;
                rec_cyc[2][prec][len_idx] = cyc2;
            end
        end
        $fclose(fd);

        for (int v = 0; v < 3; v++) begin
            for (int p = 0; p < 3; p++) begin
                for (int li = 0; li < 2; li++) begin
                    $display("CYCLE_METRIC variant=A%0d prec=%0d len=%0d tx_cycles=%0d",
                             v, p, (li == 0 ? 16 : 64), rec_cyc[v][p][li]);
                end
            end
        end

        $display("SUMMARY A0 pass=%0d fail=%0d", pass_cnt[0], fail_cnt[0]);
        $display("SUMMARY A1 pass=%0d fail=%0d", pass_cnt[1], fail_cnt[1]);
        $display("SUMMARY A2 pass=%0d fail=%0d", pass_cnt[2], fail_cnt[2]);

        if (fail_cnt[0] == 0 && fail_cnt[1] == 0 && fail_cnt[2] == 0) begin
            $display("TOPIC_A_SIM_PASS total_cases_per_variant=%0d", n_cases);
        end else begin
            $display("TOPIC_A_SIM_FAIL");
            $fatal(1);
        end
        $finish;
    end
endmodule
