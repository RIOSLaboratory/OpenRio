module PRECHECK
  import fe_pkg::*;
(
  input  logic check_first,
  input  s3_line_t line,
  input  logic [SLOT_NUM-1:0][PC_W-1:0] slot_pc, next_pc, direct_target,
  input  logic ras_top_valid,
  input  logic [PC_W-1:0] ras_top,
  output logic redirect, invalidate,
  output logic [PC_W-1:0] redirect_pc,
  output chk_inval_t invalidation,
  output logic [SLOT_NUM-1:0] valid_mask, branch_mask,
  output fe_ib_entry_t [SLOT_NUM-1:0] candidate,
  output bpf_entry_t [SLOT_NUM-1:0] branches,
  output logic [SLOT_COUNT_W-1:0] k, b,
  output logic [1:0] ras_op,
  output logic [PC_W-1:0] ras_addr
);
  logic [SLOT_NUM-1:0] needs_redirect, false_hit, fixes_target;
  logic [SLOT_NUM-1:0][PC_W-1:0] targets;
  logic has_redirect, taken;
  logic [SLOT_W-1:0] selected_slot, end_slot;
  logic [PC_W-1:0] target;

  for (genvar s = 0; s < SLOT_NUM; s++) begin : g_redirect
    logic predicted_here, in_range, direct, ras_jump, incomplete;
    assign predicted_here = line.pred.taken && line.pred.taken_slot == SLOT_W'(s);
    if (s == 0) assign in_range = 1'b1;
    else assign in_range = !line.pred.taken || SLOT_W'(s) <= line.pred.taken_slot;
    assign direct = line.decoded.br_type[s] == BR_JAL || line.decoded.br_type[s] == BR_CALL;
    assign ras_jump = ras_top_valid &&
                      (line.decoded.br_type[s] == BR_RET || line.decoded.br_type[s] == BR_POPPUSH);
    assign incomplete = s == SLOT_NUM-1 && line.decoded.tail_incomplete;
    assign false_hit[s] = predicted_here && line.decoded.br_type[s] == BR_NONE;
    assign fixes_target[s] = predicted_here && line.decoded.br_type[s] == BR_COND &&
                             line.pred.target != direct_target[s];
    assign needs_redirect[s] = !line.excp_vld && in_range &&
                               (direct || ras_jump || false_hit[s] || fixes_target[s]);
    assign targets[s] = false_hit[s] ? (line.decoded.start[s] && !incomplete ? next_pc[s] : slot_pc[s] + (incomplete ? PC_W'(0) : PC_W'(2)))
                       : (ras_jump ? ras_top : direct_target[s]);
  end

  SLOT_ARB #(.PC_W(PC_W), .SLOT_NUM(SLOT_NUM), .SLOT_W(SLOT_W)) u_select (
    .need(needs_redirect), .tgt(targets), .any(has_redirect),
    .sel_slot(selected_slot), .sel_tgt(redirect_pc)
  );

  assign redirect = check_first && has_redirect;
  assign taken = has_redirect ? !false_hit[selected_slot] : line.pred.taken;
  assign target = has_redirect ? redirect_pc : line.pred.target;
  assign end_slot = has_redirect ? selected_slot : (line.pred.taken ? line.pred.taken_slot : SLOT_W'(SLOT_NUM-1));
  assign invalidation.pc = line.pc;
  assign invalidation.way_slot = line.pred.slot;
  for (genvar w = 0; w < BTB_WAYS; w++) begin : g_inval
    assign invalidation.way_mask[w] = !line.excp_vld && line.pred.hit[w] &&
      line.pred.slot[w] <= end_slot && line.decoded.br_type[line.pred.slot[w]] == BR_NONE;
  end
  assign invalidate = check_first && (|invalidation.way_mask);

  always_comb begin : a_candidate
    int last;
    valid_mask = '0;
    branch_mask = '0;
    candidate = '0;
    branches = '0;
    ras_op = RAS_NONE;
    ras_addr = '0;
    last = 0;
    if (line.excp_vld) begin
      valid_mask[0] = 1'b1;
      candidate[0].payload.pc = pc_expand(line.decoded.is_cross ? slot_pc[0] : line.pc);
      candidate[0].payload.inst_bits = NOP;
      candidate[0].payload.fetch_excp_vld = 1'b1;
      candidate[0].exception.valid = 1'b1;
      candidate[0].exception.cause = line.excp_cause;
      candidate[0].exception.tval = pc_expand(line.pc);
    end else begin
      for (int s = 0; s < SLOT_NUM; s++) begin
        if (SLOT_W'(s) <= end_slot && line.decoded.start[s] &&
            !(s == SLOT_NUM-1 && line.decoded.tail_incomplete)) begin
          last = s;
          valid_mask[s] = 1'b1;
          candidate[s].payload.pc = pc_expand(slot_pc[s]);
          candidate[s].payload.inst_bits = line.expanded.inst_raw[s];
          candidate[s].payload.is_compressed = line.expanded.is_rvc[s];
          candidate[s].payload.inst_expanded = line.expanded.inst32[s];
          candidate[s].payload.rvc_ill = line.expanded.rvc_ill[s];
          candidate[s].payload.opnd = line.expanded.opnd[s];
          candidate[s].payload.pred_target_pc = pc_expand(target);
          branch_mask[s] = trainable(line.decoded.br_type[s]);
          if (branch_mask[s]) begin
            branches[s].is_cross = s == 0 && line.decoded.is_cross;
            branches[s].target_fixed = has_redirect && selected_slot == SLOT_W'(s) && fixes_target[s];
            for (int w = BTB_WAYS-1; w >= 0; w--) begin
              if (line.pred.hit[w] && line.pred.slot[w] == SLOT_W'(s)) begin
                branches[s].hit = 1'b1;
                branches[s].ctr = line.pred.ctr[w];
              end
            end
          end
          if (ras_op == RAS_NONE) begin
            case (line.decoded.br_type[s])
              BR_CALL, BR_INDCALL: ras_op = RAS_PUSH;
              BR_RET: ras_op = RAS_POP;
              BR_POPPUSH: ras_op = RAS_POPPUSH;
              default: ras_op = RAS_NONE;
            endcase
            if (ras_op != RAS_NONE) ras_addr = next_pc[s];
          end
        end
      end
      if (|valid_mask) candidate[last].payload.pred_taken = taken;
    end
    k = SLOT_COUNT_W'($countones(valid_mask));
    b = SLOT_COUNT_W'($countones(branch_mask));
  end
endmodule
