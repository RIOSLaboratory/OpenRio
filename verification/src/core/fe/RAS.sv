// RAS：16 深返回地址栈，含推测栈与提交栈（uarch_in/RAS.md）。
module RAS
  import fe_pkg::cmt_t;
  import fe_pkg::RAS_PUSH;
  import fe_pkg::RAS_POP;
  import fe_pkg::RAS_POPPUSH;
#(
  parameter int PC_W      = fe_pkg::PC_W,
  parameter int RAS_DEPTH = fe_pkg::RAS_DEPTH,
  parameter int RAS_PTR_W = fe_pkg::idx_width(RAS_DEPTH),
  parameter int RAS_CNT_W = $clog2(RAS_DEPTH+1)
) (
  input  logic            clk,
  input  logic            rst_n,
  // In-event
  input  logic            s3_accept,
  input  logic            m_cmt,
  input  cmt_t            m_cmt_payload,
  input  logic            recover,
  // In Static Info
  input  logic [1:0]      chk_ras_op,
  input  logic [PC_W-1:0] chk_ras_addr,
  // Out Static Info
  output logic            ras_top_vld,
  output logic [PC_W-1:0] ras_top
);

  localparam logic [RAS_CNT_W-1:0] CNT_FULL = RAS_CNT_W'(RAS_DEPTH);

  // ================= Data structure =================
  logic [RAS_PTR_W-1:0]          cm_top_q, sp_top_q;
  logic [RAS_CNT_W-1:0]          cm_cnt_q, sp_cnt_q;
  logic [RAS_DEPTH-1:0][PC_W-1:0] cm_stk;  // entry.payload.cm_stk[i]
  logic [RAS_DEPTH-1:0][PC_W-1:0] sp_stk;  // entry.payload.sp_stk[i]

  // ================= 提交栈 =================
  logic                 cm_push_fire, cm_pop_fire, cm_rpl;
  logic [RAS_PTR_W-1:0] cm_top_inc, cm_top_dec, cm_top_nx;
  logic [RAS_CNT_W-1:0] cm_cnt_inc, cm_cnt_dec, cm_cnt_nx;
  logic [PC_W-1:0]      cm_addr;
  logic [RAS_DEPTH-1:0][PC_W-1:0] cm_stk_nx;

  assign cm_push_fire = m_cmt & m_cmt_payload.is_call & (~m_cmt_payload.is_ret | (cm_cnt_q == '0));
  assign cm_pop_fire  = m_cmt & ~m_cmt_payload.is_call & m_cmt_payload.is_ret & (cm_cnt_q != '0);
  assign cm_rpl       = m_cmt & m_cmt_payload.is_call & m_cmt_payload.is_ret & (cm_cnt_q != '0);

  assign cm_top_inc = cm_top_q == RAS_PTR_W'(RAS_DEPTH-1) ? '0 : cm_top_q + 1'b1;
  assign cm_top_dec = cm_top_q == '0 ? RAS_PTR_W'(RAS_DEPTH-1) : cm_top_q - 1'b1;
  assign cm_cnt_inc = (cm_cnt_q == CNT_FULL) ? cm_cnt_q : cm_cnt_q + 1'b1;
  assign cm_cnt_dec = cm_cnt_q - 1'b1;
  assign cm_top_nx  = cm_push_fire ? cm_top_inc : (cm_pop_fire ? cm_top_dec : cm_top_q);
  assign cm_cnt_nx  = cm_push_fire ? cm_cnt_inc : (cm_pop_fire ? cm_cnt_dec : cm_cnt_q);
  // 返回地址按 PC_W 位取模相加
  assign cm_addr    = m_cmt_payload.pc + (m_cmt_payload.is_rvc ? PC_W'(2) : PC_W'(4));

  for (genvar i = 0; i < RAS_DEPTH; i++) begin : g_cm
    logic cm_wr;
    assign cm_wr        = (cm_push_fire & (RAS_PTR_W'(i) == cm_top_inc)) | (cm_rpl & (RAS_PTR_W'(i) == cm_top_q));
    assign cm_stk_nx[i] = cm_wr ? cm_addr : cm_stk[i];
  end

  // ================= 推测栈 =================
  logic                 sp_restore_fire, sp_push_fire, sp_pop_fire, sp_rpl;
  logic [RAS_PTR_W-1:0] sp_top_inc;
  logic [RAS_DEPTH-1:0] sp_wr;

  assign sp_restore_fire = recover;
  assign sp_push_fire    = s3_accept & ((chk_ras_op == RAS_PUSH) | ((chk_ras_op == RAS_POPPUSH) & (sp_cnt_q == '0)));
  assign sp_pop_fire     = s3_accept & (chk_ras_op == RAS_POP) & (sp_cnt_q != '0);
  assign sp_rpl          = s3_accept & (chk_ras_op == RAS_POPPUSH) & (sp_cnt_q != '0);
  assign sp_top_inc      = sp_top_q == RAS_PTR_W'(RAS_DEPTH-1) ? '0 : sp_top_q + 1'b1;

  for (genvar i = 0; i < RAS_DEPTH; i++) begin : g_sp
    assign sp_wr[i] = (sp_push_fire & (RAS_PTR_W'(i) == sp_top_inc)) | (sp_rpl & (RAS_PTR_W'(i) == sp_top_q));
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cm_top_q <= '0;
      cm_cnt_q <= '0;
      sp_top_q <= '0;
      sp_cnt_q <= '0;
      cm_stk   <= '0;
      sp_stk   <= '0;
    end else begin
      cm_top_q <= cm_top_nx;
      cm_cnt_q <= cm_cnt_nx;
      cm_stk   <= cm_stk_nx;
      if (sp_restore_fire) begin
        sp_top_q <= cm_top_nx;
        sp_cnt_q <= cm_cnt_nx;
        sp_stk   <= cm_stk_nx;
      end else begin
        if (sp_push_fire) begin
          sp_top_q <= sp_top_inc;
          sp_cnt_q <= (sp_cnt_q == CNT_FULL) ? sp_cnt_q : sp_cnt_q + 1'b1;
        end else if (sp_pop_fire) begin
          sp_top_q <= sp_top_q == '0 ? RAS_PTR_W'(RAS_DEPTH-1) : sp_top_q - 1'b1;
          sp_cnt_q <= sp_cnt_q - 1'b1;
        end
        for (int i = 0; i < RAS_DEPTH; i++) begin
          if (sp_wr[i]) sp_stk[i] <= chk_ras_addr;
        end
      end
    end
  end

  assign ras_top_vld = (sp_cnt_q != '0);
  assign ras_top     = sp_stk[sp_top_q];

  // lint：提交分支的 taken、target、br_type 按文档不参与 RAS
  logic unused_ok;
  assign unused_ok = ^{m_cmt_payload.taken, m_cmt_payload.target, m_cmt_payload.br_type};

endmodule
