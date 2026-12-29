// The read side returns the old value. This block computes the later ISB write.
module amo_op (
  input  schema_pkg::amo_op__amo_input_t amo_input,
  output schema_pkg::e3__amo_result_t    amo_result
);

  import isa_pkg::*;

  logic [3:0]  byte_count;
  logic [6:0]  operation_width;
  logic [5:0]  sign_index;
  logic [63:0] value_mask;
  logic [63:0] old_value;
  logic [63:0] operand;
  logic signed [63:0] old_signed;
  logic signed [63:0] operand_signed;
  logic [63:0] result;

  // doc: docs/Cache/module_spec/json/amo_op.json#interface#output.out_static_info.amo_result
  // Extract the little-endian value at the byte address and limit both inputs
  // to the operation width. Signed min/max extend that width's sign bit.
  always_comb begin
    byte_count = 4'd1 << amo_input.mem_funct3[1:0];
    operation_width = {byte_count, 3'b000};
    sign_index = 6'(operation_width - 7'd1);
    value_mask = 64'hffff_ffff_ffff_ffff >> (7'd64 - operation_width);
    old_value = 64'(amo_input.line >> {amo_input.pa[5:0], 3'b000}) & value_mask;
    operand = amo_input.rs2_data & value_mask;
    old_signed = signed'(old_value | (old_value[sign_index] ? ~value_mask : 64'd0));
    operand_signed = signed'(operand | (operand[sign_index] ? ~value_mask : 64'd0));

    // doc: docs/Cache/module_spec/json/amo_op.json#responsibility_and_requirements#configuration.parameters.AMO_SUBOPS
    // Each case item is one AMO_SUBOPS group. Its W and D encodings share
    // the formula and take their operation width from mem_funct3.
    case (amo_input.exe_subop)
      SUBOP_AMOSWAP_W, SUBOP_AMOSWAP_D: result = operand;
      SUBOP_AMOADD_W,  SUBOP_AMOADD_D:  result = old_value + operand;
      SUBOP_AMOXOR_W,  SUBOP_AMOXOR_D:  result = old_value ^ operand;
      SUBOP_AMOAND_W,  SUBOP_AMOAND_D:  result = old_value & operand;
      SUBOP_AMOOR_W,   SUBOP_AMOOR_D:   result = old_value | operand;
      SUBOP_AMOMIN_W,  SUBOP_AMOMIN_D:  result = old_signed <= operand_signed ? old_value : operand;
      SUBOP_AMOMAX_W,  SUBOP_AMOMAX_D:  result = old_signed >= operand_signed ? old_value : operand;
      SUBOP_AMOMINU_W, SUBOP_AMOMINU_D: result = old_value <= operand ? old_value : operand;
      SUBOP_AMOMAXU_W, SUBOP_AMOMAXU_D: result = old_value >= operand ? old_value : operand;
      default: result = 64'd0;
    endcase

    // Place only the operation-width result in its aligned 64-bit region.
    // A .W access at byte lane 4, for example, writes mask 8'hf0.
    amo_result.data = (result & value_mask) << {amo_input.pa[2:0], 3'b000};
    amo_result.mask = (8'hff >> (4'd8 - byte_count)) << amo_input.pa[2:0];
  end

endmodule : amo_op
