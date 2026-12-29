#!/usr/bin/env bash
# Build the whole-core DUT executable. Usage: build.sh [TAG] [--assert]
set -eu
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TAG=${1:-local}; shift || true
export ISA_MODEL_ROOT="$ROOT/isa_model"
cd "$ROOT/or_cosim"
exec bash tools/verilator_cosim.sh build --dut-kind rtl_core --tag "$TAG" "$@"
