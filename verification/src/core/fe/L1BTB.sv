module L1BTB
  import fe_pkg::*;
(
  input  logic clk, rst_n, fence_i, sleep_flush,
  input  logic s1_lookup, s2_ready, s1_to_s2, btb_read,
  input  logic s2_busy, s2_first, flush_s2,
  output logic btb_fetch_grant, btb_redirect,
  input  logic [PC_W-1:0] s1_pc, s2_pc,
  output btb_pred_t prediction,
  input  logic update_valid,
  input  btb_upd_t update,
  output logic update_ready, idle
);
  btb_way_t [BTB_WAYS-1:0] table_q [BTB_SETS];
  logic [BTB_WAY_W-1:0] replace_q [BTB_SETS];
  btb_way_t [BTB_WAYS-1:0] s2_ways_q, pending_ways_q, write_ways, read_ways;
  btb_upd_t pending_q;
  logic pending_valid_q, write_valid, advance_replace;
  logic [BTB_IDX_W-1:0] write_set, update_set, read_set;
  logic [BTB_TAG_W-1:0] write_tag;
  logic [SLOT_W-1:0] write_slot;

  function automatic logic [BTB_IDX_W-1:0] index_of(input logic [PC_W-1:0] pc);
    return BTB_IDX_W'((pc >> FETCH_OFF_W) & PC_W'(BTB_SETS-1));
  endfunction

  assign idle = !pending_valid_q;
  assign btb_redirect = s2_busy && !flush_s2 && s2_first && prediction.taken;
  assign btb_fetch_grant = s1_lookup && s2_ready;
  assign update_set = index_of(update.pc);
  assign write_set = index_of(pending_q.pc);
  assign read_set = btb_read ? index_of(s1_pc) : update_set;
  assign update_ready = !btb_fetch_grant && !(pending_valid_q && write_set == update_set);
  assign write_tag = pending_q.pc[PC_W-1:BTB_TAG_LOW];
  assign write_slot = SLOT_W'(pending_q.pc >> 1);
  assign read_ways = fence_i ? '0 : (write_valid && read_set == write_set ? write_ways : table_q[read_set]);

  always_comb begin : a_write
    logic matched, full;
    int hit_way, victim;
    logic [CTR_W-1:0] next_ctr;

    write_ways = pending_ways_q;
    write_valid = 1'b0;
    advance_replace = 1'b0;
    matched = 1'b0;
    full = 1'b1;
    hit_way = 0;
    victim = int'(replace_q[write_set]);
    next_ctr = '0;
    for (int w = BTB_WAYS-1; w >= 0; w--) begin
      if (!pending_ways_q[w].valid) begin
        full = 1'b0;
        victim = w;
      end
      if (pending_ways_q[w].valid && pending_ways_q[w].tag == write_tag &&
          pending_ways_q[w].slot == write_slot) begin
        matched = 1'b1;
        hit_way = w;
      end
    end
    if (pending_valid_q) begin
      if (pending_q.kind == UPD_INVAL) begin
        for (int w = 0; w < BTB_WAYS; w++) begin
          if (pending_q.way_mask[w] && pending_ways_q[w].valid &&
              pending_ways_q[w].tag == write_tag && pending_ways_q[w].slot == pending_q.way_slot[w]) begin
            write_ways[w].valid = 1'b0;
            write_valid = 1'b1;
          end
        end
      end else if (matched) begin
        next_ctr = pending_ways_q[hit_way].ctr;
        if (pending_q.taken && !(&next_ctr)) next_ctr = next_ctr + 1'b1;
        if (!pending_q.taken && (|next_ctr)) next_ctr = next_ctr - 1'b1;
        if (next_ctr != pending_ways_q[hit_way].ctr ||
            (pending_q.taken && pending_q.target != pending_ways_q[hit_way].target)) begin
          write_valid = 1'b1;
          write_ways[hit_way].ctr = next_ctr;
          write_ways[hit_way].br_type = pending_q.br_type;
          if (pending_q.taken) write_ways[hit_way].target = pending_q.target;
        end
      end else if (pending_q.taken && trainable(pending_q.br_type)) begin
        write_valid = 1'b1;
        advance_replace = full;
        write_ways[victim] = '{valid: 1'b1, tag: write_tag, slot: write_slot,
                              br_type: pending_q.br_type, ctr: CTR_WT, target: pending_q.target};
      end
    end
  end

  always_comb begin : a_predict
    logic taken;
    logic [SLOT_W-1:0] start_slot;
    start_slot = SLOT_W'(s2_pc >> 1);
    prediction = '0;
    for (int w = 0; w < BTB_WAYS; w++) begin
      prediction.hit[w] = s2_ways_q[w].valid && s2_ways_q[w].tag == s2_pc[PC_W-1:BTB_TAG_LOW] &&
                          s2_ways_q[w].slot >= start_slot;
      prediction.slot[w] = s2_ways_q[w].slot;
      prediction.ctr[w] = s2_ways_q[w].ctr;
      taken = prediction.hit[w] && ((s2_ways_q[w].br_type == BR_COND && s2_ways_q[w].ctr[CTR_W-1]) ||
                                    s2_ways_q[w].br_type == BR_IND || s2_ways_q[w].br_type == BR_INDCALL);
      if (taken && (!prediction.taken || s2_ways_q[w].slot < prediction.taken_slot)) begin
        prediction.taken = 1'b1;
        prediction.taken_slot = s2_ways_q[w].slot;
        prediction.target = s2_ways_q[w].target;
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pending_valid_q <= 1'b0;
      pending_q <= '0;
      pending_ways_q <= '0;
      s2_ways_q <= '0;
      for (int i = 0; i < BTB_SETS; i++) begin
        table_q[i] <= '0;
        replace_q[i] <= '0;
      end
    end else begin
      if (fence_i) begin
        for (int i = 0; i < BTB_SETS; i++)
          for (int w = 0; w < BTB_WAYS; w++) table_q[i][w].valid <= 1'b0;
      end else if (write_valid) table_q[write_set] <= write_ways;

      if (advance_replace)
        replace_q[write_set] <= replace_q[write_set] == BTB_WAY_W'(BTB_WAYS-1) ? '0 : replace_q[write_set] + 1'b1;
      pending_valid_q <= update_valid && update_ready && !fence_i;
      if (update_valid && update_ready && !fence_i) begin
        pending_q <= update;
        pending_ways_q <= read_ways;
      end
      if (sleep_flush) s2_ways_q <= '0;
      else if (btb_read && s1_to_s2) s2_ways_q <= read_ways;
    end
  end
endmodule
