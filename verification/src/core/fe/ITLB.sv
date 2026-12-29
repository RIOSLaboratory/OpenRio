module ITLB
  import fe_pkg::*;
(
  input  logic clk, rst_n, lookup, kill, be_redirect, sfence, allocate,
  input  logic [PC_W-1:0] pc,
  input  logic vm_en,
  input  logic [PRIV_W-1:0] priv,
  input  or_pmp_pkg::pmp_decoded_cfg_t pmp_entries,
  input  logic [PMA_CFG_W-1:0] pma,
  output logic hit, idle, done, cacheable, excp_vld,
  output logic [PA_W-1:0] pa,
  output logic [EXCP_W-1:0] excp_cause,
  output logic ptw_req_vld,
  output logic [VPN_W-1:0] ptw_req_vpn,
  input  logic ptw_req_ready, ptw_resp,
  input  mmu_resp_t response
);
  localparam int TLB_IDX_W = idx_width(ITLB_NUM);
  itlb_entry_t entries [ITLB_NUM];
  logic [ITLB_NUM-1:0] valid_q;
  logic [TLB_IDX_W-1:0] replace_q;
  logic [VPN_W-1:0] vpn, fault_vpn_q;
  logic [EXCP_W-1:0] fault_cause_q, returned_cause;
  logic fault_q, fill, stash;
  itlb_entry_t fill_entry;
  logic entry_hit, fault_hit, va_ok, page_ok, pmp_ok, pma_ok;
  itlb_entry_t entry;
  logic [PPN_W-1:0] ppn;

  function automatic logic page_match(
    input logic [VPN_W-1:0] a, b,
    input logic [PGSZ_W-1:0] level
  );
    case (level)
      PG_4K: return a == b;
      PG_2M: return a[26:9] == b[26:9];
      PG_1G: return a[26:18] == b[26:18];
      default: return 1'b0;
    endcase
  endfunction

  assign vpn = pc[38:12];
  assign va_ok = vm_en ? pc[63:39] == {25{pc[38]}} : pc[63:PA_W] == '0;
  assign fault_hit = fault_q && fault_vpn_q == vpn;
  always_comb begin
    entry_hit = 1'b0;
    entry = '0;
    for (int i = ITLB_NUM-1; i >= 0; i--) begin
      if (valid_q[i] && page_match(entries[i].vpn, vpn, entries[i].pgsz)) begin
        entry_hit = 1'b1;
        entry = entries[i];
      end
    end
    ppn = entry.ppn;
    if (entry.pgsz == PG_2M) ppn[8:0] = vpn[8:0];
    if (entry.pgsz == PG_1G) ppn[17:0] = vpn[17:0];
  end
  assign pa = vm_en ? {ppn, pc[11:0]} : PA_W'(pc);
  assign page_ok = entry.perm_x && entry.perm_a &&
                   (priv != PRIV_U || entry.perm_u) &&
                   (priv != PRIV_S || !entry.perm_u);

  or_pmp_checker u_pmp_checker (
    .entries_i(pmp_entries), .pa_i({pa[PA_W-1:2], 2'b00}), .size_bytes_i(4'd4),
    .priv_i(priv), .need_r_i(1'b0), .need_w_i(1'b0), .need_x_i(1'b1), .allow_o(pmp_ok)
  );

  always_comb begin : check_pma
    pma_entry_t attr;
    pma_ok = 1'b0;
    cacheable = 1'b0;
    for (int i = 0; i < N_PMA; i++) begin
      attr = pma_entry_t'(pma[i*PMA_ENTRY_W +: PMA_ENTRY_W]);
      if ((pa[55:12] & attr.mask_ppn) == (attr.base_ppn & attr.mask_ppn)) begin
        pma_ok = attr.access_allow && attr.execute;
        cacheable = attr.cacheable;
        break;
      end
    end
  end

  assign hit = lookup && (!vm_en || !va_ok || entry_hit || fault_hit);
  always_comb begin
    excp_vld = 1'b0;
    excp_cause = '0;
    if (hit) begin
      if (!va_ok) begin
        excp_vld = 1'b1;
        excp_cause = vm_en ? EXC_IPF : EXC_IAF;
      end else if (vm_en && !entry_hit && fault_hit) begin
        excp_vld = 1'b1;
        excp_cause = fault_cause_q;
      end else if (vm_en && !page_ok) begin
        excp_vld = 1'b1;
        excp_cause = EXC_IPF;
      end else if (!pmp_ok || !pma_ok) begin
        excp_vld = 1'b1;
        excp_cause = EXC_IAF;
      end
    end
  end

  TMQ u_tmq (
    .clk, .rst_n, .allocate, .kill, .be_redirect, .sfence, .vpn,
    .idle, .done, .fill, .stash, .fill_entry, .fault_cause(returned_cause),
    .ptw_req_vld, .ptw_req_vpn, .ptw_req_ready, .ptw_resp, .response
  );

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_q <= '0;
      replace_q <= '0;
      fault_q <= 1'b0;
      fault_vpn_q <= '0;
      fault_cause_q <= '0;
    end else begin
      if (sfence) valid_q <= '0;
      if (fill) begin
        valid_q[replace_q] <= 1'b1;
        entries[replace_q] <= fill_entry;
        replace_q <= replace_q == TLB_IDX_W'(ITLB_NUM-1) ? '0 : replace_q + 1'b1;
      end
      if (allocate || be_redirect || sfence) fault_q <= 1'b0;
      else if (stash) begin
        fault_q <= 1'b1;
        fault_vpn_q <= ptw_req_vpn;
        fault_cause_q <= returned_cause;
      end
    end
  end
endmodule
