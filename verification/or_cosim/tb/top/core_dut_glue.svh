// Whole-core DUT, external memory responder, and internal observation signals.

  import schema_pkg::*;
  import params_pkg::*;
  import fe_pkg::*;
  import fe_be_interface_pkg::*;
  import or_pmp_pkg::*;
  import or_pma_pkg::*;
  import or_be_types_pkg::*;

  localparam int unsigned V5_N_PMA = or_pma_pkg::N_PMA;


  // ---------------------------------------------------------------- observation nets
  // Declared here because the ORBE_DUT_RTL_V1 branch (which normally owns them) is
  // not compiled for this DUT kind; core_obs.svh only reads them.
  logic [ISSUE_WIDTH-1:0] rtl_fe_ready;
  logic rtl_redirect_valid;
  logic [XLEN-1:0] rtl_redirect_pc;
  logic [RECOVERY_KIND_W-1:0] rtl_redirect_kind;
  // Commit-branch report (BE -> FE).  One event per cycle, lane 0 only.
  logic [2:0]     rtl_be_commit_br_type;
  logic           rtl_be_commit_br;
  logic [XLEN-1:0] rtl_be_commit_br_pc;
  logic [XLEN-1:0] rtl_be_commit_br_target;
  logic           rtl_be_commit_br_taken;
  logic           rtl_be_commit_br_is_rvc;
  logic           rtl_be_commit_br_is_call;
  logic           rtl_be_commit_br_is_ret;
  logic           rtl_be_fence_i;
  logic           rtl_be_sfence;

  logic rtl_be_lsu_issue_valid;
  be_lsu_issue_pld_t rtl_be_lsu_issue_pld;
  logic rtl_be_lsu_wakeup_valid;
  logic rtl_global_flush;
  logic [TAG_W-1:0] rtl_be_lsu_wakeup_tag;

  logic rtl_alloc_valid [ISSUE_WIDTH];
  logic [TAG_W-1:0] rtl_alloc_tag [ISSUE_WIDTH];
  logic rtl_exec_valid [NUM_LANES];
  logic [TAG_W-1:0] rtl_exec_tag [NUM_LANES];
  logic rtl_commit_valid [ISSUE_WIDTH];
  logic [TAG_W-1:0] rtl_commit_tag [ISSUE_WIDTH];
  logic [REG_ADDR_W-1:0] rtl_commit_rd_idx [ISSUE_WIDTH];
  logic rtl_commit_rd_is_fp [ISSUE_WIDTH];
  logic rtl_commit_rd_write_enable [ISSUE_WIDTH];
  logic [FFLAGS_W-1:0] rtl_commit_fflags [ISSUE_WIDTH];
  logic [COMMIT_COUNT_W-1:0] rtl_commit_count;
  logic [XLEN-1:0] rtl_commit_data [ISSUE_WIDTH];
  logic [XLEN-1:0] rtl_trace_pc [ISSUE_WIDTH];
  // ------------------------------------------------------------------ core boundary
  logic [63:0]                                v5_boot_pc;
  logic [or_be_config_pkg::HART_ID_W-1:0]     v5_hart_id;
  logic [or_pma_pkg::PMA_PPN_W-1:0]           v5_pma_base [V5_N_PMA];
  logic [or_pma_pkg::PMA_PPN_W-1:0]           v5_pma_mask [V5_N_PMA];
  logic [3:0]                                 v5_pma_attr [V5_N_PMA];
  logic                                       v5_mip_meip, v5_mip_mtip, v5_mip_msip, v5_mip_seip;
  logic                                       v5_sleep;

  // The core's memory port.  Names are the DUT's (noc_*); the TB side is just a
  // line memory server (tb/top/mem_server.svh), not a fabric.
  localparam int NOC_TAG_W = 3;
  logic noc_req_vld, noc_req_write, noc_req_rdy;
  logic [NOC_TAG_W-1:0] noc_req_tag, noc_wdat_tag, noc_resp_tag;
  logic [49:0] noc_req_pa_line;
  logic noc_wdat_vld, noc_wdat_rdy, noc_resp_vld, noc_resp_write, noc_resp_err;
  logic [511:0] noc_wdat_data, noc_resp_data;
  logic                                       io_req_vld, io_req_rdy, io_req_src;
  logic [55:0]                                io_req_pa;
  logic                                       io_req_wr;
  logic [1:0]                                 io_req_size, io_req_priv;
  logic [63:0]                                io_req_wdata;
  logic [7:0]                                 io_req_wstrb;
  logic                                       io_resp_vld, io_resp_src;
  logic [63:0]                                io_resp_rdata;

  or_core_top #(.NOC_TAG_W(NOC_TAG_W)) u_core (
    .clk                          (clk),
    .rst_n                        (rstn & v5_boot_ready),
    .boot_pc                      (v5_boot_pc),
    .mip_meip                     (v5_mip_meip),
    .mip_mtip                     (v5_mip_mtip),
    .mip_msip                     (v5_mip_msip),
    .mip_seip                     (v5_mip_seip),
    .hart_id                      (v5_hart_id),
    .pma_base                     (v5_pma_base),
    .pma_mask                     (v5_pma_mask),
    .pma_attr                     (v5_pma_attr),
    .noc_req_vld, .noc_req_write, .noc_req_rdy, .noc_req_tag, .noc_req_pa_line,
    .noc_wdat_vld, .noc_wdat_tag, .noc_wdat_data, .noc_wdat_rdy,
    .noc_resp_vld, .noc_resp_write, .noc_resp_tag, .noc_resp_data, .noc_resp_err,
    .io_req_vld                   (io_req_vld),
    .io_req_rdy                   (io_req_rdy),
    .io_req_src                   (io_req_src),
    .io_req_pa                    (io_req_pa),
    .io_req_wr                    (io_req_wr),
    .io_req_size                  (io_req_size),
    .io_req_wdata                 (io_req_wdata),
    .io_req_wstrb                 (io_req_wstrb),
    .io_req_priv                  (io_req_priv),
    .io_resp_vld                  (io_resp_vld),
    .io_resp_src                  (io_resp_src),
    .io_resp_rdata                (io_resp_rdata),
    .sleep                        (v5_sleep)
  );

  // ------------------------------------------------------------------ memory responder
  // The flat image backs the independent IO port.
  logic [params_pkg::LINE_W-1:0] v5_mem [longint unsigned];
  longint unsigned               v5_tohost;
  longint unsigned               v5_fromhost;
  longint unsigned               v5_htif_magic;
  bit                            v5_htif_sync_active;
  bit                            v5_msip_requested;

  logic v5_boot_ready;

  initial begin : v5_boot
    string image, elf;
    bit have_tohost;
    wait (cfg_ready);
    if ($value$plusargs("IMAGE=%s", image))
      $readmemh(image, v5_mem);
    v5_fromhost = 0;
    v5_htif_magic = 0;
    v5_htif_sync_active = 1'b0;
    have_tohost = $value$plusargs("TOHOST=%h", v5_tohost);
    if ($value$plusargs("ISA_ELF=%s", elf)) begin
      if (!have_tohost)
        v5_tohost = isa_dpi_pkg::isa_dpi_elf_symbol(elf, "tohost");
      v5_fromhost = isa_dpi_pkg::isa_dpi_elf_symbol(elf, "fromhost");
    end
    if ($test$plusargs("HTIF_DEBUG"))
      $display("[HTIF_PATCH] boot tohost=0x%0h fromhost=0x%0h", v5_tohost, v5_fromhost);
    v5_hart_id = '0;
    // Executable + cacheable window holding the ELF; the second region opens
    // the CLINT/PLIC/UART holes the platform file describes.
    for (int i = 0; i < V5_N_PMA; i++) begin
      v5_pma_base[i] = '1;
      v5_pma_mask[i] = '1;
      v5_pma_attr[i] = 4'h0;
    end
    v5_pma_base[0] = 44'h80000;   v5_pma_mask[0] = 44'hffffffe0000; v5_pma_attr[0] = 4'hf;
    v5_pma_base[1] = 44'h118000;  v5_pma_mask[1] = '1;             v5_pma_attr[1] = 4'b1001;
  end

  // ---------------------------------------------------------------- HTIF host memory mirror
  // The golden model's HTIF host writes fromhost=1 and magic_mem[0]=return
  // only into golden memory.  The DUT's line server reads the shared model
  // (g_sim), which has not seen a host answer, and an already-cached DUT line
  // keeps the stale pre-answer bytes.  Mirror the golden host words into both
  // model memories and into every matching valid DUT L1D way.  TB-only: no
  // RTL change, no model change.
  function automatic void v5_poke_l1d_word(input longint unsigned addr,
                                           input logic [63:0] value);
    logic [5:0]  set;
    logic [43:0] tag;
    int unsigned word;
    set  = addr[11:6];
    tag  = addr[55:12];
    word = int'(addr[5:3]);
    for (int way = 0; way < params_pkg::WAY_COUNT; way++) begin
      if (`DC_SCOPE.u_l1d_sram.u_tag_ram.valid_q[set][way] &&
          (`DC_SCOPE.u_l1d_sram.u_tag_ram.tag_q[set][way] == tag)) begin
        `DC_SCOPE.u_l1d_sram.u_data_ram.line_q[set][way][64*word +: 64] = value;
      end
    end
  endfunction

  // Capture the magic_mem pointer from the DUT's store to tohost at issue
  // time.  It is gone from the golden's tohost by the next clock edge, because
  // the golden host consumes it inside the same step.
  always @(posedge clk) begin
    if (rstn && v5_boot_ready && (v5_tohost != 0) &&
        lsu_vif.be_lsu_issue_valid && lsu_vif.lsu_be_issue_ready &&
        lsu_vif.be_lsu_issue_pld.is_store &&
        (lsu_vif.be_lsu_issue_pld.mem_funct3 == 3'b011)) begin
      logic [63:0] va;
      va = lsu_vif.be_lsu_issue_pld.rs1_data
         + (lsu_vif.be_lsu_issue_pld.imm_valid
            ? lsu_vif.be_lsu_issue_pld.imm_data : 64'd0);
      if ((va[55:3] == v5_tohost[55:3]) &&
          (lsu_vif.be_lsu_issue_pld.rs2_data != 64'd0) &&
          (lsu_vif.be_lsu_issue_pld.rs2_data[2:0] == 3'b000) &&
          (lsu_vif.be_lsu_issue_pld.rs2_data[63:48] == 16'd0)) begin
        v5_htif_magic <= lsu_vif.be_lsu_issue_pld.rs2_data & ~64'h7;
        // A non-exit HTIF syscall will be answered by the host on the next
        // golden commit.  Publish the fromhost poll bit right away so a DUT
        // load that hits an already-cached (stale-zero) line still sees the
        // host response, and a refill sees it in the shared model memory.
        if (v5_fromhost != 0) begin
          isa_dpi_pkg::isa_dpi_write_mem(v5_fromhost, 64'd1);
          v5_poke_l1d_word(v5_fromhost, 64'd1);
        end
        if ($test$plusargs("HTIF_DEBUG"))
          $display("[HTIF_DEBUG] tohost issue magic=0x%0h t=%0t",
                   lsu_vif.be_lsu_issue_pld.rs2_data & ~64'h7, $time);
      end
    end
  end

  logic [63:0] v5_gfh_tmp, v5_gmg_tmp;
  always @(negedge clk) begin
    if (!rstn || !v5_boot_ready) begin
      v5_htif_sync_active <= 1'b0;
      v5_htif_magic       <= 0;
    end else if (v5_tohost != 0) begin
      v5_gfh_tmp = isa_cosim_dpi_pkg::isa_cosim_dpi_read_mem(v5_fromhost);
      if (v5_gfh_tmp == 64'd1) begin
        isa_dpi_pkg::isa_dpi_write_mem(v5_fromhost, 64'd1);
        v5_poke_l1d_word(v5_fromhost, 64'd1);
        v5_gmg_tmp = 64'd0;
        if (v5_htif_magic != 0) begin
          v5_gmg_tmp = isa_cosim_dpi_pkg::isa_cosim_dpi_read_mem(v5_htif_magic);
          isa_dpi_pkg::isa_dpi_write_mem(v5_htif_magic, v5_gmg_tmp);
          v5_poke_l1d_word(v5_htif_magic, v5_gmg_tmp);
        end
        if ($test$plusargs("HTIF_DEBUG") && !v5_htif_sync_active)
          $display("[HTIF_PATCH] sync fromhost=0x1 magic=0x%0h res=0x%0h t=%0t",
                   v5_htif_magic, v5_gmg_tmp, $time);
        v5_htif_sync_active <= 1'b1;
      end else begin
        v5_htif_sync_active <= 1'b0;
      end
    end
  end

  // Boot PC and reset release.  or_core_top has to start from the same entry PC
  // the FE-side DUT kinds use, and the shared model only exists after
  // reset_and_run has run init_agent.initialize(); so the core (and the D-side
  // cache agent) stay in reset until both are ready.  Nothing here touches cfg
  // before cfg_ready, and nothing touches the model before initialized is set.
  initial begin : v5_entry
    v5_boot_ready = 1'b0;
    if (!$value$plusargs("ENTRY=%h", v5_boot_pc)) begin
      v5_boot_pc = '0;
      while (v5_boot_pc == '0) begin
        @(posedge clk);
        if (init_agent_h != null && init_agent_h.initialized)
          v5_boot_pc = init_agent_h.initial_pc;
      end
    end
    v5_boot_ready = 1'b1;
  end

  assign io_req_rdy = 1'b1;
  always @(posedge clk) begin
    if (!rstn) begin
      io_resp_vld <= 1'b0;
      v5_msip_requested <= 1'b0;
    end else begin
      io_resp_vld  <= io_req_vld && io_req_rdy;
      io_resp_src  <= io_req_src;
      if (io_req_vld && io_req_rdy) begin
        io_resp_rdata <= v5_mem[longint'(io_req_pa[55:6])][64*io_req_pa[5:3] +: 64];
        if (io_req_wr) begin
          // CLINT software interrupt: the platform maps 0x1_1800_0000 to msip.
          if (io_req_pa[55:0] == 56'h1_1800_0000 && io_req_wstrb[0])
            v5_msip_requested <= io_req_wdata[0];
          for (int b = 0; b < 8; b++)
            if (io_req_wstrb[b])
              v5_mem[longint'(io_req_pa[55:6])][64*io_req_pa[5:3]+8*b +: 8] = io_req_wdata[8*b +: 8];
        end
      end
    end
  end

  // ------------------------------------------------------------------ FE/BE boundary (internal)
  always_comb begin
    for (int lane = 0; lane < orbe_fe_types_pkg::ORBE_FE_LANES; lane++) begin
      fe_vif.fe_be_instr_valid[lane] = u_core.fe_be_vld[lane];
      fe_vif.fe_be_instr_pld[lane] = '0;
      fe_vif.fe_be_instr_pld[lane].pc             = u_core.fe_be_payload[lane].pc;
      fe_vif.fe_be_instr_pld[lane].inst_bits      = u_core.fe_be_payload[lane].inst_bits;
      fe_vif.fe_be_instr_pld[lane].is_compressed  = u_core.fe_be_payload[lane].is_compressed;
      fe_vif.fe_be_instr_pld[lane].pred_taken     = u_core.fe_be_payload[lane].pred_taken;
      fe_vif.fe_be_instr_pld[lane].pred_target_pc = u_core.fe_be_payload[lane].pred_target_pc;
      fe_vif.fe_be_instr_pld[lane].fetch_excp_vld = u_core.fe_be_payload[lane].fetch_excp_vld;
      fe_vif.be_fe_instr_ready[lane] = u_core.be_fe_ready[lane];
    end
    fe_vif.fe_be_instr_excp.valid = u_core.fe_exception.valid;
    fe_vif.fe_be_instr_excp.cause = u_core.fe_exception.cause;
    fe_vif.fe_be_instr_excp.tval  = u_core.fe_exception.tval;
  end

  always_comb begin
    orbe_recovery_kind_e kind;
    kind = orbe_recovery_kind_e'(`BE_SCOPE.iru_recovery_kind);
    fe_vif.be_fe_redirect_valid = u_core.be_redirect_valid;
    fe_vif.be_fe_redirect_pld = '0;
    fe_vif.be_fe_redirect_pld.redirect_pc   = u_core.be_redirect_pc;
    fe_vif.be_fe_redirect_pld.interrupt_valid =
        u_core.be_redirect_valid && (kind == ORBE_RECOVERY_INTERRUPT);
    fe_vif.be_fe_redirect_pld.trap_valid =
        u_core.be_redirect_valid &&
        ((kind == ORBE_RECOVERY_EXCEPTION) || (kind == ORBE_RECOVERY_MRET) ||
         (kind == ORBE_RECOVERY_SRET));
  end

  // ------------------------------------------------------------------ BE/cache boundary (internal)
  assign lsu_vif.global_flush_late      = u_core.global_flush_late;
  assign lsu_vif.be_lsu_issue_valid     = u_core.be_lsu_issue_valid;
  assign lsu_vif.be_lsu_issue_pld       = be_lsu_issue_pld_t'(u_core.be_lsu_issue_pld);
  assign lsu_vif.be_lsu_writeback_ready = u_core.be_lsu_writeback_ready;
  assign lsu_vif.be_lsu_wakeup_valid    = u_core.be_lsu_wakeup_valid;
  assign lsu_vif.be_lsu_wakeup_tag      = u_core.be_lsu_wakeup_tag;
  assign lsu_vif.be_lsu_csr_satp        = u_core.csr_satp;
  assign lsu_vif.be_lsu_csr_priv        = u_core.be_data_priv;
  assign lsu_vif.be_lsu_csr_sum         = u_core.be_csr_sum;
  assign lsu_vif.be_lsu_csr_mxr         = u_core.be_csr_mxr;
  assign lsu_vif.be_lsu_pmp_entries[0]  = u_core.pmp_entries[0];

  assign lsu_vif.lsu_be_issue_ready     = u_core.lsu_be_issue_ready;
  assign lsu_vif.lsu_be_writeback_valid = u_core.lsu_be_writeback_valid;
  assign lsu_vif.lsu_be_writeback_pld   = lsu_be_writeback_pld_t'(u_core.lsu_be_writeback_pld);
  assign lsu_vif.lsu_be_rob_done_valid  = u_core.lsu_be_rob_done_valid;
  assign lsu_vif.lsu_be_rob_done_tag    = u_core.lsu_be_rob_done_tag;
  assign lsu_vif.lsu_be_exception_valid = u_core.lsu_be_exception_valid;
  assign lsu_vif.lsu_be_exception_pld   = lsu_be_exception_pld_t'(u_core.lsu_be_exception_pld);
  assign lsu_vif.lsu_be_bypass_valid    = u_core.lsu_be_bypass_valid;
  assign lsu_vif.lsu_be_bypass_pld      = lsu_be_bypass_pld_t'(u_core.lsu_be_bypass_pld);

  // ------------------------------------------------------------------ observation nets
  // The core keeps them as internal nets (not ports); same names as the BE RTL.
  assign rtl_be_lsu_issue_valid  = u_core.be_lsu_issue_valid;
  assign rtl_be_lsu_issue_pld    = be_lsu_issue_pld_t'(u_core.be_lsu_issue_pld);
  assign rtl_be_lsu_wakeup_valid = u_core.be_lsu_wakeup_valid;
  assign rtl_be_lsu_wakeup_tag   = u_core.be_lsu_wakeup_tag;
  assign rtl_global_flush        = u_core.global_flush_late;

  assign rtl_redirect_valid = u_core.be_redirect_valid;
  assign rtl_redirect_pc    = u_core.be_redirect_pc;
  assign rtl_redirect_kind  = `BE_SCOPE.iru_recovery_kind;

  assign rtl_be_commit_br        = u_core.be_cbr_valid;
  assign rtl_be_commit_br_pc     = u_core.be_cbr_pc;
  assign rtl_be_commit_br_target = u_core.be_cbr_target;
  assign rtl_be_commit_br_taken  = u_core.be_cbr_taken;
  assign rtl_be_commit_br_is_rvc  = u_core.be_cbr_is_rvc;
  assign rtl_be_commit_br_is_call = u_core.be_cbr_is_call;
  assign rtl_be_commit_br_is_ret  = u_core.be_cbr_is_ret;
  assign rtl_be_commit_br_type    = u_core.br_type;

  assign rtl_be_fence_i = u_core.be_icache_invalidate;
  assign rtl_be_sfence  = u_core.be_sfence_vma;

  always_comb begin
    for (int i = 0; i < ISSUE_WIDTH; i++) begin
      rtl_alloc_valid[i]           = `BE_SCOPE.alloc_valid[i];
      rtl_alloc_tag[i]             = `BE_SCOPE.alloc_tag[i];
      rtl_commit_valid[i]          = `BE_SCOPE.commit_valid[i];
      rtl_commit_tag[i]            = `BE_SCOPE.commit_tag[i];
      rtl_commit_rd_idx[i]         = `BE_SCOPE.commit_rd_idx[i];
      rtl_commit_rd_is_fp[i]       = `BE_SCOPE.commit_rd_is_fp[i];
      rtl_commit_rd_write_enable[i]= `BE_SCOPE.commit_rd_write_enable[i];
      rtl_commit_fflags[i]         = `BE_SCOPE.commit_fflags[i];
      rtl_commit_data[i]           = `BE_SCOPE.commit_data[i];
      rtl_trace_pc[i]              = `BE_SCOPE.trace_pc[i];
    end
    for (int i = 0; i < ISSUE_WIDTH; i++) begin
      rtl_exec_valid[i] = `BE_SCOPE.exec_valid[i];
      rtl_exec_tag[i]   = `BE_SCOPE.exec_tag[i];
    end
    rtl_commit_count = `BE_SCOPE.commit_count;
  end

  // ------------------------------------------------- D-side observation objects
  // cache_edge_observer.svh mirrors lsu_vif into these; they exist only in the
  // ORBE_CACHE_RTL branch of be_tb_top.sv, so declare them here for the whole-core
  // kind.  The WMB contract (architectural store lands exactly once, when the
  // cache accepts it) is sampled from the core's own cache instance.
  logic dc_go = 1'b1;
  logic dc_rstn;
  assign dc_rstn = rstn & dc_go & v5_boot_ready;
  orbe_dc_mem_if          dc_mem_vif(clk);
  orbe_dc_mem_if          dc_raw_vif(clk);
  or_be_lsu_if            dc_lsu_observed(clk);
  assign dc_mem_vif.rst_n = dc_rstn;
  assign dc_raw_vif.rst_n = dc_rstn;

  logic cache_store_wmb_fire;
  logic [63:0] cache_store_aligned_data;
  assign cache_store_wmb_fire = `DC_SCOPE.e3__store_wmb_handoff_fire
                              || `DC_SCOPE.mshr__publish_refill_write_fire
                              || `DC_SCOPE.isb__store_wmb_merge_fire;
  assign dc_raw_vif.ms_drain_vld =
      dc_rstn && (cache_store_wmb_fire || `DC_SCOPE.isb__sc_failed_fire
                  || `DC_SCOPE.io_request_controller__store_accept_fire);
  // Cacheable and IO stores use the same ISB head tag, address and byte lanes.
  assign dc_raw_vif.ms_drain_tag   = `DC_SCOPE.u_isb.head_operation.self_tag;
  assign dc_raw_vif.ms_drain_epoch = `DC_SCOPE.u_isb.head_operation.epoch_bit;
  assign dc_raw_vif.ms_drain_pa    = `DC_SCOPE.u_isb.head_pa;
  assign dc_raw_vif.ms_drain_mask  = `DC_SCOPE.u_isb.head_bytes.mask;
  assign dc_raw_vif.ms_drain_kind  =
      `DC_SCOPE.u_isb.head_is_amo ? 2'd1 : `DC_SCOPE.u_isb.head_is_sc ? 2'd2 : 2'd0;
  assign cache_store_aligned_data = `DC_SCOPE.u_isb.head_bytes.data;
  assign dc_raw_vif.ms_drain_data  =
      cache_store_aligned_data >> (8 * dc_raw_vif.ms_drain_pa[2:0]);
  assign dc_raw_vif.ms_drain_sc_ok = !`DC_SCOPE.isb__sc_failed_fire;
  assign dc_raw_vif.rob_head_tag   = `SCB_SCOPE.head0_tag;
  assign dc_raw_vif.csr_satp       = lsu_vif.be_lsu_csr_satp;
  assign dc_raw_vif.csr_priv       = lsu_vif.be_lsu_csr_priv;

  `include "mem_server.svh"

  assign dc_raw_vif.ptw_req_vld    = 1'b0;
  assign dc_raw_vif.ptw_req_vpn    = '0;
  assign dc_raw_vif.ptw_req_ready  = 1'b0;
  assign dc_raw_vif.io_req_vld     = 1'b0;
  assign dc_raw_vif.io_req_pa      = '0;
  assign dc_raw_vif.io_req_type    = '0;
  assign dc_raw_vif.io_req_wdata   = '0;
  assign dc_raw_vif.io_req_mask    = '0;

  assign dc_mem_vif.rtl_done_vld = 1'b0;   // RTL-side hold/replay stays off; host mirror is handled in the cache agent/glue
  assign dc_mem_vif.rtl_done_tag = '0;
  assign dc_mem_vif.rtl_exc_vld  = 1'b0;
  assign dc_mem_vif.rtl_exc_tag  = '0;

  final begin
    if (cache_agent_h != null) cache_agent_h.dside_report();
  end

  // ==== v5 CSR architectural-state observation ====
  // The compared set is frozen at these 16 entries.  Excluded on purpose:
  //   * mcycle / minstret / cycle / instret -- the DUT counts its own retired
  //     instructions, the model counts its own; the values can never match.
  //   * fcsr (fflags/frm) -- covered by the FP ARF/fflags comparison instead.
  //   * misa -- read-only constant, carries no commit state.
  //   * mip -- msip/meip/mtip are driven by the TB's CLINT/IO pins, not by
  //     committed instructions, so the model's view differs by construction.
  //   * PMP config/address -- the reference model does not implement PMP yet;
  //     adding it here would only add noise.
  // The model side answers via reference.get_csr(addr) on the same event.
  assign obs_csr_state_addr[ 0] = 12'h300;  // mstatus
  assign obs_csr_state[ 0]      = `BE_SCOPE.u_system_instruction_handler.mstatus_view;
  assign obs_csr_state_addr[ 1] = 12'h302;  // medeleg
  assign obs_csr_state[ 1]      = `BE_SCOPE.u_system_instruction_handler.medeleg_q;
  assign obs_csr_state_addr[ 2] = 12'h303;  // mideleg
  assign obs_csr_state[ 2]      = `BE_SCOPE.u_system_instruction_handler.mideleg_q;
  assign obs_csr_state_addr[ 3] = 12'h304;  // mie
  assign obs_csr_state[ 3]      = `BE_SCOPE.u_system_instruction_handler.mie_view;
  assign obs_csr_state_addr[ 4] = 12'h305;  // mtvec
  assign obs_csr_state[ 4]      = `BE_SCOPE.u_system_instruction_handler.mtvec_view;
  assign obs_csr_state_addr[ 5] = 12'h340;  // mscratch
  assign obs_csr_state[ 5]      = `BE_SCOPE.u_system_instruction_handler.mscratch_q;
  assign obs_csr_state_addr[ 6] = 12'h341;  // mepc
  assign obs_csr_state[ 6]      = `BE_SCOPE.u_system_instruction_handler.mepc_q;
  assign obs_csr_state_addr[ 7] = 12'h342;  // mcause
  assign obs_csr_state[ 7]      = `BE_SCOPE.u_system_instruction_handler.mcause_q;
  assign obs_csr_state_addr[ 8] = 12'h343;  // mtval
  assign obs_csr_state[ 8]      = `BE_SCOPE.u_system_instruction_handler.mtval_q;
  assign obs_csr_state_addr[ 9] = 12'h180;  // satp
  assign obs_csr_state[ 9]      = `BE_SCOPE.u_system_instruction_handler.satp_q;
  assign obs_csr_state_addr[10] = 12'h100;  // sstatus
  assign obs_csr_state[10]      = `BE_SCOPE.u_system_instruction_handler.sstatus_view;
  assign obs_csr_state_addr[11] = 12'h105;  // stvec
  assign obs_csr_state[11]      = `BE_SCOPE.u_system_instruction_handler.stvec_view;
  assign obs_csr_state_addr[12] = 12'h140;  // sscratch
  assign obs_csr_state[12]      = `BE_SCOPE.u_system_instruction_handler.sscratch_q;
  assign obs_csr_state_addr[13] = 12'h141;  // sepc
  assign obs_csr_state[13]      = `BE_SCOPE.u_system_instruction_handler.sepc_q;
  assign obs_csr_state_addr[14] = 12'h142;  // scause
  assign obs_csr_state[14]      = `BE_SCOPE.u_system_instruction_handler.scause_q;
  assign obs_csr_state_addr[15] = 12'h143;  // stval
  assign obs_csr_state[15]      = `BE_SCOPE.u_system_instruction_handler.stval_q;

  assign obs_csr_valid       = 1'b1;
  assign obs_csr_state_valid = '1;
  assign obs_csr_event_valid = 1'b0;
  assign obs_csr_event_addr  = '0;
  assign obs_csr_event_wdata = '0;
  assign obs_csr_event_rdata = '0;
