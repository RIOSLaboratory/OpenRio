module IB
  import fe_pkg::*;
(
  input  logic clk, rst_n, clear_ib, push,
  input  logic [SLOT_NUM-1:0] candidate_valid,
  input  fe_ib_entry_t [SLOT_NUM-1:0] candidate,
  input  fe_be_interface_pkg::lane_mask_t fe_ready,
  output fe_be_interface_pkg::lane_mask_t fe_be_instr_vld,
  output fe_be_interface_pkg::instr_lanes_t fe_be_instr_pld_t,
  output fe_exception_t fe_be_instr_excp,
  output logic [IB_COUNT_W-1:0] ib_free,
  output logic empty
);
  localparam int PTR_W = $clog2(IB_DEPTH);
  fe_ib_entry_t mem [IB_DEPTH];
  logic [PTR_W-1:0] head_q, tail_q;
  logic [IB_COUNT_W-1:0] count_q, n_push, n_pop;
  logic [SLOT_NUM-1:0][PTR_W-1:0] push_addr;
  logic [ISSUE_NUM-1:0] taken;
  logic exception_seen;

  assign ib_free = IB_COUNT_W'(IB_DEPTH) - count_q;
  assign empty = count_q == '0;

  always_comb begin : a_fe_be_output
    exception_seen = 1'b0;
    fe_be_instr_vld = '0;
    fe_be_instr_pld_t = '0;
    fe_be_instr_excp = '0;
    for (int lane = 0; lane < ISSUE_NUM; lane++) begin
      if (!clear_ib && count_q > IB_COUNT_W'(lane) && !exception_seen) begin
        fe_be_instr_vld[lane] = 1'b1;
        fe_be_instr_pld_t[lane] = mem[head_q + PTR_W'(lane)].payload;
        if (mem[head_q + PTR_W'(lane)].payload.fetch_excp_vld) begin
          fe_be_instr_excp = mem[head_q + PTR_W'(lane)].exception;
          exception_seen = 1'b1;
        end
      end
    end
  end

  for (genvar lane = 0; lane < ISSUE_NUM; lane++) begin : g_lane
    assign taken[lane] = &(fe_be_instr_vld[lane:0] & fe_ready[lane:0]);
  end
  assign n_pop = IB_COUNT_W'($countones(taken));

  always_comb begin
    n_push = '0;
    for (int s = 0; s < SLOT_NUM; s++) begin
      push_addr[s] = tail_q + PTR_W'(n_push);
      if (push && !clear_ib && candidate_valid[s])
        n_push = n_push + 1'b1;
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      head_q  <= '0;
      tail_q  <= '0;
      count_q <= '0;
    end else if (clear_ib) begin
      head_q  <= '0;
      tail_q  <= '0;
      count_q <= '0;
    end else begin
      head_q  <= head_q + PTR_W'(n_pop);
      tail_q  <= tail_q + PTR_W'(n_push);
      count_q <= count_q + n_push - n_pop;
      if (push) begin
        for (int s = 0; s < SLOT_NUM; s++) begin
          if (candidate_valid[s]) mem[push_addr[s]] <= candidate[s];
        end
      end
    end
  end
endmodule
