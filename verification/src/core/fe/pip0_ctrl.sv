module pip0_ctrl (
  input  logic fetch_valid, s1_busy, s1_deallocate, cache_read_ready,
  output logic s0_to_s1
);
  assign s0_to_s1 = fetch_valid && (!s1_busy || s1_deallocate) && cache_read_ready;
endmodule
