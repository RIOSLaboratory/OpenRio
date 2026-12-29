// Combinational effective address generation for the current BE request.
module agu (
  input  logic [params_pkg::XLEN-1:0]        rs1_data,
  input  logic                              imm_valid,
  input  logic signed [params_pkg::XLEN-1:0] imm_data,
  output logic [params_pkg::XLEN-1:0]        va
);

  // doc: docs/Cache/module_spec/json/agu.json#interface#output.out_static_info.va
  // BE supplies an already sign-extended and scaled byte offset. The XLEN-bit
  // adder wraps modulo 2^XLEN and uses zero when the instruction has no immediate.
  assign va = rs1_data + (imm_valid ? unsigned'(imm_data) : '0);

endmodule : agu
