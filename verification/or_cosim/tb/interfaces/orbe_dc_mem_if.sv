// [This file] OR_Cache RTL downstream boundary and model-sync observation port: L2 line refill, eviction, PTW; served/answered by cache_agent's D-side RTL service
// Compiled only under DUT_KIND=rtl_cache / rtl_full (cfg/filelist/rtl_cache.f, rtl_full.f); widths come from or_cache_pkg.
interface orbe_dc_mem_if (
  input logic clk
);
  import or_be_lsu_protocol_pkg::*;
  localparam int MSHR_ID_W=params_pkg::MSHR_ID_W, LINE_ADDR_W=params_pkg::LINE_ADDR_W;
  localparam int LINE_W=params_pkg::LINE_W, VPN_W=27;
  localparam int PPN_W=44, TMQ_ID_W=1;
  typedef logic [1:0] pg_lvl_t;
  typedef logic [1:0] isb_kind_e;

  logic                   rst_n;
  logic [63:0] csr_satp;
  logic [1:0] csr_priv;
  logic [63:0] ptw_resp_pte;
  logic ptw_resp_fault;
  logic [4:0] ptw_resp_cause;
  logic io_req_vld;
  logic [55:0] io_req_pa;
  logic [63:0] io_req_wdata;
  logic [2:0] io_req_type;
  logic [7:0] io_req_mask;

  // ---------------- L2 line refill (Cache -> cache_agent -> Cache) ----------------
  logic                   l2_req_vld;
  logic [MSHR_ID_W-1:0]   l2_req_id;
  logic [LINE_ADDR_W-1:0] l2_req_pa_line;
  logic                   l2_req_ready;
  logic                   l2_resp;
  logic [MSHR_ID_W-1:0]   l2_resp_id;
  logic [LINE_W-1:0]      l2_resp_data;
  logic                   l2_resp_err;

  // ---------------- Dirty line eviction (Cache -> cache_agent: consistency check) ----------------
  logic evict_ready;
  logic                   evict_vld;
  logic [LINE_ADDR_W-1:0] evict_pa_line;
  logic [LINE_W-1:0]      evict_data;

  // ---------------- PTW (Cache -> cache_agent -> Cache) ----------------
  logic                   ptw_req_vld;
  logic [VPN_W-1:0]       ptw_req_vpn;
  logic [TMQ_ID_W-1:0]    ptw_req_id;
  logic                   ptw_req_ready;
  logic                   ptw_resp;
  logic [TMQ_ID_W-1:0]    ptw_resp_id;
  logic [PPN_W-1:0]       ptw_resp_ppn;
  pg_lvl_t                ptw_resp_lvl;
  logic [4:0]             ptw_resp_rcause;
  logic [4:0]             ptw_resp_wcause;

  // ---------------- Model-sync observation port (Cache -> cache_agent) ----------------
  logic wmb_check_valid;
  bit ms_drain_io;
  logic [LINE_ADDR_W-1:0] wmb_expected_pa_line, wmb_stored_pa_line;
  logic [LINE_W-1:0] wmb_stored_line;
  logic ms_drain_epoch;
  logic [55:0] ms_drain_pa;
  logic [7:0] ms_drain_mask;
  logic                   ms_drain_vld;
  lsu_tag_t               ms_drain_tag;
  isb_kind_e              ms_drain_kind;
  logic [63:0]            ms_drain_data;
  logic                   ms_drain_sc_ok;

  // ---------------- TB-side HTIF host mirror (see cache_agent_dside_rtl.svh) ----------------
  // be_tb_top -> cache_agent: raw RTL terminal events (before holding) and the ROB head
  logic                   rtl_done_vld;
  lsu_tag_t               rtl_done_tag;
  logic                   rtl_exc_vld;
  lsu_tag_t               rtl_exc_tag;
  lsu_tag_t               rob_head_tag;
  // cache_agent -> be_tb_top: hold the RTL done of these tags; replay one done (done + bypass, same payload)
  logic [(1 << LSU_TAG_W)-1:0] htif_hold;
  logic                   htif_rpl_vld;
  lsu_tag_t               htif_rpl_tag;
  logic [63:0]            htif_rpl_data;
endinterface : orbe_dc_mem_if
