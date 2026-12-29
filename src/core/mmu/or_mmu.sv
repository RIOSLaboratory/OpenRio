// OR_MMU：取指与访存共用的 L2TLB + 页表遍历器 PTW（Sv39）（改动清单 M1–M6）
//   接收 core top 仲裁后的一笔请求，一次只走一张表（串行）；L2TLB 命中直接应答，miss 由 PTW 走表。
//   PTW 只读页表、不写 A/D（Svade）；只报结构性页异常（V=0、R=0 而 W=1、保留位 [63:54] 非 0、
//   大页没对齐、最后一级仍不是叶子、VA 不是 Sv39 规范形式）；PTE 读取的权限或访存失败报访问错误。
//   应答给原始 PTE 位与页级别，权限（U / SUM / MXR / R W X / A D）由 ITLB、DTLB 查。
//   页异常、访问错误的结果不进 L2TLB。读页表经共享 NoC 的 PTW 读口（8 字节，一次 1 个在途，不带事务号）。
//   sfence_vma（SFENCE.VMA 与写 satp 共用的脉冲）：L2TLB 当拍整体作废；在途的走表照常走完、照常应答，
//   但结果不进 L2TLB（请求方自己按 epoch / stale 丢弃）。
module or_mmu (
  input  logic                   clk,
  input  logic                   rst_n,
  // satp[63:60] 是 MODE，由 BE 判定翻译使能，MMU 不看；MMU 只用 ASID（[59:44]）和 PPN（[43:0]）
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [63:0]            satp,
  /* verilator lint_on UNUSEDSIGNAL */
  input  logic                   sfence_vma,
  input  or_pmp_pkg::pmp_decoded_cfg_t pmp_entries,
  input  or_pma_pkg::pma_cfg_t    pma,
  input  logic        req_fire,
  input  logic [51:0] req_vpn,
  output logic        req_ready,
  output logic        resp_vld,
  output logic [43:0] resp_ppn,
  output logic [1:0]  resp_lvl, resp_pbmt,
  output logic        resp_r, resp_w, resp_x, resp_u, resp_a, resp_d,
  output logic        resp_pf, resp_af,
  // ---------------- 读页表（经 NoC 仲裁器）
  output logic                   m_req_vld,
  output logic [55:0]            m_req_pa,
  input  logic                   m_req_rdy,
  input  logic                   m_resp_vld,
  input  logic [63:0]            m_resp_data,
  input  logic                   m_resp_err,
  // ---------------- 状态
  output logic                   idle            // 没有在途走表（M6）
);
  localparam int L2T_N = 16;
  localparam int L2T_W = $clog2(L2T_N);

  // ---------------------------------------------------------------- L2TLB（全相联，带页级别）
  logic         t_vld  [L2T_N];
  logic [26:0]  t_vpn  [L2T_N];
  logic [1:0]   t_lvl  [L2T_N];
  logic [15:0]  t_asid [L2T_N];
  logic         t_g    [L2T_N];
  logic [43:0]  t_ppn  [L2T_N];
  logic [7:0]   t_perm [L2T_N];   // {d, a, g, u, x, w, r, v} 低 8 位原样
  logic [1:0]   t_pbmt [L2T_N];
  logic [L2T_W-1:0] t_rr_q;

  function automatic logic [26:0] vmask(input logic [1:0] lvl);
    case (lvl)
      2'd2:    return {9'h1FF, 18'd0};
      2'd1:    return {18'h3FFFF, 9'd0};
      default: return {27{1'b1}};
    endcase
  endfunction

  // ---------------------------------------------------------------- 状态机
  typedef enum logic [2:0] {
    S_IDLE = 3'd0, S_LOOK = 3'd1, S_REQ = 3'd2,
    S_WAIT = 3'd3, S_RESP = 3'd4, S_CHECK = 3'd5
  } st_e;
  st_e                st_q;
  logic [26:0]        vpn_q;
  logic               bad_va_q;
  logic [1:0]         lvl_q;
  logic [43:0]        base_q;
  logic               g_acc_q;        // 走过的各级 G 位之或
  logic               stale_q;        // 走表期间来过 sfence_vma：结果不进 L2TLB
  // 结果
  logic               r_pf_q, r_af_q;
  logic [43:0]        r_ppn_q;
  logic [1:0]         r_lvl_q;
  // r_perm_q 是 PTE[7:0]：bit0 = V（走到叶子时恒为 1）、bit5 = G（只用于 L2TLB 内部 g_acc_q，响应口不带 G），这两位不输出
  /* verilator lint_off UNUSEDSIGNAL */
  logic [7:0]         r_perm_q;
  /* verilator lint_on UNUSEDSIGNAL */
  logic [1:0]         r_pbmt_q;

  logic [15:0] asid;
  assign asid = satp[59:44];

  assign req_ready = rst_n && (st_q == S_IDLE);

  // L2TLB 查找（S_LOOK 拍，用寄存的 VPN）
  logic             l_hit;
  logic [L2T_W-1:0] l_idx;
  always_comb begin
    l_hit = 1'b0; l_idx = '0;
    for (int i = L2T_N-1; i >= 0; i--)
      if (t_vld[i] && (t_g[i] || (t_asid[i] == asid)) && (((t_vpn[i] ^ vpn_q) & vmask(t_lvl[i])) == '0)) begin
        l_hit = 1'b1; l_idx = L2T_W'(i);
      end
  end

  // 读页表的地址：base * 4096 + VPN[lvl] * 8
  logic [8:0] vpn_seg;
  always_comb
    case (lvl_q)
      2'd2:    vpn_seg = vpn_q[26:18];
      2'd1:    vpn_seg = vpn_q[17:9];
      default: vpn_seg = vpn_q[8:0];
    endcase
  assign m_req_vld = (st_q == S_REQ);
  assign m_req_pa  = {base_q, vpn_seg, 3'b000};

  // An implicit Sv39 PTE read is one aligned eight-byte S-mode access.
  logic pte_pmp_ok, pte_pma_ok;
  or_pma_pkg::pma_attr_t pte_pma;
  or_pmp_checker u_pmp_checker (
    .entries_i(pmp_entries), .pa_i(m_req_pa), .size_bytes_i(4'd8),
    .priv_i(2'd1), .need_r_i(1'b1), .need_w_i(1'b0), .need_x_i(1'b0),
    .allow_o(pte_pmp_ok)
  );
  // An aligned PTE cannot straddle a PMA page. This platform's walker
  // uses the cacheable RAM line-read port, so do not send it to IO.
  assign pte_pma = or_pma_pkg::pma_lookup(pma, m_req_pa[55:12]);
  assign pte_pma_ok = pte_pma.a && pte_pma.c;

  // PTE 判定
  // pte[9:8] 是 RSW（软件保留位），硬件不用
  /* verilator lint_off UNUSEDSIGNAL */
  logic [63:0] pte;
  /* verilator lint_on UNUSEDSIGNAL */
  logic        p_v, p_r, p_w, p_x, p_leaf, p_rsv, p_misal, p_pf;
  assign pte     = m_resp_data;
  assign p_v     = pte[0];
  assign p_r     = pte[1];
  assign p_w     = pte[2];
  assign p_x     = pte[3];
  assign p_leaf  = p_r || p_x;
  assign p_rsv   = (pte[63:54] != '0);                          // 不支持 Svpbmt、Svnapot：PBMT、N 都算保留位
  assign p_misal = ((lvl_q == 2'd2) && (pte[27:10] != '0)) ||   // 1G 页：PPN[1:0] 须为 0
                   ((lvl_q == 2'd1) && (pte[18:10] != '0));     // 2M 页：PPN[0] 须为 0
  assign p_pf    = !p_v || (!p_r && p_w) || p_rsv || (p_leaf && p_misal) || (!p_leaf && (lvl_q == 2'd0));

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st_q <= S_IDLE; vpn_q <= '0; bad_va_q <= 1'b0;
      lvl_q <= '0; base_q <= '0; g_acc_q <= 1'b0; stale_q <= 1'b0;
      r_pf_q <= 1'b0; r_af_q <= 1'b0; r_ppn_q <= '0; r_lvl_q <= '0; r_perm_q <= '0; r_pbmt_q <= '0;
      t_rr_q <= '0;
      for (int i = 0; i < L2T_N; i++) begin
        t_vld[i] <= 1'b0; t_vpn[i] <= '0; t_lvl[i] <= '0; t_asid[i] <= '0; t_g[i] <= 1'b0;
        t_ppn[i] <= '0; t_perm[i] <= '0; t_pbmt[i] <= '0;
      end
    end else begin
      if (sfence_vma) begin
        for (int i = 0; i < L2T_N; i++) t_vld[i] <= 1'b0;
        if (st_q != S_IDLE) stale_q <= 1'b1;
      end
      case (st_q)
        S_IDLE: begin
          stale_q <= 1'b0;
          if (req_fire) begin
            st_q <= S_LOOK;
            vpn_q <= req_vpn[26:0];
            bad_va_q <= req_vpn[51:27] != {25{req_vpn[26]}};
          end
        end
        S_LOOK: begin
          r_pf_q <= 1'b0; r_af_q <= 1'b0;
          if (bad_va_q) begin
            r_pf_q <= 1'b1; st_q <= S_RESP;
          end else if (l_hit && !sfence_vma) begin
            r_ppn_q  <= t_ppn[l_idx];
            r_lvl_q  <= t_lvl[l_idx];
            r_perm_q <= t_perm[l_idx];
            r_pbmt_q <= t_pbmt[l_idx];
            st_q     <= S_RESP;
          end else begin
            lvl_q   <= 2'd2;
            base_q  <= satp[43:0];
            g_acc_q <= 1'b0;
            st_q    <= S_CHECK;
          end
        end
        S_CHECK: if (!sfence_vma) begin
          if (pte_pmp_ok && pte_pma_ok) begin
            st_q <= S_REQ;
          end else begin
            r_af_q <= 1'b1;
            st_q   <= S_RESP;
          end
        end
        // NoC may reserve a tag before asserting ready. An offered request
        // stays stable through the handshake and its response is drained.
        S_REQ: if (m_req_rdy) st_q <= S_WAIT;
        S_WAIT: if (m_resp_vld) begin
          if (m_resp_err) begin
            r_af_q <= 1'b1; st_q <= S_RESP;
          end else if (p_pf) begin
            r_pf_q <= 1'b1; st_q <= S_RESP;
          end else if (p_leaf) begin
            r_ppn_q  <= pte[53:10];
            r_lvl_q  <= lvl_q;
            r_perm_q <= {pte[7:6], pte[5] | g_acc_q, pte[4:0]};
            r_pbmt_q <= pte[62:61];
            st_q     <= S_RESP;
            if (!stale_q && !sfence_vma) begin
              t_vld[t_rr_q]  <= 1'b1;
              t_vpn[t_rr_q]  <= vpn_q;
              t_lvl[t_rr_q]  <= lvl_q;
              t_asid[t_rr_q] <= asid;
              t_g[t_rr_q]    <= pte[5] | g_acc_q;
              t_ppn[t_rr_q]  <= pte[53:10];
              t_perm[t_rr_q] <= {pte[7:6], pte[5] | g_acc_q, pte[4:0]};
              t_pbmt[t_rr_q] <= pte[62:61];
              t_rr_q         <= t_rr_q + 1'b1;
            end
          end else begin
            g_acc_q <= g_acc_q | pte[5];
            base_q  <= pte[53:10];
            lvl_q   <= lvl_q - 2'd1;
            st_q    <= S_CHECK;
          end
        end
        S_RESP: st_q <= S_IDLE;
        default: st_q <= S_IDLE;
      endcase
    end
  end

  // 应答（S_RESP 一拍，请求方不反压）
  assign resp_vld = st_q == S_RESP;
  assign resp_ppn = r_ppn_q;
  assign resp_lvl = r_lvl_q;
  assign resp_pbmt = r_pbmt_q;
  assign resp_r = r_perm_q[1];
  assign resp_w = r_perm_q[2];
  assign resp_x = r_perm_q[3];
  assign resp_u = r_perm_q[4];
  assign resp_a = r_perm_q[6];
  assign resp_d = r_perm_q[7];
  assign resp_pf = r_pf_q;
  assign resp_af = r_af_q;

  assign idle = (st_q == S_IDLE);
endmodule
