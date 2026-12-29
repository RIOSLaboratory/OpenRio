// [This file] cache_agent's D-side RTL service (DUT_KIND=rtl_cache / rtl_full), `included inside class cache_agent.
//
// OR_Cache RTL replaces this agent's D side (accept_issue / service_wakeup / service_store_buffer / drive_outputs no longer run;
// the LSU outputs of lsu_vif are driven by RTL instead). This section does three things, all in the negedge model phase, after be_agent advances dpi_be_phase_seq:
//   1. Model sync: on RTL events, issue the same set of calls as the original D side; the model remains the sole owner of architectural state
//        accept                     -> execute_insn; for load/LR also proc_mem_load + get_insn_rd_value (reference value saved first); for FENCE also proc_mem_req
//        ms_drain                   -> [AMO/SC: proc_mem_load] -> get_insn_pc -> store_commit -> clear_mem_reserve -> COSIM write observation
//        terminal state taken by BE -> compare; on exception compute the reference via the original agent's exception_chain and inject a trap if needed
//      [Integration revision I1] The read-side proc_mem_load is done in the accept cycle (same as the original agent): be_agent's model phase precedes this agent,
//      so an instruction depending on the load may execute in the model in the same cycle the load's terminal state is accepted; if the load has not fetched by then,
//      the model reads 0 (rv64ui-p-ld's ld→addi bypass). The value fetched in the accept cycle = memory + overlay of older in-flight stores, which under in-order
//      accept is the architectural value; on the RTL side O1 guarantees a younger store is not seen first.
//   2. CACHE_EQUIV: computes reference values in the original agent's call order and compares each transaction the RTL makes effective (done data / bypass /
//      exception cause+tval / drain order and write data / SC success / evicted lines). +CACHE_EQUIV=0 disables comparison (model sync continues).
//   3. Downstream: L2 line refill = read_mem_bank (read at response time, already including stores drained this cycle); PTW = get_priv -> translate_pte
//      (queried once each for LOAD and STORE); dirty line eviction = compared against read_mem_bank.
//   4. HTIF host mirror: the program issues a system call through tohost (e.g. printstr's write) and then polls fromhost.
//      The golden instance's HTIF host answers right after it steps that tohost store (fromhost=1, magic_mem[0]=return value,
//      tohost=0); this model instance's host answers only at the next tick after the store drains, and the DUT side has no host.
//      Handling: (a) right after a non-exit tohost store drains, write this model's tohost back to 0 so its host never answers;
//      (b) "host-owned" 8-byte words htif_owned = {fromhost (permanent), tohost and magic_mem[0] of an answered request};
//      (c) a load reading those words makes no model call at accept and be_tb_top holds its RTL done; once it is the ROB head
//          (the golden has stepped every older instruction), copy that word from the golden into this model, then do the
//          deferred execute_insn / proc_mem_load and replay the done with the model value; (d) a whole-word DUT store removes
//          the word from the set; eviction compare skips words in the set.
//      +COSIM_HTIF_SYNC=0 disables it.
  localparam int unsigned DC_L2_LAT  = 6;   // fixed line refill latency (cycles)
  localparam int unsigned DC_PTW_LAT = 4;   // fixed page table walk latency (cycles)

  bit                    dside_rtl;
  virtual orbe_dc_mem_if dc_vif;

  typedef struct {
    bit                valid;
    bit epoch;
    lsu_req_property_t prop;
    logic [63:0]       vaddr;
    int                memop;
    logic [3:0]        len;
    logic [63:0]       rs2;
    // Captured while the model still holds the instruction: a drain may land many
    // cycles later, by which time the model has evicted the per-rob metadata.
    logic [63:0]       insn_pc;
    longint unsigned   order;
    bit                exec_fail;
    bit                load_fail;     // read-side proc_mem_load failed (model already recorded the trap itself)
    bit                drained;
    bit                term;
    bit wb_seen;
    bit bypass_seen;
    bit                rd_ref_valid;
    logic [63:0]       rd_ref;
    bit                htif_defer;    // reads a host-owned word: model calls deferred to the ROB head
    bit                htif_rtl_done; // its RTL done has arrived (held)
    logic [63:0]       htif_wb_data;
    logic [63:0]       htif_bypass_data;
    bit                htif_wb_data_valid;
    bit                htif_bypass_data_valid;
    // Authorisation, i.e. the ISB entry's `auth`.  A store is authorised at issue by
    // `st_br_resolve`, otherwise by consuming a BE wakeup (CACHE_SUBMODULES_v5 §4).
    // An authorised store is non-speculative and must still commit across a flush; an
    // unauthorised one is discarded and never commits, so it never drains.
    bit                auth_at_issue;
    bit                wakeup_seen;
    // The request terminated on an exception.  Such a store is dropped inside the
    // ISB: it never reports ROB done and never produces a drain observation, so it
    // must not be parked as if a drain were still owed.
    bit                exc_taken;
  } dc_rec_t;
  dc_rec_t           dc_rec [1 << LSU_TAG_W];

  // A store-side request reports RoB done at its PA capture, well before its bytes are
  // drained, so the BE is free to retire it and reuse its tag while the bytes are still
  // in the ISB/write buffer.  The remaining obligation of such a request is only the
  // drain observation, so it moves here when a new request takes the same tag.  Keeping
  // it in `dc_rec` instead would make the next request with that tag look like a
  // duplicate issue.
  // Parked records waiting for their drain observation, ordered by program order
  // (`order`, monotonic and never reused) -- that is the identity of a store-side
  // drain.  The DUT's 1-bit epoch is only the high bit of the 5-bit age code
  // {epoch_bit, self_tag} the cache compares ages with; it wraps every 32
  // allocations of the 16-deep ROB, so the same {epoch, tag} can legitimately own
  // more than one outstanding drain.  A table keyed by {epoch, tag} aborted those
  // legal sequences (PARK_CAP / PARK_TWICE).
  typedef struct {
    lsu_tag_t          tag;
    bit                epoch;
    lsu_req_property_t prop;
    logic [63:0]       vaddr;
    logic [3:0]        len;
    logic [63:0]       rs2;
    logic [63:0]       insn_pc;
    longint unsigned   order;
    bit                exec_fail;
  } dc_drain_rec_t;
  dc_drain_rec_t     dc_park [$];

  // Oldest parked record for (tag, epoch); drain lands in program order, so the
  // lowest `order` among the matches is the one this drain belongs to.
  function automatic int find_park(lsu_tag_t t, bit e);
    int best = -1;
    foreach (dc_park[i])
      if ((dc_park[i].tag == t) && (dc_park[i].epoch == e))
        if (best < 0 || dc_park[i].order < dc_park[best].order) best = i;
    return best;
  endfunction

  // HTIF host mirror (header item 4)
  bit                htif_en;
  // Memory-mirror only mode (RTL done is not held/replayed; the DUT line is
  // refreshed by the glue).  Kept separate from htif_en, which the DUT-kind
  // glue forces off together with the old hold/replay path.
  bit                htif_mirror_en;
  longint unsigned   htif_tohost, htif_fromhost;
  bit                htif_owned [longint unsigned];         // 8-byte aligned words
  logic [(1 << LSU_TAG_W)-1:0] htif_hold_q;                 // sent to dc_vif.htif_hold by NBA at posedge
  int unsigned       htif_head_cnt;
  lsu_tag_t          htif_head_prev;
  bit                htif_rpl_pending;
  lsu_tag_t          htif_rpl_tag;
  logic [63:0]       htif_rpl_data;
  longint unsigned   htif_syncs;
  // Host-owned loads are deferred to the posedge after their accept cycle: the
  // golden model steps first (posedge #1) and the host answer lands in golden
  // memory there.  Cache runs again at posedge #2, refreshes the word into the
  // shared model, and only then executes the load.  While a defer is open, later
  // accepts in the same phase queue behind it so the model stays in order.
  lsu_tag_t          htif_defer_q [$];
  bit                htif_defer_active;
  bit                htif_wait_host;
  int unsigned       htif_defer_age;

  int unsigned       dc_l2_id  [$];
  longint unsigned   dc_l2_pa  [$];
  longint unsigned   dc_l2_due [$];
  int unsigned       dc_ptw_id  [$];
  longint unsigned   dc_ptw_vpn [$];
  longint unsigned   dc_ptw_due [$];
  longint unsigned   dc_cycle;

  bit                dq_enable;
  longint unsigned dq_wmb_line;
  longint unsigned   dq_checked, dq_excp, dq_drain, dq_evict, dq_mismatch;
  // DUT faults on accesses the reference model executed without faulting (no
  // address-range PMA on the model side); see docs/embench/README.md
  longint unsigned   dq_excp_spec;
  // Evictions whose line still carries bytes of stores the model has not been
  // told about yet; compared as soon as those stores have committed.
  // Outstanding store-authorisation permits the DUT still owes an entry.
  longint unsigned                    dc_evict_pa   [$];
  logic [params_pkg::LINE_W-1:0]    dc_evict_data [$];
  // `next_order` at the eviction cycle: the exact set of stores merged into the
  // snapshot the comparison is about.
  longint unsigned                    dc_evict_cut  [$];

  function void attach_dside(virtual orbe_dc_mem_if v, virtual or_be_lsu_if observed_lsu);
    int off;
    dc_vif    = v;
    vif = observed_lsu; // Passive sampled boundary for this real-cache service.
    dside_rtl = 1'b1;
    dc_cycle  = 0;
    dq_enable = 1'b1;
    if ($value$plusargs("CACHE_EQUIV=%d", off) && (off == 0)) begin
      dq_enable = 1'b0;
      $display("[CACHE_EQUIV] disabled by +CACHE_EQUIV=0");
    end
    dq_wmb_line = 0;
    dq_checked = 0; dq_excp = 0; dq_excp_spec = 0; dq_drain = 0; dq_evict = 0; dq_mismatch = 0;
    dc_evict_pa.delete(); dc_evict_data.delete(); dc_evict_cut.delete();
    foreach (dc_rec[t]) dc_rec[t].valid = 1'b0;
    dc_park.delete();
    dc_l2_id.delete(); dc_l2_pa.delete(); dc_l2_due.delete();
    dc_ptw_id.delete(); dc_ptw_vpn.delete(); dc_ptw_due.delete();
    dc_vif.l2_req_ready    = 1'b1;
    dc_vif.ptw_req_ready   = 1'b1;
    dc_vif.l2_resp         = 1'b0;
    dc_vif.l2_resp_id      = '0;
    dc_vif.l2_resp_data    = '0;
    dc_vif.l2_resp_err     = 1'b0;
    dc_vif.ptw_resp        = 1'b0;
    dc_vif.ptw_resp_id     = '0;
    dc_vif.ptw_resp_ppn    = '0;
    dc_vif.ptw_resp_lvl    = 2'd0;
    dc_vif.ptw_resp_rcause = '0;
    dc_vif.ptw_resp_wcause = '0;
    dc_vif.evict_ready = 1'b1;
    dc_vif.ptw_resp_pte = '0;
    dc_vif.ptw_resp_fault = 1'b0;
    dc_vif.ptw_resp_cause = '0;
    htif_attach();
    // Never hold/replay real RTL returns. Host memory support must live in
    // an external memory service, not the BE-cache glue.
    htif_en = 1'b0;
    $display("[HTIF_SYNC] RTL result replay disabled; direct BE-cache connection");
  endfunction

  function void htif_attach();
    string elf;
    int    en;
    htif_tohost   = 0;
    htif_fromhost = 0;
    htif_owned.delete();
    htif_hold_q      = '0;
    htif_head_cnt    = 0;
    htif_head_prev   = '0;
    htif_rpl_pending = 1'b0;
    htif_rpl_tag     = '0;
    htif_rpl_data    = '0;
    htif_syncs       = 0;
    dc_vif.htif_hold     = '0;
    dc_vif.htif_rpl_vld  = 1'b0;
    dc_vif.htif_rpl_tag  = '0;
    dc_vif.htif_rpl_data = '0;
    htif_en = 1'b1;
    if ($value$plusargs("COSIM_HTIF_SYNC=%d", en) && (en == 0)) htif_en = 1'b0;
    if (htif_en && $value$plusargs("ISA_ELF=%s", elf)) begin
      htif_tohost   = isa_dpi_elf_symbol(elf, "tohost");
      htif_fromhost = isa_dpi_elf_symbol(elf, "fromhost");
    end
    if ((htif_tohost == 0) || (htif_fromhost == 0)) htif_en = 1'b0;
    if (htif_en) htif_owned[htif_fromhost & ~64'h7] = 1'b1;
    htif_mirror_en = htif_en;
    $display("[HTIF_SYNC] %s tohost=0x%0h fromhost=0x%0h", htif_en ? "enabled" : "disabled",
             htif_tohost, htif_fromhost);
  endfunction

  function void dq_error(string message);
    dq_mismatch++;
    if (dq_enable) cfg.reporter.error($sformatf("[CACHE_EQUIV] %s", message));
  endfunction

  function void dside_report();
    $display("[CACHE_EQUIV] checked=%0d (excp=%0d spec_excp=%0d) drain=%0d evict=%0d mismatch=%0d%s",
             dq_checked, dq_excp, dq_excp_spec, dq_drain, dq_evict, dq_enable ? dq_mismatch : 0,
             dq_enable ? "" : " (disabled)");
    $display("[WMB_CHECK] full_lines=%0d bytes_per_line=%0d",dq_wmb_line,params_pkg::LINE_BYTES);
    $display("[COSIM][COUNTER_STORE] enabled=%0b total=%0d", cfg.counter_store_fix_en, cfg.counter_store_total);
    if (htif_en || htif_mirror_en) $display("[HTIF_SYNC] synced_loads=%0d", htif_syncs);
  endfunction

  // Glue logic records: all terminated and drained (or flushed)
  function automatic bit dside_idle();
    foreach (dc_rec[t]) if (dc_rec[t].valid) return 1'b0;
    if (dc_park.size() != 0) return 1'b0;
    return 1'b1;
  endfunction

  // Number of accepted, undrained store-side requests (same measure as the original D-side Store_Buffer occupancy, for I-side gating)
  function automatic int unsigned dside_store_pending();
    int unsigned n = 0;
    foreach (dc_rec[t])
      if (dc_rec[t].valid && req_property_is_store_side(dc_rec[t].prop) && !dc_rec[t].drained &&
          !dc_rec[t].exc_taken) n++;
    n += dc_park.size();
    return n;
  endfunction

  // Undrained store-side records that are strictly older than `cut`, i.e. the ones
  // that still have to reach the model before an eviction snapshot taken at order
  // `cut` can be compared.
  function automatic int unsigned dside_store_pending_before(longint unsigned cut);
    int unsigned n = 0;
    foreach (dc_rec[u])
      if (dc_rec[u].valid && !dc_rec[u].drained && (dc_rec[u].order < cut) &&
          req_property_is_store_side(dc_rec[u].prop)) n++;
    foreach (dc_park[u])
      if (dc_park[u].order < cut) n++;
    return n;
  endfunction

  function void dside_flush(bit is_reset);
    dc_drain_rec_t r;
    // A global flush clears the DUT's LR/SC reservation
    // (L1D_SRAM__L1D_control.sv: clear_reservation = global_flush_fire || ...),
    // so mirror that in the model.  Store-induced clearing is done inside the
    // model's storeCommit (64-byte-line granularity), not here.
    if (!is_reset && isa_dpi_clear_mem_reserve(MODEL_CORE_ID) != ISA_API_PASS)
      fail("[DC_RTL] clear_mem_reserve on flush failed");
    if (!is_reset && isa_cosim_dpi_clear_mem_reserve(MODEL_CORE_ID) != ISA_API_PASS)
      fail("[DC_RTL] clear_mem_reserve(cosim) on flush failed");
    foreach (dc_rec[t]) begin
      // A store-side request that already reached its terminal state is
      // non-speculative: the ISB keeps authorized entries across a flush and still
      // emits their drain. Discarding the record here loses that observation and
      // the later drain finds no owner, so park it exactly as the tag-reuse path
      // does.
      if (dc_rec[t].valid && req_property_is_store_side(dc_rec[t].prop) &&
          !dc_rec[t].drained)
        cfg.print_cache(3, $sformatf("[DC_RTL][FLUSH] tag=%0d vaddr=0x%0h term=%0b auth_issue=%0b wakeup=%0b",
                                     t, dc_rec[t].vaddr, dc_rec[t].term,
                                     dc_rec[t].auth_at_issue, dc_rec[t].wakeup_seen));
      // An authorised store is non-speculative and still owes its commit, so it is
      // parked and must drain.  An *unauthorised* one is speculative: BE has not
      // resolved that it cannot be flushed, this flush discards its ISB entry, and it
      // will never commit -- parking it would let it shadow a younger store that
      // reuses the tag, which is exactly what produced the false data mismatch.
      if (!is_reset && dc_rec[t].valid && dc_rec[t].term && !dc_rec[t].exc_taken &&
          req_property_is_store_side(dc_rec[t].prop) && !dc_rec[t].drained &&
          (dc_rec[t].auth_at_issue || dc_rec[t].wakeup_seen)) begin
        r.tag       = lsu_tag_t'(t);
        r.epoch     = dc_rec[t].epoch;
        r.prop      = dc_rec[t].prop;
        r.vaddr     = dc_rec[t].vaddr;
        r.len       = dc_rec[t].len;
        r.rs2       = dc_rec[t].rs2;
        r.insn_pc   = dc_rec[t].insn_pc;
        r.order     = dc_rec[t].order;
        r.exec_fail = dc_rec[t].exec_fail;
        dc_park.push_back(r);
        cfg.print_cache(3, $sformatf("[DC_RTL][PARK] tag=%0d (flush; terminal given, drain outstanding)", t));
      end
      dc_rec[t].valid = 1'b0;
    end
    if (is_reset) dc_park.delete();
    htif_hold_q      = '0;     // in-flight holds / replays are void after a flush (withdrawn by NBA at posedge)
    htif_rpl_pending = 1'b0;
    htif_head_cnt    = 0;
    htif_defer_q.delete();
    htif_defer_active = 1'b0;
    htif_wait_host = 1'b0;
    htif_defer_age = 0;
    cfg.htif_defer_pending = 1'b0;
    if (is_reset) begin
      dc_l2_id.delete(); dc_l2_pa.delete(); dc_l2_due.delete();
      dc_ptw_id.delete(); dc_ptw_vpn.delete(); dc_ptw_due.delete();
    end
  endfunction

  // ---------------------------------------------------------------------
  // Accept: execute_insn (address translation is done only once in the model; FAIL = model has recorded a trap)
  // ---------------------------------------------------------------------
  task automatic dside_accept();
    lsu_req_property_t p;
    lsu_tag_t          t;
    int                rc;
    dc_drain_rec_t     r;
    p = issue_property();
    check_payload_self_consistent(p);
    t = vif.be_lsu_issue_pld.self_tag;
    if (dc_rec[t].valid) begin
      // Legal under the v5 contract: the old request already reached its terminal state
      // and only its drain observation is outstanding.  Park it so the tag can be reused.
      //
      // Only an authorised store owes that observation.  An unauthorised one was
      // speculative: the flush discarded its ISB entry and it will never be
      // performed, so parking it would leave a record that no drain will ever
      // match, and the next store that reuses the tag would have its own drain
      // compared against this dead record's data.
      if (dc_rec[t].term && dc_rec[t].exc_taken && req_property_is_store_side(dc_rec[t].prop) &&
          !dc_rec[t].drained) begin
        // It trapped: the ISB dropped it and nothing is owed.
        cfg.print_cache(3, $sformatf("[DC_RTL][DROP] tag=%0d (terminated on an exception)", t));
      end else if (dc_rec[t].term && req_property_is_store_side(dc_rec[t].prop) &&
          !dc_rec[t].drained && !(dc_rec[t].auth_at_issue || dc_rec[t].wakeup_seen)) begin
        // Terminal, never authorised, never drained: the flush discarded it and it
        // will never be performed.  Nothing is owed, so just let the tag go.
        cfg.print_cache(3, $sformatf("[DC_RTL][DROP] tag=%0d (terminated, never authorised)", t));
      end else if (dc_rec[t].term && req_property_is_store_side(dc_rec[t].prop) && !dc_rec[t].drained) begin
        r.tag       = t;
        r.epoch     = dc_rec[t].epoch;
        r.prop      = dc_rec[t].prop;
        r.vaddr     = dc_rec[t].vaddr;
        r.len       = dc_rec[t].len;
        r.rs2       = dc_rec[t].rs2;
        r.insn_pc   = dc_rec[t].insn_pc;
        r.order     = dc_rec[t].order;
        r.exec_fail = dc_rec[t].exec_fail;
        dc_park.push_back(r);
        cfg.print_cache(3, $sformatf("[DC_RTL][PARK] tag=%0d (terminal given, drain outstanding)", t));
      end else begin
        fail($sformatf("[DC_RTL] issue tag=%0d while an earlier request with this tag is still live", t));
      end
    end
    dc_rec[t].valid        = 1'b1;
    dc_rec[t].epoch = vif.be_lsu_issue_pld.epoch_bit;
    dc_rec[t].prop         = p;
    dc_rec[t].vaddr        = vaddr_in();
    dc_rec[t].memop        = memop_in();
    dc_rec[t].len          = len_in();
    dc_rec[t].rs2          = vif.be_lsu_issue_pld.rs2_data;
    dc_rec[t].insn_pc      = isa_dpi_get_insn_pc(MODEL_CORE_ID, longint'(t));
    dc_rec[t].order        = 0;
    if (req_property_is_store_side(p)) begin
      dc_rec[t].order = next_order;
      next_order++;
    end
    dc_rec[t].exec_fail     = 1'b0;
    dc_rec[t].exc_taken     = 1'b0;
    dc_rec[t].load_fail     = 1'b0;
    dc_rec[t].drained       = 1'b0;
    dc_rec[t].term          = 1'b0;
    dc_rec[t].wb_seen = 1'b0; dc_rec[t].bypass_seen = 1'b0;
    dc_rec[t].auth_at_issue = vif.be_lsu_issue_pld.st_br_resolve || p.is_amo || p.is_sc;
    dc_rec[t].wakeup_seen   = 1'b0;
    dc_rec[t].rd_ref_valid  = 1'b0;
    dc_rec[t].rd_ref        = '0;
    dc_rec[t].htif_defer    = 1'b0;
    dc_rec[t].htif_rtl_done = 1'b0;
    dc_rec[t].htif_wb_data        = '0;
    dc_rec[t].htif_bypass_data    = '0;
    dc_rec[t].htif_wb_data_valid  = 1'b0;
    dc_rec[t].htif_bypass_data_valid = 1'b0;
    if (htif_mirror_en && req_property_is_store_side(p) &&
        ((dc_rec[t].vaddr & ~64'h7) == (htif_tohost & ~64'h7)) &&
        (dc_rec[t].len == 4'd8) && (dc_rec[t].rs2 != 64'd0) &&
        !((dc_rec[t].rs2[0] == 1'b1) && (dc_rec[t].rs2[63:56] == 8'd0)))
      htif_wait_host = 1'b1;
    // HTIF: a load reading a host-owned word defers its model calls; its RTL done is held (header item 4 (c))
    if (htif_en && p.is_load && htif_hits(dc_rec[t].vaddr, dc_rec[t].len)) begin
      dc_rec[t].htif_defer = 1'b1;
      htif_hold_q[t]       = 1'b1;
      dc_vif.htif_hold[t]  = 1'b1;   // effective immediately; withdrawn by posedge NBA
      cfg.print_cache(2, $sformatf("[HTIF_SYNC][HOLD] tag=%0d vaddr=0x%0h", t, dc_rec[t].vaddr));
      return;
    end
    if (htif_mirror_en && (p.is_load || p.is_lr || p.is_amo) &&
        htif_hits(dc_rec[t].vaddr, dc_rec[t].len)) begin
      dc_rec[t].htif_defer = 1'b1;
      htif_defer_q.push_back(t);
      htif_defer_active = 1'b1;
      cfg.htif_defer_pending = 1'b1;
      cfg.print_cache(2, $sformatf("[HTIF_SYNC][DEFER] tag=%0d vaddr=0x%0h",
                                   t, dc_rec[t].vaddr));
      return;
    end
    if (htif_defer_active) begin
      dc_rec[t].htif_defer = 1'b1;
      htif_defer_q.push_back(t);
      return;
    end
    dside_model_accept(t);
  endtask

  task automatic htif_flush_deferred();
    lsu_tag_t t;
    while (htif_defer_q.size() != 0) begin
      t = htif_defer_q.pop_front();
      if (dc_rec[t].htif_defer && !dc_rec[t].drained && !dc_rec[t].exc_taken) begin
        dside_model_accept(t);
        if (dc_rec[t].htif_wb_data_valid && dc_rec[t].htif_wb_data !== dc_rec[t].rd_ref)
          dq_error($sformatf("data mismatch tag=%0d bypass=0 RTL=0x%0h ref=0x%0h valid=%0b",
                             t, dc_rec[t].htif_wb_data, dc_rec[t].rd_ref, dc_rec[t].rd_ref_valid));
        if (dc_rec[t].htif_bypass_data_valid && dc_rec[t].htif_bypass_data !== dc_rec[t].rd_ref)
          dq_error($sformatf("data mismatch tag=%0d bypass=1 RTL=0x%0h ref=0x%0h valid=%0b",
                             t, dc_rec[t].htif_bypass_data, dc_rec[t].rd_ref, dc_rec[t].rd_ref_valid));
      end
      dc_rec[t].htif_defer = 1'b0;
    end
    htif_defer_active = 1'b0;
    htif_defer_age = 0;
    cfg.htif_defer_pending = 1'b0;
  endtask

  // Called at posedge+2 (after the golden model's #1 step).  A deferred load
  // stays queued while an older tohost store has not yet received its golden
  // host answer; this keeps the shared model in commit order.
  task automatic htif_defer_tick();
    if (!htif_defer_active)
      return;
    htif_defer_age++;
    if (htif_wait_host) begin
      if (isa_cosim_dpi_read_mem(htif_fromhost) == 64'd0)
        return;
      htif_wait_host = 1'b0;
    end
    if (htif_defer_age > 200)
      htif_wait_host = 1'b0;
    htif_flush_deferred();
  endtask

  // Model calls of the accept cycle (execute_insn; data fetch for load/LR; proc_mem_req for FENCE)
  task automatic dside_model_accept(lsu_tag_t t);
    lsu_req_property_t p;
    int                rc;
    longint unsigned   hw0, hw1;
    p  = dc_rec[t].prop;
    // HTIF mirror: the host-owned words are written by the golden host into
    // golden memory only.  Refresh them in this model before executing the
    // instruction, so proc_mem_load and get_insn_rd_value see the host answer
    // rather than the pre-answer value (the golden has already stepped the
    // older tohost store at its posedge, before this negedge phase).
    if (htif_mirror_en && (p.is_load || p.is_lr || p.is_amo)) begin
      hw0 = longint'(dc_rec[t].vaddr) & ~64'h7;
      hw1 = (longint'(dc_rec[t].vaddr) + longint'(dc_rec[t].len) - 1) & ~64'h7;
      if (htif_owned.exists(hw0)) begin
        isa_dpi_write_mem(hw0, isa_cosim_dpi_read_mem(hw0));
        htif_syncs++;
        cfg.print_cache(2, $sformatf(
            "[HTIF_SYNC][MIRROR] tag=%0d word=0x%0h value=0x%016h",
            t, hw0, isa_cosim_dpi_read_mem(hw0)));
      end
      if ((hw1 != hw0) && htif_owned.exists(hw1)) begin
        isa_dpi_write_mem(hw1, isa_cosim_dpi_read_mem(hw1));
        htif_syncs++;
        cfg.print_cache(2, $sformatf(
            "[HTIF_SYNC][MIRROR] tag=%0d word=0x%0h value=0x%016h",
            t, hw1, isa_cosim_dpi_read_mem(hw1)));
      end
    end
    rc = isa_dpi_execute_insn(MODEL_CORE_ID, longint'(t));
    if (rc == ISA_API_SKIP)
      fail($sformatf("execute_insn tag=%0d returned SKIP; the RTL sent the LSU an instruction the model judged illegal or already faulted on fetch -- decode disagreement", t));
    if ((rc != ISA_API_PASS) && (rc != ISA_API_FAIL))
      fail($sformatf("execute_insn tag=%0d returned rc=%0d", t, rc));
    dc_rec[t].exec_fail    = (rc == ISA_API_FAIL);
    if (rc == ISA_API_PASS) begin
      if (p.is_load || p.is_lr) begin
        // Original agent [FSM-1]/[FSM-2]: fetch data in the accept cycle
        rc = isa_dpi_proc_mem_load(MODEL_CORE_ID, longint'(t));

        if (rc == ISA_API_SKIP)
          fail($sformatf("proc_mem_load tag=%0d returned SKIP on the read side", t));
        dc_rec[t].load_fail = (rc == ISA_API_FAIL);
        if (rc == ISA_API_PASS) begin
          dc_rec[t].rd_ref       = isa_dpi_get_insn_rd_value(MODEL_CORE_ID, longint'(t));
          dc_rec[t].rd_ref_valid = 1'b1;
        end
      end else if (p.is_amo || p.is_sc) begin
        // The AMO value is the memory content before the modification, and the DPI
        // contract produces it in `proc_mem_load` -- `execute_insn` alone does not
        // fill `rd`.  It has to run here rather than at drain because BE receives an
        // AMO's value, its wake-up pulse and its retirement in one cycle: the terminal
        // check happens at the hand-off, well before the store drains.
        rc = isa_dpi_proc_mem_load(MODEL_CORE_ID, longint'(t));
        if (rc == ISA_API_SKIP)
          fail($sformatf("proc_mem_load tag=%0d returned SKIP on an AMO/SC", t));
        dc_rec[t].load_fail = (rc == ISA_API_FAIL);
        if (rc == ISA_API_PASS) begin
          dc_rec[t].rd_ref       = isa_dpi_get_insn_rd_value(MODEL_CORE_ID, longint'(t));
          dc_rec[t].rd_ref_valid = 1'b1;
        end
      end else if (p.is_fence || p.is_fence_i) begin
        // Original agent [FSM-3]
        rc = isa_dpi_proc_mem_req(MODEL_CORE_ID, longint'(t));
        if ((rc != ISA_API_PASS) && (rc != ISA_API_SKIP))
          fail($sformatf("proc_mem_req tag=%0d returned rc=%0d on a FENCE/FENCE.I", t, rc));
      end
    end
    cfg.print_cache(3, $sformatf("[DC_RTL][ACCEPT] tag=%0d vaddr=0x%0h exec_rc=%0d", t, dc_rec[t].vaddr, rc));
  endtask

  // ---------------------------------------------------------------------
  // HTIF host mirror (header item 4)
  // ---------------------------------------------------------------------
  function automatic bit htif_hits(logic [63:0] va, logic [3:0] len);
    longint unsigned w0, w1;
    w0 = longint'(va) & ~64'h7;
    w1 = (longint'(va) + longint'(len) - 1) & ~64'h7;
    return htif_owned.exists(w0) || htif_owned.exists(w1);
  endfunction

  // A store-side store drained (after the model's store_commit)
  function void htif_note_store(logic [63:0] vaddr, logic [63:0] data, logic [7:0] mask);
    longint unsigned w;
    logic [63:0]     v;
    w = longint'(vaddr) & ~64'h7;
    v = data;
    if ((w == (htif_tohost & ~64'h7)) && (mask == 8'hFF) && (v != 0) &&
        !((v[0] == 1'b1) && (v[63:56] == 8'd0))) begin
      // Non-exit request: this model's host must not answer by itself (the golden has answered and cleared tohost)
      isa_dpi_write_mem(htif_tohost, 64'd0);
      htif_owned[w] = 1'b1;
      if (v[63:48] == 16'd0) htif_owned[longint'(v) & ~64'h7] = 1'b1;   // system call: magic_mem[0] gets the return value
      cfg.print_cache(2, $sformatf("[HTIF_SYNC][REQ] tohost=0x%016h", v));
    end else if ((mask == 8'hFF) && htif_owned.exists(w) && (w != (htif_fromhost & ~64'h7))) begin
      htif_owned.delete(w);   // overwritten by a whole-word DUT store: all three sides agree
    end
  endfunction

  function void htif_on_store_drained(lsu_tag_t t, logic [7:0] mask);
    htif_note_store(dc_rec[t].vaddr, dc_rec[t].rs2, mask);
  endfunction

  // Run the deferred model calls; from_golden: first copy the golden's word into this model (ROB-head release),
  // otherwise call directly (exception path)
  task automatic htif_undefer(lsu_tag_t t, bit from_golden);
    longint unsigned w0, w1;
    w0 = longint'(dc_rec[t].vaddr) & ~64'h7;
    w1 = (longint'(dc_rec[t].vaddr) + longint'(dc_rec[t].len) - 1) & ~64'h7;
    if (from_golden) begin
      isa_dpi_write_mem(w0, isa_cosim_dpi_read_mem(w0));
      if (w1 != w0) isa_dpi_write_mem(w1, isa_cosim_dpi_read_mem(w1));
    end
    dc_rec[t].htif_defer = 1'b0;
    htif_hold_q[t]       = 1'b0;
    dside_model_accept(t);
    if (from_golden) begin
      htif_rpl_pending = 1'b1;
      htif_rpl_tag     = t;
      htif_rpl_data    = dc_rec[t].rd_ref;
      htif_syncs++;
      cfg.print_cache(2, $sformatf("[HTIF_SYNC][SYNC] tag=%0d vaddr=0x%0h data=0x%016h",
                                   t, dc_rec[t].vaddr, dc_rec[t].rd_ref));
    end
  endtask

  // Every non-flush cycle, after terminal handling
  task automatic htif_service();
    lsu_tag_t h, t;
    h = dc_vif.rob_head_tag;
    htif_head_cnt  = (h == htif_head_prev) ? htif_head_cnt + 1 : 1;
    htif_head_prev = h;
    // A held RTL done arrived: record it; the hold bit is withdrawn at the next posedge (after the BE samples)
    if (dc_vif.rtl_done_vld === 1'b1) begin
      t = dc_vif.rtl_done_tag;
      if (dc_rec[t].valid && dc_rec[t].htif_defer) begin
        dc_rec[t].htif_rtl_done = 1'b1;
        htif_hold_q[t]          = 1'b0;
      end
    end
    // The replay was presented this cycle (no RTL terminal this cycle): this cycle's terminal handling has
    // already compared it as usual, so withdraw it
    if (htif_rpl_pending && (dc_vif.htif_rpl_vld === 1'b1) &&
        (vif.lsu_be_rob_done_valid === 1'b1) && (vif.lsu_be_rob_done_tag == htif_rpl_tag) &&
        (dc_vif.rtl_done_vld !== 1'b1) && (dc_vif.rtl_exc_vld !== 1'b1))
      htif_rpl_pending = 1'b0;
    // Release at the ROB head: RTL done already arrived, head stable for two cycles (the golden has stepped
    // every older instruction)
    if (!htif_rpl_pending && dc_rec[h].valid && dc_rec[h].htif_defer && dc_rec[h].htif_rtl_done &&
        (htif_head_cnt >= 2))
      htif_undefer(h, 1'b1);
  endtask

  // posedge drive phase: hold bits and replay sent by NBA (the BE samples the old values on the same edge)
  task automatic dside_htif_drive();
    dc_vif.htif_hold     <= htif_hold_q;
    dc_vif.htif_rpl_vld  <= htif_rpl_pending;
    dc_vif.htif_rpl_tag  <= htif_rpl_tag;
    dc_vif.htif_rpl_data <= htif_rpl_data;
  endtask

  // ---------------------------------------------------------------------
  // Drain of a record whose tag the BE has already reused (see `dc_park`).
  // ---------------------------------------------------------------------
  // Architectural store update: compare actual post-edge WMB storage with
  // model memory after store_commit. Every byte, including untouched bytes,
  // must match. Failed SC has no write and therefore no resulting-line check.
  task automatic dside_check_wmb_line();
    byte unsigned expected [0:params_pkg::LINE_BYTES-1];
    longint unsigned trap, pa;
    int rc;
    if (dc_vif.ms_drain_io) begin
      if (dc_vif.wmb_check_valid) dq_error("uncached IO store unexpectedly wrote WMB");
      return;
    end
    if (dc_vif.ms_drain_kind == 2'd2 && !dc_vif.ms_drain_sc_ok) begin
      if (dc_vif.wmb_check_valid) dq_error("failed SC unexpectedly wrote WMB");
      return;
    end
    if (!dc_vif.wmb_check_valid) begin
      dq_error("architectural write has no post-edge WMB line observation");
      return;
    end
    if (dc_vif.wmb_stored_pa_line !== dc_vif.wmb_expected_pa_line)
      dq_error($sformatf("WMB line address mismatch tag=%0d stored=0x%0h accepted=0x%0h",
        dc_vif.ms_drain_tag,dc_vif.wmb_stored_pa_line,dc_vif.wmb_expected_pa_line));
    pa = longint'(dc_vif.wmb_expected_pa_line) << $clog2(params_pkg::LINE_BYTES);
    rc = isa_dpi_read_mem_bank(pa,params_pkg::LINE_BYTES,expected,trap);
    if (rc!=ISA_API_PASS) fail("WMB expected line is unreadable in model memory");
    for (int b=0;b<params_pkg::LINE_BYTES;b++)
      if (dc_vif.wmb_stored_line[8*b+:8] !== expected[b]) begin
        dq_error($sformatf("WMB line mismatch tag=%0d pa=0x%0h byte=%0d stored=0x%02h expected=0x%02h",
          dc_vif.ms_drain_tag,pa,b,dc_vif.wmb_stored_line[8*b+:8],expected[b]));
        return;
      end
    dq_wmb_line++;
  endtask

  // ---------------------------------------------------------------------
  // Route-2 counter-store fix (see docs/COSIM_COUNTERS.md)
  //
  // The reference advances one instruction per commit, so at this drain point an
  // older instruction that produced the store data may not have executed yet.
  // When it read mcycle/cycle, the model memory image would keep a value the DUT
  // never had.  The environment injects the DUT's retired counter value into the
  // model (inject_counter_csr); here the same value's store image is closed by
  // writing the DUT's own bytes -- only when they equal an injected value.
  // ---------------------------------------------------------------------
  bit                counter_lines[longint unsigned];

  function automatic bit counter_store_match(logic [63:0] data, logic [3:0] len);
    logic [63:0] m;
    m = (len >= 4'd8) ? '1 : ((64'd1 << (8*len)) - 64'd1);
    foreach (cfg.injected_counter_vals[i])
      if ((cfg.injected_counter_vals[i] & m) === (data & m)) return 1'b1;
    return 1'b0;
  endfunction

  task automatic counter_store_patch(lsu_tag_t t, logic [63:0] vaddr, logic [3:0] len,
                                     logic [63:0] data);
    logic [63:0] wa, old_w, m, new_w, shift;
    longint unsigned line;
    bit              hit;
    if (!cfg.counter_store_fix_en) return;
    line = vaddr >> 6;
    hit  = counter_store_match(data, len);
    if (hit) counter_lines[line] = 1'b1;
    // Also patch later stores to a line that already carried an injected counter
    // value: the stop_cycle / stop_instret stores drain before their own CSR read
    // commits, so their value is not in the injected list yet.
    if (!hit && !counter_lines.exists(line)) return;
    if ($test$plusargs("CORRUPT_STORE")) data = data ^ 64'd1;
    wa    = vaddr & ~64'h7;
    shift = {56'd0, vaddr[2:0]} << 3;
    m     = ((len >= 4'd8) ? '1 : ((64'd1 << (8*len)) - 64'd1)) << shift;
    old_w = isa_cosim_dpi_read_mem(wa);
    new_w = (old_w & ~m) | ((data << shift) & m);
    isa_dpi_write_mem(wa, new_w);
    cfg.counter_store_total++;
    cfg.print_cache(1, $sformatf(
        "[COSIM][COUNTER_STORE] tag=%0d pa=0x%0h len=%0d dut=0x%0h model=0x%0h",
        t, vaddr, len, data, (old_w >> shift)));
  endtask

  task automatic dside_drain_parked(int idx);
    int          rc;
    lsu_tag_t    t;
    logic [7:0]  mask;
    logic [63:0] p_vaddr, p_rs2;
    bit          p_store;
    t = dc_park[idx].tag;
    p_vaddr = dc_park[idx].vaddr;
    p_rs2   = dc_park[idx].rs2;
    p_store = dc_park[idx].prop.is_store;
    if (dc_vif.ms_drain_epoch != dc_park[idx].epoch)
      fail($sformatf("parked write owner epoch mismatch tag=%0d",t));
    // `u != t`: dc_rec[t] is the tag's *current* holder, not a predecessor of the
    // parked record.  The other two landing-order checks already carry this guard;
    // without it, a freshly accepted store that happens to reuse the tag trips the
    // check against its own parked predecessor.
    foreach (dc_rec[u])
      if ((u != t) && dc_rec[u].valid && req_property_is_store_side(dc_rec[u].prop) &&
          !dc_rec[u].drained && (dc_rec[u].order < dc_park[idx].order))
        dq_error($sformatf("drain tag=%0d passes older store-side tag=%0d", t, u));
    foreach (dc_park[u])
      if ((u != idx) && (dc_park[u].order < dc_park[idx].order))
        dq_error($sformatf("drain tag=%0d passes older parked store-side tag=%0d", t, u));
    if (dc_park[idx].exec_fail)
      dq_error($sformatf("drain tag=%0d whose execute_insn failed in the model", t));
    if ((dc_vif.ms_drain_kind == 2'd0) != dc_park[idx].prop.is_store ||
        (dc_vif.ms_drain_kind == 2'd1)   != dc_park[idx].prop.is_amo   ||
        (dc_vif.ms_drain_kind == 2'd2)    != dc_park[idx].prop.is_sc)
      dq_error($sformatf("drain tag=%0d kind=%0d disagrees with the request class", t, dc_vif.ms_drain_kind));

    mask = 8'hFF >> (8 - dc_park[idx].len);
    if ((dc_park[idx].prop.is_store || (dc_park[idx].prop.is_sc && dc_vif.ms_drain_sc_ok)) &&
        ((dc_vif.ms_drain_data ^ dc_park[idx].rs2) &
         {{8{mask[7]}}, {8{mask[6]}}, {8{mask[5]}}, {8{mask[4]}},
          {8{mask[3]}}, {8{mask[2]}}, {8{mask[1]}}, {8{mask[0]}}}) != '0)
      dq_error($sformatf("drain tag=%0d (parked) write data 0x%016h, issued 0x%016h",
                         t, dc_vif.ms_drain_data, dc_park[idx].rs2));

    rc = isa_dpi_store_commit(MODEL_CORE_ID);
    if (rc != ISA_API_PASS)
      dq_error($sformatf("drain tag=%0d: store_commit rc=%0d (model refused the store the RTL landed)", t, rc));
    if (dc_park[idx].prop.is_store)
      counter_store_patch(t, dc_park[idx].vaddr, dc_park[idx].len, dc_vif.ms_drain_data);

    if (ob_cosim_vif.mem_store_commit_valid === 1'b1)
      fail("more than one store commit was produced in one cache observation phase");
    ob_cosim_vif.mem_store_commit_valid    = 1'b1;
    ob_cosim_vif.mem_store_commit_order    = dc_park[idx].order;
    ob_cosim_vif.mem_store_commit_vaddr    = dc_park[idx].vaddr;
    ob_cosim_vif.mem_store_commit_data     = dc_park[idx].rs2;
    ob_cosim_vif.mem_store_commit_mask     = mask;
    ob_cosim_vif.mem_store_commit_pc       = dc_park[idx].insn_pc;
    ob_cosim_vif.mem_store_commit_rob_idx  = 64'(t);
    ob_cosim_vif.mem_store_commit_terminal = (isa_dpi_is_to_exit() != 0);

    dc_park.delete(idx);
    dside_check_wmb_line();
    if (htif_mirror_en && p_store)
      htif_note_store(p_vaddr, p_rs2, mask);
    dq_drain++;
    cfg.print_cache(3, $sformatf("[DC_RTL][DRAIN] tag=%0d kind=%0d (parked)", t, dc_vif.ms_drain_kind));
  endtask

  // ---------------------------------------------------------------------
  // Drain = model store_commit moment (same order as the original agent's [FSM-9] / [FSM-10])
  // ---------------------------------------------------------------------
  task automatic dside_drain();
    lsu_tag_t        t;
    int              rc;
    int              pidx;
    logic [63:0]     store_pc;
    logic [7:0]      mask;
    bit              model_sc_ok;
    t = dc_vif.ms_drain_tag;
    pidx = find_park(t, dc_vif.ms_drain_epoch);
    if (pidx >= 0) begin
      dside_drain_parked(pidx);
      return;
    end
    if (!dc_rec[t].valid || !req_property_is_store_side(dc_rec[t].prop) || dc_rec[t].drained) begin
      dq_error($sformatf("drain tag=%0d has no live, undrained store-side request (rec: valid=%0b term=%0b drained=%0b store=%0b; parked=%0d)",
                         t, dc_rec[t].valid, dc_rec[t].term, dc_rec[t].drained,
                         req_property_is_store_side(dc_rec[t].prop), dc_park.size()));
      return;
    end
    if (dc_vif.ms_drain_epoch != dc_rec[t].epoch)
      fail($sformatf("write owner epoch mismatch tag=%0d",t));
    // Landing order = program order: there must be no older undrained store-side request (including one that already reported an exception and is stuck at the head)
    foreach (dc_rec[u])
      if ((u != t) && dc_rec[u].valid && req_property_is_store_side(dc_rec[u].prop) &&
          !dc_rec[u].drained && (dc_rec[u].order < dc_rec[t].order))
        dq_error($sformatf("drain tag=%0d passes older store-side tag=%0d", t, u));
    if (dc_rec[t].exec_fail)
      dq_error($sformatf("drain tag=%0d whose execute_insn failed in the model", t));
    if ((dc_vif.ms_drain_kind == 2'd0) != dc_rec[t].prop.is_store ||
        (dc_vif.ms_drain_kind == 2'd1)   != dc_rec[t].prop.is_amo   ||
        (dc_vif.ms_drain_kind == 2'd2)    != dc_rec[t].prop.is_sc)
      dq_error($sformatf("drain tag=%0d kind=%0d disagrees with the request class", t, dc_vif.ms_drain_kind));

    if (!dc_rec[t].prop.is_store) begin
      // An AMO already ran its model calls at accept; running them again would apply
      // the read-modify-write a second time.  An SC's outcome is only decided here.
      if (!dc_rec[t].rd_ref_valid) begin
        rc = isa_dpi_proc_mem_load(MODEL_CORE_ID, longint'(t));
        if (rc != ISA_API_PASS)
          dq_error($sformatf("AMO/SC tag=%0d drained by RTL but proc_mem_load rc=%0d", t, rc));
      end
      if (!dc_rec[t].rd_ref_valid) begin
        dc_rec[t].rd_ref       = isa_dpi_get_insn_rd_value(MODEL_CORE_ID, longint'(t));
        dc_rec[t].rd_ref_valid = 1'b1;
      end
      if (dc_rec[t].prop.is_sc) begin
        model_sc_ok = (dc_rec[t].rd_ref == 64'd0);
        if (model_sc_ok != dc_vif.ms_drain_sc_ok)
          dq_error($sformatf("SC tag=%0d RTL success=%0b model success=%0b", t, dc_vif.ms_drain_sc_ok, model_sc_ok));
      end
    end
    mask = 8'hFF >> (8 - dc_rec[t].len);
    if ((dc_rec[t].prop.is_store || (dc_rec[t].prop.is_sc && dc_vif.ms_drain_sc_ok)) &&
        ((dc_vif.ms_drain_data ^ dc_rec[t].rs2) & {{8{mask[7]}}, {8{mask[6]}}, {8{mask[5]}}, {8{mask[4]}},
                                                    {8{mask[3]}}, {8{mask[2]}}, {8{mask[1]}}, {8{mask[0]}}}) != '0)
      dq_error($sformatf("drain tag=%0d write data 0x%016h, issued 0x%016h", t, dc_vif.ms_drain_data, dc_rec[t].rs2));

    store_pc = dc_rec[t].insn_pc;
    rc = isa_dpi_store_commit(MODEL_CORE_ID);
    if (rc != ISA_API_PASS)
      dq_error($sformatf("drain tag=%0d: store_commit rc=%0d (model refused the store the RTL landed)", t, rc));
    if (dc_rec[t].prop.is_store)
      counter_store_patch(t, dc_rec[t].vaddr, dc_rec[t].len, dc_vif.ms_drain_data);

    // COSIM write observation: fields identical to the original agent's publish_store_commit
    if (ob_cosim_vif.mem_store_commit_valid === 1'b1)
      fail("more than one store commit was produced in one cache observation phase");
    ob_cosim_vif.mem_store_commit_valid    = 1'b1;
    ob_cosim_vif.mem_store_commit_order    = dc_rec[t].order;
    ob_cosim_vif.mem_store_commit_vaddr    = dc_rec[t].vaddr;
    ob_cosim_vif.mem_store_commit_data     = dc_rec[t].rs2;
    ob_cosim_vif.mem_store_commit_mask     = mask;
    ob_cosim_vif.mem_store_commit_pc       = store_pc;
    ob_cosim_vif.mem_store_commit_rob_idx  = 64'(t);
    ob_cosim_vif.mem_store_commit_terminal = (isa_dpi_is_to_exit() != 0);

    dc_rec[t].drained = 1'b1;
    // Terminal-before-drain is the normal order for a store in v5, so `dside_terminal`
    // could not release this record at the time it fired.  Release it here instead;
    // otherwise the record stays live forever and the BE hits a false duplicate on the
    // next request that reuses the tag.
    if (dc_rec[t].term) dc_rec[t].valid = 1'b0;
    dside_check_wmb_line();
    if (htif_mirror_en && dc_rec[t].prop.is_store) htif_on_store_drained(t, mask);
    dq_drain++;
    cfg.print_cache(3, $sformatf("[DC_RTL][DRAIN] tag=%0d kind=%0d", t, dc_vif.ms_drain_kind));
  endtask

  // ---------------------------------------------------------------------
  // Terminal state accepted by BE: complete the original agent's read-side calls, compute the reference value and compare
  // ---------------------------------------------------------------------
  task automatic dside_data(input lsu_tag_t t, input logic [63:0] value, input bit bypass);
    if (!dc_rec[t].valid || !req_property_is_read_side(dc_rec[t].prop)) begin
      dq_error($sformatf("data channel without live read tag=%0d bypass=%0b",t,bypass));
      return;
    end
    if ((bypass && dc_rec[t].bypass_seen) || (!bypass && dc_rec[t].wb_seen))
      dq_error($sformatf("duplicate data channel tag=%0d bypass=%0b",t,bypass));
    if (dc_rec[t].htif_defer) begin
      if (bypass) begin
        dc_rec[t].htif_bypass_data = value;
        dc_rec[t].htif_bypass_data_valid = 1'b1;
      end else begin
        dc_rec[t].htif_wb_data = value;
        dc_rec[t].htif_wb_data_valid = 1'b1;
      end
      if (bypass) dc_rec[t].bypass_seen=1'b1;
      else dc_rec[t].wb_seen=1'b1;
      return;
    end
    if (!dc_rec[t].rd_ref_valid || value !== dc_rec[t].rd_ref)
      dq_error($sformatf("data mismatch tag=%0d bypass=%0b RTL=0x%0h ref=0x%0h valid=%0b",t,bypass,value,dc_rec[t].rd_ref,dc_rec[t].rd_ref_valid));
    if (bypass) dc_rec[t].bypass_seen=1'b1;
    else dc_rec[t].wb_seen=1'b1;
  endtask

  task automatic dside_terminal(input lsu_tag_t t, input bit is_exc);
    int              rc;
    bit              st_side, rd_side;
    logic [63:0]     ref_data;
    lsu_cause_t      ref_cause;
    logic [63:0]     ref_tval;
    byte unsigned    md_trap_valid;
    longint unsigned md_trap_cause, md_trap_tval;

    if (!dc_rec[t].valid || dc_rec[t].term) begin
      dq_error($sformatf("terminal for tag=%0d that has no live request (live=%0b term=%0b | exc_v=%0b exc_tag=%0d | wb_v=%0b wb_tag=%0d | done_v=%0b done_tag=%0d | byp_v=%0b byp_tag=%0d)",
                         t, dc_rec[t].valid, dc_rec[t].term,
                         vif.lsu_be_exception_valid, vif.lsu_be_exception_pld.lsu_be_exception_tag,
                         vif.lsu_be_writeback_valid, vif.lsu_be_writeback_pld.lsu_be_writeback_tag,
                         vif.lsu_be_rob_done_valid, vif.lsu_be_rob_done_tag,
                         vif.lsu_be_bypass_valid, vif.lsu_be_bypass_pld.lsu_be_bypass_tag));
      return;
    end
    st_side = req_property_is_store_side(dc_rec[t].prop);
    rd_side = req_property_is_read_side(dc_rec[t].prop);
    dq_checked++;

    if (!is_exc) begin
      if (rd_side && (!dc_rec[t].wb_seen || !dc_rec[t].bypass_seen))
        dq_error($sformatf("ROB done before read channels tag=%0d",t));
      ref_data = '0;
      if (dc_rec[t].prop.is_fence || dc_rec[t].prop.is_fence_i || dc_rec[t].prop.is_sfence) begin
        ref_data = '0;
      end else if (!st_side) begin
        if (dc_rec[t].exec_fail || dc_rec[t].load_fail)
          dq_error($sformatf("tag=%0d vaddr=0x%0h: RTL done but the model faulted (execute_fail=%0b load_fail=%0b)",
                             t, dc_rec[t].vaddr, dc_rec[t].exec_fail, dc_rec[t].load_fail));
        else
          ref_data = dc_rec[t].rd_ref;
      end else begin
        // Under the v5 contract a store-side request reports ROB done at PA capture,
        // which is *before* its bytes are drained: PA is the last fault point, so the
        // early done is final.  Drain is therefore checked when the record is released
        // (a store record stays live until it has drained), not here.
        ref_data = dc_rec[t].prop.is_store ? 64'd0 : dc_rec[t].rd_ref;
      end
      // Data/bypass are checked independently when each channel fires.
      cfg.print_cache(3, $sformatf("[DC_RTL][DONE] tag=%0d", t));
    end else begin
      // A read-side fault on an access the reference model executed successfully.
      // The model has no address-range PMA map, so anything outside the DUT's PMA
      // window reads fine there.  Such a fault can also be purely speculative: a
      // mispredicted branch carries the request into the LSU and the ROB squashes
      // it a cycle later (benchmark sglib-combined does exactly this).  Failing here rejects a
      // correct design, and exception_chain() would inject a trap the program
      // never takes.  Count it, release the record, and leave the architectural
      // decision to be_agent, which already fails with "DUT trapped but the model
      // executed it without a trap" when such an exception really retires.
      if (!st_side && !dc_rec[t].exec_fail && !dc_rec[t].load_fail) begin
        dq_excp_spec++;
        cfg.print_cache(2, $sformatf("[DC_RTL][EXCEPTION_SPEC] tag=%0d vaddr=0x%0h cause=%0d tval=0x%0h (model passed; ROB decides)",
                                     t, dc_rec[t].vaddr,
                                     vif.lsu_be_exception_pld.lsu_be_exception_cause,
                                     vif.lsu_be_exception_pld.lsu_be_exception_tval));
        dc_rec[t].term  = 1'b1;
        dc_rec[t].valid = 1'b0;
        return;
      end
      dq_excp++;
      if (st_side && dc_rec[t].exec_fail &&
          (isa_dpi_get_execute_metadata(MODEL_CORE_ID, longint'(t), md_trap_valid, md_trap_cause, md_trap_tval) == ISA_API_PASS) &&
          (md_trap_valid != 0)) begin
        // Original agent [FSM-7]: the model already recorded a trap when execute failed; take the model's actual code
        ref_cause = lsu_cause_t'(md_trap_cause);
        ref_tval  = md_trap_tval;
      end else begin
        // The read-side "RTL raised an exception but the model access passed" case is
        // handled above (speculative faults are counted, not failed).
        // Original agent [FSM-2] / store-side failure branch: exception_chain computes cause/tval, injecting a trap if the model has not recorded one
        exception_chain(longint'(t), dc_rec[t].vaddr, dc_rec[t].memop, dc_rec[t].len, st_side, ref_cause, ref_tval);
      end
      if ((vif.lsu_be_exception_pld.lsu_be_exception_cause !== ref_cause) || (vif.lsu_be_exception_pld.lsu_be_exception_tval !== ref_tval))
        dq_error($sformatf("tag=%0d vaddr=0x%0h exception cause=%0d tval=0x%0h, reference cause=%0d tval=0x%0h",
                           t, dc_rec[t].vaddr, vif.lsu_be_exception_pld.lsu_be_exception_cause, vif.lsu_be_exception_pld.lsu_be_exception_tval,
                           ref_cause, ref_tval));

      cfg.print_cache(2, $sformatf("[DC_RTL][EXCEPTION] tag=%0d cause=%0d tval=0x%0h",
                                   t, vif.lsu_be_exception_pld.lsu_be_exception_cause, vif.lsu_be_exception_pld.lsu_be_exception_tval));
      dc_rec[t].exc_taken = 1'b1;
    end
    dc_rec[t].term = 1'b1;
    // Store-side requests that reported an exception are kept until flush (original agent: fault records do not retire), for the landing-order check
    if (!st_side || dc_rec[t].drained) dc_rec[t].valid = 1'b0;
  endtask

  // Model phase of a non-flush cycle: drain → accept → terminal state
  //
  // The drain comes first whenever the draining request already has a record.  A
  // store leaves the write buffer and a younger read-side request is accepted in the
  // very same cycle -- the ISB / write buffer emptiness that lets a serializing AMO
  // through is created by that very commit.  The DUT already ordered them, so the
  // model must see the store's bytes before it executes the younger AMO or load;
  // applying them the other way round makes the reference read stale memory and the
  // AMO's `rd` (the memory value) disagrees while the DUT is right.
  //
  // A drain whose record does not exist yet (same-cycle accept of that very store)
  // is left to the second call below, after the accept created it.
  // Names of the store-side records still waiting for their authorisation.
  function automatic string unauth_list();
    string r;
    r = "";
    foreach (dc_rec[u])
      if (dc_rec[u].valid && !dc_rec[u].drained && dc_rec[u].prop.is_store &&
          !dc_rec[u].auth_at_issue && !dc_rec[u].wakeup_seen)
        r = {r, $sformatf(" [tag%0d ord%0d]", u, dc_rec[u].order)};
    return r;
  endfunction

  // CACHE_SUBMODULES_v5 §4: "The wakeup signal from BE targets the oldest valid,
  // unauthorized plain store in the ISB, even if it is not the head."  Records are in
  // program order, so that is the unauthorised plain store with the smallest `order`.
  // A pulse is a *permit*, not a same-cycle event: the cache keeps an outstanding
  // count and consumes one permit per entry, oldest first, whenever an
  // unauthorised plain store is present.  A pulse that arrives while nothing older
  // waits, or while the entry does not exist yet, is therefore not lost -- it is
  // spent later.  The reference model has to keep the same books, otherwise it
  // disagrees with the DUT about *which* record is authorised, and the flush
  // handling then parks the wrong one.
  task automatic dside_wakeup_authorize();
    lsu_tag_t t;
    if (!vif.be_lsu_wakeup_valid) return;
    t = vif.be_lsu_wakeup_tag;
    if (!dc_rec[t].valid || dc_rec[t].exc_taken || dc_rec[t].wakeup_seen)
      fail($sformatf("[DC_RTL] unmatched/duplicate tagged authorization tag=%0d",t));
    dc_rec[t].wakeup_seen = 1'b1;
  endtask

  // Observe a drain presented on a flush cycle.  The DUT's write buffer commits
  // its head on the cycle it becomes head, flush or not, so the store-commit
  // observation can land on a cycle where the flush branch runs instead of
  // `dside_phase`.  Nothing else may be observed there -- the DUT suppresses every
  // other terminal during a flush -- so this only handles the drain.
  task automatic dside_observe_drain();
    clear_store_commit_observation();
    if (dc_vif.ms_drain_vld === 1'b1) dside_drain();
  endtask

  task automatic dside_phase();
    bit drained_first;
    dside_wakeup_authorize();
    drained_first = 1'b0;
    if (dc_vif.ms_drain_vld === 1'b1) begin
      if ((find_park(dc_vif.ms_drain_tag, dc_vif.ms_drain_epoch) >= 0) || dc_rec[dc_vif.ms_drain_tag].valid) begin
        dside_drain();
        drained_first = 1'b1;
      end
    end
    if ((vif.be_lsu_issue_valid === 1'b1) && (vif.lsu_be_issue_ready === 1'b1)) dside_accept();
    // A drain that had no record yet belongs to the request accepted just above.
    // `drained_first` is latched because a completed drain clears the record, which
    // would otherwise make this second test fire a second time for the same tag.
    if ((dc_vif.ms_drain_vld === 1'b1) && !drained_first) dside_drain();
    if (vif.lsu_be_writeback_valid && vif.be_lsu_writeback_ready)
      dside_data(vif.lsu_be_writeback_pld.lsu_be_writeback_tag,
                 vif.lsu_be_writeback_pld.lsu_be_writeback_data,1'b0);
    if (vif.lsu_be_bypass_valid)
      dside_data(vif.lsu_be_bypass_pld.lsu_be_bypass_tag,
                 vif.lsu_be_bypass_pld.lsu_be_bypass_data,1'b1);
    // A load with deferred model calls that terminates with an exception: run the model calls first
    // (without the golden value), then compare as usual
    if (htif_en && (vif.lsu_be_exception_valid === 1'b1) &&
        dc_rec[vif.lsu_be_exception_pld.lsu_be_exception_tag].valid && dc_rec[vif.lsu_be_exception_pld.lsu_be_exception_tag].htif_defer)
      htif_undefer(vif.lsu_be_exception_pld.lsu_be_exception_tag, 1'b0);
    if ((vif.lsu_be_rob_done_valid === 1'b1) || (vif.lsu_be_exception_valid === 1'b1)) begin
      if (vif.lsu_be_rob_done_valid) dside_terminal(vif.lsu_be_rob_done_tag,1'b0);
      if (vif.lsu_be_exception_valid) dside_terminal(vif.lsu_be_exception_pld.lsu_be_exception_tag,1'b1);
    end
    if (htif_en) htif_service();
  endtask

  // ---------------------------------------------------------------------
  // Downstream: refill / PTW / eviction check (every cycle, including flush cycles; cleared during reset)
  // ---------------------------------------------------------------------
  // Read-only physical page walk: the cache owns access permissions and A/D
  // decisions. Never turn a LOAD-query permission failure into a STORE walk fault.
  function automatic void dside_ptw_query(input longint unsigned vpn,
      output logic [63:0] pte, output logic [1:0] lvl,
      output logic fault, output logic [4:0] cause);
    byte unsigned bytes8 [0:7];
    longint unsigned table_pa, pte_pa, trap;
    int rc, root;
    pte='0; lvl='0; fault=1'b0; cause='0;
    root=2;
    if (dc_vif.csr_satp[63:60] != 4'd8)
      fail("[DC_RTL][PTW] walk request outside supported paged modes");
    table_pa={8'b0,dc_vif.csr_satp[43:0],12'b0};
    for (int level=root;level>=0;level--) begin
      pte_pa=table_pa+(((vpn>>(9*level)) & 64'h1ff)<<3);
      rc=isa_dpi_read_mem_bank(pte_pa,8,bytes8,trap);
      lvl=2'(level);
      if (rc!=ISA_API_PASS) begin
        fault=1'b1; cause=5'd5; return;
      end
      for(int j=0;j<8;j++) pte[8*j+:8]=bytes8[j];
      if (!pte[0] || (!pte[1] && pte[2]) || pte[63:54]!='0 ||
          pte[1] || pte[3] || level==0) return;
      // Reserved non-leaf U/A/D bits cannot be ignored on the way to a leaf.
      if (pte[4] || pte[6] || pte[7]) begin
        pte='0; return; // invalid raw PTE: DTLB chooses load/store page-fault cause
      end
      table_pa={8'b0,pte[53:10],12'b0};
    end
  endfunction

  // ---------------------------------------------------------------------
  // Evicted-line comparison against model memory.
  //
  // Byte-for-byte, exactly as before, but factored out so it can run at eviction
  // time or later (see `dside_mem_service`): a dirty line may already hold bytes
  // of stores whose commit the model has not seen, and only waiting for those
  // stores to land makes model memory the reference this check needs.
  // ---------------------------------------------------------------------
  function void dside_evict_compare(longint unsigned epa, logic [params_pkg::LINE_W-1:0] data);
    byte unsigned    line [0:params_pkg::LINE_BYTES-1];
    longint unsigned trap;
    int              rc;
    rc = isa_dpi_read_mem_bank(epa, params_pkg::LINE_BYTES, line, trap);
    if (rc != ISA_API_PASS) begin
      dq_error($sformatf("evicted line pa=0x%016h is not readable in the model", epa));
      return;
    end
    for (int i = 0; i < params_pkg::LINE_BYTES; i++)
      // Host-owned words: the DUT line holds the pre-answer value, the model was synced to the golden (header item 4 (d))
      if (!((htif_en || htif_mirror_en) && htif_owned.exists((epa + longint'(i)) & ~64'h7)) &&
          (data[8*i +: 8] !== line[i])) begin
        dq_error($sformatf("evicted line pa=0x%016h byte %0d = 0x%02h, model memory 0x%02h",
                           epa, i, data[8*i +: 8], line[i]));
        break;
      end
  endfunction

  function void dside_mem_service();
    byte unsigned    line [0:params_pkg::LINE_BYTES-1];
    longint unsigned trap;
    int              rc;
    logic [params_pkg::LINE_W-1:0] data;
    logic [63:0] raw_pte;
    logic walk_fault;
    logic [4:0] walk_cause;
    logic [1:0]           lvl;
    logic [4:0]                      rcause, wcause;
    longint unsigned                 epa;

    if (dc_vif.io_req_vld) fail($sformatf("[DC_RTL][IO] unexpected request pa=0x%0h type=%0d; IO service outside initial scope",dc_vif.io_req_pa,dc_vif.io_req_type));
    dc_cycle++;
    dc_vif.l2_resp  = 1'b0;
    dc_vif.ptw_resp = 1'b0;
    if (dc_vif.rst_n !== 1'b1) begin
      dside_flush(1'b1);
      return;
    end

    if (dc_vif.l2_req_vld) begin
      dc_l2_id.push_back(dc_vif.l2_req_id);
      dc_l2_pa.push_back(longint'(dc_vif.l2_req_pa_line) << $clog2(params_pkg::LINE_BYTES));
      dc_l2_due.push_back(dc_cycle + DC_L2_LAT);
    end
    if (dc_vif.ptw_req_vld) begin
      dc_ptw_id.push_back(dc_vif.ptw_req_id);
      dc_ptw_vpn.push_back(longint'(dc_vif.ptw_req_vpn));
      dc_ptw_due.push_back(dc_cycle + DC_PTW_LAT);
    end

    // Eviction: the next level has already been updated by store_commit, so the evicted line must match model memory.
    //
    // The line image is frozen when the cache allocates the eviction; the model
    // learns a store only when the store's drain arrives (the WMB accept).  A store
    // whose issue was accepted before the eviction and whose drain lands after it
    // is NOT in the snapshot, even though its `order` is below the `next_order`
    // seen when the eviction is observed.  Waiting for such stores to drain (the
    // previous `cut = next_order`) pushed them into the model and compared them
    // against a line that predated them -- the evicted-line false mismatch of
    // mem_s100369 (2026-12-15).  Comparing on arrival instead keeps the model at
    // the state the snapshot was taken in: `cut = 0` makes
    // `dside_store_pending_before(0)` zero, so the snapshot is compared in the same
    // call that observes it.
    if (dc_vif.evict_vld) begin
      epa = longint'(dc_vif.evict_pa_line) << $clog2(params_pkg::LINE_BYTES);
      dq_evict++;
      dc_evict_pa.push_back(epa);
      dc_evict_data.push_back(dc_vif.evict_data);
      dc_evict_cut.push_back(0);
      cfg.print_cache(3, $sformatf("[DC_RTL][EVICT] pa=0x%0h cut=%0d pending=%0d", epa, next_order, dside_store_pending_before(next_order)));
    end
    while (dc_evict_pa.size() != 0) begin
      longint unsigned                 epa_q;
      logic [params_pkg::LINE_W-1:0] edat_q;
      longint unsigned                 cut_q;
      epa_q  = dc_evict_pa[0];
      edat_q = dc_evict_data[0];
      cut_q  = dc_evict_cut[0];
      if (dside_store_pending_before(cut_q) != 0) break;
      void'(dc_evict_pa.pop_front());
      void'(dc_evict_data.pop_front());
      void'(dc_evict_cut.pop_front());
      dside_evict_compare(epa_q, edat_q);
    end

    if ((dc_l2_id.size() != 0) && (dc_l2_due[0] <= dc_cycle)) begin
      rc   = isa_dpi_read_mem_bank(dc_l2_pa[0], params_pkg::LINE_BYTES, line, trap);
      data = '0;
      if (rc == ISA_API_PASS)
        for (int i = 0; i < params_pkg::LINE_BYTES; i++) data[8*i +: 8] = line[i];
      else
        cfg.reporter.error($sformatf("[DC_RTL][L2] read_mem_bank pa=0x%016h failed rc=%0d trap=%0d (PMA should have stopped this refill)",
                                     dc_l2_pa[0], rc, trap));
      dc_vif.l2_resp      = 1'b1;
      dc_vif.l2_resp_id   = params_pkg::MSHR_ID_W'(dc_l2_id[0]);
      dc_vif.l2_resp_data = data;
      dc_vif.l2_resp_err  = (rc != ISA_API_PASS);
      cfg.print_cache(3, $sformatf("[DC_RTL][L2] resp id=%0d pa=0x%016h", dc_l2_id[0], dc_l2_pa[0]));
      void'(dc_l2_id.pop_front()); void'(dc_l2_pa.pop_front()); void'(dc_l2_due.pop_front());
    end

    if ((dc_ptw_id.size() != 0) && (dc_ptw_due[0] <= dc_cycle)) begin
      dside_ptw_query(dc_ptw_vpn[0], raw_pte, lvl, walk_fault, walk_cause);
      dc_vif.ptw_resp        = 1'b1;
      dc_vif.ptw_resp_id     = 1'(dc_ptw_id[0]);
      dc_vif.ptw_resp_pte = raw_pte;
      dc_vif.ptw_resp_fault = walk_fault;
      dc_vif.ptw_resp_cause = walk_cause;
      dc_vif.ptw_resp_lvl    = lvl;
      dc_vif.ptw_resp_rcause = rcause;
      dc_vif.ptw_resp_wcause = wcause;
      void'(dc_ptw_id.pop_front()); void'(dc_ptw_vpn.pop_front()); void'(dc_ptw_due.pop_front());
    end
  endfunction
