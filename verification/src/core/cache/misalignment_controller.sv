// Detects naturally misaligned data accesses before E1 consumes a queue slot.
module misalignment_controller (
  input  logic [63:0] va,
  input  logic [2:0]  mem_funct3,
  input  logic [7:0]  req_property,
  output logic        fault_valid,
  output logic [4:0]  fault_cause
);

  logic [3:0] access_bytes;
  logic [2:0] alignment_mask;

  // doc: docs/Cache/module_spec/json/misalignment_controller.json#interface#output.out_static_info.fault_valid
  // The largest access is eight bytes, so only the three low address bits
  // can violate natural alignment.
  assign access_bytes = 4'd1 << mem_funct3[1:0];

  // doc: docs/Cache/module_spec/json/misalignment_controller.json#interface#output.out_static_info.fault_valid
  assign alignment_mask = 3'(access_bytes - 4'd1);

  // doc: docs/Cache/module_spec/json/misalignment_controller.json#interface#output.out_static_info.fault_valid
  // The five high class bits select memory operations. Fences are excluded.
  assign fault_valid = (|req_property[7:3]) && (|(va[2:0] & alignment_mask));

  // doc: docs/Cache/module_spec/json/misalignment_controller.json#interface#output.out_static_info.fault_cause
  // Loads and LR take cause 4. Stores, SC, and AMOs take cause 6.
  assign fault_cause = (req_property[7] || req_property[4]) ? 5'd4 : 5'd6;

endmodule : misalignment_controller
