module FLUSH_CONTROL (
  input  logic be_redirect, sleep_flush, global_flush_late, check_redirect, btb_redirect,
  output logic flush_s1, flush_s2, flush_s3, recover_ras, clear_ib
);
  assign flush_s3 = be_redirect || sleep_flush;
  assign clear_ib = global_flush_late || sleep_flush;
  assign flush_s2 = flush_s3 | check_redirect;
  assign flush_s1 = flush_s2 | btb_redirect;
  assign recover_ras = flush_s3;
endmodule
