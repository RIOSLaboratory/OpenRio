#!/usr/bin/env bash
# Weekly regression: the 19 Embench-IoT binaries built for the orbe-baremetal runtime.
# Usage: regress_embench.sh [TAG] [JOBS]
#
# The Embench ELFs have no file extension, so the case list holds bare names and
# CASE_ROOT must point at the directory that holds them. If CASE_ROOT is not set,
# the usual locations are probed (package-local copy first).
set -eu
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TAG=${1:-local}; JOBS=${2:-8}
export ISA_MODEL_ROOT="$ROOT/isa_model"

if [ -z "${CASE_ROOT:-}" ]; then
  for cand in "$ROOT/or_cosim/cfg/cases/embench_baremetal" \
              "$ROOT/testcases/embench/orbe-baremetal" \
              "$ROOT/embench_elf/bin/embench/orbe-baremetal" \
              "$HOME/embench_elf/bin/embench/orbe-baremetal" \
              /work/home/danielle/isa_model-trigger-misalign/test_embench/embench_elf/bin/embench/orbe-baremetal \
              /work/home/thomas/isa_model/test_embench/embench_elf/bin/embench/orbe-baremetal; do
    if [ -d "$cand" ]; then CASE_ROOT=$cand; break; fi
  done
fi
if [ -z "${CASE_ROOT:-}" ]; then
  echo "error: set CASE_ROOT to the directory holding the 19 orbe-baremetal Embench ELFs" >&2
  exit 1
fi
export CASE_ROOT

# Long benchmarks: the ELF runs a warm loop (about 2x its reported minstret), so the
# cycle budget must be far above the 2M ISA default; keep logging off.
export SIM_TIMEOUT=${SIM_TIMEOUT:-20000000}
export ISA_LOG=${ISA_LOG:-none}
export COSIM_OB_LOG=${COSIM_OB_LOG:-0}

cd "$ROOT/or_cosim"
echo "[embench] CASE_ROOT=$CASE_ROOT SIM_TIMEOUT=$SIM_TIMEOUT ISA_LOG=$ISA_LOG COSIM_OB_LOG=$COSIM_OB_LOG"
exec bash tools/regress.sh rtl_core "$TAG" "$JOBS" cfg/cases/cases_embench.list
