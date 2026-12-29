// Qualifies admission of an E1 fence after prior write work has drained.
module memory_order_controller (
  input  logic isb_empty,
  input  logic wmb_empty,
  input  logic l1d_write_busy,
  output logic fence_ready
);

  // doc: docs/Cache/module_spec/json/memory_order_controller.json#interface#output.out_static_info.fence_ready
  // A write that left WMB can still be in L1D lookup or installation.
  assign fence_ready = isb_empty && wmb_empty && !l1d_write_busy;

endmodule : memory_order_controller
