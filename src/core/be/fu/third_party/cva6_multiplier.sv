// Copyright 2018 ETH Zurich and University of Bologna.
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
//
// Author: Florian Zaruba <zarubaf@iis.ee.ethz.ch>
//
// Description: Multiplication Unit with one pipeline register
//              This unit relies on retiming features of the synthesizer
//
// Minimal extraction for OpenRio BE FU replacement:
//   - module renamed multiplier -> cva6_multiplier
//   - CVA6Cfg package dependency removed; XLEN default 64, TRANS_ID_BITS
//     default 1
//   - optional RVB carry-less multiply branches removed (RV64M only)

module cva6_multiplier
  import cva6_multiplier_pkg::*;
#(
    parameter int unsigned XLEN          = 64,
    parameter int unsigned TRANS_ID_BITS = 1
) (
    // Subsystem Clock - SUBSYSTEM
    input  logic                      clk_i,
    // Asynchronous reset active low - SUBSYSTEM
    input  logic                      rst_ni,
    // Multiplier transaction ID - Mult
    input  logic [TRANS_ID_BITS-1:0]  trans_id_i,
    // Multiplier instruction is valid - Mult
    input  logic                      mult_valid_i,
    // Multiplier operation - Mult
    input  fu_op                      operation_i,
    // A operand - Mult
    input  logic [XLEN-1:0]           operand_a_i,
    // B operand - Mult
    input  logic [XLEN-1:0]           operand_b_i,
    // Multiplier result - Mult
    output logic [XLEN-1:0]           result_o,
    // Multiplier result is valid - Mult
    output logic                      mult_valid_o,
    // Multiplier transaction ID - Mult
    output logic [TRANS_ID_BITS-1:0]  mult_trans_id_o
);

  // Pipeline register
  logic [TRANS_ID_BITS-1:0] trans_id_q;
  logic                     mult_valid_q;
  fu_op                     operator_d, operator_q;
  logic [XLEN*2-1:0]        mult_result_d, mult_result_q;

  // control registers
  logic sign_a, sign_b;

  // control signals
  assign mult_valid_o = mult_valid_q;
  assign mult_trans_id_o = trans_id_q;

  // Sign Select MUX
  always_comb begin
    sign_a = 1'b0;
    sign_b = 1'b0;

    // signed multiplication
    if (operation_i == MULH) begin
      sign_a = 1'b1;
      sign_b = 1'b1;
      // signed - unsigned multiplication
    end else if (operation_i == MULHSU) begin
      sign_a = 1'b1;
      // unsigned multiplication
    end else begin
      sign_a = 1'b0;
      sign_b = 1'b0;
    end
  end

  // single stage version
  assign mult_result_d = $signed(
      {operand_a_i[XLEN-1] & sign_a, operand_a_i}
  ) * $signed(
      {operand_b_i[XLEN-1] & sign_b, operand_b_i}
  );

  assign operator_d = operation_i;

  always_comb begin : p_selmux
    unique case (operator_q)
      MULH, MULHU, MULHSU: result_o = mult_result_q[XLEN*2-1:XLEN];
      // MUL performs an XLEN-bit x XLEN-bit multiplication and places the
      // lower XLEN bits in the destination register.
      default: begin
        if (operator_q == MULW && (XLEN == 64)) result_o = $signed(mult_result_q[31:0]);
        else result_o = mult_result_q[XLEN-1:0];  // including MUL
      end
    endcase
  end

  // -----------------------
  // Output pipeline register
  // -----------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (~rst_ni) begin
      mult_valid_q  <= '0;
      trans_id_q    <= '0;
      operator_q    <= MUL;
      mult_result_q <= '0;
    end else begin
      // Input silencing
      trans_id_q    <= trans_id_i;
      // Output Register
      mult_valid_q  <= mult_valid_i;
      operator_q    <= operator_d;
      mult_result_q <= mult_result_d;
    end
  end
endmodule
