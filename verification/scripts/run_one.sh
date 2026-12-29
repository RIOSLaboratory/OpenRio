#!/usr/bin/env bash
# Run one case. Usage: run_one.sh <rv64ui/rv64ui-p-add | /abs/path.riscv> [TAG] [-- build/run flags]
set -eu
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
case_arg=$1; TAG=${2:-local}; shift 2 || true
if [ -r "$case_arg" ]; then tc=$case_arg
else
  tc="$ROOT/isa_model/isa_case/$case_arg"
  [ -r "$tc" ] || tc="$ROOT/isa_model/isa_case/$case_arg.riscv"
fi
[ -r "$tc" ] || { echo "error: case not found: $case_arg" >&2; exit 1; }
export ISA_MODEL_ROOT="$ROOT/isa_model"
cd "$ROOT/or_cosim"
exec bash tools/verilator_cosim.sh run --dut-kind rtl_core --tag "$TAG" --no-build \
     --tc "$tc" --verbosity "${VERBOSITY:-1}" "$@"
