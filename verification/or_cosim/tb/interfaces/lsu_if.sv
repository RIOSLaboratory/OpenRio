// BE/cache transaction and CSR-context wires; native cache schemas, no functional driver.
//
// The v5 return path is four independent channels:
//
//   lsu_be_writeback   valid + {tag, data}     read-side result
//   lsu_be_rob_done    valid + tag             retirement
//   lsu_be_exception   valid + {tag,cause,tval}
//   lsu_be_bypass      valid + {tag, data}     one-cycle pulse, no ready
//
// `lsu_be_issue_ready` is driven by the LSU and sampled by BE.  It is NOT derived here:
// the LSU owns every resource limit behind it (E2 occupancy, MSHR, TMQ, ISB, the
// serializing stalls), so the interface only carries the wire.
//
// The `*_q` members exist for the agent kind, whose driver registers its outputs and
// cannot withdraw a value it presented on the previous edge; the plain members are the
// masked view the BE samples.  For the RTL kinds the cache drives the plain members and
// the masking is bypassed.
interface or_be_lsu_if #(parameter int unsigned N_PMP = 0) (input logic clk);
  import or_be_lsu_protocol_pkg::*;

  logic rst_n;
  logic global_flush_late;

  // ---------------- BE -> LSU ----------------
  logic be_lsu_issue_valid;
  be_lsu_issue_pld_t be_lsu_issue_pld;
  logic be_lsu_writeback_ready;
  logic be_lsu_wakeup_valid;
  logic [LSU_TAG_W-1:0] be_lsu_wakeup_tag;

  // BE CSR outputs, transported directly to the native cache input ports.
  logic [params_pkg::XLEN-1:0] be_lsu_csr_satp;
  logic [1:0] be_lsu_csr_priv;
  logic be_lsu_csr_sum, be_lsu_csr_mxr;
  // Match OR_Cache_top: N_PMP=0 retains one inert transport record.
  or_pmp_pkg::pmp_decoded_entry_t [((N_PMP > 0) ? N_PMP : 1)-1:0] be_lsu_pmp_entries;

  // ---------------- LSU -> BE ----------------
  logic lsu_be_issue_ready;

  logic                  lsu_be_writeback_valid;
  lsu_be_writeback_pld_t lsu_be_writeback_pld;

  logic            lsu_be_rob_done_valid;
  logic [LSU_TAG_W-1:0] lsu_be_rob_done_tag;

  logic                  lsu_be_exception_valid;
  lsu_be_exception_pld_t lsu_be_exception_pld;

  logic            lsu_be_bypass_valid;
  lsu_be_bypass_pld_t lsu_be_bypass_pld;

  // Agent-side registered copies (agent kind only).
  logic                  lsu_be_writeback_valid_q;
  lsu_be_writeback_pld_t lsu_be_writeback_pld_q;
  logic                  lsu_be_rob_done_valid_q;
  logic [LSU_TAG_W-1:0]      lsu_be_rob_done_tag_q;
  logic                  lsu_be_exception_valid_q;
  lsu_be_exception_pld_t lsu_be_exception_pld_q;
  logic                  lsu_be_bypass_valid_q;
  lsu_be_bypass_pld_t    lsu_be_bypass_pld_q;

  // ---------------------------------------------------------------------
  // Protocol rules.
  // ---------------------------------------------------------------------
`ifndef SYNTHESIS
  lsu_req_property_t issue_req_property;

  always_comb begin
    issue_req_property = req_property_from_subop(be_lsu_issue_pld.exe_subop);
  end

  property p_issue_subop_has_known_property;
    @(posedge clk) disable iff (!rst_n)
      be_lsu_issue_valid |-> req_property_is_onehot(issue_req_property);
  endproperty
  assert property (p_issue_subop_has_known_property);

  property p_issue_mem_funct3_matches_subop;
    @(posedge clk) disable iff (!rst_n)
      be_lsu_issue_valid |->
        mem_funct3_matches_subop(be_lsu_issue_pld.mem_funct3,
                                 be_lsu_issue_pld.exe_subop);
  endproperty
  assert property (p_issue_mem_funct3_matches_subop);

  property p_plain_store_st_br_resolve_is_known;
    @(posedge clk) disable iff (!rst_n)
      be_lsu_issue_valid && issue_req_property.is_store |->
        (be_lsu_issue_pld.st_br_resolve inside {1'b0, 1'b1});
  endproperty
  assert property (p_plain_store_st_br_resolve_is_known);

  property p_st_br_resolve_zero_for_non_plain_store;
    @(posedge clk) disable iff (!rst_n)
      be_lsu_issue_valid && !issue_req_property.is_store |->
        (be_lsu_issue_pld.st_br_resolve == 1'b0);
  endproperty
  assert property (p_st_br_resolve_zero_for_non_plain_store);

  // ROB done and exception are mutually exclusive terminals for one tag.
  property p_terminal_channels_mutually_exclusive;
    @(posedge clk) disable iff (!rst_n)
      !(lsu_be_rob_done_valid && lsu_be_exception_valid &&
        (lsu_be_rob_done_tag == lsu_be_exception_pld.lsu_be_exception_tag));
  endproperty
  assert property (p_terminal_channels_mutually_exclusive);

  // Channels arbitrate independently; no same-cycle bypass/writeback equivalence.
  property p_be_quiet_during_flush;
    @(posedge clk) disable iff (!rst_n)
      global_flush_late |-> !(be_lsu_issue_valid || be_lsu_wakeup_valid || be_lsu_writeback_ready);
  endproperty
  assert property (p_be_quiet_during_flush);

  // The LSU must not accept an issue on a flush cycle.
  property p_no_accept_during_flush;
    @(posedge clk) disable iff (!rst_n)
      global_flush_late |-> !(be_lsu_issue_valid && lsu_be_issue_ready);
  endproperty
  assert property (p_no_accept_during_flush);
`endif

  modport be (
    input clk,
          lsu_be_issue_ready,
          lsu_be_writeback_valid, lsu_be_writeback_pld,
          lsu_be_rob_done_valid,  lsu_be_rob_done_tag,
          lsu_be_exception_valid, lsu_be_exception_pld,
          lsu_be_bypass_valid,    lsu_be_bypass_pld,
    output rst_n, be_lsu_issue_valid, be_lsu_issue_pld,
           be_lsu_writeback_ready, be_lsu_wakeup_valid, be_lsu_wakeup_tag, global_flush_late,
           be_lsu_csr_satp, be_lsu_csr_priv, be_lsu_csr_sum,
           be_lsu_csr_mxr, be_lsu_pmp_entries
  );

  modport lsu (
    input clk, rst_n, be_lsu_issue_valid, be_lsu_issue_pld,
          be_lsu_writeback_ready, be_lsu_wakeup_valid, be_lsu_wakeup_tag, global_flush_late,
          be_lsu_csr_satp, be_lsu_csr_priv, be_lsu_csr_sum,
          be_lsu_csr_mxr, be_lsu_pmp_entries,
    output lsu_be_issue_ready,
           lsu_be_writeback_valid, lsu_be_writeback_pld,
           lsu_be_rob_done_valid,  lsu_be_rob_done_tag,
           lsu_be_exception_valid, lsu_be_exception_pld,
           lsu_be_bypass_valid,    lsu_be_bypass_pld,
           // agent kind only
           lsu_be_writeback_valid_q, lsu_be_writeback_pld_q,
           lsu_be_rob_done_valid_q,  lsu_be_rob_done_tag_q,
           lsu_be_exception_valid_q, lsu_be_exception_pld_q,
           lsu_be_bypass_valid_q,    lsu_be_bypass_pld_q
  );
endinterface : or_be_lsu_if
