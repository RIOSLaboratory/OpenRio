# Module: OR_MMU Shared MMU (L2TLB + PTW)

## 1. Revision

| Revision | Change Note | Author | Date |
|---|---|---|---|
| V1.0 | Initial version, covering the shared L2TLB, Sv39 page-table walker and its integration with the frontend and cache | OR_MMU team | 2026/12/29 |

## 2. Contents

- [Module: OR\_MMU Shared MMU (L2TLB + PTW)](#module-or_mmu-shared-mmu-l2tlb--ptw)
  - [1. Revision](#1-revision)
  - [2. Contents](#2-contents)
  - [3. Overview](#3-overview)
    - [3.1 Key Features](#31-key-features)
    - [3.2 Key Parameters](#32-key-parameters)
    - [3.3 Abbreviations](#33-abbreviations)
  - [4. Top-Level Block Diagram](#4-top-level-block-diagram)
  - [5. Translation Flow](#5-translation-flow)
  - [6. Sub-Modules](#6-sub-modules)
    - [6.1 Integration in or\_core\_top](#61-integration-in-or_core_top)
    - [6.2 MMU\_Ctrl](#62-mmu_ctrl)
    - [6.3 or\_mmu](#63-or_mmu)
    - [6.4 First-Level Translation Clients](#64-first-level-translation-clients)

## 3. Overview

OR_MMU is the address-translation unit shared by instruction fetch and data access. It is not a complete first-level MMU: the frontend owns the instruction TLB and the cache owns the data TLB, while OR_MMU provides the second-level TLB (L2TLB) and a hardware Sv39 page-table walker (PTW) behind them. Instruction and data translations therefore share one L2TLB and one walker, and at most one translation is processed at a time.

The translation hierarchy has two levels. FE's `ITLB` and Cache's `dtlb` are 16-entry fully associative first-level TLBs that answer most lookups without reaching OR_MMU. On an L1 miss the requester sends a 27-bit VPN to `MMU_Ctrl`, which arbitrates between FE and Cache (Cache has fixed priority), records which requester owns the translation, sign-extends the VPN and issues one request to `or_mmu`. `or_mmu` first looks up its 16-entry L2TLB. A hit returns the cached leaf result; a miss performs a serial Sv39 walk from the root page table in `satp.PPN`, reading one 8-byte PTE per level through the shared NoC. The walker returns the raw leaf PTE fields, the page level and page/access fault flags. Permission checks, A/D checks and the final TLB fill are performed by the requesting L1 TLB.

OR_MMU never writes page tables and never updates A/D bits (Svade). Page-table reads use the core's shared tagged NoC through `NoC_arb`; there is no private MMU memory port. `MMU_Ctrl` and `or_mmu` are instantiated in `or_core_top` beside `or_fe_top`, `cache_top`, `NoC_arb`, `or_access_config`, `or_io_arb` and `or_sleep_ctrl`.

### 3.1 Key Features

- Shared L2TLB plus Sv39 page-table walker for instruction and data translations; `MMU_Ctrl` merges the two requesters, with fixed Cache priority when both request in the same cycle, and records the owner so that the single response is returned only to the original requester
- Strictly one translation in flight: `or_mmu` accepts a new request only in `S_IDLE`, returns a one-cycle push response with no backpressure, and can accept the next request in the cycle after the response
- 16-entry fully associative L2TLB storing `vpn`, page level, ASID, global bit, `ppn`, raw permission bits and PBMT; page-size-aware VPN matching for 4 KiB, 2 MiB and 1 GiB pages; global entries match all ASIDs; on multiple matches the lowest index wins; replacement is round-robin
- Serial Sv39 walk over three levels (level 2 = 1 GiB, level 1 = 2 MiB, level 0 = 4 KiB); one 8-byte PTE read outstanding at a time, no transaction ID; the walker reads one 64-bit word from a 512-bit NoC line and never issues a cacheable line refill on its own
- Every PTE read address is checked as an S-mode, 8-byte, execute-free read against the shared decoded PMP table and PMA table before the read is issued. A PMP or PMA failure produces an access fault without a NoC read; PTE reads require accessible and cacheable PMA memory
- Structural PTE checks in the walker: `V=0`, `W=1` with `R=0`, reserved bits `[63:54]` non-zero, misaligned superpage, and non-leaf at level 0 produce a page fault; a PTE-read memory error (`m_resp_err`) produces an access fault. Faults are never installed in the L2TLB
- The walker returns raw leaf bits (`r`,`w`,`x`,`u`,`a`,`d`), `ppn`, level and `pbmt`; permission checks (R/W/X, U/SUM/MXR, A/D under Svade), canonical-VA checks and PMP/PMA checks of the actual fetch or data access remain in the FE ITLB and Cache DTLB
- `sfence_vma` invalidates the whole L2TLB in the same cycle, suppresses a same-cycle L2TLB hit and a same-cycle fill, and marks any in-flight walk stale so its response is still returned normally but its result is not filled. The requesting L1 TLB discards that response by its own epoch
- `or_mmu.idle` is exported to `or_sleep_ctrl`; OR_MMU has no JTAG, debug or configuration CSR interface. Its only control/configuration inputs are `satp`, `sfence_vma`, the decoded PMP table and the PMA table
- Not implemented in OR_MMU: Sv48/Sv57/Sv32, Svpbmt, Svnapot, Svadu/A-D hardware update, per-entry invalidation, translation timeouts, and page-table writes. Bits `[63:54]` of a PTE are reserved and must be zero, so a successful translation always returns PBMT = 0

### 3.2 Key Parameters

| Parameter | Value | Description |
|---|---|---|
| `L2T_N` | 16 | Number of L2TLB entries (localparam inside `or_mmu`, not an exposed module parameter) |
| `L2T_W` | 4 | L2TLB index width, `$clog2(L2T_N)` |
| L2TLB associativity | Fully associative, lowest index wins | All entries are compared on every lookup; no PLRU or way prediction |
| L2TLB replacement | Round-robin | 4-bit pointer advances on every successful fill |
| VPN width at requester boundary | 27 bit | `VA[38:12]`; sign-extended to 52 bit by `MMU_Ctrl` |
| ASID width | 16 bit | `satp[59:44]`; global entries match all ASIDs |
| PPN / physical address | 44 bit / 56 bit | Leaf `PPN = pte[53:10]`; walker output PA `[55:0]` |
| Page levels | 2 = 1 GiB, 1 = 2 MiB, 0 = 4 KiB | Sv39 walk starts at level 2 and descends to level 0 |
| PTE size | 8 bytes, naturally aligned | Address built as `{base, vpn_segment, 3'b000}` |
| PTE read data | 64-bit word from a 512-bit NoC line | Word index `walk_pa[5:3]` |
| PMP entries | 16 decoded entries, 86 bit each | Shared table; PTE read checked as S-mode 8-byte read |
| PMA segments | 8 segments, 92 bit each | Shared table; PTE read requires accessible and cacheable (`a && c`) |
| NoC tag width | 3 bit (8 tags) | Shared by write-back, DC refill, IC refill and PTW; default `NOC_TAG_W` of `or_core_top` |
| First-level TLBs | FE ITLB 16 entries; Cache DTLB 16 entries | Owned by FE and Cache; not part of OR_MMU |

### 3.3 Abbreviations

| Term | Meaning |
|---|---|
| MMU | Memory Management Unit |
| L1 TLB | First-level TLB: FE instruction TLB (`ITLB`) or Cache data TLB (`dtlb`) |
| L2TLB | Shared second-level TLB inside `or_mmu` |
| PTW | Page-table walker; also used for the request/response port toward OR_MMU |
| PTE | Page Table Entry |
| VPN / PPN / PA / VA | Virtual Page Number / Physical Page Number / Physical Address / Virtual Address |
| ASID / G | Address-space identifier (`satp[59:44]`) / global mapping bit (PTE bit 5) |
| `satp` | Supervisor Address Translation and Protection CSR |
| SFENCE.VMA | Supervisor fence for virtual memory; shared pulse that invalidates address-translation caches |
| Sv39 / Bare | 39-bit page-based virtual memory / translation disabled |
| Svade | A/D bits are not updated by hardware; a page fault is raised when A=0 or (store and D=0) |
| Svpbmt / Svnapot / Svadu | Sv39 page-based memory types / NAPOT translation contiguity / hardware A-D update (none are implemented in OR_MMU) |
| TMQ | Translation Miss Queue (FE request queue and Cache 1-entry miss queue) |
| PMP / PMA | Physical Memory Protection / Physical Memory Attributes |
| NoC | Network-on-Chip; the core's tagged 512-bit line interface to L2 memory |
| PTW (NoC class) | `NoC_arb` command class used for page-table reads, alongside WB, DC and IC |
| SUM / MXR / U / S / M | `mstatus.SUM`, `mstatus.MXR`; User / Supervisor / Machine privilege modes |
| IF / DF | Instruction-fetch / data-access cause classes (instruction page/access fault, load/store page/access fault) |

## 4. Top-Level Block Diagram

The OR_MMU top-level block diagram is not included in this revision. It is planned to be added in a future revision. Until then, §5 describes the translation phases and §6 describes the two OR_MMU modules and the first-level translation clients.

## 5. Translation Flow

OR_MMU is an event-driven translation engine rather than a classic instruction pipeline. Its six phases are:

| Phase | Name | Main Function | Owning Modules |
|---|---|---|---|
| 1 | Request arbitration | FE ITLB/TMQ and Cache DTLB/TMQ each present a VPN and valid; Cache has fixed priority when both request; the winner is accepted when `or_mmu` is idle and the owner is recorded | `MMU_Ctrl` |
| 2 | L2TLB lookup | Look up the registered VPN in the 16-entry L2TLB with page-size masking, current ASID and global bit; a hit or a non-canonical VPN goes directly to response; a miss starts a walk at level 2 from the current `satp.PPN` | `or_mmu` |
| 3 | PTE address check | Build the 8-byte-aligned PTE physical address and check it with the shared PMP/PMA logic as an S-mode read with no execute permission; deny produces an access fault without a NoC read, and the check stalls while `sfence_vma` is asserted | `or_mmu`, `or_pmp_checker`, `or_pma_pkg` |
| 4 | PTE read | Present the PTE address to `NoC_arb` as a PTW-class read request, reserve a shared tag, hold the request until accepted, wait for the word response; one read is outstanding at a time | `or_mmu`, `NoC_arb` |
| 5 | PTE classify and descend | A memory error is an access fault; structural PTE errors are page faults; a leaf produces the result and may be installed in the L2TLB; a non-leaf updates the walk base, level and accumulated global bit and returns to Phase 3 for the next level | `or_mmu` |
| 6 | Response routing | `or_mmu` drives a one-cycle push response with raw leaf fields, page level, PBMT and `pf`/`af`; `MMU_Ctrl` routes it to the recorded owner and encodes the requester-specific cause; the requester performs final permission/PMP/PMA checks and fills its L1 TLB or records the fault | `or_mmu`, `MMU_Ctrl`, FE `ITLB`/`TMQ`, Cache `dtlb`/`tmq` |

### 5.1 Request and Response Handshake

- A requester holds `req_vld` and its 27-bit VPN until it sees the grant (`fe_hsk_success` or `cache_hsk_success`). `or_mmu.req_ready` is high only in `S_IDLE`, so a request is accepted only when the engine is completely idle. The next request cannot be accepted while the response is being driven: the cycle sequence is accept (T), lookup (T+1), response (T+2), next accept (T+3).
- `MMU_Ctrl` is combinational on the request path except for one owner bit. `sel_cache = cache_req_vld`; FE is granted only when Cache is not requesting. The owner bit is updated on acceptance and is stable until the response has been routed.
- The response is asserted for exactly one cycle in `S_RESP`. There is no `resp_ready`: the requester must always accept it. The response carries `ppn[43:0]`, `lvl[1:0]`, raw permission bits `r/w/x/u/a/d`, PBMT and mutually exclusive `pf`/`af` flags.
- A walker miss checks the PTE address at every level (Phase 3), so each level takes one PMP/PMA check cycle plus the NoC request/response time. An L2TLB hit bypasses all PTE reads and responds two cycles after acceptance. Actual walk latency therefore depends on how many levels are read and on contention in `NoC_arb`.

### 5.2 PTE Reads and NoC Arbitration

- `or_mmu` issues one 8-byte PTE read address at a time. `NoC_arb` presents it as a 512-bit line read on the shared NoC, selects the 64-bit word indicated by `pa[5:3]` from the returned line, and forwards the error flag. PTW has lower priority than write-back and DC refill and shares a round-robin preference with ICache refill (`prefer_ptw_q`). A PTE read cannot use a line that has a pending write-back or an outstanding operation on the same line, and a full tag table blocks new requests.
- The walker holds its request stable until accepted and has no retry or timeout. A response with `m_resp_err` is treated as an access fault, taking priority over PTE decoding. A missing PMP permission or non-accessible/non-cacheable PMA region is detected before the NoC request and also produces an access fault.
- The L2TLB is filled only on a successful leaf return when no `sfence_vma` occurred during the walk and no `sfence_vma` is asserted in the fill cycle. `G` from all non-leaf descriptors is OR-accumulated into the leaf's global bit. Neither page faults nor access faults are cached.

### 5.3 sfence_vma and Context Changes

- `sfence_vma` is a single shared control pulse generated for `SFENCE.VMA` and `satp` writes. On the pulse, all 16 L2TLB valid bits are cleared in that cycle. A lookup in the same cycle cannot return a hit, and a leaf returned in the same cycle is not installed.
- A walk already in flight is not aborted: it finishes and returns its response normally, but `stale_q` prevents its result from being installed in the L2TLB. The requester discards the stale response using its own epoch logic (FE ITLB and Cache DTLB/TMQ both keep such state).
- `satp.MODE` is not decoded inside `or_mmu`; the BE CSR logic and the first-level TLBs decide between Bare and Sv39. The ASID used for L2TLB lookup and fill is the current `satp[59:44]`; the root PPN is sampled when a miss starts its walk. A `satp` write is expected to raise the shared `sfence_vma` pulse so that old translations are not reused.
- A non-canonical VPN check exists inside `or_mmu` as a defensive check and produces a page fault, but `MMU_Ctrl` sign-extends the 27-bit VPN to a canonical 52-bit value, so in the integrated core the canonical check is performed by the FE ITLB and Cache DTLB.

### 5.4 Fault Routing and Cause Encoding

- `or_mmu` reports only the fault class flags `resp_pf` and `resp_af`. `MMU_Ctrl` converts them to the requester-specific cause: FE receives cause 12 (instruction page fault) or 1 (instruction access fault); Cache receives cause 13 (load page fault class) or 5 (load access fault class). Cache's DTLB subsequently distinguishes load from store causes (13/15 for page faults, 5/7 for access faults).
- Page faults raised by the walker cover: `V=0`; `W=1` with `R=0`; PTE bits `[63:54]` non-zero; a misaligned superpage (2 MiB PPN low 9 bits non-zero, 1 GiB PPN low 18 bits non-zero); a non-leaf descriptor at level 0; and the defensive non-canonical VA case. Access faults cover a PTE-read PMP denial, a PMA region that is not accessible and cacheable, and a PTE-read bus error returned by the NoC.
- Permission faults (R/W/X, U, SUM, MXR), A/D faults (Svade) and PMP/PMA faults of the actual fetch or data access are not generated by OR_MMU; the L1 TLB produces them after receiving the leaf PTE bits and PPN.

## 6. Sub-Modules

### 6.1 Integration in or_core_top

The shared MMU consists of two modules instantiated in `or_core_top`: `u_mmu_ctrl` (`MMU_Ctrl`) and `u_mmu` (`or_mmu`). `or_core_top` connects them to the FE ITLB/TMQ, the Cache DTLB/TMQ, the shared NoC arbiter and the CSR/PMP/PMA state.

- **Responsibility:** wire the FE and Cache translation request/response ports into `MMU_Ctrl`, connect the single request/response port of `MMU_Ctrl` to `or_mmu`, feed `satp`, `sfence_vma`, the decoded PMP table and the PMA table to `or_mmu`, connect its PTE read channel to `NoC_arb`, and export the idle indication to `or_sleep_ctrl`.
- **State:** none in the integration itself. The only sequential state of the shared MMU is `or_mmu`'s L2TLB, walker FSM and result registers, plus the one-bit owner register in `MMU_Ctrl`.
- **Upstream:** FE `OR_FE_top` (`ITLB` + translation miss queue) and Cache `cache_top` (`dtlb` + `tmq`); decoded `pmp_entries` from `u_backend`; `satp` and `sfence_vma` from BE CSR handling; top-level `pma_base/pma_mask/pma_attr` arrays through `or_access_config`.
- **Downstream:** `or_mmu` response routing back to FE and Cache; `or_mmu` PTE read request/response to `NoC_arb`; `or_mmu.idle` to `or_sleep_ctrl`.

| Boundary | Request path | Response path |
|---|---|---|
| FE ↔ MMU_Ctrl | `ptw_req_vld`, `ptw_req_vpn[26:0]`; grant `fe_hsk_success` (also reported to FE as `walk_accept`) | `fe_resp_vld`, `ppn[43:0]`, `lvl[1:0]`, raw `x/u/a`, `fault` (`pf || af`), `cause[3:0]` (12 page, 1 access) |
| Cache ↔ MMU_Ctrl | `lsu_mmu_req_vld`, `lsu_mmu_req_vpn[26:0]`; grant `cache_hsk_success` | `cache_resp_vld`, reconstructed `cache_pte[63:0]`, `lvl[1:0]`, `fault`, `cause[4:0]` (13 page, 5 access) |
| MMU_Ctrl ↔ or_mmu | `mmu_req_fire`, `mmu_vpn[51:0]`; ready from `or_mmu` (`st_q == S_IDLE`) | `mmu_resp_vld`, `ppn[43:0]`, `lvl[1:0]`, raw permission bits, `pbmt[1:0]`, `pf`, `af` |
| or_mmu ↔ NoC_arb | `walk_valid`/`m_req_vld`, `m_req_pa[55:0]`; `walk_ready`/`m_req_rdy` | `walk_resp`/`m_resp_vld`, `walk_data[63:0]`/`m_resp_data`, `walk_err`/`m_resp_err` |

`or_access_config` is a combinational fan-out of the core's 8 PMA segments: the same `pma_cfg_t` table is driven to FE, Cache and the PTW (`ptw_pma`). `or_pmp_pkg` / `or_pmp_decode` in BE produce the single decoded 16-entry PMP table for FE, Cache and `or_mmu`. `NoC_arb` is shared by eviction write-back, DC refill, IC refill and PTW; only its PTW channel belongs to the translation flow.

### 6.2 MMU_Ctrl

- **Responsibility:** merge the FE and Cache translation requests into one request for `or_mmu`, give Cache fixed priority, latch which requester owns the translation, route the single response back to that owner, build the Cache PTE word and map the raw `pf`/`af` flags into requester-specific causes. It has no FSM, no parameters and no submodules.
- **State:** one bit, `owner_cache_q`, updated on `mmu_req_fire` to whether the accepted request came from Cache. It is reset to 0.
- **Upstream:** FE ITLB/TMQ (`fe_req_vld`, `fe_vpn[26:0]`), Cache DTLB/TMQ (`cache_req_vld`, `cache_vpn[26:0]`), and the response bundle from `or_mmu` (`mmu_resp_vld`, `ppn`, `r/w/x/u/a/d`, `pf`, `af`).
- **Downstream:** `or_mmu` (`mmu_req_fire`, `mmu_vpn[51:0]`, and the ready indication from `or_mmu`), FE response (`fe_resp_vld`, `fe_hsk_success`, `fe_cause[3:0]`), Cache response (`cache_resp_vld`, `cache_hsk_success`, `cache_pte[63:0]`, `cache_cause[4:0]`).
- **Behavior:** `sel_cache = cache_req_vld`. The selected 27-bit VPN is sign-extended to 52 bits (`{{25{vpn[26]}}, vpn}`). A handshake occurs only when the selected requester is valid and `or_mmu` accepts in `S_IDLE`; the owner bit is captured at that handshake. On response, only the recorded owner sees `resp_vld`. `cache_pte` is reconstructed as `{10'b0, ppn[43:0], 2'b0, d, a, 1'b0, u, x, w, r, 1'b1}` (V=1, G=0, RSW=0, PBMT=0). Cause mapping is: FE page 12 / access 1; Cache page 13 / access 5; no fault maps to 0.

### 6.3 or_mmu

- **Responsibility:** maintain the shared 16-entry L2TLB; answer lookups; on a miss run a serial Sv39 page-table walk from `satp.PPN` through the shared NoC; gate each PTE read with PMP/PMA checks; classify PTE-read errors and structural PTE problems; return the leaf PPN, page level, raw permission bits, PBMT and fault flags; invalidate/fill-suppress on `sfence_vma`; report `idle` to sleep control.
- **State:** L2TLB arrays of 16 entries (`valid`, `vpn[26:0]`, `lvl[1:0]`, `asid[15:0]`, `g`, `ppn[43:0]`, `perm[7:0]`, `pbmt[1:0]`); round-robin fill pointer `t_rr_q[3:0]`; walk registers `st_q[2:0]`, `vpn_q[26:0]`, `bad_va_q`, `lvl_q[1:0]`, `base_q[43:0]`, `g_acc_q`, `stale_q`; result registers `r_pf_q`, `r_af_q`, `r_ppn_q[43:0]`, `r_lvl_q[1:0]`, `r_perm_q[7:0]`, `r_pbmt_q[1:0]`. All are reset to zero on asynchronous active-low reset.
- **Upstream:** `MMU_Ctrl` (`req_fire`, `req_vpn[51:0]`, and `req_ready` back), BE CSR `satp[63:0]` and `sfence_vma`, decoded `pmp_entries` (`pmp_decoded_cfg_t`, 16 × 86 bit), and `pma` (`pma_cfg_t`, 8 × 92 bit).
- **Downstream:** `NoC_arb` PTE read channel (`m_req_vld`, `m_req_pa[55:0]`, `m_req_rdy`, `m_resp_vld`, `m_resp_data[63:0]`, `m_resp_err`); response bundle to `MMU_Ctrl` (`resp_vld`, `resp_ppn[43:0]`, `resp_lvl[1:0]`, `resp_pbmt[1:0]`, `resp_r/w/x/u/a/d`, `resp_pf`, `resp_af`); `idle` to `or_sleep_ctrl`.
- **Submodule/helper:** `or_pmp_checker` instance `u_pmp_checker` checks the PTE read address against the decoded PMP table (S-mode, 8 bytes, read only, no execute); `or_pma_pkg::pma_lookup` checks the same address against the 8 PMA segments for `a && c`. Both are combinational helpers shared with FE and Cache.

The walker FSM has six states:

| State | Main Function | Next State |
|---|---|---|
| `S_IDLE` | Clear `stale_q`; accept `req_fire` when idle and latch VPN, bad-VA flag and initialization values | `S_LOOK` on request |
| `S_LOOK` | Combinational L2TLB lookup using current ASID and page-size mask; bad VA produces page fault; hit loads result and goes to response; miss sets level 2, base to `satp.PPN`, clears accumulated global bit | `S_RESP` (hit or bad VA) or `S_CHECK` (miss) |
| `S_CHECK` | PMP and PMA check of the pending PTE physical address; holds while `sfence_vma` is asserted; failure sets access fault without reading memory | `S_REQ` when both checks pass, otherwise `S_RESP` |
| `S_REQ` | Present `m_req_vld` and the 8-byte-aligned PTE address; hold stable until `m_req_rdy` | `S_WAIT` on acceptance |
| `S_WAIT` | Wait for the 64-bit PTE word; `m_resp_err` sets access fault; otherwise apply structural checks; leaf loads result and optionally installs L2TLB entry with round-robin pointer advance; non-leaf updates base, level and `g_acc_q` | `S_RESP` (error, page fault, or leaf) or `S_CHECK` (descend) |
| `S_RESP` | Drive `resp_vld` for one cycle with the registered result | `S_IDLE` |

- **Lookup details:** a stored entry matches when its global bit is set or its ASID equals current `satp[59:44]`, and its VPN matches under the level mask (4 KiB: all 27 VPN bits; 2 MiB: VPN[26:9]; 1 GiB: VPN[26:18]). Lowest matching index wins. A fill only happens for a successful leaf when the walk is not stale and `sfence_vma` is low in the fill cycle.
- **PTE bit usage:** V[0], R[1], W[2], X[3], U[4], G[5], A[6], D[7], PPN[53:10], RSW[9:8] ignored by the walker, PBMT[62:61], reserved `[63:54]`. A successful leaf returns raw `r/w/x/u/a/d`; the L2TLB keeps G internally (G is not exposed on the response).
- **No timeout/retry:** the walker waits indefinitely for NoC response when a read has been accepted; there is no transaction ID and no error recovery beyond returning `pf`/`af` and returning to `S_IDLE`.

### 6.4 First-Level Translation Clients

The first-level TLBs are not submodules of OR_MMU, but they own the other half of the translation contract and determine what reaches OR_MMU.

- **`ITLB` + `TMQ` (FE):** 16-entry fully associative instruction TLB; lookup is combinational in S1. It checks canonical VA, X/U/A permission under the current privilege and SUM rule, fetch PMP(X) and fetch PMA (accessible and executable), and forwards the page-size-aware PPN. On a miss, it sends one 27-bit VPN request through the translation miss queue to OR_MMU; only one request is outstanding at a time. A normal response is installed round-robin; an exception response is staged as one pending fault and reported by a later lookup. `sfence` invalidates all entries and any staged fault; if a request is outstanding at `sfence`, its response is discarded. Fetch cacheability is taken from PMA; the `ptw_resp_pbmt` input is reserved in FE.
- **`dtlb` + `tmq` (Cache):** 16-entry fully associative DTLB storing translated Sv39 leaf PTEs (`vpn`, `pte`, `level`); the Cache also has a 1-entry translation miss queue. Translation is active only when `satp.MODE == Sv39` and privilege is not M. The DTLB checks canonical VA, page-size-aware VPN mask, R/W permission with MXR and SUM (`user_permission = priv==U ? leaf.U : (!leaf.U || sum)`), Svade A/D condition (`ad_fault = !leaf.A || (write && !leaf.D)`), and PMP/PMA of the actual data access; it maps page/access faults to load/store causes (13/15 and 5/7). A CSR-context change or `SFENCE.VMA` invalidates the whole structure; a stale TMQ response is not installed. The Cache TMQ obtains page-table entries through the external PTW port and carries its epoch for response filtering.

| Function | FE ITLB | Cache DTLB | OR_MMU (L2TLB + PTW) |
|---|---|---|---|
| First-level TLB storage (16 entries each) | Yes | Yes | — |
| Shared L2 TLB (16 entries) | — | — | Yes |
| Sv39 page-table walk | — | — | Yes (serial, levels 2→1→0) |
| PTE memory read through NoC | — | — | Yes (requests NoC_arb) |
| Structural PTE checks (`V`, `R/W`, reserved, superpage alignment, last-level leaf) | Reported to caller | Reported to caller | Yes |
| Non-canonical VA check | Yes | Yes | Defensive check only (MMU_Ctrl always presents canonical VPNs) |
| X/R/W/U/SUM/MXR permission checks | X, U, SUM | R/W, U, SUM, MXR | — |
| A/D check (Svade) | A required | A and D (write requires D) | — (no A/D write) |
| PMP check | Fetch PA (X) | Data PA (R/W) | PTE-read PA (S-mode, read, 8 B, no X) |
| PMA check | Fetch PA (accessible and executable) | Data PA (accessible; writable for stores; cacheable for atomics) | PTE-read PA (`a && c`) |
| Whole-TLB invalidation on `sfence_vma` / context change | ITLB entries, staged fault, outstanding response | DTLB entries, TMQ epoch | L2TLB valid bits, hit/fill suppression, stale flag |
| Cause encoding | 12 page / 1 access | 13/15 page, 5/7 access | Raw `pf`/`af`; `MMU_Ctrl` maps 12/1 for FE, 13/5 for Cache |
