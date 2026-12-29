// SLOT_ARB：按 slot 顺序选出最早一个需要纠正的 slot 及其目标，PRECHECK 私有子模块（uarch_in/SLOT_ARB.md）。
module SLOT_ARB #(
  parameter int PC_W     = fe_pkg::PC_W,
  parameter int SLOT_NUM = fe_pkg::SLOT_NUM,
  parameter int SLOT_W   = fe_pkg::SLOT_W
) (
  // In Static Info
  input  logic [SLOT_NUM-1:0]           need,
  input  logic [SLOT_NUM-1:0][PC_W-1:0] tgt,
  // Out Static Info
  output logic                          any,
  output logic [SLOT_W-1:0]             sel_slot,
  output logic [PC_W-1:0]               sel_tgt
);

  logic [SLOT_NUM-1:0] first;

  for (genvar s = 0; s < SLOT_NUM; s++) begin : g_first
    if (s == 0) begin : g_s0
      assign first[s] = need[s];
    end else begin : g_sn
      assign first[s] = need[s] & ~(|need[s-1:0]);
    end
  end

  assign any = |need;

  always_comb begin
    sel_slot = '0;
    sel_tgt  = '0;
    for (int s = 0; s < SLOT_NUM; s++) begin
      sel_slot = sel_slot | (first[s] ? SLOT_W'(s) : '0);
      sel_tgt  = sel_tgt  | (first[s] ? tgt[s]     : '0);
    end
  end

endmodule
