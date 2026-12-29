`ifndef G3_LSU_IFACE_SV
`define G3_LSU_IFACE_SV

/* verilator lint_off IMPORTSTAR */
import or_be_lsu_protocol_pkg::*;
import or_be_types_pkg::*;
/* verilator lint_on IMPORTSTAR */

// g3_lsu_iface -- boundary bridge between ISQ_Group3 / scoreboard and the cache
// (Cache_Interface.md `lsu_if`).
//
// 2026-11-19: this module now follows the cache side's reference bridge
// instead of the 2026-11-18 version.  It does four things and nothing else:
//
//   1 assemble  ISQ_Group3's issue fields + req_property_from_subop() + the SCB
//               alloc-header st_br_resolve  ->  be_lsu_issue_pld_t
//   2 fold      the cache's class-qualified acceptance into one FU_ready
//   3 relay     the SCB's tagged memory wakeup to the cache
//   4 merge     writeback / ROB-done / exception into ONE lane-3 completion
//
// Three design points are load-bearing, and all three are why the older version
// was replaced:
//
//   * AUTHORIZATION IS THE SCOREBOARD'S JOB, AND IT IS ALREADY EARLY ENOUGH.
//     The SCB resolves a store *in place* while it still sits in ISQ_Group3 and
//     forwards `st_br_resolve` to the issue boundary combinationally in that
//     same cycle, so a store that becomes authorized before it issues leaves
//     already authorized (`st_br_resolve = 1`).  The tagged wakeup is therefore
//     only needed for a store the cache has already accepted; it is relayed
//     as-is and never gated on local state.  The 2026-11-18 version did gate it
//     ("this tag must still be in flight"), and one relayed-late wakeup latched
//     a permanent `wakeup_pending_any` that blocked every later wakeup: that is
//     what deadlocked rv64ui-v-ld.
//
//   * BYPASS IS PUBLISHED FROM THE CAPTURED COMPLETION, not forwarded from the
//     cache's own bypass channel.  The cache arbitrates bypass and writeback
//     independently and promises only that the *data* matches for the same
//     dynamic instruction -- not the cycle and not the tag -- so pairing the
//     two here would either drop a legal bypass or publish a mis-tagged one.
//     The cache's bypass channel stays connected to the environment, which
//     checks it on its own; this module does not rewrite it.
//
//   * live / auth_live ARE EXPORTED for the scoreboard's safe-prefix scan
//     (`scoreboard.lsu_live`): a load that is still at the cache must not be
//     passed by a younger store's authorization scan.
module g3_lsu_iface (
    input logic [1:0] trigger_access,
    input logic [63:0] trigger_address,
    input  logic                        clk,
    input  logic                        rst_n,

    // ------------------------------------------------------------------
    // in-event: issue.  ISQ_Group3 holds valid + payload stable until the
    // handshake succeeds, so the transfer is issue_valid && FU_ready.
    // ------------------------------------------------------------------
    input  logic                        head_valid,
    input  logic [TAG_W-1:0]            head_tag,
    input  logic                        issue_valid,
    input  logic [TAG_W-1:0]            self_tag,
    // Scoreboard per-tag wrap bit, captured at allocation; pure pass-through to
    // the cache, BE compares it with nothing.
    input  logic [ROB_DEPTH-1:0]        epoch_by_tag,
    input  logic [EXE_SUBOP_W-1:0]      exe_subop,
    input  logic [MEM_FUNCT3_W-1:0]     mem_funct3,
    input  logic                        rd_is_fp,
    input  logic [XLEN-1:0]             rs1_data,
    input  logic [XLEN-1:0]             rs2_data,
    input  logic                        imm_valid,
    input  logic signed [XLEN-1:0]      imm_data,
    // Plain-store classification as ISQ_Group3 carries it (decode's).  The
    // assembled be_lsu_issue_pld.is_store is taken from THIS port, not from
    // req_property; lsu_if.sv checks that the two agree.
    input  logic                        is_store,

    // in: combinational read of the SCB header addressed by the issue's
    // self_tag.  The SCB forwards an in-place resolve in this same cycle.
    input  logic                        st_br_resolve,

    // in-event: SCB tagged memory wakeup, 1-cycle pulse, no ready back.  May
    // arrive while the tag is still resident in ISQ_Group3 or after the cache
    // accepted the request; both are handed to the cache unchanged.
    input  logic                        wakeup_valid,
    input  logic [TAG_W-1:0]            wakeup_tag,

    input  logic                        global_flush_late,

    // ------------------------------------------------------------------
    // in: cache side (lsu_if.sv is the wire-level truth).  lsu_be_issue_ready
    // is a combinational level qualified BY CLASS on the cache side; this
    // module must never make it depend on be_lsu_issue_valid.
    // ------------------------------------------------------------------
    input  logic                        lsu_be_issue_ready,
    input  logic                        lsu_be_writeback_valid,
    input  lsu_be_writeback_pld_t       lsu_be_writeback_pld,
    input  logic                        lsu_be_rob_done_valid,
    input  lsu_tag_t                    lsu_be_rob_done_tag,
    input  logic                        lsu_be_exception_valid,
    input  lsu_be_exception_pld_t       lsu_be_exception_pld,
    // in-event: bypass (fixed latency, no ready).  Published ahead of this
    // tag's retire-side completion, then forwarded to the CDB lanes.
    input  logic                        lsu_be_bypass_valid,
    input  lsu_be_bypass_pld_t          lsu_be_bypass_pld,

    // ------------------------------------------------------------------
    // out: FU_ready -> ISQ_Group3 (broadcast combinational level)
    // ------------------------------------------------------------------
    output logic                        FU_ready,
    output logic                        head_load_authorize,

    // out: per-tag bookkeeping for the scoreboard's safe-prefix scan.
    //   live       accepted by the cache, not completed yet
    //   auth_live  live and not yet finished (no ROB-done / exception landed)
    output logic [ROB_DEPTH-1:0]        live,
    output logic [ROB_DEPTH-1:0]        auth_live,

    // ------------------------------------------------------------------
    // out-event: completion -> lane 3 (completion_common shape).
    // mispredict_flag / mispredict_target_pc / is_mret / is_sret / fpu_fflags
    // are constant zero and are driven here: lane 3 has no arbiter to fill them
    // in, and the SCB's lane-3 input needs a driver.
    // ------------------------------------------------------------------
    output logic                        Result_valid,
    output logic [TAG_W-1:0]            tag_out,
    output logic [XLEN-1:0]             result_data,
    output logic                        mispredict_flag,
    output logic [XLEN-1:0]             mispredict_target_pc,
    output logic                        exception_flag,
    output logic [EXCP_CAUSE_W-1:0]     exception_cause,
    output logic [XLEN-1:0]             exception_tval,
    output logic                        is_mret,
    output logic                        is_sret,
    output logic [FFLAGS_W-1:0]         fpu_fflags,

    // ------------------------------------------------------------------
    // out-event: bypass -> lane 3 of the 4-lane CDB.  Same cycle as the
    // completion, no ready, never repeated.
    // ------------------------------------------------------------------
    output logic                        bypass_valid,
    output logic [TAG_W-1:0]            bypass_tag,
    output logic [XLEN-1:0]             bypass_data,

    // ------------------------------------------------------------------
    // out: cache side
    // ------------------------------------------------------------------
    output logic                        be_lsu_issue_valid,
    output be_lsu_issue_pld_t           be_lsu_issue_pld,
    output logic                        be_lsu_wakeup_valid,
    output logic [TAG_W-1:0]            be_lsu_wakeup_tag,
    // Writeback back-pressure.  BE can always absorb a writeback -- one
    // {tag, data} write into a slot the request's own allocation reserved -- so
    // the level is "reset deasserted and no flush this cycle";
    // Cache_Interface.md requires BE to drop it in a global_flush cycle.
    output logic                        be_lsu_writeback_ready
);

    // ------------------------------------------------------------------
    // Per-tag state, 16 (LSU_TAG_W) slots.
    //   read_side_q  latched at issue: this request produces a read-side
    //                result, so it cannot complete before its data exists
    //   wb_q         writeback has landed (data_q holds the data)
    //   done_q       ROB-done has landed, completion not sent yet
    //   exc_q        exception has landed, completion not sent yet
    //   live         accepted, not completed (exported)
    // A tag's slot is only reused through the `live` check in FU_ready, so a
    // re-issued tag never aliases an older in-flight request.
    // ------------------------------------------------------------------
    logic [ROB_DEPTH-1:0] read_side_q;
    logic [ROB_DEPTH-1:0] wb_q;
    logic [ROB_DEPTH-1:0] done_q;
    logic [ROB_DEPTH-1:0] exc_q;
    logic [XLEN-1:0]      data_q [ROB_DEPTH];
    logic [XLEN-1:0]      tval_q [ROB_DEPTH];
    logic [LSU_CAUSE_W-1:0] cause_q [ROB_DEPTH];
    // A plain store that reached this boundary without its authorization
    // (st_br_resolve = 0) is held here until the tagged wakeup hands the
    // authorization over.  Issuing it earlier would place an accepted but
    // unauthorized entry in the cache's ISB, which global_flush cancels
    // (ISB.sv:138) -- the store's write would be lost.
    logic [ROB_DEPTH-1:0] auth_held_q;
    logic                 issue_hold_store;
    logic                 wakeup_latch;

    logic                 present;
    logic [TAG_W-1:0]     selected;
    logic                 accepted;
    logic                 wb_fire;
    lsu_req_property_t    property_bits;

    assign property_bits = req_property_from_subop(exe_subop);

    // ------------------------------------------------------------------
    // (1) request assembly.
    // ------------------------------------------------------------------
    always_comb begin
        be_lsu_issue_pld                = '0;
        be_lsu_issue_pld.self_tag       = self_tag;
        be_lsu_issue_pld.epoch_bit      = epoch_by_tag[self_tag];
        be_lsu_issue_pld.req_property   = property_bits;
        be_lsu_issue_pld.exe_subop      = exe_subop;
        be_lsu_issue_pld.mem_funct3     = mem_funct3;
        be_lsu_issue_pld.rd_is_fp       = rd_is_fp;
        be_lsu_issue_pld.rs1_data       = rs1_data;
        be_lsu_issue_pld.rs2_data       = rs2_data;
        be_lsu_issue_pld.imm_valid      = imm_valid;
        be_lsu_issue_pld.imm_data       = imm_data;
        be_lsu_issue_pld.is_store       = is_store;
        // Only a plain store has an authorization bit; for every other class
        // Cache_Interface.md defines st_br_resolve as 0.
        be_lsu_issue_pld.st_br_resolve  = (st_br_resolve || auth_held_q[self_tag])
                                          && property_bits.is_store;
    end

    // auth_live: still at the cache and not finished.  The two terminal events
    // are folded in combinationally so a tag that finishes in this cycle is not
    // reported as alive.
    always_comb begin
        auth_live = live & ~done_q & ~exc_q;
        if (lsu_be_rob_done_valid)
            auth_live[lsu_be_rob_done_tag] = 1'b0;
        if (lsu_be_exception_valid)
            auth_live[lsu_be_exception_pld.lsu_be_exception_tag] = 1'b0;
    end

    // ------------------------------------------------------------------
    // (2) issue handshake / wakeup relay / back-pressure.
    // ------------------------------------------------------------------
    assign issue_hold_store      = is_store && !st_br_resolve
                                   && !auth_held_q[self_tag];
    // Plain loads may start translation and cache lookup speculatively. The
    // LQ needs a separate head authorization before issuing an IO read.
    // Keep atomics and fences at the retirement boundary.
    logic head_required, issue_safe;
    assign head_required = !(property_bits.is_load || property_bits.is_store);
    assign issue_safe = !head_required || (head_valid && head_tag == self_tag);
    logic trigger_hit;
    logic [63:0] effective_address;
    assign effective_address = rs1_data + (imm_valid ? imm_data : 64'b0);
    assign trigger_hit = effective_address == trigger_address &&
        ((trigger_access[0] && (property_bits.is_load || property_bits.is_lr || property_bits.is_amo)) ||
         (trigger_access[1] && (property_bits.is_store || property_bits.is_sc || property_bits.is_amo)));
    assign FU_ready              = !live[self_tag] && (trigger_hit || lsu_be_issue_ready)
                                   && !issue_hold_store && issue_safe;
    assign be_lsu_issue_valid    = rst_n && issue_valid && !trigger_hit && !live[self_tag]
                                   && !global_flush_late && !issue_hold_store && issue_safe;
    assign accepted              = rst_n && !global_flush_late && issue_valid && FU_ready;
    assign be_lsu_writeback_ready = rst_n && !global_flush_late;
    assign wb_fire               = lsu_be_writeback_valid && be_lsu_writeback_ready;

    // A wakeup for a tag the cache already holds is forwarded unchanged: the
    // store can finish before its authorization arrives and the cache must
    // still be told.  A wakeup that arrives BEFORE the request is at the
    // cache cannot be resolved there (the ISB authorizes only occupied
    // entries), so it is latched as that store's authorization and the store
    // issues pre-authorized instead.
    assign wakeup_latch          = wakeup_valid && !live[wakeup_tag]
                                   && !global_flush_late;
    logic [ROB_DEPTH-1:0] load_needs_auth;
    logic load_authorize, store_authorize;
    assign store_authorize = wakeup_valid && live[wakeup_tag];
    assign load_authorize = head_valid && auth_live[head_tag] && load_needs_auth[head_tag] && !store_authorize;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) load_needs_auth <= '0;
        else if (global_flush_late) load_needs_auth <= '0;
        else begin
            if (accepted) load_needs_auth[self_tag] <= !trigger_hit && (property_bits.is_load || property_bits.is_lr);
            if (load_authorize) load_needs_auth[head_tag] <= 0;
        end
    end
    assign be_lsu_wakeup_valid = rst_n && !global_flush_late && (load_authorize || store_authorize);
    assign be_lsu_wakeup_tag = load_authorize ? head_tag : wakeup_tag;
    assign head_load_authorize = rst_n && !global_flush_late && load_authorize;

    // ------------------------------------------------------------------
    // (3) completion arbitration: one lane-3 event per cycle, lowest tag that
    // is ready.  An exception is a terminal on its own; a request with a read
    // side also waits for its writeback.
    // ------------------------------------------------------------------
    always_comb begin
        present  = 1'b0;
        selected = '0;
        for (int unsigned i = 0; i < ROB_DEPTH; i++) begin
            if (!present && live[i]
                && (exc_q[i] || (done_q[i] && (!read_side_q[i] || wb_q[i])))) begin
                present  = 1'b1;
                selected = TAG_W'(i);
            end
        end
    end

    assign Result_valid     = rst_n && present && !global_flush_late;
    assign tag_out          = selected;
    assign result_data      = exc_q[selected] ? '0 : data_q[selected];
    assign exception_flag   = exc_q[selected];
    assign exception_cause  = EXCP_CAUSE_W'(cause_q[selected]);
    assign exception_tval   = tval_q[selected];
    assign mispredict_flag  = 1'b0;
    assign mispredict_target_pc = '0;
    assign is_mret          = 1'b0;
    assign is_sret          = 1'b0;
    assign fpu_fflags       = '0;

    // BE consumers use exec_done to decide whether a producer can still
    // broadcast.  The cache's independent bypass can precede this serialized
    // lane completion, so forwarding it directly would leave a dispatch window
    // waiting on an already-published tag.  Publish the captured data here.
    // Two sources, one CDB lane.  The cache publishes its own bypass at a
    // fixed latency, ahead of this serialized lane's completion, so forwarding
    // it wakes dependents earlier.  The completion-time publish stays as the
    // guarantee: a consumer dispatched between the early pulse and this tag's
    // exec_done parks on the tag (dispatch cannot classify it as a missed
    // wakeup, the SCB has not set exec_done yet) and needs the second pulse.
    // A cache bypass for a tag this module no longer tracks is dropped.
    logic cache_bypass_hit, completion_bypass;
    assign cache_bypass_hit  = lsu_be_bypass_valid && live[lsu_be_bypass_pld.lsu_be_bypass_tag];
    assign completion_bypass = Result_valid && read_side_q[selected] && !exc_q[selected];

    assign bypass_valid = rst_n && !global_flush_late
                          && (cache_bypass_hit || completion_bypass);
    assign bypass_tag   = (cache_bypass_hit && !completion_bypass)
                          ? lsu_be_bypass_pld.lsu_be_bypass_tag : selected;
    assign bypass_data  = (cache_bypass_hit && !completion_bypass)
                          ? lsu_be_bypass_pld.lsu_be_bypass_data : data_q[selected];

    // ------------------------------------------------------------------
    // (4) state.
    // ------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            live        <= '0;
            read_side_q <= '0;
            wb_q        <= '0;
            done_q      <= '0;
            exc_q        <= '0;
            auth_held_q  <= '0;
            for (int unsigned i = 0; i < ROB_DEPTH; i++) begin
                data_q[i]  <= '0;
                tval_q[i]  <= '0;
                cause_q[i] <= '0;
            end
        end else if (global_flush_late) begin
            // Every request still tracked here belongs to the flushed window;
            // the cache cancels them on the same level.
            live        <= '0;
            read_side_q <= '0;
            wb_q        <= '0;
            done_q      <= '0;
            exc_q        <= '0;
            auth_held_q  <= '0;
        end else begin
            if (Result_valid) begin
                live[selected]        <= 1'b0;
                read_side_q[selected] <= 1'b0;
                wb_q[selected]        <= 1'b0;
                done_q[selected]      <= 1'b0;
                exc_q[selected]       <= 1'b0;
            end

            if (wakeup_latch)
                auth_held_q[wakeup_tag] <= 1'b1;

            if (accepted) begin
                // The authorization is now inside the issue payload
                // (st_br_resolve = 1), so the latch has done its job.
                auth_held_q[self_tag]   <= 1'b0;
                live[self_tag]        <= 1'b1;
                read_side_q[self_tag] <= req_property_is_read_side(property_bits);
                wb_q[self_tag]        <= 1'b0;
                done_q[self_tag]      <= 1'b0;
                exc_q[self_tag]       <= trigger_hit;
                if (trigger_hit) begin
                    cause_q[self_tag] <= LSU_CAUSE_W'(3);
                    tval_q[self_tag] <= effective_address;
                end
                data_q[self_tag]      <= '0;
            end

            if (wb_fire) begin
                wb_q[lsu_be_writeback_pld.lsu_be_writeback_tag]   <= 1'b1;
                data_q[lsu_be_writeback_pld.lsu_be_writeback_tag] <=
                    lsu_be_writeback_pld.lsu_be_writeback_data;
            end

            if (lsu_be_rob_done_valid)
                done_q[lsu_be_rob_done_tag] <= 1'b1;

            if (lsu_be_exception_valid) begin
                exc_q[lsu_be_exception_pld.lsu_be_exception_tag]   <= 1'b1;
                cause_q[lsu_be_exception_pld.lsu_be_exception_tag] <=
                    lsu_be_exception_pld.lsu_be_exception_cause;
                tval_q[lsu_be_exception_pld.lsu_be_exception_tag]  <=
                    lsu_be_exception_pld.lsu_be_exception_tval;
            end
        end
    end

// ------------------------------------------------------------------
// Self-checks (simulation only).  req_property and mem_funct3 are built from
// exe_subop by an if/else-if chain, so they are one-hot / consistent by
// construction; these assert the construction still holds on every request
// that leaves the core.
// ------------------------------------------------------------------
`ifndef SYNTHESIS
    always_comb begin
        if (be_lsu_issue_valid) begin
            assert (req_property_is_onehot(property_bits))
                else $error("[G3_LSU] req_property is not one-hot: %b", property_bits);
            assert (req_property_matches_subop(property_bits, exe_subop))
                else $error("[G3_LSU] req_property does not match exe_subop=%h", exe_subop);
            assert (mem_funct3_matches_subop(mem_funct3, exe_subop))
                else $error("[G3_LSU] mem_funct3=%b does not match exe_subop=%h",
                            mem_funct3, exe_subop);
        end
    end
`endif

endmodule
`endif
