// Sv39 leaf CAM and the Cache data-side page, PMP, and PMA checks.
module dtlb #(
    parameter int unsigned N_PMP = params_pkg::N_PMP
) (
    input  logic                                            clk,
    input  logic                                            invalidate_dtlb_fire,
    input  logic                                            write_pte_fire,
    input  schema_pkg::dtlb__write_pte_payload_t            write_pte_payload,
    input  logic                                            rst_n,
    input  logic                                            lookup_valid,
    input  schema_pkg::dtlb__lookup_t                       lookup,
    input  logic [63:0]                                     be_lsu_csr_satp,
    input  logic [1:0]                                      be_lsu_csr_priv,
    input  logic                                            be_lsu_csr_sum,
    input  logic                                            be_lsu_csr_mxr,
    input  logic [((N_PMP > 0 ? N_PMP : 1) * 86)-1:0]       pmp_entries,
    input  logic [92*params_pkg::N_PMA-1:0]                 pma,
    output logic                                            invalidation_active,
    output schema_pkg::e2__translation_t                    translation
);
  import params_pkg::N_DTLB, params_pkg::N_PMA, params_pkg::PA_W, params_pkg::SV39;

  localparam int unsigned PMP_PORT_ENTRIES = N_PMP > 0 ? N_PMP : 1;
  // doc: docs/Cache/module_spec/json/dtlb.json#data_structure_and_storage_update#header#replace_q
  localparam int unsigned CAM_INDEX_W = $clog2(N_DTLB) > 0 ? $clog2(N_DTLB) : 1;
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#access_fault
  localparam logic [PA_W:0] PHYSICAL_LIMIT = {1'b1, {PA_W{1'b0}}};

  typedef struct packed {
    logic [63:0] satp;
    logic [1:0] privilege;
    logic sum;
    logic mxr;
    logic [PMP_PORT_ENTRIES*86-1:0] pmp;
  } config_t;

  logic [N_DTLB-1:0] valid_q;
  schema_pkg::dtlb__write_pte_payload_t [N_DTLB-1:0] entry_q;
  logic [CAM_INDEX_W-1:0] replace_q;
  config_t config_q;
  config_t current_config;
  logic configuration_changed;

  logic [N_DTLB-1:0] lookup_match;
  logic [N_DTLB-1:0] fill_overlap;
  logic [CAM_INDEX_W-1:0] selected_way;
  logic install_leaf;
  logic sample_bypass;

  logic query;
  logic translated;
  logic canonical;
  logic [26:0] vpn;
  logic leaf_found;
  logic [63:0] leaf;
  logic [1:0] level;
  logic [26:0] vpn_low_mask;
  logic [43:0] leaf_ppn;
  logic [43:0] physical_ppn;
  logic [PA_W-1:0] access_pa;
  logic [3:0] access_bytes;
  logic read_access;
  logic write_access;
  logic atomic_access;
  logic user_permission;
  logic leaf_permission;
  logic leaf_format;
  logic ad_fault;
  logic page_fault;
  logic access_known;
  logic access_fault;

  logic [PA_W:0] first_byte;
  logic [PA_W:0] limit;
  logic [PA_W:0] last_byte;
  logic pma_match;
  logic pma_cache;
  logic pma_ok;
  logic pmp_ok;
  or_pmp_pkg::pmp_decoded_entry_t [PMP_PORT_ENTRIES-1:0] pmp_table;

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#invalidation_active
  // The unused placeholder is excluded from the configuration snapshot when
  // PMP is disabled. PMA is checked combinationally and never cached.
  assign current_config = '{
      satp: be_lsu_csr_satp,
      privilege: be_lsu_csr_priv,
      sum: be_lsu_csr_sum,
      mxr: be_lsu_csr_mxr,
      pmp: N_PMP == 0 ? '0 : pmp_entries
  };

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#invalidation_active
  assign configuration_changed = rst_n && config_q != current_config;

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#invalidation_active
  assign invalidation_active = !rst_n || configuration_changed || invalidate_dtlb_fire;

  // doc: docs/Cache/module_spec/json/dtlb.json#events#install_leaf
  assign install_leaf = write_pte_fire && !invalidation_active && write_pte_payload.level <= 2'd2;

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation
  assign query = lookup_valid && !invalidation_active;
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation
  assign translated = be_lsu_csr_satp[63:60] == SV39 && be_lsu_csr_priv != 2'd3;
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation
  assign canonical = lookup.va[63:39] == {25{lookup.va[38]}};
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation
  assign vpn = lookup.va[38:12];

  for (genvar way = 0; way < N_DTLB; way++) begin : gen_cam_match
    logic [1:0] overlap_level;

    // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#vpn_match
    assign lookup_match[way] = valid_q[way] &&
        ((entry_q[way].level == 2'd0 && entry_q[way].vpn == vpn)
         || (entry_q[way].level == 2'd1 && entry_q[way].vpn[26:9] == vpn[26:9])
         || (entry_q[way].level == 2'd2 && entry_q[way].vpn[26:18] == vpn[26:18]));

    // doc: docs/Cache/module_spec/json/dtlb.json#events#allocate_entry#fire#where#overlap
    // Compare the shorter VPN prefix when the old and new page sizes differ.
    assign overlap_level = entry_q[way].level > write_pte_payload.level
                         ? entry_q[way].level : write_pte_payload.level;

    // doc: docs/Cache/module_spec/json/dtlb.json#events#allocate_entry#fire#where#overlap
    assign fill_overlap[way] = valid_q[way] &&
        ((overlap_level == 2'd0 && entry_q[way].vpn == write_pte_payload.vpn)
         || (overlap_level == 2'd1 && entry_q[way].vpn[26:9] == write_pte_payload.vpn[26:9])
         || (overlap_level == 2'd2 && entry_q[way].vpn[26:18] == write_pte_payload.vpn[26:18]));
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#events#allocate_entry#fire#where#selected_way
  // Prefer an exact page-size match, then the first vacant way, then the
  // replacement pointer. The descending loops implement minimum index.
  always_comb begin
    selected_way = replace_q;
    for (int way = N_DTLB - 1; way >= 0; way--) begin
      if (!valid_q[way]) begin
        selected_way = CAM_INDEX_W'(way);
      end
    end
    for (int way = N_DTLB - 1; way >= 0; way--) begin
      if (fill_overlap[way] && entry_q[way].level == write_pte_payload.level) begin
        selected_way = CAM_INDEX_W'(way);
      end
    end
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#sample_bypass
  // A usable MMU response can translate the pending E2 request before the
  // edge that installs the CAM entry.
  assign sample_bypass = install_leaf &&
      ((write_pte_payload.level == 2'd0 && write_pte_payload.vpn == vpn)
       || (write_pte_payload.level == 2'd1 && write_pte_payload.vpn[26:9] == vpn[26:9])
       || (write_pte_payload.level == 2'd2 && write_pte_payload.vpn[26:18] == vpn[26:18]));

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#leaf_found
  assign leaf_found = sample_bypass || (|lookup_match);

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation
  always_comb begin
    leaf = '0;
    level = '0;
    for (int way = N_DTLB - 1; way >= 0; way--) begin
      if (lookup_match[way]) begin
        leaf = entry_q[way].pte;
        level = entry_q[way].level;
      end
    end
    if (sample_bypass) begin
      leaf = write_pte_payload.pte;
      level = write_pte_payload.level;
    end
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#vpn_low_mask
  // A superpage uses the corresponding low VPN fields as physical page bits.
  always_comb begin
    case (level)
      2'd1: vpn_low_mask = 27'h00001ff;
      2'd2: vpn_low_mask = 27'h003ffff;
      default: vpn_low_mask = '0;
    endcase
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#leaf_ppn
  assign leaf_ppn = leaf[53:10];

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#physical_ppn
  assign physical_ppn = (leaf_ppn & ~{17'd0, vpn_low_mask}) | {17'd0, (vpn & vpn_low_mask)};

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#access_pa
  assign access_pa = translated ? {physical_ppn, lookup.va[11:0]} : lookup.va[PA_W-1:0];

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#bytes
  assign access_bytes = 4'd1 << lookup.mem_funct3[1:0];
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#read
  assign read_access = |(lookup.req_property[7:4] & 4'b1011);
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#write
  assign write_access = (|lookup.req_property[6:5]) || lookup.req_property[3];
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#atomic
  assign atomic_access = |lookup.req_property[5:3];

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#user_permission
  assign user_permission = be_lsu_csr_priv == 2'd0 ? leaf[4] : (!leaf[4] || be_lsu_csr_sum);

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#leaf_permission
  assign leaf_permission = (!read_access || leaf[1] || (leaf[3] && be_lsu_csr_mxr))
                        && (!write_access || leaf[2]);

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#leaf_format
  assign leaf_format = level <= 2'd2 && leaf[0] && (leaf[1] || leaf[3]) && (leaf[1] || !leaf[2])
                    && leaf[63:54] == 10'd0 && (leaf_ppn & {17'd0, vpn_low_mask}) == 44'd0;

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#ad_fault
  assign ad_fault = !leaf[6] || (write_access && !leaf[7]);
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#page_fault
  assign page_fault = translated && (!canonical ||
      (leaf_found && (!leaf_format || !user_permission || !leaf_permission || ad_fault)));
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#access_known
  assign access_known = !translated || (canonical && leaf_found && !page_fault);

  for (genvar i = 0; i < PMP_PORT_ENTRIES; i++) begin : gen_pmp_entries
    // doc: docs/Cache/module_spec/json/dtlb.json#submodule_and_connections#connections#or_pmp_checker#in_static_info#entries_i
    assign pmp_table[i] = or_pmp_pkg::pmp_decoded_entry_t'(pmp_entries[86*i +: 86]);
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#submodule_and_connections#connections#or_pmp_checker
  // Keep the common core check on the full byte range and current
  // effective privilege. Execute permission belongs to the FE path.
  or_pmp_checker #(.N_ENTRIES(N_PMP)) u_or_pmp_checker (
      .entries_i(pmp_table),
      .pa_i(access_pa),
      .size_bytes_i(access_bytes),
      .priv_i(be_lsu_csr_priv),
      .need_r_i(read_access),
      .need_w_i(write_access),
      .need_x_i(1'b0),
      .allow_o(pmp_ok)
  );

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#start
  assign first_byte = {1'b0, access_pa};
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#limit
  assign limit = first_byte + (PA_W+1)'(access_bytes);
  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#pma_index
  assign last_byte = limit - (PA_W+1)'(1);

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#pma_index
  // An access occupies at most eight consecutive bytes, hence at most
  // two 4 KiB pages. Matching both endpoint pages checks every byte.
  // Descending priority leaves the lowest matching PMA item selected.
  always_comb begin
    pma_match = 1'b0;
    pma_cache = 1'b0;
    pma_ok = 1'b0;
    for (int i = N_PMA - 1; i >= 0; i--) begin
      if ((first_byte[PA_W-1:12] & pma[92*i + 4 +: 44]) ==
          (pma[92*i + 48 +: 44] & pma[92*i + 4 +: 44])
          && (last_byte[PA_W-1:12] & pma[92*i + 4 +: 44]) ==
          (pma[92*i + 48 +: 44] & pma[92*i + 4 +: 44])) begin
        pma_match = 1'b1;
        pma_cache = pma[92*i + 1];
        pma_ok = pma[92*i] && (!write_access || pma[92*i + 3])
              && (!atomic_access || pma[92*i + 1]);
      end
    end
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation#where#access_fault
  assign access_fault = access_known && (limit > PHYSICAL_LIMIT
      || (!translated && lookup.va[63:PA_W] != '0) || !pmp_ok || !pma_ok);

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#output#out_static_info#translation
  // A miss requires a canonical Sv39 lookup with no CAM or bypass leaf.
  // Page checks precede physical checks, with separate read/write causes.
  always_comb begin
    translation.hit = query && (!translated || !canonical || leaf_found);
    translation.miss = query && translated && canonical && !leaf_found;
    translation.pa = (query && (!translated || (canonical && leaf_found))) ? access_pa : '0;
    translation.io = query && !page_fault && !access_fault && (!translated || (canonical && leaf_found))
                  && pma_match && !pma_cache;
    translation.fault = query && (page_fault || access_fault);
    translation.cause = 5'd0;
    if (query) begin
      if (page_fault) begin
        translation.cause = write_access ? 5'd15 : 5'd13;
      end else if (access_fault) begin
        translation.cause = write_access ? 5'd7 : 5'd5;
      end
    end
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#data_structure_and_storage_update#header#config_q
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      config_q <= '0;
    end else if (configuration_changed) begin
      config_q <= current_config;
    end
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#data_structure_and_storage_update#state#valid_q
  // Invalidation wins against fill. On fill, keep the selected way and
  // remove other entries whose translation range overlaps the new leaf.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_q <= '0;
    end else if (invalidation_active) begin
      valid_q <= '0;
    end else if (install_leaf) begin
      for (int way = 0; way < N_DTLB; way++) begin
        valid_q[way] <= CAM_INDEX_W'(way) == selected_way || (valid_q[way] && !fill_overlap[way]);
      end
    end
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#data_structure_and_storage_update#header#replace_q
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      replace_q <= '0;
    end else if (invalidation_active) begin
      replace_q <= '0;
    end else if (install_leaf) begin
      replace_q <= selected_way == CAM_INDEX_W'(N_DTLB-1) ? '0 : selected_way + CAM_INDEX_W'(1);
    end
  end

  // doc: docs/Cache/module_spec/json/dtlb.json#data_structure_and_storage_update#payload#entry_q
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      entry_q <= '0;
    end else if (install_leaf) begin
      entry_q[selected_way] <= write_pte_payload;
    end
  end
endmodule : dtlb
