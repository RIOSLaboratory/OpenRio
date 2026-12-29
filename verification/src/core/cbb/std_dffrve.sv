// CBB register primitives (std_dff family), shared by FE / BE / Cache. Ports follow the reference project.
//   reset (std_dffr / std_dffre / std_dffrve): asynchronous, active low, to 0 (std_dffrve: to rst_val)
//   BYPASS = 1: the register becomes a wire (q = d)
// Usage rules:
//   - every flop is one of these primitives or dffre_ctrl_chp / dffre_ctrl_shp; no always_ff outside RTL/cbb
//   - three steps: combinational <sig>_nxt -> instance u_ff_<sig> -> output <sig>_q
//   - module reset port stays rst_n, connected as .rstn(rst_n)
//   - large arrays that become SRAM macros (ICache tag / data, L1BTB arrays) stay behavioral models

// reset + enable, reset value given by the rst_val port
module std_dffrve #(
  parameter int WIDTH = 1
) (
  input  logic             clk,
  input  logic             rstn,
  input  logic [WIDTH-1:0] rst_val,
  input  logic             en,
  input  logic [WIDTH-1:0] d,
  output logic [WIDTH-1:0] q
);
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      q <= rst_val;
    end else if (en) begin
      q <= d;
    end
  end
endmodule
