module TMQ
  import fe_pkg::*;
(
  input  logic clk, rst_n, allocate, kill, be_redirect, sfence,
  input  logic [VPN_W-1:0] vpn,
  output logic idle, done, fill, stash,
  output itlb_entry_t fill_entry,
  output logic [EXCP_W-1:0] fault_cause,
  output logic ptw_req_vld,
  output logic [VPN_W-1:0] ptw_req_vpn,
  input  logic ptw_req_ready, ptw_resp,
  input  mmu_resp_t response
);
  typedef enum logic [1:0] {EMPTY, REQUEST, RESPONSE} state_t;
  state_t state_q;
  logic [VPN_W-1:0] request_vpn_q;
  logic killed_q, drop_fault_q, sfenced_q;
  logic ret_fire, ret_fault;

  assign idle = state_q == EMPTY;
  assign ptw_req_vld = state_q == REQUEST;
  assign ptw_req_vpn = request_vpn_q;
  assign ret_fire = state_q == RESPONSE && ptw_resp;
  assign ret_fault = response.excp_vld || response.pgsz == 2'd3 ||
                     (response.pgsz == PG_2M && response.ppn[8:0] != '0) ||
                     (response.pgsz == PG_1G && response.ppn[17:0] != '0);
  assign fill = ret_fire && !ret_fault && !sfenced_q && !sfence;
  assign done = ret_fire && !killed_q && !kill && !sfence;
  assign stash = ret_fire && ret_fault && !drop_fault_q && !be_redirect && !sfence;

  assign fill_entry = '{vpn: request_vpn_q, ppn: response.ppn, pgsz: response.pgsz,
                        perm_x: response.perm_x, perm_u: response.perm_u, perm_a: response.perm_a};
  assign fault_cause = response.excp_vld ? response.excp_cause : EXC_IPF;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= EMPTY;
      request_vpn_q <= '0;
      killed_q <= 1'b0;
      drop_fault_q <= 1'b0;
      sfenced_q <= 1'b0;
    end else if (allocate) begin
      state_q <= REQUEST;
      request_vpn_q <= vpn;
      killed_q <= 1'b0;
      drop_fault_q <= 1'b0;
      sfenced_q <= 1'b0;
    end else if (!idle) begin
      if (kill || sfence) killed_q <= 1'b1;
      if (be_redirect || sfence) drop_fault_q <= 1'b1;
      if (sfence) sfenced_q <= 1'b1;
      if (ptw_req_ready && ptw_req_vld) state_q <= RESPONSE;
      if (ret_fire) state_q <= EMPTY;
    end
  end
endmodule
