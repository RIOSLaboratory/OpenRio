// Advances translated accesses, manages misses and installs, and qualifies each WMB plan.
module e2 (
  input  logic                                        global_flush_fire,
  input  logic                                        wmb_pop_fire,
  input  logic                                        pte_req_done_fire,
  input  schema_pkg::e2__pte_req_done_payload_t       pte_req_done_payload,
  input  logic                                        valid,
  input  logic                                        occupied,
  input  logic                                        rst_n,
  input  logic                                        e2_e3_ready_if_no_pop,
  input  logic                                        e2_e3_ready_if_pop,
  input  logic                                        e2_e3_ready_if_force_e3_pop,
  input  logic                                        select_force_e3_pop,
  input  logic                                        e2_evict_ready,
  input  logic                                        evict_occupied,
  input  logic                                        tmq_available,
  input  logic                                        walk_pending,
  input  logic                                        walk_fault_valid,
  input  logic                                        mshr_slot_if_no_pop,
  input  logic                                        mshr_slot_if_pop,
  input  logic                                        mshr_slot_if_force_e3_pop,
  input  logic                                        wmb_hit_if_no_pop,
  input  logic                                        wmb_hit_if_pop,
  input  logic                                        wmb_hit_if_force_e3_pop,
  input  logic                                        l1d_hit,
  input  logic                                        normal,
  input  logic                                        write_lookup_valid,
  input  logic                                        write_ready,
  input  logic                                        victim_valid,
  input  logic                                        sweep_active,
  input  logic                                        sweep_position_valid,
  input  logic                                        sweep_dirty,
  input  logic                                        sweep_complete,
  input  logic                                        noc_lsu_write_pending,
  input  logic [4:0]                                  walk_fault_cause,
  input  logic [511:0]                                wmb_data,
  input  logic [511:0]                                l1d_data,
  input  logic [3:0]                                  prefilter_mask,
  input  schema_pkg::e2__payload_t                    payload,
  input  schema_pkg::e2__translation_t                translation,
  input  schema_pkg::e2__victim_t                     victim,
  input  schema_pkg::e2__sweep_line_t                 sweep_line,
  output logic                                        pte_req_fire,
  output schema_pkg::tmq__pte_req_payload_t           pte_req_payload,
  output logic                                        exception_p1_fire,
  output logic                                        translation_fault_fire,
  output logic                                        read_refill_req_fire,
  output schema_pkg::mshr__read_refill_req_payload_t  read_refill_req_payload,
  output logic                                        load_p2_fire,
  output logic                                        store_p2_fire,
  output logic                                        amo_p2_fire,
  output logic                                        lr_p2_fire,
  output logic                                        sc_p2_fire,
  output logic                                        load_p6_fire,
  output logic                                        amo_p5_fire,
  output logic                                        lr_p5_fire,
  output logic                                        load_cache_miss_reissued_fire,
  output logic                                        amo_cache_miss_reissued_fire,
  output logic                                        lr_cache_miss_reissued_fire,
  output logic                                        reserve_lr_fire,
  output schema_pkg::l1d_sram__reserve_lr_payload_t   reserve_lr_payload,
  output logic                                        write_refill_req_fire,
  output schema_pkg::mshr__write_refill_req_payload_t write_refill_req_payload,
  output logic                                        store_p5_fire,
  output logic                                        sc_p5_fire,
  output logic                                        evict_dirty_fire,
  output schema_pkg::e2_evict_reg__enqueue_payload_t  evict_dirty_payload,
  output logic                                        cache_write_p2_fire,
  output logic                                        cache_write_done_fire,
  output logic                                        fence_p2_fire,
  output logic                                        invalidate_dtlb_fire,
  output logic                                        cancel_fence_fire,
  output logic                                        fence_next_line_fire,
  output logic                                        fence_evict_dirty_fire,
  output schema_pkg::e2_evict_reg__enqueue_payload_t  fence_evict_dirty_payload,
  output logic                                        fence_p3_fire,
  output logic                                        read_hit_commit_fire,
  output logic                                        lookup_valid,
  output schema_pkg::dtlb__lookup_t                   lookup,
  output logic [55:0]                                 lookup_pa,
  output schema_pkg::e1_e2_reg__release_feasibility_t release_feasibility,
  output schema_pkg::e2_e3_reg__enqueue_payload_t     e3_payload
);

  import schema_pkg::*;

  localparam int PLAN_COUNT = 3;
  localparam int NO_POP = 0;
  localparam int POP = 1;
  localparam int FORCE_E3_POP = 2;

  logic [PLAN_COUNT-1:0] e3_ready;
  logic [PLAN_COUNT-1:0] mshr_slot;
  logic [PLAN_COUNT-1:0] wmb_hit;
  logic [PLAN_COUNT-1:0] read_hit;
  logic [PLAN_COUNT-1:0] can_release;
  logic [1:0] selected_plan;
  logic active;
  logic first_read;
  logic first_memory;
  logic replay_read;
  logic issued_write;
  logic fence_kind;
  logic write_install;
  logic io_access;
  logic walk_allowed;
  logic matched_response;
  logic response_fault;
  logic fault_present;
  logic translated;
  logic fence_can_complete;
  logic base_line_access;

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility.where.can_release
  assign active = rst_n && valid;

  // doc: docs/Cache/module_spec/json/e2.json#events#read_refill_req
  assign first_read = payload.kind inside {E1_E2_KIND_LOAD, E1_E2_KIND_AMO, E1_E2_KIND_LR};

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.lookup_valid
  assign first_memory = first_read || (payload.kind inside {E1_E2_KIND_STORE, E1_E2_KIND_SC});

  // doc: docs/Cache/module_spec/json/e2.json#events#read_refill_req
  assign replay_read = payload.kind inside {E1_E2_KIND_REISSUE_LOAD, E1_E2_KIND_REISSUE_AMO, E1_E2_KIND_REISSUE_LR};

  // doc: docs/Cache/module_spec/json/e2.json#events#write_refill_req
  assign issued_write = payload.kind inside {E1_E2_KIND_ISSUED_STORE, E1_E2_KIND_ISSUED_SC};

  // doc: docs/Cache/module_spec/json/e2.json#events#fence_p3
  assign fence_kind = payload.kind == E1_E2_KIND_FENCE;

  // doc: docs/Cache/module_spec/json/e2.json#events#cache_write_done
  assign write_install = payload.kind == E1_E2_KIND_WMB_WRITE;

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.e3_payload
  assign io_access = translation.io && (payload.kind inside {E1_E2_KIND_LOAD, E1_E2_KIND_STORE});

  // doc: docs/Cache/module_spec/json/e2.json#events#pte_req
  assign pte_req_fire = active && first_memory && !walk_pending && !walk_fault_valid
      && translation.miss && !translation.fault && tmq_available;

  // doc: docs/Cache/module_spec/json/e2.json#events#pte_req
  assign pte_req_payload = '{
    vpn: payload.va[38:12],
    self_tag: payload.self_tag,
    epoch_bit: payload.epoch_bit,
    speculative: payload.speculative,
    req_property: payload.req_property
  };

  // A returned walk may resolve the currently held E2 request in this cycle.
  // Match both the ROB tag and its wrap bit before consuming any response.
  // doc: docs/Cache/module_spec/json/e2.json#events#translation_fault.fire.where.matched_response
  assign matched_response = pte_req_done_fire && pte_req_done_payload.self_tag == payload.self_tag
      && pte_req_done_payload.epoch_bit == payload.epoch_bit;

  // doc: docs/Cache/module_spec/json/e2.json#events#translation_fault.fire.where.walk_allowed
  assign walk_allowed = !walk_pending || matched_response;

  // doc: docs/Cache/module_spec/json/e2.json#events#translation_fault.fire.where.response_fault
  assign response_fault = matched_response && pte_req_done_payload.usable && pte_req_done_payload.fault;

  // doc: docs/Cache/module_spec/json/e2.json#events#translation_fault.fire.where.fault_present
  assign fault_present = walk_fault_valid || response_fault || translation.fault;

  // doc: docs/Cache/module_spec/json/e2.json#events#read_refill_req
  assign translated = walk_allowed && !fault_present && translation.hit;

  // doc: docs/Cache/module_spec/json/e2.json#events#fence_p3
  assign fence_can_complete = fence_kind && sweep_complete && !evict_occupied && !noc_lsu_write_pending;

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility.where.e3_ready
  assign e3_ready = {e2_e3_ready_if_force_e3_pop, e2_e3_ready_if_pop, e2_e3_ready_if_no_pop};

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility.where.mshr_slot
  assign mshr_slot = {mshr_slot_if_force_e3_pop, mshr_slot_if_pop, mshr_slot_if_no_pop};

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility.where.wmb_hit
  assign wmb_hit = {wmb_hit_if_force_e3_pop, wmb_hit_if_pop, wmb_hit_if_no_pop};

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility.where.read_hit
  assign read_hit = wmb_hit | {PLAN_COUNT{l1d_hit}};

  for (genvar plan = 0; plan < PLAN_COUNT; plan++) begin : gen_release_plan
    logic first_issue_handoff;
    logic replay_or_write_hit;
    logic replay_or_write_miss;

    // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility.where.can_release
    // A first read may hand off on a hit, uncached load, or accepted miss.
    // Stores and SC hand off after translation without a cache refill here.
    assign first_issue_handoff = first_memory && walk_allowed
        && (fault_present || (translated
            && (!first_read || io_access || read_hit[plan] || mshr_slot[plan])));

    // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility.where.can_release
    assign replay_or_write_hit = (replay_read || issued_write) && read_hit[plan];

    // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility.where.can_release
    // A replay or old write miss goes directly to MSHR, bypassing E3 capacity.
    assign replay_or_write_miss = (replay_read || issued_write) && !read_hit[plan] && mshr_slot[plan];

    // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility.where.can_release
    // Each alternative uses only that plan's eligibility, independently of
    // the drain and force signals eventually selected by E1.
    assign can_release[plan] = active
        && (cache_write_done_fire || replay_or_write_miss
            || (e3_ready[plan] && (payload.kind == E1_E2_KIND_FIRST_FAULT
                                 || first_issue_handoff || replay_or_write_hit || fence_can_complete)));
  end

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.release_feasibility
  assign release_feasibility = '{
    no_pop: can_release[NO_POP],
    pop: can_release[POP],
    force_e3_pop: can_release[FORCE_E3_POP]
  };

  // Actual events and data use just the selected, already feasible plan.
  // doc: docs/Cache/module_spec/json/e2.json#events#read_refill_req.fire.where.selected_plan
  assign selected_plan = wmb_pop_fire ? (select_force_e3_pop ? 2'(FORCE_E3_POP) : 2'(POP)) : 2'(NO_POP);

  // doc: docs/Cache/module_spec/json/e2.json#events#exception_p1
  assign exception_p1_fire = active && e3_ready[selected_plan] && payload.kind == E1_E2_KIND_FIRST_FAULT;

  // doc: docs/Cache/module_spec/json/e2.json#events#translation_fault
  assign translation_fault_fire = active && e3_ready[selected_plan] && first_memory && walk_allowed && fault_present;

  // doc: docs/Cache/module_spec/json/e2.json#events#read_refill_req
  assign read_refill_req_fire = active && mshr_slot[selected_plan] && !read_hit[selected_plan]
      && ((first_read && translated && !io_access && e3_ready[selected_plan]) || replay_read);

  // doc: docs/Cache/module_spec/json/e2.json#events#read_refill_req
  assign read_refill_req_payload = '{
    lq_id: payload.lq_id,
    pa: lookup_pa
  };

  // doc: docs/Cache/module_spec/json/e2.json#events#load_p2
  assign load_p2_fire = active && e3_ready[selected_plan] && payload.kind == E1_E2_KIND_LOAD && translated
      && (translation.io || read_hit[selected_plan] || read_refill_req_fire);

  // doc: docs/Cache/module_spec/json/e2.json#events#store_p2
  assign store_p2_fire = active && e3_ready[selected_plan] && payload.kind == E1_E2_KIND_STORE && translated;

  // doc: docs/Cache/module_spec/json/e2.json#events#amo_p2
  assign amo_p2_fire = active && e3_ready[selected_plan] && payload.kind == E1_E2_KIND_AMO && translated
      && (read_hit[selected_plan] || read_refill_req_fire);

  // doc: docs/Cache/module_spec/json/e2.json#events#lr_p2
  assign lr_p2_fire = active && e3_ready[selected_plan] && payload.kind == E1_E2_KIND_LR && translated
      && (read_hit[selected_plan] || read_refill_req_fire);

  // doc: docs/Cache/module_spec/json/e2.json#events#sc_p2
  assign sc_p2_fire = active && e3_ready[selected_plan] && payload.kind == E1_E2_KIND_SC && translated;

  // doc: docs/Cache/module_spec/json/e2.json#events#load_p6
  assign load_p6_fire = active && e3_ready[selected_plan] && payload.kind == E1_E2_KIND_REISSUE_LOAD
      && read_hit[selected_plan];

  // doc: docs/Cache/module_spec/json/e2.json#events#amo_p5
  assign amo_p5_fire = active && e3_ready[selected_plan] && payload.kind == E1_E2_KIND_REISSUE_AMO
      && read_hit[selected_plan];

  // doc: docs/Cache/module_spec/json/e2.json#events#lr_p5
  assign lr_p5_fire = active && e3_ready[selected_plan] && payload.kind == E1_E2_KIND_REISSUE_LR
      && read_hit[selected_plan];

  // doc: docs/Cache/module_spec/json/e2.json#events#load_cache_miss_reissued
  assign load_cache_miss_reissued_fire = read_refill_req_fire && payload.kind == E1_E2_KIND_REISSUE_LOAD;

  // doc: docs/Cache/module_spec/json/e2.json#events#amo_cache_miss_reissued
  assign amo_cache_miss_reissued_fire = read_refill_req_fire && payload.kind == E1_E2_KIND_REISSUE_AMO;

  // doc: docs/Cache/module_spec/json/e2.json#events#lr_cache_miss_reissued
  assign lr_cache_miss_reissued_fire = read_refill_req_fire && payload.kind == E1_E2_KIND_REISSUE_LR;

  // doc: docs/Cache/module_spec/json/e2.json#events#reserve_lr
  assign reserve_lr_fire = (lr_p2_fire && read_hit[selected_plan]) || lr_p5_fire;

  // doc: docs/Cache/module_spec/json/e2.json#events#reserve_lr
  assign reserve_lr_payload = '{
    pa: lookup_pa
  };

  // doc: docs/Cache/module_spec/json/e2.json#events#write_refill_req
  assign write_refill_req_fire = active && issued_write && !read_hit[selected_plan] && mshr_slot[selected_plan];

  // doc: docs/Cache/module_spec/json/e2.json#events#write_refill_req
  assign write_refill_req_payload = '{
    isb_id: payload.isb_id,
    pa: payload.pa
  };

  // doc: docs/Cache/module_spec/json/e2.json#events#store_p5
  // Either hit in the selected plan supplies the base line for the P5 handoff.
  assign store_p5_fire = active && e3_ready[selected_plan]
      && payload.kind == E1_E2_KIND_ISSUED_STORE && read_hit[selected_plan];

  // doc: docs/Cache/module_spec/json/e2.json#events#sc_p5
  assign sc_p5_fire = active && e3_ready[selected_plan]
      && payload.kind == E1_E2_KIND_ISSUED_SC && read_hit[selected_plan];

  // A dirty victim must be accepted by E2–EVICT before installation may
  // advance. Once the register owns it, NoC backpressure is EVICT's concern.
  // doc: docs/Cache/module_spec/json/e2.json#events#evict_dirty
  assign evict_dirty_fire = active && write_install && write_lookup_valid && victim_valid && e2_evict_ready;

  // doc: docs/Cache/module_spec/json/e2.json#events#evict_dirty
  assign evict_dirty_payload = '{
    pa_line: victim.pa_line,
    data: victim.data
  };

  // doc: docs/Cache/module_spec/json/e2.json#events#cache_write_p2
  assign cache_write_p2_fire = active && write_install && write_lookup_valid && (!victim_valid || evict_dirty_fire);

  // doc: docs/Cache/module_spec/json/e2.json#events#cache_write_done
  assign cache_write_done_fire = active && write_install && write_ready;

  // doc: docs/Cache/module_spec/json/e2.json#events#fence_p2
  assign fence_p2_fire = active && fence_kind && normal;

  // doc: docs/Cache/module_spec/json/e2.json#events#invalidate_dtlb
  assign invalidate_dtlb_fire = fence_p2_fire && payload.req_property[0];

  // doc: docs/Cache/module_spec/json/e2.json#events#cancel_fence
  assign cancel_fence_fire = rst_n && occupied && fence_kind && global_flush_fire && sweep_active;

  // doc: docs/Cache/module_spec/json/e2.json#events#fence_next_line
  assign fence_next_line_fire = active && fence_kind && sweep_position_valid && (!sweep_dirty || e2_evict_ready)
      && !cancel_fence_fire;

  // doc: docs/Cache/module_spec/json/e2.json#events#fence_evict_dirty
  assign fence_evict_dirty_fire = fence_next_line_fire && sweep_dirty;

  // doc: docs/Cache/module_spec/json/e2.json#events#fence_evict_dirty
  assign fence_evict_dirty_payload = '{
    pa_line: sweep_line.pa_line,
    data: sweep_line.data
  };

  // doc: docs/Cache/module_spec/json/e2.json#events#fence_p3
  assign fence_p3_fire = active && e3_ready[selected_plan] && fence_can_complete;

  // doc: docs/Cache/module_spec/json/e2.json#events#read_hit_commit
  assign read_hit_commit_fire = l1d_hit && !wmb_hit[selected_plan]
      && (store_p5_fire || sc_p5_fire || (!io_access && (load_p2_fire || amo_p2_fire
          || lr_p2_fire || load_p6_fire || amo_p5_fire || lr_p5_fire)));

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.lookup_valid
  assign lookup_valid = active && first_memory && !walk_fault_valid;

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.lookup
  assign lookup = '{
    va: payload.va,
    mem_funct3: payload.mem_funct3,
    req_property: payload.req_property
  };

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.lookup_pa
  assign lookup_pa = first_memory ? translation.pa : payload.pa;

  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.e3_payload
  assign base_line_access = ((first_read || replay_read) && !io_access) || issued_write;

  // WMB data is authoritative when both paths hit. WMB_WRITE stays in the
  // installation path, so every handoff kind fits the E2–E3 enum domain.
  // doc: docs/Cache/module_spec/json/e2.json#interface#output.out_static_info.e3_payload
  assign e3_payload = '{
    kind: e2_e3_kind_t'(payload.kind),
    self_tag: payload.self_tag,
    epoch_bit: payload.epoch_bit,
    va: payload.va,
    pa: lookup_pa,
    lq_id: payload.lq_id,
    isb_id: payload.isb_id,
    req_property: payload.req_property,
    exe_subop: payload.exe_subop,
    mem_funct3: payload.mem_funct3,
    rd_is_fp: payload.rd_is_fp,
    rs2_data: payload.rs2_data,
    st_br_resolve: payload.st_br_resolve,
    lq_allocated: payload.lq_allocated,
    isb_allocated: payload.isb_allocated,
    speculative: payload.speculative,
    is_io: io_access,
    l1d_hit: base_line_access && l1d_hit,
    wmb_hit: base_line_access && wmb_hit[selected_plan],
    base_line: (base_line_access && wmb_hit[selected_plan]) ? wmb_data
        : ((base_line_access && l1d_hit) ? l1d_data : 512'd0),
    prefilter_mask: prefilter_mask,
    fault: (payload.kind == E1_E2_KIND_FIRST_FAULT) || (first_memory && fault_present),
    fault_cause: (payload.kind == E1_E2_KIND_FIRST_FAULT) ? payload.fault_cause
        : (walk_fault_valid ? walk_fault_cause : (response_fault ? pte_req_done_payload.cause : translation.cause))
  };

endmodule : e2
