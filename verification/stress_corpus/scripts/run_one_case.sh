#!/bin/bash
# 单条 case：run_one_case.sh <elf> <tag> <结果tsv>
set -u
elf=$1; TAG=$2; OUT=$3
R=$HOME/stress-corpus
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [ -n "${COSIM_ROOT:-}" ]; then
  COSIM=$COSIM_ROOT
elif [ -d "$SCRIPT_DIR/../../core-cosim" ]; then
  COSIM=$(cd "$SCRIPT_DIR/../../core-cosim" && pwd)
else
  COSIM=$HOME/v5
fi
name=$(basename "$elf" .elf)
flavor=$(basename "$(dirname "$elf")")
t0=$(date +%s)
ISA_LOG=none COSIM_OB_LOG=0 SIM_TIMEOUT=2000000 \
  bash "$COSIM/scripts/run_one.sh" "$elf" "$TAG" > "$R/tmp/$name.log" 2>&1
rc=$?
t1=$(date +%s)
good=$(grep -o 'is_good=[0-9]' "$R/tmp/$name.log" | tail -1 | cut -d= -f2)
commits=$(grep -o 'commits=[0-9]*' "$R/tmp/$name.log" | tail -1 | cut -d= -f2)
{
  flock 9
  printf "%s\t%s\t%s\t%s\t%s\t%s\n" "$name" "$flavor" "$rc" "${good:-NA}" "${commits:-0}" "$((t1-t0))" >&9
} 9>>"$OUT"
rm -rf "$COSIM/or_cosim/sim/verilator_$TAG/log/rtl_core/${name}_1" 2>/dev/null
if [ "$rc" -ne 0 ] || [ "${good:-0}" != "1" ]; then
  cp "$R/tmp/$name.log" "$R/fail/$name.log" 2>/dev/null
fi
rm -f "$R/tmp/$name.log"
