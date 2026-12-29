// Geometry, access dimensions, and constants from the Cache module specifications.
package params_pkg;

  // doc: docs/Cache/module_spec/json/completion_controller.json#responsibility_and_requirements#configuration#parameters#AGE_W
  localparam int unsigned AGE_W = 5;

  // doc: docs/Cache/module_spec/json/dpb.json#responsibility_and_requirements#configuration#parameters#DEPTH
  localparam int unsigned DPB_DEPTH = schema_pkg::DPB_DEPTH;

  // doc: docs/Cache/module_spec/json/isb.json#responsibility_and_requirements#configuration#parameters#DEPTH
  localparam int unsigned ISB_DEPTH = schema_pkg::ISB_DEPTH;

  // doc: docs/Cache/module_spec/json/lq.json#responsibility_and_requirements#configuration#parameters#DEPTH
  localparam int unsigned LQ_DEPTH = schema_pkg::LQ_DEPTH;

  // doc: docs/Cache/module_spec/json/mshr.json#responsibility_and_requirements#configuration#parameters#DEPTH
  localparam int unsigned MSHR_DEPTH = 4;

  // doc: docs/Cache/module_spec/json/tmq.json#responsibility_and_requirements#configuration#parameters#DEPTH
  localparam int unsigned TMQ_DEPTH = 1;

  // doc: docs/Cache/module_spec/json/wmb.json#responsibility_and_requirements#configuration#parameters#DEPTH
  localparam int unsigned WMB_DEPTH = 4;

  // doc: docs/Cache/module_spec/json/data_shape.json#responsibility_and_requirements#configuration#parameters#FLEN
  localparam int unsigned FLEN = 64;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#responsibility_and_requirements#configuration#parameters#IO_REQ_READ
  localparam logic [2:0] IO_REQ_READ = 3'd0;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#responsibility_and_requirements#configuration#parameters#IO_REQ_WRITE
  localparam logic [2:0] IO_REQ_WRITE = 3'd1;

  // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#configuration#parameters#LINE_ADDR_W
  localparam int unsigned LINE_ADDR_W = schema_pkg::LINE_ADDR_W;

  // doc: docs/Cache/module_spec/json/l1d_control.json#responsibility_and_requirements#configuration#parameters#LINE_BYTES
  localparam int unsigned LINE_BYTES = schema_pkg::LINE_BYTES;

  // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#configuration#parameters#LINE_W
  localparam int unsigned LINE_W = schema_pkg::LINE_W;

  // doc: docs/Cache/module_spec/json/e1.json#responsibility_and_requirements#configuration#parameters#MIN_READ_MSHR_SLOTS
  localparam int unsigned MIN_READ_MSHR_SLOTS = 2;

  // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#configuration#parameters#MSHR_ID_W
  localparam int unsigned MSHR_ID_W = 2;

  // doc: docs/Cache/module_spec/json/dtlb.json#responsibility_and_requirements#configuration#parameters#N_DTLB
  localparam int unsigned N_DTLB = 16;

  // doc: docs/Cache/module_spec/json/e3.json#responsibility_and_requirements#configuration#parameters#N_ISB
  localparam int unsigned N_ISB = schema_pkg::N_ISB;

  // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#configuration#parameters#N_PMA
  localparam int unsigned N_PMA = 8;

  // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#configuration#parameters#N_PMP
  localparam int unsigned N_PMP = 16;

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#responsibility_and_requirements#configuration#parameters#N_WMB
  localparam int unsigned N_WMB = schema_pkg::N_WMB;

  // doc: docs/Cache/module_spec/json/l1d_control.json#responsibility_and_requirements#configuration#parameters#PA_BITS
  localparam int unsigned PA_BITS = schema_pkg::PA_BITS;

  // doc: docs/Cache/module_spec/json/dtlb.json#responsibility_and_requirements#configuration#parameters#PA_W
  localparam int unsigned PA_W = 56;

  // doc: docs/Cache/module_spec/json/completion_controller.json#responsibility_and_requirements#configuration#parameters#ROB_TAG_W
  localparam int unsigned ROB_TAG_W = schema_pkg::ROB_TAG_W;

  // doc: docs/Cache/module_spec/json/data_ram.json#responsibility_and_requirements#configuration#parameters#SET_COUNT
  localparam int unsigned SET_COUNT = schema_pkg::SET_COUNT;

  // doc: docs/Cache/module_spec/json/dtlb.json#responsibility_and_requirements#configuration#parameters#SV39
  localparam logic [3:0] SV39 = 4'd8;

  // doc: docs/Cache/module_spec/json/tmq.json#responsibility_and_requirements#configuration#parameters#VPN_W
  localparam int unsigned VPN_W = schema_pkg::VPN_W;

  // doc: docs/Cache/module_spec/json/data_ram.json#responsibility_and_requirements#configuration#parameters#WAY_COUNT
  localparam int unsigned WAY_COUNT = schema_pkg::WAY_COUNT;

  // doc: docs/Cache/module_spec/json/agu.json#responsibility_and_requirements#configuration#parameters#XLEN
  localparam int unsigned XLEN = 64;

endpackage : params_pkg
