// Arbitrates E1–E2 capacity, L1D access, and first-issue queue allocation.
module e1 (
  input  logic                                       global_flush_fire,
  input  schema_pkg::be_lsu_issue_pld_t              be_lsu_issue_pld,
  input  logic                                       rst_n,
  input  logic                                       be_lsu_issue_valid,
  input  logic                                       e1_e2_ready_if_no_pop,
  input  logic                                       e1_e2_ready_if_pop,
  input  logic                                       e1_e2_ready_if_force_e3_pop,
  input  logic                                       e3_grant_if_force_e3_pop,
  input  logic                                       lq_empty,
  input  logic                                       fault_valid,
  input  logic                                       lq_slot_available,
  input  logic                                       isb_slot_available,
  input  logic                                       isb_empty,
  input  logic                                       atomic_busy,
  input  logic                                       l1d_normal,
  input  logic                                       lq_reissue_valid,
  input  logic                                       wmb_head_valid,
  input  logic                                       isb_candidate_valid,
  input  logic                                       fence_ready,
  input  logic [63:0]                                va,
  input  logic [4:0]                                 fault_cause,
  input  logic [1:0]                                 lq_tail_id,
  input  logic [1:0]                                 isb_tail_id,
  input  logic [2:0]                                 mshr_available_count,
  input  schema_pkg::e1__lq_reissue_t                lq_reissue,
  input  schema_pkg::e1__isb_candidate_t             isb_candidate,
  output logic                                       lq_reissue_grant_fire,
  output logic                                       misaligned_fire,
  output logic                                       load_p1_fire,
  output schema_pkg::lq__load_p1_payload_t           load_p1_payload,
  output logic                                       store_p1_fire,
  output schema_pkg::isb__store_p1_payload_t         store_p1_payload,
  output logic                                       amo_p1_fire,
  output schema_pkg::lq__amo_p1_payload_t            amo_p1_payload,
  output logic                                       lr_p1_fire,
  output schema_pkg::lq__load_p1_payload_t           lr_p1_payload,
  output logic                                       sc_p1_fire,
  output schema_pkg::isb__store_p1_payload_t         sc_p1_payload,
  output logic                                       fence_p1_fire,
  output logic                                       wmb_write_grant_fire,
  output logic                                       isb_read_grant_fire,
  output logic                                       read_access_fire,
  output schema_pkg::l1d_sram__read_access_payload_t read_access_payload,
  output logic                                       lsu_be_issue_ready,
  output schema_pkg::e1_e2_reg__enqueue_payload_t    be_payload,
  output schema_pkg::e1_e2_reg__enqueue_payload_t    lq_replay_payload,
  output schema_pkg::e1_e2_reg__enqueue_payload_t    isb_replay_payload,
  output logic                                       select_force_e3_pop
);

  import schema_pkg::*;

  logic [7:0] request_class;
  logic fence_request;
  logic read_space;
  logic read_access_available;
  logic aligned_memory_allowed;
  logic be_issue;
  e1_e2_kind_t be_kind;

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.lsu_be_issue_ready
  assign request_class = be_lsu_issue_pld.req_property;

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.lsu_be_issue_ready
  assign fence_request = |request_class[2:0];

  // doc: docs/Cache/module_spec/json/e1.json#events#lq_reissue_grant.fire.where.read_space
  // The supplied free-slot count already includes any same-cycle MSHR retire.
  assign read_space = mshr_available_count >= 3'(params_pkg::MIN_READ_MSHR_SLOTS);

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.lsu_be_issue_ready.where.read_access_available
  assign read_access_available = l1d_normal && read_space;

  // doc: docs/Cache/module_spec/json/e1.json#events#lq_reissue_grant
  assign lq_reissue_grant_fire =
      rst_n && e1_e2_ready_if_no_pop && l1d_normal && lq_reissue_valid && read_space;

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.lsu_be_issue_ready
  assign aligned_memory_allowed = !fault_valid
      && ((request_class[7] && lq_slot_available && read_access_available)
          || (request_class[6] && isb_slot_available)
          || (request_class[5] && isb_empty && isb_slot_available && lq_slot_available
              && read_access_available)
          || (request_class[4] && isb_empty && lq_slot_available && read_access_available)
          || (request_class[3] && isb_empty && isb_slot_available));

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.lsu_be_issue_ready
  // LQ replay is older than new BE issue. Misaligned operations enter without
  // allocating either queue or L1D access. Atomic admission still checks ISB.
  assign lsu_be_issue_ready = rst_n && e1_e2_ready_if_no_pop && !global_flush_fire
      && !atomic_busy && ((request_class[5:3] == 3'd0) || isb_empty) && !lq_reissue_grant_fire
      && ((!fence_request && fault_valid) || aligned_memory_allowed
          || (fence_request && fence_ready && lq_empty && l1d_normal));

  // doc: docs/Cache/module_spec/json/e1.json#events#wmb_write_grant.fire.where.be_issue
  assign be_issue = be_lsu_issue_valid && lsu_be_issue_ready;

  // doc: docs/Cache/module_spec/json/e1.json#events#misaligned
  assign misaligned_fire = be_issue && !fence_request && fault_valid;

  // doc: docs/Cache/module_spec/json/e1.json#events#load_p1
  assign load_p1_fire = be_issue && !fault_valid && request_class[7];

  // doc: docs/Cache/module_spec/json/e1.json#events#load_p1
  assign load_p1_payload = '{
    lq_id: lq_tail_id,
    va: va,
    self_tag: be_lsu_issue_pld.self_tag,
    epoch_bit: be_lsu_issue_pld.epoch_bit,
    req_property: be_lsu_issue_pld.req_property,
    mem_funct3: be_lsu_issue_pld.mem_funct3,
    exe_subop: be_lsu_issue_pld.exe_subop,
    rd_is_fp: be_lsu_issue_pld.rd_is_fp
  };

  // doc: docs/Cache/module_spec/json/e1.json#events#store_p1
  assign store_p1_fire = be_issue && !fault_valid && request_class[6];

  // doc: docs/Cache/module_spec/json/e1.json#events#store_p1
  assign store_p1_payload = '{
    isb_id: isb_tail_id,
    va: va,
    self_tag: be_lsu_issue_pld.self_tag,
    epoch_bit: be_lsu_issue_pld.epoch_bit,
    req_property: be_lsu_issue_pld.req_property,
    mem_funct3: be_lsu_issue_pld.mem_funct3,
    rs2_data: be_lsu_issue_pld.rs2_data,
    st_br_resolve: be_lsu_issue_pld.st_br_resolve
  };

  // doc: docs/Cache/module_spec/json/e1.json#events#amo_p1
  assign amo_p1_fire = be_issue && !fault_valid && request_class[5];

  // doc: docs/Cache/module_spec/json/e1.json#events#amo_p1
  assign amo_p1_payload = '{
    lq_id: lq_tail_id,
    va: va,
    self_tag: be_lsu_issue_pld.self_tag,
    epoch_bit: be_lsu_issue_pld.epoch_bit,
    req_property: be_lsu_issue_pld.req_property,
    mem_funct3: be_lsu_issue_pld.mem_funct3,
    exe_subop: be_lsu_issue_pld.exe_subop,
    rd_is_fp: be_lsu_issue_pld.rd_is_fp,
    isb_id: isb_tail_id,
    rs2_data: be_lsu_issue_pld.rs2_data,
    st_br_resolve: be_lsu_issue_pld.st_br_resolve
  };

  // doc: docs/Cache/module_spec/json/e1.json#events#lr_p1
  assign lr_p1_fire = be_issue && !fault_valid && request_class[4];

  // doc: docs/Cache/module_spec/json/e1.json#events#lr_p1
  assign lr_p1_payload = load_p1_payload;

  // doc: docs/Cache/module_spec/json/e1.json#events#sc_p1
  assign sc_p1_fire = be_issue && !fault_valid && request_class[3];

  // doc: docs/Cache/module_spec/json/e1.json#events#sc_p1
  assign sc_p1_payload = store_p1_payload;

  // doc: docs/Cache/module_spec/json/e1.json#events#fence_p1
  assign fence_p1_fire = be_issue && fence_request;

  // doc: docs/Cache/module_spec/json/e1.json#events#wmb_write_grant
  // Try the normal WMB plan first. The forced E3 handoff qualifies only
  // when that handoff and the E1–E2 release are both feasible together.
  assign wmb_write_grant_fire = rst_n && l1d_normal && wmb_head_valid
      && !lq_reissue_grant_fire && !be_issue
      && (e1_e2_ready_if_pop || (e1_e2_ready_if_force_e3_pop && e3_grant_if_force_e3_pop));

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.select_force_e3_pop
  assign select_force_e3_pop =
      wmb_write_grant_fire && !e1_e2_ready_if_pop && e1_e2_ready_if_force_e3_pop;

  // doc: docs/Cache/module_spec/json/e1.json#events#isb_read_grant
  assign isb_read_grant_fire = rst_n && e1_e2_ready_if_no_pop && l1d_normal
      && isb_candidate_valid && read_space && !lq_reissue_grant_fire && !be_issue
      && !wmb_write_grant_fire;

  // doc: docs/Cache/module_spec/json/e1.json#events#read_access
  assign read_access_fire =
      lq_reissue_grant_fire || load_p1_fire || amo_p1_fire || lr_p1_fire || isb_read_grant_fire;

  // doc: docs/Cache/module_spec/json/e1.json#events#read_access
  // First issue indexes L1D with VA. A replay or an old ISB write has its PA.
  assign read_access_payload = '{address: lq_reissue_grant_fire ? {8'd0, lq_reissue.pa}
      : (isb_read_grant_fire ? {8'd0, isb_candidate.pa} : va)};

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.be_payload
  always_comb begin
    if (misaligned_fire)
      be_kind = E1_E2_KIND_FIRST_FAULT;
    else if (request_class[7])
      be_kind = E1_E2_KIND_LOAD;
    else if (request_class[6])
      be_kind = E1_E2_KIND_STORE;
    else if (request_class[5])
      be_kind = E1_E2_KIND_AMO;
    else if (request_class[4])
      be_kind = E1_E2_KIND_LR;
    else if (request_class[3])
      be_kind = E1_E2_KIND_SC;
    else
      be_kind = E1_E2_KIND_FENCE;
  end

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.be_payload
  assign be_payload = '{
    kind: be_kind,
    self_tag: be_lsu_issue_pld.self_tag,
    epoch_bit: be_lsu_issue_pld.epoch_bit,
    va: va,
    pa: 56'd0,
    lq_id: (load_p1_fire || amo_p1_fire || lr_p1_fire) ? lq_tail_id : 2'd0,
    isb_id: (store_p1_fire || amo_p1_fire || sc_p1_fire) ? isb_tail_id : 2'd0,
    req_property: be_lsu_issue_pld.req_property,
    exe_subop: be_lsu_issue_pld.exe_subop,
    mem_funct3: be_lsu_issue_pld.mem_funct3,
    rd_is_fp: be_lsu_issue_pld.rd_is_fp,
    rs2_data: be_lsu_issue_pld.rs2_data,
    st_br_resolve: be_lsu_issue_pld.st_br_resolve,
    lq_allocated: load_p1_fire || amo_p1_fire || lr_p1_fire,
    isb_allocated: store_p1_fire || amo_p1_fire || sc_p1_fire,
    speculative: !(request_class[5] || request_class[3] || (request_class[6] && be_lsu_issue_pld.st_br_resolve)),
    fault_cause: misaligned_fire ? fault_cause : 5'd0,
    line: 512'd0,
    dirty: 1'b0
  };

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.lq_replay_payload
  assign lq_replay_payload = '{
    kind: lq_reissue.req_property[7] ? E1_E2_KIND_REISSUE_LOAD
        : (lq_reissue.req_property[5] ? E1_E2_KIND_REISSUE_AMO : E1_E2_KIND_REISSUE_LR),
    self_tag: lq_reissue.self_tag,
    epoch_bit: lq_reissue.epoch_bit,
    va: lq_reissue.va,
    pa: lq_reissue.pa,
    lq_id: lq_reissue.lq_id,
    isb_id: lq_reissue.isb_id,
    req_property: lq_reissue.req_property,
    exe_subop: lq_reissue.exe_subop,
    mem_funct3: lq_reissue.mem_funct3,
    rd_is_fp: lq_reissue.rd_is_fp,
    rs2_data: lq_reissue.rs2_data,
    st_br_resolve: 1'b0,
    lq_allocated: 1'b1,
    isb_allocated: lq_reissue.req_property[5],
    speculative: lq_reissue.speculative,
    fault_cause: 5'd0,
    line: 512'd0,
    dirty: 1'b0
  };

  // doc: docs/Cache/module_spec/json/e1.json#interface#output.out_static_info.isb_replay_payload
  assign isb_replay_payload = '{
    kind: isb_candidate.req_property[3] ? E1_E2_KIND_ISSUED_SC : E1_E2_KIND_ISSUED_STORE,
    self_tag: isb_candidate.self_tag,
    epoch_bit: isb_candidate.epoch_bit,
    va: 64'd0,
    pa: isb_candidate.pa,
    lq_id: 2'd0,
    isb_id: isb_candidate.isb_id,
    req_property: isb_candidate.req_property,
    exe_subop: 24'd0,
    mem_funct3: 3'd0,
    rd_is_fp: 1'b0,
    rs2_data: 64'd0,
    st_br_resolve: 1'b0,
    lq_allocated: 1'b0,
    isb_allocated: 1'b1,
    speculative: 1'b0,
    fault_cause: 5'd0,
    line: 512'd0,
    dirty: 1'b0
  };

endmodule : e1
