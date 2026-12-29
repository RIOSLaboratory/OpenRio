module dpb (
    // doc: docs/Cache/Cache_Interface.md#5-or_core_top
    input  logic                                     clk,

    // doc: docs/Cache/module_spec/json/dpb.json#interface#input
    input  logic                                     refill_read_p2_fire,
    input  schema_pkg::dpb__refill_read_p2_payload_t refill_read_p2_payload,
    input  logic                                     refill_write_p2_fire,
    input  schema_pkg::dpb__refill_read_p2_payload_t refill_write_p2_payload,
    input  logic [$clog2(params_pkg::DPB_DEPTH)-1:0] head_id,

    // doc: docs/Cache/module_spec/json/dpb.json#interface#output
    output logic [params_pkg::LINE_W-1:0]            head_line
);
  localparam int unsigned NUM_SLOTS = params_pkg::DPB_DEPTH;
  localparam int unsigned LINE_W = params_pkg::LINE_W;

  logic [LINE_W-1:0] line_q [0:NUM_SLOTS-1];

  // The MSHR owns slot lifetime. DPB retains the stored line across reset,
  // flush, and reclaim, and samples only the physical slots named by a response.
  // A shared response can update several slots on the same edge.
  // doc: docs/Cache/module_spec/json/dpb.json#data_structure_and_storage_update#payload#line_q
  always_ff @(posedge clk) begin
    for (int slot = 0; slot < NUM_SLOTS; slot++) begin
      if (refill_read_p2_fire && refill_read_p2_payload.slots[slot])
        line_q[slot] <= refill_read_p2_payload.data;
      else if (refill_write_p2_fire && refill_write_p2_payload.slots[slot])
        line_q[slot] <= refill_write_p2_payload.data;
    end
  end

  // doc: docs/Cache/module_spec/json/dpb.json#interface#output#out_static_info#head_line
  assign head_line = line_q[head_id];
endmodule : dpb
