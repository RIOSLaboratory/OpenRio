// Merges ISB forwarding with the captured base line and presents the completed load.
module e4 (
  input  logic                                             read_accept_fire,
  input  logic                                             valid,
  input  schema_pkg::e4__payload_t                         payload,
  input  logic                                             bypass_seen,
  input  logic [511:0]                                     merged_line,
  input  logic [63:0]                                      shaped_data,
  output logic                                             done_with_forwarding_fire,
  output schema_pkg::lq__done_with_forwarding_payload_t    done_with_forwarding_payload,
  output schema_pkg::ld_data_merge__merge_input_t          merge_input,
  output schema_pkg::data_shape__e4_input_t                shape_input,
  output logic                                             complete_valid,
  output schema_pkg::completion_controller__e4_candidate_t complete_candidate,
  output logic                                             complete_bypass_seen
);

  // doc: docs/Cache/module_spec/json/e4.json#interface#output.out_static_info.merge_input
  assign merge_input = '{
    pa: payload.pa,
    line: payload.line,
    forward_data: payload.forward_data,
    forward_mask: payload.forward_mask
  };

  // doc: docs/Cache/module_spec/json/e4.json#interface#output.out_static_info.shape_input
  // Shaping sees the merged line. Its operation and address remain those of
  // the held E3–E4 record while BE applies backpressure.
  assign shape_input = '{
    pa: payload.pa,
    line: merged_line,
    mem_funct3: payload.mem_funct3,
    rd_is_fp: payload.rd_is_fp
  };

  // doc: docs/Cache/module_spec/json/e4.json#interface#output.out_static_info.complete_valid
  assign complete_valid = valid;

  // doc: docs/Cache/module_spec/json/e4.json#interface#output.out_static_info.complete_candidate
  assign complete_candidate = '{
    self_tag: payload.self_tag,
    epoch_bit: payload.epoch_bit,
    data: shaped_data
  };

  // doc: docs/Cache/module_spec/json/e4.json#interface#output.out_static_info.complete_bypass_seen
  // Forward whether this result has already reached BE on the bypass port.
  assign complete_bypass_seen = bypass_seen;

  // doc: docs/Cache/module_spec/json/e4.json#events#done_with_forwarding
  // Only acceptance of writeback and ROB done consumes the forwarded load.
  assign done_with_forwarding_fire = read_accept_fire;

  // doc: docs/Cache/module_spec/json/e4.json#events#done_with_forwarding
  assign done_with_forwarding_payload = '{lq_id: payload.lq_id};

endmodule : e4
