#!/usr/bin/env bash
# Run against an existing build of be_tb_top. Usage: check_core_events.sh [tag]
set -eu
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tag=${1:-local}
out="$root/or_cosim/sim/verilator_${tag}/directed"
mkdir -p "$out"
for test in sleep_order software_irq; do
  riscv64-unknown-elf-gcc -march=rv64imac_zicsr -mabi=lp64 -nostdlib -nostartfiles \
    -Wl,--no-relax,-Ttext=0x80000000,-e,_start \
    "$root/or_cosim/tb/directed/$test.S" -o "$out/$test.elf"
done
bash "$root/scripts/run_one.sh" "$out/sleep_order.elf" "$tag" --plusargs "+WAKE +TRACE_FE_DISPATCH"
bash "$root/scripts/run_one.sh" rv64mi/rv64mi-p-breakpoint "$tag" --seed 2 --plusargs +EXPECT_BREAKPOINTS=3
bash "$root/scripts/run_one.sh" "$out/software_irq.elf" "$tag"
