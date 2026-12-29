# Cache RTL verification

The reviewed RTL comprises 30 Cache modules and three packages. This review covers the revised late WMB merge path and full Cache timing regression at the frozen configuration.

## Late WMB merge

Store.P5 and SC.P5 now use the selected E2 plan’s combined L1D/WMB hit. A WMB hit supplies the base line, including when both lookups hit. E2 uses the same P5 events for E1–E2 release and E2–E3 enqueue. [E2 hit selection](/work/home/reilly/workspace/openrios/src/core/cache/e2.sv:297)

On an accepted in-place merge, ISB sends `late_merge_release` with the slot and full byte PA. E3 releases the matching write without a new WMB grant. ISB records write completion so an SC held in P7 by writeback backpressure can complete later. [E3 release](/work/home/reilly/workspace/openrios/src/core/cache/e3.sv:362)

Integrated Store/SC tests use real NoC traffic to produce WMB-only hits. The store fixture checks Store.P5 at T6, accepted merge and E3 release at T7, no duplicate allocation, and final stored-byte readback. The SC tests check same-cycle completion and P7 retention under backpressure, plus reservation clearing and resident data readback. [Store regression](/tmp/openrios-cache-review/cache_top.timing-state.log:9) · [SC regressions](/tmp/openrios-cache-review/late_wmb_sc.timing.log)

Module tests check all three E2 plans across miss, L1D-only, WMB-only, and dual-hit cases, exact ISB slot and byte PA matching, and P7 completion for stores, AMOs, and SCs. [E2/E3 tests](/tmp/openrios-cache-pipeline/late_wmb_update/vectors/run.log) · [ISB/WMB tests](/tmp/openrios-cache-queues/late_merge/late.sim.log)

## BE bypass delivery

The completion controller sends a delivery pulse only to the source whose bypass tag and data are on the BE port. E2–E3, E3–E4, LQ and ISB use these pulses to record delivery for E3, E4, IO loads and SC, respectively. A ready result retains bypass eligibility after an arbitration loss. The writeback and bypass selectors apply the same priority to their respective eligible sets. [Winner feedback RTL](/work/home/reilly/workspace/openrios/src/core/cache/completion_controller.sv:241)

The SH-COMPLETE-E3-E4 fixture now checks the younger E3 result bypasses with its T5 writeback after losing to E4 at T4. In a separate E3/LQ contention fixture, a real IO response and a younger cache hit become ready together across the ROB tag wrap. Both writeback-ready and writeback-stalled variants pass on the rebuilt RTL. The previous RTL misses the younger bypass in both variants. [E3/LQ regression](/tmp/openrios-cache-review/bypass_retry.revised.log) · [Previous RTL comparison](/tmp/openrios-cache-review/bypass_retry.baseline.log)

Focused simulation checked 3,072 arbitration combinations and verified that pipeline replacement clears delivery history. Directed ISB and LQ simulations checked retry after loss, single delivery, and slot reuse after wrap and reset. [Arbiter and pipeline tests](/tmp/cache_bypass_revision_test.log) · [ISB test](/tmp/openrios-cache-queues/bypass_delivery/isb.sim.log) · [LQ test](/tmp/openrios-cache-queues/bypass_delivery/lq.sim.log)

The integrated asynchronous reset regression also passed on the rebuilt Cache. [Reset regression](/tmp/openrios-cache-review/async_reset.timing.log)

## Workflow checks

| Check | Result |
| --- | --- |
| Packages | 57 sub-operation encodings match the authorized BE package. All 96 generated packed types match the source-derived widths and retain their field order, signedness and dimensions. Packages compile in `pkg/ORDER` order. [Package lint log](/tmp/openrios-cache-review/cache_packages.lint.log) |
| Port reconciliation | 815 ports across 30 modules match their names, directions, widths, ranges and packed types at both PMP settings. The top has the same 52 direct ports. [Port comparison](/tmp/openrios-cache-review/cache_top.ports.log) |
| Top integration | 26 child instances, 708 named top-level child pins and 418 documented top-level bindings. The nested L1D has 55 child pins and 47 documented bindings. All match with zero missing or duplicate bindings. |
| Whole Cache lint | Zero errors at `N_PMP=16` and `N_PMP=0`. The warning ledger below covers all 80 and 81 diagnostics, respectively. |
| Synthesis | sv2v and Yosys completed process and memory lowering, flattened the hierarchy, and passed `check -assert` and `scc -expect 0`. Three inferred memory cells were retained. [Synthesis log](/tmp/openrios-cache-review/cache_top.synthesis.log) |
| Source trace | 1,367 indexed executable spec entries, zero missing references. All generated `always` and `assign` blocks have adjacent source markers. [Reverse trace](/work/home/reilly/workspace/openrios/src/core/cache/TRACE.md) |

The top declares its ports directly. Shared structured payloads are packed typedefs in the schema package. Generated Cache RTL contains zero function declarations.

The integration compiles the common PMP checker and its type package. The ISA constants use the authorized BE encoding package.

## Module port comparison

| Module | Ports | Mismatches |
| --- | ---: | ---: |
| agu | 4 | 0 |
| amo_op | 2 | 0 |
| cache_top | 52 | 0 |
| completion_controller | 37 | 0 |
| data_ram | 5 | 0 |
| data_shape | 4 | 0 |
| dpb | 7 | 0 |
| dtlb | 15 | 0 |
| e1 | 48 | 0 |
| e1_e2_reg | 21 | 0 |
| e2 | 80 | 0 |
| e2_e3_reg | 24 | 0 |
| e2_evict_reg | 8 | 0 |
| e3 | 65 | 0 |
| e3_e4_reg | 14 | 0 |
| e4 | 13 | 0 |
| evict | 9 | 0 |
| io_request_controller | 26 | 0 |
| isb | 84 | 0 |
| l1d_control | 44 | 0 |
| l1d_sram | 36 | 0 |
| ld_data_merge | 2 | 0 |
| lq | 67 | 0 |
| memory_order_controller | 4 | 0 |
| misalignment_controller | 5 | 0 |
| mshr | 55 | 0 |
| tag_ram | 6 | 0 |
| tmq | 22 | 0 |
| wmb | 35 | 0 |
| wmb_allocation_controller | 21 | 0 |

## Timing coverage

60 passing runs cover all 57 named cases in the frozen timing diagram, plus the late WMB-only regression and timing variants. Assertions check the relevant cycle boundaries and data results. A-L-WMB, A-S-WMB, SH-WMB-FULL-HIT and SH-WMB-FULL-ALLOC use simulation-only setup for the queue occupancy prescribed at the start of the scenarios.

| Frozen case | Verified run |
| --- | --- |
| [A-L-H](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:89) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:2) |
| [A-L-WMB](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:111) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:39) |
| [A-L-M](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:133) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:1) |
| [A-L-M-L1D](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:155) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:35) |
| [A-S-WMB](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:177) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:40) |
| [A-S-H](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:199) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:17) |
| [A-S-H-RESERVATION](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:221) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:44) |
| [A-S-M](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:243) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:18) |
| [A-S-M-DIRTY](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:265) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:19) |
| [A-DTLB](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:287) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:5) |
| [A-MISALIGN](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:309) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:4) |
| [A-FAULT](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:331) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:26) |
| [A-AMO-H](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:353) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:20) |
| [A-AMO-M](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:375) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:45) |
| [A-LR-H](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:397) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:16) |
| [A-LR-M](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:419) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:46) |
| [A-SC-SUCCESS](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:441) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:16) |
| [A-SC-SUCCESS-MISS](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:463) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:47) |
| [A-SC-FAIL](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:485) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:15) |
| [A-L-IO](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:507) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:11) |
| [A-S-IO](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:529) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:12) |
| [A-FENCE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:551) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:21) |
| [A-SFENCE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:573) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:23) |
| [DH-RAW-ISB](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:599) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:27) |
| [DH-RAW-WMB-ISB](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:623) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:52) |
| [DH-RAW-HANDOFF](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:649) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:31) |
| [DH-RAW-PREFILTER](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:673) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:38) |
| [DH-WAR-MISS](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:697) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:48) |
| [DH-WAR-REGION](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:721) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:49) |
| [DH-WAW-MERGE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:745) | [PASS](/tmp/openrios-cache-review/remaining_queue.timing.log:1) |
| [DH-WAW-MISS](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:769) | [PASS](/tmp/openrios-cache-review/remaining_queue.timing.log:2) |
| [SH-WMB-MERGE-WRITE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:797) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:32) |
| [SH-WMB-MERGE-BLOCKED](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:821) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:33) |
| [SH-PENDING-WRITE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:847) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:25) |
| [SH-WMB-FULL-HIT](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:873) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:41) |
| [SH-WMB-FULL-ALLOC](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:895) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:42) |
| [SH-LQ-ISSUE-VS-BE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:917) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:28) |
| [SH-BE-VS-WMB-WRITE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:941) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:24) |
| [SH-WMB-VS-ISB](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:965) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:43) |
| [SH-LQ-FULL](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:989) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:54) |
| [SH-ISB-FULL](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1011) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:55) |
| [SH-MSHR-FULL](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1033) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:56) |
| [SH-WMB-ALLOC](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1055) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:34) |
| [SH-E2-WALK](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1079) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:36) |
| [SH-CDB](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1103) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:3) |
| [SH-COMPLETE-E3-E4](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1125) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:29) |
| [SH-IO-ORDER](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1149) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:13) |
| [SH-IO-ORDER-LOAD-FIRST](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1173) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:14) |
| [SH-COMPLETE-STORE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1197) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:30) |
| [CH-CANCEL-FIFO](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1225) | [PASS](/tmp/openrios-cache-review/remaining_queue.timing.log:3) |
| [CH-CANCEL-FIFO-ISB](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1249) | [PASS](/tmp/openrios-cache-review/remaining_queue.timing.log:4) |
| [CH-E1E2-REUSE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1271) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:37) |
| [CH-TMQ-DRAIN](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1295) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:6) |
| [CH-MSHR-PUBLISH](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1317) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:7) |
| [CH-SHARED-SURVIVE](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1339) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:8) |
| [CH-SHARED-UNACCEPTED](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1363) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:10) |
| [CH-LQ-ISSUE-CANCEL](/work/home/reilly/workspace/openrios/docs/Cache/Cache_timing_diagram.md:1387) | [PASS](/tmp/openrios-cache-review/cache_top.timing-state.log:53) |

[Integrated timing log](/tmp/openrios-cache-review/cache_top.timing-state.log) · [WAW and FIFO timing log](/tmp/openrios-cache-review/remaining_queue.timing.log) · [Additional internal stage checks](/tmp/cache_remaining_internal_checks.log)

## Lint warning dispositions

[N_PMP=16 lint log](/tmp/openrios-cache-review/cache_top.lint.log) · [N_PMP=0 lint log](/tmp/openrios-cache-review/cache_top.pmp0.lint.log)

| N_PMP | Warning | Location | Diagnostic | Disposition |
| --- | --- | --- | --- | --- |
| 16, 0 | ASCRANGE | [schema_pkg.sv:796](/work/home/reilly/workspace/openrios/src/core/cache/pkg/schema_pkg.sv:796) | Ascending bit range vector: left < right of bit range: [0:3] | The spec explicitly declares allocated_lines.entries index [0:3]; preserve direction. |
| 16, 0 | UNUSEDPARAM | [or_pmp_pkg.sv:14](/work/home/reilly/workspace/openrios/src/core/pkg/or_pmp_pkg.sv:14) | Parameter is not used: 'PMP_PA_END' | Existing shared PMP declaration imports are broader than the data-side checker consumes. |
| 16, 0 | UNUSEDPARAM | [or_pmp_pkg.sv:17](/work/home/reilly/workspace/openrios/src/core/pkg/or_pmp_pkg.sv:17) | Parameter is not used: 'PMP_TOR' | Existing shared PMP declaration imports are broader than the data-side checker consumes. |
| 16, 0 | UNUSEDPARAM | [or_pmp_pkg.sv:18](/work/home/reilly/workspace/openrios/src/core/pkg/or_pmp_pkg.sv:18) | Parameter is not used: 'PMP_NA4' | Existing shared PMP declaration imports are broader than the data-side checker consumes. |
| 16, 0 | UNUSEDSIGNAL | [or_pmp_pkg.sv:27](/work/home/reilly/workspace/openrios/src/core/pkg/or_pmp_pkg.sv:27) | Bits of function variable are not used: 'raw'[1:0] | Existing shared PMP declaration imports are broader than the data-side checker consumes. |
| 16, 0 | UNUSEDSIGNAL | [completion_controller.sv:15](/work/home/reilly/workspace/openrios/src/core/cache/completion_controller.sv:15) | Bits of signal are not used: 'isb_sc_candidate'[64] | Candidate bundle retains an unused result-data field for interface parity. |
| 16, 0 | UNUSEDSIGNAL | [e1.sv:4](/work/home/reilly/workspace/openrios/src/core/cache/e1.sv:4) | Bits of signal are not used: 'be_lsu_issue_pld'[194:131,66:1] | Full BE issue struct is shared with AGU; this stage consumes only its admitted request fields. |
| 16, 0 | UNUSEDSIGNAL | [e2.sv:39](/work/home/reilly/workspace/openrios/src/core/cache/e2.sv:39) | Bits of signal are not used: 'payload'[512:0] | E1–E2 bundle carries WMB write data/dirty for the L1D path; E2 control consumes its other fields. |
| 16, 0 | UNUSEDSIGNAL | [e3.sv:12](/work/home/reilly/workspace/openrios/src/core/cache/e3.sv:12) | Bits of signal are not used: 'payload'[628:621,528] | E2–E3 bundle retains shared request/hold metadata and the E3 logic consumes the fields named by its formulas. |
| 16, 0 | UNUSEDSIGNAL | [e4.sv:5](/work/home/reilly/workspace/openrios/src/core/cache/e4.sv:5) | Bits of signal are not used: 'payload'[612:589,0] | E3–E4 bundle retains the documented instruction/authorization metadata; E4 consumes read completion and data shaping fields. |
| 16, 0 | UNUSEDSIGNAL | [isb.sv:7](/work/home/reilly/workspace/openrios/src/core/cache/isb.sv:7) | Bits of signal are not used: 'store_p1_payload'[146:145] | Payload transports documented event identity, operands, and attributes. ISB consumes only its documented subset or address/size slices. |
| 16, 0 | UNUSEDSIGNAL | [isb.sv:9](/work/home/reilly/workspace/openrios/src/core/cache/isb.sv:9) | Bits of signal are not used: 'sc_p1_payload'[146:145,0] | Payload transports documented event identity, operands, and attributes. ISB consumes only its documented subset or address/size slices. |
| 16, 0 | UNUSEDSIGNAL | [isb.sv:11](/work/home/reilly/workspace/openrios/src/core/cache/isb.sv:11) | Bits of signal are not used: 'amo_p1_payload'[173:172,91:65,0] | Payload transports documented event identity, operands, and attributes. ISB consumes only its documented subset or address/size slices. |
| 16, 0 | UNUSEDSIGNAL | [isb.sv:18](/work/home/reilly/workspace/openrios/src/core/cache/isb.sv:18) | Bits of signal are not used: 'capture_amo_metadata_payload'[59:58] | Payload transports documented event identity, operands, and attributes. ISB consumes only its documented subset or address/size slices. |
| 16, 0 | UNUSEDSIGNAL | [isb.sv:28](/work/home/reilly/workspace/openrios/src/core/cache/isb.sv:28) | Bits of signal are not used: 'store_wmb_handoff_payload'[639:0] | Payload transports documented event identity, operands, and attributes. ISB consumes only its documented subset or address/size slices. |
| 16, 0 | UNUSEDSIGNAL | [isb.sv:30](/work/home/reilly/workspace/openrios/src/core/cache/isb.sv:30) | Bits of signal are not used: 'publish_refill_write_payload'[639:0] | Payload transports documented event identity, operands, and attributes. ISB consumes only its documented subset or address/size slices. |
| 16, 0 | UNUSEDSIGNAL | [isb.sv:123](/work/home/reilly/workspace/openrios/src/core/cache/isb.sv:123) | Bits of signal are not used: 'new_mem_funct3'[2] | Payload transports documented event identity, operands, and attributes. ISB consumes only its documented subset or address/size slices. |
| 16, 0 | UNUSEDSIGNAL | [isb.sv:135](/work/home/reilly/workspace/openrios/src/core/cache/isb.sv:135) | Bits of signal are not used: 'head_operation'[76:13] | Payload transports documented event identity, operands, and attributes. ISB consumes only its documented subset or address/size slices. |
| 16, 0 | UNUSEDSIGNAL | [l1d_sram.sv:42](/work/home/reilly/workspace/openrios/src/core/cache/l1d_sram.sv:42) | Bits of signal are not used: 'address_q'[63:56] | The captured access address is documented as 64 bits; the control receives the low 56 bits. |
| 16, 0 | UNUSEDSIGNAL | [lq.sv:7](/work/home/reilly/workspace/openrios/src/core/cache/lq.sv:7) | Bits of signal are not used: 'load_p1_payload'[106:105] | Payload transports documented event identity and metadata. LQ consumes only its documented subset. |
| 16, 0 | UNUSEDSIGNAL | [lq.sv:9](/work/home/reilly/workspace/openrios/src/core/cache/lq.sv:9) | Bits of signal are not used: 'lr_p1_payload'[106:105] | Payload transports documented event identity and metadata. LQ consumes only its documented subset. |
| 16, 0 | UNUSEDSIGNAL | [lq.sv:11](/work/home/reilly/workspace/openrios/src/core/cache/lq.sv:11) | Bits of signal are not used: 'amo_p1_payload'[173:172,0] | Payload transports documented event identity and metadata. LQ consumes only its documented subset. |
| 16, 0 | UNUSEDSIGNAL | [lq.sv:20](/work/home/reilly/workspace/openrios/src/core/cache/lq.sv:20) | Bits of signal are not used: 'capture_amo_metadata_payload'[57:56] | Payload transports documented event identity and metadata. LQ consumes only its documented subset. |
| 16, 0 | UNUSEDSIGNAL | [misalignment_controller.sv:3](/work/home/reilly/workspace/openrios/src/core/cache/misalignment_controller.sv:3) | Bits of signal are not used: 'va'[63:3] | Natural alignment depends on the address low three bits, size low two bits, and memory request class bits. |
| 16, 0 | UNUSEDSIGNAL | [misalignment_controller.sv:4](/work/home/reilly/workspace/openrios/src/core/cache/misalignment_controller.sv:4) | Bits of signal are not used: 'mem_funct3'[2] | Natural alignment depends on the address low three bits, size low two bits, and memory request class bits. |
| 16, 0 | UNUSEDSIGNAL | [misalignment_controller.sv:5](/work/home/reilly/workspace/openrios/src/core/cache/misalignment_controller.sv:5) | Bits of signal are not used: 'req_property'[2:0] | Natural alignment depends on the address low three bits, size low two bits, and memory request class bits. |
| 16, 0 | UNUSEDSIGNAL | [wmb.sv:9](/work/home/reilly/workspace/openrios/src/core/cache/wmb.sv:9) | Bits of signal are not used: 'publish_refill_write_payload'[641:640] | Shared write protocol carries source identity. WMB compares lines and selects word lanes from documented address slices. |
| 16, 0 | UNUSEDSIGNAL | [wmb.sv:11](/work/home/reilly/workspace/openrios/src/core/cache/wmb.sv:11) | Bits of signal are not used: 'store_wmb_handoff_payload'[641:640] | Shared write protocol carries source identity. WMB compares lines and selects word lanes from documented address slices. |
| 16, 0 | UNUSEDSIGNAL | [wmb.sv:16](/work/home/reilly/workspace/openrios/src/core/cache/wmb.sv:16) | Bits of signal are not used: 'lookup_pa'[5:0] | Shared write protocol carries source identity. WMB compares lines and selects word lanes from documented address slices. |
| 16, 0 | UNUSEDSIGNAL | [wmb.sv:17](/work/home/reilly/workspace/openrios/src/core/cache/wmb.sv:17) | Bits of signal are not used: 'merge_lookup_pa'[5:0] | Shared write protocol carries source identity. WMB compares lines and selects word lanes from documented address slices. |
| 16, 0 | UNUSEDSIGNAL | [wmb.sv:18](/work/home/reilly/workspace/openrios/src/core/cache/wmb.sv:18) | Bits of signal are not used: 'read_alloc_pa'[5:0] | Shared write protocol carries source identity. WMB compares lines and selects word lanes from documented address slices. |
| 16, 0 | UNUSEDSIGNAL | [wmb.sv:21](/work/home/reilly/workspace/openrios/src/core/cache/wmb.sv:21) | Bits of signal are not used: 'write_alloc_pa'[5:0] | Shared write protocol carries source identity. WMB compares lines and selects word lanes from documented address slices. |
| 16, 0 | UNUSEDSIGNAL | [wmb.sv:24](/work/home/reilly/workspace/openrios/src/core/cache/wmb.sv:24) | Bits of signal are not used: 'e3_alloc_pa'[5:0] | Shared write protocol carries source identity. WMB compares lines and selects word lanes from documented address slices. |
| 16, 0 | UNUSEDSIGNAL | [wmb.sv:59](/work/home/reilly/workspace/openrios/src/core/cache/wmb.sv:59) | Bits of signal are not used: 'alloc_pa'[2:0] | Shared write protocol carries source identity. WMB compares lines and selects word lanes from documented address slices. |
| 16, 0 | UNUSEDSIGNAL | [dtlb.sv:55](/work/home/reilly/workspace/openrios/src/core/cache/dtlb.sv:55) | Bits of signal are not used: 'leaf'[9:8,5] | PTE leaf format and permission formulas omit software/global bits. PMA consumes the inclusive end address page slice; limit is checked for physical overflow separately. |
| 16, 0 | UNUSEDSIGNAL | [dtlb.sv:75](/work/home/reilly/workspace/openrios/src/core/cache/dtlb.sv:75) | Bits of signal are not used: 'last_byte'[56,11:0] | PTE leaf format and permission formulas omit software/global bits. PMA consumes the inclusive end address page slice; limit is checked for physical overflow separately. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:8](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:8) | Parameter is not used: 'SUBOP_LB' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:9](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:9) | Parameter is not used: 'SUBOP_LH' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:10](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:10) | Parameter is not used: 'SUBOP_LW' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:11](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:11) | Parameter is not used: 'SUBOP_LD' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:12](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:12) | Parameter is not used: 'SUBOP_LBU' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:13](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:13) | Parameter is not used: 'SUBOP_LHU' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:14](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:14) | Parameter is not used: 'SUBOP_LWU' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:15](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:15) | Parameter is not used: 'SUBOP_FLW' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:16](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:16) | Parameter is not used: 'SUBOP_FLD' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:17](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:17) | Parameter is not used: 'SUBOP_C_LW' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:18](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:18) | Parameter is not used: 'SUBOP_C_LD' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:19](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:19) | Parameter is not used: 'SUBOP_C_FLD' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:20](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:20) | Parameter is not used: 'SUBOP_C_LWSP' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:21](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:21) | Parameter is not used: 'SUBOP_C_LDSP' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:22](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:22) | Parameter is not used: 'SUBOP_C_FLDSP' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:23](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:23) | Parameter is not used: 'SUBOP_C_LBU' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:24](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:24) | Parameter is not used: 'SUBOP_C_LHU' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:25](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:25) | Parameter is not used: 'SUBOP_C_LH' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:28](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:28) | Parameter is not used: 'SUBOP_SB' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:29](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:29) | Parameter is not used: 'SUBOP_SH' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:30](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:30) | Parameter is not used: 'SUBOP_SW' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:31](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:31) | Parameter is not used: 'SUBOP_SD' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:32](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:32) | Parameter is not used: 'SUBOP_FSW' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:33](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:33) | Parameter is not used: 'SUBOP_FSD' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:34](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:34) | Parameter is not used: 'SUBOP_C_SW' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:35](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:35) | Parameter is not used: 'SUBOP_C_SD' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:36](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:36) | Parameter is not used: 'SUBOP_C_FSD' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:37](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:37) | Parameter is not used: 'SUBOP_C_SWSP' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:38](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:38) | Parameter is not used: 'SUBOP_C_SDSP' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:39](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:39) | Parameter is not used: 'SUBOP_C_FSDSP' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:40](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:40) | Parameter is not used: 'SUBOP_C_SB' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:41](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:41) | Parameter is not used: 'SUBOP_C_SH' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:44](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:44) | Parameter is not used: 'SUBOP_LR_W' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:45](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:45) | Parameter is not used: 'SUBOP_LR_D' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:46](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:46) | Parameter is not used: 'SUBOP_SC_W' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:47](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:47) | Parameter is not used: 'SUBOP_SC_D' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:68](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:68) | Parameter is not used: 'SUBOP_FENCE' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:69](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:69) | Parameter is not used: 'SUBOP_FENCEI' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDPARAM | [isa_pkg.sv:70](/work/home/reilly/workspace/openrios/src/core/cache/pkg/isa_pkg.sv:70) | Parameter is not used: 'SUBOP_SFENCE_VMA' | Frozen BE encodings retained for all supported operations; metadata supplies the operation class and only AMO arithmetic consumes exact subops. |
| 16, 0 | UNUSEDSIGNAL | [l1d_control.sv:5](/work/home/reilly/workspace/openrios/src/core/cache/l1d_control.sv:5) | Signal is not used: 'cache_write_p1_payload' | The event interface retains the write-start payload and byte addresses. Registered write data arrives through write_payload; lookup slices the tag or line/set. |
| 16, 0 | UNUSEDSIGNAL | [l1d_control.sv:20](/work/home/reilly/workspace/openrios/src/core/cache/l1d_control.sv:20) | Bits of signal are not used: 'lookup_pa'[11:0] | The event interface retains the write-start payload and byte addresses. Registered write data arrives through write_payload; lookup slices the tag or line/set. |
| 16, 0 | UNUSEDSIGNAL | [l1d_control.sv:21](/work/home/reilly/workspace/openrios/src/core/cache/l1d_control.sv:21) | Bits of signal are not used: 'reservation_check_pa'[5:0] | The event interface retains the write-start payload and byte addresses. Registered write data arrives through write_payload; lookup slices the tag or line/set. |
| 16, 0 | UNUSEDSIGNAL | [l1d_control.sv:23](/work/home/reilly/workspace/openrios/src/core/cache/l1d_control.sv:23) | Bits of signal are not used: 'access_pa'[5:0] | The event interface retains the write-start payload and byte addresses. Registered write data arrives through write_payload; lookup slices the tag or line/set. |
| 16, 0 | SYNCASYNCNET | [cache_top.sv:7](/work/home/reilly/workspace/openrios/src/core/cache/cache_top.sv:7) | Signal flopped as both synchronous and async: 'rst_n' | Shared rst_n asynchronously clears L1D SRAM control and guards clocked LQ slot writes. Slot contents hold during reset. |
| 0 | UNSIGNED | [or_pmp_checker.sv:21](/work/home/reilly/workspace/openrios/src/core/cbb/or_pmp_checker.sv:21) | Comparison is constant due to unsigned arithmetic | Existing checker loop is empty at N_ENTRIES=0; the disabled configuration is elaborated and simulated separately. |
