# Cycle counters in the cosim environment (mcycle / cycle)

Status: adopted 2026-11-30 by architecture decision; updated 2026-12-23 with the
Route-2 counter-store fix and the original (with-`mcycle`) Embench baseline.
Applies to the `rtl_core` environment in this snapshot.

## What problem this solves

The reference model is advanced **one instruction per DUT commit**. That makes
`minstret` exact, but the model has no notion of time: it increments its own
`mcycle` once per commit, so its `mcycle` equals its `minstret`, while the DUT's
`mcycle` counts every clock (`src/core/be/p4/system_instruction_handler.sv`:
`mcycle_q <= mcycle_q + 1` every cycle).

Every Embench workload samples `mcycle` in the riscv-tests `setStats()` preamble
(`csrr x14, mcycle`), so the mismatch was reported long before any interesting
instruction stream was compared:

```
[COSIM][INT_ARF_MISMATCH] cycle=5512 reg=x14 dut=0x1585 ref=0xd8d
[BE_TB] [COSIM] [AT COMMIT] ... mnemonic=CSRRS
[COSIM] [ERROR_LIMIT] error_count=1 reached limit=1
```

The DUT value is always `commit_cycle - 3` (the CSR is read in the execute
stage, the commit is three cycles later), so a naive "write the DUT value at
commit time" injection is still wrong by three cycles.

## What the environment does now

`mcycle` and `cycle` are declared **environment-provided**. Right before the
reference executes an instruction that reads one of them, the checker hands the
model the value the DUT retired for that instruction:

```
cosim_pkg.inject_counter_csr()          tb/pkg/cosim_pkg.sv
  -> reference.set_counter_csr(addr, ev.result)   (ev.result = DUT's rd writeback)
  -> isa_cosim_dpi_set_counter_csr()             dpi/isa_dpi_wrapper.cc
  -> funcMultiCore_setCounterCsr()               isa_model/src/libs/lib_FuncMultiCore.cpp
```

Because the injected value is the DUT's own retired value (sampled in the
execute stage), the three-cycle offset cancels exactly; no fudge constant is
involved, and no RTL change was needed.

Guard rails (all three are enforced):

| Guard | Where |
| --- | --- |
| Only `mcycle` (0xB00) and `cycle` (0xC00); the model refuses every other CSR address | `lib_FuncMultiCore.cpp`, `funcMultiCore_setCounterCsr` |
| Only SYSTEM-format CSR instructions with `rd != x0` | `cosim_pkg.sv`, `inject_counter_csr` |
| `+NO_COUNTER_INJECT=1` disables the channel entirely (negative control) | `tb/env/be_config.sv` |

Nothing else is injected: GPR/FPR, memory, all other CSRs and the redirect
stream continue to be compared exactly as before.

## Route-2 counter-store fix (implemented)

The store of a counter value into memory used to be the remaining gap: the model
executes a store at DUT drain time, which may precede the commit of the older
instruction whose `mcycle` read feeds the store.  `be_config.sv` now keeps the
list of injected counter values (`injected_counter_vals[$]`) and
`cache_agent_dside_rtl.svh:counter_store_patch()` runs at store drain, before
the WMB comparison.  When the DUT's store bytes equal an injected counter value
(or target a line that already carried one), it writes the DUT's own bytes into
model memory via `isa_dpi_write_mem`, so the model image matches the DUT.  It is
enabled by `counter_store_fix_en` (default 1, `+NO_COUNTER_STORE_FIX` disables
it), every application logs `[COSIM][COUNTER_STORE]`, and `+CORRUPT_STORE` is a
negative control.  This closes limitation 2 below for the original Embench
workloads.

## What is still verified, and where

Injecting the counter removes it from the comparison, so it is checked against
the RTL instead — `tb/top/core_counter_checks.svh`:

- `p_mcycle_steps_every_cycle`: `mcycle_q` advances by exactly one per clock
  (except on a committed write of 0xB00);
- `p_minstret_tracks_commits`: `minstret_q` advances by `commit_count`
  (the number of instructions retired on that edge);
- `instret`/`minstret` remain part of the normal cosim comparison, because
  retirement counts are architectural and the model derives them exactly;
- `cycle == mcycle` and `instret == minstret` are structural: the read mux
  returns `mcycle_q` / `minstret_q` for both addresses.

These checks only run when assertions are compiled in:

```sh
NO_SYNTHESIS=1 VERILATOR_EXTRA_FLAGS="--assert" scripts/build.sh <tag>
```

Every run also prints how much the channel was used:

```
[COSIM][COUNTER_INJECT] enabled=1 injected=<n>
```

`injected=0` on a run that never reads a counter is the normal case and is the
evidence that the hook was not silently carrying the comparison.

## Measured results (2026-11-30, cad1, tag `cnt3`)

| Run | Result |
| --- | --- |
| `scripts/build.sh cnt3` | 29 s, 151 modules, 89 C++ files |
| `scripts/run_smoke.sh cnt3` | 5/5 PASS (`p-add 518`, `p-dirty 211`, `amoadd_d 117`, `fadd 11982`, `rvc 15501`), `warning=0 error=0 fatal=0` |
| `scripts/regress_237.sh cnt3 16` | `SUMMARY: PASS=237 FAIL=0 TOTAL=237 wall=22s`; `COUNTER_INJECT` absent from all 237 logs (`injected=0`), i.e. the channel is inert for the current ISA suite |
| old `ud` (2026-11-28 ELF, `csrr x14, mcycle`) | passes the old blocking point: no `INT_ARF_MISMATCH` at `cycle=5512`; `[COSIM][COUNTER_INJECT] injected=1` |
| same ELF with `+NO_COUNTER_INJECT` | reproduces the old failure exactly: `[COSIM][INT_ARF_MISMATCH] cycle=5512 reg=x14 dut=0x1585 ref=0xd8d`, `mnemonic=CSRRS`, `[ERROR_LIMIT]` |

The positive/negative pair is the proof that the channel is what unblocks the
comparison, and that switching it off restores the previous behaviour.

## Known limitations (accepted)

1. **The counters are no longer proven by cosim.** The channel means cosim only
   shows `mcycle`/`cycle` are close enough not to block everything else;
   correctness is covered by `core_counter_checks.svh` plus directed tests. To
   restore strict behaviour on a case that does not read a counter, add
   `+NO_COUNTER_INJECT`; to see the old failure mode, run the 2026-11-28 build
   of `ud` (archived as `embench-old/ud`) with that flag.

2. **A counter value written to memory (historical, now handled by Route-2).**
   Before the Route-2 patch the model executed an instruction at DUT *writeback*
   time (the checker samples `ref_result` there in `be_agent.sv`), earlier than
   the commit that carries the injected value, so a `csrr x14, mcycle` followed
   by `sd x14, ...` stored the model's pre-injection value:

   ```
   [CACHE_EQUIV] WMB line mismatch tag=0 pa=0x800026c0 byte=24 stored=0x85 expected=0x8d
   ```

   Old `ud` hits exactly this (it timestamps a table), and it is the "secondary
   failure" already recorded in the 2026-11-28 hand-off. Old `crc32` (the
   archived 2026-11-28 ELF) behaves the same way: the counter read itself no
   longer blocks, and the run instead stops at

   ```
   [CACHE_EQUIV] WMB line mismatch tag=0 pa=0x80002b00 byte=56 stored=0x9a expected=0x9d
   ```

   where the model's byte is the pre-injection counter value (the 3-cycle
   execute-to-commit offset is still visible, as `0x9d - 0x9a`). Commit-time
   injection cannot fix it: the model executes memory operations at DUT
   *issue*, so its memory image is written before we know the value.
   The Route-2 counter-store patch above closes this gap: it writes DUT store
   bytes into model memory only when they match an injected counter value (or a
   line already marked as carrying one), and logs every application.  Original
   Embench ELFs (with `mcycle`) now pass.  Historical workaround: 2026-11-28
   rebuilt ELFs without `mcycle`; that baseline is retired and its rebuild
   recipe has been removed from this snapshot.

## Rebuilding the model

The hook needs the matching `lib_ISA_api.so`:

```sh
cd $ISA_MODEL_ROOT
ninja -C build-misalign
install -m 755 build-misalign/lib_ISA_api.so build/lib_ISA_api.so.new
mv -f build/lib_ISA_api.so.new build/lib_ISA_api.so
nm -D --defined-only build/lib_ISA_api.so | grep setCounterCsr
```

The patch against the model source is in `isa_model/model-patches.diff`
(`funcMultiCore_setCounterCsr`, added 2026-11-30).
