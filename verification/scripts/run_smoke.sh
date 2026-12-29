#!/usr/bin/env bash
# Five-case smoke. Expect every case is_good=1.
set -u
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TAG=${1:-local}
CASES="rv64ui/rv64ui-p-add rv64si/rv64si-p-dirty rv64ua/rv64ua-p-amoadd_d rv64ud/rv64ud-v-fadd rv64uc/rv64uc-v-rvc"
rc=0
for c in $CASES; do
  out=$("$ROOT/scripts/run_one.sh" "$c" "$TAG" 2>&1)
  echo "$out" | grep -E "^\[COSIM\] is_good|^\[CACHE_EQUIV\]|^\[REPORTER_SUMMARY\]" | sed "s#^#[$c] #"
  echo "$out" | grep -q "is_good=1" || rc=1
done
[ $rc -eq 0 ] && echo "smoke: 5/5 PASS" || echo "smoke: FAILED"
exit $rc
