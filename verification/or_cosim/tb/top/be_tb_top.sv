// [This file] be_tb_top: whole-core verification testbench.  Only one DUT kind exists now:
// the core itself (or_core_top = FE + BE + cache + MMU), with a line memory server behind
// its memory port.
//
//   DUT      : or_core_top, see tb/top/core_dut_glue.svh
//   Memory   : tb/top/mem_server.svh (refill lines in, dirty lines back)
//   Agents   : be_agent    -- drives the ISA model, compares ARF/CSR per commit
//              cache_agent -- D-side RTL service, CACHE_EQUIV, WMB / dirty-line compare
//              cosim_agent -- golden-reference commit-ticket compare, prints is_good
//
// The rtl_v1 / rtl_fe / rtl_cache / rtl_full / agent kinds were removed on 2026-11-28;
// their files are kept under verification/attic/noc-20261127/ for reference.
`timescale 1ns/1ps

module be_tb_top;
  import orbe_be_dim_pkg::*;
  import be_tb_pkg::*;
  import or_be_lsu_protocol_pkg::*;
  import orbe_cosim_obs_pkg::*;
  import or_be_types_pkg::*;

  localparam time CLK_PERIOD = 10ns;

  logic clk;
  logic rstn;
  bit cfg_ready;
  bit sim_done;
  be_config cfg;
  initial_agent init_agent_h;
  be_agent be_agent_h;
  cache_agent #(BE_ISSUE_NUM, BE_ROB_ADDR_W) cache_agent_h;
  cosim_agent #(BE_ISSUE_NUM, BE_ROB_ADDR_W) cosim_agent_h;
  mailbox #(cosim_commit_event_t) cosim_commit_events;
  mailbox #(cosim_arch_state_event_t) cosim_arch_state_events;

  orbe_fe_if fe_vif(clk, rstn);
  or_be_lsu_if lsu_vif(clk);
  ob_if ob_vif(clk);
  // LANE_NUM is deliberately not passed here: its default is exactly orbe_be_dim_pkg::BE_ROB_CMT_NUM,
  // same source and same value as what could be passed here. But Verilator names interface types by "explicitly overridden parameters":
  // with the top passing it explicitly and consumers using the default, you get ob_cosim_if__I2_R6_L4 and ob_cosim_if__I2_R6,
  // two different types, and virtual interface assignment fails to compile outright (even with equal values).
  // All six positional-parameter consumers take the default, so the top must take the default too.
  ob_cosim_if #(.ISSUE_NUM(BE_ISSUE_NUM), .ROB_ADDR_W(BE_ROB_ADDR_W))
      ob_cosim_vif(clk);

  assign lsu_vif.rst_n = rstn;
  assign ob_cosim_vif.rst_n = rstn;

  // Whole-core DUT (FE v3 + BE v2 + golden cache + MMU).  The FE/BE and BE/cache
  // boundaries are internal; the glue re-exports them through the same interfaces and
  // rtl_* nets the observation layer reads.
  `include "core_obs.svh"
  `include "core_dut_glue.svh"
  `include "core_retire_checks.svh"
  `include "core_counter_checks.svh"
  `include "cache_edge_observer.svh"

  // Cross-check of environment dimensions against RTL dimensions.  Kept from the old
  // rtl_v1 top: it costs nothing and turns a mismatched build into an instant error.
  // All package names are explicitly qualified to avoid import ::* name clashes.
  initial begin
    if (orbe_be_dim_pkg::BE_ISSUE_NUM != or_be_types_pkg::ISSUE_WIDTH)
      $fatal(1, "[TB] issue width mismatch: env BE_ISSUE_NUM=%0d rtl ISSUE_WIDTH=%0d",
             orbe_be_dim_pkg::BE_ISSUE_NUM, or_be_types_pkg::ISSUE_WIDTH);
    if (orbe_be_dim_pkg::BE_ROB_CMT_NUM != or_be_types_pkg::NUM_LANES)
      $fatal(1, "[TB] completion lane mismatch: env BE_ROB_CMT_NUM=%0d rtl NUM_LANES=%0d",
             orbe_be_dim_pkg::BE_ROB_CMT_NUM, or_be_types_pkg::NUM_LANES);
    if (orbe_be_dim_pkg::BE_ROB_ADDR_W < or_be_types_pkg::TAG_W)
      $fatal(1, "[TB] observation ROB index width %0d narrower than rtl TAG_W=%0d",
             orbe_be_dim_pkg::BE_ROB_ADDR_W, or_be_types_pkg::TAG_W);
    if ((orbe_cosim_obs_pkg::COSIM_ARF_REG_NUM != or_be_types_pkg::NUM_GPR) ||
        (orbe_cosim_obs_pkg::COSIM_ARF_REG_NUM != or_be_types_pkg::NUM_FPR))
      $fatal(1, "[TB] ARF snapshot count mismatch: cosim=%0d int=%0d fp=%0d",
             orbe_cosim_obs_pkg::COSIM_ARF_REG_NUM,
             or_be_types_pkg::NUM_GPR, or_be_types_pkg::NUM_FPR);
  end

  // ---------------------------------------------------------------------------
  // Waveform dump. Debug only: with neither macro defined nothing here is compiled, so a normal
  // run is unchanged. Two independent paths, because the two simulators do not share a dump API:
  //
  //   WAVE_DUMP  -- defined by tools/verilator_cosim.sh when TRACE=1 (VCD) or TRACE=fst (FST).
  //                 Uses the standard $dumpfile/$dumpvars, so any VCD/FST reader -- Verdi included --
  //                 can open the result. The script forwards the target file as +WAVE_FILE; WAVE_DEPTH
  //                 (default 0 = the whole hierarchy below the top) is the $dumpvars level.
  //   VCS_FSDB   -- define with +define+VCS_FSDB on a VCS command line (together with the Verdi PLI
  //                 options) to get FSDB instead. It must not share WAVE_DUMP: `$fsdbDumpfile`/
  //                 ``$fsdbDumpvars`` are not standard tasks and Verilator rejects them outright
  //                 ("Unsupported or unknown PLI call"), which is exactly why they sit behind their own macro.
  //                 Inside that macro the waveform is a runtime choice: +WAVE=fsdb dumps to
  //                 +FSDB_FILE, +WAVE=none keeps the same simv silent. The hierarchy is dumped with
  //                 "+all" and $fsdbDumpMDA so memories and packed arrays are usable in Verdi.
  // ---------------------------------------------------------------------------
`ifdef WAVE_DUMP
`ifndef WAVE_DEPTH
  `define WAVE_DEPTH 0
`endif
  string wave_file;
  initial begin : wave_dump
    if (!$value$plusargs("WAVE_FILE=%s", wave_file)) wave_file = "be_tb_top.vcd";
    $dumpfile(wave_file);
    $dumpvars(`WAVE_DEPTH, be_tb_top);
  end
`endif

`ifdef VCS_FSDB
  // The VCS build always links the Verdi PLI, so the waveform is selected at
  // runtime instead of at compile time: +WAVE=fsdb dumps, +WAVE=none (or any
  // other value) stays silent. A build without +WAVE keeps the historical
  // behaviour and dumps immediately.
  string fsdb_file;
  string vcs_wave_mode;
  initial begin : fsdb_dump
    if (!$value$plusargs("WAVE=%s", vcs_wave_mode)) vcs_wave_mode = "fsdb";
    if (vcs_wave_mode == "fsdb") begin
      if (!$value$plusargs("FSDB_FILE=%s", fsdb_file)) fsdb_file = "be_tb_top.fsdb";
      $fsdbDumpfile(fsdb_file);
      // "+all" also records memories and packed arrays; without it Verdi shows
      // empty arrays, which hides the ROB, store buffer and cache state.
      $fsdbDumpvars(0, be_tb_top, "+all");
      $fsdbDumpMDA();
    end
  end
`endif

  initial begin : clock_generator
    clk = 1'b0;
    forever #(CLK_PERIOD / 2) clk = ~clk;
  end

  initial begin : configure
    cfg_ready = 1'b0;
    sim_done = 1'b0;
    cfg = new();
    cosim_commit_events = new();
    cosim_arch_state_events = new();
    cfg.apply_plusargs();
    cfg.validate(BE_ISSUE_NUM);
    cfg.print();
    cfg_ready = 1'b1;
  end

  initial begin : sim_watchdog
    int unsigned timeout_cycles;
    time timeout_time;

    wait (cfg_ready);
    timeout_cycles = cfg.timeout_cycles;
    timeout_time = timeout_cycles * CLK_PERIOD;
    @(posedge rstn);
    #(timeout_time);
    #1;
    if (!sim_done) begin
      dump_stall_snapshot(timeout_cycles, timeout_time);
      cfg.reporter.fatal($sformatf(
          "[TB] simulation timeout after %0d clock cycles (%0t)",
          timeout_cycles, timeout_time));
    end
  end

  initial begin : reset_and_run
    string elf_path;

    wait (cfg_ready);
    rstn = 1'b0;
    repeat (5) @(posedge clk);
    rstn = 1'b1;

    // Environment setup comes before everything: create the shared model instance, load config and ELF, get the entry PC.
    // The agents start only after this blocking call completes, so no extra handshake is needed to guarantee ordering.
    init_agent_h = new(cfg);
    init_agent_h.initialize();

    // be_agent drives the shared ISA model and compares ARF/CSR per commit ticket.
    be_agent_h = new(ob_vif, fe_vif, ob_cosim_vif,
                     cosim_commit_events, cosim_arch_state_events, cfg);
    // The cache is RTL inside the DUT: cache_agent does model sync (execute_insn /
    // proc_mem_load / store_commit anchored on the cache's own WMB acceptance),
    // CACHE_EQUIV and the downstream line service.  It is not a cache replica here.
    cache_agent_h = new(lsu_vif, ob_vif, ob_cosim_vif, cfg);
    cache_agent_h.attach_dside(dc_mem_vif, dc_lsu_observed);

    if (cfg.cosim_enable) begin
      if (!$value$plusargs("ISA_ELF=%s", elf_path) || (elf_path.len() == 0))
        cfg.reporter.fatal("[TB] COSIM_ENABLE requires +ISA_ELF=<test.elf>");
      cosim_agent_h = new(ob_cosim_vif, cosim_commit_events,
                          cosim_arch_state_events, cfg);
      cosim_agent_h.initialize_model(elf_path);

      fork
        be_agent_h.run();
        cache_agent_h.run();
        cosim_agent_h.run();
      join
    end else begin
      fork
        be_agent_h.run();
        cache_agent_h.run();
      join
    end

    // Whole-core end-of-test obligations: tohost mailbox, breakpoint count, WFI sleep/resume.
    check_core_completion();
    if (cosim_agent_h != null)
      cosim_agent_h.finish_model();
    // The whole-core top owns no model instance of its own; drop the shared one here
    // (this used to be fe_agent's exit_sequence, and that agent is gone).
    isa_dpi_pkg::isa_dpi_destroy();
    sim_done = 1'b1;
    $finish;
  end

  final begin
    if (cfg != null)
      cfg.reporter.print_summary();
  end

  // ---------------------------------------------------------------------------
  // Timeout snapshot — printed once, only on the fatal (timeout) path.
  //
  // Instruction-agnostic skeleton + per-kind detail:
  //   * always: cycle, flush state, pipeline activity (last alloc / commit /
  //     front-end handoff), and one line per commit slot with rank, tag, kind,
  //     done bits and how long it has been stuck;
  //   * then exactly one detail block chosen by the kind of the stuck entry,
  //     because a store, a trap and an ALU op wait on different boundaries.
  // Signal names are printed as declared in the RTL (no local abbreviations).
  // ---------------------------------------------------------------------------
  int unsigned stall_cyc;
  int unsigned head0_since;
  int unsigned head1_since;
  int unsigned last_alloc_cyc;
  int unsigned last_commit_cyc;
  int unsigned last_fe_cyc;
  logic [TAG_W-1:0] head0_tag_q;
  logic [TAG_W-1:0] head1_tag_q;

  always @(posedge clk) begin
    if (!rstn) begin
      stall_cyc       <= 0;
      head0_since     <= 0;
      head1_since     <= 0;
      last_alloc_cyc  <= 0;
      last_commit_cyc <= 0;
      last_fe_cyc     <= 0;
      head0_tag_q     <= '0;
      head1_tag_q     <= '0;
    end else begin
      stall_cyc <= stall_cyc + 1;
      for (int i = 0; i < ISSUE_WIDTH; i++)
        if (rtl_alloc_valid[i]) last_alloc_cyc <= stall_cyc;
      if (`BE_SCOPE.commit_valid[0] || `BE_SCOPE.commit_valid[1])
        last_commit_cyc <= stall_cyc;
      if (|fe_vif.fe_be_instr_valid) last_fe_cyc <= stall_cyc;
      if (`SCB_SCOPE.head0_tag != head0_tag_q) begin
        head0_since <= stall_cyc;
        head0_tag_q <= `SCB_SCOPE.head0_tag;
      end
      if (`SCB_SCOPE.head1_tag != head1_tag_q) begin
        head1_since <= stall_cyc;
        head1_tag_q <= `SCB_SCOPE.head1_tag;
      end
    end
  end

  function automatic string entry_kind(input logic is_st, input logic is_atom,
                                       input logic is_fen_i, input logic is_mret,
                                       input logic is_sret, input logic is_exc,
                                       input logic is_misp);
    if (is_exc)   return "TRAP";
    if (is_mret)  return "MRET";
    if (is_sret)  return "SRET";
    if (is_fen_i) return "FENCE_I";
    if (is_atom)  return "ATOMIC";
    if (is_st)    return "STORE";
    if (is_misp)  return "BRANCH";
    return "ALU_LOAD_CSR";
  endfunction

  task automatic dump_head(input int slot, input logic v,
                           input logic [TAG_W-1:0] tag,
                           input logic done, input int unsigned since,
                           input int unsigned now_cyc);
    string kind;
    if (!v) begin
      $display("[TB][STALL]  head%0d: valid=0", slot);
    end else begin
      kind = entry_kind(`SCB_SCOPE.entry_is_store[tag],
                        `SCB_SCOPE.entry_is_atomic[tag],
                        `SCB_SCOPE.entry_is_fence_i[tag],
                        `SCB_SCOPE.entry_is_mret[tag],
                        `SCB_SCOPE.entry_is_sret[tag],
                        `SCB_SCOPE.entry_exception_flag[tag],
                        `SCB_SCOPE.entry_mispredict_flag[tag]);
      $display("[TB][STALL]  head%0d: tag=%0d kind=%s done=%b entry_exec_done=%b entry_may_flush=%b stuck_since_cycle=%0d (for %0d cycles)",
               slot, tag, kind, done,
               `SCB_SCOPE.entry_exec_done[tag],
               `SCB_SCOPE.entry_may_flush[tag],
               since, now_cyc - since);

      if (kind == "STORE" || kind == "ATOMIC") begin
        $display("[TB][STALL]   lsu: be_lsu_issue_valid=%b lsu_be_issue_ready=%b lsu_store_buffer_full=%b be_lsu_entry_ready=%b lsu_be_done_valid_q=%b lsu_be_exception_valid_q=%b lsu_be_bypass_valid_q=%b",
                 lsu_vif.be_lsu_issue_valid, lsu_vif.lsu_be_issue_ready,
                 1'b0, lsu_vif.be_lsu_writeback_ready,
                 lsu_vif.lsu_be_rob_done_valid_q, lsu_vif.lsu_be_exception_valid_q,
                 lsu_vif.lsu_be_bypass_valid_q);
        $display("[TB][STALL]   store_auth: (v5 core: SCB internals differ, dump skipped)");
        $display("[TB][STALL]   isq3: isq_valid_q=%b operand_ready=%b issue_valid=%b issue_req=%b rs1_ready_q=%b rs2_ready_q=%b fast_ready_rs1=%b fast_ready_rs2=%b FU_ready=%b",
                 `BE_SCOPE.u_ISQ_Group3.isq_valid_q,
                 `BE_SCOPE.u_ISQ_Group3.operand_ready,
                 `BE_SCOPE.u_ISQ_Group3.issue_valid,
                 `BE_SCOPE.u_ISQ_Group3.issue_req,
                 `BE_SCOPE.u_ISQ_Group3.rs1_ready_q,
                 `BE_SCOPE.u_ISQ_Group3.rs2_ready_q,
                 `BE_SCOPE.u_ISQ_Group3.fast_ready_rs1,
                 `BE_SCOPE.u_ISQ_Group3.fast_ready_rs2,
                 `BE_SCOPE.u_ISQ_Group3.FU_ready);
        $display("[TB][STALL]   dcache_to_mem: l2_req_vld=%b l2_req_ready=%b ms_drain_vld=%b evict_vld=%b ptw_req_vld=%b",
                 dc_mem_vif.l2_req_vld, dc_mem_vif.l2_req_ready,
                 dc_mem_vif.ms_drain_vld, dc_mem_vif.evict_vld, dc_mem_vif.ptw_req_vld);
      end else if (kind == "TRAP") begin
        $display("[TB][STALL]   trap: entry_exception_cause=%0d entry_exception_tval=0x%0h csr_accept=%b csr_request_valid=%b",
                 `SCB_SCOPE.entry_exception_cause[tag],
                 `SCB_SCOPE.entry_exception_tval[tag],
                 `BE_SCOPE.u_csr_unit.accept,
                 `BE_SCOPE.u_csr_unit.request_valid);
      end else if (kind == "BRANCH") begin
        $display("[TB][STALL]   branch: entry_mispredict_target_pc=0x%0h be_fe_redirect_valid=%b trap_valid=%b",
                 `SCB_SCOPE.entry_mispredict_target_pc[tag],
                 fe_vif.be_fe_redirect_valid, fe_vif.be_fe_redirect_pld.trap_valid);
      end else if (kind == "MRET" || kind == "SRET" || kind == "FENCE_I") begin
        $display("[TB][STALL]   flush_side: global_flush_late=%b be_fe_redirect_valid=%b csr_accept=%b",
                 rtl_global_flush, fe_vif.be_fe_redirect_valid, `BE_SCOPE.u_csr_unit.accept);
      end else begin
        // FU_ready of group 0/1 is an unpacked vector, so only the scalar
        // issue_valid lines are printed for every group.
        $display("[TB][STALL]   writeback: entry_rd_write_enable=%b entry_rd_idx=%0d entry_rd_is_fp=%b | isq issue_valid: g0=%b g1=%b g2=%b g3=%b",
                 `SCB_SCOPE.entry_rd_write_enable[tag],
                 `SCB_SCOPE.entry_rd_idx[tag],
                 `SCB_SCOPE.entry_rd_is_fp[tag],
                 `BE_SCOPE.u_ISQ_Group0.issue_valid,
                 `BE_SCOPE.u_ISQ_Group1.issue_valid,
                 `BE_SCOPE.u_ISQ_Group2.issue_valid,
                 `BE_SCOPE.u_ISQ_Group3.issue_valid);
      end
    end
  endtask

  task automatic dump_stall_snapshot(input int unsigned cycles, input time t_limit);
    $display("[TB][STALL] timeout at cycle %0d (%0t), global_flush_late=%b", cycles, t_limit, rtl_global_flush);
    $display("[TB][STALL]  activity: last_alloc_cycle=%0d last_commit_cycle=%0d last_fe_instr_cycle=%0d (now=%0d)",
             last_alloc_cyc, last_commit_cyc, last_fe_cyc, stall_cyc);
    dump_head(0, `SCB_SCOPE.head0_valid, `SCB_SCOPE.head0_tag,
              `SCB_SCOPE.head0_done, head0_since, stall_cyc);
    dump_head(1, `SCB_SCOPE.head1_valid, `SCB_SCOPE.head1_tag,
              `SCB_SCOPE.head1_done, head1_since, stall_cyc);
  endtask

  // ------------------------------------------------------------------
  bit sym_en = 1'b0;
  initial if ($test$plusargs("SYMTRACE")) sym_en = 1'b1;
  always @(posedge clk) if (sym_en)
    $display("[TB][CACHE] store tag=%0d pa=%h data=%h mask=%h accepted=%b sc_failed=%b",
      dc_raw_vif.ms_drain_tag, dc_raw_vif.ms_drain_pa, cache_store_aligned_data,
      dc_raw_vif.ms_drain_mask, cache_store_wmb_fire, `DC_SCOPE.isb__sc_failed_fire);


endmodule
