// Single-set port for L1D tag, validity, and dirty metadata.
module tag_ram (
    input  logic                               clk,
    input  logic                               write_meta_fire,
    input  schema_pkg::tag_ram__write_meta_payload_t write_meta_payload,
    input  logic [$clog2(params_pkg::SET_COUNT)-1:0]        port_set,
    input  logic                               rst_n,
    output schema_pkg::l1d_control__read_meta_t read_meta
);
  import params_pkg::SET_COUNT, params_pkg::WAY_COUNT;

  // doc: docs/Cache/module_spec/json/tag_ram.json#data_structure_and_storage_update#payload#meta_q
  localparam int unsigned TAG_W = 56 - 6 - $clog2(SET_COUNT);

  logic [WAY_COUNT-1:0][TAG_W-1:0] tag_q [0:SET_COUNT-1];
  logic [WAY_COUNT-1:0] dirty_q [0:SET_COUNT-1];
  logic [SET_COUNT-1:0][WAY_COUNT-1:0] valid_q;
  logic write_metadata;

  // doc: docs/Cache/module_spec/json/tag_ram.json#data_structure_and_storage_update#payload#meta_q
  assign write_metadata = rst_n && write_meta_fire;

  // doc: docs/Cache/module_spec/json/tag_ram.json#data_structure_and_storage_update#payload#meta_q
  // Reset invalidates all ways immediately. It leaves the data-bearing
  // portions of each invalidated record available for a later overwrite.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_q <= '0;
    end else if (write_meta_fire) begin
      valid_q[port_set][write_meta_payload.way] <= write_meta_payload.valid;
    end
  end

  // doc: docs/Cache/module_spec/json/tag_ram.json#data_structure_and_storage_update#payload#meta_q
  // Reset blocks writes to tag and dirty. The clocked write uses the shared
  // set address and the same selected way as the validity update.
  always_ff @(posedge clk) begin
    if (write_metadata) begin
      tag_q[port_set][write_meta_payload.way] <= write_meta_payload.tag;
      dirty_q[port_set][write_meta_payload.way] <= write_meta_payload.dirty;
    end
  end

  for (genvar way = 0; way < WAY_COUNT; way++) begin : gen_read_way
    // doc: docs/Cache/module_spec/json/tag_ram.json#interface#output#out_static_info#read_meta
    assign read_meta[way] = '{
        tag: tag_q[port_set][way],
        valid: valid_q[port_set][way],
        dirty: dirty_q[port_set][way]
    };
  end
endmodule : tag_ram
