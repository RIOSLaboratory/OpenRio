// L1D single-port datapath with captured access address and install way.
module l1d_sram (
    input  logic                                             clk,
    input  logic                                             read_access_fire,
    input  schema_pkg::l1d_sram__read_access_payload_t       read_access_payload,
    input  logic                                             cache_write_p1_fire,
    input  schema_pkg::l1d_sram__cache_write_p1_payload_t    cache_write_p1_payload,
    input  logic                                             cache_write_p2_fire,
    input  logic                                             cache_write_done_fire,
    input  logic                                             reserve_lr_fire,
    input  schema_pkg::l1d_sram__reserve_lr_payload_t        reserve_lr_payload,
    input  logic                                             read_hit_commit_fire,
    input  logic                                             fence_next_line_fire,
    input  logic                                             cancel_fence_fire,
    input  logic                                             fence_p2_fire,
    input  logic                                             fence_evict_dirty_fire,
    input  logic                                             fence_p3_fire,
    input  logic                                             global_flush_fire,
    input  logic                                             clear_reservation_fire,
    input  logic                                             sc_failed_fire,
    input  logic                                             rst_n,
    input  logic [params_pkg::PA_BITS-1:0]                  lookup_pa,
    input  logic [params_pkg::PA_BITS-1:0]                  reservation_check_pa,
    input  schema_pkg::l1d_sram__write_payload_t             write_payload,
    output logic                                             lookup_hit,
    output logic [511:0]                                     lookup_data,
    output logic                                             victim_valid,
    output schema_pkg::e2__victim_t                          victim,
    output logic                                             sweep_position_valid,
    output logic                                             sweep_dirty,
    output logic                                             sweep_complete,
    output logic                                             sweep_active,
    output logic                                             write_lookup_valid,
    output logic                                             write_ready,
    output logic                                             normal,
    output logic                                             write_in_progress,
    output schema_pkg::e2__sweep_line_t                      sweep_line,
    output logic                                             reservation_match
);
  import params_pkg::PA_BITS, params_pkg::LINE_BYTES, params_pkg::SET_COUNT, params_pkg::WAY_COUNT;

  logic [63:0] address_q;
  logic [$clog2(WAY_COUNT)-1:0] write_way_q;

  logic [$clog2(SET_COUNT)-1:0] ram_set;
  logic [$clog2(WAY_COUNT)-1:0] selected_way;
  logic [WAY_COUNT-1:0][LINE_BYTES*8-1:0] read_lines;
  schema_pkg::l1d_control__read_meta_t read_meta;
  logic write_line_fire;
  schema_pkg::data_ram__write_line_payload_t write_line_payload;
  logic write_meta_fire;
  schema_pkg::tag_ram__write_meta_payload_t write_meta_payload;

  // doc: docs/Cache/module_spec/json/l1d_sram.json#data_structure_and_storage_update#header#address_q
  // The prior accepted address holds through stalls. Write lookup starts
  // from the WMB physical byte address, while reads keep their supplied
  // virtual or physical address and use its low set bits.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      address_q <= '0;
    end else if (cache_write_p1_fire) begin
      address_q <= {{(64-PA_BITS){1'b0}}, cache_write_p1_payload.pa};
    end else if (read_access_fire) begin
      address_q <= read_access_payload.address;
    end
  end

  // doc: docs/Cache/module_spec/json/l1d_sram.json#data_structure_and_storage_update#header#write_way_q
  // The lookup uses the old RAM contents. Repeated blocked lookup cycles
  // observe the same selected way, and the install uses the captured way.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      write_way_q <= '0;
    end else if (write_lookup_valid) begin
      write_way_q <= selected_way;
    end
  end

  // doc: docs/Cache/module_spec/json/l1d_sram.json#submodule_and_connections#connections#l1d_control
  l1d_control u_l1d_control (
      .clk,
      .cache_write_p1_fire,
      .cache_write_p1_payload,
      .cache_write_p2_fire,
      .cache_write_done_fire,
      .reserve_lr_fire,
      .reserve_lr_payload,
      .read_hit_commit_fire,
      .fence_next_line_fire,
      .cancel_fence_fire,
      .fence_p2_fire,
      .fence_evict_dirty_fire,
      .fence_p3_fire,
      .global_flush_fire,
      .clear_reservation_fire,
      .sc_failed_fire,
      .rst_n,
      .lookup_pa,
      .reservation_check_pa,
      .write_payload,
      .access_pa(address_q[PA_BITS-1:0]),
      .write_way(write_way_q),
      .read_lines,
      .read_meta,
      .write_line_fire,
      .write_line_payload,
      .write_meta_fire,
      .write_meta_payload,
      .lookup_hit,
      .lookup_data,
      .port_set(ram_set),
      .selected_way,
      .victim_valid,
      .victim,
      .sweep_position_valid,
      .sweep_dirty,
      .sweep_complete,
      .sweep_active,
      .write_lookup_valid,
      .write_ready,
      .normal,
      .write_in_progress,
      .sweep_line,
      .reservation_match
  );

  // doc: docs/Cache/module_spec/json/l1d_sram.json#submodule_and_connections#connections#data_ram
  // Both memories see the same set in each cycle, including during a sweep.
  data_ram u_data_ram (
      .clk,
      .write_line_fire,
      .write_line_payload,
      .port_set(ram_set),
      .read_lines
  );

  // doc: docs/Cache/module_spec/json/l1d_sram.json#submodule_and_connections#connections#tag_ram
  tag_ram u_tag_ram (
      .clk,
      .write_meta_fire,
      .write_meta_payload,
      .port_set(ram_set),
      .rst_n,
      .read_meta
  );
endmodule : l1d_sram
