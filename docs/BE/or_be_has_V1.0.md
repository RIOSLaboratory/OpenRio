# Module: OR_BE Core Backend

## 1. Revision

| Revision | Change Note | Author | Date |
| --- | --- | --- | --- |
| V1.0 | Initial version | OR_BE team | 2026/09/29 |
| V1.1 | Rewritten to match the latest architecture | OR_BE team | 2026/12/29 |

## 2. Contents

- [Module: OR_BE Core Backend](#module-or_be-core-backend)
  - [1. Revision](#1-revision)
  - [2. Contents](#2-contents)
  - [3. Overview](#3-overview)
    - [3.1 Key Features](#31-key-features)
    - [3.2 Key Parameters](#32-key-parameters)
    - [3.3 Abbreviations](#33-abbreviations)
  - [4. Top-Level Block Diagram](#4-top-level-block-diagram)
  - [5. Pipeline Stages](#5-pipeline-stages)
  - [6. Sub-Modules](#6-sub-modules)
    - [6.1 backend_top](#61-backend_top)
    - [6.2 Frontend Boundary and Decode](#62-frontend-boundary-and-decode)
    - [6.3 Dependency Check and Dispatch](#63-dependency-check-and-dispatch)
    - [6.4 Issue Queues](#64-issue-queues)
    - [6.5 Execution Units](#65-execution-units)
    - [6.6 Writeback Arbitration](#66-writeback-arbitration)
    - [6.7 Completion, Commit and Recovery](#67-completion-commit-and-recovery)
    - [6.8 System Instructions and Serialization](#68-system-instructions-and-serialization)

## 3. Overview

`OR_BE` is the backend of the OR core. It receives up to two instruction lanes per cycle from the frontend, resolves register dependencies, dispatches and issues instructions out of order to four execution groups, collects and orders their results, commits in order to architectural state, and performs precise recovery. It owns the integer and floating-point register files, the architectural CSRs, the debug trigger, and the core's data-side memory interface.

The backend is organised as five stages, P0 to P4. P0 is the frontend boundary: the backend has no instruction buffer (the only instruction buffer of the core is the IB inside the frontend, which presents its head lanes), and returns a prefix ready signal. P1 decodes, checks dependencies and dispatches. P2 issues from the four issue queues and executes. P3 arbitrates writeback within each group and publishes results on four lanes (lane 0 to lane 3, one per group). P4 holds the 16-entry retirement window and decides commit or recovery; the same stage contains the CSR, privilege and trigger state. The baseline contains 32 functional modules plus the `backend_top` wiring wrapper. The baseline execution units are `alu_simple` (two instances), `mul_simple`, `div_simple` and `fpu_simple`; the group 3 "LSU" is the `g3_lsu_iface` table that drives the external cache/LSU interface.

### 3.1 Key Features

- **Two-lane in-order frontend interface, no backend instruction buffer.** The frontend guarantees in-order lanes (`fe_valid[1:0]` as a prefix mask); the backend accepts the lanes it can admit and returns a prefix `fe_ready`. A fetch-exception sideband accompanies the lanes and is owned by at most one presented lane.
- **Out-of-order execution inside a 16-entry, 2-wide commit window.** Tags are 4-bit ROB indices and double as rename tags, so there is no free list. Up to two instructions are dispatched per cycle and up to two older instructions commit per cycle.
- **Four execution groups, four result lanes.** G0 = {ALU0/BRU, CSR, DIV}, G1 = {ALU1, MUL}, G2 = {FPU}, G3 = {LSU}. Each group has a single-entry issue queue (ISQ) and drives one result lane: lane 0 (G0 arbiter), lane 1 (G1 arbiter), lane 2 (FPU), lane 3 (LSU). `alu_simple` instantiates the G0 ALU0/BRU and the G1 ALU1; the FU keeps its own P2-to-P3 hold registers rather than a shared pipeline register.
- **Register renaming by tag mapping.** `INT_tag_mapping` and `FP_tag_mapping` hold 32 entries of {busy, tag}; the integer and floating-point ARFs hold the committed register values and are written only at commit.
- **Operand selection chain.** Source operands are selected in fixed priority: same-bundle slot0-to-slot1 overlay, ARF, commit write of the same cycle, four bypass lanes, then wait for the producer. A single-entry ISQ holds an instruction until its operands are ready and its FU accepts it.
- **Branch resolution in G0, branch training only at commit.** The BRU resolves branches, computes mispredicts and redirects, and reports through the lane 0 branch sideband. The predictor is trained only by the commit-time `be_commit_br_*` bundle; flushed branches never train the predictor.
- **Commit and recovery decided by a dedicated unit (IRU).** The `IRU` combines the two head views of the `CompletionScoreboard`, the interrupt-pending and WFI-wake signals, and the store-authorization status into `commit_valid[1:0]`, `flush_valid`/`flush_tag`, `recovery_kind` and `wfi_wait`.
- **Seven recovery kinds.** MISPREDICT, EXCEPTION, MRET, INTERRUPT, FENCE_I, SRET and SFENCE_VMA are encoded 0 to 6 in 3 bits. A WFI wake-up reuses the SFENCE_VMA kind; there is no separate resume kind. `flush_model` turns the decision into `global_flush_late`, the redirect, trap-state write, frontend ICache invalidate and the `sfence_vma` sideband.
- **Commit-time exceptions and traps.** Exceptions are recognised at execution and recorded per tag, but the trap is taken only when the instruction reaches the ROB head. The exception pc is read from `PC_File` by `flush_tag`; older instructions may commit in the same cycle. A trap writes the trap state (cause, tval, epc, kind) into `system_instruction_handler` and redirects to the trap vector.
- **Precise interrupts.** `mip_meip`, `mip_mtip`, `mip_msip` and `mip_seip` are level inputs. An interrupt is taken only at an instruction boundary and never between an authorized plain store and its reported completion; the IRU commits an irrevocable head (store, atomic, or a load waiting for its bus authorization) and takes the interrupt at the next instruction.
- **Store authorization rule at the LSU interface.** Plain stores are issued to the cache only after they are authorized: an earlier authorization is latched until issue, and an unauthorized store holds its ISQ head. Loads that need bus access are authorized one at a time at the ROB head. Store and load authorizations share the `be_lsu_wakeup_valid/tag` port and are mutually exclusive per cycle.
- **Independent completion channels.** For each in-flight LSU tag the cache interface returns data writeback, completion permission (`rob_done`), or an exception as independent, possibly simultaneous channels. The `g3_lsu_iface` merges them, reports one lane 3 completion at a time (lowest tag first), and emits a bypass either from the cache bypass channel (priority) or at completion time.
- **System instructions and CSR staging.** CSR instructions are executed by `csr_unit` and the architectural write is applied by `system_instruction_handler` only when the instruction commits (CSR-Stage). The SIH holds the machine/supervisor CSRs, privilege state, interrupt arbitration, WFI wake-up, PMP configuration and trap entry and return.
- **One debug trigger.** `or_trigger` implements a single native-address `mcontrol` trigger (`tselect` hardwired to 0). An execute match on the G0 instruction overrides a fetch exception as a breakpoint (cause 3, tval = pc); a data match enables the access through `enabled_access[2:0]` to `g3_lsu_iface`.
- **Serializing instructions tracked in flight.** CSR, MRET, SRET, FENCE, FENCE.I, SFENCE.VMA, all 22 atomics and WFI are serial; `SerialInstructionTracker` blocks all younger dispatch until the serial instruction commits.
- **FENCE.I, SFENCE.VMA, `satp` and PMP writes flush after commit.** These instructions commit, flush the backend and refetch at pc+4; the same path asserts `sfence_vma` towards the frontend and MMU and invalidates the frontend ICache where required.
- **Baseline execution units with defined latencies.** ALU, CSR and FPU publish their result one cycle after issue; MUL publishes after three cycles and DIV after four; a multi-cycle FU cannot accept a new instruction in the grant cycle, so its minimum issue spacing is latency plus one.

### 3.2 Key Parameters

| Parameter | Value | Description |
| --- | --- | --- |
| `ISSUE_WIDTH` | 2 | Lanes presented by the frontend; maximum commit width per cycle |
| `NUM_LANES` | 4 | Result/writeback lanes, one per execution group (lane 0 = G0 ... lane 3 = G3) |
| `ROB_DEPTH` | 16 | Retirement window entries in `CompletionScoreboard`; `ROB_PTR_W` = 5 with a wrap bit |
| `TAG_W` | 4 | Tag width; a tag is a ROB index and the rename tag of the instruction |
| `G0_NUM_FU` / `G1_NUM_FU` | 3 / 2 | FUs in G0 (ALU0/BRU, CSR, DIV) and G1 (ALU1, MUL); G2 (FPU) and G3 (LSU) have one FU each |
| `INT_SRC_PER_SLOT` / `FP_READ_PORTS` | 2 / 3 | Integer sources per lane; floating-point source ports (rs1 to rs3, FMA included) |
| ISQ depth | 1 per group | Single-entry issue queue per group; `ISQ_PAYLOAD_W` = 556; stored slices: G0 about 482, G1 233, G2 252, G3 236 bits |
| `RS_DATA_SEL_W` | 7 | Source-data select: four bypass lanes, two commit lanes, one ARF read |
| `XLEN` / `NUM_GPR` / `NUM_FPR` | 64 / 32 / 32 | Integer datapath and register file sizes; `REG_ADDR_W` = 5 |
| `EXCP_CAUSE_W` / `FETCH_EXCP_CAUSE_W` / `LSU_CAUSE_W` | 63 / 5 / 5 | Internal exception cause widths; fetch and LSU causes are zero-extended |
| `FFLAGS_W` / `FRM_W` / `CSR_ADDR_W` / `PRIV_W` | 5 / 3 / 12 / 2 | FP flags, rounding mode, CSR address and privilege (U = 00, S = 01, M = 11) |
| `RECOVERY_KIND_W` | 3 | Recovery-kind encoding, seven used values 0 to 6 (see 6.7) |
| `NUM_TRIGGERS` | 1 | One debug trigger; `tselect` hardwired to 0, `tinfo` = 0x4 |
| `NPMP` / `PMP_ADDR_W` | 16 / 38 | PMP entries and address width; the upper bits of a PMP address are hard 0 |
| `CSR_ADDR_SATP` | 0x180 | Writing `satp` follows the SFENCE.VMA path (flush and refetch after commit) |
| `COMMIT_COUNT_W` / `HART_ID_W` | 2 / 8 | `minstret` increment width and `mhartid` width |

### 3.3 Abbreviations

| Term | Meaning |
| --- | --- |
| BE / FE | Backend / Frontend |
| IB | Instruction Buffer (frontend; not part of the backend) |
| ROB | Reorder Buffer; here the 16-entry retirement window in `CompletionScoreboard` |
| ISQ | Issue Queue (one single-entry queue per execution group) |
| FU | Functional Unit |
| G0–G3 | Execution groups 0 to 3 |
| ARF | Architectural Register File (integer or floating-point) |
| Lane | One result/writeback channel; lane 0 to lane 3 map to G0 to G3 |
| Tag | 4-bit instruction identity, equal to its ROB index |
| `epoch_bit` | Wrap bit attached to a tag across ROB pointer wrap-around |
| IRU | In-order Retirement Unit, the commit/recovery decision module |
| SIH | `system_instruction_handler`, the CSR and privilege state module |
| CSR-Stage | Staging of a completed CSR write in SIH until its instruction commits |
| LSU | Load/Store Unit; in BE the `g3_lsu_iface` table facing the cache |
| `rob_done` | Cache completion permission for an LSU tag |
| `st_br_resolve` | Per-request bit: an ordinary store is authorized to write |
| `req_property` | One-hot request class of an LSU request: load, store, AMO, LR, SC, fence, fence.i, sfence |
| WFI | Wait For Interrupt |
| PMP | Physical Memory Protection |
| FFLAGS / FRM | Floating-point accrued exception flags / dynamic rounding mode |
| AMO, LR/SC | Atomic memory operations and load-reserved / store-conditional |

## 4. Top-Level Block Diagram

![OR_BE top-level block diagram](OR_BE_ARCHITECTURE_VIEW.svg)

The diagram is read left to right by pipeline stage. P0 is the frontend boundary (no instruction buffer inside the backend). P1 contains decode, dependency check, dispatch, the tag mappings and the ARFs. P2/P3 contain the four groups with their single-entry ISQs, the FUs and the two group arbiters; lane 0 to lane 3 go to the completion stage. P4 contains `CompletionScoreboard`, `Buffer`, `PC_File`, `IRU`, `flush_model`, the serialization tracker, the CSR state (`system_instruction_handler`, `or_trigger`) and the LSU interface (`g3_lsu_iface`). `global_flush_late` is driven only by `flush_model` and is broadcast directly to all flush consumers; `redirect_valid`/`redirect_pc` return to the frontend. Thick lines with a number denote merged signal groups (the number is the count of merged lanes or groups); thick bars are aggregation points and are not modules.

## 5. Pipeline Stages

| Stage | Name | Main Function | Owning Modules |
| --- | --- | --- | --- |
| P0 | Frontend boundary | Receive the two presented lanes and the exception sideband from the frontend IB, return the prefix ready, and consume the redirect/flush announcements | `backend_top`, `dispatch_logic`, `dependency_check` (→ [6.1](#61-backend_top), [6.2](#62-frontend-boundary-and-decode)) |
| P1 | Decode, dependency check and dispatch | Decode the head lanes into `exe_subop`, immediates and classification; compare source tags against the tables, the commit lanes and the bypass lanes; decide admission and target group; allocate the tag, write the ISQs and PC file, and update the tag mappings | `decode`, `dependency_check`, `dispatch_logic`, `isq_payload_assembly`, `INT_tag_mapping` / `FP_tag_mapping`, `INT_ARF` / `FP_ARF`, `p1_ISQ_input_mux`, `FP_read_address_mux`, `PC_File`, `SerialInstructionTracker` (→ [6.2](#62-frontend-boundary-and-decode), [6.3](#63-dependency-check-and-dispatch)) |
| P2 | Issue, operand selection and execute | The four ISQs wait for operand readiness and issue to their FU; FUs select sources, execute, and hold their result until the group arbiter grants the lane; the G3 FU drives the external cache/LSU request | `ISQ_Group0`–`ISQ_Group3`, `FU_input_mux`, `alu_simple`, `csr_unit`, `mul_simple`, `div_simple`, `fpu_simple`, `g3_lsu_iface` (→ [6.4](#64-issue-queues), [6.5](#65-execution-units)) |
| P3 | Writeback arbitration and publish | Arbitrate the completion requests inside G0 and G1, select the winning FU, publish the four result lanes and the four bypass lanes, and deliver the lane 0 CSR and branch sidebands | `p3_arbiter_G0`, `p3_arbiter_G1`; G2 and G3 drive lanes 2 and 3 directly (→ [6.6](#66-writeback-arbitration)) |
| P4 | Completion, commit and recovery | Record completion per tag, hold results and pcs, decide commit or recovery at the window head, apply architectural state and CSR writes in order, train the predictor at commit, and broadcast flush/redirect | `CompletionScoreboard`, `Buffer`, `PC_File`, `IRU`, `flush_model`, `SerialInstructionTracker`, `system_instruction_handler`, `or_trigger` (→ [6.7](#67-completion-commit-and-recovery), [6.8](#68-system-instructions-and-serialization)) |

**Handoff and backpressure.** Each stage boundary is a valid/ready or valid/stored contract. The frontend presents lanes with a prefix `fe_valid`; `fe_ready[0]` is granted when lane 0 passes its guards and `fe_ready[1]` additionally requires lane 0 to be accepted and lane 1 to pass its guards. A lane is admitted only when its sub-operation is supported, ROB space exists for it (`can_alloc_1` / `can_alloc_2`), its target ISQ is free (`isq_free_for_dispatch` is true when the single entry is empty or issues in the same cycle), no serial instruction is in flight, the missed-wakeup guard is clear, and no flush is being applied in that cycle; lane 1 further requires a distinct target group, not both lanes floating-point, and lane 1 not serial. An accepted lane writes its group's ISQ, receives `self_tag` from the window tail, and is allocated in the `CompletionScoreboard`. Inside a group, `issue_valid = entry_valid && operand_ready && !global_flush_late` and `issue_fire = issue_valid && FU_ready`; `FU_ready` is low while the FU holds a result that has not yet won its lane (and, for `g3_lsu_iface`, while an unauthorized store is held or the cache does not accept the request). The ISQ entry is freed at the clock edge of `issue_fire`; its payload stays until overwritten. FUs publish one result per cycle on their group lane; a loser of arbitration freezes its request and retries, and the in-order retire of older instructions naturally bounds the wait.

**Flush and recovery.** `flush_model` produces the single combinational `global_flush_late`, which is broadcast in parallel to 18 receivers: the frontend IB, `CompletionScoreboard`, both tag mappings, the four ISQs, `SerialInstructionTracker`, `dispatch_logic`, `csr_unit`, `mul_simple`, `div_simple`, `fpu_simple`, `g3_lsu_iface`, `system_instruction_handler`, and both `alu_simple` instances. Flush clears validity and liveness state only (for example ISQ valid bits and in-flight flags); the ARFs, `Buffer` and `PC_File` have no flush port, their correctness relying on the window pointers. A commit and a flush may occur in the same cycle: the older instruction commits while the recovery is generated for the younger, and the recovery pc is located by `flush_tag` (a tag, not a pc). During a flush cycle the FUs accept no grant (`winner_ack = winner_grant && !global_flush_late`), the LSU interface drops its valid outputs, and nothing is dispatched. `global_flush_late` and `redirect_valid` are two views of the same combinational recovery event.

**Serializing instructions.** The serial classes are CSR instructions (register and immediate forms), MRET, SRET, FENCE, FENCE.I, SFENCE.VMA, all 22 atomic instructions, and WFI; ECALL and EBREAK are not serial. `decode` marks the class, and `dispatch_logic` raises `serial_set` when a serial instruction is accepted in lane 0 (a serial instruction can only be accepted in lane 0, and only when the retirement window is empty, `buffer_empty`). `SerialInstructionTracker` records the in-flight tag and blocks all younger dispatch until that instruction commits or is flushed. Because a serial instruction is accepted only into an empty window, all older stores have drained before instructions such as atomics and fences execute. WFI additionally waits at the window head for `wfi_wake` from the SIH and then commits and refetches at pc+4. CSR operations may be executed speculatively, but their architectural write is staged and applied only at commit; a flush discards the staged write.

**Store authorization and interrupt boundary.** The `CompletionScoreboard` grants write permission to a plain store (`store_wakeup_valid/tag`); the `g3_lsu_iface` forwards it to the cache as `be_lsu_wakeup_valid` when the store is already in flight, or latches it in `auth_held_q` so the store is issued already authorized. An unauthorized plain store is held at its ISQ head (`issue_hold_store`), so the cache never holds an accepted-but-unauthorized store entry. Loads that need bus access are authorized one at a time: a load sets `load_needs_auth`, and when its tag reaches the ROB head it gets a `head_load_authorize` pulse that is sent to the cache as `be_lsu_wakeup_valid` and to the IRU as `nc_ld_pend`. The IRU tracks a non-cacheable load in flight with one bit and never takes an interrupt between an authorized operation and its reported completion; the interrupt is taken at the next instruction boundary once the authorized instruction has completed.

## 6. Sub-Modules

Each sub-module lists its responsibility, the state it holds and its main upstream/downstream. Pure selection muxes (`p1_ISQ_input_mux`, `FP_read_address_mux`, `FU_input_mux`) are not listed as sub-modules; `FU_input_mux` is instantiated inside each ISQ, one per operand source.

### 6.1 backend_top

**`backend_top`**

- **Responsibility:** top-level wrapper of the backend and the integration of all sub-modules. It is a pure wiring module with seven glue functions: extraction of the head lane fields and illegal gating; aggregation of the four result lanes; aggregation of the per-group requester index; aggregation of ISQ-free and FU-ready; the common instruction package and exception sideband; encoding of the commit-time branch bundle; and the head-to-decode wiring. It also instantiates the trigger inside the SIH group (`u_trigger`).
- **State:** none (combinational wiring and instance hierarchy).
- **Upstream/downstream:** the frontend boundary (`fe_valid`, `fe_instr_pld`, `fe_instr_excp`, `fe_ready`, `redirect_*`, `frontend_icache_invalidate`, `sfence_vma`, `wfi_wait`, commit branch bundle, CSR/privilege/PMP outputs), the cache/LSU boundary (issue, wakeup, writeback-ready, writeback, rob_done, exception, bypass, global flush, static CSR/PMP ports), the interrupt level inputs and `hart_id`. The observation surfaces (allocation, execution, commit and trace views) are internal and not ports of the module.

### 6.2 Frontend Boundary and Decode

**`decode`**

- **Responsibility:** translates the two lanes presented by the frontend (the head of the frontend IB) into the backend format: mechanical `exe_subop` re-encoding for the non-compressed and compressed forms, expansion of the five immediate formats and the CSR uimm, and the `is_store`, `is_serial` and `is_fp_instruction` classes. It makes the single illegal decision of the backend (`decode.illegal`, including the FE `rvc_ill` input). It does not expand RVC instructions (the FE delivers `inst_expanded`), does not produce register indices, and does not take part in admission. A floating-point instruction with an illegal dynamic rounding mode is redirected by dispatch (see 6.3).
- **State:** none; purely combinational, the two lanes are independent.
- **Upstream/downstream:** upstream the FE lane payload through `backend_top`; downstream `dispatch_logic` (class and `exe_subop`), `isq_payload_assembly` (immediates and fields) and the operand index path in `dependency_check`.

### 6.3 Dependency Check and Dispatch

**`dependency_check`**

- **Responsibility:** resolves the two source operands of each lane: integer sources are compared against the integer tag mapping, commit lanes and four bypass lanes, floating-point sources against the FP mapping, commit lanes and bypass lanes. The readiness chain is a fixed-priority first-hit search: same-bundle slot 0 writing slot 1's source (wait for slot 0), ARF (when the producer tag is not busy), commit of the same cycle (lowest commit lane), bypass (lowest lane), otherwise wait for the producer tag. It assigns `self_tag` (window tail plus lane index) and flags a missed wakeup when the producer has completed but has not yet committed and its bypass has already passed, which keeps the consumer for a later cycle. It only compares tags; it never decides admission.
- **State:** none; combinational.
- **Upstream/downstream:** upstream tag mappings, ARFs, commit lanes, bypass buses, completion bits and window tail; downstream `dispatch_logic` (guards) and `isq_payload_assembly` (selection controls and wait tags).

**`dispatch_logic`**

- **Responsibility:** the single admission point of the backend. For each lane it classifies the route: illegal-effective (decode illegal, or FP illegal such as bad rounding, or SFENCE.VMA executed in U mode or in S mode with `mstatus.TVM`) routes to the G0 BRU requester as an ILLEGAL bucket; otherwise the fixed group is G1 for MUL, G2 for FPU, G3 for load/store, AMO and fence, and G0 for ALU0/BRU, CSR, DIV and system instructions. It selects the in-group FU index, chooses the dynamic group for the dual-capable ALU operation, and produces the lane accept mask, `fe_ready`, the ISQ write enables and the payload select. It also raises `serial_set` for a serial instruction in lane 0, marks FENCE.I, SFENCE.VMA and `satp`/PMP-CSR writes as post-commit flush-and-refetch instructions, flags WFI as irrevocable at the window head, and computes the SFENCE.VMA privilege check.
- **State:** none; combinational.
- **Upstream/downstream:** upstream `decode`, `dependency_check`, `CompletionScoreboard` (capacity, window empty, missed-wakeup bits), tag tables, `SerialInstructionTracker`, SIH privilege state and the trigger; downstream all accept consumers (ISQ write, window allocation, tag mappings, `PC_File`, tracker), the payload select and `fe_ready`.

**`INT_tag_mapping` / `FP_tag_mapping`**

- **Responsibility:** rename tables: per architectural register a busy bit and the tag of the youngest producer. Allocation occurs at dispatch, clearing at commit; a flush clears only the busy bits so the register reads its committed value again. The integer table gives priority commit, then slot 0, then slot 1, then flush; the floating-point table treats flush as an exclusive branch (same-cycle allocation and commit are suppressed and the tag keeps its previous value), which is functionally equivalent to "valid for the youngest instruction in program order".
- **State:** 32 entries of {busy, tag} each (4-bit tags).
- **Upstream/downstream:** upstream dispatch allocation, `commit_valid`/`commit_tag`, flush; downstream ARF read gating and `dependency_check`.

**`INT_ARF` / `FP_ARF`**

- **Responsibility:** architectural register files. Integer: 32×64, one write port per commit lane and four combinational read ports. Floating-point: 32×64, one write port per commit lane and three combinational read ports (rs1 to rs3). When both commit lanes write the same register file, the integer ARF takes lane 1 (the younger) and the floating-point ARF takes lane 0 (the older). Neither ARF has a flush port; only committed values are stored.
- **State:** 32×64-bit entries each.
- **Upstream/downstream:** upstream `commit_valid`, `commit_rd`, `commit_data` from `CompletionScoreboard`; downstream `dependency_check`, `FU_input_mux` and `isq_payload_assembly` (ARF read path).

**`isq_payload_assembly`**

- **Responsibility:** assembles the 556-bit `isq_payload_t` for each dispatched lane: selected source data and ready/wait flags per source, instruction identity, pc, `exe_subop`, immediates, full decode, prediction, fetch exception and memory sideband. It overwrites only the rounding mode and the illegal bit computed by dispatch.
- **State:** none; combinational.
- **Upstream/downstream:** upstream `decode`, `dependency_check`, ARFs, commit lanes, bypass, dispatch controls and `PC_File`; downstream the per-group `p1_ISQ_input_mux`.

**`p1_ISQ_input_mux` / `FP_read_address_mux`** (pure selection muxes, one per ISQ input and for the FP source addresses)

- **Responsibility:** select one lane's payload per group; compute floating-point source addresses from the instruction operand fields. Both are combinational and hold no state.

### 6.4 Issue Queues

**`ISQ_Group0` / `ISQ_Group1` / `ISQ_Group2` / `ISQ_Group3`**

- **Responsibility:** one single-entry queue per execution group. Each entry holds a header and the operand slice its group needs: G0 stores about 482 bits (identity, prediction, `full_decode`, fetch exception, immediate, two integer sources) and serves ALU0/BRU (0), CSR (1) and DIV (2); G1 stores 233 bits and serves ALU1 (0) and MUL (1); G2 stores 252 bits with three floating-point sources (rs1, rs2, rs3, FMA included) and is the only group that captures `full_decode` (for the rounding mode); G3 stores 236 bits (rs1/rs2, memory sideband, `exe_subop`) and serves the LSU (0). An entry compares the wait tags of its sources against the four bypass lanes every cycle and captures bypass data into its operand registers. It issues when its entry is valid, its operands are ready and its FU accepts; flush clears only the valid bit.
- **State:** per group one valid bit plus header and payload registers (no pointers, counts or enum state).
- **Upstream/downstream:** upstream `isq_wr_en` and the payload from `isq_payload_assembly` at dispatch, bypass lanes from the FUs (`bypass_capture`), Bypass from `FU_input_mux`; downstream the FUs via `issue_valid`, the operand data and the wait tags; G3 additionally exports `is_store`, `mem_funct3`, `rd_is_fp` and `isq_occupied` (entry valid in the issue cycle, used for in-place store authorization addressing).

### 6.5 Execution Units

| Group | FUs (requester index) | Lane | Publish offset (issue to result valid) |
| --- | --- | --- | --- |
| G0 | ALU0/BRU (0), CSR (1), DIV (2) | lane 0 via `p3_arbiter_G0` | 1 / 1 / 4 cycles |
| G1 | ALU1 (0), MUL (1) | lane 1 via `p3_arbiter_G1` | 1 / 3 cycles |
| G2 | FPU (0) | lane 2 direct | 1 cycle |
| G3 | LSU (0): `g3_lsu_iface` | lane 3 direct | variable (completion from the cache) |

**`alu_simple`** — two instances

- **Responsibility:** the G0 instance executes integer ALU operations, branch compare and resolution (mispredict, target, pc), privilege checks for MRET/SRET/WFI/SFENCE.VMA, and produces cause for ECALL, EBREAK, illegal instruction and fetch exceptions; its result is published on lane 0 with the branch sideband. The G1 instance executes only the integer ALU half; pc, instruction bits, prediction and fetch exception inputs are tied off. Both publish one cycle after issue and hold their result in `comp_q` (with the branch registers) until the arbiter grants.
- **State:** per instance one completion register plus four branch-sideband registers.
- **Upstream/downstream:** upstream the ISQ issue (`issue_valid`, operands, operands done), `winner_grant`/`loser_hold`, `global_flush_late`, SIH privilege bits (TSR, TW, TVM) and fetch exception fields; downstream the lane 0/1 result and bypass, the branch sideband (lane 0), the CSR sideband, and the writeback-hit event to the `CompletionScoreboard`.

**`csr_unit`**

- **Responsibility:** executes CSR instructions: checks the privilege and the read-only legality, sends the CSR address and read/read-modify-write requests to the SIH, forms the write data for CSRRW/CSRRS/CSRRC and their immediate forms, and produces a single lane 0 completion with the CSR sideband (`is_csr`, `csr_write_enable`, `csr_addr`, `csr_wdata`). The completion is produced in the cycle after issue and held until the G0 arbiter grants; the SIH stages the write until commit.
- **State:** a busy flag and one completion record of five fields.
- **Upstream/downstream:** upstream ISQ issue, `winner_grant`/`loser_hold`, flush, dispatch allocation (`csr_addr`); downstream the SIH (read request and CSR sideband), lane 0 completion, bypass, and writeback-hit to the window.

**`mul_simple`**

- **Responsibility:** integer multiply (RV64M, including the high-part variants): the product is computed in the issue cycle and held in three pipeline steps (count, load, hold) until the G1 arbiter grants, giving a three-cycle publish latency. It does not raise exceptions.
- **State:** count, busy flag, result registers and a hold-valid flag.
- **Upstream/downstream:** upstream the G1 ISQ issue and operands, `p3_arbiter_G1` grant/hold, flush; downstream lane 1 via the G1 arbiter (through `FU_input_mux`), bypass, and writeback-hit.

**`div_simple`**

- **Responsibility:** integer divide and remainder (RV64M): issue starts a two-count delay followed by a load cycle and a hold cycle, giving a four-cycle publish latency; division by zero and signed overflow produce the architecturally defined results rather than an exception. It is published on lane 0 through `p3_arbiter_G0` and uses the G0 priority only when no younger-priority requester wins.
- **State:** 2-bit count, busy flag, operand/result registers and a writeback-valid register.
- **Upstream/downstream:** upstream G0 ISQ issue and operands, `p3_arbiter_G0` grant/hold, flush; downstream lane 0 via the G0 arbiter, bypass, writeback-hit.

**`fpu_simple`**

- **Responsibility:** executes RV64F/D floating-point operations (arithmetic, FMA, conversions, comparisons, moves, and the rounding-mode handling from `full_decode`). It computes the IEEE-754 result combinationally and registers it, publishing on lane 2 one cycle after issue. It has no G2 arbiter and therefore no grant/hold handshake: `FU_ready = !busy_q`. It reports only the accrued `fflags` (the CSR sideband); illegal floating-point encodings are not reported here, they are routed to the G0 ILLEGAL path at dispatch. No FP exception is raised by the FU.
- **State:** a busy flag and one writeback payload register (result, tag, `fflags`).
- **Upstream/downstream:** upstream G2 ISQ issue and the three operands, `frm`/`fflags` from the SIH, flush; downstream lane 2 result and bypass, writeback-hit to the window and `fflags` update to the SIH.

**`g3_lsu_iface`**

- **Responsibility:** the only exit of the backend to the cache/LSU interface. It maintains a 16-entry table indexed by tag. On issue of a G3 instruction it classifies the request (`req_property` one-hot: load, store, AMO, LR, SC, fence, fence.i, sfence) from `exe_subop` and emits `be_lsu_issue_valid` with `be_lsu_issue_pld` (12 fields: `self_tag`, `epoch_bit`, `exe_subop`, `mem_funct3`, `rd_is_fp`, `rs1_data`, `rs2_data`, `imm_valid`, `imm_data`, `is_store`, `st_br_resolve`, `req_property`), or, on a trigger match, suppresses the cache request and completes as an exception. It accepts three independent response channels from the cache — writeback payload, `rob_done` tag, and exception (tag, cause, tval) — plus the bypass channel. A table entry is completable when its completion permission has arrived (and, for a read-side operation, its writeback data is present) or when an exception has arrived; the interface then reports the lowest completable tag as a lane 3 completion, releases the table entry, raises the bypass at completion time for a read-side non-exception operation, and signals writeback-hit to the window. Read-side operations (load, LR, AMO, the read part of SC) wait for both `rob_done` and writeback; pure stores and fences wait only for `rob_done`.
- **Store/load authorization:** an ordinary store is issued only with `st_br_resolve = 1`: `issue_hold_store` holds it while neither the same-cycle `st_br_resolve` (combinational forwarding from the window's in-place set) nor `auth_held_q[tag]` is present. A store authorized while already in the table is forwarded to the cache as `be_lsu_wakeup_valid/tag`. A load sets `load_needs_auth`; at the ROB head, still live and with no store authorization in the same cycle, it receives `load_authorize`, which drives `be_lsu_wakeup_valid/tag` (tag = head tag) and `head_load_authorize` towards the IRU. `be_lsu_writeback_ready` is driven as `rst_n && !global_flush_late` (gated directly by reset and flush; the backend keeps no writeback buffer). All valid outputs are suppressed in a flush cycle.
- **Bypass:** two sources: the cache's independent bypass channel (fixed latency, no ready, matched by tag only if the tag is live in the table) takes priority; if no bypass arrives for a read-side completion, the data is published from the stored writeback data at the completion cycle.
- **State:** per tag `live`, `read_side_q`, `wb_q`, `done_q`, `exc_q`, `auth_held_q` bit vectors, `load_needs_auth`, and `data_q`, `tval_q`, `cause_q` arrays, plus the request property derived from `exe_subop`. No enum FSM: the state is the decoding of these bits (empty, wait, ready, exception).
- **Upstream/downstream:** upstream the G3 ISQ (issue, operands, request fields), `store_wakeup` from the window, the trigger match, the SIH (PMP) and the Cache responses; downstream the cache/LSU ports (`be_lsu_issue_*`, `be_lsu_wakeup_*`, `be_lsu_writeback_ready`), lane 3 result and bypass, the writeback-hit to the window, and `head_load_authorize` to the IRU.

### 6.6 Writeback Arbitration

**`p3_arbiter_G0` / `p3_arbiter_G1`**

- **Responsibility:** selects one completion requester per cycle within the group. G0 has three requesters — ALU0/BRU (0), CSR (1), DIV (2) — and grants the lowest requesting index. G1 has two — ALU1 (0), MUL (1) — and grants the lowest requesting index (the RTL resolves the pair with a descending priority chain whose final winner is index 0). The granted requester receives `winner_grant`; every other requesting FU receives `loser_hold` and keeps its result. The winner also drives the lane: lane 0 carries the CSR sideband and the branch sideband (G0), lane 1 is the G1 result. G2 and G3 have no arbiter; `fpu_simple` and `g3_lsu_iface` drive lanes 2 and 3 directly. The arbiters do not connect flush: each FU gates its own accept with `!global_flush_late`. There is no anti-starvation logic; a loser waits at most for the older winners to commit in order.
- **State:** none; combinational.
- **Upstream/downstream:** upstream the completion requests of the FUs (`request_valid`, payload, sidebands); downstream `winner_grant`, `loser_hold`, the selected lane payload and bypass, and the sidebands to the `CompletionScoreboard` and the SIH.

**`FU_input_mux`** (one per operand source inside each ISQ; not listed as a sub-module) selects the source data from the captured ISQ register, the same-cycle bypass and the four bypass lanes with `rsX_ready` having priority over bypass hits.

**Result lanes and bypass.** Four lanes publish per cycle: lane 0 (G0 arbiter), lane 1 (G1 arbiter), lane 2 (FPU), lane 3 (LSU). Each lane carries `Result_valid`, `tag_out`, `result_data` (plus the sidebands above) to `Buffer`, the `CompletionScoreboard` and the SIH. The same four results form the bypass bus broadcast to the four ISQs, `dependency_check` and `isq_payload_assembly`.

### 6.7 Completion, Commit and Recovery

**`CompletionScoreboard`**

- **Responsibility:** owns the 16-entry retirement window. Per entry it keeps the allocation fields (pc, instruction bits, destination register and register-class flags, use flags, CSR/system class bits such as WFI, MRET, SRET, FENCE.I, SFENCE.VMA, atomic, store, branch, FP-write), the execution status (`exec_done`), the store-authorization state (`store_wakeup_issued`, `st_br_resolve`), the exception/branch recovery fields (exception valid, cause, tval, mispredict, target pc) and the epoch wrap bit. It records a writeback-hit per lane, allocates at dispatch, advances the head on commit and rolls the tail back to the next head on flush. It presents `head0`/`head1` views to the IRU, the store authorization (`store_wakeup_valid/tag`) to `g3_lsu_iface`, the commit bundle to the ARFs, tag mappings, SIH, tracker and `backend_top`, the completion bits to `dependency_check`, and `any_plain_store_authorized_live` (any live entry with `st_br_resolve` or `store_wakeup_issued`) to the IRU together with capacity (`can_alloc_1/2`), `buffer_empty` and the tail tag. The in-place `st_br_resolve` read port is forwarded combinationally in the same cycle as the store's issue.
- **State:** head/tail pointers with wrap bit, per-tag allocation, execution, authorization and exception/branch records, epoch bit per tag.
- **Upstream/downstream:** upstream dispatch allocation, the four lanes' writeback-hits, `commit_valid`/`flush_*` from the IRU, the exception and branch sidebands, and the ISQ G3 fields; downstream the IRU, `g3_lsu_iface`, ARFs, tag mappings, SIH, tracker, `flush_model` and `dependency_check`.

**`Buffer`**

- **Responsibility:** result side table of 16 entries × 64 bits. Four lanes write at their tag; the two commit lanes read the data of the head entries for the commit bundle. It has no flush port; validity follows the window.
- **State:** 16×64-bit results.
- **Upstream/downstream:** upstream the four lane results; downstream the commit bundle (`commit_data[1:0]`).

**`PC_File`**

- **Responsibility:** pc side table of 16 entries × 64 bits. Written at dispatch with the instruction pc; read at commit for the trace pc (`trace_pc[1:0]`, which feeds the commit branch bundle) and by `flush_tag` for the exception pc (`inst_pc` to `flush_model`). No flush port.
- **State:** 16×64-bit pcs.
- **Upstream/downstream:** upstream dispatch accept, `self_tag`, pc; downstream the commit branch bundle and `flush_model`.

**`IRU`**

- **Responsibility:** the retirement and recovery decision. Combinational, plus one state bit. It evaluates head 0 first; head 1 is considered only when head 0 commits normally:
  1. head 0 not valid or not done: no decision;
  2. head 0 has an exception: no commit, flush with kind EXCEPTION and `flush_tag = head0_tag`;
  3. head 0 is WFI and `wfi_wake` is present: commit head 0 and flush with kind SFENCE_VMA (the WFI wake-up path);
  4. an interrupt is pending and the boundary allows it: no commit of an irrevocable head; if head 0 is irrevocable (a completed store, an atomic, or a load that has received its bus authorization) and head 1 is valid, head 0 commits and the interrupt is taken at head 1 (`flush_tag = head1_tag`), otherwise head 0 is flushed with `flush_tag = head0_tag`; interrupt pending is not taken while `any_plain_store_authorized_live` is set;
  5. head 0 is MRET, SRET, FENCE.I, SFENCE.VMA or a mispredicted branch: commit head 0 and flush, kind priority MRET > SRET > FENCE_I > SFENCE_VMA > MISPREDICT;
  6. otherwise commit head 0 and evaluate head 1 with the same rules. When both heads commit, head 1's commit is withdrawn if both are branches or both write a floating-point register; if that withdrawn commit had produced a flush, the flush is withdrawn too and `flush_tag` returns to the head 0 tag.
  It outputs `commit_valid[1:0]`, `flush_valid`, `flush_tag`, `recovery_kind`, `flush_decided` (the flush decision before the head 1 withdrawal, used to gate store wakeup) and `wfi_wait` (head 0 is a done, non-excepting WFI waiting for wake-up). Its only state bit records that a load needing bus authorization has been issued at the head; it is set on `head_load_authorize` and cleared at commit or flush of head 0.
- **State:** one bit (`nc_ld_issued_q`); no enum FSM.
- **Upstream/downstream:** upstream the head views from `CompletionScoreboard`, `interrupt_pending`/`wfi_wake` from the SIH and `head_load_authorize` from `g3_lsu_iface`; downstream `commit_valid[1:0]` to the ARFs, tag mappings, SIH, tracker, window and `backend_top`; `flush_*` and `recovery_kind` to `flush_model`; `wfi_wait` to the frontend via `backend_top`.

**`flush_model`**

- **Responsibility:** converts the IRU decision (`flush_valid`, `recovery_kind`) and the attached recovery information into control events. It selects the recovery pc: for MISPREDICT the mispredict target; for EXCEPTION the exception pc from `PC_File` (`inst_pc`) and exception fields; for MRET/SRET the SIH `mepc`/`sepc`; for INTERRUPT the SIH trap vector and interrupt cause; for FENCE.I, SFENCE.VMA and the WFI wake-up pc+4. It asserts `global_flush_late` (to the frontend IB and 17 backend receivers), `redirect_valid`/`redirect_pc`, `frontend_icache_invalidate` for FENCE.I, `sfence_vma` (for SFENCE.VMA, WFI wake-up, and dispatched writes of `satp` or implemented PMP CSRs), and `trap_state_write` for EXCEPTION, MRET, SRET and INTERRUPT.
- **State:** none; combinational.
- **Upstream/downstream:** upstream `IRU`, `CompletionScoreboard` (mispredict target and exception fields), `PC_File` and the SIH (trap vector, mepc, sepc, interrupt cause); downstream `global_flush_late`, redirect, `frontend_icache_invalidate`, `sfence_vma` and `trap_state_write`.

### 6.8 System Instructions and Serialization

**`SerialInstructionTracker`**

- **Responsibility:** tracks whether a serial instruction is in flight. `serial_set` from dispatch (with the tag) sets the valid bit and tag; it is cleared when the matching tag commits or on any flush. `serial_inflight_valid` blocks all younger dispatch in `dispatch_logic`.
- **State:** one valid bit and the in-flight tag.
- **Upstream/downstream:** upstream `serial_set`/`serial_set_tag` from `dispatch_logic`, `commit_valid`/`commit_tag` from the IRU, flush; downstream `serial_inflight_valid` to `dispatch_logic`.

**`system_instruction_handler`**

- **Responsibility:** holds the architectural CSR state and the privilege and trap logic. State includes `mstatus` (the implemented fields), `mie`, the writable `mip` bits (the machine interrupt bits have no storage; external, timer, software and supervisor interrupt levels arrive as `mip_meip`, `mip_mtip`, `mip_msip`, `mip_seip`), `mcounteren`/`scounteren`, 16 PMP configuration and address entries, `mtvec`/`stvec`, `mepc`/`sepc`, `mcause`/`scause`, `mtval`/`stval`, `mscratch`/`sscratch`, `mcycle`/`minstret`, `fflags`/`frm`, `medeleg`/`mideleg`, `satp` and the four-field CSR stage. It serves the CSR read and read-modify-write data to `csr_unit`; stages a CSR write produced by a lane 0 completion and applies it when the staging tag is on either commit lane (CSR-Stage; a flush discards the staged write, and applying takes priority over a same-cycle capture). It produces `trap_vector`, `mepc`, `sepc`, `interrupt_cause` for `flush_model`; `interrupt_pending` and `wfi_wake` for the IRU; privilege, `frm`, FP-enabled and `mstatus.TVM`/`TW`/`TSR` to the FUs and dispatch; `satp`, `mstatus.SUM`/`MXR`, data privilege and fetch VM enable to the cache/frontend side; and decoded PMP configuration (`pmp_entries`, 16 entries) to the cache, frontend and `g3_lsu_iface`. On `trap_state_write` it updates privilege, interrupt enable state, `mepc`/`sepc`, `mcause`/`scause` and `mtval`/`stval` as appropriate for the kind (exception, interrupt, MRET, SRET).
- **State:** all CSRs listed above and the CSR stage record.
- **Upstream/downstream:** upstream commit bundle, `csr_unit` requests and lane 0 CSR sideband, trap write from `flush_model`, interrupt levels, `hart_id`; downstream the CSR read data, privilege/FP status, trap information to `flush_model`, interrupt/WFI status to the IRU, PMP and address-translation state to the cache/frontend/`g3_lsu_iface`.

**`or_trigger`**

- **Responsibility:** single debug trigger with native addressing (RISC-V Debug Specification 1.0 `mcontrol` field layout). `tselect` is hardwired to 0 and `tinfo` is 0x4 (CSRs at 0x7A0, 0x7A1, 0x7A2 and 0x7A5). It holds the trigger address, the match mode and size, the access type enables (`m`/`s`/`u`), the action bits (`mte`/`mpte`), and compares the head instruction's pc and address against the trigger. An execute match on the G0 instruction overrides a fetch exception as a breakpoint (cause 3, `tval` = pc); a data match is reported as `enabled_access[2:0]` to `g3_lsu_iface`, which suppresses the cache request and completes the access as an exception. The trigger CSR writes come from the SIH; the fetch compare also uses the trigger at the head of the pipeline.
- **State:** trigger address (64 bits), match control, access-type enables and `mte`/`mpte` bits.
- **Upstream/downstream:** upstream SIH trigger-CSR writes and privilege/delegation state; downstream `enabled_access[2:0]` to `g3_lsu_iface`, the fetch compare in `backend_top`, and the G0 exception path.
