#!/usr/bin/env python3
"""Bit-accurate fixed-point & float64 reference model, LUT/PWL coefficient generator,
and accuracy sweep for Topic C (Softmax Hardware Accelerator).

Formats:
  - Input x_i: signed Q8.8 (16-bit signed integer, value = raw / 256.0)
  - Diff d_i = x_i - max(x): signed 17-bit Q9.8; domain clipped to [-8.0, 0.0] ([-2048, 0])
  - Exp e_i: unsigned Q1.15 (0 .. 32768; exp(0) = 32768; d_i < -2048 -> 0)
  - Sum S = sum(e_i): unsigned 24-bit Q9.15
  - Output p_i = min(32768, ((e_i << 15) + (S >> 1)) // S): unsigned Q1.15 (1.0 = 32768)
"""
import math
import os
import random

SEED = 20261129
Q_IN_SCALE = 256.0
Q_OUT_SCALE = 32768.0
CLIP_MIN_RAW = -2048  # -8.0 in Q8.8


def softmax_float64(x_raw_list):
    xs = [r / Q_IN_SCALE for r in x_raw_list]
    mx = max(xs)
    exps = [math.exp(x - mx) for x in xs]
    s = sum(exps)
    return [e / s for e in exps]


def build_lut_table(entries: int):
    """Build midpoint LUT for u = -diff_raw in 1..2048 mapped to 0..entries-1."""
    step = 2048 // entries
    table = []
    for idx in range(entries):
        u_mid = idx * step + (step / 2.0) + 0.5
        val = int(round(Q_OUT_SCALE * math.exp(-u_mid / Q_IN_SCALE)))
        val = max(0, min(32768, val))
        table.append(val)
    return table


def exp_lut_fixed(diff_raw: int, table, entries: int) -> int:
    if diff_raw < CLIP_MIN_RAW:
        return 0
    if diff_raw >= 0:
        return 32768
    u = -diff_raw  # 1 .. 2048
    shift = {64: 5, 256: 3}[entries]
    idx = (u - 1) >> shift
    return table[idx]


def build_pwl_coeffs(segments: int):
    """Build minimax-style least-squares linear fit per uniform segment on u in [0, 2048).
    Evaluation:
      seg_idx = u >> frac_bits
      frac    = u & ((1 << frac_bits) - 1)
      y = clamp(intercept[seg_idx] - ((slope[seg_idx] * frac + (1 << (frac_bits-1))) >> frac_bits), 0, 32768)
    Here slope[k] represents total drop across the segment (positive integer in Q1.15).
    """
    seg_width = 2048 // segments
    frac_bits = int(math.log2(seg_width))
    intercepts = []
    slopes = []
    for k in range(segments):
        # Fit y(f) = a - b * (f / seg_width) over f = 0..seg_width-1 by least squares
        xs = [f / float(seg_width) for f in range(seg_width)]
        ys = [Q_OUT_SCALE * math.exp(-(k * seg_width + f) / Q_IN_SCALE) for f in range(seg_width)]
        n = len(xs)
        mx = sum(xs) / n
        my = sum(ys) / n
        num = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
        den = sum((x - mx) ** 2 for x in xs)
        slope_f = -num / den  # positive drop across segment
        inter_f = my + slope_f * mx
        inter_i = max(0, min(32768, int(round(inter_f))))
        slope_i = max(0, min(32768, int(round(slope_f))))
        intercepts.append(inter_i)
        slopes.append(slope_i)
    return intercepts, slopes, frac_bits


def exp_pwl_fixed(diff_raw: int, intercepts, slopes, frac_bits: int) -> int:
    if diff_raw < CLIP_MIN_RAW:
        return 0
    if diff_raw >= 0:
        return 32768
    u = -diff_raw  # 1 .. 2048
    if u >= 2048:
        # u == 2048 is exact -8.0 -> use end of last segment
        k = len(intercepts) - 1
        frac = (1 << frac_bits) - 1
    else:
        k = u >> frac_bits
        frac = u & ((1 << frac_bits) - 1)
    half = 1 << (frac_bits - 1)
    drop = (slopes[k] * frac + half) >> frac_bits
    val = intercepts[k] - drop
    if val < 0:
        return 0
    if val > 32768:
        return 32768
    return val


def softmax_fixed(x_raw_list, exp_fn):
    mx = max(x_raw_list)
    exps = [exp_fn(x - mx) for x in x_raw_list]
    s = sum(exps)
    half_s = s >> 1
    probs = [min(32768, ((e << 15) + half_s) // s) for e in exps]
    return probs


def generate_test_vectors(vec_len: int, n_random: int = 100):
    rng = random.Random(SEED + vec_len)
    directed = [
        [0] * vec_len,                                                # all equal zero
        [1024] * vec_len,                                             # all equal positive (+4.0)
        [-2048] * vec_len,                                            # all equal negative (-8.0)
        [2048] + [0] * (vec_len - 1),                                 # single dominant value (+8 diff)
        [0] + [-3072] * (vec_len - 1),                                # extreme negative diff (clipped < -8)
        [1000 + i for i in range(vec_len)],                           # nearly equal (tiny diffs)
        [2048, 2048] + [-1024] * (vec_len - 2),                       # tied top-1
        [int(-2048 + (4096 * i) / max(1, vec_len - 1)) for i in range(vec_len)],  # wide ramp [-8, +8]
        [32767] + [-32768] * (vec_len - 1),                           # full Q8.8 dynamic range (tests diff overflow)
        [-32768] * vec_len,                                           # all min Q8.8
    ]
    rand_cases = []
    for idx in range(n_random):
        if idx < n_random // 2:
            # Typical logit spread [-6.0, +6.0]
            rand_cases.append([rng.randint(-1536, 1536) for _ in range(vec_len)])
        else:
            # Wider logit spread [-16.0, +16.0] including clipping regime
            rand_cases.append([rng.randint(-4096, 4096) for _ in range(vec_len)])
    return directed + rand_cases


def evaluate_config(name: str, exp_fn, vec_len: int, vectors):
    abs_errs = []
    sum_errs = []
    top1_ok = 0
    for xv in vectors:
        ref = softmax_float64(xv)
        fix_q = softmax_fixed(xv, exp_fn)
        fix = [q / Q_OUT_SCALE for q in fix_q]
        for r, f in zip(ref, fix):
            abs_errs.append(abs(r - f))
        sum_errs.append(abs(sum(fix) - 1.0))
        # Tie-aware top-1 agreement: fixed argmax must be among float64 argmaxes (within 1e-12)
        rmax = max(ref)
        ref_top = {i for i, v in enumerate(ref) if abs(v - rmax) <= 1e-12}
        fmax = max(fix_q)
        fix_top = {i for i, v in enumerate(fix_q) if v == fmax}
        if fix_top & ref_top:
            top1_ok += 1
    mae = sum(abs_errs) / len(abs_errs)
    max_ae = max(abs_errs)
    mean_se = sum(sum_errs) / len(sum_errs)
    max_se = max(sum_errs)
    top1_rate = top1_ok / len(vectors)
    return {
        "name": name, "N": vec_len, "n_vec": len(vectors),
        "mae": mae, "max_abs_err": max_ae,
        "mean_sum_err": mean_se, "max_sum_err": max_se,
        "top1_agree": top1_rate,
    }


def write_sv_tables(rtl_dir: str):
    """Emit synthesizable SystemVerilog header containing exact Python-generated LUT & PWL tables."""
    lut64 = build_lut_table(64)
    lut256 = build_lut_table(256)
    pwl4_i, pwl4_s, _ = build_pwl_coeffs(4)
    pwl8_i, pwl8_s, _ = build_pwl_coeffs(8)
    pwl16_i, pwl16_s, _ = build_pwl_coeffs(16)

    os.makedirs(rtl_dir, exist_ok=True)
    sv_path = os.path.join(rtl_dir, "softmax_exp_pkg.sv")
    with open(sv_path, "w", encoding="utf-8") as f:
        f.write("`timescale 1ns/1ps\n")
        f.write("// Auto-generated by ref_topic_c.py — LUT and PWL exp(-u/256) tables in unsigned Q1.15.\n")
        f.write("package softmax_exp_pkg;\n")

        def emit_arr(name, vals):
            f.write(f"    localparam logic [15:0] {name} [0:{len(vals)-1}] = '{{\n")
            for idx in range(0, len(vals), 8):
                chunk = ", ".join(f"16'd{v}" for v in vals[idx:idx+8])
                comma = "," if (idx + 8) < len(vals) else ""
                f.write(f"        {chunk}{comma}\n")
            f.write("    };\n\n")

        emit_arr("LUT64_TBL", lut64)
        emit_arr("LUT256_TBL", lut256)
        emit_arr("PWL4_INTER", pwl4_i)
        emit_arr("PWL4_SLOPE", pwl4_s)
        emit_arr("PWL8_INTER", pwl8_i)
        emit_arr("PWL8_SLOPE", pwl8_s)
        emit_arr("PWL16_INTER", pwl16_i)
        emit_arr("PWL16_SLOPE", pwl16_s)
        f.write("endpackage\n")
    print(f"[ref_topic_c] Wrote SV coefficient package -> {sv_path}")


def write_tb_vectors(tb_dir: str):
    """Write golden vectors for N=16 (and N=32/64) for all 5 exp configs."""
    lut64 = build_lut_table(64)
    lut256 = build_lut_table(256)
    pwl4_i, pwl4_s, pwl4_fb = build_pwl_coeffs(4)
    pwl8_i, pwl8_s, pwl8_fb = build_pwl_coeffs(8)
    pwl16_i, pwl16_s, pwl16_fb = build_pwl_coeffs(16)

    configs = [
        ("lut64",  lambda d: exp_lut_fixed(d, lut64, 64)),
        ("lut256", lambda d: exp_lut_fixed(d, lut256, 256)),
        ("pwl4",   lambda d: exp_pwl_fixed(d, pwl4_i, pwl4_s, pwl4_fb)),
        ("pwl8",   lambda d: exp_pwl_fixed(d, pwl8_i, pwl8_s, pwl8_fb)),
        ("pwl16",  lambda d: exp_pwl_fixed(d, pwl16_i, pwl16_s, pwl16_fb)),
    ]

    os.makedirs(tb_dir, exist_ok=True)
    # Print full accuracy table across N=16, 32, 64
    print("\n=== Topic C Float64 Accuracy Sweep ===")
    print(f"{'Config':<8} {'N':>3} {'MAE':>10} {'MaxAbsErr':>10} {'MeanSumErr':>11} {'MaxSumErr':>10} {'Top1Agree':>10}")
    sweep_rows = []
    for N in (16, 32, 64):
        vecs = generate_test_vectors(N, n_random=100)
        for cname, fn in configs:
            m = evaluate_config(cname, fn, N, vecs)
            sweep_rows.append(m)
            print(f"{cname:<8} {N:>3} {m['mae']:>10.6f} {m['max_abs_err']:>10.6f} "
                  f"{m['mean_sum_err']:>11.6f} {m['max_sum_err']:>10.6f} {m['top1_agree']:>10.4f}")

        # Save vector files for N=16 (primary RTL verification) and N=64
        if N == 16:
            vpath = os.path.join(tb_dir, "vectors_c_n16.txt")
            with open(vpath, "w", encoding="utf-8") as f:
                f.write(f"{len(vecs)} {N}\n")
                for xv in vecs:
                    f.write(" ".join(str(x) for x in xv) + "\n")
                    for _, fn in configs:
                        pq = softmax_fixed(xv, fn)
                        f.write(" ".join(str(q) for q in pq) + "\n")
            print(f"[ref_topic_c] Wrote N=16 TB vectors ({len(vecs)} vectors x 5 configs) -> {vpath}")

    # Save sweep CSV for metrics.csv traceability
    import csv
    mpath = os.path.join(os.path.dirname(tb_dir), "model", "accuracy_sweep.csv")
    with open(mpath, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["name", "N", "n_vec", "mae", "max_abs_err", "mean_sum_err", "max_sum_err", "top1_agree"])
        w.writeheader()
        w.writerows(sweep_rows)


if __name__ == "__main__":
    base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    write_sv_tables(os.path.join(base, "rtl"))
    write_tb_vectors(os.path.join(base, "tb"))
