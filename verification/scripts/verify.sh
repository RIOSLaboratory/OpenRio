#!/usr/bin/env bash
# End-to-end: env_check -> build -> smoke -> core event checks -> 236.
set -eu
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TAG=${1:-local}
bash "$ROOT/scripts/env_check.sh"
bash "$ROOT/scripts/build.sh" "$TAG"
bash "$ROOT/scripts/run_smoke.sh" "$TAG"
bash "$ROOT/scripts/check_core_events.sh" "$TAG"
bash "$ROOT/scripts/check_fe_be_boundary.sh" "$TAG"
bash "$ROOT/scripts/regress_236.sh" "$TAG" "${JOBS:-8}"
