`ifndef SYSTEM_INSTRUCTION_HANDLER_SV
`define SYSTEM_INSTRUCTION_HANDLER_SV

/* verilator lint_off IMPORTSTAR */
import or_be_types_pkg::*;
import or_be_config_pkg::*;
/* verilator lint_on IMPORTSTAR */

// system_instruction_handler -- architectural CSR file, privilege state and
// csr_stage (system_instruction_handler微架构文档).
//
// (1) per-entry state          : csr_stage.valid -- EMPTY / STAGED.  The one
//                                speculative register here; the architectural
//                                registers have values but no lifecycle.
// (2) state transition         : EMPTY -> STAGED on capture,
//                                STAGED -> EMPTY on apply_fire / flush.
//                                Architectural writes are events, not stages:
//                                apply / trap_entry (to M or, delegated, to S)
//                                / mret_update / sret_update /
//                                fflags_accrue, plus the counter increments.
// (3) condition                : capture   = Result_valid & sb_is_csr &
//                                            sb_csr_write_enable & !flush
//                                apply_fire= csr_stage.valid & tag hit on
//                                            either commit lane
// (4) data path                : 1 architectural write port (apply), the trap
//                                boundary write, the FP retire accrue, two
//                                free-running counters, and three
//                                combinational read ports (csr_rdata,
//                                trap_vector, the Static Info projections)
// (5) data structure           : csr_stage{valid,tag,addr,wdata} +
//                                mstatus / mie / mtvec / mepc / mcause /
//                                mtval / mscratch / mcycle / minstret /
//                                fflags / frm, plus stvec / sepc /
//                                scause / stval / sscratch / medeleg /
//                                mideleg / satp.  misa and the four ID
//                                registers have no storage at all; of mip
//                                SSIP, STIP and the software SEIP bit are
//                                stored.  mcounteren / scounteren store CY
//                                and IR only.
//
// **M + S + U**.  current_priv and
// mstatus.MPP are real registers -- see the block at `mstatus_mpp_q`.
// MPP is WARL-clamped to the implemented levels: {M, S, U} with ENABLE_S,
// {M, U} without (reserved / unimplemented values clamp to U).  Traps are
// delegated to S via medeleg / mideleg when current_priv != M.  mip is the
// three top-level M levels plus the stored SSIP / STIP and SEIP = mip_seip |
// the M-writable software SEIP bit (all S bits only when ENABLE_S).  A CSRRS /
// CSRRC of mip modifies the software SEIP bit only: csr_rmw_rdata is csr_rdata
// with SEIP replaced by that bit, so the external level is never written back.
//
// The capture-side sideband carries the sb_ prefix (⑥) so the write address
// sb_csr_addr stays apart from csr_addr, which is the software read port.
//
// global_flush_late clears csr_stage.valid and nothing else: the architectural
// registers hold no speculative state, so there is nothing to roll back.
// ENABLE_A / ENABLE_C / ENABLE_FD / ENABLE_S / ENABLE_U come from
// or_be_config_pkg, NOT from module
// parameters: the same switches drive misa, decode, FE and the LSU, and those
// four must agree.  A per-module parameter can be overridden at one
// instantiation and not another, which is exactly that failure.
module system_instruction_handler (
    input  logic                      clk,
    input  logic                      rst_n,

    // in-event: capture (announce x1) -- p3_arbiter_G0 lane 0 only.
    // Result_valid / tag_out are the completion_common trigger and identity;
    // the sb_* four are the lane-0 sideband layer, which never enters the SCB.
    input  logic                      Result_valid,
    input  logic [TAG_W-1:0]          tag_out,
    input  logic                      sb_is_csr,
    input  logic                      sb_csr_write_enable,
    // 12 bit -- the very same field as full_decode_t.csr_addr, whose width is
    // FULL_DECODE_W(17) - csr_write_intent(1) - illegal(1) - rm(3).
    input  logic [CSR_ADDR_W-1:0]   sb_csr_addr,
    input  logic [XLEN-1:0]           sb_csr_wdata,

    // in-event: commit (announce, 2 lanes) -- tag compare for apply, fflags /
    // FS accrue, and the minstret increment.
    input  logic                      commit_valid    [ISSUE_WIDTH],
    input  logic [TAG_W-1:0]          commit_tag      [ISSUE_WIDTH],
    input  logic [FFLAGS_W-1:0]       commit_fflags   [ISSUE_WIDTH],
    input  logic                      rd_is_fp        [ISSUE_WIDTH],
    input  logic                      rd_write_enable [ISSUE_WIDTH],
    // 0..ISSUE_WIDTH retirements per cycle, so 2 bit at ISSUE_WIDTH = 2.
    input  logic [COMMIT_COUNT_W-1:0] commit_count,

    // in-event: trap_state_write (announce x1) -- {valid, kind, epc, cause,
    // tval}; MISPREDICT / FENCE_I never arrive with valid set.
    input  trap_state_write_t         trap_state_write,

    // in-event: flush (announce) -- single wire pulse, clears csr_stage only
    input  logic                      global_flush_late,

    // in-event: combinational read side.  csr_addr is the software read
    // address from csr_fu; trap_cause_in / trap_is_interrupt_in are the
    // trap_vector arguments; the three mip levels are driven straight from the
    // top level, no fire and no storage.
    input  logic [CSR_ADDR_W-1:0]   csr_addr,
    input  logic [EXCP_CAUSE_W-1:0]   trap_cause_in,
    input  logic                      trap_is_interrupt_in,
    input  logic                      mip_meip,
    input  logic                      mip_mtip,
    input  logic                      mip_msip,
    // S 态外部中断电平（PLIC 的 S 态上下文），与软件 SEIP 位相或。
    input  logic                      mip_seip,
    // 核编号，读 mhartid 时零扩展；复位前稳定、运行中不变。
    input  logic [or_be_config_pkg::HART_ID_W-1:0] hart_id,

    // out-event: combinational reads.  csr_rdata is CSR[csr_addr].
    output logic [63:0]               trigger_address,
    output logic [2:0]                trigger_access,
    output logic [XLEN-1:0]           csr_rdata,
    // CSRRS / CSRRC 的读改写底值：同 csr_rdata，只有 mip.SEIP 换成软件位。
    output logic [XLEN-1:0]           csr_rmw_rdata,
    // 计数器访问使能 {IR, TM, CY}；TM 恒 0（time 不实现），送 csr_unit 判合法。
    output logic [2:0]                mcounteren,
    output logic [2:0]                scounteren,
    // 原始 PMP CSR 配置，由 backend_top 统一解码。
    output or_pmp_pkg::pmp_cfg_t      pmp,
    output logic [PRIV_W-1:0]         current_priv,
    // 3 bit -- the rounding mode is the same width as full_decode_t.rm, i.e.
    // FULL_DECODE_W(17) - csr_write_intent(1) - illegal(1) - csr_addr(12).
    output rm_e                       frm,
    output logic                      fs_enabled,
    output logic [XLEN-1:0]           trap_vector,

    // Static Info -- no fire, no external argument
    output logic                      interrupt_pending,
    // WFI 唤醒：mip & mie 有非零位（不看 mstatus.MIE、不看委托）
    output logic                      wfi_wake,
    output logic [EXCP_CAUSE_W-1:0]   interrupt_cause,
    output logic [XLEN-1:0]           mepc,
    // SRET 的恢复 PC。与 mepc 同性质——架构寄存器本体，按名读、无地址。
    output logic [XLEN-1:0]           sepc,
    // 三个「拦 S 态操作」的位，送给做合法性判定的两个消费者。
    //   tvm → csr_unit  （S 态访问 satp 判非法）
    //       → ALU0/BRU  （S 态执行 SFENCE.VMA 判非法）
    //   tsr → ALU0/BRU  （S 态执行 SRET 判非法）
    //   tw  → ALU0/BRU  （S 态执行 WFI 判非法）
    output logic                      mstatus_tvm,
    output logic                      mstatus_tw,
    output logic                      mstatus_tsr,
    // 地址翻译上下文（D3）。取指与数据访存各一组：取指始终用当前特权级，
    // 数据访存在 MPRV=1 时按 MPP 做翻译与保护。
    //   satp / mstatus_sum / mstatus_mxr → Cache、PTW（经顶层）
    //   fetch_vm_en                      → FE（current_priv 即取指特权级）
    //   data_priv                        → Cache、D 侧 PTW
    output logic [XLEN-1:0]           satp,
    output logic                      mstatus_sum,
    output logic                      mstatus_mxr,
    output logic                      fetch_vm_en,
    output logic [PRIV_W-1:0]         data_priv
);

    // ------------------------------------------------------------------
    // Local constants
    // ------------------------------------------------------------------
    // CSR_ADDR_W 来自 or_be_types_pkg；这里不声明同名局部 localparam，
    // 以免遮蔽包里的那个。
    localparam int FRM_W      = $bits(rm_e);
    localparam int FS_W       = 2;
    localparam int MTVEC_MODE_W = 2;

    // mstatus / mie / mip field positions (RISC-V machine mode).
    localparam int BIT_MIE    = 3;
    localparam int BIT_MPIE   = 7;
    // RV64 mstatus 的 XLEN 字段。UXL 报 U 态的 XLEN，SXL 报 S 态的。
    // 本实现有 S 也有 U：两者都跟 ENABLE_S / ENABLE_U 走（见 ④#3.1 的
    // 读侧视图）。
    localparam int BIT_SXL_HI = 35;
    localparam int BIT_SXL_LO = 34;
    localparam int BIT_UXL_HI = 33;
    localparam int BIT_UXL_LO = 32;
    localparam int BIT_MPP_HI = 12;
    localparam int BIT_MPP_LO = 11;
    localparam int BIT_FS_HI  = 14;
    localparam int BIT_FS_LO  = 13;
    localparam int BIT_SD     = XLEN - 1;
    localparam int BIT_MEI    = 11;   // mip.MEIP / mie.MEIE, interrupt cause 11
    localparam int BIT_MTI    = 7;    // mip.MTIP / mie.MTIE, interrupt cause 7
    localparam int BIT_MSI    = 3;    // mip.MSIP / mie.MSIE, interrupt cause 3
    localparam int BIT_SEI    = 9;    // mip.SEIP / mie.SEIE, interrupt cause 9
    localparam int BIT_STI    = 5;    // mip.STIP / mie.STIE, interrupt cause 5
    localparam int BIT_SSI    = 1;    // mip.SSIP / mie.SSIE, interrupt cause 1
    localparam int BIT_SIE    = 1;    // mstatus.SIE
    localparam int BIT_SPIE   = 5;    // mstatus.SPIE
    localparam int BIT_SPP    = 8;    // mstatus.SPP （一位）
    // 拦截 S 态特权操作的三位。有 S 态的机器才定义它们，
    // 既然 misa 报了 S，这三位就必须有 —— 否则又是「声明了却没有」。
    // 页式虚存的两个控制位。规范：**未实现页式虚存时只读 0**，
    // 实现了才可写。本核 satp 只接受 Bare/Sv39（翻译不在后端；本模块持有
    // satp_q，经 satp 输出口送 FE / Cache / PTW），故可写。
    localparam int BIT_MPRV   = 17;   // M 态访存按 MPP 做翻译与保护
    localparam int BIT_SUM    = 18;   // S 态能否访问 U 页
    localparam int BIT_MXR    = 19;   // 可执行页能否当可读页
    localparam int BIT_TVM    = 20;   // 拦 S 态访问 satp / sfence.vma
    localparam int BIT_TW     = 21;   // 拦 S 态的 WFI
    localparam int BIT_TSR    = 22;   // 拦 S 态的 SRET
    localparam logic [PRIV_W-1:0] PRIV_S = 2'b01;
    // 委托掩码。规范硬要求：M 态中断不可委托、M 态 ECALL 不可委托。
    // ENABLE_S = 0 时两个寄存器整体恒 0（见复位与 apply）。
    localparam logic [XLEN-1:0] MIDELEG_MASK =
        (64'(1) << BIT_SEI) | (64'(1) << BIT_STI) | (64'(1) << BIT_SSI);
    // 同步异常 cause 0..15 里，cause 11（M 态 ECALL）恒 0，其余可委托。
    localparam logic [XLEN-1:0] MEDELEG_MASK = 64'h0000_0000_0000_F7FF;
    // satp.MODE 字段位置。WARL：收 Bare(0) / Sv39(8)，见 apply。
    // FE、Cache、PTW 只实现 Sv39，所以不收 Sv48。
    localparam int BIT_SATP_MODE_HI = 63;
    localparam int BIT_SATP_MODE_LO = 60;
    localparam logic [3:0] SATP_MODE_SV39 = 4'd8;

    localparam logic [PRIV_W-1:0] PRIV_M = 2'b11;
    localparam logic [PRIV_W-1:0] PRIV_U = 2'b00;

    localparam logic [FS_W-1:0] FS_OFF   = 2'b00;
    localparam logic [FS_W-1:0] FS_DIRTY = 2'b11;

    localparam logic [MTVEC_MODE_W-1:0] MTVEC_MODE_DIRECT   = 2'b00;
    localparam logic [MTVEC_MODE_W-1:0] MTVEC_MODE_VECTORED = 2'b01;
    // mtvec / stvec 的 MODE 是寄存器（mtvec_mode_q / stvec_mode_q），WARL 到
    // {Direct, Vectored}，见 apply 与 trap_vector。

    // fcsr = {frm, fflags}: no register of its own, just the two halves.
    localparam int FCSR_FRM_LSB = FFLAGS_W;

    // CSR addresses.  ⑤ pins 0x001 / 0x002 / 0x003; the rest are the standard
    // machine-mode numbers for the registers ⑤ names.
    localparam logic [CSR_ADDR_W-1:0] ADDR_FFLAGS    = 'h001;
    localparam logic [CSR_ADDR_W-1:0] ADDR_FRM       = 'h002;
    localparam logic [CSR_ADDR_W-1:0] ADDR_FCSR      = 'h003;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MSTATUS   = 'h300;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MISA      = 'h301;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MIE       = 'h304;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MTVEC     = 'h305;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MSCRATCH  = 'h340;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MEPC      = 'h341;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MCAUSE    = 'h342;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MTVAL     = 'h343;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MIP       = 'h344;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MCYCLE    = 'hB00;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MINSTRET  = 'hB02;
    localparam logic [CSR_ADDR_W-1:0] ADDR_CYCLE     = 'hC00;   // read-only alias
    localparam logic [CSR_ADDR_W-1:0] ADDR_INSTRET   = 'hC02;   // read-only alias
    // PMP：0 个区域，CSR 硬连零（RISC-V 特权规范允许）。
    // 只出现在读 mux 里返回 0；apply 路径**不为它们落任何寄存器**。
    localparam logic [CSR_ADDR_W-1:0] ADDR_MEDELEG   = 'h302;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MIDELEG   = 'h303;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MCOUNTEREN = 'h306;
    localparam logic [CSR_ADDR_W-1:0] ADDR_SCOUNTEREN = 'h106;
    // menvcfg / senvcfg、mhpmcounter3–31、mhpmevent3–31、hpmcounter3–31：
    // 地址合法（csr_unit 判），读 0、写忽略，不落寄存器，读 mux 走 default。
    localparam logic [CSR_ADDR_W-1:0] ADDR_PMPCFG0   = 'h3A0;
    localparam logic [CSR_ADDR_W-1:0] ADDR_PMPADDR0  = 'h3B0;
    // S 态 CSR。sstatus/sie/sip 是 mstatus/mie/mip 的视图，不是独立存储，
    // 但它们各自有地址，读写要在这里认出来（开窗定义见文档 ④#3.1）。
    localparam logic [CSR_ADDR_W-1:0] ADDR_SSTATUS   = 'h100;
    localparam logic [CSR_ADDR_W-1:0] ADDR_SIE       = 'h104;
    localparam logic [CSR_ADDR_W-1:0] ADDR_STVEC     = 'h105;
    localparam logic [CSR_ADDR_W-1:0] ADDR_SSCRATCH  = 'h140;
    localparam logic [CSR_ADDR_W-1:0] ADDR_SEPC      = 'h141;
    localparam logic [CSR_ADDR_W-1:0] ADDR_SCAUSE    = 'h142;
    localparam logic [CSR_ADDR_W-1:0] ADDR_STVAL     = 'h143;
    localparam logic [CSR_ADDR_W-1:0] ADDR_SIP       = 'h144;
    localparam logic [CSR_ADDR_W-1:0] ADDR_SATP      = 'h180;

    localparam logic [CSR_ADDR_W-1:0] ADDR_MVENDORID = 'hF11;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MARCHID   = 'hF12;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MIMPID    = 'hF13;
    localparam logic [CSR_ADDR_W-1:0] ADDR_MHARTID   = 'hF14;

    // ------------------------------------------------------------------
    // (5) misa -- not a constant, a read-only value packed from the static
    // configuration.  MXL = 2 (RV64); an extension bit is 1 only when that
    // extension is actually built.  All on -> 0x8000_0000_0000_112D.
    // ------------------------------------------------------------------
    localparam int MISA_EXT_W  = 26;          // one bit per ISA letter
    localparam int BIT_MISA_A  = 0;
    localparam int BIT_MISA_C  = 2;
    localparam int BIT_MISA_D  = 3;
    localparam int BIT_MISA_F  = 5;
    localparam int BIT_MISA_I  = 8;
    localparam int BIT_MISA_M  = 12;
    // 特权级也在 misa 里报。**漏掉它们 = 声明与实现不一致**——
    // ENABLE_S = 1、S 态 CSR 都在、mstatus.SXL 读 2，而 misa 说没有 S，
    // 软件读这两个会得到打架的答案。
    localparam int BIT_MISA_S  = 18;
    localparam int BIT_MISA_U  = 20;
    localparam logic [1:0] MISA_MXL_64 = 2'b10;

    localparam logic [MISA_EXT_W-1:0] MISA_EXT =
          (MISA_EXT_W'(ENABLE_A)  << BIT_MISA_A)
        | (MISA_EXT_W'(ENABLE_C)  << BIT_MISA_C)
        | (MISA_EXT_W'(ENABLE_FD) << BIT_MISA_D)
        | (MISA_EXT_W'(ENABLE_FD) << BIT_MISA_F)
        | (MISA_EXT_W'(1'b1)      << BIT_MISA_I)
        | (MISA_EXT_W'(1'b1)      << BIT_MISA_M)
        | (MISA_EXT_W'(ENABLE_S)  << BIT_MISA_S)
        | (MISA_EXT_W'(ENABLE_U)  << BIT_MISA_U);

    localparam logic [XLEN-1:0] MISA_VALUE =
        {MISA_MXL_64, {(XLEN-2-MISA_EXT_W){1'b0}}, MISA_EXT};

    // ------------------------------------------------------------------
    // (5) csr_stage -- the only speculative register
    // ------------------------------------------------------------------
    logic                  stage_valid_q;
    logic [TAG_W-1:0]      stage_tag_q;
    logic [CSR_ADDR_W-1:0] stage_addr_q;
    logic [XLEN-1:0]       stage_wdata_q;

    // ------------------------------------------------------------------
    // (5) architectural registers.  Only the implemented bits are stored:
    // mstatus.SD (derived from FS), misa and the four ID registers have no
    // storage, mip stores only SSIP, and mtvec / stvec keep BASE plus a
    // WARL MODE register.
    // ------------------------------------------------------------------
    logic              mstatus_mie_q;
    logic              mstatus_mpie_q;
    logic [FS_W-1:0]   mstatus_fs_q;
    // MPP 与当前特权级都是真寄存器（M + S + U）。
    logic [PRIV_W-1:0] mstatus_mpp_q;
    logic [PRIV_W-1:0] current_priv_q;
    // S 态的三位。ENABLE_S = 0 时恒 0（读侧视图 ④#3.1 已写明）。
    logic              mstatus_sie_q;
    logic              mstatus_spie_q;
    logic              mstatus_spp_q;      // 一位：S(1) / U(0)
    logic              mstatus_mprv_q;     // ENABLE_U = 0 时恒 0
    logic              mstatus_sum_q;
    logic              mstatus_mxr_q;
    logic              mstatus_tvm_q;
    logic              mstatus_tw_q;
    logic              mstatus_tsr_q;

    logic              mie_meie_q;
    logic              mie_mtie_q;
    logic              mie_msie_q;
    logic              mie_seie_q;
    logic              mie_stie_q;
    logic              mie_ssie_q;

    // mip 里有存储的位：SSIP、STIP（M 态写入，注入 S 态时钟中断）、
    // SEIP 的软件位（读出与 mip_seip 相或）。M 态三位是顶层电平。
    logic              mip_ssip_q;
    logic              mip_stip_q;
    logic              mip_seip_sw_q;

    // 计数器访问使能：只有 CY、IR 可写，TM 与 HPM 位只读 0。
    logic              mcounteren_cy_q;
    logic              mcounteren_ir_q;
    logic              scounteren_cy_q;
    logic              scounteren_ir_q;

    // PMP：16 项（pmpcfg0/2 各 8 个字节、pmpaddr0–15）。
    // 粒度 32 字节（G = 3）：pmpaddr 保存 38 位，读出按 A 投影。
    localparam int NPMP = or_pmp_pkg::N_PMP;
    logic [7:0]        pmpcfg_q  [NPMP];
    logic [or_pmp_pkg::PMP_ADDR_W-1:0] pmpaddr_q [NPMP];

    logic [XLEN-1:MTVEC_MODE_W]  mtvec_base_q;
    // MODE 是 WARL 寄存器，取值 {Direct, Vectored}。
    logic [MTVEC_MODE_W-1:0]     mtvec_mode_q;
    logic [XLEN-1:MTVEC_MODE_W]  stvec_base_q;
    logic [MTVEC_MODE_W-1:0]     stvec_mode_q;

    logic [XLEN-1:0]     mepc_q;
    logic [XLEN-1:0]     mcause_q;
    logic [XLEN-1:0]     mtval_q;
    logic [XLEN-1:0]     mscratch_q;
    logic [XLEN-1:0]     mcycle_q;
    logic [XLEN-1:0]     minstret_q;
    logic [FFLAGS_W-1:0] fflags_q;
    logic [FRM_W-1:0]    frm_q;

    // S 态 trap 组 + 委托 + satp。
    logic [XLEN-1:0]     sepc_q;
    logic [XLEN-1:0]     scause_q;
    logic [XLEN-1:0]     stval_q;
    logic [XLEN-1:0]     sscratch_q;
    logic [XLEN-1:0]     medeleg_q;
    logic [XLEN-1:0]     mideleg_q;
    // satp：MODE(63:60) WARL，收 Bare(0)/Sv39(8)/Sv48(9)，其它 MODE 的写整字不变。
    logic [XLEN-1:0]     satp_q;

    // ------------------------------------------------------------------
    // (3) capture -- lane 0 only.  MRET carries sb_is_csr = 0 so it never
    // fires this, and an illegal CSR access arrives with sb_csr_write_enable =
    // 0 because csr_fu already judged it on the execute side.
    // ------------------------------------------------------------------
    logic capture;
    assign capture = Result_valid && sb_is_csr
                     && sb_csr_write_enable && !global_flush_late;

    // ------------------------------------------------------------------
    // (3) apply_fire -- the staged intent proves its identity by tag against
    // either commit lane.  Not gated by global_flush_late: this is the
    // architectural effect of an instruction that has already retired.
    // ------------------------------------------------------------------
    logic stage_tag_hit;
    logic apply_fire;

    always_comb begin
        stage_tag_hit = 1'b0;
        for (int unsigned k = 0; k < ISSUE_WIDTH; k++) begin
            if (commit_valid[k] && (commit_tag[k] == stage_tag_q)) begin
                stage_tag_hit = 1'b1;
            end
        end
    end

    assign apply_fire = stage_valid_q && stage_tag_hit;

    // ------------------------------------------------------------------
    // (3) fflags_accrue -- both lanes just OR in; fflags is a sticky flag
    // set, so there is nothing to arbitrate.  FS goes Dirty only when the
    // lane really wrote an FP register or really produced a flag, which is
    // why rd_write_enable has to qualify rd_is_fp.  This path only ever
    // drives FS towards Dirty, never back to Off.
    // ------------------------------------------------------------------
    logic [FFLAGS_W-1:0] fflags_accrued;
    logic                fp_dirty;

    always_comb begin
        fflags_accrued = '0;
        fp_dirty       = 1'b0;
        for (int unsigned k = 0; k < ISSUE_WIDTH; k++) begin
            if (commit_valid[k]) begin
                fflags_accrued = fflags_accrued | commit_fflags[k];
                fp_dirty = fp_dirty
                           || (rd_write_enable[k] && rd_is_fp[k])
                           || (commit_fflags[k] != '0);
            end
        end
    end

    // ------------------------------------------------------------------
    // (3) trap boundary.  kind selects which hardware write runs (trap_entry,
    // to M or delegated to S / mret_update / sret_update);
    // MISPREDICT / FENCE_I arrive with valid = 0 and are ignored here anyway.
    // mret_update / sret_update consume kind alone -- epc / cause / tval carry values on
    // the bus but this module does not sample them, and MRET must not write
    // mepc because it is about to read it as the resume PC.
    // ------------------------------------------------------------------
    logic trap_entry;
    logic mret_update;

    assign trap_entry = trap_state_write.valid
                        && ((trap_state_write.kind == RECOVERY_EXCEPTION)
                            || (trap_state_write.kind == RECOVERY_INTERRUPT));
    assign mret_update = trap_state_write.valid
                         && (trap_state_write.kind == RECOVERY_MRET);
    logic sret_update;
    assign sret_update = trap_state_write.valid
                         && (trap_state_write.kind == RECOVERY_SRET);

    // 落点由委托决定。**只有 current_priv != M 才可能委托**——在 M 态发生的
    // trap 一律进 M，与 medeleg/mideleg 无关（规范：委托不能把 trap 送到比当前
    // 更低的特权级）。ENABLE_S = 0 时两个 deleg 恒 0，delegated 自然恒 0。
    logic trap_delegated;
    always_comb begin
        trap_delegated = 1'b0;
        if (ENABLE_S && (current_priv_q != PRIV_M) && trap_state_write.valid) begin
            if (trap_state_write.kind == RECOVERY_INTERRUPT)
                trap_delegated = mideleg_q[trap_state_write.cause[5:0]];
            else if (trap_state_write.kind == RECOVERY_EXCEPTION)
                trap_delegated = medeleg_q[trap_state_write.cause[5:0]];
        end
    end

    // trap_state_write.cause is always the plain cause number without bit 63;
    // only mcause gets the interrupt bit pasted on.
    logic [XLEN-1:0] mcause_trap_value;
    assign mcause_trap_value =
        {(trap_state_write.kind == RECOVERY_INTERRUPT), trap_state_write.cause};

    // ------------------------------------------------------------------
    // (2)(4) csr_stage sequencing
    // ------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stage_valid_q <= 1'b0;
            stage_tag_q   <= '0;
            stage_addr_q  <= '0;
            stage_wdata_q <= '0;
        end else begin
            stage_valid_q <= (global_flush_late || apply_fire) ? 1'b0
                             : (capture ? 1'b1 : stage_valid_q);
            if (capture) begin
                stage_tag_q   <= tag_out;
                stage_addr_q  <= sb_csr_addr;
                stage_wdata_q <= sb_csr_wdata;
            end
        end
    end

    // ------------------------------------------------------------------
    // (4)#1 architectural write ports, in the order the document fixes them:
    //
    //   counters      free-running, then
    //   fflags_accrue FP retire side effect, then
    //   apply         the software write lands last of the two so a software
    //                 write of mcycle / minstret / fcsr overrides the same
    //                 cycle's increment or accrue, then
    //   trap          the hardware trap boundary wins over everything.
    //
    // Only the last non-blocking assignment to a given register survives, so
    // this ordering *is* the priority.  The serialisation invariant means
    // apply never actually collides with accrue or with a trap; the ordering
    // only pins down what would otherwise be undefined.
    // ------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mstatus_mie_q  <= 1'b0;
            mstatus_mpie_q <= 1'b0;
            mstatus_fs_q   <= FS_OFF;
            mstatus_mpp_q  <= PRIV_M;
            current_priv_q <= PRIV_M;   // 复位在 M 态
            mstatus_sie_q  <= 1'b0;
            mstatus_spie_q <= 1'b0;
            mstatus_spp_q  <= 1'b0;
            mstatus_mprv_q <= 1'b0;
            mstatus_sum_q  <= 1'b0;
            mstatus_mxr_q  <= 1'b0;
            mstatus_tvm_q  <= 1'b0;
            mstatus_tw_q   <= 1'b0;
            mstatus_tsr_q  <= 1'b0;
            mie_meie_q     <= 1'b0;
            mie_mtie_q     <= 1'b0;
            mie_msie_q     <= 1'b0;
            mie_seie_q     <= 1'b0;
            mie_stie_q     <= 1'b0;
            mie_ssie_q     <= 1'b0;
            mip_ssip_q     <= 1'b0;
            mip_stip_q     <= 1'b0;
            mip_seip_sw_q  <= 1'b0;
            mcounteren_cy_q <= 1'b0;
            mcounteren_ir_q <= 1'b0;
            scounteren_cy_q <= 1'b0;
            scounteren_ir_q <= 1'b0;
            for (int i = 0; i < NPMP; i++) begin
                pmpcfg_q[i]  <= '0;
                pmpaddr_q[i] <= '0;
            end
            mtvec_base_q   <= '0;
            mtvec_mode_q   <= MTVEC_MODE_DIRECT;
            stvec_base_q   <= '0;
            stvec_mode_q   <= MTVEC_MODE_DIRECT;
            sepc_q         <= '0;
            scause_q       <= '0;
            stval_q        <= '0;
            sscratch_q     <= '0;
            medeleg_q      <= '0;
            mideleg_q      <= '0;
            satp_q         <= '0;
            mepc_q         <= '0;
            mcause_q       <= '0;
            mtval_q        <= '0;
            mscratch_q     <= '0;
            mcycle_q       <= '0;
            minstret_q     <= '0;
            fflags_q       <= '0;
            frm_q          <= FRM_W'(RM_RNE);
        end else begin
            // counters: mcycle += 1 every cycle, minstret += commit_count
            mcycle_q   <= mcycle_q   + XLEN'(1);
            minstret_q <= minstret_q + XLEN'(commit_count);

            // fflags_accrue: sticky OR, plus the one-way FS -> Dirty
            fflags_q <= fflags_q | fflags_accrued;
            if (fp_dirty) begin
                mstatus_fs_q <= FS_DIRTY;
            end

            // apply: per-register writable masks, never a whole-word store.
            // Legality is not re-judged here -- csr_fu already did that.  A
            // write that lands on the hardwired group or on mip is silently
            // dropped (WARL), which is why they have no case arm.
            if (apply_fire) begin
                case (stage_addr_q)
                    ADDR_FFLAGS: begin
                        fflags_q     <= stage_wdata_q[FFLAGS_W-1:0];
                        mstatus_fs_q <= FS_DIRTY;
                    end
                    ADDR_FRM: begin
                        frm_q        <= stage_wdata_q[FRM_W-1:0];
                        mstatus_fs_q <= FS_DIRTY;
                    end
                    ADDR_FCSR: begin
                        fflags_q     <= stage_wdata_q[FFLAGS_W-1:0];
                        frm_q        <= stage_wdata_q[FCSR_FRM_LSB +: FRM_W];
                        mstatus_fs_q <= FS_DIRTY;
                    end
                    ADDR_MSTATUS: begin
                        // MIE / MPIE / FS / MPP are writable (plus the S-mode
                        // fields below when ENABLE_S).  MPP is stored and
                        // WARL-clamped as below; SD is derived from FS.
                        mstatus_mie_q  <= stage_wdata_q[BIT_MIE];
                        mstatus_mpie_q <= stage_wdata_q[BIT_MPIE];
                        mstatus_fs_q   <= stage_wdata_q[BIT_FS_HI:BIT_FS_LO];
                        // MPP 是 WARL，钳到**已实现的**特权级。
                        // ENABLE_S = 1 ⇒ {M, S, U}，保留值 10 钳到 U；
                        // ENABLE_S = 0 ⇒ {M, U}，写 S 也钳到 U。
                        mstatus_mpp_q  <=
                            (stage_wdata_q[BIT_MPP_HI:BIT_MPP_LO] == PRIV_M) ? PRIV_M :
                            (ENABLE_S &&
                             stage_wdata_q[BIT_MPP_HI:BIT_MPP_LO] == PRIV_S) ? PRIV_S :
                                                                               PRIV_U;
                        // MPRV：规范要求未实现 U 态时只读 0。只在 mstatus 开窗。
                        mstatus_mprv_q <= ENABLE_U ? stage_wdata_q[BIT_MPRV] : 1'b0;
                        if (ENABLE_S) begin
                            mstatus_sie_q  <= stage_wdata_q[BIT_SIE];
                            mstatus_spie_q <= stage_wdata_q[BIT_SPIE];
                            mstatus_spp_q  <= stage_wdata_q[BIT_SPP];
                            // TVM/TW/TSR 只在 mstatus 可写，**不在 sstatus 开窗**：
                            // 它们是 M 态用来拦 S 态的，S 自己看不见也改不了。
                            mstatus_sum_q  <= stage_wdata_q[BIT_SUM];
                            mstatus_mxr_q  <= stage_wdata_q[BIT_MXR];
                            mstatus_tvm_q  <= stage_wdata_q[BIT_TVM];
                            mstatus_tw_q   <= stage_wdata_q[BIT_TW];
                            mstatus_tsr_q  <= stage_wdata_q[BIT_TSR];
                        end
                    end
                    // sstatus 是 mstatus 的**开窗视图**，不是独立寄存器：
                    // 只改窗内位（FS / SPP / SPIE / SIE），MIE/MPIE/MPP 不动。
                    ADDR_SSTATUS: if (ENABLE_S) begin
                        mstatus_fs_q   <= stage_wdata_q[BIT_FS_HI:BIT_FS_LO];
                        mstatus_spp_q  <= stage_wdata_q[BIT_SPP];
                        mstatus_spie_q <= stage_wdata_q[BIT_SPIE];
                        mstatus_sie_q  <= stage_wdata_q[BIT_SIE];
                        // SUM / MXR **在** sstatus 的可见窗内（它们是给 S 态用的）；
                        // TVM / TW / TSR 不在（那是 M 态用来拦 S 态的）。
                        mstatus_sum_q  <= stage_wdata_q[BIT_SUM];
                        mstatus_mxr_q  <= stage_wdata_q[BIT_MXR];
                    end
                    ADDR_MIE: begin
                        mie_meie_q <= stage_wdata_q[BIT_MEI];
                        mie_mtie_q <= stage_wdata_q[BIT_MTI];
                        mie_msie_q <= stage_wdata_q[BIT_MSI];
                        if (ENABLE_S) begin
                            mie_seie_q <= stage_wdata_q[BIT_SEI];
                            mie_stie_q <= stage_wdata_q[BIT_STI];
                            mie_ssie_q <= stage_wdata_q[BIT_SSI];
                        end
                    end
                    // sie 是 mie 按 mideleg 的开窗视图。
                    ADDR_SIE: if (ENABLE_S) begin
                        if (mideleg_q[BIT_SEI]) mie_seie_q <= stage_wdata_q[BIT_SEI];
                        if (mideleg_q[BIT_STI]) mie_stie_q <= stage_wdata_q[BIT_STI];
                        if (mideleg_q[BIT_SSI]) mie_ssie_q <= stage_wdata_q[BIT_SSI];
                    end
                    // mip：SSIP、STIP、SEIP 软件位可写。M 态三位是顶层电平，写忽略。
                    // SEIP 写的是软件位；CSRRS/CSRRC 的底值由 csr_rmw_rdata 保证不含外部电平。
                    ADDR_MIP: if (ENABLE_S) begin
                        mip_ssip_q    <= stage_wdata_q[BIT_SSI];
                        mip_stip_q    <= stage_wdata_q[BIT_STI];
                        mip_seip_sw_q <= stage_wdata_q[BIT_SEI];
                    end
                    ADDR_MCOUNTEREN: if (ENABLE_U) begin
                        mcounteren_cy_q <= stage_wdata_q[0];
                        mcounteren_ir_q <= stage_wdata_q[2];
                    end
                    ADDR_SCOUNTEREN: if (ENABLE_S) begin
                        scounteren_cy_q <= stage_wdata_q[0];
                        scounteren_ir_q <= stage_wdata_q[2];
                    end
                    // sip：S 只能写被委托的 SSIP。
                    ADDR_SIP: if (ENABLE_S && mideleg_q[BIT_SSI])
                                  mip_ssip_q <= stage_wdata_q[BIT_SSI];
                    // MODE 是 WARL：{Direct, Vectored} 收，保留值保持原值。
                    ADDR_MTVEC: begin
                        mtvec_base_q <= stage_wdata_q[XLEN-1:MTVEC_MODE_W];
                        if (stage_wdata_q[MTVEC_MODE_W-1:0] == MTVEC_MODE_DIRECT ||
                            stage_wdata_q[MTVEC_MODE_W-1:0] == MTVEC_MODE_VECTORED)
                            mtvec_mode_q <= stage_wdata_q[MTVEC_MODE_W-1:0];
                    end
                    ADDR_STVEC: if (ENABLE_S) begin
                        stvec_base_q <= stage_wdata_q[XLEN-1:MTVEC_MODE_W];
                        if (stage_wdata_q[MTVEC_MODE_W-1:0] == MTVEC_MODE_DIRECT ||
                            stage_wdata_q[MTVEC_MODE_W-1:0] == MTVEC_MODE_VECTORED)
                            stvec_mode_q <= stage_wdata_q[MTVEC_MODE_W-1:0];
                    end
                    ADDR_MEDELEG: if (ENABLE_S) medeleg_q <= stage_wdata_q & MEDELEG_MASK;
                    ADDR_MIDELEG: if (ENABLE_S) mideleg_q <= stage_wdata_q & MIDELEG_MASK;
                    // satp.MODE 是 WARL，收 {Bare(0), Sv39(8)}，
                    // 其余（Sv48=9、Sv57=10、Sv64=11、保留值）**整字不变**（规范：不支持的
                    // MODE 写入被忽略）。ENABLE_S = 0 时 satp 不可写。
                    // **翻译本身不在后端**：后端只持有这份状态，经 satp 输出口
                    // 送 FE / Cache / PTW。写 satp 的 CSR 指令在 SCB 按
                    // SFENCE_VMA 类提交后冲刷（dispatch_logic is_sfence_vma）。
                    ADDR_SATP: if (ENABLE_S &&
                                   (stage_wdata_q[BIT_SATP_MODE_HI:BIT_SATP_MODE_LO] == 4'd0  ||
                                    stage_wdata_q[BIT_SATP_MODE_HI:BIT_SATP_MODE_LO] == SATP_MODE_SV39))
                                   satp_q <= stage_wdata_q;
                    ADDR_SEPC: if (ENABLE_S)
                        sepc_q <= ENABLE_C ? {stage_wdata_q[XLEN-1:1], 1'b0}
                                           : {stage_wdata_q[XLEN-1:2], 2'b00};
                    ADDR_SCAUSE:   if (ENABLE_S) scause_q   <= stage_wdata_q;
                    ADDR_STVAL:    if (ENABLE_S) stval_q    <= stage_wdata_q;
                    ADDR_SSCRATCH: if (ENABLE_S) sscratch_q <= stage_wdata_q;
                    // Writable bits follow IALIGN, same source as ENABLE_C:
                    // with C an instruction can sit on a 2 byte boundary and
                    // mepc has to be able to represent that PC.
                    ADDR_MEPC:     mepc_q <= ENABLE_C ? {stage_wdata_q[XLEN-1:1], 1'b0}
                                                     : {stage_wdata_q[XLEN-1:2], 2'b00};
                    ADDR_MCAUSE:   mcause_q   <= stage_wdata_q;
                    ADDR_MTVAL:    mtval_q    <= stage_wdata_q;
                    ADDR_MSCRATCH: mscratch_q <= stage_wdata_q;
                    // A software write of a counter overrides this cycle's
                    // increment because it is assigned after it.
                    ADDR_MCYCLE:   mcycle_q   <= stage_wdata_q;
                    ADDR_MINSTRET: minstret_q <= stage_wdata_q;
                    default: begin
                        // pmpcfg0/2：第 i 项在 pmpcfg(2*(i/8)) 的第 i%8 字节。
                        // 每字节：L 置位的项不可写；W 跟着 R（RW = 01 保留）；A 四种都可写（G = 0）
                        for (int i = 0; i < NPMP; i++) begin
                            if (stage_addr_q == ADDR_PMPCFG0 + CSR_ADDR_W'(2*(i/8)) && !pmpcfg_q[i][7]) begin
                                if (!(stage_wdata_q[8*(i%8) + 1] && !stage_wdata_q[8*(i%8) + 0]))
                                    pmpcfg_q[i][1:0] <= stage_wdata_q[8*(i%8) +: 2];
                                pmpcfg_q[i][2]   <= stage_wdata_q[8*(i%8) + 2];
                                if (stage_wdata_q[8*(i%8)+3 +: 2] != or_pmp_pkg::PMP_NA4)
                                    pmpcfg_q[i][4:3] <= stage_wdata_q[8*(i%8)+3 +: 2];
                                pmpcfg_q[i][6:5] <= 2'b00;
                                pmpcfg_q[i][7]   <= stage_wdata_q[8*(i%8) + 7];
                            end
                        end
                        // pmpaddr0–15：本项锁定、或下一项锁定且为 TOR 时不可写
                        for (int i = 0; i < NPMP; i++)
                            if (stage_addr_q == ADDR_PMPADDR0 + CSR_ADDR_W'(i) &&
                                !pmpcfg_q[i][7] &&
                                !((i < NPMP-1) && pmpcfg_q[(i < NPMP-1) ? i+1 : i][7] &&
                                  (pmpcfg_q[(i < NPMP-1) ? i+1 : i][4:3] == or_pmp_pkg::PMP_TOR)))
                                pmpaddr_q[i] <= stage_wdata_q[or_pmp_pkg::PMP_ADDR_W-1:0];
                        // 其余：hardwired read-only group, mip, unimplemented
                    end
                endcase
            end

            // trap_entry / mret_update / sret_update: besides a csrw of
            // mstatus / sstatus, the only paths that touch MIE/MPIE (SIE/SPIE),
            // and **the only privilege transitions**.  None touches FS or frm.
            //
            // 这两条写在 csrw 分支之后，所以同拍 csrw mstatus 与 trap/mret
            // 并存时后者赢——S 态位与 MIE/MPIE 采用同一次序。
            if (trap_entry && !trap_delegated) begin
                // 进 M
                mepc_q         <= trap_state_write.epc;
                mcause_q       <= mcause_trap_value;
                mtval_q        <= trap_state_write.tval;
                mstatus_mpie_q <= mstatus_mie_q;
                mstatus_mie_q  <= 1'b0;
                mstatus_mpp_q  <= current_priv_q;   // 存下被打断的特权级
                current_priv_q <= PRIV_M;
            end else if (trap_entry && trap_delegated) begin
                // 进 S。**动的是 S 那一组位，不碰 MPP/MPIE/MIE。**
                sepc_q         <= trap_state_write.epc;
                scause_q       <= mcause_trap_value;
                stval_q        <= trap_state_write.tval;
                mstatus_spie_q <= mstatus_sie_q;
                mstatus_sie_q  <= 1'b0;
                // SPP 只有一位：只区分 S 与 U。没有「从 M 进 S 的 trap」
                // （M 态不委托），所以一位够用。
                mstatus_spp_q  <= (current_priv_q == PRIV_S);
                current_priv_q <= PRIV_S;
            end else if (mret_update) begin
                mstatus_mie_q  <= mstatus_mpie_q;
                mstatus_mpie_q <= 1'b1;
                current_priv_q <= mstatus_mpp_q;    // 回到 MPP 记的那一级
                // spec 义务：置最低支持特权级。本实现最低是 U。
                mstatus_mpp_q  <= PRIV_U;
                // spec 义务：回到比 M 低的特权级时清 MPRV。
                if (mstatus_mpp_q != PRIV_M) mstatus_mprv_q <= 1'b0;
            end else if (sret_update) begin
                mstatus_sie_q  <= mstatus_spie_q;
                mstatus_spie_q <= 1'b1;
                current_priv_q <= mstatus_spp_q ? PRIV_S : PRIV_U;
                mstatus_spp_q  <= 1'b0;             // 同样是「置最低支持特权级」
                mstatus_mprv_q <= 1'b0;             // SRET 只回 S / U，一律清 MPRV
            end
        end
    end

    // ------------------------------------------------------------------
    // (4)#2 mip -- the three M bits have no storage: they are a view of the
    // top-level levels mip_meip / mip_mtip / mip_msip.  SSIP and STIP are
    // stored; SEIP = mip_seip | the stored software bit.  The top level owes us levels that are already
    // synchronised, and pending-latched if the source could pulse; an
    // unconnected source is tied to 0.
    // ------------------------------------------------------------------
    logic [XLEN-1:0] mip_view;
    logic [XLEN-1:0] mie_view;
    logic [XLEN-1:0] pending_bits;

    always_comb begin
        mip_view = '0;
        mip_view[BIT_MEI] = mip_meip;
        mip_view[BIT_MTI] = mip_mtip;
        mip_view[BIT_MSI] = mip_msip;
        mip_view[BIT_SSI] = mip_ssip_q;
        if (ENABLE_S) begin
            mip_view[BIT_STI] = mip_stip_q;
            mip_view[BIT_SEI] = mip_seip | mip_seip_sw_q;
        end

        mie_view = '0;
        mie_view[BIT_MEI] = mie_meie_q;
        mie_view[BIT_MTI] = mie_mtie_q;
        mie_view[BIT_MSI] = mie_msie_q;
        mie_view[BIT_SEI] = mie_seie_q;
        mie_view[BIT_STI] = mie_stie_q;
        mie_view[BIT_SSI] = mie_ssie_q;
    end

    assign pending_bits = mie_view & mip_view;
    assign wfi_wake     = |pending_bits;

    // ------------------------------------------------------------------
    // (4)#2 Static Info.  interrupt_pending is finished here so the SCB
    // decision chain never recombines mie / mip / mstatus.MIE itself.
    // interrupt_cause is combinational on purpose: the consumer latches it in
    // the cycle it selects the interrupt, because the levels may move before
    // the trap_entry cycle.  With nothing pending it reads 0, and the consumer
    // only takes it while interrupt_pending is 1.
    // ------------------------------------------------------------------
    // 能不能取，看**目标特权级**与当前特权级的关系，不是单看 mstatus.MIE。
    //
    // 「比当前低的特权级一律可被更高级的中断打断」是规范硬要求：U 态下
    // mstatus.MIE 即使为 0，M 态中断照样要取。只看 `mstatus_mie_q && ...`
    // 在有 U/S 时**是错的**。
    logic [XLEN-1:0] m_targeted;
    logic [XLEN-1:0] s_targeted;
    logic            m_enabled;
    logic            s_enabled;
    logic [XLEN-1:0] takeable;

    assign m_targeted = pending_bits & ~mideleg_q;
    assign s_targeted = pending_bits &  mideleg_q;
    assign m_enabled  = (current_priv_q == PRIV_M) ? mstatus_mie_q : 1'b1;
    // M 态不取委托给 S 的中断。
    assign s_enabled  = (current_priv_q == PRIV_M) ? 1'b0 :
                        (current_priv_q == PRIV_S) ? mstatus_sie_q : 1'b1;
    assign takeable   = (m_enabled ? m_targeted : '0)
                      | (s_enabled ? s_targeted : '0);

    assign interrupt_pending = |takeable;

    always_comb begin
        // 规范次序：MEI > MSI > MTI > SEI > SSI > STI
        if (takeable[BIT_MEI]) begin
            interrupt_cause = EXCP_CAUSE_W'(BIT_MEI);
        end else if (takeable[BIT_MSI]) begin
            interrupt_cause = EXCP_CAUSE_W'(BIT_MSI);
        end else if (takeable[BIT_MTI]) begin
            interrupt_cause = EXCP_CAUSE_W'(BIT_MTI);
        end else if (takeable[BIT_SEI]) begin
            interrupt_cause = EXCP_CAUSE_W'(BIT_SEI);
        end else if (takeable[BIT_SSI]) begin
            interrupt_cause = EXCP_CAUSE_W'(BIT_SSI);
        end else if (takeable[BIT_STI]) begin
            interrupt_cause = EXCP_CAUSE_W'(BIT_STI);
        end else begin
            interrupt_cause = '0;
        end
    end

    assign mepc = mepc_q;
    assign sepc = sepc_q;
    assign mstatus_tvm = mstatus_tvm_q;
    assign mstatus_tw  = mstatus_tw_q;
    assign mstatus_tsr = mstatus_tsr_q;

    // ------------------------------------------------------------------
    // (4)#2 trap_vector -- takes external arguments (trap_cause_in /
    // trap_is_interrupt_in), so it is a read port and not Static Info.  The
    // selected tvec (stvec if delegated, else mtvec) uses its own MODE:
    // Vectored adds 4*cause for interrupts only, exceptions always go Direct.
    // ------------------------------------------------------------------
    logic [XLEN-1:0]          mtvec_view;
    logic [XLEN-1:0]          stvec_view;
    // tvec_sel 只取 [XLEN-1:MTVEC_MODE_W] 的 BASE，低 2 位 MODE 在向量化时另用 tvec_mode_sel
    /* verilator lint_off UNUSEDSIGNAL */
    logic [XLEN-1:0]          tvec_sel;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [MTVEC_MODE_W-1:0]  tvec_mode_sel;
    logic [XLEN-1:0]          trap_cause_x;

    assign mtvec_view   = {mtvec_base_q, mtvec_mode_q};
    assign stvec_view   = {stvec_base_q, stvec_mode_q};
    assign trap_cause_x = {{(XLEN-EXCP_CAUSE_W){1'b0}}, trap_cause_in};

    // 委托后取 stvec，否则 mtvec。与 ③ 的 trap_delegated 同源同拍。
    assign tvec_sel      = trap_delegated ? stvec_view    : mtvec_view;
    assign tvec_mode_sel = trap_delegated ? stvec_mode_q  : mtvec_mode_q;

    // **向量模式只对中断生效**，异常一律 Direct。
    assign trap_vector = ((tvec_mode_sel == MTVEC_MODE_VECTORED) && trap_is_interrupt_in)
                         ? ({tvec_sel[XLEN-1:MTVEC_MODE_W], {MTVEC_MODE_W{1'b0}}}
                            + (trap_cause_x << 2))
                         : {tvec_sel[XLEN-1:MTVEC_MODE_W], {MTVEC_MODE_W{1'b0}}};

    // ------------------------------------------------------------------
    // (4)#2 mstatus view -- SD is a derived read-only projection of FS, never
    // a stored sticky bit, and MPP reads back the stored mstatus_mpp_q.
    // ------------------------------------------------------------------
    logic [XLEN-1:0] mstatus_view;

    always_comb begin
        mstatus_view = '0;
        mstatus_view[BIT_SD]                = (mstatus_fs_q == FS_DIRTY);
        mstatus_view[BIT_FS_HI:BIT_FS_LO]   = mstatus_fs_q;
        // MPP 读真寄存器 mstatus_mpp_q —— 若写死 PRIV_M，`csrs mstatus, x`
        // 这种读-改-写会把刚被 `csrwi mstatus,0` 设成 U 的 MPP 又改回 M。
        // riscv-tests 的 FP 初始化段正是「csrwi mstatus,0」后面跟一条
        // 「csrs mstatus, FS」，整数用例没有这条，所以只有 FP 用例覆盖到这一点。
        // UXL：只读，恒 2（RV64）。ENABLE_U = 0 时 U 态不存在，应读 0。
        mstatus_view[BIT_UXL_HI:BIT_UXL_LO] = ENABLE_U ? MISA_MXL_64 : 2'b00;
        // SXL：只读的 XLEN 报告位。ENABLE_S = 1 ⇒ 读 2。
        mstatus_view[BIT_SXL_HI:BIT_SXL_LO] = ENABLE_S ? MISA_MXL_64 : 2'b00;
        mstatus_view[BIT_MPP_HI:BIT_MPP_LO] = mstatus_mpp_q;
        mstatus_view[BIT_MPIE]              = mstatus_mpie_q;
        mstatus_view[BIT_MIE]               = mstatus_mie_q;
        // S 态的三位。ENABLE_S = 0 时恒 0（寄存器本身也不会被写）。
        mstatus_view[BIT_SPP]               = mstatus_spp_q;
        mstatus_view[BIT_SPIE]              = mstatus_spie_q;
        mstatus_view[BIT_SIE]               = mstatus_sie_q;
        mstatus_view[BIT_MPRV]              = mstatus_mprv_q;
        mstatus_view[BIT_SUM]               = mstatus_sum_q;
        mstatus_view[BIT_MXR]               = mstatus_mxr_q;
        mstatus_view[BIT_TVM]               = mstatus_tvm_q;
        mstatus_view[BIT_TW]                = mstatus_tw_q;
        mstatus_view[BIT_TSR]               = mstatus_tsr_q;
    end

    // ------------------------------------------------------------------
    // 读侧视图（文档 ④#3.1）。**写侧与读侧必须成对改。**
    // sstatus / sie / sip 不是独立寄存器，是上面三个的开窗投影。
    // ------------------------------------------------------------------
    logic [XLEN-1:0] sstatus_view;
    logic [XLEN-1:0] sstatus_mask;
    assign sstatus_mask = (64'(1) << BIT_SD)
                        | (64'(1) << BIT_MXR)
                        | (64'(1) << BIT_SUM)
                        | (64'(3) << BIT_UXL_LO)
                        | (64'(3) << BIT_FS_LO)
                        | (64'(1) << BIT_SPP)
                        | (64'(1) << BIT_SPIE)
                        | (64'(1) << BIT_SIE);
    assign sstatus_view = mstatus_view & sstatus_mask;

    // sie / sip 按 mideleg 开窗：只有被委托的位对 S 可见。
    logic [XLEN-1:0] sie_view;
    logic [XLEN-1:0] sip_view;
    assign sie_view = mie_view & mideleg_q;
    assign sip_view = mip_view & mideleg_q;

    assign fs_enabled   = (mstatus_fs_q != FS_OFF);
    assign current_priv = current_priv_q;

    // 地址翻译上下文（D3）。satp_q 只可能是 Bare 或 Sv39（见 apply），
    // 这里仍按 MODE == Sv39 判，让「只实现 Sv39」在消费端口径上不依赖 WARL。
    assign satp         = satp_q;
    assign mstatus_sum  = mstatus_sum_q;
    assign mstatus_mxr  = mstatus_mxr_q;
    assign fetch_vm_en  = (satp_q[BIT_SATP_MODE_HI:BIT_SATP_MODE_LO] == SATP_MODE_SV39) &&
                          (current_priv_q != PRIV_M);
    assign data_priv    = mstatus_mprv_q ? mstatus_mpp_q : current_priv_q;
    // 端口是 rm_e（具名枚举），frm_q 是 logic[FRM_W-1:0]：隐式转换会触发
    // %Error-ENUMVALUE，必须显式转型。frm_q 的取值域由 CSR 写路径保证。
    assign frm          = rm_e'(frm_q);

    // PMP 送出的配置：pmpaddr 原值；pmpcfg_view[g] 是 pmpcfg(2g) 的读出（第 8g..8g+7 项）
    logic [XLEN-1:0] pmpcfg_view [NPMP/8];
    always_comb begin
        for (int g = 0; g < NPMP/8; g++) pmpcfg_view[g] = '0;
        for (int i = 0; i < NPMP; i++) begin
            pmpcfg_view[i/8][8*(i%8) +: 8] = pmpcfg_q[i];
            pmp[i].l    = pmpcfg_q[i][7];
            pmp[i].a    = pmpcfg_q[i][4:3];
            pmp[i].x    = pmpcfg_q[i][2];
            pmp[i].w    = pmpcfg_q[i][1];
            pmp[i].r    = pmpcfg_q[i][0];
            pmp[i].addr = pmpaddr_q[i];
        end
    end

    // ------------------------------------------------------------------
    logic [63:0] trigger_rdata;
    or_trigger u_trigger (
        .clk, .rst_n, .apply(apply_fire), .write_addr(stage_addr_q), .write_data(stage_wdata_q),
        .read_addr(csr_addr), .read_data(trigger_rdata), .address(trigger_address),
        .priv(current_priv_q), .delegate_breakpoint(medeleg_q[3]), .supervisor_ie(mstatus_sie_q),
        .enter_m(trap_entry && !trap_delegated), .mret(mret_update), .enabled_access(trigger_access)
    );

    // (4)#3 software read port -- csr_rdata = CSR[csr_addr], one port.  The
    // hardwired group answers with its constant, everything else with the
    // register as it stands.  An unimplemented address reads 0, and that read
    // is never taken: csr_fu already judged it illegal on the execute side.
    // ------------------------------------------------------------------
    always_comb begin
        case (csr_addr)
            12'h7a0,12'h7a1,12'h7a2,12'h7a4,12'h7a5: csr_rdata = trigger_rdata;
            ADDR_FFLAGS:   csr_rdata = {{(XLEN-FFLAGS_W){1'b0}}, fflags_q};
            ADDR_FRM:      csr_rdata = {{(XLEN-FRM_W){1'b0}}, frm_q};
            // fcsr is not a register, it is the {frm, fflags} view
            ADDR_FCSR:     csr_rdata = {{(XLEN-FRM_W-FFLAGS_W){1'b0}}, frm_q, fflags_q};
            ADDR_MSTATUS:  csr_rdata = mstatus_view;
            ADDR_MISA:     csr_rdata = MISA_VALUE;
            ADDR_MIE:      csr_rdata = mie_view;
            ADDR_MTVEC:    csr_rdata = mtvec_view;
            ADDR_MSCRATCH: csr_rdata = mscratch_q;
            ADDR_MEPC:     csr_rdata = mepc_q;
            ADDR_MCAUSE:   csr_rdata = mcause_q;
            ADDR_MTVAL:    csr_rdata = mtval_q;
            ADDR_MIP:      csr_rdata = mip_view;
            // rdcycle / rdinstret are the read-only aliases of the same two
            // counters, so they share the read arm.
            ADDR_MCYCLE,
            ADDR_CYCLE:    csr_rdata = mcycle_q;
            ADDR_MINSTRET,
            ADDR_INSTRET:  csr_rdata = minstret_q;
            // hardwired read-only group
            ADDR_MVENDORID,
            ADDR_MARCHID,
            ADDR_MIMPID:   csr_rdata = '0;
            ADDR_MHARTID:  csr_rdata = XLEN'(hart_id);
            ADDR_MCOUNTEREN: csr_rdata = XLEN'(mcounteren);
            ADDR_SCOUNTEREN: csr_rdata = XLEN'(scounteren);
            // PMP（B9）：pmpcfg0/2、pmpaddr0–15 的读出在 default 里。
            // medeleg/mideleg 是真寄存器，读侧在下面、不在这里——case 里
            // 两处同地址 = 重叠。
            // S 态 CSR 的读侧（④#3.1）。sstatus/sie/sip 是投影，不是独立存储。
            ADDR_SSTATUS:  csr_rdata = sstatus_view;
            ADDR_SIE:      csr_rdata = sie_view;
            ADDR_SIP:      csr_rdata = sip_view;
            ADDR_STVEC:    csr_rdata = stvec_view;
            ADDR_SSCRATCH: csr_rdata = sscratch_q;
            ADDR_SEPC:     csr_rdata = sepc_q;
            ADDR_SCAUSE:   csr_rdata = scause_q;
            ADDR_STVAL:    csr_rdata = stval_q;
            ADDR_SATP:     csr_rdata = satp_q;
            ADDR_MEDELEG:  csr_rdata = medeleg_q;
            ADDR_MIDELEG:  csr_rdata = mideleg_q;
            default: begin
                csr_rdata = '0;
                for (int g = 0; g < NPMP/8; g++)
                    if (csr_addr == ADDR_PMPCFG0 + CSR_ADDR_W'(2*g))
                        csr_rdata = pmpcfg_view[g];
                for (int i = 0; i < NPMP; i++)
                    if (csr_addr == ADDR_PMPADDR0 + CSR_ADDR_W'(i))
                        csr_rdata = XLEN'(or_pmp_pkg::pmp_addr_view(pmpaddr_q[i], pmpcfg_q[i][4:3]));
            end
        endcase
    end

    assign mcounteren = {mcounteren_ir_q, 1'b0, mcounteren_cy_q};
    assign scounteren = {scounteren_ir_q, 1'b0, scounteren_cy_q};

    always_comb begin
        csr_rmw_rdata = csr_rdata;
        if (ENABLE_S && csr_addr == ADDR_MIP)
            csr_rmw_rdata[BIT_SEI] = mip_seip_sw_q;
    end

endmodule

`endif // SYSTEM_INSTRUCTION_HANDLER_SV
