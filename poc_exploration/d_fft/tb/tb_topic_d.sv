`timescale 1ns/1ps
// Self-checking testbench for Topic D: D0 (Folded), D1 (Stage-Pipelined), D2 (Streaming R2SDF).
// Verifies 110 frames (10 directed + 100 seeded random) including back-to-back continuous frame streaming,
// frame overlap, natural-order output, and exact latency / II measurement.
module tb_topic_d;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    always #5 clk = ~clk;

    // D0 signals
    logic               d0_iv, d0_ir, d0_ov, d0_ol;
    logic signed [15:0] d0_ire, d0_iim, d0_ore, d0_oim;
    d0_fft16_folded u_d0 (
        .clk(clk), .rst_n(rst_n),
        .in_valid(d0_iv), .in_ready(d0_ir), .in_re(d0_ire), .in_im(d0_iim),
        .out_valid(d0_ov), .out_last(d0_ol), .out_re(d0_ore), .out_im(d0_oim)
    );

    // D1 signals
    logic               d1_iv, d1_ir, d1_ov, d1_ol;
    logic signed [15:0] d1_ire, d1_iim, d1_ore, d1_oim;
    d1_fft16_stage_pipe u_d1 (
        .clk(clk), .rst_n(rst_n),
        .in_valid(d1_iv), .in_ready(d1_ir), .in_re(d1_ire), .in_im(d1_iim),
        .out_valid(d1_ov), .out_last(d1_ol), .out_re(d1_ore), .out_im(d1_oim)
    );

    // D2 signals
    logic               d2_iv, d2_ir, d2_ov, d2_ol;
    logic signed [15:0] d2_ire, d2_iim, d2_ore, d2_oim;
    d2_fft16_r2sdf u_d2 (
        .clk(clk), .rst_n(rst_n),
        .in_valid(d2_iv), .in_ready(d2_ir), .in_re(d2_ire), .in_im(d2_iim),
        .out_valid(d2_ov), .out_last(d2_ol), .out_re(d2_ore), .out_im(d2_oim)
    );

    integer in_re_mem  [0:127][0:15];
    integer in_im_mem  [0:127][0:15];
    integer exp_re_mem [0:127][0:15];
    integer exp_im_mem [0:127][0:15];

    integer cyc;
    always_ff @(posedge clk) begin
        if (!rst_n) cyc <= 0;
        else        cyc <= cyc + 1;
    end

    // Monitor D1 and D2 streaming outputs concurrently
    integer d1_fidx, d1_sidx, d1_pass, d1_fail;
    integer d2_fidx, d2_sidx, d2_pass, d2_fail;
    integer d1_first_out_cyc, d1_f0_last_cyc, d1_f1_last_cyc;
    integer d2_first_out_cyc, d2_f0_last_cyc, d2_f1_last_cyc;
    integer stream_start_cyc;
    bit d1_frame_ok, d2_frame_ok;

    always @(posedge clk) begin
        if (rst_n) begin
            if (d1_ov) begin
                if (d1_fidx == 0 && d1_sidx == 0) d1_first_out_cyc = cyc - stream_start_cyc;
                if (d1_sidx == 0) d1_frame_ok = 1'b1;
                if (d1_ore !== exp_re_mem[d1_fidx][d1_sidx] || d1_oim !== exp_im_mem[d1_fidx][d1_sidx]) begin
                    $display("ERROR D1 frame=%0d idx=%0d got=(%0d,%0d) exp=(%0d,%0d)",
                             d1_fidx, d1_sidx, d1_ore, d1_oim,
                             exp_re_mem[d1_fidx][d1_sidx], exp_im_mem[d1_fidx][d1_sidx]);
                    d1_frame_ok = 1'b0;
                end
                if (d1_sidx == 15) begin
                    if (d1_fidx == 0) d1_f0_last_cyc = cyc - stream_start_cyc;
                    if (d1_fidx == 1) d1_f1_last_cyc = cyc - stream_start_cyc;
                    if (d1_frame_ok) d1_pass++; else d1_fail++;
                    d1_sidx = 0;
                    d1_fidx++;
                end else begin
                    d1_sidx++;
                end
            end

            if (d2_ov) begin
                if (d2_fidx == 0 && d2_sidx == 0) d2_first_out_cyc = cyc - stream_start_cyc;
                if (d2_sidx == 0) d2_frame_ok = 1'b1;
                if (d2_ore !== exp_re_mem[d2_fidx][d2_sidx] || d2_oim !== exp_im_mem[d2_fidx][d2_sidx]) begin
                    $display("ERROR D2 frame=%0d idx=%0d got=(%0d,%0d) exp=(%0d,%0d)",
                             d2_fidx, d2_sidx, d2_ore, d2_oim,
                             exp_re_mem[d2_fidx][d2_sidx], exp_im_mem[d2_fidx][d2_sidx]);
                    d2_frame_ok = 1'b0;
                end
                if (d2_sidx == 15) begin
                    if (d2_fidx == 0) d2_f0_last_cyc = cyc - stream_start_cyc;
                    if (d2_fidx == 1) d2_f1_last_cyc = cyc - stream_start_cyc;
                    if (d2_frame_ok) d2_pass++; else d2_fail++;
                    d2_sidx = 0;
                    d2_fidx++;
                end else begin
                    d2_sidx++;
                end
            end
        end
    end

    initial begin
        int fd, n_frames, f, s;
        int d0_pass, d0_fail, d0_first_cyc, d0_full_cyc, d0_start_c, d0_sidx;
        bit d0_ok;

        d0_iv = 0; d0_ire = 0; d0_iim = 0;
        d1_iv = 0; d1_ire = 0; d1_iim = 0;
        d2_iv = 0; d2_ire = 0; d2_iim = 0;
        d0_pass = 0; d0_fail = 0;
        d1_fidx = 0; d1_sidx = 0; d1_pass = 0; d1_fail = 0;
        d2_fidx = 0; d2_sidx = 0; d2_pass = 0; d2_fail = 0;
        d0_first_cyc = -1; d0_full_cyc = -1;

        fd = $fopen("vectors_d_n16.txt", "r");
        if (fd == 0) begin
            $display("FATAL: cannot open vectors_d_n16.txt");
            $fatal(1);
        end
        if ($fscanf(fd, "%d\n", n_frames) != 1) $fatal(1);
        for (f = 0; f < n_frames; f++) begin
            for (s = 0; s < 16; s++)
                if ($fscanf(fd, "%d %d\n", in_re_mem[f][s], in_im_mem[f][s]) != 2) $fatal(1);
            for (s = 0; s < 16; s++)
                if ($fscanf(fd, "%d %d\n", exp_re_mem[f][s], exp_im_mem[f][s]) != 2) $fatal(1);
        end
        $fclose(fd);

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 1) Test D0 (Folded) frame-by-frame across all n_frames
        for (f = 0; f < n_frames; f++) begin
            while (!d0_ir) @(posedge clk);
            d0_start_c = cyc;
            for (s = 0; s < 16; s++) begin
                @(negedge clk);
                d0_iv  = 1'b1;
                d0_ire = in_re_mem[f][s][15:0];
                d0_iim = in_im_mem[f][s][15:0];
                @(posedge clk);
            end
            @(negedge clk);
            d0_iv = 1'b0;

            d0_ok   = 1'b1;
            d0_sidx = 0;
            while (d0_sidx < 16) begin
                @(posedge clk);
                #1;
                if (d0_ov) begin
                    if (f == 0 && d0_sidx == 0) d0_first_cyc = cyc - d0_start_c;
                    if (d0_ore !== exp_re_mem[f][d0_sidx] || d0_oim !== exp_im_mem[f][d0_sidx]) begin
                        $display("ERROR D0 frame=%0d idx=%0d got=(%0d,%0d) exp=(%0d,%0d)",
                                 f, d0_sidx, d0_ore, d0_oim, exp_re_mem[f][d0_sidx], exp_im_mem[f][d0_sidx]);
                        d0_ok = 1'b0;
                    end
                    if (f == 0 && d0_sidx == 15) d0_full_cyc = cyc - d0_start_c;
                    d0_sidx++;
                end
            end
            if (d0_ok) d0_pass++; else d0_fail++;
        end

        // 2) Stream ALL n_frames continuously back-to-back into D1 and D2 simultaneously!
        @(posedge clk);
        stream_start_cyc = cyc;
        for (f = 0; f < n_frames; f++) begin
            for (s = 0; s < 16; s++) begin
                @(negedge clk);
                d1_iv  = 1'b1; d1_ire = in_re_mem[f][s][15:0]; d1_iim = in_im_mem[f][s][15:0];
                d2_iv  = 1'b1; d2_ire = in_re_mem[f][s][15:0]; d2_iim = in_im_mem[f][s][15:0];
                @(posedge clk);
            end
        end
        @(negedge clk);
        d1_iv = 1'b0;
        d2_iv = 1'b0;

        // Wait for both D1 and D2 to drain all n_frames
        repeat (200) @(posedge clk);

        $display("FFT_METRIC variant=D0_folded     first_out_cyc=%0d full_frame_cyc=%0d frame_ii_cyc=%0d",
                 d0_first_cyc, d0_full_cyc, d0_full_cyc);
        $display("FFT_METRIC variant=D1_stage_pipe first_out_cyc=%0d full_frame_cyc=%0d frame_ii_cyc=%0d",
                 d1_first_out_cyc, d1_f0_last_cyc, d1_f1_last_cyc - d1_f0_last_cyc);
        $display("FFT_METRIC variant=D2_r2sdf      first_out_cyc=%0d full_frame_cyc=%0d frame_ii_cyc=%0d",
                 d2_first_out_cyc, d2_f0_last_cyc, d2_f1_last_cyc - d2_f0_last_cyc);

        $display("SUMMARY D0 pass=%0d fail=%0d", d0_pass, d0_fail);
        $display("SUMMARY D1 pass=%0d fail=%0d", d1_pass, d1_fail);
        $display("SUMMARY D2 pass=%0d fail=%0d", d2_pass, d2_fail);

        if (d0_pass == n_frames && d0_fail == 0 &&
            d1_pass == n_frames && d1_fail == 0 &&
            d2_pass == n_frames && d2_fail == 0) begin
            $display("TOPIC_D_SIM_PASS total_frames_per_variant=%0d", n_frames);
        end else begin
            $display("TOPIC_D_SIM_FAIL d0=%0d/%0d d1=%0d/%0d d2=%0d/%0d",
                     d0_pass, n_frames, d1_pass, n_frames, d2_pass, n_frames);
            $fatal(1);
        end
        $finish;
    end
endmodule
