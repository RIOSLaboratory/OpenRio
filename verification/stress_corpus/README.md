# Random Stress Test Corpus (stress corpus)

This directory is the **random instruction-stream stress test** environment for or_core_top: it uses [llvm-snippy](https://github.com/syntacore/llvm-snippy)
to generate 2000 distinct random programs, links them into bare-metal ELFs, runs cosim on each one, and checks whether the core and the ISA reference model have **any mismatch**.

> **The corpus is not committed to the repository**. The repo contains only the generation scripts, boot code, and linker script; the 2000 ELFs (~40 MB) are reproduced locally with one command per the steps in §5 —
> generation is deterministic (same name and seed, byte-for-byte identical under the same snippy version), so reproducing is more reliable and saves space compared with storing the ELFs.

---

## 1. Why random stress testing

The existing daily regression is **236 ISA cases** (riscv-tests + integer/float/atomic/interrupt).
Directed cases answer "**is a particular feature correct?**", and they have two natural limits:

1. **They only test the combinations someone thought of**: each case has a fixed instruction sequence, with no randomness;
2. **Each case is only tens to thousands of instructions long**: not enough stress.

Random stress testing asks a different question from another angle: **"Does the core still behave according to the architecture definition under arbitrary instruction sequences?"**

Note: this stress test does not pursue coverage.

---

## 2. Corpus composition: 4 groups; 500 cases per group; the `branch` group has 1000 instructions per case, the others 5000

| Group | Focus | Main histogram components | Test focus |
|---|---|---|---|
| `compute` | Compute-intensive | ALU 4.0 / MUL·DIV 2.5 / F·D arithmetic 1.5 / F·D mul-add 0.6 / F·D sign·minmax 0.3 / F·D convert 0.3 / F·D compare·FMV 0.3 / branches 0.3 | ALU, MUL, DIV, F/D FPU, bypass paths, RAW data hazards |
| `branch` | Control-flow-intensive | Branch + JAL/JALR 6.0 / compressed branches 1.5 / ALU 1.5 / memory access 0.4 / F·D compare 0.6 / function calls | Instruction Fetch, BTB/RAS, Redirect, Compressed Instruction, FP compare branches |
| `mem` | Memory-intensive | load/store 6.0 / FLW·FSW·FLD·FSD 1.2 / ALU 2.0 / AMO·LR·SC 0.8 / branches 0.8 | LSU, store buffer, cache line, WCB, cache miss, F/D memory access |
| `mixed` | Mixed | ALU 1.0 / MUL + DIV 0.5 / LSU 1.0 / FP memory access 0.3 / FP arithmetic 0.5 / FP mul-add·sign 0.2 / FP compare·convert 0.2 / AMO 0.4 / Compressed 0.5 / Branch 1.0 / FENCE 0.05 | Combined interaction under realistic workload shapes |

- Each case is **random instructions**, with a distinct seed and no duplicates; file name `corpus/<group>/<group>_s<seed>_n<instrs>.elf` (e.g. `mem_s100000_n5000.elf`, `branch_s100000_n1000.elf`), exactly reproducible.
- Seed rules are fixed: `compute` / `mem` / `mixed` use `seed = 100000 + i` (`i = 0..499`), so **a file with the same name corresponds to the same program on every machine**.
  Since 2026-12-18 the `branch` group uses the 500 seeds in `scripts/branch_seeds_20261218.txt` (100000–100499 minus 77
  infinite-loop seeds where spike returned rc=124, plus 77 seeds from 100500–100597 that passed spike pre-screening; see §2.1); `make_corpus.py`
  reads this file by default when `--count 500` is given without `--seeds-file`, so generating from scratch yields the current 500 cases.
- All 4 groups use `march` = `rv64imafdc_zicsr` and `mabi` = `lp64d` (includes compressed C and single/double precision F/D; no vectors — see §8 limitations).
- **Instruction count is per group**: `compute` / `mem` / `mixed` have 5000 instructions each; `branch` has **1000** each.
  `branch` uses the control-flow-intensive generation mode (`--function-number=8 --call-graph-force-connect`); a single backward branch/redirect inflates the dynamic instruction count tens of times,
  so the 5000-instruction version took 2–6 minutes per case, and 27 of the 5000 cases hit the 20M-cycle timeout; reducing to 1000 brings per-case time back to tens of seconds.
  (Defaults are in `DEFAULT_INSTRS` in `scripts/make_corpus.py`; override all with `--instrs N`.)
- Generation always passes `--riscv-disable-misaligned-access=all`: misaligned accesses make the DUT take the trap path, which the reference model does not model,
  producing a lot of core-unrelated noise (see §6).
- **Register initial values must be deterministic** (since 2026-12-15): before `call SnippyFunction`, `boot.S` clears `f0..f31` to 0.0 and
  does `csrw fcsr, x0`; with `init-regs-in-elf: true` in the yaml, snippy also inserts a register initialization prefix before `SnippyFunction`
  (both GPR and FPR are assigned seed-determined initial values). Both serve to make the program insensitive to "register contents after reset"
  — the spec leaves FPR contents unconstrained after reset, and without initial values the DUT and spike diverge from the first floating-point instruction (see §9 item 7).

### 2.1 `branch` group spike pre-screening (2026-12-18)

The `branch` group is generated with `--function-number=8 --call-graph-force-connect`; some seeds form **mutually recursive functions that never return**:
such programs can only be killed by cosim at `SIM_TIMEOUT=2000000` cycles and recorded as TIMEOUT (spike also does not terminate), which is corpus noise unrelated to the DUT.
On 2026-12-18 the `branch` group was resampled **changing only the seeds** (generation parameters, RTL/TB, and pass/fail criteria all unchanged):

| Step | Count / result | Evidence file |
|---|---|---|
| branch failures in the previous round's `results_tlbp4_afterfix.tsv` | 79 = 77 2M-cycle timeouts + 2 false failures from lost logs (`s100003`, `s100012`, spike rc=0, already PASS in `results_tlbp7.tsv` → kept) | `branch_replace_20261218.tsv` contains only the first 77 |
| spike re-check of the 79 | **77 rc=124** (did not terminate in 30 s ⇒ infinite loop, discarded) / **2 rc=0** (kept) | `spike_probe_branch_fail79_20261218.tsv` |
| New candidate seeds | 100500–100619, 120 in total (generation parameters unchanged, only seed replaced) | `spike_probe_branch_cand_20261218.tsv` |
| spike pre-screen (30 s limit) | **96 rc=0 / 24 rc=124** (20.0% rejection) | same as above |
| Adopted | the **first 77** with spike rc=0 (ascending, skipping 24 rejected seeds within 100500–100597); old→new mapping in `branch_replace_20261218.tsv`, seed list `branch_extra_seeds_20261218.txt` | |
| Archived (not deleted) | 77 old ELFs → `attic_branch_timeout_20261218/`; 43 unused candidates (24 rejected + 19 extra passes) → `attic_branch_cand_20261218/` | |
| Re-run (tag `tlbp4`, 32-way parallel) | `branch.list` 500 cases → `results_branch_tlbp4_resampled_20261218.tsv`: **PASS=500 FAIL=0 TIMEOUT=0** (2026-12-18 10:44:55–10:56:21, wall=686 s; all rc=0, is_good=1) | |
| Final spike re-check of the 500 | **500/500 rc=0** (longest single run 1 s) | `spike_probe_branch_final500_20261218.tsv` |

spike pre-screen tool: `scripts/spike_check.py` (default spike `/work/home/blqiu/spike/riscv-isa-sim/build/spike`,
about 5.1M instructions/s; **the ISA string must include F/D `fd`**; `rv64imac` treats FP instructions as illegal and gives a false "termination"):

```bash
# pre-screen a group of ELFs / a directory / a list (auto timeout + parallelism, TSV output: name rc secs seed)
python3 scripts/spike_check.py --out spike_probe_branch.tsv --jobs 16 corpus/branch
python3 scripts/spike_check.py branch.list --timeout 30          # a list file can also be passed directly

# equivalent single command (for manual investigation):
SP=/work/home/blqiu/spike/riscv-isa-sim/build/spike
timeout 30 $SP --isa=rv64imafdc_zicsr -m0x80000000:0x4000000 <elf> >/dev/null 2>&1
rc=$?    # rc=0 → reached tohost and ended normally (decidable); rc=124 → did not terminate in 30 s (discard); other rc needs checking
```

Interpretation looks only at the **rc column**: `rc=0` terminated normally within the timeout (decidable); `rc=124` timed out (corpus infinite loop, change seed);
any other rc means spike itself errored or was killed by a signal — check spike/ELF first. **TIMEOUT is not merged into PASS**, and cosim results are still tallied as PASS/FAIL/TIMEOUT.

---

## 3. Verdicts and failure classification

Failures are classified by **the first fatal error** (`scripts/triage.sh` does the grouping automatically):

| Category | Log signature | Meaning |
|---|---|---|
| `CSR_MISMATCH` | `[COSIM][CSR_MISMATCH] cycle=… addr=…` | CSR value mismatch (including MPP/MPRV/FS etc.) |
| `ARF_MISMATCH` | `[COSIM][INT_ARF_MISMATCH] reg=…` | General-purpose register mismatch |
| `FPR_MISMATCH` | `[COSIM][FP_ARF_MISMATCH]` | Floating-point register mismatch |
| `CACHE_EQUIV` | `[CACHE_EQUIV] … mismatch` | Evicted cache line differs from model memory |
| `TRAP_MISMATCH` | `[BE_TB] Trap mismatch epc=… cause=…` | Trap behavior mismatch (mostly corpus out-of-bounds, see §6) |
| `TOHOST` | `Expected DUT tohost=1, observed …` | Program did not reach the normal exit (runaway / self-corruption) |
| `TIMEOUT` | Log lacks `is_good`, killed by timeout | Infinite loop or extremely slow |

---

## 4. Directory layout

```
verification/stress_corpus/          # committed contents (this directory)
├── README.md                        # this file
├── DEBUG-LOG.md                     # cad1 debugging log (including how the branch timeout ELFs were handled)
├── scripts/
│   ├── make_corpus.py               # generator: YAML → llvm-snippy → link into bare-metal ELF
│   ├── spike_check.py               # spike pre-screen: rc=0 decidable / rc=124 timeout
│   ├── branch_seeds_20261218.txt    # current 500 seeds of the branch group (final set after spike pre-screening)
│   ├── run_corpus.sh                # concurrent batch run (calls $COSIM_ROOT/scripts/run_one.sh; COSIM_ROOT must point to verification/)
│   ├── run_one_case.sh              # single case run + extract rc / is_good / commits / time
│   ├── triage.sh                    # failure classification
│   ├── boot.S                       # bare-metal startup + tohost exit protocol
│   └── linker.ld                    # section layout
└── cfg/                             # 4 YAMLs written automatically on first generation (not committed, regenerable)

# runtime artifacts (not committed)
<root>/corpus/<group>/*.elf          # the 2000 corpus files
<root>/results_<tag>.tsv             # batch results
<root>/fail/*.log                    # failure logs
<root>/attic_branch_*/               # discarded branch ELFs (old n5000 version / infinite loops / unused candidates)
<root>/spike_probe_branch_*.tsv      # 2026-12-18 branch pre-screen records (fail79 recheck / 120 candidates / final 500; kept on cad1)
<root>/branch_replace_20261218.tsv   # 77 discarded → 77 replacements (old_name → new_name; kept on cad1)
<root>/branch_extra_seeds_20261218.txt   # the 77 replacement seeds added this round (the full 500 seeds in the script are in
                                         #   scripts/branch_seeds_20261218.txt)
```

Memory layout (consistent with `linker.ld`): `.text.init 0x80000000`, `.tohost 0x80001000`, `.text 0x80010000`
(code section 128 KiB, leaving room for the `init-regs-in-elf` prefix), `.rodata 0x80030000`, `.data 0x80040000`,
`.bss 0x80050000`, snippy `stack` section `0x80060000` (section size 64 KiB, stack top 0x80070000).

---

## 5. Reproduction steps (generate these 2000 from scratch after git pull)

### 5.1 Prerequisites

| Component | Requirement | Actual path on cad1 |
|---|---|---|
| llvm-snippy | Verified **LLVM 20.1.7 / Snippy 2.1.0** | `~/snippy-work/llvm-snippy` |
| ld.lld | snippy linker, **required** | `/work/stu/swhu/projects/mctoll5/build/bin` (LLD 12.0.1) |
| riscv gcc | Able to compile `rv64imafdc_zicsr` (-mabi=lp64d) | `/work/stu/dyzhang/opt/riscv/bin/riscv64-unknown-elf-gcc` |
| python3 | ≥ 3.6 (uses `subprocess` / concurrency) | `/usr/bin/python3` |
| spike | Only needed for spike pre-screening (branch group timeout screening) | `/work/home/blqiu/spike/riscv-isa-sim/build/spike` |

All three paths can be overridden with environment variables (top of `scripts/make_corpus.py`):
`SNIPPY`, `LLD_DIR`, `RISCV_GCC`; the spike path can be overridden with the `SPIKE` environment variable or `spike_check.py --spike`.
On another machine only these need changing; the rest of the scripts stays untouched.

### 5.2 Generation

```bash
# 1) copy verification/stress_corpus from the repo to the working directory (or work in it directly)
cp -r <repo>/verification/stress_corpus ~/stress-corpus
cd ~/stress-corpus

# 2) if any path differs, export environment variables first (skippable on cad1, the defaults are these)
export SNIPPY=$HOME/snippy-work/llvm-snippy
export LLD_DIR=/work/stu/swhu/projects/mctoll5/build/bin
export RISCV_GCC=/work/stu/dyzhang/opt/riscv/bin/riscv64-unknown-elf-gcc

# 3) generate 4 groups × 500 cases (compute/mem/mixed 5000 instructions each, branch 1000 each; 32-way parallel, ~2–3 minutes on cad1)
#    the branch group reads scripts/branch_seeds_20261218.txt by default (500 seeds after spike pre-screening, see §2.1),
#    compute/mem/mixed still use 100000+i; together they are the current 2000 cases.
python3 scripts/make_corpus.py --count 500 --jobs 32

# regenerate only the branch group:
python3 scripts/make_corpus.py --count 500 --flavors branch --jobs 32

# to change branch seeds later (first spike pre-screen the candidates, then generate only the passing ones; use new seed numbers, see §9 item 10):
python3 scripts/spike_check.py --out spike_probe_cand.tsv corpus/branch
python3 scripts/make_corpus.py --flavors branch --seeds-file <list of passing seeds>.txt --jobs 32
```

Expected output (last line):

```
DONE ok=2000 skip=0 fail=0
```

`skip` is the resume mechanism: ELFs that already exist with a normal size are skipped; after an interruption, re-running the same command fills in the rest.
`--seeds-file <file>` reads seeds from a file (one per line) instead of the default seed set (overriding the group(s) specified by `--flavors`), for replenishing/replacing seeds;
without `--seeds-file`, `branch` reads `scripts/branch_seeds_20261218.txt` and the other three groups use `100000+i`;
the four groups together are the 500 / 2000 entries in the current `branch.list` / `all_abs.list` (§2.1).

### 5.3 Verify generation results

```bash
find $HOME/stress-corpus/corpus -name '*.elf' | wc -l                       # must be 2000
find $HOME/stress-corpus/corpus -name '*.elf' | sed 's|.*/corpus/||;s|/.*||' | sort | uniq -c
#   500 branch
#   500 compute
#   500 mem
#   500 mixed
ls $HOME/stress-corpus/corpus/branch | grep -c '_n1000.elf'                 # must be 500
ls $HOME/stress-corpus/corpus/branch | grep -c '_n5000.elf'                 # must be 0 (the old pre-reduction version has been deleted)

# record a checksum manifest for cross-machine comparison (optional)
find $HOME/stress-corpus/corpus -name '*.elf' | sort | xargs sha256sum > manifest.sha256
sha256sum manifest.sha256
```

> Determinism note: a file with the same name corresponds to the same `(group, seed)` and is byte-for-byte identical under the **same llvm-snippy version**;
> a different snippy version produces different machine code (but the case set and pass criteria are unchanged); a `manifest.sha256` differing from the local one is then explainable.

### 5.4 Smoke test first (30 seconds)

```bash
python3 scripts/make_corpus.py --smoke --jobs 8          # 4 groups × 2 cases × 400 instructions
find $HOME/stress-corpus/corpus -name '*.elf' | sort > smoke.list
bash scripts/run_corpus.sh smoke.list <verilator-tag> 8
```

`<verilator-tag>` is a tag already built in the current verification environment (first run `bash scripts/build.sh <tag>` under `<repo>/verification`).
`run_one_case.sh` calls the verification environment through `$COSIM_ROOT/scripts/run_one.sh`;
please point `COSIM_ROOT` at the repo's `verification/` first (e.g. `export COSIM_ROOT=<repo>/verification`);
if unset it falls back to the old layout `$HOME/v5`.

### 5.5 Full run

```bash
find $HOME/stress-corpus/corpus -name '*.elf' | sort > all.list
bash scripts/run_corpus.sh all.list <verilator-tag> 32   # results written to results_<tag>.tsv
bash scripts/triage.sh results_<tag>.tsv                  # failure classification
```

Run only one group (e.g. the reduced `branch`):

```bash
find $HOME/stress-corpus/corpus/branch -name '*_n1000.elf' | sort > branch.list   # must be absolute paths: relative paths resolve under or_cosim and report ELF is not readable
bash scripts/run_corpus.sh branch.list tlbp1 32 results_branch_n1000.tsv
```

The batch script will: call `$COSIM_ROOT/scripts/run_one.sh` for each case (default `../core-cosim`, with `--no-build`), extract `rc / is_good / commits / time` into the TSV,
delete per-case sim logs to save space, and keep failure logs in `fail/`.

### 5.6 Scale and timing (cad1, 48 cores, 32-way parallel)

| Stage | Measured |
|---|---|
| Generate 2000 (32-way parallel) | 2 min 59 s (regenerating `branch` after changing to 1000 instructions takes ~40 s) |
| Single case run | `compute` tens of seconds (hundreds to thousands of commits); `mem`/`mixed` tens of seconds to several minutes; `branch` (n5000) 119–343 s (220k–660k commits) |
| Full batch (32-way parallel) | the 1500 non-`branch` cases ~3.5 hours; **`branch` after reduction: 500 × 1000 instructions: see §7 measurements** |
| `branch` before reduction | 5000 × 500 cases ran until 19:35 with only 184 completed, 27 hit the 20M-cycle timeout |
| `branch` pre-screen resampling (2026-12-18) | generating 120 candidates ~1 s (32-way parallel); spike pre-screening 120 ~65 s (16-way parallel); cosim re-run of 500 `branch` cases (tag `tlbp4`, 32-way parallel) **11 min 26 s**, PASS=500; final spike re-check of 500 cases 2 s (all rc=0) |

> Much faster when the machine is idle; the `branch` group dominates (200k+ instructions per case, needing tens-of-times expansion),
> to see coverage first run the `compute` / `mixed` groups (`grep -E 'compute|mixed' all.list`).
> Since 2026-12-15 `branch` is 1000 instructions/case (the other three groups remain 5000), see §2.
> Since 2026-12-18 all 500 `branch` cases are spike-pre-screened (`scripts/branch_seeds_20261218.txt`),
> the current combined master list `all_abs.list` = branch 500 + compute/mem/mixed 500 each = 2000.

---

## 6. Known noise (rule out first when reading results)

Random corpora **do not guarantee reasonable program semantics**; the following two failure types are corpus issues, not core defects:

1. **Out-of-bounds access**: random address arithmetic may land outside RAM (e.g. `0x40012acf0`). The DUT correctly reports access fault,
   while the ISA reference model **does not model PMA/access permissions**, so it reports `Trap mismatch`.
2. **Program self-corruption**: random stores may write through into the stack or code section, causing return addresses to be overwritten and the PC to run away,
   showing up as `cause=2 illegal instruction` or `tohost=3`.

How to tell: check whether `tval`/`epc` falls outside the legal sections, or whether the instruction at `epc` is data.
Generation already adds `--riscv-disable-misaligned-access=all`, but the two types above cannot be fully excluded at generation time.

---

## 7. How to read results

```bash
awk -F'\t' 'NR>1{tot++; if($4==1) ok++} END{printf "TOTAL=%d PASS=%d FAIL=%d\n",tot,ok+0,tot-ok}' results_<tag>.tsv
awk -F'\t' 'NR>1 && $4!=1' results_<tag>.tsv | head     # failure list
bash scripts/triage.sh results_<tag>.tsv                # aggregate by category
```

Focus on three things:
1. **Pass rate** (ideally 100%, should be close to 100% after excluding §6 noise);
2. **Failure category distribution** — when one category concentrates in one group, it usually points to the structure that group stresses;
3. **Reproducibility** — re-running the same ELF should yield the same failure point (same `cycle=`); anything non-deterministic is timing-related.

---

## 8. Limitations (explicitly not covered)

- **No vectors**: `march` is `rv64imafdc_zicsr`, which includes F/D floating point; vectors (V) are not included.
- **Floating point only goes through the FS=Dirty path**: boot.S presets `mstatus.FS=Dirty`; the path where executing FP is an illegal instruction with `FS=Off` is not covered by this corpus.
- **No interrupt/exception return**: random sequences inject no interrupts; interrupt paths are covered by directed cases such as `software_irq.S` and `sleep_order.S`.
- **No virtual memory**: Sv39 needs page tables, which the random generator does not construct; TLB/page-table stress is covered by the dedicated `tlb_stress` cases.
- **Single core, no peripherals**: runs only on hart0, does not access CLINT/PLIC/UART.
- **Does not replace directed regression**: passing this suite ≠ functionally correct, it only means "no inconsistency found".

---

## 9. Technical constraints of the generation flow (pitfalls; read before modifying scripts)

1. **llvm-snippy needs `ld.lld`**: it looks next to its own install directory by default and reports
   `Could not find ld.lld` if not found. Specify with `--lld-dir=<dir>`; once specified, snippy degrades to **relocatable output + its own linker script**,
   so it must be linked again with our own `linker.ld` (which is the flow of this script).
2. **`--num-instrs` cannot appear in both the YAML and the command line** (reports `specified twice`); this script uses the command line only.
3. **`C_JR` / `C_JALR` / `C_RET` are currently unsupported** (reports `use PseudoC_JRB instead`); the histogram uses `PseudoC_JRB` instead.
4. **`addi` only takes a 12-bit immediate**; in boot code, constants greater than 2047 must first be loaded with `li` then `add`.
5. **Function bodies must explicitly use `.section .text`**, otherwise they land in `.text.init` and push out the `.tohost` at `0x80001000`
   (ld reports `section .tohost LMA overlaps section .text.init`).
6. **SV `$display` only goes to `sim.log`**; probe output is not visible in the outer `run_one.sh` stdout, so grep
   `or_cosim/sim/verilator_<tag>/log/rtl_core/<case>_1/sim.log`.
7. **Where register initial values come from**: `init-regs-in-elf: false` in the `yaml` (the original setting) ⇒ snippy puts no initialization in the ELF,
   the program reads whatever register values exist at runtime, and **FPR contents after reset are undefined in the spec**. The first floating-point instruction of `branch_s100111_n1000`
   `feq.d s3, ft9, ft5` hit exactly this: DUT/ISA model (0.0==0.0) yields 1, spike yields 0, and afterwards control flow diverges completely
   (the DUT enters a 186-instruction in-place loop at `0x80011288` until the 20M-cycle timeout; after fixing initial values spike also enters the same loop,
   both time out consistently, no longer a divergence).
   Current approach: `boot.S` clears FPR/fcsr first + `init-regs-in-elf: true` (since 2026-12-15).
   Verification: `llvm-snippy --help` lists `--init-regs-in-elf` ("include registers initialization in final elf file").
8. **With `init-regs-in-elf` enabled the `code` section must be enlarged to 128 KiB**: snippy inserts a register initialization block
   at the function head (~0.5 KiB); the original `SIZE: 0x10000` code section overflows by 6 bytes for the 5000-instruction `mem` group, reporting
   `Function 'SnippyFunction' won't fit into assigned section 'code' of size 65536 after epilogue insertion`
   (`Total function size: 65542`). Since 2026-12-15 the layout moved up as a whole: `code 0x80010000/0x20000`,
   `rodata 0x80030000`, `data 0x80040000`, `stack 0x80060000`; `.rodata/.data/.bss` in `linker.ld`
   changed in sync to `0x80030000 / 0x80040000 / 0x80050000`, and the GPR preset address in `boot.S` changed to `0x80040000`.
9. **An ELF with the same name is not byte-for-byte reproducible**: regenerating the same `(group, seed)` gives identical `.text.init/.tohost/.text/.rodata/.data/
   .riscv.attributes/.symtab` etc.; only the 6 bytes of the gcc temporary object name in `.strtab` (e.g. `/tmp/ccVg6Cgv.o`)
   differ; ignore these 6 bytes when comparing whether two ELFs share the same origin.
10. **An existing ELF with the same name is skipped** (resume): resampling with new seeds must use **new seed numbers**, never overwrite a same-name file;
    discarded old ELFs should be moved to `attic_*` (do not delete), otherwise `find corpus -name '*.elf'` will still pull them into the master list.
    The `branch` group now reads `scripts/branch_seeds_20261218.txt` by default, so generating from scratch no longer produces those 77 infinite-loop seeds;
    to reproduce the old branch 500, explicitly pass `--seeds-file` with a seed list covering 100000–100499.
