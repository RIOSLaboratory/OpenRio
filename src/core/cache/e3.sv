// Captures cacheable read results and coordinates forwarding, completion, and write handoff.
module e3 (
  input  logic                                                 load_accept_fire,
  input  logic                                                 amo_accept_fire,
  input  logic                                                 lr_accept_fire,
  input  logic                                                 fence_accept_fire,
  input  logic                                                 exception_accept_fire,
  input  logic                                                 wmb_accept_fire,
  input  logic                                                 late_merge_release_fire,
  input  schema_pkg::e3__late_merge_release_payload_t            late_merge_release_payload,
  input  logic                                                 valid,
  input  schema_pkg::e3__payload_t                             payload,
  input  logic                                                 e4_ready,
  input  logic                                                 bypass_seen,
  input  logic                                                 forward_snapshot_valid,
  input  schema_pkg::e3__forward_snapshot_t                    forward_snapshot,
  input  logic [params_pkg::N_ISB-1:0]                         older_isb_mask,
  input  logic [7:0]                                           forward_mask,
  input  logic [63:0]                                          forward_data,
  input  logic [63:0]                                          shaped_data,
  input  schema_pkg::e3__amo_result_t                          amo_result,
  input  logic                                                 metadata_needed,
  input  logic                                                 amo_metadata_needed,
  input  logic                                                 amo_result_needed,
  input  logic                                                 write_lookup_valid,
  input  schema_pkg::e3__write_lookup_t                        write_lookup,
  output logic                                                 capture_forward_fire,
  output schema_pkg::e2_e3_reg__capture_forward_payload_t      capture_forward_payload,
  output logic                                                 capture_load_metadata_fire,
  output schema_pkg::lq__capture_load_metadata_payload_t       capture_load_metadata_payload,
  output logic                                                 capture_store_metadata_fire,
  output schema_pkg::isb__capture_store_metadata_payload_t     capture_store_metadata_payload,
  output logic                                                 capture_amo_metadata_fire,
  output schema_pkg::lq__capture_amo_metadata_payload_t        capture_amo_metadata_payload,
  output logic                                                 capture_lr_metadata_fire,
  output schema_pkg::lq__capture_lr_metadata_payload_t         capture_lr_metadata_payload,
  output logic                                                 load_p3_fire,
  output schema_pkg::e3_e4_reg__enqueue_payload_t              load_p3_payload,
  output logic                                                 sc_p3_fire,
  output schema_pkg::isb__sc_p3_payload_t                      sc_p3_payload,
  output logic                                                 store_issue_fire,
  output schema_pkg::isb__store_issue_payload_t                store_issue_payload,
  output logic                                                 store_wmb_handoff_fire,
  output schema_pkg::wmb__publish_refill_write_payload_t       store_wmb_handoff_payload,
  output logic                                                 done_no_forwarding_fire,
  output schema_pkg::lq__done_no_forwarding_payload_t          done_no_forwarding_payload,
  output logic                                                 amo_read_done_fire,
  output schema_pkg::isb__amo_read_done_payload_t              amo_read_done_payload,
  output logic                                                 amo_read_end_fire,
  output schema_pkg::lq__amo_read_end_payload_t                amo_read_end_payload,
  output logic                                                 lr_done_fire,
  output schema_pkg::lq__lr_done_payload_t                     lr_done_payload,
  output logic                                                 read_exception_fire,
  output schema_pkg::lq__read_exception_payload_t              read_exception_payload,
  output logic                                                 write_exception_fire,
  output schema_pkg::isb__write_exception_payload_t            write_exception_payload,
  output logic [1:0]                                           lq_lookup_id,
  output logic [$clog2(params_pkg::ISB_DEPTH)-1:0]             isb_lookup_id,
  output schema_pkg::isb__forward_t                            forward_query,
  output schema_pkg::data_shape__e3_input_t                    shape_input,
  output schema_pkg::amo_op__amo_input_t                       amo_input,
  output logic                                                 wmb_valid,
  output schema_pkg::wmb_allocation_controller__e3_candidate_t wmb_candidate,
  output logic                                                 complete_valid,
  output schema_pkg::completion_controller__e3_candidate_t     complete_candidate,
  output logic                                                 complete_bypass_seen,
  output logic                                                 release_without_wmb_handoff
);

  import schema_pkg::*;

  logic cache_load_hit;
  logic hit;
  logic amo_kind;
  logic lr_kind;
  logic load_io_capture;
  logic load_cache_miss;
  logic amo_cache_miss;
  logic lr_cache_miss;
  logic [3:0] access_bytes;
  logic [7:0] access_mask;
  logic [7:0] forwarded_mask;
  logic kind_exception;
  logic kind_fence;
  logic kind_load;
  logic kind_amo;
  logic kind_lr;
  completion_kind_t completion_kind;

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_forward.fire.where.cache_load_hit
  assign hit = payload.l1d_hit || payload.wmb_hit;

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_forward.fire.where.cache_load_hit
  assign cache_load_hit = valid && !payload.fault && !payload.is_io && hit
      && (payload.kind inside {E2_E3_KIND_LOAD, E2_E3_KIND_REISSUE_LOAD});

  // doc: docs/Cache/module_spec/json/e3.json#events#store_issue
  assign amo_kind = payload.kind inside {E2_E3_KIND_AMO, E2_E3_KIND_REISSUE_AMO};

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_valid.where.kind_lr
  assign lr_kind = payload.kind inside {E2_E3_KIND_LR, E2_E3_KIND_REISSUE_LR};

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.forward_query.where.access_mask
  assign access_bytes = 4'd1 << payload.mem_funct3[1:0];

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.forward_query.where.access_mask
  assign access_mask = (8'hff >> (4'd8 - access_bytes)) << payload.pa[2:0];

  // When a hit holds in E3, its first forwarding result stays paired with its
  // captured base line. Today's ISB state is relevant only before capture.
  // doc: docs/Cache/module_spec/json/e3.json#events#load_p3.fire.where.forwarded_mask
  assign forwarded_mask = (forward_snapshot_valid ? forward_snapshot.mask : forward_mask) & access_mask;

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_forward
  assign capture_forward_fire = cache_load_hit && !forward_snapshot_valid;

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_forward
  assign capture_forward_payload = '{
    data: forward_data,
    mask: forward_mask
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_load_metadata
  assign capture_load_metadata_fire = valid && payload.kind == E2_E3_KIND_LOAD && !payload.fault && metadata_needed;

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_load_metadata
  assign capture_load_metadata_payload = '{
    lq_id: payload.lq_id,
    pa: payload.pa,
    is_io: payload.is_io
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_store_metadata
  assign capture_store_metadata_fire = valid && payload.kind == E2_E3_KIND_STORE && !payload.fault;

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_store_metadata
  assign capture_store_metadata_payload = '{
    isb_id: payload.isb_id,
    pa: payload.pa,
    is_io: payload.is_io
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_amo_metadata
  assign capture_amo_metadata_fire = valid && payload.kind == E2_E3_KIND_AMO && !payload.fault
      && metadata_needed && amo_metadata_needed;

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_amo_metadata
  assign capture_amo_metadata_payload = '{
    lq_id: payload.lq_id,
    isb_id: payload.isb_id,
    pa: payload.pa
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_lr_metadata
  assign capture_lr_metadata_fire = valid && payload.kind == E2_E3_KIND_LR && !payload.fault && metadata_needed;

  // doc: docs/Cache/module_spec/json/e3.json#events#capture_lr_metadata
  assign capture_lr_metadata_payload = '{
    lq_id: payload.lq_id,
    pa: payload.pa
  };

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.release_without_wmb_handoff.where.load_io_capture
  assign load_io_capture = capture_load_metadata_fire && payload.is_io;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.release_without_wmb_handoff.where.load_cache_miss
  assign load_cache_miss = capture_load_metadata_fire && !payload.is_io && !hit;

  // doc: docs/Cache/module_spec/json/e3.json#events#load_p3
  assign load_p3_fire = cache_load_hit && (forwarded_mask != 8'd0) && e4_ready;

  // doc: docs/Cache/module_spec/json/e3.json#events#load_p3
  assign load_p3_payload = '{
    self_tag: payload.self_tag,
    epoch_bit: payload.epoch_bit,
    pa: payload.pa,
    lq_id: payload.lq_id,
    exe_subop: payload.exe_subop,
    mem_funct3: payload.mem_funct3,
    rd_is_fp: payload.rd_is_fp,
    line: payload.base_line,
    forward_data: forward_snapshot_valid ? forward_snapshot.data : forward_data,
    forward_mask: forwarded_mask,
    speculative: payload.speculative
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#sc_p3
  assign sc_p3_fire = valid && payload.kind == E2_E3_KIND_SC && !payload.fault;

  // doc: docs/Cache/module_spec/json/e3.json#events#sc_p3
  assign sc_p3_payload = '{
    isb_id: payload.isb_id,
    pa: payload.pa
  };

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.release_without_wmb_handoff.where.amo_cache_miss
  assign amo_cache_miss = capture_amo_metadata_fire && !hit;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.release_without_wmb_handoff.where.lr_cache_miss
  assign lr_cache_miss = capture_lr_metadata_fire && !hit;

  // Fill the AMO write bytes once. The separate amo_read_done event marks
  // acceptance of the old value on the BE read side.
  // doc: docs/Cache/module_spec/json/e3.json#events#store_issue
  assign store_issue_fire = valid && !payload.fault && amo_kind && hit && amo_result_needed;

  // doc: docs/Cache/module_spec/json/e3.json#events#store_issue
  assign store_issue_payload = '{
    isb_id: payload.isb_id,
    data: amo_result.data,
    mask: amo_result.mask
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#store_wmb_handoff
  // This grant is for a new entry. ISB handles a matching resident line.
  assign store_wmb_handoff_fire = wmb_accept_fire;

  // doc: docs/Cache/module_spec/json/e3.json#events#store_wmb_handoff
  assign store_wmb_handoff_payload = '{
    isb_id: payload.isb_id,
    pa: payload.pa,
    base_line: payload.base_line,
    data: write_lookup.data,
    mask: write_lookup.mask
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#done_no_forwarding
  assign done_no_forwarding_fire = load_accept_fire;

  // doc: docs/Cache/module_spec/json/e3.json#events#done_no_forwarding
  assign done_no_forwarding_payload = '{
    lq_id: payload.lq_id
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#amo_read_done
  assign amo_read_done_fire = amo_accept_fire;

  // doc: docs/Cache/module_spec/json/e3.json#events#amo_read_done
  assign amo_read_done_payload = '{
    isb_id: payload.isb_id
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#amo_read_end
  assign amo_read_end_fire = amo_accept_fire;

  // doc: docs/Cache/module_spec/json/e3.json#events#amo_read_end
  assign amo_read_end_payload = '{
    lq_id: payload.lq_id
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#lr_done
  assign lr_done_fire = lr_accept_fire;

  // doc: docs/Cache/module_spec/json/e3.json#events#lr_done
  assign lr_done_payload = '{
    lq_id: payload.lq_id
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#read_exception
  assign read_exception_fire = exception_accept_fire && payload.lq_allocated;

  // doc: docs/Cache/module_spec/json/e3.json#events#read_exception
  assign read_exception_payload = '{
    lq_id: payload.lq_id
  };

  // doc: docs/Cache/module_spec/json/e3.json#events#write_exception
  assign write_exception_fire = exception_accept_fire && payload.isb_allocated;

  // doc: docs/Cache/module_spec/json/e3.json#events#write_exception
  assign write_exception_payload = '{
    isb_id: payload.isb_id
  };

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.lq_lookup_id
  assign lq_lookup_id = payload.lq_id;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.isb_lookup_id
  assign isb_lookup_id = payload.isb_id;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.forward_query
  assign forward_query = '{
    pa: payload.pa,
    older_isb_mask: older_isb_mask,
    mask: access_mask,
    prefilter_mask: payload.prefilter_mask
  };

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.shape_input
  assign shape_input = '{
    pa: payload.pa,
    line: payload.base_line,
    mem_funct3: payload.mem_funct3,
    rd_is_fp: payload.rd_is_fp
  };

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.amo_input
  assign amo_input = '{
    pa: payload.pa,
    line: payload.base_line,
    exe_subop: payload.exe_subop,
    rs2_data: payload.rs2_data,
    mem_funct3: payload.mem_funct3
  };

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.wmb_valid
  // A refill published during E2 lookup can provide a WMB-only base line.
  // Either captured basis makes a matching ISB write eligible for handoff.
  assign wmb_valid = valid && (payload.kind inside {E2_E3_KIND_ISSUED_STORE, E2_E3_KIND_ISSUED_SC})
      && (payload.l1d_hit || payload.wmb_hit) && write_lookup_valid
      && write_lookup.isb_id == payload.isb_id && write_lookup.pa == payload.pa;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.wmb_candidate
  assign wmb_candidate = '{
    pa: payload.pa
  };

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_valid.where.kind_exception
  assign kind_exception = payload.fault;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_valid.where.kind_fence
  assign kind_fence = !payload.fault && payload.kind == E2_E3_KIND_FENCE;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_valid.where.kind_load
  assign kind_load = cache_load_hit && forwarded_mask == 8'd0;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_valid.where.kind_amo
  assign kind_amo = !payload.fault && amo_kind && hit;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_valid.where.kind_lr
  assign kind_lr = !payload.fault && lr_kind && hit;

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_valid
  assign complete_valid = valid && (kind_exception || kind_fence || kind_load || kind_amo || kind_lr);

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_candidate
  assign completion_kind = kind_exception ? COMPLETION_KIND_EXCEPTION
      : (kind_fence ? COMPLETION_KIND_FENCE
         : (kind_amo ? COMPLETION_KIND_AMO : (kind_lr ? COMPLETION_KIND_LR : COMPLETION_KIND_LOAD)));

  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_candidate
  assign complete_candidate = '{
    kind: completion_kind,
    self_tag: payload.self_tag,
    epoch_bit: payload.epoch_bit,
    data: (kind_load || kind_amo || kind_lr) ? shaped_data : 64'd0,
    cause: payload.fault_cause,
    va: payload.va
  };

  // doc: docs/Cache/module_spec/json/e3.json#interface#input.in_static_info.bypass_seen
  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.complete_bypass_seen
  // E2–E3 records when this result is sent on BE bypass. The completion
  // controller uses this flag for bypass eligibility. The held result's
  // completion-valid signal continues to determine writeback eligibility.
  assign complete_bypass_seen = bypass_seen;

  // ISB's accepted merge releases the held write through its slot and
  // byte PA. The ordinary readiness alternatives use this notification
  // independently of the grant for a new WMB entry.
  // doc: docs/Cache/module_spec/json/e3.json#interface#output.out_static_info.release_without_wmb_handoff
  assign release_without_wmb_handoff = load_io_capture || load_cache_miss
      || done_no_forwarding_fire || load_p3_fire || capture_store_metadata_fire || sc_p3_fire
      || amo_cache_miss || amo_read_end_fire || lr_cache_miss || lr_done_fire
      || exception_accept_fire || fence_accept_fire
      || (late_merge_release_fire && late_merge_release_payload.isb_id == payload.isb_id
          && late_merge_release_payload.pa == payload.pa);

endmodule : e3
