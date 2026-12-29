#!/usr/bin/env bash
# Full 236-case regression. Usage: regress_236.sh [TAG] [JOBS]
set -eu
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TAG=${1:-local}; JOBS=${2:-8}
export ISA_MODEL_ROOT="$ROOT/isa_model"
export SIM_TIMEOUT=${SIM_TIMEOUT:-2000000}
export ISA_LOG=${ISA_LOG:-none}
export COSIM_OB_LOG=${COSIM_OB_LOG:-0}
cd "$ROOT/or_cosim"
exec bash tools/regress.sh rtl_core "$TAG" "$JOBS" cfg/cases/cases_236.list
