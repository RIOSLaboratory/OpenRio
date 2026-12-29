`ifndef IRU_SV
`define IRU_SV

/* verilator lint_off IMPORTSTAR */
import or_be_types_pkg::*;
/* verilator lint_on IMPORTSTAR */

// IRU -- Instruction Retirement Unit.  The retire decision, split out of the
// CompletionScoreboard: which of the two queue-head entries retire this cycle,
// and whether the retire is followed by a flush (and of what kind).
//
// (1) per-entry state          : none per entry; one bit for the whole unit,
//                                nc_ld_issued_q (the head0 non-cacheable load
//                                was let go)
// (2) state transition         : nc_ld_issued_q 0->1 on nc_ld_go, 1->0 on head0
//                                commit or flush
// (3) condition                : commit / flush = the decision chain below,
//                                evaluated on the CompletionScoreboard's
//                                queue-head view
// (4) data path                : head0 predicates, the five-branch head0 chain,
//                                the head1 chain, the one-branch-per-cycle and
//                                dual-FP shrink step, wfi_wait, nc_ld_go(内部)
// (5) data structure           : state nc_ld_issued_q; no header, no payload
//
// The CompletionScoreboard keeps everything stored per entry (completion bits,
// event payloads, store authorization, the commit bus assembly) and exports the
// head view; the IRU hands back commit_valid and the flush verdict.  The chain
// is purely combinational on that view, so the retire latency is unchanged.
module IRU (
    input  logic                            clk,
    input  logic                            rst_n,

    // ------------------------------------------------------------------
    // in: queue-head view from the CompletionScoreboard
    // ------------------------------------------------------------------
    input  scb_head0_view_t                 head0,
    input  scb_head1_view_t                 head1,
    input  logic [TAG_W-1:0]                head0_tag,
    input  logic [TAG_W-1:0]                head1_tag,
    // store authorization state of the scoreboard: some live plain store is
    // already authorized, so an interrupt must not be taken (it would leave a
    // store that may still reach memory).
    input  logic                            any_plain_store_authorized_live,

    // ------------------------------------------------------------------
    // in: from outside the retire path
    // ------------------------------------------------------------------
    input  logic                            interrupt_pending,
    // WFI：停在 ROB 头直到 wfi_wake，再提交、冲刷、从 pc+4 重取
    input  logic                            wfi_wake,
    // 不可缓存 load（B4）：LSU 挂起着一条、给出 tag；它是 ROB 头（且未完成）时回一拍 go
    input  logic                            nc_ld_pend,
    input  logic [TAG_W-1:0]                nc_ld_tag,

    // ------------------------------------------------------------------
    // out: retire verdict (lane 0 is always head0, lane 1 always head1)
    // ------------------------------------------------------------------
    output logic                            commit_valid [ISSUE_WIDTH],
    output logic                            flush_valid,
    output logic [TAG_W-1:0]                flush_tag,
    output logic [RECOVERY_KIND_W-1:0]      recovery_kind,
    // The flush verdict as the chain left it, before the dual-FP / one-branch
    // step could defer it.  Only the scoreboard's store wakeup gate reads this:
    // a cycle that decided a flush must not hand out a permit even if the
    // shrink step pushed that flush to next cycle.
    output logic                            flush_decided,
    // WFI 停在 ROB 头等待中（→ FE sleep_req、核 sleep 汇总）
    output logic                            wfi_wait
);

    // ------------------------------------------------------------------
    // (4)#1 the head0 predicates.
    //
    // "irrevocable head0" is the class that has already produced a
    // non-rollbackable memory side effect.  Both halves are exact, no superset
    // is involved:
    //   normal-done plain store   head0.is_store  (exception already lost to
    //                                              branch 2, so a done head0
    //                                              here is a normal done)
    //   exec_done atomic          head0.is_atomic (LR / SC / all 22 AMOs,
    //                                              classified at alloc)
    // Revoking such a head0 would re-execute it after the handler returns and
    // write memory twice.  FENCE.I is deliberately NOT in the class: it changes
    // nothing, so re-executing it is equivalent.  Nothing else is folded in --
    // a mispredicting branch, an MRET, a CSR or an illegal instruction stays
    // revocable, so the interrupt is not postponed for them.
    // ------------------------------------------------------------------
    logic head0_irrevocable;
    logic nc_ld_issued_q;      // B4：head0 的不可缓存 load 已放行（IO 读已发出或将发出）
    logic nc_ld_go;            // 2026-12-01：从模块输出降级为内部脉冲——顶层从来没有消费者
    logic interrupt_take;
    logic interrupt_boundary_ok;

    always_comb begin
        // 已经发出 IO 读的不可缓存 load 也不可撤回：中断冲掉它就会再读一次设备
        head0_irrevocable = head0.done && !head0.exception
                         && (head0.is_store || head0.is_atomic || nc_ld_issued_q);

        // interrupt_pending is already a synthesized single wire from the
        // system_instruction_handler; mie / mip / mstatus.MIE are not
        // recombined here.
        interrupt_take = interrupt_pending && !any_plain_store_authorized_live;

        // 可取边界: either head0 itself can be revoked, or it cannot but a
        // head1 exists to become the new flush origin.  With neither, branch 3
        // does not hit at all and the interrupt is postponed a cycle -- an
        // interrupt carries no timing obligation.
        interrupt_boundary_ok = !head0_irrevocable || head1.valid;
    end

    // ------------------------------------------------------------------
    // (4)#2 the decision chain -- one chain settles every retire-side output.
    //
    // Step 1, head0: five branches, first hit from the top wins.
    // Step 2, head1: evaluated only after head0 commits NORMALLY, so head1
    //                can never pass head0.
    // Step 3:        the dual FP commit block may only shorten the commit,
    //                never drop a write and never flush early to dodge it.
    // ------------------------------------------------------------------
    logic head1_eval;
    logic flush_from_head1_commit;

    always_comb begin
        commit_valid[0]         = 1'b0;
        commit_valid[1]         = 1'b0;
        flush_valid             = 1'b0;
        flush_tag               = head0_tag;
        recovery_kind           = '0;
        head1_eval              = 1'b0;
        flush_from_head1_commit = 1'b0;
        flush_decided           = 1'b0;

        // -------- step 1 --------
        if (!head0.valid || !head0.done) begin
            // 1: commit nothing, and head1 is NOT evaluated
            head1_eval = 1'b0;
        end else if (head0.exception) begin
            // 2: head0 does not commit; flush from head0.  An exception is the
            // only terminal state of that tag even if the store already had a
            // wakeup, so it outranks ordinary retire.
            flush_valid   = 1'b1;
            flush_tag     = head0_tag;
            recovery_kind = RECOVERY_EXCEPTION;
        end else if (head0.is_wfi) begin
            // 2b: WFI（B3）。没唤醒就不提交、也不看 head1（它是串行指令，head1 本来就空）；
            // 唤醒时先于中断分支提交并冲刷、从 pc+4 重取，中断在下一条指令上取，mepc = pc+4。
            // 恢复类借用 SFENCE_VMA（提交、冲刷、pc+4，附带一次 TLB 作废）：见实施记录第 5 步。
            if (wfi_wake) begin
                commit_valid[0] = 1'b1;
                flush_valid     = 1'b1;
                flush_tag       = head0_tag;
                recovery_kind   = RECOVERY_SFENCE_VMA;
            end
        end else if (interrupt_take && interrupt_boundary_ok) begin
            // 3: an external interrupt outranks head0's FENCE.I / mispredict /
            // MRET / SRET, but only on a takeable boundary.
            flush_valid   = 1'b1;
            recovery_kind = RECOVERY_INTERRUPT;
            if (!head0_irrevocable) begin
                // revocable head0: simply not retired, flush starts at it
                flush_tag = head0_tag;
            end else begin
                // irrevocable head0 (the boundary test guarantees head1.valid
                // here): it must retire first and the trap boundary moves to
                // head1.
                commit_valid[0] = 1'b1;
                flush_tag       = head1_tag;
            end
        end else if (head0.is_mret || head0.is_sret || head0.is_fence_i
                     || head0.is_sfence_vma || head0.mispredict) begin
            // 4: head0 commits, then flushes.  is_fence_i is the one flush
            // trigger that comes from the alloc batch rather than the event
            // batch -- without it FENCE.I would fall into branch 5 and the
            // refetch would simply never happen.
            // Coexisting event bits are taken as MRET > SRET > FENCE_I >
            // mispredict (exception already won in branch 2).  is_mret and
            // is_sret are mutually exclusive -- both listed only for a
            // complete table.  (文档 ③ 决策链)
            commit_valid[0] = 1'b1;
            flush_valid     = 1'b1;
            flush_tag       = head0_tag;
            if (head0.is_mret) begin
                recovery_kind = RECOVERY_MRET;
            end else if (head0.is_sret) begin
                recovery_kind = RECOVERY_SRET;
            end else if (head0.is_fence_i) begin
                recovery_kind = RECOVERY_FENCE_I;
            end else if (head0.is_sfence_vma) begin
                // Like FENCE.I: an alloc-batch flush trigger.  Commit, then
                // flush and refetch from pc + 4 under the new translation.
                recovery_kind = RECOVERY_SFENCE_VMA;
            end else begin
                recovery_kind = RECOVERY_MISPREDICT;
            end
        end else begin
            // 5: ordinary retire of head0 -- the only path that lets head1 be
            // looked at at all
            commit_valid[0] = 1'b1;
            head1_eval      = 1'b1;
        end

        // -------- step 2 --------
        // head1 can never be a serial instruction: a serial instruction is
        // dispatched only into an empty window and blocks everything younger,
        // so it owns the window alone and head1.valid is 0.  MRET / SRET therefore
        // cannot appear here, and neither can FENCE.I -- the FENCE_I arm below
        // exists only because ④#5 gives that row a flush_tag and ④#3 step 3
        // names it, i.e. to leave no undefined behaviour, not to describe a
        // reachable case.
        if (head1_eval && head1.valid && head1.done) begin
            if (head1.exception) begin
                // head1 does not commit; head0 already did => commit_count = 1
                flush_valid   = 1'b1;
                flush_tag     = head1_tag;
                recovery_kind = RECOVERY_EXCEPTION;
            end else if (head1.is_fence_i || head1.is_sfence_vma || head1.mispredict) begin
                // both retire => commit_count = 2, then flush.  Coexisting
                // bits are taken FENCE_I > SFENCE_VMA > mispredict, as in
                // step 1.  (SFENCE.VMA is serial too, so like FENCE.I this
                // arm is unreachable; it only leaves no undefined behaviour.)
                commit_valid[1]         = 1'b1;
                flush_valid             = 1'b1;
                flush_tag               = head1_tag;
                recovery_kind           = head1.is_fence_i    ? RECOVERY_FENCE_I    :
                                          head1.is_sfence_vma ? RECOVERY_SFENCE_VMA :
                                                                RECOVERY_MISPREDICT;
                flush_from_head1_commit = 1'b1;
            end else begin
                commit_valid[1] = 1'b1;
            end
        end

        // -------- step 3 --------
        // Two rd_write_enable & rd_is_fp writes in one cycle would need a
        // second FP write / clear port, so the commit shrinks to one entry and
        // head1 waits for the next cycle.  If that head1 also carried a
        // commit-then-flush (MISPREDICT / FENCE_I), the flush is deferred with
        // it -- a flush is the action AFTER a commit, so a commit that did not
        // happen cannot flush.  Shortening the commit is allowed; dropping a
        // write or flushing early to dodge the block is not.  The combination
        // is currently unreachable (a mispredicting head1 is a branch, with
        // rd_is_fp = 0); it is written out so the behaviour is defined.
        flush_decided = flush_valid;

        // One branch per cycle: FE trains its predictor through a single
        // port, so when head0 and head1 are both branches head1 waits for the
        // next cycle, together with any flush it would have raised -- the
        // same rule as the FP block below.  Both commit lanes can hold a
        // branch only when head0 was predicted correctly (a mispredicting
        // head0 takes branch 4 and head1 is never evaluated).
        if (commit_valid[0] && commit_valid[1] && head0.is_branch && head1.is_branch) begin
            commit_valid[1] = 1'b0;
            if (flush_from_head1_commit) begin
                flush_valid   = 1'b0;
                flush_tag     = head0_tag;
                recovery_kind = '0;
            end
        end

        if (commit_valid[0] && commit_valid[1] && head0.fp_write && head1.fp_write) begin
            commit_valid[1] = 1'b0;
            if (flush_from_head1_commit) begin
                flush_valid   = 1'b0;
                flush_tag     = head0_tag;
                recovery_kind = '0;
            end
        end
    end

    assign wfi_wait = head0.valid && head0.done && !head0.exception && head0.is_wfi && !wfi_wake;

    // B4：head0 是那条挂起的不可缓存 load、还没完成时放行一次；放行后到它提交（或被冲刷）前算不可撤回
    assign nc_ld_go = nc_ld_pend && head0.valid && (head0_tag == nc_ld_tag) && !head0.done && !nc_ld_issued_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)                             nc_ld_issued_q <= 1'b0;
        else if (commit_valid[0] || flush_valid) nc_ld_issued_q <= 1'b0;
        else if (nc_ld_go)                      nc_ld_issued_q <= 1'b1;
    end

endmodule

`endif // IRU_SV
