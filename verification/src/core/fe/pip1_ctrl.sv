module pip1_ctrl
  import fe_pkg::*;
(
  input  logic       s1_busy, flush_s1, s2_busy, s2_deallocate,
  input  s1_status_t status,
  input  logic       itlb_hit, itlb_excp, tag_hit, cacheable, cache_rsp, cache_read_ready,
  input  logic       tmq_idle, mshr_idle, io_idle, btb_fetch_grant,
  input  logic       tmq_done, mshr_done, mshr_error, io_done,
  output logic       s1_lookup, s2_ready, retry_read, s1_to_s2, s1_deallocate,
  output logic       access_itlb, btb_read,
  output logic       allocate_tmq, allocate_mshr, allocate_io,
  output s1_status_t next_status
);
  logic done, translated;

  assign s1_lookup = s1_busy && !flush_s1 && !status.waiting && !status.retry;
  assign s2_ready = !s2_busy || s2_deallocate;
  assign retry_read = s1_busy && !flush_s1 && status.retry && cache_read_ready;
  assign s1_to_s2 = s1_lookup && cache_rsp && s2_ready;
  assign s1_deallocate = s1_busy && (flush_s1 || s1_to_s2);

  assign access_itlb = s1_lookup && !status.ready;
  assign translated = access_itlb && itlb_hit && !itlb_excp;
  assign btb_read = btb_fetch_grant;
  assign allocate_tmq  = access_itlb && !itlb_hit && tmq_idle;
  assign allocate_mshr = translated && cacheable && !tag_hit && mshr_idle;
  assign allocate_io   = translated && !cacheable && io_idle;
  assign done = s1_busy && !flush_s1 && status.waiting && (tmq_done || mshr_done || io_done);

  always_comb begin
    next_status = status;
    if (retry_read) next_status.retry = 1'b0;
    if (allocate_tmq || allocate_mshr || allocate_io)
      next_status.waiting = 1'b1;
    if (done) begin
      next_status.waiting = 1'b0;
      next_status.error = mshr_done && mshr_error;
      next_status.ready = next_status.error || io_done;
      next_status.retry = !next_status.ready;
    end
  end
endmodule
