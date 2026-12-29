// ---------------------------------------------------------------------------
// structure_probes.sv -- 结构饱和探针（覆盖审计用，**不属于 RTL**）
//
// 作用：报告每个有界结构在本次仿真里达到过的**最大占用**，以及是否出现过
//       「满 / 空栈接受 / 深度 1 队列忙」这类极值状态。某结构从未接近满
//       = 现有回归没压到它 = 压力场景必须补。
//
// 装配（三步，都在验证环境里，不碰 src/）：
//   1. 放进 or_cosim/tb/probes/structure_probes.sv
//   2. 在 cfg/filelist/tb_core.f 里 `-f cfg/filelist/tb.f` 之前加一行：
//        tb/probes/structure_probes.sv
//   3. 运行：scripts/run_one.sh <case> <tag> --plusargs "+PROBE_AUDIT"
//
// 拆除：
//   rm tb/probes/structure_probes.sv ; 删掉 filelist 里那一行 ; 不需要重建 RTL
//
// 输出：只在「最大值被刷新 / 首次进入极值状态」时打印一行，数量有界：
//   [PROBE] cyc=.. IB_occ=..        (max 递增时)
//   [PROBE] cyc=.. ROB_occ=..
//   [PROBE] cyc=.. ITLB_FULL        (首次 16 项全有效)
//   [PROBE] cyc=.. RAS_EMPTY_ACCEPT (首次在空栈上接受返回)
// ---------------------------------------------------------------------------
module structure_probes (
  input logic clk,
  input logic rst_n
);
  localparam int IB_DEPTH_P  = 16;
  localparam int RAS_DEPTH_P = 16;
  localparam int L2T_N_P     = 16;

  bit audit_en;
  int cyc;
  int m_ib, m_ras, m_bpf, m_itlb, m_dtlb, m_l2t, m_rob;
  bit seen_tmq, seen_ras_empty;
  int l2t_cnt;

  initial audit_en = $test$plusargs("PROBE_AUDIT");

  // u_mmu.t_vld 是 unpacked 数组，$countones 不能用，手工数
  always_comb begin
    l2t_cnt = 0;
    for (int i = 0; i < L2T_N_P; i++) l2t_cnt += int'(u_mmu.t_vld[i]);
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cyc           <= 0;
      m_ib          <= 0;
      m_ras         <= 0;
      m_bpf         <= 0;
      m_itlb        <= 0;
      m_dtlb        <= 0;
      m_l2t         <= 0;
      m_rob         <= 0;
      seen_tmq      <= 1'b0;
      seen_ras_empty<= 1'b0;
    end else begin
      cyc <= cyc + 1;
      if (audit_en) begin
        // ---- FE: IB 占用（16 深）
        if (int'(u_fe.u_ib.count_q) > m_ib) begin
          m_ib <= int'(u_fe.u_ib.count_q);
          $display("[PROBE] cyc=%0d IB_occ=%0d/%0d", cyc, int'(u_fe.u_ib.count_q), IB_DEPTH_P);
        end
        // ---- FE: RAS 栈深（16 深）
        if (int'(u_fe.u_ras.sp_cnt_q) > m_ras) begin
          m_ras <= int'(u_fe.u_ras.sp_cnt_q);
          $display("[PROBE] cyc=%0d RAS_occ=%0d/%0d", cyc, int'(u_fe.u_ras.sp_cnt_q), RAS_DEPTH_P);
        end
        if (!seen_ras_empty && int'(u_fe.u_ras.sp_cnt_q) == 0 && (u_fe.u_ras.chk_ras_op != 2'd0)) begin
          seen_ras_empty <= 1'b1;
          $display("[PROBE] cyc=%0d RAS_EMPTY_ACCEPT", cyc);
        end
        // ---- FE: BPF hold 队列
        if (int'(u_fe.u_bpf.hold_count_q) > m_bpf) begin
          m_bpf <= int'(u_fe.u_bpf.hold_count_q);
          $display("[PROBE] cyc=%0d BPF_hold=%0d", cyc, int'(u_fe.u_bpf.hold_count_q));
        end
        // ---- FE: ITLB 全相联 16 项
        if (int'($countones(u_fe.u_itlb.valid_q)) > m_itlb) begin
          m_itlb <= int'($countones(u_fe.u_itlb.valid_q));
          $display("[PROBE] cyc=%0d ITLB_occ=%0d/16", cyc, int'($countones(u_fe.u_itlb.valid_q)));
        end
        // ---- CACHE: DTLB 全相联 16 项
        if (int'($countones(u_cache.u_dtlb.valid_q)) > m_dtlb) begin
          m_dtlb <= int'($countones(u_cache.u_dtlb.valid_q));
          $display("[PROBE] cyc=%0d DTLB_occ=%0d/16", cyc, int'($countones(u_cache.u_dtlb.valid_q)));
        end
        // ---- MMU: L2 TLB 16 项（带 ASID）
        if (l2t_cnt > m_l2t) begin
          m_l2t <= l2t_cnt;
          $display("[PROBE] cyc=%0d L2TLB_occ=%0d/%0d", cyc, l2t_cnt, L2T_N_P);
        end
        // ---- BE: ROB 占用（head/tail 是 mod-32 指针，差值为 16 即满）
        if (int'(u_backend.u_CompletionScoreboard.tail_q) -
            int'(u_backend.u_CompletionScoreboard.head_q) > m_rob) begin
          m_rob <= int'(u_backend.u_CompletionScoreboard.tail_q) -
                   int'(u_backend.u_CompletionScoreboard.head_q);
          $display("[PROBE] cyc=%0d ROB_occ=%0d/16", cyc,
                   int'(u_backend.u_CompletionScoreboard.tail_q) -
                   int'(u_backend.u_CompletionScoreboard.head_q));
        end
        // ---- CACHE: TMQ 深 1，忙一次就够了
        if (!seen_tmq && u_cache.u_tmq.walk_pending) begin
          seen_tmq <= 1'b1;
          $display("[PROBE] cyc=%0d TMQ_BUSY", cyc);
        end
      end
    end
  end
  // ---- BE-01 边界计数器 ------------------------------------------------------
  // 目的：给「ROB 满/近满 × 同拍双派发 × 同拍双退休」这条场景提供**合流证据**
  // （不止是最大值，而是持续周期数与边界组合的命中次数）。
  //   edge  : occ>=15 且本拍接受 2 条、退休 2 条  ← 场景定义的临界组合
  //   starve: occ>=15 且本拍退休 2 条却一条不收   ← 设计上是「保守派发」，期望 >0 且不溢出
  //   occ16_acc2: occ==16 且接受 2 条             ← **必须为 0**（否则就是溢出）
  logic [4:0] be_occ;
  logic [1:0] be_ac, be_cm;
  always_comb begin
    be_occ = u_backend.u_CompletionScoreboard.tail_q - u_backend.u_CompletionScoreboard.head_q;
    be_ac  = 2'(u_backend.u_CompletionScoreboard.alloc_count);
    be_cm  = 2'(u_backend.u_CompletionScoreboard.commit_count);
  end

  int be_cyc, be_ge15, be_occ16, be_acc2, be_edge, be_occ16_acc2, be_starve;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      be_cyc <= 0; be_ge15 <= 0; be_occ16 <= 0; be_acc2 <= 0;
      be_edge <= 0; be_occ16_acc2 <= 0; be_starve <= 0;
    end else begin
      be_cyc <= be_cyc + 1;
      if (audit_en) begin
        if (be_occ >= 15)                       be_ge15        <= be_ge15 + 1;
        if (be_occ == 16)                       be_occ16       <= be_occ16 + 1;
        if (be_ac == 2'd2)                      be_acc2        <= be_acc2 + 1;
        if (be_occ >= 15 && be_ac == 2'd2 && be_cm == 2'd2) be_edge <= be_edge + 1;
        if (be_occ == 16 && be_ac == 2'd2) begin
          be_occ16_acc2  <= be_occ16_acc2 + 1;
          $display("[PROBE_BE01][VIOLATION] cyc=%0d occ=16 accepted 2 (window overflow)", be_cyc);
        end
        if (be_occ >= 15 && be_ac == 2'd0 && be_cm == 2'd2) be_starve <= be_starve + 1;
        if ((be_cyc % 2000) == 0)
          $display("[PROBE_BE01] cyc=%0d occ=%0d ge15=%0d occ16=%0d acc2=%0d edge=%0d occ16_acc2=%0d starve=%0d",
                   be_cyc, be_occ, be_ge15, be_occ16, be_acc2, be_edge, be_occ16_acc2, be_starve);
      end
    end
  end

endmodule

bind or_core_top structure_probes u_structure_probes (.clk(clk), .rst_n(rst_n));
