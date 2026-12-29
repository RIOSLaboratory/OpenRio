module S2_S3_pipeline_reg
  import fe_pkg::*;
(
  input  logic clk, rst_n, allocate, deallocate,
  input  s3_line_t line_in,
  output logic busy, first,
  output s3_line_t line_out,
  output logic [SLOT_NUM-1:0][PC_W-1:0] slot_pc, next_pc
);
  logic [PC_W-1:0] base_pc;
  assign base_pc = fetch_base(line_out.pc);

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

  for (genvar s = 0; s < SLOT_NUM; s++) begin : g_slot
    assign slot_pc[s] = (s == 0 && line_out.decoded.is_cross) ?
                        base_pc - PC_W'(2) : base_pc + PC_W'(2*s);
    assign next_pc[s] = slot_pc[s] + (line_out.expanded.is_rvc[s] ? PC_W'(2) : PC_W'(4));
  end
endmodule
