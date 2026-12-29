module S0_S1_pipeline_reg
  import fe_pkg::*;
(
  input  logic clk, rst_n, allocate, deallocate,
  input  logic [PC_W-1:0] fetch_pc,
  input  s1_status_t next_status,
  output logic busy,
  output logic [PC_W-1:0] pc,
  output s1_status_t status
);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy   <= 1'b0;
      pc     <= '0;
      status <= '0;
    end else if (allocate) begin
      busy   <= 1'b1;
      pc     <= fetch_pc;
      status <= '0;
    end else if (deallocate) begin
      busy   <= 1'b0;
      status <= '0;
    end else begin
      status <= next_status;
    end
  end
endmodule
