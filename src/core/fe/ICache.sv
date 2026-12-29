module ICache
  import fe_pkg::*;
(
  input  logic clk, rst_n, kill, fence_i, sleep_ongoing,
  input  logic read_fire,
  input  logic [PC_W-1:0] read_pc, s1_pc,
  input  logic lookup, s1_to_s2, allocate_mshr, allocate_io,
  input  s1_status_t status,
  input  logic itlb_hit, itlb_cacheable, itlb_excp,
  input  logic [PA_W-1:0] itlb_pa,
  input  logic [EXCP_W-1:0] itlb_cause,
  output logic read_ready, rsp_valid, tag_hit,
  output fetch_line_t rsp,
  output logic mshr_done, mshr_error, mshr_idle, io_done, io_idle,
  output logic l2_req_vld,
  output logic [NOC_ADDR_W-1:0] l2_req_pa_line,
  input  logic l2_req_ready, l2_resp, l2_resp_err,
  input  logic [NOC_ID_W-1:0] l2_resp_id,
  input  logic [IC_LINE_W-1:0] l2_resp_data,
  output logic io_req_vld,
  output logic [PA_W-1:0] io_req_pa,
  input  logic io_req_rdy, io_resp_vld,
  input  logic [IO_DATA_W-1:0] io_resp_rdata
);
  logic [IC_WAYS-1:0] valid [IC_SETS];
  logic [IC_WAYS-1:0][IC_TAG_W-1:0] tags [IC_SETS];
  logic [IC_WAYS-1:0][IC_LINE_W-1:0] data [IC_SETS];
  logic [IC_WAY_W-1:0] replace_q [IC_SETS];
  logic [IC_WAYS-1:0] rd_valid_q;
  logic [IC_WAYS-1:0][IC_TAG_W-1:0] rd_tags_q;
  logic [IC_WAYS-1:0][IC_LINE_W-1:0] rd_data_q;
  logic [FETCH_DATA_W-1:0] io_data;
  logic [IC_IDX_W-1:0] read_set, miss_set;
  logic [IC_WAY_W-1:0] hit_way, victim;
  logic refill_valid;
  mshr_payload_t request;
  mshr_refill_t refill;
  int unsigned slice_bit;

  assign read_set = IC_IDX_W'((read_pc >> IC_OFF_W) & PC_W'(IC_SETS-1));
  assign miss_set = IC_IDX_W'((s1_pc >> IC_OFF_W) & PC_W'(IC_SETS-1));
  assign slice_bit = 8 * (int'(s1_pc[IC_OFF_W-1:0]) / FETCH_BYTES) * FETCH_BYTES;
  assign read_ready = !sleep_ongoing && !refill_valid;

  TAG_COMPARE #(.IC_WAYS(IC_WAYS), .IC_TAG_W(IC_TAG_W), .IC_WAY_W(IC_WAY_W)) u_compare (
    .way_tag(rd_tags_q), .way_vld(rd_valid_q),
    .pa_tag(itlb_pa[PA_W-1:IC_TAG_LOW]), .hit(tag_hit), .hit_way(hit_way)
  );

  always_comb begin
    victim = replace_q[miss_set];
    for (int w = IC_WAYS-1; w >= 0; w--)
      if (!valid[miss_set][w]) victim = IC_WAY_W'(w);
  end
  assign request = '{line_addr: itlb_pa[PA_W-1:IC_OFF_W], set_idx: miss_set, way: victim};

  assign rsp_valid = lookup && (status.ready || (itlb_hit && (itlb_excp || (itlb_cacheable && tag_hit))));
  always_comb begin
    rsp = '0;
    rsp.pc = s1_pc;
    if (status.ready) begin
      rsp.data = io_data;
      rsp.excp_vld = status.error;
      rsp.excp_cause = status.error ? EXC_IAF : '0;
    end else begin
      rsp.data = rd_data_q[hit_way][slice_bit +: FETCH_DATA_W];
      rsp.excp_vld = itlb_excp;
      rsp.excp_cause = itlb_cause;
    end
  end

  MSHR u_mshr (
    .clk, .rst_n, .kill, .fence_i, .allocate(allocate_mshr), .request,
    .idle(mshr_idle), .done(mshr_done), .error(mshr_error), .refill_valid, .refill,
    .l2_req_vld, .l2_req_pa_line, .l2_req_ready, .l2_resp, .l2_resp_id, .l2_resp_data, .l2_resp_err
  );

  iobuf u_iobuf (
    .clk, .rst_n, .kill, .allocate(allocate_io), .consume(s1_to_s2 && status.ready),
    .pa(itlb_pa), .idle(io_idle), .done(io_done), .data(io_data),
    .io_req_vld, .io_req_pa, .io_req_rdy, .io_resp_vld, .io_resp_rdata
  );

  // Only validity needs an asynchronous reset. Cache payloads and their
  // read registers have synchronous enables and are ignored until valid.
  always_ff @(posedge clk) begin
    if (rst_n && refill_valid) begin
      tags[refill.set_idx][refill.way] <= refill.tag;
      data[refill.set_idx][refill.way] <= refill.data;
    end
    if (rst_n && read_fire) begin
      rd_tags_q <= tags[read_set];
      rd_data_q <= data[read_set];
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rd_valid_q <= '0;
      for (int i = 0; i < IC_SETS; i++) begin
        valid[i] <= '0;
        replace_q[i] <= '0;
      end
    end else begin
      if (fence_i) begin
        for (int i = 0; i < IC_SETS; i++) valid[i] <= '0;
      end
      if (refill_valid) begin
        valid[refill.set_idx][refill.way] <= 1'b1;
      end
      if (read_fire) begin
        rd_valid_q <= fence_i ? '0 : valid[read_set];
      end
      if (allocate_mshr && (&valid[miss_set]))
        replace_q[miss_set] <= victim == IC_WAY_W'(IC_WAYS-1) ? '0 : victim + 1'b1;
    end
  end
endmodule
