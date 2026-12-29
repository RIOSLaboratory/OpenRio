// DIRECT_JUMP：S3 每个 slot 的直接跳转目标（slot pc + 立即数），纯组合（uarch_in/DIRECT_JUMP.md）。
module DIRECT_JUMP #(
  parameter int PC_W     = fe_pkg::PC_W,
  parameter int SLOT_NUM = fe_pkg::SLOT_NUM,
  parameter int IMM_W    = fe_pkg::IMM_W
) (
  // In Static Info
  input  logic [SLOT_NUM-1:0][PC_W-1:0]  s3_slot_pc,
  input  logic [SLOT_NUM-1:0][IMM_W-1:0] s3_pd_imm,
  // Out Static Info
  output logic [SLOT_NUM-1:0][PC_W-1:0]  dj_target
);

  for (genvar s = 0; s < SLOT_NUM; s++) begin : g_slot
    logic [PC_W-1:0] imm_ext;
    assign imm_ext      = {{(PC_W-IMM_W){s3_pd_imm[s][IMM_W-1]}}, s3_pd_imm[s]};
    assign dj_target[s] = s3_slot_pc[s] + imm_ext;
  end

endmodule
