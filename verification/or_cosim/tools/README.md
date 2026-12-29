# tools/ Usage Guide

> Intended for two audiences: **packagers** (who have the repository) and **recipients** (who only have a `tar.gz`).
> The packaging tool is `pack_verif_src.sh`, and it packages **source only**, excluding build artifacts, waveforms, logs, and binaries.

---

## 1. I Need to Create a Package

```bash
cd <repo>/or_cosim
tools/pack_verif_src.sh --out ~ --tag $(date +%Y%m%d)
```

When Embench ELFs also need to be transferred to the intranet, add `--with-embench`:

```bash
tools/pack_verif_src.sh --out ~ --tag $(date +%Y%m%d) \
  --with-embench <repo>/embench_elf/bin/embench/orbe-baremetal
```

The package will additionally contain `testcases/embench/orbe-baremetal/` (19 ELFs, about 344 KB),
`testcases/embench/SHA256SUMS`, and a `README_EMBENCH.md`.

Two files are produced:

```text
~/hardware-openrio-verif-src-20261020.tar.gz         ~2.4 MB
~/hardware-openrio-verif-src-20261020.tar.gz.sha256
```

### Parameters

| Parameter | Description | Default |
| --- | --- | --- |
| `--out DIR` | Output directory | Current directory |
| `--tag NAME` | Filename suffix | `<YYYYmmdd-HHMM>` |
| `--with-embench DIR` | Also package the Embench `orbe-baremetal` ELFs under `DIR` | Not included |
| `--no-docs` | Do not package `or_cosim/docs/` | Included |
| `--no-sha` | Do not generate `.sha256` | Generated |
| `-h`, `--help` | Print help | |

### What Is Included

| Content | Description |
| --- | --- |
| `or_cosim/` | `tb/ cfg/ dpi/ tools/ docs/ .gitignore` |
| `src/core/{be,fe,cache,top,pkg,mmu,cbb}/` + `src/core/core.f` | Whole-core RTL (BE / FE / Cache / top level / shared packages / MMU / common units); the design filelist is `core.f` |
| `testcases/embench/` | Only with `--with-embench`: 19 ELFs + `SHA256SUMS` + documentation |
| `MANIFEST.txt` | Per-file size manifest (generated automatically) |
| `README_PACKAGE.md` | Unpacking and build instructions for the package recipient (generated automatically) |

**The directory hierarchy is identical to that of the repository**, so the `../src/core/...` paths in `cfg/filelist/*.f`
still resolve after unpacking, and no paths need to be changed.

### What Is Deliberately Excluded

- `or_cosim/sim/` — all build artifacts, `sim.log`, and regression results
- `verdiLog/`, `vcd2fsdbLog/`, `novas.rc`, `novas.conf`
- `*.vcd` / `*.fst` / `*.fsdb` / `*.log`
- `__pycache__/`, `*.pyc`
- ISA model, test cases (`isa_case`), and precompiled `lib_ISA_api.so`
- Embench ELFs (excluded by default; add `--with-embench DIR` when needed)

> Bottom line: **this package cannot be run directly offline**. To actually run it, the ISA model and test case set are also required;
> see `README.md` in the snapshot root directory.

### Post-Packaging Self-Check

```bash
T=~/hardware-openrio-verif-src-20261020.tar.gz
sha256sum -c "$T.sha256"
tar tzf "$T" | grep -vc '/$'                              # file count; normally 132
tar tzf "$T" | grep -cE 'or_cosim/sim/|\.vcd$'            # should be 0
```

---

## 1.2 Regression Lists and Usage

Both lists are in `or_cosim/cfg/cases/`, and the first line, `# expected=N`, is validated by `regress.sh`:

| List | Entries | Purpose |
| --- | --- | --- |
| `cases_237.list` | 237 | 214 I/M/A/F/D/C user-mode cases, 16 M-mode cases, and 7 S-mode cases |
| `cases_embench.list` | 19 | Embench `orbe-baremetal` |

The fourth argument to `regress.sh` is the list file; when omitted, `cases_237.list` is used. Relative entries are resolved
against `$ISA_MODEL_ROOT/isa_case` by default; for Embench, use `CASE_ROOT` to point to the ELF directory:

```bash
# 237 ISA cases, using the built rtl_core and the default 2 million cycle limit
tools/regress.sh rtl_core <tag> 8

# 19 Embench cases (intranet; ELFs unpacked from the --with-embench package)
export CASE_ROOT=<unpacked>/testcases/embench/orbe-baremetal
SIM_TIMEOUT=20000000 ISA_LOG=none COSIM_OB_LOG=0 tools/regress.sh rtl_core <tag> 8 \
  cfg/cases/cases_embench.list
```

> The `orbe-baremetal` ELFs in the package run a warm loop: the `minstret` reported by the ELF itself is about
> 1.4M, while the actual retired instruction count is about 2.9M (about 2×). Estimate 1.5M–8M instructions per case; all 19 cases take about
> 3–4 hours with 16-way parallelism.

| Environment Variable | Effect | Default |
| --- | --- | --- |
| `CASE_ROOT` | Root directory for relative list entries | `$ISA_MODEL_ROOT/isa_case` |
| `SIM_TIMEOUT` | Per-case cycle limit | `2000000` (sufficient for ISA; must be increased for Embench) |
| `ISA_LOG` | `all` / `commit` / `none` | `all` (`none` recommended for Embench) |
| `COSIM_OB_LOG` | Per-commit `[BE][COSIM_OB]` lines | `1` (`0` recommended for Embench) |

Results directory: `sim/verilator_<tag>/regress/<dut>/<list-name>/`, containing `cases.list`,
`results.txt`, and `summary.txt`; the list sha256 is printed at the beginning.

**Embench criterion**: The result of `verify_benchmark()` is written to HTIF
`tohost` through the `main()` return value; when the payload is nonzero, the ISA model reports `is_good=0`. Therefore, the PASS condition is
exactly the same as for ISA cases: `rc==0` + no `MISMATCH` + `is_good=1`; no additional golden comparison is needed.

---

## 2. I Received a Package

```bash
tar xzf hardware-openrio-verif-src-YYYYMMDD.tar.gz
cd hardware-openrio-verif-src-YYYYMMDD
cat README_PACKAGE.md      # unpack + build steps
head -20 MANIFEST.txt      # file manifest
```

Minimal build procedure:

```bash
cd or_cosim
export ISA_MODEL_ROOT=<ISA model directory containing src/libs and build>
tools/verilator_cosim.sh build --dut-kind rtl_core --tag first
```

> Since 2026-11-27, `rtl_core` has been the only DUT kind (the full core `or_core_top` connected to `be_tb_top`).
> The old `agent` / `rtl_v1` / `rtl_fe` / `rtl_cache` / `rtl_full` kinds were removed as part of the RTL layout refactoring.

Dependencies: Verilator **5.050** (versions 5.014 and older report `PKGNODECL` on `isa_dpi_pkg`), CMake ≥ 3.22, and g++ ≥ 11 (C++20).
As of 2026-11-30, the bundled `dpi/lib_ISA_api.so` is a copy of `isa_model/build/lib_ISA_api.so` from this snapshot
(including `funcMultiCore_setCounterCsr`; see `docs/COSIM_COUNTERS.md`), and their md5 values match.

If the bundled precompiled `dpi/lib_ISA_api.so` library is used, glibc ≥ 2.38 is also required; for the intranet (glibc 2.35), the ISA model must be built locally, and the following are recommended:

```bash
export REQUIRE_ISA_MODEL=1   # reject precompiled .so files under dpi/
export CHECK_ISA_GLIBC=1     # default 1: fail early if a .so requires GLIBC above the limit
export ISA_GLIBC_MAX=2.35    # when the build host is newer than the intranet, cap at the target glibc
```

The `isa_api_lib=` / `isa_api_glibc_max=` entries in the build log confirm the library actually used and the ABI limit.

---

## 3. FAQ

| Symptom | Cause / Resolution |
| --- | --- |
| `error: RTL directory not found: .../src/core/be` | Running outside the repository, or the RTL layout is the old `*_rtl_v1`. The script requires `src/core/{be,fe,cache,top,pkg,mmu,cbb}` and `src/core/core.f` to all exist |
| `error: cannot create output dir` | The path passed to `--out` does not exist and cannot be created |
| The generated package is much larger than expected | Check whether large files were mixed into `docs/` |
| The recipient's build cannot find the filelist | Do not pass `--strip-components` when unpacking; the directory hierarchy must be preserved |
| All Embench cases time out | The default `SIM_TIMEOUT=2000000` is insufficient; a single case takes 0.8M–4.0M per iteration, and the ELF also runs a warm loop (about 2×), so set `SIM_TIMEOUT=20000000` |
| Disk usage grows dramatically after Embench runs | Both the `[BE][COSIM_OB]` lines in `sim.log` and the ISA's `isa_run/commit.log` grow linearly with the instruction count; use `COSIM_OB_LOG=0` + `ISA_LOG=none` |
| Is the Embench criterion different from the ISA criterion? | No separate criterion is needed; `is_good=1` already includes the `verify_benchmark()` result |
| `lib_ISA_api.so` reports `GLIBC_2.38 not found` | A `.so` built with a newer glibc is being used; rebuild the ISA model locally and set `REQUIRE_ISA_MODEL=1 CHECK_ISA_GLIBC=1 ISA_GLIBC_MAX=2.35` |
| Want to hand over the ISA model and test cases as well | The script does not handle this; transfer `isa_model-src-*.tgz` and the test case package separately, with `SHA256SUMS` attached |
| Want to share only the scripts themselves | Plain text; a separate archive of a few KB is sufficient; there is no need to include the whole repository |
