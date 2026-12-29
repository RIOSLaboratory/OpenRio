module mshr (
    // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
    input  logic                                                    clk,

    // doc: docs/Cache/module_spec/json/mshr.json#interface#input
    input  logic                                                    read_refill_req_fire,
    input  schema_pkg::mshr__read_refill_req_payload_t              read_refill_req_payload,
    input  logic                                                    write_refill_req_fire,
    input  schema_pkg::mshr__write_refill_req_payload_t             write_refill_req_payload,
    input  logic                                                    read_allocate_grant_fire,
    input  logic                                                    write_allocate_grant_fire,
    input  logic                                                    store_wmb_handoff_fire,
    input  schema_pkg::mshr__store_wmb_handoff_payload_t            store_wmb_handoff_payload,
    input  logic                                                    store_wmb_merge_fire,
    input  schema_pkg::mshr__store_wmb_merge_payload_t              store_wmb_merge_payload,
    input  logic                                                    rst_n,
    input  logic                                                    evict_buffer_valid,
    input  logic [params_pkg::LINE_ADDR_W-1:0]                      evict_buffer_pa_line,
    input  logic                                                    evict_capture_valid,
    input  logic [params_pkg::LINE_ADDR_W-1:0]                      evict_capture_pa_line,
    input  logic                                                    noc_lsu_write_pending,
    input  logic                                                    noc_lsu_req_ready,
    input  logic                                                    noc_lsu_resp_vld,
    input  logic [$clog2(params_pkg::MSHR_DEPTH)-1:0]               noc_lsu_resp_id,
    input  logic [params_pkg::LINE_W-1:0]                           noc_lsu_resp_data,
    input  logic [params_pkg::LQ_DEPTH-1:0]                         lq_refill_live,
    input  logic [params_pkg::LQ_DEPTH-1:0]                         lq_refill_accept,
    input  logic [params_pkg::LINE_W-1:0]                           dpb_line,
    input  logic                                                    refill_lookup_valid,
    input  schema_pkg::mshr__refill_lookup_t                        refill_lookup,
    input  logic                                                    read_allocate_if_no_pop,
    input  logic                                                    write_allocate_if_no_pop,
    input  logic                                                    read_allocate_if_pop,
    input  logic                                                    write_allocate_if_pop,

    // doc: docs/Cache/module_spec/json/mshr.json#interface#output
    output logic                                                    refill_read_p2_fire,
    output schema_pkg::dpb__refill_read_p2_payload_t                refill_read_p2_payload,
    output logic                                                    refill_write_p2_fire,
    output schema_pkg::dpb__refill_read_p2_payload_t                refill_write_p2_payload,
    output logic                                                    publish_refill_read_fire,
    output schema_pkg::wmb__publish_refill_read_payload_t           publish_refill_read_payload,
    output logic                                                    publish_refill_write_fire,
    output schema_pkg::wmb__publish_refill_write_payload_t          publish_refill_write_payload,
    output logic                                                    lq_reissue_fire,
    output schema_pkg::lq__lq_reissue_payload_t                     lq_reissue_payload,
    output logic                                                    store_reissue_fire,
    output schema_pkg::isb__store_reissue_payload_t                 store_reissue_payload,
    output logic                                                    noc_req_valid,
    output schema_pkg::mshr__noc_req_t                              noc_req,
    output logic                                                    read_publish_valid,
    output logic                                                    write_publish_valid,
    output schema_pkg::wmb_allocation_controller__read_candidate_t  read_publish,
    output schema_pkg::wmb_allocation_controller__write_candidate_t write_publish,
    output logic [$clog2(params_pkg::ISB_DEPTH)-1:0]                refill_lookup_id,
    output logic [$clog2(params_pkg::MSHR_DEPTH)-1:0]               head_id,
    output logic                                                    empty,
    output logic [$clog2(params_pkg::MSHR_DEPTH + 1)-1:0]           available_count_if_no_pop,
    output logic                                                    slot_available_if_no_pop,
    output logic                                                    slot_available_if_pop,
    output logic                                                    slot_available_if_force_e3_pop
);
  localparam int unsigned DEPTH = params_pkg::MSHR_DEPTH;
  localparam int unsigned SLOT_W = $clog2(DEPTH);
  localparam int unsigned COUNT_W = $clog2(DEPTH + 1);
  typedef enum logic [1:0] {VALID, WAIT, RECEIVED} phase_t;

  logic [SLOT_W-1:0] head_q, tail_q;
  logic [COUNT_W-1:0] count_q;
  phase_t phase_q [0:DEPTH-1];
  logic [49:0] pa_line_q [0:DEPTH-1];
  logic [SLOT_W-1:0] request_id_q [0:DEPTH-1];
  logic [1:0] consumer_id_q [0:DEPTH-1];
  logic [DEPTH-1:0] is_write_q, initiator_q, cancelled_q, superseded_q;

  logic [DEPTH-1:0] slot_active, group_live;
  logic [SLOT_W-1:0] noc_chosen, shared_slot, new_request_id;
  logic noc_chosen_valid, dirty_before_read, emit_refill_req_fire;
  logic shared_request, alloc_fire, release_head, drop_unsent;
  logic [49:0] new_pa_line;
  phase_t new_phase;
  logic response_seen;
  logic [DEPTH-1:0] returning_slots, read_response_slots, write_response_slots;
  logic [DEPTH-1:0] dispatch_slots;
  logic head_received, head_read, head_write, head_consumer_live;
  logic head_needs_publish, head_read_can_retire, write_follower_done;
  logic read_done, write_done;
  logic release_if_no_pop, release_if_pop, release_if_force_e3_pop;

  for (genvar slot = 0; slot < DEPTH; slot++) begin : gen_active
    localparam logic [SLOT_W-1:0] SLOT_ID = SLOT_W'(slot);
    // doc: docs/Cache/module_spec/json/mshr.json#fsm#state
    assign slot_active[slot] = COUNT_W'((int'(SLOT_ID) + DEPTH - int'(head_q)) % DEPTH) < count_q;
  end

  // A request remains live before NoC accepts it if any member still needs
  // the data. The initiating MSHR physical ID is retained for all members.
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#noc_req_valid#where#group_live
  always_comb begin
    group_live = '0;
    for (int slot = 0; slot < DEPTH; slot++) begin
      for (int member = 0; member < DEPTH; member++) begin
        if (slot_active[member] &&
            (request_id_q[member] == request_id_q[slot]) &&
            (pa_line_q[member] == pa_line_q[slot]) &&
            (phase_q[member] == VALID) &&
            (is_write_q[member] ||
             (!cancelled_q[member] && lq_refill_live[consumer_id_q[member]])))
          group_live[slot] = 1'b1;
      end
    end
  end

  // Search by FIFO age, since the oldest entry can have any physical ID.
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#noc_req_valid#where#chosen
  always_comb begin
    noc_chosen_valid = 1'b0;
    noc_chosen = '0;
    for (int distance = 0; distance < DEPTH; distance++) begin
      logic [SLOT_W-1:0] slot;
      slot = SLOT_W'((int'(head_q) + distance) % DEPTH);
      if (!noc_chosen_valid && slot_active[slot] && initiator_q[slot] &&
          (phase_q[slot] == VALID) && group_live[slot]) begin
        noc_chosen_valid = 1'b1;
        noc_chosen = slot;
      end
    end
  end

  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#noc_req_valid#where#dirty_before_read
  assign dirty_before_read = noc_lsu_write_pending ||
      (evict_buffer_valid && (evict_buffer_pa_line == pa_line_q[noc_chosen])) ||
      (evict_capture_valid && (evict_capture_pa_line == pa_line_q[noc_chosen]));

  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#noc_req_valid
  assign noc_req_valid = rst_n && noc_chosen_valid && !dirty_before_read;

  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#noc_req
  assign noc_req = noc_req_valid
      ? '{id: noc_chosen, pa_line: pa_line_q[noc_chosen]} : '0;

  // doc: docs/Cache/module_spec/json/mshr.json#events#emit_refill_req
  assign emit_refill_req_fire = noc_req_valid && noc_lsu_req_ready;

  // doc: docs/Cache/module_spec/json/mshr.json#data_structure_and_storage_update#state#phase_q#update
  assign alloc_fire = read_refill_req_fire || write_refill_req_fire;

  // doc: docs/Cache/module_spec/json/mshr.json#data_structure_and_storage_update#state#phase_q#update#new_pa
  assign new_pa_line = read_refill_req_fire
      ? read_refill_req_payload.pa[55:6] : write_refill_req_payload.pa[55:6];

  // Join the oldest compatible initiator. An unsent, canceled group with no
  // surviving member can be dropped and cannot take ownership of a new miss.
  // doc: docs/Cache/module_spec/json/mshr.json#data_structure_and_storage_update#state#phase_q#update#matches
  always_comb begin
    shared_request = 1'b0;
    shared_slot = '0;
    for (int distance = 0; distance < DEPTH; distance++) begin
      logic [SLOT_W-1:0] slot;
      slot = SLOT_W'((int'(head_q) + distance) % DEPTH);
      if (!shared_request && slot_active[slot] && initiator_q[slot] &&
          (pa_line_q[slot] == new_pa_line) &&
          ((phase_q[slot] != VALID) || group_live[slot])) begin
        shared_request = 1'b1;
        shared_slot = slot;
      end
    end
  end

  // doc: docs/Cache/module_spec/json/mshr.json#data_structure_and_storage_update#state#phase_q#update#selected_id
  assign new_request_id = shared_request ? request_id_q[shared_slot] : tail_q;

  // A response may coincide with the external request handshake.
  // Validate it against the physical initiating slot and its current phase.
  // doc: docs/Cache/module_spec/json/mshr.json#events#refill_read_p2#fire#where#response_seen
  assign response_seen = rst_n && noc_lsu_resp_vld &&
      slot_active[noc_lsu_resp_id] && initiator_q[noc_lsu_resp_id] &&
      ((phase_q[noc_lsu_resp_id] == WAIT) ||
       (emit_refill_req_fire && (noc_req.id == noc_lsu_resp_id)));

  // doc: docs/Cache/module_spec/json/mshr.json#data_structure_and_storage_update#state#phase_q#update#new_phase
  always_comb begin
    new_phase = VALID;
    if (shared_request) begin
      if ((phase_q[shared_slot] == RECEIVED) ||
          (response_seen && (new_request_id == noc_lsu_resp_id) &&
           (new_pa_line == pa_line_q[noc_lsu_resp_id])))
        new_phase = RECEIVED;
      else if ((phase_q[shared_slot] == WAIT) ||
               (emit_refill_req_fire && (new_request_id == noc_req.id) &&
                (new_pa_line == pa_line_q[noc_req.id])))
        new_phase = WAIT;
    end
  end

  for (genvar slot = 0; slot < DEPTH; slot++) begin : gen_slots
    localparam logic [SLOT_W-1:0] SLOT_ID = SLOT_W'(slot);
    logic alloc_this_slot;
    logic returning_is_write;
    logic same_cycle_response;

    // doc: docs/Cache/module_spec/json/mshr.json#events#allocate_valid
    assign alloc_this_slot = alloc_fire && (tail_q == SLOT_ID);

    // doc: docs/Cache/module_spec/json/mshr.json#events#refill_read_p1
    assign dispatch_slots[slot] = slot_active[slot] && (phase_q[slot] == VALID) &&
        emit_refill_req_fire && (request_id_q[slot] == noc_req.id) &&
        (pa_line_q[slot] == pa_line_q[noc_req.id]);

    // The DPB must also capture the fresh tail member when it joins the
    // returning request on this edge, including when that slot is recycled.
    // doc: docs/Cache/module_spec/json/mshr.json#events#refill_read_p2#fire#where#returning_slots
    assign returning_slots[slot] = alloc_this_slot
        ? (shared_request && (new_request_id == noc_lsu_resp_id) &&
           (new_pa_line == pa_line_q[noc_lsu_resp_id]))
        : (slot_active[slot] && (request_id_q[slot] == noc_lsu_resp_id) &&
           (pa_line_q[slot] == pa_line_q[noc_lsu_resp_id]) &&
           ((phase_q[slot] == WAIT) ||
            (emit_refill_req_fire && (phase_q[slot] == VALID) &&
             (request_id_q[slot] == noc_req.id))));

    // doc: docs/Cache/module_spec/json/mshr.json#events#refill_write_p2#fire#where#write_slots
    assign returning_is_write = alloc_this_slot ? write_refill_req_fire : is_write_q[slot];

    // doc: docs/Cache/module_spec/json/mshr.json#events#refill_read_p2#fire#where#read_slots
    assign read_response_slots[slot] = returning_slots[slot] && !returning_is_write;

    // doc: docs/Cache/module_spec/json/mshr.json#events#refill_write_p2#fire#where#write_slots
    assign write_response_slots[slot] = returning_slots[slot] && returning_is_write;

    // doc: docs/Cache/module_spec/json/mshr.json#events#receive_response
    assign same_cycle_response = response_seen && returning_slots[slot];

    // Allocation takes precedence over any prior physical occupant. A
    // zero-latency response advances a dispatched member straight to RECEIVED.
    // Cancellation affects the consumer, independently of request progress.
    // doc: docs/Cache/module_spec/json/mshr.json#data_structure_and_storage_update#state#phase_q
    // doc: docs/Cache/module_spec/json/mshr.json#data_structure_and_storage_update#header
    always_ff @(posedge clk) begin
      if (rst_n) begin
        if (alloc_this_slot) begin
          phase_q[slot] <= new_phase;
          pa_line_q[slot] <= new_pa_line;
          request_id_q[slot] <= new_request_id;
          consumer_id_q[slot] <= read_refill_req_fire
              ? read_refill_req_payload.lq_id : write_refill_req_payload.isb_id;
          is_write_q[slot] <= write_refill_req_fire;
          initiator_q[slot] <= !shared_request;
          cancelled_q[slot] <= read_refill_req_fire &&
              !lq_refill_live[read_refill_req_payload.lq_id];
          superseded_q[slot] <= read_refill_req_fire &&
              ((store_wmb_handoff_fire && (store_wmb_handoff_payload.pa[55:6] == new_pa_line)) ||
               (store_wmb_merge_fire && (store_wmb_merge_payload.pa[55:6] == new_pa_line)));
        end else if (slot_active[slot]) begin
          if (!(release_head && (head_q == SLOT_ID))) begin
            if (same_cycle_response)
              phase_q[slot] <= RECEIVED;
            else if (dispatch_slots[slot])
              phase_q[slot] <= WAIT;
          end

          if (!is_write_q[slot] && !lq_refill_live[consumer_id_q[slot]])
            cancelled_q[slot] <= 1'b1;
          if (initiator_q[slot] && !is_write_q[slot] &&
              ((store_wmb_handoff_fire && (store_wmb_handoff_payload.pa[55:6] == pa_line_q[slot])) ||
               (store_wmb_merge_fire && (store_wmb_merge_payload.pa[55:6] == pa_line_q[slot]))))
            superseded_q[slot] <= 1'b1;
        end
      end
    end
  end

  // doc: docs/Cache/module_spec/json/mshr.json#events#refill_read_p2
  assign refill_read_p2_fire = response_seen && (|read_response_slots);
  // doc: docs/Cache/module_spec/json/mshr.json#events#refill_read_p2#payload
  assign refill_read_p2_payload = '{slots: read_response_slots, data: noc_lsu_resp_data};

  // doc: docs/Cache/module_spec/json/mshr.json#events#refill_write_p2
  assign refill_write_p2_fire = response_seen && (|write_response_slots);
  // doc: docs/Cache/module_spec/json/mshr.json#events#refill_write_p2#payload
  assign refill_write_p2_payload = '{slots: write_response_slots, data: noc_lsu_resp_data};

  // An accepted request's clean line can still be published after the LQ
  // consumer dies. Followers notify their own consumer in FIFO order.
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#read_publish_valid
  assign head_received = rst_n && (count_q != 0) && (phase_q[head_q] == RECEIVED);
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#read_publish_valid
  assign head_read = head_received && !is_write_q[head_q];
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#write_publish_valid
  assign head_write = head_received && is_write_q[head_q];
  // doc: docs/Cache/module_spec/json/mshr.json#events#lq_reissue
  assign head_consumer_live = !cancelled_q[head_q] && lq_refill_live[consumer_id_q[head_q]];
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#read_publish_valid#where#needs_publish
  assign head_needs_publish = initiator_q[head_q] && !superseded_q[head_q];
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#read_publish_valid
  assign head_read_can_retire = head_read &&
      (!head_consumer_live || lq_refill_accept[consumer_id_q[head_q]]);

  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#read_publish_valid
  assign read_publish_valid = head_read_can_retire && head_needs_publish;
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#write_publish_valid
  assign write_publish_valid = head_write && initiator_q[head_q] && refill_lookup_valid;
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#read_publish
  assign read_publish = '{pa: {pa_line_q[head_q], 6'b0}};
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#write_publish
  assign write_publish = '{pa: refill_lookup.pa};

  // doc: docs/Cache/module_spec/json/mshr.json#events#publish_refill_read#fire
  assign publish_refill_read_fire = read_allocate_grant_fire;
  // doc: docs/Cache/module_spec/json/mshr.json#events#publish_refill_read#payload
  assign publish_refill_read_payload = '{pa: read_publish.pa, data: dpb_line};

  // doc: docs/Cache/module_spec/json/mshr.json#events#publish_refill_write#fire
  assign publish_refill_write_fire = write_allocate_grant_fire;
  // doc: docs/Cache/module_spec/json/mshr.json#events#publish_refill_write#payload
  assign publish_refill_write_payload = '{
      isb_id: refill_lookup.isb_id, pa: write_publish.pa, base_line: dpb_line,
      data: refill_lookup.data, mask: refill_lookup.mask
  };

  // doc: docs/Cache/module_spec/json/mshr.json#events#lq_reissue#fire
  assign lq_reissue_fire = head_read && head_consumer_live &&
      lq_refill_accept[consumer_id_q[head_q]] &&
      (!head_needs_publish || publish_refill_read_fire);
  // doc: docs/Cache/module_spec/json/mshr.json#events#lq_reissue#payload
  assign lq_reissue_payload = '{lq_id: consumer_id_q[head_q]};

  // doc: docs/Cache/module_spec/json/mshr.json#events#store_reissue
  assign write_follower_done = head_write && !initiator_q[head_q] && refill_lookup_valid;
  // doc: docs/Cache/module_spec/json/mshr.json#events#store_reissue#fire
  assign store_reissue_fire = write_follower_done;
  // doc: docs/Cache/module_spec/json/mshr.json#events#store_reissue#payload
  assign store_reissue_payload = '{isb_id: consumer_id_q[head_q]};

  // doc: docs/Cache/module_spec/json/mshr.json#events#refill_read_done
  assign read_done = head_read && (!head_needs_publish || publish_refill_read_fire) &&
      (!head_consumer_live || lq_reissue_fire);
  // doc: docs/Cache/module_spec/json/mshr.json#events#refill_write_done
  assign write_done = head_write && (publish_refill_write_fire || store_reissue_fire);
  // doc: docs/Cache/module_spec/json/mshr.json#events#drop_unsent
  assign drop_unsent = rst_n && (count_q != 0) && (phase_q[head_q] == VALID) &&
      !group_live[head_q];
  // doc: docs/Cache/module_spec/json/mshr.json#data_structure_and_storage_update#state#head_q
  assign release_head = read_done || write_done || drop_unsent;

  // Project capacity independently for each WMB dequeue decision. The
  // forced-E3 scenario never grants a publishing MSHR head, but it can still
  // retire a follower, a superseded read, or a canceled unsent group.
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#available_count_if_no_pop
  assign release_if_no_pop =
      (head_read_can_retire && (!head_needs_publish || read_allocate_if_no_pop)) ||
      (head_write && initiator_q[head_q] && write_allocate_if_no_pop) ||
      write_follower_done || drop_unsent;
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#slot_available_if_pop
  assign release_if_pop =
      (head_read_can_retire && (!head_needs_publish || read_allocate_if_pop)) ||
      (head_write && initiator_q[head_q] && write_allocate_if_pop) ||
      write_follower_done || drop_unsent;
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#slot_available_if_force_e3_pop
  assign release_if_force_e3_pop = (head_read_can_retire && !head_needs_publish) ||
      write_follower_done || drop_unsent;

  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#available_count_if_no_pop
  assign available_count_if_no_pop = !rst_n ? '0 : COUNT_W'(DEPTH) - count_q + COUNT_W'(release_if_no_pop);
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#slot_available_if_no_pop
  assign slot_available_if_no_pop = available_count_if_no_pop != 0;
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#slot_available_if_pop
  assign slot_available_if_pop = rst_n && ((count_q < COUNT_W'(DEPTH)) || release_if_pop);
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#slot_available_if_force_e3_pop
  assign slot_available_if_force_e3_pop =
      rst_n && ((count_q < COUNT_W'(DEPTH)) || release_if_force_e3_pop);

  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#refill_lookup_id
  assign refill_lookup_id = consumer_id_q[head_q];
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#head_id
  assign head_id = head_q;
  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#empty
  assign empty = count_q == 0;

  // doc: docs/Cache/module_spec/json/mshr.json#data_structure_and_storage_update#state
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      head_q <= '0;
      tail_q <= '0;
      count_q <= '0;
    end else begin
      if (release_head)
        head_q <= (head_q == SLOT_W'(DEPTH - 1)) ? '0 : head_q + 1'b1;
      if (alloc_fire)
        tail_q <= (tail_q == SLOT_W'(DEPTH - 1)) ? '0 : tail_q + 1'b1;
      count_q <= count_q + COUNT_W'(alloc_fire) - COUNT_W'(release_head);
    end
  end
endmodule : mshr
