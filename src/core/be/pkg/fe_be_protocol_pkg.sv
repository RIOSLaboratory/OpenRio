`ifndef FE_BE_PROTOCOL_PKG_SV
`define FE_BE_PROTOCOL_PKG_SV

// BE recovery and cause helpers. The FE/BE ports are defined in fe_be_interface_pkg.
package fe_be_protocol_pkg;
    import or_be_types_pkg::*;

    // 取指侧唯一合法的 cause 集合。
    //
    // 前端只可能报「取不到这个 PC」，能命名的号就这三个：
    //   0   指令地址未对齐 —— ENABLE_C 下 IALIGN = 2，架构上不可达。
    //       列在这里不是为了今天，是为了「关掉 C 之后它就变成可达」这件事有处可查。
    //   1   取指访问故障
    //   12  取指页故障
    //
    // 其余任何数字都是**产生方出了状况**，不是一条可以往 mcause 里写的号。
    // 没有这个判据，`cause = trap_type[4:0]` 式的直接截位透传既不查集合，
    // 也不查截断（trap_type 是 64 位，≥32 的值会静默变成别的号）。
    function automatic logic fe_be_fetch_cause_legal(
        input logic [FETCH_EXCP_CAUSE_W-1:0] cause
    );
        return (cause == FETCH_EXCP_CAUSE_W'(0))
            || (cause == FETCH_EXCP_CAUSE_W'(1))
            || (cause == FETCH_EXCP_CAUSE_W'(12));
    endfunction

    // ---------------------------------------------------------------------
    // BE -> FE 重定向 payload
    // ---------------------------------------------------------------------
    // `kind` **直接就是 `recovery_kind_e`，不投影成 bool。**
    //
    // 若投影成 {interrupt_valid, trap_valid} 两位，MISPREDICT / MRET / SRET /
    // FENCE_I 四种会全落成「两位都不置」，前端就分不出 FENCE.I 重取与普通控制流
    // 重定向——而这两者对 icache 的要求不同。
    //
    // icache 失效**不另立一个字段**：它就是 `kind == RECOVERY_FENCE_I`
    // （flush_model ④#3 就是这么产生 `frontend_icache_invalidate` 的）。
    // 契约里同一件事只留一个来源，两个字段就会有对不上的那天。
    typedef struct packed {
        xlen_t          redirect_pc;
        recovery_kind_e kind;
    } be_fe_redirect_pld_t;

    // pld 只用 kind：函数参数是整条 redirect payload，pc 不参与判断
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic fe_be_redirect_invalidates_icache(
        input be_fe_redirect_pld_t pld
    );
        return (pld.kind == RECOVERY_FENCE_I);
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    // ---------------------------------------------------------------------
    // 握手语义（本包只能用注释冻结，信号住在 fe_if / backend_top 端口上）
    // ---------------------------------------------------------------------
    //   * **普通的 per-lane valid/ready，在 posedge 成交。** 一条 offer 是否被
    //     吃掉，就是这一拍的 `fe_valid[l] && fe_ready[l]`；IB 的 `accepted_slot`
    //     就是这个与本身（由 `fe_ready` 推出，不是第二个判据），所以边界上
    //     **没有** accept 这根线。
    //
    //   * `fe_ready` 是组合的。**FE 必须在 posedge 采样**：边沿前的稳定值才是
    //     DUT 在这个边沿上真正用的那个决定。在 negedge 读组合准入线，读到的是
    //     下一个 posedge 的决定，按它退休 offer 会丢指令或重复一条。按 posedge
    //     采样就没有这个歧义，边界上也就不需要寄存过的 accept。
    //
    //   * admission 是**前缀**：合法的 `accepted_slot` 只有 00 / 01 / 11，
    //     **10 不可能出现**。两条推论都必须遵守：
    //       - FE 把有效 offer 压到低 lane，`valid[1]` 蕴含 `valid[0]`；
    //       - `fe_ready[1]` 里**含** `fe_valid[0]`（IB ③），这样
    //         `accepted_slot == fe_valid & fe_ready` 才是恒等式。
    //     fe_if 就地断言了这两条前缀性质。
    //
    //   * flush 拍 `fe_ready` 与 `accepted_slot` 都恒 00（IB ③ 的
    //     `!global_flush_late` 项），整组 offer 作废。

endpackage

`endif // FE_BE_PROTOCOL_PKG_SV
