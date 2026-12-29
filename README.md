# OpenRio

## 1. Microarchitecture Overview

OpenRio is an open-source RISC-V processor core implementing RV64IMAFDC with Machine, Supervisor and User privilege modes, Sv39 virtual memory, PMP/PMA protection and precise interrupts. The core is a dual-issue, out-of-order design organized around four collaborating blocks: an in-order instruction frontend (FE), a dual-issue out-of-order backend (BE), an L1 data-cache/LSU subsystem (Cache), and a shared second-level MMU (L2TLB + Sv39 page-table walker). Architectural state advances only at in-order commit.

> **RTL baseline.** The architecture documents under `docs/` and the integrated RTL under `src/core/` describe the current core (`or_core_top`). A self-contained copy of the same RTL is bundled with the co-simulation environment under `verification/src/core/`. The original v1 snapshot is available in git history only. The subsystem diagrams below are current; an updated whole-core overview diagram and an MMU block diagram are planned for a future revision.

### 1.1 Instruction Frontend

The frontend fetches one **16-byte line** per cycle and processes it through four in-order stages, S0–S3. S0 generates the fetch PC and issues the ICache array read. S1 translates through the 16-entry ITLB, compares ICache tags and handles hit, replay or exception. S2 predicts with the L1BTB, predecodes the eight two-byte slots, expands RVC instructions and extracts operands. S3 computes direct-jump targets, checks and corrects the prediction, and atomically hands up to two instructions to the in-frontend **Instruction Buffer (IB)** and their prediction snapshots to the BPF.

The ICache is 16 KiB (64 sets × 4 ways) with 64-byte lines, VIPT; the L1BTB is 256 sets × 4 ways and is the only branch predictor. The BPF holds prediction snapshots and training updates, and a 16-entry committed/speculative RAS handles returns. Prediction correction has three layers — L1BTB in S2, PRECHECK in S3 and the backend redirect at commit — with priority BE recover > PRECHECK redirect > L1BTB redirect > sequential fetch. The 16-entry IB is the only decoupling point between frontend and backend. The frontend holds no architectural state; page-table walks, L2 refills and uncacheable IO use the shared MMU, NoC and IO interfaces.

See the [Frontend HAS](docs/FE/or_fe_has_V1.0.md).

![OR frontend architecture](Appendix/OR_FE_ARCHITECTURE_VIEW.svg)

### 1.2 Out-of-Order Backend

The backend executes across five stages P0–P4. P0 is the frontend boundary — the backend has no instruction buffer of its own. P1 decodes, checks dependencies and dispatches up to two instructions per cycle into four execution groups: G0 (ALU0/BRU, CSR, DIV), G1 (ALU1, MUL), G2 (FPU) and G3 (LSU). Each group has a single-entry issue queue and one result lane; per-group arbiters publish results on four writeback/bypass lanes. Register renaming uses 32-entry `{busy, tag}` maps per register class, with committed values held in `INT_ARF` / `FP_ARF`; there is no separate physical register file.

The 16-entry retirement window holds control state and results in the `CompletionScoreboard`, `Buffer` and `PC_File`. The in-order retirement unit (`IRU`) commits up to two instructions per cycle and drives precise recovery: seven recovery kinds (mispredict, exception, MRET, interrupt, FENCE.I, SRET and SFENCE.VMA) carry CSR/privilege state in `system_instruction_handler`, serialization in `SerialInstructionTracker` and one native-address debug trigger in `or_trigger`. Store and bus-load authorization is enforced at the LSU interface, and atomic, CSR, fence and WFI instructions are serialized.

The current execution-unit wrappers keep the OpenRio BE pipeline contracts while using open-source operator bodies: CVA6 `multiplier` and `serdiv` for MUL/DIV, and CVFPU FPnew for the FPU. See [Third-Party Components](#6-third-party-components) below.

See the [Backend HAS](docs/BE/or_be_has_V1.0.md).

![OR backend architecture](Appendix/OR_BE_ARCHITECTURE_VIEW.svg)

### 1.3 Cache Subsystem

The cache subsystem (`OR_Cache`) is the memory unit of the backend: an L1 data cache with store buffer, load queue, miss handling and address translation. It accepts one request per cycle from G3 and returns results over four independent channels: writeback (CDB), bypass, ROB done and exception.

The datapath has four stages E1–E4 (E2–E4 can stall). E1 admits one item per cycle into the L1D SRAM port with priority LQ reissue > BE issue > WMB write > ISB read; E2 looks up the cache and DTLB, E3 confirms forwarding and physical addresses, and E4 merges load data. The L1D is 16 KiB, four-way, 64-byte lines, 64 sets, VIPT, write-back with write-allocate and per-set PLRU replacement. Stores and atomics are buffered in a 4-entry ISB; loads use a 4-entry LQ; misses use four MSHR entries with four DPB line slots; a 4-entry write merge buffer (WMB) installs complete lines into the L1D. Store-to-load forwarding is filtered by VA offset in E2 and confirmed by PA in E3. A 16-entry DTLB handles Sv39 translations and sends misses to the shared MMU. The block also handles LR/SC reservations, AMOs, misalignment faults, uncacheable IO accesses and the unified FENCE/FENCE.I/SFENCE.VMA dirty-line sweep.

See the [Cache HAS](docs/Cache/or_cache_has_V1.0.md).

![OR cache architecture](Appendix/OR_CACHE_ARCHITECTURE_VIEW.svg)

### 1.4 Shared MMU

`OR_MMU` is the shared second-level address-translation unit behind the frontend ITLB and the Cache DTLB. Each first-level TLB is a 16-entry fully-associative Sv39 TLB; on a miss it sends a 27-bit VPN to `MMU_Ctrl`, which arbitrates between FE and Cache (Cache has fixed priority), records the owning requester and issues one request to `or_mmu`. Only one translation is in flight at a time.

`or_mmu` contains a 16-entry fully-associative L2TLB and a serial three-level Sv39 walker. L2TLB hits return the cached leaf result; misses walk the page table from `satp.PPN`, reading one 8-byte PTE at a time through the shared tagged NoC. Before each PTE read, the walker checks the read address against the shared PMP and PMA tables in an explicit check stage; PMP/PMA failure produces an access fault without a NoC read. Structural PTE faults produce page faults, and faults are never installed in the L2TLB. `sfence_vma` invalidates the L2TLB immediately and marks any in-flight walk stale. Permission checks (R/W/X, U/SUM/MXR, Svade A/D) and final TLB fills remain in the requesting ITLB/DTLB. Svpbmt, Svnapot, Svadu, hardware A/D updates and page-table writes are not implemented. There is no JTAG or configuration CSR interface on `OR_MMU`.

The OR_MMU block diagram is planned for a future revision; see the [MMU HAS](docs/MMU/or_mmu_has_V1.0.md) for the text description.

## 2. Source Code

### 2.1 Current integrated RTL (`src/core/`)

The current whole-core implementation is `or_core_top`, with the in-order frontend, out-of-order backend, `OR_Cache` and shared MMU integrated beside the NoC arbiter, IO arbiter, access configuration and sleep controller. The single file-list entry is `src/core/core.f` (it includes `cache/cache.f`).

| Directory | Contents |
|---|---|
| `src/core/top/` | `or_core_top`, `MMU_Ctrl`, `NoC_arb`, `or_access_config`, `or_io_arb`, `or_sleep_ctrl` |
| `src/core/fe/` | Frontend pipeline S0–S3: PC generation, ICache/ITLB/L1BTB, BPF, RAS, predecode, expand, precheck, IB and control |
| `src/core/be/` | Backend in stage directories `p1/`, `p2p3/`, `p4/`, `fu/`, `lsu/`, `pkg/`, `top/`; execution-unit wrappers are `fu/alu_simple.sv`, `fu/mul_simple.sv`, `fu/div_simple.sv`, `fu/csr_unit.sv`, `fu/fpu_simple.sv` |
| `src/core/be/fu/third_party/` | Vendored minimal open-source operator subsets (CVA6 multiplier/serdiv and CVFPU/FPnew) with provenance READMEs |
| `src/core/cache/` | `cache_top` and the E1–E4 pipeline, L1D SRAM/control, ISB, LQ, MSHR/DPB, WMB, DTLB/TMQ, EVICT, completion and IO controllers |
| `src/core/mmu/` | Shared `or_mmu` (16-entry L2TLB and Sv39 three-level walker) |
| `src/core/pkg/`, `cbb/` | Shared package definitions (`or_pmp_pkg`, `or_pma_pkg`, FE/BE interface package) and common building blocks |

For the architecture reference, use the [Frontend HAS](docs/FE/or_fe_has_V1.0.md), [Backend HAS](docs/BE/or_be_has_V1.0.md), [Cache HAS](docs/Cache/or_cache_has_V1.0.md) and [MMU HAS](docs/MMU/or_mmu_has_V1.0.md). The subsystem overview SVGs also live beside those documents under `docs/FE/`, `docs/BE/` and `docs/Cache/`, and in `Appendix/`.

### 2.2 Self-contained verification copy (`verification/src/core/`)

The bundled co-simulation environment is self-contained and includes a copy of the same integrated RTL under `verification/src/core/` (`top/`, `fe/`, `be/`, `cache/`, `mmu/`, `pkg/`, `cbb/`, and `core.f`). It is synchronized with `src/core/` and is the copy built by the scripts under `verification/`. The original v1 snapshot (`fe_rtl_v1/`, `be_rtl_v1/`, `cache_rtl_v1/`) predates `or_core_top` and `OR_MMU`; it is no longer in the working tree but remains available in git history (for example, at commit `2ef604c`).

## 3. Verification

The bundled core co-simulation environment is self-contained under `verification/`; see [verification/README.md](verification/README.md) for its full status, directory map and FAQ.

- **DUT:** the only supported DUT kind is `rtl_core`, exercising the integrated `or_core_top`.
- **Method:** Verilator builds the RTL, and a DPI-connected ISA reference model is stepped against the instructions retired by the DUT. The testbench checks commit results, cache-line equivalence, WMB updates, CSR state and protocol events; logs are scanned for mismatches, `%Error`, assertion or DPI failures and the simulator exit code.
- **Case suites:** 236 official RISC-V ISA ELF cases (the official list no longer contains `rv64mi-p-access`; the historical script name `regress_237.sh` is retained), 19 original Embench bare-metal benchmarks with the `mcycle`/HTIF runtime, and a 2000-case stress corpus.
- **Recorded baseline (Verilator 5.050, tag `fuswap-div1`):** ISA `PASS=236 FAIL=0`, smoke `5/5`, Embench original `PASS=19 FAIL=0`, stress `2000/2000 PASS`. VCS was last recorded at 236/236 on the older core snapshot and has not yet been re-run for the FU-swapped core.

The precompiled reference model in `verification/isa_model/` was built against glibc 2.39 and has a highest `GLIBC_2.38` symbol dependency. On a machine with an older glibc, rebuild the ISA model using the bundled `verification/isa_model/model-patches.diff` (see `verification/README.md`).

## 4. How to Start

The flow is Linux-based; on Windows, use WSL. You need Verilator (5.049/5.050 tested; the verification README states ≥ 5.020), a C++17-capable `g++` (≥ 9), `make`, Python 3 and the bundled ISA model. No RISC-V toolchain is required for the bundled prebuilt ELF cases.

```bash
git clone https://github.com/RIOSLaboratory/OpenRio.git
cd OpenRio/verification
unset CASE_ROOT                      # avoid an external case root overriding the bundled one
export VERILATOR=/path/to/verilator  # or source your machine's environment script
bash scripts/env_check.sh            # check toolchain, model and case lists
bash scripts/build.sh myrun          # build the Verilator model for this tag
bash scripts/run_smoke.sh myrun      # expected 5/5
bash scripts/regress_237.sh myrun 16 # expected PASS=236 FAIL=0 (historical script name)
```

A single case can be run after building a tag:

```bash
bash scripts/run_one.sh rv64ua/rv64ua-v-amoadd_d.riscv myrun
```

The Embench suite is:

```bash
bash scripts/regress_embench.sh myrun 16
```

Builds and results are written per tag under `or_cosim/sim/verilator_<tag>/`; `regress_237.sh` does not build, so run `build.sh` for each new tag first. `git submodule` initialization is not required for this flow — `third_party/riscv-tests` is kept as an optional upstream reference submodule.

## 5. License

OpenRio is licensed under the Apache License, Version 2.0; see [LICENSE](LICENSE). Third-party files retain their upstream licenses and copyright headers as described below.

## 6. Third-Party Components

### 6.1 OpenHW Group operators used in the backend

The current backend (`src/core/be/fu/`) is the FU-swapped version. It uses open-source operator bodies from the OpenHW Group ecosystem while keeping the OpenRio wrapper interfaces, result holding and issue/writeback contracts:

- **OpenHW Group CVA6** — the integer **MUL** wrapper `mul_simple.sv` uses CVA6 `multiplier` (`core/multiplier.sv`, upstream commit `bc70d82da186048a64b95060fb22f388895a2909`), and the integer **DIV** wrapper `div_simple.sv` uses CVA6 `serdiv` (`core/serdiv.sv`, same commit). The extracted files are `src/core/be/fu/third_party/cva6_multiplier.sv`, `cva6_multiplier_pkg.sv` and `cva6_serdiv.sv`. They are used under the **Solderpad Hardware License v0.51 (SHL-0.51)**; the original ETH Zurich / University of Bologna and CVA6 copyright headers are retained. Changes for OpenRio are limited to module renaming, removal of the ARIANE/CVA6 configuration-package dependencies, removal of the optional carry-less-multiply branch, and parameterizing the serial-divider handshake.
- **OpenHW Group CVFPU (FPnew)** — the floating-point wrapper `fpu_simple.sv` uses `fpnew_top` from a minimal CVFPU/FPnew subset (`src/core/be/fu/third_party/cvfpu/`, upstream commit `355c388ed0899643d41194aed22d3bd2c09e84b3`). FPnew and the reused PULP `common_cells` subset are SHL-0.51; the T-Head OpenC910 DivSqrt (`ct_vfdsu_*`) and E906 clock cell are Apache License 2.0. The upstream license files are kept in that directory. OpenRio uses the RV64D configuration (`Width=64`, no vectors, NaN-boxing enabled, `THMULTI` div/sqrt) and adapts it to the existing FPU wrapper.

Provenance, exact file hashes and the list of OpenRio changes are in [BE FU third-party README](src/core/be/fu/third_party/README.md) and [CVFPU third-party README](src/core/be/fu/third_party/cvfpu/README.md). The original behavioral execution units remain available in git history under the legacy v1 path `be_rtl_v1/fu/`.

### 6.2 Other third-party components

| Component | Location | Upstream | License / notes |
|---|---|---|---|
| RISC-V ISA tests | `third_party/riscv-tests/` (git submodule) | `https://github.com/riscv-software-src/riscv-tests` | BSD-3-Clause (UC Regents); optional upstream reference, not required by the bundled cosim flow. See [third_party/README.md](third_party/README.md). |

## About RIOS Lab

![RIOS Lab](https://github.com/riosmpw/GreenRio1p0/assets/100336131/a5450a30-c64f-4f84-809d-9e7c4d483ae8)

**Ecosystem Wants to be Free**

By David A. Patterson · Director of RIOS Lab

**RISC-V International Open Source Laboratory** (RIOS Lab) is a Shenzhen-based research facility focused on computer system architecture, supported by the Tsinghua-Berkeley Shenzhen Research Institute. As an Open Source and Nobel Prize Laboratory, RIOS Lab promotes open-source innovation and collaboration. Our philosophy is that the computer architecture ecosystem should be free for all to access and build upon.

In November 2019, RIOS Lab was officially unveiled. Under the leadership of 2017 A.M. Turing Award winner Prof. David A. Patterson and operational support from TBSI,  RIOS Lab will conduct cutting-edge research in RISC-V hardware and software technology. Patterson first proposed the Reduced Instruction Set Computer (RISC), an open and free instruction set architecture enabling a new era of processor innovation through open standard collaboration. Released in 2010, the latest Fifth Generation RISC has gained worldwide attention.
