// Combinational NoC writeback boundary for the E2–EVICT register.
module evict (
    input  logic                       valid,
    input  schema_pkg::evict__payload_t payload,
    input  logic                       noc_lsu_evict_ready,
    input  logic                       rst_n,
    output logic                       evict_done_fire,
    output logic                       lsu_noc_evict_vld,
    output logic [params_pkg::LINE_ADDR_W-1:0]              lsu_noc_evict_pa_line,
    output logic [params_pkg::LINE_W-1:0]                   lsu_noc_evict_data,
    output logic                       evict_ready
);
  // doc: docs/Cache/module_spec/json/evict.json#events#evict_done
  assign evict_done_fire = valid && noc_lsu_evict_ready;

  // doc: docs/Cache/module_spec/json/evict.json#interface#output#out_static_info#lsu_noc_evict_vld
  // The upstream register holds its entry across backpressure.
  assign lsu_noc_evict_vld = valid;

  // doc: docs/Cache/module_spec/json/evict.json#interface#output#out_static_info#lsu_noc_evict_pa_line
  assign lsu_noc_evict_pa_line = payload.pa_line;

  // doc: docs/Cache/module_spec/json/evict.json#interface#output#out_static_info#lsu_noc_evict_data
  assign lsu_noc_evict_data = payload.data;

  // doc: docs/Cache/module_spec/json/evict.json#interface#output#out_static_info#evict_ready
  // A NoC transfer releases the old entry and allows E2 to capture a new
  // writeback in the same cycle. An empty register can always accept out of reset.
  assign evict_ready = rst_n && (!valid || evict_done_fire);
endmodule : evict
