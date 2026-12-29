// Public FE/BE wires: lane 0 is oldest; at most one presented lane owns the exception.
package fe_be_interface_pkg;
  localparam int ISSUE_NUM = 2;
  localparam int EXCP_W = 4;
  localparam int BRT_W = 3;
  typedef logic [EXCP_W-1:0] fe_excp_cause_t;
  typedef logic [BRT_W-1:0] br_type_t;
  typedef logic [ISSUE_NUM-1:0] lane_mask_t;

  localparam br_type_t BR_NONE    = 3'd0;
  localparam br_type_t BR_COND    = 3'd1;
  localparam br_type_t BR_JAL     = 3'd2;
  localparam br_type_t BR_CALL    = 3'd3;
  localparam br_type_t BR_RET     = 3'd4;
  localparam br_type_t BR_IND     = 3'd5;
  localparam br_type_t BR_POPPUSH = 3'd6;
  localparam br_type_t BR_INDCALL = 3'd7;

  typedef struct packed {
    logic [4:0] rs1, rs2, rs3, rd;
    logic       use_rs1, use_rs2, use_rs3, use_rd;
    logic       rs1_is_fp, rs2_is_fp, rs3_is_fp, rd_is_fp;
    logic       is_fp_opcode;
  } opnd_t;

  typedef struct packed {
    logic [63:0] pc;
    logic [31:0] inst_bits;
    logic        is_compressed;
    logic [31:0] inst_expanded;
    logic        rvc_ill;
    opnd_t       opnd;
    logic        pred_taken;
    logic [63:0] pred_target_pc;
    logic        fetch_excp_vld;
  } fe_be_info_t;

  typedef struct packed {
    logic           valid;
    fe_excp_cause_t cause;
    logic [63:0]    tval;
  } fe_exception_t;

  typedef fe_be_info_t [ISSUE_NUM-1:0] instr_lanes_t;
endpackage
