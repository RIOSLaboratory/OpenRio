module MSHR
  import fe_pkg::*;
(
  input  logic clk, rst_n, kill, fence_i, allocate,
  input  mshr_payload_t request,
  output logic idle, done, error, refill_valid,
  output mshr_refill_t refill,
  output logic l2_req_vld,
  output logic [NOC_ADDR_W-1:0] l2_req_pa_line,
  input  logic l2_req_ready,
  input  logic l2_resp,
  input  logic [NOC_ID_W-1:0] l2_resp_id,
  input  logic [IC_LINE_W-1:0] l2_resp_data,
  input  logic l2_resp_err
);
  typedef enum logic [1:0] {EMPTY, REQUEST, RESPONSE} state_t;
  state_t state_q;
  logic killed_q, response;
  mshr_payload_t request_q;

  assign idle = state_q == EMPTY;
  assign l2_req_vld = state_q == REQUEST;
  assign l2_req_pa_line = request_q.line_addr;
  assign response = state_q == RESPONSE && l2_resp && l2_resp_id == '0;
  assign done = response && !killed_q && !kill && !fence_i;
  assign error = done && l2_resp_err;
  // The first ordinary kill suppresses completion, while its successful response may fill.
  assign refill_valid = response && !killed_q && !fence_i && !l2_resp_err;
  assign refill = '{set_idx: request_q.set_idx, way: request_q.way,
                    tag: request_q.line_addr[NOC_ADDR_W-1 -: IC_TAG_W],
                    data: l2_resp_data};

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= EMPTY;
      killed_q <= 1'b0;
      request_q <= '0;
    end else if (allocate) begin
      state_q <= REQUEST;
      killed_q <= 1'b0;
      request_q <= request;
    end else if (!idle) begin
      if (kill || fence_i) killed_q <= 1'b1;
      if (l2_req_vld && l2_req_ready) state_q <= RESPONSE;
      if (response) state_q <= EMPTY;
    end
  end
endmodule
