#!/usr/bin/env bash
# Prerequisites check. Exit 0 = ready to build and run.
set -u
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
say() { printf '%-24s %s\n' "$1" "$2"; }
chk() { if eval "$2" >/dev/null 2>&1; then say "$1" OK; else say "$1" MISSING; fail=1; fi; }
chk "verilator"        "verilator --version"
chk "c++ (g++)"        "g++ --version"
chk "make"             "make --version"
chk "python3"          "python3 --version"
chk "isa model .so"    "test -r $ROOT/isa_model/build/lib_ISA_api.so"
chk "IsaApi.h"         "test -r $ROOT/isa_model/src/libs/IsaApi.h"
chk "isa_case"         "test -d $ROOT/isa_model/isa_case/rv64ui"
chk "whole-core filelist" "test -r $ROOT/src/core/core.f"
chk "BE RTL"           "test -d $ROOT/src/core/be"
chk "FE RTL"           "test -d $ROOT/src/core/fe"
chk "cache RTL"        "test -r $ROOT/src/core/cache/cache.f"
chk "or_cosim tool"    "test -r $ROOT/or_cosim/tools/verilator_cosim.sh"
if command -v riscv64-unknown-elf-objdump >/dev/null 2>&1; then
  say "riscv objdump" OK
else
  say "riscv objdump" "absent (optional: only writes <case>.dump)"
fi
echo
verilator --version 2>/dev/null | head -1
ldd --version 2>/dev/null | head -1
[ $fail -eq 0 ] && echo "env_check: OK" || echo "env_check: FAILED (see MISSING above)"
exit $fail
