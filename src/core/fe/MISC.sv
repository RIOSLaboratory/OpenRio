module MISC
  import fe_pkg::*;
(
  input  logic                 clk, rst_n,
  input  logic                 sleep_req,
  input  logic                 be_redirect, be_commit_br, be_fence_i, be_sfence,
  input  logic [XLEN-1:0]      be_redirect_pc, be_commit_br_pc, be_commit_br_target,
  input  logic                 be_commit_br_taken, be_commit_br_is_rvc,
  input  logic                 be_commit_br_is_call, be_commit_br_is_ret,
  input  logic [BRT_W-1:0]     be_commit_br_type,
  input  logic                 csr_vm_en,
  input  logic [PRIV_W-1:0]    csr_priv,
  input  or_pmp_pkg::pmp_decoded_cfg_t pmp_entries,
  output logic                 sleep_ongoing, sleep_flush,
  output logic                 m_redirect, m_commit, m_fence_i, m_sfence,
  output logic [PC_W-1:0]      m_redirect_pc,
  output cmt_t                 m_commit_data,
  output logic                 m_vm_en,
  output logic [PRIV_W-1:0]    m_priv,
  output or_pmp_pkg::pmp_decoded_cfg_t m_pmp_entries
);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sleep_ongoing <= 1'b0;
      sleep_flush   <= 1'b0;
      m_redirect    <= 1'b0;
      m_commit      <= 1'b0;
      m_fence_i     <= 1'b0;
      m_sfence      <= 1'b0;
      m_redirect_pc <= '0;
      m_commit_data <= '0;
      m_vm_en       <= 1'b0;
      m_priv        <= PRIV_M;
      m_pmp_entries <= '0;
    end else begin
      // Sample sleep and redirect together. The entry pulse lasts one
      // cycle; the stop persists through request withdrawal until redirect.
      sleep_flush <= sleep_req && !sleep_ongoing && !be_redirect;
      if (be_redirect)     sleep_ongoing <= 1'b0;
      else if (sleep_req)  sleep_ongoing <= 1'b1;
      m_redirect <= be_redirect;
      m_commit   <= be_commit_br;
      m_fence_i  <= be_redirect && be_fence_i;
      m_sfence   <= be_redirect && be_sfence;
      if (be_redirect) m_redirect_pc <= pc_encode(be_redirect_pc);
      if (be_commit_br) begin
        m_commit_data <= '{pc: pc_encode(be_commit_br_pc),
                           taken: be_commit_br_taken, target: pc_encode(be_commit_br_target),
                           br_type: be_commit_br_type, is_rvc: be_commit_br_is_rvc,
                           is_call: be_commit_br_is_call, is_ret: be_commit_br_is_ret};
      end
      m_vm_en   <= csr_vm_en;
      m_priv    <= csr_priv;
      m_pmp_entries <= pmp_entries;
    end
  end
endmodule
