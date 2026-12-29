module wmb (
    // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
    input  logic                                                    clk,

    // doc: docs/Cache/module_spec/json/wmb.json#interface#input
    input  logic                                                    publish_refill_read_fire,
    input  schema_pkg::wmb__publish_refill_read_payload_t           publish_refill_read_payload,
    input  logic                                                    publish_refill_write_fire,
    input  schema_pkg::wmb__publish_refill_write_payload_t          publish_refill_write_payload,
    input  logic                                                    store_wmb_handoff_fire,
    input  schema_pkg::wmb__publish_refill_write_payload_t          store_wmb_handoff_payload,
    input  logic                                                    store_wmb_merge_fire,
    input  schema_pkg::wmb__store_wmb_merge_payload_t               store_wmb_merge_payload,
    input  logic                                                    wmb_write_grant_fire,
    input  logic                                                    rst_n,
    input  logic [55:0]                                             lookup_pa,
    input  logic [55:0]                                             merge_lookup_pa,
    input  logic [55:0]                                             read_alloc_pa,
    input  logic                                                    read_alloc_if_no_pop,
    input  logic                                                    read_alloc_if_pop,
    input  logic [55:0]                                             write_alloc_pa,
    input  logic                                                    write_alloc_if_no_pop,
    input  logic                                                    write_alloc_if_pop,
    input  logic [55:0]                                             e3_alloc_pa,
    input  logic                                                    e3_alloc_if_no_pop,
    input  logic                                                    e3_alloc_if_pop,
    input  logic                                                    e3_alloc_if_force_e3_pop,

    // doc: docs/Cache/module_spec/json/wmb.json#interface#output
    output logic                                                    cache_write_p1_fire,
    output schema_pkg::l1d_sram__cache_write_p1_payload_t           cache_write_p1_payload,
    output logic                                                    head_valid,
    output logic                                                    empty,
    output logic                                                    slot_available_if_no_pop,
    output logic                                                    slot_available_if_pop,
    output schema_pkg::wmb_allocation_controller__allocated_lines_t allocated_lines,
    output logic                                                    store_lookup_hit,
    output logic                                                    lookup_hit_if_no_pop,
    output logic                                                    lookup_hit_if_pop,
    output logic                                                    lookup_hit_if_force_e3_pop,
    output logic [511:0]                                            lookup_data
);
  localparam int unsigned DEPTH = params_pkg::WMB_DEPTH;
  localparam int unsigned SLOT_W = $clog2(DEPTH);
  localparam int unsigned COUNT_W = $clog2(DEPTH + 1);
  localparam int unsigned LINE_W = params_pkg::LINE_W;
  localparam int unsigned LINE_BYTES = params_pkg::LINE_BYTES;
  localparam int unsigned LINE_ADDR_W = params_pkg::LINE_ADDR_W;

  logic [SLOT_W-1:0] head_q, tail_q;
  logic [COUNT_W-1:0] count_q;
  logic [LINE_ADDR_W-1:0] pa_line_q [0:DEPTH-1];
  logic [DEPTH-1:0] dirty_q;
  logic [LINE_W-1:0] line_q [0:DEPTH-1];

  logic [DEPTH-1:0] slot_active, lookup_hits, store_lookup_hits, merge_slot;
  logic [LINE_W-1:0] line_with_merge [0:DEPTH-1];
  logic alloc_fire;
  logic [55:0] alloc_pa;
  logic [LINE_W-1:0] alloc_line;
  logic [LINE_W-1:0] store_base_line;
  logic [63:0] store_data;
  logic [7:0] store_mask;

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_data#where
  assign alloc_fire = publish_refill_read_fire || publish_refill_write_fire || store_wmb_handoff_fire;

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_data#where#alloc_pa
  assign alloc_pa = publish_refill_read_fire ? publish_refill_read_payload.pa :
      (publish_refill_write_fire ? publish_refill_write_payload.pa : store_wmb_handoff_payload.pa);

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_data#where#new_store
  always_comb begin
    store_base_line = store_wmb_handoff_payload.base_line;
    store_data = store_wmb_handoff_payload.data;
    store_mask = store_wmb_handoff_payload.mask;
    if (publish_refill_write_fire) begin
      store_base_line = publish_refill_write_payload.base_line;
      store_data = publish_refill_write_payload.data;
      store_mask = publish_refill_write_payload.mask;
    end
  end

  // A clean read refill brings a complete line. A write allocation changes
  // only the enabled byte lanes in its addressed 64-bit region.
  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_data#where#alloc_line
  always_comb begin
    alloc_line = publish_refill_read_payload.data;
    if (!publish_refill_read_fire) begin
      alloc_line = store_base_line;
      for (int byte_idx = 0; byte_idx < LINE_BYTES; byte_idx++) begin
        if ((3'(byte_idx / 8) == alloc_pa[5:3]) && store_mask[byte_idx % 8])
          alloc_line[8*byte_idx+:8] = store_data[8*(byte_idx % 8)+:8];
      end
    end
  end

  for (genvar slot = 0; slot < DEPTH; slot++) begin : gen_slots
    localparam logic [SLOT_W-1:0] SLOT_ID = SLOT_W'(slot);

    // Measure age modulo FIFO depth from the current head.
    // doc: docs/Cache/module_spec/json/wmb.json#fsm#state#VALID
    assign slot_active[slot] = COUNT_W'((int'(SLOT_ID) + DEPTH - int'(head_q)) % DEPTH) < count_q;

    // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#allocated_lines
    assign allocated_lines.entries[slot] = '{valid: slot_active[slot], pa_line: pa_line_q[slot]};

    // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_data#where#hits
    assign lookup_hits[slot] = slot_active[slot] && (pa_line_q[slot] == lookup_pa[55:6]);

    // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#store_lookup_hit
    assign store_lookup_hits[slot] =
        slot_active[slot] && (pa_line_q[slot] == merge_lookup_pa[55:6]);

    // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_data#where#line_with_merge
    assign merge_slot[slot] =
        store_wmb_merge_fire && (pa_line_q[slot] == store_wmb_merge_payload.pa[55:6]);

    // The merged old image drives both E2 lookup bypass and the dequeue
    // payload before a simultaneous allocation can overwrite the storage.
    // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_data#where#line_with_merge
    always_comb begin
      line_with_merge[slot] = line_q[slot];
      if (merge_slot[slot]) begin
        for (int byte_idx = 0; byte_idx < LINE_BYTES; byte_idx++) begin
          if ((3'(byte_idx / 8) == store_wmb_merge_payload.pa[5:3]) &&
              store_wmb_merge_payload.mask[byte_idx % 8])
            line_with_merge[slot][8*byte_idx+:8] =
                store_wmb_merge_payload.data[8*(byte_idx % 8)+:8];
        end
      end
    end

    // An allocation replaces the slot's complete contents. A merge without
    // an allocation persists even while E1 delays accepting the WMB head.
    // doc: docs/Cache/module_spec/json/wmb.json#data_structure_and_storage_update#header#pa_line_q
    // doc: docs/Cache/module_spec/json/wmb.json#data_structure_and_storage_update#header#dirty_q
    // doc: docs/Cache/module_spec/json/wmb.json#data_structure_and_storage_update#payload#line_q
    always_ff @(posedge clk) begin
      if (rst_n) begin
        if (alloc_fire && (tail_q == SLOT_ID)) begin
          pa_line_q[slot] <= alloc_pa[55:6];
          dirty_q[slot] <= !publish_refill_read_fire;
          line_q[slot] <= alloc_line;
        end else if (slot_active[slot] && merge_slot[slot]) begin
          dirty_q[slot] <= 1'b1;
          line_q[slot] <= line_with_merge[slot];
        end
      end
    end
  end

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#store_lookup_hit
  assign store_lookup_hit = |store_lookup_hits;

  // The lookups used during E1 arbitration read separate hypotheses.
  // None applies the actual WMB grant or removes the head from the old hits.
  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_hit_if_no_pop
  assign lookup_hit_if_no_pop = (|lookup_hits) ||
      (read_alloc_if_no_pop && (read_alloc_pa[55:6] == lookup_pa[55:6])) ||
      (write_alloc_if_no_pop && (write_alloc_pa[55:6] == lookup_pa[55:6])) ||
      (e3_alloc_if_no_pop && (e3_alloc_pa[55:6] == lookup_pa[55:6]));

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_hit_if_pop
  assign lookup_hit_if_pop = (|lookup_hits) ||
      (read_alloc_if_pop && (read_alloc_pa[55:6] == lookup_pa[55:6])) ||
      (write_alloc_if_pop && (write_alloc_pa[55:6] == lookup_pa[55:6])) ||
      (e3_alloc_if_pop && (e3_alloc_pa[55:6] == lookup_pa[55:6]));

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_hit_if_force_e3_pop
  assign lookup_hit_if_force_e3_pop = (|lookup_hits) ||
      (e3_alloc_if_force_e3_pop && (e3_alloc_pa[55:6] == lookup_pa[55:6]));

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#lookup_data
  always_comb begin
    lookup_data = '0;
    for (int slot = DEPTH-1; slot >= 0; slot--) begin
      if (lookup_hits[slot])
        lookup_data = line_with_merge[slot];
    end
    if (alloc_fire && (alloc_pa[55:6] == lookup_pa[55:6]))
      lookup_data = alloc_line;
  end

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#head_valid
  assign head_valid = rst_n && (count_q != 0);

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#empty
  assign empty = (count_q == 0);

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#slot_available_if_no_pop
  assign slot_available_if_no_pop = rst_n && (count_q < COUNT_W'(DEPTH));

  // doc: docs/Cache/module_spec/json/wmb.json#interface#output#out_static_info#slot_available_if_pop
  assign slot_available_if_pop = rst_n;

  // doc: docs/Cache/module_spec/json/wmb.json#events#cache_write_p1#fire
  assign cache_write_p1_fire = wmb_write_grant_fire;

  // doc: docs/Cache/module_spec/json/wmb.json#events#cache_write_p1#payload
  assign cache_write_p1_payload = '{
      pa: {pa_line_q[head_q], 6'b0},
      data: line_with_merge[head_q],
      dirty: dirty_q[head_q] || merge_slot[head_q]
  };

  // Pointer updates are independent and occupancy is unchanged by replacing
  // one accepted head with one accepted tail in the same cycle.
  // doc: docs/Cache/module_spec/json/wmb.json#data_structure_and_storage_update#state
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      head_q <= '0;
      tail_q <= '0;
      count_q <= '0;
    end else begin
      if (cache_write_p1_fire)
        head_q <= (head_q == SLOT_W'(DEPTH - 1)) ? '0 : head_q + 1'b1;
      if (alloc_fire)
        tail_q <= (tail_q == SLOT_W'(DEPTH - 1)) ? '0 : tail_q + 1'b1;
      count_q <= count_q + COUNT_W'(alloc_fire) - COUNT_W'(cache_write_p1_fire);
    end
  end
endmodule : wmb
