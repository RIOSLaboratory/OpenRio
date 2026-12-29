module OR_FE_top
  import fe_pkg::*;
#(
  parameter int BPF_DEPTH = fe_pkg::BPF_DEPTH
)(
  input  logic clk, rst_n,
  input  logic sleep_req,
  input  logic [XLEN-1:0] boot_pc,
  input  logic [PMA_CFG_W-1:0] pma,
  output logic fe_idle,

  output fe_be_interface_pkg::lane_mask_t fe_be_instr_vld,
  output fe_be_interface_pkg::instr_lanes_t fe_be_instr_pld_t,
  output fe_exception_t fe_be_instr_excp,
  input  fe_be_interface_pkg::lane_mask_t fe_ready,
  input  logic be_redirect, global_flush_late, be_fence_i, be_sfence,
  input  logic [XLEN-1:0] be_redirect_pc,
  input  logic be_commit_br,
  input  logic [XLEN-1:0] be_commit_br_pc, be_commit_br_target,
  input  logic be_commit_br_taken, be_commit_br_is_rvc, be_commit_br_is_call, be_commit_br_is_ret,
  input  fe_be_interface_pkg::br_type_t be_commit_br_type,
  input  logic [PRIV_W-1:0] csr_priv,
  input  logic csr_vm_en,
  input  or_pmp_pkg::pmp_decoded_cfg_t pmp_entries,

  output logic ptw_req_vld,
  output logic [VPN_W-1:0] ptw_req_vpn,
  input  logic ptw_req_ready, ptw_resp,
  input  logic [PPN_W-1:0] ptw_resp_ppn,
  input  logic [PGSZ_W-1:0] ptw_resp_lvl,
  input  logic ptw_resp_x, ptw_resp_u, ptw_resp_a,
  input  logic [1:0] ptw_resp_pbmt,
  input  logic ptw_resp_fault,
  input  logic [MMU_CAUSE_W-1:0] ptw_resp_cause,

  output logic l2_req_vld,
  output logic [NOC_ID_W-1:0] l2_req_id,
  output logic [NOC_ADDR_W-1:0] l2_req_pa_line,
  input  logic l2_req_ready,
  input  logic l2_resp,
  input  logic [NOC_ID_W-1:0] l2_resp_id,
  input  logic [IC_LINE_W-1:0] l2_resp_data,
  input  logic l2_resp_err,

  output logic io_req_vld,
  output logic [PA_W-1:0] io_req_pa,
  input  logic io_req_rdy, io_resp_vld,
  input  logic [IO_DATA_W-1:0] io_resp_rdata
);
  logic sleep_ongoing, sleep_flush;
  logic m_redirect, m_commit, m_fence_i, m_sfence, m_vm_en;
  logic [PRIV_W-1:0] m_priv;
  logic [PC_W-1:0] m_redirect_pc;
  or_pmp_pkg::pmp_decoded_cfg_t m_pmp_entries;
  cmt_t m_commit_data;
  logic flush_s1, flush_s2, flush_s3, recover_ras, clear_ib;

  logic fetch_valid, s0_to_s1, s1_to_s2, s2_to_s3, s3_accept, push_ib, push_bpf;
  logic s1_busy, s2_busy, s3_busy, s2_first, s3_first;
  logic s1_deallocate, s2_deallocate, s3_deallocate;
  logic s1_lookup, s2_ready, retry_read, cache_read_ready;
  logic allocate_tmq, allocate_mshr, allocate_io;
  logic [PC_W-1:0] fetch_pc, s1_pc, cache_read_pc;
  s1_status_t s1_status, next_s1_status;
  fetch_line_t cache_line, s2_line;
  s3_line_t s3_line_in, s3_line;
  logic [SLOT_NUM-1:0][PC_W-1:0] slot_pc, next_pc, direct_target;

  logic itlb_hit, tag_hit, cacheable, itlb_excp, cache_rsp;
  logic access_itlb, btb_fetch_grant, btb_read;
  logic [PA_W-1:0] pa;
  logic [EXCP_W-1:0] itlb_cause;
  mmu_resp_t ptw_payload;
  logic tmq_idle, mshr_idle, io_idle, bpf_idle, btb_idle, ib_empty;
  logic tmq_done, mshr_done, mshr_error, io_done;
  logic btb_redirect, btb_update_valid, btb_update_ready;
  btb_upd_t btb_update;
  btb_pred_t btb_prediction;

  logic cross_valid;
  logic [15:0] cross_half;
  predecode_t decoded;
  expanded_line_t expanded;
  logic check_first, check_redirect, check_invalidate, ras_top_valid;
  logic [PC_W-1:0] check_pc, ras_top, ras_addr;
  logic [1:0] ras_op;
  chk_inval_t check_invalidation;
  fe_ib_entry_t [SLOT_NUM-1:0] candidate;
  bpf_entry_t [SLOT_NUM-1:0] branches;
  logic [SLOT_NUM-1:0] candidate_valid, branch_mask;
  logic [SLOT_COUNT_W-1:0] k, b;
  logic [IB_COUNT_W-1:0] ib_free;
  logic [$clog2(BPF_DEPTH+1)-1:0] bpf_free;
  logic unused_pbmt;

  assign l2_req_id = '0;
  assign unused_pbmt = ^ptw_resp_pbmt;
  assign ptw_payload = '{ppn: ptw_resp_ppn, pgsz: ptw_resp_lvl,
                         perm_x: ptw_resp_x, perm_u: ptw_resp_u, perm_a: ptw_resp_a,
                         excp_vld: ptw_resp_fault, excp_cause: ptw_resp_cause};
  assign cache_read_pc = retry_read ? s1_pc : fetch_pc;
  assign s3_line_in = '{pc: s2_line.pc, excp_vld: s2_line.excp_vld, excp_cause: s2_line.excp_cause,
                         decoded: decoded, expanded: expanded, pred: btb_prediction};
  assign fe_idle = !s1_busy && !s2_busy && !s3_busy && ib_empty &&
                   tmq_idle && mshr_idle && io_idle && bpf_idle && btb_idle;

  MISC u_misc (
    .clk, .rst_n, .sleep_req, .sleep_ongoing, .sleep_flush, .be_redirect, .be_commit_br, .be_fence_i, .be_sfence,
    .be_redirect_pc, .be_commit_br_pc, .be_commit_br_target, .be_commit_br_taken,
    .be_commit_br_type, .be_commit_br_is_rvc, .be_commit_br_is_call, .be_commit_br_is_ret,
    .csr_vm_en, .csr_priv, .pmp_entries,
    .m_redirect, .m_commit, .m_fence_i, .m_sfence, .m_redirect_pc, .m_commit_data, .m_vm_en, .m_priv,
    .m_pmp_entries
  );

  // A sleeping head WFI resumes by redirect. Discard younger fetch work,
  // while accepted memory transactions drain through the normal kill path.
  FLUSH_CONTROL u_flush (
    .be_redirect(m_redirect), .sleep_flush, .global_flush_late, .check_redirect, .btb_redirect,
    .flush_s1, .flush_s2, .flush_s3, .recover_ras, .clear_ib
  );

  PC_GEN u_pc (
    .clk, .rst_n, .sleep_ongoing, .boot_pc, .be_redirect(m_redirect), .check_redirect, .btb_redirect,
    .be_pc(m_redirect_pc), .check_pc, .btb_pc(btb_prediction.target), .s0_to_s1, .fetch_valid, .fetch_pc
  );

  pip0_ctrl u_s0_ctrl (.fetch_valid, .s1_busy, .s1_deallocate, .cache_read_ready, .s0_to_s1);

  S0_S1_pipeline_reg u_s1_reg (
    .clk, .rst_n, .allocate(s0_to_s1), .deallocate(s1_deallocate), .fetch_pc, .next_status(next_s1_status),
    .busy(s1_busy), .pc(s1_pc), .status(s1_status)
  );

  pip1_ctrl u_s1_ctrl (
    .s1_busy, .flush_s1, .s2_busy, .s2_deallocate, .status(s1_status),
    .itlb_hit, .itlb_excp, .tag_hit, .cacheable, .cache_rsp, .cache_read_ready,
    .tmq_idle, .mshr_idle, .io_idle, .btb_fetch_grant, .btb_read, .access_itlb,
    .tmq_done, .mshr_done, .mshr_error, .io_done,
    .s1_lookup, .s2_ready, .retry_read, .s1_to_s2, .s1_deallocate,
    .allocate_tmq, .allocate_mshr, .allocate_io, .next_status(next_s1_status)
  );

  ITLB u_itlb (
    .clk, .rst_n, .lookup(access_itlb), .kill(flush_s1),
    .be_redirect(flush_s3), .sfence(m_sfence), .allocate(allocate_tmq),
    .pc(s1_pc), .vm_en(m_vm_en), .priv(m_priv), .pmp_entries(m_pmp_entries), .pma,
    .hit(itlb_hit), .idle(tmq_idle), .done(tmq_done), .cacheable,
    .excp_vld(itlb_excp), .pa, .excp_cause(itlb_cause),
    .ptw_req_vld, .ptw_req_vpn, .ptw_req_ready, .ptw_resp, .response(ptw_payload)
  );

  ICache u_icache (
    .clk, .rst_n, .sleep_ongoing, .kill(flush_s1), .fence_i(m_fence_i),
    .read_fire(s0_to_s1 || retry_read), .read_pc(cache_read_pc), .s1_pc, .lookup(s1_lookup),
    .s1_to_s2, .allocate_mshr, .allocate_io, .status(s1_status),
    .itlb_hit, .itlb_cacheable(cacheable), .itlb_excp, .itlb_pa(pa), .itlb_cause,
    .read_ready(cache_read_ready), .rsp_valid(cache_rsp), .tag_hit, .rsp(cache_line),
    .mshr_done, .mshr_error, .mshr_idle, .io_done, .io_idle,
    .l2_req_vld, .l2_req_pa_line, .l2_req_ready, .l2_resp, .l2_resp_id, .l2_resp_data, .l2_resp_err,
    .io_req_vld, .io_req_pa, .io_req_rdy, .io_resp_vld, .io_resp_rdata
  );

  S1_S2_pipeline_reg u_s2_reg (
    .clk, .rst_n, .allocate(s1_to_s2), .deallocate(s2_deallocate), .line_in(cache_line),
    .busy(s2_busy), .first(s2_first), .line_out(s2_line)
  );

  pip2_ctrl u_s2_ctrl (
    .s2_busy, .flush_s2, .s3_busy, .s3_deallocate,
    .s2_to_s3, .s2_deallocate
  );

  L1BTB u_l1btb (
    .clk, .rst_n, .sleep_flush, .fence_i(m_fence_i), .s1_lookup, .s2_ready, .s1_to_s2,
    .s2_busy, .s2_first, .flush_s2, .btb_fetch_grant, .btb_read, .btb_redirect,
    .s1_pc, .s2_pc(s2_line.pc), .prediction(btb_prediction),
    .update_valid(btb_update_valid), .update(btb_update), .update_ready(btb_update_ready), .idle(btb_idle)
  );

  PREDECODE u_predecode (
    .clk, .rst_n, .s2_to_s3, .flush_s2, .predicted_taken(btb_prediction.taken),
    .line(s2_line), .expanded, .cross_valid, .cross_half, .decoded
  );

  INSTR_DATA_EXPAND u_expand (
    .s2_line(s2_line.data), .pd_cross_in(cross_valid), .pd_cross_half(cross_half),
    .ide_is_rvc(expanded.is_rvc), .ide_inst_raw(expanded.inst_raw), .ide_inst32(expanded.inst32),
    .ide_rvc_ill(expanded.rvc_ill), .ide_opnd(expanded.opnd)
  );

  S2_S3_pipeline_reg u_s3_reg (
    .clk, .rst_n, .allocate(s2_to_s3), .deallocate(s3_deallocate), .line_in(s3_line_in),
    .busy(s3_busy), .first(s3_first), .line_out(s3_line), .slot_pc, .next_pc
  );

  pip3_ctrl #(.BPF_DEPTH(BPF_DEPTH)) u_s3_ctrl (
    .s3_busy, .flush_s3, .s3_first, .clear_ib, .ib_free, .bpf_free,
    .k, .b, .s3_accept, .s3_deallocate, .push_ib, .push_bpf, .check_first
  );

  DIRECT_JUMP u_direct (.s3_slot_pc(slot_pc), .s3_pd_imm(s3_line.decoded.imm), .dj_target(direct_target));

  PRECHECK u_precheck (
    .check_first, .line(s3_line), .slot_pc, .next_pc, .direct_target, .ras_top_valid, .ras_top,
    .redirect(check_redirect), .invalidate(check_invalidate), .redirect_pc(check_pc), .invalidation(check_invalidation),
    .valid_mask(candidate_valid), .branch_mask, .candidate, .branches, .k, .b, .ras_op, .ras_addr
  );

  RAS u_ras (
    .clk, .rst_n, .s3_accept, .m_cmt(m_commit), .m_cmt_payload(m_commit_data), .recover(recover_ras),
    .chk_ras_op(ras_op), .chk_ras_addr(ras_addr), .ras_top_vld(ras_top_valid), .ras_top
  );

  IB u_ib (
    .clk, .rst_n, .clear_ib, .push(push_ib), .candidate_valid, .candidate,
    .fe_ready, .fe_be_instr_vld, .fe_be_instr_pld_t, .fe_be_instr_excp,
    .ib_free, .empty(ib_empty)
  );

  BPF #(.BPF_DEPTH(BPF_DEPTH)) u_bpf (
    .clk, .rst_n, .push(push_bpf), .branch_mask, .branches,
    .commit_valid(m_commit), .be_redirect(flush_s3), .fence_i(m_fence_i), .commit_data(m_commit_data),
    .invalidate(check_invalidate), .invalidation(check_invalidation),
    .free_count(bpf_free), .update_valid(btb_update_valid), .update(btb_update),
    .update_ready(btb_update_ready), .idle(bpf_idle)
  );
endmodule
