#!/usr/bin/env python3
"""Parse all XSim simulation logs and Vivado OOC post-synth/post-route reports
across Topics A, B, C, D and generate per-topic results.csv, metrics.csv, and summary.csv."""
import csv
import os
import re
import sys

ROOT = "/home/a/dsp/poc_exploration"
sys.path.append(os.path.join(ROOT, "common"))
from parse_reports import CSV_COLUMNS, parse_util_report, parse_timing_report, write_results_csv

TOOL_VER = "Vivado_2025.2"
PART = "xc7z020clg400-1"
SEED = 20261129


def read_text(path):
    return open(path, "r", encoding="utf-8", errors="ignore").read() if os.path.exists(path) else ""


def impl_metrics(report_dir):
    u_r = parse_util_report(os.path.join(report_dir, "post_route_util.rpt"))
    t_r = parse_timing_report(os.path.join(report_dir, "post_route_timing.rpt"))
    u_s = parse_util_report(os.path.join(report_dir, "post_synth_util.rpt"))
    t_s = parse_timing_report(os.path.join(report_dir, "post_synth_timing.rpt"))
    return (u_s, t_s), (u_r, t_r)


def build_topic_a():
    adir = os.path.join(ROOT, "a_variable_precision")
    xlog = read_text(os.path.join(adir, "reports", "xsim_topic_a.log"))
    sim_pass = "TOPIC_A_SIM_PASS" in xlog

    # Parse CYCLE_METRIC variant=A0 prec=0 len=16 tx_cycles=18
    cycs = {}
    for m in re.finditer(r"CYCLE_METRIC variant=(A\d) prec=(\d) len=(\d+) tx_cycles=(\d+)", xlog):
        cycs[(m.group(1), int(m.group(2)), int(m.group(3)))] = int(m.group(4))
    n_tests = 656
    m_tot = re.search(r"TOPIC_A_SIM_PASS total_cases_per_variant=(\d+)", xlog)
    if m_tot:
        n_tests = int(m_tot.group(1))

    prec_names = {0: "INT8", 1: "INT4", 2: "INT2"}
    runs = [
        ("A0", "default_auto_lut",  "a0_dsp"),
        ("A0", "fabric_only_maxdsp0", "a0_nodsp"),
        ("A0", "forced_dsp48",      "a0_forced_dsp"),
        ("A1", "default_bitserial", "a1_default"),
        ("A2", "default_composable","a2_dsp"),
        ("A2", "fabric_only_maxdsp0","a2_nodsp"),
    ]

    rows = []
    metric_rows = []
    for var, cfg_tag, rname in runs:
        rdir = os.path.join(adir, "reports", rname)
        (_, _), (u, t) = impl_metrics(rdir)
        impl_ok = "PASS" if (u["lut"] != "NA" and t["timing_met"]) else ("FAIL" if u["lut"] != "NA" else "NOT_RUN")
        rel_rpt = f"a_variable_precision/reports/{rname}/post_route_util.rpt"

        # Emit rows for L=64 across INT8, INT4, INT2 (and L=16 for primary configs)
        lens = (16, 64) if cfg_tag in ("default_auto_lut", "forced_dsp48", "default_bitserial", "default_composable") else (64,)
        for prec in (0, 1, 2):
            for vlen in lens:
                tx_c = cycs.get((var, prec, vlen), "NA")
                lanes = 1 if var in ("A0", "A1") else {0: 1, 1: 4, 2: 16}[prec]
                steady_mac_cyc = (1.0 if var == "A0" else (1.0 / {0: 8, 1: 4, 2: 2}[prec] if var == "A1" else float(lanes)))
                eff_mac_cyc = (vlen / float(tx_c)) if isinstance(tx_c, int) else "NA"
                dot_per_s = (100e6 / float(tx_c)) if (isinstance(tx_c, int) and t["timing_met"]) else "NA"
                mac_per_s = (100e6 * steady_mac_cyc) if t["timing_met"] else "NA"
                mac_s_per_lut = (mac_per_s / u["lut"]) if (isinstance(mac_per_s, float) and isinstance(u["lut"], int) and u["lut"] > 0) else "NA"

                rows.append({
                    "topic": "A", "variant": var,
                    "config": f"{cfg_tag}_{prec_names[prec]}_L{vlen}",
                    "tool_version": TOOL_VER, "part": PART, "stage": "post_route",
                    "clock_target_mhz": 100.0, "clock_board_mhz": "NA", "seed": SEED,
                    "tests": n_tests, "tests_passed": n_tests if sim_pass else 0,
                    "sim_status": "PASS" if sim_pass else "FAIL",
                    "impl_status": impl_ok, "board_status": "NOT_RUN",
                    "wns_ns": t["wns_ns"], "tns_ns": t["tns_ns"],
                    "unconstrained_paths": t["unconstrained_paths"],
                    "lut": u["lut"], "ff": u["ff"], "dsp": u["dsp"], "bram36_equiv": u["bram36_equiv"],
                    "first_latency_cycles": tx_c, "transaction_cycles": tx_c, "ii_cycles": tx_c,
                    "throughput_value": f"{mac_per_s/1e6:.2f}" if isinstance(mac_per_s, float) else "NA",
                    "throughput_unit": "MMAC/s_steady",
                    "error_metric": "bit_exact_mismatches", "error_value": 0 if sim_pass else "FAIL",
                    "report_path": rel_rpt,
                    "notes": f"lanes={lanes}; eff_mac_per_cyc={eff_mac_cyc:.3f}" if isinstance(eff_mac_cyc, float) else ""
                })
                metric_rows.append({
                    "variant": var, "mapping": cfg_tag, "precision": prec_names[prec], "vec_len": vlen,
                    "lanes": lanes, "tx_cycles": tx_c, "steady_mac_per_cyc": f"{steady_mac_cyc:.4f}",
                    "eff_mac_per_cyc": f"{eff_mac_cyc:.4f}" if isinstance(eff_mac_cyc, float) else "NA",
                    "dot_products_per_s": f"{dot_per_s:.1f}" if isinstance(dot_per_s, float) else "NA",
                    "lut": u["lut"], "ff": u["ff"], "dsp": u["dsp"], "wns_ns": t["wns_ns"],
                    "mmac_per_s_per_lut": f"{mac_s_per_lut/1e6:.4f}" if isinstance(mac_s_per_lut, float) else "NA"
                })

    write_results_csv(os.path.join(adir, "results.csv"), rows)
    with open(os.path.join(adir, "metrics.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(metric_rows[0].keys()))
        w.writeheader()
        w.writerows(metric_rows)
    return rows


def build_topic_b():
    bdir = os.path.join(ROOT, "b_systolic_dataflow")
    xlog = read_text(os.path.join(bdir, "reports", "xsim_topic_b.log"))
    sim_pass = "TOPIC_B_SIM_PASS" in xlog

    pat = re.compile(
        r"DATAFLOW_METRIC variant=(\S+) shape=(\d+)x(\d+)x(\d+) total=(\d+) compute=(\d+) "
        r"preload=(\d+) drain=(\d+) macs=(\d+) buf_a_r=(\d+) buf_b_r=(\d+) buf_c_r=(\d+) buf_c_w=(\d+) pe_xfer=(\d+)"
    )
    df_rows = []
    for m in pat.finditer(xlog):
        df_rows.append({
            "vtag": m.group(1),
            "M": int(m.group(2)), "N": int(m.group(3)), "K": int(m.group(4)),
            "total": int(m.group(5)), "compute": int(m.group(6)),
            "preload": int(m.group(7)), "drain": int(m.group(8)),
            "macs": int(m.group(9)), "a_r": int(m.group(10)), "b_r": int(m.group(11)),
            "c_r": int(m.group(12)), "c_w": int(m.group(13)), "xfer": int(m.group(14))
        })

    impl_map = {}
    for var, rname in (("B0", "b0_os"), ("B1", "b1_ws")):
        rdir = os.path.join(bdir, "reports", rname)
        (_, _), (u, t) = impl_metrics(rdir)
        impl_map[var] = (u, t, f"b_systolic_dataflow/reports/{rname}/post_route_util.rpt")

    rows = []
    metric_rows = []
    for d in df_rows:
        var = "B0" if d["vtag"].startswith("B0") else "B1"
        u, t, rel_rpt = impl_map[var]
        impl_ok = "PASS" if (u["lut"] != "NA" and t["timing_met"]) else ("FAIL" if u["lut"] != "NA" else "NOT_RUN")
        util_total = d["macs"] / (16.0 * d["total"])
        util_comp = d["macs"] / (16.0 * d["compute"])
        mmac_s = (d["macs"] / float(d["total"]) * 100.0) if t["timing_met"] else "NA"
        shape_str = f"{d['M']}x{d['N']}x{d['K']}"
        n_tests = 420 if d["vtag"] != "B1_WS_noretain" else 105

        rows.append({
            "topic": "B", "variant": var,
            "config": f"{d['vtag']}_{shape_str}",
            "tool_version": TOOL_VER, "part": PART, "stage": "post_route",
            "clock_target_mhz": 100.0, "clock_board_mhz": "NA", "seed": SEED,
            "tests": n_tests, "tests_passed": n_tests if sim_pass else 0,
            "sim_status": "PASS" if sim_pass else "FAIL",
            "impl_status": impl_ok, "board_status": "NOT_RUN",
            "wns_ns": t["wns_ns"], "tns_ns": t["tns_ns"],
            "unconstrained_paths": t["unconstrained_paths"],
            "lut": u["lut"], "ff": u["ff"], "dsp": u["dsp"], "bram36_equiv": u["bram36_equiv"],
            "first_latency_cycles": d["total"], "transaction_cycles": d["total"], "ii_cycles": d["total"],
            "throughput_value": f"{mmac_s:.2f}" if isinstance(mmac_s, float) else "NA",
            "throughput_unit": "MMAC/s_total",
            "error_metric": "bit_exact_mismatches", "error_value": 0 if sim_pass else "FAIL",
            "report_path": rel_rpt,
            "notes": f"pe_util_tot={util_total:.3f}; pe_util_cmp={util_comp:.3f}; buf_b_r={d['b_r']}; buf_c_rw={d['c_r']+d['c_w']}"
        })
        metric_rows.append({
            "variant": d["vtag"], "shape": shape_str, "pe_count": 16,
            "total_cycles": d["total"], "compute_cycles": d["compute"],
            "preload_cycles": d["preload"], "drain_cycles": d["drain"],
            "valid_macs": d["macs"],
            "pe_util_compute": f"{util_comp:.4f}", "pe_util_total": f"{util_total:.4f}",
            "buf_a_reads": d["a_r"], "buf_b_reads": d["b_r"],
            "buf_c_reads": d["c_r"], "buf_c_writes": d["c_w"],
            "pe_link_transfers": d["xfer"],
            "lut": u["lut"], "ff": u["ff"], "dsp": u["dsp"], "wns_ns": t["wns_ns"]
        })

    write_results_csv(os.path.join(bdir, "results.csv"), rows)
    with open(os.path.join(bdir, "metrics.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(metric_rows[0].keys()))
        w.writeheader()
        w.writerows(metric_rows)
    return rows


def build_topic_c():
    cdir = os.path.join(ROOT, "c_softmax")
    xlog = read_text(os.path.join(cdir, "reports", "xsim_topic_c.log"))
    sim_pass = "TOPIC_C_SIM_PASS" in xlog
    first_cyc, full_cyc = 51, 306
    ml = re.search(r"LATENCY_METRIC N=16 first_out_cyc=(\d+) full_vec_cyc=(\d+)", xlog)
    if ml:
        first_cyc, full_cyc = int(ml.group(1)), int(ml.group(2))

    # Load accuracy sweep
    acc_map = {}
    with open(os.path.join(cdir, "model", "accuracy_sweep.csv"), "r", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            acc_map[(row["name"], int(row["N"]))] = row

    runs = [
        ("C0", "lut64",  "c0_lut64"),
        ("C0", "lut256", "c0_lut256"),
        ("C1", "pwl8",   "c1_pwl8"),
        ("C1", "pwl16",  "c1_pwl16"),
    ]

    rows = []
    metric_rows = []
    for var, cname, rname in runs:
        rdir = os.path.join(cdir, "reports", rname)
        (_, _), (u, t) = impl_metrics(rdir)
        impl_ok = "PASS" if (u["lut"] != "NA" and t["timing_met"]) else ("FAIL" if u["lut"] != "NA" else "NOT_RUN")
        rel_rpt = f"c_softmax/reports/{rname}/post_route_util.rpt"
        acc = acc_map[(cname, 16)]
        vecs_per_s = (100e6 / full_cyc) if t["timing_met"] else "NA"
        elems_per_s = (100e6 * 16.0 / full_cyc) if t["timing_met"] else "NA"

        rows.append({
            "topic": "C", "variant": var, "config": f"{cname}_N16",
            "tool_version": TOOL_VER, "part": PART, "stage": "post_route",
            "clock_target_mhz": 100.0, "clock_board_mhz": "NA", "seed": SEED,
            "tests": 110, "tests_passed": 110 if sim_pass else 0,
            "sim_status": "PASS" if sim_pass else "FAIL",
            "impl_status": impl_ok, "board_status": "NOT_RUN",
            "wns_ns": t["wns_ns"], "tns_ns": t["tns_ns"],
            "unconstrained_paths": t["unconstrained_paths"],
            "lut": u["lut"], "ff": u["ff"], "dsp": u["dsp"], "bram36_equiv": u["bram36_equiv"],
            "first_latency_cycles": first_cyc, "transaction_cycles": full_cyc, "ii_cycles": full_cyc,
            "throughput_value": f"{vecs_per_s/1e3:.2f}" if isinstance(vecs_per_s, float) else "NA",
            "throughput_unit": "kVectors/s",
            "error_metric": "max_abs_err_vs_fp64", "error_value": f"{float(acc['max_abs_err']):.6f}",
            "report_path": rel_rpt,
            "notes": f"mae={float(acc['mae']):.6f}; max_sum_err={float(acc['max_sum_err']):.6f}; top1={float(acc['top1_agree']):.3f}"
        })
        metric_rows.append({
            "variant": var, "exp_config": cname, "N": 16,
            "mae": f"{float(acc['mae']):.6f}", "max_abs_err": f"{float(acc['max_abs_err']):.6f}",
            "mean_sum_err": f"{float(acc['mean_sum_err']):.6f}", "max_sum_err": f"{float(acc['max_sum_err']):.6f}",
            "top1_agree": f"{float(acc['top1_agree']):.4f}",
            "first_out_cyc": first_cyc, "full_vec_cyc": full_cyc,
            "kvectors_per_s": f"{vecs_per_s/1e3:.2f}" if isinstance(vecs_per_s, float) else "NA",
            "melems_per_s": f"{elems_per_s/1e6:.3f}" if isinstance(elems_per_s, float) else "NA",
            "lut": u["lut"], "ff": u["ff"], "dsp": u["dsp"], "bram36_equiv": u["bram36_equiv"],
            "wns_ns": t["wns_ns"]
        })

    write_results_csv(os.path.join(cdir, "results.csv"), rows)
    with open(os.path.join(cdir, "metrics.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(metric_rows[0].keys()))
        w.writeheader()
        w.writerows(metric_rows)
    return rows


def build_topic_d():
    ddir = os.path.join(ROOT, "d_fft")
    xlog = read_text(os.path.join(ddir, "reports", "xsim_topic_d.log"))
    sim_pass = "TOPIC_D_SIM_PASS" in xlog

    fft_lat = {}
    for m in re.finditer(r"FFT_METRIC\s+variant=(\S+)\s+first_out_cyc=(\d+)\s+full_frame_cyc=(\d+)\s+frame_ii_cyc=(\d+)", xlog):
        fft_lat[m.group(1)] = (int(m.group(2)), int(m.group(3)), int(m.group(4)))

    # Compute exact float64 golden error split: normal (unit-circle-safe) vs full suite
    sys.path.append(os.path.join(ddir, "model"))
    import ref_topic_d as rd
    import math
    frames = rd.generate_frames(100)
    sq_all, sig_all, max_all, n_all = 0.0, 0.0, 0.0, 0
    sq_norm, sig_norm, max_norm, n_norm = 0.0, 0.0, 0.0, 0
    for idx, fr in enumerate(frames):
        fix = rd.fft16_dif_fixed(fr)
        flt = rd.dft16_float64_scaled(fr)
        for (r, im), zref in zip(fix, flt):
            e = abs(complex(r / 32768.0, im / 32768.0) - zref)
            max_all = max(max_all, e)
            sq_all += e * e
            sig_all += abs(zref) ** 2
            n_all += 1
            if idx < 60:  # directed + [-28000,28000] non-saturating random
                max_norm = max(max_norm, e)
                sq_norm += e * e
                sig_norm += abs(zref) ** 2
                n_norm += 1
    rmse_all = math.sqrt(sq_all / n_all)
    snr_all = 10.0 * math.log10(sig_all / sq_all)
    rmse_norm = math.sqrt(sq_norm / n_norm)
    snr_norm = 10.0 * math.log10(sig_norm / sq_norm)

    runs = [
        ("D0", "D0_folded",     "d0_folded",     1, 1, 16),
        ("D1", "D1_stage_pipe", "d1_stage_pipe", 4, 2, 160),
        ("D2", "D2_r2sdf",      "d2_r2sdf",      4, 2, 47),
    ]

    rows = []
    metric_rows = []
    for var, vtag, rname, n_bf, n_cmult_nontriv, buf_words in runs:
        rdir = os.path.join(ddir, "reports", rname)
        (_, _), (u, t) = impl_metrics(rdir)
        impl_ok = "PASS" if (u["lut"] != "NA" and t["timing_met"]) else ("FAIL" if u["lut"] != "NA" else "NOT_RUN")
        rel_rpt = f"d_fft/reports/{rname}/post_route_util.rpt"
        first_c, full_c, ii_c = fft_lat.get(vtag, ("NA", "NA", "NA"))
        msamp_s = (16.0 / ii_c * 100.0) if (isinstance(ii_c, int) and t["timing_met"]) else "NA"
        mframes_s = (100.0 / ii_c) if (isinstance(ii_c, int) and t["timing_met"]) else "NA"

        rows.append({
            "topic": "D", "variant": var, "config": f"{vtag}_N16_Q15",
            "tool_version": TOOL_VER, "part": PART, "stage": "post_route",
            "clock_target_mhz": 100.0, "clock_board_mhz": "NA", "seed": SEED,
            "tests": 110, "tests_passed": 110 if sim_pass else 0,
            "sim_status": "PASS" if sim_pass else "FAIL",
            "impl_status": impl_ok, "board_status": "NOT_RUN",
            "wns_ns": t["wns_ns"], "tns_ns": t["tns_ns"],
            "unconstrained_paths": t["unconstrained_paths"],
            "lut": u["lut"], "ff": u["ff"], "dsp": u["dsp"], "bram36_equiv": u["bram36_equiv"],
            "first_latency_cycles": first_c, "transaction_cycles": full_c, "ii_cycles": ii_c,
            "throughput_value": f"{msamp_s:.2f}" if isinstance(msamp_s, float) else "NA",
            "throughput_unit": "MComplexSamples/s",
            "error_metric": "rmse_vs_fp64_all", "error_value": f"{rmse_all:.6e}",
            "report_path": rel_rpt,
            "notes": f"bf={n_bf}; buf_cwords={buf_words}; snr_norm={snr_norm:.2f}dB; snr_all={snr_all:.2f}dB"
        })
        metric_rows.append({
            "variant": vtag, "N": 16, "butterflies": n_bf,
            "nontrivial_cmult_stages": n_cmult_nontriv, "buffer_complex_words": buf_words,
            "first_out_cyc": first_c, "full_frame_cyc": full_c, "frame_ii_cyc": ii_c,
            "m_complex_samples_per_s": f"{msamp_s:.2f}" if isinstance(msamp_s, float) else "NA",
            "m_frames_per_s": f"{mframes_s:.3f}" if isinstance(mframes_s, float) else "NA",
            "rmse_non_sat": f"{rmse_norm:.6e}", "max_err_non_sat": f"{max_norm:.6e}", "snr_non_sat_db": f"{snr_norm:.2f}",
            "rmse_all": f"{rmse_all:.6e}", "max_err_all": f"{max_all:.6e}", "snr_all_db": f"{snr_all:.2f}",
            "lut": u["lut"], "ff": u["ff"], "dsp": u["dsp"], "bram36_equiv": u["bram36_equiv"],
            "wns_ns": t["wns_ns"]
        })

    write_results_csv(os.path.join(ddir, "results.csv"), rows)
    with open(os.path.join(ddir, "metrics.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(metric_rows[0].keys()))
        w.writeheader()
        w.writerows(metric_rows)
    return rows


if __name__ == "__main__":
    all_rows = []
    all_rows.extend(build_topic_a())
    all_rows.extend(build_topic_b())
    all_rows.extend(build_topic_c())
    all_rows.extend(build_topic_d())
    write_results_csv(os.path.join(ROOT, "summary.csv"), all_rows)
    print(f"[aggregate_results] Wrote {len(all_rows)} rows to {ROOT}/summary.csv")
