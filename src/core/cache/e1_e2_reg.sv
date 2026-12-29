// Holds the E2 operation and retains its identity until any accepted walk drains.
module e1_e2_reg (
  input  logic                                     clk,
  input  logic                                     enqueue_fire,
  input  schema_pkg::e1_e2_reg__enqueue_payload_t    enqueue_payload,
  input  logic                                     release_fire,
  input  logic                                     global_flush_fire,
  input  logic                                     wakeup_fire,
  input  schema_pkg::e1_e2_reg__wakeup_payload_t     wakeup_payload,
  input  logic                                     pte_req_done_fire,
  input  schema_pkg::e2__pte_req_done_payload_t      pte_req_done_payload,
  input  logic                                     rst_n,
  input  logic                                     accepted_walk,
  input  schema_pkg::e1_e2_reg__release_feasibility_t release_feasibility,
  output logic                                     walk_fault_valid,
  output logic [4:0]                               walk_fault_cause,
  output logic                                     authorized_store,
  output schema_pkg::e2__payload_t                  payload,
  output logic                                     valid,
  output logic                                     occupied,
  output logic                                     can_accept_if_no_pop,
  output logic                                     can_accept_if_pop,
  output logic                                     can_accept_if_force_e3_pop
);

  typedef struct packed {
    schema_pkg::e1_e2_kind_t   kind;
    logic [3:0]                self_tag;
    logic                      epoch_bit;
    logic [63:0]               va;
    logic [55:0]               pa;
    logic [1:0]                lq_id;
    logic [1:0]                isb_id;
    logic [7:0]                req_property;
    logic [23:0]               exe_subop;
    logic [2:0]                mem_funct3;
    logic                      rd_is_fp;
    logic [63:0]               rs2_data;
    logic                      st_br_resolve;
    logic                      lq_allocated;
    logic                      isb_allocated;
    logic [4:0]                fault_cause;
    logic [511:0]              line;
    logic                      dirty;
  } e2_record_t;

  typedef struct packed {
    logic       valid;
    logic [4:0] cause;
  } walk_fault_t;

  e2_record_t record_q;
  walk_fault_t walk_fault_q;
  logic valid_q;
  logic spec_q;
  logic cancelled_q;
  logic flush_current;
  logic matching_walk_response;
  logic drop;
  logic wakeup_current;
  logic wakeup_enqueued;
  logic effective_speculative;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#events#drop
  assign flush_current = global_flush_fire && spec_q;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#events#drop
  // The wrap bit distinguishes a response from a previous use of this tag.
  assign matching_walk_response = pte_req_done_fire
      && pte_req_done_payload.self_tag == record_q.self_tag
      && pte_req_done_payload.epoch_bit == record_q.epoch_bit;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#events#drop
  // Flush suppresses consumer valid immediately. If the MMU accepted the walk,
  // occupancy survives until its matching response, even an unusable response.
  assign drop = rst_n && valid_q && (cancelled_q || flush_current)
      && (!accepted_walk || matching_walk_response);

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#data_structure_and_storage_update#header.spec_q
  assign wakeup_current = wakeup_fire && wakeup_payload.self_tag == record_q.self_tag
      && record_q.kind != schema_pkg::E1_E2_KIND_WMB_WRITE
      && (record_q.req_property[7] || record_q.req_property[6] || record_q.req_property[4]);

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#data_structure_and_storage_update#header.spec_q
  assign wakeup_enqueued = wakeup_fire && wakeup_payload.self_tag == enqueue_payload.self_tag
      && (enqueue_payload.req_property[7] || enqueue_payload.req_property[6]
          || enqueue_payload.req_property[4]);

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.payload
  assign effective_speculative = spec_q && !wakeup_current;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#data_structure_and_storage_update#state.valid_q
  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#data_structure_and_storage_update#header
  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#events#retire
  // A replacement clears the old walk status. With no replacement, capture a
  // usable failed translation only when E3 has not consumed it this cycle.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_q <= 1'b0;
      spec_q <= 1'b0;
      cancelled_q <= 1'b0;
      walk_fault_q <= '0;
    end else if (enqueue_fire) begin
      valid_q <= 1'b1;
      spec_q <= enqueue_payload.speculative && !wakeup_enqueued;
      cancelled_q <= 1'b0;
      walk_fault_q <= '0;
    end else if (valid_q) begin
      if (release_fire || drop)
        valid_q <= 1'b0;
      if (wakeup_current)
        spec_q <= 1'b0;
      if (flush_current && accepted_walk && !matching_walk_response)
        cancelled_q <= 1'b1;
      if (!cancelled_q && !flush_current && matching_walk_response
          && pte_req_done_payload.usable && pte_req_done_payload.fault && !release_fire) begin
        walk_fault_q.valid <= 1'b1;
        walk_fault_q.cause <= pte_req_done_payload.cause;
      end
    end
  end

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#data_structure_and_storage_update#payload.record_q
  // Only the control header resets. The record changes solely on enqueue.
  always_ff @(posedge clk) begin
    if (rst_n && enqueue_fire) begin
      record_q <= '{
        kind: enqueue_payload.kind,
        self_tag: enqueue_payload.self_tag,
        epoch_bit: enqueue_payload.epoch_bit,
        va: enqueue_payload.va,
        pa: enqueue_payload.pa,
        lq_id: enqueue_payload.lq_id,
        isb_id: enqueue_payload.isb_id,
        req_property: enqueue_payload.req_property,
        exe_subop: enqueue_payload.exe_subop,
        mem_funct3: enqueue_payload.mem_funct3,
        rd_is_fp: enqueue_payload.rd_is_fp,
        rs2_data: enqueue_payload.rs2_data,
        st_br_resolve: enqueue_payload.st_br_resolve,
        lq_allocated: enqueue_payload.lq_allocated,
        isb_allocated: enqueue_payload.isb_allocated,
        fault_cause: enqueue_payload.fault_cause,
        line: enqueue_payload.line,
        dirty: enqueue_payload.dirty
      };
    end
  end

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.walk_fault_valid
  assign walk_fault_valid = walk_fault_q.valid;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.walk_fault_cause
  assign walk_fault_cause = walk_fault_q.cause;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.authorized_store
  assign authorized_store =
      valid && record_q.kind == schema_pkg::E1_E2_KIND_STORE && !effective_speculative;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.payload
  assign payload = '{
    kind: record_q.kind,
    self_tag: record_q.self_tag,
    epoch_bit: record_q.epoch_bit,
    va: record_q.va,
    pa: record_q.pa,
    lq_id: record_q.lq_id,
    isb_id: record_q.isb_id,
    req_property: record_q.req_property,
    exe_subop: record_q.exe_subop,
    mem_funct3: record_q.mem_funct3,
    rd_is_fp: record_q.rd_is_fp,
    rs2_data: record_q.rs2_data,
    st_br_resolve: record_q.st_br_resolve,
    lq_allocated: record_q.lq_allocated,
    isb_allocated: record_q.isb_allocated,
    fault_cause: record_q.fault_cause,
    line: record_q.line,
    dirty: record_q.dirty,
    speculative: effective_speculative
  };

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.valid
  assign valid = rst_n && valid_q && !cancelled_q && !flush_current;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.occupied
  assign occupied = valid_q;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.can_accept_if_no_pop
  assign can_accept_if_no_pop = rst_n && (!valid_q || drop || release_feasibility.no_pop);

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.can_accept_if_pop
  assign can_accept_if_pop = rst_n && (!valid_q || drop || release_feasibility.pop);

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#output.out_static_info.can_accept_if_force_e3_pop
  assign can_accept_if_force_e3_pop =
      rst_n && (!valid_q || drop || release_feasibility.force_e3_pop);

endmodule : e1_e2_reg
