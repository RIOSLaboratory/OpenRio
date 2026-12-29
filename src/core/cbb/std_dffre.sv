// CBB register primitives (std_dff family), shared by FE / BE / Cache. Ports follow the reference project.
//   reset (std_dffr / std_dffre / std_dffrve): asynchronous, active low, to 0 (std_dffrve: to rst_val)
//   BYPASS = 1: the register becomes a wire (q = d)
// Usage rules:
//   - every flop is one of these primitives or dffre_ctrl_chp / dffre_ctrl_shp; no always_ff outside RTL/cbb
//   - three steps: combinational <sig>_nxt -> instance u_ff_<sig> -> output <sig>_q
//   - module reset port stays rst_n, connected as .rstn(rst_n)
//   - large arrays that become SRAM macros (ICache tag / data, L1BTB arrays) stay behavioral models

// reset + enable
module std_dffre #(
  parameter int WIDTH  = 1,
  parameter int BYPASS = 0
) (
  input  logic             clk,
  input  logic             rstn,
  input  logic             en,
  input  logic [WIDTH-1:0] d,
  output logic [WIDTH-1:0] q
);
  if (BYPASS != 0) begin : g_bypass
    assign q = d;
  end else begin : g_ff
    always_ff @(posedge clk or negedge rstn) begin
      if (!rstn) begin
        q <= '0;
      end else if (en) begin
        q <= d;
      end
    end
  end
endmodule
