module PC_GEN
  import fe_pkg::*;
(
  input  logic            clk, rst_n, sleep_ongoing,
  input  logic [XLEN-1:0] boot_pc,
  input  logic            be_redirect, check_redirect, btb_redirect,
  input  logic [PC_W-1:0] be_pc, check_pc, btb_pc,
  input  logic            s0_to_s1,
  output logic            fetch_valid,
  output logic [PC_W-1:0] fetch_pc
);
  logic boot_q;
  logic [PC_W-1:0] seq_pc_q;

  assign fetch_valid = rst_n && !sleep_ongoing;

  always_comb begin
    fetch_pc = boot_q ? pc_encode(boot_pc) : seq_pc_q;
    if (btb_redirect)   fetch_pc = btb_pc;
    if (check_redirect) fetch_pc = check_pc;
    if (be_redirect)    fetch_pc = be_pc;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      boot_q   <= 1'b1;
      seq_pc_q <= '0;
    end else begin
      boot_q   <= 1'b0;
      seq_pc_q <= s0_to_s1 ? fetch_base(fetch_pc) + PC_W'(FETCH_BYTES) : fetch_pc;
    end
  end
endmodule
