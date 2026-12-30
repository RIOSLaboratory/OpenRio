# Module: OR_Cache L1 Data Cache / LSU

## 1. Revision

| Revision | Change Note | Author | Date |
|---|---|---|---|
| V1.0 | Initial version (corresponding to architecture spec v5 / RTL R3) | OR_Cache team | 2026/09/29 |
| V1.1 | Rewritten to match the latest architecture | OR_Cache team | 2026/12/29 |

## 2. Contents

- [Module: OR\_Cache L1 Data Cache / LSU](#module-or_cache-l1-data-cache--lsu)
  - [1. Revision](#1-revision)
  - [2. Contents](#2-contents)
  - [3. Overview](#3-overview)
    - [3.1 Key Features](#31-key-features)
    - [3.2 Key Parameters](#32-key-parameters)
    - [3.3 Abbreviations](#33-abbreviations)
  - [4. Top-Level Block Diagram](#4-top-level-block-diagram)
  - [5. Pipeline Stages](#5-pipeline-stages)
  - [6. Sub-Modules](#6-sub-modules)
    - [6.1 Integration Layer](#61-integration-layer)
    - [6.2 Address Generation, Translation and Alignment](#62-address-generation-translation-and-alignment)
    - [6.3 L1 Data Cache and Eviction](#63-l1-data-cache-and-eviction)
    - [6.4 Pipeline Control and Registers](#64-pipeline-control-and-registers)
    - [6.5 Store Buffer, Write Merge Buffer and Atomics](#65-store-buffer-write-merge-buffer-and-atomics)
    - [6.6 Load Queue and Load Data Path](#66-load-queue-and-load-data-path)
    - [6.7 Miss Handling](#67-miss-handling)
    - [6.8 Completion and Memory Ordering](#68-completion-and-memory-ordering)
    - [6.9 IO Path](#69-io-path)

## 3. Overview

OR_Cache is the memory unit of OR_BE: an L1 data cache (write-back, write-allocate) together with a store buffer, a load queue, miss handling, and address translation. BE supplies at most one memory request per cycle, in program order, on the `be_lsu_issue_valid / lsu_be_issue_ready` handshake. OR_Cache translates the address through its DTLB (a translation miss is sent to the external MMU as a page-table walk request), looks up the D cache and the write merge buffer, performs store-to-load forwarding, executes AMO and LR/SC, handles uncacheable accesses through the IO port, and returns results to BE over four independent channels: writeback (also called CDB in timing documentation), bypass, ROB done, and exception. All L1D writes go through the write merge buffer (WMB) and the E2 write pipeline, so a store, a successful SC, or an AMO changes the data cache only after it has been accepted into a WMB line and that line is installed. The integration module is the flat `cache_top`; page-table walking is the only memory function outside OR_Cache.

### 3.1 Key Features

- **Single admission point.** E1 arbitrates one item per cycle into the E1–E2 register and the single L1D SRAM port. Sources and priority: load-queue reissue (`load_p5`, `amo_p4`, `lr_p4`) > BE issue > WMB write > ISB read (`store_p4`, `sc_p4`).
- **Backpressure.** BE issue is held off while E1–E2 or the required queue cannot accept, when fewer than two MSHR entries are available for a read, when E2 stalls on a pending TMQ walk, or when the completion controller applies backpressure (BE writeback not ready or arbitration lost). There is no `lsu_store_buffer_full` signal.
- **Four pipeline stages, E1–E4.** E1–E4 are pure stages without request state. E2, E3 and E4 can stall. Requests waiting for a refill are held in the LQ, stores in the ISB; they re-issue from there on an MSHR-head notification and pass through E1–E3 again (a reissued read uses its saved physical address).
- **Completion latency.** Without stalls, an L1D (or WMB) hit with no forwarded bytes completes in E3 (3-cycle latency, two cycles after the E1 issue cycle). A load that merges ISB forwarding bytes completes in E4 (4-cycle latency, three cycles after issue). Reissued loads follow the same hit paths. A reissue that misses both L1D and WMB requests another refill.
- **L1 data cache.** 16 KiB, four-way set associative, 64-byte lines, 64 sets, virtually indexed and physically tagged (the set index lies inside the 4 KiB page offset). Write-back, write-allocate, per-set PLRU replacement updated on successful reads and completed WMB writes, one read/write port shared by all E1 sources. Separate Data RAM and Tag RAM arrays hold line data and {physical tag, valid, dirty}. Victim order: matching way, then invalid way, then PLRU victim; a dirty victim is handed to the E2–EVICT register before the install continues.
- **Write merge buffer (WMB).** Four complete-line entries, at most one per physical line. A clean entry is allocated by a read refill (line data from the DPB). A dirty entry is allocated by a write refill (DPB line merged with ISB bytes) or by E3 on an issued write whose line is not in the WMB (E3 base line merged with ISB bytes). The ISB merges bytes in place into an existing WMB line (`store_wmb_merge`). The WMB forwards its line to E2 combinationally (a WMB hit wins over an L1D hit as the base line), and its head installs into L1D through E1 and the E2 write pipeline.
- **Forwarding.** Store-to-load forwarding has two levels: in E2 the ISB compares the VA page offset at 8-byte granularity as a pre-filter; in E3 the physical address is confirmed. For each byte the youngest valid, non-faulted, non-cancelled matching older store wins. Forwarding does not require BE authorization. In E4 `ld_data_merge` overlays the forwarded bytes on the base line and `data_shape` formats the result.
- **Store buffer (ISB).** Four-entry FIFO for plain stores, SC, and AMO writes. ISB entries are allocated in E1, receive PA and IO attribute in E3, and accumulate overlapping bytes of older stores in the same aligned 64-bit physical region. A cacheable write issues only when its entry is at the ISB head, is authorized, and no unfinished older load has an unknown PA or targets the same aligned 64-bit region (a per-entry mask of older LQ slots, cleared as loads complete). A live plain store's ROB done can be sent once its PA and IO attribute are captured (oldest pending plain store first, without waiting to reach the ISB head), before its bytes reach L1D; the entry is freed at the head only after both ROB done is sent and the write is completed (WMB merge, WMB hand-off, refill write, or IO request acceptance).
- **Load queue (LQ).** Four-entry FIFO for loads, LR, and the read half of AMO. It records PA and IO attribute, tracks reissue after refill, IO read progress (`IO_WAIT`, `IO_RECEIVED`), and completion/fault. Only the LQ head is reclaimed, but a younger completed entry releases its ordering dependency immediately.
- **Miss handling.** Four MSHR entries in FIFO order, one per missed operation, with same-physical-line sharing: a younger miss joins the oldest matching request, and NoC responses are matched by a 2-bit initiator ID rather than by queue position. Four DPB line slots, one per MSHR slot. At the MSHR head a read initiator publishes a clean WMB line unless superseded. Each live read consumer is notified to reissue at the head. A write refill publishes a dirty WMB line and notifies the ISB, or notifies an ISB follower to reissue.
- **DTLB.** Sixteen-entry fully associative CAM with 4 KiB / 2 MiB / 1 GiB Sv39 pages. Each lookup checks page permissions (U/S, SUM/MXR, R/W/X), Svade A/D policy (A=0, or a write with D=0, raises a page fault; read cause 13, write/SC/AMO cause 15), the BE-decoded PMP table through the shared `or_pmp_checker`, and the 8-entry PMA table. A successful access carries a cacheable or IO attribute. A new translation can satisfy the waiting E2 lookup in the same cycle it is written. The DTLB is invalidated by a change of `satp`, effective privilege, SUM or MXR, by a change of the decoded PMP table when PMP is enabled, or at the start of an SFENCE.VMA sweep; translations survive `global_flush`.
- **TMQ.** One outstanding translation request. On `global_flush`, only speculative requests other than authorized plain-store walks are cancelled before MMU acceptance, while an accepted request keeps its slot and drains to its response; only live walks under the current DTLB configuration may fill the DTLB.
- **Atomics.** AMO, LR and SC are admitted in E1 only while the ISB is empty. BE serializes AMO and SC and issues them non-speculatively. LR may issue speculatively. After an AMO or SC is accepted, E1 blocks younger accesses until its ISB entry is released (the AMO's own LQ and ISB issues remain eligible). The AMO read half allocates LQ and ISB; on a hit E3 computes the new value with `amo_op` into the ISB entry and returns the old value on the writeback channel with ROB done. The LR reservation is kept in `l1d_control` on the physical line; SC checks it at the ISB head, returning 1 without a write on failure and 0 after the write is accepted on success. A reservation is cleared by any SC (successful or failed), by any accepted write to the reserved physical line, or by flush.
- **Alignment.** All accesses are naturally aligned. `misalignment_controller` checks before E1 admission: a misaligned load or LR raises cause 4, a misaligned store, SC or AMO raises cause 6. A misaligned request allocates only a fault pipeline item and is reported as an exception in E3. There is no split-access replay, and a page-crossing access faults.
- **FENCE / FENCE.I / SFENCE.VMA.** All three use one unified mechanism: E1 admits the fence only when the LQ, ISB and WMB are empty and prior L1D writes are complete. E2 then sweeps the whole L1D through `l1d_control` (256 positions, 64 sets × 4 ways); every valid dirty line is handed via the E2–EVICT register to the NoC and its dirty bit is cleared. SFENCE.VMA additionally invalidates the DTLB at sweep start. The fence completes when the scan is done, E2–EVICT is empty, and the NoC reports no writeback in flight; E3 then sends ROB done.
- **Completion.** `completion_controller` arbitrates writeback (CDB) plus ROB done and bypass among E3, E4, LQ and ISB results. Read-side completion (load, LR, AMO, SC) has priority over plain-store ROB done; the oldest request wins within a class, using the 5-bit age `{epoch_bit, self_tag}`. A normal read completion sends writeback and ROB done in the same cycle. Bypass is arbitrated independently of `be_lsu_writeback_ready`, and each ready read result is bypassed once, before or in the same cycle as its writeback acceptance. For a faulting tag, exception is the only completion output; ROB done and exception of the same tag are mutually exclusive, while different channels in the same cycle may belong to different instructions.
- **IO path.** An access allowed by PMA with the cacheable bit clear uses the IO port (`lsu_io_*`), one request outstanding at a time. `io_request_controller` orders ISB writes and LQ reads by the oldest pending IO operation. An IO read waits at the LQ head for BE authorization (`be_lsu_wakeup`) and an IO write waits at the ISB head; a store's ROB done may be sent earlier. An IO write completes when the request is accepted, and an IO read completes when BE accepts the writeback after the LQ captures the response. LR/SC/AMO require a cacheable PMA entry, so an atomic to an IO region raises an access fault.
- **Flush.** `global_flush` drops speculative pipeline items, cancels unauthorized plain stores and faulted entries in the ISB, cancels affected speculative entries in the LQ, marks speculative read consumers cancelled in the MSHR (suppressing an unaccepted shared request when no consumer survives, while an accepted read refill may still publish a clean line), and drains or cancels the TMQ walk. WMB entries, E2–EVICT dirty writebacks and DTLB translations survive flush.
- **Idle indication.** `cache_top` drives `idle` for sleep control when reset is deasserted, BE presents no issue, `global_flush` is deasserted, the E1–E2, E2–E3, E3–E4 and E2–EVICT registers are empty, the LQ, ISB, MSHR and WMB are empty, the TMQ has no pending walk, the DTLB is not invalidating, and the L1D control is in its normal state.

### 3.2 Key Parameters

| Parameter | Value | Description |
|---|---:|---|
| `LINE_W` | 512 | Cache-line width in bits (64 bytes), in `cache_top`, `e3`, `evict`, `ld_data_merge`, `data_shape`, `dpb` |
| `LINE_ADDR_W` | 50 | Physical line number width (`PA[55:6]`) on the NoC refill and eviction ports |
| `MSHR_ID_W` | 2 | NoC initiator ID width (four MSHR slots) |
| `N_PMP` / `N_PMA` | 16 / 8 | PMP entries (BE-decoded table) / data PMA entries |
| `XLEN` / `FLEN` | 64 / 64 | Integer / floating-point result width |
| `ROB_TAG_W` / `AGE_W` | 4 / 5 | Request tag width (`self_tag`) / age width including `epoch_bit` |
| `N_DTLB` | 16 | DTLB CAM entries |
| `PA_W` / `VPN_W` | 56 / 27 | Physical address width / Sv39 VPN width (`VA[38:12]`) |
| `SV39` | `4'd8` | `satp.MODE` value for Sv39 (Bare = 0) |
| `SET_COUNT` / `WAY_COUNT` / `LINE_BYTES` | 64 / 4 / 64 | L1D sets / ways / line bytes (16 KiB) |
| `PA_BITS` | 56 | Physical address bits in the L1D |
| `MIN_READ_MSHR_SLOTS` | 2 | Minimum free MSHR entries, counting a head release in the same cycle, before a read is admitted |
| `N_ISB` | 4 | Number of ISB forwarding-candidate slots in E3 |
| `DEPTH` | 4 | Entry count of the ISB, LQ, MSHR and WMB FIFOs and the DPB line slots |
| `DEPTH` / `VPN_W` | 1 / 27 | TMQ entry count (single-entry tracker) / VPN width |
| `N_WMB` | 4 | WMB physical slots |
| `IO_REQ_READ` / `IO_REQ_WRITE` | `3'd0` / `3'd1` | IO request type encoding |
| `AMO_SUBOPS` | table | AMOSWAP, AMOADD, AMOXOR, AMOAND, AMOOR, AMOMIN, AMOMAX, AMOMINU, AMOMAXU, each in `.W` and `.D` (18 sub-ops) |

### 3.3 Abbreviations

| Term | Meaning |
|---|---|
| AGU | Address Generation Unit |
| AMO | Atomic Memory Operation |
| CDB | Name used in timing documentation for the read-result (writeback) path to BE (`lsu_be_writeback_*`); there is no CDB FIFO module |
| DPB | Data Pending Buffer, one line slot per MSHR entry holding NoC refill data |
| DTLB | Data Translation Look-aside Buffer |
| EVICT | Eviction stage that drives whole-line dirty writebacks from the E2–EVICT register to the NoC |
| IO | Uncacheable access path for PMA-allowed accesses with the cacheable bit clear |
| ISB | Integrated Store Buffer, serving plain stores, SC and AMO writes |
| LQ | Load Queue, serving loads, LR and the read half of AMO |
| LR / SC | Load-Reserved / Store-Conditional |
| MSHR | Miss Status Holding Register |
| NoC | Network-on-Chip port used for line refills and dirty-line writebacks |
| PLRU | Pseudo Least Recently Used |
| PMA | Physical Memory Attributes |
| PMP | Physical Memory Protection |
| PTW | Page Table Walk (outside OR_Cache, performed by the MMU) |
| ROB / SCB | BE reorder / scoreboard structure whose slot number is `self_tag`; `epoch_bit` is its allocation wrap bit |
| Sv39 / Svade | RISC-V 39-bit paging / software A-D management (A=0 or a write with D=0 raises a page fault) |
| TMQ | Translation Miss Queue, tracking the single outstanding translation request |
| VIPT | Virtually Indexed, Physically Tagged |
| WMB | Write Merge Buffer, four whole-line images awaiting installation into L1D |

## 4. Top-Level Block Diagram

![OR_Cache architecture diagram](OR_CACHE_ARCHITECTURE_VIEW.svg)

## 5. Pipeline Stages

| Stage | Name | Main Function | Owning Modules |
|---|---|---|---|
| E1 | Accept / arbitration / address access | Arbitrates one item per cycle into the E1–E2 register and the single L1D SRAM port with the priority LQ reissue > BE issue > WMB write > ISB read. Computes the VA with the AGU, checks natural alignment, reads the L1D SRAM by VA, and allocates the E1–E2 register plus an LQ entry (load, LR, AMO) or an ISB entry (store, SC, AMO). Enforces AMO/LR/SC serialization (ISB empty; after AMO/SC, younger accesses blocked until the ISB entry is released), read-side MSHR admission, fence admission and WMB same-cycle dequeue planning. | `e1`, `agu`, `misalignment_controller`, `e1_e2_reg` (→ [6.2](#62-address-generation-translation-and-alignment), [6.4](#64-pipeline-control-and-registers)) |
| E2 | Translate / lookup / write and sweep | Looks up the DTLB (on a miss requests a walk via TMQ and can use the response in the same cycle), the WMB and the L1D tags; selects the WMB line on a WMB hit, otherwise the L1D line; uses the saved PA for reissued reads. Decides E3 hand-off, MSHR allocation for a miss, or a fault. Drives the L1D write pipeline for a WMB head (way and victim selection, dirty victim to E2–EVICT, install) and the fence dirty-line sweep including DTLB invalidation for SFENCE.VMA. | `e2`, `dtlb`, `l1d_sram` (`l1d_control`), `wmb`, `tmq`, `mshr`, `e2_e3_reg`, `e2_evict_reg` (→ [6.2](#62-address-generation-translation-and-alignment), [6.3](#63-l1-data-cache-and-eviction), [6.4](#64-pipeline-control-and-registers)) |
| E3 | Resolve / forwarding confirm / AMO / route | Consumes the base line selected in E2; confirms ISB forwarding by PA; writes PA and IO attribute into LQ or ISB; completes a hit without forwarding (writeback + ROB done), or passes a forwarded load to E4, or releases a missed load to the LQ. Executes AMO-OP and returns the old value, completes LR, captures SC and store metadata, hands an issued write to the WMB, reports exceptions, and completes a fence. Holds E2–E3 under E4, completion or WMB backpressure. | `e3`, `amo_op`, `isb`, `lq`, `wmb`, `wmb_allocation_controller`, `completion_controller`, `e2_e3_reg`, `e3_e4_reg` (→ [6.4](#64-pipeline-control-and-registers), [6.5](#65-store-buffer-write-merge-buffer-and-atomics), [6.8](#68-completion-and-memory-ordering)) |
| E4 | Forward merge / shape | Merges ISB forwarding bytes into the base line in the 8-byte region selected by `PA[5:3]` (8-bit byte mask), extracts and extends the load result (integer sign/zero extension, FP NaN-box), sends writeback + ROB done, marks the LQ entry done and releases E3–E4. Stalls on completion-controller backpressure. | `e4`, `e3_e4_reg`, `ld_data_merge`, `data_shape`, `completion_controller` (→ [6.4](#64-pipeline-control-and-registers), [6.6](#66-load-queue-and-load-data-path)) |

Each stage carries one operation and does not retain state beyond the E1–E2, E2–E3 and E3–E4 registers. A register can accept a new payload in the same cycle the next stage hands off, finishes or drops the current one. Waiting reads live in the LQ (reissued at the LQ head with the saved PA when the MSHR head has received its response), and waiting writes live in the ISB (reissued from MSHR head notification). The MSHR/DPB refill, WMB publication, WMB write-out, fence sweep, IO requests and completions proceed independently of the E1–E4 flow. Within OR_Cache architectural state changes only when an ISB-head write is accepted by the WMB or the IO port and when the WMB installs a line into L1D.

Side paths that are not E1–E4 stages are described by the same context phases: Cache-Write (WMB head → E1 → E2 WRITE_LOOKUP → WRITE install), Evict (E2–EVICT → NoC), PTE-Req (TMQ → MMU), Refill-Read and Refill-Write (MSHR → DPB → WMB → LQ/ISB notification), Load-IO (LQ → IO port → completion), Store (ISB head → WMB merge/hand-off or L1D read → WMB/IO), and Store-Done (ISB ROB done).

## 6. Sub-Modules

Each sub-module description states its responsibility, owned state, and principal upstream/downstream connections. `cache_top` instantiates 26 direct submodules; `l1d_sram` contains `l1d_control`, `data_ram` and `tag_ram`, and `dtlb` instantiates the shared checked block `or_pmp_checker`. The detailed behavior, interfaces and timing of each module are defined in the Cache module specifications and control contexts.

### 6.1 Integration Layer

**`cache_top`**

- **Responsibility:** OR_Cache integration layer. Instantiates the Cache modules and connects them to BE, the NoC, the MMU, the IO port, the PMA configuration and the PMP table, fans `global_flush` out to the relevant modules, and generates `idle`.
- **State:** None of its own beyond the submodules. `idle` is asserted when reset is deasserted, no BE issue request is present, `global_flush` is deasserted, the E1–E2, E2–E3, E3–E4 and E2–EVICT registers are empty, the LQ, ISB, MSHR and WMB are empty, the TMQ has no pending walk, the DTLB is not invalidating, and the L1D control is in NORMAL.
- **External boundary:** BE issue (`be_lsu_issue_valid`, `lsu_be_issue_ready`, `be_lsu_issue_pld`), BE completion (`lsu_be_writeback_*`, `lsu_be_bypass_*`, `lsu_be_rob_done_*`, `lsu_be_exception_*`), BE control (`be_lsu_wakeup_*`, `global_flush`), CSR context (`be_lsu_csr_satp/priv/sum/mxr`), `pmp_entries`, the NoC refill and eviction ports, the MMU request/response port, the IO request/response port, `pma`, `clk`, `rst_n` and `idle`. NoC, MMU and IO only return responses to post-reset requests after reset.

### 6.2 Address Generation, Translation and Alignment

**`agu`**

- **Responsibility:** Combinational address generation: `VA = imm_valid ? rs1 + imm : rs1`. The result is sampled in the same cycle by E1, the ISB and the misalignment controller.
- **State:** None. `XLEN = 64`.
- **Upstream/downstream:** BE issue payload → `agu` → E1, `misalignment_controller`, L1D SRAM address register.

**`misalignment_controller`**

- **Responsibility:** Checks natural alignment of the effective address before E1 admission, using `mem_funct3` for the access width. A misaligned load or LR yields cause 4; a misaligned store, SC or AMO yields cause 6. FENCE/FENCE.I/SFENCE.VMA never fault here. The fault is carried as a pipeline item and reported in E3.
- **State:** None.
- **Upstream/downstream:** BE issue payload and VA → `misalignment_controller` → `e1` (admission fault), E1–E2 fault payload.

**`dtlb`**

- **Responsibility:** Translates VA to PA with Sv39 (4 KiB, 2 MiB and 1 GiB leaves; Bare mode makes PA = VA). A 16-entry CAM searched by VPN prefix reports a miss to E2. Each lookup checks page permissions (U/S, SUM/MXR, R/W/X), the Svade A/D policy (A=0, or a write with D=0, raises a page fault; read cause 13, write/SC/AMO cause 15), the decoded PMP table through `or_pmp_checker` (lowest-numbered covering entry, lock and M/W/R bits; no match passes only in M mode), and the PMA table (accessibility, writability, and cacheability; an atomic requires a cacheable entry). The result is a PA with a cacheable or IO attribute, or a fault. A PTE written by the TMQ on a successful walk can satisfy the waiting E2 lookup in the same cycle. The whole DTLB is invalidated by `invalidate_dtlb` (start of an SFENCE.VMA sweep) or by a change of `satp`, effective privilege, SUM or MXR, or of the PMP table when PMP is enabled; invalidation has priority over lookup and suppresses fills from earlier walks. Translations survive `global_flush`.
- **State:** Per entry: valid, VPN, page level, and leaf PTE (PPN and permission/A/D bits); replacement pointer and the configuration snapshot used for invalidation (PMA/IO attributes are evaluated combinationally and not cached).
- **Upstream/downstream:** E2 VA and access information, CSR context, TMQ `write_pte`, `invalidate_dtlb` → `dtlb` → E2 (PA, hit/miss, IO attribute, fault), TMQ allocation request.

**`or_pmp_checker`** (inside `dtlb`)

- **Responsibility:** Shared PMP range and permission checker instantiated with `N_ENTRIES = N_PMP = 16`; it decides PMP access faults for a valid PA.
- **State:** None (the table is supplied from BE via `pmp_entries`).
- **Upstream/downstream:** `pmp_entries`, PA and access attributes → `or_pmp_checker` → `dtlb` (allow/fault).

**`tmq`**

- **Responsibility:** Tracks the single outstanding translation request. On E2 `pte_req` it captures the VPN and the operation identity and proposes the VPN to the MMU (`lsu_mmu_req_vld`); the request is accepted on `mmu_lsu_req_ready`. On `mmu_lsu_resp_vld` it delivers `pte_req_done` to E2 (with any applicable fault cause) and, for a usable non-fault PTE from a live walk under the current DTLB configuration, `write_pte` to install the leaf PTE and level into the DTLB. On `global_flush`, only speculative requests other than authorized plain-store walks are cancelled before MMU acceptance; an accepted walk retains its slot and drains until its response.
- **State:** Single entry: phase EMPTY / VALID (MMU request not yet accepted) / WAIT (accepted, awaiting response), VPN, operation identity, discard (invalidated/flushed) flag.
- **Upstream/downstream:** E2 `pte_req`, E2 `global_flush`/DTLB invalidation, MMU response → `tmq` → MMU request, DTLB `write_pte`, E2 `pte_req_done`.

### 6.3 L1 Data Cache and Eviction

**`l1d_sram`**

- **Responsibility:** The VIPT L1D storage wrapper: 64 sets, four ways, 64-byte lines, one read/write port shared by E1 sources (BE-issued reads use VA; WMB writes, ISB accesses and LQ reissues use PA). It registers the access address on acceptance and the write way from `l1d_control`, and holds address and selected way while an access is stalled. It integrates `l1d_control`, `data_ram` and `tag_ram`.
- **State:** Access address register, selected write way, and the child arrays (lines, tags, valid/dirty, PLRU, LR reservation, FSM state).
- **Upstream/downstream:** E1 arbitration grant and requests from `e2`/`isb`/`lq`/`wmb` → `l1d_sram` → E2 lookup result (hit/miss, whole matching line), E2 read data.

**`l1d_control`**

- **Responsibility:** Controls Data RAM and Tag RAM.
  - **Lookup:** Compares the request's physical tag with the valid tags of the selected set and returns hit/miss plus the whole matching line. Updates per-set PLRU on successful reads and completed WMB writes.
  - **Write path:** On `cache_write_p1` it starts WRITE_LOOKUP from the registered PA and the incoming line and dirty state; it selects the way as matching way, else invalid way, else PLRU victim; for a valid dirty victim it supplies the victim line and physical line address (stored tag plus set index) to the E2–EVICT register and holds them until accepted. On `cache_write_p2` it enters WRITE; on `cache_write_done` it writes the incoming line, tag, valid and dirty into the selected way and returns to NORMAL (a write hit sets dirty = existing dirty OR WMB dirty; a miss installs the WMB dirty bit).
  - **LR/SC reservation:** Saves the LR line PA on `reserve_lr`, supplies reservation-match to the ISB, and clears the reservation on `clear_reservation`, `sc_failed` or `global_flush`.
  - **Fence sweep:** On `fence_p2` enters SWEEP and visits the 256 set/way positions, supplying the current valid dirty line and PA to E2 and clearing its dirty bit on `fence_evict_dirty`; `fence_next_line` moves the scan pointer; `fence_p3` (or cancel) returns to NORMAL.
- **State:** FSM NORMAL / WRITE_LOOKUP / WRITE / SWEEP; access tag/set/way registers; PLRU bits; LR reservation (valid and line PA); fence scan pointer.
- **Upstream/downstream:** E2 (`cache_write_*`, `fence_*`, `reserve_lr`, reads), ISB (`clear_reservation`, `sc_failed`, reservation check), `global_flush` → `l1d_control` → Data/Tag RAM, E2 lookup result and eviction capture.

**`data_ram`**

- **Responsibility:** Stores 64 sets of four 512-bit cache lines; a set read returns the lines of all four ways, and a write replaces the whole line of the selected set and way. Driven only by `l1d_control`.
- **State:** 64 × 4 × 512-bit line array.
- **Upstream/downstream:** `l1d_control` read/write controls → `data_ram` → E2 read data, `ld_data_merge` base line (via E2–E3).

**`tag_ram`**

- **Responsibility:** Stores the physical tag, valid bit and dirty bit of every line; a set read returns the metadata of all four ways, aligned with the Data RAM read; `l1d_control` supplies metadata updates.
- **State:** 64 × 4 tag/valid/dirty entries.
- **Upstream/downstream:** `l1d_control` → `tag_ram` → `l1d_control` compare and E2 lookup result.

**`e2_evict_reg`** (E2–EVICT pipeline register)

- **Responsibility:** Captures the physical line address and complete line of a dirty victim on `evict_dirty` or `fence_evict_dirty`, holds them under NoC backpressure until `evict_done`, and can accept a new payload in the cycle the old one is accepted. Dirty writebacks survive `global_flush`.
- **State:** FSM EMPTY / VALID; line address, 512-bit line.
- **Upstream/downstream:** E2 `evict_dirty`/`fence_evict_dirty` → `e2_evict_reg` → `evict`.

**`evict`**

- **Responsibility:** Drives the NoC dirty-line writeback (`lsu_noc_evict_vld`, `lsu_noc_evict_pa_line`, `lsu_noc_evict_data`) whenever the E2–EVICT register is valid, and releases the register with `evict_done` on `noc_lsu_evict_ready`. It decouples L1D installation and fence sweep from NoC write-back backpressure.
- **State:** None of its own (the payload is in `e2_evict_reg`).
- **Upstream/downstream:** `e2_evict_reg` → `evict` → NoC; NoC ready → `evict_done` → E2/E2–EVICT.

### 6.4 Pipeline Control and Registers

**`e1`**

- **Responsibility:** Arbitrates E1 access and E1–E2 admission among load-queue reissue, BE issue, WMB write and ISB read. It backpressures BE issue while E1–E2 or the required queue cannot accept. It holds L1D read requests when fewer than `MIN_READ_MSHR_SLOTS = 2` MSHR entries are available, counting a head entry released in the same cycle. AMO, LR and SC are admitted only while the ISB is empty; after AMO or SC acceptance younger accesses are blocked until its ISB entry is released. Fences are admitted once the LQ, ISB and WMB are empty and prior L1D writes are complete. It resolves the WMB same-cycle dequeue eligibility with three plans (no dequeue, normal-priority allocation with dequeue, or an E3-only grant that makes dequeue feasible) and issues the corresponding grants.
- **State:** None. Events out include `misaligned`, `load_p1`, `store_p1`, `amo_p1`, `lr_p1`, `sc_p1`, `fence_p1`, and the grant events to `lq`, `isb` and `wmb`.
- **Upstream/downstream:** BE issue, `lq`, `isb`, `wmb`, `e2`, `memory_order_controller`, MSHR availability → `e1` → E1–E2 register, L1D SRAM, LQ/ISB allocation.

**`e2`**

- **Responsibility:** Completes address routing for the E1–E2 item: DTLB lookup, WMB and L1D lookup, base-line selection (WMB hit wins), and the decision between E3 hand-off, MSHR allocation for a refill, or fault. It releases E1–E2 and allocates the E2–E3 payload. It stalls for unresolved translation, E3 backpressure, allocation-slot availability, or a dirty victim that E2–EVICT cannot accept. It runs the L1D write path (`cache_write_p2`, `cache_write_done`, `evict_dirty`) and, for a fence, the dirty-line sweep (`fence_p2`, `fence_next_line`, `fence_evict_dirty`, `fence_p3`) and DTLB invalidation (`invalidate_dtlb`). A flushed item with an accepted MMU walk holds E1–E2 until that response drains.
- **State:** None. Events out include `pte_req`, `translation_fault`, `exception_p1`, `read_refill_req`, `write_refill_req`, `load_p2`/`store_p2`/`amo_p2`/`lr_p2`/`sc_p2`, `load_p6`/`store_p5`/`amo_p5`/`lr_p5`/`sc_p5`, the `*_cache_miss_reissued` events, `reserve_lr`, `cache_write_p2`, `cache_write_done`, `evict_dirty`, `fence_p2`, `invalidate_dtlb`, `fence_next_line`, `fence_evict_dirty`, `fence_p3`.
- **Upstream/downstream:** E1–E2 item, `dtlb`, `wmb`, `l1d_sram`, `tmq`, `mshr`, `wmb_allocation_controller`, `global_flush` → `e2` → E2–E3 register, E2–EVICT register, L1D writes, MSHR/TMQ requests, DTLB invalidation.

**`e3`**

- **Responsibility:** Consumes the E2–E3 item (translation, base line, operation identity) and dispatches its actions: capture PA and IO attribute into the LQ or ISB; confirm ISB forwarding and pass a forwarded load to E4 (`load_p3`); complete a hit without forwarding (`done_no_forwarding`: writeback + ROB done, LQ done); release a read miss to the LQ (`load_cache_miss`, `lr_cache_miss`, `amo_cache_miss`) or a non-cacheable load to the Load-IO path (`load_io_capture`); capture store/SC metadata (`store_p3`, `sc_p3`); feed the base line to `amo_op`, capture the AMO new value in the ISB (`store_issue`), return the old value with ROB done (`amo_read_done`) and complete the read half (`amo_read_end`); complete LR (`lr_done`); hand an issued write to the WMB (`store_wmb_handoff`) or accept a WMB in-place merge release (`late_merge_release`); report exceptions (`exception_done` with `read_exception`/`write_exception` to the LQ/ISB); complete a fence (`fence_done`). It holds E2–E3 while E4, completion or WMB applies backpressure.
- **State:** None. `N_ISB = 4` forwarding-candidate mask bits for the ISB entry.
- **Upstream/downstream:** E2–E3 item (carrying the E2-selected base line), ISB forwarding bytes/mask, `lq`, `isb`, `completion_controller`, `wmb_allocation_controller` → `e3` → E3–E4 register, LQ/ISB updates, WMB allocation, completions.

**`e4`**

- **Responsibility:** Completes a forwarded load from the E3–E4 payload: the merged line from `ld_data_merge` is shaped by `data_shape`, and `done_with_forwarding` sends writeback + ROB done, marks the LQ entry done and releases E3–E4. It stalls while the completion controller applies backpressure.
- **State:** None.
- **Upstream/downstream:** E3–E4 payload, `ld_data_merge`, `completion_controller` → `e4` → writeback/bypass channels, LQ done.

**`e1_e2_reg`**

- **Responsibility:** Holds the first-issue metadata (VA, op identity, fault for misaligned) on `load_p1`, `store_p1`, `amo_p1`, `lr_p1`, `sc_p1`, `fence_p1` or `misaligned`; on a reissue (`load_p5`, `amo_p4`, `lr_p4`, `store_p4`, `sc_p4`) captures PA and queue metadata; on `cache_write_p1` stores the incoming WMB line, PA and dirty state. It holds the payload under an E2 stall and can accept a new payload in the cycle E2 finishes it. On `global_flush` it drops a speculative payload immediately, unless an accepted MMU response is still being drained; WMB writes survive.
- **State:** FSM EMPTY / VALID; payload register.
- **Upstream/downstream:** `e1`, `lq`, `isb`, `wmb` → `e1_e2_reg` → `e2`.

**`e2_e3_reg`**

- **Responsibility:** Captures PA, IO and lookup metadata and the selected line from E2 on `load_p2`, `store_p2`, `amo_p2`, `lr_p2`, `sc_p2` and the reissue hand-offs `load_p6`, `amo_p5`, `lr_p5`, `store_p5`, `sc_p5`; captures fault metadata on `exception_p1` or `translation_fault`, and fence metadata on `fence_p3`. It holds the payload under an E3 stall, accepts a new payload in the cycle the current one is released or dropped, and drops a speculative payload on `global_flush`.
- **State:** FSM EMPTY / VALID; payload register.
- **Upstream/downstream:** `e2` → `e2_e3_reg` → `e3`.

**`e3_e4_reg`**

- **Responsibility:** Captures from E3 on `load_p3` the selected cache line, the ISB forwarding bytes and mask, and the load metadata. It holds the payload under an E4 stall, accepts a new payload in the cycle the current one is released or dropped, and drops a speculative payload on `global_flush`.
- **State:** FSM EMPTY / VALID; payload register.
- **Upstream/downstream:** `e3` → `e3_e4_reg` → `e4`.

### 6.5 Store Buffer, Write Merge Buffer and Atomics

**`isb`**

- **Responsibility:** Four-entry FIFO for plain stores, SC and AMO writes.
  - **Allocation and metadata:** Allocated by E1 (`store_p1`, `sc_p1`, `amo_p1`) with VA and store bytes (or SC write bytes). It can accept a new tail allocation in the same cycle it reclaims the head, even when starting full. E3 writes PA and IO attribute (`capture_store_metadata`, or PA for SC/AMO); `store_issue` captures the AMO-OP new value.
  - **Accumulation:** For overlapping bytes in the same aligned 64-bit PA region (`PA[55:3]`) of an older entry, the current store's bytes take priority where its mask is set.
  - **Ordering and issue:** A cacheable write issues only at the FIFO head, authorized, and with no unfinished older load whose PA is unknown or targets the same aligned 64-bit region. A load marked done releases its dependency. The ISB checks the WMB before issuing a read to the L1D; it holds PA, bytes and mask until the WMB accepts them.
  - **Write completion:** WMB in-place merge (`store_wmb_merge` with `late_merge_release` to E3), E3 hand-off (line allocated in the WMB), MSHR write-refill publication (`publish_refill_write` notifies the ISB), or IO request acceptance. An MSHR write follower returns to VALID on `store_reissue` with its data and any saved SC result.
  - **ROB done:** A live plain store with PA and IO attribute captured sends ROB done when it wins completion arbitration, independently of write completion. An AMO's ROB done is recorded on `amo_read_done`.
  - **Release:** The head entry frees on `store_complete` when ROB done has been sent and the write is completed. An SC returns its result on the writeback channel with ROB done on `sc_complete` (failure) or after the write path (`sc_passed`, `store_wmb_merge`/hand-off/refill write).
  - **Forwarding:** E2 VA page-offset pre-filter (8-byte granularity), E3 PA confirmation; supplies the accumulated bytes and mask of the youngest valid, non-faulted, non-cancelled matching entry; authorization is not required for forwarding.
  - **Flush:** Immediately marks unauthorized plain stores and faulted entries cancelled and cancels their pending ROB done; they wait for FIFO-head reclamation. Authorized non-faulting entries continue their memory-side work.
- **State:** Per entry: phase EMPTY / VALID / ISSUED, tag, class, size, authorization, data and accumulated bytes/mask, VA and PA (plus IO attribute), SC passed/failed result, fault/cancelled flags, ROB-done-sent and write-completed flags, older-LQ-slot mask. Head/tail/count pointers.
- **Upstream/downstream:** E1 allocation, BE wakeup (plain-store authorization), E3 metadata/AMO, LQ completion (dependency release), WMB (`store_wmb_merge`, hand-off) and MSHR notifications, completion controller, `l1d_control` (reservation check/clear), IO port (`emit_io_write_req`).

**`wmb`**

- **Responsibility:** Four-entry FIFO of complete cache-line images (512-bit line, physical line address, dirty bit), at most one entry per physical line.
  - **Allocation:** `publish_refill_read` allocates a clean line from the MSHR line address plus DPB data. `publish_refill_write` and E3 `store_wmb_handoff` receive PA, store bytes and mask from the ISB plus a base line from the DPB or E3, merge the bytes and allocate a dirty line.
  - **In-place merge:** `store_wmb_merge` updates the matching line in place and marks it dirty; if the merged head is also handed to E1 in the same cycle, the outgoing image and dirty state include that merge.
  - **Lookup/bypass:** E2 lookup returns the matching line in the same cycle, including a line being allocated or merged in that cycle.
  - **Dequeue:** E1 grants the head on `cache_write_p1` (E1–E2 accepts); the complete line, PA and dirty state transfer to E1–E2 and the entry frees, so a same-cycle dequeue can free a slot for a new allocation.
- **State:** Per entry: phase EMPTY / VALID, line image, line PA, dirty; head/tail/count.
- **Upstream/downstream:** MSHR/DPB publications, ISB merge and E3 hand-off → `wmb` → E2 lookup, E1–E2 on `cache_write_p1`; `wmb_allocation_controller` grants allocations.

**`wmb_allocation_controller`**

- **Responsibility:** Grants at most one WMB line allocation per cycle among three sources, in priority order: MSHR read refill, MSHR write refill, E3 write hand-off. A grant requires the WMB to accept the line and, for a store, its ISB data and mask. Using three plans (no dequeue, normal-priority dequeue, or an E3-only grant that enables a same-cycle dequeue) it coordinates with E1's dequeue decision; a blocked hand-off remains at its source. If the WMB already holds the target line, a new allocation for that line waits until the existing item leaves.
- **State:** None. `N_WMB = 4`.
- **Upstream/downstream:** `cache_write_p1`, MSHR and E3 requests → `wmb_allocation_controller` → `read_allocate_grant`, `write_allocate_grant`, `e3_allocate_grant`.

**`amo_op`**

- **Responsibility:** Combinational AMO datapath. It takes the required bytes from the hit base line and the operand from BE, extracts the old value according to `.W`/`.D`, truncates the operand, applies AMOSWAP, AMOADD, AMOXOR, AMOAND, AMOOR, AMOMIN, AMOMAX, AMOMINU or AMOMAXU, shifts the result to the address offset, and outputs the new bytes with their mask into the allocated ISB entry. The old value is returned through `data_shape`.
- **State:** None.
- **Upstream/downstream:** E3 base line, BE operand, ISB write-half entry → `amo_op` → ISB entry (new value), completion path (old value).

### 6.6 Load Queue and Load Data Path

**`lq`**

- **Responsibility:** Four-entry FIFO for loads, LR and the read half of AMO.
  - **Allocation:** E1 `load_p1` / `lr_p1` / `amo_p1`.
  - **Metadata:** E3 `capture_load_metadata` (or the AMO/LR capture) records PA and IO attribute.
  - **Reissue:** `lq_reissue` from the MSHR head marks a live entry NOT_ISSUED, retaining its saved PA and age; at the FIFO head it reissues to E1 (`load_p5`, `amo_p4`, `lr_p4`). A cacheable read may issue speculatively.
  - **Completion:** `done_no_forwarding`, `done_with_forwarding`, `lr_done` and `amo_read_end` mark the entry done; `read_exception` records a fault. Only the FIFO head is reclaimed; a younger completed entry releases its ordering dependency early.
  - **IO read:** An authorized IO load at the FIFO head with no older pending IO store emits an IO read request (`load_io_p1`) and moves to IO_WAIT. On the response (`load_io_p2`) it captures the data in IO_RECEIVED and returns the shaped result on the writeback channel with ROB done on `load_io_done`.
  - **Flush:** Marks affected speculative entries cancelled and suppresses reissue; a cancelled head may be reclaimed in the flush cycle, other cancelled entries wait for FIFO-head reclamation.
- **State:** Per entry: phase EMPTY / ISSUED / NOT_ISSUED / IO_WAIT / IO_RECEIVED / DONE (faulted counts as done), operation identity, VA and PA (plus IO attribute), size and `rd_is_fp`, older-slot mask, IO response data, fault, completion/bypass-seen flags. Head/tail/count.
- **Upstream/downstream:** E1 allocation, BE wakeup (IO-read authorization), E3 metadata/completion, `l1d_control` (reissue access), MSHR `lq_reissue`, `io_request_controller` (request/response), completion controller.

**`ld_data_merge`**

- **Responsibility:** Combinational merge for E4. Selects the 64-bit region within the line by `PA[5:3]` and overlays ISB forwarding bytes where the 8-bit byte mask is set; outputs the 512-bit merged line to `data_shape`.
- **State:** None. `LINE_W = 512`.
- **Upstream/downstream:** E3–E4 base line, ISB forwarding bytes/mask, PA → `ld_data_merge` → `data_shape`.

**`data_shape`**

- **Responsibility:** Combinational result extraction for E3 and E4 in parallel. Starting at `PA[5:0]`, extracts N bytes from a resident or merged line and produces the 64-bit result: LB, LH, LW, LR.W and AMO.W sign-extend; LBU, LHU, LWU zero-extend; FLW fills the upper 32 bits with ones; 64-bit accesses pass through. Both E3 and E4 can submit in the same cycle.
- **State:** None. `XLEN = 64`, `FLEN = 64`, `LINE_W = 512`.
- **Upstream/downstream:** E3 lookup data and E4 merged line → `data_shape` → completion (writeback/bypass data).

### 6.7 Miss Handling

**`mshr`**

- **Responsibility:** Four-entry FIFO, one entry per missed memory operation. E2 `read_refill_req` (load, LR, AMO read) or `write_refill_req` (store, AMO write, SC write) allocates an entry, or joins the oldest matching request for the same physical line. The MSHR emits the NoC line request with a 2-bit initiator ID (`emit_refill_req`) when the NoC accepts it, and receives the response by ID (`refill_read_p2`, `refill_write_p2`), which writes the line into the DPB slot(s) of the sharing entries. Responses are matched by initiator ID regardless of FIFO position; a follower allocated in the response cycle, or after the response already arrived, enters RECEIVED directly. At the FIFO head, a read initiator publishes a clean WMB entry (`publish_refill_read`) unless a newer dirty line image accepted via `store_wmb_handoff` or `store_wmb_merge` has superseded the refill. Each live read consumer still receives `lq_reissue` at the head. A write initiator notifies the ISB (`publish_refill_write`) for a dirty WMB allocation merging its bytes, or an ISB write follower receives `store_reissue`. The entry and DPB slot free on `refill_read_done` / `refill_write_done`. On `global_flush`, speculative read consumers are marked cancelled; an accepted request stays until its response is consumed and may publish a clean line; an unsent shared request is kept if any member survives and suppressed if all consumers are cancelled; cancelled entries reclaim in FIFO order. NoC ordering: a read must not overtake a writeback of the same physical line (oldest unsent read line versus E2–EVICT content), and any in-flight writeback blocks a new read.
- **State:** Per entry: phase EMPTY / VALID / WAIT / RECEIVED, line PA, initiator ID, operation/consumer identity, shared/cancelled/sent/superseded flags. `DEPTH = 4`.
- **Upstream/downstream:** E2 requests, NoC request/response, WMB grants/acceptance, LQ and ISB notifications, E2–EVICT, `global_flush` → `mshr` → NoC request, DPB writes, WMB publications, LQ/ISB notifications.

**`dpb`**

- **Responsibility:** Four 512-bit line slots, one per MSHR slot. A NoC response writes the line into the slot of every MSHR entry sharing the request, including a follower allocated in the same cycle. At MSHR-head publication the line is read from the head's slot and handed to the WMB (`publish_refill_read` or `publish_refill_write`).
- **State:** 4 × 512-bit line data (no FSM). `DEPTH = 4`, `LINE_W = 512`.
- **Upstream/downstream:** NoC `noc_lsu_resp_data`, MSHR sharing slots and head selection → `dpb` → `wmb` (allocation data).

### 6.8 Completion and Memory Ordering

**`completion_controller`**

- **Responsibility:** Arbitrates the completion outputs among E3, E4, LQ and ISB sources: the writeback channel (`lsu_be_writeback_valid/ready/pld`, "CDB"), ROB done (`lsu_be_rob_done_valid/tag`), bypass (`lsu_be_bypass_valid/pld`) and the exception channel (`lsu_be_exception_valid/pld`). Normal read completions are LQ, E3, E4 and ISB results; the read side (load, LR, AMO, SC) has priority over plain-store ROB done, and the oldest request wins within a class by the 5-bit age `{epoch_bit, self_tag}`. A normal read completion drives writeback and ROB done together. A faulting tag returns the exception as its only completion. Bypass is arbitrated independently of BE writeback readiness: each ready read result stays eligible until it wins bypass arbitration and is bypassed exactly once, before or in the same cycle as its writeback acceptance. The controller applies backpressure to the source when BE is not ready or the result loses arbitration, and grants the winning source one final accept notification; sources keep stalled or losing results.
- **State:** None of its own. `ROB_TAG_W = 4`, `AGE_W = 5`.
- **Upstream/downstream:** E3, E4, LQ, ISB results and `be_lsu_writeback_ready` → `completion_controller` → `lsu_be_writeback/rob_done/bypass/exception`; accept and bypass-seen notifications back to the sources.

**`memory_order_controller`**

- **Responsibility:** Enforces memory ordering for FENCE, FENCE.I and SFENCE.VMA. It signals E1 to hold fence admission while the ISB or WMB is non-empty or an L1D write is in progress (E1 additionally requires the LQ to be empty and L1D to be in NORMAL), treating all three instructions uniformly. The subsequent dirty-line sweep, DTLB invalidation for SFENCE.VMA, and writeback drain are carried out by E2, `l1d_control` and the MSHR/NoC.
- **State:** None.
- **Upstream/downstream:** ISB/WMB occupancy and L1D write-path state → `memory_order_controller` → `e1` (fence admission eligible).

### 6.9 IO Path

**`io_request_controller`**

- **Responsibility:** Arbitrates IO requests from the LQ (reads) and the ISB (writes) in program order of the oldest pending IO operation. A younger request is backpressured until it is the oldest and the IO port can accept. The selected request drives `lsu_io_req_vld/pa/wdata/type/mask`; only one IO request is outstanding at a time. An IO write completes when the request is accepted (`io_grant` to the ISB), and the read response is routed to the requesting LQ entry (`load_io_p2`). IO accesses take effect only after BE authorization.
- **State:** None (combinational; outstanding IO read tracking resides in `lq`). `IO_REQ_READ = 3'd0`, `IO_REQ_WRITE = 3'd1`.
- **Upstream/downstream:** LQ `load_io_p1`, ISB `emit_io_write_req`, BE wakeup (authorization) → `io_request_controller` → `lsu_io_req_*`; `io_lsu_req_rdy` and `io_lsu_resp_vld/rdata` → `io_request_controller` → LQ / ISB grants.
