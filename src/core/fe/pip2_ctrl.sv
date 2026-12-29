module pip2_ctrl (
  input  logic s2_busy, flush_s2, s3_busy, s3_deallocate,
  output logic s2_to_s3, s2_deallocate
);
  assign s2_to_s3 = s2_busy && !flush_s2 && (!s3_busy || s3_deallocate);
  assign s2_deallocate = s2_busy && (flush_s2 || s2_to_s3);
endmodule
