// Holds one E2 result while E3 resolves forwarding, completion, or write handoff.
module e2_e3_reg (
  input  logic                                      clk,
  input  logic                                      enqueue_fire,
  input  schema_pkg::e2_e3_reg__enqueue_payload_t     enqueue_payload,
  input  logic                                      release_fire,
  input  logic                                      global_flush_fire,
  input  logic                                      wakeup_fire,
  input  schema_pkg::e2_e3_reg__wakeup_payload_t      wakeup_payload,
  input  logic                                      bypass_seen_fire,
  input  logic                                      capture_forward_fire,
  input  schema_pkg::e2_e3_reg__capture_forward_payload_t capture_forward_payload,
  input  logic                                      rst_n,
  input  logic                                      release_without_wmb_handoff,
  input  logic                                      wmb_handoff_if_no_pop,
  input  logic                                      wmb_handoff_if_pop,
  input  logic                                      wmb_handoff_if_force_e3_pop,
  output schema_pkg::e3__payload_t                   payload,
  output logic                                      bypass_seen,
  output logic                                      forward_snapshot_valid,
  output schema_pkg::e3__forward_snapshot_t           forward_snapshot,
  output logic                                      valid,
  output logic                                      occupied,
  output logic                                      can_accept_if_no_pop,
  output logic                                      can_accept_if_pop,
  output logic                                      can_accept_if_force_e3_pop
);

  typedef struct packed {
    schema_pkg::e2_e3_kind_t   kind;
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
    logic                      is_io;
    logic                      l1d_hit;
    logic                      wmb_hit;
    logic [511:0]              base_line;
    logic [3:0]                prefilter_mask;
    logic                      fault;
    logic [4:0]                fault_cause;
  } e3_record_t;

  e3_record_t record_q;
  schema_pkg::e2_e3_reg__capture_forward_payload_t forward_q;
  logic valid_q;
  logic spec_q;
  logic bypass_seen_q;
  logic forward_valid_q;
  logic drop;
  logic wakeup_current;
  logic wakeup_enqueued;
  logic capture_current_forward;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#events#drop
  assign drop = rst_n && valid_q && global_flush_fire && spec_q;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#data_structure_and_storage_update#header.spec_q
  // Only the load, plain-store, and LR classes use the normal wakeup path.
  assign wakeup_current = wakeup_fire && wakeup_payload.self_tag == record_q.self_tag
      && (record_q.req_property[7] || record_q.req_property[6] || record_q.req_property[4]);

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#data_structure_and_storage_update#header.spec_q
  assign wakeup_enqueued = wakeup_fire && wakeup_payload.self_tag == enqueue_payload.self_tag
      && (enqueue_payload.req_property[7] || enqueue_payload.req_property[6]
          || enqueue_payload.req_property[4]);

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#data_structure_and_storage_update#payload.forward_q
  // A forwarding snapshot belongs to the current base line. Suppress capture
  // when the old instruction is flushed or a replacement enters at the edge.
  assign capture_current_forward =
      rst_n && valid_q && !drop && !enqueue_fire && capture_forward_fire;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#data_structure_and_storage_update#state.valid_q
  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#data_structure_and_storage_update#header
  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#events#retire
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_q <= 1'b0;
      spec_q <= 1'b0;
      bypass_seen_q <= 1'b0;
      forward_valid_q <= 1'b0;
    end else if (enqueue_fire) begin
      valid_q <= 1'b1;
      spec_q <= enqueue_payload.speculative && !wakeup_enqueued;
      bypass_seen_q <= 1'b0;
      forward_valid_q <= 1'b0;
    end else if (valid_q) begin
      if (release_fire || drop)
        valid_q <= 1'b0;
      if (wakeup_current)
        spec_q <= 1'b0;
      // The completion controller pulses only when this result is sent to BE.
      if (!drop && bypass_seen_fire)
        bypass_seen_q <= 1'b1;
      if (capture_current_forward)
        forward_valid_q <= 1'b1;
    end
  end

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#data_structure_and_storage_update#payload.record_q
  // Save the incoming record by field. The speculation bit is a separate
  // header because a matching wakeup can change it during a hold.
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
        is_io: enqueue_payload.is_io,
        l1d_hit: enqueue_payload.l1d_hit,
        wmb_hit: enqueue_payload.wmb_hit,
        base_line: enqueue_payload.base_line,
        prefilter_mask: enqueue_payload.prefilter_mask,
        fault: enqueue_payload.fault,
        fault_cause: enqueue_payload.fault_cause
      };
    end
  end

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#data_structure_and_storage_update#payload.forward_q
  always_ff @(posedge clk) begin
    if (capture_current_forward)
      forward_q <= capture_forward_payload;
  end

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output.out_static_info.payload
  // The enqueue and E3 structs have their own field orders. Bind by name
  // and apply the current-cycle wakeup to the visible speculation bit.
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
    is_io: record_q.is_io,
    l1d_hit: record_q.l1d_hit,
    wmb_hit: record_q.wmb_hit,
    base_line: record_q.base_line,
    prefilter_mask: record_q.prefilter_mask,
    fault: record_q.fault,
    fault_cause: record_q.fault_cause,
    speculative: spec_q && !wakeup_current
  };

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output.out_static_info.bypass_seen
  assign bypass_seen = bypass_seen_q;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output.out_static_info.forward_snapshot_valid
  assign forward_snapshot_valid = forward_valid_q;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output.out_static_info.forward_snapshot
  assign forward_snapshot = '{data: forward_q.data, mask: forward_q.mask};

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output.out_static_info.valid
  assign valid = rst_n && valid_q && !drop;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output.out_static_info.occupied
  assign occupied = valid_q;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output.out_static_info.can_accept_if_no_pop
  assign can_accept_if_no_pop =
      rst_n && (!valid_q || drop || release_without_wmb_handoff || wmb_handoff_if_no_pop);

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output.out_static_info.can_accept_if_pop
  assign can_accept_if_pop =
      rst_n && (!valid_q || drop || release_without_wmb_handoff || wmb_handoff_if_pop);

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#interface#output.out_static_info.can_accept_if_force_e3_pop
  assign can_accept_if_force_e3_pop =
      rst_n && (!valid_q || drop || release_without_wmb_handoff || wmb_handoff_if_force_e3_pop);

endmodule : e2_e3_reg
