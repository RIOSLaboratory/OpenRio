module pip3_ctrl
  import fe_pkg::*;
#(
  parameter int BPF_DEPTH = fe_pkg::BPF_DEPTH
)(
  input  logic s3_busy, flush_s3, s3_first, clear_ib,
  input  logic [IB_COUNT_W-1:0] ib_free,
  input  logic [$clog2(BPF_DEPTH+1)-1:0] bpf_free,
  input  logic [SLOT_COUNT_W-1:0] k, b,
  output logic s3_accept, s3_deallocate, push_ib, push_bpf, check_first
);
  assign check_first = s3_busy && !flush_s3 && s3_first;
  assign s3_accept = s3_busy && !flush_s3 && !clear_ib &&
                     (int'(ib_free) >= int'(k)) && (int'(bpf_free) >= int'(b));
  assign push_ib = s3_accept && k != '0;
  assign push_bpf = s3_accept && b != '0;
  assign s3_deallocate = s3_busy && (flush_s3 || s3_accept);
endmodule
