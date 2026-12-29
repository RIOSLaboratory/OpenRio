module S1_S2_pipeline_reg
  import fe_pkg::*;
(
  input  logic clk, rst_n, allocate, deallocate,
  input  fetch_line_t line_in,
  output logic busy, first,
  output fetch_line_t line_out
);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy     <= 1'b0;
      first    <= 1'b0;
      line_out <= '0;
    end else begin
      first <= allocate;
      if (allocate) begin
        busy     <= 1'b1;
        line_out <= line_in;
      end else if (deallocate) begin
        busy <= 1'b0;
      end
    end
  end
endmodule
