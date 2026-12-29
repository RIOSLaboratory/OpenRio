module isb (
    // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
    input  logic                                                    clk,

    // doc: docs/Cache/module_spec/json/isb.json#interface#input
    input  logic                                                    store_p1_fire,
    input  schema_pkg::isb__store_p1_payload_t                      store_p1_payload,
    input  logic                                                    sc_p1_fire,
    input  schema_pkg::isb__store_p1_payload_t                      sc_p1_payload,
    input  logic                                                    amo_p1_fire,
    input  schema_pkg::lq__amo_p1_payload_t                         amo_p1_payload,
    input  logic                                                    global_flush_fire,
    input  logic                                                    wakeup_fire,
    input  schema_pkg::isb__wakeup_payload_t                        wakeup_payload,
    input  logic                                                    capture_store_metadata_fire,
    input  schema_pkg::isb__capture_store_metadata_payload_t        capture_store_metadata_payload,
    input  logic                                                    capture_amo_metadata_fire,
    input  schema_pkg::lq__capture_amo_metadata_payload_t           capture_amo_metadata_payload,
    input  logic                                                    sc_p3_fire,
    input  schema_pkg::isb__sc_p3_payload_t                         sc_p3_payload,
    input  logic                                                    store_issue_fire,
    input  schema_pkg::isb__store_issue_payload_t                   store_issue_payload,
    input  logic                                                    amo_read_done_fire,
    input  schema_pkg::isb__amo_read_done_payload_t                 amo_read_done_payload,
    input  logic                                                    write_exception_fire,
    input  schema_pkg::isb__write_exception_payload_t               write_exception_payload,
    input  logic                                                    store_wmb_handoff_fire,
    input  schema_pkg::wmb__publish_refill_write_payload_t          store_wmb_handoff_payload,
    input  logic                                                    publish_refill_write_fire,
    input  schema_pkg::wmb__publish_refill_write_payload_t          publish_refill_write_payload,
    input  logic                                                    store_reissue_fire,
    input  schema_pkg::isb__store_reissue_payload_t                 store_reissue_payload,
    input  logic                                                    isb_read_grant_fire,
    input  logic                                                    io_grant_fire,
    input  logic                                                    sc_complete_grant_fire,
    input  logic                                                    store_done_grant_fire,
    input  logic                                                    bypass_seen_fire,
    input  logic                                                    rst_n,
    input  logic                                                    wmb_hit,
    input  logic                                                    reservation_match,
    input  logic [params_pkg::LQ_DEPTH-1:0]                         lq_active_mask,
    input  logic [params_pkg::LQ_DEPTH-1:0]                         lq_release_mask,
    input  schema_pkg::isb__load_order_t                            load_order,
    input  schema_pkg::isb__prefilter_t                             prefilter,
    input  schema_pkg::isb__forward_t                               forward,
    input  logic [$clog2(params_pkg::ISB_DEPTH)-1:0]                write_lookup_id,
    input  logic [$clog2(params_pkg::ISB_DEPTH)-1:0]                refill_lookup_id,
    input  logic [$clog2(params_pkg::ISB_DEPTH)-1:0]                amo_lookup_id,
    input  logic                                                    late_merge_valid,
    input  schema_pkg::isb__late_merge_t                            late_merge,
    input  logic                                                    e3_accept_if_no_pop,
    input  logic                                                    refill_accept_if_no_pop,

    // doc: docs/Cache/module_spec/json/isb.json#interface#output
    output logic                                                    store_p4_fire,
    output logic                                                    sc_p4_fire,
    output logic                                                    store_wmb_merge_fire,
    output schema_pkg::wmb__store_wmb_merge_payload_t               store_wmb_merge_payload,
    output logic                                                    late_merge_release_fire,
    output schema_pkg::e3__late_merge_release_payload_t            late_merge_release_payload,
    output logic                                                    sc_failed_fire,
    output logic                                                    clear_reservation_fire,
    output logic                                                    l1d_candidate_valid,
    output schema_pkg::e1__isb_candidate_t                          l1d_candidate,
    output logic                                                    empty,
    output logic [$clog2(params_pkg::ISB_DEPTH)-1:0]                tail_id,
    output logic                                                    atomic_busy,
    output logic [params_pkg::ISB_DEPTH-1:0]                        active_mask,
    output logic [params_pkg::ISB_DEPTH-1:0]                        release_mask,
    output logic [55:0]                                             wmb_lookup_pa,
    output logic [55:0]                                             reservation_check_pa,
    output logic                                                    sc_complete_valid,
    output schema_pkg::completion_controller__isb_sc_candidate_t    sc_complete,
    output logic                                                    bypass_seen,
    output logic                                                    store_done_valid,
    output schema_pkg::completion_controller__isb_store_candidate_t store_done,
    output logic                                                    io_pending_valid,
    output schema_pkg::io_request_controller__store_pending_t       io_pending,
    output logic                                                    io_candidate_valid,
    output schema_pkg::io_request_controller__store_candidate_t     io_candidate,
    output logic [params_pkg::ISB_DEPTH-1:0]                        prefilter_mask,
    output logic [7:0]                                              forward_mask,
    output logic [63:0]                                             forward_data,
    output logic                                                    write_lookup_valid,
    output schema_pkg::e3__write_lookup_t                           write_lookup,
    output logic                                                    refill_lookup_valid,
    output schema_pkg::mshr__refill_lookup_t                        refill_lookup,
    output logic                                                    amo_metadata_needed,
    output logic                                                    amo_result_needed,
    output logic                                                    slot_available_if_no_pop
);
  localparam int unsigned DEPTH = params_pkg::ISB_DEPTH;
  localparam int unsigned SLOT_W = $clog2(DEPTH);
  localparam int unsigned COUNT_W = $clog2(DEPTH + 1);
  typedef enum logic {VALID, ISSUED} phase_t;
  typedef enum logic [1:0] {UNCHECKED, PASS, FAIL} sc_result_t;
  typedef struct packed {
    logic [63:0] va;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [7:0] req_property;
  } operation_t;
  typedef struct packed {
    logic [63:0] data;
    logic [7:0] mask;
  } store_bytes_t;

  logic [SLOT_W-1:0] head_q, tail_q;
  logic [COUNT_W-1:0] count_q;
  phase_t phase_q [0:DEPTH-1];
  sc_result_t sc_result_q [0:DEPTH-1];
  operation_t op_q [0:DEPTH-1];
  store_bytes_t bytes_q [0:DEPTH-1];
  logic [55:0] pa_q [0:DEPTH-1];
  logic [params_pkg::LQ_DEPTH-1:0] older_lq_q [0:DEPTH-1];
  logic [DEPTH-1:0] authorized_q, pa_valid_q, data_valid_q, is_io_q, faulted_q;
  logic [DEPTH-1:0] cancelled_q, write_done_q, rob_done_q, bypass_sent_q;

  logic alloc_fire;
  operation_t new_operation;
  store_bytes_t new_bytes;
  logic [63:0] new_rs2_data;
  logic [2:0] new_mem_funct3;
  logic [3:0] new_byte_count;

  logic [SLOT_W-1:0] slot_age [0:DEPTH-1];
  logic [DEPTH-1:0] live, word_available, lookup_available;
  logic [DEPTH-1:0] plain_done_pending, io_pending_bits, fault_now;
  logic [SLOT_W-1:0] store_done_slot, io_pending_slot, forward_slot;
  logic plain_done_found, io_pending_found, forward_found;
  logic prior_store_found;
  logic [SLOT_W-1:0] prior_store_slot;
  store_bytes_t prior_store_bytes, captured_store_bytes;

  operation_t head_operation;
  store_bytes_t head_bytes;
  logic [55:0] head_pa;
  logic head_is_plain, head_is_amo, head_is_sc, head_authorized;
  logic head_can_check_sc, head_sc_passes, head_sc_fails;
  logic blocked_by_older_load, issue_qualified, late_merge_qualified;
  logic head_handoff, head_refill_publish, head_write_accepted, head_rob_accepted;
  logic non_sc_rob_complete, non_sc_complete, head_fault_or_cancel;
  logic reclaim_head;

  // doc: docs/Cache/module_spec/json/isb.json#events#allocate_slot
  assign alloc_fire = store_p1_fire || sc_p1_fire || amo_p1_fire;

  // The issue-side VA supplies the byte-lane alignment. PA and IO
  // classification follow from E3 and can arrive on a later edge.
  // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#payload#op_q
  // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#payload#bytes_q
  always_comb begin
    new_operation = '{
        va: amo_p1_payload.va, self_tag: amo_p1_payload.self_tag,
        epoch_bit: amo_p1_payload.epoch_bit, req_property: amo_p1_payload.req_property
    };
    new_rs2_data = amo_p1_payload.rs2_data;
    new_mem_funct3 = amo_p1_payload.mem_funct3;
    if (store_p1_fire) begin
      new_operation = '{
          va: store_p1_payload.va, self_tag: store_p1_payload.self_tag,
          epoch_bit: store_p1_payload.epoch_bit, req_property: store_p1_payload.req_property
      };
      new_rs2_data = store_p1_payload.rs2_data;
      new_mem_funct3 = store_p1_payload.mem_funct3;
    end else if (sc_p1_fire) begin
      new_operation = '{
          va: sc_p1_payload.va, self_tag: sc_p1_payload.self_tag,
          epoch_bit: sc_p1_payload.epoch_bit, req_property: sc_p1_payload.req_property
      };
      new_rs2_data = sc_p1_payload.rs2_data;
      new_mem_funct3 = sc_p1_payload.mem_funct3;
    end
  end

  // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#payload#bytes_q
  assign new_byte_count = 4'd1 << new_mem_funct3[1:0];
  // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#payload#bytes_q
  assign new_bytes = '{
      data: amo_p1_fire ? '0 : new_rs2_data << {new_operation.va[2:0], 3'b000},
      mask: 8'((9'd1 << new_byte_count) - 9'd1) << new_operation.va[2:0]
  };

  for (genvar slot = 0; slot < DEPTH; slot++) begin : gen_slots
    localparam logic [SLOT_W-1:0] SLOT_ID = SLOT_W'(slot);
    logic alloc_here, capture_store_here, capture_amo_here, capture_sc_here;
    logic capture_metadata, store_result_here;

    // doc: docs/Cache/module_spec/json/isb.json#fsm#state
    assign slot_age[slot] = SLOT_W'((int'(SLOT_ID) + DEPTH - int'(head_q)) % DEPTH);
    // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#active_mask
    assign active_mask[slot] = COUNT_W'(slot_age[slot]) < count_q;
    // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#release_mask
    assign release_mask[slot] = reclaim_head && (head_q == SLOT_ID);
    // doc: docs/Cache/module_spec/json/isb.json#events#allocate_slot
    // doc: docs/Cache/module_spec/json/isb.json#events#replace_slot
    assign alloc_here = alloc_fire && (tail_q == SLOT_ID);
    // doc: docs/Cache/module_spec/json/isb.json#events#reclaim_head
    assign fault_now[slot] = write_exception_fire && (write_exception_payload.isb_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#l1d_candidate_valid#where#issue_qualified
    assign live[slot] = active_mask[slot] && !faulted_q[slot] && !cancelled_q[slot] &&
        !(global_flush_fire && op_q[slot].req_property[6] && !authorized_q[slot]);

    // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#prefilter_mask
    assign prefilter_mask[slot] = live[slot] && prefilter.older_isb_mask[slot] &&
        (op_q[slot].va[11:3] == prefilter.va[11:3]);
    // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#forward_mask#where#matches
    assign word_available[slot] = live[slot] && pa_valid_q[slot] &&
        !is_io_q[slot] && data_valid_q[slot];
    // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#write_lookup_valid
    // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#refill_lookup_valid
    assign lookup_available[slot] = live[slot] && (phase_q[slot] == ISSUED) &&
        pa_valid_q[slot] && data_valid_q[slot] && !write_done_q[slot];
    // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#store_done_valid#where#pending
    assign plain_done_pending[slot] = live[slot] && op_q[slot].req_property[6] &&
        pa_valid_q[slot] && !rob_done_q[slot];
    // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_pending_valid#where#pending
    assign io_pending_bits[slot] = live[slot] && op_q[slot].req_property[6] &&
        pa_valid_q[slot] && is_io_q[slot] && !write_done_q[slot];

    // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#header#pa_valid_q
    assign capture_store_here = capture_store_metadata_fire &&
        (capture_store_metadata_payload.isb_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#header#pa_valid_q
    assign capture_amo_here = capture_amo_metadata_fire &&
        (capture_amo_metadata_payload.isb_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#header#pa_valid_q
    assign capture_sc_here = sc_p3_fire && (sc_p3_payload.isb_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#header#pa_valid_q
    assign capture_metadata = capture_store_here || capture_amo_here || capture_sc_here;
    // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#header#data_valid_q
    assign store_result_here = store_issue_fire && (store_issue_payload.isb_id == SLOT_ID);

    // Allocation initializes all control bits and supersedes updates intended
    // for the previous occupant. The FIFO range hides resetless slot state.
    // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#state#phase_q
    // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#header
    // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#payload
    always_ff @(posedge clk) begin
      if (rst_n) begin
        if (alloc_here) begin
          phase_q[slot] <= VALID;
          op_q[slot] <= new_operation;
          bytes_q[slot] <= new_bytes;
          authorized_q[slot] <= amo_p1_fire || sc_p1_fire ||
              (store_p1_fire && (store_p1_payload.st_br_resolve ||
               (wakeup_fire && (wakeup_payload.self_tag == store_p1_payload.self_tag))));
          pa_valid_q[slot] <= 1'b0;
          is_io_q[slot] <= 1'b0;
          data_valid_q[slot] <= !amo_p1_fire;
          faulted_q[slot] <= 1'b0;
          cancelled_q[slot] <= 1'b0;
          write_done_q[slot] <= 1'b0;
          rob_done_q[slot] <= 1'b0;
          older_lq_q[slot] <= lq_active_mask & ~lq_release_mask;
          bypass_sent_q[slot] <= 1'b0;
          sc_result_q[slot] <= UNCHECKED;
        end else if (active_mask[slot]) begin
          if ((store_p4_fire || sc_p4_fire) && (head_q == SLOT_ID))
            phase_q[slot] <= ISSUED;
          else if (store_reissue_fire && (store_reissue_payload.isb_id == SLOT_ID))
            phase_q[slot] <= VALID;

          if (live[slot] && op_q[slot].req_property[6] && !authorized_q[slot] &&
              wakeup_fire && (wakeup_payload.self_tag == op_q[slot].self_tag))
            authorized_q[slot] <= 1'b1;
          if (capture_metadata) begin
            pa_valid_q[slot] <= 1'b1;
            pa_q[slot] <= capture_store_here ? capture_store_metadata_payload.pa :
                (capture_amo_here ? capture_amo_metadata_payload.pa : sc_p3_payload.pa);
            is_io_q[slot] <= capture_store_here && capture_store_metadata_payload.is_io;
          end
          if (store_result_here) begin
            data_valid_q[slot] <= 1'b1;
            bytes_q[slot] <= '{data: store_issue_payload.data, mask: store_issue_payload.mask};
          end else if (capture_store_here && !capture_store_metadata_payload.is_io) begin
            bytes_q[slot] <= captured_store_bytes;
          end

          if (fault_now[slot])
            faulted_q[slot] <= 1'b1;
          if (global_flush_fire && ((op_q[slot].req_property[6] && !authorized_q[slot]) ||
                                    faulted_q[slot] || fault_now[slot]))
            cancelled_q[slot] <= 1'b1;
          // Keep a completed P5 write ISSUED while P7 waits for ROB done
          // or SC completion. The recorded completion blocks another merge.
          if ((store_wmb_handoff_fire && (store_wmb_handoff_payload.isb_id == SLOT_ID)) ||
              (publish_refill_write_fire && (publish_refill_write_payload.isb_id == SLOT_ID)) ||
              ((store_wmb_merge_fire || io_grant_fire) && (head_q == SLOT_ID)))
            write_done_q[slot] <= 1'b1;
          if ((amo_read_done_fire && (amo_read_done_payload.isb_id == SLOT_ID)) ||
              (store_done_grant_fire && (store_done_slot == SLOT_ID)))
            rob_done_q[slot] <= 1'b1;
          if ((older_lq_q[slot] & lq_release_mask) != 0)
            older_lq_q[slot] <= older_lq_q[slot] & ~lq_release_mask;
          if (head_q == SLOT_ID) begin
            // This event means BE received the head SC result.
            // An arbitration loss leaves it eligible for a later cycle.
            if (bypass_seen_fire)
              bypass_sent_q[slot] <= 1'b1;
            if (head_sc_passes || sc_failed_fire)
              sc_result_q[slot] <= head_sc_passes ? PASS : FAIL;
          end
        end
      end
    end
  end

  // Select younger entries last so the final matching entry is youngest in
  // FIFO order, even when the physical indices have wrapped.
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#forward_mask#where
  always_comb begin
    forward_found = 1'b0;
    forward_slot = '0;
    for (int distance = 0; distance < DEPTH; distance++) begin
      logic [SLOT_W-1:0] slot;
      slot = SLOT_W'((int'(head_q) + distance) % DEPTH);
      if (word_available[slot] && forward.older_isb_mask[slot] &&
          forward.prefilter_mask[slot] && (pa_q[slot][55:3] == forward.pa[55:3])) begin
        forward_found = 1'b1;
        forward_slot = slot;
      end
    end
  end

  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#forward_mask
  assign forward_mask = forward_found ? bytes_q[forward_slot].mask & forward.mask : '0;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#forward_data
  assign forward_data = forward_found ? bytes_q[forward_slot].data : '0;

  // A newly translated cacheable store inherits only missing bytes from the
  // youngest older matching same-region entry. Its own writes take priority.
  // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#payload#bytes_q#update
  always_comb begin
    prior_store_found = 1'b0;
    prior_store_slot = '0;
    for (int distance = 0; distance < DEPTH; distance++) begin
      logic [SLOT_W-1:0] slot;
      slot = SLOT_W'((int'(head_q) + distance) % DEPTH);
      if (word_available[slot] &&
          (pa_q[slot][55:3] == capture_store_metadata_payload.pa[55:3]) &&
          (slot_age[slot] < slot_age[capture_store_metadata_payload.isb_id])) begin
        prior_store_found = 1'b1;
        prior_store_slot = slot;
      end
    end
    prior_store_bytes = prior_store_found ? bytes_q[prior_store_slot] : '0;
    captured_store_bytes = bytes_q[capture_store_metadata_payload.isb_id];
    for (int byte_idx = 0; byte_idx < 8; byte_idx++) begin
      if (!captured_store_bytes.mask[byte_idx])
        captured_store_bytes.data[8*byte_idx+:8] = prior_store_bytes.mask[byte_idx] ?
            prior_store_bytes.data[8*byte_idx+:8] : '0;
    end
    captured_store_bytes.mask = captured_store_bytes.mask | prior_store_bytes.mask;
  end

  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#l1d_candidate
  assign head_operation = op_q[head_q];
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_candidate
  assign head_bytes = bytes_q[head_q];
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#wmb_lookup_pa
  assign head_pa = pa_q[head_q];
  // doc: docs/Cache/module_spec/json/isb.json#events#store_complete#fire
  assign head_is_plain = head_operation.req_property[6];
  // doc: docs/Cache/module_spec/json/isb.json#events#store_complete#fire
  assign head_is_amo = head_operation.req_property[5];
  // doc: docs/Cache/module_spec/json/isb.json#events#sc_p4#fire
  assign head_is_sc = head_operation.req_property[3];
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#l1d_candidate_valid#where#issue_qualified
  assign head_authorized = authorized_q[head_q] ||
      (head_is_plain && wakeup_fire && (wakeup_payload.self_tag == head_operation.self_tag));

  // doc: docs/Cache/module_spec/json/isb.json#events#sc_passed
  // doc: docs/Cache/module_spec/json/isb.json#events#sc_failed
  assign head_can_check_sc = rst_n && live[head_q] && (phase_q[head_q] == VALID) &&
      head_is_sc && pa_valid_q[head_q] && (sc_result_q[head_q] == UNCHECKED);
  // doc: docs/Cache/module_spec/json/isb.json#events#sc_passed
  assign head_sc_passes = head_can_check_sc && reservation_match;
  // doc: docs/Cache/module_spec/json/isb.json#events#sc_failed
  assign sc_failed_fire = head_can_check_sc && !reservation_match;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#sc_complete
  assign head_sc_fails = (sc_result_q[head_q] == FAIL) || sc_failed_fire;

  // An older read without a PA can conflict with any write. With both PAs
  // known, only equality of the aligned 64-bit regions blocks the write.
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#l1d_candidate_valid#where#blocked
  always_comb begin
    blocked_by_older_load = 1'b0;
    for (int slot = 0; slot < params_pkg::LQ_DEPTH; slot++) begin
      if (older_lq_q[head_q][slot] && !load_order[slot].ready &&
          (!load_order[slot].pa_valid || (load_order[slot].pa[55:3] == head_pa[55:3])))
        blocked_by_older_load = 1'b1;
    end
  end

  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#l1d_candidate_valid#where#issue_qualified
  assign issue_qualified = rst_n && live[head_q] && (phase_q[head_q] == VALID) &&
      pa_valid_q[head_q] && !is_io_q[head_q] && data_valid_q[head_q] &&
      !write_done_q[head_q] &&
      (head_is_sc ? ((sc_result_q[head_q] == PASS) || head_sc_passes) : head_authorized) &&
      !blocked_by_older_load;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#l1d_candidate_valid
  assign l1d_candidate_valid = issue_qualified && !wmb_hit;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#l1d_candidate
  assign l1d_candidate = '{
      isb_id: head_q, pa: head_pa, self_tag: head_operation.self_tag,
      epoch_bit: head_operation.epoch_bit, req_property: head_operation.req_property
  };

  // doc: docs/Cache/module_spec/json/isb.json#events#store_p4
  assign store_p4_fire = isb_read_grant_fire && !head_is_sc;
  // doc: docs/Cache/module_spec/json/isb.json#events#sc_p4
  assign sc_p4_fire = isb_read_grant_fire && head_is_sc;
  // doc: docs/Cache/module_spec/json/isb.json#events#store_wmb_merge#fire#where#late
  assign late_merge_qualified = rst_n && lookup_available[head_q] &&
      late_merge_valid && (late_merge.isb_id == head_q) && (late_merge.pa == head_pa);
  // doc: docs/Cache/module_spec/json/isb.json#events#store_wmb_merge#fire
  assign store_wmb_merge_fire = wmb_hit && (issue_qualified || late_merge_qualified);
  // doc: docs/Cache/module_spec/json/isb.json#events#store_wmb_merge#payload
  assign store_wmb_merge_payload = '{pa: head_pa, data: head_bytes.data, mask: head_bytes.mask};
  // The accepted late merge releases only the E3 entry with this slot and PA.
  // doc: docs/Cache/module_spec/json/isb.json#events#late_merge_release#fire
  assign late_merge_release_fire = store_wmb_merge_fire && late_merge_qualified;
  // doc: docs/Cache/module_spec/json/isb.json#events#late_merge_release#payload
  assign late_merge_release_payload = '{isb_id: head_q, pa: head_pa};

  // doc: docs/Cache/module_spec/json/isb.json#events#clear_reservation
  assign head_handoff = store_wmb_handoff_fire && (store_wmb_handoff_payload.isb_id == head_q);
  // doc: docs/Cache/module_spec/json/isb.json#events#clear_reservation
  assign head_refill_publish = publish_refill_write_fire &&
      (publish_refill_write_payload.isb_id == head_q);
  // doc: docs/Cache/module_spec/json/isb.json#events#clear_reservation
  assign clear_reservation_fire = (store_wmb_merge_fire || head_handoff || head_refill_publish) &&
      (head_is_sc || reservation_match);

  // SC write-refill publication records write completion at its edge. SC
  // results from an accepted direct handoff or failed check are ready now.
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#sc_complete_valid
  assign sc_complete_valid = rst_n && live[head_q] && head_is_sc &&
      (head_sc_fails || write_done_q[head_q] || store_wmb_merge_fire || head_handoff);
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#sc_complete
  assign sc_complete = '{self_tag: head_operation.self_tag,
                         epoch_bit: head_operation.epoch_bit,
                         data: head_sc_fails ? 64'd1 : 64'd0};

  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#store_done
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_pending
  always_comb begin
    plain_done_found = 1'b0;
    io_pending_found = 1'b0;
    store_done_slot = '0;
    io_pending_slot = '0;
    for (int distance = DEPTH-1; distance >= 0; distance--) begin
      logic [SLOT_W-1:0] slot;
      slot = SLOT_W'((int'(head_q) + distance) % DEPTH);
      if (plain_done_pending[slot]) begin
        plain_done_found = 1'b1;
        store_done_slot = slot;
      end
      if (io_pending_bits[slot]) begin
        io_pending_found = 1'b1;
        io_pending_slot = slot;
      end
    end
  end

  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#store_done_valid
  assign store_done_valid = rst_n && plain_done_found;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#store_done
  assign store_done = '{self_tag: op_q[store_done_slot].self_tag,
                        epoch_bit: op_q[store_done_slot].epoch_bit};
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_pending_valid
  assign io_pending_valid = rst_n && io_pending_found;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_pending
  assign io_pending = '{isb_id: io_pending_slot};
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_candidate_valid
  assign io_candidate_valid = rst_n && io_pending_bits[head_q] &&
      head_authorized && data_valid_q[head_q];
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#io_candidate
  assign io_candidate = '{isb_id: head_q, pa: head_pa,
                          data: head_bytes.data, mask: head_bytes.mask};

  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#write_lookup_valid
  assign write_lookup_valid = lookup_available[write_lookup_id];
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#write_lookup
  assign write_lookup = '{isb_id: write_lookup_id, pa: pa_q[write_lookup_id],
                          data: bytes_q[write_lookup_id].data, mask: bytes_q[write_lookup_id].mask};
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#refill_lookup_valid
  assign refill_lookup_valid = lookup_available[refill_lookup_id];
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#refill_lookup
  assign refill_lookup = '{isb_id: refill_lookup_id, pa: pa_q[refill_lookup_id],
                           data: bytes_q[refill_lookup_id].data, mask: bytes_q[refill_lookup_id].mask};
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#amo_metadata_needed
  assign amo_metadata_needed =
      live[amo_lookup_id] && op_q[amo_lookup_id].req_property[5] && !pa_valid_q[amo_lookup_id];
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#amo_result_needed
  assign amo_result_needed =
      live[amo_lookup_id] && op_q[amo_lookup_id].req_property[5] && !data_valid_q[amo_lookup_id];

  // doc: docs/Cache/module_spec/json/isb.json#events#store_complete
  assign head_rob_accepted =
      (amo_read_done_fire && (amo_read_done_payload.isb_id == head_q)) ||
      (store_done_grant_fire && (store_done_slot == head_q));
  // doc: docs/Cache/module_spec/json/isb.json#events#store_complete
  assign non_sc_rob_complete = rst_n && live[head_q] &&
      (head_is_plain || head_is_amo) && (rob_done_q[head_q] || head_rob_accepted);
  // doc: docs/Cache/module_spec/json/isb.json#events#store_complete
  assign head_write_accepted =
      head_handoff || head_refill_publish || store_wmb_merge_fire || io_grant_fire;
  // doc: docs/Cache/module_spec/json/isb.json#events#store_complete
  assign non_sc_complete = non_sc_rob_complete && (write_done_q[head_q] || head_write_accepted);

  // Only the head can be removed. Allocation readiness projects a release
  // without WMB pop, as actual refill/handoff acceptance depends on E1.
  // doc: docs/Cache/module_spec/json/isb.json#events#reclaim_head
  assign head_fault_or_cancel = faulted_q[head_q] || fault_now[head_q] || cancelled_q[head_q] ||
      (global_flush_fire && head_is_plain && !authorized_q[head_q]);
  // doc: docs/Cache/module_spec/json/isb.json#events#reclaim_head
  assign reclaim_head = rst_n && (count_q != 0) &&
      (non_sc_complete || sc_complete_grant_fire || head_fault_or_cancel);
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#slot_available_if_no_pop
  assign slot_available_if_no_pop = rst_n && ((count_q < COUNT_W'(DEPTH)) ||
      ((count_q != 0) &&
       (head_fault_or_cancel ||
        (non_sc_rob_complete &&
         (write_done_q[head_q] || store_wmb_merge_fire || io_grant_fire ||
          e3_accept_if_no_pop || refill_accept_if_no_pop)))));

  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#empty
  assign empty = count_q == 0;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#tail_id
  assign tail_id = tail_q;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#atomic_busy
  assign atomic_busy = (count_q != 0) && (head_is_sc || head_is_amo);
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#wmb_lookup_pa
  assign wmb_lookup_pa = head_pa;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#reservation_check_pa
  assign reservation_check_pa = head_pa;
  // doc: docs/Cache/module_spec/json/isb.json#interface#output#out_static_info#bypass_seen
  assign bypass_seen = bypass_sent_q[head_q];

  // doc: docs/Cache/module_spec/json/isb.json#data_structure_and_storage_update#state
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      head_q <= '0;
      tail_q <= '0;
      count_q <= '0;
    end else begin
      if (reclaim_head)
        head_q <= (head_q == SLOT_W'(DEPTH - 1)) ? '0 : head_q + 1'b1;
      if (alloc_fire)
        tail_q <= (tail_q == SLOT_W'(DEPTH - 1)) ? '0 : tail_q + 1'b1;
      count_q <= count_q + COUNT_W'(alloc_fire) - COUNT_W'(reclaim_head);
    end
  end
endmodule : isb
