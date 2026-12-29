// Sample DUT signals on the same edge as the COSIM commit tickets.
  logic [31:0] allocated_inst [or_be_types_pkg::ROB_DEPTH];
  logic allocated_rvc [or_be_types_pkg::ROB_DEPTH];
  int expected_breakpoints = -1;
  int breakpoint_count;
  int unsigned stalled_cycles;
  bit expect_wake, saw_sleep, resumed;
  logic [63:0] core_mailbox;

  initial begin
    void'($value$plusargs("EXPECT_BREAKPOINTS=%d", expected_breakpoints));
    expect_wake = $test$plusargs("WAKE");
  end

  assign v5_mip_msip = saw_sleep && v5_msip_requested;
  assign v5_mip_meip = 0;
  assign v5_mip_seip = 0;
  assign v5_mip_mtip = 0;

  always @(negedge clk) begin
    if (!dc_rstn)
      saw_sleep <= 0;
    else if (v5_sleep) begin
      // mem_idle is the TB's own view: the line memory server has nothing in
      // flight, so the core cannot still be waiting on a refill or a writeback.
      if ({u_core.be_wfi_wait, u_core.noc_idle, mem_idle, u_core.cache_idle,
           u_core.mmu_idle, u_core.fe_idle} !== 6'b111111)
        $fatal(1, "Sleep asserted before WFI and transaction drain");
      if (expect_wake && !saw_sleep) begin
        if (!v5_msip_requested)
          $fatal(1, "WFI sleep without the expected CLINT software-interrupt write");
        if ($test$plusargs("TRACE_FE_DISPATCH"))
          $display("WFI_SLEEP_NEGEDGE t=%0t wait=%b sleep=%b idle_fe_cache_mem_noc_mmu=%b%b%b%b%b msip=%b",
                   $time, u_core.be_wfi_wait, v5_sleep, u_core.fe_idle, u_core.cache_idle,
                   mem_idle, u_core.noc_idle, u_core.mmu_idle, v5_mip_msip);
        saw_sleep <= 1;
      end
    end
  end

  always @(posedge clk) begin : sample_core_retirement
    int unsigned branches;
    branches = 0;
    if (!dc_rstn) begin
      breakpoint_count <= 0;
      stalled_cycles <= 0;
      resumed <= 0;
      core_mailbox <= 0;
    end else begin
      if (expect_wake && $test$plusargs("TRACE_FE_DISPATCH") &&
          (u_core.be_wfi_wait || v5_sleep || (saw_sleep && !resumed)))
        $display("WFI_EDGE t=%0t wait=%b sleep=%b idle_fe_cache_noc_mmu=%b%b%b%b msip=%b clear=%b valid=%b ready=%b taken=%b alloc=%b%b fetch_pc=%h commits=%0d",
                 $time, u_core.be_wfi_wait, v5_sleep, u_core.fe_idle, u_core.cache_idle,
                 u_core.noc_idle, u_core.mmu_idle, v5_mip_msip, u_core.u_fe.clear_ib,
                 u_core.fe_be_vld, u_core.be_fe_ready, u_core.u_fe.u_ib.taken,
                 rtl_alloc_valid[1], rtl_alloc_valid[0], u_core.u_fe.fetch_pc, rtl_commit_count);
      ob_cosim_vif.training <= '{valid:rtl_be_commit_br, pc:rtl_be_commit_br_pc,
          target:rtl_be_commit_br_target, taken:rtl_be_commit_br_taken,
          is_rvc:rtl_be_commit_br_is_rvc, is_call:rtl_be_commit_br_is_call,
          is_ret:rtl_be_commit_br_is_ret, kind:rtl_be_commit_br_type};
      ob_cosim_vif.recovery_epc <= u_core.u_backend.pcf_inst_pc;
      for (int g = 0; g < ISSUE_WIDTH; g++) begin
        if (rtl_alloc_valid[g]) begin
          allocated_inst[rtl_alloc_tag[g]] <= u_core.u_backend.head_IB_Payload[g].inst_expanded;
          allocated_rvc[rtl_alloc_tag[g]] <= u_core.u_backend.head_IB_Payload[g].is_compressed;
        end
        if (rtl_commit_valid[g]) begin
          ob_cosim_vif.commit_expanded_inst[g] <= allocated_inst[rtl_commit_tag[g]];
          ob_cosim_vif.commit_is_rvc[g] <= allocated_rvc[rtl_commit_tag[g]];
          if (allocated_inst[rtl_commit_tag[g]][6:0] inside {7'h63,7'h67,7'h6f})
            branches++;
        end
      end
      if (branches > 1 || rtl_be_commit_br !== (branches == 1))
        $fatal(1, "Branch training valid=%b with %0d retiring branches", rtl_be_commit_br, branches);

      if (u_core.u_backend.iru_flush_valid &&
          u_core.u_backend.iru_recovery_kind == or_be_types_pkg::RECOVERY_EXCEPTION &&
          u_core.u_backend.scb_recovery_exception_cause == 3)
        breakpoint_count <= breakpoint_count + 1;

      if (rtl_commit_count != 0 || (u_core.u_backend.iru_flush_valid &&
          u_core.u_backend.iru_recovery_kind inside {or_be_types_pkg::RECOVERY_EXCEPTION,
                                                     or_be_types_pkg::RECOVERY_INTERRUPT}))
        stalled_cycles <= 0;
      else if (stalled_cycles == 6000)
        $fatal(1, "Core made no architectural progress for 6000 cycles");
      else
        stalled_cycles <= stalled_cycles + 1;

      if (saw_sleep && !v5_sleep && rtl_commit_count != 0)
        resumed <= 1;
      if (v5_tohost != 0 && dc_raw_vif.ms_drain_vld && dc_raw_vif.ms_drain_sc_ok &&
          dc_raw_vif.ms_drain_pa[55:3] == v5_tohost[55:3])
        for (int b = 0; b < 8; b++)
          if (dc_raw_vif.ms_drain_mask[b])
            core_mailbox[8*b +: 8] <= cache_store_aligned_data[8*b +: 8];
    end
  end

  task automatic check_core_completion();
    if (v5_tohost != 0 && core_mailbox !== 64'd1)
      $fatal(1, "Expected DUT tohost=1, observed %h", core_mailbox);
    if (expected_breakpoints >= 0 && breakpoint_count != expected_breakpoints)
      $fatal(1, "Expected %0d breakpoints, observed %0d", expected_breakpoints, breakpoint_count);
    if (expect_wake && !(saw_sleep && resumed))
      $fatal(1, "WFI test did not enter drained sleep and resume retirement");
    if (cosim_agent_h != null)
      $display("[CORE_CHECKS] branches=%0d breakpoints=%0d sleep=%0b resumed=%0b",
               cosim_agent_h.adapter.checked_branches, breakpoint_count, saw_sleep, resumed);
  endtask
