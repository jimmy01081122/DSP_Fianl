#!/usr/bin/env bash
# Safe WSL -> Windows Vivado 2025.2 XSim runner.
# Usage: run_xsim.sh <run_name> <top_tb> <log_out> <file1> [file2 ...]
# Files ending in .sv/.v are compiled by xvlog; other files (.hex/.mem/.txt) are staged into the run dir.
set -euo pipefail

if [[ $# -lt 4 ]]; then
  echo "Usage: $0 <run_name> <top_tb> <log_out> <file1> [file2 ...]" >&2
  exit 2
fi

RUN_NAME="$1"
TOP_TB="$2"
LOG_OUT="$3"
shift 3
INPUT_FILES=("$@")

VIVADO_BIN_WIN='D:\AMD\2025.2\Vivado\bin'
WIN_USER="${WIN_USER:-jimmy}"
WIN_STAGE_WSL="/mnt/c/Users/${WIN_USER}/dsp_vivado_tmp/xsim_${RUN_NAME}"
WIN_STAGE_WIN="C:\\Users\\${WIN_USER}\\dsp_vivado_tmp\\xsim_${RUN_NAME}"
WIN_TMP_WIN="C:\\Users\\${WIN_USER}\\dsp_vivado_tmp\\tmp"

mkdir -p "$(dirname "$LOG_OUT")"
rm -rf "$WIN_STAGE_WSL"
mkdir -p "$WIN_STAGE_WSL" "/mnt/c/Users/${WIN_USER}/dsp_vivado_tmp/tmp"

STAGE_SRCS=()
for f in "${INPUT_FILES[@]}"; do
  base="$(basename "$f")"
  cp "$f" "${WIN_STAGE_WSL}/${base}"
  case "$base" in
    *.sv|*.v|*.svh) STAGE_SRCS+=("$base") ;;
  esac
done

CMD_FILE="${WIN_STAGE_WSL}/run.cmd"
{
  printf '@echo off\r\n'
  printf 'setlocal\r\n'
  printf 'set TEMP=%s\r\n' "$WIN_TMP_WIN"
  printf 'set TMP=%s\r\n' "$WIN_TMP_WIN"
  printf 'cd /d %s\r\n' "$WIN_STAGE_WIN"
  printf 'call %s\\xvlog.bat -sv %s\r\n' "$VIVADO_BIN_WIN" "${STAGE_SRCS[*]}"
  printf 'if errorlevel 1 exit /b 11\r\n'
  printf 'call %s\\xelab.bat -timescale 1ns/1ps %s -s sim_snap\r\n' "$VIVADO_BIN_WIN" "$TOP_TB"
  printf 'if errorlevel 1 exit /b 12\r\n'
  printf 'call %s\\xsim.bat sim_snap -R\r\n' "$VIVADO_BIN_WIN"
  printf 'if errorlevel 1 exit /b 13\r\n'
  printf 'exit /b 0\r\n'
} > "$CMD_FILE"

START_TS=$(date +%s)
set +e
( cd /mnt/c && cmd.exe /c "${WIN_STAGE_WIN}\\run.cmd" < /dev/null ) > "$LOG_OUT" 2>&1
RC=$?
set -e
END_TS=$(date +%s)

echo "[run_xsim] run=${RUN_NAME} top=${TOP_TB} rc=${RC} elapsed=$((END_TS - START_TS))s log=${LOG_OUT}"
exit "$RC"
