module PREDECODE
  import fe_pkg::*;
(
  input  logic clk, rst_n, s2_to_s3, flush_s2, predicted_taken,
  input  fetch_line_t line,
  input  expanded_line_t expanded,
  output logic cross_valid,
  output logic [15:0] cross_half,
  output predecode_t decoded
);
  logic cross_q;
  logic [15:0] half_q;
  logic [PC_W-1:0] next_line_q;

  assign cross_valid = cross_q && line.pc == next_line_q;
  assign cross_half = half_q;

  function automatic logic [BRT_W-1:0] branch_type(input logic [19:0] inst);
    logic [6:0] opcode;
    logic [2:0] funct3;
    logic [4:0] rd, rs1;
    logic rd_link, rs1_link;

    opcode = inst[6:0];
    funct3 = inst[14:12];
    rd = inst[11:7];
    rs1 = inst[19:15];
    rd_link = rd == 5'd1 || rd == 5'd5;
    rs1_link = rs1 == 5'd1 || rs1 == 5'd5;
    if (opcode == 7'h63 && funct3 != 3'd2 && funct3 != 3'd3) return BR_COND;
    if (opcode == 7'h6f) return rd_link ? BR_CALL : BR_JAL;
    if (opcode == 7'h67 && funct3 == 3'd0) begin
      if (rd_link && rs1_link && rd != rs1) return BR_POPPUSH;
      if (rd_link) return BR_INDCALL;
      if (rs1_link) return BR_RET;
      return BR_IND;
    end
    return BR_NONE;
  endfunction

  always_comb begin : a_decode
    int start_slot, next_slot;
    logic [31:0] inst;
    logic incomplete;
    logic [12:0] b_imm;
    logic [20:0] j_imm;

    start_slot = cross_valid ? 0 : int'(SLOT_W'(line.pc >> 1));
    next_slot = start_slot;
    decoded = '0;
    decoded.is_cross = cross_valid;
    inst = '0;
    incomplete = 1'b0;
    b_imm = '0;
    j_imm = '0;
    if (line.excp_vld) decoded.n = SLOT_COUNT_W'(1);
    else begin
      for (int s = 0; s < SLOT_NUM; s++) begin
        if (s == next_slot) begin
          decoded.start[s] = 1'b1;
          inst = expanded.inst32[s];
          incomplete = s == SLOT_NUM-1 && !expanded.is_rvc[s];
          next_slot = s + ((expanded.is_rvc[s] || (s == 0 && cross_valid)) ? 1 : 2);
          if (incomplete) decoded.tail_incomplete = 1'b1;
          else begin
            decoded.n = decoded.n + 1'b1;
            if (!expanded.rvc_ill[s]) decoded.br_type[s] = branch_type(inst[19:0]);
            if (trainable(decoded.br_type[s])) decoded.m = decoded.m + 1'b1;
            b_imm = {inst[31], inst[7], inst[30:25], inst[11:8], 1'b0};
            j_imm = {inst[31], inst[19:12], inst[20], inst[30:21], 1'b0};
            case (decoded.br_type[s])
              BR_COND: decoded.imm[s] = {{(IMM_W-13){b_imm[12]}}, b_imm};
              BR_JAL, BR_CALL: decoded.imm[s] = IMM_W'(j_imm);
              default: decoded.imm[s] = '0;
            endcase
          end
        end
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cross_q <= 1'b0;
      half_q <= '0;
      next_line_q <= '0;
    end else if (flush_s2) cross_q <= 1'b0;
    else if (s2_to_s3) begin
      cross_q <= decoded.tail_incomplete && !predicted_taken && !line.excp_vld;
      half_q <= line.data[FETCH_DATA_W-1 -: 16];
      next_line_q <= fetch_base(line.pc) + PC_W'(FETCH_BYTES);
    end
  end
endmodule
