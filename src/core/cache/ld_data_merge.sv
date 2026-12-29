// Overlay forwarded ISB bytes on the base cache line captured by E3.
module ld_data_merge (
  input  schema_pkg::ld_data_merge__merge_input_t merge_input,
  output logic [params_pkg::LINE_W-1:0]           merged_line
);

  localparam int LINE_BYTES = params_pkg::LINE_W / 8;
  localparam int REGION_BYTES = 8;
  localparam int REGION_COUNT = (LINE_BYTES + REGION_BYTES - 1) / REGION_BYTES;
  localparam int REGION_INDEX_W = (REGION_COUNT > 1) ? $clog2(REGION_COUNT) : 1;

  logic [REGION_INDEX_W-1:0] selected_region;

  // doc: docs/Cache/module_spec/json/ld_data_merge.json#interface#output.out_static_info.merged_line.where.region_base
  // Convert the byte address to its aligned 64-bit region within the line.
  assign selected_region =
      REGION_INDEX_W'((merge_input.pa % 56'(LINE_BYTES)) / 56'(REGION_BYTES));

  for (genvar byte_index = 0; byte_index < LINE_BYTES; byte_index++) begin : gen_byte
    localparam int REGION = byte_index / REGION_BYTES;
    localparam int LANE = byte_index % REGION_BYTES;

    // doc: docs/Cache/module_spec/json/ld_data_merge.json#interface#output.out_static_info.merged_line
    // Only masked bytes in the selected region overwrite the base line.
    assign merged_line[8 * byte_index +: 8] =
        (selected_region == REGION_INDEX_W'(REGION) && merge_input.forward_mask[LANE])
        ? merge_input.forward_data[8 * LANE +: 8]
        : merge_input.line[8 * byte_index +: 8];
  end

endmodule : ld_data_merge
