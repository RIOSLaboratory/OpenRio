#!/usr/bin/env bash
# Inject instructions before the FE IB and check the integrated dispatch edge.
set -eu
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
out="or_cosim/sim/verilator_${1:-local}/directed/boundary"
tb=or_cosim/tb
mkdir -p "$out"
verilator --binary --timing -DSYNTHESIS -Wno-fatal -j "${BUILD_JOBS:-4}" \
  --top-module fe_be_boundary_tb --Mdir "$out" -F src/core/core.f \
  "$tb/top/fe_dispatch_checker.sv" "$tb/directed/fe_be_boundary_tb.sv" >"$out/build.log" 2>&1 || {
    tail -60 "$out/build.log" >&2
    exit 1
  }
"$out/Vfe_be_boundary_tb" +TRACE_FE_DISPATCH >"$out/run.log"
cat "$out/run.log"
