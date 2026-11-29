#!/usr/bin/env bash
# Wrapper to run common/ooc_impl.tcl through run_vivado.sh with -tclargs.
# Usage: run_ooc.sh <run_name> <top_module> <clock_period_ns> <max_dsp> <out_dir> <sv_file1> [sv_file2 ...]
set -euo pipefail

if [[ $# -lt 6 ]]; then
  echo "Usage: $0 <run_name> <top_module> <clock_period_ns> <max_dsp> <out_dir> <sv_file1> [sv_file2 ...]" >&2
  exit 2
fi

RUN_NAME="$1"
TOP_MOD="$2"
CLK_NS="$3"
MAX_DSP="$4"
OUT_DIR="$5"
shift 5
SV_FILES=("$@")

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VIVADO_BIN_WIN='D:\AMD\2025.2\Vivado\bin'
WIN_USER="${WIN_USER:-jimmy}"
WIN_STAGE_WSL="/mnt/c/Users/${WIN_USER}/dsp_vivado_tmp/ooc_${RUN_NAME}"
WIN_STAGE_WIN="C:\\Users\\${WIN_USER}\\dsp_vivado_tmp\\ooc_${RUN_NAME}"
WIN_TMP_WIN="C:\\Users\\${WIN_USER}\\dsp_vivado_tmp\\tmp"
LOCK_FILE="/tmp/dsp_vivado.lock"

mkdir -p "$OUT_DIR"

exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "[run_ooc] ERROR: another Vivado job holds $LOCK_FILE" >&2
  exit 3
fi

RUNNING_VIV="$(cd /mnt/c && powershell.exe -NoProfile -Command '(Get-Process vivado -ErrorAction SilentlyContinue | Measure-Object).Count' < /dev/null | tr -d '\r\n')"
if [[ "${RUNNING_VIV:-0}" != "0" ]]; then
  echo "[run_ooc] ERROR: vivado.exe already running on Windows host (count=${RUNNING_VIV})" >&2
  exit 3
fi

rm -rf "$WIN_STAGE_WSL"
mkdir -p "$WIN_STAGE_WSL/reports" "/mnt/c/Users/${WIN_USER}/dsp_vivado_tmp/tmp"

cp "${SCRIPT_DIR}/ooc_impl.tcl" "${WIN_STAGE_WSL}/ooc_impl.tcl"
STAGE_SVS=()
for f in "${SV_FILES[@]}"; do
  base="$(basename "$f")"
  cp "$f" "${WIN_STAGE_WSL}/${base}"
  STAGE_SVS+=("$base")
done

CMD_FILE="${WIN_STAGE_WSL}/run.cmd"
{
  printf '@echo off\r\n'
  printf 'setlocal\r\n'
  printf 'set TEMP=%s\r\n' "$WIN_TMP_WIN"
  printf 'set TMP=%s\r\n' "$WIN_TMP_WIN"
  printf 'cd /d %s\r\n' "$WIN_STAGE_WIN"
  printf 'call %s\\vivado.bat -mode batch -nolog -nojournal -source ooc_impl.tcl -tclargs %s %s %s %s\r\n' \
    "$VIVADO_BIN_WIN" "$TOP_MOD" "$CLK_NS" "$MAX_DSP" "${STAGE_SVS[*]}"
  printf 'if errorlevel 1 exit /b 14\r\n'
  printf 'exit /b 0\r\n'
} > "$CMD_FILE"

LOG_OUT="${OUT_DIR}/vivado_${RUN_NAME}.log"
START_TS=$(date +%s)
set +e
( cd /mnt/c && cmd.exe /c "${WIN_STAGE_WIN}\\run.cmd" < /dev/null ) > "$LOG_OUT" 2>&1
RC=$?
set -e
END_TS=$(date +%s)

if [[ -d "${WIN_STAGE_WSL}/reports" ]]; then
  cp -a "${WIN_STAGE_WSL}/reports/." "$OUT_DIR/" 2>/dev/null || true
fi

echo "[run_ooc] run=${RUN_NAME} top=${TOP_MOD} max_dsp=${MAX_DSP} rc=${RC} elapsed=$((END_TS - START_TS))s out=${OUT_DIR}"
exit "$RC"
