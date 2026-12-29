`ifndef OR_BE_CONFIG_PKG_SV
`define OR_BE_CONFIG_PKG_SV

// OR-BE build configuration.
//
// Separate from or_be_types_pkg on purpose: that package holds the frozen
// *schema* (widths, encodings, payload layouts) which is the same for every
// build.  This one holds the knobs that select *which ISA subset* a given
// build implements, and those must be visible to several modules at once.
//
// The rule these encode (§2.4):
//
//     一个扩展的开关同时驱动 misa、decode、FE 与 LSU，四处必须同源。
//     某个扩展的库外契约未闭合时，对应位必须为 0——misa 报告的是构建配置
//     **已经实现**的 ISA，不是开关、也不是路线图。
//
// Consumers:
//   system_instruction_handler   misa extension bits (⑤); IALIGN for mepc (③)
//   decode                       illegal-instruction decode for disabled
//                                extensions (A / C / FD)
//   dispatch_logic / IB          imported for the record only -- gating is
//                                decode's, neither module gates a second time
//
// **Do not** re-declare these as module parameters.  A per-module parameter
// can be overridden at one instantiation and not another, which is exactly the
// "四处必须同源" failure the rule above exists to prevent.
package or_be_config_pkg;

    // A extension -- LR / SC / 22 AMO.  Gates misa.A.
    localparam bit ENABLE_A  = 1'b1;

    // C extension -- compressed instructions.  Gates misa.C **and** IALIGN:
    // with C the architectural instruction alignment is 2 bytes, so mepc keeps
    // bit 0 clear only; without C it is 4 bytes.
    localparam bit ENABLE_C  = 1'b1;

    // F and D are enabled together -- the FP register file, fcsr/frm/fflags and
    // the G2 lane are shared, and there is no build that wants one without the
    // other.  Gates misa.F and misa.D.
    localparam bit ENABLE_FD = 1'b1;

    // Privilege modes.  The backend is **M + S + U** (ENABLE_U = 1 and
    // ENABLE_S = 1).  `current_priv` is a real register, and mstatus.MPP is
    // WARL-clamped to the implemented levels: {M, S, U} with ENABLE_S = 1
    // (reserved 2'b10 clamps to U), {M, U} with ENABLE_S = 0 (writing S clamps
    // to U).  With ENABLE_S = 1 satp / medeleg / mideleg exist and SXL reads 2;
    // see system_instruction_handler.
    // The U-mode *counter shadows* (rdcycle / rdinstret, 0xC00 / 0xC02) are
    // read-only aliases -- riscv-tests read them, no privilege state involved.
    //
    // 为什么需要 U 态：riscv-tests 的 RVTEST_CODE_BEGIN 用 `csrwi mstatus,0` + `mret`
    // 把测试体跑在 **U 态**，参考 ISA 模型照做，而模型的 U 态**关不掉**
    // （isa_string 去掉 u 无效，isa_dpi.md 也无别的特权配置）。
    // 若只有 M 态，mret 留在 M 态，ecall 给 cause 11 而模型给 8 —— 每个用例
    // 末尾必定分叉。
    //
    // 「isa_string 去掉 u 无效」**对 `s` 同样成立**：
    // 用 rv64gcsu 与 rv64gc 各跑 rv64mi-p-illegal，mstatus 读回逐位相同，
    // SXL 恒 2、MPP=S 照样写得进。
    // 也就是说模型的特权级行为整体不看 isa_string，不只是 u 这一个字母。
    // 即便如此，`dv/cfg/*.yaml` 里仍**必须**把 u 写上 —— 见那份配置的头注释。
    localparam bit ENABLE_U  = 1'b1;

    // S 态与**中断投递**捆在一起：riscv-tests 的 S 态段是靠「委托到 S 的软件中断」
    // 驱动的，只有 S 态没有中断会让 rv64mi-p-illegal 进 S 态后卡死，
    // 而不是在干净的点退出。
    //
    // 关掉它时，system_instruction_handler 各节的公式**逐条退化为 M+U 形态**
    // （mideleg 恒 0 ⇒ delegated 恒 0 ⇒ 中断判据退化成 mstatus.MIE ∧ |(mie & mip)），
    // 退化路径在 system_instruction_handler 的模块文档里就地写明，没有单独的 M+U 版本规格。
    //
    // **BE 不做地址翻译**：本后端的 LSU 在库外，虚实转换由访存侧承担。
    // satp.MODE 是 WARL，system_instruction_handler 收 {Bare(0), Sv39(8), Sv48(9)}，
    // 写其他 MODE 时 satp 整字不变。Sv39/Sv48 是否属于预定范围 ⟨需确认⟩
    // （代码接受这两种 MODE；翻译在 BE 之外完成）。
    localparam bit ENABLE_S  = 1'b1;

    // hart_id 输入位宽；读 mhartid 时零扩展到 XLEN。
    localparam int HART_ID_W = 8;

endpackage

`endif // OR_BE_CONFIG_PKG_SV
