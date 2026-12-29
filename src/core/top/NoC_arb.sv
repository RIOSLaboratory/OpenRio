// One command per cycle. A tag is reserved on presentation and freed on response.
module NoC_arb #(parameter int TAG_W = 3) (
  input  logic clk, rst_n,
  input  logic evict_valid, refill_valid, l2_req_vld, walk_valid,
  input  logic [49:0] evict_line, refill_line, l2_req_pa_line,
  input  logic [511:0] evict_data,
  input  logic [1:0] refill_id,
  input  logic l2_req_id,
  input  logic [55:0] walk_pa,
  output logic evict_ready, refill_ready, l2_req_ready, walk_ready,
  output logic i_response, l2_resp_id, l2_resp_err,
  output logic [511:0] l2_resp_data,
  output logic refill_resp,
  output logic [1:0] refill_resp_id,
  output logic [511:0] refill_data,
  output logic walk_resp, walk_err,
  output logic [63:0] walk_data,
  output logic idle, write_pending,
  output logic noc_req_vld, noc_req_write,
  input  logic noc_req_rdy,
  output logic [TAG_W-1:0] noc_req_tag,
  output logic [49:0] noc_req_pa_line,
  output logic noc_wdat_vld,
  input  logic noc_wdat_rdy,
  output logic [TAG_W-1:0] noc_wdat_tag,
  output logic [511:0] noc_wdat_data,
  input  logic noc_resp_vld, noc_resp_write, noc_resp_err,
  input  logic [TAG_W-1:0] noc_resp_tag,
  input  logic [511:0] noc_resp_data
);
  localparam int TAGS = 1 << TAG_W;
  typedef enum logic [2:0] {FREE, WB, DC, IC, PTW} owner_t;
  typedef struct packed {
    owner_t owner;
    logic [1:0] local_id;
    logic [2:0] pte_word;
  } context_t;

  logic [TAGS-1:0] used_q, cmd_sent_q, data_sent_q;
  context_t entry_q [TAGS];
  logic [49:0] wb_line_q [TAGS];
  logic [TAGS-1:0] live_wb;
  context_t candidate, response;
  owner_t owner;
  logic [49:0] candidate_line, locked_line_q;
  logic [TAG_W-1:0] free_tag, locked_tag_q, wbuf_tag_q;
  logic [511:0] wbuf_data_q;
  logic locked_q, prefer_ptw_q, wbuf_valid_q, reserve, issue, wdat_send;
  logic noc_accept, ptw_accept;
  logic response_is_new, command_received, data_received, finish;
  logic wb_complete;

  always_comb begin
    free_tag = '0;
    for (int t = TAGS-1; t >= 0; t--) begin
      if (!used_q[t]) free_tag = TAG_W'(t);
    end
  end
  for (genvar t = 0; t < TAGS; t++) begin : gen_live_wb
    assign live_wb[t] = used_q[t] && entry_q[t].owner == WB;
  end
  assign write_pending = |live_wb;
  assign idle = !(|used_q);

  function automatic logic pending_on_line(input logic [49:0] line);
    logic [TAGS-1:0] hits;
    for (int t = 0; t < TAGS; t++)
      hits[t] = live_wb[t] && wb_line_q[t] == line;
    return |hits;
  endfunction

  // Before handoff the cache owns the line; after handoff the tag owns it.
  function automatic logic read_allowed(input logic [49:0] line);
    return !(evict_valid && evict_line == line) && !pending_on_line(line);
  endfunction

  logic ic_eligible, ptw_eligible;
  assign ic_eligible = l2_req_vld && read_allowed(l2_req_pa_line);
  assign ptw_eligible = walk_valid && read_allowed(walk_pa[55:6]);

  always_comb begin
    candidate = '0;
    candidate_line = '0;
    if (evict_valid && !wbuf_valid_q && !pending_on_line(evict_line)) begin
      candidate.owner = WB;
      candidate_line = evict_line;
    end else if (refill_valid && read_allowed(refill_line)) begin
      candidate.owner = DC;
      candidate.local_id = refill_id;
      candidate_line = refill_line;
    end else if (ic_eligible && (!ptw_eligible || !prefer_ptw_q)) begin
      candidate.owner = IC;
      candidate.local_id = {1'b0, l2_req_id};
      candidate_line = l2_req_pa_line;
    end else if (ptw_eligible) begin
      candidate.owner = PTW;
      candidate.pte_word = walk_pa[5:3];
      candidate_line = walk_pa[55:6];
    end
  end

  assign reserve = rst_n && !locked_q && !(&used_q) && candidate.owner != FREE;
  assign owner = locked_q ? entry_q[locked_tag_q].owner : candidate.owner;
  assign noc_req_vld = locked_q || reserve;
  assign noc_req_tag = locked_q ? locked_tag_q : free_tag;
  assign noc_req_pa_line = locked_q ? locked_line_q : candidate_line;
  assign noc_req_write = owner == WB;
  assign issue = noc_req_vld && noc_req_rdy;

  // Cache hands off its slot/line on reservation. FE and PTW enter their
  // response states only after the external command has been accepted.
  assign evict_ready = reserve && owner == WB;
  assign refill_ready = reserve && owner == DC;
  assign noc_accept = issue && owner == IC;
  assign ptw_accept = issue && owner == PTW;
  assign l2_req_ready = noc_accept;
  assign walk_ready = ptw_accept;

  assign noc_wdat_vld = wbuf_valid_q || evict_ready;
  assign noc_wdat_tag = wbuf_valid_q ? wbuf_tag_q : free_tag;
  assign noc_wdat_data = wbuf_valid_q ? wbuf_data_q : evict_data;
  assign wdat_send = noc_wdat_vld && noc_wdat_rdy;

  // A DCache read or completed write can receive its response on the
  // handshake edge itself. Resolve that tag against the new context.
  assign response_is_new = reserve && free_tag == noc_resp_tag;
  assign response = response_is_new ? candidate : entry_q[noc_resp_tag];
  assign command_received = (used_q[noc_resp_tag] && cmd_sent_q[noc_resp_tag]) ||
                            (issue && noc_req_tag == noc_resp_tag);
  assign data_received = (used_q[noc_resp_tag] && data_sent_q[noc_resp_tag]) ||
                         (wdat_send && noc_wdat_tag == noc_resp_tag);
  assign finish = rst_n && noc_resp_vld && command_received &&
                  (noc_resp_write == (response.owner == WB)) &&
                  (!noc_resp_write || data_received);
  assign wb_complete = finish && response.owner == WB;
  assign refill_resp = finish && response.owner == DC;
  assign i_response = finish && response.owner == IC;
  assign walk_resp = finish && response.owner == PTW;
  assign refill_resp_id = response.local_id;
  assign l2_resp_id = response.local_id[0];
  assign refill_data = noc_resp_data;
  assign l2_resp_data = noc_resp_data;
  assign walk_data = noc_resp_data[64*response.pte_word +: 64];
  assign l2_resp_err = i_response && noc_resp_err;
  assign walk_err = walk_resp && noc_resp_err;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      used_q <= '0;
      cmd_sent_q <= '0;
      data_sent_q <= '0;
      locked_q <= 1'b0;
      prefer_ptw_q <= 1'b0;
      wbuf_valid_q <= 1'b0;
      locked_line_q <= '0;
      locked_tag_q <= '0;
      wbuf_tag_q <= '0;
      wbuf_data_q <= '0;
    end else begin
      if (reserve) begin
        used_q[free_tag] <= 1'b1;
        entry_q[free_tag] <= candidate;
        if (candidate.owner == WB) wb_line_q[free_tag] <= evict_line;
        if (!noc_req_rdy) begin
          locked_q <= 1'b1;
          locked_line_q <= candidate_line;
          locked_tag_q <= free_tag;
        end
      end
      if (issue) begin
        locked_q <= 1'b0;
        cmd_sent_q[noc_req_tag] <= 1'b1;
        if (noc_accept || ptw_accept) prefer_ptw_q <= noc_accept;
      end
      if (evict_ready && !noc_wdat_rdy) begin
        wbuf_valid_q <= 1'b1;
        wbuf_tag_q <= free_tag;
        wbuf_data_q <= evict_data;
      end
      if (wdat_send) begin
        data_sent_q[noc_wdat_tag] <= 1'b1;
        wbuf_valid_q <= 1'b0;
      end
      // Retirement wins for a zero-latency response to this cycle's tag.
      if (finish) begin
        used_q[noc_resp_tag] <= 1'b0;
        cmd_sent_q[noc_resp_tag] <= 1'b0;
        data_sent_q[noc_resp_tag] <= 1'b0;
      end
    end
  end
endmodule
