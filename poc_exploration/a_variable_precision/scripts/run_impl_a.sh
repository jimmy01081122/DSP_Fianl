#!/usr/bin/env bash
set -euo pipefail
ROOT="/home/a/dsp/poc_exploration"
A_DIR="${ROOT}/a_variable_precision"
RUN_OOC="${ROOT}/common/run_ooc.sh"

"$RUN_OOC" a0_dsp     a0_mac_par8      10.0 -1 "${A_DIR}/reports/a0_dsp"     "${A_DIR}/rtl/a0_mac_par8.sv"
"$RUN_OOC" a0_nodsp   a0_mac_par8      10.0  0 "${A_DIR}/reports/a0_nodsp"   "${A_DIR}/rtl/a0_mac_par8.sv"
"$RUN_OOC" a1_default a1_mac_bitserial 10.0 -1 "${A_DIR}/reports/a1_default" "${A_DIR}/rtl/a1_mac_bitserial.sv"
"$RUN_OOC" a2_dsp     a2_pe_composable 10.0 -1 "${A_DIR}/reports/a2_dsp"     "${A_DIR}/rtl/a2_pe_composable.sv"
"$RUN_OOC" a2_nodsp   a2_pe_composable 10.0  0 "${A_DIR}/reports/a2_nodsp"   "${A_DIR}/rtl/a2_pe_composable.sv"
echo "[run_impl_a] All Topic A OOC implementations completed."
