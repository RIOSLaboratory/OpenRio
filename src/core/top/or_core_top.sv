// OR_Core v5: FE v3, v3 retirement and PMP, v4 L1D, shared Sv39 MMU.
module or_core_top #(parameter int NOC_TAG_W = 3) (
  input  logic clk,
  input  logic rst_n,
  input  logic [63:0] boot_pc,
  // ---------------- interrupts
  input  logic mip_meip,
  input  logic mip_mtip,
  input  logic mip_msip,
  input  logic mip_seip,   // PLIC S 态上下文
  input  logic [or_be_config_pkg::HART_ID_W-1:0] hart_id,    // 读 mhartid 返回此值
  // ---------------- PMA 静态配置（T5）：8 段，(PA[55:12] & mask) == (base & mask) 即落入，编号小的优先
  input  logic [or_pma_pkg::PMA_PPN_W-1:0] pma_base [or_pma_pkg::N_PMA],
  input  logic [or_pma_pkg::PMA_PPN_W-1:0] pma_mask [or_pma_pkg::N_PMA],
  input  logic [3:0] pma_attr [or_pma_pkg::N_PMA],  // bit0 可访问、1 可缓存、2 可执行、3 可写
  // Tagged NoC command, independent write data and out-of-order response.
  // DCache refills require valid line data; IC and PTW responses carry error status.
  output logic noc_req_vld,
  output logic noc_req_write,
  input  logic noc_req_rdy,
  output logic [NOC_TAG_W-1:0] noc_req_tag,
  output logic [49:0] noc_req_pa_line,
  output logic noc_wdat_vld,
  input  logic noc_wdat_rdy,
  output logic [NOC_TAG_W-1:0] noc_wdat_tag,
  output logic [511:0] noc_wdat_data,
  input  logic noc_resp_vld,
  input  logic noc_resp_write,
  input  logic noc_resp_err,
  input  logic [NOC_TAG_W-1:0] noc_resp_tag,
  input  logic [511:0] noc_resp_data,
  // ---------------- IO 口（T4）：不可缓存的取指与访存；FE 与 LSU 在核内仲裁后合用，每个来源最多一笔读等待应答，写在请求成交时完成
  output logic io_req_vld,
  input  logic io_req_rdy,
  output logic io_req_src,     // 0 = FE 取指，1 = LSU 访存
  output logic [55:0] io_req_pa,
  output logic io_req_wr,
  output logic [1:0] io_req_size,    // 1 / 2 / 4 / 8 字节，自然对齐
  output logic [63:0] io_req_wdata,
  output logic [7:0] io_req_wstrb,
  output logic [1:0] io_req_priv,
  input  logic io_resp_vld,
  input  logic io_resp_src,
  input  logic [63:0] io_resp_rdata,
  // ---------------- status
  // WFI 等待中且 FE、DCache、NoC 和 MMU 均已排空，SoC 可据此门控时钟。
  output logic sleep
);

  logic fe_idle, cache_idle, noc_idle, mmu_idle, be_wfi_wait;
  fe_be_interface_pkg::lane_mask_t fe_be_vld, be_fe_ready;
  fe_be_interface_pkg::instr_lanes_t fe_be_payload;
  fe_be_interface_pkg::fe_exception_t fe_exception;
  logic [63:0] be_redirect_pc, be_cbr_pc, be_cbr_target, csr_satp;
  logic be_redirect_valid, global_flush_late, be_icache_invalidate, be_sfence_vma;
  logic be_cbr_valid, be_cbr_taken, be_cbr_is_rvc, be_cbr_is_call, be_cbr_is_ret;
  fe_be_interface_pkg::br_type_t br_type;
  logic be_fetch_vm_en, be_csr_sum, be_csr_mxr;
  logic [1:0] be_fetch_priv, be_data_priv;
  or_pmp_pkg::pmp_decoded_cfg_t pmp_entries;
  or_pma_pkg::pma_cfg_t ptw_pma;
  or_pma_pkg::pma_cfg_t cache_pma;
  logic l2_req_vld, l2_req_id, l2_req_ready, l2_resp_vld, l2_resp_id, l2_resp_err;
  logic [49:0] l2_req_pa_line;
  logic [511:0] l2_resp_data;
  logic [fe_pkg::PMA_CFG_W-1:0] fe_pma;
  logic be_lsu_issue_valid, lsu_be_issue_ready, be_lsu_writeback_ready, be_lsu_wakeup_valid;
  or_be_lsu_protocol_pkg::lsu_tag_t be_lsu_wakeup_tag, lsu_be_rob_done_tag;
  logic lsu_be_writeback_valid, lsu_be_rob_done_valid, lsu_be_exception_valid, lsu_be_bypass_valid;
  schema_pkg::be_lsu_issue_pld_t be_lsu_issue_pld;
  schema_pkg::lsu_be_writeback_pld_t lsu_be_writeback_pld;
  schema_pkg::lsu_be_exception_pld_t lsu_be_exception_pld;
  schema_pkg::lsu_be_bypass_pld_t lsu_be_bypass_pld;
  logic fe_ptw_req_vld, fe_ptw_req_ready, fe_ptw_resp, dc_ptw_req_vld, dc_ptw_req_ready, dc_ptw_resp;
  logic [26:0] fe_ptw_req_vpn, dc_ptw_req_vpn;
  logic [51:0] mmu_vpn;
  logic mmu_req_ready, mmu_req_fire, mmu_resp_vld;
  logic [43:0] mmu_resp_ppn;
  logic [1:0] mmu_resp_lvl, mmu_resp_pbmt;
  logic mmu_resp_x, mmu_resp_u, mmu_resp_a, mmu_resp_r, mmu_resp_w, mmu_resp_d, mmu_resp_pf, mmu_resp_af, mmu_resp_fault;
  logic [3:0] fe_ptw_resp_cause;
  logic [4:0] cache_cause;
  logic [63:0] cache_pte, walk_data;
  logic [55:0] walk_pa;
  logic walk_valid, walk_ready, walk_resp, walk_err;
  logic refill_valid, refill_ready, refill_resp, evict_valid, evict_ready;
  logic noc_write_pending;
  logic [1:0] refill_id, refill_resp_id;
  logic [49:0] refill_line, evict_line;
  logic [511:0] refill_data, evict_data;
  logic fe_io_req_vld, fe_io_req_rdy, fe_io_resp_vld;
  logic lsu_io_req_vld, lsu_io_req_rdy, lsu_io_resp_vld;
  logic [55:0] fe_io_req_pa, lsu_io_req_pa;
  logic [63:0] lsu_io_req_wdata;
  logic [7:0] lsu_io_req_wstrb;
  logic [2:0] lsu_io_req_type;

  backend_top u_backend (
    .clk,
    .rst_n,

    .fe_valid(fe_be_vld),
    .fe_instr_pld(fe_be_payload),
    .fe_instr_excp(fe_exception),
    .fe_ready(be_fe_ready),

    .redirect_valid(be_redirect_valid),
    .redirect_pc(be_redirect_pc),
    .frontend_icache_invalidate(be_icache_invalidate),
    .sfence_vma(be_sfence_vma),
    .csr_satp,
    .fetch_priv(be_fetch_priv),
    .fetch_vm_en(be_fetch_vm_en),
    .data_priv(be_data_priv),
    .pmp_entries,
    .wfi_wait(be_wfi_wait),
    .csr_sum(be_csr_sum),
    .csr_mxr(be_csr_mxr),

    .commit_br_valid(be_cbr_valid),
    .commit_br_pc(be_cbr_pc),
    .commit_br_taken(be_cbr_taken),
    .commit_br_target(be_cbr_target),
    .commit_br_type(br_type),
    .commit_br_is_rvc(be_cbr_is_rvc),
    .commit_br_is_call(be_cbr_is_call),
    .commit_br_is_ret(be_cbr_is_ret),

    .be_lsu_issue_valid,
    .be_lsu_issue_pld,
    .be_lsu_writeback_ready,
    .be_lsu_wakeup_valid,
    .be_lsu_wakeup_tag,
    .global_flush_late,
    .lsu_be_issue_ready,
    .lsu_be_writeback_valid,
    .lsu_be_writeback_pld,
    .lsu_be_rob_done_valid,
    .lsu_be_rob_done_tag,
    .lsu_be_exception_valid,
    .lsu_be_exception_pld,
    .lsu_be_bypass_valid,
    .lsu_be_bypass_pld,

    .mip_meip,
    .mip_mtip,
    .mip_msip,
    .mip_seip,
    .hart_id
  );

  OR_FE_top u_fe (
    .clk,
    .rst_n,
    .boot_pc,
    .sleep_req(be_wfi_wait),
    .fe_idle,

    .be_redirect(be_redirect_valid),
    .be_redirect_pc,
    .be_commit_br(be_cbr_valid),
    .be_commit_br_pc(be_cbr_pc),
    .be_commit_br_taken(be_cbr_taken),
    .be_commit_br_target(be_cbr_target),
    .be_commit_br_type(br_type),
    .be_commit_br_is_rvc(be_cbr_is_rvc),
    .be_commit_br_is_call(be_cbr_is_call),
    .be_commit_br_is_ret(be_cbr_is_ret),

    .be_sfence(be_sfence_vma),
    .be_fence_i(be_icache_invalidate),
    .global_flush_late,

    .fe_be_instr_vld(fe_be_vld),
    .fe_ready(be_fe_ready),
    .fe_be_instr_pld_t(fe_be_payload),
    .fe_be_instr_excp(fe_exception),

    .ptw_req_vld(fe_ptw_req_vld),
    .ptw_req_ready(fe_ptw_req_ready),
    .ptw_req_vpn(fe_ptw_req_vpn),
    .ptw_resp(fe_ptw_resp),
    .ptw_resp_ppn(mmu_resp_ppn),
    .ptw_resp_lvl(mmu_resp_lvl),
    .ptw_resp_x(mmu_resp_x),
    .ptw_resp_u(mmu_resp_u),
    .ptw_resp_a(mmu_resp_a),
    .ptw_resp_pbmt(mmu_resp_pbmt),
    .ptw_resp_fault(mmu_resp_fault),
    .ptw_resp_cause(fe_ptw_resp_cause),

    .l2_req_vld,
    .l2_req_ready,
    .l2_req_id,
    .l2_req_pa_line,
    .l2_resp(l2_resp_vld),
    .l2_resp_id,
    .l2_resp_data,
    .l2_resp_err,

    .io_req_vld(fe_io_req_vld),
    .io_req_rdy(fe_io_req_rdy),
    .io_req_pa(fe_io_req_pa),
    .io_resp_vld(fe_io_resp_vld),
    .io_resp_rdata,

    .csr_priv(be_fetch_priv),
    .csr_vm_en(be_fetch_vm_en),
    .pmp_entries,
    .pma(fe_pma)
  );

  or_access_config u_access_config (
    .pma_base,
    .pma_mask,
    .pma_attr,
    .cache_pma,
    .fe_pma,
    .ptw_pma
  );

  cache_top #(.N_PMP(or_pmp_pkg::N_PMP)) u_cache (
    .clk,
    .rst_n,
    .idle(cache_idle),
    .global_flush(global_flush_late),

    .be_lsu_issue_valid,
    .be_lsu_issue_pld,
    .be_lsu_writeback_ready,
    .be_lsu_wakeup_valid,
    .be_lsu_wakeup_tag,
    .lsu_be_issue_ready,
    .lsu_be_writeback_valid,
    .lsu_be_writeback_pld,
    .lsu_be_bypass_valid,
    .lsu_be_bypass_pld,
    .lsu_be_rob_done_valid,
    .lsu_be_rob_done_tag,
    .lsu_be_exception_valid,
    .lsu_be_exception_pld,

    .be_lsu_csr_satp(csr_satp),
    .be_lsu_csr_priv(be_data_priv),
    .be_lsu_csr_sum(be_csr_sum),
    .be_lsu_csr_mxr(be_csr_mxr),
    .pmp_entries,
    .pma(cache_pma),

    .lsu_noc_req_vld(refill_valid),
    .lsu_noc_req_id(refill_id),
    .lsu_noc_req_pa_line(refill_line),
    .noc_lsu_req_ready(refill_ready),
    .noc_lsu_resp_vld(refill_resp),
    .noc_lsu_resp_id(refill_resp_id),
    .noc_lsu_resp_data(refill_data),

    .lsu_noc_evict_vld(evict_valid),
    .lsu_noc_evict_pa_line(evict_line),
    .lsu_noc_evict_data(evict_data),
    .noc_lsu_evict_ready(evict_ready),
    .noc_lsu_write_pending(noc_write_pending),

    .lsu_mmu_req_vld(dc_ptw_req_vld),
    .lsu_mmu_req_vpn(dc_ptw_req_vpn),
    .mmu_lsu_req_ready(dc_ptw_req_ready),
    .mmu_lsu_resp_vld(dc_ptw_resp),
    .mmu_lsu_resp_pte(cache_pte),
    .mmu_lsu_resp_lvl(mmu_resp_lvl),
    .mmu_lsu_resp_fault(mmu_resp_fault),
    .mmu_lsu_resp_cause(cache_cause),

    .lsu_io_req_vld,
    .lsu_io_req_pa,
    .lsu_io_req_wdata,
    .lsu_io_req_type,
    .lsu_io_req_mask(lsu_io_req_wstrb),
    .io_lsu_req_rdy(lsu_io_req_rdy),
    .io_lsu_resp_vld(lsu_io_resp_vld),
    .io_lsu_resp_rdata(io_resp_rdata)
  );

  MMU_Ctrl u_mmu_ctrl (
    .clk,
    .rst_n,

    .fe_req_vld(fe_ptw_req_vld),
    .fe_vpn(fe_ptw_req_vpn),
    .fe_hsk_success(fe_ptw_req_ready),
    .fe_resp_vld(fe_ptw_resp),
    .fe_cause(fe_ptw_resp_cause),

    .cache_req_vld(dc_ptw_req_vld),
    .cache_vpn(dc_ptw_req_vpn),
    .cache_hsk_success(dc_ptw_req_ready),
    .cache_resp_vld(dc_ptw_resp),
    .cache_pte,
    .cache_cause,

    .mmu_req_ready,
    .mmu_req_fire,
    .mmu_vpn,

    .mmu_resp_vld,
    .ppn(mmu_resp_ppn),
    .r(mmu_resp_r),
    .w(mmu_resp_w),
    .x(mmu_resp_x),
    .u(mmu_resp_u),
    .a(mmu_resp_a),
    .d(mmu_resp_d),
    .pf(mmu_resp_pf),
    .af(mmu_resp_af),
    .fault(mmu_resp_fault)
  );

  or_mmu u_mmu (
    .clk,
    .rst_n,
    .satp(csr_satp),
    .sfence_vma(be_sfence_vma),
    .pmp_entries,
    .pma(ptw_pma),
    .idle(mmu_idle),

    .req_fire(mmu_req_fire),
    .req_ready(mmu_req_ready),
    .req_vpn(mmu_vpn),

    .resp_vld(mmu_resp_vld),
    .resp_ppn(mmu_resp_ppn),
    .resp_lvl(mmu_resp_lvl),
    .resp_pbmt(mmu_resp_pbmt),
    .resp_r(mmu_resp_r),
    .resp_w(mmu_resp_w),
    .resp_x(mmu_resp_x),
    .resp_u(mmu_resp_u),
    .resp_a(mmu_resp_a),
    .resp_d(mmu_resp_d),
    .resp_pf(mmu_resp_pf),
    .resp_af(mmu_resp_af),

    .m_req_vld(walk_valid),
    .m_req_rdy(walk_ready),
    .m_req_pa(walk_pa),
    .m_resp_vld(walk_resp),
    .m_resp_data(walk_data),
    .m_resp_err(walk_err)
  );

  NoC_arb #(.TAG_W(NOC_TAG_W)) NoC_arb (
    .clk,
    .rst_n,

    .evict_valid,
    .evict_line,
    .evict_data,
    .evict_ready,

    .refill_valid,
    .refill_id,
    .refill_line,
    .refill_ready,
    .refill_resp,
    .refill_resp_id,
    .refill_data,

    .l2_req_vld,
    .l2_req_pa_line,
    .l2_req_id,
    .l2_req_ready,
    .i_response(l2_resp_vld),
    .l2_resp_id,
    .l2_resp_data,
    .l2_resp_err,

    .walk_valid,
    .walk_pa,
    .walk_ready,
    .walk_resp,
    .walk_data,
    .walk_err,

    .idle(noc_idle),
    .write_pending(noc_write_pending),

    .noc_req_vld,
    .noc_req_write,
    .noc_req_rdy,
    .noc_req_tag,
    .noc_req_pa_line,

    .noc_wdat_vld,
    .noc_wdat_tag,
    .noc_wdat_data,
    .noc_wdat_rdy,

    .noc_resp_vld,
    .noc_resp_write,
    .noc_resp_tag,
    .noc_resp_data,
    .noc_resp_err
  );

  or_io_arb u_io_arb (
    .lsu_io_req_vld,
    .lsu_io_req_pa,
    .lsu_io_req_type,
    .lsu_io_req_wdata,
    .lsu_io_req_wstrb,
    .lsu_io_req_priv(be_data_priv),

    .fe_io_req_vld,
    .fe_io_req_pa,
    .be_fetch_priv,

    .io_req_rdy,
    .io_resp_vld,
    .io_resp_src,
    .io_req_vld,
    .io_req_src,
    .io_req_pa,
    .io_req_wr,
    .io_req_size,
    .io_req_wdata,
    .io_req_wstrb,
    .io_req_priv,

    .lsu_io_req_rdy,
    .fe_io_req_rdy,
    .lsu_io_resp_vld,
    .fe_io_resp_vld
  );

  or_sleep_ctrl u_sleep_ctrl (
    .be_wfi_wait,
    .fe_idle,
    .cache_idle,
    .noc_idle,
    .mmu_idle,
    .sleep
  );

endmodule
