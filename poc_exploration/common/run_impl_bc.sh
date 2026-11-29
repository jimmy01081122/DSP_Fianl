#!/usr/bin/env bash
set -euo pipefail
ROOT="/home/a/dsp/poc_exploration"
RUN_OOC="${ROOT}/common/run_ooc.sh"

# Topic A DSP-forced check
"$RUN_OOC" a0_forced_dsp a0_mac_par8_dsp 10.0 -1 \
  "${ROOT}/a_variable_precision/reports/a0_forced_dsp" \
  "${ROOT}/a_variable_precision/rtl/a0_mac_par8_dsp.sv"

# Topic B: B0 (OS) and B1 (WS)
"$RUN_OOC" b0_os b0_systolic_os 10.0 -1 \
  "${ROOT}/b_systolic_dataflow/reports/b0_os" \
  "${ROOT}/b_systolic_dataflow/rtl/b0_systolic_os.sv"

"$RUN_OOC" b1_ws b1_systolic_ws 10.0 -1 \
  "${ROOT}/b_systolic_dataflow/reports/b1_ws" \
  "${ROOT}/b_systolic_dataflow/rtl/b1_systolic_ws.sv"

# Topic C: LUT64, LUT256, PWL8, PWL16
C_RTL="${ROOT}/c_softmax/rtl"
"$RUN_OOC" c0_lut64  c0_softmax_lut64  10.0 -1 "${ROOT}/c_softmax/reports/c0_lut64"  "${C_RTL}/softmax_exp_pkg.sv" "${C_RTL}/softmax_core.sv" "${C_RTL}/c_tops.sv"
"$RUN_OOC" c0_lut256 c0_softmax_lut256 10.0 -1 "${ROOT}/c_softmax/reports/c0_lut256" "${C_RTL}/softmax_exp_pkg.sv" "${C_RTL}/softmax_core.sv" "${C_RTL}/c_tops.sv"
"$RUN_OOC" c1_pwl8   c1_softmax_pwl8   10.0 -1 "${ROOT}/c_softmax/reports/c1_pwl8"   "${C_RTL}/softmax_exp_pkg.sv" "${C_RTL}/softmax_core.sv" "${C_RTL}/c_tops.sv"
"$RUN_OOC" c1_pwl16  c1_softmax_pwl16  10.0 -1 "${ROOT}/c_softmax/reports/c1_pwl16"  "${C_RTL}/softmax_exp_pkg.sv" "${C_RTL}/softmax_core.sv" "${C_RTL}/c_tops.sv"

echo "[run_impl_bc] Completed A0-DSP, B0/B1, and C0/C1 OOC implementations."
