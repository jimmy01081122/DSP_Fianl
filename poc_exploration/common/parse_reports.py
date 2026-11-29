#!/usr/bin/env python3
"""Parse Vivado utilization & timing reports and emit unified CSV rows."""
import csv
import os
import re
from typing import Dict, Any, Optional

CSV_COLUMNS = [
    "topic", "variant", "config", "tool_version", "part", "stage",
    "clock_target_mhz", "clock_board_mhz", "seed", "tests", "tests_passed",
    "sim_status", "impl_status", "board_status", "wns_ns", "tns_ns",
    "unconstrained_paths", "lut", "ff", "dsp", "bram36_equiv",
    "first_latency_cycles", "transaction_cycles", "ii_cycles",
    "throughput_value", "throughput_unit", "error_metric", "error_value",
    "report_path", "notes"
]


def parse_util_report(path: str) -> Dict[str, Any]:
    res = {"lut": "NA", "ff": "NA", "dsp": "NA", "bram36_equiv": "NA"}
    if not os.path.exists(path):
        return res
    text = open(path, "r", encoding="utf-8", errors="ignore").read()
    # Slice LUTs
    m = re.search(r"\|\s*Slice LUTs\*?\s*\|\s*(\d+)\s*\|", text)
    if m:
        res["lut"] = int(m.group(1))
    # Slice Registers
    m = re.search(r"\|\s*Slice Registers\s*\|\s*(\d+)\s*\|", text)
    if m:
        res["ff"] = int(m.group(1))
    # DSPs
    m = re.search(r"\|\s*DSPs\s*\|\s*(\d+)\s*\|", text)
    if m:
        res["dsp"] = int(m.group(1))
    # Block RAM Tile (already reported in RAMB36 equivalents in Vivado 7-series)
    m = re.search(r"\|\s*Block RAM Tile\s*\|\s*([0-9.]+)\s*\|", text)
    if m:
        res["bram36_equiv"] = float(m.group(1))
    return res


def parse_timing_report(path: str) -> Dict[str, Any]:
    res = {"wns_ns": "NA", "tns_ns": "NA", "unconstrained_paths": "NA", "timing_met": False}
    if not os.path.exists(path):
        return res
    text = open(path, "r", encoding="utf-8", errors="ignore").read()
    # Design Timing Summary table:
    # WNS(ns) TNS(ns) TNS Failing Endpoints TNS Total Endpoints WHS(ns) ...
    m = re.search(
        r"WNS\(ns\)\s+TNS\(ns\).*?\n\s*-+\s+-+.*?\n\s*([-\d.]+|NA)\s+([-\d.]+|NA)\s+(\d+)\s+(\d+)",
        text, re.DOTALL
    )
    if m:
        res["wns_ns"] = float(m.group(1)) if m.group(1) != "NA" else "NA"
        res["tns_ns"] = float(m.group(2)) if m.group(2) != "NA" else "NA"
        failing = int(m.group(3))
        res["timing_met"] = (failing == 0) and (res["wns_ns"] != "NA") and (res["wns_ns"] >= 0.0)
    # Check unconstrained paths from "Checking unconstrained_internal_endpoints"
    m_unc = re.search(r"There are (\d+) pins that are not constrained for maximum delay", text)
    if m_unc:
        res["unconstrained_paths"] = int(m_unc.group(1))
    else:
        m_unc2 = re.search(r"unconstrained_internal_endpoints\s*\((\d+)\)", text)
        if m_unc2:
            res["unconstrained_paths"] = int(m_unc2.group(1))
    return res


def write_results_csv(path: str, rows: list):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=CSV_COLUMNS)
        w.writeheader()
        for r in rows:
            out = {col: r.get(col, "NA") for col in CSV_COLUMNS}
            w.writerow(out)
