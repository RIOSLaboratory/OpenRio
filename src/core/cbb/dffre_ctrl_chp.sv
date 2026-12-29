// CBB 1-bit set/clear registers, used for pipeline valid bits.
//   enable = set | clr; asynchronous active-low reset to RESET_VALUE; BYPASS = 1 makes dff_out the next value.
//   dffre_ctrl_chp: clear has priority (set and clr in the same cycle -> 0)
//   dffre_ctrl_shp: set has priority   (set and clr in the same cycle -> 1)

module dffre_ctrl_chp #(
  parameter logic RESET_VALUE = 1'b0,
  parameter int   BYPASS      = 0
) (
  input  logic clk,
  input  logic rstn,
  input  logic dff_set,
  input  logic dff_clr,
  output logic dff_out
);
  logic dff_nxt;
  logic dff_q;

  assign dff_nxt = dff_set & ~dff_clr;

  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      dff_q <= RESET_VALUE;
    end else if (dff_set | dff_clr) begin
      dff_q <= dff_nxt;
    end
  end

  assign dff_out = (BYPASS != 0) ? dff_nxt : dff_q;
endmodule
