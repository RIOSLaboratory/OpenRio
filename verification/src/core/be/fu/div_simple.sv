`ifndef DIV_SIMPLE_SV
`define DIV_SIMPLE_SV

/* verilator lint_off IMPORTSTAR */
import or_be_types_pkg::*;
import exe_subop_pkg::*;
/* verilator lint_on IMPORTSTAR */

// div_simple -- G0 requester 2 (DIV), RV64M integer divide / remainder.
//
// The datapath is the CVA6 `serdiv` serial divider body
// (third_party/cva6_serdiv.sv), configured as a 64-bit unsigned/signed
// divider/remainder engine.  The BE-side adapter in this file mirrors the DIV
// path of CVA6 `core/mult.sv`: W operations are formatted to 64-bit operands
// before the engine and sign-extended back to 64 bits after it.  The engine
// itself has no W mode.
//
// BE contract preserved:
//   * G0 requester 2, static priority ALU0/BRU > CSR > DIV.
//   * FU_ready = (state == ST_IDLE) && !loser_hold; it never depends on
//     issue_valid.
//   * issue_fire = issue_valid && FU_ready && (FU_Group == G0_FU_DIV)
//     && !global_flush_late.
//   * Completion is presented through the existing request_valid / req_*
//     interface until p3_arbiter_G0 grants winner_grant.  If the arbiter
//     rejects the request, the wrapper keeps request_valid, req_tag and
//     req_result_data frozen in ST_RESULT and retries on following cycles;
//     loser_hold keeps FU_ready low while the request is held.
//   * global_flush_late has priority over every state transition.  On the
//     flush cycle request_valid / serdiv in_vld_i / out_rdy_i are
//     combinationally masked, serdiv.flush_i clears the engine, and the
//     wrapper clears all captured state at the next edge.
//   * Divide by zero and signed overflow are not exceptions; the engine
//     returns the ISA-defined result values.  All sideband outputs are
//     driven to zero here.
//
// Latency is the variable latency of the serial divider, not a fixed
// publish_offset.  The path is:
//   T     ST_IDLE       issue_fire; format and latch operands/tag
//   T+1   ST_SEND       serdiv in_vld_i=1; STABLE_HANDSHAKE input accept
//   ...   ST_WAIT_RESULT out_rdy_i=1; wait for serdiv out_vld_o
//         ST_RESULT     request_valid=1; wait for winner_grant
//   next  ST_IDLE       FU_ready=1
//
// Module spec note: docs/BE/module_spec/markdown/div_simple.md still describes
// the legacy fixed 4-cycle latency/issue spacing.  RTL now uses the variable
// serdiv latency; docs are intentionally not edited in this change.

module div_simple (
    input  logic                     clk,
    input  logic                     rst_n,

    // in-event: flush (announce) -- single-wire pulse from flush_model
    input  logic                     global_flush_late,

    // in-event: issue (move) -- the whole G0 bundle from ISQ_Group0
    input  logic                     issue_valid,
    input  logic [XLEN-1:0]          rs1_data,
    input  logic [XLEN-1:0]          rs2_data,
    input  logic [FU_GROUP_W-1:0]    FU_Group,
    // Unified FU request fields unused by DIV
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic                     imm_valid,
    input  logic [XLEN-1:0]          imm_data,
    input  logic [XLEN-1:0]          pc,
    input  logic [31:0]              inst_bits,
    input  logic                     is_compressed,
    input  logic                     pred_taken,
    input  logic [XLEN-1:0]          pred_target_pc,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [TAG_W-1:0]         self_tag,
    input  logic [EXE_SUBOP_W-1:0]   exe_subop,
    // Unified FU request field unused by DIV
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [FULL_DECODE_W-1:0] full_decode,
    /* verilator lint_on UNUSEDSIGNAL */

    // in-event: arbitration feedback from p3_arbiter_G0
    input  logic                     winner_grant,
    input  logic                     loser_hold,

    // out: combinational read -- ISQ_Group0 takes this as FU_ready[2]
    output logic                     FU_ready,

    // out-event: completion request -> p3_arbiter_G0 requester 2
    output logic                     request_valid,
    output logic [TAG_W-1:0]         req_tag,
    output logic [XLEN-1:0]          req_result_data,
    output logic                     req_mispredict_flag,
    output logic [XLEN-1:0]          req_mispredict_target_pc,
    output logic                     req_exception_flag,
    output logic [EXCP_CAUSE_W-1:0]  req_exception_cause,
    output logic [XLEN-1:0]          req_exception_tval,
    output logic                     req_is_mret,
    output logic                     req_is_sret,
    output logic [FFLAGS_W-1:0]      req_fpu_fflags,

    // Layer 2, csr_sideband -- G0 only; DIV drives zero
    output logic                     req_is_csr,
    output logic                     req_csr_write_enable,
    output logic [CSR_ADDR_W-1:0]    req_csr_addr,
    output logic [XLEN-1:0]          req_csr_wdata,

    // Layer 3, branch_sideband -- G0 only; DIV drives zero
    output logic                     req_is_branch,
    output logic                     req_branch_taken,
    output cf_class_e                req_cf_class,
    output logic                     req_is_rvc
);

    // ------------------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE        = 2'd0,
        ST_SEND        = 2'd1,
        ST_WAIT_RESULT = 2'd2,
        ST_RESULT      = 2'd3
    } state_e;

    state_e state_q, state_d;

    // ------------------------------------------------------------------------
    // BE subop decode and W operand formatting (mirrors CVA6 core/mult.sv
    // DIV path: signed W sign-extends, unsigned W zero-extends; all W results
    // are sign-extended back to XLEN in ST_WAIT_RESULT).
    // ------------------------------------------------------------------------
    logic             dec_known;
    logic             dec_signed;
    logic             dec_rem;
    logic             dec_word;
    logic [XLEN-1:0]  dec_operand_a;
    logic [XLEN-1:0]  dec_operand_b;
    logic [1:0]       dec_opcode;

    always_comb begin
        dec_known     = 1'b1;
        dec_signed    = 1'b0;
        dec_rem       = 1'b0;
        dec_word      = 1'b0;
        dec_operand_a = '0;
        dec_operand_b = '0;

        case (exe_subop)
            SUBOP_DIV: begin
                dec_signed    = 1'b1;
                dec_rem       = 1'b0;
                dec_word      = 1'b0;
                dec_operand_a = rs1_data;
                dec_operand_b = rs2_data;
            end
            SUBOP_DIVU: begin
                dec_signed    = 1'b0;
                dec_rem       = 1'b0;
                dec_word      = 1'b0;
                dec_operand_a = rs1_data;
                dec_operand_b = rs2_data;
            end
            SUBOP_REM: begin
                dec_signed    = 1'b1;
                dec_rem       = 1'b1;
                dec_word      = 1'b0;
                dec_operand_a = rs1_data;
                dec_operand_b = rs2_data;
            end
            SUBOP_REMU: begin
                dec_signed    = 1'b0;
                dec_rem       = 1'b1;
                dec_word      = 1'b0;
                dec_operand_a = rs1_data;
                dec_operand_b = rs2_data;
            end
            SUBOP_DIVW: begin
                dec_signed    = 1'b1;
                dec_rem       = 1'b0;
                dec_word      = 1'b1;
                dec_operand_a = {{(XLEN-32){rs1_data[31]}}, rs1_data[31:0]};
                dec_operand_b = {{(XLEN-32){rs2_data[31]}}, rs2_data[31:0]};
            end
            SUBOP_DIVUW: begin
                dec_signed    = 1'b0;
                dec_rem       = 1'b0;
                dec_word      = 1'b1;
                dec_operand_a = {32'b0, rs1_data[31:0]};
                dec_operand_b = {32'b0, rs2_data[31:0]};
            end
            SUBOP_REMW: begin
                dec_signed    = 1'b1;
                dec_rem       = 1'b1;
                dec_word      = 1'b1;
                dec_operand_a = {{(XLEN-32){rs1_data[31]}}, rs1_data[31:0]};
                dec_operand_b = {{(XLEN-32){rs2_data[31]}}, rs2_data[31:0]};
            end
            SUBOP_REMUW: begin
                dec_signed    = 1'b0;
                dec_rem       = 1'b1;
                dec_word      = 1'b1;
                dec_operand_a = {32'b0, rs1_data[31:0]};
                dec_operand_b = {32'b0, rs2_data[31:0]};
            end
            default: begin
                dec_known     = 1'b0;
                dec_signed    = 1'b0;
                dec_rem       = 1'b0;
                dec_word      = 1'b0;
                dec_operand_a = '0;
                dec_operand_b = '0;
            end
        endcase
    end

    // serdiv opcode: 00 udiv, 01 div, 10 urem, 11 rem.
    assign dec_opcode = {dec_rem, dec_signed};

    // ------------------------------------------------------------------------
    // Captured request and result
    // ------------------------------------------------------------------------
    logic                       req_known_q;
    logic [XLEN-1:0]            req_operand_a_q;
    logic [XLEN-1:0]            req_operand_b_q;
    logic [1:0]                 req_opcode_q;
    logic                       req_word_q;
    logic [TAG_W-1:0]           req_tag_q;
    logic [XLEN-1:0]            result_data_q;

    // ------------------------------------------------------------------------
    // Handshake / control
    // ------------------------------------------------------------------------
    logic issue_fire;
    logic serdiv_in_valid;
    logic serdiv_in_ready;
    logic serdiv_out_valid;
    logic serdiv_out_ready;
    logic [XLEN-1:0] serdiv_result;

    // A pure state term plus the arbiter's loser_hold, never issue_valid.
    assign FU_ready   = (state_q == ST_IDLE) && !loser_hold;
    assign issue_fire = issue_valid
                      && (FU_Group == FU_GROUP_W'(G0_FU_DIV))
                      && FU_ready
                      && !global_flush_late;

    // Input to serdiv is driven only in ST_SEND.  With STABLE_HANDSHAKE=1,
    // in_rdy_o stays high on the acceptance cycle, so normal valid/ready
    // handshake is used here.
    assign serdiv_in_valid  = (state_q == ST_SEND) && req_known_q
                            && !global_flush_late;
    // serdiv output is accepted only while waiting for it.
    assign serdiv_out_ready = (state_q == ST_WAIT_RESULT) && !global_flush_late;

    // Request to p3_arbiter_G0 is a level held through ST_RESULT.  Mask it
    // combinationally on the flush cycle so nothing is granted that cycle.
    assign request_valid            = (state_q == ST_RESULT) && !global_flush_late;
    assign req_tag                  = req_tag_q;
    assign req_result_data          = result_data_q;
    assign req_mispredict_flag      = 1'b0;
    assign req_mispredict_target_pc = '0;
    assign req_exception_flag       = 1'b0;
    assign req_exception_cause      = '0;
    assign req_exception_tval       = '0;
    assign req_is_mret              = 1'b0;
    assign req_is_sret              = 1'b0;
    assign req_fpu_fflags           = '0;

    assign req_is_csr               = 1'b0;
    assign req_csr_write_enable     = 1'b0;
    assign req_csr_addr             = '0;
    assign req_csr_wdata            = '0;

    assign req_is_branch            = 1'b0;
    assign req_branch_taken         = 1'b0;
    assign req_cf_class             = cf_class_e'('0);
    assign req_is_rvc               = 1'b0;

    // ------------------------------------------------------------------------
    // CVA6 serdiv instance (minimal extracted body; pure 64-bit engine)
    // ------------------------------------------------------------------------
    /* verilator lint_off UNUSEDSIGNAL */
    logic serdiv_id_unused;
    /* verilator lint_on UNUSEDSIGNAL */

    cva6_serdiv #(
        .WIDTH            (XLEN),
        .TRANS_ID_BITS    (1),
        .STABLE_HANDSHAKE (1'b1)
    ) u_cva6_serdiv (
        .clk_i     (clk),
        .rst_ni    (rst_n),
        .id_i      (1'b0),
        .op_a_i    (req_operand_a_q),
        .op_b_i    (req_operand_b_q),
        .opcode_i  (req_opcode_q),
        .in_vld_i  (serdiv_in_valid),
        .in_rdy_o  (serdiv_in_ready),
        .flush_i   (global_flush_late),
        .out_vld_o (serdiv_out_valid),
        .out_rdy_i (serdiv_out_ready),
        .id_o      (serdiv_id_unused),
        .res_o     (serdiv_result)
    );

    // ------------------------------------------------------------------------
    // Next-state logic
    // ------------------------------------------------------------------------
    always_comb begin
        state_d = state_q;
        case (state_q)
            ST_IDLE: begin
                if (issue_fire)
                    state_d = dec_known ? ST_SEND : ST_RESULT;
            end
            ST_SEND: begin
                if (serdiv_in_valid && serdiv_in_ready)
                    state_d = ST_WAIT_RESULT;
            end
            ST_WAIT_RESULT: begin
                if (serdiv_out_valid && serdiv_out_ready)
                    state_d = ST_RESULT;
            end
            ST_RESULT: begin
                // Keep retrying in ST_RESULT until the G0 arbiter grants.
                // loser_hold is generated by the arbiter from request_valid
                // and winner_grant; no separate HOLD state is needed.
                if (request_valid && winner_grant)
                    state_d = ST_IDLE;
            end
            default: begin
                state_d = ST_IDLE;
            end
        endcase
    end

    // ------------------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q          <= ST_IDLE;
            req_known_q      <= 1'b0;
            req_operand_a_q  <= '0;
            req_operand_b_q  <= '0;
            req_opcode_q     <= 2'b00;
            req_word_q       <= 1'b0;
            req_tag_q        <= '0;
            result_data_q    <= '0;
        end else if (global_flush_late) begin
            state_q          <= ST_IDLE;
            req_known_q      <= 1'b0;
            req_operand_a_q  <= '0;
            req_operand_b_q  <= '0;
            req_opcode_q     <= 2'b00;
            req_word_q       <= 1'b0;
            req_tag_q        <= '0;
            result_data_q    <= '0;
        end else begin
            state_q <= state_d;

            case (state_q)
                ST_IDLE: begin
                    if (issue_fire) begin
                        req_known_q     <= dec_known;
                        req_operand_a_q <= dec_operand_a;
                        req_operand_b_q <= dec_operand_b;
                        req_opcode_q    <= dec_opcode;
                        req_word_q      <= dec_word;
                        req_tag_q       <= self_tag;
                        if (!dec_known)
                            result_data_q <= '0;
                    end
                end
                ST_WAIT_RESULT: begin
                    if (serdiv_out_valid && serdiv_out_ready) begin
                        // CVA6 mult.sv: all word operations sign-extend the
                        // low 32 bits of the result, including DIVUW/REMUW.
                        if (req_word_q)
                            result_data_q <= {{(XLEN-32){serdiv_result[31]}},
                                              serdiv_result[31:0]};
                        else
                            result_data_q <= serdiv_result;
                    end
                end
                default: begin
                    // ST_SEND holds the captured request; ST_RESULT holds the
                    // completion request/tag/data until winner_grant.
                end
            endcase
        end
    end

endmodule

`endif // DIV_SIMPLE_SV
