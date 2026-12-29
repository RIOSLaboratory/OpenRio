# Verification — core-internal cosim environment

This snapshot is **self-contained**: RTL + testbench + precompiled reference model + case lists + scripts. It can be run directly after cloning the repository.
The only supported DUT kind is `rtl_core`; the core under test is `or_core_top` (FE + BE + Cache + MMU).
The current core RTL is located in `src/core/` under this directory. The three BE execution units in `src/core/be/fu/` have been replaced with the upstream open-source operators themselves
(CVA6 `multiplier` / CVA6 `serdiv` / OpenHW CVFPU FPnew). See the table below for the TB, reference model, cases, and baseline status.
This repository contains only this one FU-replaced core verification environment.

## 0. Status of this release

| Item | Value |
|---|---|
| RTL source | `verification/src/core/` in this repository (`core.f` is the compile entry point); fully in sync with top-level `src/core/` (same tree, updated 2026-12-29), including the open-source operator replacements for the three BE FU execution units |
| cache | New-generation cache RTL (`src/core/cache/`, lowercase module names, top `cache_top.sv`) |
| Operator replacement | `mul_simple`→CVA6 `multiplier` (`be/fu/third_party/cva6_multiplier.sv`); `div_simple`→CVA6 `serdiv`; `fpu_simple`→OpenHW CVFPU FPnew `fpnew_top` |
| ISA cases | **236** (see §6) |
| Verilator | `PASS=236 FAIL=0` (smoke 5/5, wall 20 s) |
| VCS | `PASS=236 FAIL=0` (recorded on the old core snapshot; pending a re-run on the new core) |
| Embench | **Original baseline with `mcycle`**: `PASS=19 FAIL=0`, wall 6881 s (see §5) |
| Stress tests | **2000/2000 PASS** (see §7) |
| Model | Same as baseline (built against glibc 2.39) |

`src/core_final/` (the `or_mcpu` platform top) **is not in this snapshot**.

`src/core/be/fu/` in this snapshot is the **open-source operator replacement version** (`mul_simple`→CVA6 multiplier, `div_simple`→CVA6 serdiv,
`fpu_simple`→CVFPU FPnew); the sources, commits, licenses, and minimal change record are documented in `src/core/be/fu/third_party/README.md`
and `src/core/be/fu/third_party/cvfpu/README.md`.

## 1. Dependencies

- Verilator 5.049 / 5.050
- g++ ≥ 9 (`libisa_dpi.so` uses C++17)
- make, Python 3
- Reference model: precompiled `isa_model/build/lib_ISA_api.so` in the package (built against glibc 2.39, highest symbol `GLIBC_2.38`; machines with glibc <2.38 must rebuild per `isa_model/model-patches.diff`), header `isa_model/src/libs/IsaApi.h`, cases `isa_model/isa_case/` (236 ELFs)

## 2. How to run

```bash
cd verification
unset CASE_ROOT                      # avoid pointing the case root at the wrong place via an external environment variable
export VERILATOR=/path/to/verilator   # or source your machine's environment script
bash scripts/env_check.sh            # self-check: toolchain / model / case list
bash scripts/build.sh <tag>          # build (about 60–95 s)
bash scripts/run_smoke.sh <tag>      # 5 smoke cases, expect 5/5
bash scripts/regress_237.sh <tag> 16 # expect PASS=236 FAIL=0
```

Single case: `bash scripts/run_one.sh rv64ua/rv64ua-v-amoadd_d.riscv <tag>`

> The script name `regress_237.sh` is a historical artifact; the **list contains 236 cases** (excluding `rv64mi-p-access`).
> Every new tag must be `build` first and then `regress`; `regress` only runs, it does not build.

## 3. Directory

| Path | Contents |
|---|---|
| `src/core/` | Core RTL (BE FU replaced with open-source operators); `core.f` is the single entry point and internally includes `cache/cache.f`; `be/fu/third_party/` holds the minimal CVA6/CVFPU extracts and provenance |
| `or_cosim/tb/` | Testbench `be_tb_top`; `top/mem_server.svh` is the line memory server |
| `or_cosim/cfg/filelist/tb_core.f` | TB file list |
| `or_cosim/cfg/cases/cases_237.list` | Default regression list (236 cases) |
| `or_cosim/cfg/cases/embench_baremetal/` | 19 original Embench bare-metal ELFs |
| `or_cosim/docs/` | Documentation on counter injection, HTIF/Embench baseline, change history, etc.; `docs/coverage/TB_CAPABILITY.md` describes TB capabilities and coverage |
| `isa_model/` | Precompiled reference model, headers, 236 case ELFs, model patch |
| `scripts/` | `env_check` / `build` / `run_one` / `run_smoke` / `regress_237` / `regress_embench` / event checks |
| `stress_corpus/` | Generation/run scripts, startup and linker scripts, and documentation for the 2000 random stress tests (the corpus is not checked in, see §7) |

Outputs are organized per tag: `or_cosim/sim/verilator_<tag>/regress/rtl_core/cases_237/`.

## 4. FAQ

| Symptom | First check |
|---|---|
| `Verilator simulator executable is not readable` | The tag was not built, or the build failed; run `bash scripts/build.sh <tag>` first |
| Loading the ISA library reports `GLIBC_2.2x not found` | Wrong verilator/model selected: the model in this package was built against glibc 2.39 (highest symbol `GLIBC_2.38`); on machines with an older glibc, rebuild per `isa_model/model-patches.diff` and do not mix in a newer `.so` from elsewhere |
| `no is_good=1 in log` | Check the tail of `or_cosim/sim/verilator_<tag>/log/rtl_core/<case>_1/sim.log` |
| Case not found | `CASE_ROOT` is polluted by the external environment; run `unset CASE_ROOT` and retry |
| Message says list 237 does not match 236 | Use the actual entry count of the list; this package has 236 |

## 5. Embench (19 bare-metal)

```bash
bash scripts/regress_embench.sh <tag> 16    # about 1.5–3 h
```

The baseline is the **original** 19 bare-metal ELFs (with `setStats()` `csrr mcycle` and `printf`/HTIF calls),
shipped with the snapshot in `or_cosim/cfg/cases/embench_baremetal/`. The original runtime's HTIF host responses are supported by the TB host mirror
(`or_cosim/tb/top/core_dut_glue.svh` + `or_cosim/tb/agents/cache/cache_agent_dside_rtl.svh`);
`mcycle`/`cycle` are injected with the DUT retired values by the environment, and counter values written back to memory are synchronized by `counter_store_patch`
(see `or_cosim/docs/COSIM_COUNTERS.md`, also `or_cosim/docs/embench/README.md`).

## 6. 236 ISA cases (`isa_case`)

The 236 default regression cases come from the **official RISC-V [riscv-tests](https://github.com/riscv-software-src/riscv-tests)** RV64 ISA tests.
They are precompiled into ELFs under `isa_model/isa_case/` (file extension `.riscv`), and the list is `or_cosim/cfg/cases/cases_237.list`
(`# expected=236`; the list filename `cases_237` is historical). The 236 cases in `isa_case/` correspond one-to-one with the list.
The current list does not include `rv64mi-p-access`. Case counts by directory are as follows:

| Directory | Cases | Coverage |
|---|---:|---|
| `rv64ui` | 102 | Integer (RV64I, user mode) |
| `rv64um` | 26 | Multiply/divide (M) |
| `rv64ua` | 38 | Atomics (A) |
| `rv64uc` | 2 | Compressed instructions (C) |
| `rv64uf` | 22 | Single-precision floating point (F) |
| `rv64ud` | 24 | Double-precision floating point (D) |
| `rv64mi` | 15 | Machine-mode CSR / exceptions / misaligned access / Zicntr |
| `rv64si` | 7 | Supervisor-mode CSR / exceptions / WFI |
| **Total** | **236** | |

These directed cases answer "is a given feature correct?" one at a time; for random instruction-stream stress testing, see §7.

## 7. Random stress tests (2000)

The 2000 stress corpus programs are generated by [llvm-snippy](https://github.com/syntacore/llvm-snippy) and split into **4 groups × 500 cases**:
`compute` (compute-intensive), `branch` (control-flow-intensive), `mem` (memory-intensive), and `mixed` (mixed).
All are bare-metal ELFs made of random instructions (`rv64imafdc_zicsr`, including F/D but no vector). The corpus itself is not checked in;
the generation and run scripts are under `stress_corpus/`. For full parameters, seed rules, spike pre-screening, directory structure, and troubleshooting, see
[`stress_corpus/README.md`](stress_corpus/README.md).

Generation requires `llvm-snippy` (validated with LLVM 20.1.7 / Snippy 2.1.0), `ld.lld`, and RISC-V GCC.
By default, the generation script reads `stress_corpus/scripts/branch_seeds_20261218.txt` for the `branch` group seeds:

```bash
cp -r <repo>/verification/stress_corpus ~/stress-corpus
cd ~/stress-corpus
export SNIPPY=/path/to/llvm-snippy
export LLD_DIR=/path/to/ld.lld-dir
export RISCV_GCC=/path/to/riscv64-unknown-elf-gcc
python3 scripts/make_corpus.py --count 500 --jobs 32   # expect final line: DONE ok=2000 skip=0 fail=0
```

Before running the full set, first run `bash scripts/build.sh <tag>` in `<repo>/verification`, then set `COSIM_ROOT` to that directory:

```bash
export COSIM_ROOT=<repo>/verification
find $HOME/stress-corpus/corpus -name '*.elf' | sort > $HOME/stress-corpus/all.list
bash scripts/run_corpus.sh $HOME/stress-corpus/all.list <tag> 32
```

Results are written to `~/stress-corpus/results_<tag>.tsv`. The current 2000/2000 PASS baseline is shown in §0.
