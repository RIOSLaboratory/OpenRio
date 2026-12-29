#!/bin/bash
# 跑批：run_corpus.sh <elf 列表或目录> <tag> [并发=32] [输出 tsv]
#   find ~/stress-corpus/corpus -name '*.elf' | sort > list.txt
set -u
SRC=${1:?用法: run_corpus.sh <list|dir> <tag> [jobs] [out.tsv]}
TAG=${2:?缺 tag}
JOBS=${3:-32}
OUT=${4:-$HOME/stress-corpus/results_${TAG}.tsv}
R=$HOME/stress-corpus
mkdir -p "$R/tmp" "$R/fail"
rm -f "$OUT"
printf "name\tflavor\trc\tis_good\tcommits\tsecs\n" > "$OUT"

if [ -d "$SRC" ]; then LIST=$(find "$SRC" -name '*.elf' | sort); else LIST=$(cat "$SRC"); fi
N=$(echo "$LIST" | wc -l)
echo "待跑 $N 条，并发 $JOBS，tag=$TAG，结果 $OUT"

echo "$LIST" | xargs -P "$JOBS" -I{} bash "$R/scripts/run_one_case.sh" {} "$TAG" "$OUT"

echo "=== 汇总 ==="
awk -F'\t' 'NR>1{tot++; if($4==1) ok++; else {bad[$2]++; f[$2]=$2}}
END{printf "TOTAL=%d PASS=%d FAIL=%d\n", tot, ok+0, tot-ok;
    for (k in bad) printf "  %s: %d 失败\n", k, bad[k]}' "$OUT"
