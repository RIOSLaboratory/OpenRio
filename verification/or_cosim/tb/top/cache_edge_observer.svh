// Passive edge observations. The class consumes these at the following negedge;
// external responses may change ready after an earlier negedge sample.
logic [$clog2(params_pkg::WMB_DEPTH)-1:0] observed_wmb_index;
always @(posedge clk) begin
  dc_lsu_observed.rst_n <= lsu_vif.rst_n;
  dc_lsu_observed.global_flush_late <= lsu_vif.global_flush_late;
  dc_lsu_observed.be_lsu_issue_valid <= lsu_vif.be_lsu_issue_valid;
  dc_lsu_observed.be_lsu_issue_pld <= lsu_vif.be_lsu_issue_pld;
  dc_lsu_observed.be_lsu_writeback_ready <= lsu_vif.be_lsu_writeback_ready;
  dc_lsu_observed.be_lsu_wakeup_valid <= lsu_vif.be_lsu_wakeup_valid;
  dc_lsu_observed.be_lsu_wakeup_tag <= lsu_vif.be_lsu_wakeup_tag;
  dc_lsu_observed.be_lsu_csr_satp <= lsu_vif.be_lsu_csr_satp;
  dc_lsu_observed.be_lsu_csr_priv <= lsu_vif.be_lsu_csr_priv;
  dc_lsu_observed.be_lsu_csr_sum <= lsu_vif.be_lsu_csr_sum;
  dc_lsu_observed.be_lsu_csr_mxr <= lsu_vif.be_lsu_csr_mxr;
  dc_lsu_observed.be_lsu_pmp_entries <= lsu_vif.be_lsu_pmp_entries;
  dc_lsu_observed.lsu_be_issue_ready <= lsu_vif.lsu_be_issue_ready;
  dc_lsu_observed.lsu_be_writeback_valid <= lsu_vif.lsu_be_writeback_valid;
  dc_lsu_observed.lsu_be_writeback_pld <= lsu_vif.lsu_be_writeback_pld;
  dc_lsu_observed.lsu_be_rob_done_valid <= lsu_vif.lsu_be_rob_done_valid;
  dc_lsu_observed.lsu_be_rob_done_tag <= lsu_vif.lsu_be_rob_done_tag;
  dc_lsu_observed.lsu_be_exception_valid <= lsu_vif.lsu_be_exception_valid;
  dc_lsu_observed.lsu_be_exception_pld <= lsu_vif.lsu_be_exception_pld;
  dc_lsu_observed.lsu_be_bypass_valid <= lsu_vif.lsu_be_bypass_valid;
  dc_lsu_observed.lsu_be_bypass_pld <= lsu_vif.lsu_be_bypass_pld;
  dc_mem_vif.l2_req_id <= dc_raw_vif.l2_req_id;
  dc_mem_vif.l2_req_pa_line <= dc_raw_vif.l2_req_pa_line;
  dc_mem_vif.evict_pa_line <= dc_raw_vif.evict_pa_line;
  dc_mem_vif.evict_data <= dc_raw_vif.evict_data;
  dc_mem_vif.ptw_req_vpn <= dc_raw_vif.ptw_req_vpn;
`ifdef ORBE_DUT_RTL_CORE
  dc_mem_vif.ms_drain_io <= dc_rstn && `DC_SCOPE.io_request_controller__store_accept_fire;
`endif
  dc_mem_vif.ms_drain_vld <= dc_raw_vif.ms_drain_vld;
  dc_mem_vif.ms_drain_tag <= dc_raw_vif.ms_drain_tag;
  dc_mem_vif.ms_drain_epoch <= dc_raw_vif.ms_drain_epoch;
  dc_mem_vif.ms_drain_pa <= dc_raw_vif.ms_drain_pa;
  dc_mem_vif.ms_drain_mask <= dc_raw_vif.ms_drain_mask;
  dc_mem_vif.ms_drain_kind <= dc_raw_vif.ms_drain_kind;
  dc_mem_vif.ms_drain_data <= dc_raw_vif.ms_drain_data;
  dc_mem_vif.ms_drain_sc_ok <= dc_raw_vif.ms_drain_sc_ok;
  dc_mem_vif.rob_head_tag <= dc_raw_vif.rob_head_tag;
  dc_mem_vif.csr_satp <= dc_raw_vif.csr_satp;
  dc_mem_vif.csr_priv <= dc_raw_vif.csr_priv;
  dc_mem_vif.io_req_vld <= dc_raw_vif.io_req_vld;
  dc_mem_vif.io_req_pa <= dc_raw_vif.io_req_pa;
  dc_mem_vif.io_req_type <= dc_raw_vif.io_req_type;
  dc_mem_vif.io_req_wdata <= dc_raw_vif.io_req_wdata;
  dc_mem_vif.io_req_mask <= dc_raw_vif.io_req_mask;
  dc_mem_vif.l2_req_vld <= dc_rstn && dc_raw_vif.l2_req_vld && dc_raw_vif.l2_req_ready;
  dc_mem_vif.evict_vld <= dc_rstn && dc_raw_vif.evict_vld && dc_raw_vif.evict_ready;
  dc_mem_vif.ptw_req_vld <= dc_rstn && dc_raw_vif.ptw_req_vld && dc_raw_vif.ptw_req_ready;
  dc_mem_vif.wmb_check_valid <= dc_rstn && cache_store_wmb_fire;
  dc_mem_vif.wmb_expected_pa_line <= dc_raw_vif.ms_drain_pa[55:6];
  observed_wmb_index = `DC_SCOPE.u_wmb.tail_q;
  if (`DC_SCOPE.isb__store_wmb_merge_fire)
    for (int slot = 0; slot < params_pkg::WMB_DEPTH; slot++)
      if (`DC_SCOPE.u_wmb.slot_active[slot] && `DC_SCOPE.u_wmb.merge_slot[slot])
        observed_wmb_index = $clog2(params_pkg::WMB_DEPTH)'(slot);
  // Read actual payload storage after the NBA write.
  #1ps;
  dc_mem_vif.wmb_stored_line = `DC_SCOPE.u_wmb.line_q[observed_wmb_index];
  dc_mem_vif.wmb_stored_pa_line = `DC_SCOPE.u_wmb.pa_line_q[observed_wmb_index];
end
