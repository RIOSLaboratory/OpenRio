module iobuf
  import fe_pkg::*;
(
  input  logic clk, rst_n, kill, allocate, consume,
  input  logic [PA_W-1:0] pa,
  output logic idle, done,
  output logic [FETCH_DATA_W-1:0] data,
  output logic io_req_vld,
  output logic [PA_W-1:0] io_req_pa,
  input  logic io_req_rdy, io_resp_vld,
  input  logic [IO_DATA_W-1:0] io_resp_rdata
);
  localparam int BEAT_W = idx_width(IO_BEATS);
  typedef enum logic [2:0] {EMPTY, REQUEST, RESPONSE, NEXT_BEAT, COMPLETE} state_t;
  state_t state_q;
  logic [PA_W-1:0] line_pa_q;
  logic [BEAT_W-1:0] beat_q;
  logic killed_q, response, last, next_presented_q;

  assign idle = state_q == EMPTY;
  // The first beat is always retained through handshake. A later beat is
  // suppressible until it has actually been presented; after presentation its
  // valid/address remain stable through handshake even if the fetch is killed.
  assign io_req_vld = state_q == REQUEST ||
                      (state_q == NEXT_BEAT && (!kill || next_presented_q));
  assign io_req_pa = line_pa_q + (PA_W'(beat_q) << IO_OFF_W);
  assign response = state_q == RESPONSE && io_resp_vld;
  assign last = beat_q == BEAT_W'(IO_BEATS-1);
  assign done = response && !kill && !killed_q && last;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= EMPTY;
      line_pa_q <= '0;
      beat_q <= '0;
      killed_q <= 1'b0;
      next_presented_q <= 1'b0;
      data <= '0;
    end else if (allocate) begin
      state_q <= REQUEST;
      line_pa_q <= (pa >> FETCH_OFF_W) << FETCH_OFF_W;
      beat_q <= BEAT_W'((pa % PA_W'(FETCH_BYTES)) >> IO_OFF_W);
      killed_q <= 1'b0;
      next_presented_q <= 1'b0;
      data <= '0;
    end else begin
      case (state_q)
        REQUEST: begin
          if (io_req_rdy) state_q <= RESPONSE;
          if (kill) killed_q <= 1'b1;
        end
        NEXT_BEAT: begin
          if (kill) killed_q <= 1'b1;
          if (!io_req_vld) begin
            state_q <= EMPTY;
          end else begin
            if (!kill) next_presented_q <= 1'b1;
            if (io_req_rdy) begin
              state_q <= RESPONSE;
              next_presented_q <= 1'b0;
            end
          end
        end
        RESPONSE: begin
          if (kill) killed_q <= 1'b1;
          if (response) begin
            if (kill || killed_q) state_q <= EMPTY;
            else begin
              data[beat_q*IO_DATA_W +: IO_DATA_W] <= io_resp_rdata;
              if (last) state_q <= COMPLETE;
              else begin
                state_q <= NEXT_BEAT;
                beat_q <= beat_q + 1'b1;
                // io_req_vld becomes visible immediately after this edge.
                // Treat the next beat as presented throughout that first cycle.
                next_presented_q <= 1'b1;
              end
            end
          end
        end
        COMPLETE: if (kill || consume) state_q <= EMPTY;
        default: state_q <= EMPTY;
      endcase
    end
  end
endmodule
