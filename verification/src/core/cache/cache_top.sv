// Cache boundary and documented module-level connections.
// doc: docs/Cache/Cache_Interface.md
module cache_top #(
    parameter int unsigned N_PMP = params_pkg::N_PMP
) (
    input  logic                                            clk,
    input  logic                                            rst_n,
    input  logic                                            global_flush,
    input  logic                                            be_lsu_wakeup_valid,
    input  logic [3:0]                                      be_lsu_wakeup_tag,
    input  schema_pkg::be_lsu_issue_pld_t                   be_lsu_issue_pld,
    input  logic                                            be_lsu_issue_valid,
    input  logic                                            be_lsu_writeback_ready,
    input  logic [63:0]                                     be_lsu_csr_satp,
    input  logic [1:0]                                      be_lsu_csr_priv,
    input  logic                                            be_lsu_csr_sum,
    input  logic                                            be_lsu_csr_mxr,
    input  logic [((N_PMP > 0 ? N_PMP : 1) * 86)-1:0]       pmp_entries,
    input  logic [(params_pkg::N_PMA) * 92-1:0]             pma,
    input  logic                                            noc_lsu_req_ready,
    input  logic                                            noc_lsu_resp_vld,
    input  logic [params_pkg::MSHR_ID_W-1:0]                noc_lsu_resp_id,
    input  logic [params_pkg::LINE_W-1:0]                   noc_lsu_resp_data,
    input  logic                                            noc_lsu_evict_ready,
    input  logic                                            noc_lsu_write_pending,
    input  logic                                            mmu_lsu_req_ready,
    input  logic                                            mmu_lsu_resp_vld,
    input  logic [63:0]                                     mmu_lsu_resp_pte,
    input  logic [1:0]                                      mmu_lsu_resp_lvl,
    input  logic                                            mmu_lsu_resp_fault,
    input  logic [4:0]                                      mmu_lsu_resp_cause,
    input  logic                                            io_lsu_req_rdy,
    input  logic                                            io_lsu_resp_vld,
    input  logic [63:0]                                     io_lsu_resp_rdata,
    output logic                                            lsu_be_issue_ready,
    output logic                                            lsu_be_writeback_valid,
    output logic                                            lsu_be_bypass_valid,
    output logic                                            lsu_be_rob_done_valid,
    output logic [3:0]                                      lsu_be_rob_done_tag,
    output logic                                            lsu_be_exception_valid,
    output schema_pkg::lsu_be_writeback_pld_t               lsu_be_writeback_pld,
    output schema_pkg::lsu_be_bypass_pld_t                  lsu_be_bypass_pld,
    output schema_pkg::lsu_be_exception_pld_t               lsu_be_exception_pld,
    output logic                                            lsu_noc_req_vld,
    output logic [params_pkg::MSHR_ID_W-1:0]                lsu_noc_req_id,
    output logic [params_pkg::LINE_ADDR_W-1:0]              lsu_noc_req_pa_line,
    output logic                                            lsu_noc_evict_vld,
    output logic [params_pkg::LINE_ADDR_W-1:0]              lsu_noc_evict_pa_line,
    output logic [params_pkg::LINE_W-1:0]                   lsu_noc_evict_data,
    output logic                                            lsu_mmu_req_vld,
    output logic [26:0]                                     lsu_mmu_req_vpn,
    output logic                                            lsu_io_req_vld,
    output logic [55:0]                                     lsu_io_req_pa,
    output logic [63:0]                                     lsu_io_req_wdata,
    output logic [2:0]                                      lsu_io_req_type,
    output logic [7:0]                                      lsu_io_req_mask,
    output logic                                            idle
);

  logic route_e1_e2_reg_enqueue_fire;
  schema_pkg::e1_e2_reg__enqueue_payload_t route_e1_e2_reg_enqueue_payload;
  logic route_e1_e2_reg_release_fire;
  logic route_e2_wmb_pop_fire;
  logic route_e2_e3_reg_enqueue_fire;
  schema_pkg::e2_e3_reg__enqueue_payload_t route_e2_e3_reg_enqueue_payload;
  logic route_e2_e3_reg_release_fire;
  logic route_e3_e4_reg_release_fire;
  logic route_e2_evict_reg_enqueue_fire;
  schema_pkg::e2_evict_reg__enqueue_payload_t route_e2_evict_reg_enqueue_payload;
  logic route_l1d_sram_fence_evict_dirty_fire;
  logic route_wmb_allocation_controller_cache_write_p1_fire;
  logic route_io_request_controller_load_io_done_fire;
  logic route_mshr_store_wmb_handoff_fire;
  schema_pkg::mshr__store_wmb_handoff_payload_t route_mshr_store_wmb_handoff_payload;
  logic route_mshr_store_wmb_merge_fire;
  schema_pkg::mshr__store_wmb_merge_payload_t route_mshr_store_wmb_merge_payload;
  logic e1_e2_enqueue_from_be;
  logic e1_e2_enqueue_from_lq;
  logic e1_e2_enqueue_from_wmb;
  logic e1_e2_enqueue_from_isb;
  logic pipelines_empty;
  logic queues_empty;

  // e1 outputs and assembled inputs.
  logic e1__lq_reissue_grant_fire;
  logic e1__misaligned_fire;
  logic e1__load_p1_fire;
  schema_pkg::lq__load_p1_payload_t e1__load_p1_payload;
  logic e1__store_p1_fire;
  schema_pkg::isb__store_p1_payload_t e1__store_p1_payload;
  logic e1__amo_p1_fire;
  schema_pkg::lq__amo_p1_payload_t e1__amo_p1_payload;
  logic e1__lr_p1_fire;
  schema_pkg::lq__load_p1_payload_t e1__lr_p1_payload;
  logic e1__sc_p1_fire;
  schema_pkg::isb__store_p1_payload_t e1__sc_p1_payload;
  logic e1__fence_p1_fire;
  logic e1__wmb_write_grant_fire;
  logic e1__isb_read_grant_fire;
  logic e1__read_access_fire;
  schema_pkg::l1d_sram__read_access_payload_t e1__read_access_payload;
  logic e1__lsu_be_issue_ready;
  schema_pkg::e1_e2_reg__enqueue_payload_t e1__be_payload;
  schema_pkg::e1_e2_reg__enqueue_payload_t e1__lq_replay_payload;
  schema_pkg::e1_e2_reg__enqueue_payload_t e1__isb_replay_payload;
  logic e1__select_force_e3_pop;

  // e2 outputs and assembled inputs.
  logic e2__pte_req_fire;
  schema_pkg::tmq__pte_req_payload_t e2__pte_req_payload;
  logic e2__exception_p1_fire;
  logic e2__translation_fault_fire;
  logic e2__read_refill_req_fire;
  schema_pkg::mshr__read_refill_req_payload_t e2__read_refill_req_payload;
  logic e2__load_p2_fire;
  logic e2__store_p2_fire;
  logic e2__amo_p2_fire;
  logic e2__lr_p2_fire;
  logic e2__sc_p2_fire;
  logic e2__load_p6_fire;
  logic e2__amo_p5_fire;
  logic e2__lr_p5_fire;
  logic e2__load_cache_miss_reissued_fire;
  logic e2__amo_cache_miss_reissued_fire;
  logic e2__lr_cache_miss_reissued_fire;
  logic e2__reserve_lr_fire;
  schema_pkg::l1d_sram__reserve_lr_payload_t e2__reserve_lr_payload;
  logic e2__write_refill_req_fire;
  schema_pkg::mshr__write_refill_req_payload_t e2__write_refill_req_payload;
  logic e2__store_p5_fire;
  logic e2__sc_p5_fire;
  logic e2__evict_dirty_fire;
  schema_pkg::e2_evict_reg__enqueue_payload_t e2__evict_dirty_payload;
  logic e2__cache_write_p2_fire;
  logic e2__cache_write_done_fire;
  logic e2__fence_p2_fire;
  logic e2__invalidate_dtlb_fire;
  logic e2__cancel_fence_fire;
  logic e2__fence_next_line_fire;
  logic e2__fence_evict_dirty_fire;
  schema_pkg::e2_evict_reg__enqueue_payload_t e2__fence_evict_dirty_payload;
  logic e2__fence_p3_fire;
  logic e2__read_hit_commit_fire;
  logic e2__lookup_valid;
  schema_pkg::dtlb__lookup_t e2__lookup;
  logic [params_pkg::PA_BITS-1:0] e2__lookup_pa;
  schema_pkg::e1_e2_reg__release_feasibility_t e2__release_feasibility;
  schema_pkg::e2_e3_reg__enqueue_payload_t e2__e3_payload;

  // e3 outputs and assembled inputs.
  logic e3__capture_forward_fire;
  schema_pkg::e2_e3_reg__capture_forward_payload_t e3__capture_forward_payload;
  logic e3__capture_load_metadata_fire;
  schema_pkg::lq__capture_load_metadata_payload_t e3__capture_load_metadata_payload;
  logic e3__capture_store_metadata_fire;
  schema_pkg::isb__capture_store_metadata_payload_t e3__capture_store_metadata_payload;
  logic e3__capture_amo_metadata_fire;
  schema_pkg::lq__capture_amo_metadata_payload_t e3__capture_amo_metadata_payload;
  logic e3__capture_lr_metadata_fire;
  schema_pkg::lq__capture_lr_metadata_payload_t e3__capture_lr_metadata_payload;
  logic e3__load_p3_fire;
  schema_pkg::e3_e4_reg__enqueue_payload_t e3__load_p3_payload;
  logic e3__sc_p3_fire;
  schema_pkg::isb__sc_p3_payload_t e3__sc_p3_payload;
  logic e3__store_issue_fire;
  schema_pkg::isb__store_issue_payload_t e3__store_issue_payload;
  logic e3__store_wmb_handoff_fire;
  schema_pkg::wmb__publish_refill_write_payload_t e3__store_wmb_handoff_payload;
  logic e3__done_no_forwarding_fire;
  schema_pkg::lq__done_no_forwarding_payload_t e3__done_no_forwarding_payload;
  logic e3__amo_read_done_fire;
  schema_pkg::isb__amo_read_done_payload_t e3__amo_read_done_payload;
  logic e3__amo_read_end_fire;
  schema_pkg::lq__amo_read_end_payload_t e3__amo_read_end_payload;
  logic e3__lr_done_fire;
  schema_pkg::lq__lr_done_payload_t e3__lr_done_payload;
  logic e3__read_exception_fire;
  schema_pkg::lq__read_exception_payload_t e3__read_exception_payload;
  logic e3__write_exception_fire;
  schema_pkg::isb__write_exception_payload_t e3__write_exception_payload;
  logic [$clog2(params_pkg::LQ_DEPTH)-1:0] e3__lq_lookup_id;
  logic [$clog2(params_pkg::ISB_DEPTH)-1:0] e3__isb_lookup_id;
  schema_pkg::isb__forward_t e3__forward_query;
  schema_pkg::data_shape__e3_input_t e3__shape_input;
  schema_pkg::amo_op__amo_input_t e3__amo_input;
  logic e3__wmb_valid;
  schema_pkg::wmb_allocation_controller__e3_candidate_t e3__wmb_candidate;
  logic e3__complete_valid;
  schema_pkg::completion_controller__e3_candidate_t e3__complete_candidate;
  logic e3__complete_bypass_seen;
  logic e3__release_without_wmb_handoff;

  // e4 outputs and assembled inputs.
  logic e4__done_with_forwarding_fire;
  schema_pkg::lq__done_with_forwarding_payload_t e4__done_with_forwarding_payload;
  schema_pkg::ld_data_merge__merge_input_t e4__merge_input;
  schema_pkg::data_shape__e4_input_t e4__shape_input;
  logic e4__complete_valid;
  schema_pkg::completion_controller__e4_candidate_t e4__complete_candidate;
  logic e4__complete_bypass_seen;

  // evict outputs and assembled inputs.
  logic evict__evict_done_fire;
  logic evict__lsu_noc_evict_vld;
  logic [params_pkg::LINE_ADDR_W-1:0] evict__lsu_noc_evict_pa_line;
  logic [params_pkg::LINE_W-1:0] evict__lsu_noc_evict_data;
  logic evict__evict_ready;

  // e1_e2_reg outputs and assembled inputs.
  schema_pkg::e1_e2_reg__wakeup_payload_t e1_e2_reg__wakeup_payload;
  logic e1_e2_reg__walk_fault_valid;
  logic [4:0] e1_e2_reg__walk_fault_cause;
  logic e1_e2_reg__authorized_store;
  schema_pkg::e2__payload_t e1_e2_reg__payload;
  logic e1_e2_reg__valid;
  logic e1_e2_reg__occupied;
  logic e1_e2_reg__can_accept_if_no_pop;
  logic e1_e2_reg__can_accept_if_pop;
  logic e1_e2_reg__can_accept_if_force_e3_pop;

  // e2_e3_reg outputs and assembled inputs.
  schema_pkg::e2_e3_reg__wakeup_payload_t e2_e3_reg__wakeup_payload;
  schema_pkg::e3__payload_t e2_e3_reg__payload;
  logic e2_e3_reg__bypass_seen;
  logic e2_e3_reg__forward_snapshot_valid;
  schema_pkg::e3__forward_snapshot_t e2_e3_reg__forward_snapshot;
  logic e2_e3_reg__valid;
  logic e2_e3_reg__occupied;
  logic e2_e3_reg__can_accept_if_no_pop;
  logic e2_e3_reg__can_accept_if_pop;
  logic e2_e3_reg__can_accept_if_force_e3_pop;

  // e3_e4_reg outputs and assembled inputs.
  schema_pkg::e3_e4_reg__wakeup_payload_t e3_e4_reg__wakeup_payload;
  schema_pkg::e4__payload_t e3_e4_reg__payload;
  logic e3_e4_reg__bypass_seen;
  logic e3_e4_reg__valid;
  logic e3_e4_reg__occupied;
  logic e3_e4_reg__can_accept;

  // e2_evict_reg outputs and assembled inputs.
  schema_pkg::evict__payload_t e2_evict_reg__payload;
  logic e2_evict_reg__valid;
  logic e2_evict_reg__occupied;

  // agu outputs and assembled inputs.
  logic [63:0] agu__va;

  // dtlb outputs and assembled inputs.
  logic dtlb__invalidation_active;
  schema_pkg::e2__translation_t dtlb__translation;

  // l1d_sram outputs and assembled inputs.
  schema_pkg::l1d_sram__write_payload_t l1d_sram__write_payload;
  logic l1d_sram__lookup_hit;
  logic [511:0] l1d_sram__lookup_data;
  logic l1d_sram__victim_valid;
  schema_pkg::e2__victim_t l1d_sram__victim;
  logic l1d_sram__sweep_position_valid;
  logic l1d_sram__sweep_dirty;
  logic l1d_sram__sweep_complete;
  logic l1d_sram__sweep_active;
  logic l1d_sram__write_lookup_valid;
  logic l1d_sram__write_ready;
  logic l1d_sram__normal;
  logic l1d_sram__write_in_progress;
  schema_pkg::e2__sweep_line_t l1d_sram__sweep_line;
  logic l1d_sram__reservation_match;

  // isb outputs and assembled inputs.
  schema_pkg::isb__wakeup_payload_t isb__wakeup_payload;
  schema_pkg::isb__prefilter_t isb__prefilter;
  schema_pkg::isb__late_merge_t isb__late_merge;
  logic isb__store_p4_fire;
  logic isb__sc_p4_fire;
  logic isb__store_wmb_merge_fire;
  schema_pkg::wmb__store_wmb_merge_payload_t isb__store_wmb_merge_payload;
  logic isb__late_merge_release_fire;
  schema_pkg::e3__late_merge_release_payload_t isb__late_merge_release_payload;
  logic isb__sc_failed_fire;
  logic isb__clear_reservation_fire;
  logic isb__l1d_candidate_valid;
  schema_pkg::e1__isb_candidate_t isb__l1d_candidate;
  logic isb__empty;
  logic [1:0] isb__tail_id;
  logic isb__atomic_busy;
  logic [3:0] isb__active_mask;
  logic [3:0] isb__release_mask;
  logic [55:0] isb__wmb_lookup_pa;
  logic [params_pkg::PA_BITS-1:0] isb__reservation_check_pa;
  logic isb__sc_complete_valid;
  schema_pkg::completion_controller__isb_sc_candidate_t isb__sc_complete;
  logic isb__bypass_seen;
  logic isb__store_done_valid;
  schema_pkg::completion_controller__isb_store_candidate_t isb__store_done;
  logic isb__io_pending_valid;
  schema_pkg::io_request_controller__store_pending_t isb__io_pending;
  logic isb__io_candidate_valid;
  schema_pkg::io_request_controller__store_candidate_t isb__io_candidate;
  logic [3:0] isb__prefilter_mask;
  logic [7:0] isb__forward_mask;
  logic [63:0] isb__forward_data;
  logic isb__write_lookup_valid;
  schema_pkg::e3__write_lookup_t isb__write_lookup;
  logic isb__refill_lookup_valid;
  schema_pkg::mshr__refill_lookup_t isb__refill_lookup;
  logic isb__amo_metadata_needed;
  logic isb__amo_result_needed;
  logic isb__slot_available_if_no_pop;

  // amo_op outputs and assembled inputs.
  schema_pkg::e3__amo_result_t amo_op__amo_result;

  // ld_data_merge outputs and assembled inputs.
  logic [511:0] ld_data_merge__merged_line;

  // misalignment_controller outputs and assembled inputs.
  logic misalignment_controller__fault_valid;
  logic [4:0] misalignment_controller__fault_cause;

  // data_shape outputs and assembled inputs.
  logic [63:0] data_shape__e3_result;
  logic [63:0] data_shape__e4_result;

  // mshr outputs and assembled inputs.
  logic mshr__refill_read_p2_fire;
  schema_pkg::dpb__refill_read_p2_payload_t mshr__refill_read_p2_payload;
  logic mshr__refill_write_p2_fire;
  schema_pkg::dpb__refill_read_p2_payload_t mshr__refill_write_p2_payload;
  logic mshr__publish_refill_read_fire;
  schema_pkg::wmb__publish_refill_read_payload_t mshr__publish_refill_read_payload;
  logic mshr__publish_refill_write_fire;
  schema_pkg::wmb__publish_refill_write_payload_t mshr__publish_refill_write_payload;
  logic mshr__lq_reissue_fire;
  schema_pkg::lq__lq_reissue_payload_t mshr__lq_reissue_payload;
  logic mshr__store_reissue_fire;
  schema_pkg::isb__store_reissue_payload_t mshr__store_reissue_payload;
  logic mshr__noc_req_valid;
  schema_pkg::mshr__noc_req_t mshr__noc_req;
  logic mshr__read_publish_valid;
  logic mshr__write_publish_valid;
  schema_pkg::wmb_allocation_controller__read_candidate_t mshr__read_publish;
  schema_pkg::wmb_allocation_controller__write_candidate_t mshr__write_publish;
  logic [$clog2(params_pkg::ISB_DEPTH)-1:0] mshr__refill_lookup_id;
  logic [$clog2(params_pkg::DPB_DEPTH)-1:0] mshr__head_id;
  logic mshr__empty;
  logic [2:0] mshr__available_count_if_no_pop;
  logic mshr__slot_available_if_no_pop;
  logic mshr__slot_available_if_pop;
  logic mshr__slot_available_if_force_e3_pop;

  // wmb outputs and assembled inputs.
  logic wmb__cache_write_p1_fire;
  schema_pkg::l1d_sram__cache_write_p1_payload_t wmb__cache_write_p1_payload;
  logic wmb__head_valid;
  logic wmb__empty;
  logic wmb__slot_available_if_no_pop;
  logic wmb__slot_available_if_pop;
  schema_pkg::wmb_allocation_controller__allocated_lines_t wmb__allocated_lines;
  logic wmb__store_lookup_hit;
  logic wmb__lookup_hit_if_no_pop;
  logic wmb__lookup_hit_if_pop;
  logic wmb__lookup_hit_if_force_e3_pop;
  logic [511:0] wmb__lookup_data;

  // dpb outputs and assembled inputs.
  logic [511:0] dpb__head_line;

  // tmq outputs and assembled inputs.
  logic tmq__pte_req_done_fire;
  schema_pkg::e2__pte_req_done_payload_t tmq__pte_req_done_payload;
  logic tmq__write_pte_fire;
  schema_pkg::dtlb__write_pte_payload_t tmq__write_pte_payload;
  logic tmq__can_accept;
  logic tmq__walk_pending;
  logic tmq__accepted_walk;
  logic tmq__lsu_mmu_req_vld;
  logic [26:0] tmq__lsu_mmu_req_vpn;

  // lq outputs and assembled inputs.
  schema_pkg::lq__wakeup_payload_t lq__wakeup_payload;
  logic lq__load_p5_fire;
  logic lq__amo_p4_fire;
  logic lq__lr_p4_fire;
  logic lq__load_io_done_fire;
  schema_pkg::e1__lq_reissue_t lq__reissue;
  logic lq__reissue_valid;
  logic lq__slot_available;
  logic [1:0] lq__tail_id;
  logic lq__empty;
  logic [3:0] lq__active_mask;
  logic [3:0] lq__release_mask;
  logic lq__metadata_needed;
  logic [params_pkg::ISB_DEPTH-1:0] lq__prefilter_older_isb_mask;
  logic [params_pkg::N_ISB-1:0] lq__forward_older_isb_mask;
  logic [3:0] lq__refill_live;
  logic [3:0] lq__refill_accept;
  schema_pkg::isb__load_order_t lq__load_order;
  logic lq__io_pending_valid;
  schema_pkg::io_request_controller__load_pending_t lq__io_pending;
  logic lq__io_pending_after_done_valid;
  schema_pkg::io_request_controller__load_pending_t lq__io_pending_after_done;
  logic lq__io_candidate_valid;
  schema_pkg::io_request_controller__load_candidate_t lq__io_candidate;
  logic lq__io_wait_valid;
  logic [1:0] lq__io_wait_id;
  logic lq__io_complete_valid;
  schema_pkg::completion_controller__lq_candidate_t lq__io_complete;
  logic lq__bypass_seen;

  // io_request_controller outputs and assembled inputs.
  logic io_request_controller__load_accept_fire;
  logic io_request_controller__store_accept_fire;
  logic io_request_controller__load_io_p2_fire;
  schema_pkg::lq__load_io_p2_payload_t io_request_controller__load_io_p2_payload;
  logic io_request_controller__lsu_io_req_vld;
  logic [55:0] io_request_controller__lsu_io_req_pa;
  logic [63:0] io_request_controller__lsu_io_req_wdata;
  logic [2:0] io_request_controller__lsu_io_req_type;
  logic [7:0] io_request_controller__lsu_io_req_mask;

  // memory_order_controller outputs and assembled inputs.
  logic memory_order_controller__fence_ready;

  // completion_controller outputs and assembled inputs.
  logic completion_controller__e3_load_accept_fire;
  logic completion_controller__e3_amo_accept_fire;
  logic completion_controller__e3_lr_accept_fire;
  logic completion_controller__e3_fence_accept_fire;
  logic completion_controller__e3_exception_accept_fire;
  logic completion_controller__e4_accept_fire;
  logic completion_controller__lq_accept_fire;
  logic completion_controller__isb_sc_accept_fire;
  logic completion_controller__isb_store_accept_fire;
  logic completion_controller__e3_bypass_seen_fire;
  logic completion_controller__e4_bypass_seen_fire;
  logic completion_controller__lq_bypass_seen_fire;
  logic completion_controller__isb_sc_bypass_seen_fire;
  logic completion_controller__lsu_be_writeback_valid;
  schema_pkg::lsu_be_writeback_pld_t completion_controller__lsu_be_writeback_pld;
  logic completion_controller__lsu_be_bypass_valid;
  schema_pkg::lsu_be_bypass_pld_t completion_controller__lsu_be_bypass_pld;
  logic completion_controller__lsu_be_rob_done_valid;
  logic [3:0] completion_controller__lsu_be_rob_done_tag;
  logic completion_controller__lsu_be_exception_valid;
  schema_pkg::lsu_be_exception_pld_t completion_controller__lsu_be_exception_pld;

  // wmb_allocation_controller outputs and assembled inputs.
  schema_pkg::wmb_allocation_controller__read_candidate_t wmb_allocation_controller__read_candidate;
  schema_pkg::wmb_allocation_controller__write_candidate_t wmb_allocation_controller__write_candidate;
  schema_pkg::wmb_allocation_controller__e3_candidate_t wmb_allocation_controller__e3_candidate;
  logic wmb_allocation_controller__read_allocate_grant_fire;
  logic wmb_allocation_controller__write_allocate_grant_fire;
  logic wmb_allocation_controller__e3_allocate_grant_fire;
  logic wmb_allocation_controller__mshr_read_grant_if_no_pop;
  logic wmb_allocation_controller__mshr_write_grant_if_no_pop;
  logic wmb_allocation_controller__e3_grant_if_no_pop;
  logic wmb_allocation_controller__mshr_read_grant_if_pop;
  logic wmb_allocation_controller__mshr_write_grant_if_pop;
  logic wmb_allocation_controller__e3_grant_if_pop;
  logic wmb_allocation_controller__e3_grant_if_force_e3_pop;

  // E1 arbitration names the source that actually claimed the stage.
  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e1_e2_reg_enqueue#fire#where#from_be
  assign e1_e2_enqueue_from_be = e1__misaligned_fire
      || e1__load_p1_fire
      || e1__store_p1_fire
      || e1__amo_p1_fire
      || e1__lr_p1_fire
      || e1__sc_p1_fire
      || e1__fence_p1_fire;
  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e1_e2_reg_enqueue#fire#where#from_lq
  assign e1_e2_enqueue_from_lq = lq__load_p5_fire || lq__amo_p4_fire || lq__lr_p4_fire;
  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e1_e2_reg_enqueue#fire#where#from_wmb
  assign e1_e2_enqueue_from_wmb = wmb__cache_write_p1_fire;
  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e1_e2_reg_enqueue#fire#where#from_isb
  assign e1_e2_enqueue_from_isb = isb__store_p4_fire || isb__sc_p4_fire;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e1_e2_reg_enqueue#fire
  assign route_e1_e2_reg_enqueue_fire = e1_e2_enqueue_from_be
      || e1_e2_enqueue_from_lq
      || e1_e2_enqueue_from_wmb
      || e1_e2_enqueue_from_isb;
  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e1_e2_reg_enqueue#payload
  always_comb begin
    if (e1_e2_enqueue_from_be) begin
      route_e1_e2_reg_enqueue_payload = e1__be_payload;
    end else if (e1_e2_enqueue_from_lq) begin
      route_e1_e2_reg_enqueue_payload = e1__lq_replay_payload;
    end else if (e1_e2_enqueue_from_wmb) begin
      route_e1_e2_reg_enqueue_payload = '0;
      route_e1_e2_reg_enqueue_payload.kind = schema_pkg::E1_E2_KIND_WMB_WRITE;
      route_e1_e2_reg_enqueue_payload.pa = wmb__cache_write_p1_payload.pa;
      route_e1_e2_reg_enqueue_payload.line = wmb__cache_write_p1_payload.data;
      route_e1_e2_reg_enqueue_payload.dirty = wmb__cache_write_p1_payload.dirty;
    end else begin
      route_e1_e2_reg_enqueue_payload = e1__isb_replay_payload;
    end
  end

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e1_e2_reg_release#fire
  assign route_e1_e2_reg_release_fire = e2__exception_p1_fire
      || e2__translation_fault_fire
      || e2__load_p2_fire
      || e2__store_p2_fire
      || e2__amo_p2_fire
      || e2__lr_p2_fire
      || e2__sc_p2_fire
      || e2__load_p6_fire
      || e2__amo_p5_fire
      || e2__lr_p5_fire
      || e2__store_p5_fire
      || e2__sc_p5_fire
      || e2__fence_p3_fire
      || e2__load_cache_miss_reissued_fire
      || e2__amo_cache_miss_reissued_fire
      || e2__lr_cache_miss_reissued_fire
      || e2__write_refill_req_fire
      || e2__cache_write_done_fire;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e2_wmb_pop#fire
  assign route_e2_wmb_pop_fire = wmb__cache_write_p1_fire;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e2_e3_reg_enqueue#fire
  assign route_e2_e3_reg_enqueue_fire = e2__exception_p1_fire
      || e2__translation_fault_fire
      || e2__load_p2_fire
      || e2__store_p2_fire
      || e2__amo_p2_fire
      || e2__lr_p2_fire
      || e2__sc_p2_fire
      || e2__load_p6_fire
      || e2__amo_p5_fire
      || e2__lr_p5_fire
      || e2__store_p5_fire
      || e2__sc_p5_fire
      || e2__fence_p3_fire;
  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e2_e3_reg_enqueue#payload
  assign route_e2_e3_reg_enqueue_payload = e2__e3_payload;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e2_e3_reg_release#fire
  assign route_e2_e3_reg_release_fire = e3__release_without_wmb_handoff || e3__store_wmb_handoff_fire;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e3_e4_reg_release#fire
  assign route_e3_e4_reg_release_fire = e4__done_with_forwarding_fire;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e2_evict_reg_enqueue#fire
  assign route_e2_evict_reg_enqueue_fire = e2__evict_dirty_fire || e2__fence_evict_dirty_fire;
  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_e2_evict_reg_enqueue#payload
  // Capture the victim from the accepted install or fence sweep.
  assign route_e2_evict_reg_enqueue_payload = e2__evict_dirty_fire
      ? e2__evict_dirty_payload : e2__fence_evict_dirty_payload;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_l1d_sram_fence_evict_dirty#fire
  assign route_l1d_sram_fence_evict_dirty_fire = e2__fence_evict_dirty_fire;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_wmb_allocation_controller_cache_write_p1#fire
  assign route_wmb_allocation_controller_cache_write_p1_fire = wmb__cache_write_p1_fire;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_io_request_controller_load_io_done#fire
  assign route_io_request_controller_load_io_done_fire = lq__load_io_done_fire;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_mshr_store_wmb_handoff#fire
  assign route_mshr_store_wmb_handoff_fire = e3__store_wmb_handoff_fire;
  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_mshr_store_wmb_handoff#payload
  assign route_mshr_store_wmb_handoff_payload.pa = e3__store_wmb_handoff_payload.pa;

  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_mshr_store_wmb_merge#fire
  assign route_mshr_store_wmb_merge_fire = isb__store_wmb_merge_fire;
  // doc: docs/Cache/module_spec/json/cache_top.json#events#route_mshr_store_wmb_merge#payload
  assign route_mshr_store_wmb_merge_payload.pa = isb__store_wmb_merge_payload.pa;

  // Clock, event, and payload bindings from the parent connections table.
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#e1
  e1 u_e1 (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_event#global_flush
      .global_flush_fire(global_flush),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#be_lsu_issue_pld
      .be_lsu_issue_pld(be_lsu_issue_pld),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#be_lsu_issue_valid
      .be_lsu_issue_valid(be_lsu_issue_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#e1_e2_ready_if_no_pop
      .e1_e2_ready_if_no_pop(e1_e2_reg__can_accept_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#e1_e2_ready_if_pop
      .e1_e2_ready_if_pop(e1_e2_reg__can_accept_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#e1_e2_ready_if_force_e3_pop
      .e1_e2_ready_if_force_e3_pop(e1_e2_reg__can_accept_if_force_e3_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#e3_grant_if_force_e3_pop
      .e3_grant_if_force_e3_pop(wmb_allocation_controller__e3_grant_if_force_e3_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#lq_empty
      .lq_empty(lq__empty),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#fault_valid
      .fault_valid(misalignment_controller__fault_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#lq_slot_available
      .lq_slot_available(lq__slot_available),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#isb_slot_available
      .isb_slot_available(isb__slot_available_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#isb_empty
      .isb_empty(isb__empty),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#atomic_busy
      .atomic_busy(isb__atomic_busy),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#l1d_normal
      .l1d_normal(l1d_sram__normal),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#lq_reissue_valid
      .lq_reissue_valid(lq__reissue_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#wmb_head_valid
      .wmb_head_valid(wmb__head_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#isb_candidate_valid
      .isb_candidate_valid(isb__l1d_candidate_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#fence_ready
      .fence_ready(memory_order_controller__fence_ready),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#va
      .va(agu__va),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#fault_cause
      .fault_cause(misalignment_controller__fault_cause),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#lq_tail_id
      .lq_tail_id(lq__tail_id),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#isb_tail_id
      .isb_tail_id(isb__tail_id),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#mshr_available_count
      .mshr_available_count(mshr__available_count_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#lq_reissue
      .lq_reissue(lq__reissue),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1#in_static_info#isb_candidate
      .isb_candidate(isb__l1d_candidate),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#lq_reissue_grant
      .lq_reissue_grant_fire(e1__lq_reissue_grant_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#misaligned
      .misaligned_fire(e1__misaligned_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#load_p1
      .load_p1_fire(e1__load_p1_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#load_p1
      .load_p1_payload(e1__load_p1_payload),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#store_p1
      .store_p1_fire(e1__store_p1_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#store_p1
      .store_p1_payload(e1__store_p1_payload),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#amo_p1
      .amo_p1_fire(e1__amo_p1_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#amo_p1
      .amo_p1_payload(e1__amo_p1_payload),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#lr_p1
      .lr_p1_fire(e1__lr_p1_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#lr_p1
      .lr_p1_payload(e1__lr_p1_payload),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#sc_p1
      .sc_p1_fire(e1__sc_p1_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#sc_p1
      .sc_p1_payload(e1__sc_p1_payload),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#fence_p1
      .fence_p1_fire(e1__fence_p1_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#wmb_write_grant
      .wmb_write_grant_fire(e1__wmb_write_grant_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#isb_read_grant
      .isb_read_grant_fire(e1__isb_read_grant_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#read_access
      .read_access_fire(e1__read_access_fire),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_event#read_access
      .read_access_payload(e1__read_access_payload),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_static_info#lsu_be_issue_ready
      .lsu_be_issue_ready(e1__lsu_be_issue_ready),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_static_info#be_payload
      .be_payload(e1__be_payload),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_static_info#lq_replay_payload
      .lq_replay_payload(e1__lq_replay_payload),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_static_info#isb_replay_payload
      .isb_replay_payload(e1__isb_replay_payload),
      // doc: docs/Cache/module_spec/json/e1.json#interface#output#out_static_info#select_force_e3_pop
      .select_force_e3_pop(e1__select_force_e3_pop)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#e2
  e2 u_e2 (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_event#global_flush
      .global_flush_fire(global_flush),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_event#wmb_pop
      .wmb_pop_fire(route_e2_wmb_pop_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_event#pte_req_done
      .pte_req_done_fire(tmq__pte_req_done_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_event#pte_req_done
      .pte_req_done_payload(tmq__pte_req_done_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#valid
      .valid(e1_e2_reg__valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#occupied
      .occupied(e1_e2_reg__occupied),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#e2_e3_ready_if_no_pop
      .e2_e3_ready_if_no_pop(e2_e3_reg__can_accept_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#e2_e3_ready_if_pop
      .e2_e3_ready_if_pop(e2_e3_reg__can_accept_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#e2_e3_ready_if_force_e3_pop
      .e2_e3_ready_if_force_e3_pop(e2_e3_reg__can_accept_if_force_e3_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#select_force_e3_pop
      .select_force_e3_pop(e1__select_force_e3_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#e2_evict_ready
      .e2_evict_ready(evict__evict_ready),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#evict_occupied
      .evict_occupied(e2_evict_reg__occupied),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#tmq_available
      .tmq_available(tmq__can_accept),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#walk_pending
      .walk_pending(tmq__walk_pending),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#walk_fault_valid
      .walk_fault_valid(e1_e2_reg__walk_fault_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#mshr_slot_if_no_pop
      .mshr_slot_if_no_pop(mshr__slot_available_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#mshr_slot_if_pop
      .mshr_slot_if_pop(mshr__slot_available_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#mshr_slot_if_force_e3_pop
      .mshr_slot_if_force_e3_pop(mshr__slot_available_if_force_e3_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#wmb_hit_if_no_pop
      .wmb_hit_if_no_pop(wmb__lookup_hit_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#wmb_hit_if_pop
      .wmb_hit_if_pop(wmb__lookup_hit_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#wmb_hit_if_force_e3_pop
      .wmb_hit_if_force_e3_pop(wmb__lookup_hit_if_force_e3_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#l1d_hit
      .l1d_hit(l1d_sram__lookup_hit),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#normal
      .normal(l1d_sram__normal),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#write_lookup_valid
      .write_lookup_valid(l1d_sram__write_lookup_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#write_ready
      .write_ready(l1d_sram__write_ready),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#victim_valid
      .victim_valid(l1d_sram__victim_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#sweep_active
      .sweep_active(l1d_sram__sweep_active),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#sweep_position_valid
      .sweep_position_valid(l1d_sram__sweep_position_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#sweep_dirty
      .sweep_dirty(l1d_sram__sweep_dirty),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#sweep_complete
      .sweep_complete(l1d_sram__sweep_complete),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#noc_lsu_write_pending
      .noc_lsu_write_pending(noc_lsu_write_pending),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#walk_fault_cause
      .walk_fault_cause(e1_e2_reg__walk_fault_cause),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#wmb_data
      .wmb_data(wmb__lookup_data),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#l1d_data
      .l1d_data(l1d_sram__lookup_data),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#prefilter_mask
      .prefilter_mask(isb__prefilter_mask),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#payload
      .payload(e1_e2_reg__payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#translation
      .translation(dtlb__translation),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#victim
      .victim(l1d_sram__victim),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2#in_static_info#sweep_line
      .sweep_line(l1d_sram__sweep_line),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#pte_req
      .pte_req_fire(e2__pte_req_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#pte_req
      .pte_req_payload(e2__pte_req_payload),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#exception_p1
      .exception_p1_fire(e2__exception_p1_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#translation_fault
      .translation_fault_fire(e2__translation_fault_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#read_refill_req
      .read_refill_req_fire(e2__read_refill_req_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#read_refill_req
      .read_refill_req_payload(e2__read_refill_req_payload),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#load_p2
      .load_p2_fire(e2__load_p2_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#store_p2
      .store_p2_fire(e2__store_p2_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#amo_p2
      .amo_p2_fire(e2__amo_p2_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#lr_p2
      .lr_p2_fire(e2__lr_p2_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#sc_p2
      .sc_p2_fire(e2__sc_p2_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#load_p6
      .load_p6_fire(e2__load_p6_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#amo_p5
      .amo_p5_fire(e2__amo_p5_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#lr_p5
      .lr_p5_fire(e2__lr_p5_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#load_cache_miss_reissued
      .load_cache_miss_reissued_fire(e2__load_cache_miss_reissued_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#amo_cache_miss_reissued
      .amo_cache_miss_reissued_fire(e2__amo_cache_miss_reissued_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#lr_cache_miss_reissued
      .lr_cache_miss_reissued_fire(e2__lr_cache_miss_reissued_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#reserve_lr
      .reserve_lr_fire(e2__reserve_lr_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#reserve_lr
      .reserve_lr_payload(e2__reserve_lr_payload),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#write_refill_req
      .write_refill_req_fire(e2__write_refill_req_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#write_refill_req
      .write_refill_req_payload(e2__write_refill_req_payload),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#store_p5
      .store_p5_fire(e2__store_p5_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#sc_p5
      .sc_p5_fire(e2__sc_p5_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#evict_dirty
      .evict_dirty_fire(e2__evict_dirty_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#evict_dirty
      .evict_dirty_payload(e2__evict_dirty_payload),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#cache_write_p2
      .cache_write_p2_fire(e2__cache_write_p2_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#cache_write_done
      .cache_write_done_fire(e2__cache_write_done_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#fence_p2
      .fence_p2_fire(e2__fence_p2_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#invalidate_dtlb
      .invalidate_dtlb_fire(e2__invalidate_dtlb_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#cancel_fence
      .cancel_fence_fire(e2__cancel_fence_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#fence_next_line
      .fence_next_line_fire(e2__fence_next_line_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#fence_evict_dirty
      .fence_evict_dirty_fire(e2__fence_evict_dirty_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#fence_evict_dirty
      .fence_evict_dirty_payload(e2__fence_evict_dirty_payload),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#fence_p3
      .fence_p3_fire(e2__fence_p3_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_event#read_hit_commit
      .read_hit_commit_fire(e2__read_hit_commit_fire),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_static_info#lookup_valid
      .lookup_valid(e2__lookup_valid),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_static_info#lookup
      .lookup(e2__lookup),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_static_info#lookup_pa
      .lookup_pa(e2__lookup_pa),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_static_info#release_feasibility
      .release_feasibility(e2__release_feasibility),
      // doc: docs/Cache/module_spec/json/e2.json#interface#output#out_static_info#e3_payload
      .e3_payload(e2__e3_payload)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#e3
  e3 u_e3 (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_event#load_accept
      .load_accept_fire(completion_controller__e3_load_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_event#amo_accept
      .amo_accept_fire(completion_controller__e3_amo_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_event#lr_accept
      .lr_accept_fire(completion_controller__e3_lr_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_event#fence_accept
      .fence_accept_fire(completion_controller__e3_fence_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_event#exception_accept
      .exception_accept_fire(completion_controller__e3_exception_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_event#wmb_accept
      .wmb_accept_fire(wmb_allocation_controller__e3_allocate_grant_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_event#late_merge_release
      .late_merge_release_fire(isb__late_merge_release_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_event#late_merge_release
      .late_merge_release_payload(isb__late_merge_release_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#valid
      .valid(e2_e3_reg__valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#payload
      .payload(e2_e3_reg__payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#e4_ready
      .e4_ready(e3_e4_reg__can_accept),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#bypass_seen
      .bypass_seen(e2_e3_reg__bypass_seen),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#forward_snapshot_valid
      .forward_snapshot_valid(e2_e3_reg__forward_snapshot_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#forward_snapshot
      .forward_snapshot(e2_e3_reg__forward_snapshot),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#older_isb_mask
      .older_isb_mask(lq__forward_older_isb_mask),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#forward_mask
      .forward_mask(isb__forward_mask),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#forward_data
      .forward_data(isb__forward_data),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#shaped_data
      .shaped_data(data_shape__e3_result),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#amo_result
      .amo_result(amo_op__amo_result),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#metadata_needed
      .metadata_needed(lq__metadata_needed),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#amo_metadata_needed
      .amo_metadata_needed(isb__amo_metadata_needed),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#amo_result_needed
      .amo_result_needed(isb__amo_result_needed),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#write_lookup_valid
      .write_lookup_valid(isb__write_lookup_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3#in_static_info#write_lookup
      .write_lookup(isb__write_lookup),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_forward
      .capture_forward_fire(e3__capture_forward_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_forward
      .capture_forward_payload(e3__capture_forward_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_load_metadata
      .capture_load_metadata_fire(e3__capture_load_metadata_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_load_metadata
      .capture_load_metadata_payload(e3__capture_load_metadata_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_store_metadata
      .capture_store_metadata_fire(e3__capture_store_metadata_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_store_metadata
      .capture_store_metadata_payload(e3__capture_store_metadata_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_amo_metadata
      .capture_amo_metadata_fire(e3__capture_amo_metadata_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_amo_metadata
      .capture_amo_metadata_payload(e3__capture_amo_metadata_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_lr_metadata
      .capture_lr_metadata_fire(e3__capture_lr_metadata_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#capture_lr_metadata
      .capture_lr_metadata_payload(e3__capture_lr_metadata_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#load_p3
      .load_p3_fire(e3__load_p3_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#load_p3
      .load_p3_payload(e3__load_p3_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#sc_p3
      .sc_p3_fire(e3__sc_p3_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#sc_p3
      .sc_p3_payload(e3__sc_p3_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#store_issue
      .store_issue_fire(e3__store_issue_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#store_issue
      .store_issue_payload(e3__store_issue_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#store_wmb_handoff
      .store_wmb_handoff_fire(e3__store_wmb_handoff_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#store_wmb_handoff
      .store_wmb_handoff_payload(e3__store_wmb_handoff_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#done_no_forwarding
      .done_no_forwarding_fire(e3__done_no_forwarding_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#done_no_forwarding
      .done_no_forwarding_payload(e3__done_no_forwarding_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#amo_read_done
      .amo_read_done_fire(e3__amo_read_done_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#amo_read_done
      .amo_read_done_payload(e3__amo_read_done_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#amo_read_end
      .amo_read_end_fire(e3__amo_read_end_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#amo_read_end
      .amo_read_end_payload(e3__amo_read_end_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#lr_done
      .lr_done_fire(e3__lr_done_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#lr_done
      .lr_done_payload(e3__lr_done_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#read_exception
      .read_exception_fire(e3__read_exception_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#read_exception
      .read_exception_payload(e3__read_exception_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#write_exception
      .write_exception_fire(e3__write_exception_fire),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_event#write_exception
      .write_exception_payload(e3__write_exception_payload),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#lq_lookup_id
      .lq_lookup_id(e3__lq_lookup_id),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#isb_lookup_id
      .isb_lookup_id(e3__isb_lookup_id),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#forward_query
      .forward_query(e3__forward_query),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#shape_input
      .shape_input(e3__shape_input),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#amo_input
      .amo_input(e3__amo_input),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#wmb_valid
      .wmb_valid(e3__wmb_valid),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#wmb_candidate
      .wmb_candidate(e3__wmb_candidate),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#complete_valid
      .complete_valid(e3__complete_valid),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#complete_candidate
      .complete_candidate(e3__complete_candidate),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#complete_bypass_seen
      .complete_bypass_seen(e3__complete_bypass_seen),
      // doc: docs/Cache/module_spec/json/e3.json#interface#output#out_static_info#release_without_wmb_handoff
      .release_without_wmb_handoff(e3__release_without_wmb_handoff)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#e4
  e4 u_e4 (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e4#in_event#read_accept
      .read_accept_fire(completion_controller__e4_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e4#in_static_info#valid
      .valid(e3_e4_reg__valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e4#in_static_info#payload
      .payload(e3_e4_reg__payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e4#in_static_info#bypass_seen
      .bypass_seen(e3_e4_reg__bypass_seen),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e4#in_static_info#merged_line
      .merged_line(ld_data_merge__merged_line),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e4#in_static_info#shaped_data
      .shaped_data(data_shape__e4_result),
      // doc: docs/Cache/module_spec/json/e4.json#interface#output#out_event#done_with_forwarding
      .done_with_forwarding_fire(e4__done_with_forwarding_fire),
      // doc: docs/Cache/module_spec/json/e4.json#interface#output#out_event#done_with_forwarding
      .done_with_forwarding_payload(e4__done_with_forwarding_payload),
      // doc: docs/Cache/module_spec/json/e4.json#interface#output#out_static_info#merge_input
      .merge_input(e4__merge_input),
      // doc: docs/Cache/module_spec/json/e4.json#interface#output#out_static_info#shape_input
      .shape_input(e4__shape_input),
      // doc: docs/Cache/module_spec/json/e4.json#interface#output#out_static_info#complete_valid
      .complete_valid(e4__complete_valid),
      // doc: docs/Cache/module_spec/json/e4.json#interface#output#out_static_info#complete_candidate
      .complete_candidate(e4__complete_candidate),
      // doc: docs/Cache/module_spec/json/e4.json#interface#output#out_static_info#complete_bypass_seen
      .complete_bypass_seen(e4__complete_bypass_seen)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#evict
  evict u_evict (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#evict#in_static_info#valid
      .valid(e2_evict_reg__valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#evict#in_static_info#payload
      .payload(e2_evict_reg__payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#evict#in_static_info#noc_lsu_evict_ready
      .noc_lsu_evict_ready(noc_lsu_evict_ready),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#evict#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/evict.json#interface#output#out_event#evict_done
      .evict_done_fire(evict__evict_done_fire),
      // doc: docs/Cache/module_spec/json/evict.json#interface#output#out_static_info#lsu_noc_evict_vld
      .lsu_noc_evict_vld(evict__lsu_noc_evict_vld),
      // doc: docs/Cache/module_spec/json/evict.json#interface#output#out_static_info#lsu_noc_evict_pa_line
      .lsu_noc_evict_pa_line(evict__lsu_noc_evict_pa_line),
      // doc: docs/Cache/module_spec/json/evict.json#interface#output#out_static_info#lsu_noc_evict_data
      .lsu_noc_evict_data(evict__lsu_noc_evict_data),
      // doc: docs/Cache/module_spec/json/evict.json#interface#output#out_static_info#evict_ready
      .evict_ready(evict__evict_ready)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_event#wakeup
  assign e1_e2_reg__wakeup_payload.self_tag = be_lsu_wakeup_tag;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#e1_e2_reg
  e1_e2_reg u_e1_e2_reg (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_event#enqueue
      .enqueue_fire(route_e1_e2_reg_enqueue_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_event#enqueue
      .enqueue_payload(route_e1_e2_reg_enqueue_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_event#release
      .release_fire(route_e1_e2_reg_release_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_event#global_flush
      .global_flush_fire(global_flush),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_event#wakeup
      .wakeup_fire(be_lsu_wakeup_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_event#wakeup
      .wakeup_payload(e1_e2_reg__wakeup_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_event#pte_req_done
      .pte_req_done_fire(tmq__pte_req_done_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_event#pte_req_done
      .pte_req_done_payload(tmq__pte_req_done_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_static_info#accepted_walk
      .accepted_walk(tmq__accepted_walk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e1_e2_reg#in_static_info#release_feasibility
      .release_feasibility(e2__release_feasibility),
      // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output#out_static_info#walk_fault_valid
      .walk_fault_valid(e1_e2_reg__walk_fault_valid),
      // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output#out_static_info#walk_fault_cause
      .walk_fault_cause(e1_e2_reg__walk_fault_cause),
      // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output#out_static_info#authorized_store
      .authorized_store(e1_e2_reg__authorized_store),
      // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output#out_static_info#payload
      .payload(e1_e2_reg__payload),
      // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output#out_static_info#valid
      .valid(e1_e2_reg__valid),
      // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output#out_static_info#occupied
      .occupied(e1_e2_reg__occupied),
      // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output#out_static_info#can_accept_if_no_pop
      .can_accept_if_no_pop(e1_e2_reg__can_accept_if_no_pop),
      // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output#out_static_info#can_accept_if_pop
      .can_accept_if_pop(e1_e2_reg__can_accept_if_pop),
      // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output#out_static_info#can_accept_if_force_e3_pop
      .can_accept_if_force_e3_pop(e1_e2_reg__can_accept_if_force_e3_pop)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#wakeup
  assign e2_e3_reg__wakeup_payload.self_tag = be_lsu_wakeup_tag;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#e2_e3_reg
  e2_e3_reg u_e2_e3_reg (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#enqueue
      .enqueue_fire(route_e2_e3_reg_enqueue_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#enqueue
      .enqueue_payload(route_e2_e3_reg_enqueue_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#release
      .release_fire(route_e2_e3_reg_release_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#global_flush
      .global_flush_fire(global_flush),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#wakeup
      .wakeup_fire(be_lsu_wakeup_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#wakeup
      .wakeup_payload(e2_e3_reg__wakeup_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#bypass_seen
      .bypass_seen_fire(completion_controller__e3_bypass_seen_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#capture_forward
      .capture_forward_fire(e3__capture_forward_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_event#capture_forward
      .capture_forward_payload(e3__capture_forward_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_static_info#release_without_wmb_handoff
      .release_without_wmb_handoff(e3__release_without_wmb_handoff),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_static_info#wmb_handoff_if_no_pop
      .wmb_handoff_if_no_pop(wmb_allocation_controller__e3_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_static_info#wmb_handoff_if_pop
      .wmb_handoff_if_pop(wmb_allocation_controller__e3_grant_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_e3_reg#in_static_info#wmb_handoff_if_force_e3_pop
      .wmb_handoff_if_force_e3_pop(wmb_allocation_controller__e3_grant_if_force_e3_pop),
      // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output#out_static_info#payload
      .payload(e2_e3_reg__payload),
      // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output#out_static_info#bypass_seen
      .bypass_seen(e2_e3_reg__bypass_seen),
      // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output#out_static_info#forward_snapshot_valid
      .forward_snapshot_valid(e2_e3_reg__forward_snapshot_valid),
      // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output#out_static_info#forward_snapshot
      .forward_snapshot(e2_e3_reg__forward_snapshot),
      // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output#out_static_info#valid
      .valid(e2_e3_reg__valid),
      // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output#out_static_info#occupied
      .occupied(e2_e3_reg__occupied),
      // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output#out_static_info#can_accept_if_no_pop
      .can_accept_if_no_pop(e2_e3_reg__can_accept_if_no_pop),
      // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output#out_static_info#can_accept_if_pop
      .can_accept_if_pop(e2_e3_reg__can_accept_if_pop),
      // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output#out_static_info#can_accept_if_force_e3_pop
      .can_accept_if_force_e3_pop(e2_e3_reg__can_accept_if_force_e3_pop)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3_e4_reg#in_event#wakeup
  assign e3_e4_reg__wakeup_payload.self_tag = be_lsu_wakeup_tag;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#e3_e4_reg
  e3_e4_reg u_e3_e4_reg (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3_e4_reg#in_event#enqueue
      .enqueue_fire(e3__load_p3_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3_e4_reg#in_event#enqueue
      .enqueue_payload(e3__load_p3_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3_e4_reg#in_event#release
      .release_fire(route_e3_e4_reg_release_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3_e4_reg#in_event#global_flush
      .global_flush_fire(global_flush),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3_e4_reg#in_event#wakeup
      .wakeup_fire(be_lsu_wakeup_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3_e4_reg#in_event#wakeup
      .wakeup_payload(e3_e4_reg__wakeup_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3_e4_reg#in_event#bypass_seen
      .bypass_seen_fire(completion_controller__e4_bypass_seen_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e3_e4_reg#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output#out_static_info#payload
      .payload(e3_e4_reg__payload),
      // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output#out_static_info#bypass_seen
      .bypass_seen(e3_e4_reg__bypass_seen),
      // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output#out_static_info#valid
      .valid(e3_e4_reg__valid),
      // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output#out_static_info#occupied
      .occupied(e3_e4_reg__occupied),
      // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output#out_static_info#can_accept
      .can_accept(e3_e4_reg__can_accept)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#e2_evict_reg
  e2_evict_reg u_e2_evict_reg (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_evict_reg#in_event#enqueue
      .enqueue_fire(route_e2_evict_reg_enqueue_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_evict_reg#in_event#enqueue
      .enqueue_payload(route_e2_evict_reg_enqueue_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_evict_reg#in_event#release
      .release_fire(evict__evict_done_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#e2_evict_reg#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/e2_evict_reg.json#interface#output#out_static_info#payload
      .payload(e2_evict_reg__payload),
      // doc: docs/Cache/module_spec/json/e2_evict_reg.json#interface#output#out_static_info#valid
      .valid(e2_evict_reg__valid),
      // doc: docs/Cache/module_spec/json/e2_evict_reg.json#interface#output#out_static_info#occupied
      .occupied(e2_evict_reg__occupied)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#agu
  agu u_agu (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#agu#in_static_info#rs1_data
      .rs1_data(be_lsu_issue_pld.rs1_data),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#agu#in_static_info#imm_valid
      .imm_valid(be_lsu_issue_pld.imm_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#agu#in_static_info#imm_data
      .imm_data(be_lsu_issue_pld.imm_data),
      // doc: docs/Cache/module_spec/json/agu.json#interface#output#out_static_info#va
      .va(agu__va)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#dtlb
  dtlb #(.N_PMP(N_PMP)) u_dtlb (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_event#invalidate_dtlb
      .invalidate_dtlb_fire(e2__invalidate_dtlb_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_event#write_pte
      .write_pte_fire(tmq__write_pte_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_event#write_pte
      .write_pte_payload(tmq__write_pte_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_static_info#lookup_valid
      .lookup_valid(e2__lookup_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_static_info#lookup
      .lookup(e2__lookup),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_static_info#be_lsu_csr_satp
      .be_lsu_csr_satp(be_lsu_csr_satp),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_static_info#be_lsu_csr_priv
      .be_lsu_csr_priv(be_lsu_csr_priv),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_static_info#be_lsu_csr_sum
      .be_lsu_csr_sum(be_lsu_csr_sum),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_static_info#be_lsu_csr_mxr
      .be_lsu_csr_mxr(be_lsu_csr_mxr),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_static_info#pmp_entries
      .pmp_entries(pmp_entries),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dtlb#in_static_info#pma
      .pma(pma),
      // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#invalidation_active
      .invalidation_active(dtlb__invalidation_active),
      // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation
      .translation(dtlb__translation)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_static_info#write_payload
  assign l1d_sram__write_payload.data = e1_e2_reg__payload.line;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_static_info#write_payload
  assign l1d_sram__write_payload.dirty = e1_e2_reg__payload.dirty;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#l1d_sram
  l1d_sram u_l1d_sram (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#read_access
      .read_access_fire(e1__read_access_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#read_access
      .read_access_payload(e1__read_access_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#cache_write_p1
      .cache_write_p1_fire(wmb__cache_write_p1_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#cache_write_p1
      .cache_write_p1_payload(wmb__cache_write_p1_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#cache_write_p2
      .cache_write_p2_fire(e2__cache_write_p2_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#cache_write_done
      .cache_write_done_fire(e2__cache_write_done_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#reserve_lr
      .reserve_lr_fire(e2__reserve_lr_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#reserve_lr
      .reserve_lr_payload(e2__reserve_lr_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#read_hit_commit
      .read_hit_commit_fire(e2__read_hit_commit_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#fence_next_line
      .fence_next_line_fire(e2__fence_next_line_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#cancel_fence
      .cancel_fence_fire(e2__cancel_fence_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#fence_p2
      .fence_p2_fire(e2__fence_p2_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#fence_evict_dirty
      .fence_evict_dirty_fire(route_l1d_sram_fence_evict_dirty_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#fence_p3
      .fence_p3_fire(e2__fence_p3_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#global_flush
      .global_flush_fire(global_flush),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#clear_reservation
      .clear_reservation_fire(isb__clear_reservation_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_event#sc_failed
      .sc_failed_fire(isb__sc_failed_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_static_info#lookup_pa
      .lookup_pa(e2__lookup_pa),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_static_info#reservation_check_pa
      .reservation_check_pa(isb__reservation_check_pa),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#l1d_sram#in_static_info#write_payload
      .write_payload(l1d_sram__write_payload),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#lookup_hit
      .lookup_hit(l1d_sram__lookup_hit),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#lookup_data
      .lookup_data(l1d_sram__lookup_data),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#victim_valid
      .victim_valid(l1d_sram__victim_valid),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#victim
      .victim(l1d_sram__victim),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#sweep_position_valid
      .sweep_position_valid(l1d_sram__sweep_position_valid),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#sweep_dirty
      .sweep_dirty(l1d_sram__sweep_dirty),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#sweep_complete
      .sweep_complete(l1d_sram__sweep_complete),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#sweep_active
      .sweep_active(l1d_sram__sweep_active),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#write_lookup_valid
      .write_lookup_valid(l1d_sram__write_lookup_valid),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#write_ready
      .write_ready(l1d_sram__write_ready),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#normal
      .normal(l1d_sram__normal),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#write_in_progress
      .write_in_progress(l1d_sram__write_in_progress),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#sweep_line
      .sweep_line(l1d_sram__sweep_line),
      // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#output#out_static_info#reservation_match
      .reservation_match(l1d_sram__reservation_match)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#wakeup
  assign isb__wakeup_payload.self_tag = be_lsu_wakeup_tag;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#prefilter
  assign isb__prefilter.va = e1_e2_reg__payload.va;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#prefilter
  assign isb__prefilter.older_isb_mask = lq__prefilter_older_isb_mask;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#late_merge
  assign isb__late_merge.isb_id = e3__isb_lookup_id;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#late_merge
  assign isb__late_merge.pa = e3__wmb_candidate.pa;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#isb
  isb u_isb (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#store_p1
      .store_p1_fire(e1__store_p1_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#store_p1
      .store_p1_payload(e1__store_p1_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#sc_p1
      .sc_p1_fire(e1__sc_p1_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#sc_p1
      .sc_p1_payload(e1__sc_p1_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#amo_p1
      .amo_p1_fire(e1__amo_p1_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#amo_p1
      .amo_p1_payload(e1__amo_p1_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#global_flush
      .global_flush_fire(global_flush),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#wakeup
      .wakeup_fire(be_lsu_wakeup_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#wakeup
      .wakeup_payload(isb__wakeup_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#capture_store_metadata
      .capture_store_metadata_fire(e3__capture_store_metadata_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#capture_store_metadata
      .capture_store_metadata_payload(e3__capture_store_metadata_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#capture_amo_metadata
      .capture_amo_metadata_fire(e3__capture_amo_metadata_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#capture_amo_metadata
      .capture_amo_metadata_payload(e3__capture_amo_metadata_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#sc_p3
      .sc_p3_fire(e3__sc_p3_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#sc_p3
      .sc_p3_payload(e3__sc_p3_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#store_issue
      .store_issue_fire(e3__store_issue_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#store_issue
      .store_issue_payload(e3__store_issue_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#amo_read_done
      .amo_read_done_fire(e3__amo_read_done_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#amo_read_done
      .amo_read_done_payload(e3__amo_read_done_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#write_exception
      .write_exception_fire(e3__write_exception_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#write_exception
      .write_exception_payload(e3__write_exception_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#store_wmb_handoff
      .store_wmb_handoff_fire(e3__store_wmb_handoff_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#store_wmb_handoff
      .store_wmb_handoff_payload(e3__store_wmb_handoff_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#publish_refill_write
      .publish_refill_write_fire(mshr__publish_refill_write_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#publish_refill_write
      .publish_refill_write_payload(mshr__publish_refill_write_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#store_reissue
      .store_reissue_fire(mshr__store_reissue_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#store_reissue
      .store_reissue_payload(mshr__store_reissue_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#isb_read_grant
      .isb_read_grant_fire(e1__isb_read_grant_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#io_grant
      .io_grant_fire(io_request_controller__store_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#sc_complete_grant
      .sc_complete_grant_fire(completion_controller__isb_sc_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#store_done_grant
      .store_done_grant_fire(completion_controller__isb_store_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_event#bypass_seen
      .bypass_seen_fire(completion_controller__isb_sc_bypass_seen_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#wmb_hit
      .wmb_hit(wmb__store_lookup_hit),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#reservation_match
      .reservation_match(l1d_sram__reservation_match),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#lq_active_mask
      .lq_active_mask(lq__active_mask),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#lq_release_mask
      .lq_release_mask(lq__release_mask),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#load_order
      .load_order(lq__load_order),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#prefilter
      .prefilter(isb__prefilter),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#forward
      .forward(e3__forward_query),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#write_lookup_id
      .write_lookup_id(e3__isb_lookup_id),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#refill_lookup_id
      .refill_lookup_id(mshr__refill_lookup_id),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#amo_lookup_id
      .amo_lookup_id(e3__isb_lookup_id),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#late_merge_valid
      .late_merge_valid(e3__wmb_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#late_merge
      .late_merge(isb__late_merge),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#e3_accept_if_no_pop
      .e3_accept_if_no_pop(wmb_allocation_controller__e3_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#isb#in_static_info#refill_accept_if_no_pop
      .refill_accept_if_no_pop(wmb_allocation_controller__mshr_write_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_event#store_p4
      .store_p4_fire(isb__store_p4_fire),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_event#sc_p4
      .sc_p4_fire(isb__sc_p4_fire),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_event#store_wmb_merge
      .store_wmb_merge_fire(isb__store_wmb_merge_fire),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_event#store_wmb_merge
      .store_wmb_merge_payload(isb__store_wmb_merge_payload),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_event#late_merge_release
      .late_merge_release_fire(isb__late_merge_release_fire),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_event#late_merge_release
      .late_merge_release_payload(isb__late_merge_release_payload),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_event#sc_failed
      .sc_failed_fire(isb__sc_failed_fire),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_event#clear_reservation
      .clear_reservation_fire(isb__clear_reservation_fire),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#l1d_candidate_valid
      .l1d_candidate_valid(isb__l1d_candidate_valid),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#l1d_candidate
      .l1d_candidate(isb__l1d_candidate),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#empty
      .empty(isb__empty),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#tail_id
      .tail_id(isb__tail_id),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#atomic_busy
      .atomic_busy(isb__atomic_busy),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#active_mask
      .active_mask(isb__active_mask),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#release_mask
      .release_mask(isb__release_mask),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#wmb_lookup_pa
      .wmb_lookup_pa(isb__wmb_lookup_pa),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#reservation_check_pa
      .reservation_check_pa(isb__reservation_check_pa),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#sc_complete_valid
      .sc_complete_valid(isb__sc_complete_valid),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#sc_complete
      .sc_complete(isb__sc_complete),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#bypass_seen
      .bypass_seen(isb__bypass_seen),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#store_done_valid
      .store_done_valid(isb__store_done_valid),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#store_done
      .store_done(isb__store_done),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_pending_valid
      .io_pending_valid(isb__io_pending_valid),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_pending
      .io_pending(isb__io_pending),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_candidate_valid
      .io_candidate_valid(isb__io_candidate_valid),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_candidate
      .io_candidate(isb__io_candidate),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#prefilter_mask
      .prefilter_mask(isb__prefilter_mask),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#forward_mask
      .forward_mask(isb__forward_mask),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#forward_data
      .forward_data(isb__forward_data),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#write_lookup_valid
      .write_lookup_valid(isb__write_lookup_valid),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#write_lookup
      .write_lookup(isb__write_lookup),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#refill_lookup_valid
      .refill_lookup_valid(isb__refill_lookup_valid),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#refill_lookup
      .refill_lookup(isb__refill_lookup),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#amo_metadata_needed
      .amo_metadata_needed(isb__amo_metadata_needed),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#amo_result_needed
      .amo_result_needed(isb__amo_result_needed),
      // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#slot_available_if_no_pop
      .slot_available_if_no_pop(isb__slot_available_if_no_pop)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#amo_op
  amo_op u_amo_op (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#amo_op#in_static_info#amo_input
      .amo_input(e3__amo_input),
      // doc: docs/Cache/module_spec/json/amo_op.json#interface#output#out_static_info#amo_result
      .amo_result(amo_op__amo_result)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#ld_data_merge
  ld_data_merge u_ld_data_merge (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#ld_data_merge#in_static_info#merge_input
      .merge_input(e4__merge_input),
      // doc: docs/Cache/module_spec/json/ld_data_merge.json#interface#output#out_static_info#merged_line
      .merged_line(ld_data_merge__merged_line)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#misalignment_controller
  misalignment_controller u_misalignment_controller (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#misalignment_controller#in_static_info#va
      .va(agu__va),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#misalignment_controller#in_static_info#mem_funct3
      .mem_funct3(be_lsu_issue_pld.mem_funct3),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#misalignment_controller#in_static_info#req_property
      .req_property(be_lsu_issue_pld.req_property),
      // doc: docs/Cache/module_spec/json/misalignment_controller.json#interface#output#out_static_info#fault_valid
      .fault_valid(misalignment_controller__fault_valid),
      // doc: docs/Cache/module_spec/json/misalignment_controller.json#interface#output#out_static_info#fault_cause
      .fault_cause(misalignment_controller__fault_cause)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#data_shape
  data_shape u_data_shape (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#data_shape#in_static_info#e3_input
      .e3_input(e3__shape_input),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#data_shape#in_static_info#e4_input
      .e4_input(e4__shape_input),
      // doc: docs/Cache/module_spec/json/data_shape.json#interface#output#out_static_info#e3_result
      .e3_result(data_shape__e3_result),
      // doc: docs/Cache/module_spec/json/data_shape.json#interface#output#out_static_info#e4_result
      .e4_result(data_shape__e4_result)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#mshr
  mshr u_mshr (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#read_refill_req
      .read_refill_req_fire(e2__read_refill_req_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#read_refill_req
      .read_refill_req_payload(e2__read_refill_req_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#write_refill_req
      .write_refill_req_fire(e2__write_refill_req_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#write_refill_req
      .write_refill_req_payload(e2__write_refill_req_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#read_allocate_grant
      .read_allocate_grant_fire(wmb_allocation_controller__read_allocate_grant_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#write_allocate_grant
      .write_allocate_grant_fire(wmb_allocation_controller__write_allocate_grant_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#store_wmb_handoff
      .store_wmb_handoff_fire(route_mshr_store_wmb_handoff_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#store_wmb_handoff
      .store_wmb_handoff_payload(route_mshr_store_wmb_handoff_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#store_wmb_merge
      .store_wmb_merge_fire(route_mshr_store_wmb_merge_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_event#store_wmb_merge
      .store_wmb_merge_payload(route_mshr_store_wmb_merge_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#evict_buffer_valid
      .evict_buffer_valid(e2_evict_reg__valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#evict_buffer_pa_line
      .evict_buffer_pa_line(e2_evict_reg__payload.pa_line),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#evict_capture_valid
      .evict_capture_valid(route_e2_evict_reg_enqueue_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#evict_capture_pa_line
      .evict_capture_pa_line(route_e2_evict_reg_enqueue_payload.pa_line),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#noc_lsu_write_pending
      .noc_lsu_write_pending(noc_lsu_write_pending),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#noc_lsu_req_ready
      .noc_lsu_req_ready(noc_lsu_req_ready),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#noc_lsu_resp_vld
      .noc_lsu_resp_vld(noc_lsu_resp_vld),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#noc_lsu_resp_id
      .noc_lsu_resp_id(noc_lsu_resp_id),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#noc_lsu_resp_data
      .noc_lsu_resp_data(noc_lsu_resp_data),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#lq_refill_live
      .lq_refill_live(lq__refill_live),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#lq_refill_accept
      .lq_refill_accept(lq__refill_accept),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#dpb_line
      .dpb_line(dpb__head_line),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#refill_lookup_valid
      .refill_lookup_valid(isb__refill_lookup_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#refill_lookup
      .refill_lookup(isb__refill_lookup),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#read_allocate_if_no_pop
      .read_allocate_if_no_pop(wmb_allocation_controller__mshr_read_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#write_allocate_if_no_pop
      .write_allocate_if_no_pop(wmb_allocation_controller__mshr_write_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#read_allocate_if_pop
      .read_allocate_if_pop(wmb_allocation_controller__mshr_read_grant_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#mshr#in_static_info#write_allocate_if_pop
      .write_allocate_if_pop(wmb_allocation_controller__mshr_write_grant_if_pop),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#refill_read_p2
      .refill_read_p2_fire(mshr__refill_read_p2_fire),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#refill_read_p2
      .refill_read_p2_payload(mshr__refill_read_p2_payload),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#refill_write_p2
      .refill_write_p2_fire(mshr__refill_write_p2_fire),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#refill_write_p2
      .refill_write_p2_payload(mshr__refill_write_p2_payload),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#publish_refill_read
      .publish_refill_read_fire(mshr__publish_refill_read_fire),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#publish_refill_read
      .publish_refill_read_payload(mshr__publish_refill_read_payload),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#publish_refill_write
      .publish_refill_write_fire(mshr__publish_refill_write_fire),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#publish_refill_write
      .publish_refill_write_payload(mshr__publish_refill_write_payload),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#lq_reissue
      .lq_reissue_fire(mshr__lq_reissue_fire),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#lq_reissue
      .lq_reissue_payload(mshr__lq_reissue_payload),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#store_reissue
      .store_reissue_fire(mshr__store_reissue_fire),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_event#store_reissue
      .store_reissue_payload(mshr__store_reissue_payload),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#noc_req_valid
      .noc_req_valid(mshr__noc_req_valid),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#noc_req
      .noc_req(mshr__noc_req),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#read_publish_valid
      .read_publish_valid(mshr__read_publish_valid),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#write_publish_valid
      .write_publish_valid(mshr__write_publish_valid),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#read_publish
      .read_publish(mshr__read_publish),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#write_publish
      .write_publish(mshr__write_publish),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#refill_lookup_id
      .refill_lookup_id(mshr__refill_lookup_id),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#head_id
      .head_id(mshr__head_id),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#empty
      .empty(mshr__empty),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#available_count_if_no_pop
      .available_count_if_no_pop(mshr__available_count_if_no_pop),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#slot_available_if_no_pop
      .slot_available_if_no_pop(mshr__slot_available_if_no_pop),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#slot_available_if_pop
      .slot_available_if_pop(mshr__slot_available_if_pop),
      // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#slot_available_if_force_e3_pop
      .slot_available_if_force_e3_pop(mshr__slot_available_if_force_e3_pop)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#wmb
  wmb u_wmb (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_event#publish_refill_read
      .publish_refill_read_fire(mshr__publish_refill_read_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_event#publish_refill_read
      .publish_refill_read_payload(mshr__publish_refill_read_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_event#publish_refill_write
      .publish_refill_write_fire(mshr__publish_refill_write_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_event#publish_refill_write
      .publish_refill_write_payload(mshr__publish_refill_write_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_event#store_wmb_handoff
      .store_wmb_handoff_fire(e3__store_wmb_handoff_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_event#store_wmb_handoff
      .store_wmb_handoff_payload(e3__store_wmb_handoff_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_event#store_wmb_merge
      .store_wmb_merge_fire(isb__store_wmb_merge_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_event#store_wmb_merge
      .store_wmb_merge_payload(isb__store_wmb_merge_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_event#wmb_write_grant
      .wmb_write_grant_fire(e1__wmb_write_grant_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#lookup_pa
      .lookup_pa(e2__lookup_pa),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#merge_lookup_pa
      .merge_lookup_pa(isb__wmb_lookup_pa),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#read_alloc_pa
      .read_alloc_pa(mshr__read_publish.pa),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#read_alloc_if_no_pop
      .read_alloc_if_no_pop(wmb_allocation_controller__mshr_read_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#read_alloc_if_pop
      .read_alloc_if_pop(wmb_allocation_controller__mshr_read_grant_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#write_alloc_pa
      .write_alloc_pa(mshr__write_publish.pa),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#write_alloc_if_no_pop
      .write_alloc_if_no_pop(wmb_allocation_controller__mshr_write_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#write_alloc_if_pop
      .write_alloc_if_pop(wmb_allocation_controller__mshr_write_grant_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#e3_alloc_pa
      .e3_alloc_pa(e3__wmb_candidate.pa),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#e3_alloc_if_no_pop
      .e3_alloc_if_no_pop(wmb_allocation_controller__e3_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#e3_alloc_if_pop
      .e3_alloc_if_pop(wmb_allocation_controller__e3_grant_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb#in_static_info#e3_alloc_if_force_e3_pop
      .e3_alloc_if_force_e3_pop(wmb_allocation_controller__e3_grant_if_force_e3_pop),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_event#cache_write_p1
      .cache_write_p1_fire(wmb__cache_write_p1_fire),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_event#cache_write_p1
      .cache_write_p1_payload(wmb__cache_write_p1_payload),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#head_valid
      .head_valid(wmb__head_valid),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#empty
      .empty(wmb__empty),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#slot_available_if_no_pop
      .slot_available_if_no_pop(wmb__slot_available_if_no_pop),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#slot_available_if_pop
      .slot_available_if_pop(wmb__slot_available_if_pop),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#allocated_lines
      .allocated_lines(wmb__allocated_lines),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#store_lookup_hit
      .store_lookup_hit(wmb__store_lookup_hit),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_hit_if_no_pop
      .lookup_hit_if_no_pop(wmb__lookup_hit_if_no_pop),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_hit_if_pop
      .lookup_hit_if_pop(wmb__lookup_hit_if_pop),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_hit_if_force_e3_pop
      .lookup_hit_if_force_e3_pop(wmb__lookup_hit_if_force_e3_pop),
      // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_data
      .lookup_data(wmb__lookup_data)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#dpb
  dpb u_dpb (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dpb#in_event#refill_read_p2
      .refill_read_p2_fire(mshr__refill_read_p2_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dpb#in_event#refill_read_p2
      .refill_read_p2_payload(mshr__refill_read_p2_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dpb#in_event#refill_write_p2
      .refill_write_p2_fire(mshr__refill_write_p2_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dpb#in_event#refill_write_p2
      .refill_write_p2_payload(mshr__refill_write_p2_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#dpb#in_static_info#head_id
      .head_id(mshr__head_id),
      // doc: docs/Cache/module_spec/json/dpb.json#interface#output#out_static_info#head_line
      .head_line(dpb__head_line)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#tmq
  tmq u_tmq (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_event#pte_req
      .pte_req_fire(e2__pte_req_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_event#pte_req
      .pte_req_payload(e2__pte_req_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_event#global_flush
      .global_flush_fire(global_flush),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_static_info#authorized_store
      .authorized_store(e1_e2_reg__authorized_store),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_static_info#mmu_lsu_req_ready
      .mmu_lsu_req_ready(mmu_lsu_req_ready),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_static_info#mmu_lsu_resp_vld
      .mmu_lsu_resp_vld(mmu_lsu_resp_vld),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_static_info#mmu_lsu_resp_pte
      .mmu_lsu_resp_pte(mmu_lsu_resp_pte),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_static_info#mmu_lsu_resp_lvl
      .mmu_lsu_resp_lvl(mmu_lsu_resp_lvl),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_static_info#mmu_lsu_resp_fault
      .mmu_lsu_resp_fault(mmu_lsu_resp_fault),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_static_info#mmu_lsu_resp_cause
      .mmu_lsu_resp_cause(mmu_lsu_resp_cause),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#tmq#in_static_info#invalidation_active
      .invalidation_active(dtlb__invalidation_active),
      // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_event#pte_req_done
      .pte_req_done_fire(tmq__pte_req_done_fire),
      // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_event#pte_req_done
      .pte_req_done_payload(tmq__pte_req_done_payload),
      // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_event#write_pte
      .write_pte_fire(tmq__write_pte_fire),
      // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_event#write_pte
      .write_pte_payload(tmq__write_pte_payload),
      // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#can_accept
      .can_accept(tmq__can_accept),
      // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#walk_pending
      .walk_pending(tmq__walk_pending),
      // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#accepted_walk
      .accepted_walk(tmq__accepted_walk),
      // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#lsu_mmu_req_vld
      .lsu_mmu_req_vld(tmq__lsu_mmu_req_vld),
      // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#lsu_mmu_req_vpn
      .lsu_mmu_req_vpn(tmq__lsu_mmu_req_vpn)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#wakeup
  assign lq__wakeup_payload.self_tag = be_lsu_wakeup_tag;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#lq
  lq u_lq (
      // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
      .clk(clk),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#load_p1
      .load_p1_fire(e1__load_p1_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#load_p1
      .load_p1_payload(e1__load_p1_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#lr_p1
      .lr_p1_fire(e1__lr_p1_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#lr_p1
      .lr_p1_payload(e1__lr_p1_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#amo_p1
      .amo_p1_fire(e1__amo_p1_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#amo_p1
      .amo_p1_payload(e1__amo_p1_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#global_flush
      .global_flush_fire(global_flush),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#wakeup
      .wakeup_fire(be_lsu_wakeup_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#wakeup
      .wakeup_payload(lq__wakeup_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#capture_load_metadata
      .capture_load_metadata_fire(e3__capture_load_metadata_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#capture_load_metadata
      .capture_load_metadata_payload(e3__capture_load_metadata_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#capture_lr_metadata
      .capture_lr_metadata_fire(e3__capture_lr_metadata_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#capture_lr_metadata
      .capture_lr_metadata_payload(e3__capture_lr_metadata_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#capture_amo_metadata
      .capture_amo_metadata_fire(e3__capture_amo_metadata_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#capture_amo_metadata
      .capture_amo_metadata_payload(e3__capture_amo_metadata_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#done_no_forwarding
      .done_no_forwarding_fire(e3__done_no_forwarding_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#done_no_forwarding
      .done_no_forwarding_payload(e3__done_no_forwarding_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#done_with_forwarding
      .done_with_forwarding_fire(e4__done_with_forwarding_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#done_with_forwarding
      .done_with_forwarding_payload(e4__done_with_forwarding_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#lr_done
      .lr_done_fire(e3__lr_done_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#lr_done
      .lr_done_payload(e3__lr_done_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#amo_read_end
      .amo_read_end_fire(e3__amo_read_end_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#amo_read_end
      .amo_read_end_payload(e3__amo_read_end_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#read_exception
      .read_exception_fire(e3__read_exception_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#read_exception
      .read_exception_payload(e3__read_exception_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#lq_reissue
      .lq_reissue_fire(mshr__lq_reissue_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#lq_reissue
      .lq_reissue_payload(mshr__lq_reissue_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#lq_reissue_grant
      .lq_reissue_grant_fire(e1__lq_reissue_grant_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#io_grant
      .io_grant_fire(io_request_controller__load_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#load_io_p2
      .load_io_p2_fire(io_request_controller__load_io_p2_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#load_io_p2
      .load_io_p2_payload(io_request_controller__load_io_p2_payload),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#io_complete_grant
      .io_complete_grant_fire(completion_controller__lq_accept_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_event#bypass_seen
      .bypass_seen_fire(completion_controller__lq_bypass_seen_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_static_info#isb_active_mask
      .isb_active_mask(isb__active_mask),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_static_info#prefilter_lookup_id
      .prefilter_lookup_id(e1_e2_reg__payload.lq_id),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_static_info#lq_lookup_id
      .lq_lookup_id(e3__lq_lookup_id),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#lq#in_static_info#isb_release_mask
      .isb_release_mask(isb__release_mask),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_event#load_p5
      .load_p5_fire(lq__load_p5_fire),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_event#amo_p4
      .amo_p4_fire(lq__amo_p4_fire),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_event#lr_p4
      .lr_p4_fire(lq__lr_p4_fire),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_event#load_io_done
      .load_io_done_fire(lq__load_io_done_fire),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#reissue
      .reissue(lq__reissue),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#reissue_valid
      .reissue_valid(lq__reissue_valid),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#slot_available
      .slot_available(lq__slot_available),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#tail_id
      .tail_id(lq__tail_id),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#empty
      .empty(lq__empty),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#active_mask
      .active_mask(lq__active_mask),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#release_mask
      .release_mask(lq__release_mask),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#metadata_needed
      .metadata_needed(lq__metadata_needed),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#prefilter_older_isb_mask
      .prefilter_older_isb_mask(lq__prefilter_older_isb_mask),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#forward_older_isb_mask
      .forward_older_isb_mask(lq__forward_older_isb_mask),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#refill_live
      .refill_live(lq__refill_live),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#refill_accept
      .refill_accept(lq__refill_accept),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#load_order
      .load_order(lq__load_order),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_pending_valid
      .io_pending_valid(lq__io_pending_valid),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_pending
      .io_pending(lq__io_pending),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_pending_after_done_valid
      .io_pending_after_done_valid(lq__io_pending_after_done_valid),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_pending_after_done
      .io_pending_after_done(lq__io_pending_after_done),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_candidate_valid
      .io_candidate_valid(lq__io_candidate_valid),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_candidate
      .io_candidate(lq__io_candidate),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_wait_valid
      .io_wait_valid(lq__io_wait_valid),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_wait_id
      .io_wait_id(lq__io_wait_id),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_complete_valid
      .io_complete_valid(lq__io_complete_valid),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_complete
      .io_complete(lq__io_complete),
      // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#bypass_seen
      .bypass_seen(lq__bypass_seen)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#io_request_controller
  io_request_controller u_io_request_controller (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_event#load_io_done
      .load_io_done_fire(route_io_request_controller_load_io_done_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#load_pending_valid
      .load_pending_valid(lq__io_pending_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#load_pending
      .load_pending(lq__io_pending),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#store_pending_valid
      .store_pending_valid(isb__io_pending_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#store_pending
      .store_pending(isb__io_pending),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#load_valid
      .load_valid(lq__io_candidate_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#load_candidate
      .load_candidate(lq__io_candidate),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#store_valid
      .store_valid(isb__io_candidate_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#store_candidate
      .store_candidate(isb__io_candidate),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#load_wait_valid
      .load_wait_valid(lq__io_wait_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#load_wait_id
      .load_wait_id(lq__io_wait_id),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#io_lsu_req_rdy
      .io_lsu_req_rdy(io_lsu_req_rdy),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#io_lsu_resp_vld
      .io_lsu_resp_vld(io_lsu_resp_vld),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#io_lsu_resp_rdata
      .io_lsu_resp_rdata(io_lsu_resp_rdata),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#load_pending_after_done_valid
      .load_pending_after_done_valid(lq__io_pending_after_done_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#io_request_controller#in_static_info#load_pending_after_done
      .load_pending_after_done(lq__io_pending_after_done),
      // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output#out_event#load_accept
      .load_accept_fire(io_request_controller__load_accept_fire),
      // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output#out_event#store_accept
      .store_accept_fire(io_request_controller__store_accept_fire),
      // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output#out_event#load_io_p2
      .load_io_p2_fire(io_request_controller__load_io_p2_fire),
      // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output#out_event#load_io_p2
      .load_io_p2_payload(io_request_controller__load_io_p2_payload),
      // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output#out_static_info#lsu_io_req_vld
      .lsu_io_req_vld(io_request_controller__lsu_io_req_vld),
      // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output#out_static_info#lsu_io_req_pa
      .lsu_io_req_pa(io_request_controller__lsu_io_req_pa),
      // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output#out_static_info#lsu_io_req_wdata
      .lsu_io_req_wdata(io_request_controller__lsu_io_req_wdata),
      // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output#out_static_info#lsu_io_req_type
      .lsu_io_req_type(io_request_controller__lsu_io_req_type),
      // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output#out_static_info#lsu_io_req_mask
      .lsu_io_req_mask(io_request_controller__lsu_io_req_mask)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#memory_order_controller
  memory_order_controller u_memory_order_controller (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#memory_order_controller#in_static_info#isb_empty
      .isb_empty(isb__empty),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#memory_order_controller#in_static_info#wmb_empty
      .wmb_empty(wmb__empty),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#memory_order_controller#in_static_info#l1d_write_busy
      .l1d_write_busy(l1d_sram__write_in_progress),
      // doc: docs/Cache/module_spec/json/memory_order_controller.json#interface#output#out_static_info#fence_ready
      .fence_ready(memory_order_controller__fence_ready)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#completion_controller
  completion_controller u_completion_controller (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#rst_n
      .rst_n(rst_n),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#be_lsu_writeback_ready
      .be_lsu_writeback_ready(be_lsu_writeback_ready),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#e3_valid
      .e3_valid(e3__complete_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#e3_candidate
      .e3_candidate(e3__complete_candidate),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#e3_bypass_seen
      .e3_bypass_seen(e3__complete_bypass_seen),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#e4_valid
      .e4_valid(e4__complete_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#e4_candidate
      .e4_candidate(e4__complete_candidate),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#e4_bypass_seen
      .e4_bypass_seen(e4__complete_bypass_seen),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#lq_valid
      .lq_valid(lq__io_complete_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#lq_candidate
      .lq_candidate(lq__io_complete),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#lq_bypass_seen
      .lq_bypass_seen(lq__bypass_seen),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#isb_sc_valid
      .isb_sc_valid(isb__sc_complete_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#isb_sc_candidate
      .isb_sc_candidate(isb__sc_complete),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#isb_sc_bypass_seen
      .isb_sc_bypass_seen(isb__bypass_seen),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#isb_store_valid
      .isb_store_valid(isb__store_done_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#completion_controller#in_static_info#isb_store_candidate
      .isb_store_candidate(isb__store_done),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#e3_load_accept
      .e3_load_accept_fire(completion_controller__e3_load_accept_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#e3_amo_accept
      .e3_amo_accept_fire(completion_controller__e3_amo_accept_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#e3_lr_accept
      .e3_lr_accept_fire(completion_controller__e3_lr_accept_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#e3_fence_accept
      .e3_fence_accept_fire(completion_controller__e3_fence_accept_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#e3_exception_accept
      .e3_exception_accept_fire(completion_controller__e3_exception_accept_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#e4_accept
      .e4_accept_fire(completion_controller__e4_accept_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#lq_accept
      .lq_accept_fire(completion_controller__lq_accept_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#isb_sc_accept
      .isb_sc_accept_fire(completion_controller__isb_sc_accept_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#isb_store_accept
      .isb_store_accept_fire(completion_controller__isb_store_accept_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#e3_bypass_seen
      .e3_bypass_seen_fire(completion_controller__e3_bypass_seen_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#e4_bypass_seen
      .e4_bypass_seen_fire(completion_controller__e4_bypass_seen_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#lq_bypass_seen
      .lq_bypass_seen_fire(completion_controller__lq_bypass_seen_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_event#isb_sc_bypass_seen
      .isb_sc_bypass_seen_fire(completion_controller__isb_sc_bypass_seen_fire),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_static_info#lsu_be_writeback_valid
      .lsu_be_writeback_valid(completion_controller__lsu_be_writeback_valid),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_static_info#lsu_be_writeback_pld
      .lsu_be_writeback_pld(completion_controller__lsu_be_writeback_pld),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_static_info#lsu_be_bypass_valid
      .lsu_be_bypass_valid(completion_controller__lsu_be_bypass_valid),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_static_info#lsu_be_bypass_pld
      .lsu_be_bypass_pld(completion_controller__lsu_be_bypass_pld),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_static_info#lsu_be_rob_done_valid
      .lsu_be_rob_done_valid(completion_controller__lsu_be_rob_done_valid),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_static_info#lsu_be_rob_done_tag
      .lsu_be_rob_done_tag(completion_controller__lsu_be_rob_done_tag),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_static_info#lsu_be_exception_valid
      .lsu_be_exception_valid(completion_controller__lsu_be_exception_valid),
      // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_static_info#lsu_be_exception_pld
      .lsu_be_exception_pld(completion_controller__lsu_be_exception_pld)
  );

  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#read_candidate
  assign wmb_allocation_controller__read_candidate.pa = mshr__read_publish.pa;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#write_candidate
  assign wmb_allocation_controller__write_candidate.pa = mshr__write_publish.pa;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#e3_candidate
  assign wmb_allocation_controller__e3_candidate.pa = e3__wmb_candidate.pa;
  // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#submodule#wmb_allocation_controller
  wmb_allocation_controller u_wmb_allocation_controller (
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_event#cache_write_p1
      .cache_write_p1_fire(route_wmb_allocation_controller_cache_write_p1_fire),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#slot_available_if_no_pop
      .slot_available_if_no_pop(wmb__slot_available_if_no_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#slot_available_if_pop
      .slot_available_if_pop(wmb__slot_available_if_pop),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#allocated_lines
      .allocated_lines(wmb__allocated_lines),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#read_valid
      .read_valid(mshr__read_publish_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#read_candidate
      .read_candidate(wmb_allocation_controller__read_candidate),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#write_valid
      .write_valid(mshr__write_publish_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#write_candidate
      .write_candidate(wmb_allocation_controller__write_candidate),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#e3_valid
      .e3_valid(e3__wmb_valid),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#e3_candidate
      .e3_candidate(wmb_allocation_controller__e3_candidate),
      // doc: docs/Cache/module_spec/json/cache_top.json#submodule_and_connections#connections#wmb_allocation_controller#in_static_info#select_force_e3_pop
      .select_force_e3_pop(e1__select_force_e3_pop),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_event#read_allocate_grant
      .read_allocate_grant_fire(wmb_allocation_controller__read_allocate_grant_fire),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_event#write_allocate_grant
      .write_allocate_grant_fire(wmb_allocation_controller__write_allocate_grant_fire),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_event#e3_allocate_grant
      .e3_allocate_grant_fire(wmb_allocation_controller__e3_allocate_grant_fire),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#mshr_read_grant_if_no_pop
      .mshr_read_grant_if_no_pop(wmb_allocation_controller__mshr_read_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#mshr_write_grant_if_no_pop
      .mshr_write_grant_if_no_pop(wmb_allocation_controller__mshr_write_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#e3_grant_if_no_pop
      .e3_grant_if_no_pop(wmb_allocation_controller__e3_grant_if_no_pop),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#mshr_read_grant_if_pop
      .mshr_read_grant_if_pop(wmb_allocation_controller__mshr_read_grant_if_pop),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#mshr_write_grant_if_pop
      .mshr_write_grant_if_pop(wmb_allocation_controller__mshr_write_grant_if_pop),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#e3_grant_if_pop
      .e3_grant_if_pop(wmb_allocation_controller__e3_grant_if_pop),
      // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#e3_grant_if_force_e3_pop
      .e3_grant_if_force_e3_pop(wmb_allocation_controller__e3_grant_if_force_e3_pop)
  );

  // Cache boundary outputs and the compound idle result.
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#idle#where#pipelines_empty
  assign pipelines_empty = !e1_e2_reg__occupied && !e2_e3_reg__occupied && !e3_e4_reg__occupied && !e2_evict_reg__occupied;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#idle#where#queues_empty
  assign queues_empty = lq__empty && isb__empty && mshr__empty && wmb__empty && !tmq__walk_pending;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_be_issue_ready
  assign lsu_be_issue_ready = e1__lsu_be_issue_ready;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_be_writeback_valid
  assign lsu_be_writeback_valid = completion_controller__lsu_be_writeback_valid;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_be_bypass_valid
  assign lsu_be_bypass_valid = completion_controller__lsu_be_bypass_valid;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_be_rob_done_valid
  assign lsu_be_rob_done_valid = completion_controller__lsu_be_rob_done_valid;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_be_rob_done_tag
  assign lsu_be_rob_done_tag = completion_controller__lsu_be_rob_done_tag;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_be_exception_valid
  assign lsu_be_exception_valid = completion_controller__lsu_be_exception_valid;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_be_writeback_pld
  assign lsu_be_writeback_pld = completion_controller__lsu_be_writeback_pld;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_be_bypass_pld
  assign lsu_be_bypass_pld = completion_controller__lsu_be_bypass_pld;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_be_exception_pld
  assign lsu_be_exception_pld = completion_controller__lsu_be_exception_pld;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_noc_req_vld
  assign lsu_noc_req_vld = mshr__noc_req_valid;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_noc_req_id
  assign lsu_noc_req_id = mshr__noc_req.id;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_noc_req_pa_line
  assign lsu_noc_req_pa_line = mshr__noc_req.pa_line;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_noc_evict_vld
  assign lsu_noc_evict_vld = evict__lsu_noc_evict_vld;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_noc_evict_pa_line
  assign lsu_noc_evict_pa_line = evict__lsu_noc_evict_pa_line;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_noc_evict_data
  assign lsu_noc_evict_data = evict__lsu_noc_evict_data;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_mmu_req_vld
  assign lsu_mmu_req_vld = tmq__lsu_mmu_req_vld;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_mmu_req_vpn
  assign lsu_mmu_req_vpn = tmq__lsu_mmu_req_vpn;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_io_req_vld
  assign lsu_io_req_vld = io_request_controller__lsu_io_req_vld;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_io_req_pa
  assign lsu_io_req_pa = io_request_controller__lsu_io_req_pa;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_io_req_wdata
  assign lsu_io_req_wdata = io_request_controller__lsu_io_req_wdata;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_io_req_type
  assign lsu_io_req_type = io_request_controller__lsu_io_req_type;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#lsu_io_req_mask
  assign lsu_io_req_mask = io_request_controller__lsu_io_req_mask;
  // doc: docs/Cache/module_spec/json/cache_top.json#interface#output#out_static_info#idle
  assign idle = rst_n && !be_lsu_issue_valid && !global_flush && pipelines_empty && queues_empty && !dtlb__invalidation_active && l1d_sram__normal;
endmodule : cache_top
