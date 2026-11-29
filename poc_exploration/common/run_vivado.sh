#!/usr/bin/env bash
# Safe WSL -> Windows Vivado 2025.2 batch runner (single-instance lock + NTFS staging).
# Usage: run_vivado.sh <run_name> <tcl_file> <out_dir> [extra_copy_file_or_dir ...]
set -euo pipefail

if [[ $# -lt 3 ]]; then
  echo "Usage: $0 <run_name> <tcl_file> <out_dir> [extra_copy_file ...]" >&2
  exit 2
fi

RUN_NAME="$1"
TCL_FILE="$2"
OUT_DIR="$3"
shift 3
EXTRA_FILES=("$@")

VIVADO_BIN_WIN='D:\AMD\2025.2\Vivado\bin'
WIN_USER="${WIN_USER:-jimmy}"
WIN_STAGE_WSL="/mnt/c/Users/${WIN_USER}/dsp_vivado_tmp/viv_${RUN_NAME}"
WIN_STAGE_WIN="C:\\Users\\${WIN_USER}\\dsp_vivado_tmp\\viv_${RUN_NAME}"
WIN_TMP_WIN="C:\\Users\\${WIN_USER}\\dsp_vivado_tmp\\tmp"
LOCK_FILE="/tmp/dsp_vivado.lock"

mkdir -p "$OUT_DIR"

# Acquire single-instance lock
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "[run_vivado] ERROR: another Vivado job holds $LOCK_FILE" >&2
  exit 3
fi

# Check no other vivado.exe is running on Windows host
RUNNING_VIV="$(cd /mnt/c && powershell.exe -NoProfile -Command '(Get-Process vivado -ErrorAction SilentlyContinue | Measure-Object).Count' < /dev/null | tr -d '\r\n')"
if [[ "${RUNNING_VIV:-0}" != "0" ]]; then
  echo "[run_vivado] ERROR: vivado.exe already running on Windows host (count=${RUNNING_VIV})" >&2
  exit 3
fi

rm -rf "$WIN_STAGE_WSL"
mkdir -p "$WIN_STAGE_WSL/reports" "/mnt/c/Users/${WIN_USER}/dsp_vivado_tmp/tmp"

TCL_BASE="$(basename "$TCL_FILE")"
cp "$TCL_FILE" "${WIN_STAGE_WSL}/${TCL_BASE}"
for f in "${EXTRA_FILES[@]}"; do
  cp -r "$f" "${WIN_STAGE_WSL}/"
done

CMD_FILE="${WIN_STAGE_WSL}/run.cmd"
{
  printf '@echo off\r\n'
  printf 'setlocal\r\n'
  printf 'set TEMP=%s\r\n' "$WIN_TMP_WIN"
  printf 'set TMP=%s\r\n' "$WIN_TMP_WIN"
  printf 'cd /d %s\r\n' "$WIN_STAGE_WIN"
  printf 'call %s\\vivado.bat -mode batch -nolog -nojournal -source %s\r\n' "$VIVADO_BIN_WIN" "$TCL_BASE"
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

# Copy small text reports back to WSL
if [[ -d "${WIN_STAGE_WSL}/reports" ]]; then
  cp -a "${WIN_STAGE_WSL}/reports/." "$OUT_DIR/" 2>/dev/null || true
fi

echo "[run_vivado] run=${RUN_NAME} rc=${RC} elapsed=$((END_TS - START_TS))s log=${LOG_OUT}"
exit "$RC"
