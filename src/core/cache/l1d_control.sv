// L1D lookup, replacement, write install, fence sweep, and LR reservation.
module l1d_control (
    input  logic                                             clk,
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
    input  logic [params_pkg::PA_BITS-1:0]                  access_pa,
    input  logic [$clog2(params_pkg::WAY_COUNT)-1:0]        write_way,
    input  logic [params_pkg::WAY_COUNT-1:0][params_pkg::LINE_BYTES * 8-1:0] read_lines,
    input  schema_pkg::l1d_control__read_meta_t              read_meta,
    output logic                                             write_line_fire,
    output schema_pkg::data_ram__write_line_payload_t        write_line_payload,
    output logic                                             write_meta_fire,
    output schema_pkg::tag_ram__write_meta_payload_t         write_meta_payload,
    output logic                                             lookup_hit,
    output logic [511:0]                                     lookup_data,
    output logic [$clog2(params_pkg::SET_COUNT)-1:0]        port_set,
    output logic [$clog2(params_pkg::WAY_COUNT)-1:0]        selected_way,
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

  localparam int unsigned SET_INDEX_W = $clog2(SET_COUNT);
  localparam int unsigned WAY_INDEX_W = $clog2(WAY_COUNT);
  localparam int unsigned LINE_OFFSET_W = $clog2(LINE_BYTES);
  localparam int unsigned TAG_LSB = LINE_OFFSET_W + SET_INDEX_W;
  localparam int unsigned POSITION_COUNT = SET_COUNT * WAY_COUNT;
  localparam int unsigned SCAN_INDEX_W = $clog2(POSITION_COUNT + 1);

  typedef enum logic [1:0] {NORMAL, WRITE_LOOKUP, WRITE, SWEEP} phase_t;
  phase_t phase_q;
  logic [SCAN_INDEX_W-1:0] scan_q;
  logic reservation_valid_q;
  logic [PA_BITS-LINE_OFFSET_W-1:0] reservation_pa_q;
  logic [SET_COUNT-1:0][WAY_COUNT-2:0] plru_q;

  logic [SET_INDEX_W-1:0] access_set;
  logic [SET_INDEX_W-1:0] scan_set;
  logic [WAY_INDEX_W-1:0] scan_way;
  logic [PA_BITS-TAG_LSB-1:0] install_tag;
  logic [WAY_COUNT-2:0] tree;
  logic [WAY_COUNT-1:0] lookup_hits;
  logic [WAY_INDEX_W-1:0] lookup_way;
  logic [WAY_INDEX_W-1:0] touched_way;
  logic clear_reservation;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#port_set
  // Use the captured address for normal and install accesses. A sweep owns
  // the same RAM port and increments way before set.
  assign access_set = access_pa[TAG_LSB-1:LINE_OFFSET_W];
  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#port_set#where#scan_set
  assign scan_set = SET_INDEX_W'((int'(scan_q) / WAY_COUNT) % SET_COUNT);
  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#port_set
  assign port_set = sweep_active ? scan_set : access_set;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#lookup_hit
  // Descending traversal leaves the lowest matching valid way selected.
  always_comb begin
    lookup_hits = '0;
    lookup_way = '0;
    for (int way = WAY_COUNT - 1; way >= 0; way--) begin
      lookup_hits[way] = read_meta[way].valid && read_meta[way].tag == lookup_pa[PA_BITS-1:TAG_LSB];
      if (lookup_hits[way]) begin
        lookup_way = WAY_INDEX_W'(way);
      end
    end
  end

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#lookup_hit
  assign lookup_hit = normal && (|lookup_hits);

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#lookup_data
  assign lookup_data = (|lookup_hits) ? read_lines[lookup_way] : '0;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#selected_way
  assign tree = plru_q[access_set];
  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#selected_way#where#install_tag
  assign install_tag = access_pa[PA_BITS-1:TAG_LSB];

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#selected_way
  // Start with the PLRU choice. An invalid way, then a matching valid
  // way, takes priority. Duplicate hits choose the lowest index.
  // The specified four-way tree uses bits [2], [1], and [0].
  always_comb begin
    selected_way = {tree[2], tree[2] ? tree[0] : tree[1]};
    for (int way = WAY_COUNT - 1; way >= 0; way--) begin
      if (!read_meta[way].valid) begin
        selected_way = WAY_INDEX_W'(way);
      end
    end
    for (int way = WAY_COUNT - 1; way >= 0; way--) begin
      if (read_meta[way].valid && read_meta[way].tag == install_tag) begin
        selected_way = WAY_INDEX_W'(way);
      end
    end
  end

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#victim_valid
  assign victim_valid = write_lookup_valid && read_meta[selected_way].valid
                      && read_meta[selected_way].dirty
                      && read_meta[selected_way].tag != install_tag;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#victim
  // E2 may hold this lookup until E2–EVICT accepts the entire victim line.
  assign victim = '{
      pa_line: {read_meta[selected_way].tag, access_set},
      data: read_lines[selected_way]
  };

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#normal
  assign normal = phase_q == NORMAL;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#write_lookup_valid
  assign write_lookup_valid = phase_q == WRITE_LOOKUP;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#write_ready
  assign write_ready = phase_q == WRITE;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#write_in_progress
  assign write_in_progress = write_lookup_valid || write_ready;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#sweep_active
  assign sweep_active = phase_q == SWEEP;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#sweep_position_valid
  assign sweep_position_valid = sweep_active && scan_q < SCAN_INDEX_W'(POSITION_COUNT);

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#sweep_line#where#scan_way
  assign scan_way = WAY_INDEX_W'(int'(scan_q) % WAY_COUNT);

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#sweep_dirty
  assign sweep_dirty = sweep_position_valid && read_meta[scan_way].valid && read_meta[scan_way].dirty;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#sweep_complete
  assign sweep_complete = sweep_active && scan_q == SCAN_INDEX_W'(POSITION_COUNT);

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#sweep_line
  assign sweep_line = '{
      pa_line: {read_meta[scan_way].tag, scan_set},
      data: read_lines[scan_way]
  };

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#output#out_static_info#reservation_match
  assign reservation_match = reservation_valid_q && reservation_pa_q == reservation_check_pa[PA_BITS-1:LINE_OFFSET_W];

  // doc: docs/Cache/module_spec/json/l1d_control.json#events#write_line
  // The line bytes and dirty value of the active installation arrive from
  // the registered E1–E2 payload through write_payload.
  assign write_line_fire = cache_write_done_fire;

  // doc: docs/Cache/module_spec/json/l1d_control.json#events#write_line
  assign write_line_payload = '{way: write_way, data: write_payload.data};

  // doc: docs/Cache/module_spec/json/l1d_control.json#events#write_meta
  assign write_meta_fire = cache_write_done_fire || fence_evict_dirty_fire;

  // doc: docs/Cache/module_spec/json/l1d_control.json#events#write_meta
  // A write hit preserves an existing dirty bit. A sweep transfer clears
  // only dirty, while keeping the currently scanned tag and valid bit.
  always_comb begin
    if (cache_write_done_fire) begin
      write_meta_payload.way = write_way;
      write_meta_payload.tag = install_tag;
      write_meta_payload.valid = 1'b1;
      write_meta_payload.dirty = write_payload.dirty
                              || (read_meta[write_way].valid && read_meta[write_way].dirty
                                  && read_meta[write_way].tag == install_tag);
    end else begin
      write_meta_payload.way = scan_way;
      write_meta_payload.tag = read_meta[scan_way].tag;
      write_meta_payload.valid = read_meta[scan_way].valid;
      write_meta_payload.dirty = 1'b0;
    end
  end

  // doc: docs/Cache/module_spec/json/l1d_control.json#data_structure_and_storage_update#state#phase_q
  // E2 controls progression. During write lookup and the sweep, downstream
  // backpressure keeps the current stage and current line stable.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      phase_q <= NORMAL;
    end else begin
      case (phase_q)
        NORMAL: begin
          if (cache_write_p1_fire) begin
            phase_q <= WRITE_LOOKUP;
          end else if (fence_p2_fire) begin
            phase_q <= SWEEP;
          end
        end
        WRITE_LOOKUP: begin
          if (cache_write_p2_fire) begin
            phase_q <= WRITE;
          end
        end
        WRITE: begin
          if (cache_write_done_fire) begin
            phase_q <= NORMAL;
          end
        end
        SWEEP: begin
          if (fence_p3_fire || cancel_fence_fire) begin
            phase_q <= NORMAL;
          end
        end
      endcase
    end
  end

  // doc: docs/Cache/module_spec/json/l1d_control.json#data_structure_and_storage_update#header#scan_q
  // The last accepted position advances the counter to the sweep completion sentinel.
  // The next fence restarts it at set 0 way 0.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      scan_q <= '0;
    end else if (fence_p2_fire) begin
      scan_q <= '0;
    end else if (fence_next_line_fire) begin
      scan_q <= scan_q + SCAN_INDEX_W'(1);
    end
  end

  // doc: docs/Cache/module_spec/json/l1d_control.json#data_structure_and_storage_update#header#reservation_valid_q
  assign clear_reservation = global_flush_fire || clear_reservation_fire || sc_failed_fire;

  // doc: docs/Cache/module_spec/json/l1d_control.json#data_structure_and_storage_update#header#reservation_valid_q
  // Clearing wins against a concurrent LR. A cleared reservation retains its
  // address until the next successful LR, while valid suppresses the match.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      reservation_valid_q <= 1'b0;
      reservation_pa_q <= '0;
    end else if (clear_reservation) begin
      reservation_valid_q <= 1'b0;
    end else if (reserve_lr_fire) begin
      reservation_valid_q <= 1'b1;
      reservation_pa_q <= reserve_lr_payload.pa[PA_BITS-1:LINE_OFFSET_W];
    end
  end

  // doc: docs/Cache/module_spec/json/l1d_control.json#data_structure_and_storage_update#header#plru_q
  assign touched_way = cache_write_done_fire ? write_way : lookup_way;

  // doc: docs/Cache/module_spec/json/l1d_control.json#data_structure_and_storage_update#header#plru_q
  // Point the root and the touched subtree away from the accessed way.
  // Keep the untouched subtree's previous choice.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      plru_q <= '0;
    end else if (cache_write_done_fire || read_hit_commit_fire) begin
      plru_q[access_set] <= {
          !touched_way[1],
          touched_way[1] ? tree[1] : !touched_way[0],
          touched_way[1] ? !touched_way[0] : tree[0]
      };
    end
  end
endmodule : l1d_control
