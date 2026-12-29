module MMU_Ctrl (
  input logic clk, rst_n,
  input logic fe_req_vld, cache_req_vld, mmu_req_ready, mmu_resp_vld,
  input logic [26:0] fe_vpn, cache_vpn,
  input logic [43:0] ppn,
  input logic r, w, x, u, a, d, pf, af,
  output logic [51:0] mmu_vpn,
  output logic [63:0] cache_pte,
  output logic fault,
  output logic [3:0] fe_cause,
  output logic [4:0] cache_cause,
  output logic fe_hsk_success, cache_hsk_success, mmu_req_fire,
  output logic fe_resp_vld, cache_resp_vld
);
  logic sel_cache, owner_cache_q;
  logic [26:0] vpn;
  assign vpn = sel_cache ? cache_vpn : fe_vpn;
  assign mmu_vpn = {{25{vpn[26]}}, vpn};
  assign cache_pte = {10'b0,ppn,2'b0,d,a,1'b0,u,x,w,r,1'b1};
  assign fault = pf || af;
  assign fe_cause = pf ? 4'd12 : af ? 4'd1 : 4'd0;
  assign cache_cause = pf ? 5'd13 : af ? 5'd5 : 5'd0;
  assign sel_cache = cache_req_vld;
  assign cache_hsk_success = cache_req_vld && mmu_req_ready;
  assign fe_hsk_success = fe_req_vld && !sel_cache && mmu_req_ready;
  assign mmu_req_fire = fe_hsk_success || cache_hsk_success;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      owner_cache_q <= 1'b0;
    end else if (mmu_req_fire) begin
      owner_cache_q <= sel_cache;
    end
  end
  assign fe_resp_vld = mmu_resp_vld && !owner_cache_q;
  assign cache_resp_vld = mmu_resp_vld && owner_cache_q;
endmodule
