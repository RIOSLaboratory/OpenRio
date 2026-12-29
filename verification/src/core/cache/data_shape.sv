// Formats the independent E3 and E4 read results for the BE writeback paths.
module data_shape (
  input  schema_pkg::data_shape__e3_input_t e3_input,
  input  schema_pkg::data_shape__e4_input_t e4_input,
  output logic [63:0]                      e3_result,
  output logic [63:0]                      e4_result
);

  localparam int LINE_BYTES = params_pkg::LINE_W / 8;
  localparam int BYTE_OFFSET_W = $clog2(LINE_BYTES);
  localparam int RESULT_W = $bits(e3_result);
  localparam int WIDTH_BITS = $clog2(RESULT_W + 1);

  logic [1:0][RESULT_W-1:0] shaped_data;

  for (genvar path = 0; path < 2; path++) begin : gen_shape
    logic [params_pkg::LINE_W-1:0] line;
    logic [BYTE_OFFSET_W-1:0] byte_offset;
    logic [2:0] mem_funct3;
    logic rd_is_fp;

    logic [WIDTH_BITS-1:0] access_width;
    logic [WIDTH_BITS-1:0] target_width;
    logic [$clog2(RESULT_W)-1:0] sign_index;
    logic [RESULT_W-1:0] value_mask;
    logic [RESULT_W-1:0] target_mask;
    logic [RESULT_W-1:0] raw_value;
    logic extend_ones;

    // doc: docs/Cache/module_spec/json/data_shape.json#interface#output.out_static_info.e3_result
    // doc: docs/Cache/module_spec/json/data_shape.json#interface#output.out_static_info.e4_result
    // Both source stages use the same bit extraction and extension rules.
    always_comb begin
      if (path == 0) begin
        line = e3_input.line;
        byte_offset = BYTE_OFFSET_W'(e3_input.pa % 56'(LINE_BYTES));
        mem_funct3 = e3_input.mem_funct3;
        rd_is_fp = e3_input.rd_is_fp;
      end else begin
        line = e4_input.line;
        byte_offset = BYTE_OFFSET_W'(e4_input.pa % 56'(LINE_BYTES));
        mem_funct3 = e4_input.mem_funct3;
        rd_is_fp = e4_input.rd_is_fp;
      end

      access_width = WIDTH_BITS'(8) << mem_funct3[1:0];
      target_width = rd_is_fp ? WIDTH_BITS'(params_pkg::FLEN) : WIDTH_BITS'(params_pkg::XLEN);
      sign_index = $clog2(RESULT_W)'(access_width - WIDTH_BITS'(1));
      value_mask = {RESULT_W{1'b1}} >> (WIDTH_BITS'(RESULT_W) - access_width);
      target_mask = {RESULT_W{1'b1}} >> (WIDTH_BITS'(RESULT_W) - target_width);
      raw_value = RESULT_W'(line >> {byte_offset, 3'b000}) & value_mask;

      // Fill to FLEN for NaN-boxing or to XLEN for integer sign extension.
      // The access mask leaves no extension bits for a full-width result.
      extend_ones = rd_is_fp || (!mem_funct3[2] && raw_value[sign_index]);
      shaped_data[path] = (raw_value | (extend_ones ? ~value_mask : '0)) & target_mask;
    end
  end

  // doc: docs/Cache/module_spec/json/data_shape.json#interface#output.out_static_info.e3_result
  assign e3_result = shaped_data[0];

  // doc: docs/Cache/module_spec/json/data_shape.json#interface#output.out_static_info.e4_result
  assign e4_result = shaped_data[1];

endmodule : data_shape
