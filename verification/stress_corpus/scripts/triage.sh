#!/bin/bash
# 失败归类：triage.sh <results.tsv>
set -u
F=${1:?用法: triage.sh results_<tag>.tsv}
awk -F'\t' 'NR>1 && $4!=1 {print $1"\t"$2}' "$F" | while IFS=$'\t' read -r name flavor; do
  log=$HOME/stress-corpus/fail/$name.log
  if [ ! -r "$log" ]; then cat="LOG_MISSING"
  elif grep -q 'CSR_MISMATCH'      "$log"; then cat="CSR_MISMATCH"
  elif grep -q 'INT_ARF_MISMATCH'  "$log"; then cat="ARF_MISMATCH"
  elif grep -q 'FP_ARF_MISMATCH'   "$log"; then cat="FPR_MISMATCH"
  elif grep -q 'CACHE_EQUIV.*mismatch' "$log"; then cat="CACHE_EQUIV"
  elif grep -q 'Trap mismatch'     "$log"; then cat="TRAP_MISMATCH"
  elif grep -q 'Expected DUT tohost' "$log"; then cat="TOHOST"
  elif grep -q 'RECOVERY_EXCEPTION' "$log"; then cat="RECOVERY_EXC"
  elif grep -q 'ERROR_LIMIT'       "$log"; then cat="ERROR_LIMIT"
  else cat="OTHER"
  fi
  printf "%s\t%s\t%s\n" "$cat" "$flavor" "$name"
done | sort | awk -F'\t' '{c[$1"\t"$2]++; n[$1]=1}
END{for (k in c) printf "%-16s %s\n", k, c[k]}' | sort
