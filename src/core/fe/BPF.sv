module BPF
  import fe_pkg::*;
#(
  parameter int BPF_DEPTH = fe_pkg::BPF_DEPTH,
  parameter int HOLD_DEPTH = BPF_HOLD_DEPTH
)(
  input  logic clk, rst_n, push,
  input  logic [SLOT_NUM-1:0] branch_mask,
  input  bpf_entry_t [SLOT_NUM-1:0] branches,
  input  logic commit_valid, be_redirect, fence_i,
  input  cmt_t commit_data,
  input  logic invalidate,
  input  chk_inval_t invalidation,
  output logic [$clog2(BPF_DEPTH+1)-1:0] free_count,
  output logic update_valid,
  output btb_upd_t update,
  input  logic update_ready,
  output logic idle
);
  localparam int PTR_W = idx_width(BPF_DEPTH);
  localparam int COUNT_W = $clog2(BPF_DEPTH+1);
  localparam int HOLD_PTR_W = idx_width(HOLD_DEPTH);
  localparam int HOLD_COUNT_W = $clog2(HOLD_DEPTH+1);
  bpf_entry_t queue [BPF_DEPTH];
  btb_upd_t hold_queue [HOLD_DEPTH];
  chk_inval_t invalidation_q;
  logic invalidate_q;
  logic [PTR_W-1:0] head_q, tail_q, tail_after_push;
  logic [COUNT_W-1:0] count_q, n_push;
  logic [SLOT_NUM-1:0][PTR_W-1:0] write_ptr;
  logic [HOLD_PTR_W-1:0] hold_head_q, hold_tail_q;
  logic [HOLD_COUNT_W-1:0] hold_count_q;
  logic commit_pop, new_train, has_inval, has_hold;
  logic take_inval, take_hold, take_new, hold_push;
  bpf_entry_t head;
  btb_upd_t training;
  chk_inval_t inval;

  function automatic logic [PTR_W-1:0] next_ptr(input logic [PTR_W-1:0] p);
    return p == PTR_W'(BPF_DEPTH-1) ? '0 : p + 1'b1;
  endfunction

  function automatic logic [HOLD_PTR_W-1:0] next_hold(input logic [HOLD_PTR_W-1:0] p);
    return p == HOLD_PTR_W'(HOLD_DEPTH-1) ? '0 : p + 1'b1;
  endfunction

  assign free_count = COUNT_W'(BPF_DEPTH) - count_q;
  assign idle = count_q == '0 && hold_count_q == '0 && !invalidate_q;
  assign commit_pop = commit_valid && trainable(commit_data.br_type) &&
                      !commit_data.is_ret && count_q != '0;
  assign head = queue[head_q];
  assign new_train = commit_pop && (head.target_fixed ||
                    !((!head.hit && !commit_data.taken) ||
                      (head.hit && commit_data.br_type == BR_COND &&
                        (commit_data.taken ? (&head.ctr) : !(|head.ctr)))));
  assign training = '{kind: UPD_TRAIN,
                      pc: head.is_cross ? fetch_base(commit_data.pc) + PC_W'(FETCH_BYTES) : commit_data.pc,
                      taken: commit_data.taken, target: commit_data.target,
                      br_type: commit_data.br_type, way_mask: '0, way_slot: '0};

  assign has_inval = invalidate_q;
  assign inval = invalidation_q;
  assign has_hold = hold_count_q != '0;
  assign update_valid = has_inval || has_hold || new_train;
  assign update = has_inval ? '{kind: UPD_INVAL, pc: inval.pc, taken: 1'b0, target: '0,
                               br_type: BR_NONE, way_mask: inval.way_mask, way_slot: inval.way_slot}
                 : has_hold ? hold_queue[hold_head_q]
                 : new_train ? training : '0;
  assign take_inval = update_ready && has_inval;
  assign take_hold = update_ready && !has_inval && has_hold;
  assign take_new = update_ready && !has_inval && !has_hold && new_train;
  assign hold_push = new_train && !take_new && (hold_count_q < HOLD_COUNT_W'(HOLD_DEPTH) || take_hold);

  always_comb begin
    logic [PTR_W-1:0] ptr;
    ptr = tail_q;
    n_push = '0;
    for (int s = 0; s < SLOT_NUM; s++) begin
      write_ptr[s] = ptr;
      if (push && branch_mask[s]) begin
        ptr = next_ptr(ptr);
        n_push = n_push + 1'b1;
      end
    end
    tail_after_push = ptr;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      head_q <= '0;
      tail_q <= '0;
      count_q <= '0;
      hold_head_q <= '0;
      hold_tail_q <= '0;
      hold_count_q <= '0;
      invalidate_q <= 1'b0;
      invalidation_q <= '0;
    end else begin
      if (be_redirect || fence_i) begin
        head_q <= '0;
        tail_q <= '0;
        count_q <= '0;
      end else begin
        count_q <= count_q + n_push - COUNT_W'(commit_pop);
        if (commit_pop) head_q <= next_ptr(head_q);
        tail_q <= tail_after_push;
        for (int s = 0; s < SLOT_NUM; s++)
          if (push && branch_mask[s]) queue[write_ptr[s]] <= branches[s];
      end

      if (fence_i) begin
        hold_head_q <= '0;
        hold_tail_q <= '0;
        hold_count_q <= '0;
        invalidate_q <= 1'b0;
      end else begin
        if (invalidate) invalidation_q <= invalidation;
        invalidate_q <= invalidate || (has_inval && !take_inval);
        if (take_hold) hold_head_q <= next_hold(hold_head_q);
        if (hold_push) begin
          hold_queue[hold_tail_q] <= training;
          hold_tail_q <= next_hold(hold_tail_q);
        end
        hold_count_q <= hold_count_q + HOLD_COUNT_W'(hold_push) - HOLD_COUNT_W'(take_hold);
      end
    end
  end
endmodule
