# Module: OR_FE Core Frontend

## 1. Revision

| Revision | Change Note | Author | Date |
|---|---|---|---|
| V1.0 | Initial version | OR_FE team | 2026/09/29 |
| V1.1 | Rewritten to match the latest architecture | OR_FE team | 2026/12/29 |

## 2. Contents

- [Module: OR\_FE Core Frontend](#module-or_fe-core-frontend)
  - [1. Revision](#1-revision)
  - [2. Contents](#2-contents)
  - [3. Overview](#3-overview)
    - [3.1 Key Features](#31-key-features)
    - [3.2 Key Parameters](#32-key-parameters)
    - [3.3 Abbreviations](#33-abbreviations)
  - [4. Top-Level Block Diagram](#4-top-level-block-diagram)
  - [5. Pipeline Stages](#5-pipeline-stages)
  - [6. Sub-Modules](#6-sub-modules)
    - [6.1 or\_fe\_top](#61-or_fe_top)
    - [6.2 PC Generation and Control](#62-pc-generation-and-control)
    - [6.3 Pipeline Registers](#63-pipeline-registers)
    - [6.4 Address Translation and Instruction Cache](#64-address-translation-and-instruction-cache)
    - [6.5 Branch Prediction, Training and Return Stack](#65-branch-prediction-training-and-return-stack)
    - [6.6 Predecode and Expand](#66-predecode-and-expand)
    - [6.7 Precheck and Redirect Selection](#67-precheck-and-redirect-selection)
    - [6.8 Instruction Buffer](#68-instruction-buffer)

## 3. Overview

OR_FE is the in-order instruction-fetch frontend of the core. It works on one **fetch line of 16 bytes** per fetch and processes it through four pipeline stages before handing instructions to the backend (BE):

- **S0** selects the fetch address and issues the ICache array read;
- **S1** translates the fetch address through the ITLB, compares the ICache tags against the physical tag, and decides whether the line is a hit, an exception, or must wait for a translation walk, a cache-line refill, or an uncacheable IO read;
- **S2** gives the L1BTB prediction for the line, predecodes the eight 2-byte slots (instruction boundaries, control-flow types, direct displacements), expands compressed (RVC) instructions and extracts operand information;
- **S3** computes direct-jump targets, checks and corrects the prediction, selects at most one redirect and one BTB invalidation per line, and atomically hands the surviving instructions to the **in-frontend Instruction Buffer (IB)** and their prediction snapshots to the BPF.

The IB presents up to two instructions per cycle to the BE over per-lane valid/ready. The IB is the only decoupling point between frontend and backend: there is no prefetch buffer in front of the IB, and the whole fetch pipeline holds one line per stage. The frontend holds no architectural state; instructions take effect only after backend commit.

Outside the frontend, and accessed only through request/response interfaces, are the **MMU / page-table walker (PTW)** with its page-walk controller, the **L2 / NoC** memory path for 64-byte ICache line refills, the **IO port** for uncacheable fetch space, the **PMA configuration** and the core sleep controller. The frontend never walks page tables, never talks to L2 directly for data, and never owns any TLB fill policy beyond its own ITLB.

Frontend error correction has three layers: the L1BTB predicts a taken branch in S2, PRECHECK corrects target/direction errors and false hits in S3, and the backend supplies the final redirect. `PC_GEN` arbitrates fetch addresses by priority **BE recover > PRECHECK redirect > L1BTB redirect > boot / sequential fetch**, and the backend's redirect, branch-commit, fence.i and sfence notifications pass through a one-cycle register in `MISC` before taking effect.

### 3.1 Key Features

- Fetches one 16-byte fetch line per cycle, processed as 8 two-byte instruction-start slots; a cache line is 64 bytes, i.e. four fetch lines.
- Four-stage in-order line pipeline S0–S3. Each stage is a single-line register (`DEPTH = 1`) with "replace" behavior: a new line can be allocated in the same cycle the old line is released; backpressure propagates from the IB up to `PC_GEN`.
- RVC instructions are expanded and operand-decoded in the frontend (`INSTR_DATA_EXPAND` in S2); the BE receives the raw encoding, the expanded instruction, the RVC-illegal flag and the 29-bit operand descriptor. A 16-bit halfword at the end of a line followed by the next line's first halfword forms one instruction; the cross-line state is held by `PREDECODE` and stitched into slot 0 of the next line. Illegal or reserved compressed encodings (including Zcb) are flagged and their expansion and operand fields are zeroed.
- Fetch translation is done by a 16-entry fully associative ITLB with 4 KiB, 2 MiB and 1 GiB pages, Sv39 canonical-address check and X / A / U permission checks; PMP (execute) and PMA (access, execute, cacheable) checks are performed on the physical address. A walk-reported fault is stashed in the ITLB and replayed to the matching fetch address.
- VIPT ICache: 64 sets × 4 ways × 64 B = 16 KiB, set index VA[11:6], line offset VA[5:0] (both within the 4 KiB page offset), physical tag PA[55:12]; single-port tag and data arrays; a refill-write cycle or sleep removes the read port.
- Blocking miss handling with one wait resource each: TMQ (1-entry page-walk buffer, one walk in flight), MSHR (1-entry refill tracker, one 64-byte NoC read in flight) and iobuf (1-entry uncacheable-fetch buffer, 8-byte IO beats, one beat in flight). A waiting line holds S1 until its resource returns, then re-reads the ICache array from the saved PC. There is no hit-under-miss and no queuing of extra misses. A line cleared while its request is outstanding keeps the external handshake alive, discards the response, and releases the resource.
- Fetch exceptions (access fault cause 1, page fault cause 12) are carried in-band with the faulting instruction through the normal S2/S3/IB path; the exception entry has raw encoding NOP and its `tval` is the full fetch address. Sources: ITLB check failure (PMA/PMP, non-canonical VA, page permissions), a replayed stashed walk fault, a NoC refill error, and illegal walk responses (reserved level or misaligned superpage PPN).
- L1BTB is the only branch predictor: 256 sets × 4 ways, indexed by PC[11:4] with tag PC[63:12], each way stores valid, tag, 3-bit slot, 3-bit branch type, 2-bit saturating counter and a full 64-bit target. One-level 1R1W SRAM; the fetch lookup in S1 has priority over training; a training or invalidate update is a two-cycle read-modify-write with same-set forwarding. Only conditional branches, indirect jumps and indirect calls are allocated and trained.
- Prediction in S2 is made on the first cycle the line is in S2 only; the earliest predicted-taken branch in slot order (lowest way within a slot) redirects the fetch and truncates the line. Later stall cycles keep that prediction.
- PRECHECK in S3 is purely combinational: it uses computed direct targets, the RAS top and the decoded slots to correct a predicted-taken conditional branch's target, turn a predicted-taken non-branch slot into a not-taken correction, and truncate where needed. The earliest correction in slot order becomes the line's single redirect (via `SLOT_ARB`), issued once on the first S3 cycle, independent of whether the line hands off in that cycle. BTB false hits produce one invalidation request with a per-way way mask and recorded slot; a not-taken false hit invalidates without redirecting.
- BPF (branch prediction FIFO): a main queue of 16 prediction-snapshot entries, a 4-entry hold queue for updates that cannot be presented yet, and a 1-entry pending invalidation. At most one BTB update is proposed per cycle, with priority pending invalidate > hold-queue head > new training. Training is suppressed when the branch missed the L1BTB and was actually not taken, or when a hit conditional branch's counter was already saturated in the actual direction. Only the newest pending invalidation is kept.
- RAS: two 16-entry stacks (committed and speculative). Calls and returns update the committed stack at branch commit (push address = commit PC + instruction length); the speculative stack is updated at S3 handoff with the earliest call/return op inside the truncated line (none, push, pop, pop-then-push). On any kill the speculative stack is restored from the committed stack including the same-cycle commit. Full push overwrites the oldest entry; empty pop is a no-op. There is no separate in-flight queue.
- Atomic S3 handoff: the line moves to the IB and BPF only when S3 is valid and not cleared, the IB is not cleared in that cycle, the IB has at least k free entries and the BPF at least b free slots. If k = 0 the handoff only releases the line.
- IB: 16 entries of {instruction payload, exception payload}; presents lane 0 (oldest) and lane 1, with the BE accepting only a contiguous valid-and-ready prefix from lane 0. At most one lane owns the exception; the lane after an exception entry is never presented. `fe_be_instr_vld[2]`, `fe_be_instr_pld_t[2]` (225 bits per lane), `fe_be_instr_excp` (69 bits) and `fe_ready[2]` are the BE-side interface.
- Redirect and flush control: a BE redirect (registered one cycle in `MISC`) clears S3, S2 and S1, clears the BPF main queue, restores the RAS and clears the ITLB fault stash; a PRECHECK redirect clears S2 and S1; an L1BTB redirect clears S1 only; `global_flush_late` clears the IB (and blocks S3 handoff) in the same cycle; sleep clears S1–S3 and the IB. Cleared lines that still have an outstanding TMQ/MSHR/iobuf transaction drain it without refilling.
- `MISC` registers the BE redirect (+ target PC), the branch-commit payload, `be_fence_i`, `be_sfence` and the CSR fetch context (`csr_priv`, `csr_vm_en`, PMP entries). `fence.i` and `sfence` are honoured only together with a same-cycle BE redirect. `sleep_req` (WFI) enters a sleep state that emits a one-cycle `sleep_flush`; only a BE redirect wakes the fetch.
- 39-bit virtual addresses in Sv39 (Bare mode also supported); physical address width 56 bits; fetch addresses, targets and pipeline PCs are all full 64 bits (PC arithmetic modulo 2^64, signed branch displacement sign-extended to 64 bits).
- `fe_idle` reports that the three pipeline registers, the IB, TMQ, MSHR, iobuf, BPF (main queue, hold queue, pending invalidate) and L1BTB pending update are all unoccupied; the core uses it to gate clocks in WFI.

### 3.2 Key Parameters

| Parameter | Value | Description |
|---|---:|---|
| `FETCH_BYTES` | 16 | Bytes per fetch line (8 two-byte slots) |
| `IC_LINE_BYTES` | 64 | ICache line size, four fetch lines per cache line |
| `IC_SETS` / `IC_WAYS` | 64 / 4 | ICache sets / ways (VIPT; set index VA[11:6], offset VA[5:0]) |
| `ITLB_NUM` | 16 | ITLB entries, fully associative |
| `TMQ` / `PTW_INFLIGHT` | 1 | Page-walk request entries / walks in flight |
| `N_PMP` | 16 | PMP entries (86 decoded bits each) |
| `N_PMA` | 8 | PMA segments (92 bits each) |
| `MSHR_ENTRIES` / `NOC_INFLIGHT` | 1 / 1 | Refill trackers / in-flight NoC line reads |
| `IO_INFLIGHT` | 1 | In-flight IO read beat (`iobuf` 1 entry, 8 B per beat) |
| `BTB_SETS` / `BTB_WAYS` | 256 / 4 | L1BTB sets (index PC[11:4]) / ways |
| `CTR_W` | 2 | L1BTB direction counter width (taken when counter ≥ 2) |
| `BTB entry` | 125 bits | valid 1 + tag 52 + slot 3 + type 3 + counter 2 + target 64 |
| `BPF_DEPTH` / `BPF_HOLD_DEPTH` | 16 / 4 | BPF main-queue / hold-queue entries; plus 1 pending invalidation |
| `RAS_DEPTH` | 16 | Committed and speculative stack depth (each) |
| `IB_DEPTH` | 16 | Instruction Buffer entries |
| `ISSUE_NUM` | 2 | Lanes presented to the BE per cycle |
| `XLEN` / `PC_W` / `PA_W` | 64 / 64 / 56 | Integer / PC width, physical address width |
| `VPN_W` / `PPN_W` | 27 / 44 | Sv39 VPN[38:12], PPN |
| `EXCP_W` / `BRT_W` | 4 / 3 | Fetch exception cause width (`EXC_IAF` = 1, `EXC_IPF` = 12) / branch-type width |
| `FE payload` | 225 b / lane | Plus shared 69-bit exception sideband (`valid`, `cause[3:0]`, `tval[63:0]`) |

### 3.3 Abbreviations

| Term | Meaning |
|---|---|
| BE | Backend of the core, consumer of the frontend IB interface |
| BPF | Branch Prediction FIFO: prediction-snapshot queue and training/invalidation staging |
| BTB | Branch Target Buffer (the L1BTB) |
| CSR | Control and Status Register (here the fetch context: privilege, translation enable, PMP) |
| FE | Frontend |
| IB | Instruction Buffer (16 entries, inside the frontend) |
| ICache | Instruction Cache (L1I) |
| IO | Uncacheable IO address space, accessed through the core IO port |
| ITLB | Instruction Translation Lookaside Buffer |
| MSHR | Miss Status Holding Register (1-entry ICache refill tracker) |
| NoC | Network-on-Chip; here the tagged L2 request/response path used for line refills |
| PA / VA | Physical / Virtual Address |
| PMA / PMP | Physical Memory Attributes / Physical Memory Protection |
| PTW | Page Table Walker (shared core MMU; its walk controller is outside the frontend) |
| RAS | Return Address Stack (committed and speculative stacks) |
| RVC | RISC-V Compressed 16-bit instructions |
| Sv39 | RISC-V 39-bit virtual memory scheme |
| TMQ | Translation Miss Queue: 1-entry page-walk request buffer |
| VIPT | Virtually Indexed, Physically Tagged |
| Zcb | Compressed "simple code-size reduction" extension (legality checked in the frontend) |

## 4. Top-Level Block Diagram

![OR_FE top-level block diagram](OR_FE_ARCHITECTURE_VIEW.svg)

## 5. Pipeline Stages

| Stage | Name | Main Function | Owning Modules |
|---|---|---|---|
| S0 | PC generation / array read | Selects the fetch address by priority BE recover > PRECHECK redirect > L1BTB redirect > boot / sequential; when the pipeline can accept a line and the ICache can read, issues the ICache set read and allocates the S0–S1 register in the same cycle; advances to the next line base only when the transfer fires; sleep pauses valid requests | `PC_GEN`, `pip0_ctrl` (→ [6.2](#62-pc-generation-and-control)) |
| S1 | Lookup, translation and wait | Holds one line with status `{waiting, retry, ready, error}`. In LOOKUP: ITLB lookup/check, ICache tag compare, L1BTB read request when S2 can accept. On hit or fetch exception: transfer to S2. On miss: allocate TMQ (ITLB miss), MSHR (cacheable tag miss) or iobuf (uncacheable); WAIT until the resource returns; RETRY re-reads the ICache array from the saved PC; READY passes uncacheable data or a read error to S2 | `S0-S1_pipeline_reg` (`u_s1_reg`), `ITLB` (with `TMQ`), `ICache` (with `TAG_COMPARE`, `MSHR`, `iobuf`), `pip1_ctrl` (→ [6.3](#63-pipeline-registers), [6.4](#64-address-translation-and-instruction-cache)) |
| S2 | Predict / predecode / expand | L1BTB evaluates the per-way snapshot and on the first S2 cycle redirects if the prediction is taken; `PREDECODE` computes slot starts, types, immediates, n and m (and cross-line state); `INSTR_DATA_EXPAND` expands RVC and extracts operand information for every slot; the whole result transfers to S3 when the S2–S3 register is free or released | `S1-S2_pipeline_reg` (`u_s2_reg`), `L1BTB`, `PREDECODE`, `INSTR_DATA_EXPAND`, `pip2_ctrl` (→ [6.5](#65-branch-prediction-training-and-return-stack), [6.6](#66-predecode-and-expand)) |
| S3 | Precheck and handoff | `DIRECT_JUMP` computes direct targets; `PRECHECK` (with `SLOT_ARB`) checks the prediction slot by slot, forms one redirect candidate, one BTB false-hit invalidation, the truncated instruction candidates and the line's RAS operation; `pip3_ctrl` atomically hands k instructions to the IB and b branch candidates to the BPF when free space allows, else the line stalls in S3 | `S2-S3_pipeline_reg` (`u_s3_reg`), `DIRECT_JUMP`, `PRECHECK` (with `SLOT_ARB`), `RAS`, `pip3_ctrl` (→ [6.7](#67-precheck-and-redirect-selection), [6.8](#68-instruction-buffer)) |
| IB | Instruction handoff to BE | Holds up to 16 instructions with their exception sideband; each cycle presents up to two entries starting at the head and releases the contiguous `valid && ready` prefix accepted by the BE; clears on `global_flush_late` or sleep flush | `IB`, `pip3_ctrl` (→ [6.8](#68-instruction-buffer)) |

**Inter-stage channels.** A line moves through `s0_transfer` (PC + ICache read request + allocate S0–S1 register), `s1_transfer` (fetch line `{pc, data[127:0], excp_vld, cause}` + allocate S1–S2 register), `s2_transfer` (S3 line `{pc, excp, cause, decoded, expanded, prediction}` + allocate S2–S3 register) and the atomic `s3_accept` (release S3, allocate IB entries and BPF entries). Each of the first three requires the downstream register to be empty or released in the same cycle; a redirect or flush clears the affected stage registers, and a stage that is killed releases its line. There is no transaction tag.

**Backpressure.** When the BE does not accept, the IB fills and `ib_free` falls; if `ib_free < k` or `bpf_free < b` the S3 handoff does not fire, S3 holds its line, the S2–S3 register is blocked, and so on up to S0. The L1BTB read port and the ICache read port are the other stall sources: a refill-write cycle removes `cache_read_ready`, which blocks both S0 allocation and S1 retry.

**Redirects and flushes.** `FLUSH_CONTROL` maps clear events to `kill_s3`, `kill_s2`, `kill_s1` and `clear_ib` combinationally: BE recover (registered) or sleep flush clears S3 and cascades to S2 and S1; a PRECHECK redirect clears S2 and S1 and clears the cross-line state; an L1BTB redirect clears S1 only; `global_flush_late` clears the IB only and blocks handoff in the same cycle. The redirecting stage is never cleared by its own redirect in that cycle. The S2 L1BTB redirect and the S3 PRECHECK redirect each fire once per line (first cycle only, independent of downstream ready).

**Replay.** After an ITLB miss or a cacheable miss, the line stays in S1 in WAIT; when the walk fill or the refill arrives the status goes to RETRY, and on the next cycle with a usable ICache read port `retry_read` re-reads the array with the saved PC (the filled ITLB entry / line tag now hits). An uncacheable fetch collects IO beats in `iobuf` until the line is complete and moves to READY. If the line was cleared while waiting, the external request completes and is discarded, and no replay is issued.

## 6. Sub-Modules

Each sub-module lists its responsibility, the state it holds, and its main upstream/downstream. Terms: rv64imafdc_zcb_zifencei_zicsr is the compressed/extension profile used for expansion and legality checks.

### 6.1 or_fe_top

**`OR_FE_top`**

- Responsibility: frontend integration layer. Instantiates and wires the 20 sub-modules (three pipeline registers, four ownership-transfer controllers, PC generation, control/flush, ITLB/TMQ, ICache/TAG_COMPARE/MSHR/iobuf, L1BTB/BPF/RAS, predecode/expand, direct-jump/precheck/slot-arb, IB); converts external signals (BE, MMU/PTW, NoC, IO, PMA, CSR) to internal events; produces `fe_idle` as the conjunction of all idle indicators (three pipeline registers not busy, IB free = 16, TMQ, MSHR, iobuf, BPF, L1BTB pending update idle). No FSM or state of its own.
- External boundary: BE instruction interface (`fe_be_instr_vld[2]`, `fe_be_instr_pld_t[2]`, `fe_be_instr_excp`, `fe_ready[2]`); BE control (`be_redirect` + `be_redirect_pc`, `global_flush_late`, `be_fence_i`, `be_sfence`, `sleep_req`, `be_commit_br` + payload); CSR context (`csr_priv[1:0]`, `csr_vm_en`, `pmp_entries` 16×86 bits); PTW (`ptw_req_vld/ready`, `ptw_req_vpn[26:0]`, `ptw_resp` + `ppn`, `lvl`, `x`, `u`, `a`, `pbmt` (reserved), `fault`, `cause`); NoC (`l2_req_vld/ready`, `l2_req_id` fixed 0, `l2_req_pa_line[49:0]`, `l2_resp`, `l2_resp_id`, `l2_resp_data[511:0]`, `l2_resp_err`); IO (`io_req_vld/rdy`, `io_req_pa[55:0]`, `io_resp_vld`, `io_resp_rdata[63:0]`); `pma` (8×92 bits); `clk`, `rst_n`, `boot_pc`, `fe_idle`.
- Parameter: `BPF_DEPTH` (default 16).

### 6.2 PC Generation and Control

**`PC_GEN`**

- Responsibility: S0 fetch-address generation. Holds the pending fetch address and selects it by priority BE recover > PRECHECK check redirect > L1BTB redirect > boot PC (first cycle after reset) > sequential PC. When the transfer to S1 is not accepted it keeps the selected address; on `s0_transfer` it advances to the next line base in the same cycle. Emits `fetch_valid = rst_n && !sleep_ongoing`; while the fetch is asleep no request is valid.
- State: `boot_q` (reset 1), `seq_q` (64 bits, reset 0).
- Upstream/downstream: `MISC` (recover, sleep), `FLUSH_CONTROL`/`PRECHECK`/`L1BTB` (redirects), `pip0_ctrl` (s0_transfer) → `fetch_pc` to `pip0_ctrl` and the ICache array read.

**`MISC`**

- Responsibility: the registered boundary to the backend and the CSR context plane. Samples at the rising edge and outputs next cycle: the BE redirect (with its 64-bit target), the branch-commit payload (pc, target, taken, type, is_rvc, is_call, is_ret), `be_fence_i` and `be_sfence` (each only together with a same-cycle BE redirect), and the CSR fetch context. Hence every BE-side event takes effect one cycle after the BE issues it. `sleep_req` enters the sleep state when there is no BE redirect in that cycle; the next cycle emits a one-cycle `sleep_flush`; staying asleep does not re-trigger it; a BE redirect wakes the fetch and the same-cycle `sleep_req` yields to the redirect. A commit and a recover can be valid in the same cycle.
- State: redirect/commit/target registers, fence_i/sfence flags, sampled fetch context (`priv` resets to M, `vm_en` and PMP entries to 0), `sleep_q`, `sleep_pulse_q`. FSM: AWAKE ↔ ASLEEP.
- Upstream/downstream: BE and CSR → `MISC` → `PC_GEN` (recover target), `FLUSH_CONTROL` (recover, sleep_flush), `ITLB` (sfence, context), `ICache` (fence_i), `L1BTB` (fence_i), `BPF` (commit, fence_i), `RAS` (commit).

**`FLUSH_CONTROL`**

- Responsibility: purely combinational mapping of clear events to per-cycle clear reasons: `kill_s3` (BE recover or sleep flush) → clear S3 and cascade `kill_s2` and `kill_s1`; `check_redirect` adds clear S2 and cascade S1; `btb_redirect` adds clear S1 only; `clear_ib` from `global_flush_late` or sleep flush clears the IB. Multiple reasons combine by union.
- State: none.
- Upstream/downstream: `MISC` (recover, sleep_flush), `global_flush_late`, `PRECHECK` (check_redirect), `L1BTB` (btb_redirect) → pipeline registers via `pip1/2/3_ctrl`, `BPF` (main-queue clear), `ITLB` (fault-stash clear), `RAS` (restore), `ICache`/`TMQ`/`MSHR`/`iobuf` kill paths, `IB` (clear).

**`pip0_ctrl`**

- Responsibility: S0→S1 ownership transfer. Fires `s0_transfer` when `PC_GEN` has a valid request, the S0–S1 register is empty or being released in this cycle, and the ICache can accept a read this cycle (`cache_read_ready`). Same cycle: allocate the S0–S1 register and issue the ICache read. Pure combinational.
- Upstream/downstream: `PC_GEN` (`fetch_pc`, `fetch_valid`), `pip1_ctrl` (`release_s1`), `S0-S1_pipeline_reg` (`s1_busy`), `ICache` (`cache_read_ready`) → allocate S0–S1 register, ICache array read.

**`pip1_ctrl`**

- Responsibility: S1 lookup / wait / retry and S1→S2 transfer. While the line is in LOOKUP: `access_itlb`; `btb_fetch_grant = s1_lookup && s2_ready`; `s1_transfer` when a deliverable result exists (translation done and either a fault or a cacheable tag hit, or a ready IO/error result) and `s2_ready = !s2_busy || release_s2`. Resource allocation when not ready: ITLB miss & TMQ idle → `alloc_tmq`; translation hit without fault, cacheable, tag miss & MSHR idle → `alloc_mshr`; translation hit without fault, uncacheable & iobuf idle → `alloc_io`; then `begin_wait`. `finish_retry` on `tmq_done` or a successful `mshr_done`; `finish_ready` on `io_done` or a failed `mshr_done` (error flag). `retry_read` when in RETRY and `cache_read_ready`; `release_s1` on `kill_s1` or `s1_transfer`. Pure combinational.
- Upstream/downstream: S1 status/PC/line, ITLB/ICache results and done pulses, `pip2_ctrl` (`release_s2`), `kill_s1` → `S0-S1_pipeline_reg`, `S1-S2_pipeline_reg`, ICache/ITLB/TMQ/MSHR/iobuf allocate and read events.

**`pip2_ctrl`**

- Responsibility: S2→S3 transfer. Fires `s2_transfer` when S2 is busy, not cleared, and the S2–S3 register is empty or released; releases S2 on clear or transfer. Pure combinational.
- Upstream/downstream: `S1-S2_pipeline_reg` (line, status), `S0-S1_pipeline_reg`, `pip3_ctrl` (`release_s3`), `kill_s2` → `S2-S3_pipeline_reg`.

**`pip3_ctrl`**

- Responsibility: atomic S3 handoff. `s3_accept` fires when S3 is busy and not cleared, the IB is not cleared in this cycle, `ib_free ≥ k` (instruction candidates) and `bpf_free ≥ b` (branch candidates); then `push_ib` (if k > 0) and `push_bpf` (if b > 0). With k = 0, b = 0 the handoff only releases the line. Frees are based on the beginning-of-cycle free counts, no borrowing from a same-cycle dequeue. Pure combinational; parameter `BPF_DEPTH`.
- Upstream/downstream: `S2-S3_pipeline_reg` (line, candidates, k, b), `IB` (`ib_free`), `BPF` (`bpf_free`), `kill_s3`, `clear_ib` → `IB` push, `BPF` push, `S2-S3_pipeline_reg` release.

### 6.3 Pipeline Registers

**`S0-S1_pipeline_reg`** (RTL module `S0_S1_pipeline_reg`, instance `u_s1_reg`)

- Responsibility: holds the line in S1 — valid, fetch PC, and the status bits `{waiting, retry, ready, error}`; supports replace (new line written in the same cycle the old one is released; release alone only clears occupancy).
- State: valid, PC, status. Status meanings: LOOKUP (held, not waiting/retry/ready), WAIT (a resource request is allocated and outstanding), RETRY (usable ICache read cycle awaited), READY (IO data or a fetch exception available for handoff).
- Upstream/downstream: `s0_transfer`, `retry_read`, `release_s1`, `begin_wait`, `finish_retry`, `finish_ready` → S1 statics (`s1_busy`, `s1_pc`, status) to `pip1_ctrl` and the S1 logic.

**`S1-S2_pipeline_reg`** (RTL module `S1_S2_pipeline_reg`, instance `u_s2_reg`)

- Responsibility: holds the line in S2 — `{pc, data[127:0], excp_vld, excp_cause}` — with a first-cycle marker; replace behavior.
- State: valid, fetch line, first flag.
- Upstream/downstream: `s1_transfer`, `release_s2` → S2 statics to `pip2_ctrl`, `L1BTB`, `PREDECODE`, `INSTR_DATA_EXPAND`.

**`S2-S3_pipeline_reg`** (RTL module `S2_S3_pipeline_reg`, instance `u_s3_reg`)

- Responsibility: holds the line in S3 — `{pc, excp, cause, decoded, expanded, prediction}` — with a first-cycle marker; replace behavior.
- State: valid, S3 line (predecode result, expand result, per-way prediction snapshot), first flag.
- Upstream/downstream: `s2_transfer`, `release_s3` → S3 statics to `pip3_ctrl`, `DIRECT_JUMP`, `PRECHECK`, `RAS`.

### 6.4 Address Translation and Instruction Cache

**`ITLB`**

- Responsibility: 16-entry fully associative instruction TLB and fetch-permission check in S1. In-cycle lookup of the current fetch address against the stored VPNs (compare width depends on the stored page level: 27 / 18 / 9 bits for 4 KiB / 2 MiB / 1 GiB; lowest matching index wins). Sv39: the address must be canonical (PC[63:39] equal to the sign extension of PC[38]); non-canonical → page fault (12). Bare: PC[63:56] must be zero, otherwise access fault (1). On a translation hit: check X, A and U (U-mode only user pages, S-mode only non-user pages); mismatch → page fault (12). PMP check on the final physical address (lowest-numbered matching entry must allow execute, or M-mode with lock = 0); PMA check must allow access and execute. PMP/PMA failure → access fault (1). A result that is not a clean hit is never written into the table.
  - Fill: a successful MMU walk response with valid translation writes the entry selected by the round-robin replacement pointer (not empty-first; the pointer advances only on a real write). `sfence` invalidates all entries in the same cycle.
  - Fault stash: a walk-reported fault is recorded as `{vpn, cause}` and returned by the lookup when the fetch VPN matches; it is cleared by a new TMQ allocation, a BE redirect (kill_s3), entering sleep, or `sfence` (clear wins over a same-cycle stash).
- State: `valid_q[15:0]`, `replace_q[3:0]`, 16 entries `{vpn, ppn, page level, x, u, a}`, `fault_valid_q` + `fault_q{vpn, cause}`.
- Upstream/downstream: `pip1_ctrl` (`access_itlb`), `TMQ` (fill, stash, done), `ptw_resp` via TMQ, `MISC` (sfence, vm, priv, PMP), `pma`, `s1_pc` → `translation{hit, pa, cacheable, fault, cause}` to `ICache`/`pip1_ctrl`/`TAG_COMPARE`; `tmq_idle`, `ptw_req_vld/vpn`.

**`TMQ`**

- Responsibility: 1-entry page-walk request buffer. On allocation it saves the VPN, clears the previous killed flag and requests the MMU when the walk handshake accepts; on the MMU response it either issues the ITLB fill (valid translation), a fault-stash request (failed walk: MMU fault cause, reserved page level or misaligned superpage PPN → page fault cause 12), or suppresses the stash (if a BE redirect, sleep entry or sfence happened earlier or in the same cycle). A normal line clear marks the request killed; `sfence` also marks it sfenced; a killed or sfenced request still completes the handshake and drains the response but produces no fill, stash or done. `tmq_done` is a same-cycle pulse for a still-valid, non-cleared line. FSM EMPTY → REQUEST → RESPONSE → EMPTY.
- State: FSM phase, `vpn_q`, `killed_q`, `suppress_q`, `sfenced_q`.
- Upstream/downstream: `pip1_ctrl` (`alloc_tmq`), MMU (`ptw_req_*`, `ptw_resp`), `ITLB` → `fill_tlb`, `stash_fault`, `tmq_done`, `tmq_idle`, `ptw_req_vld/vpn`.

**`ICache`**

- Responsibility: VIPT instruction cache (64 sets × 4 ways × 64 B) plus the S0/S1 fetch-line read and wait logic. The array read uses the virtual set index, and returns per-way valid bits, tags and data snapshot. In S1 a valid lookup either yields the 16-byte fetch line selected by the hit way and the S1 line offset, or a fetch exception, or an already-ready result (IO data / read error). A refill install writes the tag, the full 64-byte line and the valid bit; the array read port is unavailable in that cycle. The replacement way is the lowest-numbered invalid way, otherwise round-robin `victim_q`; the pointer advances only when a line is allocated into a full set (canceled or failed refills do not roll it back). Asynchronous reset clears the arrays and read snapshots; `fence.i` invalidates all lines in the same cycle and forces the same-cycle read snapshot to all-invalid; entering sleep clears the snapshot. Instantiates `TAG_COMPARE`, `MSHR`, `iobuf`.
- State: tag/data arrays (64×4), per-way valid bits, `victim_q[64]` (2 bits each), per-read tag/data snapshot (4 ways) and `snapshot_valid[3:0]`.
- Upstream/downstream: `pip0_ctrl` (`s0_transfer`), `pip1_ctrl` (`retry_read`, `s1_lookup`, `s1_pc`, `s1_status`), `ITLB` (`translation`), `MSHR` (`refill`), `iobuf` (`io_data`, `io_done`), `MISC` (`fence_i`), `kill_s1`, `noc_accept`, `io_accept`, sleep → `line_valid`, `s1_result{pc, data, excp, cause}`, `miss_location`, `cache_read_ready`, `alloc_mshr`, `alloc_io`, `mshr_done`, `io_done`.

**`TAG_COMPARE`**

- Responsibility: purely combinational S1 tag compare. Each way compares the valid snapshot tag (44 bits) with `translation.pa[55:12]`; `tag_hit` = any valid way matches; `hit_way` = lowest matching way (3 when none).
- State: none.
- Upstream/downstream: `ICache` snapshot tags/valid + ITLB physical tag → `tag_hit`, `hit_way` to `pip1_ctrl` / `ICache`.

**`MSHR`**

- Responsibility: 1-entry refill tracker for a cacheable ICache miss. On allocation records the physical line address (PA[55:6], 50 bits), set and way, then requests one 64-byte NoC line read. The request is held until the NoC handshake accepts it and the response with matching ID returns. A non-killed, non-fence.i response with `err = 0` produces `refill` (set, way, physical tag, 512-bit data) for the ICache and `mshr_done` in the same cycle; an error response produces `mshr_done` with the error flag and no refill. A line clear marks the request killed; `fence.i` kills it; a killed request drains the response without refill/done. A normal clear in the same cycle as a successful response still refills but suppresses done. FSM EMPTY → REQUEST → RESPONSE → EMPTY.
- State: FSM phase, `req_q{line_addr, set, way}`, `killed_q`.
- Upstream/downstream: `pip1_ctrl` (`alloc_mshr`, `miss_location`), `ICache`, NoC (`l2_req_*`, `l2_resp*`) → `refill`, `mshr_done{error}`, `mshr_idle`, `l2_req_vld`, `l2_req_pa_line`.

**`iobuf`**

- Responsibility: 1-entry uncacheable-fetch buffer. Each IO read is an 8-byte beat; a fetch line starting at an aligned 8-byte offset takes two beats, starting in the second half takes one. Only one beat is in flight; un-killed responses are assembled into the 16-byte data word, and the final beat produces `io_done` while the data is held until S1 handoff or a clear. There is no beat read-failure path. A clear stops un-issued later beats; already issued or accepted beats drain and then release without data or done. FSM EMPTY → REQUEST → RESPONSE → (NEXT) → COMPLETE → EMPTY.
- State: FSM phase, `beat_q`, `presented_q`, `killed_q`, `base_q[55:0]`, `data_q[127:0]`.
- Upstream/downstream: `pip1_ctrl` (`alloc_io` with PA), IO (`io_req_vld/rdy`, `io_resp_vld`, `io_resp_rdata`), `ICache` (`s1_transfer`, `kill_s1`) → `io_req_vld/io_req_pa`, `io_done`, `io_data`, `io_idle`.

### 6.5 Branch Prediction, Training and Return Stack

**`L1BTB`**

- Responsibility: the only branch predictor and BTB. 256 sets × 4 ways of 125-bit entries `{valid, tag[51:0], slot[2:0], type[2:0], counter[1:0], target[63:0]}`; index PC[11:4], tag PC[63:12], target a full 64-bit PC. One-level 1R1W SRAM.
  - Read: the S1 fetch lookup requests a read when `s1_lookup && s2_ready` (`btb_fetch_grant`); the read port otherwise serves training/invalidation. On `s1_transfer` the set snapshot is saved for S2. In S2, per-way hit = valid, full tag equal, and stored slot not earlier than the line's fetch slot (PC[3:1]); predicted taken = indirect jump / indirect call hits, or a conditional-branch hit with counter ≥ 0x2; the chosen way is the earliest slot, lowest way on ties. Redirect fires on the first S2 cycle when the line is not cleared and the prediction is taken, once per line; a fetch-exception line still predicts.
  - Update: accepted on `update_accept = update_valid && update_ready`, where `update_ready = !btb_fetch_grant && !(pending_q && same set as the new request)`. It is a two-cycle read-modify-write: accept latches the request and reads `old_q`, the next cycle decides: training hit (valid, tag and slot match) updates the 2-bit saturating counter (taken saturates at 3, not-taken at 0), writing only if the counter or the taken target changed; a miss allocates only for a trainable type (conditional branch, indirect jump, indirect call) that was actually taken, into the lowest-numbered invalid way or the round-robin replacement way, with the counter starting at weakly taken (2); invalidation clears only the valid bits of ways whose mask is set and whose recorded tag/slot match. A same-set fetch read gets forwarded the written value; `fence.i` clears all valid bits, cancels a pending update, but still advances the replacement pointer.
- State: `table_q[256][4]`, `pending_q`/`pending_valid_q`, `update_q`, `old_q[4]`, `replace_q[256]`, `s2_ways_q[4]`, snapshot.
- Upstream/downstream: `pip1_ctrl` (`btb_fetch_grant`, `s1_pc`), `S1-S2_pipeline_reg` (`s2_line`, `s2_busy`, `s2_first`), `BPF` (`update_valid/update_packet`), `MISC` (`fence_i`, sleep_flush), `kill_s2` → `prediction{taken, slot, target, hit[4], slots[4], ctr[4]}`, `btb_redirect`, `update_accept`, `btb_idle`.

**`BPF`**

- Responsibility: prediction-snapshot queue and training/invalidation staging. Main queue (16 entries `{hit, ctr, target_fixed, is_cross}`): on `push_bpf` the valid branch candidates are written in slot order (up to 8 per cycle); on a committed branch (`commit`, types conditional branch / indirect jump / indirect call, not a pop hint) the head entry is popped and paired with the commit; a cross-line entry shifts the training PC to slot 0 of the next line. Training is emitted as an L1BTB training update (`{pc, taken, target, type}`) unless suppressed: L1BTB missed and the branch was actually not taken, or a hit conditional branch was already saturated in the actual direction (taken and counter = 3, or not-taken and counter = 0). Invalidation requests from PRECHECK allocate the 1-entry pending invalidate `{pc, way_mask, way_slots[4]}`, keeping only the newest at the end of the cycle. At most one update is proposed per cycle: pending invalidate first, else the hold-queue head, else a newly generated training update; an update that cannot be presented goes into the 4-entry hold queue (a same-cycle freed head can make room); if the hold queue is full and its head is not accepted, the new training is dropped. A BE redirect or entering sleep clears the main queue (a same-cycle commit still sees the beginning-of-cycle head); the hold queue and pending invalidate are handled normally. `fence.i` clears the main queue, hold queue and pending invalidate.
- State: main queue (head/tail/count), hold queue (`hhead_q`, `htail_q`, `hcount_q`, 4 entries), `inv_q` + `inv_data`.
- Upstream/downstream: `pip3_ctrl` (`push_bpf`), `MISC` (`commit`, `fence_i`), `PRECHECK` (`invalidate_prediction`), `L1BTB` (`update_accept`), clear/kill → `bpf_free`, `bpf_idle`, `update_valid/update_packet`.
- Note: `commit` may pair with the same-cycle head while a kill clears the rest; a target-corrected entry (`fixed`) always trains.

**`RAS`**

- Responsibility: return-address prediction with two 16-entry stacks (committed and speculative; 4-bit top pointers, 5-bit counts).
  - Commit: call-only pushes, ret-only pops, call+ret pops then pushes; the push address is `commit PC + instruction length` (2 for RVC, 4 otherwise). Full push overwrites the oldest entry, empty pop changes nothing.
  - S3: the speculative stack top is the return candidate when non-empty (`ras_valid`, `ras_top`). On `s3_accept` the line's single stack op (`ras_op`: none / push / pop / pop-then-push, decided by PRECHECK from the earliest call/return in the truncated line) updates the speculative stack with `ras_addr`; pop-then-push on an empty stack still pushes.
  - Kill: on `kill_s3` (BE redirect or sleep flush) the speculative stack is restored from the committed stack after the same-cycle commit update; the restore outranks a same-cycle speculative operation.
- State: committed stack and speculative stack (16 × 64 bits, top, count).
- Upstream/downstream: `MISC` (`commit`), `FLUSH_CONTROL` (`kill_s3`), `pip3_ctrl` (`s3_accept`), `PRECHECK` (`candidates.ras_op`, `ras_addr`) → `ras_valid`, `ras_top` to `PRECHECK`.

### 6.6 Predecode and Expand

**`PREDECODE`**

- Responsibility: S2 instruction-boundary and control-flow classification of the 8 slots. Starting at the fetch slot (slot 0 when cross-line state applies), it marks slot starts, instruction length (RVC/32-bit), control-flow type (1 conditional branch, 2 JAL/direct jump, 3 direct call, 4 return, 5 indirect jump, 6 pop-then-push, 7 indirect call) and direct displacement (21-bit signed), and counts `n` = complete instructions and `m` = trainable branches (conditional branches, indirect jumps, indirect calls), each 0–8. JAL/JALR are classified call/ret via link registers and pop/push hints; reserved or illegal compressed encodings and incomplete instructions are treated as non-branch. A 32-bit instruction whose first halfword is slot 7 is `tail_incomplete` and not counted in n. On `s2_transfer`, if the line ends with an incomplete 32-bit instruction and has no predicted-taken branch and no fetch exception, the first halfword and the next-line PC are saved as cross-line state; a fetch-exception line yields n = 1, m = 0. `kill_s2` cancels the cross-line eligibility.
- State: `cross_q`, `next_line_q[63:0]`, `half_q[15:0]`.
- Upstream/downstream: `S1-S2_pipeline_reg` (`s2_line`, `s2_transfer`), `L1BTB` (`prediction`), `INSTR_DATA_EXPAND` (`expanded`), `kill_s2` → `decoded{start[8], type[8], imm[8], is_cross, tail_incomplete, n, m}`, `cross_valid`, `cross_half`.

**`INSTR_DATA_EXPAND`**

- Responsibility: purely combinational S2 expansion and operand extraction for all 8 slots in parallel. For slot 0 with cross-line eligibility it concatenates the saved first halfword with the current line's first halfword; other slots take the 32-bit window at their byte offset. The raw encoding is kept (RVC raw halfword zero-extended to 32 bits); `rvc_ill` flags illegal or reserved compressed encodings (RV64 C plus Zcb; architectural HINTs are legal); `inst` is the 32-bit expanded instruction (zero when illegal); `opnd` carries `rs1/rs2/rs3/rd` indices, use bits, FP-register flags and `is_fp_opcode` for the expanded word, zeroed when illegal. No state.
- Upstream/downstream: `S1-S2_pipeline_reg` (`s2_line`), `PREDECODE` (`cross_valid`, `cross_half`) → `expanded{raw[8], inst[8], is_rvc[8], rvc_ill[8], opnd[8]}` to `PREDECODE`/`PRECHECK` and the S2–S3 register.

### 6.7 Precheck and Redirect Selection

**`DIRECT_JUMP`**

- Responsibility: purely combinational S3 target computation. For every slot: `direct_target[s] = (slot_pc[s] + sign_extend64(imm[s])) mod 2^64`, covering direct jumps, direct calls and conditional branches. No state.
- Upstream/downstream: `S2-S3_pipeline_reg` (`slot_pc`, `decoded.imm`) → `direct_target[8]` to `PRECHECK`.

**`PRECHECK`**

- Responsibility: S3 prediction check, redirect, BTB-invalidate request and IB/BPF candidate generation. A fetch-exception line skips control-flow correction.
  - Truncation point: a predicted-taken line is checked up to the predicted slot; otherwise the whole line. Redirect candidates per slot: a predicted-taken conditional branch whose predicted target differs from `direct_target` (correct the target, keep taken, mark target corrected); a predicted-taken slot that decodes as a non-branch (BTB false hit: correction to not-taken, target = next sequential instruction, or the slot's own PC when it is an incomplete instruction at line end, or the next halfword for a mid-halfword slot); a return or pop-then-push uses the RAS top only when valid. Unpredicted conditional branches, unpredicted indirect jumps and returns without a RAS top produce no local redirect. `SLOT_ARB` selects the lowest candidate slot; the selected target is the redirect PC. If there is no candidate, the predicted-taken position (or line end) bounds the line.
  - BTB invalidation: each predicted-hit way whose recorded slot lies within the truncation range and decodes as a non-branch is set in the way mask; a non-empty mask on the first S3 cycle emits one invalidation request (`pc = line PC`, way mask, per-way recorded slots). Both redirect and invalidate fire only once per line, on the first S3 cycle, independent of handoff.
  - Candidates: `mask[s]` = slot s is within the truncation range, starts a complete instruction, and (for slot 7) is not the line-end incomplete instruction; `k` = number of valid instruction candidates; `branch_mask` = candidates that are conditional branches, indirect jumps or indirect calls; `b` = their count (k = 0 → b = 0). Each instruction candidate carries PC, raw encoding, compressed/expanded/illegal flags, operand descriptor and prediction info (taken only on the last surviving instruction; target = the line's redirect target or the BTB target). Each branch candidate records hit way counter, cross-line flag and target-corrected (`fixed`) flag. The earliest call/return slot decides the line's `ras_op` (1 push, 2 pop, 3 pop-then-push) and `ras_addr`. A fetch-exception line produces exactly one exception candidate (k = 1, b = 0): `pc = slot_pc[0]` (line base − 2 when slot 0 carries the previous line's halfword, else the fetch PC), `tval = line fetch address`, raw encoding NOP, no redirect/invalidation/stack op.
- State: none (all combinational on the S3 line).
- Upstream/downstream: `S2-S3_pipeline_reg` (`s3_line`, `s3_busy`, `s3_first`), `slot_pc`, `next_pc`, `direct_target`, `RAS` (`ras_valid`, `ras_top`), `kill_s3` → `check_redirect{pc}`, `invalidate_prediction{pc, mask, slots}`, `candidates`, `k`, `b` to `PC_GEN`, `FLUSH_CONTROL`, `BPF`, `pip3_ctrl`, `RAS`.

**`SLOT_ARB`**

- Responsibility: purely combinational. From the per-slot redirect candidate mask selects the lowest-numbered set slot and outputs `{any, slot, pc = target[slot]}`; none set → zero. No state.
- Upstream/downstream: `PRECHECK` (`mask`, `targets[8]`) → `selection` to `PRECHECK`/`PC_GEN`.

### 6.8 Instruction Buffer

**`IB`**

- Responsibility: the in-frontend instruction buffer — a 16-entry ring of `{payload 225 bits, exception 69 bits}` kept in program order.
  - Enqueue: on `push_ib` the valid candidates are compacted in slot order into contiguous positions starting at the tail; the tail advances by the number of entries actually written; the invariant head/tail/count updates happen at the end of the cycle.
  - Delivery: each cycle `fe_be_instr_vld[0] = !clear && count ≥ 1`; `fe_be_instr_vld[1] = !clear && count ≥ 2 && !head.fetch_excp_vld`; the lane after an exception entry is never presented. The BE accepts the contiguous prefix of lanes with `vld && ready`; released entries free the head at cycle end, and unaccepted entries move forward next cycle. The exception sideband is valid only for a delivered lane with `fetch_excp_vld` (at most one per cycle).
  - `clear_ib` (`global_flush_late` or sleep flush): stop enqueue and delivery in that cycle and clear head/tail/count at cycle end.
- State: `queue[16]`, `head_q[3:0]`, `tail_q[3:0]`, `count_q[4:0]`.
- Upstream/downstream: `pip3_ctrl` (`push_ib`, candidates), `PRECHECK` (`candidates`), `FLUSH_CONTROL`/`global_flush_late` (`clear_ib`), BE (`fe_ready[2]`) → BE (`fe_be_instr_vld[2]`, `fe_be_instr_pld_t[2]`, `fe_be_instr_excp`), `ib_free`, `deliver` to `pip3_ctrl`.
