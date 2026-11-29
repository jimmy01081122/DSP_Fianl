#!/usr/bin/env bash
set -euo pipefail
ROOT="/home/a/dsp/poc_exploration"
D_RTL="${ROOT}/d_fft/rtl"
RUN_OOC="${ROOT}/common/run_ooc.sh"

"$RUN_OOC" d0_folded     d0_fft16_folded     10.0 -1 "${ROOT}/d_fft/reports/d0_folded"     "${D_RTL}/fft_bf2_dif_pipe.sv" "${D_RTL}/d0_fft16_folded.sv"
"$RUN_OOC" d1_stage_pipe d1_fft16_stage_pipe 10.0 -1 "${ROOT}/d_fft/reports/d1_stage_pipe" "${D_RTL}/fft_bf2_dif_pipe.sv" "${D_RTL}/d1_fft16_stage_pipe.sv"
"$RUN_OOC" d2_r2sdf      d2_fft16_r2sdf      10.0 -1 "${ROOT}/d_fft/reports/d2_r2sdf"      "${D_RTL}/fft_bf2_dif.sv" "${D_RTL}/fft_bf2_dif_pipe.sv" "${D_RTL}/d2_fft16_r2sdf.sv"

echo "[run_impl_d] All Topic D OOC implementations completed."
