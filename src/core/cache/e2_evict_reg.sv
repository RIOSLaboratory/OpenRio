// One-entry holding register between E2 dirty victim capture and NoC eviction.
module e2_evict_reg (
  input  logic                                  clk,
  input  logic                                  enqueue_fire,
  input  schema_pkg::e2_evict_reg__enqueue_payload_t enqueue_payload,
  input  logic                                  release_fire,
  input  logic                                  rst_n,
  output schema_pkg::evict__payload_t             payload,
  output logic                                  valid,
  output logic                                  occupied
);

  logic valid_q;
  schema_pkg::e2_evict_reg__enqueue_payload_t record_q;

  // doc: docs/Cache/module_spec/json/e2_evict_reg.json#data_structure_and_storage_update#state.valid_q
  // doc: docs/Cache/module_spec/json/e2_evict_reg.json#events#retire
  // A new victim can replace the accepted one at the same edge.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      valid_q <= 1'b0;
    else if (enqueue_fire)
      valid_q <= 1'b1;
    else if (valid_q && release_fire)
      valid_q <= 1'b0;
  end

  // doc: docs/Cache/module_spec/json/e2_evict_reg.json#data_structure_and_storage_update#payload.record_q
  // Reset clears ownership while the line bits retain their last contents.
  always_ff @(posedge clk) begin
    if (rst_n && enqueue_fire)
      record_q <= enqueue_payload;
  end

  // doc: docs/Cache/module_spec/json/e2_evict_reg.json#interface#output.out_static_info.payload
  assign payload = '{pa_line: record_q.pa_line, data: record_q.data};

  // doc: docs/Cache/module_spec/json/e2_evict_reg.json#interface#output.out_static_info.valid
  assign valid = rst_n && valid_q;

  // doc: docs/Cache/module_spec/json/e2_evict_reg.json#interface#output.out_static_info.occupied
  assign occupied = valid_q;

endmodule : e2_evict_reg
