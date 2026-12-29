// Single-set port for the four complete L1D data ways.
module data_ram (
    input  logic                                clk,
    input  logic                                write_line_fire,
    input  schema_pkg::data_ram__write_line_payload_t write_line_payload,
    input  logic [$clog2(params_pkg::SET_COUNT)-1:0]        port_set,
    output logic [params_pkg::WAY_COUNT-1:0][params_pkg::LINE_BYTES * 8-1:0] read_lines
);
  import params_pkg::LINE_W, params_pkg::SET_COUNT, params_pkg::WAY_COUNT;

  logic [WAY_COUNT-1:0][LINE_W-1:0] line_q [0:SET_COUNT-1];

  // doc: docs/Cache/module_spec/json/data_ram.json#data_structure_and_storage_update#payload#line_q
  // Shared set address and one selected way update. The RAM keeps its
  // previous data until the write edge, including every byte of unselected ways.
  always_ff @(posedge clk) begin
    if (write_line_fire) begin
      line_q[port_set][write_line_payload.way] <= write_line_payload.data;
    end
  end

  // doc: docs/Cache/module_spec/json/data_ram.json#interface#output#out_static_info#read_lines
  // Way index j selects read_lines[j]. The least-significant byte of each
  // packed line is the lowest-addressed byte, with no lane reordering here.
  assign read_lines = line_q[port_set];
endmodule : data_ram
