// INSTR_DATA_EXPAND：S2 级按 FETCH_BYTES/SLOT_NUM 配置的无状态功能模块；每 slot 取出指令（slot0 可拼跨行前半条），
// RVC 展开成 32 位并标 RVC 非法，保留原始编码，并从展开字提取操作数信息。
module INSTR_DATA_EXPAND
  import fe_pkg::opnd_t;
#(
  parameter int LINE_W   = fe_pkg::FETCH_DATA_W,
  parameter int SLOT_NUM = fe_pkg::SLOT_NUM
) (
  // In Static Info
  input  logic [LINE_W-1:0]         s2_line,
  input  logic                      pd_cross_in,
  input  logic [15:0]               pd_cross_half,
  // Out Static Info
  output logic [SLOT_NUM-1:0]       ide_is_rvc,
  output logic [SLOT_NUM-1:0][31:0] ide_inst_raw,
  output logic [SLOT_NUM-1:0][31:0] ide_inst32,
  output logic [SLOT_NUM-1:0]       ide_rvc_ill,
  output opnd_t [SLOT_NUM-1:0]      ide_opnd
);

  if (LINE_W != 16 * SLOT_NUM) begin : g_chk
    $error("INSTR_DATA_EXPAND: line / slot width mismatch");
  end

  // ---------------- opcode 常量 ----------------
  localparam logic [6:0] OP_LOAD    = 7'b0000011;
  localparam logic [6:0] OP_LOADFP  = 7'b0000111;
  localparam logic [6:0] OP_STORE   = 7'b0100011;
  localparam logic [6:0] OP_STOREFP = 7'b0100111;
  localparam logic [6:0] OP_IMM     = 7'b0010011;
  localparam logic [6:0] OP_IMM32   = 7'b0011011;
  localparam logic [6:0] OP_LUI     = 7'b0110111;
  localparam logic [6:0] OP_OP32    = 7'b0111011;
  localparam logic [6:0] OP_JAL     = 7'b1101111;
  localparam logic [6:0] OP_JALR    = 7'b1100111;
  localparam logic [6:0] OP_BRANCH  = 7'b1100011;

  localparam logic [6:0] OP_OP      = 7'b0110011;
  localparam logic [6:0] OP_AUIPC   = 7'b0010111;
  localparam logic [6:0] OP_AMO     = 7'b0101111;
  localparam logic [6:0] OP_FMADD   = 7'b1000011;
  localparam logic [6:0] OP_FMSUB   = 7'b1000111;
  localparam logic [6:0] OP_FNMSUB  = 7'b1001011;
  localparam logic [6:0] OP_FNMADD  = 7'b1001111;
  localparam logic [6:0] OP_OPFP    = 7'b1010011;
  localparam logic [6:0] OP_SYSTEM  = 7'b1110011;

  // ---------------- 拼接函数 ----------------
  function automatic logic [31:0] i_type(input logic [11:0] imm, input logic [4:0] rs1,
                                         input logic [2:0] f3_in, input logic [4:0] rd,
                                         input logic [6:0] opc);
    i_type = {imm[11:0], rs1, f3_in, rd, opc};
  endfunction
  function automatic logic [31:0] s_type(input logic [11:0] imm, input logic [4:0] rs2,
                                         input logic [4:0] rs1, input logic [2:0] f3_in,
                                         input logic [6:0] opc);
    s_type = {imm[11:5], rs2, rs1, f3_in, imm[4:0], opc};
  endfunction
  function automatic logic [31:0] r_type(input logic [6:0] f7_in, input logic [4:0] rs2,
                                         input logic [4:0] rs1, input logic [2:0] f3_in,
                                         input logic [4:0] rd, input logic [6:0] opc);
    r_type = {f7_in, rs2, rs1, f3_in, rd, opc};
  endfunction
  function automatic logic [31:0] u_type(input logic [19:0] imm, input logic [4:0] rd,
                                         input logic [6:0] opc);
    u_type = {imm[19:0], rd, opc};
  endfunction
  // j_type / b_type 不使用 imm[0]，入参从 bit1 起
  function automatic logic [31:0] j_type(input logic [20:1] imm, input logic [4:0] rd,
                                         input logic [6:0] opc);
    j_type = {imm[20], imm[10:1], imm[11], imm[19:12], rd, opc};
  endfunction
  function automatic logic [31:0] b_type(input logic [12:1] imm, input logic [4:0] rs2,
                                         input logic [4:0] rs1, input logic [2:0] f3_in,
                                         input logic [6:0] opc);
    b_type = {imm[12], imm[10:5], rs2, rs1, f3_in, imm[4:1], imm[11], opc};
  endfunction

  // ---------------- rvc_expand(c) ----------------
  // RTL-GAP-19：RVC 映射表按文档 ⟨需确认⟩ 给出的标准映射逐条实现（含不支持 Zcb 编码的展开）
  function automatic logic [31:0] rvc_expand(input logic [15:0] c);
    logic [1:0]  q;
    logic [2:0]  f3;
    logic [4:0]  rd_f, rs2_f, rdp, rs1p;
    logic [9:0]  imm_ciw;
    logic [7:0]  imm_ld;
    logic [6:0]  imm_lw;
    logic [1:0]  imm_zb, imm_zh;
    logic [11:0] imm_ci12, imm_sp16;
    logic [19:0] imm_lui;
    logic [5:0]  shamt;
    logic [20:1] imm_cj;  // 文档定义的 bit0 恒 0，不存
    logic [12:1] imm_cb;  // 同上
    logic [7:0]  imm_lwsp, imm_swsp;
    logic [8:0]  imm_ldsp, imm_sdsp;
    logic [31:0] r;

    q        = c[1:0];
    f3       = c[15:13];
    rd_f     = c[11:7];
    rs2_f    = c[6:2];
    rdp      = {2'b01, c[4:2]};
    rs1p     = {2'b01, c[9:7]};
    imm_ciw  = {c[10:7], c[12:11], c[5], c[6], 2'b00};
    imm_ld   = {c[6:5], c[12:10], 3'b000};
    imm_lw   = {c[5], c[12:10], c[6], 2'b00};
    imm_zb   = {c[5], c[6]};
    imm_zh   = {c[5], 1'b0};
    imm_ci12 = {{6{c[12]}}, c[12], c[6:2]};
    imm_sp16 = {{3{c[12]}}, c[4:3], c[5], c[2], c[6], 4'b0000};
    imm_lui  = {{14{c[12]}}, c[12], c[6:2]};
    shamt    = {c[12], c[6:2]};
    imm_cj   = {{9{c[12]}}, c[12], c[8], c[10:9], c[6], c[7], c[2], c[11], c[5:3]};
    imm_cb   = {{4{c[12]}}, c[12], c[6:5], c[2], c[11:10], c[4:3]};
    imm_lwsp = {c[3:2], c[12], c[6:4], 2'b00};
    imm_ldsp = {c[4:2], c[12], c[6:5], 3'b000};
    imm_swsp = {c[8:7], c[12:9], 2'b00};
    imm_sdsp = {c[9:7], c[12:10], 3'b000};

    if (q == 2'b00 && f3 == 3'b000)
      r = i_type({2'b00, imm_ciw}, 5'd2, 3'b000, rdp, OP_IMM);                     // C.ADDI4SPN
    else if (q == 2'b00 && f3 == 3'b001)
      r = i_type({4'b0000, imm_ld}, rs1p, 3'b011, rdp, OP_LOADFP);                 // C.FLD
    else if (q == 2'b00 && f3 == 3'b010)
      r = i_type({5'b00000, imm_lw}, rs1p, 3'b010, rdp, OP_LOAD);                  // C.LW
    else if (q == 2'b00 && f3 == 3'b011)
      r = i_type({4'b0000, imm_ld}, rs1p, 3'b011, rdp, OP_LOAD);                   // C.LD
    else if (q == 2'b00 && f3 == 3'b100 && c[12] == 1'b1)
      r = 32'b0;                                                                   // Zcb 非法
    else if (q == 2'b00 && f3 == 3'b100 && c[11:10] == 2'b00)
      r = i_type({10'b0, imm_zb}, rs1p, 3'b100, rdp, OP_LOAD);                     // C.LBU
    else if (q == 2'b00 && f3 == 3'b100 && c[11:10] == 2'b01 && c[6] == 1'b0)
      r = i_type({10'b0, imm_zh}, rs1p, 3'b101, rdp, OP_LOAD);                     // C.LHU
    else if (q == 2'b00 && f3 == 3'b100 && c[11:10] == 2'b01)
      r = i_type({10'b0, imm_zh}, rs1p, 3'b001, rdp, OP_LOAD);                     // C.LH
    else if (q == 2'b00 && f3 == 3'b100 && c[11:10] == 2'b10)
      r = s_type({10'b0, imm_zb}, rdp, rs1p, 3'b000, OP_STORE);                    // C.SB
    else if (q == 2'b00 && f3 == 3'b100)
      r = s_type({10'b0, imm_zh}, rdp, rs1p, 3'b001, OP_STORE);                    // C.SH
    else if (q == 2'b00 && f3 == 3'b101)
      r = s_type({4'b0000, imm_ld}, rdp, rs1p, 3'b011, OP_STOREFP);                // C.FSD
    else if (q == 2'b00 && f3 == 3'b110)
      r = s_type({5'b00000, imm_lw}, rdp, rs1p, 3'b010, OP_STORE);                 // C.SW
    else if (q == 2'b00 && f3 == 3'b111)
      r = s_type({4'b0000, imm_ld}, rdp, rs1p, 3'b011, OP_STORE);                  // C.SD
    else if (q == 2'b01 && f3 == 3'b000)
      r = i_type(imm_ci12, rd_f, 3'b000, rd_f, OP_IMM);                            // C.NOP / C.ADDI
    else if (q == 2'b01 && f3 == 3'b001)
      r = i_type(imm_ci12, rd_f, 3'b000, rd_f, OP_IMM32);                          // C.ADDIW
    else if (q == 2'b01 && f3 == 3'b010)
      r = i_type(imm_ci12, 5'd0, 3'b000, rd_f, OP_IMM);                            // C.LI
    else if (q == 2'b01 && f3 == 3'b011 && rd_f == 5'd2)
      r = i_type(imm_sp16, 5'd2, 3'b000, 5'd2, OP_IMM);                            // C.ADDI16SP
    else if (q == 2'b01 && f3 == 3'b011)
      r = u_type(imm_lui, rd_f, OP_LUI);                                           // C.LUI
    else if (q == 2'b01 && f3 == 3'b100 && c[11:10] == 2'b00)
      r = i_type({6'b000000, shamt}, rs1p, 3'b101, rs1p, OP_IMM);                  // C.SRLI
    else if (q == 2'b01 && f3 == 3'b100 && c[11:10] == 2'b01)
      r = i_type({6'b010000, shamt}, rs1p, 3'b101, rs1p, OP_IMM);                  // C.SRAI
    else if (q == 2'b01 && f3 == 3'b100 && c[11:10] == 2'b10)
      r = i_type(imm_ci12, rs1p, 3'b111, rs1p, OP_IMM);                            // C.ANDI
    else if (q == 2'b01 && f3 == 3'b100 && c[12] == 1'b0 && c[6:5] == 2'b00)
      r = r_type(7'b0100000, rdp, rs1p, 3'b000, rs1p, 7'b0110011);                      // C.SUB
    else if (q == 2'b01 && f3 == 3'b100 && c[12] == 1'b0 && c[6:5] == 2'b01)
      r = r_type(7'b0000000, rdp, rs1p, 3'b100, rs1p, 7'b0110011);                      // C.XOR
    else if (q == 2'b01 && f3 == 3'b100 && c[12] == 1'b0 && c[6:5] == 2'b10)
      r = r_type(7'b0000000, rdp, rs1p, 3'b110, rs1p, 7'b0110011);                      // C.OR
    else if (q == 2'b01 && f3 == 3'b100 && c[12] == 1'b0)
      r = r_type(7'b0000000, rdp, rs1p, 3'b111, rs1p, 7'b0110011);                      // C.AND
    else if (q == 2'b01 && f3 == 3'b100 && c[6:5] == 2'b00)
      r = r_type(7'b0100000, rdp, rs1p, 3'b000, rs1p, OP_OP32);                    // C.SUBW
    else if (q == 2'b01 && f3 == 3'b100 && c[6:5] == 2'b01)
      r = r_type(7'b0000000, rdp, rs1p, 3'b000, rs1p, OP_OP32);                    // C.ADDW
    else if (q == 2'b01 && f3 == 3'b100 && c[6:5] == 2'b10)
      r = r_type(7'b0000001, rdp, rs1p, 3'b000, rs1p, 7'b0110011);                      // C.MUL
    else if (q == 2'b01 && f3 == 3'b100 && c[4:3] == 2'b11)
      r = 32'b0;                                                                   // Zcb 非法
    else if (q == 2'b01 && f3 == 3'b100 && c[4:2] == 3'b000)
      r = i_type(12'h0FF, rs1p, 3'b111, rs1p, OP_IMM);                             // C.ZEXT.B
    else if (q == 2'b01 && f3 == 3'b100 && c[4:2] == 3'b001)
      r = i_type(12'h604, rs1p, 3'b001, rs1p, OP_IMM);                             // C.SEXT.B
    else if (q == 2'b01 && f3 == 3'b100 && c[4:2] == 3'b010)
      r = r_type(7'b0000100, 5'd0, rs1p, 3'b100, rs1p, OP_OP32);                   // C.ZEXT.H
    else if (q == 2'b01 && f3 == 3'b100 && c[4:2] == 3'b011)
      r = i_type(12'h605, rs1p, 3'b001, rs1p, OP_IMM);                             // C.SEXT.H
    else if (q == 2'b01 && f3 == 3'b100 && c[4:2] == 3'b100)
      r = r_type(7'b0000100, 5'd0, rs1p, 3'b000, rs1p, OP_OP32);                   // C.ZEXT.W
    else if (q == 2'b01 && f3 == 3'b100)
      r = i_type(12'hFFF, rs1p, 3'b100, rs1p, OP_IMM);                             // C.NOT
    else if (q == 2'b01 && f3 == 3'b101)
      r = j_type(imm_cj, 5'd0, OP_JAL);                                            // C.J
    else if (q == 2'b01 && f3 == 3'b110)
      r = b_type(imm_cb, 5'd0, rs1p, 3'b000, OP_BRANCH);                           // C.BEQZ
    else if (q == 2'b01 && f3 == 3'b111)
      r = b_type(imm_cb, 5'd0, rs1p, 3'b001, OP_BRANCH);                           // C.BNEZ
    else if (q == 2'b10 && f3 == 3'b000)
      r = i_type({6'b000000, shamt}, rd_f, 3'b001, rd_f, OP_IMM);                  // C.SLLI
    else if (q == 2'b10 && f3 == 3'b001)
      r = i_type({3'b000, imm_ldsp}, 5'd2, 3'b011, rd_f, OP_LOADFP);               // C.FLDSP
    else if (q == 2'b10 && f3 == 3'b010)
      r = i_type({4'b0000, imm_lwsp}, 5'd2, 3'b010, rd_f, OP_LOAD);                // C.LWSP
    else if (q == 2'b10 && f3 == 3'b011)
      r = i_type({3'b000, imm_ldsp}, 5'd2, 3'b011, rd_f, OP_LOAD);                 // C.LDSP
    else if (q == 2'b10 && f3 == 3'b100 && c[12] == 1'b0 && rs2_f == 5'd0)
      r = i_type(12'b0, rd_f, 3'b000, 5'd0, OP_JALR);                              // C.JR
    else if (q == 2'b10 && f3 == 3'b100 && c[12] == 1'b0)
      r = r_type(7'b0000000, rs2_f, 5'd0, 3'b000, rd_f, 7'b0110011);                    // C.MV
    else if (q == 2'b10 && f3 == 3'b100 && rd_f == 5'd0 && rs2_f == 5'd0)
      r = 32'h0010_0073;                                                                // C.EBREAK
    else if (q == 2'b10 && f3 == 3'b100 && rs2_f == 5'd0)
      r = i_type(12'b0, rd_f, 3'b000, 5'd1, OP_JALR);                              // C.JALR
    else if (q == 2'b10 && f3 == 3'b100)
      r = r_type(7'b0000000, rs2_f, rd_f, 3'b000, rd_f, 7'b0110011);                    // C.ADD
    else if (q == 2'b10 && f3 == 3'b101)
      r = s_type({3'b000, imm_sdsp}, rs2_f, 5'd2, 3'b011, OP_STOREFP);             // C.FSDSP
    else if (q == 2'b10 && f3 == 3'b110)
      r = s_type({4'b0000, imm_swsp}, rs2_f, 5'd2, 3'b010, OP_STORE);              // C.SWSP
    else if (q == 2'b10 && f3 == 3'b111)
      r = s_type({3'b000, imm_sdsp}, rs2_f, 5'd2, 3'b011, OP_STORE);               // C.SDSP
    else
      r = 32'b0;                                                                   // q == 2'b11
    rvc_expand = r;
  endfunction

  // ---------------- rvc_illegal(c) ----------------
  function automatic logic rvc_illegal(input logic [15:0] c);
    logic [1:0] q;
    logic [2:0] f3;
    logic [4:0] rd_f, rs2_f;
    logic [9:0] imm_ciw;
    q       = c[1:0];
    f3      = c[15:13];
    rd_f    = c[11:7];
    rs2_f   = c[6:2];
    imm_ciw = {c[10:7], c[12:11], c[5], c[6], 2'b00};
    if (q == 2'b00 && f3 == 3'b000 && imm_ciw == 10'b0)                               rvc_illegal = 1'b1;
    else if (q == 2'b00 && f3 == 3'b100 && c[12] == 1'b1)                             rvc_illegal = 1'b1;
    else if (q == 2'b00 && f3 == 3'b100 && c[11:10] == 2'b11 && c[6] == 1'b1)         rvc_illegal = 1'b1;
    else if (q == 2'b01 && f3 == 3'b001 && rd_f == 5'd0)                              rvc_illegal = 1'b1;
    else if (q == 2'b01 && f3 == 3'b011 && c[12] == 1'b0 && c[6:2] == 5'd0)           rvc_illegal = 1'b1;
    else if (q == 2'b01 && f3 == 3'b100 && c[12:10] == 3'b111 && c[6:5] == 2'b11 && c[4:3] == 2'b11)
                                                                                      rvc_illegal = 1'b1;
    else if (q == 2'b01 && f3 == 3'b100 && c[12:10] == 3'b111 && c[6:5] == 2'b11 &&
             (c[4:2] == 3'b001 || c[4:2] == 3'b010 || c[4:2] == 3'b011 || c[4:2] == 3'b100))
                                                                                      rvc_illegal = 1'b1;
    else if (q == 2'b10 && f3 == 3'b010 && rd_f == 5'd0)                              rvc_illegal = 1'b1;
    else if (q == 2'b10 && f3 == 3'b011 && rd_f == 5'd0)                              rvc_illegal = 1'b1;
    else if (q == 2'b10 && f3 == 3'b100 && c[12] == 1'b0 && rs2_f == 5'd0 && rd_f == 5'd0)
                                                                                      rvc_illegal = 1'b1;
    else                                                                              rvc_illegal = 1'b0;
  endfunction

  // ---------------- opnd_of(i) ----------------
  // opnd_tbl(i)：只用到 op = i[6:0]、fn3 = i[14:12]、fn7 = i[31:25]，入参取这三段
  function automatic logic [6:0] opnd_tbl(input logic [6:0] op, input logic [2:0] fn3,
                                          input logic [6:0] fn7);
    logic is_lr, fp_rs1_ok, fp_rs2_use, fp_rd_ok;
    is_lr      = (fn7[6:2] == 5'b00010) & ((fn3 == 3'b010) | (fn3 == 3'b011));  // i[31:27] == fn7[6:2]
    fp_rs1_ok  = ~((fn7 == 7'b1101000) | (fn7 == 7'b1101001) | (fn7 == 7'b1111000) | (fn7 == 7'b1111001));
    fp_rs2_use = ~((fn7 == 7'b0100000) | (fn7 == 7'b0100001) | (fn7 == 7'b0101100) | (fn7 == 7'b0101101) |
                   (fn7 == 7'b1100000) | (fn7 == 7'b1100001) | (fn7 == 7'b1101000) | (fn7 == 7'b1101001) |
                   (fn7 == 7'b1110000) | (fn7 == 7'b1110001) | (fn7 == 7'b1111000) | (fn7 == 7'b1111001));
    fp_rd_ok   = ~((fn7 == 7'b1100000) | (fn7 == 7'b1100001) | (fn7 == 7'b1110000) | (fn7 == 7'b1110001) |
                   (fn7 == 7'b1010000) | (fn7 == 7'b1010001));
    if (op == OP_LOAD)                                                    opnd_tbl = 7'b1001000;
    else if (op == OP_LOADFP)                                             opnd_tbl = 7'b1001001;
    else if (op == OP_IMM || op == OP_IMM32 || op == OP_JALR)             opnd_tbl = 7'b1001000;
    else if (op == OP_LUI || op == OP_AUIPC || op == OP_JAL)              opnd_tbl = 7'b0001000;
    else if (op == OP_STORE || op == OP_BRANCH)                           opnd_tbl = 7'b1100000;
    else if (op == OP_STOREFP)                                            opnd_tbl = 7'b1100010;
    else if (op == OP_AMO && is_lr)                                       opnd_tbl = 7'b1001000;
    else if (op == OP_AMO)                                                opnd_tbl = 7'b1101000;
    else if (op == OP_OP || op == OP_OP32)                                opnd_tbl = 7'b1101000;
    else if (op == OP_FMADD || op == OP_FMSUB || op == OP_FNMSUB || op == OP_FNMADD)
                                                                          opnd_tbl = 7'b1111111;
    else if (op == OP_OPFP)
      opnd_tbl = {1'b1, fp_rs2_use, 1'b0, 1'b1, fp_rs1_ok, fp_rs2_use, fp_rd_ok};
    else if (op == OP_SYSTEM && (fn3 == 3'b000 || fn3 == 3'b100))         opnd_tbl = 7'b0000000;
    else if (op == OP_SYSTEM && (fn3 == 3'b001 || fn3 == 3'b010 || fn3 == 3'b011))
                                                                          opnd_tbl = 7'b1001000;
    else if (op == OP_SYSTEM)                                             opnd_tbl = 7'b0001000;
    else                                                                  opnd_tbl = 7'b0000000;
  endfunction

  function automatic opnd_t opnd_of(input logic [31:0] i);
    logic [6:0] tbl;
    logic       use_rd, fp_opc;
    tbl    = opnd_tbl(i[6:0], i[14:12], i[31:25]);
    use_rd = tbl[3] & ~(~tbl[0] & (i[11:7] == 5'd0));
    fp_opc = (i[6:0] == OP_OPFP) | (i[6:0] == OP_FMADD) | (i[6:0] == OP_FMSUB) |
             (i[6:0] == OP_FNMSUB) | (i[6:0] == OP_FNMADD) | (i[6:0] == OP_LOADFP) |
             (i[6:0] == OP_STOREFP);
    opnd_of = {i[19:15], i[24:20], i[31:27], i[11:7], tbl[6], tbl[5], tbl[4], use_rd,
               tbl[2], tbl[1], tbl[4], tbl[0], fp_opc};
  endfunction

  // ---------------- 每 slot ----------------
  for (genvar s = 0; s < SLOT_NUM; s++) begin : g_slot
    logic [31:0] raw;
    if (s == 0) begin : g_s0
      assign raw = pd_cross_in ? {s2_line[15:0], pd_cross_half} : s2_line[31:0];
    end else if (s == SLOT_NUM - 1) begin : g_last
      // RTL-GAP-20：slot SLOT_NUM-1 上 32 位指令高半在下一行，按文档 ⟨需确认⟩ 的假设高 16 bit 填 0
      assign raw = {16'b0, s2_line[LINE_W-1:LINE_W-16]};
    end else begin : g_mid
      assign raw = s2_line[16*s+31 : 16*s];
    end

    assign ide_is_rvc[s]   = (raw[1:0] != 2'b11);
    assign ide_inst_raw[s] = ide_is_rvc[s] ? {16'b0, raw[15:0]} : raw;
    assign ide_inst32[s]   = ide_is_rvc[s] ? (ide_rvc_ill[s] ? '0 : rvc_expand(raw[15:0])) : raw;
    assign ide_rvc_ill[s]  = ide_is_rvc[s] & rvc_illegal(raw[15:0]);
    assign ide_opnd[s]     = ide_rvc_ill[s] ? '0 : opnd_of(ide_inst32[s]);
  end

endmodule
