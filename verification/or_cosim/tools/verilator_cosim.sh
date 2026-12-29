#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  or_cosim/tools/verilator_cosim.sh lint [options]
  or_cosim/tools/verilator_cosim.sh build [options]
  or_cosim/tools/verilator_cosim.sh run --tc /path/to/test.elf [options]
  or_cosim/tools/verilator_cosim.sh run /path/to/test.elf [options]

Options:
  --dut-kind <rtl_core>
                                Build configuration. Default: rtl_core
  --tc <path>                   ELF to run. Also accepted as first positional run arg.
  --tag <name>                  Output namespace tag. Default: current YYYYMMDD
  --seed <n>                    ntb_random_seed and case suffix. Default: 1
  --timeout <cycles>            +SIM_TIMEOUT_CYCLES. Default: 2000000
  --verbosity <1|2|3>           Testbench print level. Default: 3
  --cosim-enable <0|1>          +COSIM_ENABLE. Default: 1
  --cosim-backend <name>        +COSIM_BACKEND. Default: isa_step
  --isa-log <all|commit|none>   ISA model log volume. all = run+commit (default),
                                commit = commit only, none = off. Long benchmarks
                                (Embench) should use none or commit.
  --cosim-ob-log <0|1>          Per-commit [BE][COSIM_OB] lines in sim.log.
                                Default: 1; set 0 for long benchmarks.
  --plusargs '<args>'           Extra simulator plusargs, split on shell whitespace.
  --no-build                    For run, use the existing executable.
  -h, --help                    Show this help.

Environment overrides:
  VERILATOR, JOBS, ISA_MODEL_ROOT, ISA_API_INC, ISA_API_LIB, ISA_CFG,
  VERILATOR_BUILD_ROOT, VERILATOR_LOG_ROOT, OBJ_DIR, SIM_EXE, OBJDUMP,
  TRACE, TRACE_DEPTH, ISA_LOG, COSIM_OB_LOG.

ISA model lookup:
  A full ISA model checkout (src/libs and build) under ISA_MODEL_ROOT, or found
  by searching upward, takes precedence.  Otherwise the IsaApi.h and
  lib_ISA_api.so pair vendored in dpi/ is used.  ISA_API_INC and ISA_API_LIB
  override the result.

Default logs:
  or_cosim/sim/verilator_<TAG>/log/<DUT_KIND>/<elf-name>_<SEED>/sim.log
  or_cosim/sim/verilator_<TAG>/log/<DUT_KIND>/<elf-name>_<SEED>/isa_run.log
  or_cosim/sim/verilator_<TAG>/log/<DUT_KIND>/<elf-name>_<SEED>/isa_commit.log

Waveform dump (TRACE=1 for VCD, TRACE=fst for FST; default 0 = off):
  build and run must use the same TRACE, because --trace/--trace-fst is a Verilator build
  option.  The dump lands next to the case logs, named after the ELF (<elf-name>.vcd/.fst);
  TRACE_DEPTH is the $dumpvars level (0 = the whole hierarchy below the top).
  For VCS/Verdi FSDB instead, define VCS_FSDB on the VCS command line; Verilator never sees
  the $fsdb* tasks (they are not standard and are a hard error there), so the two paths are
  independent and neither affects a normal run.
USAGE
}

die() {
  echo "error: $*" >&2
  exit 1
}

abs_path() {
  local path="$1"
  local dir
  local base

  [[ "$path" == /* ]] || path="$PWD/$path"
  dir=$(dirname "$path")
  base=$(basename "$path")
  if [[ -d "$dir" ]]; then
    (cd "$dir" && printf '%s/%s\n' "$PWD" "$base")
  else
    printf '%s/%s\n' "$dir" "$base"
  fi
}

need_file() {
  local path="$1"
  local name="$2"

  [[ -r "$path" ]] || die "$name is not readable: $path"
}

command=${1:-run}
case "$command" in
  lint|build|run|clean|help|-h|--help)
    shift || true
    ;;
  *)
    command=run
    ;;
esac

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
or_cosim=$(cd "$script_dir/.." && pwd)
# A full ISA model checkout (src/libs + build) is set via ISA_MODEL_ROOT, or probed upward level by level;
# if none is found, the IsaApi.h and lib_ISA_api.so shipped with the repo under dpi/ are used.
default_isa_model_root=$(cd "$or_cosim/.." && pwd)
for _cand in "$or_cosim/.." "$or_cosim/../isa_model" "$or_cosim/../../isa_model"; do
  if [ -r "$_cand/src/libs/IsaApi.h" ]; then
    default_isa_model_root=$(cd "$_cand" && pwd)
    break
  fi
done
unset _cand

DUT_KIND=${DUT_KIND:-rtl_core}
TC=${TC:-}
TAG=${TAG:-$(date +%Y%m%d)}
SEED=${SEED:-1}
SIM_TIMEOUT=${SIM_TIMEOUT:-2000000}
VERBOSITY=${VERBOSITY:-3}
COSIM_ENABLE=${COSIM_ENABLE:-1}
COSIM_BACKEND=${COSIM_BACKEND:-isa_step}
ISA_LOG=${ISA_LOG:-all}
COSIM_OB_LOG=${COSIM_OB_LOG:-1}
PLUSARGS=${PLUSARGS:-}
NO_BUILD=${NO_BUILD:-0}
JOBS=${JOBS:-$(nproc 2>/dev/null || echo 4)}
VERILATOR=${VERILATOR:-verilator}
OBJDUMP=${OBJDUMP:-riscv64-unknown-elf-objdump}

# Waveform dump: 0 = off (default, no dump code is compiled at all), 1 = VCD, fst = FST.
# TRACE_DEPTH is the $dumpvars level handed to the tb as WAVE_DEPTH (0 = whole hierarchy below the top).
TRACE=${TRACE:-0}
TRACE_DEPTH=${TRACE_DEPTH:-0}

# Relative paths are resolved against the caller's current directory and made absolute: at build time make runs inside the obj directory, so relative -I/-L/rpath would break.
ISA_MODEL_ROOT=$(abs_path "${ISA_MODEL_ROOT:-$default_isa_model_root}")
if [[ -r "$ISA_MODEL_ROOT/src/libs/IsaApi.h" ]]; then
  default_isa_api_inc=$ISA_MODEL_ROOT/src/libs
  default_isa_api_lib=$ISA_MODEL_ROOT/build
else
  default_isa_api_inc=$or_cosim/dpi
  default_isa_api_lib=$or_cosim/dpi
fi
ISA_API_INC=$(abs_path "${ISA_API_INC:-$default_isa_api_inc}")
ISA_API_LIB=$(abs_path "${ISA_API_LIB:-$default_isa_api_lib}")
ISA_CFG=${ISA_CFG:-$or_cosim/dpi/rivai_0x80000000_1core_rom.yaml}

VERILATOR_BUILD_ROOT_OVERRIDE=${VERILATOR_BUILD_ROOT:-}
VERILATOR_LOG_ROOT_OVERRIDE=${VERILATOR_LOG_ROOT:-}
OBJ_DIR_OVERRIDE=${OBJ_DIR:-}
SIM_EXE_OVERRIDE=${SIM_EXE:-}

while (($#)); do
  case "$1" in
    --dut-kind)
      [[ $# -ge 2 ]] || die "--dut-kind requires a value"
      DUT_KIND="$2"
      shift 2
      ;;
    --dut-kind=*)
      DUT_KIND="${1#*=}"
      shift
      ;;
    --tc)
      [[ $# -ge 2 ]] || die "--tc requires a path"
      TC="$2"
      shift 2
      ;;
    --tc=*)
      TC="${1#*=}"
      shift
      ;;
    --tag)
      [[ $# -ge 2 ]] || die "--tag requires a value"
      TAG="$2"
      shift 2
      ;;
    --tag=*)
      TAG="${1#*=}"
      shift
      ;;
    --seed)
      [[ $# -ge 2 ]] || die "--seed requires a value"
      SEED="$2"
      shift 2
      ;;
    --seed=*)
      SEED="${1#*=}"
      shift
      ;;
    --timeout)
      [[ $# -ge 2 ]] || die "--timeout requires a value"
      SIM_TIMEOUT="$2"
      shift 2
      ;;
    --timeout=*)
      SIM_TIMEOUT="${1#*=}"
      shift
      ;;
    --verbosity)
      [[ $# -ge 2 ]] || die "--verbosity requires a value"
      VERBOSITY="$2"
      shift 2
      ;;
    --verbosity=*)
      VERBOSITY="${1#*=}"
      shift
      ;;
    --cosim-enable)
      [[ $# -ge 2 ]] || die "--cosim-enable requires a value"
      COSIM_ENABLE="$2"
      shift 2
      ;;
    --cosim-enable=*)
      COSIM_ENABLE="${1#*=}"
      shift
      ;;
    --cosim-backend)
      [[ $# -ge 2 ]] || die "--cosim-backend requires a value"
      COSIM_BACKEND="$2"
      shift 2
      ;;
    --cosim-backend=*)
      COSIM_BACKEND="${1#*=}"
      shift
      ;;
    --isa-log)
      [[ $# -ge 2 ]] || die "--isa-log requires a value"
      ISA_LOG="$2"
      shift 2
      ;;
    --isa-log=*)
      ISA_LOG="${1#*=}"
      shift
      ;;
    --cosim-ob-log)
      [[ $# -ge 2 ]] || die "--cosim-ob-log requires a value"
      COSIM_OB_LOG="$2"
      shift 2
      ;;
    --cosim-ob-log=*)
      COSIM_OB_LOG="${1#*=}"
      shift
      ;;
    --plusargs)
      [[ $# -ge 2 ]] || die "--plusargs requires a value"
      PLUSARGS="$2"
      shift 2
      ;;
    --plusargs=*)
      PLUSARGS="${1#*=}"
      shift
      ;;
    --no-build)
      NO_BUILD=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      if [[ "$command" == "run" && -z "$TC" ]]; then
        TC="$1"
      else
        PLUSARGS="${PLUSARGS:+$PLUSARGS }$1"
      fi
      shift
      ;;
  esac
done

case "$ISA_LOG" in
  all|commit|none) ;;
  *) die "invalid ISA_LOG '$ISA_LOG' (expected all|commit|none)" ;;
esac
case "$COSIM_OB_LOG" in
  0|1) ;;
  *) die "invalid COSIM_OB_LOG '$COSIM_OB_LOG' (expected 0 or 1)" ;;
esac

VERILATOR_BUILD_ROOT=${VERILATOR_BUILD_ROOT_OVERRIDE:-$or_cosim/sim/verilator_${TAG}/build}
VERILATOR_LOG_ROOT=${VERILATOR_LOG_ROOT_OVERRIDE:-$or_cosim/sim/verilator_${TAG}/log}
OBJ_DIR=${OBJ_DIR_OVERRIDE:-$VERILATOR_BUILD_ROOT/obj_${DUT_KIND}}
SIM_EXE=${SIM_EXE_OVERRIDE:-$VERILATOR_BUILD_ROOT/be_tb_top_${DUT_KIND}}

# Per-kind knobs (defaults keep every existing kind byte-identical).
top_module=be_tb_top
rtl_filelist=
tb_filelist=cfg/filelist/tb.f
# Hierarchy prefix the testbench/observers use to peek into the DUT.
# The only supported kind is rtl_core, so these always point inside or_core_top.
: "${BE_SCOPE:=u_backend}"
: "${DC_SCOPE:=u_cache}"
: "${SCB_SCOPE:=u_backend.u_scoreboard}"
: "${FLUSH_TAG:=u_backend.scb_flush_tag}"
case "$DUT_KIND" in
  rtl_core)
    # Whole core behind the full be_tb_top harness (ISA-model-driven cosim).
    # This is the only supported DUT kind; the legacy agent / rtl_v1 / rtl_fe /
    # rtl_cache / rtl_full kinds were removed together with their filelists when
    # the RTL moved to src/core/{be,fe,cache,top,pkg,mmu,cbb} + src/core/core.f.
    tb_filelist=cfg/filelist/tb_core.f
    BE_SCOPE=u_core.u_backend
    DC_SCOPE=u_core.u_cache
    SCB_SCOPE=u_core.u_backend.u_CompletionScoreboard
    FLUSH_TAG=u_core.u_backend.iru_flush_tag
    # ORBE_DUT_RTL_CORE : the DUT is the whole core (be_tb_top has no other flavour).
    # ORBE_CACHE_RTL    : cache_agent uses the real-cache D-side service (model sync,
    #                     CACHE_EQUIV, downstream line responses).
    # ORBE_CACHE_IN_DUT was dropped on 2026-11-28: it only ever suppressed the
    # TB-placed Cache_top instance, and that branch of be_tb_top is gone.
    dut_define="-DORBE_DUT_RTL_CORE -DORBE_CACHE_RTL"
    ;;
  *)
    die "unsupported DUT_KIND=$DUT_KIND; only rtl_core is supported"
    ;;
esac

# Keep only defines that are actually referenced:
#
#   SYNTHESIS               -- RTL wraps its built-in assertions in `ifndef SYNTHESIS (alu_simple /
#                              csr_unit / div_simple / mul_simple / g3_lsu_iface /
#                              scoreboard, six places). Passing it = these assertions are not compiled.
#   ORBE_EXTERNAL_MNEMONICS -- be_agent / cosim_pkg look up mnemonic names via an external table.
#   $dut_define             -- ORBE_DUT_RTL_CORE (whole core behind be_tb_top).
synth_defines=()
# NO_SYNTHESIS=1 keeps the `ifndef SYNTHESIS blocks (RTL built-in assertions and the
# FE/BE protocol SVA in tb/interfaces) compiled, so a --assert build actually checks them.
if [[ "${NO_SYNTHESIS:-0}" == 1 ]]; then
  echo "[VERILATOR_COSIM] NO_SYNTHESIS=1: \`ifndef SYNTHESIS blocks are compiled (assertions live)"
else
  synth_defines=(-DSYNTHESIS)
fi
base_defines=(
  "${synth_defines[@]}"
  -DORBE_EXTERNAL_MNEMONICS
  $dut_define
  -DBE_SCOPE=$BE_SCOPE
  -DDC_SCOPE=$DC_SCOPE
  -DSCB_SCOPE=$SCB_SCOPE
  -DFLUSH_TAG=$FLUSH_TAG
)
# Opt-in waveform dump. With TRACE=0 (default) neither a flag nor a macro is added, so the build is
# identical to before and the dump block in be_tb_top is not even parsed.
trace_flags=()
if [[ "$TRACE" != 0 ]]; then
  case "$TRACE" in
    1) trace_flags=(--trace) ;;
    fst) trace_flags=(--trace-fst) ;;
    *) die "TRACE must be 0, 1 or fst (got: $TRACE)" ;;
  esac
  base_defines+=( -DWAVE_DUMP "-DWAVE_DEPTH=$TRACE_DEPTH" )
fi

# Opt-in extra Verilator flags, for one-off experiments only. Empty by default,
# so the default command line (and therefore the default build) is unchanged.
# Example: VERILATOR_EXTRA_FLAGS="--x-initial unique --x-assign unique"
extra_flags=()
if [[ -n "${VERILATOR_EXTRA_FLAGS:-}" ]]; then
  read -r -a extra_flags <<< "$VERILATOR_EXTRA_FLAGS"
fi

warning_flags=(
  -Wno-fatal
  -Wno-DECLFILENAME
  -Wno-UNUSEDSIGNAL
  -Wno-UNUSEDPARAM
  -Wno-TIMESCALEMOD
  -Wno-WIDTHEXPAND
  -Wno-WIDTHTRUNC
  -Wno-SYMRSVDWORD
  -Wno-ZERODLY
)

# The design list is always the whole-core src/core/core.f. Verilator resolves the
# relative paths inside it against src/core/ because -F (not -f) keeps the file's
# own directory as the include base.
rtl_filelist=../src/core/core.f
design_inputs=(+incdir+.. -F "$rtl_filelist")

sv_inputs=(
  "${design_inputs[@]}"
  dpi/isa_dpi_pkg.sv
  -f "$tb_filelist"
)

check_common_inputs() {
  command -v "$VERILATOR" >/dev/null 2>&1 || die "verilator not found: $VERILATOR"
  need_file "$or_cosim/$rtl_filelist" "RTL filelist"
  need_file "$or_cosim/$tb_filelist" "TB filelist"
  need_file "$or_cosim/dpi/isa_dpi_pkg.sv" "DPI SV package"
}

check_dpi_inputs() {
  need_file "$ISA_API_INC/IsaApi.h" "IsaApi.h"
  need_file "$ISA_API_LIB/lib_ISA_api.so" "lib_ISA_api.so"
  need_file "$or_cosim/dpi/isa_dpi_wrapper.cc" "DPI C++ wrapper"
  if ! grep -q "IsaApiDecodeMetadata" "$ISA_API_INC/IsaApi.h"; then
    die "IsaApi.h at $ISA_API_INC lacks IsaApiDecodeMetadata; set ISA_API_INC/ISA_API_LIB to the matching parent ISA model build"
  fi
}

print_config() {
  echo "[VERILATOR_COSIM] command=$command dut=$DUT_KIND tag=$TAG seed=$SEED cosim=$COSIM_ENABLE backend=$COSIM_BACKEND isa_log=$ISA_LOG cosim_ob_log=$COSIM_OB_LOG"
  echo "[VERILATOR_COSIM] top=$top_module rtl_filelist=$rtl_filelist tb_filelist=$tb_filelist"
  echo "[VERILATOR_COSIM] jobs=$JOBS"
  echo "[VERILATOR_COSIM] obj_dir=$OBJ_DIR"
  echo "[VERILATOR_COSIM] sim_exe=$SIM_EXE"
  echo "[VERILATOR_COSIM] isa_api_inc=$ISA_API_INC"
  echo "[VERILATOR_COSIM] isa_api_lib=$ISA_API_LIB"
  echo "[VERILATOR_COSIM] trace=$TRACE"
}

run_lint() {
  check_common_inputs
  print_config
  cd "$or_cosim"
  "$VERILATOR" --lint-only --timing -sv --top-module "$top_module" \
    --timescale 1ns/1ps \
    "${warning_flags[@]}" \
    "${base_defines[@]}" \
    "${extra_flags[@]}" \
    "${sv_inputs[@]}"
}

run_build() {
  check_common_inputs
  check_dpi_inputs
  mkdir -p "$VERILATOR_BUILD_ROOT" "$OBJ_DIR"
  print_config
  cd "$or_cosim"
  "$VERILATOR" --binary --timing -sv --top-module "$top_module" \
    --timescale 1ns/1ps \
    --Mdir "$OBJ_DIR" \
    -o "$SIM_EXE" \
    -j "$JOBS" \
    "${warning_flags[@]}" \
    "${base_defines[@]}" \
    "${extra_flags[@]}" \
    "${trace_flags[@]}" \
    -CFLAGS "-std=c++17 -I$ISA_API_INC" \
    -LDFLAGS "-L$ISA_API_LIB -l_ISA_api -Wl,-rpath,$ISA_API_LIB" \
    "${sv_inputs[@]}" \
    dpi/isa_dpi_wrapper.cc
  echo "[VERILATOR_COSIM] build OK: $SIM_EXE"
}

run_case() {
  local tc_abs
  local isa_cfg_abs
  local elf_base
  local elf_name
  local case_dir
  local sim_log
  local run_log
  local commit_log
  local wave_file=""
  local status
  local extra_args=()
  local sim_args=()

  [[ -n "$TC" ]] || die "run requires --tc /path/to/test.elf"
  tc_abs=$(abs_path "$TC")
  isa_cfg_abs=$(abs_path "$ISA_CFG")
  need_file "$tc_abs" "ELF"
  need_file "$isa_cfg_abs" "ISA config"
  need_file "$SIM_EXE" "Verilator simulator executable"

  elf_base=$(basename "$tc_abs")
  elf_name=${elf_base%%.*}
  [[ -n "$elf_name" ]] || elf_name=no_elf
  case_dir="$VERILATOR_LOG_ROOT/$DUT_KIND/${elf_name}_${SEED}"
  sim_log="$case_dir/sim.log"
  run_log="$case_dir/isa_run.log"
  commit_log="$case_dir/isa_commit.log"
  mkdir -p "$case_dir"

  if command -v "$OBJDUMP" >/dev/null 2>&1; then
    "$OBJDUMP" -d "$tc_abs" > "$case_dir/${elf_name}.dump" 2>/dev/null || true
  fi

  if [[ -n "$PLUSARGS" ]]; then
    # Intentionally split on whitespace, matching the existing Make PLUSARGS style.
    # shellcheck disable=SC2206
    extra_args=($PLUSARGS)
  fi

  sim_args=(
    +TEST=elf
    +ntb_random_seed="$SEED"
    +SIM_TIMEOUT_CYCLES="$SIM_TIMEOUT"
    +VERBOSITY="$VERBOSITY"
    +COSIM_ENABLE="$COSIM_ENABLE"
    +COSIM_BACKEND="$COSIM_BACKEND"
    +COSIM_OB_LOG="$COSIM_OB_LOG"
    +ISA_CFG="$isa_cfg_abs"
    +ISA_ELF="$tc_abs"
  )
  case "$ISA_LOG" in
    all)    sim_args+=( "+ISA_RUN_LOG=$run_log" "+ISA_COMMIT_LOG=$commit_log" ) ;;
    commit) sim_args+=( "+ISA_COMMIT_LOG=$commit_log" ) ;;
    none)   ;;
  esac
  sim_args+=( "${extra_args[@]}" )

  # The dump file lands next to the case's logs (sim/ is not checked in), named after the ELF.
  if [[ "$TRACE" != 0 ]]; then
    if [[ "$TRACE" == fst ]]; then
      wave_file="$case_dir/${elf_name}.fst"
    else
      wave_file="$case_dir/${elf_name}.vcd"
    fi
    sim_args+=( "+WAVE_FILE=$wave_file" )
  fi

  echo "[VERILATOR_COSIM] log_dir=$case_dir"
  set +e
  LD_LIBRARY_PATH="$ISA_API_LIB${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    "$SIM_EXE" "${sim_args[@]}" > "$sim_log" 2>&1
  status=$?
  set -e

  echo "[VERILATOR_COSIM] sim_log=$sim_log"
  [[ "$ISA_LOG" == "none"   ]] || echo "[VERILATOR_COSIM] isa_run_log=$run_log"
  [[ "$ISA_LOG" == "commit" ]] || [[ "$ISA_LOG" == "none" ]] || echo "[VERILATOR_COSIM] isa_commit_log=$commit_log"
  if [[ -n "$wave_file" ]]; then
    echo "[VERILATOR_COSIM] wave_file=$wave_file"
  fi
  # Plain grep: the log is text, the patterns are POSIX ERE, and ripgrep is not
  # guaranteed to exist on every machine (a silent skip used to hide failures).
  grep -a -i -E "\[CORE_CHECKS\]|\[COSIM\]|\[BE\]\[COSIM\]|MISMATCH|%Error|Assertion failed|DPI_EXIT_RESULT|REPORTER_SUMMARY" "$sim_log" || true
  # [FE_EQUIV]/[CACHE_EQUIV] summary lines themselves carry "mismatch=<n>": exclude summary lines first, then search for failure keywords;
  # a nonzero mismatch on a summary line is judged a failure separately (per-item mismatches are counted into REPORTER_SUMMARY via reporter.error).
  if grep -a -v -E '_EQUIV\] checked=' "$sim_log" | grep -a -q -i -E "MISMATCH|%Error|Assertion failed|\[DPI_EXIT_RESULT\][[:space:]]+FAIL|REPORTER_SUMMARY.*(error=[1-9][0-9]*|fatal=[1-9][0-9]*)" \
     || grep -a -q -E '_EQUIV\] checked=.* mismatch=[1-9]' "$sim_log"; then
    [[ "$status" -ne 0 ]] || status=1
  fi
  return "$status"
}

case "$command" in
  lint)
    run_lint
    ;;
  build)
    run_build
    ;;
  run)
    if [[ "$NO_BUILD" != 1 ]]; then
      run_build
    fi
    run_case
    ;;
  clean)
    print_config
    rm -rf "$VERILATOR_BUILD_ROOT" "$VERILATOR_LOG_ROOT"
    ;;
  help|-h|--help)
    usage
    ;;
esac
