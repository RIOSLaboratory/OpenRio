`ifndef OR_BE_TYPES_CHECK_SV
`define OR_BE_TYPES_CHECK_SV

// Elaboration-time checks that or_be_types_pkg still agrees with the frozen
// schema.  A package cannot host a generate block, so the checks live here.
//
// These are the frozen cross-stage widths (§2.2).  If a field is added, removed or
// resized, one of these fires at elaboration rather than producing a payload
// that silently no longer matches the document.
module or_be_types_check;

    import or_be_types_pkg::*;
    import or_be_lsu_protocol_pkg::*;
    import exe_subop_pkg::*;
    import fe_be_interface_pkg::fe_be_info_t;

    // §2.2: IB_Payload 总逻辑宽度 294 bit（IB 存 RAW，译码产物在出队侧产生，见 decoded_info_t）
    if (IB_PAYLOAD_W != 294) begin : gen_chk_1
        // 232 + inst_expanded 32 + rvc_ill 1 + opnd 29（4×5 位寄存器号 + 9 个标志位；RVC 展开与 Operand_Extract 在 FE）。
        // 注意：本模块未被任何顶层例化，Verilator 只展开 be_tb_top，这些检查实际不执行。
        $error("IB_Payload width is %0d, expected 294", IB_PAYLOAD_W);
    end

    // Each BE IB entry captures the shared exception cause and tval for its own lane.
    if (IB_PAYLOAD_W != $bits(fe_be_info_t) + FETCH_EXCP_CAUSE_W + XLEN) begin : gen_chk_1c
        $error("BE IB entry width disagrees with the FE instruction lane and exception fields");
    end

    // §2.2: decoded_info 总逻辑宽度 112 bit
    if (DECODED_INFO_W != 112) begin : gen_chk_1b
        // use_* / *_is_fp 8 位在 IB 条目的 opnd 里，不在 decoded_info
        $error("decoded_info width is %0d, expected 112", DECODED_INFO_W);
    end

    // §2.2: ISQ_Payload 总逻辑宽度 556 bit
    if (ISQ_PAYLOAD_W != 556) begin : gen_chk_2
        $error("ISQ_Payload width is %0d, 集成层.md §2.2 freezes 556", ISQ_PAYLOAD_W);
    end

    if ($bits(full_decode_t) != FULL_DECODE_W) begin : gen_chk_3
        $error("full_decode width is %0d, 集成层.md §2.2 freezes 17",
               $bits(full_decode_t));
    end

    // exe_subop identity comes from the frozen package, not from here.
    if (EXE_SUBOP_W != 24) begin : gen_chk_4
        $error("exe_subop width is %0d, exe_subop_pkg freezes 24", EXE_SUBOP_W);
    end

    // A tag is a ROB slot number; the LSU contract froze it at 4.
    if (TAG_W != 4) begin : gen_chk_5
        $error("TAG_W is %0d, or_be_lsu_protocol_pkg freezes LSU_TAG_W = 4", TAG_W);
    end

    if (ROB_DEPTH != 16) begin : gen_chk_6
        $error("ROB_DEPTH is %0d, architecture baseline is 16", ROB_DEPTH);
    end

    // The payload assembly assumes an architectural register fits an LSU data
    // word.  If these ever diverge, rs1_data/rs2_data plumbing is wrong.
    if (!XLEN_MATCHES_LSU_DATA_W) begin : gen_chk_7
        $error("XLEN (%0d) != LSU_DATA_W (%0d)", XLEN, LSU_DATA_W);
    end

    // SCB pointers are 5-bit {loopbit, index[3:0]} and must not degrade to a
    // 4-bit compare (CompletionScoreboard ④#1).
    if (ROB_PTR_W != 5) begin : gen_chk_8
        $error("ROB_PTR_W is %0d, CompletionScoreboard ⑤ freezes 5", ROB_PTR_W);
    end

endmodule

`endif // OR_BE_TYPES_CHECK_SV
